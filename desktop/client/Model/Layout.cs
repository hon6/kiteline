using System.Text;
using System.Text.Json.Nodes;
using Avalonia.Threading;
using Kiteline.Views;
using Kiteline.Views.Code;
using static Kiteline.Lang;

namespace Kiteline.Model;

/// 新版界面（同 Mac 版 11-20 起的新版界面，见 docs/platforms/mac-app.md「新版界面」）：经典界面原样留着做默认，窗口右上角一个按钮切到新版。
/// 新版 = 最左一条图标栏 + 一栏内容（会话 / 项目 / 待办 / 收藏）+ 底部状态栏；分屏上面一排项目，每个项目一套标签
public static class Layout
{
    /// 用的是新版界面（偏好 newLayout，默认经典）
    public static bool New => Prefs.Bool("newLayout");
    /// 换了界面（主窗口整个重搭）
    public static event Action? Changed;
    /// 图标栏换了一栏、项目栏选了别的项目
    public static event Action? SideChanged;

    public static void Set(bool on)
    {
        if (on == New) return;
        // 两套界面各有一套分屏：经典 = 「全部」那一套；新版 = 上次看的项目那一套（切回经典时放回经典那一套，同 Mac）
        if (on)
        {
            Prefs.Set("newLayout", true);
            ProjectSpaces.Enter();
        }
        else
        {
            ProjectSpaces.Leave();
            Prefs.Set("newLayout", false);
        }
        Changed?.Invoke();
    }

    /// 图标栏上面四项决定这一栏列什么：sessions 会话 / projects 项目 / todos 待办 / favorites 收藏（同 Mac 版 KitelineModel.sideTab）
    public static string SideTab
    {
        get => Prefs.String("sideTab") is "projects" or "todos" or "favorites" ? Prefs.String("sideTab")! : "sessions";
        set { if (value == SideTab) return; Prefs.Set("sideTab", value); SideChanged?.Invoke(); }
    }

    /// 项目栏里选中的项目（ProjectInfo.Id；空 = 没选）
    public static string OpenProject
    {
        get => Prefs.String("openProject") ?? "";
        set { if (value == OpenProject) return; Prefs.Set("openProject", value); SideChanged?.Invoke(); }
    }

    public static void NotifySide() => SideChanged?.Invoke();
}

/// 一个项目（某台电脑上的一个工作目录），项目栏和顶上那排项目用；同 ProjectsPage 的 ProjectItem，多记一份缓存
public static class ProjectList
{
    static JsonArray raw = [];
    public static List<ProjectItem> Items { get; private set; } = Cached();
    public static bool Loaded { get; private set; }
    /// 用的是缓存、电脑端后台还在问新的
    public static bool Refreshing { get; private set; }
    static int refreshTries;
    static readonly DateTime startedAt = DateTime.UtcNow;
    public static event Action? Changed;
    static int seq;
    static DispatcherTimer? timer;

    /// 上次读到的先显示（同 Mac 的 projects-cache.json：重启后先给上次的、后台刷新，电脑还没连上时读回来的空结果不盖缓存）
    static List<ProjectItem> Cached()
    {
        try
        {
            if (Prefs.Node("projectsCache") is not JsonArray arr) return [];
            raw = (JsonArray)arr.DeepClone();
            return raw.Select(ProjectItem.Parse).OfType<ProjectItem>().ToList();
        }
        catch { return []; }
    }

    /// 自测（步骤 projectscache:）：当作上次存下来的项目，再读一次——核对「没答上来的电脑的项目留着」
    public static void SeedForTest(JsonArray saved)
    {
        raw = saved;
        Items = raw.Select(ProjectItem.Parse).OfType<ProjectItem>().ToList();
        Changed?.Invoke();
        Load();
    }

    public static void Start()
    {
        if (timer is not null) return;
        timer = new DispatcherTimer(TimeSpan.FromSeconds(120), DispatcherPriority.Background, (_, _) => Load());
        timer.Start();
        AppModel.Shared.PropertyChanged += (_, e) => { if (e.PropertyName == nameof(AppModel.Connected) && AppModel.Shared.Connected) Load(); };
        Load();
    }

    public static async void Load()
    {
        var current = ++seq;
        try
        {
            var reply = await AppModel.Shared.Api.Get("/api/projects", new Dictionary<string, string> { ["detail"] = "1" });
            if (current != seq) return;
            var found = new JsonArray(reply.Arr("projects").Items().Select(n => n.DeepClone()).ToArray());
            // 这次没答上来的电脑（刚启动还没连上、超时）：它的项目留着上次读到的，别因为别的电脑先回了就把它的冲掉（同 Mac，11-29）。
            // 老版本的电脑端不带 answered：照原来整份换
            var stale = new HashSet<string>();
            if (reply.Arr("answered") is JsonArray answeredList)
            {
                var answered = answeredList.Items().Select(n => n.ToString()).ToHashSet();
                var known = AppModel.Shared.Sources.Select(s => s.Id).ToHashSet();
                var ids = found.Items().Select(n => $"{n.Str("sourceId")}\n{n.Str("cwd")}").ToHashSet();
                foreach (var old in raw.Items())
                {
                    if (old.Str("sourceId") is not string id || answered.Contains(id) || (known.Count > 0 && !known.Contains(id))) continue;
                    if (ids.Contains($"{id}\n{old.Str("cwd")}")) continue;
                    found.Add(old.DeepClone());
                    stale.Add(id);
                }
            }
            Loaded = true;
            if (found.Count == 0 && Items.Count > 0 && !AppModel.Shared.Connected) return;
            raw = found;
            Prefs.Set("projectsCache", found.DeepClone());
            // 过了刚启动那一阵还没连上的电脑：项目不显示（点了也打不开）；连着、只是这次超时的照显示
            var late = (DateTime.UtcNow - startedAt).TotalSeconds > 90;
            var online = AppModel.Shared.Sources.Where(s => s.Online).Select(s => s.Id).ToHashSet();
            Items = found.Items().Select(ProjectItem.Parse).OfType<ProjectItem>()
                .Where(p => p.Exists || Live(p).Count > 0)
                .Where(p => !(late && stale.Contains(p.SourceId) && !online.Contains(p.SourceId))).ToList();
            Hidden = reply.Arr("hiddenProjects").Items().Select(ProjectItem.Parse).OfType<ProjectItem>().ToList();
            Refreshing = reply.Bool("refreshing") == true;
            Changed?.Invoke();
            // 电脑端后台问到新的了就换上：过 3 秒再读一次（最多连着读 15 次，问不到就等平时的定时刷新）
            if (Refreshing && refreshTries < 15)
            {
                refreshTries++;
                await Task.Delay(3000);
                if (current == seq) Load();
            }
            else { refreshTries = 0; Refreshing = false; }
        }
        catch { Loaded = true; Changed?.Invoke(); }
    }

    /// 电脑上隐藏了的项目（不显示会话、不提醒）：项目列表最下面「已隐藏」，可取消隐藏（老版本电脑端没有这项）
    public static List<ProjectItem> Hidden { get; private set; } = [];

    /// 隐藏 / 取消隐藏（几个人共用一台电脑时把别人的项目藏起来）：列表先改，再告诉电脑，回来重新读一次
    public static async void SetHidden(ProjectItem p, bool hide)
    {
        if (hide)
        {
            Items = Items.Where(i => i.Id != p.Id).ToList();
            if (Hidden.All(h => h.Id != p.Id)) Hidden = [.. Hidden, p];
            if (Layout.OpenProject == p.Id) Layout.OpenProject = "";
        }
        else Hidden = Hidden.Where(h => h.Id != p.Id).ToList();
        Changed?.Invoke();
        try
        {
            await AppModel.Shared.Api.Post("/api/projects/hide", new Dictionary<string, object> { ["sourceId"] = p.SourceId, ["cwd"] = p.Cwd, ["hidden"] = hide });
            AppModel.Shared.Flash(hide ? L("已隐藏「%@」", p.Name) : L("已取消隐藏「%@」", p.Name));
        }
        catch (Exception e) { AppModel.Shared.Show(e); }
        Load();
    }

    public static ProjectItem? Get(string? id) => id is null ? null : Items.FirstOrDefault(p => p.Id == id);

    /// 这个项目里正在跑的会话
    public static List<SessionInfo> Live(ProjectItem project) =>
        AppModel.Shared.Sessions.Where(s => s.SourceId == project.SourceId && s.ProjectCwd == project.Cwd).ToList();

    public static string IdOf(SessionInfo s) => $"{s.SourceId}\n{s.Cwd ?? ""}";

    /// 会话所在的项目（列表里还没有它时按会话现编一个，名字取目录最后一级）
    public static ProjectItem? Of(SessionInfo s) =>
        string.IsNullOrEmpty(s.Cwd) ? null : Get(IdOf(s)) ?? new ProjectItem(s.SourceId, s.SourceName, s.Cwd!, s.Folder, null, true, s.UpdatedAt ?? 0, 0, 0, null, null);

    /// 「活动中」：有会话在跑或今天动过（同 Mac 项目列表的两节）
    public static bool Active(ProjectItem p) => Live(p).Count > 0 || p.Today > 0;

    /// 文件、Git 按会话找电脑和目录（同 Mac 的 ProjectsModel.codeKey）：这个项目里在跑的会话，没有就用最近一次会话
    public static string? CodeKey(ProjectItem p) =>
        Live(p).OrderByDescending(s => s.UpdatedAt ?? 0).FirstOrDefault()?.Key ?? (p.SessionId is string sid ? $"{p.SourceId}#{sid}" : null);
}

/// 每个项目一套分屏（同 Mac 版 ProjectSpaces）：顶上那排点哪个项目，下面整套标签换成它的；「全部」= 经典界面那一套。
/// 存在偏好 projectSpaces 里（键 = 项目 id，"" = 全部），当前看的是 projectSpace
public static class ProjectSpaces
{
    public static string Current => Prefs.String("projectSpace") ?? "";
    public static event Action? Changed;

    /// 顶上那排的先后（顺序固定，同浏览器标签，新出现的接在最后）。12-08 前这就是「列哪些」：打开过的都列，越攒越多
    public static List<string> Opened
    {
        get => Prefs.Node("projectStripOpened") is JsonArray a ? a.Select(x => x?.GetValue<string>()).OfType<string>().Distinct().ToList() : [];
        private set => Prefs.Set("projectStripOpened", new JsonArray(value.Select(v => (JsonNode?)JsonValue.Create(v)).ToArray()));
    }

    /// 点 × 关掉的项目 → 关的时候它正在跑的会话：这些还在也不再列，有新会话、或用户再打开这个项目时回来
    static Dictionary<string, HashSet<string>> Closed =>
        (Prefs.Node("projectStripClosed") as JsonObject)?.ToDictionary(kv => kv.Key,
            kv => (kv.Value as JsonArray)?.Select(x => x?.GetValue<string>()).OfType<string>().ToHashSet() ?? []) ?? [];

    static void SetClosed(Dictionary<string, HashSet<string>> closed) =>
        Prefs.Set("projectStripClosed", new JsonObject(closed.Select(kv =>
            KeyValuePair.Create(kv.Key, (JsonNode?)new JsonArray(kv.Value.Select(v => (JsonNode?)JsonValue.Create(v)).ToArray())))));

    /// 顶上那排列哪些（12-08 反馈：项目太多，只列有没关闭的会话、或开着会话详情（标签）的项目，没打开的不显示）：
    /// 再加上正看着的那个；点 × 关掉的不列。按记下的先后，没排过的按最近活动接在后面
    public static List<string> Shown
    {
        get
        {
            var current = Current;
            var closed = Closed;
            var order = Opened;
            var rank = order.Select((id, i) => (id, i)).ToDictionary(x => x.id, x => x.i);
            var ids = ProjectList.Items.OrderByDescending(p => p.LastActive).Select(p => p.Id).Concat(order).Distinct();
            return ids.Where(id => id == current && id.Length > 0 || Wanted(id, closed))
                .Select((id, i) => (id, i)).OrderBy(x => rank.TryGetValue(x.id, out var r) ? r : int.MaxValue).ThenBy(x => x.i)
                .Select(x => x.id).ToList();
        }
    }

    static List<string> LiveKeys(string id) => ProjectList.Get(id) is { } p ? ProjectList.Live(p).Select(s => s.Key).ToList() : [];

    static bool Wanted(string id, Dictionary<string, HashSet<string>> closed)
    {
        var live = LiveKeys(id);
        if (live.Count == 0 && TabCount(id) == 0) return false;
        return !(closed.TryGetValue(id, out var seen) && live.All(seen.Contains));
    }

    /// 列着的里还没排过位置的接到最后（之后位置不再变）
    public static void Adopt(IEnumerable<string> shown)
    {
        var order = Opened;
        var missing = shown.Where(id => !order.Contains(id)).ToList();
        if (missing.Count > 0) Opened = [.. order, .. missing];
    }

    static JsonObject Store => Prefs.Node("projectSpaces") as JsonObject ?? new JsonObject();

    static string Space(string id) => "p:" + id;

    static void Save(string id)
    {
        var store = Store.DeepClone().AsObject();
        store[id] = ChatPanes.Shared.Snapshot();
        Prefs.Set("projectSpaces", store);
    }

    static void Load(string id)
    {
        // 带上「这套是谁的」：换下去的那套的对话页留着，切回来直接显示（见 ChatPanes.Retire）
        if (Store[id] is JsonObject saved) ChatPanes.Shared.Restore(saved.DeepClone().AsObject(), Space(id));
        else ChatPanes.Shared.Restore(ChatPanes.Columns([]), Space(id));
    }

    /// 切到某个项目（"" = 全部）的那一套标签
    public static void Switch(string id)
    {
        if (id == Current) return;
        ChatPanes.Shared.Adopt(Space(Current));
        Save(Current);
        Prefs.Set("projectSpace", id);
        if (id.Length > 0) Open(id);
        Load(id);
        Changed?.Invoke();
    }

    /// 放进顶上那排（用户打开了这个项目：关过的不再挡着）
    public static void Open(string id)
    {
        var closed = Closed;
        var opened = Opened;
        if (opened.Contains(id) && !closed.ContainsKey(id)) return;
        if (closed.Remove(id)) SetClosed(closed);
        if (!opened.Contains(id)) { opened.Add(id); Opened = opened; }
        Changed?.Invoke();
    }

    /// 点 ×：移出顶上那排（项目的标签仍保留）；正看着它就切到右边那个（没有就左边，都没有回「全部」），同浏览器关标签
    public static void Remove(string id)
    {
        var before = Shown;
        var closed = Closed;
        closed[id] = LiveKeys(id).ToHashSet();
        SetClosed(closed);
        var opened = Opened;
        opened.Remove(id);
        Opened = opened;
        if (Current == id)
        {
            var at = Math.Max(0, before.IndexOf(id));
            var rest = before.Where(x => x != id).ToList();
            Switch(rest.Count == 0 ? "" : rest[Math.Min(at, rest.Count - 1)]);
        }
        Changed?.Invoke();
    }

    /// 进新版界面：换回上次在新版里看的那个项目的一套
    public static void Enter()
    {
        var last = Prefs.String("projectSpaceNew") ?? "";
        if (last.Length > 0 && last != Current) Switch(last);
    }

    /// 回经典界面：记下新版里看的是哪个项目，放回「全部」那一套
    public static void Leave()
    {
        Prefs.Set("projectSpaceNew", Current);
        Switch("");
    }

    /// 在列表里点了别的项目的会话：先切到那个项目（同 Mac：A 项目下别冒出 B 项目的会话）；正看「全部」时不切
    public static void Follow(string key)
    {
        if (!Layout.New || Current.Length == 0 || AppModel.Shared.Session(key) is not SessionInfo s || string.IsNullOrEmpty(s.Cwd)) return;
        var id = ProjectList.IdOf(s);
        if (id == Current) return;
        Switch(id);
    }

    /// 某一套里开着几个标签（顶上项目格的小字）
    public static int TabCount(string id)
    {
        if (id == Current) return ChatPanes.Shared.Keys.Count;
        return Store[id] is JsonObject saved ? Count(saved["root"]) : 0;
        static int Count(JsonNode? n) => n?["items"] is JsonArray items ? items.Sum(Count) : n?["tabs"] is JsonArray tabs ? tabs.Count : 0;
    }
}

/// 文件标签（同 Mac 版 CodeTabs 的 @code:…）：项目栏里点文件、改动、提交历史，都在分屏里开成标签，和会话标签混排、随便分屏。
/// key = "@code:" + base64url(JSON {k 会话, t 种类 file/diff/history/commit, p 路径, m diff 模式, c 提交, o 原路径})
public static class CodeTabs
{
    public const string Prefix = "@code:";
    public sealed record Info(string Key, string Kind, string Path, string? Mode, string? Commit, string? OldPath);

    /// 标签上的小圆点（有没保存的修改）要重画
    public static event Action? Changed;
    public static void NotifyChanged() => Changed?.Invoke();
    static readonly Dictionary<string, CodeWindow> Views = [];

    public static bool Is(string? key) => key?.StartsWith(Prefix, StringComparison.Ordinal) == true;

    public static string Make(string sessionKey, string kind, string path, string? mode = null, string? commit = null, string? oldPath = null)
    {
        var o = new JsonObject { ["k"] = sessionKey, ["t"] = kind, ["p"] = path };
        if (mode is not null) o["m"] = mode;
        if (commit is not null) o["c"] = commit;
        if (oldPath is not null) o["o"] = oldPath;
        return Prefix + Convert.ToBase64String(Encoding.UTF8.GetBytes(o.ToJsonString())).TrimEnd('=').Replace('+', '-').Replace('/', '_');
    }

    public static Info? Parse(string? key)
    {
        if (!Is(key)) return null;
        try
        {
            var b64 = key![Prefix.Length..].Replace('-', '+').Replace('_', '/');
            b64 = b64.PadRight(b64.Length + (4 - b64.Length % 4) % 4, '=');
            var o = JsonNode.Parse(Encoding.UTF8.GetString(Convert.FromBase64String(b64)));
            return o.Str("k") is string k && o.Str("t") is string t ? new Info(k, t, o.Str("p") ?? "", o.Str("m"), o.Str("c"), o.Str("o")) : null;
        }
        catch { return null; }
    }

    /// 在分屏里打开（已经开着就切过去）
    public static void Open(string sessionKey, string kind, string path, string? mode = null, string? commit = null, string? oldPath = null)
    {
        var key = Make(sessionKey, kind, path, mode, commit, oldPath);
        ChatPanes.Shared.Show(key);
    }

    public static string Title(string key) => Parse(key) is { } i ? CodeWindow.TabTitle(i.Kind, i.Path, i.Mode, i.Commit) : L("文件");
    public static string Symbol(string key) => Parse(key) is { } i ? CodeWindow.TabSymbol(i.Kind) : "doc.text";
    public static string Tip(string key) => Parse(key) is { } i ? (i.Path.Length > 0 ? i.Path : Title(key)) : "";

    /// 分屏里这个标签的内容（同一个 key 只建一次）
    public static Avalonia.Controls.Control View(string key)
    {
        if (!Views.TryGetValue(key, out var w))
        {
            var i = Parse(key);
            w = i is null ? CodeWindow.ForTab("", "file", "", null, null, null) : CodeWindow.ForTab(i.Key, i.Kind, i.Path, i.Mode, i.Commit, i.OldPath);
            Views[key] = w;
        }
        return w.View!;
    }

    public static bool IsDirty(string key) => Views.TryGetValue(key, out var w) && w.Dirty;

    /// 标签关掉了：丢掉它的编辑器
    public static void Forget(string key) => Views.Remove(key);

    /// 关标签：有没保存的修改先问「保存 / 不保存 / 取消」（同 Mac 的 installCodeTabGuard）
    public static async void Close(Guid pane, string key)
    {
        if (IsDirty(key) && Views.TryGetValue(key, out var w))
        {
            switch (await Dialogs.Choose(L("「%@」有未保存的修改。不保存的话，修改会丢失。", Title(key)), L("保存"), L("不保存")))
            {
                case 1: if (!await w.SaveAll()) return; break;
                case 2: break;
                default: return;
            }
        }
        ChatPanes.Shared.CloseTab(pane, key);
    }
}
