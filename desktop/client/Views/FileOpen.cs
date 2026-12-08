using Avalonia.Controls;
using Avalonia.Layout;
using Kiteline.Model;
using Kiteline.Net;
using Kiteline.UI;
using static Kiteline.Lang;

namespace Kiteline.Views;

/// 打开消息里提到的电脑文件（同 iOS / Mac 版 FileOpener）：Claude 回复里的路径、手机发过来的附件。
/// 会话就在这台电脑上的直接用默认的程序打开（改了存回原处）；在别的机器上（Remote-SSH 来源）的先经 /api/download 取一份到临时目录再打开
public static class FileOpen
{
    public static async void Open(string key, string path, bool reveal = false)
    {
        var model = AppModel.Shared;
        var session = model.Session(key);
        var cwd = session?.Cwd ?? (model.PastMeta.TryGetValue(key, out var past) ? past.Cwd : null);
        if ((session?.SourceKind ?? (key.StartsWith("local") ? "local" : null)) == "local" && Local(path, cwd) is string local && File.Exists(local))
        {
            Launch(local);
            return;
        }
        var name = FileLinks.DisplayName(path);
        model.Flash(L("正在从电脑取回「%@」…", name));
        try
        {
            var query = new Dictionary<string, string> { ["key"] = key, ["path"] = path };
            if (cwd is not null) query["cwd"] = cwd;
            if (reveal) query["reveal"] = "1";
            var data = await model.Api.MediaData("/api/download", query);
            var dir = Path.Combine(Path.GetTempPath(), "Kiteline-" + Guid.NewGuid().ToString("N")[..8]);
            Directory.CreateDirectory(dir);
            var file = Path.Combine(dir, string.Concat(name.Split(Path.GetInvalidFileNameChars())) is { Length: > 0 } safe ? safe : "file");
            await File.WriteAllBytesAsync(file, data);
            Launch(file);
        }
        catch (ApiError e) when (e.Body.Bool("secret") == true)
        {
            // 名字像密钥、密码的文件（.env、私钥……）：先问一句（同项目文件页的「仍然查看」）
            if (await Dialogs.Confirm(L("「%@」可能包含密钥或密码，默认不传到手机。仍要取回吗？", name), L("仍然取回"))) Open(key, path, true);
        }
        catch (Exception e) { model.Flash(L("无法取回文件：%@", e.Message)); }
    }

    /// 下载：存进用户的「下载」文件夹（重名加序号）并打开所在文件夹选中它；会话就在这台电脑上的直接打开所在文件夹。
    /// 超过 45 MB 的（整份取有 50 MB 上限）电脑端支持时一段一段取（每段 8 MB），边取边写
    public static async void Download(string key, string path, long? size = null)
    {
        var model = AppModel.Shared;
        var session = model.Session(key);
        var cwd = session?.Cwd ?? (model.PastMeta.TryGetValue(key, out var past) ? past.Cwd : null);
        if ((session?.SourceKind ?? (key.StartsWith("local") ? "local" : null)) == "local" && Local(path, cwd) is string local && File.Exists(local))
        {
            Reveal(local);
            return;
        }
        var name = FileLinks.DisplayName(path);
        var folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads");
        try
        {
            Directory.CreateDirectory(folder);
            var safe = string.Concat(name.Split(Path.GetInvalidFileNameChars())) is { Length: > 0 } s ? s : "file";
            var target = Path.Combine(folder, safe);
            for (var n = 2; File.Exists(target); n++)
                target = Path.Combine(folder, Path.GetFileNameWithoutExtension(safe) + " " + n + Path.GetExtension(safe));
            var query = new Dictionary<string, string> { ["key"] = key, ["path"] = path };
            if (cwd is not null) query["cwd"] = cwd;
            model.Flash(L("正在从电脑取回「%@」…", name));
            if (size is long total && total > 45L * 1024 * 1024 && model.Features.Contains("fileCards"))
            {
                await using var output = File.Create(target);
                long offset = 0;
                var shown = -1;
                while (offset < total)
                {
                    var chunk = new Dictionary<string, string>(query) { ["offset"] = offset.ToString(), ["length"] = Math.Min(8L * 1024 * 1024, total - offset).ToString() };
                    var data = await model.Api.MediaData("/api/download", chunk);
                    if (data.Length == 0) break;
                    await output.WriteAsync(data);
                    offset += data.Length;
                    var percent = (int)(offset * 100 / total);
                    if (percent / 5 != shown) { shown = percent / 5; model.Flash(L("正在从电脑取回「%@」… %@%%", name, percent.ToString())); }
                }
            }
            else await File.WriteAllBytesAsync(target, await model.Api.MediaData("/api/download", query));
            model.Flash(L("已存到「下载」文件夹：%@", Path.GetFileName(target)));
            Reveal(target);
        }
        catch (ApiError e) when (e.Body.Bool("secret") == true) { model.Flash(L("「%@」可能包含密钥或密码，默认不传到手机。仍要取回吗？", name)); }
        catch (Exception e) { model.Flash(L("无法取回文件：%@", e.Message)); }
    }

    static readonly Dictionary<string, Task<string?>> DragCache = [];

    /// 把文件卡片拖到桌面、文件管理器、别的程序里：本机的文件给原文件；别的机器上的，鼠标移到卡片上就先在后台取一份到临时目录（拖的时候 DoDragDrop 要同步开始），
    /// 取到了再拖；还没取到 / 取不到 / 超过 45 MB / 名字像密钥的，不拖出（提示一句）
    /// 拖出去的那个文件：本机的给原文件路径；别的机器上的取一份到临时目录（同一张卡片只取一次，失败了下次再取）；超过 45 MB 的给 null
    internal static Task<string?> DragFile(string key, string path, long? size)
    {
        var model = AppModel.Shared;
        var session = model.Session(key);
        var cwd = session?.Cwd ?? (model.PastMeta.TryGetValue(key, out var past) ? past.Cwd : null);
        if ((session?.SourceKind ?? (key.StartsWith("local") ? "local" : null)) == "local" && Local(path, cwd) is string local && File.Exists(local))
            return Task.FromResult<string?>(local);
        var id = key + "\n" + path;
        if (DragCache.TryGetValue(id, out var cached) && !(cached.IsCompleted && cached.Result is null)) return cached;
        return DragCache[id] = Fetch();
        async Task<string?> Fetch()
        {
            try
            {
                if (size is long n && n > 45L * 1024 * 1024) return null;
                var query = new Dictionary<string, string> { ["key"] = key, ["path"] = path };
                if (cwd is not null) query["cwd"] = cwd;
                var data = await model.Api.MediaData("/api/download", query);
                var name = FileLinks.DisplayName(path);
                var dir = Path.Combine(Path.GetTempPath(), "Kiteline-" + Guid.NewGuid().ToString("N")[..8]);
                Directory.CreateDirectory(dir);
                var file = Path.Combine(dir, string.Concat(name.Split(Path.GetInvalidFileNameChars())) is { Length: > 0 } safe ? safe : "file");
                await File.WriteAllBytesAsync(file, data);
                return file;
            }
            catch { return null; }
        }
    }

    public static void MakeDraggable(Control card, string key, string path, long? size, bool secret)
    {
        if (secret) return;
        Avalonia.Point? press = null;
        var holding = false;
        Task<string?> Resolve() => DragFile(key, path, size);
        // 鼠标移上来就先取（10 MB 以内的；大的等按下再取，免得扫过一眼就走一趟流量）
        card.AddHandler(Avalonia.Input.InputElement.PointerEnteredEvent, (_, _) => { if (size is null or <= 10L * 1024 * 1024) _ = Resolve(); }, Avalonia.Interactivity.RoutingStrategies.Direct);
        card.AddHandler(Avalonia.Input.InputElement.PointerPressedEvent, (_, e) =>
        {
            holding = e.GetCurrentPoint(card).Properties.IsLeftButtonPressed;
            press = holding ? e.GetPosition(card) : null;
            if (holding) _ = Resolve();
        }, Avalonia.Interactivity.RoutingStrategies.Tunnel | Avalonia.Interactivity.RoutingStrategies.Bubble, true);
        card.AddHandler(Avalonia.Input.InputElement.PointerReleasedEvent, (_, _) => { press = null; holding = false; },
            Avalonia.Interactivity.RoutingStrategies.Tunnel | Avalonia.Interactivity.RoutingStrategies.Bubble, true);
        card.AddHandler(Avalonia.Input.InputElement.PointerMovedEvent, async (_, e) =>
        {
            if (press is not Avalonia.Point from || !e.GetCurrentPoint(card).Properties.IsLeftButtonPressed) return;
            var p = e.GetPosition(card);
            if (Math.Abs(p.X - from.X) + Math.Abs(p.Y - from.Y) < 6) return;
            press = null;
            var task = Resolve();
            if (!task.IsCompleted)
            {
                // 还在取：提示一句，取到时鼠标还按着就接着拖
                AppModel.Shared.Flash(L("正在从电脑取回「%@」…", FileLinks.DisplayName(path)));
                await task;
                if (!holding) return;
            }
            if (task.Result is not string file) { AppModel.Shared.Flash(L("这个文件拖不出去，可以先下载")); return; }
            if (TopLevel.GetTopLevel(card)?.StorageProvider is not { } storage || await storage.TryGetFileFromPathAsync(new Uri(file)) is not { } item) return;
            var data = new Avalonia.Input.DataObject();
            data.Set(Avalonia.Input.DataFormats.Files, new[] { item });
            await Avalonia.Input.DragDrop.DoDragDrop(e, data, Avalonia.Input.DragDropEffects.Copy);
        }, Avalonia.Interactivity.RoutingStrategies.Tunnel | Avalonia.Interactivity.RoutingStrategies.Bubble, true);
    }

    /// 打开文件所在的文件夹并选中它（Linux 的文件管理器多半不认「选中」，只打开文件夹）
    internal static void Reveal(string file)
    {
        try
        {
            if (OperatingSystem.IsWindows()) { System.Diagnostics.Process.Start("explorer.exe", "/select,\"" + file + "\""); return; }
            // Linux：先请文件管理器打开所在文件夹并选中它（freedesktop FileManager1.ShowItems，Nautilus / Dolphin / Nemo / Caja 都支持），
            // 没有这个服务（没装文件管理器、dbus-send 不在）再退回 xdg-open 打开文件夹（只打开、不选中）
            _ = Task.Run(() =>
            {
                try
                {
                    var uri = new Uri(file).AbsoluteUri;
                    var info = new System.Diagnostics.ProcessStartInfo("dbus-send") { RedirectStandardOutput = true, RedirectStandardError = true };
                    foreach (var a in new[] { "--session", "--print-reply", "--reply-timeout=10000", "--dest=org.freedesktop.FileManager1", "--type=method_call",
                                              "/org/freedesktop/FileManager1", "org.freedesktop.FileManager1.ShowItems", "array:string:" + uri, "string:" })
                        info.ArgumentList.Add(a);
                    using var p = System.Diagnostics.Process.Start(info);
                    if (p is not null && p.WaitForExit(12000) && p.ExitCode == 0) return;
                }
                catch { }
                Avalonia.Threading.Dispatcher.UIThread.Post(() => Launch(Path.GetDirectoryName(file) ?? file));
            });
        }
        catch { }
    }

    /// 群里发的文件（存在电脑上）：取一份到临时目录再用默认的程序打开
    public static void OpenGroupFile(string groupId, GroupMedia file) =>
        OpenStored(GroupMedia.Path, new Dictionary<string, string> { ["id"] = groupId, ["ref"] = file.Ref }, file.Name);

    /// 存在电脑上的文件（群里的、工单对话里的）：从 path 取一份到临时目录再用默认的程序打开
    public static async void OpenStored(string path, Dictionary<string, string> query, string name)
    {
        var model = AppModel.Shared;
        model.Flash(L("正在从电脑取回「%@」…", name));
        try
        {
            var data = await model.Api.MediaData(path, query);
            var dir = Path.Combine(Path.GetTempPath(), "Kiteline-" + Guid.NewGuid().ToString("N")[..8]);
            Directory.CreateDirectory(dir);
            var target = Path.Combine(dir, string.Concat(name.Split(Path.GetInvalidFileNameChars())) is { Length: > 0 } safe ? safe : "file");
            await File.WriteAllBytesAsync(target, data);
            Launch(target);
        }
        catch (Exception e) { model.Flash(L("无法取回文件：%@", e.Message)); }
    }

    /// 工单对话里的文件：气泡里一张小卡（图标 + 文件名 + 类型 · 大小），点了取回打开
    public static Control DeskChip(string conv, DeskMedia file, bool mine)
    {
        var chip = Chip(file.Name, file.Name, mine, file.Size);
        var bubble = new Border { Child = chip, Padding = new Avalonia.Thickness(12, 9), CornerRadius = new Avalonia.CornerRadius(12),
                                  HorizontalAlignment = mine ? HorizontalAlignment.Right : HorizontalAlignment.Left }
            .Res(Border.BackgroundProperty, mine ? "Bubble" : "BotBubble");
        bubble.OnTap(() => OpenStored(DeskMedia.Path, new Dictionary<string, string> { ["key"] = conv, ["ref"] = file.Ref }, file.Name));
        return bubble;
    }

    /// agent 发来的网页（agent_page）：取一份到临时目录，用默认浏览器打开（图表库这些脚本照常跑）
    public static async void OpenPage(string key, ChatItem item)
    {
        if (item.Images is not { Count: > 0 } pages) return;
        var model = AppModel.Shared;
        var title = item.Title ?? L("网页");
        model.Flash(L("正在打开「%@」…", title));
        try
        {
            var data = await model.Api.MediaData("/api/media", new Dictionary<string, string> { ["key"] = key, ["ref"] = pages[0].Ref });
            var dir = Path.Combine(Path.GetTempPath(), "Kiteline-" + Guid.NewGuid().ToString("N")[..8]);
            Directory.CreateDirectory(dir);
            var file = Path.Combine(dir, (string.Concat(title.Split(Path.GetInvalidFileNameChars())) is { Length: > 0 } safe ? safe : "page") + ".html");
            await File.WriteAllBytesAsync(file, data);
            Launch(file);
        }
        catch (Exception e) { model.Flash(L("无法打开网页：%@", e.Message)); }
    }

    /// 本机路径：~/ 换成用户目录，相对路径按会话目录算
    internal static string? Local(string path, string? cwd)
    {
        if (path.StartsWith("~/")) return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), path[2..]);
        if (FileLinks.IsAbsolute(path)) return path;
        return cwd is null ? null : Path.Combine(cwd, path);
    }

    static void Launch(string file)
    {
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(file) { UseShellExecute = true }); }
        catch (Exception e) { AppModel.Shared.Flash(L("无法打开文件：%@", e.Message)); }
    }

    /// 我在群里发的文件：同 Chips，点了从电脑取回打开
    public static Control GroupChips(string groupId, IReadOnlyList<GroupMedia> files)
    {
        var stack = new StackPanel { Spacing = 6 };
        foreach (var file in files)
            stack.Children.Add(Chip(file.Name, file.Name).OnTap(() => OpenGroupFile(groupId, file)));
        return stack;
    }

    /// 我发过去的文件（消息里的 [附件] 行）：图标 + 文件名，点了打开
    public static Control Chips(string key, IReadOnlyList<string> paths)
    {
        var stack = new StackPanel { Spacing = 6 };
        foreach (var path in paths) stack.Children.Add(Chip(FileLinks.DisplayName(path), Format.ShortPath(path)).OnTap(() => Open(key, path)));
        return stack;
    }

    /// 一个文件：类型图标 + 文件名 + 类型（给了大小再加「· 大小」）；mine = 画在我的气泡里
    static StackPanel Chip(string name, string tip, bool mine = true, long size = 0)
    {
        var ext = FileLinks.Ext(name).ToUpperInvariant();
        var symbol = ext is "PNG" or "JPG" or "JPEG" or "GIF" or "HEIC" or "WEBP" ? "photo" : "doc.text";
        var glyph = Ui.Sym(symbol, 18, Bubble.TextColor(mine));
        glyph.HorizontalAlignment = HorizontalAlignment.Center;
        glyph.VerticalAlignment = VerticalAlignment.Center;
        var icon = Ui.Box(glyph, new Avalonia.Thickness(0), "Fill10", 7);
        icon.Width = 34;
        icon.Height = 38;
        var kind = Ui.Text((ext.Length > 0 ? ext : L("文件")) + (size > 0 ? " · " + FileCards.Size(size) : ""), 11, color: Bubble.TextColor(mine));
        kind.Opacity = 0.7;
        var texts = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center };
        texts.Children.Add(Ui.Text(name, 13, color: Bubble.TextColor(mine), lines: 2));
        texts.Children.Add(kind);
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, MaxWidth = 260, Background = Avalonia.Media.Brushes.Transparent,
                                   Cursor = new Avalonia.Input.Cursor(Avalonia.Input.StandardCursorType.Hand) };
        row.Children.Add(icon);
        row.Children.Add(texts);
        ToolTip.SetTip(row, tip);
        return row;
    }
}
