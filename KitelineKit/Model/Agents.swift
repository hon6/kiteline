import Foundation

/// 子 agent、后台任务（Agent map）和权限模式

// MARK: 子 agent / 后台任务（/api/agents）

struct SubagentInfo: Decodable, Identifiable, Hashable {
    struct ToolCall: Decodable, Hashable { var name: String; var brief: String? }

    var id: String
    var description: String
    var agentType: String?
    var model: String?
    var requestShape: String?
    var depth: Int
    var finished: Bool
    var startedAt: Double?
    var endedAt: Double?
    var tokens: Int
    var prompt: String
    var tools: [ToolCall]
    var report: String
    /// 谁派的：main = 主 agent，否则是另一个子 agent 的 id
    var parent: String

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        id = c.text("id") ?? UUID().uuidString
        description = c.text("description") ?? L("子 agent")
        agentType = c.text("agentType"); model = c.text("model"); requestShape = c.text("requestShape")
        depth = max(1, c.int("depth"))
        finished = c.truthy("finished")
        startedAt = c.one("startedAt"); endedAt = c.one("endedAt")
        tokens = c.int("tokens")
        prompt = c.text("prompt") ?? ""; tools = c.list("tools"); report = c.text("report") ?? ""
        parent = c.text("parent") ?? "main"
    }

    /// 「1m 23s」：做完的按首尾时间，还在跑的算到现在
    var duration: String { AgentFormat.span(startedAt, finished ? endedAt : nil) }
}

struct BackgroundTask: Decodable, Identifiable, Hashable {
    var id: String
    var description: String
    var command: String
    /// running / completed / failed / killed
    var status: String
    var startedAt: Double?
    var endedAt: Double?
    var summary: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        id = c.text("id") ?? UUID().uuidString
        description = c.text("description") ?? L("后台命令")
        command = c.text("command") ?? ""
        status = c.text("status") ?? "running"
        startedAt = c.one("startedAt"); endedAt = c.one("endedAt"); summary = c.text("summary")
    }

    var running: Bool { status == "running" }
    var duration: String { AgentFormat.span(startedAt, running ? nil : endedAt) }
    var statusText: String { ["running": L("运行中"), "completed": L("已完成"), "failed": L("失败"), "killed": L("已停止")][status] ?? status }
}

struct AgentsReply: Decodable {
    var agents: [SubagentInfo]
    var tasks: [BackgroundTask]

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        agents = c.list("agents"); tasks = c.list("tasks")
    }
}

enum AgentFormat {
    /// 开始到结束（没结束就到现在）的时长：「45s」「1m 23s」「1h 5m」
    static func span(_ start: Double?, _ end: Double?) -> String {
        guard let start else { return "" }
        let stop = end ?? Date().timeIntervalSince1970 * 1000
        return Format.duration(max(0, Int((stop - start) / 1000)))
    }

    /// 「39.2k」「1.2M」
    static func tokens(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000) }
        if n >= 1000 { return String(format: "%.1fk", Double(n) / 1000) }
        return "\(n)"
    }
}

// MARK: 权限模式（Claude Code 里 ⇧Tab 依次切换）

enum PermissionMode: String, CaseIterable, Identifiable {
    case manual = "default"
    case acceptEdits
    case plan
    case auto

    var id: String { rawValue }

    var title: String {
        switch self {
        case .manual: return L("手动")
        case .acceptEdits: return L("自动接受编辑")
        case .plan: return L("计划")
        case .auto: return L("自动")
        }
    }

    var detail: String {
        switch self {
        case .manual: return L("每次修改文件前均需确认")
        case .acceptEdits: return L("修改文件无需确认，其他操作照常确认")
        case .plan: return L("先分析代码并制定计划，经你批准后再执行")
        case .auto: return L("通过安全检查的操作自动放行，存在风险的操作需要确认")
        }
    }

    var symbol: String {
        switch self {
        case .manual: return "hand.raised"
        case .acceptEdits: return "chevron.left.forwardslash.chevron.right"
        case .plan: return "list.bullet.clipboard"
        case .auto: return "bolt"
        }
    }

    /// ⇧Tab 的顺序（和 VS Code 里模式菜单的顺序一样）
    static let cycle: [PermissionMode] = [.manual, .acceptEdits, .plan, .auto]

    /// 对话记录里的值；没记过（老版本或还没说过话）当作手动；跳过所有确认的模式不在 ⇧Tab 里，返回 nil
    static func from(_ raw: String?) -> PermissionMode? {
        guard let raw else { return .manual }
        return PermissionMode(rawValue: raw)
    }
}

enum EffortLevel {
    static var all: [(id: String, name: String)] { [("auto", L("自动")), ("low", L("低")), ("medium", L("中")), ("high", L("高")), ("xhigh", L("超高")), ("max", L("最高"))] }
    /// 别家 agent 才有的档（Codex：minimal、ultra、persistent）：只用来显示名字，不进 Claude 的滑块
    static var extra: [(id: String, name: String)] { [("none", L("不思考")), ("minimal", L("极低")), ("ultra", L("极致")), ("persistent", L("持续"))] }

    static func name(_ id: String?) -> String { (all + extra).first { $0.id == (id ?? "auto") }?.name ?? (id ?? L("自动")) }
}

/// 别家 agent（Codex）的模型、思考强度、权限模式（watcher 的 agentOptions）：现在用的 + 能选的。
/// models 来自 Codex 自己缓存的模型列表（各带支持的强度），modes 是 CodexMode 的四档；pending = 切了还没用上（下一轮起）
struct AgentOptions: Codable, Hashable {
    struct Model: Codable, Hashable, Identifiable {
        var id: String
        var name: String
        var efforts: [String]?
        var effort: String?
    }
    var model: String?
    var effort: String?
    var mode: String?
    var pending: Bool?
    var models: [Model]?
    var modes: [String]?
    var asyncQuestion: ChatItem?

    func name(of id: String?) -> String {
        guard let id else { return "" }
        return models?.first { $0.id == id }?.name ?? id
    }
    /// 这个模型能选的强度（不知道就按常见的几档）
    func efforts(of id: String?) -> [String] {
        let found = models?.first { $0.id == id }?.efforts ?? []
        return found.isEmpty ? ["low", "medium", "high", "xhigh"] : found
    }
}

/// Codex 的权限模式（同它的 /permissions 菜单）
enum CodexMode {
    static let all = ["read-only", "workspace", "auto-review", "full-access"]

    static func title(_ id: String?) -> String {
        switch id {
        case "read-only": return L("只读")
        case "workspace": return L("需要批准")
        case "auto-review": return L("自动批准")
        case "full-access": return L("完全访问")
        default: return L("默认模式")
        }
    }

    static func detail(_ id: String) -> String {
        switch id {
        case "read-only": return L("只能读取项目文件，修改文件或访问网络前需要你批准")
        case "workspace": return L("可读写项目文件、运行命令；访问网络或修改项目外的文件前需要你批准")
        case "auto-review": return L("由 Codex 自动审查操作，只有可能有风险的才需要你批准")
        default: return L("可修改项目外的文件、访问网络，全程无需批准，请谨慎使用")
        }
    }

    static func symbol(_ id: String?) -> String {
        switch id {
        case "read-only": return "eye"
        case "workspace": return "hand.raised"
        case "auto-review": return "checkmark.shield"
        case "full-access": return "exclamationmark.shield"
        default: return "shield"
        }
    }
}

// MARK: 模型（Claude Code 里的 /model）

enum ModelChoice {
    /// 默认列出的（同 Claude Code 里的模型菜单）。Claude Code 出了新版本、用户在 VS Code 或终端里用过以后，
    /// choices 会按各会话实际在用的模型自动换成更新的版本，不用等 Kiteline 发版
    static let defaults = ["claude-fable-5-2", "claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"]

    /// claude-fable-5-2 / claude-opus-4-8[1m] / claude-haiku-4-5-20251001 → (fable, [5, 2])；不是 Claude 的模型返回 nil
    static func parse(_ id: String) -> (family: String, version: [Int])? {
        let raw = id.lowercased()
        guard raw.hasPrefix("claude-") else { return nil }
        let parts = (raw.dropFirst("claude-".count).split(separator: "[").first ?? "").split(separator: "-", omittingEmptySubsequences: false)
        guard let family = parts.first, !family.isEmpty, family.allSatisfy(\.isLetter) else { return nil }
        let version = parts.dropFirst().prefix { !$0.isEmpty && $0.count <= 2 && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }
            .compactMap { Int($0) }
        return version.isEmpty ? nil : (String(family), version)
    }

    static func id(_ family: String, _ version: [Int]) -> String { "claude-\(family)-" + version.map(String.init).joined(separator: "-") }

    /// 菜单里列哪些：每一家取默认和各会话在用的里面最新的版本；这个会话现在用的是旧版本时也列上（打着勾，看得清现在是哪个）
    static func choices(seen: [String?], current: String?) -> [(id: String, name: String)] {
        var best: [String: [Int]] = [:], order: [String] = []
        for raw in defaults + seen.compactMap({ $0 }) {
            guard let parsed = parse(raw) else { continue }
            if best[parsed.family] == nil { order.append(parsed.family) }
            if best[parsed.family].map({ $0.lexicographicallyPrecedes(parsed.version) }) ?? true { best[parsed.family] = parsed.version }
        }
        var ids = order.compactMap { family in best[family].map { id(family, $0) } }
        if let current, let now = parse(current), !ids.contains(id(now.family, now.version)),
           let at = ids.firstIndex(where: { parse($0)?.family == now.family }) {
            ids.insert(id(now.family, now.version), at: at + 1)
        }
        return ids.map { ($0, modelName($0)) }
    }
}

extension AppModel {
    /// 会话现在是哪个模式：刚在手机上切过、Claude Code 还没在记录里写下新模式（要等你下一句话）时，先按切过去的算
    func permissionMode(_ key: String) -> PermissionMode? {
        let server = session(key)?.permissionMode
        if let override = chat(key).modeOverride, override.baseline == server { return override.mode }
        return PermissionMode.from(server)
    }

    /// 会话现在用的模型：刚在手机上换过、Claude 还没用新模型回过话时，按换过去的算
    func currentModel(_ key: String) -> String? {
        let used = modelBaseline(session(key))
        let chat = chat(key)
        if let override = chat.modelOverride, override.baseline == used, !chat.sendFailed(override.send) { return override.model }
        return used
    }

    /// 换模型：让这个会话执行 /model（和在 VS Code 输入框里打一样，只改这个会话）。不在对话里挂一条消息，界面上马上按新的显示
    func setModel(_ key: String, _ id: String, _ name: String) {
        guard let session = session(key), session.canReply else { flash(L("此会话不支持远程操作")); return }
        let chat = chat(key)
        chat.pending.removeAll { $0.isFailed && $0.text.hasPrefix("/model") }   // 老版本留下的没发出去的 /model 被这次取代了
        let sent = sendSetting(key, "/model \(id)", done: session.isBusy ? L("已切换为 %@，下一步起生效", "\(name)") : L("已切换为 %@", "\(name)")) { [weak chat] in
            if chat?.modelOverride?.model == id { chat?.modelOverride = nil }
        }
        chat.modelOverride = (id, modelBaseline(session), sent)
    }

    /// 会话自己报的模型：Codex 这类看 agentOptions（watcher 从对话记录读的，切过的也算上），Claude Code 看用量里的
    func modelBaseline(_ session: SessionInfo?) -> String? {
        session?.agentOptions?.model ?? session?.usage?.model
    }

    /// 会话自己报的思考强度：同 modelBaseline
    func effortBaseline(_ session: SessionInfo?) -> String? {
        session?.agentOptions?.effort ?? session?.effort
    }

    /// 菜单、输入框下面那颗按钮上的模式：Codex 显示它的四档，Claude Code 显示 ⇧Tab 那几档（nil = 跳过所有确认）
    func modeBadge(_ key: String) -> (symbol: String, title: String) {
        if session(key)?.agentOptions != nil {
            let mode = agentMode(key)
            return (CodexMode.symbol(mode), CodexMode.title(mode))
        }
        let mode = permissionMode(key)
        return (mode?.symbol ?? "exclamationmark.shield", mode?.title ?? L("跳过所有确认"))
    }

    /// Codex 现在的权限模式：刚在手机上切过、watcher 还没报出来时按切过去的算
    func agentMode(_ key: String) -> String? {
        let server = session(key)?.agentOptions?.mode
        let chat = chat(key)
        if let override = chat.agentModeOverride, override.baseline == server, !chat.sendFailed(override.send) { return override.mode }
        return server
    }

    /// 切 Codex 的权限模式：发 /permissions <档>，watcher 替你在 Codex 里切（Kiteline 终端里的会话）或下一条消息带上
    func setAgentMode(_ key: String, _ mode: String) {
        guard let session = session(key), session.canReply else { flash(L("此会话不支持远程操作")); return }
        guard mode != agentMode(key) else { return }
        let name = CodexMode.title(mode)
        let done = session.isBusy ? L("已切换为 %@，本轮结束后生效", "\(name)") : L("已切换为 %@", "\(name)")
        let sent = sendSetting(key, "/permissions \(mode)", done: done, succeeded: { [weak chat = chat(key)] in
            #if KITELINE_MAC
            guard session.agent == "codex", let cwd = session.cwd, chat?.agentModeOverride?.mode == mode else { return }
            var choice = CodexDraftMode(sourceId: session.sourceId, cwd: cwd)
            choice.value = mode
            choice.remember()
            #endif
        }) { [weak chat = chat(key)] in
            if chat?.agentModeOverride?.mode == mode { chat?.agentModeOverride = nil }
        }
        chat(key).agentModeOverride = (mode, session.agentOptions?.mode, sent)
    }

    /// 设置类的命令（/model、/effort）交给电脑上的会话执行，不走发消息那一套（11-20 反馈：以前点了之后排成一条消息挂在输入框上方，
    /// 不好用，要和 VS Code 里切换一样）。Claude 正忙时电脑端的送达插件让这一轮接下来的请求直接按新设置发，这一轮做完再执行命令本身；
    /// 会话还是旧版插件时照旧排到这一轮做完（回 later，队列里看得到）。回这次的编号（记在界面的临时显示上）；没成时调 failed 把显示改回去
    private func sendSetting(_ key: String, _ text: String, done: String, succeeded: @escaping () -> Void = {}, failed: @escaping () -> Void) -> String {
        let cid = "set-" + String(Int(Date().timeIntervalSince1970 * 1000), radix: 36) + String(Int.random(in: 0..<1_000_000), radix: 36)
        Task {
            do {
                let reply = try await api.post("/api/send", ["key": key], body: ["text": text, "images": [], "files": [], "override": false, "cid": cid])
                let submitted = reply["submitted"] as? Bool ?? false
                if !submitted {
                    failed()
                    flash(reply["message"] as? String ?? L("未能切换，请稍后重试"))
                } else if reply["later"] as? Bool == true {
                    flash(L("Claude 正在工作，本轮结束后生效"))
                } else {
                    succeeded()
                    flash(done)
                }
            } catch {
                failed()
                show(error)
            }
        }
        return cid
    }

    /// 会话现在的思考等级：刚发过 /effort、记录里还没认出来时（Claude 在忙要等这一轮做完才执行），先按发过去的算
    func currentEffort(_ key: String) -> String? {
        let server = effortBaseline(session(key))
        let chat = chat(key)
        if let override = chat.effortOverride, override.baseline == server, !chat.sendFailed(override.send) { return override.effort }
        return server
    }

    func currentUltracode(_ key: String) -> Bool {
        let server = session(key)?.ultracode == true
        let chat = chat(key)
        if let override = chat.ultracodeOverride, override.baseline == server, !chat.sendFailed(override.send) { return override.on }
        return server
    }

    /// 思考等级（level）/ Ultracode（ultracode）：发一条 /effort。界面上马上按新的显示；和现在（含还在等生效的）一样就不发，免得连点发出一串
    func setEffort(_ key: String, level: String? = nil, ultracode: Bool? = nil, _ name: String) {
        guard let session = session(key), session.canReply else { flash(L("此会话不支持远程操作")); return }
        let chat = chat(key)
        let arg: String
        if let level {
            guard level != (currentEffort(key) ?? "auto") else { return }
            arg = level
        } else if let ultracode {
            guard ultracode != currentUltracode(key) else { return }
            arg = ultracode ? "ultracode on" : "ultracode off"
        } else { return }
        // 老版本留下的没发出去的 /effort 被这次取代了：拿掉，别挂在对话底下
        chat.pending.removeAll { $0.isFailed && $0.text.hasPrefix("/effort") }
        // 思考等级是跟着你说的话走的：Claude 正忙时这一轮接下来只有工具结果，新等级这一轮做完（下一句话起）才用上。
        // 换模型不一样，下一次请求就换（11-20 用真的 Claude Code 2.1.329 加假模型实测）
        let done = session.isBusy ? L("已切换为 %@，本轮结束后生效", "\(name)") : L("已切换为 %@", "\(name)")
        let id = sendSetting(key, "/effort \(arg)", done: done) { [weak chat] in
            if level != nil, chat?.effortOverride?.effort == level { chat?.effortOverride = nil }
            if ultracode != nil, chat?.ultracodeOverride?.on == ultracode { chat?.ultracodeOverride = nil }
        }
        if let level { chat.effortOverride = (level, effortBaseline(session), id) }
        if let ultracode { chat.ultracodeOverride = (ultracode, session.ultracode == true, id) }
    }

    // MARK: 新会话页选的设置（同 Mac KitelineKit.afterDraftStart、小程序 conn.planLaunch）

    /// 新会话页发出去后登记。新会话出现、能回复了：启动时没带上的权限模式、模型、思考等级在会话里切（电脑端改在 VS Code 里开、老版本电脑端）；
    /// Ultracode 发 /effort ultracode on；设了目标时第一句是 /goal，输入框里写的字、图这时发。放在数据层：发完离开新会话页也照样做完
    func planLaunch(_ plan: LaunchPlan) {
        launchPlans.append(plan)
        runLaunchPlans()
    }

    func runLaunchPlans() {
        guard !launchPlans.isEmpty else { return }
        var keep: [LaunchPlan] = []
        for var plan in launchPlans {
            guard Date() < plan.until else { continue }
            let hit = plan.key.flatMap { key in sessions.first { $0.key == key } }
                // 先认预定编号，认不到再认这个目录里发送之后才起的（同 awaitNewSession）
                ?? (plan.expectId.isEmpty ? nil : sessions.first { $0.key == plan.sourceId + "#" + plan.expectId })
                ?? (!plan.expectId.isEmpty && Date().timeIntervalSince(plan.sent) < 20 ? nil : sessions.filter { session in   // 有编号时先等它 20 秒
                    !plan.known.contains(session.key) && session.sourceId == plan.sourceId
                        && (session.cwd == plan.cwd || (session.cwd ?? "").hasPrefix(plan.cwd + "/"))
                        && AppModel.started(session.startedAt, after: plan.sent)
                }.max(by: { ($0.startedAt ?? 0) < ($1.startedAt ?? 0) }))   // 有几个取最晚起的
            guard let session = hit else { keep.append(plan); continue }
            plan.key = session.key
            guard session.canReply else { keep.append(plan); continue }
            applyLaunch(session, plan)
        }
        launchPlans = keep
    }

    private func applyLaunch(_ session: SessionInfo, _ plan: LaunchPlan) {
        let key = session.key
        let chat = chat(key)
        // 电脑端预先定好的编号对上了 = 后台启动时已当启动参数带上：不再切，只让输入框下面那排先按选的显示（Claude 回话前记录里还没有模型）
        let carried = plan.launched && !plan.expectId.isEmpty && key.hasSuffix("#" + plan.expectId)
        if carried {
            if let id = plan.model { chat.modelOverride = (id, session.usage?.model, "launch") }
            if let level = plan.effort { chat.effortOverride = (level, session.effort, "launch") }
        } else {
            if let id = plan.model { setModel(key, id, modelName(id)) }
            if let level = plan.effort { setEffort(key, level: level, EffortLevel.name(level)) }
        }
        if plan.ultracode { setEffort(key, ultracode: true, "Ultracode") }
        Task {
            if !carried, let mode = plan.mode { await setPermissionMode(key, mode) }
            if let text = plan.followUp, !text.isEmpty || !plan.images.isEmpty {
                _ = send(key, text: text, images: plan.images.map { ($0.name, $0.data, $0.preview) })
            }
        }
    }

    /// 切权限模式：替你在 Claude Code 里按 ⇧Tab，按到目标那一档
    func setPermissionMode(_ key: String, _ target: PermissionMode) async {
        guard let session = session(key), session.canReply else { flash(L("此会话不支持远程操作")); return }
        guard let current = permissionMode(key) else {
            flash(L("此会话当前为「跳过所有确认」模式，需在电脑上切换"))
            return
        }
        let from = PermissionMode.cycle.firstIndex(of: current) ?? 0
        let to = PermissionMode.cycle.firstIndex(of: target) ?? 0
        let presses = (to - from + PermissionMode.cycle.count) % PermissionMode.cycle.count
        guard presses > 0 else { return }
        do {
            try await api.post("/api/key", ["key": key], body: ["key": "shift+tab", "times": presses])
            chat(key).modeOverride = (target, session.permissionMode)
            flash(L("已切换至「%@」", "\(target.title)"))
        } catch {
            show(error)
        }
    }
}

/// 新会话页发出去后、等会话出来再做的（见 AppModel.planLaunch）
/// 关闭的会话页输入框下面那排选的启动设置（同新会话页那排）：发消息恢复会话时，权限模式、模型、思考等级
/// 当后台恢复的启动参数带上（电脑回 launched）；带不上的（VS Code 里恢复、老版本电脑端）会话接上后照 LaunchPlan 再切。
/// 设了目标：先发 /goal，写的话随后发
struct ResumeTune: Hashable {
    var codex = false
    var agentMode: String?
    var mode: PermissionMode?
    var model: String?
    var effort: String?
    var ultracode = false
    var goal: String?

    var isSet: Bool { agentMode != nil || mode != nil || model != nil || effort != nil || ultracode || goal != nil }
    /// 给电脑的 launch {mode, model, effort}
    var launch: [String: String] {
        var out: [String: String] = [:]
        if let selected = codex ? agentMode : mode?.rawValue { out["mode"] = selected }
        if let model { out["model"] = model }
        if let effort { out["effort"] = effort }
        return out
    }
}

struct LaunchPlan {
    let sourceId: String
    let cwd: String
    let known: Set<String>
    let until: Date
    /// 电脑端预先定好的会话编号、启动设置是否已带上（new-session 回的 sessionId / launched）
    let expectId: String
    let launched: Bool
    let mode: PermissionMode?
    let model: String?
    let effort: String?
    let ultracode: Bool
    /// 设了目标时：第一句发的是 /goal，输入框里写的字、图等会话出来再发（nil = 不用补发）
    let followUp: String?
    let images: [ComposeAttachment]
    var key: String?
    /// 什么时候发的：没有预定编号时只认这之后起的会话
    var sent = Date()
}
