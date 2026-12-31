#if KITELINE_MAC
import AppKit
import SwiftUI

/// 实验性功能 · 工单开没开（Mac 侧栏看它；可观察，开关一变侧栏跟着重画）
@MainActor
final class DeskLabFlag: KLObservable {
    let _klRegistrar = KLRegistrar.make()
    static let shared = DeskLabFlag()
    @Tracked var on = false
}

/// Mac App 主窗口里的原生对话页：和手机 App 同一套代码（这个文件只在给 Mac 编的时候编进来）。
/// Mac App 只用这里公开的几样：连上本机服务、某个会话的对话页、标题栏按钮要做的事
@MainActor
public enum KitelineKit {
    static var model: AppModel?

    /// 在左栏点了这个会话（它已经开成标签）：恢复出来、还没算打开过的标签从这时起算（见 AppModel.engaged）
    @MainActor public static func engaged(_ key: String) { model?.engaged(key) }

    /// 对话里点了别的会话：交给 Mac App 在左边栏选中它
    public static var openSession: (String) -> Void = { _ in }

    /// ⇧⌘U：跳到最该看的会话——先待确认，再出错，再有新消息，按左边栏的先后找（同 cmux「跳到最新未读」）；已经显示在屏幕上的不算
    @discardableResult
    public static func jumpToAttention() -> Bool {
        guard let model else { return false }
        let candidates = model.sessions.filter { !model.isOpen($0.key) }
        let picks: [(SessionInfo) -> Bool] = [{ $0.error == nil && $0.isWaiting }, { $0.error != nil }, { model.isUnread($0) }]
        for pick in picks {
            if let session = candidates.first(where: pick) {
                openSession(session.key)
                return true
            }
        }
        model.flash(L("没有待确认或有新消息的会话"))
        return false
    }

    /// 自测用：对话休眠的等待时间（秒）
    public static func setChatSleep(seconds: Double) { AppModel.sleepAfter = seconds }
    /// 对话里点了今日动态 / 用量 / 历史 / 项目：交给 Mac App 切到左边栏对应那一项（today / usage / history / projects）
    public static var openPage: (String) -> Void = { _ in }
    /// 工单窗口顶栏的「?」：交给 Mac App 打开工单使用说明（DeskGuide）
    public static var openDeskGuide: () -> Void = {}
    /// 常用语后面的铅笔：交给 Mac App 打开设置里的常用语
    public static var openQuickReplies: () -> Void = {}
    /// 写进 Mac App 的日志（排查界面问题时留个记录）
    public static var log: (String) -> Void = { _ in }
    /// 自测：对话里第 n 个音视频播放器做一件事（见 MediaPlayback.debug），回状态
    @MainActor public static func mediaCommand(_ command: String) -> String { MediaPlayback.debug(command) }
    /// 自检：「查找聊天记录」面板切到某个页签（all / image / file / video / audio / link / html / reply）
    /// 自检：对话里路径是 ref 的文件卡片「打开所在文件夹」
    @MainActor public static func fileFolder(_ ref: String) { NotificationCenter.default.post(name: FileCard.folderRequest, object: ref) }
    /// 自检：对话里路径是 ref 的文件卡片拖出去时交出的文件（同拖到桌面 / 别的 App 时一样取），结果写日志「[拖出]」
    @MainActor public static func fileDrag(_ ref: String) { FileCard.dragLog = { log($0) }; NotificationCenter.default.post(name: FileCard.dragRequest, object: ref) }

    @MainActor public static func findTab(_ tab: String) { NotificationCenter.default.post(name: ChatSearchSheet.tabRequest, object: tab) }
    /// 鼠标停在按钮上的说明：交给 Mac App 的 HoverTipPanel 画（文字 = 显示，nil = 收起）。
    /// 分屏标签栏铺在窗口标题栏那一带，系统的 .help() 提示在那里不弹（11-13），用自绘的小浮窗
    public static var hoverTip: (String?) -> Void = { _ in }

    /// 连本机的 Kiteline 服务（Mac App 自己起的那个）；地址或令牌变了就换一个重新连
    public static func connect(baseURL: URL, token: String) {
        if let model, model.api.token == token, model.api.base == baseURL { return }
        let next = AppModel(mac: PairedMac(name: L("本机"), addresses: [baseURL], token: token, caCertificate: nil, remote: nil), embedded: true)
        model = next
        next.start()
        // 菜单「带着内容新开会话」要列各台电脑上的 agent：先取一次，不然头一回打开菜单时没有这一项（打开菜单时会再更新）。
        // 等几秒：刚连上时远端来源还没接好
        Task {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            await next.groups.loadAgents(next.api)
        }
    }

    /// 标题栏上的按钮
    public enum Action: String, Sendable {
        case files, changes, tests, agents, search, stop, mode, model, goal, compact, info, agentInfo, newTask, bottom, terminal, group
    }

    /// 自测用：往某个会话的输入框里填字（测试实例按脚本截图时用）
    public static func setDraft(key: String, _ text: String) {
        model?.setDraft(key, text)
    }

    /// 自测用：和在输入框里打完字点发送一样（测试实例是 dry-run，不真的投递）；群（@group:<id>）连同附着的图发到群里
    public static func send(key: String, _ text: String) {
        guard let model else { return }
        if let id = GroupKey.id(key) {
            let chat = model.chat(key)
            model.send(ComposeGroup(id: id, recipients: .constant([])), text: text, images: chat.attachments.map { ($0.name, $0.data, $0.preview) })
            chat.attachments = []
            return
        }
        model.send(key, text: text, images: [])
    }

    /// 系统共享菜单发来的内容发给一个已有会话：和在对话里发一样先挂在对话底下（发送中 / 失败可重发），文件原样传到会话所在的电脑
    public static func send(key: String, text: String, images: [TarsTaskImage], files: [(name: String, data: Data)]) {
        guard let model else { return }
        _ = model.send(key, text: text, images: images.map { ($0.name, $0.data, $0.preview) }, files: files)
    }

    /// 自测用：往输入栏附几张图（同粘贴截图、点「+」选的）
    public static func attach(key: String, _ images: [Data]) {
        guard let model else { return }
        MacComposer.attach(images, to: model.chat(key))
    }

    /// 自测用：这个会话还没回显的消息各是什么状态
    public static func pendingStates(key: String) -> String {
        guard let model else { return "-" }
        let list = model.chat(key).pending.map { "\($0.text.prefix(12))=\($0.state)" }
        return list.isEmpty ? "无" : list.joined(separator: "，")
    }

    /// 自测用：这个对话已加载几条、记录里从哪行到哪行、还能不能往上翻（查对话中间缺一段，12-06）
    public static func chatState(key: String) -> String {
        guard let model else { return "-" }
        let chat = model.chat(key)
        return "items=\(chat.items.count) range=\(chat.oldestOffset ?? -1)-\(chat.newestOffset ?? -1) hasMore=\(chat.hasMore) loaded=\(chat.loaded)"
    }

    /// 自测用：和在「模型和思考等级」里点某一档一样（level 是 auto / low / … / max）；返回现在显示的档位和发出去的 /effort 条数
    public static func setEffort(key: String, _ level: String) -> String {
        guard let model else { return "-" }
        model.setEffort(key, level: level, EffortLevel.name(level))
        return L("显示 %@，已发 /effort %@ 条", "\(model.currentEffort(key) ?? "auto")", "\(model.chat(key).pending.filter { $0.text.hasPrefix("/effort") }.count)")
    }

    /// 标题栏按钮：交给这个会话的对话页去做（打开面板、确认后中断……）
    public static func perform(_ action: Action, key: String) {
        guard let model else { return }
        let mapped: SessionAction = switch action {
        case .files: .files
        case .changes: .changes
        case .tests: .tests
        case .agents: .agents
        case .search: .search
        case .stop: .stop
        case .mode: .mode
        case .model: .model
        case .goal: .goal
        case .compact: .compact
        case .info: .info
        case .agentInfo: .agentInfo
        case .newTask: .newTask
        case .bottom: .bottom
        case .terminal: .terminal
        case .group: .group
        }
        // 对话页没显示着（右键菜单里点了一个没开的会话的「会话信息」「权限模式」……）：先在分屏里开出来，对话页出来后再交给它，
        // 不然这一下没人接、什么也不发生（11-21 自测：会话列表右键「会话信息」点了没反应）
        if !panes.shownKeys.contains(key) {
            panes.show(key)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { model.externalAction = (key, mapped, UUID()) }
            return
        }
        model.externalAction = (key, mapped, UUID())
    }

    /// 自测用：直接打开对话里的某一页（"file:src/app.js"、"diff:src/app.js"、"files:src"），和在对话里点进去一样
    public static func show(_ page: String, key: String) {
        guard let model else { return }
        let parts = page.split(separator: ":", maxSplits: 1).map(String.init)
        let path = parts.count > 1 ? parts[1] : ""
        let route: Route? = switch parts[0] {
        case "file": .file(key: key, path: path)
        case "diff": .diff(key: key, path: path, commit: nil, title: (path as NSString).lastPathComponent)
        case "files": .files(key: key, path: path)
        case "changes": .changes(key)
        case "branches": .code(key: key, start: .branches)
        case "history": .code(key: key, start: .history)
        case "commit": .commit(key: key, hash: path)
        case "codediff": .codeDiff(key: key, path: path, mode: nil, commit: nil, oldPath: nil)
        default: nil
        }
        if let route { model.externalRoute = (key, route, UUID()) }
    }

    /// 自测用：在当前块打开看大图（本机的一张图），之后用 zoom 调缩放
    public static let previewImageNote = Notification.Name("TarsPreviewImage")
    public static func previewImage(_ data: [Data]) {
        NotificationCenter.default.post(name: previewImageNote, object: data)
    }

    /// 自测用：调开着的看大图的缩放（in / out / fit / actual / 倍数），返回现在的倍数
    public static func zoom(_ command: String) -> String {
        guard let control = ZoomControl.current else { return "没有开着的看大图" }
        switch command {
        case "in": control.zoomIn()
        case "out": control.zoomOut()
        case "fit": control.fit()
        case "actual": control.actualSize()
        default: if let value = Double(command) { control.set(CGFloat(value)) }
        }
        return "\(control.percent)\(control.fitting ? "（适合窗口）" : "")"
    }

    /// 自测用：弹一条底部小提示
    public static func flash(_ text: String) { model?.flash(text) }
    /// 自测用：模拟的滑动直接交给滚动视图、不经过事件队列，先记成「人在滚」（见 MacScrollInput）
    public static func noteScrollInput() { MacScrollInput.note() }
    /// 自测用：Mac 主包对话列表各列的状态（见 DeckDocument.debugState）；兼容包没有这个列表，回空
    public static func deckStates() -> [String] {
        #if KL_MODERN
        DeckDocument.allStates()
        #else
        []
        #endif
    }
    /// 自测截图用：正显示着的底部小提示
    public static var toastView: NSView? { MacToast.view }

    /// 先用历史列表里的 Agent，避免慢查询返回前显示错误的启动选项。
    public static func rememberPastAgent(key: String, agent: String) {
        model?.rememberPastAgent(key, agent: agent)
    }

    /// 历史搜索点了某条命中：打开对话后滚到那条
    public static func jump(key: String, itemId: String) {
        model?.jumpRequests[key] = itemId
    }

    /// 自测用：收藏这个会话里最后一条文字回复、最后一条带图的消息（同在对话里点「收藏」），返回收藏了哪几条
    public static func favoriteLatest(key: String) -> String {
        guard let model else { return "-" }
        let items = model.chat(key).items.values.sorted(by: ChatItem.ordered)
        var picked: [String] = []
        if let text = items.last(where: { $0.t == "text" && !($0.text ?? "").isEmpty }) {
            model.addFavorite(key: key, item: text, mine: false)
            picked.append(text.id)
        }
        if let image = items.last(where: { !($0.images ?? []).isEmpty }) {
            model.addFavorite(key: key, item: image, mine: image.t == "user")
            picked.append(image.id)
        }
        return picked.joined(separator: ", ")
    }

    /// 消息翻译的设置存在哪份偏好里（App 的 AppConfig.defaults：测试实例是隔离的那份）
    public nonisolated static func useTranslatorDefaults(_ defaults: UserDefaults) {
        // 只在主线程调用（启动、换外观时的 AppAppearance.apply）
        nonisolated(unsafe) let store = defaults
        MainActor.assumeIsolated { Translator.shared.use(store) }
    }

    /// 自测用：点这个会话最后一条文字回复下面的「翻译」（configured = 跳过第一次的设置弹窗；engine 换翻译服务），返回点的是哪条
    public static func translateLatest(key: String, configured: Bool = true, engine: String? = nil) -> String {
        guard let model else { return "-" }
        let items = model.chat(key).items.values.sorted(by: ChatItem.ordered)
        guard let item = items.last(where: { BotText.translatable($0) != nil }), let text = item.text else { return "-" }
        let translator = Translator.shared
        if let engine, let value = Translator.Engine(rawValue: engine) { translator.engine = value }
        translator.configured = configured
        translator.tap(item.id, text: text)
        return item.id
    }

    /// 自测用：打开 / 关闭「自动翻译」（engine 换翻译服务）
    public static func setAutoTranslate(_ on: Bool, engine: String? = nil) {
        if let engine, let value = Translator.Engine(rawValue: engine) { Translator.shared.engine = value }
        Translator.shared.configured = true
        Translator.shared.auto = on
    }

    /// 自测用：翻译状态（每条：working / done / failed:原因 / original）
    public static var translateStates: String { Translator.shared.debugStates }

    /// 自测用：点收藏页第 index 条的「原消息」
    public static func openFavorite(_ index: Int) -> String {
        guard let model else { return "-" }
        let items = model.favorites.items.sorted { $0.at > $1.at }
        guard items.indices.contains(index) else { return "没有第 \(index) 条" }
        let item = items[index]
        model.openSource(key: item.key, itemId: item.itemId, open: OpenRoute { route in if case .chat(let key) = route { openSession(key) } })
        return "\(item.title) / \(item.itemId)"
    }

    /// 左边栏「收藏」那一格：收藏了几条
    public static var favoriteCount: Int { model?.favorites.items.count ?? 0 }

    /// 自测用：打开第几条收藏（新的在前，从 0 数）的编辑面板——要收藏页正显示着
    /// 截图步骤 tp:context / tp:rewind:<第几轮>：打开当前对话页的上下文构成、撤回面板（见 TransparencyRequest）
    public static func openTransparency(_ ask: String) { TransparencyRequest.shared.ask = ask }

    public static func editFavorite(_ index: Int) -> String {
        guard let model else { return "-" }
        let items = model.favorites.items.sorted { $0.at > $1.at }
        guard items.indices.contains(index) else { return L("没有第 %@ 条收藏", "\(index)") }
        FavoriteEditRequest.shared.item = items[index]
        return items[index].text.map { String($0.prefix(20)) } ?? ""
    }

    /// 左边栏「待办」那一行：几件没做完、几件 Claude 刚说要你做还没加的
    /// 工单：要你处理的件数（待发版 + 要你介入 + 需要插话 + 回复被拦下），图标栏、入口格子上的角标
    public static var deskBadge: Int { model?.desk.badge ?? 0 }
    /// 设置 →「实验性功能」里打开了工单：侧栏 / 图标栏才显示工单入口。Mac 直接报（Desk.enabled），不绕手机接口
    public static var deskOn: Bool {
        get { DeskLabFlag.shared.on }
        set { if DeskLabFlag.shared.on != newValue { DeskLabFlag.shared.on = newValue } }
    }

    public static var todoCounts: (open: Int, suggested: Int) {
        guard let model else { return (0, 0) }
        return (model.todos.openCount, model.todos.suggestions.reduce(0) { $0 + $1.asks.count })
    }
}

/// 左边栏「今日用量」大卡片、用量页顶上的额度条（同手机首页）：传 Limits.collect 汇总出的 JSON
public struct TarsLimitsBoard: KLView {
    private let devices: [LimitDevice]
    private let compact: Bool
    private let wide: Bool

    /// compact：侧栏那样的窄处，字小一号；wide：用量页那样的宽页面，一台电脑一栏并排放
    public init(json: Data?, compact: Bool = true, wide: Bool = false) {
        devices = json.flatMap { try? JSONDecoder().decode(LimitsPayload.self, from: $0) }?.devices ?? []
        self.compact = compact
        self.wide = wide
    }

    /// 哪台电脑都还没有额度读数（没用订阅登录、电脑端插件还没装上）
    public var isEmpty: Bool { devices.isEmpty }

    /// 手动刷新后的提示（有电脑一阵子没回复、读数没变时说明一句）
    public var refreshedNote: String { LimitsPayload.refreshedNote(devices) }

    public var klBody: some View {
        LimitsBoard(devices: devices, compact: compact, wide: wide).tint(Theme.claude)
    }
}

/// 状态栏里一行紧凑的额度（Mac 新版界面窗口底部）：每台电脑每家 agent 一段「虚拟机 本周 67% · 本周 · Fable 41%」，
/// 用到八成的那一项红色；还没有读数的不占地方
public struct TarsLimitsStrip: KLView {
    private let devices: [LimitDevice]

    public init(json: Data?) {
        devices = json.flatMap { try? JSONDecoder().decode(LimitsPayload.self, from: $0) }?.devices ?? []
    }

    public var klBody: some View {
        let blocks = devices.flatMap { device in device.agents.filter { !$0.pending }.map { (device, $0) } }
        HStack(spacing: 12) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 5) {
                    AgentGlyph(item.1.agent, size: 11)
                    Text(item.0.name).foregroundStyle(.tertiary)
                    ForEach(item.1.slots.compactMap { $0 }) { window in
                        Text(verbatim: "\(window.label) \(Int(window.percent.rounded()))%")
                            .monospacedDigit()
                            .foregroundStyle(window.percent >= 80 ? AnyShapeStyle(window.tint) : AnyShapeStyle(.secondary))
                    }
                    if !item.1.balances.isEmpty {
                        Text(verbatim: L("余额") + " " + item.1.balances.filter { $0.kind != "bonus" || item.1.balances.count == 1 }.map(\.text).joined(separator: " · "))
                            .monospacedDigit()
                    }
                }
            }
        }
        .lineLimit(1)
    }
}

/// 鼠标停在状态栏额度那一段上时浮出来的完整额度面板（Mac 新版界面，12-02 起）：顶上今天的 token 总数和花费，
/// 下面每台电脑每家 agent 一格——5 小时 / 今日 / 本周 / 本月、按模型单算的周额度（Fable、Opus）各一根横条带重置时间，
/// 按量付费的给余额；还没有读数的电脑写明原因。底（玻璃、圆角）由外面套
public struct TarsLimitsPanel: KLView {
    private let devices: [LimitDevice]
    private let tokens: String
    private let detail: String
    private let linkActive: Bool

    /// 面板里内容到边的距离；额度条之间的分隔线按它画到边
    public static let inset: CGFloat = 14
    public static let width: CGFloat = 348

    /// tokens：「577.9M token」，今天还没有用量给空；detail：「¥83.84 · 1.2M 输出 · 356 次」，没有给空；
    /// linkActive：鼠标在面板上（点了就打开用量报表），底下「点击查看用量报表」提亮
    public init(json: Data?, tokens: String, detail: String, linkActive: Bool = false) {
        devices = json.flatMap { try? JSONDecoder().decode(LimitsPayload.self, from: $0) }?.devices ?? []
        self.tokens = tokens
        self.detail = detail
        self.linkActive = linkActive
    }

    public var klBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: SideMetric.gap) {
                    Image(systemName: "chart.bar.fill").font(.app(size: SideMetric.Text.caption)).foregroundStyle(Theme.claude)
                    Text("今日用量").font(.app(size: SideMetric.Text.title, weight: .semibold))
                    Spacer(minLength: 8)
                    if !tokens.isEmpty {
                        Text(tokens).font(.app(size: SideMetric.Text.title, weight: .semibold).monospacedDigit())
                    }
                }
                if !detail.isEmpty {
                    Text(detail).font(.app(size: SideMetric.Text.caption).monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if devices.isEmpty {
                line
                Text("Claude Code 回复后显示 5 小时与本周额度")
                    .font(.app(size: SideMetric.Text.caption)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                // bleed：每一格上面一条通栏细线（第一条正好把标题和额度分开）
                LimitsBoard(devices: devices, compact: true, bleed: Self.inset)
            }
            line
            HStack(spacing: 4) {
                Text("额度随每次回复更新").foregroundStyle(.tertiary)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Text("点击查看用量报表")
                    Image(systemName: "chevron.right").font(.app(size: 8, weight: .semibold))
                }
                .foregroundStyle(linkActive ? AnyShapeStyle(Theme.claude) : AnyShapeStyle(.tertiary))
            }
            .font(.app(size: SideMetric.Text.meta))
            .padding(.top, -2)
        }
        .lineLimit(1)
        .padding(Self.inset)
        .frame(width: Self.width, alignment: .leading)
        .tint(Theme.claude)
    }

    private var line: some View {
        LimitsRule().padding(.horizontal, -Self.inset)
    }
}

/// 左边栏「待办」页：和手机同一个页面；点来源 = 左边栏选中那个会话、滚到那条消息
public struct TarsTodosView: KLView {
    public init() {}

    public var klBody: some View {
        if let model = KitelineKit.model {
            KLNavigationStack {
                TodosView()
                    .font(.ui(.body))
                    .tint(Theme.claude)
                    #if os(macOS) && !KL_MODERN
                    // 兼容包：macOS 13 的 NavigationStack 里拿不到外面传的 AppModel，页面一开就崩（11-25 macOS 13.6 虚拟机实测），里面再传一次
                    .environment(\.appModelSlot, model)
                    .environment(\.openRoute, OpenRoute { route in
                        if case .chat(let key) = route { KitelineKit.openSession(key) }
                    })
                    #endif
            }
            .environment(\.appModelSlot, model)
            .environment(\.openRoute, OpenRoute { route in
                if case .chat(let key) = route { KitelineKit.openSession(key) }
            })
            .panelAnchor(key: "todos")   // 加待办、改待办、看截图的面板对着待办页居中
        } else {
            SkeletonPage(style: .todos(6))
        }
    }
}

/// 左边栏「待办」页签（11-20 起待办在左边栏里看，不占右边）：和手机同一个页面，列表的第一行是 header（左边栏顶上那几格）；
/// 点来源 = 右边打开那个会话、滚到那条消息
public struct TarsTodosSidebar: KLView {
    let header: AnyView
    public init(header: AnyView) { self.header = header }

    public var klBody: some View {
        if let model = KitelineKit.model {
            TodosView(sidebarHeader: header)
                .tint(Theme.claude)
                .environment(\.appModelSlot, model)
                .environment(\.openRoute, OpenRoute { route in
                    if case .chat(let key) = route { KitelineKit.openSession(key) }
                })
        } else {
            List { header }
        }
    }
}

/// 工单窗口（图标栏「项目」下面的「工单」、经典界面的「工单」格子打开）：和 iPad 横屏同一个页面（Views/DeskViews.swift），
/// 对话 / 工单 / 客服设置；点处理会话 = 主窗口打开那个会话（open 由 Mac 那边给：先把主窗口叫到前面）
public struct TarsDeskView: KLView {
    let titlebar: CGFloat
    let openSession: (String) -> Void
    /// titlebar：工单窗口的标题栏高度（顶栏铺进标题栏，左边让出红黄绿钮）
    public init(titlebar: CGFloat = 0, openSession: @escaping (String) -> Void) {
        self.titlebar = titlebar
        self.openSession = openSession
    }

    public var klBody: some View {
        if let model = KitelineKit.model {
            DeskPage(titlebar: titlebar)
                .font(.ui(.body))
                .tint(Theme.claude)
                .environment(\.appModelSlot, model)
                .environment(\.openRoute, OpenRoute { route in
                    switch route {
                    case .chat(let key): openSession(key)
                    case .changes(let key):
                        // 查看改动：主窗口打开处理会话，再打开它的「改动」（同会话标题栏上的按钮）
                        openSession(key)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { KitelineKit.perform(.changes, key: key) }
                    default: break
                    }
                })
        } else {
            SkeletonPage(style: .todos(6))
        }
    }
}

/// 左边栏「收藏」页签：和手机同一个页面，列表的第一行是 header；点「原消息」= 右边打开那个会话、滚到那条消息
public struct TarsFavoritesSidebar: KLView {
    let header: AnyView
    public init(header: AnyView) { self.header = header }

    public var klBody: some View {
        if let model = KitelineKit.model {
            FavoritesView(sidebarHeader: header)
                .tint(Theme.claude)
                .environment(\.appModelSlot, model)
                .environment(\.openRoute, OpenRoute { route in
                    if case .chat(let key) = route { KitelineKit.openSession(key) }
                })
        } else {
            List { header }
        }
    }
}

/// 设置 → 来源里「后台运行 Claude Code」：按设备检测出口 IP、确认开启（和手机、会话页提示点开的同一个面板）；sourceId = 只看这一台
public struct TarsHostedSetupView: KLView {
    let sourceId: String?
    public init(sourceId: String? = nil) { self.sourceId = sourceId }

    public var klBody: some View {
        if let model = KitelineKit.model {
            HostedSetupSheet(sourceId: sourceId)
                .font(.ui(.body))
                .tint(Theme.claude)
                .environment(\.appModelSlot, model)
        } else {
            SkeletonPage(nil, style: .form(5))
        }
    }
}

/// 左边栏「收藏」页：和手机同一个页面；点「原消息」= 左边栏选中那个会话、滚到那条消息
public struct TarsFavoritesView: KLView {
    public init() {}

    public var klBody: some View {
        if let model = KitelineKit.model {
            KLNavigationStack {
                FavoritesView()
                    .font(.ui(.body))
                    .tint(Theme.claude)
                    #if os(macOS) && !KL_MODERN
                    // 兼容包：macOS 13 的 NavigationStack 里拿不到外面传的 AppModel，页面一开就崩（11-25 macOS 13.6 虚拟机实测），里面再传一次
                    .environment(\.appModelSlot, model)
                    .environment(\.openRoute, OpenRoute { route in
                        if case .chat(let key) = route { KitelineKit.openSession(key) }
                    })
                    #endif
            }
            .environment(\.appModelSlot, model)
            .environment(\.openRoute, OpenRoute { route in
                if case .chat(let key) = route { KitelineKit.openSession(key) }
            })
            .panelAnchor(key: "favorites")   // 看大图的面板对着收藏页居中
        } else {
            SkeletonPage(style: .favorites(4))
        }
    }
}

// MARK: - 二级侧边栏（Mac 主窗口：左边栏「项目」里点开的项目，Code/CodeIDEView.swift 的 CodePart）

/// 二级侧边栏里的那一栏（同 VS Code 的侧边栏）：左边一条活动栏（文件、Git、会话、分支、提交历史），右边是选中那一项的内容。
/// key = 这个项目的任意一个会话（文件、Git 接口按会话找到电脑和目录）；sessions = 「会话」那一项的内容（主程序画，sessionCount 是活动栏上的数）；
/// showCode：开了文件 / 改动 / 历史的标签报 true（右边换成编辑区），标签全关了报 false（右边回到会话）；
/// barOnTop：嵌在左边栏那一列里时活动栏横着排在上面（文件 | Git | 会话），不另占一条竖栏
public struct TarsProjectSide: KLView {
    let key: String
    let sessions: AnyView?
    let sessionCount: Int
    let barOnTop: Bool
    /// 点了文件、改动、历史：给了就把要开的标签 key（CodeTabKey）交出去，在中间的分屏里开（新版界面）；不给就在 IDE 自己的编辑区开
    let open: ((String) -> Void)?
    let showCode: (Bool) -> Void

    public init(key: String, sessions: AnyView?, sessionCount: Int, barOnTop: Bool = false, open: ((String) -> Void)? = nil,
                showCode: @escaping (Bool) -> Void) {
        self.key = key
        self.sessions = sessions
        self.sessionCount = sessionCount
        self.barOnTop = barOnTop
        self.open = open
        self.showCode = showCode
    }

    public var klBody: some View {
        if let model = KitelineKit.model {
            let session = key
            CodePart(key: key, part: .side, sessions: sessions, sessionCount: sessionCount, barOnTop: barOnTop,
                     openTab: open.map { open in { tab in open(CodeTabKey.from(tab, session: session)) } }, onShowCode: showCode)
                .font(.ui(.body))
                .tint(Theme.claude)
                .environment(\.appModelSlot, model)
        }
    }
}

/// 二级侧边栏开着时右边的编辑区：文件、改动对比、提交历史的标签页（和 TarsProjectSide 共用一份状态）
public struct TarsProjectEditor: KLView {
    let key: String
    public init(key: String) { self.key = key }

    public var klBody: some View {
        if let model = KitelineKit.model {
            CodePart(key: key, part: .editor)
                .font(.ui(.body))
                .tint(Theme.claude)
                .environment(\.appModelSlot, model)
        }
    }
}

extension KitelineKit {
    /// 代码标签（文件、对比、历史、提交，见 Code/CodeTabs.swift）：是的话给标签上写的和下面那行小字
    public static func codeTabTitle(_ key: String) -> (title: String, subtitle: String)? {
        guard let model, let parts = CodeTabKey.parse(key) else { return nil }
        return (CodeTabKey.title(parts), CodeTabKey.help(parts, model: model))
    }

    public static func isCodeTab(_ key: String?) -> Bool { CodeTabKey.isCode(key) }

    /// 新会话草稿标签（「@new:…」，同 VS Code 新开的对话标签）：标签里的界面、建一个草稿的 key、草稿写着开在哪，都由 Mac 主程序给
    public static let draftPrefix = "@new:"
    public static var newSessionDraftView: ((String) -> AnyView)?
    /// 空白标签（「+」新开的、一分为二出来的）显示什么：新版界面选了项目时是该项目的历史会话 + 新会话输入框（11-29）；nil = 照旧「选择会话」
    public static var emptyPaneView: (() -> AnyView?)?
    /// 参数：这块标签开「+」之前显示的那个（按它带项目、设备、agent）；回草稿的 key，没法建（一台电脑都没连上）回 nil
    public static var newSessionDraft: ((String?) -> String?)?
    public static var newSessionDraftLabel: ((String) -> String)?

    /// 代码标签是哪个会话（项目）的：切项目时判断这个标签属于哪个项目
    public static func codeTabSession(_ key: String) -> String? { CodeTabKey.parse(key)?.session }

    /// 自测用：某个会话所在项目里一个文件的标签 key
    public static func codeTab(file path: String, session: String) -> String { CodeTabKey.make(.file, session: session, path) }

    /// 关代码标签前：有没保存的修改就问「保存 / 不保存 / 取消」（保存成功后再关）。启动时装一次
    public static func installCodeTabGuard() {
        ChatPanes.confirmClose = { key in
            guard CodeTabKey.isCode(key), CodeTabStore.isDirty(key), let parts = CodeTabKey.parse(key) else { return true }
            let alert = NSAlert()
            alert.messageText = L("「%@」有未保存的修改", CodeTabKey.title(parts))
            alert.informativeText = L("不保存的话，所做的修改会丢失。")
            alert.addButton(withTitle: L("保存"))
            alert.addButton(withTitle: L("不保存"))
            alert.addButton(withTitle: L("取消"))
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                Task { @MainActor in if await CodeTabStore.save(key) { panes.close(key: key) } }
                return false
            case .alertSecondButtonReturn:
                CodeTabStore.discard(key)
                return true
            default:
                return false
            }
        }
    }

    /// 二级侧边栏：这个项目开着几个代码标签（0 = 右边没有编辑区可看）
    public static func projectCodeTabs(key: String) -> Int { CodeStores.existingWorkspace(key)?.tabs.count ?? 0 }

    /// 窗口工具栏最右边有主程序放的按钮（两套界面的切换）时，贴着窗口右上角那一块的标签栏右边让出这么宽，按钮不盖住它的「更多」
    public static func reserveTitlebarTrailing(_ width: CGFloat) { if panes.trailingReserve != width { panes.trailingReserve = width } }

    /// 二级侧边栏切到哪一栏：explorer 文件 / scm Git / sessions 会话 / branches 分支（刚打开项目时主程序定、自测用）
    public static func projectActivity(key: String, _ name: String) {
        guard let model, let activity = CodeWorkspace.Activity(rawValue: name) else { return }
        CodeStores.workspace(key, model).activity = activity
    }

    /// 自测用：二级侧边栏里打开一个文件（同在文件树里点它）
    public static func projectOpenFile(key: String, path: String) {
        guard let model else { return }
        CodeStores.workspace(key, model).openFile(path)
    }
}

// MARK: - 会话群（Views/GroupViews.swift）

extension KitelineKit {
    /// 连着的 Kiteline 服务能拉群（左边栏、右键菜单按它给入口）
    public static var groupsSupported: Bool { model?.supportsGroups ?? false }

    /// 自测用：现在的群（新的在前）
    public static var groupIDs: [String] { model?.groups.items.map(\.id) ?? [] }

    /// 自测用：之后打开的群聊页直接展开成员面板
    public static func showGroupMembersOnOpen() { GroupChatView.startWithMembers = true }

    /// 自测用：和点标签栏上群的按钮一样（members / add / rename / disband；member = 打开第一位成员的设置页）
    public static func groupAction(_ id: String, _ name: String) {
        let action: GroupAction? = ["members": .members, "add": .add, "rename": .rename, "disband": .disband, "member": .firstMember, "board": .board][name]
        if let action { model?.groupAction = (id, action, UUID()) }
    }

    /// 对话页、群聊页里点了会话 / 群：会话交给左边栏选中，群切到群聊页（选中值 @group:<id>）
    static var groupRoutes: OpenRoute {
        OpenRoute { route in
            switch route {
            case .chat(let key): KitelineKit.openSession(key)
            case .group(let id): KitelineKit.openPage("group:" + id)
            case .groups: KitelineKit.openPage("groups")
            default: break
            }
        }
    }
}

/// 会话（或群、历史会话）已经开成右边分屏里的标签：标题后一个小标签页图标（左边栏的会话行、群行、历史行共用，11-20 用户）。
/// 再点这一行不会再开一个标签：切过去，那个标签的边框闪几下主题色（ChatPanes.flashTab）。
/// 单独一层只读 openKeys：标签增删时只有这些小图标重画，行本身不动
public struct TarsOpenedTabMark: KLView {
    let key: String

    public init(key: String) { self.key = key }

    public var klBody: some View {
        if KitelineKit.panes.openKeys.contains(key) {
            Image(systemName: "macwindow").font(.app(size: 9.5)).foregroundStyle(.secondary)
                .help(L("已在标签页中打开"))
                .accessibilityLabel(L("已在标签页中打开"))
        }
    }
}

/// 左边栏会话列表里的「会话群」一组（同「标记」、按项目分的组，排在会话前面）：进行中的群一行一个，点了同会话一样开成右边分屏的一个标签
///（选中值 @group:<id>），拖到右边哪一块的哪一边就放到哪；把会话拖到群上 = 加进这个群。成员都关了的收成「历史群」一行。
/// 筛着设备、项目、状态或在搜索时：只留有成员在筛出来的会话里的群（搜索也认群名）；筛「标记」时只留标记的群
public struct TarsGroupSidebarSection: KLView {
    @Binding var selection: String?
    let filter: TarsGroupFilter
    /// 「群」页签里：不要「会话群」组头（页签已经写着了）
    let headerless: Bool

    public init(selection: Binding<String?>, filter: TarsGroupFilter, headerless: Bool = false) {
        _selection = selection
        self.filter = filter
        self.headerless = headerless
    }

    public var klBody: some View {
        if let model = KitelineKit.model {
            GroupSidebarRows(selection: $selection, filter: filter, headerless: headerless).environment(\.appModelSlot, model)
        }
    }
}

/// 左边栏怎么筛群：keys = 筛出来的会话（nil = 没在筛）；markedOnly = 筛着「标记」；query = 搜索词
public struct TarsGroupFilter: Equatable {
    let keys: Set<String>?
    let markedOnly: Bool
    let query: String

    public init(keys: Set<String>?, markedOnly: Bool, query: String) {
        self.keys = keys
        self.markedOnly = markedOnly
        self.query = query.trimmingCharacters(in: .whitespaces)
    }

    var active: Bool { keys != nil || markedOnly || !query.isEmpty }

    func keeps(_ group: GroupInfo) -> Bool {
        if markedOnly && !group.marked { return false }
        if !query.isEmpty && group.name.localizedCaseInsensitiveContains(query) { return true }
        guard let keys else { return query.isEmpty }
        return markedOnly || group.members.contains { keys.contains($0.key) }
    }
}

extension KitelineKit {
    /// 左边栏这样筛时「会话群」一组有没有东西（有的话下面不分组的会话也写个「会话」组头，免得看着像群里的）
    /// 进行中的群有几个（「群」页签上的数字）
    public static var liveGroupCount: Int {
        guard let model else { return 0 }
        return model.groups.items.filter { model.isLive($0) }.count
    }

    public static func groupSectionShown(_ filter: TarsGroupFilter) -> Bool {
        guard let model, model.supportsGroups else { return false }
        return model.groups.items.contains { filter.active ? model.isLive($0) && filter.keeps($0) : true }
    }

    /// 分屏标签是群时：群名、小字（几个成员，历史群标出来）；不是群给 nil
    public static func groupTitle(_ key: String) -> (title: String, subtitle: String)? {
        guard let id = GroupKey.id(key), let model else { return nil }
        guard let group = model.groups.group(id) else { return (L("群已解散"), "") }
        return (group.name, [L("会话群 · %lld 个成员", group.members.count), model.isLive(group) ? "" : L("历史群")]
            .filter { !$0.isEmpty }.joined(separator: " · "))
    }
}

private struct GroupSidebarRows: KLView {
    @EnvModel private var model
    @Binding var selection: String?
    let filter: TarsGroupFilter
    var headerless = false
    /// 右键点了「解散群」、等确认的那个
    @State private var disbanding: String?

    var klBody: some View {
        if model.supportsGroups, !model.groups.items.isEmpty {
            let live = model.groups.items.filter { model.isLive($0) && filter.keeps($0) }
            let past = filter.active ? 0 : model.groups.items.filter { !model.isLive($0) }.count
            if !live.isEmpty || past > 0 {
                Section {
                    ForEach(live) { row($0) }
                    if past > 0 {
                        Button { selection = "@groups" } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "clock.arrow.circlepath")
                                Text(L("历史群 %lld 个", count: past))
                                Spacer()
                            }
                            .font(.app(size: 12)).foregroundStyle(.secondary)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(L("成员会话都已关闭的群。在群里发消息，会在原来的项目里恢复它们接着协作。"))
                    }
                } header: {
                    // 同别的组头（「标记」、按项目分的组）：图标、组名，右边个数
                    if !headerless {
                        HStack(spacing: 6) {
                            Image(systemName: "person.2.fill")
                            Text("会话群").lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(live.count)").monospacedDigit().foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
    }

    private func row(_ group: GroupInfo) -> some View {
        let key = GroupKey.make(group.id)
        let card = SessionCard(group: group, model: model)
        return GroupRow(group: group, compact: true)
            .modifier(GroupRowHighlight(selected: selection == key) {
                // 已经开成标签的群再点一次：不再开，切过去，标签边框闪一下（同会话行）
                let opened = KitelineKit.panes.openKeys.contains(key)
                selection = key
                if opened { KitelineKit.panes.show(key); KitelineKit.panes.flashTab(key) }
            })
            // 同会话行：拖到右边哪一块的哪一边就放到哪
            .onDrag { PaneDrag.provider(key: key, card: card) } preview: { card.opacity(0.92) }
            .groupDrop(key: "", enabled: true, label: L("松开加入群")) { dragged in
                if group.member(dragged) == nil { Task { await model.addToGroup(group.id, keys: [dragged]) } }
            }
            .contextMenu {
                Button(L("打开群聊")) { selection = key }
                if !KitelineKit.panes.keys.contains(key) {
                    Button(L("在右侧分屏打开")) { openSplit(key, down: false) }
                    Button(L("在下方分屏打开")) { openSplit(key, down: true) }
                }
                Divider()
                GroupMenuItems(group: group) { disbanding = group.id }
            }
            .confirmPanel(GroupDisband.message, isPresented: Binding(get: { disbanding == group.id }, set: { if !$0 { disbanding = nil } }),
                          confirm: L("解散群"), destructive: true) {
                Task { await model.deleteGroup(group.id) }
            }
    }

    private func openSplit(_ key: String, down: Bool) {
        if KitelineKit.openSplit(key, down: down) {
            selection = key
        } else {
            KitelineKit.flash(L("右侧空间不足，无法继续分屏：请先关闭一个分屏，或放大窗口"))
        }
    }
}

/// 群那一行的选中、悬停：同左边栏会话行（淡品牌色底 + 细边，指着浅浅一层）
private struct GroupRowHighlight: KLViewModifier {
    let selected: Bool
    let select: () -> Void
    @State private var hovering = false

    func klBody(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        content
            .padding(.horizontal, 7)
            .background(selected ? Theme.claude.opacity(0.14) : Color.primary.opacity(hovering ? 0.05 : 0), in: shape)
            .overlay { if selected { shape.hairlineBorder(Theme.claude.opacity(0.32), width: 1) } }
            .contentShape(shape)
            .onHover { hovering = $0 }
            .onTapGesture(perform: select)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, select)
    }
}

/// 分屏里的一个群（同会话一样是一个标签）：群聊页 + 点到的会话、群交给左边栏；弹的面板对着这一块居中
struct MacGroupPane: KLView {
    let id: String

    var klBody: some View {
        GroupChatView(id: id)
            .font(.ui(.body))
            .tint(Theme.claude)
            .environment(\.openRoute, KitelineKit.groupRoutes)
            .panelAnchor(key: GroupKey.make(id))
    }
}

/// 右边的「会话群」页（进行中 + 历史群；左边栏选中 @groups）
public struct TarsGroupsView: KLView {
    public init() {}

    public var klBody: some View {
        if let model = KitelineKit.model {
            KLNavigationStack {
                GroupsView().font(.ui(.body)).tint(Theme.claude)
                    #if os(macOS) && !KL_MODERN
                    // 兼容包：macOS 13 的 NavigationStack 里拿不到外面传的 AppModel，页面一开就崩（11-25 macOS 13.6 虚拟机实测），里面再传一次
                    .environment(\.appModelSlot, model)
                    .environment(\.openRoute, KitelineKit.groupRoutes)
                    #endif
            }
            .environment(\.appModelSlot, model)
            .environment(\.openRoute, KitelineKit.groupRoutes)
            .panelAnchor(key: "groups")
        } else {
            SkeletonPage(style: .list(5, sections: true))
        }
    }
}

/// 拉群面板（左边栏右键「拉群协作」、把会话拖到另一个会话上）：keys 是先勾上的会话；建好后 done(群 id)
/// Agent 的标志（群成员条上那个，不带会话自己换的头像）：Mac「多 Agent 协作」教程的示意图用
public struct TarsAgentLogo: KLView {
    let agent: String
    let size: CGFloat

    public init(agent: String, size: CGFloat) {
        self.agent = agent
        self.size = size
    }

    public var klBody: some View { AgentFaceView(agent: agent, size: size, corner: 0.26) }
}

public struct TarsGroupPicker: KLView {
    let keys: [String]
    let done: (String) -> Void

    public init(keys: [String], done: @escaping (String) -> Void) {
        self.keys = keys
        self.done = done
    }

    public var klBody: some View {
        if let model = KitelineKit.model {
            GroupPickerSheet(mode: .create(keys), done: done).environment(\.appModelSlot, model).tint(Theme.claude)
        }
    }
}

extension View {
    /// 左边栏的会话行：别的会话拖到它上面松开 = 拉这两个会话建群（交给 perform(拖来的会话)）
    public func tarsGroupDrop(key: String, perform: @escaping (String) -> Void) -> some View {
        groupDrop(key: key, enabled: KitelineKit.groupsSupported, perform: perform)
    }
}

/// 更新记录窗口：和手机同一个时间轴页面（ChangelogTimeline）；Mac 直接给 App 里打包的 CHANGELOG.md，不经网络、不开浏览器
/// 自测截图用：「加入待办」面板（从某条消息加一条），可带几张图
public struct TarsTodoEditorPreview: KLView {
    let text: String
    let source: String
    let images: [Data]

    public init(text: String, source: String, images: [Data] = []) {
        self.text = text
        self.source = source
        self.images = images
    }

    public var klBody: some View {
        if let model = KitelineKit.model {
            let request = AddTodosRequest(key: "preview", itemId: "preview", title: source, ts: (Date().timeIntervalSince1970 - 600) * 1000, candidates: [text])
            TodoEditor(target: .fromMessage(request), attach: images)
                .font(.ui(.body))
                .tint(Theme.claude)
                .environment(\.appModelSlot, model)
        }
    }
}

public struct TarsChangelogView: KLView {
    let releases: [ChangelogRelease]
    let version: String

    public init(markdown: String, version: String) {
        releases = Changelog.parse(markdown)
        self.version = version
    }

    public var klBody: some View {
        if releases.isEmpty {
            KLUnavailableView(L("此版本未包含更新记录"), systemImage: "doc.text")
        } else {
            ScrollView {
                ChangelogTimeline(releases: releases, current: version)
                    .padding(.horizontal, 40)
                    .padding(.top, 32)
                    .padding(.bottom, 40)
                    .frame(maxWidth: 760, alignment: .leading)
                    .frame(maxWidth: .infinity)
            }
            .font(.ui(.body))
            .tint(Theme.claude)
        }
    }
}

/// 某个会话的对话页（正在跑的、已经结束的都行）
public struct TarsConversationView: KLView {
    let key: String

    public init(key: String) { self.key = key }

    public var klBody: some View {
        if let model = KitelineKit.model {
            MacConversation(key: key).environment(\.appModelSlot, model).id(key)
        } else {
            SkeletonPage(style: .messages())
        }
    }
}

/// 世界模式左下角对话框（网页里）的私聊：发消息、听写都交给这里，和会话页同一套（排队、回显、失败重试、本机语音识别）
@MainActor
public enum TarsWorldChat {
    private static var recorder: VoiceRecorder?

    /// 发一条；images 是原图（粘贴的截图），同会话页压成 JPEG，最多 6 张
    public static func send(key: String, text: String, images: [Data]) -> Bool {
        guard let model = KitelineKit.model else { return false }
        let list = images.prefix(6).compactMap { ImagePrep.prepare($0) }.enumerated()
            .map { (name: "image-\($0.offset + 1).jpg", data: $0.element.jpeg, preview: $0.element.preview) }
        return model.send(key, text: text, images: list) != nil
    }

    /// 开始听写（第一次会弹麦克风授权）
    public static func startDictation() async -> Bool {
        let current = recorder ?? VoiceRecorder()
        recorder = current
        return await current.start()
    }

    /// 确认框上的按键（AR 窗口底栏的「允许 / 总是允许 / 拒绝」）：同会话页，button 是选项的 key（1 / 2 / esc / enter）
    public static func press(key: String, button: String, label: String) {
        guard let model = KitelineKit.model else { return }
        Task { _ = await model.press(key, button, label: label) }
    }

    /// AR 窗口里的浏览器画面：level = thumb（小图）/ full（大图）/ off（不看了）。每个会话一个看的人，档位变了换一下
    private static var browserTokens: [String: UUID] = [:]
    public static func watchBrowser(key: String, level: String) {
        guard let store = KitelineKit.model?.browsers else { return }
        if let token = browserTokens.removeValue(forKey: key) { store.unwatch(key, token: token) }
        guard level == "thumb" || level == "full" else { return }
        let token = UUID()
        browserTokens[key] = token
        store.watch(key, token: token, level: level)
    }

    /// 离开 AR：它订的画面全部退掉
    public static func stopBrowsers() {
        for key in Array(browserTokens.keys) { watchBrowser(key: key, level: "off") }
    }

    public static var recording: Bool { recorder?.recording ?? false }
    public static var level: Double { recorder?.levels.last ?? 0 }
    public static var elapsed: Double { recorder?.elapsed ?? 0 }

    /// 结束听写并转成文字：nil = 放弃或没录上；空 = 太短或没听清
    public static func finishDictation(cancel: Bool) async -> String? {
        guard let current = recorder, let clip = current.stop(cancel: cancel), !cancel else { return nil }
        guard clip.duration >= 0.8 else { return "" }
        return await KitelineKit.model?.transcribe(clip.data) ?? ""
    }
}

/// 世界模式里浮着的那一个会话：自己一份只有一块的分屏（不动主窗口的分屏布局），只放这一个会话；
/// 标题条、按钮、对话排版和主窗口右边完全一样。换了会话外面用 .id(key) 重建
public struct TarsSessionCard: KLView {
    let key: String
    let accessory: TarsPaneAccessory?
    @State private var panes: ChatPanes

    public init(key: String, accessory: TarsPaneAccessory?) {
        self.key = key
        self.accessory = accessory
        let panes = ChatPanes()
        panes.show(key)
        _panes = State(initialValue: panes)
    }

    public var klBody: some View {
        if let model = KitelineKit.model {
            ChatPanesView(panes: panes) { key in
                TarsConversationView(key: key)
            }
            .environment(\.paneAccessory, accessory)
            .environment(\.appModelSlot, model)
        } else {
            SkeletonPage(style: .messages())
        }
    }
}

/// 对话页 + 弹出的面板（文件、改动、测试……，打开时 640 宽，能拖动、改大小），面板里还能再点进去
private struct MacConversation: KLView {
    let key: String
    @EnvModel private var model
    /// 分屏时：底部小提示、「仍然要发吗」只由当前块弹（不然几块各弹一个）
    @Environment(\.chatPane) private var pane
    @State private var panel: Panel?
    @State private var chatFrame: CGRect = .zero
    /// 自测用：直接看一张本机的图（KitelineKit.previewImage）
    @State private var preview: PreviewImage?

    struct Panel: Identifiable {
        let id = UUID()
        let route: Route
    }

    struct PreviewImage: Identifiable {
        let id = UUID()
        let data: [Data]
    }

    var klBody: some View {
        ChatView(key: key)
            .font(.ui(.body))   // 没写字号的字（正文、我发的消息）：Mac 上默认 13，照网页版用 14
            // 没指定样式的按钮：Mac 默认是带边框的系统按钮，照手机 / 网页版改成一行品牌橙的字。
            // 不用系统的 .borderless：挂在整页上时，整页消息里的字都选不中、复制不了（10-24 实测）
            .buttonStyle(ChatLinkButtonStyle())
            .tint(Theme.claude)
            .environment(\.openRoute, OpenRoute { route in
                switch route {
                case .chat(let other): KitelineKit.openSession(other)
                case .today: KitelineKit.openPage("today")
                case .usage: KitelineKit.openPage("usage")
                case .history: KitelineKit.openPage("history")
                case .projects: KitelineKit.openPage("projects")
                case .todos: KitelineKit.openPage("todos")
                case .favorites: KitelineKit.openPage("favorites")
                case .groups: KitelineKit.openPage("groups")
                case .group(let id): KitelineKit.openPage("group:" + id)
                default: panel = Panel(route: route)
                }
            })
            .klOnChange(of: model.externalRoute?.id) { _, _ in
                guard let request = model.externalRoute, request.key == key else { return }
                model.externalRoute = nil
                panel = Panel(route: request.route)
            }
            .sheetPanel(item: $panel) { panel in
                PanelStack(root: panel.route).environment(\.appModelSlot, model)
            }
            .onReceive(NotificationCenter.default.publisher(for: KitelineKit.previewImageNote)) { note in
                guard pane?.isFocused ?? true, let list = note.object as? [Data], !list.isEmpty else { return }
                preview = PreviewImage(data: list)
            }
            .sheetPanel(item: $preview) { MacImageViewer(images: $0.data.map { .local($0) }, name: $0.data.count == 1 ? "preview.png" : nil) }
            // 底部小提示（「已拷贝」「已发送 /effort」……）：放在浮在窗口上面的小窗里，面板开着时也看得见
            .klOnGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { chatFrame = $0 }
            .klOnChange(of: model.toast) { _, toast in if pane?.isFocused ?? true { MacToast.show(toast, over: chatFrame) } }
            .onDisappear { MacToast.show(nil, over: .zero) }
            // 今天的花费超了上限：问一句仍然要发吗
            .confirmPanel(model.capPrompt.map { L("%@。仍要发送吗？", "\($0.message)") } ?? "",
                          isPresented: Binding(get: { model.capPrompt != nil && pane?.isFocused ?? true }, set: { if !$0 { model.capPrompt = nil } }),
                          confirm: L("仍然发送")) {
                if let prompt = model.capPrompt { model.retry(prompt.key, prompt.id, override: true) }
                model.capPrompt = nil
            }
            // 这块会话里弹的面板（文件、改动、看大图、确认……）都对着它居中
            .panelAnchor(key: key)
    }
}

/// 对话页里没指定样式的按钮：一行强调色的字，按下变淡（样子同系统的 .borderless，但是纯 SwiftUI 画的，不挡消息里的字被选中）
struct ChatLinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        LinkLabel(configuration: configuration)
    }

    private struct LinkLabel: KLView {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled

        var klBody: some View {
            configuration.label
                .foregroundStyle(enabled ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                .opacity(configuration.isPressed ? 0.55 : 1)
                .contentShape(Rectangle())
        }
    }
}

/// 底部小提示的小窗：无边框、点不着、挂在主窗口上跟着走，压在面板（sheet）上面；对着对话区居中，离底 110（输入区上方）
@MainActor
enum MacToast {
    private static var panel: NSPanel?
    private static let host = NSHostingController(rootView: ToastBubble(text: ""))
    private static var generation = 0

    static func show(_ text: String?, over area: CGRect) {
        generation += 1
        let current = generation
        guard let text, let window = NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else {
            guard let panel, panel.isVisible else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; panel.animator().alphaValue = 0 }) {
                MainActor.assumeIsolated {
                    guard current == generation else { return }   // 渐隐时又来了一条：别把新的收掉
                    panel.parent?.removeChildWindow(panel)
                    panel.orderOut(nil)
                }
            }
            return
        }
        let panel = panel ?? make()
        host.rootView = ToastBubble(text: text)
        let fit = host.sizeThatFits(in: NSSize(width: 520, height: 400))   // 长的提示最宽 520，再长换行
        let size = NSSize(width: ceil(fit.width), height: ceil(fit.height))
        let chat = area.width > 0 ? area : CGRect(x: 0, y: 0, width: window.frame.width, height: window.frame.height)
        // 横向对着对话区居中（SwiftUI 的 global 坐标以窗口左上角为原点）
        let x = window.frame.minX + chat.midX - size.width / 2
        let y = window.frame.minY + 110   // 对话区一直铺到窗口底
        panel.setFrame(NSRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height), display: true)
        // 每次重新挂一下：后挂的子窗口排在前面，盖得住刚弹出来的面板
        panel.parent?.removeChildWindow(panel)
        window.addChildWindow(panel, ordered: .above)
        if !panel.isVisible || panel.alphaValue < 1 {
            panel.alphaValue = 0
            panel.orderFront(nil)
            NSAnimationContext.runAnimationGroup { $0.duration = 0.18; panel.animator().alphaValue = 1 }
        }
    }

    private static func make() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        if #available(macOS 13, *) { host.sizingOptions = [] }
        panel.contentView = host.view
        self.panel = panel
        return panel
    }

    /// 自测截图用：小提示现在的样子
    static var view: NSView? { panel?.isVisible == true ? host.view : nil }
}

private struct ToastBubble: KLView {
    let text: String

    var klBody: some View {
        Text(text)
            .font(.app(size: 13))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
    }
}

/// 面板：自己的导航栈，点文件 → 文件内容 → 改动记录……一层层往里推
private struct PanelStack: KLView {
    let root: Route
    @PanelDismiss private var dismiss
    @State private var path: [Route] = []

    var klBody: some View {
        stack
        .environment(\.openRoute, OpenRoute { route in
            if case .chat(let other) = route {
                dismiss()
                KitelineKit.openSession(other)
            } else {
                path.append(route)
            }
        })
        .modifier(PanelChrome(window: root.wideIDE) { dismiss() })
        .tint(Theme.claude)
        // 打开时 640 宽（代码 IDE 按 VS Code 那样的大小，最窄也保持宽屏布局：窄了会换成手机的分页、开着的标签就没了），之后能拖边改大小
        .frame(minWidth: root.wideIDE ? 780 : 420, idealWidth: root.wideIDE ? min(1240, MacSheetLimit.size.width) : 640, maxWidth: .infinity,
               minHeight: root.wideIDE ? 480 : 320, idealHeight: min(root.wideIDE ? 820 : 640, MacSheetLimit.size.height), maxHeight: .infinity)
    }

    @ViewBuilder
    private var stack: some View {
        #if KL_MODERN
        NavigationStack(path: $path) {
            page(root)
                .navigationDestination(for: Route.self) { page($0) }
        }
        #else
        if #available(macOS 13, *) {
            NavigationStack(path: $path) {
                page(root)
                    .navigationDestination(for: Route.self) { page($0) }
            }
        } else {
            // macOS 12 没有 NavigationStack：自己排一层层的页面，顶上一个「返回」
            VStack(spacing: 0) {
                if !path.isEmpty {
                    HStack {
                        Button { path.removeLast() } label: { Label(L("返回"), systemImage: "chevron.left") }
                            .buttonStyle(.borderless)
                        Spacer()
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    Divider()
                }
                page(path.last ?? root).id(path.count)
            }
        }
        #endif
    }

    /// 代码 IDE 当成正经窗口（红黄绿钮关闭、缩放），别的面板右上角「完成」
    private struct PanelChrome: KLViewModifier {
        let window: Bool
        let done: () -> Void

        @ViewBuilder
        func klBody(content: Content) -> some View {
            if window { content.panelWindowStyle() } else { content.doneButton(done) }
        }
    }

    @ViewBuilder
    private func page(_ route: Route) -> some View {
        switch route {
        case .project(let project): ProjectDetailView(project: project)
        case .changes(let key): CodeRootView(key: key, start: .scm)
        case .diff(let key, let path, let commit, _):
            if let path { GitDiffScreen(key: key, path: path, mode: commit != nil ? "commit" : nil, commit: commit) }
            else { CommitScreen(key: key, hash: commit ?? "HEAD") }
        case .tests(let key): TestsView(key: key)
        case .files(let key, let path): CodeRootView(key: key, start: .explorer(path))
        case .file(let key, let path): CodeRootView(key: key, start: .file(path))
        case .code(let key, let start): CodeRootView(key: key, start: start)
        case .codeFile(let key, let path): CodeFileScreen(key: key, path: path)
        case .codeDiff(let key, let path, let mode, let commit, let oldPath): GitDiffScreen(key: key, path: path, mode: mode, commit: commit, oldPath: oldPath)
        case .commit(let key, let hash): CommitScreen(key: key, hash: hash)
        case .fileHistory(let key, let path): FileHistoryScreen(key: key, path: path)
        case .desk: DeskPage()
        case .deskConv(let id): DeskConvView(id: id, header: true)
        case .deskTicket(let id): DeskTicketDetail(id: id, panel: true)
        case .inbox: InboxView()
        default: KLUnavailableView(L("在侧边栏中打开"), systemImage: "sidebar.left")
        }
    }
}
#endif
