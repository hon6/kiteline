import Foundation

// 工单模式（电脑上 Sources/Desk.swift / 电脑端 desk.py 转给本机 watcher 里的引擎，/api/desk/* + 实时通道的 desk 事件）：
// 企业微信 / 飞书机器人当客服，按人分开的对话、AI 客服只排查，确是系统问题以提问人名义建单、自动开会话处理；
// 处理会话交了会话反馈和测试报告 → 待发版，团队发版后点「已完成」→ 客服告知提问人。
// 各端打开工单页时先显示上次的（存手机上），后台再取新的；desk 事件只带角标，收到再来取。

struct DeskChannel: Decodable, Identifiable, Hashable {
    var id: String
    var kind: String
    var name: String
    /// connecting / online / error / stopped
    var status: String
    var error: String

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        id = c.text("id") ?? ""
        kind = c.text("kind") ?? ""
        name = c.text("name") ?? ""
        status = c.text("status") ?? ""
        error = c.text("error") ?? ""
    }

    var kindName: String { DeskChannel.kindName(kind) }
    static func kindName(_ kind: String) -> String {
        switch kind {
        case "wecom": return L("企业微信")
        case "feishu": return L("飞书")
        case "wxkf": return L("微信客服")
        default: return kind
        }
    }
    /// 列表里的小标：企微 / 飞书 / 微信
    static func shortName(_ kind: String) -> String {
        switch kind {
        case "wecom": return L("企微")
        case "feishu": return L("飞书")
        case "wxkf": return L("微信")
        default: return kind
        }
    }
}

struct DeskConv: Decodable, Identifiable, Hashable {
    var id: String
    var channel: String
    var kind: String
    var user: String
    var name: String
    var group: Bool
    var chat: String
    var createdAt: Double
    var lastAt: Double
    var lastText: String
    var lastRole: String
    var openedAt: Double
    var userAt: Double
    /// 要你介入：blocked（回复被拦下）/ error（客服出错）/ handoff（需要你插话）
    var attention: String
    var attentionNote: String
    var tickets: [String]
    var unread: Int
    var online: Bool
    /// 客服正在回复
    var busy: Bool
    /// 客服此刻在做什么（思考中… / 正在核实信息…，提问人那边显示的同一句）；不在回复时为空
    var working: String
    var channelName: String
    /// 一键指派：哪条「转给同事」（事件 id）转成了哪张工单
    var handoffTickets: [String: String]

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        id = c.text("id") ?? ""
        channel = c.text("channel") ?? ""
        kind = c.text("kind") ?? ""
        user = c.text("user") ?? ""
        name = c.text("name") ?? ""
        group = c.truthy("group")
        chat = c.text("chat") ?? ""
        createdAt = c.num("createdAt")
        lastAt = c.num("lastAt")
        lastText = c.text("lastText") ?? ""
        lastRole = c.text("lastRole") ?? ""
        openedAt = c.num("openedAt")
        userAt = c.num("userAt")
        attention = c.text("attention") ?? ""
        attentionNote = c.text("attentionNote") ?? ""
        tickets = c.list("tickets")
        unread = c.int("unread")
        online = c.truthy("online")
        busy = c.truthy("busy")
        working = c.text("working") ?? ""
        channelName = c.text("channelName") ?? ""
        handoffTickets = c.one("handoffTickets") ?? [:]
    }

    var displayName: String { name.isEmpty ? user : name }
    var initial: String { String(displayName.prefix(1)).uppercased() }
    /// 打开了窗口还没说过话
    var onlyOpened: Bool { userAt == 0 && openedAt > 0 }
    var latest: Double { max(lastAt, openedAt) }
    /// 「企微 · 群聊」「飞书 · 私聊」
    var placeLine: String {
        "\(DeskChannel.shortName(kind)) · \(group ? L("群聊") : L("私聊"))"
    }
}

struct DeskTest: Decodable, Hashable {
    var name: String
    var ok: Bool
    var result: String

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        name = c.text("name") ?? ""
        ok = c.truthy("ok")
        result = c.text("result") ?? ""
    }
}

/// 交付里的文件：在处理会话的记录里（/api/media?key=&ref=）
struct DeskFile: Decodable, Hashable {
    var key: String
    var ref: String
    var name: String
    var mime: String

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        key = c.text("key") ?? ""
        ref = c.text("ref") ?? ""
        name = c.text("name") ?? ""
        mime = c.text("mime") ?? ""
    }
}

struct DeskFeedback: Decodable, Hashable {
    var cause: String
    var change: String
    /// 处理会话写给提问人看的处理结果（ticket done --tell），完成告知里的 {处理}
    var tell: String
    var tests: [DeskTest]
    var passed: Int
    var report: DeskFile?
    var shots: [DeskFile]
    var at: Double

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        cause = c.text("cause") ?? ""
        change = c.text("change") ?? ""
        tell = c.text("tell") ?? ""
        tests = c.list("tests")
        passed = c.int("passed")
        report = c.one("report")
        shots = c.list("shots")
        at = c.num("at")
    }
}

struct DeskSession: Decodable, Hashable {
    var key: String
    var title: String
    var agent: String
    var cwd: String
    var machine: String
    var project: String
    /// 按哪条指派规则开的（「缺陷 · 手机端」）
    var rule: String
    /// 开会话的时间（「已用 6 分钟」）
    var at: Double

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        key = c.text("key") ?? ""
        title = c.text("title") ?? ""
        agent = c.text("agent") ?? ""
        cwd = c.text("cwd") ?? ""
        machine = c.text("machine") ?? ""
        project = c.text("project") ?? ((c.text("cwd") ?? "") as NSString).lastPathComponent
        rule = c.text("rule") ?? ""
        at = c.num("at")
    }
}

struct DeskAsker: Decodable, Hashable {
    var conv: String
    var name: String
    var kind: String
    var at: Double

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        conv = c.text("conv") ?? ""
        name = c.text("name") ?? ""
        kind = c.text("kind") ?? ""
        at = c.num("at")
    }
}

struct DeskEvent: Decodable, Hashable {
    var ts: Double
    var text: String

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        ts = c.num("ts")
        text = c.text("text") ?? ""
    }
}

/// 工单所属的项目（渠道绑的项目里选的）
struct DeskTicketProject: Decodable, Hashable {
    var name: String?
    var cwd: String?
    var sourceId: String?
    var machine: String?
}

struct DeskTicket: Decodable, Identifiable, Hashable {
    var id: String
    var title: String
    var kind: String
    var platform: String
    /// 给开发看的排查结论（只给团队看）
    var detail: String
    /// 给提问人看的通俗说明
    var plain: String
    /// 对方反馈的问题（对方的说法），处理完告知时填进「您之前反馈的「…」」；老工单没有就用标题
    var ask: String
    var askers: [DeskAsker]
    /// doing 处理中 / review 待发版 / done 已完成 / dropped 不处理
    var status: String
    /// 要你介入：assigning（正在指派）/ assign（指派没成）/ waiting（处理会话等你确认）/ error / stalled
    var attention: String
    var attentionNote: String
    var createdAt: Double
    var updatedAt: Double
    var doneAt: Double
    var session: DeskSession?
    var feedback: DeskFeedback?
    var history: [DeskEvent]
    /// 哪个项目的（机器人绑了项目时，客服建单带上）
    var project: DeskTicketProject?
    /// 提问人发的截图（建单时自动带上）：在哪条对话里、ref
    var images: [DeskAttachment]

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        id = c.text("id") ?? ""
        project = c.one("project")
        images = c.list("images")
        title = c.text("title") ?? ""
        kind = c.text("kind") ?? ""
        platform = c.text("platform") ?? ""
        detail = c.text("detail") ?? ""
        plain = c.text("plain") ?? ""
        ask = c.text("ask") ?? ""
        askers = c.list("askers")
        status = c.text("status") ?? "doing"
        attention = c.text("attention") ?? ""
        attentionNote = c.text("attentionNote") ?? ""
        createdAt = c.num("createdAt")
        updatedAt = c.num("updatedAt")
        doneAt = c.num("doneAt")
        session = c.one("session")
        feedback = c.one("feedback")
        history = c.list("history")
    }

    /// 要你介入（排在最前、算进角标）
    var needsYou: Bool { status == "doing" && !attention.isEmpty && attention != "assigning" && attention != "paused" }
    /// 团队点了「暂停」（处理会话已中断，等点「继续」）
    var paused: Bool { status == "doing" && attention == "paused" }
    var creator: String { askers.first?.name ?? "" }

    /// 告知提问人时说的「您之前反馈的「…」」：ask，老工单没有就用标题（去掉句末标点）
    var askText: String {
        let raw = (ask.isEmpty ? title : ask).trimmingCharacters(in: .whitespacesAndNewlines)
        return String(raw.split(whereSeparator: { "。！？!?\n".contains($0) }).first ?? Substring(raw)).trimmingCharacters(in: CharacterSet(charactersIn: "，,；;：: 「」"))
    }

    /// 完成告知里的 {处理}：「：」+ 处理结果（去掉句末标点）；处理会话没写就空（同 watcher desk_tell_text）
    var tellText: String {
        let tell = (feedback?.tell ?? "").trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "。.；;，, "))
        if tell.isEmpty { return "" }
        // 处理结果是英文就用英文冒号（同 watcher desk_tell_text，12-07）
        let cjk = tell.unicodeScalars.contains { (0x3000...0x9FFF).contains($0.value) || (0xFF00...0xFFEF).contains($0.value) }
        return (cjk ? "：" : ": ") + tell
    }

    var statusLabel: String {
        if needsYou { return attentionLabel }
        switch status {
        case "review": return L("待发版")
        case "done": return L("已完成")
        case "dropped": return L("不处理")
        default: return attention == "assigning" ? L("正在指派") : paused ? L("已暂停") : L("处理中")
        }
    }

    var attentionLabel: String {
        switch attention {
        case "waiting": return L("等你确认")
        case "error": return L("处理出错")
        case "stalled": return L("停滞了")
        case "assign": return L("要你指派")
        default: return L("要你介入")
        }
    }
}

struct DeskItem: Decodable, Identifiable, Hashable {
    var id: String
    var ts: Double
    /// user 提问人 / ai 客服 / team 团队插话 / query 内部核实 / event 打开窗口、建单、转同事 / note 备注
    var role: String
    var text: String
    var by: String
    var failed: Bool
    var blocked: Bool
    var reason: String
    var original: String
    var ticket: String
    var event: String
    /// 客服建议建单（ticket suggest）：要改什么，一键创建时用它当标题
    var suggestTitle: String
    /// 客服标了和这张没关闭的工单是同一件事（ticket suggest --same）：一键时默认补充给它
    var suggestSame: String
    var name: String
    var ok: Bool
    var params: [String: String]
    var welcome: Bool
    var rest: Bool
    var notice: Bool
    /// 提问人发来的、团队发出去的图片（存在值守电脑上，/api/desk/media?key=<对话>&ref=）
    var images: [ChatImage]
    /// 文件：原文件名、大小
    var files: [DeskAttachment]
    /// 没下载下来的图片 / 文件（链接过期、飞书没开下载权限……）
    var missing: [DeskAttachment]

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        id = c.text("id") ?? UUID().uuidString
        ts = c.num("ts")
        role = c.text("role") ?? ""
        text = c.text("text") ?? ""
        by = c.text("by") ?? ""
        failed = c.truthy("failed")
        blocked = c.truthy("blocked")
        reason = c.text("reason") ?? ""
        original = c.text("original") ?? ""
        ticket = c.text("ticket") ?? ""
        event = c.text("event") ?? ""
        suggestTitle = (c.one("suggest") as [String: String]?)?["title"] ?? ""
        suggestSame = (c.one("suggest") as [String: String]?)?["same"] ?? ""
        name = c.text("name") ?? ""
        ok = c.truthy("ok")
        params = (c.one("params") as [String: String]?) ?? [:]
        welcome = c.truthy("welcome")
        rest = c.truthy("rest")
        notice = c.truthy("notice")
        images = c.list("images")
        files = c.list("files")
        missing = c.list("missing")
    }

    /// 有没有要显示的图片、文件
    var hasMedia: Bool { !images.isEmpty || !files.isEmpty || !missing.isEmpty }
}

/// 对话里的一个文件（或没收到的图片 / 文件：kind、error）
struct DeskAttachment: Decodable, Hashable {
    var ref: String
    var name: String
    var size: Int
    var kind: String
    var error: String
    /// 工单带的截图：在哪条对话里
    var conv: String

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        conv = c.text("conv") ?? ""
        ref = c.text("ref") ?? ""
        name = c.text("name") ?? ""
        size = c.int("size")
        kind = c.text("kind") ?? "file"
        error = c.text("error") ?? ""
    }
}

struct DeskState: Decodable {
    var online = false
    var enabled = false
    var configured = false
    var running = false
    var inHours = true
    var agentReady = true
    var badge = 0
    var channels: [DeskChannel] = []
    var convs: [DeskConv] = []
    var tickets: [DeskTicket] = []
    var hours = DeskHours()
    var brand = ""
    /// 值守电脑：本机（hostLocal）给电脑名，Remote-SSH 给来源名
    var hostName = ""
    var hostLocal = true
    /// 电脑上「实验性功能」里工单开没开（旧版电脑不报 = nil）
    var deskOn: Bool?

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        online = c.truthy("online")
        enabled = c.truthy("enabled")
        configured = c.truthy("configured")
        deskOn = c.one("deskOn")
        running = c.truthy("running")
        inHours = (c.one("inHours") as Bool?) ?? true
        agentReady = (c.one("agentReady") as Bool?) ?? true
        badge = c.int("badge")
        channels = c.list("channels")
        convs = c.list("convs")
        tickets = c.list("tickets")
        hours = c.one("hours") ?? DeskHours()
        brand = c.text("brand") ?? ""
        hostName = c.text("hostName") ?? ""
        hostLocal = (c.one("hostLocal") as Bool?) ?? true
    }

    func conv(_ id: String) -> DeskConv? { convs.first { $0.id == id } }
    func ticket(_ id: String) -> DeskTicket? { tickets.first { $0.id == id } }
    /// 状态点：工作中绿、休息中灰、值守电脑离线灰色空心
    var phase: String { !online ? "offline" : inHours ? "working" : "rest" }
}

/// 工作时间（设置里的 hours）：状态行写「工作中 · 09:00–18:00」
struct DeskHours: Codable, Hashable {
    var enabled = true
    var days: [Int]? = [1, 2, 3, 4, 5]
    var start = "09:00"
    var end = "18:00"
    var holidays: [String] = []
    var workdays: [String] = []
    /// 工单的环境时区（工作时间、AI 客服的时间按它）：tz 空 = 跟随电脑端（autoTz / autoOffset，电脑端开工、存设置时带给值守电脑的）；
    /// utcOffset 是选时那一刻的偏移（分钟），值守电脑认不出时区名时用。12-03 宿主机是纽约时间，北京白天被当成休息时间
    var tz = ""
    var utcOffset: Int?
    var autoTz: String?
    var autoOffset: Int?

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        enabled = (c.one("enabled") as Bool?) ?? true
        days = c.one("days")
        start = c.text("start") ?? "09:00"
        end = c.text("end") ?? "18:00"
        holidays = c.list("holidays")
        workdays = c.list("workdays")
        tz = c.text("tz") ?? ""
        utcOffset = c.one("utcOffset")
        autoTz = c.text("autoTz")
        autoOffset = c.one("autoOffset")
    }

    /// 工单用的时区：选了的 → 电脑端的 → 这台设备的
    var timeZone: TimeZone {
        let name = tz.isEmpty ? autoTz ?? "" : tz
        let offset = tz.isEmpty ? autoOffset : utcOffset
        return TimeZone(identifier: name) ?? offset.flatMap { TimeZone(secondsFromGMT: $0 * 60) } ?? .current
    }

    var span: String { enabled ? "\(start)–\(end)" : "" }

    /// 现在是不是受理时间（同 watcher 的 desk_in_hours，按工单的时区算）
    func open(at date: Date = Date()) -> Bool {
        guard enabled else { return true }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let day = formatter.string(from: date)
        if holidays.contains(day) { return false }
        // 周一 = 1 … 周日 = 7
        let weekday = (calendar.component(.weekday, from: date) + 5) % 7 + 1
        if !workdays.contains(day), !(days ?? [1, 2, 3, 4, 5]).contains(weekday) { return false }
        func minutes(_ text: String) -> Int? {
            let parts = text.split(separator: ":").compactMap { Int($0) }
            return parts.count == 2 ? parts[0] * 60 + parts[1] : nil
        }
        guard let start = minutes(start), let end = minutes(end) else { return true }
        let now = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        if start == end { return true }
        return start < end ? (start <= now && now < end) : (now >= start || now < end)
    }
}

struct DeskConvReply: Decodable {
    var items: [DeskItem]
    init(from decoder: Decoder) throws { items = try decoder.fields().list("items") }
}

struct DeskBadgeEvent: Decodable {
    var badge: Int?
    var configured: Bool?
    var online: Bool?
    /// 电脑上「实验性功能」里工单开没开（旧版电脑不报，按 configured）
    var deskOn: Bool?
}

@MainActor
final class DeskStore: KLObservable {
    let _klRegistrar = KLRegistrar.make()
    @Tracked private(set) var state = DeskState()
    /// 取到过一次（之前空着是「正在读取」）
    @Tracked private(set) var loaded = false
    /// 对话 id → 明细
    @Tracked private(set) var items: [String: [DeskItem]] = [:]
    /// 自己插话、电脑还没回的（先显示，发送中）
    @Tracked private(set) var sending: [String: [String]] = [:]
    /// 正在发的图片、文件（对话里先显示「发送中」）：对话 id → 文件名
    @Tracked private(set) var uploading: [String: [String]] = [:]
    /// 电脑报的角标、配没配好（desk 事件带来；手机底部工单按钮出不出现看 configured）
    @Tracked private(set) var badge = 0
    @Tracked private(set) var configured = false
    @Tracked private(set) var online = true
    /// 电脑设置 →「实验性功能」里打开了工单（Mac 侧边栏的工单入口看它；手机底部按钮看 configured，电脑没打开时报的 configured 本来就是 false）
    @Tracked private(set) var deskOn = false

    /// 测试实例（Mac 上 CCPULSE_DRY_RUN=1 起的）和正式的共用偏好设置：缓存换个名字，别把测试数据留给正式的、也别显示正式的
    private static let cacheKey = ProcessInfo.processInfo.environment["CCPULSE_DRY_RUN"] == "1" ? "deskCacheTest" : "deskCache"
    private var refreshing = false
    private var again = false
    /// 正打开的对话（desk 事件来了顺手刷新明细）
    var openConvs: Set<String> = []
    /// 工单页开着几处（开着才在 desk 事件来时取整份；没开只更新角标）
    var watchers = 0
    var watching: Bool { watchers > 0 }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.cacheKey), let cached = try? JSONDecoder().decode(DeskState.self, from: data) {
            state = cached
            badge = cached.badge
            configured = cached.configured
            deskOn = cached.deskOn ?? cached.configured
        }
    }

    func receive(_ data: Data) {
        guard let event = try? JSONDecoder().decode(DeskBadgeEvent.self, from: data) else { return }
        if let badge = event.badge, badge != self.badge { self.badge = badge }
        if let configured = event.configured, configured != self.configured { self.configured = configured }
        if let online = event.online, online != self.online { self.online = online }
        let on = event.deskOn ?? event.configured
        if let on, on != deskOn { deskOn = on }
    }

    func refresh(_ api: MacAPI) async {
        if refreshing { again = true; return }
        refreshing = true
        defer { refreshing = false }
        repeat {
            again = false
            guard let data = try? await api.data("/api/desk/state"),
                  let next = try? JSONDecoder().decode(DeskState.self, from: data) else { return }
            loaded = true
            badge = next.badge
            online = next.online
            deskOn = next.deskOn ?? next.configured
            if !deskOn { configured = false }
            if next.online {
                state = next
                configured = next.configured
                UserDefaults.standard.set(data, forKey: Self.cacheKey)
            } else {
                // 值守电脑不在线：留着上次的对话和工单，只标成离线
                state.online = false
                state.badge = next.badge
            }
            for id in openConvs { await loadConv(id, api: api, read: false) }
        } while again
    }

    func loadConv(_ id: String, api: MacAPI, read: Bool = true) async {
        guard let data = try? await api.data("/api/desk/conv", ["id": id, "read": read ? "1" : "0"]),
              let reply = try? JSONDecoder().decode(DeskConvReply.self, from: data) else { return }
        if items[id] != reply.items { items[id] = reply.items }
        if read, let index = state.convs.firstIndex(where: { $0.id == id }), state.convs[index].unread > 0 {
            state.convs[index].unread = 0
        }
    }

    /// 以客服身份插话：先显示在对话里（发送中），电脑回了再刷新
    func say(_ conv: String, _ text: String, api: MacAPI, by: String, done: @escaping (String?) -> Void) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        sending[conv, default: []].append(text)
        Task {
            var failure: String?
            do {
                let reply = try await api.post("/api/desk/say", body: ["conv": conv, "text": text, "by": by])
                if reply["ok"] as? Bool == false { failure = reply["error"] as? String ?? L("发送失败") }
                else if reply["sent"] as? Bool == false { failure = L("已记下，但渠道没发出去（机器人可能断开了）") }
            } catch {
                failure = error.localizedDescription
            }
            await loadConv(conv, api: api, read: false)
            if var list = sending[conv], let index = list.firstIndex(of: text) {
                list.remove(at: index)
                sending[conv] = list
            }
            done(failure)
        }
    }

    /// 发给提问人的图片、文件最大 30 MB（企业微信文件上限 20 MB，超了由渠道报错）
    static let fileLimit = 30 * 1024 * 1024

    /// 以客服身份发图片 / 文件：对话里先显示「发送中」，值守电脑经渠道发出去后刷新
    func sendFile(_ conv: String, name: String, data: Data, api: MacAPI, by: String, done: @escaping (String?) -> Void) {
        guard data.count <= Self.fileLimit else { done(L("「%@」超过 30 MB，发不了", name)); return }
        uploading[conv, default: []].append(name)
        Task {
            var failure: String?
            do {
                let reply = try await api.post("/api/desk/send_file", body: ["conv": conv, "name": name, "data": data.base64EncodedString(), "by": by])
                if reply["ok"] as? Bool == false { failure = reply["error"] as? String ?? L("发送失败") }
                else if reply["sent"] as? Bool == false {
                    let why = reply["error"] as? String ?? ""
                    failure = why.isEmpty ? L("已记下，但渠道没发出去（机器人可能断开了）") : L("没发出去：%@", L(why))
                }
            } catch {
                failure = error.localizedDescription
            }
            await loadConv(conv, api: api, read: false)
            if var list = uploading[conv], let index = list.firstIndex(of: name) {
                list.remove(at: index)
                uploading[conv] = list
            }
            done(failure)
        }
    }

    func post(_ path: String, _ body: [String: Any], api: MacAPI) async -> String? {
        do {
            let reply = try await api.post(path, body: body)
            if reply["ok"] as? Bool == false { return reply["error"] as? String ?? L("操作失败") }
        } catch {
            return error.localizedDescription
        }
        await refresh(api)
        return nil
    }

    // MARK: 列表分组

    /// 正在接待：最近 10 分钟有来往、或客服正在回、或要你介入
    var receiving: [DeskConv] {
        state.convs.filter { !$0.onlyOpened && ($0.online || $0.busy || !$0.attention.isEmpty) }
    }
    /// 刚打开窗口、还没说话
    var justOpened: [DeskConv] { state.convs.filter { $0.onlyOpened && $0.online } }
    /// 今天（除去上面两组）
    var today: [DeskConv] {
        let start = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 * 1000
        let shown = Set((receiving + justOpened).map(\.id))
        return state.convs.filter { !shown.contains($0.id) && $0.latest >= start }
    }
    var earlier: [DeskConv] {
        let start = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 * 1000
        let shown = Set((receiving + justOpened).map(\.id))
        return state.convs.filter { !shown.contains($0.id) && $0.latest < start }
    }

    /// 状态点：working 工作中（绿）/ rest 休息中、没启用（灰）/ offline 值守电脑离线（灰色空心）
    func phase(at date: Date = Date()) -> String {
        if !online { return "offline" }
        if loaded, !state.enabled || !state.running { return "rest" }
        return state.hours.open(at: date) ? "working" : "rest"
    }

    func tickets(_ filter: String) -> [DeskTicket] {
        let all = state.tickets
        switch filter {
        case "review": return all.filter { $0.status == "review" }
        case "attention": return all.filter(\.needsYou)
        case "doing": return all.filter { $0.status == "doing" && !$0.needsYou }
        case "done": return all.filter { $0.status == "done" }
        case "dropped": return all.filter { $0.status == "dropped" }
        default: return all
        }
    }

    /// 对话里最新的那张工单
    func latestTicket(of conv: DeskConv) -> DeskTicket? {
        conv.tickets.reversed().compactMap { state.ticket($0) }.first
    }

    /// 对话里的全部工单（一个提问人一条对话，对话里可以有好几张）：没完的在前，同类新的在前
    func tickets(of conv: DeskConv) -> [DeskTicket] {
        let all = conv.tickets.reversed().compactMap { state.ticket($0) }
        return all.filter { $0.status == "doing" || $0.status == "review" } + all.filter { $0.status == "done" || $0.status == "dropped" }
    }

    /// 一键指派（12-05 反馈：「我需要一键指派」）：把这条「转给同事」建成「需求」工单、按指派规则开处理会话；event 不给 = 最近一条
    func assignHandoff(conv: String, event: String?, api: MacAPI) async -> String? {
        var body: [String: Any] = ["conv": conv]
        if let event { body["event"] = event }
        return await post("/api/desk/to_ticket", body, api: api)
    }
}
