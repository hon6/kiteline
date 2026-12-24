import Foundation
import Observation

/// 一个会话的对话内容：Mac 推来的条目、翻页状态、还没回显的发送
@MainActor
final class ChatStore: KLObservable {
    let _klRegistrar = KLRegistrar.make()
    let key: String
    @Tracked private(set) var items: [String: ChatItem] = [:]
    /// 工具结果按工具调用 id 存，画工具那一步时一起显示
    @Tracked private(set) var results: [String: ChatItem] = [:]
    @Tracked var pending: [PendingSend] = []
    /// 收到过的用户消息（id + 时间；reset 后也留着）：重新加载历史时再来一遍的旧消息不拿去认回显
    private var seenUsers: Set<String> = []
    @Tracked var hasMore = true
    @Tracked var loading = false
    @Tracked var loaded = false
    /// 头一回读就没读到（启动时恢复出来的标签页，会话所在的电脑还没连上）：retrying = 隔一会儿自己再读（页面照样画骨架），
    /// failed = 试了几次都不行，页面上写明并给「重试」；不能留一片空白（12-02 用户遇到）
    @Tracked var retrying = false
    @Tracked var failed = false
    /// 用户点开过的折叠步骤组
    @Tracked var expanded: Set<String> = []
    /// 离开超过 10 分钟再回来：从这个时间之后的标「以下是新消息」
    @Tracked var newSince: Double?
    /// 刚点过「允许 / 拒绝」的那个确认：等 Mac 状态更新前别再弹出来
    @Tracked var answeredPrompt: String?
    /// 提问卡片上已经选了的（切出去再回来还在）
    @Tracked var answers: [String: [QuestionAnswer]] = [:]
    /// 长按消息选了「引用」：发的时候带在前面
    @Tracked var quote: String?
    /// 输入栏下面的「+」面板开着（点对话区收起）
    @Tracked var panelOpen = false
    /// 终端面板开着（在输入区的位置，见 TerminalPanel）
    @Tracked var terminalOpen = false
    /// 用语音发的消息（按转写文字对应），对话里画成语音条
    @Tracked var voices: [String: VoiceClip] = [:]
    /// 刚在手机上切过的权限模式：Claude Code 要等你下一句话才把新模式写进记录，在那之前按切过去的显示
    @Tracked var modeOverride: (mode: PermissionMode, baseline: String?)?
    /// 刚切的 Codex 权限模式（read-only / workspace / auto-review / full-access）：watcher 报出新模式之前按切过去的显示
    @Tracked var agentModeOverride: (mode: String, baseline: String?, send: String)?
    /// 关闭的会话页输入框下面那排选的权限模式、模型、思考等级、目标（ResumeChips）：发消息恢复会话时带上，发出后清掉
    @Tracked var resumeTune = ResumeTune()
    /// 刚在手机上换的模型：要等 Claude 下一次回复，用量里的模型才变，在那之前按换过去的显示（send 是发的那条 /model，发送失败就不算）
    @Tracked var modelOverride: (model: String, baseline: String?, send: String)?
    /// 刚在手机上发的 /effort（思考等级 / Ultracode）：Claude Code 执行了、记录里认出来之前按发过去的显示。
    /// Claude 在忙时 /effort 要等这一轮做完才执行；send 是发的那条消息，发送失败就不算
    @Tracked var effortOverride: (effort: String, baseline: String?, send: String)?
    @Tracked var ultracodeOverride: (on: Bool, baseline: Bool, send: String)?
    /// Mac 输入区里还没发的附图（粘贴、拖进来、选的）
    @Tracked var attachments: [ComposeAttachment] = []
    /// Mac 输入区上面的常用语展开着（每个会话各记各的：分屏时只展开点的那一块）
    @Tracked var quickRepliesShown = false
    /// 目标面板开着（输入框下面的「目标」、目标条、会话菜单都能打开，对话页统一弹）
    @Tracked var goalSheet = false
    /// iPhone 对话页输入框下面的选项浮层在（竖屏）：目标在浮层里开，不再弹面板
    @Tracked var chipHostActive = false
    /// 刚在这台设备上调过排队消息（上移 / 下移 / 改 / 删）：电脑的新队列传回来之前按调过的显示，别让列表跳回去
    @Tracked var queueDraft: (items: [QueuedItem], at: Date)?
    /// 排队列表收起了
    @Tracked var queueCollapsed = false
    /// 电脑说已经不在它队列里的（交给 Claude 了 / 在别处删了，/api/queue 回 gone）：这台设备手里的队列可能还没跟上，
    /// 先不显示这几条，免得删也删不掉、强插也插不进（12-01）。2 分钟后作废，以电脑传来的为准
    @Tracked var queueGone: [String: Date] = [:]
    @Tracked private(set) var revision = 0
    /// 正在生成的那一块（电脑推的 live，见 watcher 的 LiveTap）：画在对话最后、一个字一个字长出来。
    /// 对话记录要等一整块说完才写，以前长回复要等很久才一下子出来，终端里却早就逐字出了（11-24）
    @Tracked private(set) var live: ChatItem?
    private var liveN = 0
    /// 说完了、还在等记录的几块（id = live~块）：Claude Code 攒一批才把记录写下去，11-29 实测比「说完了」晚 8 秒多，
    /// 以前 3 秒就撤，这句话显示出来又消失、过一会儿才跟着后面的工具一起出来。记录里同样的文字到了再撤，最多留 60 秒
    @Tracked private(set) var held: [ChatItem] = []
    /// 记录里已经有了的块：电脑隔一会儿补发的整段别再把它画出来
    private var doneBlocks: Set<String> = []

    /// 输入框上方排队列表的一行：电脑队列里的（能改）或这台设备刚发、还没在队列里出现的
    struct QueueRow: Identifiable, Hashable {
        var id: String
        var text: String
        /// 能上移、下移、编辑、删除（电脑队列里的）；否则只能强插
        var editable: Bool
        /// 还在发往电脑的路上（发的时候 Claude 正忙，先列在这里）：还不能强插
        var sending = false
        var paused = false
    }

    /// 排队列表：电脑给了队列就按它（加上刚发、还没出现在里面的）；老版本（没有队列）列这台设备记下的排队消息
    func queueRows(_ session: SessionInfo?) -> [QueueRow] {
        let now = Date()
        let gone = Set(queueGone.filter { now.timeIntervalSince($0.value) < 120 }.keys)
        let mine = pending.filter { $0.inQueueStrip && !gone.contains($0.qid ?? $0.id) }
        // 纯图片还在上传时文字是空的，这一行只剩个转圈：写上「[图片]」
        func label(_ p: PendingSend) -> String { p.text.isEmpty && !p.previews.isEmpty ? L("[图片]") : p.text }
        guard let session, var queue = session.queue else {
            return mine.map { QueueRow(id: $0.qid ?? $0.id, text: label($0), editable: false, sending: $0.state == .sending) }
        }
        if let draft = queueDraft, now.timeIntervalSince(draft.at) < 4 { queue = draft.items }
        queue.removeAll { gone.contains($0.id) }
        let known = Set(queue.map(\.id))
        return queue.map { QueueRow(id: $0.id, text: $0.text, editable: true, paused: $0.paused == true) }
            + mine.filter { !$0.seen && !known.contains($0.qid ?? "") }
                .map { QueueRow(id: $0.qid ?? $0.id, text: label($0), editable: false, sending: $0.state == .sending) }
    }

    init(key: String) { self.key = key }

    func add(_ new: [ChatItem]) {
        guard !new.isEmpty else { return }
        markBases()
        var users: [ChatItem] = []
        var goalNoted = false
        for item in new {
            if item.t == "result", let toolId = item.toolId { results[toolId] = item }
            if item.t == "user", seenUsers.insert("\(item.id)|\(item.ts ?? 0)").inserted { users.append(item) }
            if item.t == "event", item.goal != nil { goalNoted = true }
            items[item.id] = item
        }
        placeQueued(new)
        if !users.isEmpty, !pending.isEmpty { settle(users) }
        if !held.isEmpty { held = LiveHold.settle(held, new) }
        // 记录先到、clear 还没来（Claude Code 说完最后一块时两者几乎同时）：正在长的那块也撤，不然同一段话出现两遍（11-30）
        if let current = live, LiveHold.recorded(current, in: new) {
            if let block = current.detail { doneBlocks.insert(block) }
            live = nil
        }
        // 发的 /goal：对话里出了「已设定目标」这类提示就算到了（Codex 的目标不当成一句话回显）
        if goalNoted { pending.removeAll { !$0.isFailed && $0.text.hasPrefix("/goal") } }
        revision += 1
    }

    /// Claude 忙时插进来的话（记录里是 queued_command，watcher 标 queued）：时间是你发出的时刻，记录里却写在 Claude 读到它的位置。
    /// 按时间排会跳到它读到之前做的那些步骤上面（一条命令跑了几分钟，你的话就插回几分钟前）。挪到记录里它前面那一行之后，
    /// 和 Claude 读到它的先后一致（12-01 反馈：连续发时内容在我发的消息上面一直更新）
    private func placeQueued(_ new: [ChatItem]) {
        for item in new where item.t == "user" && item.queued == true && !item.id.hasPrefix("o") {
            guard let ts = item.ts else { continue }
            let before = items.values.lazy.filter { !$0.id.hasPrefix("o") && $0.offset < item.offset }.compactMap(\.ts).max()
            if let before, before > ts { items[item.id]?.ts = before }
        }
    }

    /// 电脑推来的 live 事件：text 是整段（新的一块、或隔一会儿补一次），append 是接在后面的（n 接不上就等下一次整段）
    func applyLive(_ event: LiveEvent) {
        if event.clear == true {
            if let current = live { hold(current) }
            return
        }
        guard let block = event.id, let kind = event.kind, let n = event.n, !doneBlocks.contains(block) else { return }
        if let text = event.text {
            // 换了一块（中间没收到 clear）：上一块也留着等记录
            if let current = live, current.detail != block { hold(current) }
            // 排在已有内容后面：用电脑上这一块开始的时刻（和记录同一个钟），不早于已有的最后一条
            let last = (items.values.compactMap(\.ts) + held.compactMap(\.ts)).max() ?? 0
            let ts = live?.detail == block ? live?.ts : max(event.at ?? 0, last + 1)
            live = ChatItem(t: kind, id: "live", ts: ts, text: text, detail: block)
        } else if let append = event.append, var current = live, current.detail == block, n == liveN + 1 {
            current.text = (current.text ?? "") + append
            live = current
        } else {
            return
        }
        liveN = n
    }

    private func hold(_ item: ChatItem) {
        live = nil
        guard !(item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        // 记录里已经有这段了（记录比 clear 先到）：不用再留，留着就是重复的一条、要等 60 秒才消失
        if LiveHold.recorded(item, in: Array(items.values)) { return }
        var copy = item
        copy.id = "live~" + (item.detail ?? "")
        held.append(copy)
        let id = copy.id
        Task { @MainActor [weak self] in
            try? await Task.sleep(seconds: 60)
            self?.held.removeAll { $0.id == id }
        }
    }

    func reset() {
        items = [:]
        live = nil
        held = []
        doneBlocks = []
        results = [:]
        hasMore = true
        loaded = false
        retrying = false
        failed = false
        revision += 1
    }

    /// 发出去的消息在对话记录里回显了，撤掉本地的「发送中」。
    /// 只认这条发出之后才有的用户消息（电脑和手机的钟可能差一点，放宽两分钟）：以前只比文字，网络不好重连、重新加载历史时，
    /// 早先发过的同样的话（「继续」「好的」）被当成回显，还没送到的这条就被悄悄撤掉、也不再重发（11-20 反馈「消息没了」）
    /// 一条回显只撤一条（最早发的那条），用过的记下来、再对一遍时不再拿它撤别的。
    /// 以前一条回显能撤掉所有对得上的：纯图片的文字是空的、只看回显带不带图，第一张图一回显，
    /// 还在上传、还在排队的别的图片也跟着没了，排队列表上少了一条（12-01 反馈：连发两张图，强插第一张后第二张对不上了）
    private var echoed: Set<String> = []

    private func settle(_ users: [ChatItem]) {
        var settled: Set<String> = []
        for u in users.sorted(by: { ($0.ts ?? 0) < ($1.ts ?? 0) }) where !echoed.contains(u.id) {
            let match = pending.filter { p in
                if case .failed = p.state { return false }
                if p.voice != nil, p.text.isEmpty { return false }   // 语音还没转写完，认不出是哪条
                guard !settled.contains(p.id), isAfterSend(u, p) else { return false }
                let head = String(p.text.prefix(24))
                return head.isEmpty ? !(u.images ?? []).isEmpty : (u.text ?? "").contains(head)
            }.min { $0.at < $1.at }
            if let match {
                settled.insert(match.id)
                echoed.insert(u.id)
            }
        }
        if !settled.isEmpty { pending.removeAll { settled.contains($0.id) } }
    }

    /// 发出时对话里已有的最后一行位置：回显一定在它后面。
    /// 以前只比时间（记录里的时间 ≥ 发的时刻 − 2 分钟），电脑和手机的钟差过两分钟就永远认不出回显：
    /// 12-05 开发虚拟机的钟慢了 12 分多，每条消息都是一条「发送中」占位加一条真实记录，画了两遍（用户：消息发出去两遍）
    private var baseOffset: [String: Int] = [:]

    private func markBases() {
        let missing = pending.filter { baseOffset[$0.id] == nil }
        guard !missing.isEmpty else { return }
        let top = items.values.map(\.offset).max() ?? 0
        for p in missing { baseOffset[p.id] = top }
        let live = Set(pending.map(\.id))
        baseOffset = baseOffset.filter { live.contains($0.key) }
    }

    /// 这行用户消息是不是发出之后才有的：能比位置就比位置（不受两台电脑钟差影响），比不了（位置是 0 的来源）才比时间
    private func isAfterSend(_ u: ChatItem, _ p: PendingSend) -> Bool {
        if u.offset > 0, let base = baseOffset[p.id], base > 0 { return u.offset > base }
        return (u.ts ?? .infinity) >= p.at - 120_000
    }

    /// 语音的转写刚回来：回显可能已经先到了，再对一遍
    func settleAgain() {
        markBases()
        let users = items.values.filter { $0.t == "user" }
        if !users.isEmpty { settle(Array(users)) }
    }

    /// 这条发送失败了（还留着「轻点重新发送」）
    func sendFailed(_ id: String) -> Bool { pending.contains { $0.id == id && $0.isFailed } }

    func update(_ id: String, _ change: (inout PendingSend) -> Void) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        change(&pending[index])
    }

    /// 往前翻页的位置
    var oldestOffset: Int? { items.values.filter { !$0.id.hasPrefix("o") }.map(\.offset).min() }
    var oldestTs: Double? { items.values.compactMap(\.ts).min() }
    /// 手里记录里最新的一行（Claude 发的图 o… 不算）：拉最新一页时用来判断接不接得上
    var newestOffset: Int? { items.values.filter { !$0.id.hasPrefix("o") && $0.offset > 0 }.map(\.offset).max() }

    /// 手里的旧内容和最新一页之间缺了一段、补不齐：丢掉 offset 之前的，往上翻从这里接着取。
    /// 不丢的话往上翻是从旧内容最早那条再往前取，中间那段永远看不到（12-06 反馈：手机上缺了好几个小时的回复）
    func dropBefore(_ offset: Int) {
        let kept = items.filter { $0.key.hasPrefix("o") || $0.value.offset >= offset }
        let floor = kept.values.filter { !$0.id.hasPrefix("o") }.compactMap(\.ts).min() ?? 0
        items = kept.filter { !$0.key.hasPrefix("o") || ($0.value.ts ?? 0) >= floor }
        hasMore = true
        revision += 1
    }

    /// 本轮从哪开始算（最后一条用户消息的时间，和 Claude Code 计时一致）
    var turnStart: Double? { items.values.filter { $0.t == "user" }.compactMap(\.ts).max() }

    /// 最新一次任务清单
    var todos: [JSONValue] {
        items.values.filter { $0.t == "tool" && $0.name == "TodoWrite" }.max(by: ChatItem.ordered)?.input?["todos"]?.array ?? []
    }

    var openTool: ChatItem? { ChatLayout.openTool(items, results) }

    func rows(session: SessionInfo?) -> [ChatRow] { rows(activity: session?.activity) }

    /// 行只跟会话在忙 / 等确认 / 空闲有关（步骤卡片转圈、最后一组步骤折不折叠）
    func rows(activity: String?) -> [ChatRow] {
        var items = items
        if let live { items[live.id] = live }
        for item in held { items[item.id] = item }
        return ChatLayout.build(items: items, results: results, pending: pending, activity: activity, expanded: expanded, newSince: newSince, baseOffset: baseOffset)
    }
}

/// 说完了、还在等记录的几块什么时候撤（见 ChatStore.held）
enum LiveHold {
    /// 这块文字记录里已经有了：同样开头、时间不早于这块开始前两分钟（防止撞上以前说过的同一句话）
    static func recorded(_ item: ChatItem, in list: [ChatItem]) -> Bool {
        guard item.t == "text" else { return false }
        let head = String((item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !head.isEmpty else { return false }
        let since = (item.ts ?? 0) - 120_000
        return list.contains { $0.t == "text" && ($0.ts ?? .infinity) >= since
            && ($0.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(head) }
    }

    /// 记录里出现同样开头的文字就算到了；记录按顺序写，后面那块到了，它前面留着的（思考等）也一起撤。
    /// 最前面留着的思考：记录里的思考常常没有文字（对不上），来了思考 / 文字 / 工具就撤
    static func settle(_ held: [ChatItem], _ new: [ChatItem]) -> [ChatItem] {
        let texts = new.filter { $0.t == "text" }.map { ($0.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        var cut = -1
        for (index, item) in held.enumerated() where item.t == "text" {
            let head = String((item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
            if texts.contains(where: { $0.hasPrefix(head) }) { cut = index }
        }
        var rest = Array(held.dropFirst(cut + 1))
        if new.contains(where: { $0.t == "text" || $0.t == "thinking" || $0.t == "tool" }) {
            while rest.first?.t == "thinking" { rest.removeFirst() }
        }
        return rest
    }
}

/// 电脑推来的正在生成的文字（见 ChatStore.applyLive）
struct LiveEvent: Decodable {
    var key: String
    var id: String?
    var kind: String?
    var n: Int?
    var text: String?
    var append: String?
    var at: Double?
    var clear: Bool?
}

/// 发过的一段语音：Mac 上存着录音，按 id 取回来放
struct VoiceClip: Hashable {
    var id: String
    var duration: Double
}

/// 提问卡片上一题的回答
struct QuestionAnswer: Hashable {
    var picked: Set<String> = []
    var other = ""
}
