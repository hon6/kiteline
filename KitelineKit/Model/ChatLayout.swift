import Foundation

/// 一步（思考 / 工具调用 / 单独的工具结果）的状态：转圈、等确认、成功、出错
enum StepState: Hashable { case none, running, waiting, ok, failed }

struct Step: Identifiable, Hashable {
    var item: ChatItem
    var result: ChatItem?
    var state: StepState
    var id: String { item.id }
}

/// 发出去、还没在对话记录里回显的消息
struct PendingSend: Identifiable, Hashable {
    /// unconfirmed：空闲的会话发出去好一会儿，Claude 没动、对话里也没出现这条（多半没提交上）
    /// later：Claude 正在做这一轮，消息排在当前这一步（正在跑的工具）做完后读到；工具跑得久时要等很久才回显，不能按时撤掉
    enum State: Hashable { case sending, sent, filled, queued, failed(String), unconfirmed, later }
    let id: String
    var text: String
    var previews: [Data]
    var payload: [[String: String]]
    /// 发出去的原图（看大图用）
    var fullImages: [Data] { payload.compactMap { $0["data"].flatMap { Data(base64Encoded: $0) } } }
    /// 跟着发的文件（PDF、Excel……）：显示用的名字、大小，和要传给电脑的 [{name, data(base64)}]
    var files: [PendingFile] = []
    var filePayload: [[String: String]] = []
    var state: State = .sending
    var override = false
    /// 语音：时长（秒）和录音（失败重发要用）；文字是 Mac 转写回来以后才有
    var voice: Double?
    var audio: Data?
    /// 排队（later）时电脑给的编号，对上会话的 queue；seen = 已经在 queue 里出现过（之后不在了 = 已交给 Claude 或在别处删了）
    var qid: String?
    var seen = false
    /// 「未出现」后用户点了重新发送的次数：请求编号（cid）要换新的，不然电脑按编号去重、当成已经送过不再投递
    var attempt = 0
    /// 重新发送时带给电脑：这条第一次发出的时刻（毫秒）。电脑先看对话记录里这之后有没有这句话，到了就不再发（12-02）
    var recheck: Double?
    var cid: String { attempt == 0 ? id : "\(id)-r\(attempt)" }
    /// 发的时候 Claude 正忙：多半要排队。还在发送中就先放进排队列表，不在对话里画——
    /// 以前先在对话里出现、电脑回了「排队」又跳回队列，像是消息退回来了（11-20）
    var busyAtSend = false
    /// 发的时刻（毫秒）：对话里比它早的用户消息不是它的回显（见 ChatStore.settle）
    var at = Date().timeIntervalSince1970 * 1000
    /// 恢复关闭的会话时带的启动设置（ChatStore.resumeTune 发出时摘下来的；只有恢复那一条带）
    var tune: ResumeTune?
    /// 在排队列表里（不在对话里画）
    var inQueueStrip: Bool { state == .later || (busyAtSend && state == .sending) }
}

struct PendingFile: Hashable {
    var name: String
    var size: Int
}

/// 对话页的一行
enum ChatRow: Identifiable, Hashable {
    case separator(id: String, text: String)
    case newMarker
    case user(ChatItem, first: Bool)
    /// Claude 的回复正文、发来的图、任务清单
    case bot(ChatItem, first: Bool)
    /// 一串连续的步骤（思考、工具）；hidden = 折叠起来的前几步
    case steps(id: String, steps: [Step], hidden: Int, first: Bool)
    case event(ChatItem)
    case pending(PendingSend, first: Bool)

    /// 这一行里有没有这条（搜索结果跳转用：工具调用在步骤组里）
    func contains(_ itemId: String) -> Bool {
        switch self {
        case .user(let it, _), .bot(let it, _), .event(let it): return it.id == itemId
        case .steps(_, let steps, _, _): return steps.contains { $0.item.id == itemId || $0.result?.id == itemId }
        default: return false
        }
    }

    var id: String {
        switch self {
        case .separator(let id, _): return "sep-\(id)"
        case .newMarker: return "new-marker"
        case .user(let it, _), .bot(let it, _), .event(let it): return it.id
        case .steps(let id, _, _, _): return "steps-\(id)"
        case .pending(let p, _): return "pending-\(p.id)"
        }
    }
}

/// 把一个会话的所有条目排成对话页的行（和手机网页的 renderChat 同一套规则）
enum ChatLayout {
    /// 认得的对话项种类；以后的插件新加的种类按一行提示（event）显示：不丢、不报错，也不当成回复
    static let knownKinds: Set<String> = ["user", "text", "thinking", "tool", "result", "agent_image", "agent_page", "agent_todo", "agent_key", "group_say", "event"]

    static func isStep(_ item: ChatItem) -> Bool {
        item.t == "thinking" || item.t == "result" || (item.t == "tool" && item.name != "TodoWrite" && !isPeerCard(item))
    }

    /// 会话之间的消息画成卡片（发出的那步、收到的那条），不夹在步骤里；设置里关了卡片就照旧
    static func isPeerCard(_ item: ChatItem) -> Bool {
        item.peer != nil && PeerPrefs.cards && (item.t == "tool" || item.t == "event")
    }

    /// 最后一个还没有结果的工具调用：Claude 正在跑它，或者正等你确认它
    static func openTool(_ items: [String: ChatItem], _ results: [String: ChatItem]) -> ChatItem? {
        items.values.filter { $0.t == "tool" && !results.keys.contains($0.toolId ?? "") }.max(by: ChatItem.ordered)
    }

    static func build(items: [String: ChatItem], results: [String: ChatItem], pending: [PendingSend],
                      activity: String?, expanded: Set<String>, newSince: Double?, baseOffset: [String: Int] = [:]) -> [ChatRow] {
        let toolIds = Set(items.values.compactMap { $0.t == "tool" ? $0.toolId : nil })
        let list = items.values.filter { item in
            if item.t == "result", let toolId = item.toolId, toolIds.contains(toolId) { return false }   // 并进工具那一步
            if item.t == "thinking", (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
            if !knownKinds.contains(item.t), (item.text ?? "").isEmpty, item.detail == nil { return false }
            return true
        }.sorted(by: ChatItem.ordered)
        let open = openTool(items, results)

        var rows: [ChatRow] = []
        var prevTs: Double?
        var prevSide = ""
        var steps: [Step] = []
        var stepsFirst = false
        var markedNew = false

        func flushSteps(live: Bool) {
            guard let head = steps.first else { return }
            let collapse = steps.count > 6 && !live && !expanded.contains(head.id)
            rows.append(.steps(id: head.id, steps: steps, hidden: collapse ? steps.count - 3 : 0, first: stepsFirst))
            steps = []
        }

        // 记录可能比进度晚到。已发出的占位按发送时的记录位置插入，工具组在这里断开。
        // 真正排队的消息只在 QueueStrip 里。失败、离线、未确认等需要操作的行留在末尾。
        let shown = pending.filter { !$0.inQueueStrip }
        var waiting = shown.filter { $0.state == .sent || $0.state == .sending }[...]
        var placed: Set<String> = []
        for item in list {
            while let p = waiting.first {
                let base = baseOffset[p.id] ?? 0
                let follows = base > 0 && item.offset > 0 ? item.offset > base : (item.ts ?? 0) > p.at
                guard follows else { break }
                flushSteps(live: false)
                rows.append(.pending(p, first: prevSide != "me"))
                prevSide = "me"
                placed.insert(waiting.removeFirst().id)
            }
            if let ts = item.ts, prevTs == nil || ts - prevTs! > 5 * 60 * 1000 {
                flushSteps(live: false)
                rows.append(.separator(id: item.id, text: Format.separator(ts)))
                prevSide = ""
            }
            if let since = newSince, !markedNew, let ts = item.ts, ts > since, item.id != list.first?.id {
                flushSteps(live: false)
                rows.append(.newMarker)
                markedNew = true
                prevSide = ""
            }
            if let ts = item.ts { prevTs = ts }

            if item.t == "event", isPeerCard(item) {
                flushSteps(live: false)
                rows.append(.bot(item, first: prevSide != "bot"))
                prevSide = "bot"
            } else if item.t == "event" || !knownKinds.contains(item.t) {
                flushSteps(live: false)
                rows.append(.event(item))
                prevSide = "center"
            } else if item.t == "user" {
                flushSteps(live: false)
                rows.append(.user(item, first: prevSide != "me"))
                prevSide = "me"
            } else if isStep(item) {
                if steps.isEmpty { stepsFirst = prevSide != "bot" }
                steps.append(Step(item: item, result: stepResult(item, results), state: state(item, results, open: open, activity: activity)))
                prevSide = "bot"
            } else {
                flushSteps(live: false)
                rows.append(.bot(item, first: prevSide != "bot"))
                prevSide = "bot"
            }
        }
        // 最后一组步骤：Claude 还在忙就别折叠
        flushSteps(live: activity.map { $0 != "idle" } ?? false)
        for p in shown where !placed.contains(p.id) {
            rows.append(.pending(p, first: prevSide != "me"))
            prevSide = "me"
        }
        return rows
    }

    private static func stepResult(_ item: ChatItem, _ results: [String: ChatItem]) -> ChatItem? {
        if item.t == "result" { return item }
        if item.t == "tool", let toolId = item.toolId { return results[toolId] }
        return nil
    }

    private static func state(_ item: ChatItem, _ results: [String: ChatItem], open: ChatItem?, activity: String?) -> StepState {
        if item.t == "thinking" { return .none }
        if let result = stepResult(item, results) { return result.isError == true ? .failed : .ok }
        guard let activity else { return .none }
        if open?.id == item.id { return activity == "waiting" ? .waiting : (activity == "busy" ? .running : .none) }
        return activity == "busy" ? .running : .none
    }
}
