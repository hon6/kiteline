using System.Text.Json;
using System.Text.Json.Nodes;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Kiteline.Model;
using Kiteline.Net;
using Kiteline.UI;
using static Kiteline.Lang;

namespace Kiteline.Views;

/// 对话里提到的文件画成卡片（同 iOS / Mac 版 FileCards.swift，12-02 用户要的）：
/// 图片直接显示；视频是带封面、时长的卡片，点了在播放窗口里放（进度、倍速、旋转、全屏、下载）；音频同样；
/// PDF、Word、Excel、PPT、网页、压缩包是文件卡片：名称、类型、大小、电脑上的存放路径，点了打开，右边下载。
/// 信息走 /api/fileinfo，封面 / 第一页走 /api/filethumb；电脑端太旧（没有 fileCards）时只按文件名画
public static class FileCards
{
    const int Limit = 8;
    const double Width = 300;
    static readonly Dictionary<string, JsonNode> Infos = [];
    static readonly Dictionary<string, Bitmap> Thumbs = [];
    static readonly Dictionary<string, JsonNode> Metas = [];
    // 请求在 UI 线程上合并，所有引用同一文件的消息（含重建的行）都要等结果再刷新。
    static readonly Dictionary<string, Task> PendingInfos = [], PendingThumbs = [], PendingPreviews = [];

    static string Id(string key, string path) => key + "\n" + path;
    static bool Supported => AppModel.Shared.Features.Contains("fileCards");
    static string? Cwd(string key)
    {
        var model = AppModel.Shared;
        return model.Session(key)?.Cwd ?? (model.PastMeta.TryGetValue(key, out var past) ? past.Cwd : null);
    }

    /// 一条消息里的文件卡片（放在气泡下面）
    /// 画哪几张：回复里提到的要等电脑确认文件在才画（只写了个文件名、在别的目录或别的电脑上的，不画「文件不存在」的卡片，正文里那段字照旧）；
    /// 我发的附件先画上，确认不在了才去掉。电脑端旧版问不了：只画绝对路径的（同 Mac / iPhone 版 MessageFiles.visible）
    static List<string> Visible(string key, IReadOnlyList<string> refs, bool mine)
    {
        if (!Supported) return refs.Where(r => mine || FileLinks.IsAbsolute(r)).ToList();
        return refs.Where(r => Infos.GetValueOrDefault(Id(key, r)) is JsonNode info ? info.Str("error") is null : mine).ToList();
    }

    public static Control Make(string key, IReadOnlyList<string> refs, bool mine = false)
    {
        var stack = new StackPanel { Spacing = 8, HorizontalAlignment = mine ? HorizontalAlignment.Right : HorizontalAlignment.Left };
        var holders = new List<(string Ref, ContentControl Holder)>();
        void Draw()
        {
            stack.Children.Clear();
            holders.Clear();
            var all = Visible(key, refs, mine);
            foreach (var path in all.Take(Limit))
            {
                var holder = new ContentControl { Content = Card(key, path) };
                holders.Add((path, holder));
                stack.Children.Add(holder);
            }
            if (all.Count > Limit)
                stack.Children.Add(Ui.Text(L("还有 %@ 个文件", (all.Count - Limit).ToString()), 11.5, color: "Text2"));
            stack.IsVisible = all.Count > 0;
        }
        Draw();
        LoadInfos(key, refs.ToList(), () =>
        {
            Draw();
            foreach (var (path, holder) in holders.ToList()) LoadThumb(key, path, () => holder.Content = Card(key, path));
        });
        return stack;
    }

    static async void LoadInfos(string key, List<string> refs, Action done)
    {
        if (!Supported) { done(); return; }
        var waiting = new HashSet<Task>();
        var wanted = new List<string>();
        foreach (var path in refs.Distinct())
        {
            var id = Id(key, path);
            if (Infos.ContainsKey(id)) continue;
            if (PendingInfos.TryGetValue(id, out var pending)) waiting.Add(pending);
            else wanted.Add(path);
        }
        foreach (var batch in wanted.Chunk(24))
        {
            var task = FetchInfos(key, batch);
            foreach (var path in batch) PendingInfos[Id(key, path)] = task;
            waiting.Add(task);
        }
        await Task.WhenAll(waiting);
        foreach (var path in wanted) PendingInfos.Remove(Id(key, path));
        done();
    }

    static async Task FetchInfos(string key, string[] paths)
    {
        var query = new Dictionary<string, string> { ["key"] = key, ["paths"] = JsonSerializer.Serialize(paths) };
        if (Cwd(key) is string cwd) query["cwd"] = cwd;
        try
        {
            var result = await AppModel.Shared.Api.Get("/api/fileinfo", query);
            if (result?["files"] is JsonArray files)
                foreach (var item in files)
                    if (item.Str("ref") is string r) Infos[Id(key, r)] = item!;
        }
        catch { } // 未取得的条目不入缓存，下次可重试。
    }

    static async void LoadThumb(string key, string path, Action done)
    {
        var kind = FileLinks.Kind(path);
        var id = Id(key, path);
        var info = Infos.GetValueOrDefault(id);
        if (!Supported || info is null || info.Str("error") is not null || info.Bool("secret") == true) return;
        if (kind is not ("image" or "video" or "audio" or "pdf" or "word" or "sheet" or "slides" or "html")) return;
        if (Metas.ContainsKey(id)) return;
        await SharedThumb(key, path, kind is "image" or "video" ? 640 : 160, preview: false);
        if (Metas.ContainsKey(id)) done();
    }

    /// 查找聊天记录里的小图：不用先问文件信息，直接要预览图（取过的复用）
    public static async void Preview(string key, string path, int size, Action<Bitmap> done)
    {
        var id = Id(key, path);
        if (!Thumbs.ContainsKey(id) && Supported) await SharedThumb(key, path, size, preview: true);
        if (Thumbs.GetValueOrDefault(id) is Bitmap have) done(have);
    }

    static async Task SharedThumb(string key, string path, int size, bool preview)
    {
        // 搜索小图不能替代卡片的大图和媒体信息。
        var requests = preview ? PendingPreviews : PendingThumbs;
        var id = Id(key, path);
        if (requests.TryGetValue(id, out var pending)) { await pending; return; }
        var task = FetchThumb(key, path, size, preview);
        requests[id] = task;
        try { await task; }
        finally { requests.Remove(id); }
    }

    static async Task FetchThumb(string key, string path, int size, bool preview)
    {
        var id = Id(key, path);
        var query = new Dictionary<string, string> { ["key"] = key, ["path"] = path, ["size"] = size.ToString() };
        if (Cwd(key) is string cwd) query["cwd"] = cwd;
        try
        {
            var result = await AppModel.Shared.Api.Get("/api/filethumb", query);
            if (result.Str("thumb") is string b64)
            {
                using var stream = new MemoryStream(Convert.FromBase64String(b64));
                if (!preview || !Thumbs.ContainsKey(id)) Thumbs[id] = new Bitmap(stream);
            }
            if (!preview && result is not null) Metas[id] = result;
        }
        catch { } // 网络或解码失败不阻止下次加载。
    }

    static Control Card(string key, string path)
    {
        var info = Infos.GetValueOrDefault(Id(key, path));
        var kind = FileLinks.Kind(info.Str("name") ?? path);
        var missing = info.Str("error") is not null;
        Control card = missing ? Doc(key, path, kind, info) : kind switch
        {
            "image" => Image(key, path, info),
            "video" => Video(key, path, info),
            "audio" => Audio(key, path, info),
            _ => Doc(key, path, kind, info),
        };
        if (!missing) FileOpen.MakeDraggable(card, key, path, info.Num("size") is double sz ? (long)sz : null, info.Bool("secret") == true);
        return card.Menu(() =>
        [
            Ui.Item(L("打开"), () => Open(key, path, kind, info)),
            Ui.Item(L("打开所在文件夹"), () => ChatSheets.RevealFolder(key, path, info)),
            Ui.Item(L("下载到「下载」文件夹"), () => FileOpen.Download(key, path, info.Num("size") is double n ? (long)n : null)),
            Ui.Item(L("拷贝路径"), () => SessionMenu.Copy(info.Str("path") ?? path)),
        ]);
    }

    /// 音视频在播放窗口里放，其余用默认的程序打开
    static void Open(string key, string path, string kind, JsonNode? info)
    {
        if (kind is "video" or "audio" && Supported) Player(key, path, info);
        else FileOpen.Open(key, path);
    }

    /// 播放窗口：后台的 /world/player.html（边下边播、进度、倍速、旋转、全屏、下载），Windows 用 Edge 的应用窗口、Linux 用 Chrome 系的，没有就默认浏览器
    static void Player(string key, string path, JsonNode? info)
    {
        var api = AppModel.Shared.Api;
        var q = new List<string> { "t=" + Uri.EscapeDataString(api.Token), "key=" + Uri.EscapeDataString(key), "path=" + Uri.EscapeDataString(path),
                                   "name=" + Uri.EscapeDataString(info.Str("name") ?? FileLinks.DisplayName(path)), "lang=" + (IsEnglish ? "en" : "zh") };
        if (Cwd(key) is string cwd) q.Add("cwd=" + Uri.EscapeDataString(cwd));
        if (info.Num("size") is double size) q.Add("size=" + (long)size);
        World.OpenApp(new Uri(api.Base, "world/player.html?" + string.Join("&", q)).ToString(), L("已在播放窗口中打开"));
    }

    // ---- 各类卡片 ----

    static Border Frame(Control child) =>
        new Border { Child = child, Width = Width, CornerRadius = new CornerRadius(ChatType.Radius), ClipToBounds = true }.Res(Border.BackgroundProperty, "BotBubble");

    static string Detail(string path, JsonNode? info, JsonNode? meta = null)
    {
        if (info.Str("error") is string error) return error.StartsWith("文件不存在") ? L("电脑上找不到这个文件") : error;
        var parts = new List<string>();
        var ext = FileLinks.Ext(info.Str("name") ?? path).ToUpperInvariant();
        parts.Add(ext.Length > 0 ? ext : L("文件"));
        if (meta.Num("w") is double w && meta.Num("h") is double h) parts.Add($"{w:0}×{h:0}");
        if (meta.Num("duration") is double d && d > 0) parts.Add(Clock(d));
        if (info.Num("size") is double size) parts.Add(Size((long)size));
        if (info.Num("mtime") is double mtime && mtime > 0) parts.Add(DateTimeOffset.FromUnixTimeMilliseconds((long)mtime).ToLocalTime().ToString(IsEnglish ? "MMM d HH:mm" : "M月d日 HH:mm"));
        return string.Join(" · ", parts);
    }

    public static string Size(long n) => n >= 1048576 ? (n / 1048576.0).ToString("0.0") + " MB" : n >= 1024 ? (n / 1024) + " KB" : n + " B";
    static string Clock(double s) { var t = (int)s; return t >= 3600 ? $"{t / 3600}:{t / 60 % 60:00}:{t % 60:00}" : $"{t / 60}:{t % 60:00}"; }

    static Control Caption(string path, JsonNode? info, JsonNode? meta = null)
    {
        var missing = info.Str("error") is not null;
        var where = Ui.H(4, Ui.Sym("folder", 10, "Text3"), Ui.Text(Format.ShortPath(info.Str("path") ?? path), 11, color: "Text3"));
        var texts = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        texts.Children.Add(Ui.Text(info.Str("name") ?? FileLinks.DisplayName(path), 13, FontWeight.SemiBold, missing ? "Text2" : "Text", lines: 2));
        texts.Children.Add(Ui.Text(Detail(path, info, meta), 11, color: "Text2"));
        texts.Children.Add(where);
        ToolTip.SetTip(texts, info.Str("path") ?? path);
        return texts;
    }

    /// 卡片底下一行：名称、详情、路径 + 右边下载键
    static Control Row(Control? lead, string key, string path, JsonNode? info, JsonNode? meta = null)
    {
        var dock = new DockPanel { LastChildFill = true };
        if (lead is not null) { DockPanel.SetDock(lead, Dock.Left); lead.Margin = new Thickness(0, 0, 10, 0); dock.Children.Add(lead); }
        if (info.Str("error") is null)
        {
            var down = new Tap(Ui.Sym("arrow.down.circle", 18, "Text2").Pad(6), () => FileOpen.Download(key, path, info.Num("size") is double n ? (long)n : null), 16);
            ToolTip.SetTip(down, L("下载"));
            down.VerticalAlignment = VerticalAlignment.Center;
            DockPanel.SetDock(down, Dock.Right);
            dock.Children.Add(down);
        }
        dock.Children.Add(Caption(path, info, meta));
        return dock;
    }

    internal static string Symbol(string kind) => kind switch
    {
        "image" => "photo", "video" => "play", "audio" => "waveform", "html" => "globe", "sheet" => "chart.bar",
        "slides" => "square.on.square", "archive" => "archivebox", "text" => "doc.text.magnifyingglass", _ => "doc.text",
    };

    static Control Doc(string key, string path, string kind, JsonNode? info)
    {
        Control icon;
        if (Thumbs.GetValueOrDefault(Id(key, path)) is Bitmap thumb)
            icon = new Border { Width = 44, Height = 54, CornerRadius = new CornerRadius(6), ClipToBounds = true, Child = new Image { Source = thumb, Stretch = Stretch.UniformToFill } };
        else
        {
            var glyph = Ui.Sym(Symbol(kind), 18, "Text2");
            glyph.HorizontalAlignment = HorizontalAlignment.Center;
            glyph.VerticalAlignment = VerticalAlignment.Center;
            var box = Ui.Box(glyph, new Thickness(0), "Fill06", 6);
            box.Width = 44;
            box.Height = 54;
            icon = box;
        }
        var tap = new Tap(Row(icon, key, path, info).Pad(10), info.Str("error") is null ? () => Open(key, path, kind, info) : null, ChatType.Radius);
        var frame = Frame(tap);
        if (info.Str("error") is not null) frame.Opacity = 0.7;
        return frame;
    }

    static Control Image(string key, string path, JsonNode? info)
    {
        Control top;
        if (Thumbs.GetValueOrDefault(Id(key, path)) is Bitmap thumb)
            top = new Image { Source = thumb, Stretch = Stretch.Uniform, MaxHeight = 320, Width = Width };
        else
        {
            var glyph = Ui.Sym("photo", 24, "Text3");
            glyph.HorizontalAlignment = HorizontalAlignment.Center;
            glyph.VerticalAlignment = VerticalAlignment.Center;
            top = new Border { Height = 180, Child = glyph }.Res(Border.BackgroundProperty, "Fill06");
        }
        var stack = new StackPanel();
        stack.Children.Add(new Tap(top, () => FileOpen.Open(key, path), 0));
        stack.Children.Add(Row(null, key, path, info).Pad(10, 8));
        return Frame(stack);
    }

    static Control Video(string key, string path, JsonNode? info)
    {
        var meta = Metas.GetValueOrDefault(Id(key, path));
        var aspect = meta.Num("w") is double w && meta.Num("h") is double h && w > 0 && h > 0 ? Math.Clamp(w / h, 0.75, 21 / 9.0) : 16 / 9.0;
        var stage = new Grid { Height = Width / aspect, Background = Brushes.Black };
        if (Thumbs.GetValueOrDefault(Id(key, path)) is Bitmap poster) stage.Children.Add(new Image { Source = poster, Stretch = Stretch.Uniform });
        var play = new Border { Width = 52, Height = 52, CornerRadius = new CornerRadius(26), Background = new SolidColorBrush(Color.FromArgb(115, 0, 0, 0)),
                                Child = White("play", 22), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        stage.Children.Add(play);
        if (meta.Num("duration") is double d && d > 0)
        {
            var pill = new Border { Background = new SolidColorBrush(Color.FromArgb(140, 0, 0, 0)), CornerRadius = new CornerRadius(8), Padding = new Thickness(6, 1),
                                    Margin = new Thickness(8), HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom,
                                    Child = new TextBlock { Text = Clock(d), FontSize = 11, Foreground = Brushes.White } };
            stage.Children.Add(pill);
        }
        var stack = new StackPanel();
        var tap = new Tap(stage, () => Open(key, path, "video", info), 0);
        ToolTip.SetTip(tap, L("播放"));
        stack.Children.Add(tap);
        stack.Children.Add(Row(null, key, path, info, meta).Pad(10, 8));
        return Frame(stack);
    }

    static Control White(string symbol, double size)
    {
        var icon = new Icon(symbol, size) { Foreground = Brushes.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        return icon;
    }

    static Control Audio(string key, string path, JsonNode? info)
    {
        var meta = Metas.GetValueOrDefault(Id(key, path));
        var play = new Border { Width = 40, Height = 40, CornerRadius = new CornerRadius(20), Child = White("play", 16) }.Res(Border.BackgroundProperty, "Accent");
        var button = new Tap(play, () => Open(key, path, "audio", info), 20);
        ToolTip.SetTip(button, L("播放"));
        button.VerticalAlignment = VerticalAlignment.Center;
        return Frame(Row(button, key, path, info, meta).Pad(10));
    }
}
