import Foundation
import Observation
import CryptoKit
#if os(macOS)
import AppKit
#endif

/// 整个 App 的状态：会话列表、各会话的对话、和 Mac 的实时连接，以及发消息、点允许这些操作
@MainActor
final class AppModel: KLObservable {
    let _klRegistrar = KLRegistrar.make()
    let api: MacAPI
    /// 手机直连的其他 Kiteline 电脑（设备维度里的「Kiteline 设备」，Model/LinkedHosts.swift）：请求按会话转给所在的那台
    let hub = DeviceHub()
    var linkedHosts: [String: LinkedHost] = [:]
    /// 设置里各台 Kiteline 设备的状态（名字、在线、版本）
    @Tracked var linkedStatus: [LinkedStatus] = []
    /// 主电脑最近一份整份状态（和直连的电脑合成前）
    var primaryRaw: [String: Any]?

    // Mac 推来的状态（/api/state、事件流 state）
    @Tracked private(set) var host = ""
    @Tracked private(set) var version = ""
    @Tracked private(set) var sessions: [SessionInfo] = []
    /// 会话标题（key → 标题）：只在有会话改名、增减时才换。群聊页每行消息、每个成员头像都要成员现在的名字，
    /// 直接读 sessions 的话，任何会话一有动静（约两秒一次）所有行都跟着重算
    /// （11-13 追踪 Mac 版：开着一个群聊页，4 秒里 sessions 牵动了 21 万次视图失效，全在 GroupMessageRow / GroupMemberFace 上）
    @Tracked private(set) var sessionTitles: [String: String] = [:]
    /// 会话群的席位会话（见 SessionInfo.seatOf）：不在 sessions 里
    @Tracked private(set) var seatSessions: [SessionInfo] = []
    /// 上次登记的插件 agent（标志、称呼、要求的 iPhone 版本）：变了要重画列表（Agents 表本身不是 Observable）
    private var agentProfiles: [AgentProfile]?
    @Tracked private(set) var sources: [SourceInfo] = []
    /// 要人处理的状况（VS Code 弹着对话框、到某台机器的连接断了），列表顶上显示
    @Tracked private(set) var alerts: [AlertInfo] = []
    /// 在手机上「忽略」掉的提醒（编号 + 文字）：处理不了、又不想一直看到的先收起（11-13：VS Code 那条「无法重新连接」一直挂着）。
    /// 状况消失了就从这里删掉，以后再出现、或文字变了照常显示
    @Tracked private(set) var ignoredAlerts: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "ignoredAlerts") ?? [])

    /// 列表上要显示的提醒（去掉忽略的）
    var shownAlerts: [AlertInfo] { alerts.filter { !ignoredAlerts.contains(Self.alertMark($0)) } }

    func ignoreAlert(_ alert: AlertInfo) {
        ignoredAlerts.insert(Self.alertMark(alert))
        UserDefaults.standard.set(Array(ignoredAlerts), forKey: "ignoredAlerts")
    }

    private static func alertMark(_ alert: AlertInfo) -> String { alert.id + "|" + alert.text }
    /// 正在重连的提示（按钮转圈、不能连点）
    @Tracked private(set) var reconnecting: Set<String> = []
    /// 各台机器的 CPU、内存、网速（来源 id → 数据，sys 事件每 5 秒一条）。只有「按来源」分组的组头读它，别的页面不跟着刷新
    @Tracked private(set) var machineStats: [String: MachineStats] = [:]
    /// 会话之间的消息往来（纸鸢传信、风筝线、协作图、对话里的卡片）
    let peers = PeerBoard()
    /// 会话里的终端
    let terminals = TerminalStore()
    /// 会话浏览器的实时画面、接管（见 Browser/BrowserStore.swift）
    let browsers = BrowserStore()
    /// 会话群（跨设备、跨项目的会话互相发消息，Model/Groups.swift）
    let groups = GroupBoard()
    /// 工单模式（客服对话、工单、客服设置；Model/Desk.swift）：电脑上配好了底部才出工单按钮
    let desk = DeskStore()
    @Tracked private(set) var me: Me?
    /// 用户给会话、给某家 agent 设的头像和昵称（电脑上存着，各端同步；见 Views/AgentDetails.swift）
    @Tracked private(set) var faces = FacesPayload()
    @Tracked private(set) var quickReplies: [String] = []
    @Tracked private(set) var pinned: [String] = []
    /// 标记的会话（新标记的在前）：所有列表最上面，不受分组限制；关闭会话、会话结束时电脑端自动取消
    @Tracked private(set) var marked: [String] = []
    @Tracked private(set) var muted: Set<String> = []
    @Tracked private(set) var quietActive = false

    // 连接
    @Tracked private(set) var connected = false
    @Tracked private(set) var everConnected = false
    @Tracked private(set) var connectionError: String?

    /// 正在看的会话（分列时是当前列）：朗读跟着它
    @Tracked var current: String?
    /// 正开着的群聊页：这个群的提醒不弹横幅
    @Tracked var viewingGroup: String?
    /// 屏幕上开着的会话，各开了几处（分列时不止一个；同一个会话也可能在分列里和推进去的页面里各一份）：这些不算未读、不弹横幅
    @Tracked private(set) var openCounts: [String: Int] = [:]
    /// App 在前台时收到的提醒，弹成横幅
    @Tracked var banner: NotifyEvent?
    /// 底部一闪而过的提示
    @Tracked var toast: String?
    /// 正在接力 / 交接回 / 带着内容新开的会话 → 显示的「正在……」：电脑端要几秒到几十秒，会话页底部一直挂着，做完或出错才收起（见 RelayViews）
    @Tracked var relayBusy: [String: String] = [:]
    /// 连着的电脑端能做的（见 StatePayload.features）
    @Tracked private(set) var hostFeatures: Set<String> = []
    /// 电脑上「远端项目在后台运行 Claude Code」的设置（见 HostedViews.swift）
    @Tracked private(set) var hosted = HostedSetting()
    /// 电脑上没有会话在运行的 VS Code 窗口（项目名）：上次问到的，页面先显示它（见 loadEditorWindows）
    @Tracked private(set) var editorIdle: [String] = []
    /// 超过每日花费上限、问一句「仍然发送吗」
    @Tracked var capPrompt: (key: String, id: String, message: String)?

    @Tracked private(set) var chats: [String: ChatStore] = [:]
    /// 首页汇总卡片的数
    let home = HomeStats()
    /// 延迟、下行速率：网差时顶上显示一条
    let net = NetMonitor()
    /// 通知收件箱里还没看过的条数（铃铛上的数）
    @Tracked private(set) var inboxUnread = 0
    /// 我的待办 + Claude 说要你做、还没决定加不加的提示（Model/Todos.swift）
    @Tracked var todos = TodoState()
    /// 我的收藏（Model/Favorites.swift）
    @Tracked var favorites = FavoriteState()
    /// 新建任务后等新会话出现，出现了就自动打开（MainView 看到 pendingOpen 就推进去）
    @Tracked var pendingOpen: String?
    /// 已经结束的会话的标题、目录（打开它时标题栏用）
    @Tracked private(set) var pastMeta: [String: PastSession] = [:]
    /// 打开某个会话时要跳到的那条（历史搜索的命中）
    @Tracked var jumpRequests: [String: String] = [:]
    @Tracked private var awaitNew: (sourceId: String, cwd: String, known: Set<String>, until: Date, expect: String?, sent: Date)?
    /// 新会话页发出去后、等会话出来再切的设置和补发的话（见 planLaunch）
    var launchPlans: [LaunchPlan] = []
    /// 输入框里没发出去的话：像微信一样留着，列表里显示「[草稿]」
    @Tracked private(set) var drafts: [String: String]
    @Tracked private var seen: [String: Double]
    @Tracked private(set) var streamTask: Task<Void, Never>?
    @Tracked private var presenceTask: Task<Void, Never>?
    /// 开着的对话页定时报「打开过」（见 reportViewed）
    @Tracked private var viewedTask: Task<Void, Never>?
    /// 不是你点开、自己出现在屏幕上的对话页：App 回到前台时本来就停在这页的、启动或切项目 / 标签组时恢复出来的（RestoredPanes）。
    /// 这些不算「打开过」（电脑按它自动关闭 24 小时没打开的会话），你在这页发消息、点进这一块、离开再点进来才算（11-29）
    private var passiveKeys: Set<String> = []
    /// 定时看两条路（局域网、远程访问）通不通，走着局域网时它断了就换到远程访问
    @Tracked private var lanTask: Task<Void, Never>?
    /// 什么时候切到后台的：回来时离开得久，远程访问的旧连接多半已被系统掐断，直接重连不等它超时
    private var backgroundAt: Date?
    /// 上次把远程访问端点整个重开的时间（restartRemoteIfStuck，一分钟最多一次）
    private var remoteRestartAt: Date?
    private var pathWatch: UUID?
    private var proWatch: NSObjectProtocol?
    @Tracked private var needResync = false
    /// 最近一份完整状态（解出来的 JSON）和它的序号：之后的增量（statepatch）合进它再当整份处理，见 mergeState
    private var stateRaw: [String: Any]?
    private var stateSeq: Int?
    /// 刚启动时从离线缓存读出的上一份整份状态：只用来算重连要带的指纹、接住电脑补来的差异（statesync），不当增量的底
    private var cachedRaw: [String: Any]?
    /// 世界模式打开时交给网页的整份状态（同 /api/state）
    var stateJSON: Data? {
        guard let raw = stateRaw else { return nil }
        // 有直连的其他电脑：给合成后的那份（世界里也看得到那几台的会话）
        return try? JSONSerialization.data(withJSONObject: linkedHosts.isEmpty ? raw : combinedState(primary: raw).state)
    }
    @Tracked private var toastTask: Task<Void, Never>?

    /// 嵌在 Mac App 主窗口里（连 Mac 自己的服务）：不报「手机开着 App」（不然 Mac 不往手机推提醒）、不开远程访问、不测网速
    let embedded: Bool
    /// Mac 窗口标题栏上点的按钮（文件、改动、测试、中断、菜单……），对话页收到后去做
    @Tracked var externalAction: (key: String, action: SessionAction, id: UUID)?
    /// Mac 端自测脚本要直接打开的页面（某个文件、某个文件的改动）
    @Tracked var externalRoute: (key: String, route: Route, id: UUID)?
    /// 分屏标签栏、标题条上给群点的按钮（成员、添加成员、改群名、解散），群聊页收到后去做
    @Tracked var groupAction: (id: String, action: GroupAction, token: UUID)?
    /// 成员面板展开着的群（标签栏上的成员按钮跟着变实心）
    @Tracked var groupDrawers: Set<String> = []

    init(mac: PairedMac, embedded: Bool = false) {
        self.embedded = embedded
        api = MacAPI(mac: mac)
        if !embedded { api.hub = hub }
        seen = UserDefaults.standard.dictionary(forKey: "seen") as? [String: Double] ?? [:]
        drafts = UserDefaults.standard.dictionary(forKey: "drafts") as? [String: String] ?? [:]
        Speaker.shared.api = api
        // 先显示上次存在手机上的列表：断网、Mac 没开也能翻
        if let cached = Offline.loadState() { apply(cached) }
        cachedRaw = Offline.loadStateRaw().flatMap { $0["klCombined"] as? Bool == true ? nil : $0 }
        loadCachedTodos()
        loadCachedFavorites()
        // 首页 / 概览的数（用量、额度、今日动态、项目）也先用上次存的，进页面不是空的（11-13）
        home.restore(api)
        Offline.prunePages()
        terminals.model = self
        browsers.model = self
    }

    func setDraft(_ key: String, _ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
        guard drafts[key] != clean else { return }
        drafts[key] = clean
        UserDefaults.standard.set(drafts, forKey: "drafts")
    }

    // MARK: 查询

    /// 按 key 取会话：读的是这个会话自己的 slot（和 sessions、seatSessions 在 apply 里同步换），视图里读了只在这个会话变了时重算。
    /// 原来在整份 sessions 里找：任何会话一有动静，所有读过的视图都要重算（12-03 追踪 Mac 版：每条用户消息、每张会话间来信卡片、
    /// 输入框下那排按钮每秒跟着重算几百次，接着整列消息重新排版，主线程常年 40%–80%）
    func session(_ key: String) -> SessionInfo? { sessionSlot(key).info }

    /// 单个会话的状态，只在这个会话自己变了时才通知。对话页读这个：别的会话（同时在跑的几个）一有动静，
    /// sessions 整个换掉，读 sessions 的页面全要重算——10-22 真机追踪，每次状态推送对话页卡 50–110 ms
    @MainActor
    final class SessionSlot: KLObservable {
        let _klRegistrar = KLRegistrar.make()
        @Tracked fileprivate(set) var info: SessionInfo?
        /// 只有在忙 / 等确认 / 空闲变了才通知（nil 是会话已结束）：对话页的消息行只看这个，
        /// 正在执行哪个工具、用量这些常变的字段由标题、输入区那几小块自己读 info（见 SessionReader）
        @Tracked fileprivate(set) var activity: String?
        /// 哪个 agent 的会话（助手头像、「中断 Codex」这些称呼用）：也单独拆出来，对话页读它不会跟着 info 一起刷新
        @Tracked fileprivate(set) var agent: String
        // agent 的默认值只用于画头像，不能据此给来源尚未查明的历史会话提供 Claude 启动参数。
        @Tracked fileprivate(set) var knownAgent: String?
        /// 用户设的头像、昵称（会话自己的，没有就是这家 agent 默认的；都没设为 nil）：同样单独拆出来，很少变
        @Tracked fileprivate(set) var face: AgentFace?
        /// 标签、标签组那一行只要这三样（标题、状态、出错没）：只在它们变了时才通知。读 info 的话会话每换一个工具、用量一变都要重画，
        /// 标签一多（几个标签组几十个标签）每秒的状态推送就要把所有标签重排一遍（11-10 反馈：标签多了卡）
        struct TabFace: Equatable {
            var title: String
            var activity: String
            var failed: Bool
        }
        @Tracked fileprivate(set) var tab: TabFace?
        init(_ info: SessionInfo?) { self.info = info; activity = info?.activity; agent = info?.agent ?? Agents.defaultID; knownAgent = info?.agent; tab = info.map(Self.tabFace) }
        private static func tabFace(_ info: SessionInfo) -> TabFace { TabFace(title: info.title, activity: info.activity, failed: info.error != nil) }
        fileprivate func set(_ new: SessionInfo?) {
            if info != new { info = new }
            if activity != new?.activity { activity = new?.activity }
            let face = new.map(Self.tabFace)
            if tab != face { tab = face }
            if let agent = new?.agent { rememberAgent(agent) }
        }
        fileprivate func rememberAgent(_ id: String) {
            if knownAgent != id { knownAgent = id }
            if agent != id { agent = id }
        }
        fileprivate func setFace(_ new: AgentFace?) { if face != new { face = new } }
        var speaker: String { Agents.info(agent).speaker }
    }
    private var sessionSlots: [String: SessionSlot] = [:]
    /// sessions 按 key 的副本（不触发观察），给 sessionSlot 初始化用
    private var latestSessions: [String: SessionInfo] = [:]

    /// 最新收到的这个会话的状态，不登记观察（菜单、提示文字这种点开 / 指着才看的用，读了不会跟着每次推送重画）
    func sessionSnapshot(_ key: String) -> SessionInfo? { latestSessions[key] }

    func sessionSlot(_ key: String) -> SessionSlot {
        if let slot = sessionSlots[key] { return slot }
        let slot = SessionSlot(latestSessions[key])
        slot.setFace(faces.face(key: key, agent: slot.agent))
        sessionSlots[key] = slot
        return slot
    }

    /// 换上电脑推来的头像、昵称（状态里带的、改完接口回的）：变了才换，开着的对话页跟着换头像
    func setFaces(_ incoming: FacesPayload) {
        guard incoming != faces else { return }
        faces = incoming
        for (key, slot) in sessionSlots { slot.setFace(incoming.face(key: key, agent: slot.agent)) }
    }

    func chat(_ key: String) -> ChatStore {
        if let chat = chats[key] { return chat }
        let chat = ChatStore(key: key)
        chats[key] = chat
        return chat
    }

    /// 标记的永远排最前（新标记的在上），然后是置顶的（按置顶顺序），其余看排序方式（同网页版）：
    /// started 开始时间（新的在上，位置不跳）/ recent 最近活动 / status 状态优先（等你确认 → 出错 → 在跑 → 空闲）/ name 名称。
    /// 最后都按 key 定死先后：一样的两个会话不会每次刷新互换位置
    func sortedSessions(_ order: String) -> [SessionInfo] {
        func rank(_ s: SessionInfo) -> Double {
            if s.error != nil { return 0.5 }
            return ["waiting": 0, "busy": 1, "idle": 2][s.activity] ?? 3
        }
        func mark(_ s: SessionInfo) -> Int { marked.firstIndex(of: s.key) ?? Int.max }
        func pin(_ s: SessionInfo) -> Int { pinned.firstIndex(of: s.key) ?? Int.max }
        return sessions.sorted {
            if mark($0) != mark($1) { return mark($0) < mark($1) }
            if pin($0) != pin($1) { return pin($0) < pin($1) }
            switch order {
            case "recent":
                if ($0.updatedAt ?? 0) != ($1.updatedAt ?? 0) { return ($0.updatedAt ?? 0) > ($1.updatedAt ?? 0) }
            case "status":
                if rank($0) != rank($1) { return rank($0) < rank($1) }
                if ($0.updatedAt ?? 0) != ($1.updatedAt ?? 0) { return ($0.updatedAt ?? 0) > ($1.updatedAt ?? 0) }
            case "name":
                let c = $0.title.localizedStandardCompare($1.title)
                if c != .orderedSame { return c == .orderedAscending }
            default:
                if ($0.startedAt ?? 0) != ($1.startedAt ?? 0) { return ($0.startedAt ?? 0) > ($1.startedAt ?? 0) }
            }
            return $0.key < $1.key
        }
    }

    /// 有给你的新消息：不在屏幕上、没在干活、最近一轮不是别的会话来信引起的（会话之间的往来回给发信的会话就行，11-10 反馈：
    /// 会话间的消息它有时候顺带回你一句，又冒出来新消息），而且在任何一端看过之后又有了动静（手机上看过，Mac 上就不再标）
    func isUnread(_ s: SessionInfo) -> Bool {
        !isOpen(s.key) && !s.isBusy && !s.fromPeer && (s.updatedAt ?? 0) > max(seen[s.key] ?? 0, s.viewedAt ?? 0)
    }

    /// 这个会话正开在屏幕上（分列里的任一列）
    func isOpen(_ key: String) -> Bool { (openCounts[key] ?? 0) > 0 }

    /// 需要你看一眼的会话数（等你确认、有新消息），显示在返回按钮上
    var attentionCount: Int {
        sessions.filter { !isOpen($0.key) && ($0.isWaiting || isUnread($0)) }.count
    }

    func markSeen(_ key: String) {
        seen[key] = max(Date().timeIntervalSince1970 * 1000, session(key)?.updatedAt ?? 0)
        UserDefaults.standard.set(seen, forKey: "seen")
    }

    // MARK: 通知收件箱

    private var inboxSeen: Double { UserDefaults.standard.double(forKey: "inboxSeen") }

    func refreshInbox() async {
        guard let reply = try? await api.get(InboxReply.self, "/api/inbox", ["limit": "100", "since": String(Int64(inboxSeen))]) else { return }
        inboxUnread = reply.entries.count
    }

    /// 打开了收件箱：最新那条之前的都算看过
    func markInboxSeen(_ latest: Double) {
        if latest > inboxSeen { UserDefaults.standard.set(latest, forKey: "inboxSeen") }
        inboxUnread = 0
    }

    func setQuickReplies(_ list: [String]) { quickReplies = list }

    func rememberPastAgent(_ key: String, agent: String?) {
        let slot = sessionSlot(key)
        guard slot.info == nil else { return }
        let id = agent ?? slot.knownAgent ?? Agents.defaultID
        slot.rememberAgent(id)
        slot.setFace(faces.face(key: key, agent: id))
    }

    func rememberPast(_ session: PastSession) {
        pastMeta[session.key] = session
        rememberPastAgent(session.key, agent: session.agent)
    }

    func loadPastMeta(_ key: String) async {
        guard session(key) == nil, pastMeta[key] == nil,
              let reply = try? await api.data("/api/session-meta", ["key": key]),
              let object = try? JSONSerialization.jsonObject(with: reply) as? [String: Any],
              let meta = object["session"], let data = try? JSONSerialization.data(withJSONObject: meta),
              let past = try? JSONDecoder().decode(PastSession.self, from: data) else { return }
        rememberPast(past)
    }

    /// 新建任务开始了：等这个项目里冒出一个新会话，3 分钟内出现就自动打开
    /// expectId：电脑端预先定好的会话编号（new-session 回的 sessionId），有就按编号认（目录写法可能不同，如 /tmp 和 /private/tmp）
    func awaitNewSession(sourceId: String, cwd: String, expectId: String? = nil) {
        awaitNew = (sourceId, cwd, Set(sessions.map(\.key)), Date().addingTimeInterval(180), expectId.map { sourceId + "#" + $0 }, Date())
    }

    /// 会话是不是发送之后才起的（留两分钟给电脑和手机的钟差；startedAt 是毫秒）。没有启动时间的照旧认
    /// 发出后头 20 秒只认发送时刻前 5 秒以后起的（列表没收全时，两分钟内在同一目录开的上一个会话会先到，12-15 Win11 测试台），之后才放宽到两分钟（留给两台电脑的钟差）
    static func started(_ startedAt: Double?, after sent: Date) -> Bool {
        guard let raw = startedAt, raw > 0 else { return true }
        let margin: Double = Date().timeIntervalSince(sent) < 20 ? 5 : 120
        return (raw > 1e11 ? raw / 1000 : raw) >= sent.timeIntervalSince1970 - margin
    }

    private func checkAwaitNew() {
        guard let wait = awaitNew else { return }
        if Date() > wait.until { awaitNew = nil; return }
        // 先认预定编号；认不到（后台起不来改在 VS Code 里开的编号对不上）再认这个目录里发送之后才起的。只看「发送时不在列表里」会认错：
        // 电脑刚重启、列表还没收全时发送，收齐后目录里的老会话全成了「新出现的」（12-15 Mac 上打开了老会话）
        guard let hit = wait.expect.flatMap({ expect in sessions.first { $0.key == expect } }) ?? (wait.expect != nil && Date().timeIntervalSince(wait.sent) < 20 ? nil : sessions.filter({ session in   // 有编号时先等它 20 秒
            !wait.known.contains(session.key) && session.sourceId == wait.sourceId
                && (session.cwd == wait.cwd || (session.cwd ?? "").hasPrefix(wait.cwd + "/")) && Self.started(session.startedAt, after: wait.sent)
        }).max(by: { ($0.startedAt ?? 0) < ($1.startedAt ?? 0) })) else { return }   // 有几个取最晚起的
        awaitNew = nil
        flash(L("新会话已开始"))
        pendingOpen = hit.key
    }

    // MARK: 连接

    func start() {
        guard streamTask == nil else { return }
        if !embedded {
            // 在后台时 App 被挂起、收不到网络变化通知，回来时可能已经从 Wi-Fi 换到流量（或反过来）：
            // 先让点对点重新探路、请求重新选路，不然会拿着失效的旧路一直连不上。
            // 离开超过 5 秒：Mac 那头 6 秒没收到包就当这条连接断了，手机这头却要等超时才知道，直接重连
            NetLog.note("foreground", ["away": backgroundAt.map { Int(Date().timeIntervalSince($0)) } ?? -1])
            PhoneP2P.shared.resume()
            refreshLinkedForwards()
            if let away = backgroundAt, Date().timeIntervalSince(away) > 5 { PhoneP2P.shared.reconnect() }
            backgroundAt = nil
            PhoneP2P.shared.networkChanged()
            api.networkChanged()
        }
        if api.remoteRefused == nil {
            api.remoteRefused = { [weak self] in
                await MainActor.run {
                    NetLog.note("forward_refused")
                    self?.refreshRemoteForward()
                }
            }
        }
        connect()
        // 回到前台时屏幕上本来就停着的对话页：不是这次点开的，不算打开过（见 passiveKeys）
        passiveKeys.formUnion(openCounts.keys)
        RestoredPanes.picked = { [weak self] key in MainActor.assumeIsolated { self?.engaged(key) } }
        startViewedReports()
        if embedded { return }
        startLinked()
        #if !KITELINE_MAC
        if MacStore.shared.isDemo, !everConnected { flash(L("演示模式：使用示例数据，未连接电脑。可在设置中退出")) }
        #endif
        startPresence()
        startRemote()
        startLanWatch()
        net.start(api)
        if pathWatch == nil {
            pathWatch = NetPath.shared.onChange { [weak self] in Task { @MainActor in self?.networkChanged() } }
        }
        if proWatch == nil {
            proWatch = NotificationCenter.default.addObserver(forName: .tarsProChanged, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.proChanged() }
            }
        }
    }

    /// 远程访问：按 Mac 的公钥连过去，把本机转发地址加进候选（在 Wi-Fi 上局域网地址优先；用流量时只走它）
    private func startRemote() {
        // 远程访问是订阅功能：免费版只在局域网里用，不启动（也不占中继）
        guard Store.shared.isPro, let info = MacStore.shared.current?.remote else { return }
        api.useRemote(Task { await PhoneP2P.shared.connect(info) })
    }

    /// 重开远程访问在本机的监听端口（端口变了就告诉请求层）
    private func refreshRemoteForward() {
        refreshLinkedForwards()
        guard PhoneP2P.shared.localURL != nil else { return }
        let before = PhoneP2P.shared.localURL
        PhoneP2P.shared.resume()
        if let after = PhoneP2P.shared.localURL, after != before {
            api.useRemote(Task { () -> URL? in after })
        }
    }

    /// 远程访问卡住了（换了网络、从后台回来后一直连不上电脑）：把点对点端点整个关掉重开，等于替用户把 App 退出重开。
    /// 11-13 用户遇到：出门从 Wi-Fi 换到流量后一直连不上，退出 App 重开才好（电脑、中继那头都正常，六分钟里手机一次都没连过去）。
    /// 一分钟最多重开一次：电脑真的关机、睡眠时不来回折腾
    private func restartRemoteIfStuck() {
        if let at = remoteRestartAt, Date().timeIntervalSince(at) < 60 { return }
        restartRemote()
    }

    /// 把远程访问的点对点端点整个关掉重开（诊断发现「中继通、电脑没回应」时也调）
    func restartRemote() {
        guard Store.shared.isPro, PhoneP2P.available, let info = MacStore.shared.current?.remote else { return }
        remoteRestartAt = Date()
        let link = PhoneP2P.shared.link
        NetLog.note("p2p_restart", ["up": link.up, "path": link.path.rawValue, "fails": link.fails, "relay": link.relayOnline])
        NetLog.saveP2PLogs()
        PhoneP2P.shared.stop()
        api.useRemote(Task { await PhoneP2P.shared.connect(info) })
        startLinkedRemotes()   // 另加电脑的通道跟着端点一起关了，重开（等主电脑的端点开好，不各开一个）
        api.networkChanged()
    }

    /// 订阅状态变了：订阅了就开远程访问；没订阅了（过期、开发版模拟免费）就关掉，只走局域网
    private func proChanged() {
        if Store.shared.isPro {
            startRemote()
            startLinkedRemotes()
        } else {
            PhoneP2P.shared.stop()
        }
        networkChanged(force: true)
    }

    /// 换了网络（Wi-Fi ↔ 5G）：远程访问重新探路。
    /// 走着远程访问时实时连接不用动：它在同一条连接里换路（局域网直连 ↔ 中继），不断开；
    /// 走着局域网地址时这条 TCP 连接多半已经断了（或换了网），马上换到新路上，不等它超时。
    /// force：不管走的哪条路都重新选（订阅变了、诊断查通了路）
    func networkChanged(restartStream: Bool = true, force: Bool = false) {
        NetLog.note("network_changed", ["route": "\(api.routeKind)", "force": force, "restart": restartStream])
        // 本机转发的监听端口可能已被 iOS 回收：App 被挂起又恢复、却没经过「切到后台 → 回到前台」（start 里的 resume）时就会这样，
        // 之后连本机端口直接被拒，在流量下又没有局域网可退，只能退出重开 App（11-13 用户出门时）。每次换网络、回到前台都重开一下（一般还是同一个端口）
        refreshRemoteForward()
        PhoneP2P.shared.networkChanged()
        if restartStream { linkedNetworkChanged() }
        if !force, api.routeKind == .remote, ProGate.isUnlocked { return }
        api.networkChanged()
        guard restartStream, streamTask != nil else { return }
        streamTask?.cancel()
        streamTask = nil
        needResync = true
        connect()
    }

    /// 每次连上 Mac 都对一下远程访问信息：Mac 后来才开远程访问、换了中继，都在这时跟上
    private func refreshRemote() {
        guard PhoneP2P.available, let phoneId = PhoneP2P.publicId() else { return }
        let api = api
        Task {
            guard let reply = try? await api.post("/api/p2p/join", body: ["id": phoneId]), let info = RemoteInfo(reply) else { return }
            if info != MacStore.shared.current?.remote {
                MacStore.shared.setRemote(info)
                startRemote()
            }
        }
    }

    /// 切到后台：iOS 会掐掉连接，主动断开，回来再连、再补上这段时间的变化
    func stop() {
        NetLog.note("background")
        backgroundAt = Date()
        streamTask?.cancel()
        streamTask = nil
        if let pathWatch { NetPath.shared.cancel(pathWatch) }
        pathWatch = nil
        presenceTask?.cancel()
        presenceTask = nil
        viewedTask?.cancel()
        viewedTask = nil
        lanTask?.cancel()
        lanTask = nil
        net.stop()
        stopLinked()
        connected = false
        needResync = true
        let api = api
        Task { _ = try? await api.post("/api/presence", body: ["visible": false]) }
        for host in linkedHosts.values {
            let api = host.api
            Task { _ = try? await api.post("/api/presence", body: ["visible": false]) }
        }
    }

    private func connect() {
        streamTask = Task { [weak self] in
            var delay = 1.0
            var misses = 0
            while !Task.isCancelled {
                guard let api = self?.api else { return }
                do {
                    var opened = false
                    api.stateHave = self?.stateHave()
                    for try await (event, data) in api.events() {
                        guard let self, !Task.isCancelled else { return }
                        if !opened {
                            opened = true
                            // 连上过又断了：第一次马上重连（远程访问重连好了、换了路），连不上再慢慢退避
                            delay = 0.3
                            NetLog.note("stream_open", ["via": "\(api.routeKind)", "link": "\(PhoneP2P.shared.link.path)"])
                            self.opened()
                        }
                        self.handle(event, data)
                    }
                    NetLog.note("stream_end", ["err": "eof", "via": "\(api.routeKind)"])
                    NetLog.saveP2PLogs()
                } catch let error as APIError where error.unauthorized {
                    // 这台手机在 Mac 上被停用了，或者 Mac 重置了配对（同组还有别的电脑就换过去）
                    MacStore.shared.dropCurrent()
                    return
                } catch {
                    NetLog.note("stream_end", ["err": "\(error)", "cancelled": Task.isCancelled, "via": "\(api.routeKind)"])
                    NetLog.saveP2PLogs()
                    if !Task.isCancelled { self?.connectionError = error.localizedDescription }
                }
                guard let self, !Task.isCancelled else { return }
                self.connected = false
                self.needResync = true
                // 几个地址一起探路：哪个通就先用哪个（Wi-Fi 断了就走远程访问）
                if await api.probe() {
                    delay = min(delay, 1)
                    misses = 0
                } else {
                    misses += 1
                    // 连续两次哪条路都不通：远程访问的端点可能卡住了，整个重开一次（等于替用户把 App 退出重开）
                    if misses >= 2, !self.embedded { self.restartRemoteIfStuck() }
                    // 这台电脑连续连不上：和它互联的电脑里有连得上的就换过去（两台里有一台在线就能用）
                    if misses >= 2, !self.embedded, await self.switchToReachableComputer() { return }
                }
                try? await Task.sleep(seconds: delay)
                delay = min(max(delay * 2, 1), 15)
            }
        }
    }

    private func opened() {
        connected = true
        everConnected = true
        connectionError = nil
        terminals.reconnected()
        flushQueued()
        refreshRemote()
        #if !KITELINE_MAC
        // 锁屏推送：每次连上都对一下订阅（换了推送令牌、关了通知，Mac 那边跟着变）
        if !embedded {
            PushSetup.shared.connected(self)
            LiveActivities.shared.connected(self)   // 实时活动的令牌也报一下
        }
        #endif
        Task {
            await refreshInbox()
            await refreshTodos()
            await refreshFavorites()
            await peers.load(api)
            await groups.load(api)   // 老版本电脑端没有这个接口：取不到就是空的
            await desk.refresh(api)   // 老版本电脑端没有：取不到就当没配置
            if !embedded { await syncComputers() }
            #if !KITELINE_MAC
            // 这台手机订阅了：替这台电脑开通 Kiteline Pro（电脑之间经中继要用）
            if !embedded { await ComputerPro.sync(api) }
            #endif
        }
        if needResync {
            needResync = false
            resync()
        }
    }

    /// 两条路的状态，设置 → 连接里的两个灯（nil = 还没测完）：局域网（直连电脑）、中继
    @Tracked private(set) var lanUp: Bool?
    @Tracked private(set) var relayUp: Bool?

    /// 现在走的路，给人看（设置、诊断里显示）。读远程访问的状态，换路时跟着变
    var routeLabel: String {
        _ = PhoneP2P.shared.link
        return api.routeLabel
    }

    /// 两个灯里哪个正在用
    var usingLAN: Bool { api.routeKind == .lan || api.routeKind == .remote && PhoneP2P.shared.link.onLAN }
    var usingRelay: Bool { api.routeKind == .remote && PhoneP2P.shared.link.path == .relay }

    /// 每 3 秒读一次远程访问的状态（本机调用，不发请求）；每 15 秒测一次局域网（只连家里的电脑，不经过服务器）。
    /// 走着远程访问时不换路（它自己在连接里换）；走着局域网地址时它断了马上换到远程访问，远程访问直连了也换回去
    private func startLanWatch() {
        lanTask?.cancel()
        lanTask = Task { [weak self] in
            var round = 0
            while !Task.isCancelled {
                guard let self else { return }
                if round % 5 == 0 { await self.checkRoutes() } else { self.readLink() }
                round += 1
                try? await Task.sleep(seconds: 3)
            }
        }
    }

    private func readLink() {
        guard PhoneP2P.shared.localURL != nil else { return }
        let link = PhoneP2P.shared.refreshLink()
        relayUp = link.relayOnline
        if link.onLAN { lanUp = true }
    }

    /// 连着 Wi-Fi、远程访问却一直走中继（手机和电脑之间的直连被挡了），又测得通局域网地址：连着几轮了
    private var relayOnWiFiRounds = 0

    /// 测一轮，按「远程访问直连就用它；局域网地址断了就换到远程访问」换路
    private func checkRoutes() async {
        readLink()
        NetLog.saveP2PLogs()
        let link = PhoneP2P.shared.link
        // 远程访问正走局域网直连：局域网肯定通，不用另外测
        var lan: URL?
        if !link.onLAN { lan = await api.probeLAN() }
        guard !Task.isCancelled else { return }
        lanUp = link.onLAN || lan != nil
        if PhoneP2P.shared.localURL == nil { relayUp = nil }
        guard connected else { return }   // 还没连上：实时连接自己会探路重连
        switch api.routeKind {
        case .lan:
            // 远程访问已经直连上了（含同一 Wi-Fi 里的局域网直连）：换过去，以后换网络不用断线重连；
            // 局域网地址断了（离开家、Wi-Fi 换了）：也换到远程访问
            let direct = link.up && link.path == .direct
            if direct || lan == nil, let relayURL = await api.probeRelay() { switchRoute(to: relayURL) }
        case .remote:
            // 在家却一直走中继（中继限速、绕远）：一分钟（4 轮）都这样就换到局域网地址。
            // 先等一分钟：局域网只是短暂不通（没断 Wi-Fi）时，远程访问自己会在一分钟内升级回直连，不用断线重连
            relayOnWiFiRounds = link.path == .relay && lan != nil ? relayOnWiFiRounds + 1 : 0
            if relayOnWiFiRounds >= 4, let lan {
                relayOnWiFiRounds = 0
                switchRoute(to: lan)
            }
        default:
            break
        }
    }

    /// 换路：请求从现在起走新路，实时连接也断开重连到新路上
    private func switchRoute(to url: URL) {
        NetLog.note("switch_route", ["from": "\(api.routeKind)", "to": "\(MacAPI.AddressKind.of(url))"])
        api.use(url)
        guard streamTask != nil else { return }
        streamTask?.cancel()
        streamTask = nil
        needResync = true
        connect()
    }

    /// 告诉 Mac 这台手机正开着 Kiteline：开着时提醒只在 App 里弹横幅，不再发锁屏推送
    private func startPresence() {
        presenceTask?.cancel()
        presenceTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let api = self?.api else { return }
                _ = try? await api.post("/api/presence", body: ["visible": true])
                // 另加的电脑也报：App 开着时它们也不推锁屏（App 里有横幅）
                for linked in self?.linkedHosts.values.map(\.api) ?? [] {
                    _ = try? await linked.post("/api/presence", body: ["visible": true])
                }
                try? await Task.sleep(seconds: 30)
            }
        }
    }

    /// 告诉电脑这几个会话的详情打开过：电脑会把 24 小时没在 Kiteline 里打开过详情的会话自动关掉、移进历史（Mac 端 IdleClose）。
    /// 对话页打开时报一次；开着、App 在前台（Mac：窗口在屏幕上看得见）时每 10 分钟再报一次，一直摆在屏幕上看的不算没打开。
    /// 只报人打开着的对话页：别的会话发来消息、它在后台回复，都不经过这里。
    /// 不再带本机记的最后看过（seen）：那份连回到前台时停着的页面也记，会把没点开的会话算成看过（11-29 起，电脑端的合并留给旧版）
    func reportViewed(_ keys: [String]? = nil) {
        let keys = keys ?? openCounts.keys.filter { !passiveKeys.contains($0) }
        guard !keys.isEmpty else { return }
        var body: [String: Any] = ["keys": keys]
        let api = api
        // 直连的其他电脑上的会话报给那台（它的「闲置自动关闭」按它算）；其余报给主电脑
        var byHost: [String: [String]] = [:]
        for key in keys { if let id = hub.computer(of: key) { byHost[id, default: []].append(key) } }
        if !byHost.isEmpty {
            let mine = keys.filter { hub.computer(of: $0) == nil }
            body["keys"] = mine
            for (_, list) in byHost { Task { _ = try? await api.post("/api/viewed", body: ["keys": list]) } }
            if mine.isEmpty { return }
        }
        Task { _ = try? await api.post("/api/viewed", body: body) }
    }

    /// 回到前台（start）先报一次开着的（回到前台时本来就停着的不报，见 passiveKeys），之后每 10 分钟；切到后台（stop）停
    private func startViewedReports() {
        viewedTask?.cancel()
        viewedTask = Task { [weak self] in
            while !Task.isCancelled {
                if let self, self.windowVisible { self.reportViewed() }
                try? await Task.sleep(seconds: 600)
            }
        }
    }

    private var windowVisible: Bool {
        #if os(macOS)
        NSApp.windows.contains { $0.isVisible && $0.canBecomeMain && $0.occlusionState.contains(.visible) }
        #else
        true   // 手机切到后台就 stop()，这个循环跟着停
        #endif
    }

    private func handle(_ event: String, _ data: Data) {
        PerfTrace.measure("事件 \(event) \(data.count)B") { handleEvent(event, data) }
    }

    private func handleEvent(_ event: String, _ data: Data) {
        let decoder = JSONDecoder()
        #if os(iOS)
        // 世界模式开着：整份状态（增量合成整份后会再走一遍 "state"）、对话、会话之间的消息、负载、待办也转给网页
        WorldBridge.current?.event(event, data)
        #endif
        switch event {
        case "state":
            stateRaw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            stateSeq = stateRaw?["stateSeq"] as? Int
            cachedRaw = nil
            primaryRaw = stateRaw
            if !linkedHosts.isEmpty {
                applyCombined()   // 和直连的其他电脑的状态合成一份（Model/LinkedHosts.swift）
            } else if let state = try? decoder.decode(StatePayload.self, from: data) {
                apply(state)
                Offline.saveState(data)
            }
        case "statepatch", "statesync":
            // statepatch：只有变了的部分，接得上（以手里这份为底）就合进去。statesync：重连时电脑按手里那份的指纹只补的差异。
            // 接不上（中间漏了一份）、合完摘要对不上（digest，老版电脑不带就不查）：清掉手里的，重连收整份
            let patch = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            let mergedState = event == "statesync" ? Self.mergeSync(stateRaw ?? cachedRaw, patch: patch)
                : Self.mergeState(stateRaw, seq: stateSeq, patch: patch)
            let digestOK = mergedState.map { merged in (patch["digest"] as? String).map { $0 == Self.stateDigest(merged) } ?? true } ?? false
            guard let merged = mergedState, digestOK,
                  let full = try? JSONSerialization.data(withJSONObject: merged) else {
                NetLog.note("statepatch_gap", ["event": event, "have": stateSeq ?? -1, "base": patch["base"] as? Int ?? -1,
                                               "digest": mergedState != nil])
                stateRaw = nil
                stateSeq = nil
                cachedRaw = nil
                guard streamTask != nil else { break }
                streamTask?.cancel()
                streamTask = nil
                needResync = true
                connect()
                break
            }
            handleEvent("state", full)
        case "entries":
            if let entries = try? decoder.decode(EntriesEvent.self, from: data) {
                // 电脑把所有会话的新消息都推过来：没打开过、或打开过但已经休眠（见 close）的会话不收，打开时再按页取。
                // 以前每个会话都建一份、一直往里攒，会话多、开一整天内存一路涨（11-10 反馈：标签多了卡、要省资源）
                guard let chat = chats[entries.key], chat.loaded || chat.loading || isOpen(entries.key) else { break }
                // 几个会话同时来新消息时一轮只放行一个（见 ChatPacer；只有 Mac 主包排队，别处当场执行）
                ChatPacer.shared.run(entries.key) { [self] in
                    // 朗读模式：正在看的会话里 Claude 新说的话自动读（刚到的，不是翻出来的旧记录）
                    if Speaker.shared.autoRead, entries.key == current {
                        let fresh = Date().timeIntervalSince1970 * 1000 - 120_000
                        for item in entries.items.sorted(by: ChatItem.ordered)
                        where item.t == "text" && chat.items[item.id] == nil && (item.ts ?? 0) > fresh && !(item.text ?? "").isEmpty {
                            Speaker.shared.enqueue(item.text ?? "", id: item.id, key: entries.key)
                        }
                    }
                    PerfTrace.measure("合并 \(entries.items.count) 条") { chat.add(entries.items) }
                    if chat.loaded { PerfTrace.measure("离线缓存 \(chat.items.count) 条") { Offline.saveChat(entries.key, Array(chat.items.values)) } }
                }
            }
        case "live":
            // 正在生成的文字：只给开着的会话（没打开的等记录）
            if let event = try? decoder.decode(LiveEvent.self, from: data), let chat = chats[event.key], chat.loaded || isOpen(event.key) {
                ChatPacer.shared.run(event.key) { PerfTrace.mark("逐字"); chat.applyLive(event) }
            }
        case "reset":
            if let reset = try? decoder.decode(KeyEvent.self, from: data) {
                ChatPacer.shared.flush(reset.key)   // 排着没做的先做完，再清空
                chats[reset.key]?.reset()
                if isOpen(reset.key) {
                    if chats[reset.key]?.loading == true { pendingHistoryReload.insert(reset.key) }
                    else { Task { await loadHistory(reset.key, older: false) } }
                }
            }
        case "notify":
            guard let note = try? decoder.decode(NotifyEvent.self, from: data) else { break }
            if note.inbox == true { inboxUnread += 1 }
            // 朗读模式：别的会话需要你确认、有结论了，播报一句
            if Speaker.shared.autoRead, note.key != current, ["attention", "conclusion"].contains(note.kind ?? "") {
                // 整句交给翻译（英文语序不同）：「标题，需要你确认。正文」/「Title needs your approval. Body」
                let title = note.title ?? "", body = String((note.body ?? "").prefix(80))
                Speaker.shared.enqueue(note.kind == "attention" ? L("%@，需要你确认。%@", title, body) : L("%@，有结论了。%@", title, body),
                                       id: "notify-\(Date().timeIntervalSince1970)", key: note.key)
            }
            if note.key.map(isOpen) != true, viewingGroup.map({ note.route == "group:" + $0 }) != true { banner = note }
        case "todos":
            receiveTodos(data)
        case "favorites":
            applyFavorites(data)
        case "groups":
            groups.apply(data)
        case "group_msg":
            groups.receive(data)
        case "desk":
            desk.receive(data)
            if desk.watching { Task { await desk.refresh(api) } }
        case "sys":
            if let sys = try? decoder.decode(MachineStatsEvent.self, from: data) { machineStats[sys.id] = sys.stats }
        case "peers":
            if let event = try? decoder.decode(PeersEvent.self, from: data) { peers.receive(event.links, backfill: event.backfill == true) }
        case "term", "term_exit", "term_open", "term_meta":
            terminals.receive(event, data)
        case "browser_frame", "browser_ask", "center_frame":
            browsers.receive(event, data)
        default:
            break
        }
    }

    /// 直连的其他电脑推来的事件（已换成本机写法）
    func handleEventFromLinked(_ event: String, _ data: Data) { handle(event, data) }

    /// 合成好的状态（Model/LinkedHosts.swift）
    func applyState(_ state: StatePayload) { apply(state) }

    /// 某台机器现在的 CPU、内存、网速：连着电脑、这台机器在线才给（断线时留下的旧数、离线缓存里的不显示）
    func liveStats(_ sourceId: String) -> MachineStats? {
        guard connected, sources.first(where: { $0.id == sourceId })?.online ?? true else { return nil }
        return machineStats[sourceId]
    }

    /// 消息翻译先交给这台电脑（translate = 有 /api/translate；translateLocal = 能只在电脑本机翻，Mac 的系统翻译）
    private func registerHostTranslate() {
        guard hostFeatures.contains("translate") else { Translator.shared.hostTranslate = nil; return }
        let api = api, local = hostFeatures.contains("translateLocal")
        Translator.shared.hostTranslate = { text, source, target, localOnly in
            if localOnly && !local { throw TranslateError(L("这台电脑不能在本机翻译")) }
            let data: Data
            do {
                data = try await api.postData("/api/translate", body: ["text": text, "to": target, "from": source, "local": localOnly])
            } catch let error as APIError {
                throw TranslateError(L("电脑翻译失败：%@", error.message), pause: error.status == 400 ? nil : 60)
            } catch {
                throw TranslateError(L("连不上电脑"), pause: 30)
            }
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let out = object["text"] as? String else {
                throw TranslateError(L("电脑返回了无法识别的内容"))
            }
            return out
        }
    }

    private func apply(_ state: StatePayload) {
        host = state.host ?? host
        version = state.version ?? version
        HostPlatform.current = state.platform ?? ""
        if let features = state.features {
            hostFeatures = Set(features)
            registerHostTranslate()
        }
        if let value = state.hosted, value != hosted { hosted = value }
        // 先登记，下面换会话列表时新 agent 的标志就画得出来；插件信息变了而会话没变（先显示的是上次的缓存）也要重画一遍
        let agentsChanged = state.agents.map { $0 != agentProfiles } ?? false
        if agentsChanged, let agents = state.agents { Agents.register(agents); agentProfiles = agents }
        // 会话群的席位（Kiteline 为群开的会话）不进会话列表：单独放着，群聊页按成员 key 查得到
        let everything = state.sessions ?? []
        let incoming = everything.filter { $0.seatOf == nil }
        let seats = everything.filter { $0.seatOf != nil }
        if seats != seatSessions || agentsChanged { seatSessions = seats }
        // 和上次一模一样就不换：换了的话所有读 sessions 的页面都要重算
        if incoming != sessions || agentsChanged { sessions = incoming }
        #if !KITELINE_MAC
        if !embedded { LiveActivities.shared.sessionsChanged(incoming, host: host) }   // 前台时有会话在干活：本机开实时活动
        #endif
        latestSessions = Dictionary(everything.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let titles = latestSessions.mapValues(\.title)
        if titles != sessionTitles { sessionTitles = titles }
        for (key, slot) in sessionSlots {
            let info = latestSessions[key]
            if slot.info == info { continue }
            // 只是详情变了（正在执行哪个工具、用量……）：几个会话错开放行（见 ChatPacer，只有 Mac 主包排队）；状态、agent 变了的当场换
            if info?.activity == slot.activity, info?.agent == slot.agent {
                ChatPacer.shared.run(key) { slot.set(info) }
            } else {
                // 先把排着的旧详情放掉，否则它们晚一轮执行会把刚换上的状态盖回旧的
                ChatPacer.shared.flush(key)
                slot.set(info)
            }
        }
        if let incoming = state.faces { setFaces(incoming) } else { for (key, slot) in sessionSlots { slot.setFace(faces.face(key: key, agent: slot.agent)) } }
        sources = state.sources ?? []
        let incomingAlerts = state.alerts ?? []
        if incomingAlerts != alerts {
            alerts = incomingAlerts
            // 忽略过的状况已经没了：忘掉，以后再出现照常显示
            let live = Set(incomingAlerts.map(Self.alertMark))
            if !ignoredAlerts.isSubset(of: live) {
                ignoredAlerts = ignoredAlerts.intersection(live)
                UserDefaults.standard.set(Array(ignoredAlerts), forKey: "ignoredAlerts")
            }
        }
        if let sys = state.sys { machineStats = sys }
        me = state.me
        quickReplies = state.quickReplies ?? []
        // 刚在手机上改的置顶 / 标记，电脑确认前推来的旧列表不覆盖（见 pendingFlags）
        let incomingPinned = reconcileFlags(state.pinned ?? [], list: "pin")
        if incomingPinned != pinned { pinned = incomingPinned }
        if let incoming = state.marked {
            let merged = reconcileFlags(incoming, list: "mark")
            if merged != marked { marked = merged }
        }
        muted = Set(state.muted ?? [])
        quietActive = state.quietActive ?? false
        // 第一次见到的会话不算未读，之后有新动静才亮红点
        var changed = false
        for s in sessions where seen[s.key] == nil {
            seen[s.key] = s.updatedAt ?? Date().timeIntervalSince1970 * 1000
            changed = true
        }
        // 开着的对话「看过」的时间跟着往后推，但每个最多一分钟记一次：以前每次推来状态都记、整份写进偏好设置，
        // seen 一变列表里每行的未读都要重算——会话在输出时一秒好几次（12-05 量 Mac）。开着的本来就不算未读，关的时候 close 会记准
        let now = Date().timeIntervalSince1970 * 1000
        for key in openCounts.keys where session(key) != nil && now - (seen[key] ?? 0) > 60_000 {
            seen[key] = max(now, session(key)?.updatedAt ?? 0)
            changed = true
        }
        if changed { UserDefaults.standard.set(seen, forKey: "seen") }
        checkAwaitNew()
        reviveFailedChats()
        runLaunchPlans()
        #if os(iOS) && !targetEnvironment(macCatalyst) && !KITELINE_MAC
        // 等你确认 / 在工作的数变了：推给 Apple Watch 的表盘复杂功能
        if !embedded { WatchBridge.shared.phoneStateChanged(sessions) }
        #endif
    }

    /// 断线重连 / 回到前台：中间的变化可能漏了，重新拉列表和正在看的会话的最新一页
    /// 重连后补上断开这段时间的变化：状态不用另外取（流里第一条就是整份），只重新拉开着的对话
    func resync() {
        Task {
            for key in openCounts.keys where chat(key).loaded { await loadHistory(key, older: false) }
            for key in openCounts.keys where chat(key).failed { reloadHistory(key) }   // 头一回没读到的也再试
        }
    }

    /// 增量合进上一份完整状态（Mac 的 MobileServer.statePatch 出的）：base 要和手里这份的序号对上，不然返回 nil。
    /// upsert 的会话按 key 整条换、新的先放后面，remove 的拿掉，带了 order 就按它排；set / unset 换会话以外的字段
    /// 重连要带给电脑的指纹：restFp 和各会话的 fp（逗号隔开，见 MobileServer.stateSync）。手里没有、或是旧版电脑给的（没有指纹）就不带
    private func stateHave() -> String? {
        guard let raw = stateRaw ?? cachedRaw, let rest = raw["restFp"] as? String else { return nil }
        let fps = (raw["sessions"] as? [[String: Any]] ?? []).compactMap { $0["fp"] as? String }
        return ([rest] + fps).joined(separator: ",")
    }

    /// 和电脑的 MobileServer.digest 一样：restFp + "|" + 按顺序的会话 fp 用逗号连起来，SHA-256 前 16 位
    nonisolated static func stateDigest(_ state: [String: Any]) -> String {
        let fps = (state["sessions"] as? [[String: Any]] ?? []).map { $0["fp"] as? String ?? "" }
        let text = (state["restFp"] as? String ?? "") + "|" + fps.joined(separator: ",")
        return SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// 合上电脑补来的差异：会话按新顺序排，手里有的（指纹相同）沿用、upsert 里的换新；会话以外的部分有 rest 就整块换。
    /// 顺序里有手里没有、也没补来的会话（指纹对上了却找不到）：合不上，返回 nil
    nonisolated static func mergeSync(_ raw: [String: Any]?, patch: [String: Any]) -> [String: Any]? {
        guard let raw, let order = patch["order"] as? [String], let next = patch["seq"] as? Int else { return nil }
        let mine = raw["sessions"] as? [[String: Any]] ?? []
        let fresh = Dictionary((patch["upsert"] as? [[String: Any]] ?? []).compactMap { s in (s["key"] as? String).map { ($0, s) } },
                               uniquingKeysWith: { a, _ in a })
        let myByKey = Dictionary(mine.compactMap { s in (s["key"] as? String).map { ($0, s) } }, uniquingKeysWith: { a, _ in a })
        var sessions: [[String: Any]] = []
        for key in order {
            if let session = fresh[key] { sessions.append(session); continue }
            // 没补来的就是手里那条（指纹连 key 一起算，电脑认出手里有就是同一条）；合完还有摘要再核一遍
            guard let session = myByKey[key] else { return nil }
            sessions.append(session)
        }
        var state = patch["rest"] as? [String: Any] ?? raw
        state["sessions"] = sessions
        state["stateSeq"] = next
        state.removeValue(forKey: "digest")
        return state
    }

    nonisolated static func mergeState(_ raw: [String: Any]?, seq: Int?, patch: [String: Any]) -> [String: Any]? {
        guard var state = raw, let seq, patch["base"] as? Int == seq, let next = patch["seq"] as? Int else { return nil }
        var sessions = state["sessions"] as? [[String: Any]] ?? []
        let upsert = patch["upsert"] as? [[String: Any]] ?? []
        if !upsert.isEmpty {
            var index = Dictionary(sessions.enumerated().compactMap { i, s in (s["key"] as? String).map { ($0, i) } }, uniquingKeysWith: { a, _ in a })
            for session in upsert {
                guard let key = session["key"] as? String else { continue }
                if let i = index[key] { sessions[i] = session } else { index[key] = sessions.count; sessions.append(session) }
            }
        }
        if let remove = patch["remove"] as? [String], !remove.isEmpty {
            let gone = Set(remove)
            sessions.removeAll { ($0["key"] as? String).map(gone.contains) ?? false }
        }
        if let order = patch["order"] as? [String] {
            let byKey = Dictionary(sessions.compactMap { s in (s["key"] as? String).map { ($0, s) } }, uniquingKeysWith: { a, _ in a })
            sessions = order.compactMap { byKey[$0] }
        }
        state["sessions"] = sessions
        for (field, value) in patch["set"] as? [String: Any] ?? [:] { state[field] = value }
        for field in patch["unset"] as? [String] ?? [] { state.removeValue(forKey: field) }
        state["stateSeq"] = next
        return state
    }

    func refresh() async {
        do {
            let data = try await api.data("/api/state")
            let state = try JSONDecoder().decode(StatePayload.self, from: data)
            primaryRaw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if !linkedHosts.isEmpty { applyCombined(); return }
            apply(state)
            Offline.saveState(data)
        } catch {
            show(error)
        }
    }

    // 在读取期间切换到 VS Code 可能先收到 reset。等本次查询结束，再取一次最新消息。
    private var pendingHistoryReload = Set<String>()

    func loadHistory(_ key: String, older: Bool) async {
        let chat = chat(key)
        guard !chat.loading, !(older && !chat.hasMore) else { return }
        chat.loading = true
        defer {
            chat.loading = false
            if pendingHistoryReload.remove(key) != nil, isOpen(key) {
                Task { await loadHistory(key, older: false) }
            }
        }
        var query = ["key": key, "limit": "60"]
        if older {
            if let offset = chat.oldestOffset { query["before"] = String(offset) }
            if let ts = chat.oldestTs { query["beforeTs"] = String(Int64(ts)) }
        }
        // 手里已有的（离线缓存、断线前收到的）最新到哪一行：最新一页要是接不上它，中间那段得补
        let known = older ? nil : chat.newestOffset
        do {
            let page = try await api.get(HistoryPage.self, "/api/history", query)
            if older || !chat.loaded { chat.hasMore = (page.hasMore ?? false) && !page.items.isEmpty }
            chat.loaded = true
            chat.retrying = false
            chat.failed = false
            historyTries[key] = nil
            // 接不上手里已有的：先把中间缺的那段取齐，再和最新一页一次换上。原来先拼最新一页、再一页页往前补，
            // 每补一页对话重排一次，进去时内容连跳好几下（12-08 用户真机：一直在干活、离开久了的会话最明显）
            if let known, page.hasMore == true, let gap = await gapItems(key, page.items, known: known) {
                chat.add(page.items + gap.items)
                if let cursor = gap.dropBefore {
                    NetLog.note("history_gap_drop", ["known": known, "cursor": cursor])
                    chat.dropBefore(cursor)
                }
            } else {
                chat.add(page.items)
            }
            Offline.saveChat(key, Array(chat.items.values))
            if !older { Task { await reachPending(key) } }
        } catch {
            // 头一回就没读到：隔一会儿自己再读，还在试的时候不报错；试完了还不行才写在页面上
            if !older, !chat.loaded {
                if retryHistory(key) { return }
                chat.failed = true
            }
            show(error)
        }
    }

    /// 最新一页和手里已有的接不上（离开久了、断线期间 Claude 又做了很多步）：往前补到接上为止。
    /// 以前只把最新一页拼在缓存后面，中间那段不显示、往上翻也翻不到（12-06 反馈：手机上缺了 20:26 到 01:52 的全部回复）。
    /// 最多补 8 页（每页 200 行）；还接不上就丢掉更早的旧内容，往上翻时从这里接着取，不留空档
    /// 返回 nil：最新一页本来就接得上；否则是补回来的行，dropBefore 不为空时补满 8 页还接不上、要丢掉这一行以前的旧内容
    private func gapItems(_ key: String, _ latest: [ChatItem], known: Int) async -> (items: [ChatItem], dropBefore: Int?)? {
        let lines = latest.filter { !$0.id.hasPrefix("o") && $0.offset > 0 }
        guard var cursor = lines.map(\.offset).min(), cursor > known else { return nil }
        var cursorTs = latest.compactMap(\.ts).min()
        var items: [ChatItem] = []
        for _ in 0..<8 {
            var query = ["key": key, "limit": "200", "before": String(cursor)]
            if let cursorTs { query["beforeTs"] = String(Int64(cursorTs)) }
            guard let page = try? await api.get(HistoryPage.self, "/api/history", query) else { break }
            items += page.items
            let got = page.items.filter { !$0.id.hasPrefix("o") && $0.offset > 0 }
            // 前面没有内容了（中间只隔着不显示的行）：本来就接得上
            guard let oldest = got.map(\.offset).min() else { return (items, nil) }
            guard oldest < cursor else { break }
            if oldest <= known || page.hasMore != true { return (items, nil) }
            cursor = oldest
            cursorTs = page.items.compactMap(\.ts).min() ?? cursorTs
        }
        return (items, cursor)
    }

    /// 提前取好一个还没打开的会话的最新一页（Mac 空闲时把别的项目那套分屏提前建好，见 ProjectSpaces.schedulePrewarm）：
    /// 不算打开、读不到不报错不重试；和关掉的对话一样过 10 分钟放掉
    func preload(_ key: String) {
        guard !isOpen(key) else { return }
        let chat = chat(key)
        guard !chat.loaded, !chat.loading else { return }
        Task {
            guard let page = try? await api.get(HistoryPage.self, "/api/history", ["key": key, "limit": "60"]), !chat.loaded else { return }
            chat.hasMore = (page.hasMore ?? false) && !page.items.isEmpty
            chat.loaded = true
            chat.add(page.items)
            if !isOpen(key) { scheduleSleep(key) }
        }
    }

    /// 头一回读对话失败后已经自己重试过几次（读到了、重新打开就清掉）
    private var historyTries: [String: Int] = [:]
    /// 读不到的对话，在会话列表里重新出现后又从头试过几轮（最多 3 轮，免得一直读不到的没完没了地问）
    private var historyRevivals: [String: Int] = [:]

    /// 头一回读对话失败：1、2、4、8、15、15 秒后再读（共约 45 秒，够电脑连上各个来源）。返回排没排上
    private func retryHistory(_ key: String) -> Bool {
        let chat = chat(key)
        let tried = historyTries[key, default: 0]
        guard tried < 6, isOpen(key) else { chat.retrying = false; return false }
        historyTries[key] = tried + 1
        chat.retrying = true
        let delay = min(pow(2, Double(tried)), 15)
        Task {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard isOpen(key), !chat.loaded else { chat.retrying = false; return }
            await loadHistory(key, older: false)
        }
        return true
    }

    #if DEBUG || SNAPSHOT
    /// 调试遥控 chatstate：这个对话读取到哪一步了
    func historyState(_ key: String) -> String {
        let chat = chat(key)
        return "loaded=\(chat.loaded) loading=\(chat.loading) retrying=\(chat.retrying) failed=\(chat.failed) items=\(chat.items.count) "
            + "tries=\(historyTries[key] ?? 0) revivals=\(historyRevivals[key] ?? 0) open=\(isOpen(key)) listed=\(session(key) != nil) "
            + "range=\(chat.oldestOffset ?? -1)-\(chat.newestOffset ?? -1) hasMore=\(chat.hasMore)"
    }
    #endif

    /// 页面上点「重试」
    func reloadHistory(_ key: String) {
        let chat = chat(key)
        chat.failed = false
        chat.retrying = true   // 先画骨架：正好有一次读取在进行时下面这次会直接返回，等那次的结果（别留一片空白）
        historyTries[key] = nil
        Task { await loadHistory(key, older: false) }
    }

    /// 会话列表更新了：开着却一直没读到的对话，它的会话现在在列表里了（那台电脑连上了），再试
    private func reviveFailedChats() {
        for key in openCounts.keys {
            guard let chat = chats[key], chat.failed, !chat.loading, session(key) != nil, historyRevivals[key, default: 0] < 3 else { continue }
            historyRevivals[key, default: 0] += 1
            reloadHistory(key)
        }
    }

    /// 还挂着等回显的消息，回显可能已经在最新一页之前了：Claude 忙时插的话被交给它以后，它又跑了几百步，
    /// 手机那会儿没连着、重新打开只拉最新 60 条，认不出这条已经送到，占位就一直垫在对话最下面（11-26 用户遇到）。
    /// 往前多翻几页直到盖住它发出的时刻，找到回显 settle 会撤掉占位，消息显示在它真正交给 Claude 的位置
    private func reachPending(_ key: String) async {
        let chat = chat(key)
        for _ in 0..<8 {
            guard chat.hasMore, !chat.loading, let oldest = chat.oldestTs,
                  let sent = chat.pending.filter({ !$0.isFailed && !$0.inQueueStrip }).map(\.at).min(),
                  oldest > sent - 120_000 else { return }
            await loadHistory(key, older: true)
        }
    }

    /// 打开一个会话：离开超过 10 分钟的，标出「以下是新消息」。分列里不是当前列的（focus = false）不抢朗读
    func open(_ key: String, focus: Bool = true) {
        sleepTasks[key]?.cancel()
        sleepTasks[key] = nil
        openCounts[key, default: 0] += 1
        // 刚恢复出来的（启动、切项目 / 标签组）不算你点开的；其余都是点进来的
        if RestoredPanes.take(key) { passiveKeys.insert(key) } else { passiveKeys.remove(key) }
        if focus || current == nil { current = key }
        let chat = chat(key)
        if let last = seen[key], Date().timeIntervalSince1970 * 1000 - last > 10 * 60 * 1000 {
            chat.newSince = last
        } else {
            chat.newSince = nil
        }
        #if SNAPSHOT
        // 截图版看「离开期间小结」：TARS_DEMO_CATCHUP=分钟，当作离开了这么久
        if let minutes = ProcessInfo.processInfo.environment["TARS_DEMO_CATCHUP"].flatMap(Double.init) {
            chat.newSince = Date().timeIntervalSince1970 * 1000 - minutes * 60_000
        }
        #endif
        markSeen(key)
        if !passiveKeys.contains(key) { reportViewed([key]) }
        // 先放上次存在手机上的，连上后再换成最新的
        if !chat.loaded, chat.items.isEmpty, let cached = Offline.loadChat(key) { chat.add(cached) }
        historyTries[key] = nil
        historyRevivals[key] = nil
        chat.failed = false
        Task { await loadHistory(key, older: false) }
        Task { await loadVoices(key) }
    }

    /// 这个会话里用语音发过的消息：对话里画成语音条，点了能放。
    /// 只在打开对话页时取：电脑把这个请求也当「打开过详情」（不报 /api/viewed 的旧版靠它），别处别调
    private func loadVoices(_ key: String) async {
        // 恢复出来的页面带 passive=1：电脑别把这次取当成「打开过」（见 passiveKeys）
        guard let reply = try? await api.get("/api/voices", passiveKeys.contains(key) ? ["key": key, "passive": "1"] : ["key": key]),
              let list = reply["voices"] as? [[String: Any]] else { return }
        let chat = chat(key)
        for entry in list {
            guard let id = entry["id"] as? String, let text = entry["text"] as? String else { continue }
            chat.voices[text.trimmingCharacters(in: .whitespacesAndNewlines)] = VoiceClip(id: id, duration: entry["duration"] as? Double ?? 0)
        }
    }

    /// 在这页上动手了（发消息、点进这一块）：回到前台停着的、恢复出来的页面从这时起算打开过
    func engaged(_ key: String) {
        guard passiveKeys.remove(key) != nil, isOpen(key) else { return }
        reportViewed([key])
    }

    func close(_ key: String) {
        let left = (openCounts[key] ?? 1) - 1
        openCounts[key] = left > 0 ? left : nil
        if current == key, left <= 0 { current = openCounts.keys.first }
        markSeen(key)
        if left <= 0 {
            scheduleSleep(key)
            // 没点开过（回到前台时停着的、恢复出来的）就离开：不算看过
            if passiveKeys.remove(key) == nil { reportViewed([key]) }   // 看完离开：电脑记下最后看过的时间，别的设备上这个会话就不再标新消息
        }
    }

    /// 不在屏幕上的对话过多久放掉消息（同浏览器把后台标签休眠、Zen 的标签卸载）
    static var sleepAfter: TimeInterval = 600
    private var sleepTasks: [String: Task<Void, Never>] = [:]

    /// 对话页关了（切到别的标签、切走标签组、关了标签）：10 分钟内没再打开，就把这个会话已加载的消息放掉，也不再收它的新消息；
    /// 草稿、没发出去的消息、附件、展开过的步骤都留着。再打开时先放离线缓存（最近 80 条）、再从电脑取最新一页，看起来和没休眠一样。
    /// 正在发、排队、发送失败的消息还在的不休眠（要等它回显）
    private func scheduleSleep(_ key: String) {
        sleepTasks[key]?.cancel()
        sleepTasks[key] = Task { [weak self] in
            try? await Task.sleep(seconds: Self.sleepAfter)
            guard !Task.isCancelled, let self else { return }
            self.sleepTasks[key] = nil
            guard !self.isOpen(key), let chat = self.chats[key], chat.loaded, chat.pending.isEmpty, !chat.loading else { return }
            chat.reset()
        }
    }

    /// 不在屏幕上的对话现在就休眠（不等 10 分钟，电脑状态栏「释放内存」用）：条件同 scheduleSleep。返回放掉了几个
    @discardableResult
    func sleepIdleChats() -> Int {
        var count = 0
        for (key, chat) in chats where !isOpen(key) && chat.loaded && chat.pending.isEmpty && !chat.loading {
            sleepTasks[key]?.cancel()
            sleepTasks[key] = nil
            chat.reset()
            count += 1
        }
        return count
    }

    /// 自测用：开着的、已加载消息的、休眠中的会话各几个，消息一共多少条
    var chatMemory: String {
        let loaded = chats.values.filter(\.loaded)
        let opened = openCounts.sorted { $0.key < $1.key }.map { "\($0.key.suffix(4))×\($0.value)" }.joined(separator: ",")
        return "open=\(openCounts.count)(\(opened)) loaded=\(loaded.count) stores=\(chats.count) items=\(chats.values.reduce(0) { $0 + $1.items.count }) sleeping=\(sleepTasks.count)"
    }

    // MARK: 操作

    /// 发消息（可带图）。会话已经结束的，Mac 会先在 VS Code 里恢复这段对话再发。返回这条的 id（没发返回 nil）
    @discardableResult
    func send(_ key: String, text: String, images: [(name: String, data: Data, preview: Data)], files: [(name: String, data: Data)] = []) -> String? {
        // 关闭的会话页选了启动设置（ResumeChips）：恢复的那一条带上；设了目标先发 /goal，写的话随后发（电脑按会话排队，接上后按顺序送）
        if session(key) == nil, chat(key).resumeTune.isSet {
            var tune = chat(key).resumeTune
            tune.codex = sessionSlot(key).knownAgent == "codex"
            chat(key).resumeTune = ResumeTune()
            if let goal = tune.goal {
                tune.goal = nil
                // 一行发出去：终端里的会话按行投递，换行会提前提交
                let line = goal.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
                let rest = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rest.isEmpty || !images.isEmpty || !files.isEmpty else { return send(key, text: "/goal " + line, images: [], tune: tune) }
                // 写的话等 /goal 那条电脑回过再发：两条同时发出去谁先到不一定，正文先到就不带设置恢复了（12-05 实测）
                guard let first = send(key, text: "/goal " + line, images: [], tune: tune, deliver: false) else { return nil }
                let second = send(key, text: text, images: images, files: files, tune: nil, deliver: false)
                Task {
                    await deliver(key, first)
                    if let second { await deliver(key, second) }
                }
                return second
            }
            return send(key, text: text, images: images, files: files, tune: tune)
        }
        return send(key, text: text, images: images, files: files, tune: nil)
    }

    @discardableResult
    private func send(_ key: String, text: String, images: [(name: String, data: Data, preview: Data)], files: [(name: String, data: Data)] = [],
                      tune: ResumeTune?, deliver now: Bool = true) -> String? {
        let id = String(Int(Date().timeIntervalSince1970 * 1000), radix: 36) + String(Int.random(in: 0..<1_000_000), radix: 36)
        engaged(key)
        var pending = PendingSend(id: id, text: text, previews: images.map(\.preview),
                                  payload: images.map { ["name": $0.name, "data": $0.data.base64EncodedString()] },
                                  files: files.map { PendingFile(name: $0.name, size: $0.data.count) },
                                  filePayload: files.map { ["name": $0.name, "data": $0.data.base64EncodedString()] })
        pending.tune = tune
        var queued = pending
        // 斜杠命令以外的话 Claude 正忙时会排队（后台运行的会话直接键入终端，回的不是排队，回来后照常进对话）
        queued.busyAtSend = session(key).map { $0.isBusy || $0.isWaiting } ?? false
        chat(key).pending.append(queued)
        if now { Task { await deliver(key, id) } }
        return id
    }

    /// 按住说话：录音交给 Mac 转写，转写完直接发给 Claude（附着的图一起发）
    func sendVoice(_ key: String, audio: Data, duration: Double, images: [(name: String, data: Data, preview: Data)], files: [(name: String, data: Data)] = []) {
        let id = String(Int(Date().timeIntervalSince1970 * 1000), radix: 36) + String(Int.random(in: 0..<1_000_000), radix: 36)
        var pending = PendingSend(id: id, text: "", previews: images.map(\.preview),
                                  payload: images.map { ["name": $0.name, "data": $0.data.base64EncodedString()] },
                                  files: files.map { PendingFile(name: $0.name, size: $0.data.count) },
                                  filePayload: files.map { ["name": $0.name, "data": $0.data.base64EncodedString()] })
        pending.voice = duration
        pending.audio = audio
        chat(key).pending.append(pending)
        Task { await deliver(key, id) }
    }

    /// 按住说话后滑到「转文字」：只转写、不发送，文字放进输入框给你改了再发
    func transcribe(_ audio: Data) async -> String? {
        do {
            let reply = try await api.post("/api/voice", body: ["data": audio.base64EncodedString(), "mime": "audio/wav", "mode": "text"])
            return reply["text"] as? String
        } catch {
            show(error)
            return nil
        }
    }

    /// 没发出去的消息不要了：从对话里拿掉
    func discard(_ key: String, _ id: String) {
        chat(key).pending.removeAll { $0.id == id }
        queuedAttempts[id] = nil
    }

    func retry(_ key: String, _ id: String, override: Bool = false) {
        chat(key).update(id) {
            $0.state = .sending
            if override { $0.override = true }
        }
        Task { await deliver(key, id) }
    }

    /// 「对话中未出现这条消息」时重新发送：换个请求编号（电脑那头按编号去重），发的时刻也重记（回显按这个时刻往后认）
    func resend(_ key: String, _ id: String) {
        // 这条其实还排在电脑的队列里（连接抖了一下被误标成「未出现」）：不再发一遍，免得队列里出现两份（12-02），改回排队中
        if let p = chat(key).pending.first(where: { $0.id == id }), let qid = p.qid,
           session(key)?.queue?.contains(where: { $0.id == qid }) == true {
            chat(key).update(id) { $0.state = .later; $0.seen = true }
            trackQueued(key, id)
            flash(L("这条消息仍在排队，当前这一步完成后会读到"))
            return
        }
        chat(key).update(id) {
            $0.attempt += 1
            // 第一次发出的时刻带给电脑：它先核对对话记录，其实已经到了的不再发一遍
            $0.recheck = $0.recheck ?? $0.at
            $0.at = Date().timeIntervalSince1970 * 1000
        }
        retry(key, id)
    }

    private func deliver(_ key: String, _ id: String) async {
        let chat = chat(key)
        guard let p = chat.pending.first(where: { $0.id == id }) else { return }
        let live = session(key) != nil
        do {
            let reply: [String: Any]
            if let audio = p.audio {
                reply = try await api.post("/api/voice", ["key": key], body: [
                    "data": audio.base64EncodedString(), "mime": "audio/wav", "duration": p.voice ?? 0,
                    "mode": "send", "images": p.payload, "files": p.filePayload, "cid": p.cid,
                ])
                if let text = reply["text"] as? String {
                    chat.update(id) { $0.text = text }
                    if let voiceId = reply["voiceId"] as? String {
                        chat.voices[text.trimmingCharacters(in: .whitespacesAndNewlines)] = VoiceClip(id: voiceId, duration: p.voice ?? 0)
                    }
                    chat.settleAgain()
                }
            } else {
                var body: [String: Any] = ["text": p.text, "images": p.payload, "files": p.filePayload, "override": p.override, "cid": p.cid]
                if let recheck = p.recheck { body["recheck"] = recheck }
                if !live, let launch = p.tune?.launch, !launch.isEmpty { body["launch"] = launch }
                reply = try await api.post(live ? "/api/send" : "/api/resume", ["key": key], body: body)
            }
            queuedAttempts[id] = nil
            // 恢复时选的启动设置：电脑后台恢复时已当启动参数带上的（launched）只让下面那排先按选的显示，
            // 没带上的（VS Code 里恢复、老版本电脑端、其实还在跑当普通消息发了）等会话接上后再切；Ultracode 一律接上后再发
            // Codex 的设置由恢复命令一次带上。启动慢时会提前收到回执，不能再发一轮 Claude 切换命令。
            if let tune = p.tune, tune.isSet, !tune.codex {
                let launched = !live && reply["launched"] as? Bool == true
                let sid = key.split(separator: "#", maxSplits: 1).last.map(String.init) ?? ""
                planLaunch(LaunchPlan(sourceId: "", cwd: "", known: [], until: Date().addingTimeInterval(180), expectId: launched ? sid : "",
                                      launched: launched, mode: tune.mode, model: tune.model, effort: tune.effort,
                                      ultracode: tune.ultracode, followUp: nil, images: [], key: key))
            }
            // 重新发送时电脑核对出这条早已在对话里（没有再投递）：占位撤掉，说一声
            if reply["landed"] as? Bool == true {
                chat.pending.removeAll { $0.id == id }
                flash(reply["message"] as? String ?? L("这条消息已经送达，没有重复发送"))
                return
            }
            let submitted = reply["submitted"] as? Bool ?? false
            let later = submitted && reply["later"] as? Bool ?? false
            chat.update(id) {
                $0.state = submitted ? (later ? .later : .sent) : .filled
                if later { $0.qid = reply["qid"] as? String }
            }
            if !submitted { flash(reply["message"] as? String ?? L("已填入 VS Code 输入框，未提交")) }
            // 发给空闲的会话：15 秒后 Claude 还没动、对话里也没出现这条，多半没提交上（10-25 用户遇到过：回车被输入法拿去上屏拼音），
            // 标出来，别让它两分钟后悄悄消失。斜杠命令不回显成消息，不算
            if submitted, live, let before = session(key), !before.isBusy, !before.isWaiting,
               !(chat.pending.first { $0.id == id }?.text ?? "").hasPrefix("/") {
                Task { [weak self, weak chat] in
                    try? await Task.sleep(seconds: 15)
                    guard let self, let chat, let now = self.session(key), !now.isBusy, !now.isWaiting,
                          chat.pending.contains(where: { $0.id == id && $0.state == .sent }) else { return }
                    chat.update(id) { $0.state = .unconfirmed }
                }
            }
            if later { trackQueued(key, id) } else { expirePending(key, id) }
        } catch is OfflineError {
            chat.update(id) { $0.state = .queued }   // 网络不通：排队，连上后自动发
            retryQueuedLater(key, id)
        } catch let error as APIError {
            chat.update(id) { $0.state = .failed(error.message) }
            if error.data["capExceeded"] as? Bool == true { capPrompt = (key, id, error.message) }
        } catch {
            chat.update(id) { $0.state = .failed(error.localizedDescription) }
        }
    }

    /// 等对话记录回显来撤掉占位；万一没回显，两分钟后也撤掉（没提交上的留着，等用户自己移除）。
    /// Claude 还在忙就一直留着：忙时发的消息要等正在跑的工具做完才进对话（11-11 用户遇到一条命令跑了 20 分钟，消息先「消失」了）。
    /// 会话连着两次（约 20 秒）都空闲了还没回显：排队的标成「未出现」，其余照旧撤掉
    private func expirePending(_ key: String, _ id: String) {
        Task { [weak self] in
            try? await Task.sleep(seconds: 120)
            var idle = 0
            var missing = 0
            while true {
                guard let self, let chat = self.chats[key], let p = chat.pending.first(where: { $0.id == id }),
                      !p.isFailed, p.state != .unconfirmed, p.state != .queued else { return }
                // 会话暂时不在列表里（电脑和那台设备的连接断了、正在重连）不算空闲：以前这时也计数，连接抖两下占位就被撤掉、
                // 排队的被标成「未出现」（同 trackQueued，12-02）。十分钟都没回来（会话结束了）才照空闲处理
                let session = self.session(key)
                missing = session == nil ? missing + 1 : 0
                if session == nil, missing < 60 { idle = 0; try? await Task.sleep(seconds: 10); continue }
                let busy = session.map { $0.isBusy || $0.isWaiting } ?? false
                idle = busy ? 0 : idle + 1
                if idle >= 2 {
                    if p.state == .later { chat.update(id) { $0.state = .unconfirmed } } else { chat.pending.removeAll { $0.id == id } }
                    return
                }
                try? await Task.sleep(seconds: 10)
            }
        }
    }

    /// 排队的消息（Claude 忙时发的）：电脑给了队列就对着它，出现过又不在了 = 已交给 Claude（对话里会出现）或在别处删了，撤掉；
    /// 15 秒还没出现在队列里也撤掉（多半已经交了）。老版本（没有队列）等会话空闲约 20 秒还没回显，标成「未出现」
    private func trackQueued(_ key: String, _ id: String) {
        Task { [weak self] in
            var waited = 0.0
            var idle = 0
            var missing = 0
            while true {
                try? await Task.sleep(seconds: 2)
                waited += 2
                guard let self, let chat = self.chats[key], let p = chat.pending.first(where: { $0.id == id }), p.state == .later else { return }
                // 会话暂时不在列表里（电脑和那台设备的连接断了、正在重连）：什么都判断不了，等它回来。
                // 以前这时也算「空闲没回显」，而且计数从不清零，连接抖几下就把还在排队的消息标成「未出现」，用户点重新发送后队列里成了两份（12-02）
                guard let session = self.session(key) else {
                    idle = 0
                    missing += 1
                    // 十分钟都没回来（会话结束了）：标出来让用户决定，不一直挂着
                    if missing >= 300 { chat.update(id) { $0.state = .unconfirmed }; return }
                    continue
                }
                missing = 0
                if let queue = session.queue {
                    idle = 0
                    if queue.contains(where: { $0.id == p.qid }) {
                        if !p.seen { chat.update(id) { $0.seen = true } }
                    } else if p.seen || waited > 15 {
                        chat.pending.removeAll { $0.id == id }
                        return
                    }
                    continue
                }
                let busy = session.isBusy || session.isWaiting
                idle = busy ? 0 : idle + 1
                if idle >= 10 {
                    chat.update(id) { $0.state = .unconfirmed }
                    return
                }
            }
        }
    }

    /// 调整排队的消息：move（dir -1 上移 / 1 下移）、edit（text）、delete、now（强插：中断 Claude 当前这一步，排队的消息马上发送）
    @discardableResult
    func queueAction(_ key: String, _ qid: String, _ action: String, text: String? = nil, dir: Int? = nil) async -> Bool {
        let chat = chat(key)
        // 开始 / 取消编辑：让电脑这条先别交（hold）/ 放开（release）。不改本地显示、出错不提示（老版本插件不认，照旧能编辑）
        if action == "hold" || action == "release" {
            _ = try? await api.post("/api/queue", ["key": key], body: ["action": "hold", "id": qid, "on": action == "hold"])
            return true
        }
        // 先按调过的显示（电脑的新队列一两秒后才传回来）
        if action != "now" {
            var items = chat.queueRows(session(key)).filter(\.editable).map { QueuedItem(id: $0.id, text: $0.text) }
            if let at = items.firstIndex(where: { $0.id == qid }) {
                switch action {
                case "move":
                    let to = at + ((dir ?? 1) < 0 ? -1 : 1)
                    if items.indices.contains(to) { items.swapAt(at, to) }
                case "edit": if let text { items[at].text = text }
                default: items.remove(at: at)
                }
                chat.queueDraft = (items, Date())
            }
        }
        var body: [String: Any] = ["action": action, "id": qid]
        if let text { body["text"] = text }
        if let dir { body["dir"] = dir }
        do {
            let reply = try await api.post("/api/queue", ["key": key], body: body)
            // Kiteline 队列以电脑上的行和真实回显为准。优先发送可能只是移到队首，不把本地占位画成已发送。
            if qid.hasPrefix("kq-") {
                if action == "now" {
                    chat.queueDraft = nil
                    if let message = reply["message"] as? String { flash(message) }
                }
                if action == "delete" || action == "edit" { chat.pending.removeAll { $0.qid == qid } }
                return true
            }
            if action == "now" {
                chat.queueDraft = nil   // 刚调过的临时队列作废，等电脑传回新队列
                // 强插：本机记下的这一条改成普通的「已发送」，等对话里回显（别的照旧排队；老版本插件会全部交出去，由 trackQueued 撤掉）
                for p in chat.pending where p.state == .later && (p.qid ?? p.id) == qid {
                    chat.update(p.id) { $0.state = .sent }
                    expirePending(key, p.id)
                }
                flash(reply["message"] as? String ?? L("已中断当前这一步，排队的消息马上发送"))
            }
            return true
        } catch let error as APIError where error.data["gone"] as? Bool == true {
            // 电脑那边这条已经不在队列里了（多半已交给 Claude，对话里会出现）：撤掉这一行，本机记下的那条改成已发送。
            // 以前这台设备手里的队列没跟上时，这一行一直挂着，删除、强插都只回「已发给 Claude」（12-01）
            chat.queueDraft = nil
            let now = Date()
            chat.queueGone = chat.queueGone.filter { now.timeIntervalSince($0.value) < 120 }
            chat.queueGone[qid] = now
            if qid.hasPrefix("kq-") { chat.pending.removeAll { $0.qid == qid } }
            for p in chat.pending where p.state == .later && (p.qid ?? p.id) == qid {
                chat.update(p.id) { $0.state = .sent }
                expirePending(key, p.id)
            }
            flash(error.message)
            return true
        } catch {
            chat.queueDraft = nil
            show(error)
            return false
        }
    }

    /// 离线排队的这条过一会儿自己再发一次：3、6、12、24 秒……最长 30 秒一次。
    /// 只靠重连时的 flushQueued 不够：局域网里一次请求超时（Wi-Fi 省电、电脑忙）时实时连接常常还连着，不会「重连」，
    /// 消息就一直挂在「离线，连接后自动发送」，用户只能删了重发（11-20）。带同一个 cid，电脑那头会去重
    private var queuedAttempts: [String: Int] = [:]

    private func retryQueuedLater(_ key: String, _ id: String) {
        let attempt = (queuedAttempts[id] ?? 0) + 1
        queuedAttempts[id] = attempt
        let delay = min(3 * pow(2, Double(attempt - 1)), 30)
        Task { [weak self] in
            try? await Task.sleep(seconds: delay)
            guard let self else { return }
            // 已经被重连时的 flushQueued 拿去发了、发出去了、被删了：不管
            guard let p = self.chats[key]?.pending.first(where: { $0.id == id }), p.state == .queued else {
                if self.chats[key]?.pending.contains(where: { $0.id == id }) != true { self.queuedAttempts[id] = nil }
                return
            }
            self.retry(key, id)
        }
    }

    /// 连上了：把离线时排队的消息依次发出去
    private func flushQueued() {
        for (key, chat) in chats {
            for p in chat.pending where p.state == .queued { retry(key, p.id) }
        }
    }

    /// 确认框上的按键：1 允许 / 2 总是允许 / esc 拒绝或中断 / enter 确认
    func press(_ key: String, _ button: String, label: String) async -> Bool {
        do {
            try await api.post("/api/key", ["key": key], body: ["key": button])
            flash(label)
            return true
        } catch {
            show(error)
            return false
        }
    }

    /// 关闭会话：电脑上关掉它在 VS Code 里的标签页（终端里发 /exit），会话进「历史会话」
    /// 重启会话（单个或批量）：关掉再接着这段对话打开，Agent 重新读设置、技能、MCP；正在工作的等这一轮做完再重启（电脑端做）
    func restartSessions(_ keys: [String]) async {
        guard !keys.isEmpty else { return }
        do {
            let reply = try await api.post("/api/restart", [:], body: ["keys": keys])
            let now = (reply["restarted"] as? [Any])?.count ?? 0
            let later = (reply["queued"] as? [Any])?.count ?? 0
            let failed = (reply["failed"] as? [[String: Any]]) ?? []
            var parts: [String] = []
            if now > 0 { parts.append(L("正在重启 %d 个会话", now)) }
            if later > 0 { parts.append(L("%d 个正在工作，这一轮做完后自动重启", later)) }
            if let first = failed.first { parts.append(L("%d 个未能重启：%@", failed.count, first["error"] as? String ?? "")) }
            flash(parts.joined(separator: L("；")))
        } catch {
            show(error)
        }
    }

    func closeSession(_ key: String) async -> Bool {
        do {
            let reply = try await api.post("/api/close", ["key": key], body: [:])
            flash(reply["message"] as? String ?? L("已关闭会话"))
            return true
        } catch {
            show(error)
            return false
        }
    }

    func answer(_ key: String, tool: ChatItem, answers: [[String: Any]]) async -> Bool {
        do {
            let reply = try await api.post("/api/answer", ["key": key], body: ["answers": answers, "toolId": tool.toolId ?? ""])
            flash(reply["submitted"] as? Bool == true ? L("已回答") : (reply["message"] as? String ?? L("已填入")))
            return true
        } catch {
            show(error)
            return false
        }
    }

    /// 「尝试重连」：VS Code 对话框上有重连按钮就替你按，「工作区不存在」这类关掉框、重新加载窗口，电脑到某台机器断了就立即重连。
    /// 只是修连接，免费版也能用
    /// 返回重连有没有成功（失败了提示条接着问要不要关掉这个 VS Code 窗口）
    /// 这台设备上点过「尝试重连」的窗口（提示的窗口名，没有就用 id → 时间）、已经自动问过要不要关的提示：
    /// 框又出来时（id 可能变了，按窗口认）只自动问一次
    var retriedAlerts: [String: Date] = [:]
    var closeAsked: Set<String> = []
    func retryKey(_ alert: AlertInfo) -> String { alert.title.isEmpty ? alert.id : "t:" + alert.title }

    @discardableResult
    func reconnect(alert id: String) async -> Bool {
        guard !reconnecting.contains(id) else { return true }
        if let alert = alerts.first(where: { $0.id == id }) { retriedAlerts[retryKey(alert)] = Date() }
        reconnecting.insert(id)
        defer { reconnecting.remove(id) }
        do {
            let (target, remoteId) = linkedAlertTarget(id) ?? (api, id)
            let reply = try await target.post("/api/alerts/reconnect", body: ["id": remoteId])
            flash(reply["message"] as? String ?? L("正在重新连接…"))
            return true
        } catch {
            show(error)
            return false
        }
    }

    /// 重连没成功、用户确认后：关掉电脑上这个 VS Code 窗口（不再一直弹这个框）
    func closeAlertWindow(_ id: String) async {
        guard !reconnecting.contains(id) else { return }
        reconnecting.insert(id)
        defer { reconnecting.remove(id) }
        do {
            let (target, remoteId) = linkedAlertTarget(id) ?? (api, id)
            let reply = try await target.post("/api/alerts/close-window", body: ["id": remoteId])
            flash(reply["message"] as? String ?? L("已关闭这个 VS Code 窗口"))
        } catch {
            show(error)
        }
    }

    /// 改电脑上的后台运行设置：某台开 / 关、提示不再提示（先在本机改，电脑没接住再改回来）
    func setHosted(sourceId: String? = nil, on: Bool? = nil, tipOff: Bool? = nil, closeEditor: Bool? = nil) async {
        let before = (hosted, sources)
        if let tipOff { hosted.tipOff = tipOff }
        if let closeEditor { hosted.closeEditor = closeEditor }
        if let sourceId, let on, let index = sources.firstIndex(where: { $0.id == sourceId }) { sources[index].hosted = on ? "on" : "off" }
        var body: [String: Any] = [:]
        if let sourceId { body["sourceId"] = sourceId }
        if let on { body["on"] = on }
        if let tipOff { body["tipOff"] = tipOff }
        if let closeEditor { body["closeEditor"] = closeEditor }
        do {
            try await api.post("/api/hosted/settings", body: body)
        } catch {
            (hosted, sources) = before
            show(error)
        }
    }

    /// 问电脑哪些 VS Code 窗口里已经没有会话在运行（只列出来，不关；老版本的电脑没有这个接口）。回问到了没有：
    /// 没问到（电脑离线、请求没通）时留着上次的，页面上别说「没有可以关闭的窗口」
    @discardableResult
    func loadEditorWindows() async -> Bool {
        guard hostFeatures.contains("editorWindows"), let reply = try? await api.get("/api/editor/windows") else { return false }
        let idle = reply["idle"] as? [String] ?? []
        if idle != editorIdle { editorIdle = idle }
        if let auto = reply["auto"] as? Bool, auto != hosted.closeEditor { hosted.closeEditor = auto }
        return true
    }

    /// 让电脑把这些窗口关掉；回关掉了几个、几个没关掉（VS Code 在等确认）
    func closeEditorWindows() async throws -> (closed: Int, left: Int) {
        let reply = try await api.post("/api/editor/windows/close")
        await loadEditorWindows()
        return ((reply["closed"] as? [String] ?? []).count, (reply["left"] as? [String] ?? []).count)
    }

    /// 置顶 / 取消置顶：同标记，先在本机改（行马上挪过去），电脑没接住再改回来
    func setPinned(_ key: String, _ on: Bool) {
        let before = pinned
        pinned = on ? [key] + pinned.filter { $0 != key } : pinned.filter { $0 != key }
        pendingFlags["pin|\(key)"] = PendingFlag(on: on, until: Date().addingTimeInterval(10))
        Task {
            do {
                try await api.post("/api/pin", body: ["key": key, "pinned": on])
            } catch {
                pendingFlags["pin|\(key)"] = nil
                pinned = before
                show(error)
            }
        }
    }

    /// 刚在手机上改、电脑还没确认的置顶 / 标记（"pin|会话" / "mark|会话" → 改成了什么、最多等到几点）。
    /// 电脑每秒都推状态：它还没处理完这次请求时推来的那份是旧列表，照收的话这一行先挪上去、被挪回原位、过一会儿又挪上去，
    /// 列表的挪动动画叠在一起，两行画在同一个位置、上面空出一块（用户 11-13 截图）。所以确认前把这一项按手机上的改法套回去
    private struct PendingFlag { let on: Bool; let until: Date }
    @Tracked private var pendingFlags: [String: PendingFlag] = [:]

    /// 电脑推来的置顶 / 标记列表，套上还没确认的改动；电脑那份已经是这样了（确认了）或等了 10 秒的，就不再管
    private func reconcileFlags(_ incoming: [String], list: String) -> [String] {
        var result = incoming
        let now = Date()
        for (id, flag) in pendingFlags where id.hasPrefix(list + "|") {
            let key = String(id.dropFirst(list.count + 1))
            if flag.until < now || incoming.contains(key) == flag.on {
                pendingFlags[id] = nil
                continue
            }
            result = flag.on ? [key] + result.filter { $0 != key } : result.filter { $0 != key }
        }
        return result
    }

    func isMarked(_ key: String) -> Bool { marked.contains(key) }

    /// 标记 / 取消标记：先在本机改（星星立刻亮 / 灭），电脑没接住再改回来
    func setMarked(_ key: String, _ on: Bool) {
        let before = marked
        marked = on ? [key] + marked.filter { $0 != key } : marked.filter { $0 != key }
        pendingFlags["mark|\(key)"] = PendingFlag(on: on, until: Date().addingTimeInterval(10))
        Haptics.tap()
        Task {
            do {
                try await api.post("/api/mark", body: ["key": key, "marked": on])
            } catch {
                pendingFlags["mark|\(key)"] = nil
                marked = before
                show(error)
            }
        }
    }

    func setMuted(_ key: String, _ on: Bool) {
        Task {
            do {
                try await api.post("/api/mute", body: ["key": key, "muted": on])
                if on { muted.insert(key) } else { muted.remove(key) }
            } catch { show(error) }
        }
    }

    /// 项目卡片 / 项目详情的「启用 Git」（12-05 反馈：没有 Git 改坏了没法回滚）：电脑上建本地仓库、提交初始快照，再刷新项目列表
    func enableGit(sourceId: String, cwd: String) async -> Bool {
        hold(L("正在启用 Git…"))
        do {
            _ = try await api.post("/api/git-enable", body: ["sourceId": sourceId, "cwd": cwd, "on": true])
            flash(L("已启用 Git，并提交了初始快照"))
            NotificationCenter.default.post(name: .klProjectsGit, object: nil)
            await home.refresh(api, force: true)
            return true
        } catch {
            hold(nil)
            show(error)
            return false
        }
    }

    // MARK: 提示

    /// 一直挂着、不自动收起的小提示（取文件的进度）；nil 收起
    func hold(_ text: String?) {
        toastTask?.cancel()
        toast = text
    }

    func flash(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(seconds: 2.5)
            if !Task.isCancelled { toast = nil }
        }
    }

    func show(_ error: Error) {
        if (error as? APIError)?.unauthorized == true {
            MacStore.shared.dropCurrent()
            return
        }
        flash(error.localizedDescription)
    }
}

extension PendingSend {
    var isFailed: Bool { if case .failed = state { return true } else { return false } }
}

// MARK: - 电脑互联：同组的其他 Kiteline 电脑

/// GET /api/computers 的回答（旧版电脑端没有这个接口）
private struct ComputersReply: Decodable {
    struct Computer: Decodable {
        var id: String
        var name: String
        var addresses: [String]?
    }
    var selfId: String?
    var computers: [Computer]
    private enum CodingKeys: String, CodingKey { case selfId = "self", computers }
}

extension AppModel {
    /// 连上后问这台电脑「还和哪些电脑互联」：没有令牌的请这台电脑替手机在那台上登记，记进 MacStore（这台连不上时换过去）
    func syncComputers() async {
        guard let reply = try? await api.get(ComputersReply.self, "/api/computers") else { return }
        let known = MacStore.shared.current?.others ?? []
        var list: [PairedMac] = []
        for computer in reply.computers {
            if var mac = known.first(where: { $0.computerId == computer.id }) {
                mac.name = computer.name
                for raw in computer.addresses ?? [] {
                    if let url = URL(string: raw), !mac.addresses.contains(url) { mac.addresses.append(url) }
                }
                list.append(mac)
                continue
            }
            guard let answer = try? await api.post("/api/computers/enroll", body: ["id": computer.id]),
                  let token = answer["token"] as? String, !token.isEmpty else { continue }
            let addresses = (answer["addresses"] as? [String] ?? computer.addresses ?? []).compactMap(URL.init(string:))
            guard !addresses.isEmpty else { continue }
            let ca = (answer["ca"] as? String).flatMap { Data(base64Encoded: $0) }
            // 自动登记的不算新配对：换过去时不再弹「还差几步」（MainView.firstReadiness 按令牌记）
            UserDefaults.standard.set(true, forKey: "readinessShown:\(token.prefix(12))")
            list.append(PairedMac(name: answer["name"] as? String ?? computer.name, addresses: addresses, token: token,
                                  caCertificate: ca, remote: nil, computerId: computer.id))
        }
        await MainActor.run { MacStore.shared.setOthers(selfId: reply.selfId, list) }
    }

    /// 现在这台连不上：挨个试同组的其他电脑，有连得上的就换过去（MainView 按令牌重建，列表、对话都从那台取）
    func switchToReachableComputer() async -> Bool {
        let others = await MainActor.run { MacStore.shared.current?.others ?? [] }
        for mac in others {
            guard let id = mac.computerId else { continue }
            let probe = MacAPI(mac: mac)
            if await probe.probe() {
                NetLog.note("computer_switch", ["to": mac.name])
                await MainActor.run {
                    MacStore.shared.switchTo(id)
                    flash(L("已切换到电脑「%@」", mac.name))
                }
                return true
            }
        }
        return false
    }
}

/// 自己恢复出来的分屏（启动时读回上次的、切项目 / 标签组换回那一套）：各块正显示的会话记在这里，
/// 它们的对话页第一次出现时不算你点开的（AppModel.passiveKeys），不让电脑当成「打开过」而一直不自动关闭（11-29）。
/// 启动时要等连上电脑、拿到会话列表对话页才出来（实测要好几秒），所以留 60 秒；出现一次就用掉
/// 只在主线程上读写（分屏和对话页都在主线程）
enum RestoredPanes {
    nonisolated(unsafe) private static var keys: Set<String> = []
    nonisolated(unsafe) private static var generation = 0

    static func note(_ shown: [String]) {
        keys = Set(shown.filter { !$0.isEmpty })
        generation += 1
        let mine = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { if generation == mine { keys = [] } }
    }

    /// 这个对话页是不是刚恢复出来的（问一次就用掉）
    static func take(_ key: String) -> Bool { keys.remove(key) != nil }

    /// 点了分屏里的某个标签（AppModel.start 时接上 engaged）
    nonisolated(unsafe) static var picked: ((String) -> Void)?
}
