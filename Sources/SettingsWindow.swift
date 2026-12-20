import AppKit
import CoreImage
import ServiceManagement
import SwiftUI
import UserNotifications
import KitelineKit

enum SettingsTab: Int, CaseIterable {
    case general, phrases, schedules, phone, remote, devices, watch, sources, plugins, permissions, audit, labs, about

    /// 顶上工具栏标签的名字。英文另写一套短的（系统设置窗口的惯例）：11 个标签得在 780 宽的工具栏里摆下，
    /// 用表里的长译名（Quick Replies、Scheduled Tasks……）会把后几个挤进「»」里找不到（实测）
    var title: String {
        if Lang.shared.isEnglish {
            switch self {
            case .general: return "General"
            case .phrases: return "Replies"
            case .schedules: return "Schedules"
            case .phone: return "Phone"
            case .remote: return "Remote"
            case .devices: return "Devices"
            case .watch: return "Watch"
            case .sources: return "Sources"
            case .plugins: return "Plugins"
            case .permissions: return "Privacy"
            case .audit: return "Log"
            case .labs: return "Labs"
            case .about: return "About"
            }
        }
        switch self {
        case .general: return "通用"
        case .phrases: return "快捷短语"
        case .schedules: return "定时任务"
        case .phone: return "手机访问"
        case .remote: return "远程访问"
        case .devices: return "设备"
        case .watch: return "Apple Watch"
        case .sources: return "来源"
        case .plugins: return "插件"
        case .permissions: return "权限"
        case .audit: return "操作记录"
        case .labs: return "实验性功能"
        case .about: return "关于"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .phrases: return "text.bubble"
        case .schedules: return "alarm"
        case .phone: return "iphone.gen3"
        case .remote: return "globe"
        case .devices: return "person.badge.key"
        case .watch: return "applewatch"
        case .sources: return "server.rack"
        case .plugins: return "puzzlepiece.extension"
        case .permissions: return "lock.shield"
        case .audit: return "list.bullet.rectangle"
        case .labs: return "sparkles"
        case .about: return "info.circle"
        }
    }
}

/// 设置窗口一页的外壳：SwiftUI 页面贴顶、贴左右放，底边不约束。页面算出的大小不放进自己的 preferredContentSize
/// （NSTabViewController 看到它会自己把窗口一下设过去，打断动画），只经 onSizeChange 告诉 SettingsTabsController
final class SettingsPaneContainer: NSViewController {
    private let hosting: NSViewController
    var onSizeChange: (() -> Void)?
    var paneSize: NSSize { hosting.preferredContentSize }

    init(hosting: NSViewController) {
        self.hosting = hosting
        super.init(nibName: nil, bundle: nil)
        addChild(hosting)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let container = NSView()
        let content = hosting.view
        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: container.topAnchor),
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        view = container
    }

    override func preferredContentSizeDidChange(for viewController: NSViewController) {
        onSizeChange?()
    }
}

/// 设置窗口的标签页：切换标签、页面内容变高变矮时，窗口高度带动画过渡（顶边不动，同系统设置）。
/// 系统自带的切换是瞬间跳到新高度；这里先记下切换前的窗口大小，切完退回去，再动画变到新页的大小。
/// 每页包在 SettingsPaneContainer 里，页面自身的尺寸约束不直接撑窗口，动画中途的布局不会让窗口跳到终点。
final class SettingsTabsController: NSTabViewController {
    private var frameBeforeSwitch: NSRect?

    override func tabView(_ tabView: NSTabView, willSelect tabViewItem: NSTabViewItem?) {
        frameBeforeSwitch = view.window?.frame
        super.tabView(tabView, willSelect: tabViewItem)
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        let from = frameBeforeSwitch
        frameBeforeSwitch = nil
        guard let window = view.window, let child = tabViewItem?.viewController else { return }
        guard window.isVisible, let from else { return fit(child, animated: false) }   // 还没显示：直接定到这页的大小
        if window.frame != from { window.setFrame(from, display: false) }
        fit(child, animated: true)
    }

    /// 页面内容变了尺寸（展开、收起某一节、第一次算出尺寸）：窗口开着就动画过去，没开就直接定好；
    /// 不交给系统（系统是瞬间跳过去的），也不理没选中的页
    func paneSizeChanged(_ pane: NSViewController) {
        guard isSelected(pane) else { return }
        fit(pane, animated: view.window?.isVisible == true)
    }

    /// 窗口刚建好：按当前页定大小（之前算出的尺寸变化那时还没有窗口可调）
    func fitSelected() {
        guard tabViewItems.indices.contains(selectedTabViewItemIndex),
              let child = tabViewItems[selectedTabViewItemIndex].viewController else { return }
        fit(child, animated: false)
    }

    private func isSelected(_ child: NSViewController) -> Bool {
        tabViewItems.indices.contains(selectedTabViewItemIndex) && tabViewItems[selectedTabViewItemIndex].viewController === child
    }

    private func target(for child: NSViewController, in window: NSWindow) -> NSRect? {
        var size = (child as? SettingsPaneContainer)?.paneSize ?? child.preferredContentSize
        if size.width < 1 || size.height < 1 { size = child.view.fittingSize }
        guard size.width >= 1, size.height >= 1 else { return nil }
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)   // 顶边不动
        return frame
    }

    private func fit(_ child: NSViewController, animated: Bool) {
        guard let window = view.window, let frame = target(for: child, in: window), frame != window.frame else { return }
        if animated {
            animate(window, to: frame)
        } else {
            resizeTimer?.invalidate()
            window.setFrame(frame, display: true)
        }
    }

    /// 自己逐帧改窗口大小，0.25 秒先快后慢。不用系统的窗口动画（setFrame(_:display:animate:)、animator()）：
    /// 系统里开了「减弱动态效果」或调小了窗口缩放时间时它们会被跳过，animator() 在窗口空闲一阵后第一帧还常被判定为
    /// 已结束、直接跳到终点（11-05 在用户的 Mac 上实测）。计时从第一帧算起，新页首次渲染卡一下也不会吃掉动画。
    private var resizeTimer: Timer?

    private func animate(_ window: NSWindow, to end: NSRect) {
        resizeTimer?.invalidate()
        let start = window.frame
        let duration = 0.25
        var began: CFTimeInterval?
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak window] timer in
            guard let window else { return timer.invalidate() }
            let now = CACurrentMediaTime()
            if began == nil { began = now }
            let progress = min(1, (now - began!) / duration)
            let eased = progress < 0.5 ? 2 * progress * progress : 1 - pow(-2 * progress + 2, 2) / 2
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { (a + (b - a) * eased).rounded() }
            window.setFrame(NSRect(x: mix(start.minX, end.minX), y: mix(start.minY, end.minY),
                                   width: mix(start.width, end.width), height: mix(start.height, end.height)), display: true)
            if progress >= 1 { timer.invalidate() }
        }
        RunLoop.main.add(timer, forMode: .common)
        resizeTimer = timer
    }
}

/// 设置窗口：系统设置同款的工具栏标签页，每页是一个 SwiftUI 视图
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    static let shared = SettingsWindowController()
    /// 12 个标签（12-05 加了「实验性功能」）要在工具栏里一排摆下，不然最后的「关于」被挤进「»」
    static let width: CGFloat = 860
    private let tabs = SettingsTabsController()

    private init() {
        tabs.tabStyle = .toolbar
        for tab in SettingsTab.allCases {
            // 每页一样宽：工具栏上 11 个标签都摆得下（窄了后几个会收进「»」里找不到）
            let hosting = NSHostingController(rootView: AnyView(SettingsWindowController.pane(tab).frame(minWidth: SettingsWindowController.width)
                // 设置里没写样式的按钮也照按钮样式规范（有边框、选中亮主题色；11-21 自测：「更换头像…」等是一行橙字）
                .buttonStyle(KiteButtonStyle()).tarsLook()))
            if #available(macOS 13, *) { hosting.sizingOptions = [.preferredContentSize] }
            // 页面视图包一层只贴顶边的容器：它自己的尺寸约束不再直接撑窗口（否则动画中途一次布局就让窗口跳到目标大小），
            // 窗口大小由 SettingsTabsController 按 preferredContentSize 动画调整
            let pane = SettingsPaneContainer(hosting: hosting)
            pane.title = tab.title   // 工具栏式标签页拿当前页的标题当窗口标题；不设就显示 Untitled
            pane.onSizeChange = { [weak tabs, weak pane] in if let tabs, let pane { tabs.paneSizeChanged(pane) } }
            let item = NSTabViewItem(viewController: pane)
            item.label = tab.title
            item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
            tabs.addTabViewItem(item)
        }
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.title = L("Kiteline 设置")
        window.isReleasedWhenClosed = false
        tabs.fitSelected()
        super.init(window: window)
        window.delegate = self
        // 换了界面语言：顶上的标签页、窗口标题是 AppKit 的，建好就不变，跟着重设（页面内容是 SwiftUI，自己会换）
        NotificationCenter.default.addObserver(forName: Lang.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.relabel()
        }
    }

    private func relabel() {
        for (item, tab) in zip(tabs.tabViewItems, SettingsTab.allCases) {
            item.label = tab.title
            item.viewController?.title = tab.title
            item.image?.accessibilityDescription = tab.title
        }
        let index = tabs.selectedTabViewItemIndex
        window?.title = tabs.tabViewItems.indices.contains(index) ? (tabs.tabViewItems[index].viewController?.title ?? L("Kiteline 设置"))
                                                                  : L("Kiteline 设置")
    }

    required init?(coder: NSCoder) { fatalError() }

    @ViewBuilder
    private static func pane(_ tab: SettingsTab) -> some View {
        switch tab {
        case .general: GeneralPane()
        case .phrases: PhrasesPane()
        case .schedules: SchedulesPane()
        case .phone: PhonePane()
        case .remote: RemotePane()
        case .devices: DevicesPane()
        case .watch: WatchPane()
        case .sources: SourcesPane()
        case .plugins: PluginsPane()
        case .permissions: PermissionsPane()
        case .audit: AuditPane()
        case .labs: LabsPane()
        case .about: AboutPane()
        }
    }

    var isVisible: Bool { window?.isVisible == true }

    func show(tab: SettingsTab) {
        tabs.selectedTabViewItemIndex = tab.rawValue
        NSApp.setActivationPolicy(.regular)
        if window?.isVisible != true { window?.center() }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 自测截图用：切到某一页、放到屏幕里压在最底下（不激活、不抢焦点），返回窗口
    func showForCapture(tab: SettingsTab) -> NSWindow? {
        tabs.selectedTabViewItemIndex = tab.rawValue
        // 放进屏幕（系统列表才算对行高）但全透明、鼠标穿透：用户屏幕上看不见（同新手引导的 showForCapture）
        window?.alphaValue = 0
        window?.ignoresMouseEvents = true
        window?.setFrameOrigin(NSPoint(x: 60, y: 60))
        window?.orderBack(nil)
        return window
    }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async {
            if !MainWindowController.shared.isVisible && !ChangelogWindowController.shared.isVisible { NSApp.setActivationPolicy(.accessory) }
        }
    }
}

// MARK: - 通用

/// 「VS Code 在虚拟屏幕中运行」（同菜单栏面板、主窗口侧栏底部的显示器按钮）
private struct VirtualScreenSection: KLView {
    @ObservedObject private var screen = VirtualScreen.shared

    var klBody: some View {
        Section {
            Toggle("VS Code 在虚拟屏幕中运行", isOn: Binding(get: { screen.isOn }, set: { on in
                if on != screen.isOn { screen.toggle() }
            }))
            if screen.isOn {
                KLLabeledContent("虚拟屏幕中的窗口", value: L("%lld 个", count: screen.windowCount))
            }
        } header: {
            Text("VS Code")
        } footer: {
            Text("将 VS Code 的窗口移到一块看不见的虚拟屏幕上：Kiteline 发送消息、按键时，VS Code 不会出现在你面前，完成后自动回到你原来使用的程序。鼠标不会进入虚拟屏幕。需要查看 VS Code 时，关闭此项或点击「在 VS Code 中打开」即可移回；退出 Kiteline 时窗口自动回到原处。")
                .foregroundStyle(.secondary)
        }
    }
}

struct GeneralPane: KLView {
    @State private var config = AppState.shared.config
    @State private var launchAtLogin = KLLoginItem.enabled
    /// 节省 token 分组里开关下面的说明：图片缩小省了多少、哪台电脑缩不了图（问各台在线的 watcher，见 loadSavers）
    @State private var leanSaved: String?
    @State private var leanUnable: String?
    @State private var storageInfo: [String: Any]?
    @State private var storageBusy = false
    @State private var storageFreed: String?

    var klBody: some View {
        Form {
            ProfileSection()
            LookSection()
            // 消息翻译：原文语言、翻译为、翻译服务（同手机，见 KitelineKit/Views/TranslateViews.swift）
            TarsTranslateSection()
            PeerSection()
            Section("提醒") {
                Toggle("Claude 请求确认时提醒", isOn: binding(\.notifyOnNeedsAttention))
                Toggle("Claude 完成任务时提醒", isOn: binding(\.notifyOnConclusion))
                Toggle("提醒时播放声音", isOn: binding(\.playSound))
                Toggle("等待确认超过 10 分钟、30 分钟时再次提醒", isOn: binding(\.mobile.remindWaiting))
                Toggle("免打扰时段（仅推送需要确认的消息）", isOn: Binding(get: { !config.mobile.quietStart.isEmpty }, set: { on in
                    setQuiet(on ? "23:00" : "", on ? "08:00" : "")
                }))
                if !config.mobile.quietStart.isEmpty {
                    HStack {
                        DatePicker("从", selection: quietBinding(start: true), displayedComponents: .hourAndMinute)
                        DatePicker("到", selection: quietBinding(start: false), displayedComponents: .hourAndMinute)
                    }
                }
            }
            Section {
                Toggle("自动关闭 24 小时未查看的会话", isOn: binding(\.mobile.autoCloseIdle))
            } header: {
                Text("会话")
            } footer: {
                Text("24 小时内未在 Kiteline 中打开过详情的会话（包括已标记、已置顶的），将自动关闭其在电脑上的标签页并移入「历史会话」；其他会话发来消息、会话在后台回复均不计为打开。正在运行的会话待本轮结束后再关闭；需要切换 VS Code 时，等电脑 10 分钟无人操作后进行。在历史会话中打开并发送消息即可恢复。")
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("每天推送日报", isOn: Binding(get: { !config.mobile.digestTime.isEmpty }, set: { on in
                    setDigestTime(on ? "21:30" : "")
                }))
                if !config.mobile.digestTime.isEmpty {
                    DatePicker("推送时间", selection: Binding(get: {
                        DailyReport.scheduledDate(config.mobile.digestTime) ?? Date()
                    }, set: { date in
                        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                        setDigestTime(String(format: "%02d:%02d", parts.hour ?? 21, parts.minute ?? 30))
                    }), displayedComponents: .hourAndMinute)
                }
                Toggle("早安简报（昨晚动态及待确认会话）", isOn: Binding(get: { !config.mobile.morningTime.isEmpty }, set: { on in
                    setMorningTime(on ? "08:30" : "")
                }))
                if !config.mobile.morningTime.isEmpty {
                    DatePicker("早安简报时间", selection: Binding(get: {
                        DailyReport.scheduledDate(config.mobile.morningTime) ?? Date()
                    }, set: { date in
                        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                        setMorningTime(String(format: "%02d:%02d", parts.hour ?? 8, parts.minute ?? 30))
                    }), displayedComponents: .hourAndMinute)
                }
            } header: {
                Text("日报")
            } footer: {
                Text("按时汇总当天各项目的工作内容（对话轮数、改动文件、测试结果、截图），推送到手机和这台 Mac。")
                    .foregroundStyle(.secondary)
            }
            Section {
                TextField("Bark 地址", text: Binding(get: { config.mobile.barkURL }, set: { value in
                    config.mobile.barkURL = value
                    AppState.shared.updatePreferences { $0.mobile.barkURL = value.trimmingCharacters(in: .whitespacesAndNewlines) }
                }), prompt: Text("https://api.day.app/你的密钥"))
                if Bark.parse(config.mobile.barkURL) != nil {
                    Picker("推送范围", selection: binding(\.mobile.barkMode)) {
                        Text("仅推送需要确认的消息（及花费提醒）").tag("attention")
                        Text("全部提醒").tag("all")
                        Text("暂停").tag("off")
                    }
                    SecureField("加密密钥（可选）", text: binding(\.mobile.barkKey), prompt: Text("16 / 24 / 32 个字符"))
                    if !config.mobile.barkKey.isEmpty {
                        TextField("加密 IV", text: binding(\.mobile.barkIV), prompt: Text("16 个字符"))
                    }
                    HStack {
                        Spacer()
                        Button("发送测试") {
                            Bark.send(title: "Kiteline 测试", body: "Bark 备用推送通道正常 ✓", kind: "attention", config: AppState.shared.config.mobile) { ok, message in
                                KitelineModel.alert(ok ? L("已发送") : L("发送失败"), ok ? L("请在手机上的 Bark 中确认是否收到。") : message)
                            }
                        }
                    }
                }
            } header: {
                Text("Bark 备用推送")
            } footer: {
                Text("当网页推送被专注模式屏蔽，或因未安装证书而无法接收时，可作为备用通道：安装免费的 Bark App，并将其提供的地址填入此处。需要确认的消息以「时效性」级别推送，专注模式下同样会提醒。推送内容会经过 Bark 服务器；如需保护隐私，请在 Bark App 中开启加密，并在此填入相同的密钥。")
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("每日花费超出预算时提醒", isOn: Binding(get: { config.mobile.dailyBudget > 0 }, set: { on in
                    setBudget(on ? 100 : 0)
                }))
                if config.mobile.dailyBudget > 0 {
                    HStack {
                        Text("每日预算（美元）")
                        Spacer()
                        TextField("", value: Binding(get: { config.mobile.dailyBudget }, set: { setBudget(max(1, $0)) }),
                                  format: .number.precision(.fractionLength(0)))
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }
                }
                Toggle("每日花费达到上限后拦截", isOn: Binding(get: { config.mobile.dailyCap > 0 }, set: { on in
                    setCap(on ? 300 : 0)
                }))
                if config.mobile.dailyCap > 0 {
                    HStack {
                        Text("每日上限（美元）")
                        Spacer()
                        TextField("", value: Binding(get: { config.mobile.dailyCap }, set: { setCap(max(1, $0)) }),
                                  format: .number.precision(.fractionLength(0)))
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }
                }
            } header: {
                Text("花费提醒与上限")
            } footer: {
                Text("提醒：当日所有机器的总花费达到预算的 80% 和 100% 时各推送一次。上限：达到上限后跳过定时任务，新建任务、恢复会话和手机发送消息需先确认（允许操作与回答提问不受影响）。花费数据取自 Claude Code 的记录。")
                    .foregroundStyle(.secondary)
            }
            Section("从手机或本机发送消息") {
                Toggle("发送后直接提交给 Claude", isOn: binding(\.mobile.submitOnSend))
                Picker("「按住说话」识别语言", selection: binding(\.mobile.voiceLocale)) {
                    Text("普通话").tag("zh-CN")
                    Text("粤语").tag("zh-HK")
                    Text("台湾国语").tag("zh-TW")
                    Text("English").tag("en-US")
                }
                // 识别引擎：普通话用本机 Fun-ASR-Nano（下载中显示进度）
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    KLLabeledContent("识别引擎", value: config.mobile.voiceLocale == "zh-CN" ? ServerLang.ui(LocalASR.statusText) : L("系统语音识别"))
                }
            }
            if VirtualScreen.supported { VirtualScreenSection() }
            Section {
                Toggle("安装截图技能", isOn: binding(\.mobile.installAgentSkill))
                Toggle("安装网页测试技能", isOn: binding(\.mobile.installTestSkill))
                Toggle("安装待办与关键信息技能", isOn: binding(\.mobile.installTodoSkill))
                Toggle("安装任务阶段技能", isOn: binding(\.mobile.installStageSkill))
                Toggle("安装后台送达插件（Claude Code）", isOn: Binding(get: { config.mobile.installBridgeMod }, set: { on in
                    // 关掉前先讲清后果（12-11 用户关了它，提问卡片出不来、手机上没法选）
                    if !on && !SettingsBridgeWarning.confirmOff() { return }
                    binding(\.mobile.installBridgeMod).wrappedValue = on
                }))
                if !config.mobile.installBridgeMod {
                    Label(SettingsBridgeWarning.text, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                Toggle("安装额度记录插件（Claude Code）", isOn: binding(\.mobile.installUsageMod))
                KLLabeledContent("其他编程 agent") {
                    Button("在「插件」中管理") { SettingsWindowController.shared.show(tab: .plugins) }
                }
            } header: {
                Text("Agent 集成")
            } footer: {
                Text("技能会装给这台电脑和远端电脑上的各个编程 agent（Claude Code、Codex、OpenCode、DeepSeek Harness 等）。截图技能使 agent 回复时尽量附带相关截图；网页测试技能使 agent 完成网页功能后在浏览器中实际操作一遍，并发来带截图的测试报告；待办与关键信息技能使 agent 把需要以后处理的事加入待办，并把账号、密码等关键信息单独发来，方便收藏；任务阶段技能使 agent 按任务的实际做法规划步骤，并在进入每一步时主动报告，会话列表据此显示「2/4 开发中」；Claude Code 进入下一步却没有报告时，Kiteline 会提醒它补报（未安装时按 agent 的操作自动识别）。后台送达插件让手机发来的消息和确认直接交给 Claude Code 会话，不切换窗口（未安装时切到 VS Code 或终端送达）；额度记录插件在每次回复后记下 Claude Code 的 5 小时和每周额度（未安装时看不到）。各 agent 的接入、开关和兼容情况在「插件」页查看和管理。")
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("图片先缩小再给 Agent 看", isOn: binding(\.mobile.shrinkAgentImages))
                if let leanSaved { Text(leanSaved).font(.callout).foregroundStyle(.secondary) }
                if config.mobile.shrinkAgentImages, let leanUnable { Text(leanUnable).font(.callout).foregroundStyle(.secondary) }
                Picker("上下文自动整理", selection: binding(\.mobile.compactWindow)) {
                    Text("按 Claude Code 默认").tag(0)
                    Text("到 20 万 token 时").tag(200_000)
                    Text("到 30 万 token 时").tag(300_000)
                    Text("到 40 万 token 时").tag(400_000)
                }
            } header: {
                Text("节省 token")
            } footer: {
                Text("图片按像素计算 token，进入上下文后每次请求都会重新读取。打开后，Agent 读取的大图会先缩小到长边 1280 像素，需要看清细节时再读一次即可得到原图；在新开的会话中生效。上下文越大，每次请求重新读取的内容越多；选择大小后，上下文达到该大小时自动整理一次，较早的对话细节会被概括。两项均在本机完成，不联网，目前只对 Claude Code 生效。")
                    .foregroundStyle(.secondary)
            }
            .onAppear { loadSavers() }
            Section {
                Picker("浏览器运行在", selection: binding(\.mobile.browserOn)) {
                    Text("这台电脑").tag("client")
                    Text("Agent 所在的电脑").tag("server")
                }
                Stepper(value: binding(\.mobile.browserMax), in: 1...16) {
                    KLLabeledContent("最多同时打开", value: L("%d 个", config.mobile.browserMax))
                }
                Toggle("录下浏览器操作，可以回放", isOn: binding(\.mobile.browserRecord))
                Picker("空闲多久后关闭", selection: binding(\.mobile.browserIdle)) {
                    Text("5 分钟").tag(5)
                    Text("10 分钟").tag(10)
                    Text("30 分钟").tag(30)
                    Text("1 小时").tag(60)
                }
            } header: {
                Text("Agent 浏览器")
            } footer: {
                Text("Agent 操作网页时使用 Kiteline 提供的浏览器，会话中会显示实时画面，可以放大查看，也可以接管操作。选择「这台电脑」时，远端服务器上的会话也使用这台电脑上的浏览器，网页的登录状态保存在这台电脑上，服务器上不运行浏览器；选择「Agent 所在的电脑」时，浏览器运行在会话所在的电脑上。浏览器在 Agent 首次使用时打开，空闲到设定时间后自动关闭，同时打开的数量还会根据可用内存自动减少。录下的操作可以倍速回放、跳过等待，只保存画面有变化的部分，保留 3 天。")
                    .foregroundStyle(.secondary)
            }
            Section {
                Picker("最多同时开启", selection: binding(\.mobile.deviceMax)) {
                    Text(L("自动（这台电脑建议 %d 台）", AgentSkill.deviceSuggest())).tag(0)
                    ForEach([1, 2, 3, 4, 6, 8], id: \.self) { Text(L("%d 台", $0)).tag($0) }
                }
                Picker("多久没用就关闭", selection: binding(\.mobile.deviceIdle)) {
                    Text("10 分钟").tag(10)
                    Text("30 分钟").tag(30)
                    Text("1 小时").tag(60)
                }
            } header: {
                Text("模拟器")
            } footer: {
                Text("Agent 需要 iOS 模拟器或安卓模拟器时向 Kiteline 申请，会话中会显示模拟器的实时画面。模拟器占用内存较多（iOS 约 1.5 GB，安卓约 3 GB）：达到上限或可用内存不足时，后来的申请排队等候，前面的用完后依次轮到；每开一台前都会检查当时的可用内存，确保开启后仍有余量。会话结束、或持续设定时间没有使用的模拟器会自动关闭。「自动」按每台电脑的内存给出建议数量，远端电脑按它自己的内存计算。只会关闭 Kiteline 或 Agent 开启的模拟器，你自己打开的不受影响。")
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("使用 Git 控制版本", isOn: binding(\.mobile.gitAuto))
            } header: {
                Text("版本控制")
            } footer: {
                Text("Agent 在还没有使用 Git 的项目里工作时，自动在项目文件夹里建立本地 Git 仓库（不连接任何远端），并先提交一次当前文件作为初始快照；之后 Agent 改坏了，可以在「改动」「历史」里查看和回滚。没有 .gitignore 的项目会补一份常见的忽略规则（依赖、构建产物等）。主目录、临时目录和文件特别多的文件夹不会自动建立。新建项目时也可以对单个项目关闭。")
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("自动清理长期没用的缓存", isOn: binding(\.mobile.storageAuto))
                Picker("超过多久没使用就清", selection: binding(\.mobile.storageDays)) {
                    Text("7 天").tag(7)
                    Text("14 天").tag(14)
                    Text("30 天").tag(30)
                    Text("60 天").tag(60)
                }
                .klOnChange(of: config.mobile.storageDays) { _, _ in loadStorage() }
                if let info = storageInfo, let rows = info["categories"] as? [[String: Any]] {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        KLLabeledContent(L((row["name"] as? String) ?? ""),
                                         value: L("%@，可清 %@", storageText(row["bytes"]), storageText(row["cleanable"])))
                    }
                } else {
                    Text("正在统计…").foregroundStyle(.secondary)
                }
                HStack {
                    Button(storageBusy ? "清理中…" : "立即清理") { cleanStorage() }
                        .disabled(storageBusy || storageInfo == nil)
                    if let freed = storageFreed { Text(freed).foregroundStyle(.secondary) }
                }
            } header: {
                Text("存储")
            } footer: {
                Text("这些都是从 Agent 的会话记录衍生出来的缓存：手机看过的图片、会话浏览器的用户数据、手机发来的图片、旧的测试报告。按最后一次使用的时间算，超过设定天数没用过的会清掉，需要时会重新从 Agent 的会话记录里获取。清掉会话浏览器的数据后，网页的登录状态需要重新登录。Agent 自己的会话记录、待办、收藏和设置不会被清理。")
                    .foregroundStyle(.secondary)
            }
            .onAppear { loadStorage() }
            Section("启动") {
                Toggle("登录时自动打开 Kiteline", isOn: $launchAtLogin)
                    .klOnChange(of: launchAtLogin) { _, on in
                        do {
                            if on { try KLLoginItem.register() } else { try KLLoginItem.unregister() }
                        } catch {
                            launchAtLogin = KLLoginItem.enabled
                            KitelineModel.alert(L("设置失败"), error.localizedDescription)
                        }
                    }
            }
            Section {
                Toggle("自动更新", isOn: Binding(get: { config.mobile.autoUpdate }, set: { on in
                    config.mobile.autoUpdate = on
                    AppState.shared.updatePreferences { $0.mobile.autoUpdate = on }
                    // 打开时已经发现了新版本：现在就在后台下载
                    if on, Updater.shared.auto, Updater.shared.phase == .available { Updater.shared.begin(auto: true) }
                }))
            } header: {
                Text("更新")
            } footer: {
                Text("发现新版本后在后台下载并安装，只下载有变化的部分；等电脑无人操作 10 分钟、没有会话在运行或等待确认、手机也没在查看时，自动重启完成更新，不会切到前台。关闭后，发现新版本时会询问是否更新。")
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("发送使用统计", isOn: Binding(get: { config.mobile.usageStats }, set: { on in
                    config.mobile.usageStats = on
                    AppState.shared.updatePreferences { $0.mobile.usageStats = on }
                    if on { UsageStats.tick(force: true) }
                }))
            } header: {
                Text("帮助改进 Kiteline")
            } footer: {
                Text("定期发送设备数量与型号、会话的 Agent、模型、token 用量、上下文长度与时长，以及你在 Kiteline 中的名字，用于改进产品。不包含对话、代码、文件和项目路径。")
                    .foregroundStyle(.secondary)
            }
        }
        .klFormStyleGrouped()
        .frame(width: SettingsWindowController.width, height: 720)
    }

    private func setCap(_ value: Double) {
        config.mobile.dailyCap = value
        AppState.shared.updatePreferences { $0.mobile.dailyCap = value }
    }

    private func setBudget(_ value: Double) {
        config.mobile.dailyBudget = value
        AppState.shared.updatePreferences { $0.mobile.dailyBudget = value }
        if value > 0 { BudgetWatch.shared.check() }
    }

    private func setQuiet(_ start: String, _ end: String) {
        config.mobile.quietStart = start
        config.mobile.quietEnd = end
        AppState.shared.updatePreferences { $0.mobile.quietStart = start; $0.mobile.quietEnd = end }
    }

    private func quietBinding(start: Bool) -> Binding<Date> {
        Binding(get: {
            DailyReport.scheduledDate(start ? config.mobile.quietStart : config.mobile.quietEnd) ?? Date()
        }, set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            let text = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
            setQuiet(start ? text : config.mobile.quietStart, start ? config.mobile.quietEnd : text)
        })
    }

    private func setMorningTime(_ value: String) {
        config.mobile.morningTime = value
        AppState.shared.updatePreferences { $0.mobile.morningTime = value }
    }

    private func setDigestTime(_ value: String) {
        config.mobile.digestTime = value
        AppState.shared.updatePreferences { $0.mobile.digestTime = value }
    }

    /// 问各台在线的 watcher：图片缩小省了多少（加起来）、哪几台没有能缩图的工具
    private func loadSavers() {
        let sources = AppState.shared.liveSources
        guard !sources.isEmpty else { return }
        let group = DispatchGroup()
        let lock = NSLock()
        var images = 0, saved = 0
        var unable: [String] = []
        for source in sources {
            group.enter()
            source.request(["cmd": "savers"], timeout: 8) { result in
                if case .success(let reply) = result, let lean = reply["lean"] as? [String: Any] {
                    lock.lock()
                    images += (lean["images"] as? Int) ?? 0
                    saved += (lean["saved"] as? Int) ?? 0
                    if reply["claude"] as? Bool == true, reply["canResize"] as? Bool == false { unable.append(source.config.displayName) }
                    lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            leanSaved = images > 0 ? String(format: L("已缩小 %lld 张图片，少占上下文约 %@ token"), images, UsageInfo.compact(saved)) : nil
            leanUnable = unable.isEmpty ? nil : String(format: L("%@ 上没有可用的缩图工具，图片不会缩小"), unable.joined(separator: "、"))
        }
    }

    private func storageText(_ value: Any?) -> String {
        ByteCountFormatter.string(fromByteCount: (value as? NSNumber)?.int64Value ?? 0, countStyle: .file)
    }

    private func loadStorage() {
        let days = config.mobile.storageDays
        DispatchQueue.global(qos: .utility).async {
            let info = StorageCleaner.scan(days: days)
            DispatchQueue.main.async { storageInfo = info }
        }
    }

    private func cleanStorage() {
        storageBusy = true
        let days = config.mobile.storageDays
        DispatchQueue.global(qos: .utility).async {
            let freed = StorageCleaner.clean(days: days)
            let info = StorageCleaner.scan(days: days)
            DispatchQueue.main.async {
                storageBusy = false
                storageInfo = info
                storageFreed = String(format: L("已清理 %@"), ByteCountFormatter.string(fromByteCount: freed, countStyle: .file))
            }
        }
    }

    private func binding<T>(_ path: WritableKeyPath<AppConfig, T>) -> Binding<T> {
        Binding(get: { config[keyPath: path] }, set: { value in
            config[keyPath: path] = value
            AppState.shared.updatePreferences { $0[keyPath: path] = value }
        })
    }
}

// MARK: - 定时任务

struct SchedulesPane: KLView {
    @State private var tasks: [Scheduler.Task] = []

    var klBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("到达设定时间后，在项目的 VS Code 窗口中新建会话并将任务发送给 Claude。新建方式：在主窗口「新任务」或手机端新任务中选择「定时」。")
                    .font(.app(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button { reload() } label: { Image(systemName: "arrow.clockwise") }.help("刷新")
            }
            List {
                if tasks.isEmpty { Text("暂无定时任务").foregroundStyle(.secondary) }
                ForEach(tasks, id: \.id) { task in
                    HStack(alignment: .top, spacing: 10) {
                        Toggle("", isOn: Binding(get: { task.enabled }, set: { on in
                            _ = Scheduler.shared.update(task.id, enabled: on)
                            reload()
                        }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(Scheduler.shared.label(task)).font(.app(size: 13, weight: .bold))
                                Text((task.cwd as NSString).lastPathComponent).font(.app(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                            }
                            Text(task.prompt).font(.app(size: 12)).lineLimit(2)
                            HStack(spacing: 10) {
                                if let next = Scheduler.shared.nextRun(task) {
                                    Text("下次 \(Format.short(next.timeIntervalSince1970 * 1000))").foregroundStyle(Color.tarsBrand)
                                }
                                if let last = task.lastRun {
                                    Text("上次 \(Format.short(last))：\(task.lastResult ?? "")")
                                        .foregroundStyle(task.lastOk == false ? Color.red : Color.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .font(.app(size: 11))
                        }
                        Spacer()
                        Button("运行") { Scheduler.shared.run(task.id) { _, _ in reload() } }.controlSize(.small)
                            .help("立即运行一次")
                        Button(role: .destructive) { Scheduler.shared.remove(task.id); reload() } label: { Image(systemName: "trash") }
                            .controlSize(.small).help("删除")
                    }
                    .padding(.vertical, 4)
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .frame(height: 340)
        }
        .padding(20)
        .frame(width: SettingsWindowController.width)
        .onAppear(perform: reload)
    }

    private func reload() { tasks = Scheduler.shared.tasks }
}

// MARK: - 设备

struct DevicesPane: KLView {
    @State private var devices: [DeviceStore.Device] = []
    @State private var online: Set<String> = []

    /// 设备图标：名字或浏览器标识里看是 iPad、手机还是电脑（App 配对的名字是「Kiteline App (iPhone)」，标识里不一定带 iPhone）
    static func symbol(_ device: DeviceStore.Device) -> String {
        let text = device.name + " " + device.agent
        if text.contains("iPad") { return "ipad" }
        if text.contains("iPhone") || text.contains("Android") { return "iphone" }
        if text.contains("Watch") { return "applewatch" }
        return "laptopcomputer"
    }

    var klBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("每台已配对的手机都有独立的密钥。如手机丢失或不再使用，可在此停用：密钥将失效、连接断开，并停止向其推送。")
                .font(.app(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            List {
                if devices.isEmpty {
                    Text("暂无已配对的设备。请使用「手机访问」中的二维码或配对码进行配对。").foregroundStyle(.secondary)
                }
                ForEach(devices, id: \.id) { device in
                    HStack(spacing: 10) {
                        Image(systemName: Self.symbol(device))
                            .font(.app(size: 18)).frame(width: 26)
                            .foregroundStyle(online.contains(device.id) ? Color.green : Color.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(device.name).font(.app(size: 13, weight: .semibold))
                                if online.contains(device.id) {
                                    Text("在线").font(.app(size: 10, weight: .medium)).foregroundStyle(.green)
                                        .padding(.horizontal, 5).padding(.vertical, 1).background(Color.green.opacity(0.12), in: Capsule())
                                }
                            }
                            Text("最后使用 \(Format.short(device.lastSeen)) · \(device.lastIP) · \(device.via)配对于 \(Format.short(device.createdAt))")
                                .font(.app(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                            if let watch = device.watch, watch.paired {
                                Label(watch.label, systemImage: "applewatch")
                                    .font(.app(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer()
                        Button("停用", role: .destructive) { revoke(device) }.controlSize(.small)
                    }
                    .padding(.vertical, 3)
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .frame(height: 300)
            HStack {
                Text("扫码链接本身也是一把密钥（手机首次打开后会换成专属密钥）。如怀疑链接泄露，请前往「手机访问 → 重置令牌」。")
                    .font(.app(size: 11)).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button { reload() } label: { Image(systemName: "arrow.clockwise") }.help("刷新")
            }
        }
        .padding(20)
        .frame(width: SettingsWindowController.width)
        .onAppear(perform: reload)
    }

    private func reload() {
        devices = DeviceStore.shared.all
        online = AppState.shared.mobile.onlineDeviceIds
    }

    private func revoke(_ device: DeviceStore.Device) {
        let alert = NSAlert()
        alert.messageText = L("停用「%@」？", "\(device.name)")
        alert.informativeText = L("此设备将立即断开，之后需重新扫码或输入配对码才能连接。")
        alert.addButton(withTitle: L("停用"))
        alert.addButton(withTitle: L("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        AppState.shared.mobile.revokeDevice(device.id)
        Audit.note(L("停用设备"), detail: L("%@（在 Mac 设置里）", "\(device.name)"))
        reload()
    }
}

// MARK: - 操作记录

struct AuditPane: KLView {
    @State private var entries: [[String: Any]] = []

    var klBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("记录手机与对话页的所有操作：发送消息、确认、新建任务、恢复会话、修改设置、配对。失败的操作以红色标示。")
                    .font(.app(size: 12)).foregroundStyle(.secondary)
                Spacer()
                Button { reload() } label: { Image(systemName: "arrow.clockwise") }.help("刷新")
                Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([Audit.fileURL]) }
            }
            List {
                if entries.isEmpty {
                    Text("暂无记录").foregroundStyle(.secondary)
                }
                ForEach(entries.indices, id: \.self) { index in
                    row(entries[index])
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .frame(height: 380)
        }
        .padding(20)
        .frame(width: SettingsWindowController.width)
        .onAppear(perform: reload)
    }

    private func reload() { entries = Audit.recent(limit: 300) }

    private func row(_ entry: [String: Any]) -> some View {
        let ok = entry["ok"] as? Bool ?? true
        let ts = Digest.number(entry["ts"])
        // 动作、说明、失败原因、来自哪台设备是记录时存下的中文：显示时按界面语言换；对象（会话标题）是内容，不动
        let title = [(entry["action"] as? String).map(ServerLang.ui), entry["target"] as? String].compactMap { $0 }.joined(separator: " · ")
        return HStack(alignment: .top, spacing: 10) {
            Text(Format.short(ts)).font(.app(size: 11)).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.app(size: 12.5, weight: .semibold)).lineLimit(1)
                if let detail = entry["detail"] as? String { Text(ServerLang.ui(detail)).font(.app(size: 11.5)).lineLimit(2) }
                if !ok, let message = entry["message"] as? String {
                    Text(ServerLang.ui(message)).font(.app(size: 11.5)).foregroundStyle(.red).lineLimit(2)
                }
                Text(ServerLang.ui(entry["client"] as? String ?? "")).font(.app(size: 10.5)).foregroundStyle(.tertiary)
            }
            Spacer()
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(ok ? Color.green : Color.red)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 快捷短语

struct PhrasesPane: KLView {
    @State private var items: [Phrase] = AppState.shared.config.mobile.quickReplies.map(Phrase.init)
    @State private var selection: Phrase.ID?

    struct Phrase: Identifiable, Hashable {
        let id = UUID()
        var text: String
        init(_ text: String) { self.text = text }
    }

    var klBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("显示在对话页输入框上方：点击直接发送给 Claude，长按则填入输入框以便编辑。手机与 Mac 共用此列表。")
                .font(.app(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            List(selection: $selection) {
                ForEach($items) { $item in
                    HStack(spacing: 8) {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).font(.app(size: 11))
                        TextField("短语", text: $item.text, onCommit: save)
                            .textFieldStyle(.plain)
                    }
                    .padding(.vertical, 3)
                    .tag(item.id)
                }
                .onMove { from, to in items.move(fromOffsets: from, toOffset: to); save() }
                .onDelete { offsets in items.remove(atOffsets: offsets); save() }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .frame(height: 300)
            HStack(spacing: 8) {
                Button { items.append(Phrase("")); selection = items.last?.id } label: { Image(systemName: "plus") }
                    .help("添加")
                    .disabled(items.count >= 24)
                Button {
                    if let id = selection { items.removeAll { $0.id == id }; selection = nil; save() }
                } label: { Image(systemName: "minus") }
                    .help("删除所选")
                    .disabled(selection == nil)
                Spacer()
                Button("恢复默认") { items = MobileConfig.defaultQuickReplies.map(Phrase.init); save() }
                Button("保存") { save() }.keyboardShortcut(.defaultAction)
            }
            .controlSize(.regular)
        }
        .padding(20)
        .frame(width: SettingsWindowController.width)
        .onDisappear(perform: save)
    }

    private func save() {
        let cleaned = MobileConfig.cleanQuickReplies(items.map(\.text))
        guard cleaned != AppState.shared.config.mobile.quickReplies else { return }
        AppState.shared.updatePreferences { $0.mobile.quickReplies = cleaned }
    }
}

// MARK: - 手机访问

struct PhonePane: KLView {
    @ObservedObject var model = KitelineModel.shared
    @State private var addresses: [(label: String, base: String)] = []
    @State private var selected = 0
    @State private var code = ""
    @State private var expiry = Date()
    @State private var pushCount = 0
    /// 二维码里的一次性配对令牌（10 分钟有效、配上一台就作废）；主令牌不再放进二维码
    @State private var token = ""

    private var link: String? {
        guard selected < addresses.count else { return nil }
        return PhoneAccess.pairingLink(base: addresses[selected].base, token: token)
    }

    var klBody: some View {
        HStack(alignment: .top, spacing: 22) {
            VStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.white)
                    if let link = link, let qr = PhoneAccess.qrImage(for: link) {
                        Image(nsImage: qr).interpolation(.none).resizable().padding(14)
                    } else {
                        Text(AppState.shared.config.mobile.httpsEnabled ? "没有可用的网络地址" : "请先开启 HTTPS 服务").foregroundStyle(.black.opacity(0.5))
                    }
                }
                .frame(width: 230, height: 230)
                .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
                .padding(8)
                .tarsGlass(cornerRadius: 28)

                Picker("", selection: $selected) {
                    ForEach(addresses.indices, id: \.self) { index in
                        Text("\(addresses[index].label)  \(addresses[index].base)").tag(index)
                    }
                }
                .labelsHidden()
                .frame(width: 246)
                HStack {
                    Button("复制链接") {
                        if let link = link {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(link, forType: .string)
                        }
                    }
                }
                .tarsButton()
                .controlSize(.small)
            }

            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("使用手机上的 Kiteline 扫码").font(.app(size: 17, weight: .semibold))
                    Text("从 App Store 安装 Kiteline，打开后扫描此二维码即可完成配对。")
                        .font(.app(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("或在手机上输入配对码").font(.app(size: 12)).foregroundStyle(.secondary)
                    Text(code.isEmpty ? "------" : "\(code.prefix(3)) \(code.suffix(3))")
                        .font(.app(size: 36, weight: .semibold, design: .monospaced))
                        .tracking(3)
                        .lineLimit(1)
                        .fixedSize()
                    HStack(spacing: 10) {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            let left = max(0, Int(expiry.timeIntervalSince(context.date)))
                            Text(left > 0 ? String(format: L("%d:%02d 后失效 · 仅可使用一次"), left / 60, left % 60) : L("正在生成新配对码…"))
                                .font(.app(size: 11.5)).foregroundStyle(.secondary)
                        }
                        // 过期了、被用掉了（服务里的码已经不是它）就自动换新的：窗口一直开着时，大字显示的旧码输了只会被拒
                        .task {
                            while !Task.isCancelled {
                                try? await Task.sleep(seconds: 1)
                                // 二维码里的令牌用掉了（有设备扫码配上了）或过期了：换一个
                                if !token.isEmpty, !AppState.shared.mobile.linkTokenValid(token) {
                                    token = AppState.shared.mobile.newLinkToken()
                                }
                                let current = AppState.shared.mobile.pairingCode
                                if Date() >= expiry || current.isEmpty {
                                    newCode()
                                } else if current != code {
                                    // 服务里已经换了码（Kiteline 服务器说这个码正被别的 Mac 占着）：显示新的，不再另生成
                                    code = current
                                    expiry = AppState.shared.mobile.pairingCodeExpiry
                                }
                            }
                        }
                        Spacer()
                        Button("刷新") { newCode() }.tarsButton().controlSize(.small)
                    }
                }
                .tarsCard()

                VStack(alignment: .leading, spacing: 8) {
                    statusRow("antenna.radiowaves.left.and.right", L("服务"), model.serverStatus)
                    statusRow("iphone", L("在线的手机"), L("%lld 台", count: model.phoneClients))
                    statusRow("bell.badge", L("推送订阅"), L("%lld 台设备", count: pushCount))
                }
                .tarsCard()

                VStack(alignment: .leading, spacing: 5) {
                    tip("1", L("局域网：手机与 Mac 连接同一 Wi-Fi 时，选择「局域网」地址。"))
                    tip("2", L("外部网络：在设置中开启「远程访问」后，手机可通过 5G 或其他 Wi-Fi 连接（端到端加密）。"))
                }
                .font(.app(size: 11.5))
                .foregroundStyle(.secondary)

                Button("重置令牌…", role: .destructive) { resetToken() }
                    .tarsButton()
                    .controlSize(.small)
            }
            .frame(width: 330)
        }
        .padding(20)   // 设置各页四边一样 20（11-21 统一）
        .onAppear(perform: reload)
    }

    private func statusRow(_ symbol: String, _ title: String, _ value: String) -> some View {
        HStack {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary)
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary).lineLimit(1)
        }
        .font(.app(size: 12))
    }

    private func tip(_ number: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(number).font(.appFixed(size: 10, weight: .bold)).frame(width: 16, height: 16)
                .background(Circle().fill(Color.primary.opacity(0.1)))
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func reload() {
        let mobile = AppState.shared.config.mobile
        token = AppState.shared.mobile.newLinkToken()
        addresses = PhoneAccess.addresses(port: mobile.port, publicURL: mobile.publicURL,
                                          httpsPort: mobile.httpsEnabled ? mobile.effectiveHTTPSPort : nil)
        selected = PhoneAccess.preferred(addresses)
        pushCount = AppState.shared.mobile.push.subscriptions.count
        newCode()
    }

    private func newCode() {
        code = AppState.shared.mobile.newPairingCode()
        expiry = AppState.shared.mobile.pairingCodeExpiry
    }

    private func resetToken() {
        let alert = NSAlert()
        alert.messageText = L("重置配对令牌？")
        alert.informativeText = L("所有已配对的手机都将失效，需重新扫码。适用于手机丢失或链接泄露的情况。")
        alert.addButton(withTitle: L("重置"))
        alert.addButton(withTitle: L("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        AppState.shared.resetMobileToken()
        reload()
    }
}

/// 关后台送达插件的后果（同客户端 SettingsWindow.BridgeOffWarning）：开关下的常驻提醒、关之前的确认框
enum SettingsBridgeWarning {
    static var text: String {
        L("关闭后，Claude Code 在 VS Code 等编辑器里弹出的提问和权限确认可能无法在手机上显示，手机上无法作出选择，只能回到电脑上处理；手机发来的消息也要切换到 VS Code 或终端才能送达。建议保持开启。")
    }

    /// 关之前的确认框（--render bridgealert 也用它出图核对）
    static func alert() -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("关闭后台送达插件？")
        alert.informativeText = text
        alert.addButton(withTitle: L("保持开启"))
        alert.addButton(withTitle: L("仍要关闭"))
        return alert
    }

    /// 点「仍要关闭」才返回 true；「保持开启」（默认按钮，回车就是它）返回 false
    static func confirmOff() -> Bool {
        alert().runModal() == .alertSecondButtonReturn
    }
}

/// 手机能连到本机的地址与二维码
enum PhoneAccess {
    /// 扫码配对的链接：base 是手机连本机的地址，token 是一次性配对令牌（AppState.shared.mobile.newLinkToken()）
    static func pairingLink(base: String, token: String) -> String {
        // fp：本机根证书指纹，Kiteline iOS App 扫码时用它确认连的是这台 Mac（网页版忽略这个参数）
        let fingerprint = LocalTLS.caFingerprint.map { "&fp=\($0)" } ?? ""
        // id、r：开着远程访问时带上本机点对点公钥和中继，手机和 Mac 局域网不通时 App 经中继配对（网页版忽略）
        var remote = ""
        if let info = P2P.shared.joinInfo, let id = info["id"] as? String, let relay = info["relay"] as? String {
            remote = "&id=\(id)&r=\(relay.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")"
        }
        // mk、mp：微信小程序扫同一个码时用（电脑的小程序长期公钥、小程序入口端口，见 MPGate.swift；App 忽略）
        var mini = ""
        if let gate = AppState.shared.mobile.mpGate { mini = "&mk=\(gate.keys.publicB64URL)&mp=\(gate.port)" }
        return "\(base)/?t=\(token)\(fingerprint)\(remote)\(mini)"
    }

    /// 默认选哪个地址扫码：自定义 > Tailscale > 局域网
    static func preferred(_ addresses: [(label: String, base: String)]) -> Int {
        addresses.firstIndex { $0.label.hasPrefix(L("自定义")) }
            ?? addresses.firstIndex { $0.label == "Tailscale" }
            ?? addresses.firstIndex { $0.label == L("局域网") } ?? 0
    }

    static func addresses(port: Int, publicURL: String, httpsPort: Int?) -> [(label: String, base: String)] {
        var result: [(String, String)] = []
        let trimmed = publicURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        if !trimmed.isEmpty { result.append((L("自定义"), trimmed)) }
        let net = NetworkInfo.current()
        for (label, hosts) in [("Tailscale", net.tailscale), (L("局域网"), net.lan), ("Bonjour", net.names)] {
            // 只给 HTTPS：明文端口只开本机（见 MobileServer.start），手机上的 Kiteline 本来就只走 HTTPS
            guard let https = httpsPort else { continue }
            for host in hosts { result.append((label, "https://\(host):\(https)")) }
        }
        return result
    }

    static func qrImage(for text: String) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)) else { return nil }
        let rep = NSCIImageRep(ciImage: output)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}

// MARK: - 来源

struct SourcesPane: KLView {
    @ObservedObject var model = KitelineModel.shared
    @ObservedObject var guide = SourcesGuide.shared
    /// 后台运行 Claude Code 的面板（检测出口 IP、按设备开启；和手机同一个，见 KitelineKit/Views/HostedViews.swift）
    @State private var showHosted = false
    @State private var tipOff = AppState.shared.config.mobile.hostedTipOff

    var klBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Kiteline 监听以下机器上的 Claude Code：本机、你在 VS Code 中通过 Remote-SSH 连接的远端主机，以及添加的其他 Kiteline 电脑。首次连接远端时将自动部署观察器。")
                .font(.app(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            // 有能后台运行、还没开的远端设备：问一声要不要开（勾了「不再提示」就不问，各行的按钮照旧在）
            // 只问远端的：本机默认就开着，用户自己关掉的不再问
            let candidates = model.sources.filter { $0.kind == .ssh && $0.hostedSupport && !$0.hostedOn && $0.online }
            if !candidates.isEmpty, !tipOff {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "moon.stars").foregroundStyle(Color.accentColor).padding(.top, 1)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("「%@」支持在后台运行 Claude Code：新建任务、恢复会话不再打开 VS Code，可减少 VS Code 的内存占用。是否开启？",
                               candidates.map(\.name).joined(separator: "」「")))
                            .font(.app(size: 12)).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 12) {
                            Button("检测出口并开启…") { showHosted = true }.tarsButton(prominent: true)
                            Button("不再提示") {
                                tipOff = true
                                Hosted.update(tipOff: true)
                            }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .tarsCard(padding: 12)
            }
            VStack(spacing: 0) {
                ForEach(model.sources) { source in
                    SourceRow(source: source)
                    if source.id != model.sources.last?.id { Divider().padding(.leading, 46) }
                }
            }
            .tarsCard(padding: 6)

            EditorWindowsCard()

            PeerComputersCard()

            // 添加都走引导（12-05）：选类型 → 安装 Agent / SSH 服务器（用户名、IP、密码 → 一键免密）/ Kiteline 电脑
            HStack {
                Button { guide.step = .choose } label: { Label("添加设备 / Agent", systemImage: "plus") }
                    .tarsButton(prominent: true)
                Button { guide.step = .agents } label: { Label("一键安装 Agent", systemImage: "sparkles") }
                    .tarsButton()
                    .help("在本机或已添加的设备上安装 Claude Code、Codex 等编程 Agent")
                Spacer()
                Button("全部重新连接") { AppState.shared.reconnect() }.tarsButton()
            }
            Spacer(minLength: 0)
        }
        .padding(20)   // 设置各页四边一样 20（11-21 统一）
        .frame(width: SettingsWindowController.width, height: 600, alignment: .top)
        .sheetPanel(isPresented: $showHosted) { TarsHostedSetupView() }
        .sheetPanel(isPresented: Binding(get: { guide.step != nil }, set: { if !$0 { guide.step = nil } })) { AddSourceWizard() }
    }
}

struct SourceRow: KLView {
    let source: SourceItem
    @State private var hovering = false
    /// 设备详情（IP、系统、CPU、内存、装了哪些 agent）：和手机同一个面板
    @State private var showDetail = false
    /// 这台的后台运行 Claude Code（检测出口、开关）
    @State private var showHosted = false
    /// 改名：双击名字或菜单里「改名…」，回车保存，Esc 取消
    @State private var editing = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    var klBody: some View {
        HStack(spacing: 12) {
            Image(systemName: source.kind == .ssh ? "server.rack" : (source.kind == .kiteline ? "desktopcomputer" : "laptopcomputer"))
                .font(.app(size: 16))
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if editing {
                        TextField(source.kind == .local ? L("本机") : (source.host ?? L("名字")), text: $draft)
                            .textFieldStyle(.roundedBorder)
                            .font(.app(size: 13, weight: .semibold))
                            .frame(maxWidth: 220)
                            .focused($focused)
                            .onSubmit(commit)
                            .onExitCommand { editing = false }
                            .klOnChange(of: focused) { _, on in if !on, editing { commit() } }
                    } else {
                        Text(source.name).font(.app(size: 13, weight: .semibold))
                            .onTapGesture(count: 2, perform: startEditing)
                            .help("双击改名")
                    }
                    if let host = source.host, host != source.name {
                        Text(host).font(.app(size: 11)).foregroundStyle(.tertiary)
                    }
                }
                HStack(spacing: 5) {
                    Circle().fill(source.online ? Color.green : (source.enabled ? Color.red : Color.gray)).frame(width: 6, height: 6)
                    Text(source.enabled ? source.status : L("已停用")).lineLimit(1)
                    if source.hostedOn { Text("· 后台运行 Claude Code").lineLimit(1) }
                }
                .font(.app(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            if source.hostedSupport || source.hostedOn {
                Button(source.hostedOn ? "后台运行：已开启" : "后台运行…") { showHosted = true }
                    .buttonStyle(.borderless)
                    .font(.app(size: 11.5))
                    .foregroundStyle(source.hostedOn ? Color.secondary : Color.accentColor)
                    .help("在这台电脑上后台运行 Claude Code：检测出口 IP、开启或关闭")
            }
            Button { showDetail = true } label: { Image(systemName: "info.circle") }
                .buttonStyle(.borderless)
                .opacity(hovering ? 1 : 0.6)
                .help("设备详情")
            Menu {
                Button("设备详情…") { showDetail = true }
                Button("改名…", action: startEditing)
                Button("重新连接") { AppState.shared.reconnect() }
                if source.kind == .ssh {
                    Button("重新部署观察器") { AppState.shared.redeployWatcher(on: source.id) }
                }
                Button(source.enabled ? "停用" : "启用") { AppState.shared.setSource(source.id, enabled: !source.enabled) }
                if source.kind == .kiteline {
                    Divider()
                    Button("移除这台电脑…", role: .destructive) { PeerComputersCard.confirmRemove(source.peerId) }
                } else if source.id != "local" {
                    Divider()
                    Button("移除", role: .destructive) { AppState.shared.removeSource(source.id) }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .buttonStyle(.automatic)   // 菜单里的项别套设置窗口根上的 LookButtonStyle
            .fixedSize()
            .opacity(hovering ? 1 : 0.6)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .onHover { hovering = $0 }
        .sheetPanel(isPresented: $showDetail) { TarsMachineInfoView(sourceId: source.id) }
        .sheetPanel(isPresented: $showHosted) { TarsHostedSetupView(sourceId: source.id) }
    }

    private func startEditing() {
        draft = source.name
        editing = true
        DispatchQueue.main.async { focused = true }
    }

    private func commit() {
        guard editing else { return }
        editing = false
        AppState.shared.renameSource(source.id, to: draft)
    }
}

// MARK: - Kiteline 电脑（互联）

/// 已添加的 Kiteline 电脑：在线状态、连不上的原因、移除（来源行在上面的列表里，按对方的来源自动增删）
/// 会话都在后台运行后自动关掉项目的 VS Code 窗口（开关），以及一次关掉所有「没有会话在运行」的窗口（见 EditorWindows.swift）
struct EditorWindowsCard: KLView {
    @State private var auto = AppState.shared.config.mobile.hostedCloseEditor
    @State private var idle: [String] = []
    @State private var closing = false
    @State private var note = ""
    private let timer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var klBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(get: { auto }, set: { on in
                auto = on
                Hosted.update(closeEditor: on)
            })) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("会话都在后台运行后，自动关闭项目的 VS Code 窗口").font(.app(size: 12.5))
                    Text("窗口中没有其他会话在运行、没有未保存的改动时才会关闭，可减少 VS Code 的内存占用。需要查看代码时，可随时在会话中选择「在 VS Code 中打开」。")
                        .font(.app(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch).controlSize(.small)
            if !idle.isEmpty || !note.isEmpty {
                Divider()
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        if !idle.isEmpty {
                            Text(L("%lld 个 VS Code 窗口中没有会话在运行", idle.count)).font(.app(size: 12.5))
                            Text(idle.joined(separator: "、"))
                                .font(.app(size: 11)).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        }
                        if !note.isEmpty {
                            Text(note).font(.app(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !idle.isEmpty {
                        Button(closing ? "正在关闭…" : "关闭这些窗口") { closeAll() }
                            .tarsButton().disabled(closing)
                    }
                }
            }
        }
        .tarsCard(padding: 12)
        .onAppear(perform: refresh)
        .onReceive(timer) { _ in if !closing { refresh() } }
    }

    private func refresh() {
        EditorWindows.idle { idle = $0 }
    }

    private func closeAll() {
        closing = true
        note = ""
        EditorWindows.closeIdle { closed, left in
            closing = false
            if left.isEmpty {
                note = closed.isEmpty ? "" : L("已关闭 %lld 个窗口", closed.count)
            } else {
                note = L("%lld 个窗口未能关闭，VS Code 可能正在等待确认，请在 VS Code 中查看", left.count)
            }
            refresh()
        }
    }
}

struct PeerComputersCard: KLView {
    @State private var peers = PeerComputers.shared.all
    @State private var problems = PeerComputers.shared.problems
    private let timer = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var klBody: some View {
        if !peers.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(peers) { peer in
                    HStack(spacing: 10) {
                        Image(systemName: "desktopcomputer").font(.app(size: 14)).frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(peer.name).font(.app(size: 12.5, weight: .semibold))
                            HStack(spacing: 5) {
                                Circle().fill(problems[peer.id] == nil ? Color.green : Color.red).frame(width: 6, height: 6)
                                Text(problems[peer.id].map { ServerLang.ui($0) }
                                     ?? (PeerComputers.shared.route(peer.id) == "relay"
                                         ? L("已互联 · 经 Kiteline 中继")
                                         : L("已互联 · %@", peer.addresses.first.flatMap { URL(string: $0)?.host } ?? "")))
                                    .lineLimit(1)
                            }
                            .font(.app(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("移除") { Self.confirmRemove(peer.id) }
                            .buttonStyle(.borderless).font(.app(size: 11.5)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 7)
                    if peer.id != peers.last?.id { Divider().padding(.leading, 46) }
                }
            }
            .tarsCard(padding: 6)
            .onReceive(timer) { _ in reload() }
            .onAppear(perform: reload)
        } else {
            Color.clear.frame(height: 0).onReceive(timer) { _ in reload() }
        }
    }

    private func reload() {
        let list = PeerComputers.shared.all.sorted { $0.addedAt < $1.addedAt }
        if list != peers { peers = list }
        if PeerComputers.shared.problems != problems { problems = PeerComputers.shared.problems }
    }

    static func confirmRemove(_ id: String?) {
        guard let peer = PeerComputers.shared.peer(id) else { return }
        let alert = NSAlert()
        alert.messageText = L("移除电脑「%@」？", peer.name)
        alert.informativeText = L("移除后两台电脑互相看不到对方的会话；经这台电脑登记到「%@」上的手机也会失效。之后可以重新添加。", peer.name)
        alert.addButton(withTitle: L("移除"))
        alert.addButton(withTitle: L("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        PeerComputers.shared.remove(peer.id)
    }
}

/// 添加 Kiteline 电脑：列出局域网里找到的，或手输地址；再输那台电脑「手机访问」页上的 6 位验证码，那台电脑上点「允许」
struct AddPeerCard: KLView {
    var done: () -> Void
    @StateObject private var finder = PeerFinder()
    @State private var address = ""
    @State private var code = ""
    @State private var fingerprint: String?
    @State private var picked: String?
    @State private var busy = false
    @State private var message = ""

    var klBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("添加 Kiteline 电脑").font(.app(size: 13, weight: .semibold))
            Text("在那台电脑上打开 Kiteline「设置 → 手机访问」，填入它的地址和页面上显示的 6 位验证码，再到那台电脑上点「允许」。两台电脑之间先直接连接（局域网、公网 IP 或你自己的组网，免费），都连不上（不在同一网络、对方没有公网地址）时，开通了 Kiteline Pro 的电脑会自动经 Kiteline 中继连接；不知道地址时，地址留空、只填验证码，也会经中继添加。")
                .font(.app(size: 11.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !finder.found.isEmpty {
                HStack(spacing: 6) {
                    Text("局域网中：").font(.app(size: 11.5)).foregroundStyle(.secondary)
                    ForEach(finder.found) { item in
                        Button(item.name) { pick(item) }
                            .buttonStyle(.borderless)
                            .font(.app(size: 11.5, weight: picked == item.id ? .semibold : .regular))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(picked == item.id ? 0.14 : 0.05)))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor.opacity(picked == item.id ? 0.5 : 0.15), lineWidth: 0.8))
                    }
                }
            }
            TextField("地址（IP 或域名，如 192.168.1.20；端口不是 8766 时写成 IP:端口；留空则经中继）", text: $address)
                .klOnChange(of: address) { _, _ in if picked != nil, !busy { fingerprint = nil; picked = nil } }
            TextField("6 位验证码", text: $code)
            if !message.isEmpty {
                Text(message).font(.app(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("取消") { finder.stop(); done() }.tarsButton()
                Button(busy ? "等待对方电脑确认…" : "添加") { add() }
                    .tarsButton(prominent: true)
                    .disabled(busy || code.filter(\.isNumber).count != 6)
            }
        }
        .textFieldStyle(.roundedBorder)
        .tarsCard()
        .onAppear { finder.start() }
        .onDisappear { finder.stop() }
    }

    private func pick(_ item: PeerFinder.Found) {
        message = L("正在查找「%@」的地址…", item.name)
        finder.address(of: item) { url in
            guard let url else { message = L("找不到「%@」的地址，请手动填写", item.name); return }
            address = url.replacingOccurrences(of: "https://", with: "")
            fingerprint = item.fingerprint
            picked = item.id
            message = ""
        }
    }

    private func add() {
        busy = true
        message = address.trimmingCharacters(in: .whitespaces).isEmpty
            ? L("正在经 Kiteline 中继查找这个验证码对应的电脑…")
            : L("已发出请求，请在那台电脑上点「允许」（60 秒内）")
        PeerComputers.shared.add(address: address, code: code, fingerprint: fingerprint) { result in
            busy = false
            switch result {
            case .success(let peer):
                message = ""
                finder.stop()
                done()
                Log.write("来源页：已添加电脑「\(peer.name)」")
            case .failure(let error):
                message = L("添加失败：%@", ServerLang.ui(error.description))
            }
        }
    }
}

// MARK: - 权限

struct PermissionsPane: KLView {
    var klBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            PermissionsList()
            Text("自行构建的 App 每次重新构建后，macOS 可能要求重新授予以上权限。")
                .font(.app(size: 11)).foregroundStyle(.tertiary)
            Spacer(minLength: 0)
        }
        .padding(20)   // 设置各页四边一样 20（11-21 统一）
        .frame(width: SettingsWindowController.width, height: 480, alignment: .top)
    }
}

/// 各项权限的卡片（设置 → 权限、第一次打开的引导第二步共用）：每 2 秒刷新一次，去系统设置里打开了回来马上能看到
struct PermissionsList: KLView {
    @State private var accessibility = AXIsProcessTrusted()
    @State private var speech = Transcriber.status
    @State private var notifications = "unknown"
    @State private var localNetwork = LocalNetwork.status
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var klBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            permission("hand.raised", ServerLang.ui(Delivery.accessibilityName), accessibility,
                       L("用于将手机发送的消息粘贴到 VS Code 中的会话并提交，以及操作确认框。未授权时，手机消息将无法送达。")
                       + L("（系统设置 → 隐私与安全性 → %@；若已开启但仍显示未授权，请先在该处删除 Kiteline，再点击右侧按钮重新添加）", "\(ServerLang.ui(Delivery.accessibilityName))"),
                       action: accessibility ? nil : (L("打开系统设置"), {
                           let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                           _ = AXIsProcessTrustedWithOptions(options)
                           open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
                       }))
            permission("network", L("本地网络"), localNetwork != .denied,
                       L("用于让同一 Wi-Fi 下的手机连接此 Mac，以及连接局域网中的 Remote-SSH 主机。未授权时，局域网内的手机无法连接 Mac，远端主机将显示「No route to host」（经中继的远程访问不受影响）。"),
                       action: localNetwork != .denied ? nil : (L("打开系统设置"), { LocalNetwork.openSettings() }))
            permission("waveform", L("语音识别"), speech == "authorized",
                       L("将手机「按住说话」录制的语音转写为文字。"),
                       action: speech == "authorized" ? nil : (speech == "notDetermined" ? L("允许") : L("打开系统设置"), {
                           if speech == "notDetermined" {
                               Transcriber.requestIfNeeded { _ in speech = Transcriber.status }
                           } else {
                               open("x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition")
                           }
                       }))
            permission("bell.badge", L("通知"), notifications == "authorized",
                       L("Claude 请求确认或完成任务时，在 Mac 上显示提醒。"),
                       action: notifications == "authorized" ? nil : (L("打开系统设置"), {
                           open("x-apple.systempreferences:com.apple.Notifications-Settings.extension")
                       }))
        }
        .onAppear {
            refresh()
            LocalNetwork.check { localNetwork = $0 }   // 开着设置页时去系统设置里打开了，回来马上能看到
        }
        .onReceive(timer) { _ in refresh() }
    }

    private func refresh() {
        accessibility = AXIsProcessTrusted()
        speech = Transcriber.status
        localNetwork = LocalNetwork.status
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let value = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
                ? "authorized" : "denied"
            DispatchQueue.main.async { notifications = value }
        }
    }

    private func open(_ link: String) {
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }

    private func permission(_ symbol: String, _ title: String, _ granted: Bool, _ detail: String,
                            action: (String, () -> Void)?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.app(size: 18)).frame(width: 30, height: 30)
                .foregroundStyle(granted ? Color.green : Color.tarsOrange)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title).font(.app(size: 13, weight: .semibold))
                    Text(granted ? "已授权" : "未授权")
                        .font(.app(size: 10.5, weight: .medium))
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill((granted ? Color.green : Color.tarsOrange).opacity(0.18)))
                        .foregroundStyle(granted ? Color.green : Color.tarsOrange)
                }
                Text(detail).font(.app(size: 11.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if let action = action {
                Button(action.0, action: action.1).tarsButton(prominent: true).controlSize(.small)
            }
        }
        .tarsCard()
    }
}

// MARK: - 关于

/// 实验性功能（12-05 反馈：正式版先不上线的放这里，打开了才有入口；第一个是工单）
struct LabsPane: KLView {
    @State private var deskOn = Desk.shared.enabled

    var klBody: some View {
        Form {
            Section {
                deskCard
            } footer: {
                Text("实验性功能还在打磨，可能随版本调整。关闭工单后各端隐藏入口，客服停止自动回复。")
                    .foregroundStyle(.secondary)
            }
        }
        .klFormStyleGrouped()
        .frame(width: SettingsWindowController.width, height: 720)
    }

    /// 同「插件」「设备」的行：左边图标块，标题旁边一个问号打开使用说明（12-06 反馈：别单放一个「使用说明」按钮），右边开关；
    /// 开着时下面一行说入口在哪，带「打开工单」
    private var deskCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "tray.full.fill")
                    .font(.app(size: 14))
                    .foregroundStyle(deskOn ? Color.accentColor : Color.secondary)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 8).fill(deskOn ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06)))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Text("工单").font(.app(size: 13, weight: .semibold))
                        LabsHelpButton(tip: L("工单使用说明")) { DeskGuideWindowController.shared.show() }
                    }
                    Text("接入企业微信智能机器人或飞书自建应用，AI 客服在群聊和私聊里接待提问人，确认是系统问题时提交工单，并自动开会话处理。")
                        .font(.app(size: 11.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                Toggle("启用工单", isOn: Binding(get: { deskOn }, set: { on in
                    withAnimation(.klSnappy) { deskOn = on }
                    Desk.shared.setEnabled(on)
                    // 打开时弹使用引导（12-06 起；引导左下角勾了「不再提示」就不弹）
                    if on { DeskGuideWindowController.showIfWanted() }
                }))
                .labelsHidden()
                .toggleStyle(.switch)
            }
            if deskOn {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").font(.app(size: 11)).foregroundStyle(.green)
                    Text("已启用：侧边栏出现「工单」入口，手机上同步显示")
                        .font(.app(size: 11.5)).foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    Button("打开工单") { DeskWindowController.shared.show() }
                        .controlSize(.small)
                }
                .padding(.leading, 40).padding(.top, 10)
                .transition(.opacity)
            }
        }
        .padding(.vertical, 6)
    }
}

/// 标题旁边的小问号：悬停变深，点了打开说明
struct LabsHelpButton: View {
    let tip: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "questionmark.circle")
                .font(.app(size: 12.5))
                .foregroundStyle(hovering ? Color.primary : Color.secondary)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(tip)
        .accessibilityLabel(Text(tip))
    }
}

struct AboutPane: KLView {
    var klBody: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 110, height: 110)
                .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
            Text("Kiteline").font(.app(size: 26, weight: .bold, design: .rounded))
            Text("随时随地与 Claude Code 协作").foregroundStyle(.secondary)
            Text("版本 \(AppVersion.app) · 观察器 \(AppVersion.watcherScriptVersion)")
                .font(.app(size: 11.5)).foregroundStyle(.tertiary)
            HStack {
                // 在 App 里打开（时间轴，和手机同一个页面）；不再用浏览器打开本机网页
                Button("更新记录") { ChangelogWindowController.shared.show() }
                Button("打开数据目录") { NSWorkspace.shared.open(AppConfig.directoryURL) }
                Button("打开配置文件") { AppState.shared.openConfigFile() }
                Button("复制诊断信息") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(AppState.shared.diagnostics(), forType: .string)
                }
            }
            .tarsButton()
            .controlSize(.small)
            .padding(.top, 6)
            // 隐私政策 / 使用条款 / 支持：页面在 relay/site/，用 relay/site.sh 发布到中继域名下
            HStack(spacing: 16) {
                Link("隐私政策", destination: Lang.site("privacy"))
                Link("使用条款", destination: Lang.site("terms"))
                Link("支持与反馈", destination: Lang.site("support"))
                Link("在 GitHub 点星", destination: URL(string: "https://github.com/hon6/kiteline")!)
                Button("开源许可") { LicensesWindowController.shared.show() }
            }
            .font(.app(size: 12))
        }
        .padding(20)   // 设置各页四边一样 20
        .frame(width: 520, height: 390)
    }
}
