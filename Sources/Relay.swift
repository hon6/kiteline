import Foundation
import KitelineKit

/// 换个 Agent 接力（电脑端同名 desktop/kiteline/relay.py）：会话停下了（额度用完、登录失效、接口出错……）时，
/// 在同一台电脑、同一个项目里后台开另一家 agent 接着做，对话还在原来那个会话里往下走。
///
/// 两家 agent 不能共用一份记录，所以实际是后台新开了一个会话；这里把它们记成一条「接力链」（relay.json，原会话是链头），对各端：
///  · 会话列表里只出现原会话那一行（key 是原会话的），状态、agent、模型取链上最后一个会话的；接手的会话不单独出现；
///  · 对话记录（/api/history?key=原会话）把几段接起来：第 k 段（原会话是第 0 段）的行偏移、图片引用都加上 k << 40，
///    段与段之间插一行「以下由 某某 接着做」（t = event，带 relay 字段；老版本当普通提示显示），接手会话的第一句交接提示不显示；
///  · 发消息、按键、确认、中断、终端这些操作（key 是原会话的）转给链上最后一个会话；
///  · 接手会话的对话增量、正在生成的文字、推送，同时按原会话的 key 再发一份。
/// watcher 写交接文件时只取用户的话和 agent 的文字回复（不带会话编号、账号信息、签名），见 watcher 的 write_handoff。
final class Relay {
    static let shared = Relay()

    struct Seg: Codable {
        var key: String?
        var agent: String
        var from: String
        var at: Double
        var prompt: String
        var sourceId: String
        var cwd: String
        var hostedId: String? = nil   // 尚未拿到会话编号时按托管编号认领
        var base: Int? = nil   // 交接回来的段：发起时它的记录文件写到哪了，这以后的算这一段（前后两段在同一个文件里）
    }

    struct Chain: Codable {
        var title: String?
        var name: String?
        var segs: [Seg]
    }

    private struct Store: Codable { var chains: [String: Chain] }

    static let shift = 40                     // 第 k 段的行偏移加 k << 40（JSON 数字在 2^53 以内都精确）
    static let seg: Int = 1 << shift
    static let handoffMark = "接手一项做到一半的工作"   // 交接提示的开头：接手会话里这一句不显示（放进分隔行里）
    static func handoffPrompt(_ agentName: String) -> String {
        "接手一项做到一半的工作：上一个 agent（\(agentName)）在这个项目里做到一半停下了。"
            + "交接文件 {handoff} 里先是现状整理（改过的文件、任务清单、目录的 git 状态、它压缩上下文时写的总结），后面是用户说过的话和它的回复。"
            + "先读交接文件，再检查目录现状、git status 和测试，确认已经做到哪一步、哪些改动是它留下的；"
            + "用几句话告诉用户你理解的进度和接下来要做什么，然后接着把用户的要求做完。不要撤掉或覆盖已有的改动，拿不准的先问用户。"
    }
    /// 交接回前面干过的会话：恢复的是它自己（之前的上下文都在），只带中间别人做的那几段。开头要和 handoffMark 一样（对话里不显示这句）
    static func backPrompt(_ between: String, _ path: String) -> String {
        "接手一项做到一半的工作：你之前做到一半，这件事转交给了\(between)，现在交接回给你。"
            + "交接文件 \(path) 里是中间这段的内容：先是现状整理（改过的文件、任务清单、目录的 git 状态），后面是用户说过的话和它的回复，其中的路径是它那台电脑上的。"
            + "先读交接文件，再检查目录现状、git status 和测试，以现在的文件为准（你记得的内容可能已经被改过）；"
            + "用几句话告诉用户中间做了什么、接下来要做什么，然后接着把用户的要求做完。不要撤掉或覆盖已有的改动，拿不准的先问用户。"
    }
    /// 带着内容另开一个会话：原会话不动，新会话先看一遍、等用户安排（两个会话可能在同一个目录里，别抢着动手）。开头带原标题，新会话的自动标题才认得出
    static func forkPrompt(_ title: String, _ agent: String) -> String {
        "「\(title)」这个会话的内容带到了这个新会话里：原来的 agent 是 \(agent)，它那边的会话照常保留。"
            + "内容整理在文件 {handoff} 里：先是现状整理（改过的文件、任务清单、目录的 git 状态），后面是用户说过的话和它的回复，其中的路径是它那台电脑上的，同一份项目在这里就是当前目录。"
            + "先读这个文件，用几句话告诉用户你了解到的情况，然后等用户安排。原来的会话可能还在改这个项目，用户没说之前不要改动文件。"
    }
    /// 这些接口按原会话自己处理（拼接记录、按偏移找段、管接力本身），其余带 ?key=原会话 的转给链上最后一个会话
    static let ownPaths: Set<String> = ["/api/history", "/api/media", "/api/rewind", "/api/relay", "/api/viewed"]
    static let adoptWindow: Double = 10 * 60 * 1000   // 后台启动没回会话编号时：十分钟内在同一项目里新出现的那家 agent 的会话就是它

    static let settleWindow: Double = 2 * 60 * 1000   // 刚接力的这段时间里，接手的会话还没出现在列表里不算它关了

    private let lock = NSLock()
    private var chains: [String: Chain] = [:]
    // 旧版有时把空编号存成「来源#」。保留原始记录，但不能拿它查历史或让超时扫描删掉它。
    private var legacyChains: [String: Chain] = [:]
    private var url: URL { AppConfig.directoryURL.appendingPathComponent("relay.json") }

    private init() {
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode(Store.self, from: data) {
            for (head, var chain) in saved.chains {
                if let invalid = chain.segs.firstIndex(where: { $0.key == $0.sourceId + "#" }) {
                    legacyChains[head] = chain
                    chain.segs.removeSubrange(invalid...)
                }
                if !chain.segs.isEmpty { chains[head] = chain }
            }
        }
    }

    private func save() {
        let stored = locked {
            // 其他会话接力时照原样写回。只有这条链有了新接力，才用新段替换无效段。
            legacyChains.merging(chains) { old, live in
                let invalid = old.segs.firstIndex { $0.key == $0.sourceId + "#" } ?? 0
                return live.segs.count > invalid ? live : old
            }
        }
        guard let data = try? JSONEncoder().encode(Store(chains: stored)) else { return }
        try? FileManager.default.createDirectory(at: AppConfig.directoryURL, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        // 接力链可能在两次会话快照之间才认出编号（或交接回），主动刷新群名单。
        DispatchQueue.main.async { Groups.shared.sessionsChanged() }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    static func agentName(_ agent: String?) -> String {
        guard let agent, !agent.isEmpty, agent != "claude-code" else { return "Claude Code" }
        return Agents.info(agent).name
    }

    // MARK: - 链

    /// key 所在接力链的原会话（key 本身是原会话也返回它）；不在任何链上 nil
    func head(of key: String) -> String? {
        locked {
            if chains[key] != nil { return key }
            return chains.first { $0.value.segs.contains { $0.key == key } }?.key
        }
    }

    /// 链上的会话 key，按先后（第 0 个是原会话）；还没认出编号的段占位 nil
    func keys(_ head: String) -> [String?] {
        locked { [head] + (chains[head]?.segs.map(\.key) ?? []) }
    }

    /// 链上现在接着干活的会话：最后一个有编号的，关掉了也是它（发消息是恢复它，不会又发回交出去的那台）。
    /// 刚接力、它还没出现在会话列表里时，先算前一个还在列表里的
    func current(_ head: String) -> String {
        let all = keys(head).compactMap { $0 }
        if settling(locked { chains[head] }) {
            let store = AppState.shared.store
            return all.last { store.record(withKey: $0) != nil } ?? all.last ?? head
        }
        return all.last ?? head
    }

    /// 刚发起接力（settleWindow 内），接手的会话可能还没出现在列表里
    private func settling(_ chain: Chain?) -> Bool {
        guard let at = chain?.segs.last?.at else { return false }
        return Date().timeIntervalSince1970 * 1000 - at < Self.settleWindow
    }

    // MARK: - 标题

    /// 接手的会话对外都用原会话的标题（它自己的标题是从交接提示起的，「接手未完成的任务」之类，认不出是哪件事）。
    /// key 不是接手的会话时返回 nil
    func originalTitle(_ key: String) -> String? {
        guard let head = head(of: key), head != key else { return nil }
        return locked { chains[head].flatMap { $0.title ?? $0.name } }
    }

    /// 历史会话列表（「最近的会话」）：一条链只留一行，用原会话的 key 和标题，时间、所在电脑取最后一段的
    func relist(_ items: [[String: Any]]) -> [[String: Any]] {
        guard !locked({ chains.isEmpty }) else { return items }
        var best: [String: (at: Int, key: String)] = [:]
        var prompts: [String: String] = [:]
        for item in items {
            guard let key = item["key"] as? String, let head = head(of: key) else { continue }
            if key == head { prompts[head] = item["firstPrompt"] as? String }
            let at = keys(head).lastIndex { $0 == key } ?? 0
            if at >= best[head]?.at ?? 0 { best[head] = (at, key) }
        }
        return items.compactMap { item in
            guard let key = item["key"] as? String, let head = head(of: key) else { return item }
            guard best[head]?.key == key else { return nil }
            var row = item
            row["key"] = head
            if let title = originalTitle(key) { row["title"] = title }
            if key != head { row["firstPrompt"] = prompts[head] ?? "" }   // 接手会话的第一句是交接提示，换成原会话的
            return row
        }
    }

    /// 操作要发给谁：key 是接力过的原会话就换成链上现在那个，否则原样
    func target(_ key: String) -> String {
        locked { chains[key] != nil } ? current(key) : key
    }

    /// 已经交出去了的会话（链上不是最后那个）：额度恢复后不再自动发「继续」
    /// key 交出去的时间（毫秒）：链上它后面还有一段就是那段的发起时间，否则 nil。
    /// 交出去以后原会话还可能自己冒出东西（12-17 实测：.10 上登录失效的 Claude Code 进程还在，会话里的定时任务每 20 分钟触发一次、
    /// 每次报「登录已失效」），这些不再显示、不再推送
    func handedAt(_ key: String) -> Double? {
        locked {
            for (head, chain) in chains {
                let keys: [String?] = [head] + chain.segs.map(\.key)
                // 交回来过的会话按最后一次算
                if let index = keys.lastIndex(where: { $0 == key }) { return index < chain.segs.count ? chain.segs[index].at : nil }
            }
            return nil
        }
    }

    /// 去掉 key 交出去以后才有的条目（见 handedAt）
    func afterHandoff(_ key: String, _ items: [[String: Any]]) -> [[String: Any]] {
        guard let at = handedAt(key) else { return items }
        return items.filter { (($0["ts"] as? NSNumber)?.doubleValue ?? 0) <= at }
    }

    func superseded(_ key: String) -> Bool {
        guard let head = head(of: key) else { return false }
        return current(head) != key
    }

    /// 路由入口：对原会话的操作改成发给链上现在那个（记录、图片、撤回、接力本身除外）
    func rewrite(_ request: HTTPRequest) -> HTTPRequest {
        guard let key = request.query["key"], !Self.ownPaths.contains(request.path) else { return request }
        let target = target(key)
        guard target != key else { return request }
        var request = request
        request.query["key"] = target
        return request
    }

    // MARK: - 发起

    /// 把 key（或它所在链上现在那个会话）交给 agent。sourceId：交给哪台电脑上的（nil = 同一台）。完成回调：(状态码, 回复)
    /// 只信任当前会话的实际目录。首次缺少项目标识时把确认信息交给发起端。
    private func ensureProject(current: String, cwd: String, consent: [String: String]?,
                               done: @escaping (Int, [String: Any]) -> Void, proceed: @escaping () -> Void) {
        func fail(_ message: String) { done(400, ["ok": false, "error": message]) }
        guard let link = AppState.shared.source(withId: Self.split(key: current).source), link.hostFeatures.contains("relayProject") else {
            fail("电脑上的 Kiteline 组件版本较旧，请更新后重试"); return
        }
        let expected = ["session": current, "cwd": cwd]
        if let consent, !consent.isEmpty, consent != expected {
            done(409, ["ok": false, "error": "会话或项目已变化，请重新接力"]); return
        }
        let create = !cwd.isEmpty && consent == expected
        link.request(["cmd": "relay_project", "cwd": cwd, "create": create], timeout: 20) { result in
            DispatchQueue.main.async {
                switch result {
                case .failure(let error): fail(error.description)
                case .success(let reply):
                    if let id = reply["projectId"] as? String, !id.isEmpty { proceed(); return }
                    guard !cwd.isEmpty, !create, reply["projectId"] is NSNull else {
                        fail("无法读取或创建项目标识，请检查项目目录及写入权限"); return
                    }
                    guard consent?.isEmpty == true else { fail("请更新客户端后确认创建项目标识"); return }
                    done(200, ["ok": true, "projectRequired": expected])
                }
            }
        }
    }

    /// 跨电脑时：原电脑的 watcher 整理交接内容和目录指纹（handoff_export），目标电脑按挂载点找到同一份文件的目录（locate_dir），
    /// 交接内容随 hosted_start 带过去、存在目标电脑上
    func start(key: String, agent: String, testKey: String?, sourceId: String? = nil, consent: [String: String]? = nil, done: @escaping (Int, [String: Any]) -> Void) {
        let head = head(of: key) ?? key
        let current = current(head)
        guard let record = AppState.shared.store.record(withKey: current) else {
            done(400, ["ok": false, "error": "会话已结束，无法接力"]); return
        }
        let snap = record.snapshot
        guard snap.act == .idle else { done(400, ["ok": false, "error": "会话正在运行，请等它停下或先中断"]); return }
        guard snap.queue?.isEmpty != false else {
            done(400, ["ok": false, "error": "会话中还有排队消息，请等它们送达或取消后再接力"]); return
        }
        let mine = snap.agentID
        let targetId = (sourceId?.isEmpty == false ? sourceId : nil) ?? record.sourceId
        let cross = targetId != record.sourceId
        guard !agent.isEmpty, agent != mine || cross else { done(400, ["ok": false, "error": "请选择另一家 agent"]); return }
        let sources = AppState.shared.config.sources
        guard let source = sources.first(where: { $0.id == record.sourceId }), !snap.cwd.isEmpty else {
            done(400, ["ok": false, "error": "找不到会话所在的电脑或项目"]); return
        }
        guard let target = sources.first(where: { $0.id == targetId }), let targetLink = AppState.shared.source(withId: targetId),
              targetLink.state.isLive else {
            done(400, ["ok": false, "error": "要接手的电脑当前离线"]); return
        }
        let at = Date().timeIntervalSince1970 * 1000
        let earlier = Set(keys(head).compactMap { $0 }).count > 1   // 前面已经换过人：前几段也一起带上，不然接手的只看得到最后一段
        let prompt = Self.handoffPrompt(Self.agentName(mine) + (cross ? "，在另一台电脑上，同一份项目在这台电脑上就是当前目录" : ""))
        let finish = { (newKey: String?, targetCwd: String, hostedId: String?) in
            let seg = Seg(key: newKey, agent: agent, from: mine, at: at, prompt: prompt,
                          sourceId: targetId, cwd: targetCwd, hostedId: newKey == nil ? hostedId : nil)
            let headRecord = AppState.shared.store.record(withKey: head)
            self.locked {
                var chain = self.chains[head] ?? Chain(title: nil, name: nil, segs: [])
                if chain.title == nil, let headRecord {
                    chain.title = headRecord.snapshot.displayTitle
                    chain.name = headRecord.snapshot.name
                }
                chain.segs.append(seg)
                self.chains[head] = chain
            }
            self.save()
            Log.write("接力：「\(snap.name)」交给 \(target.displayName) 上的 \(agent)（\(newKey ?? "编号待认")）")
            DispatchQueue.main.async {
                // 快照可能早于启动回包，不能只等下一次列表变化。
                if newKey == nil, hostedId != nil { self.scan(hostedOnly: true) }
                let state = AppState.shared
                state.onStoreUpdate?(state.store)
                state.mobile.publishState()
            }
            done(200, ["ok": true, "key": head, "to": newKey.map { $0 as Any } ?? NSNull(), "agent": agent])
        }
        if Delivery.dryRun {
            Log.write("[dry-run] 接力：\(source.displayName):\(snap.cwd) 交给 \(target.displayName):\(agent)（交接自 \(snap.sessionId)）：\(prompt)")
            guard let testKey, !testKey.isEmpty else {   // 测试没给接手的会话：只记日志
                done(200, ["ok": true, "key": head, "to": NSNull(), "agent": agent]); return
            }
            finish(testKey, snap.cwd, nil); return
        }
        ensureProject(current: current, cwd: snap.cwd, consent: consent, done: done, proceed: proceed)
        func proceed() {
            let launch = { (cwd: String, extra: [String: Any]) in
                Hosted.start(source: target, cwd: cwd, prompt: prompt, submit: true, sessionId: nil, agent: agent == "claude-code" ? nil : agent,
                             extra: extra, accepted: nil) { result in
                    switch result {
                    case .success(let outcome): finish(outcome.sessionId.map { "\(targetId)#\($0)" }, cwd, outcome.hostedId)
                    case .failure(let error): done(400, ["ok": false, "error": Hosted.agentFailure(error)])
                    }
                }
            }
            guard cross || earlier else {
                guard AppState.shared.source(withId: source.id)?.hostFeatures.contains("handoff") == true else {
                    done(400, ["ok": false, "error": "该电脑上的 Kiteline 组件版本较旧，请更新后重试"]); return
                }
                launch(snap.cwd, ["handoffFrom": snap.sessionId, "handoffAgent": mine]); return
            }
            guard let sourceLink = AppState.shared.source(withId: source.id), sourceLink.hostFeatures.contains("handoff2"),
                  targetLink.hostFeatures.contains("handoff2") else {
                done(400, ["ok": false, "error": "两台电脑上的 Kiteline 组件要更新到最新版才能跨电脑接力"]); return
            }
            collect(head, from: 0) { result in
                guard case .success(let (text, exported)) = result else {
                    if case .failure(let error) = result { done(400, ["ok": false, "error": "整理交接内容失败：\(error.description)"]) }
                    return
                }
                guard cross else { DispatchQueue.main.async { launch(snap.cwd, ["handoffText": text]) }; return }
                targetLink.request(["cmd": "locate_dir", "path": exported["cwd"] as? String ?? snap.cwd,
                                    "fingerprint": exported["fingerprint"] ?? NSNull(),
                                    "projectId": exported["projectId"] ?? NSNull()], timeout: 60) { found in
                    Self.logLocate(found, exported, target.displayName)
                    if case .failure(let error) = found { done(400, ["ok": false, "error": "整理交接内容失败：\(error.description)"]); return }
                    guard case .success(let reply) = found, let cwd = reply["path"] as? String, !cwd.isEmpty else {
                        done(400, ["ok": false, "error": "在「\(target.displayName)」上找不到这个项目的目录：两台电脑要能看到同一份文件（例如都挂载了同一台电脑的文件夹）"])
                        return
                    }
                    DispatchQueue.main.async { launch(cwd, ["handoffText": text]) }
                }
            }
        }
    }

    /// 目标电脑上没找到项目目录时记下原因（原来只给界面一句话，日志里查不到是超时、报错还是真的没有）
    private static func logLocate(_ found: Result<[String: Any], RemoteError>, _ exported: [String: Any], _ target: String) {
        let why: String
        switch found {
        case .success(let reply):
            if let path = reply["path"] as? String, !path.isEmpty { return }
            why = "没有对得上的目录"
        case .failure(let error): why = error.description
        }
        Log.write("接力没找到目录（\(target)）：\(why)；原目录 \(exported["cwd"] as? String ?? "?")，项目 id \(exported["projectId"] as? String ?? "没读到")")
    }

    /// 第 k 段是哪家 agent
    private func agent(_ head: String, _ k: Int) -> String {
        let segs = locked { chains[head]?.segs ?? [] }
        if k > 0, k <= segs.count { return segs[k - 1].agent }
        return segs.first?.from ?? AppState.shared.store.record(withKey: head)?.snapshot.agentID ?? "claude-code"
    }

    private static func split(key: String) -> (source: String, session: String) {
        guard let hash = key.firstIndex(of: "#") else { return ("", "") }
        return (String(key[..<hash]), String(key[key.index(after: hash)...]))
    }

    /// 「Claude Code · 虚拟机」
    private static func label(_ agent: String?, _ sourceId: String) -> String {
        let device = AppState.shared.config.sources.first { $0.id == sourceId }?.displayName ?? ""
        return agentName(agent) + (device.isEmpty ? "" : " · \(device)")
    }

    /// 把链上第 start 段到最后一段整理成一份交接内容（主线程调用）：回 (全文, 最后一段那台电脑的回复)。
    /// info：最后那个会话已经关了时，它的目录和 agent（session_info 的）。最后一段取不到算失败；更早的取不到（那台电脑离线）写一句说明，不拦着
    private func collect(_ head: String, from start: Int, info: [String: Any]? = nil,
                         done: @escaping (Result<(String, [String: Any]), RemoteError>) -> Void) {
        let keys = keys(head), segs = locked { chains[head]?.segs ?? [] }
        var parts: [(k: Int, key: String)] = []
        for k in keys.indices where k >= start {
            if let key = keys[k], !parts.contains(where: { $0.key == key }) { parts.append((k, key)) }
        }
        parts.sort { a, b in (keys.lastIndex { $0 == a.key } ?? 0) < (keys.lastIndex { $0 == b.key } ?? 0) }
        struct Ask { var link: SourceConnection?; var body: [String: Any]; var label: String }
        let asks: [Ask] = parts.enumerated().map { n, part in
            let final = n == parts.count - 1
            let (sourceId, sid) = Self.split(key: part.key)
            let snap = AppState.shared.store.record(withKey: part.key)?.snapshot
            var agent = snap?.agentID ?? self.agent(head, part.k)
            var cwd = snap?.cwd ?? (part.k > 0 ? segs[part.k - 1].cwd : "")
            if final, let info {
                agent = info["agent"] as? String ?? "claude-code"
                cwd = info["cwd"] as? String ?? cwd
            }
            var body: [String: Any] = ["cmd": "handoff_export", "sessionId": sid, "agent": agent, "cwd": cwd,
                                       "limit": final ? 60000 : 30000, "git": final]
            // 它更早的那一段对方已经有了：只要交回来以后的
            if part.k > 0, keys[..<part.k].contains(part.key) { body["after"] = segs[part.k - 1].base ?? 0 }
            return Ask(link: AppState.shared.source(withId: sourceId), body: body, label: Self.label(agent, sourceId))
        }
        guard !asks.isEmpty else { done(.failure(RemoteError("没有可交接的内容"))); return }
        var texts: [String] = []
        func next(_ n: Int, _ last: [String: Any]) {
            guard n < asks.count else {
                let text = texts.count > 1
                    ? "下面按先后顺序是 \(texts.count) 段交接记录，最后一段最新，目录现状以最后一段为准。\n\n" + texts.joined(separator: "\n\n---\n\n")
                    : texts.first ?? ""
                done(.success((text, last))); return
            }
            let ask = asks[n], final = n == asks.count - 1
            func failed(_ error: RemoteError) {
                if final { done(.failure(error)); return }
                texts.append("（\(ask.label) 做的那一段没有取到：\(error.description)）\n")
                next(n + 1, last)
            }
            guard let link = ask.link, link.state.isLive else { failed(RemoteError("电脑当前离线")); return }
            guard link.hostFeatures.contains("relayProject") else {
                failed(RemoteError("电脑上的 Kiteline 组件版本较旧，请更新后重试")); return
            }
            link.request(ask.body, timeout: 60) { result in
                switch result {
                case .success(let reply):
                    texts.append(reply["text"] as? String ?? "")
                    next(n + 1, reply)
                case .failure(let error): failed(error)
                }
            }
        }
        next(0, [:])
    }

    // MARK: - 带着内容另开会话

    /// 带着这个会话（接力过的连同前几段）的内容，在 sourceId 那台电脑上给 agent 另开一个会话（主线程调用）。
    /// 不进接力链：原会话照旧，新会话在列表里单独一行。原会话正在干活、已经关了都可以
    func fork(key: String, agent: String, sourceId: String?, done: @escaping (Int, [String: Any]) -> Void) {
        func fail(_ message: String) { done(400, ["ok": false, "error": message]) }
        let head = head(of: key) ?? key
        let tail = keys(head).compactMap { $0 }.last ?? key
        let (mine, sid) = Self.split(key: tail)
        guard !agent.isEmpty, !sid.isEmpty else { fail("请选择一个 Agent"); return }
        guard let link = AppState.shared.source(withId: mine), link.state.isLive else { fail("会话不存在，或其所在机器离线"); return }
        let targetId = (sourceId?.isEmpty == false ? sourceId : nil) ?? mine
        guard let target = AppState.shared.config.sources.first(where: { $0.id == targetId }),
              let targetLink = AppState.shared.source(withId: targetId), targetLink.state.isLive else { fail("要接手的电脑当前离线"); return }
        guard link.hostFeatures.contains("handoff3"), targetLink.hostFeatures.contains("handoff3") else {
            fail("电脑上的 Kiteline 组件版本较旧，请更新后重试"); return
        }
        let record = AppState.shared.store.record(withKey: tail)
        let known = originalTitle(tail) ?? AppState.shared.store.record(withKey: head)?.snapshot.displayTitle
        let launch = { (cwd: String, text: String, info: [String: Any]?) in
            let title = known ?? info?["title"] as? String ?? "原会话"
            let prompt = Self.forkPrompt(title, Self.label(record?.snapshot.agentID ?? info?["agent"] as? String, mine))
            if Delivery.dryRun {
                Log.write("[dry-run] 带内容新开会话：\(target.displayName):\(cwd) 用 \(agent)（\(text.count) 字）：\(prompt)")
                done(200, ["ok": true, "to": NSNull(), "agent": agent, "sourceId": targetId, "cwd": cwd]); return
            }
            Hosted.start(source: target, cwd: cwd, prompt: prompt, submit: true, sessionId: nil, agent: agent == "claude-code" ? nil : agent,
                         extra: ["handoffText": text], accepted: nil) { result in
                switch result {
                case .success(let outcome):
                    Log.write("带内容新开会话：「\(title)」→ \(target.displayName) 上的 \(agent)")
                    var reply: [String: Any] = ["ok": true, "agent": agent, "sourceId": targetId, "cwd": cwd]
                    if let sid = outcome.sessionId { reply["sessionId"] = sid; reply["to"] = "\(targetId)#\(sid)" }
                    done(200, reply)
                case .failure(let error): fail(Hosted.agentFailure(error))
                }
            }
        }
        let gather = { (info: [String: Any]?) in
            self.collect(head, from: 0, info: info) { result in
                guard case .success(let (text, exported)) = result else {
                    if case .failure(let error) = result { fail("整理交接内容失败：\(error.description)") }
                    return
                }
                let cwd = exported["cwd"] as? String ?? ""
                let missing = "在「\(target.displayName)」上找不到这个项目的目录：两台电脑要能看到同一份文件（例如都挂载了同一台电脑的文件夹）"
                guard !cwd.isEmpty else { fail(missing); return }
                guard targetId != mine else { DispatchQueue.main.async { launch(cwd, text, info) }; return }
                targetLink.request(["cmd": "locate_dir", "path": cwd, "fingerprint": exported["fingerprint"] ?? NSNull(),
                                    "projectId": exported["projectId"] ?? NSNull()], timeout: 60) { found in
                    Self.logLocate(found, exported, target.displayName)
                    if case .failure(let error) = found { fail("整理交接内容失败：\(error.description)"); return }
                    guard case .success(let reply) = found, let path = reply["path"] as? String, !path.isEmpty else { fail(missing); return }
                    DispatchQueue.main.async { launch(path, text, info) }
                }
            }
        }
        if record != nil { gather(nil); return }
        link.request(["cmd": "session_info", "sessionId": sid], timeout: 20) { result in   // 已经关了的会话：目录和 agent 问它那台电脑
            let info = (try? result.get())?["session"] as? [String: Any] ?? [:]
            DispatchQueue.main.async { gather(info) }
        }
    }

    // MARK: - 交接回

    /// 这条链能交接回去的会话：前面干过、现在不是它在干、所在电脑连着的，最近干过的在前
    private func backTargets(_ head: String) -> [[String: Any]] {
        let keys = keys(head)
        var seen = Set<String>(), out: [[String: Any]] = []
        for k in keys.indices.dropLast().reversed() {
            guard let key = keys[k], key != keys.last ?? nil, seen.insert(key).inserted else { continue }
            let sourceId = Self.split(key: key).source
            guard AppState.shared.source(withId: sourceId)?.state.isLive == true else { continue }
            let agent = agent(head, k)
            out.append(["key": key, "agent": agent, "sourceId": sourceId, "label": Self.label(agent, sourceId)])
        }
        return out
    }

    /// 交接回前面干过的会话 to：它自己恢复过来接着做（之前的上下文都在），中间别人做的那几段整理成交接文件带给它（主线程调用）
    func back(key: String, to: String, consent: [String: String]? = nil, done: @escaping (Int, [String: Any]) -> Void) {
        func fail(_ message: String) { done(400, ["ok": false, "error": message]) }
        guard let head = head(of: key) else { fail("找不到要交接回的会话"); return }
        let keys = keys(head)
        guard let k = keys.lastIndex(where: { $0 == to }), k < keys.count - 1 else { fail("找不到要交接回的会话"); return }
        guard let tail = keys[keys.count - 1] else { fail("接手的会话还在启动，请稍后再试"); return }
        let store = AppState.shared.store
        if let record = store.record(withKey: tail), record.snapshot.act != .idle { fail("会话正在运行，请等它停下或先中断"); return }
        let mine = store.record(withKey: to)
        if let mine, mine.snapshot.act != .idle { fail("要交接回的会话正在运行，请等它停下"); return }
        if store.record(withKey: tail)?.snapshot.queue?.isEmpty == false || mine?.snapshot.queue?.isEmpty == false {
            fail("会话中还有排队消息，请等它们送达或取消后再接力"); return
        }
        let (sourceId, sid) = Self.split(key: to)
        guard let target = AppState.shared.source(withId: sourceId), target.state.isLive else { fail("要接手的电脑当前离线"); return }
        let tailLink = AppState.shared.source(withId: Self.split(key: tail).source)
        guard target.hostFeatures.contains("handoff3"), tailLink?.state.isLive != true || tailLink?.hostFeatures.contains("handoff3") == true else {
            fail("电脑上的 Kiteline 组件版本较旧，请更新后重试"); return
        }
        let projectCwd = store.record(withKey: tail)?.snapshot.cwd ?? locked { chains[head]?.segs.last?.cwd } ?? ""
        if Delivery.dryRun { proceed() }
        else { ensureProject(current: tail, cwd: projectCwd, consent: consent, done: done, proceed: proceed) }
        func proceed() {
            var between: [String] = []
            for n in (k + 1)..<keys.count {
                guard let key = keys[n] else { continue }
                let label = Self.label(agent(head, n), Self.split(key: key).source)
                if !between.contains(label) { between.append(label) }
            }
            let agent = self.agent(head, k), from = self.agent(head, keys.count - 1)
            let cwd = mine?.snapshot.cwd ?? locked { k > 0 ? chains[head]?.segs[k - 1].cwd : nil } ?? ""
            let broken = { (error: RemoteError) in fail("整理交接内容失败：\(error.description)") }
            collect(head, from: k + 1) { result in
                guard case .success(let (text, _)) = result else { if case .failure(let error) = result { broken(error) }; return }
                target.request(["cmd": "handoff_save", "text": text], timeout: 30) { saved in
                    guard case .success(let file) = saved else { if case .failure(let error) = saved { broken(error) }; return }
                    // 它的记录现在写到哪了：这以后的算交回来以后的一段（前后两段在同一个文件里，按位置分，不靠两台电脑的钟）
                    target.request(["cmd": "history", "sessionId": sid, "limit": 1], timeout: 30) { page in
                        guard case .success(let page) = page else { if case .failure(let error) = page { broken(error) }; return }
                        let prompt = Self.backPrompt(between.joined(separator: "、"), file["path"] as? String ?? "")
                        let seg = Seg(key: to, agent: agent, from: from, at: Date().timeIntervalSince1970 * 1000, prompt: prompt,
                                      sourceId: sourceId, cwd: cwd, base: (page["end"] as? NSNumber)?.intValue ?? 0)
                        DispatchQueue.main.async {
                            self.locked { self.chains[head]?.segs.append(seg) }   // 先记上再发：它一动起来的对话增量就算新的一段
                            self.save()
                            AppState.shared.mobile.relayResume(key: to, text: prompt) { response in
                                let reply = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any] ?? [:]
                                DispatchQueue.main.async {
                                    guard response.status == 200, reply["ok"] as? Bool != false else {
                                        self.locked { self.chains[head]?.segs.removeAll { $0.key == to && $0.at == seg.at } }
                                        self.save()
                                        AppState.shared.mobile.publishState()
                                        let reason = [reply["error"], reply["message"]].compactMap { $0 as? String }.first { !$0.isEmpty }
                                        fail(reason ?? "未能恢复原会话"); return
                                    }
                                    Log.write("接力：「\(self.locked { self.chains[head]?.title } ?? head)」交接回 \(to)")
                                    AppState.shared.mobile.publishState()
                                    AppState.shared.mobile.publish(event: "reset", payload: ["key": head])   // 各端重新读一次记录：多了一段、一条分隔行
                                    done(200, ["ok": true, "key": head, "to": to, "agent": agent])
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// 后台启动没回会话编号的段：认领同一项目里新出现的那家 agent 的会话；十分钟还没认出来的从链上去掉
    /// 快照和启动回包一到就按托管编号匹配。没有托管编号的仍等定时扫描，避免快照未齐时抢认同项目会话。
    func scan(hostedOnly: Bool = false) {
        guard locked({ chains.values.contains { $0.segs.contains { $0.key == nil && (!hostedOnly || $0.hostedId != nil) } } }) else { return }
        var adopted = Set<String>()
        let now = Date().timeIntervalSince1970 * 1000
        let records = AppState.shared.store.records
        let changed: Bool = locked {
            var changed = false
            var used = Set(chains.flatMap { [$0.key] + $0.value.segs.compactMap(\.key) })
            for (head, var chain) in chains {
                let before = chain.segs.count
                chain.segs.removeAll { $0.key == nil && now - $0.at > Self.adoptWindow }
                if chain.segs.count != before { changed = true }
                if chain.segs.isEmpty { chains[head] = nil; continue }
                for index in chain.segs.indices where chain.segs[index].key == nil {
                    let seg = chain.segs[index]
                    if hostedOnly && seg.hostedId == nil { continue }
                    let matches = records.filter { r in
                        guard !used.contains(r.key), !r.snapshot.sessionId.isEmpty, r.sourceId == seg.sourceId,
                              r.snapshot.agentID == seg.agent else { return false }
                        // 同项目可能同时开多个 Codex，托管编号已知时只认这一份。
                        if let id = seg.hostedId { return r.snapshot.hosted == id }
                        return r.snapshot.cwd == seg.cwd && (r.snapshot.startedAt ?? 0) >= seg.at - 5000
                    }
                    if matches.count == 1, let found = matches.first {
                        chain.segs[index].key = found.key
                        chain.segs[index].hostedId = nil
                        adopted.insert(head)
                        used.insert(found.key)
                        changed = true
                    }
                }
                chains[head] = chain
            }
            return changed
        }
        if changed {
            save()
            let state = AppState.shared
            // 快照和启动回包两条路径都会在扫描后刷新列表。
            if !hostedOnly {
                state.onStoreUpdate?(state.store)
                state.mobile.publishState()
            }
            for head in adopted { state.mobile.publish(event: "reset", payload: ["key": head]) }
        }
    }

    // MARK: - 会话列表

    /// 会话列表：每条链只留原会话那一行，内容取链上现在那个会话的
    func merge(_ sessions: [[String: Any]]) -> [[String: Any]] {
        let all = locked { chains }
        guard !all.isEmpty else { return sessions }
        var byKey: [String: [String: Any]] = [:]
        for item in sessions { if let key = item["key"] as? String { byKey[key] = item } }
        var hidden = Set<String>()
        var replaced: [String: [String: Any]] = [:]
        for (head, chain) in all {
            let present = ([head] + chain.segs.map(\.key)).compactMap { $0 }.filter { byKey[$0] != nil }
            guard let liveKey = present.last, let live = byKey[liveKey] else { continue }
            if let tail = chain.segs.last?.key, byKey[tail] == nil, !settling(chain) {
                hidden.formUnion(present)   // 接手的会话关了：整条算结束，到「最近的会话」里找；原会话的进程还开着也不单独冒出来
                continue
            }
            let base = byKey[head] ?? live
            var item = live
            item["key"] = head
            for field in ["name", "title", "startedAt", "viewedAt", "seatOf"] {
                if let value = base[field] { item[field] = value } else if byKey[head] != nil { item.removeValue(forKey: field) }
            }
            if byKey[head] == nil {   // 原会话已经关了：标题用接力时记下的
                if let title = chain.title { item["title"] = title }
                if let name = chain.name { item["name"] = name }
            }
            item["relay"] = ["agents": [chain.segs.first?.from ?? "claude-code"] + chain.segs.map(\.agent),
                             "at": chain.segs.last?.at ?? 0, "current": liveKey, "back": backTargets(head)] as [String: Any]
            replaced[liveKey] = item
            hidden.formUnion(present.filter { $0 != liveKey })
        }
        return sessions.compactMap { item in
            guard let key = item["key"] as? String else { return item }
            if hidden.contains(key) { return nil }
            return replaced[key] ?? item
        }
    }

    /// 同 merge，Mac 主窗口自己的列表用：一条链一行，id、标题、开始时间用原会话的，状态、功能、所在电脑用现在接着干的那个的
    func mergeItems(_ items: [SessionItem]) -> [SessionItem] {
        let all = locked { chains }
        guard !all.isEmpty else { return items }
        let byKey = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var hidden = Set<String>(), replaced: [String: SessionItem] = [:]
        for (head, chain) in all {
            let present = ([head] + chain.segs.map(\.key)).compactMap { $0 }.filter { byKey[$0] != nil }
            guard let liveKey = present.last, var item = byKey[liveKey] else { continue }
            hidden.formUnion(present.filter { $0 != liveKey })
            if let tail = chain.segs.last?.key, byKey[tail] == nil, !settling(chain) { hidden.insert(liveKey); continue }   // 接手的会话关了：整条算结束
            let base = byKey[head]
            item.id = head
            item.title = base?.title ?? chain.title ?? item.title
            item.name = base?.name ?? chain.name ?? item.name
            item.startedAt = base?.startedAt ?? item.startedAt
            replaced[liveKey] = item
        }
        return items.compactMap { hidden.contains($0.id) ? nil : replaced[$0.id] ?? $0 }
    }

    // MARK: - 对话记录

    static func shiftId(_ value: Any?, _ k: Int) -> Any? {
        guard k > 0, let text = value as? String, let dot = text.firstIndex(of: "."),
              let offset = Int(text[..<dot]), text[text.index(after: dot)...].allSatisfy(\.isNumber),
              !text[text.index(after: dot)...].isEmpty else { return value }
        return "\(offset + (k << shift))\(text[dot...])"
    }

    // Codex 副本继承的历史在第一段自己的记录之前，负偏移仍属于第一段。
    static func split(_ value: Int) -> (Int, Int) {
        value < 0 ? (0, value) : (value >> shift, value & (seg - 1))
    }

    /// 第 k 段的对话项改成拼接后的样子：行偏移、图片引用加基数；交接提示那句不显示
    static func shiftItems(_ items: [[String: Any]], _ k: Int) -> [[String: Any]] {
        guard k > 0 else { return items }
        return items.compactMap { item in
            if item["t"] as? String == "user",
               (item["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(handoffMark) { return nil }
            var item = item
            item["id"] = shiftId(item["id"], k)
            for field in ["images", "userImages", "refs"] {
                if let list = item[field] as? [Any] {
                    item[field] = list.map { entry -> Any in
                        guard var dict = entry as? [String: Any], dict["ref"] != nil else { return entry }
                        dict["ref"] = shiftId(dict["ref"], k)
                        return dict
                    }
                }
            }
            return item
        }
    }

    /// 第 k 段开头那一行：「以下由 某某 接着做」
    func divider(_ head: String, _ k: Int) -> [String: Any] {
        let seg: Seg? = locked {
            guard let segs = chains[head]?.segs, k > 0, k <= segs.count else { return nil }
            return segs[k - 1]
        }
        let devices = Set([Self.split(key: head).source] + locked { chains[head]?.segs.map(\.sourceId) ?? [] })
        // 换过电脑的：写上是哪台电脑上的
        let name = devices.count > 1 ? Self.label(seg?.agent, seg?.sourceId ?? "") : Self.agentName(seg?.agent)
        return ["id": "\((k << Self.shift) - 1).0", "t": "event", "level": "info", "ts": seg?.at ?? 0,
                "text": "以下由 \(name) 接着做",
                "relay": ["agent": seg?.agent ?? "", "from": seg?.from ?? "", "name": name, "prompt": seg?.prompt ?? ""] as [String: Any]]
    }

    typealias Fetch = (_ key: String, _ before: Int?, _ beforeTs: Int64?, _ limit: Int,
                       _ done: @escaping (Result<(items: [[String: Any]], hasMore: Bool), RemoteError>) -> Void) -> Void

    /// 拼接的对话记录：从最后一段往前，一段取完了插分隔行、接着取前一段，凑够 limit 为止
    func history(_ head: String, before: Int?, beforeTs: Int64?, limit: Int, fetch: @escaping Fetch,
                 done: @escaping (Result<(items: [[String: Any]], hasMore: Bool), RemoteError>) -> Void) {
        let keys = keys(head)
        var k: Int
        var local: Int?
        if let before {
            let parts = Self.split(before)
            k = min(parts.0, keys.count - 1)
            local = parts.1
            if k > 0, local == 0 { k -= 1; local = nil }   // 这一段已经翻到头
            else if local == Self.seg - 1 { local = nil }   // 分隔行的位置：前一段的最新一页
        } else {
            k = keys.count - 1
        }
        var items: [[String: Any]] = []
        var remaining = max(1, limit)
        func step() {
            page(head, k, local: local, beforeTs: beforeTs, limit: remaining, fetch: fetch) { result in
                guard case .success(let page) = result else {
                    // 前一段所在的电脑离线：已经取到的照常给，往前翻时再试
                    if case .failure(let error) = result { done(items.isEmpty ? .failure(error) : .success((items, true))) }
                    return
                }
                let got = Self.shiftItems(page.items, k)
                items += got
                if page.hasMore { done(.success((items, true))); return }
                if k == 0 { done(.success((items, false))); return }
                var mark = self.divider(head, k)
                // 各端按时间排序：分隔行一定排在这一段最早那条前面
                if let first = got.compactMap({ ($0["ts"] as? NSNumber)?.doubleValue }).filter({ $0 > 0 }).min(),
                   ((mark["ts"] as? Double) ?? 0) == 0 || ((mark["ts"] as? Double) ?? 0) >= first {
                    mark["ts"] = first - 1
                }
                items.append(mark)
                remaining -= got.count
                if remaining < 10 { done(.success((items, true))); return }
                k -= 1
                local = nil
                step()
            }
        }
        step()
    }

    /// 对话项的行偏移；没有的（o 开头的图、插件自己的编号）nil
    private static func offset(of item: [String: Any]) -> Int? {
        let parts = (item["id"] as? String ?? "").split(separator: ".")
        guard parts.count == 2, parts[1].allSatisfy(\.isNumber) else { return nil }
        return Int(parts[0])
    }

    /// 第 k 段的一页（原始偏移），以及这一段里前面还有没有。
    /// 交接回来的会话前后两段在同一个记录文件里：后一段从 base 开始，前一段到下一次交回来的 base 为止；
    /// 交出去以后它自己冒出来的（晚于下一段的发起时间，见 handedAt）去掉。一整页都被去掉时接着往前取
    private func page(_ head: String, _ k: Int, local: Int?, beforeTs: Int64?, limit: Int, fetch: @escaping Fetch,
                      done: @escaping (Result<(items: [[String: Any]], hasMore: Bool), RemoteError>) -> Void) {
        let keys = keys(head), segs = locked { chains[head]?.segs ?? [] }
        guard k < keys.count, let key = keys[k] else { done(.success(([], false))); return }
        let returned = k > 0 && keys[..<k].contains(key)
        let low = returned ? segs[k - 1].base ?? 0 : 0
        let lowTs = returned ? segs[k - 1].at : 0
        let highTs = k < segs.count ? segs[k].at : nil
        var local = local, beforeTs = beforeTs, limit = limit
        if local == nil, let again = keys.indices.first(where: { $0 > k && keys[$0] == key }), let base = segs[again - 1].base, base > 0 {
            local = base
            beforeTs = Int64(highTs ?? 0) + 1
        }
        func inside(_ item: [String: Any]) -> Bool {
            let ts = (item["ts"] as? NSNumber)?.doubleValue
            // 交接提示那句不显示：在这里就去掉，整页只有它时会接着往前取
            if k > 0, item["t"] as? String == "user",
               (item["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(Self.handoffMark) { return false }
            if let highTs, let ts, ts > highTs { return false }
            guard returned else { return true }
            if low > 0, let offset = Self.offset(of: item) { return offset >= low }
            return (ts ?? .infinity) >= lowTs
        }
        var tries = 0
        func next() {
            tries += 1
            fetch(key, local, local == nil ? nil : beforeTs, limit) { result in
                guard case .success(let page) = result else { done(result); return }
                let kept = page.items.filter(inside)
                let oldest = page.items.compactMap(Self.offset(of:)).min()
                let first = page.items.compactMap { ($0["ts"] as? NSNumber)?.doubleValue }.filter { $0 > 0 }.min()
                var reached = false
                if returned {
                    if low > 0, let oldest { reached = oldest <= low } else if let first { reached = first < lowTs }
                }
                let more = page.hasMore && !reached
                guard kept.isEmpty, more, let oldest, tries < 60 else { done(.success((kept, more))); return }
                local = oldest
                beforeTs = first.map { Int64($0) }
                limit = 400
                next()
            }
        }
        next()
    }

    /// 拼接后的图片引用 → (会话 key, 原引用)
    func mediaTarget(_ head: String, _ ref: String) -> (String, String) {
        let keys = keys(head)
        guard let dot = ref.firstIndex(of: "."), let offset = Int(ref[..<dot]) else { return (current(head), ref) }
        let (k0, local) = Self.split(offset)
        let k = min(k0, keys.count - 1)
        return (keys[k] ?? current(head), "\(local)\(ref[dot...])")
    }

    /// 撤回改动这类带行偏移的操作 → (会话 key, 段里的偏移)
    func offsetTarget(_ head: String, _ offset: Int) -> (String, Int) {
        let keys = keys(head)
        let (k0, local) = Self.split(offset)
        let k = min(k0, keys.count - 1)
        return (keys[k] ?? current(head), local)
    }

    // MARK: - 推送

    /// 按会话自己的 key 发的增量：交接回原会话以后，它现在是链上靠后的一段，偏移也要加那一段的基数（历史记录里就是这么给的）
    func ownItems(_ key: String, _ items: [[String: Any]]) -> [[String: Any]] {
        guard locked({ chains[key] != nil }) else { return items }
        return Self.shiftItems(items, keys(key).lastIndex { $0 == key } ?? 0)
    }

    /// 接手会话的增量、正在生成的文字、重置：按原会话的 key 再发一份（主线程调用）
    func mirror(_ event: String, key: String, payload: [String: Any]) {
        guard let head = head(of: key), head != key else { return }
        let k = keys(head).lastIndex { $0 == key } ?? 0
        var out = payload
        out["key"] = head
        if event == "entries" {
            let items = Self.shiftItems(payload["items"] as? [[String: Any]] ?? [], k)
            guard !items.isEmpty else { return }
            out["items"] = items
        }
        AppState.shared.mobile.publish(event: event, payload: out)
    }

    // MARK: - 接口 /api/relay?key=

    func handle(_ request: HTTPRequest, respond: @escaping (HTTPResponse) -> Void) {
        let key = request.query["key"] ?? ""
        if request.method == "GET" {
            let head = head(of: key)
            let chain: Chain? = head.flatMap { h in locked { chains[h] } }
            let chainJSON = chain.flatMap { try? JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) } ?? [:]
            respond(.json(["ok": true, "key": head.map { $0 as Any } ?? NSNull(), "chain": chainJSON, "current": head.map(current) ?? key]))
            return
        }
        let body = request.jsonBody ?? [:]
        DispatchQueue.main.async {
            let answer = { (status: Int, reply: [String: Any]) in
                respond(status == 200 ? .json(reply) : .error(reply["error"] as? String ?? "接力失败", status: status))
            }
            if let to = body["backTo"] as? String, !to.isEmpty { self.back(key: key, to: to, consent: body["projectConsent"] as? [String: String], done: answer); return }
            if body["fork"] as? Bool == true {
                self.fork(key: key, agent: body["agent"] as? String ?? "", sourceId: body["sourceId"] as? String, done: answer); return
            }
            self.start(key: key, agent: body["agent"] as? String ?? "", testKey: Delivery.dryRun ? body["testKey"] as? String : nil,
                       sourceId: body["sourceId"] as? String, consent: body["projectConsent"] as? [String: String], done: answer)
        }
    }
}
