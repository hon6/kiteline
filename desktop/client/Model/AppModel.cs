using System.Text.Json.Nodes;
using Avalonia.Threading;
using CommunityToolkit.Mvvm.ComponentModel;
using Kiteline.Net;
using static Kiteline.Lang;

namespace Kiteline.Model;

/// 整个客户端的状态：会话列表、各会话的对话、和本机后台的实时连接，以及发消息、点允许这些操作（同 iOS 版 AppModel）。
/// 都在界面线程上改
public sealed partial class AppModel : ObservableObject
{
    public static AppModel Shared { get; private set; } = null!;

    public Api Api { get; }

    // 后台推来的状态（/api/state、事件流 state）
    [ObservableProperty] string host = "";
    [ObservableProperty] string version = "";
    [ObservableProperty] IReadOnlyList<SessionInfo> sessions = [];
    [ObservableProperty] IReadOnlyList<SourceInfo> sources = [];
    [ObservableProperty] Me? me;
    [ObservableProperty] IReadOnlyList<string> quickReplies = [];
    /// 后台能做的（state 的 features）：老版本后台没有的功能不给入口
    public IReadOnlyList<string> Features { get; private set; } = [];
    [ObservableProperty] IReadOnlyList<string> pinned = [];
    /// 标记的会话（新标记的在前）：所有列表最上面，不受分组限制；关闭会话、会话结束时电脑端自动取消
    [ObservableProperty] IReadOnlyList<string> marked = [];
    /// 用户给会话、给某家 agent 设的头像和昵称（Agent 详情里改的，见 Views/AgentDetails.cs）
    [ObservableProperty] FacesPayload faces = new();
    [ObservableProperty] IReadOnlySet<string> muted = new HashSet<string>();
    [ObservableProperty] bool quietActive;
    /// 「支持后台运行 Claude Code」的提示选了不再提示（存在电脑上，各端一起；开关按设备，在 SourceInfo.Hosted）
    [ObservableProperty] bool hostedTipOff;
    /// 各台机器的 CPU、内存（来源 id → 数据，sys 事件每 5 秒一条）
    public Dictionary<string, MachineStats> MachineStats { get; } = new();
    public event Action? MachineStatsChanged;

    // 连接
    [ObservableProperty] bool connected;
    [ObservableProperty] bool everConnected;
    [ObservableProperty] string? connectionError;

    /// 正在看的会话（分屏时是当前块）
    public string? Current { get; set; }
    readonly Dictionary<string, int> openCounts = new();
    /// 不是你点开、自己出现的对话页（启动、切项目时恢复出来的分屏，见 RestoredPanes）：不算「打开过」，
    /// 不让后台当成看过而一直不自动关闭；在这页发消息、离开再点进来才算（11-29 起，同 Mac / iPhone）
    readonly HashSet<string> passiveKeys = new();

    /// 刚恢复出来的分屏里各块正显示的会话：它们的对话页第一次出现时算「自己出现的」。
    /// 启动时要等连上后台、拿到会话列表对话页才出来（Mac 上实测好几秒），留 60 秒；出现一次就用掉
    public static class RestoredPanes
    {
        static HashSet<string> keys = new();
        static int generation;

        public static void Note(IEnumerable<string?> shown)
        {
            keys = shown.OfType<string>().Where(k => k.Length > 0).ToHashSet();
            var mine = ++generation;
            DispatcherTimer.RunOnce(() => { if (generation == mine) keys = new(); }, TimeSpan.FromSeconds(60));
        }

        /// 这个对话页是不是刚恢复出来的（问一次就用掉）
        public static bool Take(string key) => keys.Remove(key);
    }
    /// 窗口在前台时收到的提醒，弹成横幅
    [ObservableProperty] NotifyEvent? banner;
    /// 一闪而过的提示
    [ObservableProperty] string? toast;
    /// 超过每日花费上限、问一句「仍然发送吗」
    [ObservableProperty] (string Key, string Id, string Message)? capPrompt;
    /// 通知收件箱里还没看过的条数
    [ObservableProperty] int inboxUnread;
    /// 新建任务后等新会话出现，出现了就自动打开
    [ObservableProperty] string? pendingOpen;

    readonly Dictionary<string, ChatStore> chats = new();
    readonly Dictionary<string, PastSession> pastMeta = new();
    public IReadOnlyDictionary<string, PastSession> PastMeta => pastMeta;
    /// 打开某个会话时要跳到的那条（历史搜索的命中、待办出处）
    public Dictionary<string, string> JumpRequests { get; } = new();
    (string SourceId, string Cwd, HashSet<string> Known, DateTime Until, DateTime Sent, string? Expect)? awaitNew;
    /// 输入框里没发出去的话：列表里显示「[草稿]」
    readonly Dictionary<string, string> drafts;
    readonly Dictionary<string, double> seen;
    CancellationTokenSource? streamCancel;
    bool needResync;
    DispatcherTimer? toastTimer;
    /// 开着的对话页定时报「打开过」（见 ReportViewed）
    DispatcherTimer? viewedTimer;

    public event Action<string, JsonNode?>? TodosEvent;
    /// 收藏变了（整份，见 FavoriteState）
    public event Action<string, JsonNode?>? FavoritesEvent;

    public AppModel(Api api)
    {
        Api = api;
        Shared = this;
        seen = Prefs.NumberMap("seen");
        drafts = Prefs.StringMap("drafts");
        // 换了界面语言：实时连接按新语言重连（后台在出口按连接的语言翻译状态、提示），重连后整份状态重新拉一遍
        Lang.Changed += () =>
        {
            if (streamCancel is null) return;
            Stop();
            Start();
        };
    }

    // MARK: 草稿

    public string? Draft(string key) => drafts.TryGetValue(key, out var d) ? d : null;

    public void SetDraft(string key, string text)
    {
        var clean = string.IsNullOrWhiteSpace(text) ? null : text;
        if (Draft(key) == clean) return;
        if (clean is null) drafts.Remove(key); else drafts[key] = clean;
        Prefs.Set("drafts", drafts);
        OnPropertyChanged(nameof(Drafts));
    }

    public IReadOnlyDictionary<string, string> Drafts => drafts;

    // MARK: 查询

    public SessionInfo? Session(string key) => Sessions.FirstOrDefault(s => s.Key == key) ?? Seats.FirstOrDefault(s => s.Key == key);
    /// 会话群的席位会话（见 SessionInfo.SeatOf）：不在 Sessions 里（不进会话列表、不计数），按 key 查得到
    public IReadOnlyList<SessionInfo> Seats { get; private set; } = [];

    public ChatStore Chat(string key)
    {
        if (!chats.TryGetValue(key, out var chat)) chats[key] = chat = new ChatStore(key);
        return chat;
    }

    public bool IsPinned(string key) => Pinned.Contains(key);
    public bool IsMarked(string key) => Marked.Contains(key);

    /// 这个会话的助手现在用的头像昵称（会话自己的 → 这家 agent 默认的；都没设为 null）
    public AgentFace? Face(string key) => Faces.Face(key, Session(key)?.Agent ?? Agents.DefaultId);

    /// /api/agent-face 存完回来的整份 faces：马上换上（不等下一次状态推送）
    public void SetFaces(JsonNode? reply) => Faces = FacesPayload.Parse(new JsonObject
    {
        ["sessions"] = reply.Obj("sessions")?.DeepClone() ?? new JsonObject(),
        ["agents"] = reply.Obj("agents")?.DeepClone() ?? new JsonObject(),
    });
    public bool IsMuted(string key) => Muted.Contains(key);

    /// 标记的永远排最前（新标记的在上），然后是置顶的（按置顶顺序），其余看排序方式：
    /// started 开始时间（新的在上）/ recent 最近活动 / status 状态优先（等你确认 → 出错 → 在跑 → 空闲）/ name 名称。最后按 key 定死先后
    public List<SessionInfo> SortedSessions(string order, IEnumerable<SessionInfo>? source = null)
    {
        static double Rank(SessionInfo s) => s.Error is not null ? 0.5 : s.Activity switch { "waiting" => 0, "busy" => 1, "idle" => 2, _ => 3 };
        var pins = Pinned.ToList();
        var marks = Marked.ToList();
        int Pin(SessionInfo s) { var i = pins.IndexOf(s.Key); return i < 0 ? int.MaxValue : i; }
        int Mark(SessionInfo s) { var i = marks.IndexOf(s.Key); return i < 0 ? int.MaxValue : i; }
        var list = (source ?? Sessions).ToList();
        list.Sort((a, b) =>
        {
            if (Mark(a) != Mark(b)) return Mark(a).CompareTo(Mark(b));
            if (Pin(a) != Pin(b)) return Pin(a).CompareTo(Pin(b));
            switch (order)
            {
                case "recent":
                    if ((a.UpdatedAt ?? 0) != (b.UpdatedAt ?? 0)) return (b.UpdatedAt ?? 0).CompareTo(a.UpdatedAt ?? 0);
                    break;
                case "status":
                    if (Rank(a) != Rank(b)) return Rank(a).CompareTo(Rank(b));
                    if ((a.UpdatedAt ?? 0) != (b.UpdatedAt ?? 0)) return (b.UpdatedAt ?? 0).CompareTo(a.UpdatedAt ?? 0);
                    break;
                case "name":
                    var c = string.Compare(a.Title, b.Title, StringComparison.CurrentCultureIgnoreCase);
                    if (c != 0) return c;
                    break;
                default:
                    if ((a.StartedAt ?? 0) != (b.StartedAt ?? 0)) return (b.StartedAt ?? 0).CompareTo(a.StartedAt ?? 0);
                    break;
            }
            return string.CompareOrdinal(a.Key, b.Key);
        });
        return list;
    }

    /// 有给你的新消息（同 iOS 版 isUnread）：不在屏幕上、没在干活、最近一轮不是别的会话来信引起的，而且在任何一端看过之后又有了动静
    public bool IsUnread(SessionInfo s) => !IsOpen(s.Key) && !s.IsBusy && !s.FromPeer
        && (s.UpdatedAt ?? 0) > Math.Max(seen.TryGetValue(s.Key, out var v) ? v : 0, s.ViewedAt ?? 0);

    /// 这个会话正开在屏幕上（分屏里的任一块）
    public bool IsOpen(string key) => openCounts.TryGetValue(key, out var n) && n > 0;

    public void MarkSeen(string key)
    {
        seen[key] = Math.Max(Format.NowMs, Session(key)?.UpdatedAt ?? 0);
        Prefs.Set("seen", seen);
    }

    /// 某台机器现在的 CPU、内存：连着、这台机器在线才给
    public MachineStats? LiveStats(string sourceId)
    {
        if (!Connected || !(Sources.FirstOrDefault(s => s.Id == sourceId)?.Online ?? true)) return null;
        return MachineStats.TryGetValue(sourceId, out var stats) ? stats : null;
    }

    public void RememberPast(PastSession session)
    {
        pastMeta[session.Key] = session;
        var chat = Chat(session.Key);
        chat.ResumeAgent = session.Agent ?? chat.ResumeAgent ?? Agents.DefaultId;
    }

    public async Task LoadPastMeta(string key)
    {
        if (Session(key) is not null || pastMeta.ContainsKey(key)) return;
        try
        {
            var reply = await Api.GetSlow("/api/session-meta", new Dictionary<string, string> { ["key"] = key });
            if (PastSession.Parse(reply.Get("session")) is PastSession past) { RememberPast(past); OnPropertyChanged(nameof(PastMeta)); }
        }
        catch (Exception) { }
    }

    /// 新建任务开始了：等这个项目里冒出一个新会话，3 分钟内出现就自动打开
    /// known：发送前就有的会话（发之前记，别等主机回了再记：回之前新会话可能已经出现）；expectId：主机预先定好的会话编号（有就先按它认）
    public void AwaitNewSession(string sourceId, string cwd, HashSet<string> known, DateTime sentUtc, string? expectId = null) =>
        awaitNew = (sourceId, cwd, known, DateTime.Now.AddMinutes(3), sentUtc, string.IsNullOrEmpty(expectId) ? null : sourceId + "#" + expectId);

    public HashSet<string> SessionKeys() => Sessions.Select(s => s.Key).ToHashSet();

    /// 会话是不是发送之后才起的（startedAt 是毫秒）。没有启动时间的照旧认。发出后头 20 秒只认发送时刻前 5 秒以后起的（列表没收全时，两分钟内在同一目录开的上一个会话会先到，12-15 Win11 测试台），之后才放宽到两分钟（留给两台电脑的钟差）
    static bool StartedSince(double? startedAt, DateTime sentUtc)
    {
        if (startedAt is not { } raw || raw <= 0) return true;
        var seconds = raw > 1e11 ? raw / 1000 : raw;
        var margin = DateTime.UtcNow - sentUtc < TimeSpan.FromSeconds(20) ? 5 : 120;
        return seconds >= new DateTimeOffset(sentUtc).ToUnixTimeSeconds() - margin;
    }

    void CheckAwaitNew()
    {
        if (awaitNew is not { } wait) return;
        if (DateTime.Now > wait.Until) { awaitNew = null; return; }
        // 只认这个目录里发送之后才起的：电脑刚重启、列表还没收全时发送，收齐后目录里的老会话全成了「新出现的」（12-15 Mac 上打开了老会话）
        var hit = (wait.Expect is { } expect ? Sessions.FirstOrDefault(s => s.Key == expect) : null)
            // 有编号时先等它 20 秒：别的会话的列表先到、这次的还没进列表时，兜底会接成两分钟内开的上一个（12-15 Win11 测试台）
            ?? (wait.Expect is not null && DateTime.UtcNow - wait.Sent < TimeSpan.FromSeconds(20) ? null : Sessions.Where(s => !wait.Known.Contains(s.Key) && s.SourceId == wait.SourceId && (s.Cwd == wait.Cwd || (s.Cwd ?? "").StartsWith(wait.Cwd + "/"))
                && StartedSince(s.StartedAt, wait.Sent)).OrderByDescending(s => s.StartedAt ?? 0).FirstOrDefault());   // 有几个取最晚起的（两分钟内连开两个时不接成上一个）
        if (hit is null) return;
        awaitNew = null;
        Flash(L("新会话已开始"));
        PendingOpen = hit.Key;
    }

    // MARK: 连接

    public void Start()
    {
        if (streamCancel is not null) return;
        streamCancel = new CancellationTokenSource();
        _ = Connect(streamCancel.Token);
        viewedTimer ??= new DispatcherTimer(TimeSpan.FromMinutes(10), DispatcherPriority.Background, (_, _) => { if (WindowShown()) ReportViewed(); });
        viewedTimer.Start();
        if (WindowShown()) ReportViewed();
    }

    public void Stop()
    {
        viewedTimer?.Stop();
        streamCancel?.Cancel();
        streamCancel = null;
        Connected = false;
        needResync = true;
    }

    async Task Connect(CancellationToken cancel)
    {
        var delay = 1.0;
        while (!cancel.IsCancellationRequested)
        {
            try
            {
                var opened = false;
                await foreach (var (name, data) in Api.Events(cancel))
                {
                    if (!opened)
                    {
                        opened = true;
                        delay = 0.3;
                        Opened();
                    }
                    Handle(name, data);
                }
            }
            catch (OperationCanceledException) when (cancel.IsCancellationRequested) { return; }
            catch (Exception e)
            {
                ConnectionError = e.Message;
            }
            Connected = false;
            needResync = true;
            try { await Task.Delay(TimeSpan.FromSeconds(delay), cancel); }
            catch (OperationCanceledException) { return; }
            delay = Math.Min(Math.Max(delay * 2, 1), 15);
        }
    }

    void Opened()
    {
        Connected = true;
        EverConnected = true;
        ConnectionError = null;
        Terminal.TerminalStore.Shared.Reconnected();
        FlushQueued();
        _ = RefreshInbox();
        _ = PeerBoard.Shared.Load(Api);
        Avalonia.Threading.Dispatcher.UIThread.Post(() => _ = GroupState.Shared.Load());   // 会话群（老版本后台没有这个接口：取不到就不给入口）
        Avalonia.Threading.Dispatcher.UIThread.Post(() => _ = DeskState.Shared.Refresh());   // 工单：角标、在不在线
        if (needResync)
        {
            needResync = false;
            Resync();
        }
    }

    void Handle(string name, string data)
    {
        var json = J.Parse(data);
        switch (name)
        {
            case "state":
                Apply(StatePayload.Parse(json));
                break;
            case "entries":
                if (json.Str("key") is string key)
                {
                    var chat = Chat(key);
                    var items = json.Arr("items").Items().Select(ChatItem.Parse).OfType<ChatItem>().ToList();
                    chat.Add(items);
                }
                break;
            case "live":
                // 正在生成的文字：只给开着的会话（没打开的等记录）
                if (json.Str("key") is string liveKey && chats.TryGetValue(liveKey, out var lc) && (lc.Loaded || IsOpen(liveKey)))
                    lc.ApplyLive(json);
                break;
            case "reset":
                if (json.Str("key") is string reset && chats.TryGetValue(reset, out var c))
                {
                    c.Reset();
                    if (IsOpen(reset)) _ = LoadHistory(reset, false);
                }
                break;
            case "notify":
                var note = NotifyEvent.Parse(json);
                if (note.Inbox) InboxUnread++;
                if (note.Key is null || !IsOpen(note.Key)) Banner = note;
                break;
            case "todos":
                TodosEvent?.Invoke(name, json);
                break;
            case "favorites":
                FavoritesEvent?.Invoke(name, json);
                break;
            case "peers":
                PeerBoard.Shared.Receive(json);
                break;
            case "desk":
                // 工单模式（只带角标、配没配好、在不在线；工单窗口开着时再拉整份）
                Avalonia.Threading.Dispatcher.UIThread.Post(() => DeskState.Shared.Receive(json));
                break;
            case "groups":
                Avalonia.Threading.Dispatcher.UIThread.Post(() => GroupState.Shared.Apply(json));
                break;
            case "group_msg":
                Avalonia.Threading.Dispatcher.UIThread.Post(() => GroupState.Shared.Receive(json));
                break;
            case "term" or "term_exit" or "term_open" or "term_meta":
                Terminal.TerminalStore.Shared.Receive(name, json);
                break;
            case "browser_frame":
                // 会话浏览器的画面（见 Views/BrowserViews.cs）；browser_ask 由会话数据里的 ask 反映
                Views.BrowserStore.Shared.Receive(name, json);
                break;
            case "world_intent":
                // 浏览器窗口里的世界点了屏幕 / 卫星 / 门（网页经后台转回来，见 Views/WorldView.cs）
                Avalonia.Threading.Dispatcher.UIThread.Post(() => Views.World.Intent(json));
                break;
            case "plugin_error":
                // Agent 插件出错：弹窗问要不要发报告（同一个错后台只推一次）
                Avalonia.Threading.Dispatcher.UIThread.Post(() => Views.PluginReport.Ask(json));
                break;
            case "sys":
                if (json.Str("id") is string id && Model.MachineStats.Parse(json.Get("stats")) is MachineStats stats)
                {
                    MachineStats[id] = stats;
                    MachineStatsChanged?.Invoke();
                }
                break;
        }
    }

    void Apply(StatePayload state)
    {
        Host = state.Host ?? Host;
        Version = state.Version ?? Version;
        HostPlatform.Current = state.Platform ?? "";
        var everything = state.Sessions ?? [];
        Seats = everything.Where(s => s.SeatOf is not null).ToList();
        IReadOnlyList<SessionInfo> incoming = everything.Any(s => s.SeatOf is not null) ? everything.Where(s => s.SeatOf is null).ToList() : everything;
        // 和上次一模一样就不换：换了的话所有读 Sessions 的界面都要重算
        if (!incoming.SequenceEqual(Sessions)) Sessions = incoming;
        var sources = state.Sources ?? [];
        if (!sources.SequenceEqual(Sources)) Sources = sources;
        if (state.Sys is { } sys)
        {
            MachineStats.Clear();
            foreach (var (k, v) in sys) MachineStats[k] = v;
            MachineStatsChanged?.Invoke();
        }
        if (Me != state.Me) Me = state.Me;
        var quick = state.QuickReplies ?? [];
        if (!quick.SequenceEqual(QuickReplies)) QuickReplies = quick;
        if (state.Features is { } features)
        {
            Features = features;
            // 消息翻译先交给这台电脑（见 Translator.HostTranslate）
            Translator.HostTranslate = features.Contains("translate") ? async (text, source, target, cancel) =>
            {
                JsonNode? reply;
                try { reply = await Api.Post("/api/translate", new Dictionary<string, object> { ["text"] = text, ["from"] = source, ["to"] = target }, cancel: cancel); }
                catch (ApiError e) { throw new Translator.TranslateException(L("电脑翻译失败：%@", e.Message), (int)e.Status == 400 ? null : 60); }
                catch (OperationCanceledException) { throw; }
                catch (Exception) { throw new Translator.TranslateException(L("连不上电脑"), 30); }
                return reply.Str("text") ?? throw new Translator.TranslateException(L("电脑返回了无法识别的内容"));
            } : null;
        }
        // 刚在这里改的置顶 / 标记，电脑确认前推来的旧列表不覆盖（见 pendingFlags）
        var pins = ReconcileFlags(state.Pinned ?? [], "pin");
        if (!pins.SequenceEqual(Pinned)) Pinned = pins;
        if (state.Marked is { } markedList && ReconcileFlags(markedList, "mark") is var marks && !marks.SequenceEqual(Marked)) Marked = marks;
        if (state.Faces is { } faces && !faces.SameAs(Faces)) Faces = faces;
        var muted = (state.Muted ?? []).ToHashSet();
        if (!muted.SetEquals(Muted)) Muted = muted;
        QuietActive = state.QuietActive ?? false;
        if (state.HostedTipOff is bool tipOff) HostedTipOff = tipOff;
        // 第一次见到的会话不算未读，之后有新动静才亮红点
        var changed = false;
        foreach (var s in Sessions)
            if (!seen.ContainsKey(s.Key)) { seen[s.Key] = s.UpdatedAt ?? Format.NowMs; changed = true; }
        // 开着的对话「看过」的时间跟着往后推，但每个最多一分钟记一次：以前每次推来状态都记、整份写进偏好文件，
        // 会话在输出时一秒好几次（12-05 Mac 量出来的同一个问题）。开着的本来就不算未读，关的时候 Close 会记准
        var now = Format.NowMs;
        foreach (var key in openCounts.Keys.ToList())
            if (Session(key) is not null && now - (seen.TryGetValue(key, out var last) ? last : 0) > 60_000)
            { seen[key] = Math.Max(now, Session(key)?.UpdatedAt ?? 0); changed = true; }
        if (changed) Prefs.Set("seen", seen);
        CheckAwaitNew();
        ReviveFailedChats();
    }

    /// 断线重连：中间的变化可能漏了，重新拉列表和正在看的会话的最新一页
    public async void Resync()
    {
        await Refresh();
        foreach (var key in openCounts.Keys.ToList())
            if (Chat(key).Loaded) await LoadHistory(key, false);
            else if (Chat(key).Failed) ReloadHistory(key);   // 头一回没读到的也再试
    }

    public async Task Refresh()
    {
        try { Apply(StatePayload.Parse(await Api.Get("/api/state"))); }
        catch (Exception e) { Show(e); }
    }

    public async Task LoadHistory(string key, bool older)
    {
        var chat = Chat(key);
        if (chat.Loading || (older && !chat.HasMore)) return;
        chat.Quiet = !older && chat.Loaded;
        chat.Loading = true;
        // 手里已有的（断线前收到的、上次打开时的）最新到哪一行：最新一页要是接不上它，中间那段得补
        var known = older ? null : chat.NewestOffset;
        try
        {
            var query = new Dictionary<string, string> { ["key"] = key, ["limit"] = "60" };
            if (older)
            {
                if (chat.OldestOffset is long offset) query["before"] = offset.ToString();
                if (chat.OldestTs is double ts) query["beforeTs"] = ((long)ts).ToString();
            }
            var page = await Api.Get("/api/history", query);
            var items = page.Arr("items").Items().Select(ChatItem.Parse).OfType<ChatItem>().ToList();
            if (older || !chat.Loaded) chat.HasMore = (page.Bool("hasMore") ?? false) && items.Count > 0;
            chat.Loaded = true;
            chat.Retrying = false;
            chat.Failed = false;
            historyTries.Remove(key);
            // 要补缺口时先取齐再连同最新一页一次放上去：一页页插入会让对话连续重排、跳好几下（12-08）
            if (known is long have && (page.Bool("hasMore") ?? false)) await FillGap(key, items, have);
            else chat.Add(items);
        }
        catch (Exception e)
        {
            // 头一回就没读到：隔一会儿自己再读，还在试的时候不报错；试完了还不行才写在页面上
            var quiet = false;
            if (!older && !chat.Loaded)
            {
                quiet = RetryHistory(key);
                if (!quiet) chat.Failed = true;
            }
            if (!quiet) Show(e);
        }
        finally { chat.Loading = false; }
        if (!older && chat.Loaded) await ReachPending(key);
    }

    /// 最新一页和手里已有的接不上（离开久了、断线期间 Claude 又做了很多步）：往前补到接上为止。以前中间那段不显示、往上翻也翻不到
    /// （12-06 反馈：缺了好几个小时的回复，同 iOS fillGap）。最多补 8 页（每页 200 行），还接不上就丢掉更早的旧内容，往上翻从这里接着取
    async Task FillGap(string key, List<ChatItem> latest, long known)
    {
        static List<long> Lines(IEnumerable<ChatItem> list) => list.Where(i => !i.Id.StartsWith('o') && i.Offset > 0).Select(i => i.Offset).ToList();
        var chat = Chat(key);
        // 补到的先攒着，结束时和最新一页一起放上去（只重排一次）
        var all = new List<ChatItem>(latest);
        var first = Lines(latest);
        if (first.Count == 0) { chat.Add(all); return; }
        var cursor = first.Min();
        if (cursor <= known) { chat.Add(all); return; }
        var cursorTs = latest.Select(i => i.Ts).Where(t => t is not null).Min();
        for (var round = 0; round < 8; round++)
        {
            var query = new Dictionary<string, string> { ["key"] = key, ["limit"] = "200", ["before"] = cursor.ToString() };
            if (cursorTs is double ts) query["beforeTs"] = ((long)ts).ToString();
            JsonNode? page;
            try { page = await Api.Get("/api/history", query); }
            catch { break; }
            var items = page.Arr("items").Items().Select(ChatItem.Parse).OfType<ChatItem>().ToList();
            all.AddRange(items);
            var got = Lines(items);
            if (got.Count == 0) { chat.Add(all); return; }   // 前面没有内容了（中间只隔着不显示的行）：本来就接得上
            var oldest = got.Min();
            if (oldest >= cursor) break;
            if (oldest <= known || !(page.Bool("hasMore") ?? false)) { chat.Add(all); return; }
            cursor = oldest;
            cursorTs = items.Select(i => i.Ts).Where(t => t is not null).Min() ?? cursorTs;
        }
        chat.Add(all);
        chat.DropBefore(cursor);
    }

    /// 头一回读对话失败后已经自己重试过几次（读到了、重新打开就清掉）
    readonly Dictionary<string, int> historyTries = new();
    /// 读不到的对话，在会话列表里重新出现后又从头试过几轮（最多 3 轮）
    readonly Dictionary<string, int> historyRevivals = new();

    /// 头一回读对话失败：1、2、4、8、15、15 秒后再读（共约 45 秒，够后台连上各个来源）。返回排没排上
    bool RetryHistory(string key)
    {
        var chat = Chat(key);
        var tried = historyTries.GetValueOrDefault(key);
        if (tried >= 6 || !IsOpen(key)) { chat.Retrying = false; return false; }
        historyTries[key] = tried + 1;
        chat.Retrying = true;
        var delay = Math.Min(Math.Pow(2, tried), 15);
        Avalonia.Threading.DispatcherTimer.RunOnce(() =>
        {
            if (!IsOpen(key) || chat.Loaded) { chat.Retrying = false; return; }
            _ = LoadHistory(key, false);
        }, TimeSpan.FromSeconds(delay));
        return true;
    }

    /// 页面上点「重试」
    public void ReloadHistory(string key)
    {
        var chat = Chat(key);
        chat.Failed = false;
        chat.Retrying = true;   // 先画骨架：正好有一次读取在进行时下面这次会直接返回，等那次的结果（别留一片空白）
        historyTries.Remove(key);
        _ = LoadHistory(key, false);
    }

    /// 会话列表更新了：开着却一直没读到的对话，它的会话现在在列表里了（那台电脑连上了），再试
    void ReviveFailedChats()
    {
        foreach (var key in openCounts.Keys.ToList())
        {
            if (!chats.TryGetValue(key, out var chat) || !chat.Failed || chat.Loading || Session(key) is null || historyRevivals.GetValueOrDefault(key) >= 3) continue;
            historyRevivals[key] = historyRevivals.GetValueOrDefault(key) + 1;
            ReloadHistory(key);
        }
    }

    /// 还挂着等回显的消息，回显可能已经在最新一页之前了：Claude 忙时插的话交给它以后它又跑了几百步，
    /// 重新打开只拉最新 60 条认不出已送到，占位一直垫在对话最下面（11-26 用户遇到）。往前多翻几页直到盖住它发出的时刻
    async Task ReachPending(string key)
    {
        var chat = Chat(key);
        for (var i = 0; i < 8; i++)
        {
            var sent = chat.Pending.Where(p => !p.IsFailed && !p.InQueueStrip).Select(p => (double?)p.At).Min();
            if (!chat.HasMore || chat.Loading || sent is null || chat.OldestTs is not double oldest || oldest <= sent - 120_000) return;
            await LoadHistory(key, true);
        }
    }

    /// 打开一个会话：离开超过 10 分钟的，标出「以下是新消息」。分屏里不是当前块的（focus = false）不抢朗读
    public void Open(string key, bool focus = true)
    {
        openCounts[key] = (openCounts.TryGetValue(key, out var n) ? n : 0) + 1;
        if (focus || Current is null) Current = key;
        var chat = Chat(key);
        chat.NewSince = seen.TryGetValue(key, out var last) && Format.NowMs - last > 10 * 60 * 1000 ? last : null;
        MarkSeen(key);
        if (RestoredPanes.Take(key)) passiveKeys.Add(key);
        else { passiveKeys.Remove(key); ReportViewed([key]); }
        historyTries.Remove(key);
        historyRevivals.Remove(key);
        chat.Failed = false;
        _ = LoadHistory(key, false);
        _ = LoadVoices(key);
    }

    /// 告诉后台这几个会话的详情打开过：后台会把 24 小时没在 Kiteline 里打开过详情的会话自动关掉、移进历史（idleclose.py / Mac 的 IdleClose）。
    /// 对话页打开时报一次；开着、窗口在屏幕上（没最小化、没收进托盘）时每 10 分钟再报一次。
    /// 只报人打开着的对话页：别的会话发来消息、它在后台回复，都不经过这里。
    /// 不再带本机记的最后看过（seen）：那份连自己恢复出来的页面也记，会把没点开的会话算成看过（11-29 起，后台的合并留给旧版）
    public void ReportViewed(IEnumerable<string>? keys = null)
    {
        var list = (keys ?? openCounts.Keys.Where(k => !passiveKeys.Contains(k))).ToList();
        if (list.Count == 0) return;
        var body = new JsonObject { ["keys"] = new JsonArray(list.Select(k => (JsonNode?)JsonValue.Create(k)).ToArray()) };
        _ = PostViewed(body);
    }

    async Task PostViewed(JsonObject body)
    {
        try { await Api.Post("/api/viewed", body); }
        catch (Exception) { }   // 旧版后台没有这个接口
    }

    static bool WindowShown() =>
        Avalonia.Application.Current?.ApplicationLifetime is Avalonia.Controls.ApplicationLifetimes.IClassicDesktopStyleApplicationLifetime life
        && life.Windows.Any(w => w.IsVisible && w.WindowState != Avalonia.Controls.WindowState.Minimized);

    /// 只在打开对话页时取：后台把这个请求也当「打开过详情」（不报 /api/viewed 的旧版靠它），别处别调
    async Task LoadVoices(string key)
    {
        try
        {
            // 恢复出来的页面带 passive=1：后台别把这次取当成「打开过」（见 passiveKeys）
            var query = new Dictionary<string, string> { ["key"] = key };
            if (passiveKeys.Contains(key)) query["passive"] = "1";
            var reply = await Api.Get("/api/voices", query);
            var chat = Chat(key);
            // 有新的、变了的才叫页面重排（每次打开、切回这套分屏都会取一遍，多数时候和手里的一样）
            var changed = false;
            foreach (var entry in reply.Arr("voices").Items())
                if (entry.Str("id") is string id && entry.Str("text") is string text)
                {
                    var clip = new VoiceClip(id, entry.Num("duration") ?? 0);
                    if (chat.Voices.TryGetValue(text.Trim(), out var had) && had == clip) continue;
                    chat.Voices[text.Trim()] = clip;
                    changed = true;
                }
            if (changed) chat.Touch();
        }
        catch (Exception) { }
    }

    public void Close(string key)
    {
        var left = (openCounts.TryGetValue(key, out var n) ? n : 1) - 1;
        if (left > 0) openCounts[key] = left; else openCounts.Remove(key);
        if (Current == key && left <= 0) Current = openCounts.Keys.FirstOrDefault();
        if (left <= 0) passiveKeys.Remove(key);
        MarkSeen(key);
    }

    /// 在这页上动手了（发消息）：恢复出来的页面从这时起算打开过
    public void Engaged(string key)
    {
        if (passiveKeys.Remove(key) && IsOpen(key)) ReportViewed([key]);
    }

    // MARK: 操作

    static string NewId() => Convert.ToString(DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(), 16) + Random.Shared.Next(1_000_000).ToString("x");

    /// 发消息（可带图）。会话已经结束的，后台会先在 VS Code 里恢复这段对话再发。返回这条的 id
    public string Send(string key, string text, IReadOnlyList<ComposeAttachment> images)
    {
        // 关闭的会话页选了启动设置（ResumeChips）：恢复的那一条带上；设了目标先发 /goal，写的话随后发（后台按会话排队，接上后按顺序送）
        var chat = Chat(key);
        if (Session(key) is null && chat.ResumeTune.IsSet)
        {
            var tune = chat.ResumeTune;
            chat.ResumeTune = new ResumeTune();
            if (tune.Goal is string goal)
            {
                // 一行发出去：终端里的会话按行投递，换行会提前提交
                var line = string.Join(" ", goal.Split('\n').Select(l => l.Trim()).Where(l => l.Length > 0));
                if (text.Trim().Length == 0 && images.Count == 0) return Send(key, "/goal " + line, [], tune with { Goal = null });
                // 写的话等 /goal 那条后台回过再发：两条同时发出去谁先到不一定，正文先到就不带设置恢复了（12-05 实测）
                var first = Send(key, "/goal " + line, [], tune with { Goal = null }, deliver: false);
                var second = Send(key, text, images, null, deliver: false);
                _ = Sequence();
                return second;
                async Task Sequence() { await Deliver(key, first); await Deliver(key, second); }
            }
            return Send(key, text, images, tune);
        }
        return Send(key, text, images, null);
    }

    string Send(string key, string text, IReadOnlyList<ComposeAttachment> images, ResumeTune? tune, bool deliver = true)
    {
        Engaged(key);
        var id = NewId();
        Chat(key).AddPending(new PendingSend
        {
            Id = id, Text = text, Previews = images.Select(i => i.Preview).ToList(), Tune = tune,
            Payload = images.Select(i => new Dictionary<string, string> { ["name"] = i.Name, ["data"] = Convert.ToBase64String(i.Data) }).ToList(),
            BusyAtSend = Session(key) is { } s && (s.IsBusy || s.IsWaiting),
        });
        if (deliver) _ = Deliver(key, id);
        return id;
    }

    /// 设置类的命令（/model、/effort）交给后台的会话执行，不走发消息那一套（同 iOS 版 sendSetting，11-20 反馈：以前点了之后
    /// 排成一条消息挂在输入框上方，要和 VS Code 里切换一样）。Claude 正忙时后台的送达插件让这一轮接下来的请求直接按新模型发、
    /// 这一轮做完再执行命令本身；会话还是旧版插件时照旧排到这一轮做完（回 later，队列里看得到）。
    /// 回这次的编号（记在界面的临时显示上）；没成时调 failed 把显示改回去
    public string SendSetting(string key, string text, string done, Action failed)
    {
        var id = "set-" + NewId();
        _ = Run();
        return id;

        async Task Run()
        {
            try
            {
                var reply = await Api.Post("/api/send", new Dictionary<string, object>
                {
                    ["text"] = text, ["images"] = new List<object>(), ["override"] = false, ["cid"] = id,
                }, new Dictionary<string, string> { ["key"] = key });
                if (reply.Bool("submitted") != true)
                {
                    failed();
                    Flash(reply.Str("message") ?? L("未能切换，请稍后重试"));
                }
                else if (reply.Bool("later") == true) Flash(L("Claude 正在工作，本轮结束后生效"));
                else Flash(done);
            }
            catch (Exception e)
            {
                failed();
                Flash(e.Message);
            }
        }
    }

    /// 听写、按住说话：录音交给后台转写，转写完直接发
    public void SendVoice(string key, byte[] audio, double duration, IReadOnlyList<ComposeAttachment> images)
    {
        var id = NewId();
        Chat(key).AddPending(new PendingSend
        {
            Id = id, Voice = duration, Audio = audio, Previews = images.Select(i => i.Preview).ToList(),
            Payload = images.Select(i => new Dictionary<string, string> { ["name"] = i.Name, ["data"] = Convert.ToBase64String(i.Data) }).ToList(),
        });
        _ = Deliver(key, id);
    }

    /// 只转写、不发送：文字放进输入框给你改了再发
    public async Task<string?> Transcribe(byte[] audio)
    {
        try
        {
            var reply = await Api.Post("/api/voice", new Dictionary<string, object> { ["data"] = Convert.ToBase64String(audio), ["mime"] = "audio/wav", ["mode"] = "text" });
            return reply.Str("text");
        }
        catch (Exception e) { Show(e); return null; }
    }

    public void Discard(string key, string id)
    {
        Chat(key).RemovePending(p => p.Id == id);
        queuedAttempts.Remove(id);
    }

    public void Retry(string key, string id, bool overrideCap = false)
    {
        Chat(key).Update(id, p => p with { State = SendState.Sending, Error = null, Override = overrideCap || p.Override });
        _ = Deliver(key, id);
    }

    /// 「对话中未出现这条消息」时重新发送：换个请求编号（电脑那头按编号去重），发的时刻也重记（同 iOS）
    public void Resend(string key, string id)
    {
        // 这条其实还排在电脑的队列里（连接抖了一下被误标成「未出现」）：不再发一遍，免得队列里出现两份，改回排队中（同 iOS）
        var chat = Chat(key);
        if (chat.Pending.FirstOrDefault(x => x.Id == id) is { Qid: { } qid } && Session(key)?.Queue is { } queue && queue.Any(q => q.Id == qid))
        {
            chat.Update(id, p => p with { State = SendState.Later, Seen = true });
            TrackQueued(key, chat, id);
            Flash(L("这条消息仍在排队，当前这一步完成后会读到"));
            return;
        }
        Chat(key).Update(id, p => p with { Attempt = p.Attempt + 1, Recheck = p.Recheck ?? (long)p.At, At = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() });
        Retry(key, id);
    }


    /// 排队的消息（Claude 忙时发的）：电脑给了队列就对着它，出现过又不在了 = 已交给 Claude（对话里会出现）或在别处删了，撤掉；
    /// 15 秒还没出现在队列里也撤掉（多半已经交了）。老版本（没有队列）等会话空闲约 20 秒还没回显，标成「未出现」（同 iOS）
    async void TrackQueued(string key, ChatStore chat, string id)
    {
        var waited = 0.0;
        var idle = 0;
        var missing = 0;
        while (true)
        {
            await Task.Delay(TimeSpan.FromSeconds(2));
            waited += 2;
            var p = chat.Pending.FirstOrDefault(x => x.Id == id);
            if (p is null || p.State != SendState.Later) return;
            var session = Session(key);
            // 会话暂时不在列表里（连接断了、正在重连）：判断不了，等它回来；以前这时也算「空闲没回显」且计数不清零，
            // 连接抖几下就把还在排队的消息标成「未出现」（同 iOS，12-02）
            if (session is null)
            {
                idle = 0;
                // 十分钟都没回来（会话结束了）：标出来让用户决定，不一直挂着
                if (++missing >= 300) { chat.Update(id, x => x with { State = SendState.Unconfirmed }); return; }
                continue;
            }
            missing = 0;
            if (session.Queue is { } queue)
            {
                idle = 0;
                if (queue.Any(q => q.Id == p.Qid)) { if (!p.Seen) chat.Update(id, x => x with { Seen = true }); }
                else if (p.Seen || waited > 15) { chat.RemovePending(x => x.Id == id); return; }
                continue;
            }
            idle = session.IsBusy || session.IsWaiting ? 0 : idle + 1;
            if (idle >= 10) { chat.Update(id, x => x with { State = SendState.Unconfirmed }); return; }
        }
    }

    /// 调整排队的消息：move（dir -1 上移 / 1 下移）、edit（text）、delete、now（强插：中断 Claude 当前这一步，排队的消息马上发送）
    public async Task<bool> QueueAction(string key, string qid, string action, string? text = null, int? dir = null)
    {
        var chat = Chat(key);
        // 开始 / 取消编辑：让电脑这条先别交（hold）/ 放开（release）。不改本地显示、出错不提示（老版本插件不认，照旧能编辑；同 iOS）
        if (action is "hold" or "release")
        {
            try
            {
                await Api.Post("/api/queue", new Dictionary<string, object> { ["action"] = "hold", ["id"] = qid, ["on"] = action == "hold" },
                    new Dictionary<string, string> { ["key"] = key });
            }
            catch (Exception) { }
            return true;
        }
        // 先按调过的显示（电脑的新队列一两秒后才传回来）
        if (action != "now")
        {
            var items = chat.QueueRows(Session(key)).Where(r => r.Editable).Select(r => new QueuedItem(r.Id, r.Text)).ToList();
            var at = items.FindIndex(q => q.Id == qid);
            if (at >= 0)
            {
                if (action == "move") { var to = at + ((dir ?? 1) < 0 ? -1 : 1); if (to >= 0 && to < items.Count) (items[at], items[to]) = (items[to], items[at]); }
                else if (action == "edit" && text is not null) items[at] = items[at] with { Text = text };
                else items.RemoveAt(at);
                chat.QueueDraft = (items, DateTime.Now);
                chat.Touch();
            }
        }
        var body = new Dictionary<string, object> { ["action"] = action, ["id"] = qid };
        if (text is not null) body["text"] = text;
        if (dir is not null) body["dir"] = dir.Value;
        try
        {
            var reply = await Api.Post("/api/queue", body, new Dictionary<string, string> { ["key"] = key });
            if (qid.StartsWith("kq-", StringComparison.Ordinal))
            {
                if (action == "now")
                {
                    chat.QueueDraft = null;
                    chat.Touch();
                    if (reply.Str("message") is string message) Flash(message);
                }
                if (action is "delete" or "edit") chat.RemovePending(p => p.Qid == qid);
                return true;
            }
            if (action == "now")
            {
                chat.QueueDraft = null;   // 刚调过的临时队列作废，等电脑传回新队列
                chat.Touch();
                // 强插：本机记下的这一条改成普通的「已发送」，等对话里回显（别的照旧排队；老版本插件会全部交出去，由 TrackQueued 撤掉）
                foreach (var p in chat.Pending.Where(p => p.State == SendState.Later && (p.Qid ?? p.Id) == qid).ToList())
                {
                    chat.Update(p.Id, x => x with { State = SendState.Sent });
                    ExpirePending(key, chat, p.Id);
                }
                Flash(reply.Str("message") ?? L("已中断当前这一步，排队的消息马上发送"));
            }
            return true;
        }
        catch (ApiError e) when (e.Body.Bool("gone") == true)
        {
            // 电脑那边这条已经不在队列里了（多半已交给 Claude）：撤掉这一行，本机记下的那条改成已发送（同 iOS，12-01 反馈删不掉也发不出）
            chat.QueueDraft = null;
            chat.MarkQueueGone(qid);
            if (qid.StartsWith("kq-", StringComparison.Ordinal)) chat.RemovePending(p => p.Qid == qid);
            foreach (var p in chat.Pending.Where(p => p.State == SendState.Later && (p.Qid ?? p.Id) == qid).ToList())
            {
                chat.Update(p.Id, x => x with { State = SendState.Sent });
                ExpirePending(key, chat, p.Id);
            }
            chat.Touch();
            Flash(e.Message);
            return true;
        }
        catch (Exception e)
        {
            chat.QueueDraft = null;
            chat.Touch();
            Show(e);
            return false;
        }
    }

    /// 等对话记录回显来撤掉占位；万一没回显，两分钟后也撤掉（没提交上的留着，等用户自己移除）。
    /// Claude 还在忙就一直留着：忙时发的消息要等正在跑的工具做完才进对话（同 iOS）。
    /// 会话连着两次（约 20 秒）都空闲了还没回显：排队的标成「未出现」，其余照旧撤掉
    async void ExpirePending(string key, ChatStore chat, string id)
    {
        await Task.Delay(TimeSpan.FromMinutes(2));
        var idle = 0;
        var missing = 0;
        while (true)
        {
            var p = chat.Pending.FirstOrDefault(x => x.Id == id);
            if (p is null || p.IsFailed || p.State is SendState.Unconfirmed or SendState.Queued) return;
            // 会话暂时不在列表里（连接断了、正在重连）不算空闲；十分钟都没回来（会话结束了）才照空闲处理（同 iOS，12-02）
            missing = Session(key) is null ? missing + 1 : 0;
            if (missing > 0 && missing < 60) { idle = 0; await Task.Delay(TimeSpan.FromSeconds(10)); continue; }
            var busy = Session(key) is { } s && (s.IsBusy || s.IsWaiting);
            idle = busy ? 0 : idle + 1;
            if (idle >= 2)
            {
                if (p.State == SendState.Later) chat.Update(id, x => x with { State = SendState.Unconfirmed });
                else chat.RemovePending(x => x.Id == id);
                return;
            }
            await Task.Delay(TimeSpan.FromSeconds(10));
        }
    }

    /// 恢复的会话接上（列表里出现、能回复）后按选的切权限模式、模型、思考等级、Ultracode（同 iOS 版 LaunchPlan）；最多等 3 分钟
    async Task ApplyResumeTune(string key, ResumeTune tune, bool launched)
    {
        var until = DateTime.Now.AddMinutes(3);
        while (Session(key) is not { CanReply: true })
        {
            if (DateTime.Now > until) return;
            await Task.Delay(1000);
        }
        if (!launched)
        {
            if (tune.Model is string m) SendSetting(key, "/model " + m, L("已切换为 %@", Tools.ModelName(m)), () => { });
            if (tune.Effort is string e) SendSetting(key, "/effort " + e, L("已切换为 %@", Views.Effort.Name(e)), () => { });
            if (tune.Mode is string mode && Views.PermissionMode.From(mode) is { } target) await Views.ChatSheets.SetMode(key, target);
        }
        if (tune.Ultracode) SendSetting(key, "/effort ultracode on", L("Ultracode 已开"), () => { });
    }

    async Task Deliver(string key, string id)
    {
        var chat = Chat(key);
        var p = chat.Pending.FirstOrDefault(x => x.Id == id);
        if (p is null) return;
        var live = Session(key) is not null;
        try
        {
            JsonNode? reply;
            if (p.Audio is byte[] audio)
            {
                reply = await Api.Post("/api/voice", new Dictionary<string, object>
                {
                    ["data"] = Convert.ToBase64String(audio), ["mime"] = "audio/wav", ["duration"] = p.Voice ?? 0, ["mode"] = "send", ["images"] = p.Payload, ["cid"] = p.Cid,
                }, new Dictionary<string, string> { ["key"] = key });
                if (reply.Str("text") is string text)
                {
                    chat.Update(id, x => x with { Text = text });
                    if (reply.Str("voiceId") is string voiceId) chat.Voices[text.Trim()] = new VoiceClip(voiceId, p.Voice ?? 0);
                    chat.SettleAgain();
                }
            }
            else
            {
                var body = new Dictionary<string, object>
                {
                    ["text"] = p.Text, ["images"] = p.Payload, ["override"] = p.Override, ["cid"] = p.Cid,
                };
                if (p.Recheck is long recheck) body["recheck"] = recheck;
                if (!live && p.Tune?.Launch is { Count: > 0 } launch) body["launch"] = launch;
                reply = await Api.Post(live ? "/api/send" : "/api/resume", body, new Dictionary<string, string> { ["key"] = key });
            }
            queuedAttempts.Remove(id);
            // 恢复时选的启动设置：后台恢复时已当启动参数带上的（launched）不用再切；没带上的等会话接上后再切，Ultracode 一律接上后再发
            if (chat.ResumeAgent != "codex" && p.Tune is { IsSet: true } tune) _ = ApplyResumeTune(key, tune, !live && reply.Bool("launched") == true);
            // 重新发送时电脑核对出这条早已在对话里（没有再投递）：占位撤掉，说一声（同 iOS）
            if (reply.Bool("landed") == true)
            {
                chat.RemovePending(x => x.Id == id);
                Flash(reply.Str("message") ?? L("这条消息已经送达，没有重复发送"));
                return;
            }
            var submitted = reply.Bool("submitted") ?? false;
            var later = submitted && (reply.Bool("later") ?? false);
            chat.Update(id, x => x with { State = submitted ? (later ? SendState.Later : SendState.Sent) : SendState.Filled, Qid = later ? reply.Str("qid") : x.Qid });
            if (!submitted) Flash(reply.Str("message") ?? L("已填入 VS Code 输入框，未提交"));
            // 发给空闲的会话：15 秒后 Claude 还没动、对话里也没出现这条，多半没提交上（回车被输入法拿去上屏拼音之类），
            // 标出来，别让它两分钟后悄悄消失（同 Mac 版）。斜杠命令不回显成消息，不算
            if (submitted && live && Session(key) is { IsBusy: false, IsWaiting: false }
                && !(chat.Pending.FirstOrDefault(x => x.Id == id)?.Text ?? "").StartsWith('/'))
            {
                _ = Task.Delay(TimeSpan.FromSeconds(15)).ContinueWith(_ =>
                {
                    if (Session(key) is { IsBusy: false, IsWaiting: false } && chat.Pending.Any(x => x.Id == id && x.State == SendState.Sent))
                        chat.Update(id, x => x with { State = SendState.Unconfirmed });
                }, TaskScheduler.FromCurrentSynchronizationContext());
            }
            if (later) TrackQueued(key, chat, id);
            else ExpirePending(key, chat, id);
        }
        catch (OfflineError)
        {
            chat.Update(id, x => x with { State = SendState.Queued });   // 连不上后台：排队，连上后自动发
            RetryQueuedLater(key, id);
        }
        catch (ApiError e)
        {
            chat.Update(id, x => x with { State = SendState.Failed, Error = e.Message });
            if (e.Body.Bool("capExceeded") == true) CapPrompt = (key, id, e.Message);
        }
        catch (Exception e)
        {
            chat.Update(id, x => x with { State = SendState.Failed, Error = e.Message });
        }
    }

    /// 离线排队的这条过一会儿自己再发一次：3、6、12、24 秒……最长 30 秒一次（同 iOS）。
    /// 只靠重连时的 FlushQueued 不够：一次请求超时时实时连接常常还连着、不会「重连」，消息就一直挂着，只能删了重发（11-20）。
    /// 带同一个 cid，后台会去重
    readonly Dictionary<string, int> queuedAttempts = new();

    async void RetryQueuedLater(string key, string id)
    {
        var attempt = queuedAttempts.GetValueOrDefault(id) + 1;
        queuedAttempts[id] = attempt;
        await Task.Delay(TimeSpan.FromSeconds(Math.Min(3 * Math.Pow(2, attempt - 1), 30)));
        await Dispatcher.UIThread.InvokeAsync(() =>
        {
            var p = chats.TryGetValue(key, out var chat) ? chat.Pending.FirstOrDefault(x => x.Id == id) : null;
            if (p is null) { queuedAttempts.Remove(id); return; }
            if (p.State == SendState.Queued) Retry(key, id);   // 已被重连时的 FlushQueued 拿去发了、发出去了：不管
        });
    }

    /// 连上了：把离线时排队的消息依次发出去
    void FlushQueued()
    {
        foreach (var (key, chat) in chats)
            foreach (var p in chat.Pending.Where(p => p.State == SendState.Queued).ToList()) Retry(key, p.Id);
    }

    /// 确认框上的按键：1 允许 / 2 总是允许 / esc 拒绝或中断 / enter 确认
    public async Task<bool> Press(string key, string button, string label)
    {
        try
        {
            await Api.Post("/api/key", new Dictionary<string, object> { ["key"] = button }, new Dictionary<string, string> { ["key"] = key });
            Flash(label);
            return true;
        }
        catch (Exception e) { Show(e); return false; }
    }

    /// 关闭会话：后台关掉它在 VS Code 里的标签页（终端里发 /exit），会话进「历史会话」（同 iOS 版 AppModel.close）
    public async Task<bool> CloseSession(string key)
    {
        try
        {
            var reply = await Api.Post("/api/close", new Dictionary<string, object>(), new Dictionary<string, string> { ["key"] = key });
            Flash(reply.Str("message") ?? L("已关闭会话"));
            return true;
        }
        catch (Exception e) { Show(e); return false; }
    }

    public async Task<bool> Answer(string key, ChatItem tool, List<Dictionary<string, object>> answers)
    {
        try
        {
            var reply = await Api.Post("/api/answer", new Dictionary<string, object> { ["answers"] = answers, ["toolId"] = tool.ToolId ?? "" },
                                       new Dictionary<string, string> { ["key"] = key });
            Flash(reply.Bool("submitted") == true ? L("已回答") : reply.Str("message") ?? L("已填入"));
            return true;
        }
        catch (Exception e) { Show(e); return false; }
    }

    /// 改电脑上的后台运行设置：某台开 / 关（按设备）、「支持后台运行」的提示不再提示（先在本机改，电脑没接住再改回来；同 iOS 版 setHosted）
    public async Task SetHosted(string? sourceId = null, bool? on = null, bool? tipOff = null, bool? closeEditor = null)
    {
        var before = (HostedTipOff, Sources);
        if (tipOff is bool off) HostedTipOff = off;
        if (sourceId is not null && on is bool turn) Sources = Sources.Select(s => s.Id == sourceId ? s with { Hosted = turn ? "on" : "off" } : s).ToList();
        var body = new Dictionary<string, object>();
        if (sourceId is not null) body["sourceId"] = sourceId;
        if (on is bool value) body["on"] = value;
        if (tipOff is bool hide) body["tipOff"] = hide;
        // 会话都在后台运行后自动关闭项目的 VS Code 窗口（设置 → 来源里的开关，见电脑端 editor_windows.py）
        if (closeEditor is bool close) body["closeEditor"] = close;
        try { await Api.Post("/api/hosted/settings", body); }
        catch (Exception e) { (HostedTipOff, Sources) = before; Show(e); }
    }

    /// 置顶 / 取消置顶：同标记，先在本机改（行马上挪过去），电脑没接住再改回来
    public async void SetPinned(string key, bool on)
    {
        var before = Pinned;
        Pinned = on ? [key, .. Pinned.Where(k => k != key)] : Pinned.Where(k => k != key).ToList();
        pendingFlags["pin|" + key] = (on, DateTime.UtcNow.AddSeconds(10));
        try { await Api.Post("/api/pin", new Dictionary<string, object> { ["key"] = key, ["pinned"] = on }); }
        catch (Exception e) { pendingFlags.Remove("pin|" + key); Pinned = before; Show(e); }
    }

    /// 标记 / 取消标记：先在本机改（星星立刻亮 / 灭），电脑没接住再改回来
    public async void SetMarked(string key, bool on)
    {
        var before = Marked;
        Marked = on ? [key, .. Marked.Where(k => k != key)] : Marked.Where(k => k != key).ToList();
        pendingFlags["mark|" + key] = (on, DateTime.UtcNow.AddSeconds(10));
        try { await Api.Post("/api/mark", new Dictionary<string, object> { ["key"] = key, ["marked"] = on }); }
        catch (Exception e) { pendingFlags.Remove("mark|" + key); Marked = before; Show(e); }
    }

    /// 刚在这里改、电脑还没确认的置顶 / 标记（"pin|会话" / "mark|会话" → 改成了什么、最多等到几点）。电脑每秒推状态，它还没处理完这次
    /// 请求时推来的是旧列表，照收的话这一行先挪上去、被挪回原位、过一会儿又挪上去（用户 11-13 在 iPhone 上看到列表画花，三端同样的写法）
    readonly Dictionary<string, (bool On, DateTime Until)> pendingFlags = [];

    List<string> ReconcileFlags(IEnumerable<string> incoming, string list)
    {
        var result = incoming.ToList();
        var now = DateTime.UtcNow;
        foreach (var (id, flag) in pendingFlags.ToList())
        {
            if (!id.StartsWith(list + "|")) continue;
            var key = id[(list.Length + 1)..];
            if (flag.Until < now || incoming.Contains(key) == flag.On) { pendingFlags.Remove(id); continue; }
            result = flag.On ? [key, .. result.Where(k => k != key)] : result.Where(k => k != key).ToList();
        }
        return result;
    }

    public async void SetMuted(string key, bool on)
    {
        try
        {
            await Api.Post("/api/mute", new Dictionary<string, object> { ["key"] = key, ["muted"] = on });
            var next = Muted.ToHashSet();
            if (on) next.Add(key); else next.Remove(key);
            Muted = next;
        }
        catch (Exception e) { Show(e); }
    }

    // MARK: 通知收件箱

    double InboxSeen => Prefs.Number("inboxSeen") ?? 0;

    public async Task RefreshInbox()
    {
        try
        {
            var reply = await Api.Get("/api/inbox", new Dictionary<string, string> { ["limit"] = "100", ["since"] = ((long)InboxSeen).ToString() });
            InboxUnread = reply.Arr("entries")?.Count ?? 0;
        }
        catch (Exception) { }
    }

    public void MarkInboxSeen(double latest)
    {
        if (latest > InboxSeen) Prefs.Set("inboxSeen", latest);
        InboxUnread = 0;
    }

    // MARK: 提示

    public void Flash(string text)
    {
        Toast = text;
        toastTimer ??= new DispatcherTimer { Interval = TimeSpan.FromSeconds(2.5) };
        toastTimer.Stop();
        toastTimer.Tick -= ClearToast;
        toastTimer.Tick += ClearToast;
        toastTimer.Start();
    }

    void ClearToast(object? sender, EventArgs e)
    {
        toastTimer?.Stop();
        Toast = null;
    }

    public void Show(Exception error) => Flash(error.Message);
}
