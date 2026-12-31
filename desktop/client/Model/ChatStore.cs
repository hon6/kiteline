using System.Text.Json.Nodes;
using CommunityToolkit.Mvvm.ComponentModel;

namespace Kiteline.Model;

/// 一个会话的对话内容：后台推来的条目、翻页状态、还没回显的发送（同 iOS 版 ChatStore）
public sealed partial class ChatStore : ObservableObject
{
    public string Key { get; }
    readonly Dictionary<string, ChatItem> items = new();
    /// 工具结果按工具调用 id 存，画工具那一步时一起显示
    readonly Dictionary<string, ChatItem> results = new();
    public IReadOnlyDictionary<string, ChatItem> Items => items;
    public IReadOnlyDictionary<string, ChatItem> Results => results;

    List<PendingSend> pending = [];
    public IReadOnlyList<PendingSend> Pending => pending;

    [ObservableProperty] bool hasMore = true;
    [ObservableProperty] bool loading;
    [ObservableProperty] bool loaded;
    /// 这一次读是「已经有内容了，再取一遍最新的」（切回这套分屏、断线重连）：不转圈，内容没变页面就不动
    public bool Quiet;
    /// 头一回读就没读到（启动时恢复出来的标签页，会话所在的电脑还没连上）：Retrying = 隔一会儿自己再读（页面照样画骨架），
    /// Failed = 试了几次都不行，页面上写明并给「重试」；不能留一片空白（12-02，同 Mac）
    [ObservableProperty] bool retrying;
    [ObservableProperty] bool failed;
    /// 每次内容变了加一：对话页看它重排
    [ObservableProperty] int revision;

    /// 用户点开过的折叠步骤组
    public HashSet<string> Expanded { get; } = [];
    /// 离开超过 10 分钟再回来：从这个时间之后的标「以下是新消息」
    public double? NewSince { get; set; }
    /// 刚点过「允许 / 拒绝」的那个确认：等后台状态更新前别再弹出来
    public string? AnsweredPrompt { get; set; }
    /// 提问卡片上已经选了的（切出去再回来还在）
    public Dictionary<string, List<QuestionAnswer>> Answers { get; } = new();
    /// 引用：发的时候带在前面
    [ObservableProperty] string? quote;
    /// 用语音发的消息（按转写文字对应），对话里画成语音条
    public Dictionary<string, VoiceClip> Voices { get; } = new();
    /// 输入区里还没发的附图
    public List<ComposeAttachment> Attachments { get; } = [];
    /// 输入区上面的常用语展开着（每个会话各记各的）
    [ObservableProperty] bool quickRepliesShown;
    /// 终端面板开着（在输入区的位置，见 Terminal/TerminalPanel）
    [ObservableProperty] bool terminalOpen;
    /// 刚切过的权限模式、换过的模型、发过的 /effort：后台记录里认出来之前按切过去的显示（同 iOS 版）
    public (string Mode, string? Baseline)? ModeOverride { get; set; }
    /// 刚切的 Codex 权限模式（read-only / workspace / auto-review / full-access）：后台报出新模式之前按切过去的显示
    public (string Mode, string? Baseline)? AgentModeOverride { get; set; }
    /// 关闭的会话页输入框下面那排选的启动设置（ResumeChips）：发消息恢复会话时带上，发出后清掉
    public ResumeTune ResumeTune { get; set; } = new();
    public string? ResumeAgent { get; set; }
    public AgentOptions? ResumeOptions { get; set; }
    public (string Model, string? Baseline, string Send)? ModelOverride { get; set; }
    public (string Effort, string? Baseline, string Send)? EffortOverride { get; set; }
    public (bool On, bool Baseline, string Send)? UltracodeOverride { get; set; }

    public ChatStore(string key) => Key = key;

    /// 正在生成的那一块（电脑推的 live，见 watcher 的 LiveTap）：画在对话最后、一个字一个字长出来（同 iOS 版）。
    /// 对话记录要等一整块说完才写，以前长回复要等很久才一下子出来，终端里却早就逐字出了（11-24）
    ChatItem? live;
    string liveBlock = "", liveText = "";
    double liveTs;
    int liveN;
    /// 说完了、还在等记录的几块（id = live~块）：Claude Code 攒一批才把记录写下去，11-29 实测比「说完了」晚 8 秒多，
    /// 以前 3 秒就撤，这句话显示出来又消失、过一会儿才跟着后面的工具一起出来。记录里同样的文字到了再撤，最多留 60 秒（同 iOS 版）
    List<ChatItem> held = [];
    /// 记录里已经有了的块：电脑隔一会儿补发的整段别再把它画出来
    readonly HashSet<string> doneBlocks = [];

    /// 电脑推来的 live 事件：text 是整段（新的一块、或隔一会儿补一次），append 是接在后面的（n 接不上就等下一次整段）
    public void ApplyLive(JsonNode json)
    {
        if (json.Bool("clear") == true)
        {
            if (live is not null) { Hold(live); Revision++; }
            return;
        }
        if (json.Str("id") is not string id || json.Str("kind") is not string kind || json.Int("n") is not int n || doneBlocks.Contains(id)) return;
        if (json.Str("text") is string text)
        {
            // 换了一块（中间没收到 clear）：上一块也留着等记录
            if (live is not null && liveBlock != id) Hold(live);
            // 排在已有内容后面：用电脑上这一块开始的时刻（和记录同一个钟），不早于已有的最后一条
            if (live is null || liveBlock != id)
                liveTs = Math.Max(json.Num("at") ?? 0, items.Values.Concat(held).Select(i => i.Ts ?? 0).DefaultIfEmpty(0).Max() + 1);
            liveText = text;
        }
        else if (json.Str("append") is string append && live is not null && liveBlock == id && n == liveN + 1)
            liveText += append;
        else
            return;
        liveBlock = id;
        liveN = n;
        live = ChatItem.Parse(new JsonObject { ["t"] = kind, ["id"] = "live", ["ts"] = liveTs, ["text"] = liveText, ["detail"] = id });
        Revision++;
    }

    public void Add(IEnumerable<ChatItem> incoming)
    {
        MarkBases();
        var users = new List<ChatItem>();
        var any = false;
        var changed = false;
        var goalNoted = false;
        foreach (var item in incoming)
        {
            any = true;
            if (!changed && !(items.TryGetValue(item.Id, out var had) && had.Equals(item))) changed = true;
            if (item.T == "result" && item.ToolId is string toolId) results[toolId] = item;
            if (item.T == "user" && seenUsers.Add($"{item.Id}|{item.Ts ?? 0}")) users.Add(item);
            if (item.T == "event" && item.Goal is not null) goalNoted = true;
            items[item.Id] = item;
        }
        if (!any) return;
        // 重新读回来的还是原来那些（切回这套分屏、断线重连时的刷新）：什么都没变，别让页面白排一遍
        if (!changed && users.Count == 0 && live is null && held.Count == 0 && !goalNoted) return;
        PlaceQueued(incoming);
        if (users.Count > 0 && pending.Count > 0) Settle(users);
        if (held.Count > 0) held = SettleHeld(held, incoming.ToList());
        // 记录先到、clear 还没来（Claude Code 说完最后一块时两者几乎同时）：正在长的那块也撤，不然同一段话出现两遍（11-30 反馈，同 iOS 版）
        if (live is not null && Recorded(live, incoming))
        {
            if (live.Detail is string block) doneBlocks.Add(block);
            live = null;
        }
        // 发的 /goal：对话里出了「已设定目标」这类提示就算到了（Codex 的目标不当成一句话回显）
        if (goalNoted) pending = pending.Where(p => p.IsFailed || !p.Text.StartsWith("/goal")).ToList();
        Revision++;
    }

    /// Claude 忙时插进来的话（记录里是 queued_command，watcher 标 queued）：时间是你发出的时刻，记录里却写在 Claude 读到它的位置。
    /// 按时间排会跳到它读到之前做的那些步骤上面；挪到记录里它前面那一行之后，和 Claude 读到它的先后一致（12-01 反馈，同 iOS placeQueued）
    void PlaceQueued(IEnumerable<ChatItem> incoming)
    {
        foreach (var item in incoming)
        {
            if (item.T != "user" || item.Queued != true || item.Id.StartsWith('o') || item.Ts is not double ts) continue;
            var before = items.Values.Where(i => !i.Id.StartsWith('o') && i.Offset < item.Offset && i.Ts is not null).Select(i => i.Ts!.Value)
                .DefaultIfEmpty(double.MinValue).Max();
            if (before > ts) item.Ts = before;
        }
    }

    void Hold(ChatItem item)
    {
        live = null;
        if (string.IsNullOrWhiteSpace(item.Text)) return;
        // 记录里已经有这段了（记录比 clear 先到）：不用再留，留着就是重复的一条、要等 60 秒才消失
        if (Recorded(item, items.Values)) return;
        var id = "live~" + (item.Detail ?? "");
        held.Add(ChatItem.Parse(new JsonObject { ["t"] = item.T, ["id"] = id, ["ts"] = item.Ts, ["text"] = item.Text, ["detail"] = item.Detail }));
        Avalonia.Threading.DispatcherTimer.RunOnce(() =>
        {
            if (held.RemoveAll(h => h.Id == id) > 0) Revision++;
        }, TimeSpan.FromSeconds(60));
    }

    /// 记录里出现同样开头的文字就算到了；记录按顺序写，后面那块到了，它前面留着的（思考等）也一起撤。
    /// 最前面留着的思考：记录里的思考常常没有文字（对不上），来了思考 / 文字 / 工具就撤
    /// 这块文字记录里已经有了：同样开头、时间不早于这块开始前两分钟（防止撞上以前说过的同一句话）
    internal static bool Recorded(ChatItem item, IEnumerable<ChatItem> list)
    {
        if (item.T != "text") return false;
        var trimmed = (item.Text ?? "").Trim();
        if (trimmed.Length == 0) return false;
        var head = trimmed.Length > 40 ? trimmed[..40] : trimmed;
        var since = (item.Ts ?? 0) - 120_000;
        return list.Any(i => i.T == "text" && (i.Ts ?? double.MaxValue) >= since && (i.Text ?? "").Trim().StartsWith(head, StringComparison.Ordinal));
    }

    internal static List<ChatItem> SettleHeld(List<ChatItem> held, List<ChatItem> incoming)
    {
        var texts = incoming.Where(i => i.T == "text").Select(i => (i.Text ?? "").Trim()).ToList();
        var cut = -1;
        for (var index = 0; index < held.Count; index++)
        {
            if (held[index].T != "text") continue;
            var trimmed = (held[index].Text ?? "").Trim();
            var head = trimmed.Length > 40 ? trimmed[..40] : trimmed;
            if (texts.Any(t => t.StartsWith(head, StringComparison.Ordinal))) cut = index;
        }
        var rest = held.Skip(cut + 1).ToList();
        if (incoming.Any(i => i.T is "text" or "thinking" or "tool"))
            while (rest.Count > 0 && rest[0].T == "thinking") rest.RemoveAt(0);
        return rest;
    }

    public void Reset()
    {
        live = null;
        held = [];
        doneBlocks.Clear();
        items.Clear();
        results.Clear();
        HasMore = true;
        Loaded = false;
        Retrying = false;
        Failed = false;
        Revision++;
    }

    /// 收到过的用户消息（id + 时间；Reset 后也留着）：重新加载历史时再来一遍的旧消息不拿去认回显
    readonly HashSet<string> seenUsers = new();

    /// 发出去的消息在对话记录里回显了，撤掉本地的「发送中」。
    /// 只认这条发出之后才有的用户消息（两边的钟可能差一点，放宽两分钟）：以前只比文字，重连、重新加载历史时早先发过的同样的话
    /// （「继续」「好的」）被当成回显，还没送到的这条就被悄悄撤掉、也不再重发（11-20 反馈，同 iOS）
    /// 一条回显只撤一条（最早发的那条），用过的记下来、再对一遍时不再拿它撤别的。以前一条回显能撤掉所有对得上的：
    /// 纯图片的文字是空的、只看回显带不带图，第一张图一回显，还在上传、还在排队的别的图片也跟着没了（12-01 反馈，同 iOS）
    readonly HashSet<string> echoed = new();

    void Settle(List<ChatItem> users)
    {
        var settled = new HashSet<string>();
        foreach (var u in users.OrderBy(u => u.Ts ?? 0).Where(u => !echoed.Contains(u.Id)))
        {
            var match = pending.Where(p =>
            {
                if (p.IsFailed || settled.Contains(p.Id)) return false;
                if (p.Voice is not null && p.Text.Length == 0) return false;   // 语音还没转写完，认不出是哪条
                if (!IsAfterSend(u, p)) return false;
                var head = p.Text.Length > 24 ? p.Text[..24] : p.Text;
                return head.Length == 0 ? (u.Images?.Count ?? 0) > 0 : (u.Text ?? "").Contains(head);
            }).OrderBy(p => p.At).FirstOrDefault();
            if (match is null) continue;
            settled.Add(match.Id);
            echoed.Add(u.Id);
        }
        if (settled.Count == 0) return;
        pending = pending.Where(p => !settled.Contains(p.Id)).ToList();
        Revision++;
    }

    /// 发出时对话里已有的最后一行位置：回显一定在它后面。以前只比时间（记录里的时间 ≥ 发的时刻 − 2 分钟），
    /// 两台电脑的钟差过两分钟就永远认不出回显：12-05 开发虚拟机的钟慢了 12 分多，每条消息一条「发送中」加一条真实记录，画了两遍（同 iOS）
    readonly Dictionary<string, long> baseOffset = new();

    void MarkBases()
    {
        if (pending.All(p => baseOffset.ContainsKey(p.Id)))
        {
            return;
        }
        var top = items.Values.Select(i => i.Offset).DefaultIfEmpty(0).Max();
        foreach (var p in pending) baseOffset.TryAdd(p.Id, top);
        foreach (var key in baseOffset.Keys.Where(k => pending.All(p => p.Id != k)).ToList()) baseOffset.Remove(key);
    }

    /// 能比位置就比位置（不受钟差影响），比不了（位置是 0 的来源）才比时间
    bool IsAfterSend(ChatItem u, PendingSend p)
    {
        if (u.Offset > 0 && baseOffset.TryGetValue(p.Id, out var b) && b > 0) return u.Offset > b;
        return (u.Ts ?? double.MaxValue) >= p.At - 120_000;
    }

    /// 语音的转写刚回来：回显可能已经先到了，再对一遍
    public void SettleAgain()
    {
        MarkBases();
        var users = items.Values.Where(i => i.T == "user").ToList();
        if (users.Count > 0) Settle(users);
    }

    public void AddPending(PendingSend p)
    {
        pending = [.. pending, p];
        Revision++;
    }

    public void RemovePending(Func<PendingSend, bool> match)
    {
        var next = pending.Where(p => !match(p)).ToList();
        if (next.Count == pending.Count) return;
        pending = next;
        Revision++;
    }

    public void Update(string id, Func<PendingSend, PendingSend> change)
    {
        var index = pending.FindIndex(p => p.Id == id);
        if (index < 0) return;
        var next = pending.ToList();
        next[index] = change(next[index]);
        pending = next;
        Revision++;
    }

    public void Touch() => Revision++;

    /// 刚在这台设备上调过排队消息（上移 / 下移 / 改 / 删）：电脑的新队列传回来之前按调过的显示，别让列表跳回去
    public (List<QueuedItem> Items, DateTime At)? QueueDraft { get; set; }
    /// 排队列表收起了
    public bool QueueCollapsed { get; set; }

    /// 电脑说已经不在它队列里的（/api/queue 回 gone）：这台设备手里的队列还没跟上时先不显示，2 分钟后作废（同 iOS queueGone）
    readonly Dictionary<string, DateTime> queueGone = new();

    public void MarkQueueGone(string qid)
    {
        var now = DateTime.Now;
        foreach (var k in queueGone.Where(g => now - g.Value >= TimeSpan.FromMinutes(2)).Select(g => g.Key).ToList()) queueGone.Remove(k);
        queueGone[qid] = now;
    }

    /// 输入框上方排队列表的一行：电脑队列里的（Editable，能上移、下移、编辑、删除）或这台设备刚发、还没在队列里出现的（只能强插）
    /// Sending：还在发往电脑的路上（发的时候 Claude 正忙，先列在这里），还不能强插
    public sealed record QueueRow(string Id, string Text, bool Editable, bool Sending = false, bool Paused = false);

    /// 排队列表：电脑给了队列就按它（加上刚发、还没出现在里面的）；老版本（没有队列）列这台设备记下的排队消息（同 iOS）
    public List<QueueRow> QueueRows(SessionInfo? session)
    {
        var now = DateTime.Now;
        var gone = queueGone.Where(g => now - g.Value < TimeSpan.FromMinutes(2)).Select(g => g.Key).ToHashSet();
        var mine = pending.Where(p => p.InQueueStrip && !gone.Contains(p.Qid ?? p.Id)).ToList();
        // 纯图片还在上传时文字是空的，这一行只剩个转圈：写上「[图片]」
        static string Label(PendingSend p) => p.Text.Length == 0 && p.Previews.Count > 0 ? Lang.L("[图片]") : p.Text;
        if (session?.Queue is not { } queue) return mine.Select(p => new QueueRow(p.Qid ?? p.Id, Label(p), false, p.State == SendState.Sending)).ToList();
        if (QueueDraft is { } draft && now - draft.At < TimeSpan.FromSeconds(4)) queue = draft.Items;
        queue = queue.Where(q => !gone.Contains(q.Id)).ToList();
        var known = queue.Select(q => q.Id).ToHashSet();
        return queue.Select(q => new QueueRow(q.Id, q.Text, true, Paused: q.Paused))
            .Concat(mine.Where(p => !p.Seen && !known.Contains(p.Qid ?? "")).Select(p => new QueueRow(p.Qid ?? p.Id, Label(p), false, p.State == SendState.Sending))).ToList();
    }

    /// 往前翻页的位置
    public long? OldestOffset => items.Values.Where(i => !i.Id.StartsWith('o')).Select(i => (long?)i.Offset).Min();
    public double? OldestTs => items.Values.Select(i => i.Ts).Where(t => t is not null).Min();
    /// 手里记录里最新的一行（Claude 发的图 o… 不算）：拉最新一页时用来判断接不接得上（同 iOS newestOffset）
    public long? NewestOffset => items.Values.Where(i => !i.Id.StartsWith('o') && i.Offset > 0).Select(i => (long?)i.Offset).Max();

    /// 旧内容和最新一页之间缺了一段、补不齐：丢掉 offset 之前的，往上翻从这里接着取。
    /// 不丢的话往上翻是从旧内容最早那条再往前取，中间那段永远看不到（12-06 反馈：缺了好几个小时的回复，同 iOS）
    public void DropBefore(long offset)
    {
        foreach (var id in items.Where(p => !p.Key.StartsWith('o') && p.Value.Offset < offset).Select(p => p.Key).ToList()) items.Remove(id);
        var floor = items.Values.Where(i => !i.Id.StartsWith('o')).Select(i => i.Ts).Where(t => t is not null).Min() ?? 0;
        foreach (var id in items.Where(p => p.Key.StartsWith('o') && (p.Value.Ts ?? 0) < floor).Select(p => p.Key).ToList()) items.Remove(id);
        HasMore = true;
        Revision++;
    }

    /// 本轮从哪开始算（最后一条用户消息的时间）
    public double? TurnStart => items.Values.Where(i => i.T == "user").Select(i => i.Ts).Where(t => t is not null).Max();

    /// 最新一次任务清单
    public List<JsonNode> Todos
    {
        get
        {
            ChatItem? last = null;
            foreach (var i in items.Values)
                if (i.T == "tool" && i.Name == "TodoWrite" && (last is null || ChatItem.Compare(i, last) > 0)) last = i;
            return last?.Input.Arr("todos").Items().ToList() ?? [];
        }
    }

    public ChatItem? OpenTool => ChatLayout.OpenTool(items, results);

    /// 行只跟会话在忙 / 等确认 / 空闲有关
    public List<ChatRow> Rows(string? activity)
    {
        if (live is null && held.Count == 0) return ChatLayout.Build(items, results, pending, activity, Expanded, NewSince, baseOffset);
        var all = new Dictionary<string, ChatItem>(items);
        foreach (var item in held) all[item.Id] = item;
        if (live is not null) all[live.Id] = live;
        return ChatLayout.Build(all, results, pending, activity, Expanded, NewSince, baseOffset);
    }
}

/// 发过的一段语音：后台存着录音，按 id 取回来放
public sealed record VoiceClip(string Id, double Duration);

/// 提问卡片上一题的回答
public sealed class QuestionAnswer
{
    public HashSet<string> Picked { get; } = [];
    public string Other { get; set; } = "";
}

/// 输入区里的一张附图
public sealed record ComposeAttachment(string Id, string Name, byte[] Data, byte[] Preview);
