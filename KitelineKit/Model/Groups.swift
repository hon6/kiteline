import Foundation
import Observation

// 会话群（电脑上 Sources/Groups.swift / 电脑端 groups.py 存着，/api/groups + 实时通道的 groups、group_msg 事件）：
// 用户把几个会话（可以在不同电脑、不同项目里）拉进一个群，它们经 Kiteline 互相发消息协作；用户也在群里，能看到全部往来、直接发话。
// 成员会话全都关了 = 历史群；在历史群里发消息，电脑会把成员会话恢复过来接着协作。

/// 群在分屏里同会话一样开成标签页（左右、上下分屏，拖来拖去都一样）：key 是 @group:<群 id>，Mac 左边栏的选中值也是它
enum GroupKey {
    static let prefix = "@group:"

    static func make(_ id: String) -> String { prefix + id }

    /// 是群的 key 就给群 id，会话的 key 给 nil
    static func id(_ key: String?) -> String? {
        guard let key, key.hasPrefix(prefix) else { return nil }
        return String(key.dropFirst(prefix.count))
    }
}

/// 分屏标签栏上点的群操作，交给那个群聊页去做（面板、确认都由它弹）
enum GroupAction { case members, add, rename, disband, firstMember, board }

struct GroupMember: Decodable, Identifiable, Hashable {
    var key: String
    /// 加群时 / 最近一次在跑时的标题（会话关了也认得出）
    var title: String
    var machine: String?
    var project: String?
    var agent: String?
    var joinedAt: Double
    var cwd: String?
    /// 角色（「后端」「测试」）、一句话职责：用户定的或负责人指派的
    var role: String?
    var duty: String?
    /// 用户锁定：负责人改不了
    var lock: Bool
    /// 指定的模型、思考强度（nil = 跟随会话自己的）
    var model: String?
    var effort: String?
    /// Kiteline 为这个群开的会话（拉 agent 进群）
    var seat: Bool
    /// 只读成员：只读代码、给结论，不改文件（评审、调研默认只读）
    var readOnly: Bool

    var id: String { key }
    var sourceId: String { String(key.split(separator: "#", maxSplits: 1).first ?? "") }

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        key = c.text("key") ?? ""
        title = c.text("title") ?? ""
        machine = c.text("machine")
        project = c.text("project")
        agent = c.text("agent")
        joinedAt = c.num("joinedAt")
        cwd = c.text("cwd")
        role = c.text("role")
        duty = c.text("duty")
        lock = c.one("lock") ?? false
        model = c.text("model")
        effort = c.text("effort")
        seat = c.one("seat") ?? false
        readOnly = c.one("readOnly") ?? false
    }

    /// 「gpu-server · content-studio」
    var place: String { [machine, project].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }
}

struct GroupMessage: Decodable, Identifiable, Hashable {
    var id: String
    var ts: Double
    /// 成员 key；me = 用户；system = 群提示（谁加入了、改了群名、暂停了转发）
    var from: String
    var fromTitle: String
    var text: String
    /// 只发给这几个成员（nil = 全部）
    var to: [String]?
    /// 各收件成员的投递状态：pending / sent / filled / ended / paused / failed
    var states: [String: String]
    var notes: [String: String]
    /// agent 发的：出自它对话里的哪一条
    var itemId: String?
    /// 群提示的种类和名字（见 Sources/Groups.swift 的 Message.event）：按界面语言拼句子
    var event: String?
    var args: [String]
    /// 用户随消息发的图、文件（存在电脑上，经 /api/groups/media 取）
    var images: [GroupMedia]
    var files: [GroupMedia]
    /// 任务板：计划卡片（负责人提交的计划）、拉人卡片（负责人的拉人请求编号）
    var plan: Bool
    var invite: String?
    /// 用户「打断并纠偏」发的（电脑先停下了收件成员手上的事）
    var steer: Bool

    var mine: Bool { from == "me" }
    var system: Bool { from == "system" }

    /// 群提示显示成什么（不认识的种类、老电脑端：电脑拼好的中文）
    var eventText: String {
        let names = args.joined(separator: L("、"))
        switch event {
        case "created": return L("建群：%@", names)
        case "joined": return L("加入群：%@", names)
        case "left": return L("移出群：%@", names)
        case "renamed": return L("群名改为「%@」", names)
        case "named" where args.count == 2: return L("%@ 给群起名「%@」", args[0], args[1])
        case "paused": return L("已暂停转发")
        case "resumed": return L("已继续转发")
        case "autopaused": return L("agent 之间已连续往来 %@ 条，已暂停转发；轻点「继续转发」接着投递", args.first ?? "")
        case "lead": return L("%@ 成为负责人", names)
        case "unlead": return L("%@ 不再是负责人", names)
        case "role" where args.count == 2: return L("%@ 的角色改为「%@」", args[0], args[1])
        case "tuned": return L("%@ 的设置有调整", names)
        case "seat_failed" where args.count == 2: return L("%@ 未能加入：%@", args[0], args[1])
        // 任务板（12-02 第二期）
        case "plan_pending" where args.count == 1: return L("负责人提交了计划（%@ 项任务），等你确认", args[0])
        case "plan_ok": return L("你确认了计划，任务开始派发")
        case "plan_revise": return L("你对计划提了意见")
        case "task_sent" where args.count == 3: return L("%@ %@ 派给 %@", args[0], args[1], args[2])
        case "task_review" where args.count == 3: return L("%@ %@ 已交付，等负责人验收", args[0], args[1])
        case "task_done" where args.count == 2: return L("%@ %@ 已完成", args[0], args[1])
        case "task_reject" where args.count == 3: return L("%@ %@ 被打回：%@", args[0], args[1], args[2])
        case "task_blocked" where args.count == 4: return L("%@ %@ 受阻：%@", args[0], args[1], args[3])
        case "task_dropped" where args.count == 2: return L("%@ %@ 已取消", args[0], args[1])
        case "task_reopen" where args.count == 2: return L("%@ %@ 重新打开", args[0], args[1])
        case "board_done" where args.count == 1: return L("全部 %@ 项任务已完成", args[0])
        case "agreement" where args.count == 1: return L("新约定：%@", args[0])
        case "invite" where args.count == 1: return L("负责人想拉 %@ 进群，等你允许", args[0])
        case "invite_ok" where args.count == 1: return L("你允许拉 %@ 进群", args[0])
        case "invite_no" where args.count == 1: return L("你没有同意拉 %@ 进群", args[0])
        default: return text
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        id = c.text("id") ?? UUID().uuidString
        ts = c.num("ts")
        from = c.text("from") ?? "system"
        fromTitle = c.text("fromTitle") ?? ""
        text = c.text("text") ?? ""
        to = c.one("to")
        states = c.one("states") ?? [:]
        notes = c.one("notes") ?? [:]
        itemId = c.text("itemId")
        event = c.text("event")
        args = c.list("args")
        images = c.list("images")
        files = c.list("files")
        plan = c.one("plan") ?? false
        invite = c.text("invite")
        steer = c.one("steer") ?? false
    }
}

/// 任务板上的一项任务（/api/groups 群概要里的 tasks）
struct GroupTask: Decodable, Identifiable, Hashable {
    var id: String
    var title: String
    var detail: String?
    /// 执行者（成员 key）、前置任务
    var owner: String?
    var after: [String]
    /// todo 还没派 / doing 进行中 / review 等验收 / done 已完成 / blocked 受阻 / dropped 已取消
    var state: String
    /// 交付说明 / 受阻原因
    var note: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        id = c.text("id") ?? ""
        title = c.text("title") ?? ""
        detail = c.text("detail")
        owner = c.text("owner")
        after = c.list("after")
        state = c.text("state") ?? "todo"
        note = c.text("note")
    }

    var finished: Bool { state == "done" || state == "dropped" }
}

/// 负责人记下的约定（接口、目录、规范）
struct GroupAgreement: Decodable, Identifiable, Hashable {
    var id: String
    var text: String

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        id = c.text("id") ?? UUID().uuidString
        text = c.text("text") ?? ""
    }
}

/// 负责人的拉人请求（等用户允许）
struct GroupInvite: Decodable, Identifiable, Hashable {
    var id: String
    var agent: String
    var machine: String
    var project: String
    var role: String?
    var why: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        id = c.text("id") ?? ""
        agent = c.text("agent") ?? "claude-code"
        machine = c.text("machine") ?? ""
        project = c.text("project") ?? ""
        role = c.text("role")
        why = c.text("why")
    }
}

private struct GroupPlanState: Decodable, Hashable {
    var state: String
    var note: String?
}

/// 群消息里的一张图 / 一个文件：ref 是电脑上存的文件名，name 是原名
struct GroupMedia: Decodable, Hashable {
    var ref: String
    var name: String
    var size: Int

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        ref = c.text("ref") ?? ""
        name = c.text("name") ?? ""
        size = Int(c.num("size"))
    }
}

struct GroupInfo: Decodable, Identifiable, Hashable {
    var id: String
    var name: String
    /// 群名还是临时凑的（等第一个发言的 agent 起正式名字）
    var autoName: Bool
    var topic: String?
    var createdAt: Double
    var updatedAt: Double
    /// agent 之间往来太多条，转发暂停了（等用户点继续）
    var paused: Bool
    /// 标记（排最上面、群名前一颗星）、免打扰（agent 发言不推送）：同会话
    var marked: Bool
    var muted: Bool
    var count: Int
    var members: [GroupMember]
    var last: GroupMessage?
    /// 负责人（成员 key）；正在后台启动、还没成为成员的 agent
    var lead: String?
    var starting: [GroupSeatPending]
    /// 任务板：任务、约定、计划（pending 等你确认 / approved / revise；nil = 还没提交）、计划要不要先给用户确认、负责人的拉人请求
    var tasks: [GroupTask]
    var agreements: [GroupAgreement]
    var planState: String?
    var planNote: String?
    var confirmPlan: Bool
    var invites: [GroupInvite]

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        id = c.text("id") ?? ""
        name = c.text("name") ?? ""
        autoName = c.one("autoName") ?? false
        topic = c.text("topic")
        createdAt = c.num("createdAt")
        updatedAt = c.num("updatedAt")
        paused = c.one("paused") ?? false
        marked = c.one("marked") ?? false
        muted = c.one("muted") ?? false
        count = c.int("count")
        members = c.list("members")
        last = c.one("last")
        lead = c.text("lead")
        starting = c.list("starting")
        tasks = c.list("tasks")
        agreements = c.list("agreements")
        let plan: GroupPlanState? = c.one("plan")
        planState = plan?.state
        planNote = plan?.note
        confirmPlan = c.one("confirmPlan") ?? true
        invites = c.list("invites")
    }

    func task(_ id: String) -> GroupTask? { tasks.first { $0.id == id } }

    /// 进度：完成几项 / 共几项（取消的不算）
    var boardDone: Int { tasks.filter { $0.state == "done" }.count }
    var boardTotal: Int { tasks.filter { $0.state != "dropped" }.count }

    func member(_ key: String) -> GroupMember? { members.first { $0.key == key } }

    /// 成员在群里怎么称呼：负责人 / 角色，没有角色用会话标题（title 传现在的标题）
    func label(_ member: GroupMember, title: String) -> String {
        if member.key == lead { return L("负责人") }
        return member.role ?? title
    }

    /// 负责人排最前，其余按进群先后
    var roster: [GroupMember] { members.filter { $0.key == lead } + members.filter { $0.key != lead } }
}

/// 正在后台启动的席位（拉 agent 进群后、会话起来前）
struct GroupSeatPending: Decodable, Identifiable, Hashable {
    var id: String
    var agent: String
    var sourceId: String
    var machine: String
    var project: String
    var role: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        id = c.text("id") ?? UUID().uuidString
        agent = c.text("agent") ?? "claude-code"
        sourceId = c.text("sourceId") ?? ""
        machine = c.text("machine") ?? ""
        project = c.text("project") ?? ""
        role = c.text("role")
    }
}

/// 拉人面板里的一个 agent（/api/groups/agents）：下面是装着它的电脑
struct GroupAgent: Decodable, Identifiable, Hashable {
    var id: String
    var name: String
    var devices: [GroupAgentDevice]

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        id = c.text("id") ?? ""
        name = c.text("name") ?? id
        devices = c.list("devices")
    }

    /// 有一台电脑能由 Kiteline 在后台开它的会话
    var usable: Bool { devices.contains(where: \.ok) }
}

struct GroupAgentDevice: Decodable, Identifiable, Hashable {
    var sourceId: String
    var name: String
    var live: Bool
    /// 能不能由 Kiteline 在这台电脑上后台开会话（不能的 reason 写着原因）
    var ok: Bool
    var reason: String?
    /// 这台电脑上能选的模型、思考强度（空 = 跟随它自己的设置）
    var models: [String]
    var efforts: [String]

    var id: String { sourceId }

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        sourceId = c.text("sourceId") ?? ""
        name = c.text("name") ?? ""
        live = c.one("live") ?? false
        ok = c.one("ok") ?? false
        reason = c.text("reason")
        models = c.list("models")
        efforts = c.list("efforts")
    }
}

private struct GroupAgentList: Decodable {
    var agents: [GroupAgent]
    var roles: [String]
    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        agents = c.list("agents")
        roles = c.list("roles")
    }
}

private struct GroupList: Decodable {
    var items: [GroupInfo]
    init(from decoder: Decoder) throws { items = try decoder.fields().list("items") }
}

private struct GroupMessages: Decodable {
    var id: String
    var items: [GroupMessage]
    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        id = c.text("id") ?? ""
        items = c.list("items")
    }
}

private struct GroupMessageEvent: Decodable {
    var id: String
    var message: GroupMessage?
    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        id = c.text("id") ?? ""
        message = c.one("message")
    }
}

/// 各群概要 + 打开过的群的消息
@MainActor
final class GroupBoard: KLObservable {
    let _klRegistrar = KLRegistrar.make()
    @Tracked private(set) var items: [GroupInfo] = []
    /// 取到过一次群列表（之前 items 空着不代表没有群）
    @Tracked private(set) var loaded = false
    /// 群 id → 全部消息（打开群时取一次，之后跟着 group_msg 事件加）
    @Tracked private(set) var messages: [String: [GroupMessage]] = [:]
    /// 自己发出去、电脑还没回的（先显示在群里，发送中）
    @Tracked private(set) var sending: [String: [String]] = [:]
    /// 能拉进群的 agent 和各自装在哪几台电脑上（成员面板打开时取；先显示上次的）、角色预设
    @Tracked private(set) var agents: [GroupAgent] = []
    @Tracked private(set) var roles: [String] = []

    func loadAgents(_ api: MacAPI) async {
        guard let data = try? await api.data("/api/groups/agents"), let list = try? JSONDecoder().decode(GroupAgentList.self, from: data) else { return }
        if list.agents != agents { agents = list.agents }
        if list.roles != roles { roles = list.roles }
    }

    func group(_ id: String) -> GroupInfo? { items.first { $0.id == id } }

    /// 这个会话在的群（新的在前）
    func groups(containing key: String) -> [GroupInfo] { items.filter { $0.member(key) != nil } }

    func load(_ api: MacAPI) async {
        guard let data = try? await api.data("/api/groups") else { return }
        apply(data)
    }

    /// groups 事件、/api/groups：整份换掉
    func apply(_ data: Data) {
        guard let list = try? JSONDecoder().decode(GroupList.self, from: data) else { return }
        items = Self.ordered(list.items)
        loaded = true
        // 解散了的群：消息也不留
        let ids = Set(items.map(\.id))
        for id in messages.keys where !ids.contains(id) { messages[id] = nil }
    }

    /// 标记的排前面，再按最近动静
    private static func ordered(_ list: [GroupInfo]) -> [GroupInfo] {
        list.sorted { $0.marked != $1.marked ? $0.marked : $0.updatedAt > $1.updatedAt }
    }

    /// 标记 / 免打扰：先在本机改（星星、铃铛立刻变），电脑没接住再改回来
    func setFlags(_ id: String, marked: Bool? = nil, muted: Bool? = nil) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        if let marked { items[index].marked = marked }
        if let muted { items[index].muted = muted }
        items = Self.ordered(items)
    }

    /// group_msg 事件：一条新消息，或投递状态变了
    func receive(_ data: Data) {
        guard let event = try? JSONDecoder().decode(GroupMessageEvent.self, from: data), let message = event.message else { return }
        upsert(event.id, message)
    }

    func loadMessages(_ id: String, api: MacAPI) async {
        guard let data = try? await api.data("/api/groups/messages", ["id": id]),
              let list = try? JSONDecoder().decode(GroupMessages.self, from: data) else { return }
        messages[id] = list.items
    }

    func upsert(_ id: String, _ message: GroupMessage) {
        var list = messages[id] ?? []
        if let index = list.firstIndex(where: { $0.id == message.id }) {
            list[index] = message
        } else {
            list.append(message)
            list.sort { $0.ts < $1.ts }
        }
        if messages[id] != nil || !list.isEmpty { messages[id] = list }
        if let index = items.firstIndex(where: { $0.id == id }), !message.system, (items[index].last?.ts ?? 0) <= message.ts {
            items[index].last = message
        }
    }

    func markSending(_ id: String, _ text: String, on: Bool) {
        if on { sending[id, default: []].append(text) } else { sending[id]?.removeAll { $0 == text } }
    }
}

extension AppModel {
    /// 连着的电脑能拉群（老版本电脑端没有，不给入口）
    var supportsGroups: Bool { hostFeatures.contains("groups") }

    /// 连着的电脑能在群里收图、文件（老版本只收文字：输入栏不给「+」里的相册、文件）
    var supportsGroupMedia: Bool { hostFeatures.contains("groupMedia") }

    /// 连着的电脑有群负责人、角色、拉 agent 进群（老版本电脑端没有：群聊页还是原来的成员面板）
    var supportsGroupRoles: Bool { hostFeatures.contains("groupRoles") }
    /// 电脑支持阵容模板（存成员组合、一键建群）
    var supportsGroupTemplates: Bool { hostFeatures.contains("groupTemplates") }

    /// 连着的电脑有任务板（计划确认、任务、约定、拉人许可）
    var supportsGroupBoard: Bool { hostFeatures.contains("groupBoard") }

    /// 计划卡片：确认派发 / 提意见（意见作为你的话只发给负责人）
    @discardableResult
    func answerPlan(_ id: String, approve: Bool, note: String = "") async -> Bool {
        await groupCall("/api/groups/plan", ["id": id, "approve": approve, "note": note])
    }

    /// 任务板上的任务：done 标为完成 / reopen 重新打开 / drop 取消
    @discardableResult
    func groupTask(_ id: String, task: String, action: String, note: String = "") async -> Bool {
        await groupCall("/api/groups/task", ["id": id, "task": task, "action": action, "note": note])
    }

    /// 负责人提交的计划要不要先给你确认（关掉 = 加了任务就派）
    func setConfirmPlan(_ id: String, _ on: Bool) {
        Task { _ = await groupCall("/api/groups/board", ["id": id, "confirmPlan": on]) }
    }

    /// 拉人卡片：允许 / 不同意
    @discardableResult
    func answerInvite(_ id: String, invite: String, allow: Bool) async -> Bool {
        await groupCall("/api/groups/invite", ["id": id, "invite": invite, "allow": allow])
    }

    /// 改成员的角色、职责、模型、思考强度、锁定，指派 / 取消负责人（changes 里写了哪项改哪项；值为 NSNull = 清掉）
    @discardableResult
    func setGroupMember(_ id: String, key: String, changes: [String: Any]) async -> Bool {
        guard !changes.isEmpty else { return true }
        return await groupCall("/api/groups/member", changes.merging(["id": id, "key": key]) { _, fixed in fixed })
    }

    /// 拉一个 agent 进群：电脑在那台设备的项目里后台开一个会话，起来后成为成员
    @discardableResult
    func seatGroupAgent(_ id: String, agent: String, sourceId: String, cwd: String, settings: [String: Any]) async -> Bool {
        await groupCall("/api/groups/seat", settings.merging(["id": id, "agent": agent, "sourceId": sourceId, "cwd": cwd]) { _, fixed in fixed })
    }

    /// 还有成员会话在跑的 = 进行中的群；全都关了 = 历史群
    func isLive(_ group: GroupInfo) -> Bool { group.members.contains { session($0.key) != nil } }

    /// 成员现在叫什么：在跑的用会话列表里的标题（改过名的跟着变）。读标题表（只在有会话改名、增减时才变），
    /// 不读整个会话列表：群聊页的每一行都调这个
    func title(of member: GroupMember) -> String { sessionTitles[member.key] ?? member.title }

    /// 阵容模板（电脑上存的常用成员组合）
    func groupTemplates() async -> [GroupTemplate] {
        guard let reply = try? await api.get("/api/groups/templates"), let items = reply["items"] as? [[String: Any]] else { return [] }
        return items.compactMap(GroupTemplate.init)
    }

    /// 把群现在的成员存成阵容模板
    func saveGroupTemplate(_ id: String, name: String) async -> Bool {
        let ok = await groupCall("/api/groups/template/save", ["id": id, "name": name])
        if ok { flash(L("已存为阵容模板「%@」", name)) }
        return ok
    }

    func deleteGroupTemplate(_ template: String) async {
        _ = await groupCall("/api/groups/template/delete", ["template": template])
    }

    /// 建群，返回群 id。seats：按阵容模板一个个开会话
    func createGroup(keys: [String], topic: String, name: String? = nil, seats: [[String: Any]] = []) async -> String? {
        do {
            var body: [String: Any] = ["keys": keys, "topic": topic]
            if let name { body["name"] = name }
            if !seats.isEmpty { body["seats"] = seats }
            let data = try await api.postData("/api/groups/create", body: body)
            let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            await groups.load(api)
            return (reply?["group"] as? [String: Any])?["id"] as? String
        } catch {
            show(error)
            return nil
        }
    }

    @discardableResult
    func addToGroup(_ id: String, keys: [String]) async -> Bool {
        await groupCall("/api/groups/add", ["id": id, "keys": keys])
    }

    func removeFromGroup(_ id: String, key: String) async {
        _ = await groupCall("/api/groups/remove", ["id": id, "key": key])
    }

    func renameGroup(_ id: String, _ name: String) async {
        _ = await groupCall("/api/groups/rename", ["id": id, "name": name])
    }

    func pauseGroup(_ id: String, _ paused: Bool) async {
        _ = await groupCall("/api/groups/pause", ["id": id, "paused": paused])
    }

    func markGroup(_ id: String, _ on: Bool) {
        groups.setFlags(id, marked: on)
        Haptics.tap()
        Task { if !(await groupFlag("/api/groups/mark", ["id": id, "marked": on])) { groups.setFlags(id, marked: !on) } }
    }

    func muteGroup(_ id: String, _ on: Bool) {
        groups.setFlags(id, muted: on)
        Task { if !(await groupFlag("/api/groups/mute", ["id": id, "muted": on])) { groups.setFlags(id, muted: !on) } }
    }

    /// 只改个开关：不用重取群列表和消息（电脑会推 groups 事件）
    private func groupFlag(_ path: String, _ body: [String: Any]) async -> Bool {
        do {
            _ = try await api.postData(path, body: body)
            return true
        } catch {
            show(error)
            return false
        }
    }

    func deleteGroup(_ id: String) async {
        _ = await groupCall("/api/groups/delete", ["id": id])
    }

    /// 在群里发话（可带图、文件）：发给全部成员（或 to 里的几个）；关了的成员电脑会先恢复它
    func sendToGroup(_ id: String, text: String, to: [String]?, images: [(name: String, data: Data, preview: Data)] = [],
                     files: [(name: String, data: Data)] = [], steer: Bool = false) async -> Bool {
        let shown = text.isEmpty ? (images.isEmpty ? L("[文件]") : L("[图片]")) : text
        groups.markSending(id, shown, on: true)
        defer { groups.markSending(id, shown, on: false) }
        var body: [String: Any] = ["id": id, "text": text]
        if let to, !to.isEmpty { body["to"] = to }
        if steer { body["steer"] = true }   // 打断并纠偏：电脑先按 Esc 停下这几位手上的事
        if !images.isEmpty { body["images"] = images.map { ["name": $0.name, "data": $0.data.base64EncodedString()] } }
        if !files.isEmpty { body["files"] = files.map { ["name": $0.name, "data": $0.data.base64EncodedString()] } }
        do {
            let data = try await api.postData("/api/groups/send", body: body)
            if let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               let raw = reply["message"], let json = try? JSONSerialization.data(withJSONObject: raw),
               let message = try? JSONDecoder().decode(GroupMessage.self, from: json) {
                groups.upsert(id, message)
            }
            return true
        } catch {
            show(error)
            return false
        }
    }

    private func groupCall(_ path: String, _ body: [String: Any]) async -> Bool {
        do {
            let data = try await api.postData(path, body: body)
            if path == "/api/groups/delete" { groups.apply(data) } else { await groups.load(api) }
            if let id = body["id"] as? String, groups.group(id) != nil { await groups.loadMessages(id, api: api) }
            return true
        } catch {
            show(error)
            return false
        }
    }
}

/// 阵容模板：常用的成员组合，一键建群（GET /api/groups/templates）
struct GroupTemplate: Identifiable, Hashable {
    let id: String
    let name: String
    /// 原样交回建群接口的 seats（agent、sourceId、cwd、角色、模型、只读、负责人……）
    let seats: [[String: Any]]
    /// 一行说明：「负责人 · 前端 · 审查」
    let summary: String

    init?(_ raw: [String: Any]) {
        guard let id = raw["id"] as? String, let seats = raw["seats"] as? [[String: Any]], !seats.isEmpty else { return nil }
        self.id = id
        name = raw["name"] as? String ?? ""
        self.seats = seats
        summary = seats.map { seat in
            let role = seat["role"] as? String ?? (seat["project"] as? String ?? "")
            return seat["lead"] as? Bool == true ? L("负责人") + (role.isEmpty ? "" : "·" + role) : role
        }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    static func == (a: GroupTemplate, b: GroupTemplate) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
