import SwiftUI
import UniformTypeIdentifiers

// 工单模式的界面（12-03 第二版，设计稿 docs/design/ticket-mode-ui-v2.html；布局照设计稿，配色、按钮、标签、头像一律用主程序的规范）：
//   对话：要你处理 / 正在接待 / 刚打开窗口 / 今天 / 更早；提问人在左、客服（AI 和团队插话）在右；底下实时显示客服在做什么
//   工单：状态、问题、项目、提问人、处理进度、测试、更新一张表；多选「已发版，标记完成」，客服经原渠道告知提问人
//   客服设置：左边分节导航、右边分组表单（只在宽屏：Mac、iPad 横屏）
// 宽屏（≥ 860）是电脑那套三栏；窄屏（iPhone、iPad 竖屏）是一层层推进去。
// 配色不另起一套（12-03）：强调色 = 主题色（Theme.claude，跟「外观」里选的主题和 VS Code 配色方案走），
// 侧栏底、分隔线、选中行同主程序新版界面（SideColumnShade / SidebarRowHighlight），按钮 = KiteButtonStyle，标签 = CardTag 那种淡底，
// 开关、勾、发送键 = 主按钮色（Theme.wechatGreen），头像 = 淡强调色底 + 强调色字（Theme.iconTile）。
// 数据见 Model/Desk.swift；电脑端接口 /api/desk/*（Sources/Desk.swift、desktop/kiteline/desk.py）。

enum DeskStyle {
    /// 列表行的字（12-05 反馈：工单页的会话列表、工单列表字偏小，要和整个 App 一致）：iPhone / iPad 照会话列表行（SessionRow）
    /// 标题 16.5 粗、摘要 14、时间和小字 12、头像 38；Mac 保持文字档位（Mac 那边会话列表本来就是这一档）
    static var listTitle: Font {
        #if os(iOS)
        .app(size: 16.5, weight: .semibold)
        #else
        .ui(.subheadline).weight(.semibold)
        #endif
    }
    static var listText: Font {
        #if os(iOS)
        .app(size: 14)
        #else
        .ui(.caption)
        #endif
    }
    static var listSmall: Font {
        #if os(iOS)
        .app(size: 12)
        #else
        .ui(.caption2)
        #endif
    }
    static var listAvatar: CGFloat {
        #if os(iOS)
        38
        #else
        34
        #endif
    }
    static var brand: Color { Theme.claude }
    /// 选中、强调的淡底和描边（同主程序选中行：主题色 14% 底 + 32% 描边）
    static var soft: Color { Theme.claude.opacity(0.14) }
    static var line: Color { Theme.claude.opacity(0.32) }
    /// 工作中、已连接、测试通过：主程序「在忙」那个绿
    static var ok: Color { Theme.added }
    static var gray: Color { Color.secondary.opacity(0.75) }
    static var card: Color { Theme.card }
    /// 开关、勾、发送键：主按钮色
    static var action: Color { Theme.wechatGreen }
    /// 侧边几栏（对话列表、右栏、设置导航、顶栏）的底：同主程序新版界面的侧栏
    static var side: Color {
        #if os(macOS)
        Look.shared.scheme?.sideBarColor ?? Theme.dynamic(light: 0xF4F4F4, dark: 0x222222)
        #else
        Theme.dynamic(light: 0xF7F7F8, dark: 0x1A1A1C)
        #endif
    }
    static var panel: Color { side }
    /// 中间对话区的底：同会话页
    static var content: Color { Theme.chatBackground }
    /// 输入框、页签槽、搜索框的底（同主程序侧栏搜索框）
    static var field: Color { Color.primary.opacity(0.055) }
    static var raised: Color { Color.primary.opacity(0.1) }
    /// 分隔线：同主程序分栏线（配色方案的 border）
    static var hair: Color { Look.shared.scheme?.borderColor ?? Color.primary.opacity(0.1) }
    static var hair2: Color { Color.primary.opacity(0.18) }
    /// 列表选中行 / 悬停（选了配色方案用方案的，选中没有描边）
    static var selFill: Color { Look.shared.scheme?.listActiveColor ?? soft }
    static var selLine: Color { Look.shared.scheme == nil ? line : .clear }
    static var hover: Color { Look.shared.scheme?.listHoverColor ?? Color.primary.opacity(0.05) }
    /// 输入框底（同会话页输入框）
    static var surface: Color {
        #if os(macOS)
        MacPalette.surface
        #else
        Theme.field
        #endif
    }
    /// 框、行、按钮的圆角（同 SideMetric.radius / KiteMetric.radius）
    static let radius: CGFloat = 6
    /// 宽屏的分界：窄于这个就是手机那套
    static let wideWidth: CGFloat = 860
    /// iPhone（不是 iPad、电脑）
    static var phone: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }
    /// 对话页右栏（工单 / 提问人）要的最小宽度：列表 300 + 对话至少 420 + 右栏 336
    static let sideWidth: CGFloat = 1060

    static func time(_ ms: Double) -> String {
        guard ms > 0 else { return "" }
        let date = Date(timeIntervalSince1970: ms / 1000)
        let formatter = DateFormatter()
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : L("M月d日 HH:mm")
        return formatter.string(from: date)
    }

    /// 「客服在做什么」去掉末尾的省略号（后面跟着会跳的三个点）
    static func workingText(_ text: String) -> String {
        var value = text.trimmingCharacters(in: .whitespaces)
        while value.hasSuffix("…") || value.hasSuffix(".") { value.removeLast() }
        return value
    }
}

/// 分栏线（同主程序：1 点、配色方案的 border）
struct DeskRule: View {
    var vertical = false
    var body: some View {
        if vertical { Rectangle().fill(DeskStyle.hair).frame(width: 1) } else { Rectangle().fill(DeskStyle.hair).frame(height: 1) }
    }
}

/// 列表行的选中 / 悬停底（同 SidebarRowHighlight：主题色淡底 + 细描边；配色方案下用方案的选中色）
struct DeskRowLook: KLViewModifier {
    let selected: Bool
    var radius: CGFloat = DeskStyle.radius
    @State private var hovering = false

    func klBody(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(selected ? DeskStyle.selFill : (hovering ? DeskStyle.hover : Color.clear), in: shape)
            .overlay { if selected { shape.hairlineBorder(DeskStyle.selLine, width: 1) } }
            .contentShape(shape)
            #if os(macOS)
            .onHover { hovering = $0 }
            #endif
    }
}

extension View {
    func deskRow(selected: Bool, radius: CGFloat = DeskStyle.radius) -> some View { modifier(DeskRowLook(selected: selected, radius: radius)) }
}

/// 打开工单页里的某张工单 / 某条对话（宽屏在右栏换内容，窄屏推进去）；标记已完成（宽屏是浮在右下的卡片，窄屏是半屏面板）
struct DeskNav {
    var ticket: (String) -> Void = { _ in }
    var conv: (String) -> Void = { _ in }
    var complete: ([String]) -> Void = { _ in }
    /// 宽屏对话页「并排查看」
    var sideBySide: (() -> Void)? = nil
    /// 宽屏：切到客服设置
    var settings: (() -> Void)? = nil
}

private struct DeskNavKey: EnvironmentKey { static let defaultValue = DeskNav() }

extension EnvironmentValues {
    var deskNav: DeskNav {
        get { self[DeskNavKey.self] }
        set { self[DeskNavKey.self] = newValue }
    }
}

// MARK: - 工单页

struct DeskPage: KLView {
    @EnvModel private var model
    @Environment(\.openRoute) private var open
    /// Mac 工单窗口：标题栏铺进内容（高度 = 窗口量出来的标题栏，左边让出红黄绿钮）；0 = iPad，顶栏照常排
    var titlebar: CGFloat = 0
    /// 宽屏三页签：convs / tickets / settings
    @AppStorage("deskTab") private var tab = "convs"
    /// 宽屏：选中的对话、工单、并排接待
    @State private var convID: String?
    @State private var ticketID: String?
    @State private var sideBySide = false
    /// 标记已完成：宽屏浮在右下（操作栏上方），窄屏半屏面板
    @State private var completing: [String]?
    @State private var sheetCompleting: [String]?
    #if KITELINE_MAC
    /// 工单页所在的窗口（切走对话页时清它的键盘焦点）
    @State private var windowProbe = DeskWindowProbe.Holder()
    #endif

    var klBody: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= DeskStyle.wideWidth
            VStack(spacing: 0) {
                if wide {
                    DeskTopBar(tab: $tab, sideBySide: tab == "convs" && sideBySide, titlebar: titlebar) {
                        withAnimation(.klSnappy) { sideBySide = false }
                    }
                } else {
                    narrowHeader
                }
                if !model.desk.online && model.desk.loaded { offlineBar.padding(.top, wide ? 8 : 0) }
                if wide { wideBody(geo.size.width) } else { narrowBody }
            }
            .overlay(alignment: .bottomTrailing) {
                if wide, let ids = completing {
                    DeskCompletePanel(ids: ids, floating: true) { done in
                        withAnimation(.klSnappy) { completing = nil }
                        if done { NotificationCenter.default.post(name: DeskCompletePanel.finished, object: nil) }
                    }
                    .frame(width: 400)
                    .padding(.trailing, 26).padding(.bottom, 76)
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .bottomTrailing)))
                    .id(ids.joined(separator: ","))
                }
            }
            .environment(\.deskNav, DeskNav(
                ticket: { id in
                    if wide { ticketID = id; if tab == "settings" { tab = "tickets" } } else { open(.deskTicket(id)) }
                },
                conv: { id in
                    if wide { convID = id; sideBySide = false; tab = "convs" } else { open(.deskConv(id)) }
                },
                complete: { ids in
                    if wide { withAnimation(.klSnappy) { completing = ids } } else { sheetCompleting = ids }
                },
                sideBySide: wide ? { withAnimation(.klSnappy) { sideBySide = true } } : nil,
                settings: wide ? { withAnimation(.klSnappy) { tab = "settings" } } : nil))
        }
        .background(DeskStyle.content)
        .klOnChange(of: tab) { _, _ in completing = nil }
        .sheet(isPresented: Binding(get: { sheetCompleting != nil }, set: { if !$0 { sheetCompleting = nil } })) {
            DeskCompletePanel(ids: sheetCompleting ?? [], floating: false) { done in
                sheetCompleting = nil
                if done { NotificationCenter.default.post(name: DeskCompletePanel.finished, object: nil) }
            }
        }
        .onAppear { model.desk.watchers += 1 }
        .onDisappear { model.desk.watchers = max(0, model.desk.watchers - 1) }
        .task { await model.desk.refresh(model.api) }
    }

    private var desk: DeskStore { model.desk }

    // MARK: 顶上

    private var narrowHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            #if os(iOS) && !KITELINE_MAC
            if UIDevice.current.userInterfaceIdiom == .phone {
                // iPhone 底部 Tab 栏里：和会话、项目、待办收藏页一样的顶栏——左边头像（点了拉出「我」）+ 大标题，高 44（12-09）
                HStack(spacing: 10) {
                    TabTitle(title: L("工单"))
                    Spacer(minLength: 0)
                    DeskStatusLine(compact: true)
                }
                .frame(height: 44)
                .environment(\.coveredByPush, false)
            } else {
                deskTitleRow
            }
            #else
            deskTitleRow
            #endif
            #if KITELINE_MAC
            DeskSegment(tab: $tab, showSettings: false)
            #else
            // 同「待办收藏」等页的液态分段（12-05 反馈：按其他页面的页签统一，原来的太小）
            LiquidSegment(items: [.init(key: "convs", title: L("对话"), badge: model.desk.state.convs.filter { !$0.attention.isEmpty }.count),
                                  .init(key: "tickets", title: L("工单"), badge: model.desk.state.tickets.filter { $0.status == "review" || $0.needsYou }.count)],
                          selection: Binding(get: { tab == "settings" ? "convs" : tab }, set: { tab = $0 }))
            #endif
        }
        .padding(.horizontal, 16).padding(.top, iPhoneTabTitle ? 0 : 6).padding(.bottom, 8)
    }

    private var iPhoneTabTitle: Bool {
        #if os(iOS) && !KITELINE_MAC
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }

    private var deskTitleRow: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("工单").font(.ui(.title).weight(.bold))
            Spacer()
            DeskStatusLine(compact: true)
        }
    }

    private var offlineBar: some View {
        HStack(spacing: 8) {
            Circle().strokeBorder(DeskStyle.gray, lineWidth: 1.5).frame(width: 9, height: 9)
            Text("客服不在线：值守电脑离线，新消息暂不受理。下面是上次的记录。")
                .font(.ui(.caption)).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: DeskStyle.radius, style: .continuous))
        .padding(.horizontal, 12).padding(.bottom, 8)
    }

    // MARK: 窄屏

    @ViewBuilder
    private var narrowBody: some View {
        if !desk.loaded && desk.state.convs.isEmpty && desk.state.tickets.isEmpty {
            SkeletonShape(style: .list(5)).padding(.horizontal, 12)
            Spacer()
        } else if tab == "tickets" {
            DeskTicketList()
        } else {
            DeskConvList(selected: nil, strip: true) { open(.deskConv($0)) }
        }
    }

    // MARK: 宽屏

    @ViewBuilder
    private func wideBody(_ width: CGFloat) -> some View {
        // 对话页切到「工单」「客服设置」时只藏起来、不拆掉：拆了再建，带图片、长回复的对话（懒加载列表 + 默认停在底部）
        // 在切换动画里会算错滚动位置，切回来整片空白（12-06 反馈：「tab切换后，聊天记录没了」）；留着还能保住看到哪、没发的草稿
        let onConvs = tab != "tickets" && tab != "settings"
        ZStack {
            #if KITELINE_MAC
            DeskWindowProbe(probe: windowProbe).frame(width: 0, height: 0)
            #endif
            convsBody(width)
                .opacity(onConvs ? 1 : 0)
                .allowsHitTesting(onConvs)
                .accessibilityHidden(!onConvs)
            if tab == "tickets" {
                HStack(spacing: 0) {
                    DeskTicketTable(selected: $ticketID)
                    if let id = ticketID, desk.state.ticket(id) != nil {
                        DeskRule(vertical: true)
                        DeskTicketDetail(id: id, panel: true) { ticketID = nil }
                            .frame(width: 340)
                            .background(DeskStyle.side)
                    }
                }
                .background(DeskStyle.content)
            } else if tab == "settings" {
                DeskSettingsView().background(DeskStyle.content)
            }
        }
        .klOnChange(of: onConvs) { _, on in
            // 藏起来的输入框别还占着键盘焦点：不然在工单页敲字、回车会发进看不见的对话里
            if !on { dropFocus() }
        }
    }

    private func dropFocus() {
        #if KITELINE_MAC
        // 用工单页自己所在的窗口（不是当前激活的那个：工单窗口在后台、或焦点在别的窗口时 keyWindow 不是它）
        if let window = windowProbe.window, window.firstResponder is NSView { window.makeFirstResponder(nil) }
        #else
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }

    @ViewBuilder
    private func convsBody(_ width: CGFloat) -> some View {
        if sideBySide {
            DeskSideBySide()
        } else {
            HStack(spacing: 0) {
                DeskConvList(selected: currentConv, strip: false, sideBySide: { withAnimation(.klSnappy) { sideBySide = true } }) { convID = $0 }
                    .frame(width: 300)
                    .background(DeskStyle.side)
                DeskRule(vertical: true)
                if let id = currentConv {
                    DeskConvView(id: id, header: true).id(id)
                    // 右栏（工单 / 提问人）只在够宽时放：iPad 竖屏放不下三栏，工单从对话「···」里看
                    if width >= DeskStyle.sideWidth, let conv = desk.state.conv(id) {
                        DeskRule(vertical: true)
                        DeskConvSide(conv: conv).frame(width: 336)
                    }
                } else {
                    DeskEmpty(title: L("还没有人联系客服"), detail: L("有人在企业微信、飞书里找机器人时，对话会出现在这里。")).frame(maxWidth: .infinity)
                }
            }
        }
    }

    /// 宽屏默认选中最上面那条（要你处理的排最前）
    private var currentConv: String? {
        if let convID, desk.state.conv(convID) != nil { return convID }
        return desk.state.convs.first { !$0.attention.isEmpty }?.id ?? desk.state.convs.first?.id
    }
}

/// 宽屏顶栏：左「工单」、正中三个页签（带件数）、右边状态胶囊（点开看渠道、工作时间、值守电脑）+ 各渠道小图标。
/// 并排接待时标题是「工单 · 并排接待」，右边多「返回列表」。Mac 上它就是窗口标题栏（空白处拖得动窗口）
struct DeskTopBar: KLView {
    @EnvModel private var model
    @Binding var tab: String
    let sideBySide: Bool
    var titlebar: CGFloat = 0
    let back: () -> Void

    var klBody: some View {
        let desk = model.desk
        ZStack {
            HStack(spacing: 10) {
                Text(sideBySide ? L("工单 · 并排接待") : L("工单")).font(.ui(.subheadline).weight(.semibold)).lineLimit(1)
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle()).panelDragArea()
                if sideBySide {
                    Text(desk.justOpened.isEmpty ? L("正在接待 %lld", desk.receiving.count)
                         : L("正在接待 %lld · 刚打开窗口 %lld", desk.receiving.count, desk.justOpened.count))
                        .font(.ui(.footnote)).foregroundStyle(.secondary).lineLimit(1)
                    Button(L("返回列表"), action: back).deskKite().keyboardShortcut(.cancelAction)
                }
                DeskStatusCapsule(openSettings: { withAnimation(.klSnappy) { tab = "settings" } })
                DeskChannelIcons()
                #if os(macOS)
                #if KITELINE_MAC
                if titlebar > 0 { DeskHelpButton() }
                #endif
                if titlebar > 0 { DeskPinButton() }
                #endif
            }
            DeskSegment(tab: $tab, showSettings: true).frame(width: 300)
        }
        .padding(.leading, titlebar > 0 ? 80 : 14).padding(.trailing, 12)
        .frame(height: max(44, titlebar))
        .background(DeskStyle.side)
        .overlay(alignment: .bottom) { DeskRule() }
    }
}

#if KITELINE_MAC
/// 记下自己所在的 NSWindow（弱引用）
struct DeskWindowProbe: NSViewRepresentable {
    final class Holder { weak var window: NSWindow? }
    let probe: Holder

    final class Probe: NSView {
        var holder: Holder?
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); holder?.window = window }
    }

    func makeNSView(context: Context) -> Probe { let view = Probe(); view.holder = probe; return view }
    func updateNSView(_ view: Probe, context: Context) { view.holder = probe; if let window = view.window { probe.window = window } }
}

/// 工单窗口右上角图钉左边的「?」：随时再打开工单使用说明（12-06 反馈：「引导教程在窗口上面放个问号，方便用户查看」）
struct DeskHelpButton: View {
    var body: some View {
        Button { KitelineKit.openDeskGuide() } label: {
            Image(systemName: "questionmark.circle")
                .font(.app(size: 13, weight: .semibold))
                .foregroundStyle(Color.secondary)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L("工单使用说明"))
        .accessibilityLabel(Text("工单使用说明"))
    }
}
#endif

#if os(macOS)
/// 电脑上工单窗口右上角的图钉：置顶后浮在其他窗口上面（12-03 反馈：方便盯着工单、同时在别的窗口干活）。
/// 记在 kiteline.deskPinned，窗口打开时按它恢复（DeskWindowController）
public struct DeskPinButton: View {
    @AppStorage(DeskPinButton.key) private var pinned = false
    public static let key = "kiteline.deskPinned"
    public init() {}

    public var body: some View {
        Button {
            pinned.toggle()
            DeskPinButton.apply(pinned, to: NSApp.keyWindow)
        } label: {
            Image(systemName: pinned ? "pin.fill" : "pin")
                .font(.app(size: 12, weight: .semibold))
                .rotationEffect(.degrees(pinned ? 0 : 45))
                .foregroundStyle(pinned ? DeskStyle.brand : Color.secondary)
                .frame(width: 28, height: 28)
                .background(pinned ? DeskStyle.brand.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(pinned ? L("取消置顶") : L("置顶：浮在其他窗口上面"))
        .accessibilityLabel(Text(pinned ? "取消置顶" : "置顶"))
    }

    public static func apply(_ pinned: Bool, to window: NSWindow?) {
        window?.level = pinned ? .floating : .normal
        // 置顶时切到别的桌面（全屏应用）也跟着
        if pinned { window?.collectionBehavior.insert(.fullScreenAuxiliary) } else { window?.collectionBehavior.remove(.fullScreenAuxiliary) }
    }
}
#endif

/// 对话 / 工单 / 客服设置：页签槽（同主程序搜索框的淡底）+ 选中那格用主程序选中行的样子；数字是要你处理的件数（主题色角标）
struct DeskSegment: KLView {
    @EnvModel private var model
    @Binding var tab: String
    let showSettings: Bool

    var klBody: some View {
        DeskTabs(items: items, selection: Binding(get: { !showSettings && tab == "settings" ? "convs" : tab }, set: { tab = $0 }))
    }

    private var items: [DeskTabs.Item] {
        let desk = model.desk
        var items = [DeskTabs.Item(id: "convs", title: L("对话"), badge: desk.state.convs.filter { !$0.attention.isEmpty }.count),
                     DeskTabs.Item(id: "tickets", title: L("工单"), badge: desk.state.tickets.filter { $0.status == "review" || $0.needsYou }.count)]
        if showSettings { items.append(DeskTabs.Item(id: "settings", title: L("客服设置"))) }
        return items
    }
}

/// 一排页签（顶栏、右栏「工单 / 提问人」共用）
struct DeskTabs: View {
    struct Item: Identifiable {
        let id: String
        let title: String
        var badge = 0
    }

    let items: [Item]
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                let on = selection == item.id
                Button { withAnimation(.klSnappy) { selection = item.id } } label: {
                    HStack(spacing: 6) {
                        Text(item.title).lineLimit(1).minimumScaleFactor(0.8)
                        if item.badge > 0 { KiteBadge(item.badge) }
                    }
                    .font(.ui(.footnote).weight(on ? .semibold : .regular))
                    .foregroundStyle(on ? .primary : .secondary)
                    .frame(maxWidth: .infinity).frame(height: 24)
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: DeskStyle.radius - 1, style: .continuous).fill(DeskStyle.selFill)
                                .overlay(RoundedRectangle(cornerRadius: DeskStyle.radius - 1, style: .continuous).hairlineBorder(DeskStyle.selLine, width: 1))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(item.title))
                .accessibilityValue(Text(item.badge > 0 ? "\(item.badge)" : ""))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(DeskStyle.field, in: RoundedRectangle(cornerRadius: DeskStyle.radius + 1, style: .continuous))
    }
}

/// 顶栏右边的状态胶囊「● 工作中 · 09:00–18:00 ｜ 值守 这台电脑」，点开看各渠道连接、工作时间、值守电脑，能跳客服设置
struct DeskStatusCapsule: KLView {
    @EnvModel private var model
    let openSettings: () -> Void
    @State private var showing = false

    var klBody: some View {
        let desk = model.desk
        Button { showing.toggle() } label: {
            HStack(spacing: 7) {
                DeskPhaseDot(phase: desk.phase(), size: 7)
                Text(DeskStatusLine.text(desk, short: true)).fontWeight(.semibold).foregroundStyle(.primary)
                if desk.online, desk.phase() == "working", !desk.state.hours.span.isEmpty {
                    Text(desk.state.hours.span).foregroundStyle(.secondary)
                }
                if desk.online, let host = DeskStatusLine.hostText(desk) {
                    Rectangle().fill(DeskStyle.hair2).frame(width: 1, height: 12)
                    Text(L("值守 %@", host)).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.down").font(.app(size: 8.5, weight: .bold)).foregroundStyle(.tertiary)
            }
            .font(.ui(.caption)).lineLimit(1)
            .kiteLook()
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showing, arrowEdge: .bottom) { detail.frame(width: 300) }
        .accessibilityLabel(Text(DeskStatusLine.text(desk, short: false)))
    }

    private var detail: some View {
        let desk = model.desk
        let state = desk.state
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                DeskPhaseDot(phase: desk.phase(), size: 8)
                Text(DeskStatusLine.text(desk, short: false)).font(.ui(.subheadline).weight(.semibold))
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(state.channels) { channel in
                    HStack(spacing: 8) {
                        DeskChannelTile(kind: channel.kind, size: 22)
                        Text(channel.name.isEmpty ? channel.kindName : channel.name).font(.ui(.footnote)).lineLimit(1)
                        Spacer(minLength: 6)
                        Text(DeskChannelIcons.statusText(channel)).font(.ui(.caption))
                            .foregroundStyle(channel.status == "online" ? DeskStyle.ok : channel.status == "error" ? DeskStyle.brand : Color.secondary)
                    }
                }
                if state.channels.isEmpty {
                    Text("还没接入渠道").font(.ui(.footnote)).foregroundStyle(.secondary)
                }
            }
            DeskRule()
            DeskKV(rows: [(L("工作时间"), state.hours.span.isEmpty ? L("全天受理") : state.hours.span),
                          (L("值守电脑"), DeskStatusLine.hostText(desk) ?? "—")])
            Button(L("客服设置")) { showing = false; openSettings() }.deskKite(expand: true)
        }
        .padding(DialogMetric.pad)
    }
}

/// 顶栏最右边每个渠道一个小方块（企 / 飞），右下角连接状态点
struct DeskChannelIcons: KLView {
    @EnvModel private var model

    var klBody: some View {
        HStack(spacing: 5) {
            ForEach(model.desk.state.channels) { channel in
                DeskChannelTile(kind: channel.kind, size: 20)
                    .overlay(alignment: .bottomTrailing) {
                        Circle().fill(channel.status == "online" ? DeskStyle.ok : channel.status == "error" ? DeskStyle.brand : DeskStyle.gray)
                            .frame(width: 6, height: 6)
                            .overlay(Circle().strokeBorder(DeskStyle.side, lineWidth: 1.5))
                            .offset(x: 2, y: 2)
                    }
                    .help((channel.name.isEmpty ? channel.kindName : channel.name) + " · " + Self.statusText(channel))
            }
        }
    }

    static func statusText(_ channel: DeskChannel) -> String {
        switch channel.status {
        case "online": return L("已连接")
        case "connecting": return channel.error.isEmpty ? L("正在连接") : L("正在重连")
        case "error": return L("连接出错")
        default: return L("未连接")
        }
    }
}

/// 渠道小方块：「企」「飞」（主程序的图标双色：淡强调色底 + 强调色字）
struct DeskChannelTile: View {
    let kind: String
    var size: CGFloat = 20

    var body: some View {
        Text(String(DeskChannel.shortName(kind).prefix(1)))
            .font(.appFixed(size: size * 0.48, weight: .semibold))
            .foregroundStyle(Theme.claude)
            .frame(width: size, height: size)
            .background(Theme.iconTile, in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
    }
}

/// 「● 工作中 · 09:00–18:00」：绿 = 工作中，灰 = 休息中，灰色空心 = 值守电脑离线
struct DeskStatusLine: KLView {
    @EnvModel private var model
    let compact: Bool

    var klBody: some View {
        let state = model.desk.state
        HStack(spacing: 6) {
            DeskPhaseDot(phase: model.desk.phase(), size: 7)
            Text(Self.text(model.desk, short: false)).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
            if !compact, !state.channels.isEmpty {
                Text(state.channels.map { $0.name.isEmpty ? $0.kindName : $0.name }.joined(separator: " · "))
                    .font(.ui(.caption)).foregroundStyle(.tertiary).lineLimit(1)
            }
        }
    }

    /// short = 不带工作时间（顶栏胶囊里时间另写）
    @MainActor static func text(_ desk: DeskStore, short: Bool) -> String {
        let state = desk.state
        if !desk.online { return L("客服不在线") }
        if !state.enabled { return L("未启用") }
        if !state.running { return L("未运行") }
        if desk.phase() == "working" { return state.hours.span.isEmpty || short ? L("工作中") : L("工作中 · %@", state.hours.span) }
        return L("休息中")
    }

    /// 值守电脑：Mac 工单窗口里本机是「这台电脑」，手机上是电脑名；Remote-SSH 值守是那台的名字
    @MainActor static func hostText(_ desk: DeskStore) -> String? {
        let state = desk.state
        if state.hostLocal {
            #if KITELINE_MAC
            return L("这台电脑")
            #else
            return state.hostName.isEmpty ? nil : state.hostName
            #endif
        }
        return state.hostName.isEmpty ? nil : state.hostName
    }
}

struct DeskPhaseDot: View {
    let phase: String
    var size: CGFloat = 7

    var body: some View {
        switch phase {
        case "offline": Circle().strokeBorder(DeskStyle.gray, lineWidth: 1.5).frame(width: size, height: size)
        case "working": Circle().fill(DeskStyle.ok).frame(width: size, height: size)
        default: Circle().fill(DeskStyle.gray).frame(width: size, height: size)
        }
    }
}

struct DeskEmpty: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "tray").font(.app(size: 28, weight: .light)).foregroundStyle(Theme.claude)
                .frame(width: 56, height: 56).background(Theme.iconTile, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text(title).font(.ui(.headline)).padding(.top, 4)
            if !detail.isEmpty {
                Text(detail).font(.ui(.subheadline)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 头像、标签

/// 提问人头像（名字首字，主程序的淡强调色底）+ 右下角渠道小标 + 右上角状态点：绿 = 对话中，主题色 = 要你介入，灰 = 打开了窗口未发言
struct DeskAvatar: View {
    let conv: DeskConv
    var size: CGFloat = 32
    /// 右下角的渠道小标（企 / 飞）
    var badge = false
    var showDot = true
    /// 小标、状态点外圈的颜色 = 头像所在那块的底
    var ground: Color = DeskStyle.side

    var body: some View {
        Circle().fill(Theme.iconTile)
            .overlay(Text(conv.initial).font(.appFixed(size: size * 0.4, weight: .semibold)).foregroundStyle(Theme.claude))
            .frame(width: size, height: size)
            .overlay(alignment: .bottomTrailing) {
                if badge {
                    Text(String(DeskChannel.shortName(conv.kind).prefix(1)))
                        .font(.appFixed(size: 8, weight: .semibold)).foregroundStyle(.secondary)
                        .frame(width: 14, height: 14)
                        .background(ground, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).hairlineBorder(DeskStyle.hair2))
                        .offset(x: 3, y: 3)
                }
            }
            .overlay(alignment: .topTrailing) {
                if showDot, let color = dot {
                    Circle().fill(color).frame(width: 9, height: 9)
                        .overlay(Circle().strokeBorder(ground, lineWidth: 2))
                        .offset(x: 1, y: -1)
                }
            }
    }

    private var dot: Color? {
        if !conv.attention.isEmpty { return DeskStyle.brand }
        if conv.onlyOpened && conv.online { return DeskStyle.gray }
        if conv.online || conv.busy { return DeskStyle.ok }
        return nil
    }
}

/// 小标签（同主程序 CardTag：淡底、无描边）。plain 灰；soft / solid 主题色（solid 加粗）；ok 绿
struct DeskPill: View {
    enum Kind { case plain, solid, soft, ok }
    let text: String
    var kind: Kind = .plain
    var symbol: String? = nil

    var body: some View {
        let tint: Color? = kind == .plain ? nil : kind == .ok ? DeskStyle.ok : DeskStyle.brand
        HStack(spacing: 3) {
            if let symbol { Image(systemName: symbol).font(.app(size: 9.5, weight: .medium)) }
            Text(text).lineLimit(1)
        }
        .font(.app(size: 11, weight: kind == .solid ? .semibold : .regular))
        .foregroundStyle(tint ?? Color.secondary)
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background((tint ?? Color.primary).opacity(tint == nil ? 0.06 : 0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .fixedSize()
    }
}

/// 「客服回复中 ···」
struct DeskTyping: View {
    @State private var phase = 0.0

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(Color.secondary).frame(width: 4, height: 4)
                    .opacity(0.35 + 0.65 * max(0, sin((phase + Double(i) * 0.33) * .pi)))
            }
        }
        // 循环只挂在这三个点上（见 SkeletonShimmer：onAppear 里 withAnimation(.repeatForever) 会把同一刻别处的变化也套成永远循环）
        .animation(.linear(duration: 1.2).repeatForever(autoreverses: false), value: phase)
        .onAppear { phase = 1 }
    }
}

/// 工单状态的小标：待发版、要你介入主题色；处理中带会话进度（2/4 开发中）；已完成绿
struct DeskTicketPill: KLView {
    @EnvModel private var model
    let ticket: DeskTicket
    var withID = false
    /// 标题行：只写状态（处理中 / 待发版 / 等你确认……）
    var headline = false

    var klBody: some View {
        DeskPill(text: headline ? ticket.statusLabel : (withID ? ticket.id + " " : "") + label, kind: kind)
    }

    private var kind: DeskPill.Kind {
        if ticket.status == "review" { return .solid }
        if ticket.needsYou { return .soft }
        if ticket.status == "done" { return .ok }
        if ticket.status == "doing" { return headline || withID ? .soft : .plain }
        return .plain
    }

    private var label: String {
        if ticket.status == "review" { return L("处理完成 · 待发版") }
        if ticket.status == "doing", !ticket.needsYou, let stage = DeskTicketPill.stage(model, ticket) { return withID ? L("处理中 %@", stage) : stage }
        return ticket.statusLabel
    }

    /// 处理会话的进度「2/4 开发中」（会话在忙、等确认时电脑才给）
    @MainActor static func stage(_ model: AppModel, _ ticket: DeskTicket) -> String? {
        guard let key = ticket.session?.key, let session = model.sessions.first(where: { $0.key == key }),
              let stage = session.stage, stage.total > 0 else { return nil }
        return "\(stage.step)/\(stage.total) \(stage.label)"
    }

    /// 处理会话做到第几步（0…1）；拿不到阶段时 nil
    @MainActor static func fraction(_ model: AppModel, _ ticket: DeskTicket) -> Double? {
        if ticket.status == "review" || ticket.status == "done" { return 1 }
        guard ticket.status == "doing", let key = ticket.session?.key, let session = model.sessions.first(where: { $0.key == key }),
              let stage = session.stage, stage.total > 0 else { return nil }
        return min(1, max(0, Double(stage.step) / Double(stage.total)))
    }
}

/// 细进度条（3 高）：完成是绿，其余主题色
struct DeskProgressBar: View {
    let value: Double
    var done = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(done ? DeskStyle.ok : DeskStyle.brand).frame(width: max(3, geo.size.width * value))
            }
        }
        .frame(height: 3)
    }
}

/// 搜索框（同主程序侧栏搜索框：淡底、高 28、圆角 6）
struct DeskSearchField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.app(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
            TextField(placeholder, text: $text).textFieldStyle(.plain).font(.ui(.footnote))
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain).help(L("清除"))
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(DeskStyle.field, in: RoundedRectangle(cornerRadius: DeskStyle.radius, style: .continuous))
    }
}

// MARK: - 对话列表

struct DeskConvList: KLView {
    @EnvModel private var model
    let selected: String?
    /// 顶上一排在线的人（手机）
    let strip: Bool
    var sideBySide: (() -> Void)? = nil
    let pick: (String) -> Void
    @State private var query = ""
    /// 宽屏筛选：all / attention / group / private
    @State private var scope = "all"

    @ViewBuilder
    var klBody: some View {
        if strip {
            list
        } else {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    DeskSearchField(placeholder: L("搜索提问人、群名、内容"), text: $query)
                    filters
                }
                .padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 6)
                list
            }
        }
    }

    private var filters: some View {
        let convs = model.desk.state.convs
        return KiteHScroll {
            HStack(spacing: 6) {
                DeskFilterButton(title: L("全部"), selected: scope == "all") { scope = "all" }
                DeskFilterButton(title: L("要你处理"), count: convs.filter { !$0.attention.isEmpty }.count, selected: scope == "attention") { scope = scope == "attention" ? "all" : "attention" }
                DeskFilterButton(title: L("群聊"), selected: scope == "group") { scope = scope == "group" ? "all" : "group" }
                DeskFilterButton(title: L("私聊"), selected: scope == "private") { scope = scope == "private" ? "all" : "private" }
            }
            .padding(.trailing, 8)
        }
    }

    private var list: some View {
        let desk = model.desk
        let attention = desk.state.convs.filter { !$0.attention.isEmpty }
        let flagged = Set(attention.map(\.id))
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: strip ? 10 : 2) {
                // 手机上不再放顶上一排在线的人（12-05 反馈：不用显示上面的头像，一个人就一条对话，下面列表里已经有了）
                let filtered = { (list: [DeskConv]) in list.filter(matches) }
                section(L("要你处理"), filtered(attention))
                if scope != "attention" {
                    section(L("正在接待"), filtered(desk.receiving.filter { !flagged.contains($0.id) }), action: sideBySide.map { ($0, L("并排查看 ›")) })
                    section(L("刚打开窗口"), filtered(desk.justOpened))
                    section(L("今天"), filtered(desk.today.filter { !flagged.contains($0.id) }), counted: false)
                    section(L("更早"), filtered(desk.earlier.filter { !flagged.contains($0.id) }), counted: false)
                }
                if desk.state.convs.isEmpty && desk.loaded {
                    DeskEmpty(title: L("还没有人联系客服"), detail: L("有人在企业微信、飞书里找机器人时，对话会出现在这里。"))
                }
            }
            .padding(.horizontal, strip ? 12 : 8)
            .padding(.bottom, strip ? 110 : 12)
        }
        .tabBarScrollWatch()
    }

    private func matches(_ conv: DeskConv) -> Bool {
        if scope == "group" && !conv.group { return false }
        if scope == "private" && conv.group { return false }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        return conv.displayName.localizedCaseInsensitiveContains(q) || conv.lastText.localizedCaseInsensitiveContains(q)
            || conv.channelName.localizedCaseInsensitiveContains(q) || conv.chat.localizedCaseInsensitiveContains(q)
            || conv.tickets.contains { $0.localizedCaseInsensitiveContains(q) }
    }

    @ViewBuilder
    private func section(_ title: String, _ list: [DeskConv], counted: Bool = true, action: ((() -> Void), String)? = nil) -> some View {
        if !list.isEmpty {
            HStack {
                Text(counted ? "\(title) · \(list.count)" : title).font(.ui(.caption).weight(.semibold)).foregroundStyle(.tertiary)
                Spacer()
                if let action {
                    Button(action.1, action: action.0).buttonStyle(.plain).font(.ui(.caption)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, strip ? 4 : 8).padding(.top, strip ? 4 : 12).padding(.bottom, strip ? 0 : 4)
            ForEach(list) { conv in
                Button { pick(conv.id) } label: { DeskConvRow(conv: conv, card: strip, on: conv.id == selected) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(conv.displayName))
                    .accessibilityValue(Text(conv.lastText))
                    // 同一个人会从「刚打开窗口」挪到「正在接待」：几段 ForEach 在同一个 LazyVStack 里，同一个 id 换段后懒加载列表会留着旧那行不重画
                    // （Mac 实测：说过话了还显示「还未发言」、换了选中还亮着）。带上段名当身份，换段就是新的一行
                    .id(title + "|" + conv.id)
            }
        }
    }
}

/// 一位提问人一行（宽屏是列表行，手机是卡片）：头像（渠道小标 + 状态点）、名字、时间、预览（客服正在做什么时是那一句）、项目和工单标签
struct DeskConvRow: KLView {
    @EnvModel private var model
    let conv: DeskConv
    let card: Bool
    let on: Bool

    var klBody: some View {
        HStack(alignment: .top, spacing: 10) {
            DeskAvatar(conv: conv, size: DeskStyle.listAvatar, badge: true, ground: card ? DeskStyle.card : DeskStyle.side)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(conv.displayName).font(DeskStyle.listTitle).lineLimit(1)
                    Text(conv.group ? L("群聊") : L("私聊")).font(DeskStyle.listSmall).foregroundStyle(.tertiary).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(DeskStyle.time(conv.latest)).font(DeskStyle.listSmall).foregroundStyle(.tertiary)
                }
                HStack(spacing: 6) {
                    preview
                    Spacer(minLength: 0)
                    if conv.unread > 0 { KiteBadge(conv.unread) }
                }
                tags
            }
        }
        .padding(card ? 11 : 8)
        .background {
            if card {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(on ? DeskStyle.soft : DeskStyle.card)
            }
        }
        .modifier(CardOrRow(card: card, on: on))
        // 要你处理只靠标签说明，左边不加竖条（12-03 反馈：选中的左侧不要单边加粗）
        .contentShape(Rectangle())
    }

    private struct CardOrRow: ViewModifier {
        let card: Bool
        let on: Bool
        @ViewBuilder
        func body(content: Content) -> some View {
            if card { content } else { content.deskRow(selected: on) }
        }
    }

    @ViewBuilder
    private var preview: some View {
        if !conv.working.isEmpty || conv.busy {
            HStack(spacing: 5) {
                Text(conv.working.isEmpty ? L("客服回复中") : DeskStyle.workingText(conv.working)).lineLimit(1)
                DeskTyping()
            }
            .font(DeskStyle.listText).foregroundStyle(DeskStyle.brand)
        } else {
            Text(subtitle).font(DeskStyle.listText).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private var subtitle: String {
        if !conv.attention.isEmpty, !conv.attentionNote.isEmpty {
            let shown = DeskConvView.attentionTitle(conv.attention, note: conv.attentionNote)
            return shown.title + L("：") + shown.note
        }
        if conv.onlyOpened { return L("打开了对话窗口，还未发言") }
        if conv.lastText.isEmpty { return conv.placeLine }
        return (conv.lastRole == "user" ? "" : L("客服：")) + conv.lastText
    }

    @ViewBuilder
    private var tags: some View {
        // 列表行不列工单（12-06 反馈：「这里不需要展示工单，否则后期工单越来越多，展示不下」）：只留项目、要你处理；工单在右栏「工单」页签 / 对话页的工单列表里看
        let project = (model.desk.latestTicket(of: conv) ?? model.desk.tickets(of: conv).first)?.project?.name ?? ""
        if !conv.attention.isEmpty || !project.isEmpty || conv.onlyOpened {
            FlowLayout(spacing: 5) {
                if !project.isEmpty { DeskPill(text: project, symbol: "folder") }
                if !conv.attention.isEmpty {
                    DeskPill(text: DeskConvView.attentionTitle(conv.attention, note: conv.attentionNote).title, kind: .solid)
                }
                if conv.onlyOpened { DeskPill(text: L("打开了窗口")) }
            }
            .padding(.top, 3)
        }
    }
}

/// 「一键创建工单」（12-05 反馈：「我需要一键指派」「对话下面要有一键创建工单」）：把客服转给同事的事建成「需求」工单，按指派规则开处理会话。event = 哪条转同事（nil = 最近一条）
struct DeskAssignButton: KLView {
    @EnvModel private var model
    let conv: String
    let event: String?
    /// 窄处（手机顶上的提示条）：只写「创建工单」、不带图标，免得被挤成几行
    var compact = false
    @State private var busy = false

    /// 这条建议（nil = 最近一条）标的同一件事的工单，还在处理、开着处理会话才算
    private var sameTicket: String? {
        let handoffs = (model.desk.items[conv] ?? []).filter { $0.role == "event" && $0.event == "handoff" }
        let item = event.flatMap { id in handoffs.first { $0.id == id } } ?? handoffs.last
        guard let id = item?.suggestSame, !id.isEmpty, let ticket = model.desk.state.ticket(id),
              !["done", "dropped"].contains(ticket.status), ticket.session != nil else { return nil }
        return id
    }

    var klBody: some View {
        // 12-05 反馈：点了不要直接建，先弹窗确认——勾聊天记录、改标题和说明，再提交
        // 客服标了是同一件事、那张还在处理：按钮写「补充给 T-xxxx」（窗口里默认选它，12-06 反馈：别又派一张新的）
        let same = sameTicket
        Button { busy = true } label: {
            HStack(spacing: 5) {
                if !compact { Image(systemName: same == nil ? "plus.rectangle.on.rectangle" : "arrow.turn.down.right") }
                Text(same.map { L("补充给 %@", $0) } ?? (compact ? L("创建工单") : L("一键创建工单"))).lineLimit(1)
            }
            .fixedSize()
        }
        .deskKite(prominent: true)
        .disabled(!model.desk.online)
        .help(same == nil ? L("打开创建窗口：确认相关聊天记录、标题和说明后建成工单，按自动指派规则开会话处理")
              : L("打开窗口：确认相关聊天记录和说明后，发进这张工单原来的处理会话接着处理"))
        .sheetPanel(isPresented: $busy) {
            if let found = model.desk.state.conv(conv) {
                DeskCreateTicketSheet(conv: found, fromEvent: event ?? "").environment(\.appModelSlot, model)
            }
        }
    }
}

/// 创建工单（12-05 反馈：点创建工单后勾选相关聊天记录，自动开新会话处理）：勾聊天记录、标题（不填用勾的第一句）、类型，
/// 建成工单后按自动指派规则开会话；提问人看不到工单，处理完成时客服告诉对方「您之前反馈的……已经处理好了」。
/// 12-05 第二版（用户：「太难看了，用苹果的液态玻璃重新设计」）：顶上一块玻璃卡片放提问人、标题、类型；
/// 聊天记录照对话页排成左右气泡，点一条整条变成选中（主题色淡底 + 描边 + 勾）；底下浮一条玻璃操作条（已选几条、几张截图、创建按钮），
/// 记录从它底下滚过去。iOS 26 / macOS 26 起是系统液态玻璃，更早的系统退回磨砂材质
struct DeskCreateTicketSheet: KLView {
    @EnvModel private var model
    @PanelDismiss private var dismiss
    let conv: DeskConv
    /// 从「建议创建工单 / 转同事」点进来的（"" = 最近一条）：打开时取客服的草稿（标题、类型、说明、相关记录），建成后记到那一条上
    var fromEvent: String? = nil
    @State private var picked: Set<String> = []
    @State private var title = ""
    @State private var kind = "需求"
    /// 说明：交给处理会话的要求（客服建议的打底，团队可改；12-05 反馈：提示词我要优化一下）
    @State private var note = ""
    @State private var draftEvent = ""
    /// 交给谁：""= 新建工单；工单号 = 补充给这张还没关闭的工单，发进它原来的处理会话接着做
    /// （12-06 反馈：「派单的时候应该显示刚派的单，我让他去处理，这样上下文刚好接住，你这一键派单给我又派个新的」）
    @State private var target = ""
    @State private var busy = false
    @State private var seeded = false
    @FocusState private var titleFocused: Bool

    /// 类型和图标（同工单表里的类型）
    static let kinds: [(id: String, symbol: String)] = [("需求", "lightbulb"), ("缺陷", "ladybug"), ("数据", "cylinder.split.1x2"), ("体验", "hand.tap")]

    /// 这位提问人还没关闭的工单（新的在前，最多 3 张）
    private var openTickets: [DeskTicket] {
        conv.tickets.compactMap { model.desk.state.ticket($0) }.filter { !["done", "dropped"].contains($0.status) }
            .sorted { $0.createdAt > $1.createdAt }.prefix(3).map { $0 }
    }

    private var targetTicket: DeskTicket? { target.isEmpty ? nil : openTickets.first { $0.id == target } }

    private var items: [DeskItem] {
        (model.desk.items[conv.id] ?? []).filter { ["user", "ai", "team"].contains($0.role) && (!$0.text.isEmpty || $0.hasMedia) }.suffix(80).map { $0 }
    }

    var klBody: some View {
        let list = items
        ZStack(alignment: .bottom) {
            DeskStyle.content.ignoresSafeArea()
            // 卡片和「相关聊天记录」钉在顶上，只有记录滚动（打开时滚到最新一条，标题、类型也一直看得见）
            VStack(alignment: .leading, spacing: 0) {
                card.padding(.top, DeskStyle.phone ? 6 : 10)
                recordsHeader(list)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(list) { item in row(item).id(item.id) }
                            if list.isEmpty {
                                Text(L("这条对话还没有可勾选的聊天记录")).font(.ui(.footnote)).foregroundStyle(.tertiary)
                                    .frame(maxWidth: .infinity).padding(.vertical, 40)
                            }
                        }
                        .padding(.horizontal, 14)
                        // 底下给浮着的操作条让位
                        .padding(.bottom, 92)
                    }
                    #if os(iOS)
                    .scrollDismissesKeyboard(.interactively)
                    #endif
                    .klOnChange(of: list.count) { _, _ in
                        if let last = list.last { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                    .onAppear { if let last = list.last { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            actionBar(list)
        }
        #if os(macOS)
        .navigationTitle(targetTicket != nil ? L("补充给工单") : L("创建工单"))
        .panelFrame(width: 600, height: 720, minWidth: 480, minHeight: 480)
        #endif
        .task {
            await model.desk.loadConv(conv.id, api: model.api)
            guard !seeded else { return }
            seeded = true
            if let fromEvent, let draft = try? await model.api.get("/api/desk/ticket_draft", ["conv": conv.id, "event": fromEvent]) {
                draftEvent = draft["from"] as? String ?? ""
                if title.isEmpty { title = draft["title"] as? String ?? "" }
                if let value = draft["kind"] as? String, Self.kinds.contains(where: { $0.id == value }) { kind = value }
                if note.isEmpty { note = draft["note"] as? String ?? "" }
                // 客服标了是同一件事 / 建议里点名的那张（还开着处理会话）：默认补充给它
                if let value = draft["target"] as? String, openTickets.contains(where: { $0.id == value && $0.session != nil }) { target = value }
                let ids = Set(draft["picked"] as? [String] ?? []).intersection(items.map(\.id))
                if !ids.isEmpty { picked = ids; return }
            }
            // 默认勾上提问人最近说的三条
            picked = Set(items.filter { $0.role == "user" }.suffix(3).map(\.id))
        }
    }

    // MARK: 顶上的玻璃卡片：提问人、标题、类型

    private var card: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 11) {
                DeskAvatar(conv: conv, size: 38, badge: true, showDot: false, ground: DeskStyle.content)
                VStack(alignment: .leading, spacing: 2) {
                    Text(DeskStyle.phone ? L("创建工单 · %@", conv.displayName) : conv.displayName)
                        .font(.ui(.headline)).lineLimit(1)
                    Text(targetTicket != nil ? L("补充给原来的处理会话 · 提问人看不到工单")
                         : DeskStyle.phone ? L("自动开会话处理 · 提问人看不到工单") : L("建成后按自动指派规则开会话处理 · 提问人看不到工单"))
                        .font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 6)
                #if os(iOS)
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.app(size: 14, weight: .semibold)).foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                        .deskGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("取消"))
                #endif
            }
            if !openTickets.isEmpty { targetPicker }
            if targetTicket == nil {
                HStack(spacing: 8) {
                    Image(systemName: "pencil.line").font(.app(size: 13, weight: .medium)).foregroundStyle(.tertiary)
                    TextField(L("标题（不填就用勾选的第一句）"), text: $title)
                        .textFieldStyle(.plain).font(.ui(.subheadline))
                        .focused($titleFocused)
                        .submitLabel(.done)
                }
                .padding(.horizontal, 14).frame(height: 40)
                .background(Color.primary.opacity(titleFocused ? 0.08 : 0.05), in: Capsule())
                .overlay(Capsule().strokeBorder(titleFocused ? Theme.claude.opacity(0.55) : Color.primary.opacity(0.08), lineWidth: titleFocused ? 1 : 0.5))
                .animation(.klSnappy, value: titleFocused)
                kindPicker
            }
            // 说明：交给处理会话的要求，可改（不填就只带勾的聊天记录）
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "text.alignleft").font(.app(size: 13, weight: .medium)).foregroundStyle(.tertiary).padding(.top, 2)
                KLTextField(L("说明（交给处理会话，可补充要求；不填只带勾选的聊天记录）"), text: $note, axis: .vertical)
                    .textFieldStyle(.plain).font(.ui(.subheadline))
                    .klLineLimit(2...6)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        }
        .padding(16)
        .deskGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 12)
    }

    /// 交给谁：这位提问人还在处理的工单（补充给它，发进原来的处理会话接着做）+ 新建工单；选中的染主题色、带勾（同聊天记录的勾）
    private var targetPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("交给")).font(.ui(.caption).weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 4)
            ForEach(openTickets) { ticket in
                targetRow(id: ticket.id, symbol: "arrow.turn.down.right",
                          title: L("补充给 %@ · %@", ticket.id, ticket.title),
                          detail: ticket.session == nil ? L("还没有处理会话，先在工单详情里开会话处理") : L("发进它原来的处理会话，接着之前的上下文处理"),
                          badge: ticket.statusLabel, enabled: ticket.session != nil)
            }
            targetRow(id: "", symbol: "plus", title: L("新建工单"), detail: L("按自动指派规则另开一个会话处理"), badge: nil, enabled: true)
        }
    }

    private func targetRow(id: String, symbol: String, title: String, detail: String, badge: String?, enabled: Bool) -> some View {
        let on = target == id
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button { withAnimation(.klSnappy) { target = id } } label: {
            HStack(spacing: 11) {
                DeskRoundCheck(on: on)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: symbol).font(.app(size: 11, weight: .semibold)).foregroundStyle(on ? Theme.claude : .secondary)
                        Text(title).font(.ui(.subheadline).weight(on ? .semibold : .regular)).lineLimit(1)
                    }
                    Text(detail).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 6)
                if let badge { Text(badge).font(.ui(.caption2).weight(.medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 7).padding(.vertical, 3).background(Color.primary.opacity(0.07), in: Capsule()) }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(on ? Theme.claude.opacity(0.10) : Color.primary.opacity(0.04), in: shape)
            .overlay(shape.strokeBorder(on ? Theme.claude.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: on ? 1 : 0.5))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// 类型：四个玻璃胶囊，选中的染主题色
    private var kindPicker: some View {
        DeskGlassGroup(spacing: 8) {
            HStack(spacing: 8) {
                ForEach(Self.kinds, id: \.id) { entry in
                    let on = kind == entry.id
                    Button { withAnimation(.klSnappy) { kind = entry.id } } label: {
                        HStack(spacing: 5) {
                            Image(systemName: entry.symbol).font(.app(size: 12, weight: on ? .semibold : .regular))
                            Text(L(entry.id)).lineLimit(1)
                        }
                        .font(.ui(.footnote).weight(on ? .semibold : .regular))
                        .foregroundStyle(on ? Theme.claude : .secondary)
                        .frame(maxWidth: .infinity).frame(height: 34)
                        .background { if on { Capsule().fill(Theme.claude.opacity(0.16)) } }
                        .deskGlass(in: Capsule(), interactive: true)
                        .overlay { if on { Capsule().strokeBorder(Theme.claude.opacity(0.55), lineWidth: 1) } }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    // MARK: 聊天记录

    private func recordsHeader(_ list: [DeskItem]) -> some View {
        let userIDs = list.filter { $0.role == "user" }.map(\.id)
        return HStack(spacing: 10) {
            Text(L("相关聊天记录")).font(.ui(.footnote).weight(.semibold)).foregroundStyle(.secondary)
            Spacer()
            Button(L("只选提问人的")) { withAnimation(.klSnappy) { picked = Set(userIDs) } }
                .disabled(userIDs.isEmpty || picked == Set(userIDs))
            Button(L("清空")) { withAnimation(.klSnappy) { picked.removeAll() } }
                .disabled(picked.isEmpty)
        }
        .buttonStyle(.plain)
        .font(.ui(.caption))
        .foregroundStyle(Theme.claude)
        .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 10)
    }

    /// 一条记录：提问人在左、客服 / 同事在右（同对话页）；整条可点，选中 = 主题色淡底 + 描边 + 左边的勾
    private func row(_ item: DeskItem) -> some View {
        let on = picked.contains(item.id)
        let mine = item.role != "user"
        let who = item.role == "user" ? conv.displayName : item.role == "ai" ? L("客服") : (item.by.isEmpty ? L("同事") : item.by)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            withAnimation(.klSnappy) { if on { picked.remove(item.id) } else { picked.insert(item.id) } }
        } label: {
            HStack(alignment: .center, spacing: 12) {
                DeskRoundCheck(on: on)
                VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(who).font(.ui(.caption2).weight(.medium))
                        Text(DeskStyle.time(item.ts)).font(.ui(.caption2)).foregroundStyle(.tertiary)
                    }
                    .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 6) {
                        if !item.text.isEmpty {
                            Text(item.text).font(.ui(.subheadline)).lineSpacing(2).lineLimit(5)
                                .multilineTextAlignment(.leading)
                                .foregroundStyle(mine ? Color.secondary : Color.primary)
                        }
                        if !item.images.isEmpty || !item.files.isEmpty {
                            Label(mediaText(item), systemImage: item.images.isEmpty ? "doc" : "photo")
                                .font(.ui(.caption)).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(mine ? Color.primary.opacity(0.045) : Color.primary.opacity(0.075),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(on ? Theme.claude.opacity(0.10) : Color.clear, in: shape)
            .overlay(shape.strokeBorder(on ? Theme.claude.opacity(0.42) : Color.clear, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func mediaText(_ item: DeskItem) -> String {
        var parts: [String] = []
        if !item.images.isEmpty { parts.append(L("%lld 张图片", item.images.count)) }
        if !item.files.isEmpty { parts.append(L("%lld 个文件", item.files.count)) }
        return parts.joined(separator: " · ")
    }

    // MARK: 底下浮着的玻璃操作条

    private func actionBar(_ list: [DeskItem]) -> some View {
        let chosen = list.filter { picked.contains($0.id) }
        let shots = chosen.reduce(0) { $0 + $1.images.count }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(chosen.isEmpty ? L("先勾选相关聊天记录") : L("已选 %lld 条", chosen.count))
                    .font(.ui(.subheadline).weight(.semibold))
                Text(shots > 0 ? L("含 %lld 张截图，一并交给处理会话", shots) : targetTicket != nil ? L("连同说明发进原来的处理会话") : L("整理进工单，交给处理会话"))
                    .font(.ui(.caption2)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let ticket = targetTicket {
                DeskProminentGlassButton(title: L("补充给 %@", ticket.id), symbol: "arrow.turn.down.right", busy: busy) { create() }
                    .disabled((picked.isEmpty && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) || busy || !model.desk.online)
                    .keyboardShortcut(.return, modifiers: .command)
            } else {
                DeskProminentGlassButton(title: L("创建并开会话处理"), symbol: "paperplane.fill", busy: busy) { create() }
                    .disabled(picked.isEmpty || busy || !model.desk.online)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(.leading, 20).padding(.trailing, 8).padding(.vertical, 8)
        .deskGlass(in: Capsule())
        .padding(.horizontal, 14).padding(.bottom, DeskStyle.phone ? 8 : 14)
        .animation(.klSnappy, value: picked)
    }

    private func create() {
        busy = true
        let ids = items.map(\.id).filter { picked.contains($0) }
        Task {
            var body: [String: Any] = ["conv": conv.id, "items": ids, "title": title.trimmingCharacters(in: .whitespacesAndNewlines), "kind": kind,
                                       "note": note.trimmingCharacters(in: .whitespacesAndNewlines), "by": model.me?.name ?? ""]
            if !draftEvent.isEmpty { body["event"] = draftEvent }
            let follow = targetTicket?.id
            if let follow { body["ticket"] = follow }
            let error = await model.desk.post(follow != nil ? "/api/desk/followup" : "/api/desk/to_ticket", body, api: model.api)
            busy = false
            if let error { model.flash(error); return }
            model.flash(follow.map { L("已补充给工单 %@，发进原来的处理会话", $0) } ?? L("已创建工单，正在按指派规则开会话处理"))
            dismiss()
        }
    }
}

/// 主操作：主题色实心胶囊，外面一层液态玻璃（iOS 26 / macOS 26 起按下有回弹、边缘高光；更早的系统就是主题色胶囊）。
/// 不用系统的 .glassProminent：窗口没激活时系统把它整个灰掉，看着像点不了
struct DeskProminentGlassButton: View {
    let title: String
    var symbol: String? = nil
    var busy = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if busy { ProgressView().controlSize(.small).tint(.white) } else if let symbol { Image(systemName: symbol) }
                Text(title).lineLimit(1)
            }
            .font(.ui(.subheadline).weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18).frame(height: 40)
            .background(Capsule().fill(Theme.claude))
            .deskGlass(in: Capsule(), interactive: true)
            .fixedSize()
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.42)
    }
}

/// 圆形勾选（创建工单的聊天记录）：选中是主题色实心圆 + 白勾，没选是细描边空心圆
struct DeskRoundCheck: View {
    let on: Bool
    var body: some View {
        ZStack {
            Circle().strokeBorder(on ? Color.clear : Color.secondary.opacity(0.5), lineWidth: 1.3)
            if on {
                Circle().fill(Theme.claude)
                Image(systemName: "checkmark").font(.appFixed(size: 10, weight: .bold)).foregroundStyle(.white)
            }
        }
        .frame(width: 20, height: 20)
        .scaleEffect(on ? 1 : 0.94)
    }
}

/// 一组挨着的玻璃（iOS 26 / macOS 26 起放进同一个 GlassEffectContainer，靠近时会互相融合）；旧系统原样
struct DeskGlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder let content: Content
    var body: some View {
        if #available(iOS 26.0, macOS 26.0, *), Theme.liquidGlass {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

extension View {
    /// 工单页的玻璃底：iOS 26 / macOS 26 起是系统液态玻璃（tint 染色，interactive 按下有回弹），更早的系统用磨砂材质 + 细边。
    /// solid：主按钮那种实心色块，旧系统直接涂满 tint
    @ViewBuilder
    func deskGlass<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false, solid: Bool = false) -> some View {
        if #available(iOS 26.0, macOS 26.0, *), Theme.liquidGlass {
            let base: SwiftUI.Glass = tint.map { SwiftUI.Glass.regular.tint($0) } ?? .regular
            glassEffect(interactive ? base.interactive() : base, in: shape)
        } else if solid, let tint {
            background(tint, in: shape)
        } else {
            background {
                ZStack {
                    shape.fill(Theme.floatFill)
                    if let tint { shape.fill(tint) }
                }
            }
            .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 0.6))
        }
    }
}

/// 顶上一排此刻在线的人（并排接待和手机工单页）
struct DeskOnlineStrip: KLView {
    @EnvModel private var model
    let convs: [DeskConv]
    let pick: (String) -> Void

    var klBody: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(convs) { conv in
                    Button { pick(conv.id) } label: {
                        VStack(spacing: 5) {
                            DeskAvatar(conv: conv, size: 34, badge: true, ground: DeskStyle.content)
                            Text(conv.displayName).font(.ui(.caption)).lineLimit(1)
                            Text(state(conv)).font(.ui(.caption2)).foregroundStyle(.tertiary).lineLimit(1)
                        }
                        .frame(width: 56)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
    }

    private func state(_ conv: DeskConv) -> String {
        if !conv.attention.isEmpty { return DeskConvView.attentionTitle(conv.attention) }
        if !conv.working.isEmpty { return DeskStyle.workingText(conv.working) }
        if conv.busy { return L("客服回复中") }
        if conv.onlyOpened { return L("刚打开") }
        if let ticket = model.desk.latestTicket(of: conv) { return ticket.status == "doing" ? L("处理中") : ticket.statusLabel }
        return L("对话中")
    }
}

// MARK: - 一位提问人的对话

struct DeskConvView: KLView {
    @EnvModel private var model
    @Environment(\.openRoute) private var open
    @Environment(\.deskNav) private var nav
    let id: String
    /// 宽屏自己画顶栏；手机推进来的用导航栏
    var header = false
    /// 并排接待里的一列（窄、字小一点）
    var pane = false
    @State private var text = ""
    @State private var sending = false
    /// 输入框右边的「◉」：按一下开始说话，再按一下转成文字填进输入框（同会话页的语音，本机识别）
    @State private var recorder = VoiceRecorder()
    @State private var transcribing = false
    /// 发图片 / 文件：从「照片」选、从文件选；拖进对话区（Mac）
    @State private var choosingPhotos = false
    @State private var choosingFiles = false
    @State private var picks: [KLPhotoItem] = []
    @State private var dropTargeted = false
    /// 手机右上角「创建工单」
    @State private var creatingTicket = false
    #if os(iOS)
    /// iPad 宽屏：输入栏用会话页的 Composer（按住说话、「+」面板），语音状态同 DeskPhoneChat
    @State private var voice = VoiceSession()
    #endif

    var klBody: some View {
        let conv = model.desk.state.conv(id)
        VStack(spacing: 0) {
            #if os(iOS)
            if let conv, phoneChat {
                // iPhone：同会话页的对话（气泡、长按菜单、输入栏都是会话页那套，见 DeskPhoneChat.swift）
                if !conv.attention.isEmpty { attentionBar(conv) }
                DeskPhoneChat(conv: conv)
            }
            #endif
            if let conv, !phoneChat {
                if header { head(conv) }
                if !conv.attention.isEmpty { attentionBar(conv) }
                messages(conv)
                    .overlay {
                        if dropTargeted {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DeskStyle.action, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                                .background(DeskStyle.action.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(Text("松开发给提问人").font(.ui(.subheadline)).foregroundStyle(DeskStyle.action))
                                .padding(10).allowsHitTesting(false)
                        }
                    }
                    // 把截图、文件拖进对话区就发出去（以客服身份）
                    .onDrop(of: [.fileURL, .image], isTargeted: $dropTargeted) { providers in
                        Task { await dropped(providers) }
                        return model.desk.online
                    }
                composer(conv)
            } else if conv == nil {
                DeskEmpty(title: L("没有这条对话"), detail: "")
            }
        }
        .background(phoneChat ? Theme.chatBackground : DeskStyle.content)
        .onAppear {
            model.desk.openConvs.insert(id)
            Task { await model.desk.loadConv(id, api: model.api) }
        }
        .onDisappear { model.desk.openConvs.remove(id) }
        .sheetPanel(isPresented: $creatingTicket) {
            if let conv { DeskCreateTicketSheet(conv: conv).environment(\.appModelSlot, model) }
        }
        // 遥控 desk create：同点右上角菜单里的「创建工单」（模拟器里系统菜单点不到）
        .onReceive(NotificationCenter.default.publisher(for: DeskConvView.debugCreate)) { _ in creatingTicket = true }
        #if os(iOS)
        .toolbar {
            if !header && !pane, let conv {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text(conv.displayName).font(.ui(.subheadline).weight(.semibold))
                        Text(status(conv)).font(.ui(.caption)).foregroundStyle(.secondary)
                    }
                }
            }
            if !header && !pane, let conv {
                // 右上角看这个人的全部工单（他反馈的、我们一键指派建的）：提问人看不到工单，团队在这里看（12-05）
                ToolbarItem(placement: .topBarTrailing) { ticketsMenu(conv) }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    #if os(iOS)
    /// 手机对话页右上角：推进工单列表（就是工单页那份全部工单，筛选条件默认「只看这位提问人」，可以去掉看全部；12-05 反馈：不要弹菜单）
    private func ticketsMenu(_ conv: DeskConv) -> some View {
        let count = model.desk.tickets(of: conv).count
        return Button { open(.deskTickets(conv.id)) } label: {
            HStack(spacing: 4) {
                Image(systemName: "doc.text")
                if count > 0 { Text("\(count)").monospacedDigit() }
            }
            .font(.ui(.subheadline).weight(.medium))
        }
        .accessibilityLabel(L("工单"))
    }
    #endif

    /// iPhone 上单独推进来的对话页：用会话页那套（DeskPhoneChat）；iPad、电脑、并排的一列照旧
    private var phoneChat: Bool { DeskStyle.phone && !header && !pane }

    /// 客服建议建单（ticket suggest）时要你介入的说明是「建议创建工单：…」：标题就叫这个，说明只留要改什么
    static func attentionTitle(_ kind: String, note: String) -> (title: String, note: String) {
        let prefix = "建议创建工单："
        if kind == "handoff", note.hasPrefix(prefix) { return (L("建议创建工单"), String(note.dropFirst(prefix.count))) }
        return (attentionTitle(kind), L(note))
    }

    static func attentionTitle(_ kind: String) -> String {
        switch kind {
        case "blocked": return L("回复被拦下")
        case "error": return L("客服出错")
        default: return L("需要你插话")
        }
    }

    /// 「企业微信 · 群聊 · 订单系统 · T-0001」（顶栏副标题、手机导航栏）
    private func status(_ conv: DeskConv) -> String {
        var parts = [conv.channelName.isEmpty ? DeskChannel.kindName(conv.kind) : conv.channelName, conv.group ? L("群聊") : L("私聊")]
        if let project = model.desk.latestTicket(of: conv)?.project?.name, !project.isEmpty { parts.append(project) }
        if conv.tickets.count > 0 { parts.append(conv.tickets.joined(separator: "、")) }
        return parts.joined(separator: " · ")
    }

    private func head(_ conv: DeskConv) -> some View {
        HStack(spacing: 12) {
            DeskAvatar(conv: conv, size: pane ? 28 : 34, badge: !pane, showDot: !pane, ground: DeskStyle.content)
            VStack(alignment: .leading, spacing: 2) {
                Text(conv.displayName).font(.app(size: pane ? 13 : 15, weight: .semibold)).lineLimit(1)
                HStack(spacing: 6) {
                    Text(pane ? paneStatus(conv) : status(conv)).foregroundStyle(.tertiary).lineLimit(1)
                    if !pane, conv.online || conv.busy {
                        Text(conv.busy ? L("客服回复中") : L("在线")).foregroundStyle(DeskStyle.ok)
                    }
                }
                .font(.ui(.caption))
            }
            Spacer(minLength: 0)
            if !pane {
                if !conv.attention.isEmpty {
                    Button { resolve(conv) } label: { KiteLabel(L("标记已处理"), symbol: "checkmark").lineLimit(1) }.deskKite()
                        .deskSmall().fixedSize()
                }
                moreMenu(conv)
            }
        }
        .padding(.horizontal, pane ? 12 : 16).frame(height: pane ? 52 : 60)
        .overlay(alignment: .bottom) { DeskRule() }
    }

    /// 并排接待一列的副标题：「企微 · 群聊 · T-0157」
    private func paneStatus(_ conv: DeskConv) -> String {
        ([DeskChannel.shortName(conv.kind), conv.group ? L("群聊") : L("私聊")] + conv.tickets.suffix(1)).joined(separator: " · ")
    }

    private func resolve(_ conv: DeskConv) {
        Task { if let error = await model.desk.post("/api/desk/resolve", ["conv": conv.id], api: model.api) { model.flash(error) } }
    }

    /// 对话顶栏右边的「···」：看工单、并排查看、标记已处理、复制称呼
    private func moreMenu(_ conv: DeskConv) -> some View {
        Menu {
            ForEach(conv.tickets.reversed(), id: \.self) { ticket in
                Button(L("查看工单 %@", ticket)) { nav.ticket(ticket) }
            }
            if let sideBySide = nav.sideBySide {
                Button(L("并排查看正在接待的对话"), action: sideBySide)
            }
            if !conv.attention.isEmpty {
                Button(L("标记已处理")) { resolve(conv) }
            }
            Divider()
            Button(L("复制称呼")) { Clipboard.copy(conv.displayName) }
        } label: {
            Image(systemName: "ellipsis").font(.app(size: 12, weight: .semibold)).frame(width: 14).kiteLook()
        }
        .klMenuButtonStyle().menuIndicator(.hidden).buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(Text("更多"))
    }

    private func attentionBar(_ conv: DeskConv) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.bubble").foregroundStyle(DeskStyle.brand)
            VStack(alignment: .leading, spacing: 2) {
                let shown = DeskConvView.attentionTitle(conv.attention, note: conv.attentionNote)
                Text(shown.title).font(.ui(.caption).weight(.semibold))
                if !shown.note.isEmpty {
                    Text(shown.note).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 6)
            if conv.attention == "handoff" { DeskAssignButton(conv: conv.id, event: nil, compact: DeskStyle.phone || pane) }
            if pane || !header {
                Button(L("已处理")) { resolve(conv) }.deskKite().fixedSize()
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(DeskStyle.soft, in: RoundedRectangle(cornerRadius: DeskStyle.radius + 2, style: .continuous))
        .padding(.horizontal, pane ? 10 : 16).padding(.top, 10)
    }

    private func messages(_ conv: DeskConv) -> some View {
        let items = model.desk.items[id] ?? []
        let pending = model.desk.sending[id] ?? []
        let uploading = model.desk.uploading[id] ?? []
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(items) { item in
                        DeskMessage(conv: conv, item: item, pane: pane).id(item.id)
                    }
                    ForEach(Array(pending.enumerated()), id: \.offset) { _, text in
                        DeskMessage.team(text: text, by: model.me?.name ?? "", time: L("发送中"), pane: pane, failed: false)
                    }
                    ForEach(Array(uploading.enumerated()), id: \.offset) { _, name in
                        DeskMessage.team(text: "", by: model.me?.name ?? "", time: L("发送中"), pane: pane, failed: false) {
                            FileChip(name: name, mine: true)
                                .foregroundStyle(Theme.meText)
                                .padding(.horizontal, 12).padding(.vertical, 9)
                                .background(Theme.meBubble.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                    if conv.busy || !conv.working.isEmpty {
                        DeskMessage.aiTyping(conv.working, pane: pane)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, pane ? 12 : 24).padding(.vertical, 16)
            }
            .klDefaultScrollAnchor(.bottom)
            .klOnChange(of: items.count + pending.count + uploading.count + (conv.busy ? 1 : 0)) { _, _ in
                withAnimation(.klSnappy) { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    /// 输入区：就是会话页的输入栏（12-06 反馈：工单窗口输入栏「尺寸，按钮样式，和全局不一样，要保持一致」）——
    /// Mac 用 MacComposer（下面那排放发图片或文件、语音、发给谁），iPad 用 Composer（同 iPhone 的 DeskPhoneChat）；
    /// 常用语换成接待话术，以客服身份发给提问人（ComposeDesk）
    private func composer(_ conv: DeskConv) -> some View {
        composerBody(conv).modifier(DeskPickers(conv: conv.id, choosingPhotos: $choosingPhotos, choosingFiles: $choosingFiles, picks: $picks,
                                                upload: { upload(name: $0, data: $1) }, uploadFile: { uploadFile($0) }))
    }

    @ViewBuilder
    private func composerBody(_ conv: DeskConv) -> some View {
        let target = ComposeDesk(conv: conv.id)
        #if KITELINE_MAC
        MacComposer(key: target.key, session: nil, chat: model.chat(target.key), desk: target,
                    deskChips: AnyView(DeskComposerChips(conv: conv, pane: pane, recording: recorder.recording, transcribing: transcribing,
                                                         onPhotos: { choosingPhotos = true }, onFiles: { choosingFiles = true },
                                                         onPaste: pasteImage, onVoice: { Task { await toggleVoice(key: target.key) } })))
            .padding(.top, 8)
        #elseif os(iOS)
        VStack(spacing: 0) {
            if voice.converting { ConvertingHint() }
            Composer(key: target.key, session: nil, chat: model.chat(target.key), voice: voice, desk: target)
        }
        .overlay { if voice.active { VoiceOverlay(voice: voice) } }
        #endif
    }

    /// 原来的工单自己的输入区（淡底圆角框 + 「发送」），已不用：Mac / iPad 都换成会话页的输入栏
    private func legacyComposer(_ conv: DeskConv) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !pane { phraseRow }
            HStack(alignment: .bottom, spacing: 8) {
                KLTextField(pane ? L("以客服身份插话……") : L("以客服身份回复%@……", conv.displayName), text: $text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.ui(.subheadline))
                    .lineSpacing(2)
                    .klLineLimit(pane ? 1...6 : 1...8)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .frame(minHeight: pane ? 36 : 40, alignment: .topLeading)
                    .background(DeskStyle.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).hairlineBorder(DeskStyle.hair2))
                attachButton
                if !pane { voiceButton }
                Button(action: send) {
                    Text(L("发送")).font(.app(size: pane ? 13 : 14, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, pane ? 12 : 16).frame(height: pane ? 36 : 40)
                        .background(canSend ? DeskStyle.action : Color.primary.opacity(0.18), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .keyboardShortcut(.return, modifiers: .command)
                .accessibilityLabel(Text("发送"))
            }
            if !pane {
                HStack {
                    Text(conv.group ? L("以客服身份插话 · 发到群里并 @%@", conv.displayName) : L("以客服身份插话 · 私聊发给 %@", conv.displayName))
                    Spacer(minLength: 8)
                    // 快捷键只在电脑和接了键盘的 iPad 上有用，手机上不提
                    if DeskStyle.phone {
                        Text("客服照常接待，会接着你的话说")
                    } else {
                        Text("客服照常接待，会接着你的话说 · ⌘↩ 发送")
                    }
                }
                .font(.ui(.caption2)).foregroundStyle(.tertiary).lineLimit(1)
            }
        }
        .padding(.horizontal, pane ? 10 : 16).padding(.top, pane ? 8 : 10).padding(.bottom, pane ? 10 : 12)
    }

    static let debugUpload = Notification.Name("kiteline.desk.debugUpload")
    static let debugCreate = Notification.Name("kiteline.desk.debugCreate")

    /// 「📎」：发图片、文件给提问人（以客服身份）
    private var attachButton: some View {
        Menu {
            Button(L("从「照片」选择…")) { choosingPhotos = true }
            Button(L("选择文件…")) { choosingFiles = true }
            if ClipboardImage.available {
                Button(L("粘贴剪贴板里的图片"), action: pasteImage)
            }
        } label: {
            DeskIconBox(systemName: "paperclip")
        }
        .klMenuButtonStyle().menuIndicator(.hidden).buttonStyle(.plain)
        .fixedSize()
        .disabled(!model.desk.online)
        .help(L("发送图片或文件"))
        .accessibilityLabel(Text("发送图片或文件"))
    }

    private func pasteImage() {
        #if canImport(UIKit)
        let raw = UIPasteboard.general.image?.pngData()
        #else
        let raw = NSPasteboard.general.data(forType: .png) ?? NSPasteboard.general.data(forType: .tiff)
        #endif
        guard let raw, let jpeg = ImagePrep.prepare(raw)?.jpeg else { model.flash(L("剪贴板里没有图片")); return }
        ClipboardImage.handled = ClipboardImage.changeCount
        upload(name: L("截图") + ".jpg", data: jpeg)
    }

    /// 选的、拖进来的文件：图片里 HEIC 转成 JPEG，其余原样
    private func uploadFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { model.flash(L("无法读取「%@」", url.lastPathComponent)); return }
        let ext = url.pathExtension.lowercased()
        if ["heic", "heif", "tif", "tiff"].contains(ext), let jpeg = ImagePrep.prepare(data)?.jpeg {
            upload(name: url.deletingPathExtension().lastPathComponent + ".jpg", data: jpeg)
        } else {
            upload(name: url.lastPathComponent, data: data)
        }
    }

    private func dropped(_ providers: [NSItemProvider]) async {
        for provider in providers.prefix(9) {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
               let url = await withCheckedContinuation({ (done: CheckedContinuation<URL?, Never>) in
                   _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) }
               }) {
                uploadFile(url)
            } else if let data = await withCheckedContinuation({ (done: CheckedContinuation<Data?, Never>) in
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in done.resume(returning: data) }
            }), let jpeg = ImagePrep.prepare(data)?.jpeg {
                upload(name: L("图片") + ".jpg", data: jpeg)
            }
        }
    }

    private func upload(name: String, data: Data) {
        model.desk.sendFile(id, name: name, data: data, api: model.api, by: model.me?.name ?? "") { error in
            if let error { model.flash(error) }
        }
    }

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && model.desk.online }

    /// 常用话术：点了接在输入框里（还能再改）
    private var phraseRow: some View {
        KiteHScroll {
            HStack(spacing: 6) {
                ForEach(DeskConvView.phraseList, id: \.self) { phrase in
                    Button { text = text.isEmpty ? phrase : text + (text.hasSuffix("\n") ? "" : "\n") + phrase } label: {
                        Text(phrase).font(.chip).lineLimit(1).chipFace(height: 26)
                    }
                    .buttonStyle(.plain)
                    .help(phrase)
                }
            }
        }
    }

    static var phraseList: [String] {
        [L("收到，我们正在处理，请稍候。"),
         L("麻烦提供一下截图或录屏，方便我们定位问题。"),
         L("请问您用的是哪个版本、在什么设备上？"),
         L("这个问题需要同事协助处理，已为您转接。"),
         L("感谢您的反馈！")]
    }

    /// 「◉」：说话转文字（录音时变成主题色、跟着音量跳；再按一下结束并识别，识别出的字接在输入框里）
    private var voiceButton: some View {
        Button {
            Task { await toggleVoice() }
        } label: {
            DeskIconBox(systemName: recorder.recording ? "stop.fill" : transcribing ? "ellipsis" : "mic",
                        active: recorder.recording, level: recorder.levels.last ?? 0)
        }
        .buttonStyle(.plain)
        .disabled(transcribing)
        .help(recorder.recording ? L("结束并转成文字") : L("语音输入"))
        .accessibilityLabel(Text(recorder.recording ? L("结束并转成文字") : L("语音输入")))
    }

    /// Mac 输入栏下面那排的「语音输入」：说完转成字接在这条对话的草稿里
    private func toggleVoice(key: String) async {
        if recorder.recording {
            guard let clip = recorder.stop(cancel: false) else { return }
            guard clip.duration >= 0.8 else { model.flash(L("太短了，没听清")); return }
            transcribing = true
            let words = await model.transcribe(clip.data) ?? ""
            transcribing = false
            if words.isEmpty { model.flash(L("没听清，请再说一遍")); return }
            let draft = model.drafts[key] ?? ""
            model.setDraft(key, draft.isEmpty ? words : draft + words)
        } else {
            if KLMicPermission.denied { model.flash(L("没有麦克风权限：请在系统设置的「隐私与安全性 → 麦克风」里允许 Kiteline")); return }
            if await !recorder.start() { model.flash(L("录音未能开始，请重试")) }
        }
    }

    private func toggleVoice() async {
        if recorder.recording {
            guard let clip = recorder.stop(cancel: false) else { return }
            guard clip.duration >= 0.8 else { model.flash(L("太短了，没听清")); return }
            transcribing = true
            let words = await model.transcribe(clip.data) ?? ""
            transcribing = false
            if words.isEmpty { model.flash(L("没听清，请再说一遍")); return }
            text = text.isEmpty ? words : text + words
        } else {
            if KLMicPermission.denied { model.flash(L("没有麦克风权限：请在系统设置的「隐私与安全性 → 麦克风」里允许 Kiteline")); return }
            if await !recorder.start() { model.flash(L("录音未能开始，请重试")) }
        }
    }

    private func send() {
        guard canSend else { return }
        let words = text
        text = ""
        model.desk.say(id, words, api: model.api, by: model.me?.name ?? "") { error in
            if let error { model.flash(error) }
        }
    }
}

/// 工单对话发图片 / 文件：从「照片」选、从文件选、遥控 desk upload（原来挂在工单自己的输入区上，换成会话页输入栏后挪到这里）
private struct DeskPickers: ViewModifier {
    let conv: String
    @Binding var choosingPhotos: Bool
    @Binding var choosingFiles: Bool
    @Binding var picks: [KLPhotoItem]
    let upload: (String, Data) -> Void
    let uploadFile: (URL) -> Void

    func body(content: Content) -> some View {
        content
            .klPhotosPicker(isPresented: $choosingPhotos, selection: $picks, maxSelectionCount: 9)
            .klOnChange(of: picks) { _, items in
                guard !items.isEmpty else { return }
                picks = []
                Task {
                    for item in items {
                        // 相册里的照片多是 HEIC，对方不一定看得了：一律转成 JPEG（长边 2048）
                        if let raw = try? await item.loadTransferable(type: Data.self), let jpeg = ImagePrep.prepare(raw)?.jpeg {
                            upload(L("图片") + ".jpg", jpeg)
                        }
                    }
                }
            }
            .fileImporter(isPresented: $choosingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                for url in urls { uploadFile(url) }
            }
            // 遥控 desk upload <路径>：同在「选择文件…」里选了这个文件（模拟器里系统菜单点不到）
            .onReceive(NotificationCenter.default.publisher(for: DeskConvView.debugUpload)) { note in
                if let path = note.object as? String { uploadFile(URL(fileURLWithPath: path)) }
            }
    }
}

/// Mac 工单对话输入框下面那排（同会话页权限模式那排的小胶囊）：发图片或文件、语音输入、发给谁
struct DeskComposerChips: KLView {
    @EnvModel private var model
    @Environment(\.chipHeight) private var height
    let conv: DeskConv
    let pane: Bool
    let recording: Bool
    let transcribing: Bool
    let onPhotos: () -> Void
    let onFiles: () -> Void
    let onPaste: () -> Void
    let onVoice: () -> Void

    var klBody: some View {
        HStack(spacing: Bar.spacing) {
            Menu {
                Button(L("从「照片」选择…"), action: onPhotos)
                Button(L("选择文件…"), action: onFiles)
                if ClipboardImage.available { Button(L("粘贴剪贴板里的图片"), action: onPaste) }
            } label: {
                chip("paperclip", pane ? nil : L("图片或文件"))
            }
            .klMenuButtonStyle().menuIndicator(.hidden).buttonStyle(.plain).fixedSize()
            .disabled(!model.desk.online)
            .help(L("发送图片或文件"))
            Button(action: onVoice) {
                chip(recording ? "stop.fill" : transcribing ? "ellipsis" : "mic",
                     pane ? nil : (recording ? L("结束并转成文字") : L("语音输入")), on: recording)
            }
            .buttonStyle(.plain).fixedSize()
            .disabled(transcribing || !model.desk.online)
            .help(recording ? L("结束并转成文字") : L("语音输入"))
            if !pane {
                Text(conv.group ? L("以客服身份插话 · 发到群里并 @%@", conv.displayName) : L("以客服身份插话 · 私聊发给 %@", conv.displayName))
                    .font(.chip).foregroundStyle(.tertiary).lineLimit(1)
            }
        }
    }

    private func chip(_ symbol: String, _ title: String?, on: Bool = false) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.app(size: 11, weight: .semibold))
            if let title { Text(title).font(.chip).lineLimit(1) }
        }
        .foregroundStyle(on ? Theme.claude : Color.primary.opacity(0.75))
        .chipFace(height: height)
        .contentShape(Capsule())
    }
}

/// 输入框旁的圆按钮（语音）：40 高，同发送键一排
struct DeskIconBox: View {
    let systemName: String
    var active = false
    var level: Double = 0

    var body: some View {
        Image(systemName: systemName).font(.app(size: 14, weight: .medium))
            .foregroundStyle(active ? Color.white : Color.secondary)
            .frame(width: 40, height: 40)
            // 同输入框、「发送」的圆角（12-05 反馈：圆的和方的放一排不统一）
            .background(active ? DeskStyle.brand.opacity(0.65 + 0.35 * min(1, level)) : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// 对话里的一条：提问人在左；客服（AI）和团队插话在右，用「我的气泡」（跟主题走）；内部核实、建单是居中的事件
struct DeskMessage: KLView {
    @EnvModel private var model
    @Environment(\.deskNav) private var nav
    @Environment(\.openRoute) private var open
    let conv: DeskConv
    let item: DeskItem
    var pane = false
    @State private var expanded = false

    var klBody: some View {
        switch item.role {
        case "user":
            bubbleRow(mine: false, avatar: AnyView(DeskAvatar(conv: conv, size: 28, showDot: false)),
                      who: "\(conv.displayName) · \(DeskStyle.time(item.ts))", text: item.text, tags: [])
        case "ai":
            aiMessage
        case "team":
            VStack(alignment: .trailing, spacing: 6) {
                DeskMessage.team(text: item.text, by: item.by, time: DeskStyle.time(item.ts), pane: pane, failed: item.failed) {
                    if item.hasMedia { DeskMedia(conv: conv.id, item: item, mine: true) }
                }
                if item.failed { DeskResendButton(conv: conv.id, item: item).padding(.trailing, 37) }
            }
        case "query":
            queryEvent
        default:
            event
        }
    }

    private var aiMessage: some View {
        var tags: [String] = []
        if item.welcome { tags.append(L("欢迎语")) }
        if item.rest { tags.append(L("休息时间")) }
        if item.notice { tags.append(L("完成告知")) }
        if item.failed { tags.append(L("没发出去")) }
        return VStack(alignment: .trailing, spacing: 6) {
            bubbleRow(mine: true, avatar: AnyView(DeskMessage.aiAvatar), who: DeskStyle.time(item.ts), text: item.text, tags: [L("客服")] + tags)
            if item.failed && !item.blocked { DeskResendButton(conv: conv.id, item: item).padding(.trailing, 37) }
            if item.blocked {
                // 被安全检查拦下：只给团队看原来想发的
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("回复被拦下，已改发兜底话术").foregroundStyle(DeskStyle.brand)
                        Spacer(minLength: 6)
                        Text(L(item.reason)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .font(.ui(.footnote))
                    if !item.original.isEmpty {
                        Text(L("原回复（仅团队可见）：%@", item.original)).font(.ui(.caption)).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: 520, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DeskStyle.brand.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DeskStyle.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                .padding(.trailing, 37)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// 内部核实：居中一行「已内部核实 订阅状态 · 结果不返回提问人」，点开看用了哪些值
    private var queryEvent: some View {
        let scope = item.params.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: "、")
        return VStack(spacing: 6) {
            Button { withAnimation(.klSnappy) { expanded.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: item.ok ? "checkmark.shield" : "exclamationmark.shield").font(.app(size: 11, weight: .medium))
                        .foregroundStyle(item.ok ? Color.secondary : DeskStyle.brand)
                    (Text(item.ok ? L("已内部核实 ") : L("内部核实出错 ")) + Text(item.name).fontWeight(.semibold).foregroundColor(.primary)
                        + Text(L(" · 结果不返回提问人")))
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.app(size: 8, weight: .bold)).foregroundStyle(.tertiary)
                }
                .font(.ui(.caption)).foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(Color.primary.opacity(0.05), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            if expanded {
                Text(L("范围：%@（提问人给出）· %@", scope.isEmpty ? "—" : scope, DeskStyle.time(item.ts)))
                    .font(.ui(.caption2)).foregroundStyle(.tertiary).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var event: some View {
        // 提交工单：下面那张卡片已经写着编号和标题，就不再重复一行「已提交工单 …」；合并到已有工单的照常说一句
        let card = item.event == "ticket" && !item.ticket.isEmpty ? model.desk.state.ticket(item.ticket) : nil
        VStack(spacing: 8) {
            if card == nil || item.text.hasPrefix("合并") || item.text.hasPrefix("已补充给") {
                Text(item.text).font(.ui(.caption)).foregroundStyle(.tertiary)
                    .padding(.horizontal, 12).padding(.vertical, 4)
                    .background(Color.primary.opacity(0.05), in: Capsule())
            }
            if let card { DeskTicketCard(ticket: card) }
            if item.event == "handoff" { handoffAction }
        }
        .frame(maxWidth: .infinity)
    }

    /// 客服转给同事的事（设置变更、新需求……）：一键建成工单、按指派规则开处理会话；转过的显示是哪张（12-05 反馈：「我需要一键指派」）
    @ViewBuilder
    private var handoffAction: some View {
        let live = model.desk.state.convs.first { $0.id == conv.id } ?? conv
        if let ticket = live.handoffTickets[item.id], !ticket.isEmpty {
            // 那张工单比这条建议早建：是补充给了已有的工单，不是新建的
            let followed = (model.desk.state.ticket(ticket)?.createdAt ?? .infinity) < item.ts
            Button { DeskStyle.phone ? open(.deskTicket(ticket)) : nav.ticket(ticket) } label: {
                Text(followed ? L("已补充给工单 %@ ›", ticket) : L("已创建工单 %@，正在处理 ›", ticket)).font(.ui(.caption)).foregroundStyle(DeskStyle.brand)
            }
            .buttonStyle(.plain)
        } else if live.handoffTickets[item.id] != nil {
            Text("已忽略").font(.ui(.caption)).foregroundStyle(.tertiary)
        } else {
            // 12-05 反馈：提醒我创建工单的，对话下面要有一键创建工单，我可以创建，或者不予理会、自己回复用户
            HStack(spacing: 8) {
                DeskAssignButton(conv: conv.id, event: item.id)
                Button(L("忽略")) {
                    Task { if let error = await model.desk.post("/api/desk/ignore_handoff", ["conv": conv.id, "event": item.id], api: model.api) { model.flash(error) } }
                }
                .deskKite()
            }
        }
    }

    private func bubbleRow(mine: Bool, avatar: AnyView, who: String, text: String, tags: [String]) -> some View {
        HStack(alignment: .top, spacing: 9) {
            if mine { Spacer(minLength: pane ? 24 : 60) }
            if !mine { avatar }
            VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
                HStack(spacing: 6) {
                    ForEach(tags, id: \.self) { tag in DeskPill(text: tag) }
                    Text(who)
                }
                .font(.ui(.caption2)).foregroundStyle(.tertiary)
                if !text.isEmpty || !item.hasMedia {
                    Text(text).font(.ui(.subheadline)).lineSpacing(3).textSelection(.enabled)
                        .foregroundStyle(mine ? Theme.meText : Color.primary)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(mine ? Theme.meBubble : Theme.botBubble, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                if item.hasMedia { DeskMedia(conv: conv.id, item: item, mine: mine) }
            }
            .frame(maxWidth: 560, alignment: mine ? .trailing : .leading)
            if mine { avatar }
            if !mine { Spacer(minLength: pane ? 24 : 60) }
        }
    }

    static var aiAvatar: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.iconTile)
            .overlay(Text("AI").font(.appFixed(size: 9.5, weight: .bold)).foregroundStyle(Theme.claude))
            .frame(width: 28, height: 28)
    }

    /// 团队以客服身份插话（对方看到的是客服）；media：发的图片、文件（发送中的是文件名小卡）
    static func team<Media: View>(text: String, by: String, time: String, pane: Bool, failed: Bool,
                                  @ViewBuilder media: () -> Media = { EmptyView() }) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Spacer(minLength: pane ? 24 : 60)
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 6) {
                    DeskPill(text: by.isEmpty ? L("插话") : L("%@插话", by), kind: .soft)
                    if failed { DeskPill(text: L("没发出去"), kind: .solid) }
                    Text(failed ? time : L("%@ · 对方看到的是客服", time))
                        .lineLimit(1).truncationMode(.tail)   // 名字长、屏幕窄时截掉说明，不折成两行
                }
                .font(.ui(.caption2)).foregroundStyle(.tertiary)
                if !text.isEmpty {
                    Text(text).font(.ui(.subheadline)).lineSpacing(3).textSelection(.enabled)
                        .foregroundStyle(Theme.meText)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(Theme.meBubble, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                media()
            }
            .frame(maxWidth: 560, alignment: .trailing)
            Circle().fill(Theme.iconTile).frame(width: 28, height: 28)
                .overlay(Text(String((by.isEmpty ? L("我") : by).prefix(1)).uppercased()).font(.app(size: 11, weight: .semibold)).foregroundStyle(Theme.claude))
        }
    }

    /// 客服正在回复：右边一个虚线气泡「正在核实信息 ···」，和提问人那边看到的是同一句
    static func aiTyping(_ working: String, pane: Bool) -> some View {
        HStack(alignment: .center, spacing: 9) {
            Spacer(minLength: 0)
            if !working.isEmpty && !pane {
                Text("提问人看到同一句").font(.ui(.caption2)).foregroundStyle(.tertiary)
            }
            HStack(spacing: 7) {
                Text(working.isEmpty ? L("客服回复中") : DeskStyle.workingText(working)).lineLimit(1)
                DeskTyping()
            }
            .font(.ui(.footnote)).foregroundStyle(.secondary)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DeskStyle.hair2, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            aiAvatar
        }
    }
}

/// 消息里的图片（缩略图，点开看大图）、文件（点了取回打开）、没收到的（说明原因：链接过期、飞书没开下载权限……）
struct DeskMedia: KLView {
    @EnvModel private var model
    let conv: String
    let item: DeskItem
    var mine = false

    var klBody: some View {
        VStack(alignment: mine ? .trailing : .leading, spacing: 6) {
            if !item.images.isEmpty {
                MessageImages(key: conv, images: item.images, path: "/api/desk/media")
            }
            ForEach(item.files, id: \.ref) { file in
                Button {
                    FileOpener.shared.openStored(model, path: "/api/desk/media", query: ["key": conv, "ref": file.ref], name: file.name)
                } label: {
                    FileChip(name: file.name, size: file.size, mine: mine)
                        .foregroundStyle(mine ? Theme.meText : Color.primary)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(mine ? Theme.meBubble : Theme.botBubble, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(L("打开文件"))
            }
            ForEach(item.missing, id: \.self) { miss in
                VStack(alignment: .leading, spacing: 3) {
                    Label(miss.kind == "image" ? L("图片没收到") : L("文件「%@」没收到", miss.name.isEmpty ? L("文件") : miss.name),
                          systemImage: "exclamationmark.triangle")
                        .font(.ui(.footnote)).foregroundStyle(.secondary)
                    if !miss.error.isEmpty {
                        Text(L(miss.error)).font(.ui(.caption2)).foregroundStyle(.tertiary).lineLimit(3).textSelection(.enabled)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .frame(maxWidth: 360, alignment: .leading)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DeskStyle.hair2, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            }
        }
    }
}

/// 对话里的工单小卡：图标、「工单 T-0001 · 缺陷 · iPhone · 项目」、问题、状态；点了看工单
struct DeskTicketCard: KLView {
    @EnvModel private var model
    @Environment(\.deskNav) private var nav
    @Environment(\.openRoute) private var open
    let ticket: DeskTicket

    var klBody: some View {
        // 手机：推进工单详情（对话页是单独推进来的，拿不到工单页给的 deskNav，原来点了没反应，12-05 用户）
        Button { DeskStyle.phone ? open(.deskTicket(ticket.id)) : nav.ticket(ticket.id) } label: {
            HStack(spacing: 12) {
                Image(systemName: "doc.text").font(.app(size: 13, weight: .medium)).foregroundStyle(Theme.claude)
                    .frame(width: 32, height: 32)
                    .background(Theme.iconTile, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(meta).font(.ui(.caption)).foregroundStyle(.tertiary).lineLimit(1)
                    Text(ticket.title).font(.ui(.subheadline).weight(.semibold)).foregroundStyle(.primary).lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 6)
                DeskTicketPill(ticket: ticket, headline: true)
            }
            .padding(12)
            .frame(maxWidth: 480)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).hairlineBorder(DeskStyle.hair2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var meta: String {
        [L("工单 %@", ticket.id), ticket.kind, ticket.platform, ticket.project?.name ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// 宽屏对话右栏：页签「工单 / 提问人」。工单 = 这位提问人的全部工单（一个人一条对话，对话里可以有好几张）+「创建工单」，
/// 点一张在右栏里看详情、顶上「全部工单」按钮回列表（12-05 反馈：工单列表应该在工单页签下，点击查看详情）；提问人 = 资料
struct DeskConvSide: KLView {
    @EnvModel private var model
    @Environment(\.deskNav) private var nav
    let conv: DeskConv
    @State private var tab = "ticket"
    @State private var creating = false
    /// 工单页签里打开的那张；nil = 列表
    @State private var opened: String?

    var klBody: some View {
        let tickets = model.desk.tickets(of: conv)
        VStack(spacing: 0) {
            DeskTabs(items: [DeskTabs.Item(id: "ticket", title: tickets.isEmpty ? L("工单") : L("工单 · %lld", tickets.count)),
                             DeskTabs.Item(id: "asker", title: L("提问人"))], selection: $tab)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .overlay(alignment: .bottom) { DeskRule() }
            if tab == "asker" {
                asker
            } else if let opened, model.desk.state.ticket(opened) != nil {
                VStack(spacing: 0) {
                    // 返回：普通按钮大小、带返回图标，这一行只放它（12-06 反馈：原来的小字链接「太小了」）
                    HStack {
                        Button { withAnimation(.klSnappy) { self.opened = nil } } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "chevron.left").font(.app(size: 11, weight: .semibold))
                                Text(L("全部工单"))
                            }
                        }
                        .deskKite()
                        .keyboardShortcut(.cancelAction)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .overlay(alignment: .bottom) { DeskRule() }
                    DeskTicketDetail(id: opened, panel: true, compactActions: true)
                }
            } else {
                ticketList(tickets)
            }
        }
        .background(DeskStyle.side)
        .klOnChange(of: conv.id) { _, _ in opened = nil }
        .sheetPanel(isPresented: $creating) { DeskCreateTicketSheet(conv: conv).environment(\.appModelSlot, model) }
    }

    private func ticketList(_ tickets: [DeskTicket]) -> some View {
        var local = nav
        local.ticket = { id in withAnimation(.klSnappy) { opened = id } }
        return ScrollView {
            VStack(spacing: 6) {
                if tickets.isEmpty {
                    Text("还没有工单。客服排查确认是系统问题时会自动创建；需求类的会提醒你创建，也可以在这里自己创建。")
                        .font(.ui(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 4)
                }
                ForEach(tickets) { ticket in DeskTicketCard(ticket: ticket) }
                // 12-05 反馈：这里加创建工单，勾选相关聊天记录，自动开新会话处理
                Button { creating = true } label: {
                    Label(L("创建工单"), systemImage: "plus").frame(maxWidth: .infinity)
                }
                .deskKite(expand: true)
                .disabled(!model.desk.online)
                .padding(.top, 4)
            }
            .padding(12)
        }
        .environment(\.deskNav, local)
    }

    private var asker: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    DeskAvatar(conv: conv, size: 44, badge: true, ground: DeskStyle.side)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(conv.displayName).font(.app(size: 15, weight: .semibold))
                        Text(conv.placeLine).font(.ui(.caption)).foregroundStyle(.secondary)
                    }
                }
                .padding(16)
                DeskSection(title: L("提问人"), last: true) {
                    DeskKV(rows: [(L("渠道"), conv.channelName.isEmpty ? DeskChannel.kindName(conv.kind) : conv.channelName),
                                  (L("场合"), conv.group ? L("群聊") : L("私聊")),
                                  (L("首次联系"), DeskStyle.time(conv.createdAt)),
                                  (L("最近"), DeskStyle.time(conv.latest)),
                                  (L("工单"), "\(conv.tickets.count)")])
                }
            }
        }
    }
}

// MARK: - 并排接待

struct DeskSideBySide: KLView {
    @EnvModel private var model
    @State private var focus: String?

    var klBody: some View {
        let desk = model.desk
        let convs = desk.receiving + desk.justOpened
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                DeskOnlineStrip(convs: convs) { focus = $0 }
                Spacer(minLength: 8)
                Text("绿：对话中　主题色：要你介入　灰：打开了窗口未发言").font(.ui(.caption)).foregroundStyle(.tertiary)
                    .lineLimit(1).padding(.trailing, 12)
            }
            .background(DeskStyle.side)
            .overlay(alignment: .bottom) { DeskRule() }
            if convs.isEmpty {
                DeskEmpty(title: L("现在没有正在接待的对话"), detail: L("有人联系客服时，每人一列并排显示，最多 4 列。"))
            } else {
                GeometryReader { geo in
                    let columns = min(4, convs.count)
                    let width = max(300, geo.size.width / CGFloat(columns))
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: convs.count > 4) {
                            HStack(spacing: 0) {
                                ForEach(convs) { conv in
                                    DeskConvView(id: conv.id, header: true, pane: true)
                                        .frame(width: width)
                                        .overlay(alignment: .top) { if focus == conv.id { Rectangle().fill(DeskStyle.brand).frame(height: 2) } }
                                        .overlay(alignment: .trailing) { DeskRule(vertical: true) }
                                        .id(conv.id)
                                }
                            }
                        }
                        .klOnChange(of: focus) { _, id in if let id { withAnimation(.klSnappy) { proxy.scrollTo(id, anchor: .leading) } } }
                    }
                }
            }
        }
    }
}

// MARK: - 工单列表（手机）

struct DeskTicketList: KLView {
    @EnvModel private var model
    @Environment(\.deskNav) private var nav
    /// 从对话页右上角进来：这位提问人的对话；筛选默认只看他的工单，点筛选条去掉就是全部工单
    var conv: String? = nil
    /// 推进来的页面底下没有 Tab 栏，不用让出那么多
    var tabBar = true
    @State private var filter = "all"
    @State private var onlyConv = true
    @State private var picking: Set<String> = []

    var klBody: some View {
        let desk = model.desk
        let person = conv.flatMap { desk.state.conv($0) }
        let mine = Set(person?.tickets ?? [])
        let list = DeskTicketTable.sorted(desk.tickets(filter)).filter { person == nil || !onlyConv || mine.contains($0.id) }
        VStack(spacing: 0) {
            DeskFilterChips(filter: $filter, person: person.map { L("只看 %@", $0.displayName) }, onlyPerson: $onlyConv)
                .padding(.horizontal, 12).padding(.bottom, 8)
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(list) { ticket in
                        DeskTicketCardRow(ticket: ticket, picked: picking.contains(ticket.id), picking: !picking.isEmpty)
                            .onTapGesture {
                                if picking.isEmpty { nav.ticket(ticket.id) } else { toggle(ticket) }
                            }
                            .onLongPressGesture { if ticket.status == "review" { Haptics.tap(); toggle(ticket) } }
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel(Text("\(ticket.id) \(ticket.title)"))
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { if picking.isEmpty { nav.ticket(ticket.id) } else { toggle(ticket) } }
                            .accessibilityAction(named: Text("多选")) { toggle(ticket) }
                    }
                    if list.isEmpty && desk.loaded {
                        DeskEmpty(title: L("没有工单"), detail: L("客服排查确认是系统问题时，会以提问人的名义提交工单。"))
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, (picking.isEmpty ? 110 : 160) - (tabBar ? 0 : 84))
            }
            .tabBarScrollWatch()
        }
        .overlay(alignment: .bottom) {
            if !picking.isEmpty {
                // 浮在列表上的玻璃按钮（不垫磨砂底栏）
                DeskGlassGroup {
                    HStack(spacing: 10) {
                        Button(L("取消")) { picking = [] }.buttonStyle(DeskButtonStyle(big: true)).fixedSize(horizontal: true, vertical: false)
                        Button(L("标记完成（%lld）", picking.count)) { nav.complete(Array(picking)) }
                            .buttonStyle(DeskButtonStyle(primary: true, big: true))
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                .padding(.bottom, tabBar ? 84 : 0)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: DeskCompletePanel.finished)) { _ in picking = [] }
    }

    private func toggle(_ ticket: DeskTicket) {
        guard ticket.status == "review" else { return }
        if picking.contains(ticket.id) { picking.remove(ticket.id) } else { picking.insert(ticket.id) }
    }
}

/// 手机对话页右上角推进来的工单列表：同工单页的「工单」页签，筛选默认只看这位提问人；右上角「+」创建工单
struct DeskConvTickets: KLView {
    @EnvModel private var model
    @Environment(\.openRoute) private var open
    let conv: String
    @State private var completing: [String]?
    @State private var creating = false

    var klBody: some View {
        DeskTicketList(conv: conv, tabBar: false)
            .padding(.top, 8)
            .background(DeskStyle.content)
            .environment(\.deskNav, DeskNav(ticket: { open(.deskTicket($0)) }, conv: { open(.deskConv($0)) }, complete: { completing = $0 }))
            .sheet(isPresented: Binding(get: { completing != nil }, set: { if !$0 { completing = nil } })) {
                DeskCompletePanel(ids: completing ?? [], floating: false) { done in
                    completing = nil
                    if done { NotificationCenter.default.post(name: DeskCompletePanel.finished, object: nil) }
                }
            }
            .sheetPanel(isPresented: $creating) {
                if let conv = model.desk.state.conv(conv) { DeskCreateTicketSheet(conv: conv).environment(\.appModelSlot, model) }
            }
            .onAppear { model.desk.watchers += 1 }
            .onDisappear { model.desk.watchers = max(0, model.desk.watchers - 1) }
            .navigationTitle(L("工单"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { creating = true } label: { Image(systemName: "plus") }.accessibilityLabel(L("创建工单"))
                }
            }
            #endif
    }
}

/// 工单筛选：全部 / 待发版 / 要你介入 / 处理中 / 已完成 / 不处理（主程序的筛选胶囊，数字是角标）
struct DeskFilterChips: KLView {
    @EnvModel private var model
    @Binding var filter: String
    /// 对话页进来的工单列表：最前面一颗「只看 某某」，点一下去掉 / 加上
    var person: String? = nil
    var onlyPerson: Binding<Bool>? = nil

    var klBody: some View {
        let desk = model.desk
        KiteHScroll {
            HStack(spacing: 6) {
                if let person, let onlyPerson {
                    DeskFilterButton(title: person, selected: onlyPerson.wrappedValue) {
                        withAnimation(.klSnappy) { onlyPerson.wrappedValue.toggle() }
                    }
                }
                chip("all", L("全部"), 0)
                chip("review", L("待发版"), desk.tickets("review").count)
                chip("attention", L("要你介入"), desk.tickets("attention").count)
                chip("doing", L("处理中"), desk.tickets("doing").count)
                chip("done", L("已完成"), 0)
                chip("dropped", L("不处理"), 0)
            }
            .padding(.trailing, 8)
        }
        // 横向滚动区竖着也会尽量撑大：宽屏表格里会把表头和行挤到窗口中间（Mac 实测）
        .fixedSize(horizontal: false, vertical: true)
    }

    private func chip(_ value: String, _ title: String, _ count: Int) -> some View {
        DeskFilterButton(title: title, count: count, selected: filter == value) {
            withAnimation(.klSnappy) { filter = filter == value && value != "all" ? "all" : value }
        }
    }
}

/// 筛选按钮：主程序统一按钮（选中主题色亮起），数字是按钮里的角标
struct DeskFilterButton: View {
    let title: String
    var count = 0
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) { KiteLabel(title, badge: count) }
            .deskKite(prominent: selected)
            .deskSmall()
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 手机工单卡片：状态点 + 状态、问题、编号 · 类型 · 项目、提问人、处理进度
struct DeskTicketCardRow: KLView {
    @EnvModel private var model
    let ticket: DeskTicket
    let picked: Bool
    let picking: Bool

    var klBody: some View {
        HStack(alignment: .top, spacing: 10) {
            if picking {
                DeskCheck(on: picked, enabled: ticket.status == "review").padding(.top, 2)
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    DeskTicketStatus(ticket: ticket)
                    Spacer(minLength: 6)
                    Text(DeskStyle.time(ticket.updatedAt)).font(DeskStyle.listSmall).foregroundStyle(.tertiary)
                }
                Text(ticket.title).font(DeskStyle.listTitle).lineLimit(2)
                Text(DeskTicketRowText.who(model, ticket)).font(DeskStyle.listText).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 5) {
                    DeskPill(text: ticket.id)
                    if let project = ticket.project?.name, !project.isEmpty { DeskPill(text: project, symbol: "folder") }
                    if let feedback = ticket.feedback, !feedback.tests.isEmpty {
                        DeskPill(text: L("测试 %lld/%lld", feedback.passed, feedback.tests.count), kind: feedback.passed == feedback.tests.count ? .ok : .soft)
                    }
                }
            }
        }
        .padding(12)
        .background(picked ? DeskStyle.soft : DeskStyle.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// 状态列：点 + 字（待发版绿点、要你介入主题色、处理中灰、已完成绿、不处理灰）
struct DeskTicketStatus: View {
    let ticket: DeskTicket

    var body: some View {
        let color: Color = ticket.needsYou ? DeskStyle.brand : (ticket.status == "review" || ticket.status == "done") ? DeskStyle.ok : DeskStyle.gray
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(ticket.statusLabel).lineLimit(1)
        }
        .font(.ui(.footnote).weight(ticket.needsYou || ticket.status == "review" ? .semibold : .regular))
        .foregroundStyle(ticket.needsYou ? DeskStyle.brand : Color.primary)
    }
}

enum DeskTicketRowText {
    /// 「陈先生 等 3 人 · Claude Code · Win11」
    @MainActor static func who(_ model: AppModel, _ ticket: DeskTicket) -> String {
        var parts = [ticket.askers.count > 1 ? L("%@ 等 %lld 人", ticket.creator, ticket.askers.count) : ticket.creator]
        if let session = ticket.session { parts.append(sessionLine(session)) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    static func sessionLine(_ session: DeskSession) -> String {
        [Agents.info(session.agent.isEmpty ? nil : session.agent).name, session.project, session.machine]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// 处理进度那一格的字：待发版「已交付 · 改了什么」、处理中「2/4 开发中 · 已用 6 分钟」、要你介入写原因
    @MainActor static func progress(_ model: AppModel, _ ticket: DeskTicket) -> String {
        switch ticket.status {
        case "review":
            let change = ticket.feedback?.change ?? ""
            return change.isEmpty ? L("已交付，待发版") : L("已交付 · %@", change)
        case "done": return ticket.doneAt > 0 ? L("已完成 · %@", DeskStyle.time(ticket.doneAt)) : L("已完成")
        case "dropped": return L("不处理")
        default:
            if ticket.paused { return L("已暂停") }
            if ticket.needsYou { return ticket.attentionNote.isEmpty ? ticket.attentionLabel : ticket.attentionLabel + L("：") + L(ticket.attentionNote) }
            if ticket.session == nil { return ticket.attention == "assigning" ? L("正在指派…") : L("等指派") }
            var parts = [DeskTicketPill.stage(model, ticket) ?? L("处理中")]
            if let at = ticket.session?.at, at > 0 {
                let minutes = max(1, Int((Date().timeIntervalSince1970 * 1000 - at) / 60_000))
                parts.append(minutes < 60 ? L("已用 %lld 分钟", minutes) : L("已用 %lld 小时 %lld 分钟", minutes / 60, minutes % 60))
            }
            return parts.joined(separator: " · ")
        }
    }
}

/// 勾选框（主按钮色，同主程序「选中的勾」）
struct DeskCheck: View {
    let on: Bool
    var enabled = true

    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(on ? DeskStyle.action : Color.clear)
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(on ? DeskStyle.action : Color.secondary.opacity(0.6), lineWidth: 1.3))
            .overlay { if on { Image(systemName: "checkmark").font(.appFixed(size: 9, weight: .heavy)).foregroundStyle(.white) } }
            .frame(width: 15, height: 15)
            .opacity(enabled ? 1 : 0.3)
    }
}

// MARK: - 工单表（宽屏）

struct DeskTicketTable: KLView {
    @EnvModel private var model
    @Environment(\.openRoute) private var open
    @Environment(\.deskNav) private var nav
    @Binding var selected: String?
    @State private var filter = "all"
    @State private var query = ""
    /// 项目筛选：空 = 全部项目
    @State private var project = ""
    @State private var picked: Set<String> = []

    /// 列宽（表头和行共用）
    /// 右边开着详情时表格变窄：提问人、更新两列收起（详情里都有），让「问题」列能显示全
    private var compact: Bool { selected != nil }

    private enum Col {
        static let check: CGFloat = 30
        static let status: CGFloat = 96
        static let project: CGFloat = 128
        static let asker: CGFloat = 136
        static let progress: CGFloat = 196
        static let tests: CGFloat = 52
        static let time: CGFloat = 76
    }

    var klBody: some View {
        let list = rows
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                DeskFilterChips(filter: $filter).layoutPriority(-1)
                projectMenu
                Spacer(minLength: 0)
                DeskSearchField(placeholder: L("搜索编号、问题、提问人"), text: $query).frame(width: 220)
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 10)
            .fixedSize(horizontal: false, vertical: true)
            .overlay(alignment: .bottom) { DeskRule() }
            headerRow.fixedSize(horizontal: false, vertical: true)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(list) { ticket in row(ticket) }
                    if list.isEmpty && model.desk.loaded {
                        DeskEmpty(title: L("没有工单"), detail: L("客服排查确认是系统问题时，会以提问人的名义提交工单。")).frame(height: 260)
                    }
                }
                .padding(.horizontal, 8).padding(.top, 4)
                .padding(.bottom, picked.isEmpty ? 12 : 80)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .bottom) {
            if !picked.isEmpty { actionBar.transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(.klSnappy, value: picked.isEmpty)
        .onReceive(NotificationCenter.default.publisher(for: DeskCompletePanel.finished)) { _ in picked = [] }
        // 工单换了状态（别处点了已完成、会话回到处理中）：选中的里面不能再选的去掉
        .klOnChange(of: model.desk.state.tickets.filter { $0.status == "review" }.map(\.id)) { _, review in
            picked = picked.intersection(review)
        }
    }

    /// 待发版、要你介入的排最前
    static func sorted(_ list: [DeskTicket]) -> [DeskTicket] {
        func rank(_ t: DeskTicket) -> Int { t.status == "review" ? 0 : t.needsYou ? 1 : t.status == "doing" ? 2 : 3 }
        return list.sorted { rank($0) != rank($1) ? rank($0) < rank($1) : $0.updatedAt > $1.updatedAt }
    }

    private var projects: [String] {
        Array(Set(model.desk.state.tickets.compactMap { $0.project?.name }.filter { !$0.isEmpty })).sorted()
    }

    private var projectMenu: some View {
        Menu {
            Button { project = "" } label: { if project.isEmpty { Label(L("全部项目"), systemImage: "checkmark") } else { Text(L("全部项目")) } }
            if !projects.isEmpty { Divider() }
            ForEach(projects, id: \.self) { name in
                Button { project = name } label: { if project == name { Label(name, systemImage: "checkmark") } else { Text(name) } }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "folder")
                Text(project.isEmpty ? L("全部项目") : project).lineLimit(1)
                Image(systemName: "chevron.down").font(.app(size: 8.5, weight: .bold))
            }
            .kiteLook(prominent: !project.isEmpty)
        }
        .klMenuButtonStyle().menuIndicator(.hidden).buttonStyle(.plain).fixedSize()
    }

    private var rows: [DeskTicket] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return Self.sorted(model.desk.tickets(filter)
            .filter { project.isEmpty || $0.project?.name == project }
            .filter { q.isEmpty || $0.title.localizedCaseInsensitiveContains(q) || $0.id.localizedCaseInsensitiveContains(q)
                || $0.askers.contains { $0.name.localizedCaseInsensitiveContains(q) } })
    }

    private var headerRow: some View {
        HStack(spacing: 10) {
            Color.clear.frame(width: Col.check)
            Text("状态").frame(width: Col.status, alignment: .leading)
            Text("问题").frame(maxWidth: .infinity, alignment: .leading)
            Text("项目").frame(width: Col.project, alignment: .leading)
            if !compact { Text("提问人").frame(width: Col.asker, alignment: .leading) }
            Text("处理进度").frame(width: Col.progress, alignment: .leading)
            Text("测试").frame(width: Col.tests, alignment: .leading)
            if !compact { Text("更新").frame(width: Col.time, alignment: .leading) }
        }
        .font(.ui(.caption)).foregroundStyle(.tertiary).lineLimit(1)
        .padding(.horizontal, 16).frame(height: 32)
        .overlay(alignment: .bottom) { DeskRule() }
    }

    private func row(_ ticket: DeskTicket) -> some View {
        let on = picked.contains(ticket.id)
        let current = selected == ticket.id
        let fraction = DeskTicketPill.fraction(model, ticket)
        // 整行是一个按钮（点了右边出详情）；里面的勾选框是自己的按钮，点它只勾选
        return Button { selected = current ? nil : ticket.id } label: { HStack(spacing: 10) {
            Button { toggle(ticket) } label: { DeskCheck(on: on, enabled: ticket.status == "review").frame(width: Col.check, height: 30).contentShape(Rectangle()) }
                .buttonStyle(.plain).disabled(ticket.status != "review")
                .accessibilityLabel(Text(L("选择 %@", ticket.id)))
                .accessibilityAddTraits(on ? .isSelected : [])
            DeskTicketStatus(ticket: ticket).frame(width: Col.status, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(ticket.title).font(.ui(.subheadline).weight(.medium)).foregroundStyle(.primary).lineLimit(1)
                Text([ticket.id, ticket.kind, ticket.platform].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.ui(.caption)).foregroundStyle(.tertiary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(ticket.title)
            Group {
                if let name = ticket.project?.name, !name.isEmpty { DeskPill(text: name, symbol: "folder") } else { Text("—").foregroundStyle(.tertiary) }
            }
            .frame(width: Col.project, alignment: .leading)
            if !compact { HStack(spacing: 6) {
                HStack(spacing: -6) {
                    ForEach(Array(ticket.askers.prefix(2).enumerated()), id: \.offset) { _, asker in
                        Circle().fill(Theme.iconTile).frame(width: 20, height: 20)
                            .overlay(Text(String(asker.name.prefix(1)).uppercased()).font(.appFixed(size: 9, weight: .semibold)).foregroundStyle(Theme.claude))
                            .overlay(Circle().strokeBorder(DeskStyle.content, lineWidth: 1.5))
                    }
                }
                Text(ticket.askers.count > 1 ? L("%@ 等 %lld 人", ticket.creator, ticket.askers.count) : ticket.creator).lineLimit(1)
            }
            .font(.ui(.footnote)).foregroundStyle(.secondary)
            .frame(width: Col.asker, alignment: .leading) }
            VStack(alignment: .leading, spacing: 6) {
                Text(DeskTicketRowText.progress(model, ticket)).font(.ui(.caption)).foregroundStyle(ticket.needsYou ? DeskStyle.brand : Color.secondary).lineLimit(1)
                if let fraction, ticket.status != "done" {
                    DeskProgressBar(value: fraction, done: ticket.status == "review")
                }
            }
            .frame(width: Col.progress, alignment: .leading)
            .help(DeskTicketRowText.progress(model, ticket))
            Group {
                if let feedback = ticket.feedback, !feedback.tests.isEmpty {
                    Text("\(feedback.passed)/\(feedback.tests.count)")
                        .foregroundStyle(feedback.passed == feedback.tests.count ? DeskStyle.ok : DeskStyle.brand)
                } else {
                    Text("—").foregroundStyle(.tertiary)
                }
            }
            .font(.ui(.footnote).monospacedDigit())
            .frame(width: Col.tests, alignment: .leading)
            if !compact {
                Text(DeskStyle.time(ticket.updatedAt)).font(.ui(.caption)).foregroundStyle(.tertiary).lineLimit(1)
                    .frame(width: Col.time, alignment: .leading)
            }
        }
        .padding(.horizontal, 8).frame(minHeight: 54)
        .deskRow(selected: on || current)
        .overlay(alignment: .leading) {
            if ticket.needsYou { Capsule().fill(DeskStyle.brand).frame(width: 3).padding(.vertical, 14).offset(x: -4) }
        }
        .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(ticket.id) \(ticket.title)"))
        .accessibilityValue(Text(ticket.statusLabel))
        .accessibilityAddTraits(current ? .isSelected : [])
    }

    private func toggle(_ ticket: DeskTicket) {
        guard ticket.status == "review" else { return }
        if picked.contains(ticket.id) { picked.remove(ticket.id) } else { picked.insert(ticket.id) }
    }

    private var actionBar: some View {
        let tickets = picked.compactMap { model.desk.state.ticket($0) }
        let askers = Set(tickets.flatMap { $0.askers.map(\.conv) }).count
        let keys = tickets.compactMap { $0.session?.key }.filter { !$0.isEmpty }
        return HStack(spacing: 8) {
            Text(L("已选 %lld 张待发版工单", picked.count)).font(.ui(.subheadline).weight(.semibold))
            Text(L("涉及 %lld 位提问人 · 点「已完成」后客服逐一告知", count: askers)).font(.ui(.caption)).foregroundStyle(.tertiary)
                .lineLimit(1)
            Spacer(minLength: 8)
            // 选了几张就开几个处理会话（主窗口里一个个打开）；查看改动 = 处理会话的 Git 改动
            sessionsButton(L("打开会话"), keys: keys) { open(.chat($0)) }
            sessionsButton(L("查看改动"), keys: keys) { open(.changes($0)) }
            Button(L("取消")) { picked = [] }.deskKite().keyboardShortcut(.cancelAction)
            Button(L("已发版，标记完成")) { nav.complete(Array(picked).sorted()) }.deskKite(prominent: true)
        }
        .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 10)
        .frame(maxWidth: 860)
        .background(DeskStyle.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).hairlineBorder(DeskStyle.hair2))
        .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
        .padding(.horizontal, 18).padding(.bottom, 16)
    }

    /// 一张：直接打开；几张：菜单里挑
    @ViewBuilder
    private func sessionsButton(_ title: String, keys: [String], go: @escaping (String) -> Void) -> some View {
        if keys.count > 1 {
            Menu {
                ForEach(keys, id: \.self) { key in
                    let ticket = model.desk.state.tickets.first { $0.session?.key == key }
                    Button(ticket.map { "\($0.id) \($0.title)" } ?? key) { go(key) }
                }
            } label: {
                Text(title).kiteLook()
            }
            .klMenuButtonStyle().menuIndicator(.hidden).buttonStyle(.plain).fixedSize()
        } else {
            Button(title) { if let key = keys.first { go(key) } }.deskKite().disabled(keys.isEmpty)
        }
    }
}

// MARK: - 标记已完成

/// 宽屏浮在右下（操作栏上方，400 宽），窄屏放进半屏面板。
/// 测试报告一行（点「查看 ›」看完整报告）→ 告知原文（可改）→ 附带版本号 → 告知里加「更新到最新版本」开关 → 取消 / 已完成并告知
struct DeskCompletePanel: KLView {
    /// 完成了：选中的工单清掉
    static let finished = Notification.Name("KitelineDeskCompleted")

    @EnvModel private var model
    let ids: [String]
    var floating = true
    let done: (Bool) -> Void
    @State private var doneText = ""
    @State private var updateHint = ""
    @State private var withHint = true
    @State private var version = ""
    @State private var text = ""
    /// 告知原文手动改过：开关、版本号再变也不覆盖
    @State private var edited = false
    @State private var busy = false

    var klBody: some View {
        let tickets = ids.compactMap { model.desk.state.ticket($0) }
        let askers = Set(tickets.flatMap { $0.askers.map(\.conv) }).count
        VStack(alignment: .leading, spacing: 0) {
            Text(L("标记已完成 · %lld 项工单", count: tickets.count)).font(.ui(.body).weight(.semibold)).padding(.bottom, 4)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(testsLine(tickets)).lineLimit(2)
                    reportLink(tickets)
                }
                Text(L("确认已发版上线。客服会经原渠道告诉这 %lld 位提问人：", count: askers))
            }
            .font(.ui(.footnote)).foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 12)
            TextEditor(text: $text)
                .font(.ui(.footnote)).foregroundStyle(.secondary).lineSpacing(3)
                .klScrollContentBackground(.hidden)
                .frame(height: 84)
                .padding(.horizontal, 6).padding(.vertical, 5)
                .background(DeskStyle.field, in: RoundedRectangle(cornerRadius: DeskStyle.radius, style: .continuous))
                .klOnChange(of: text) { _, value in edited = value != composed }
                .accessibilityLabel(Text("告知原文"))
                .padding(.bottom, 10)
            field(L("附带版本号")) {
                TextField(L("不附带"), text: $version).textFieldStyle(.plain).multilineTextAlignment(.trailing)
                    .font(.ui(.subheadline)).frame(maxWidth: 200)
            }
            field(L("告知里加「更新到最新版本」"), last: true) {
                DeskSwitch(on: $withHint)
            }
            HStack(spacing: 6) {
                Spacer()
                Button(L("取消")) { done(false) }.buttonStyle(DeskButtonStyle()).keyboardShortcut(.cancelAction)
                // 告知原文里能换行：确认用 ⌘↩，单按回车留给输入框
                Button(L("已完成并告知")) { submit() }
                    .buttonStyle(DeskButtonStyle(primary: true)).disabled(busy || tickets.isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
            }
            .padding(.top, 12)
        }
        .padding(DialogMetric.pad)
        .background {
            if floating {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DeskStyle.card)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).hairlineBorder(DeskStyle.hair2))
                    .shadow(color: .black.opacity(0.35), radius: 30, y: 18)
            }
        }
        #if !KITELINE_MAC
        .padding(.top, floating ? 0 : 8)
        // 手机上是半屏面板：内容靠上（不然在半屏里上下居中，顶上空一大块）
        .frame(maxHeight: floating ? nil : .infinity, alignment: .top)
        #endif
        .klPresentationDetents([.medium])
        .task { await loadTexts() }
        .klOnChange(of: withHint) { _, _ in if !edited { text = composed } }
        .klOnChange(of: version) { _, _ in if !edited { text = composed } }
    }

    private func field<Content: View>(_ title: String, last: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.ui(.subheadline)).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 8)
            content()
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { if !last { DeskRule() } }
    }

    /// 「测试报告：T-0154 5/5 通过 · T-0151 3/3 通过」
    private func testsLine(_ tickets: [DeskTicket]) -> String {
        let parts = tickets.map { t in t.feedback.map { L("%@ %lld/%lld 通过", t.id, $0.passed, $0.tests.count) } ?? t.id }
        return L("测试报告：%@", parts.joined(separator: " · "))
    }

    @ViewBuilder
    private func reportLink(_ tickets: [DeskTicket]) -> some View {
        let reports = tickets.compactMap { t -> (DeskTicket, DeskFile)? in t.feedback?.report.map { (t, $0) } }
        if reports.count == 1, let (ticket, report) = reports.first {
            Button(L("查看 ›")) { openReport(ticket, report) }.buttonStyle(.plain).foregroundStyle(DeskStyle.brand)
        } else if reports.count > 1 {
            Menu {
                ForEach(reports, id: \.0.id) { ticket, report in
                    Button(L("工单 %@ 测试报告", ticket.id)) { openReport(ticket, report) }
                }
            } label: {
                Text("查看 ›").foregroundStyle(DeskStyle.brand)
            }
            .klMenuButtonStyle().menuIndicator(.hidden).buttonStyle(.plain).fixedSize()
        }
    }

    private func openReport(_ ticket: DeskTicket, _ report: DeskFile) {
        PageOpener.shared.open(model, key: report.key.isEmpty ? (ticket.session?.key ?? "") : report.key, ref: report.ref,
                               title: L("工单 %@ 测试报告", ticket.id))
    }

    /// 按设置里的告知原文 +「更新到最新版本即可。」+ 版本号拼出来（团队可以再改）
    private var composed: String {
        // 12-05 反馈：工单只在内部流转，告诉对方「您之前反馈的「具体问题」，我们已经处理好了……」，不提工单。
        // {问题} 换成这张工单对方的说法（选了几张时留着，引擎按每张工单换）；{更新} 换成更新提示 + 版本号
        let base = DeskCompletePanel.template(doneText)
        let hint = withHint ? (updateHint.isEmpty ? L("更新到最新版本即可。") : updateHint) : ""
        let tail = version.trimmingCharacters(in: .whitespaces).isEmpty ? "" : L("最新版本：%@。", version.trimmingCharacters(in: .whitespaces))
        // 中文句子直接接；英文句子之间空一格
        let update = [hint, tail].filter { !$0.isEmpty }.reduce("") { text, part in
            guard let last = text.last else { return part }
            return text + ("。！？；.!?".contains(last) ? "" : " ") + part
        }
        let tickets = ids.compactMap { model.desk.state.ticket($0) }
        var text = base
        // {处理}：处理会话交付时写的给提问人看的处理结果（12-06 反馈：「可以吧怎么处理的，结果跟用户同步下」）
        if tickets.count == 1 {
            text = text.replacingOccurrences(of: "{问题}", with: tickets[0].askText).replacingOccurrences(of: "{处理}", with: tickets[0].tellText)
        }
        if text.contains("{更新}") {
            // 中文句号后直接接下一句；英文要空一格
            return text.replacingOccurrences(of: "{更新}", with: update.isEmpty ? "" : update + ("。！？".contains(update.last!) ? "" : " "))
        }
        return [text, update].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// 设置里的告知原文；没写或还是老默认（「您反馈的问题已处理。」、12-05 那版没有 {处理} 的）的用新默认
    static func template(_ saved: String) -> String {
        saved.isEmpty || oldDefaults.contains(saved) ? L("您之前反馈的「{问题}」，我们已经处理好了{处理}。{更新}请您再留意，有问题随时反馈。") : saved
    }
    static let oldDefaults = ["您反馈的问题已处理。", "您之前反馈的「{问题}」，我们已经处理好了。{更新}请您再留意，有问题随时反馈。"]

    private func loadTexts() async {
        if let reply = try? await model.api.get("/api/desk/config"), let config = reply["config"] as? [String: Any] {
            doneText = config["doneText"] as? String ?? ""
            updateHint = config["updateHint"] as? String ?? ""
            withHint = config["doneUpdateHint"] as? Bool ?? true
        }
        if !edited { text = composed }
    }

    private func submit() {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = true
        Task {
            var body: [String: Any] = ["tickets": ids, "notify": true, "updateHint": withHint]
            if !message.isEmpty { body["text"] = message }
            let error = await model.desk.post("/api/desk/complete", body, api: model.api)
            busy = false
            if let error { model.flash(error); return }
            model.flash(L("已完成，客服正在告知提问人"))
            done(true)
        }
    }
}

/// 设置页的开关（系统开关在窗口不在前台时发灰）：开是主按钮色，同主程序「开关」
struct DeskToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.label
            DeskSwitch(on: configuration.$isOn)
        }
    }
}

struct DeskSwitch: View {
    @Binding var on: Bool

    var body: some View {
        Button { withAnimation(.klSnappy) { on.toggle() } } label: {
            Capsule().fill(on ? DeskStyle.action : Color.primary.opacity(0.14))
                .overlay(alignment: on ? .trailing : .leading) {
                    Circle().fill(Color.white).frame(width: 14, height: 14).shadow(color: .black.opacity(0.18), radius: 1, y: 0.5).padding(2)
                }
                .frame(width: 30, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityValue(Text(on ? L("开") : L("关")))
    }
}

// MARK: - 工单详情

struct DeskTicketDetail: KLView {
    @EnvModel private var model
    @Environment(\.openRoute) private var open
    @Environment(\.deskNav) private var nav
    let id: String
    /// 宽屏右栏（不是推进来的整页）
    var panel = false
    /// 对话页右栏
    var compactActions = false
    var close: (() -> Void)? = nil
    @State private var confirmDrop = false
    /// 手机上推进来的详情拿不到工单页的 deskNav（推进的页面不在它下面）：标记完成的面板在这里自己弹
    @State private var completingHere: [String]?
    /// 改指派：客服设置里的指派规则（index 是在 config.assign 里的位置，电脑按它取规则；没填项目文件夹的不列）
    @State private var rules: [(index: Int, rule: [String: Any])] = []
    @State private var busy = false

    var klBody: some View {
        if let ticket = model.desk.state.ticket(id) {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        head(ticket)
                        cards(ticket).padding(.horizontal, 16).padding(.bottom, 4)
                        DeskSection(title: nil) { DeskKV(rows: infoRows(ticket)) }
                        if !ticket.detail.isEmpty {
                            DeskSection(title: L("排查结论 · 仅团队可见")) {
                                Text(ticket.detail).font(.ui(.footnote)).foregroundStyle(.secondary).lineSpacing(3).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 10).padding(.vertical, 8)
                                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: DeskStyle.radius + 2, style: .continuous))
                            }
                        }
                        if !ticket.images.isEmpty {
                            // 提问人发的截图：建单时自动带上，指派时也交给处理会话
                            DeskSection(title: L("提问人的截图")) {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(Array(Dictionary(grouping: ticket.images, by: \.conv).sorted { $0.key < $1.key }), id: \.key) { conv, shots in
                                        MessageImages(key: conv, images: shots.map { ChatImage(ref: $0.ref, name: $0.name) }, path: "/api/desk/media")
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        if let feedback = ticket.feedback { feedbackSection(ticket, feedback) }
                        if !panel, ticket.status == "doing" {
                            DeskSection(title: L("处理")) {
                                DeskGlassGroup {
                                    HStack(spacing: 8) {
                                        Button(ticket.paused ? L("继续") : L("暂停")) { Task { await pause(ticket, !ticket.paused) } }
                                            .buttonStyle(DeskButtonStyle(block: true)).disabled((ticket.session?.key ?? "").isEmpty || busy)
                                        reassignMenu(ticket)
                                        Button(L("不处理")) { confirmDrop = true }.buttonStyle(DeskButtonStyle(block: true))
                                    }
                                }
                            }
                        }
                        DeskSection(title: L("进度记录"), last: true) { history(ticket) }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { if !panel { bottomBar(ticket) } }
                if panel { panelActions(ticket) }
            }
            #if os(iOS)
            .toolbar {
                if !panel {
                    // 右上角不放状态：导航栏右边会被系统包成玻璃圆钮，看着像能点的按钮（12-05 反馈：「到底是标签还是按钮」）；状态在下面第一行
                    ToolbarItem(placement: .principal) { Text(L("工单 %@", ticket.id)).font(.ui(.subheadline).weight(.semibold)) }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .task { await loadRules() }
            #if os(iOS)
            // 推进来的整页详情自己订阅工单更新：推进后下面的工单页 / 对话页已消失、不再刷新，
            // 不登记的话处理会话交付了这里还停在「处理中」和旧的会话反馈（12-06 发版前 iPhone 实测发现）
            .onAppear { if !panel { model.desk.watchers += 1 } }
            .onDisappear { if !panel { model.desk.watchers = max(0, model.desk.watchers - 1) } }
            .task { if !panel { await model.desk.refresh(model.api) } }
            #endif
            // 标记完成的面板挂在整页上：完成后底栏换掉，面板不能跟着被拆掉
            .sheet(isPresented: Binding(get: { completingHere != nil }, set: { if !$0 { completingHere = nil } })) {
                DeskCompletePanel(ids: completingHere ?? [], floating: false) { done in
                    completingHere = nil
                    if done { NotificationCenter.default.post(name: DeskCompletePanel.finished, object: nil) }
                }
                .environment(\.appModelSlot, model)
            }
            .alert(L("不处理这张工单？"), isPresented: $confirmDrop) {
                Button(L("不处理"), role: .destructive) {
                    Task { if let error = await model.desk.post("/api/desk/drop", ["ticket": ticket.id], api: model.api) { model.flash(error) } }
                }
                Button(L("取消"), role: .cancel) {}
            } message: {
                Text("工单会移到「不处理」，不会告知提问人；处理会话不会被关闭。")
            }
        } else {
            DeskEmpty(title: L("没有这张工单"), detail: "")
        }
    }

    private func head(_ ticket: DeskTicket) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text([ticket.id, ticket.kind].filter { !$0.isEmpty }.joined(separator: " · ")).font(.ui(.caption)).foregroundStyle(.tertiary)
                Spacer()
                DeskTicketPill(ticket: ticket, headline: true)
                if let close {
                    Button(action: close) { Image(systemName: "xmark").font(.app(size: 10, weight: .bold)).foregroundStyle(.secondary).frame(width: 22, height: 22).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityLabel(Text("关闭"))
                }
            }
            Text(ticket.title).font(.app(size: panel ? 16 : 18, weight: .semibold)).lineSpacing(2).textSelection(.enabled)
            if ticket.needsYou, !ticket.attentionNote.isEmpty {
                Text(ticket.attentionLabel + L("：") + L(ticket.attentionNote)).font(.ui(.caption)).foregroundStyle(DeskStyle.brand)
            }
            if ticket.status != "dropped" { stepper(ticket).padding(.top, 8) }
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 12)
    }

    /// 四步横排：已创建 → 处理中 → 待发版 → 已完成
    private func stepper(_ ticket: DeskTicket) -> some View {
        let step: Int = ticket.status == "done" ? 4 : ticket.status == "review" ? 3 : 2
        let titles = [L("已创建"), L("处理中"), L("待发版"), L("已完成")]
        return HStack(alignment: .top, spacing: 0) {
            ForEach(0..<4, id: \.self) { index in
                let done = index + 1 < step || step == 4
                let current = index + 1 == step && step < 4
                VStack(spacing: 6) {
                    ZStack {
                        HStack(spacing: 0) {
                            Rectangle().fill(index == 0 ? Color.clear : (index < step ? DeskStyle.brand : DeskStyle.hair2)).frame(height: 2)
                            Rectangle().fill(index == 3 ? Color.clear : (index + 1 < step ? DeskStyle.brand : DeskStyle.hair2)).frame(height: 2)
                        }
                        stepMark(done: done, current: current)
                    }
                    Text(titles[index]).font(.ui(.caption2).weight(current || done ? .semibold : .regular))
                        .foregroundStyle(current || done ? Color.primary : Color.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private func stepMark(done: Bool, current: Bool) -> some View {
        if done {
            Circle().fill(DeskStyle.brand).frame(width: 16, height: 16)
                .overlay(Image(systemName: "checkmark").font(.appFixed(size: 7.5, weight: .heavy)).foregroundStyle(.white))
        } else if current {
            Circle().fill(DeskStyle.side).frame(width: 16, height: 16)
                .overlay(Circle().strokeBorder(DeskStyle.brand, lineWidth: 2))
                .overlay(Circle().fill(DeskStyle.brand).frame(width: 6, height: 6))
        } else {
            Circle().fill(DeskStyle.side).frame(width: 16, height: 16).overlay(Circle().strokeBorder(DeskStyle.hair2, lineWidth: 2))
        }
    }

    /// 项目卡、处理会话卡（带阶段进度条，点了打开会话）
    @ViewBuilder
    private func cards(_ ticket: DeskTicket) -> some View {
        VStack(spacing: 8) {
            if let project = ticket.project, let name = project.name, !name.isEmpty {
                card(symbol: "folder", title: name,
                     detail: [project.machine ?? "", project.cwd.map { Self.shortPath($0) } ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
            }
            if let session = ticket.session, !session.key.isEmpty {
                let live = model.sessions.first { $0.key == session.key }
                Button { open(.chat(session.key)) } label: {
                    card(symbol: "terminal", title: live?.title ?? (session.title.isEmpty ? L("处理会话") : session.title),
                         detail: [Agents.info(session.agent.isEmpty ? nil : session.agent).name, progress(ticket, session)].filter { !$0.isEmpty }.joined(separator: " · "),
                         chevron: true, fraction: DeskTicketPill.fraction(model, ticket), done: ticket.status == "review" || ticket.status == "done")
                }
                .buttonStyle(.plain)
                .help(L("打开处理会话"))
            } else if ticket.status == "doing" {
                card(symbol: "arrow.triangle.branch", title: ticket.attention == "assigning" ? L("正在指派…") : L("还没开处理会话"),
                     detail: ticket.attention == "assigning" ? L("正在按规则指派、开会话……") : L("自动指派没成：%@", L(ticket.attentionNote)))
            }
        }
    }

    private func card(symbol: String, title: String, detail: String, chevron: Bool = false, fraction: Double? = nil, done: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.app(size: 12, weight: .medium)).foregroundStyle(Theme.claude)
                    .frame(width: 28, height: 28).background(Theme.iconTile, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.ui(.footnote).weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                    if !detail.isEmpty { Text(detail).font(.ui(.caption2)).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
                if chevron { Image(systemName: "chevron.right").font(.app(size: 10, weight: .semibold)).foregroundStyle(.tertiary) }
            }
            if let fraction { DeskProgressBar(value: fraction, done: done) }
        }
        .padding(10)
        .background(DeskStyle.content, in: RoundedRectangle(cornerRadius: DeskStyle.radius + 2, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DeskStyle.radius + 2, style: .continuous).hairlineBorder(DeskStyle.hair))
        .contentShape(Rectangle())
    }

    /// 路径只留最后两段：~/…/work/order-service
    static func shortPath(_ path: String) -> String {
        let parts = path.split(separator: "/")
        return parts.count > 2 ? "…/" + parts.suffix(2).joined(separator: "/") : path
    }

    /// 创建人（客服代为提交 · 10:26）、同样反馈、影响端、指派、告诉提问人
    private func infoRows(_ ticket: DeskTicket) -> [DeskKV.Row] {
        var rows = [DeskKV.Row(L("创建人"), L("%@（客服代为提交 · %@）", ticket.creator, DeskStyle.time(ticket.createdAt)))]
        let others = ticket.askers.dropFirst()
        if !others.isEmpty {
            rows.append(DeskKV.Row(L("同样反馈"), others.map(\.name).joined(separator: "、"), link: true, action: { nav.conv(others.first!.conv) }))
        }
        if let project = ticket.project, let name = project.name, !name.isEmpty {
            rows.append(DeskKV.Row(L("项目"), [name, project.machine ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")))
        }
        if !ticket.platform.isEmpty { rows.append(DeskKV.Row(L("影响端"), ticket.platform)) }
        if let session = ticket.session, !session.key.isEmpty {
            // 项目里没有对得上的规则、直接开在项目里的：rule 是项目名
            let inProject = !session.rule.isEmpty && session.rule == ticket.project?.name
            rows.append(DeskKV.Row(L("指派"), inProject ? L("直接开在项目里") : session.rule.isEmpty ? L("按规则自动指派") : L("按规则「%@」", L(session.rule))))
            let place = [session.project, session.machine].filter { !$0.isEmpty }.joined(separator: " · ")
            if !place.isEmpty { rows.append(DeskKV.Row(L("在哪处理"), place, dim: true)) }
        }
        if !ticket.plain.isEmpty { rows.append(DeskKV.Row(L("告诉提问人"), ticket.plain)) }
        return rows
    }

    /// 「2/4 开发中 · 已用 6 分钟」
    private func progress(_ ticket: DeskTicket, _ session: DeskSession) -> String {
        var parts: [String] = []
        switch ticket.status {
        case "review": parts.append(L("处理完成，待发版"))
        case "done": parts.append(L("已完成"))
        case "dropped": parts.append(L("不处理"))
        default:
            if ticket.paused { parts.append(L("已暂停")) }
            else if ticket.needsYou { parts.append(ticket.attentionLabel) }
            else { parts.append(DeskTicketPill.stage(model, ticket) ?? L("处理中")) }
        }
        let end = ticket.status == "doing" ? Date().timeIntervalSince1970 * 1000 : (ticket.feedback?.at ?? ticket.doneAt)
        if session.at > 0, end > session.at {
            let minutes = max(1, Int((end - session.at) / 60_000))
            parts.append(minutes < 60 ? L("已用 %lld 分钟", minutes) : L("已用 %lld 小时 %lld 分钟", minutes / 60, minutes % 60))
        }
        return parts.joined(separator: " · ")
    }

    private func feedbackSection(_ ticket: DeskTicket, _ feedback: DeskFeedback) -> some View {
        let key = ticket.session?.key ?? feedback.report?.key ?? ""
        return Group {
            DeskSection(title: L("会话反馈")) {
                VStack(alignment: .leading, spacing: 6) {
                    if !feedback.cause.isEmpty { Text(L("原因：%@", feedback.cause)) }
                    if !feedback.change.isEmpty { Text(L("改了什么：%@", feedback.change)) }
                    if !feedback.tell.isEmpty { Text(L("告知提问人：%@", feedback.tell)) }
                }
                .font(.ui(.footnote)).foregroundStyle(.secondary).lineSpacing(3).textSelection(.enabled)
            }
            DeskSection(title: L("测试报告"), trailing: L("%lld / %lld 通过", feedback.passed, feedback.tests.count),
                        trailingColor: feedback.passed == feedback.tests.count ? DeskStyle.ok : DeskStyle.brand) {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(feedback.tests.enumerated()), id: \.offset) { _, test in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: test.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(test.ok ? DeskStyle.ok : DeskStyle.brand).font(.ui(.footnote))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(test.name).font(.ui(.footnote))
                                if !test.result.isEmpty, test.result != "通过" {
                                    Text(test.result).font(.ui(.caption)).foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                    HStack(alignment: .bottom, spacing: 6) {
                        ForEach(Array(feedback.shots.prefix(4).enumerated()), id: \.offset) { _, shot in
                            RemoteImage(path: "/api/media", query: ["key": shot.key.isEmpty ? key : shot.key, "ref": shot.ref], variant: .thumb)
                                .frame(width: 64, height: 42).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).hairlineBorder(DeskStyle.hair2))
                        }
                        Spacer(minLength: 0)
                        if let report = feedback.report {
                            Button(L("完整报告 ›")) {
                                PageOpener.shared.open(model, key: report.key.isEmpty ? key : report.key, ref: report.ref,
                                                       title: L("工单 %@ 测试报告", ticket.id))
                            }
                            .buttonStyle(.plain).font(.ui(.caption)).foregroundStyle(DeskStyle.brand)
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    /// 右栏底部固定的操作：一个大按钮（处理中「打开处理会话」、待发版「已发版，标记完成」），下面三格「暂停 / 改指派 / 不处理」
    @ViewBuilder
    private func panelActions(_ ticket: DeskTicket) -> some View {
        let key = ticket.session?.key ?? ""
        if ticket.status == "doing" || ticket.status == "review" || !key.isEmpty {
            VStack(spacing: 6) {
                if ticket.status == "review" {
                    Button(L("已发版，标记完成")) { nav.complete([ticket.id]) }.buttonStyle(DeskButtonStyle(primary: true, block: true))
                } else if ticket.status == "doing" {
                    // 处理中也能直接标记完成（会话做完了、没再交付时；12-05 用户）
                    HStack(spacing: 6) {
                        if !key.isEmpty { Button(L("打开处理会话")) { open(.chat(key)) }.buttonStyle(DeskButtonStyle(block: true)) }
                        Button(L("标记完成")) { nav.complete([ticket.id]) }.buttonStyle(DeskButtonStyle(primary: true, block: true))
                    }
                } else if !key.isEmpty {
                    Button(L("打开处理会话")) { open(.chat(key)) }.buttonStyle(DeskButtonStyle(block: true))
                }
                if ticket.status == "doing" || ticket.status == "review" {
                    HStack(spacing: 6) {
                        if ticket.status == "review" {
                            Button(L("打开会话")) { open(.chat(key)) }.buttonStyle(DeskButtonStyle(block: true)).disabled(key.isEmpty)
                        } else {
                            Button(ticket.paused ? L("继续") : L("暂停")) { Task { await pause(ticket, !ticket.paused) } }
                                .buttonStyle(DeskButtonStyle(block: true)).disabled(key.isEmpty || busy)
                        }
                        reassignMenu(ticket)
                        Button(L("不处理")) { confirmDrop = true }.buttonStyle(DeskButtonStyle(block: true))
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .overlay(alignment: .top) { DeskRule() }
        }
    }

    /// 改指派：重新开（按规则 / 直接在 VS Code 里开），或选一条指派规则按它重新开处理会话（旧会话留着，不会关）；
    /// 还没开处理会话（自动指派没成功）时按钮叫「开会话处理」（12-03 反馈：没自动指派成功，要能自动带着问题开新会话）
    private func reassignMenu(_ ticket: DeskTicket) -> some View {
        let label = ticket.session == nil ? L("开会话处理") : L("改指派")
        return Menu {
            Section(L("带着工单内容开一个新的处理会话")) {
                Button(L("按指派规则重新开")) { Task { await reassign(ticket, rule: nil) } }
                Button(L("在 VS Code 里打开")) { Task { await reassign(ticket, rule: nil, editor: true) } }
            }
            if rules.isEmpty {
                Text("客服设置里还没有指派规则")
            } else {
                Section(L("按这条规则重新开处理会话")) {
                    ForEach(rules, id: \.index) { item in
                        Button(DeskTicketDetail.ruleTitle(item.rule)) { Task { await reassign(ticket, rule: item.index) } }
                    }
                }
            }
        } label: {
            #if os(macOS)
            Text(label).lineLimit(1).frame(maxWidth: .infinity).kiteLook(size: .regular)
            #else
            Text(label).font(.ui(.footnote).weight(.medium)).foregroundStyle(.primary).lineLimit(1)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 32)
                .deskGlass(in: Capsule(), interactive: true)
                .contentShape(Capsule())
            #endif
        }
        .klMenuButtonStyle().menuIndicator(.hidden).buttonStyle(.plain)
        .disabled(busy)
    }

    /// 「缺陷 · 手机端 → Claude Code · ccpulse · Mac Studio」
    static func ruleTitle(_ rule: [String: Any]) -> String {
        let when = [rule["kind"] as? String ?? "", rule["platform"] as? String ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        let agent = (rule["agent"] as? String).flatMap { $0.isEmpty ? nil : Agents.info($0).name } ?? "Claude Code"
        let project = ((rule["cwd"] as? String ?? "") as NSString).lastPathComponent
        let machine = rule["machine"] as? String ?? ""
        let target = [agent, project, machine.isEmpty ? L("本机") : L(machine)].filter { !$0.isEmpty }.joined(separator: " · ")
        return (when.isEmpty ? L("其他") : when) + " → " + target
    }

    private func loadRules() async {
        guard let reply = try? await model.api.get("/api/desk/config"), let config = reply["config"] as? [String: Any] else { return }
        rules = (config["assign"] as? [[String: Any]] ?? []).enumerated()
            .filter { !(($0.element["cwd"] as? String) ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
            .map { (index: $0.offset, rule: $0.element) }
    }

    private func reassign(_ ticket: DeskTicket, rule: Int?, editor: Bool = false) async {
        busy = true
        defer { busy = false }
        var body: [String: Any] = ["ticket": ticket.id]
        if let rule { body["rule"] = rule }
        if editor { body["editor"] = true }
        if let error = await model.desk.post("/api/desk/assign", body, api: model.api) { model.flash(error); return }
        model.flash(editor ? L("正在 VS Code 里打开处理会话") : rule == nil ? L("正在开处理会话") : L("正在按新规则开处理会话"))
    }

    /// 暂停 = 中断处理会话（同会话页的停止）并记成「已暂停」；继续 = 清掉暂停、让会话接着做
    private func pause(_ ticket: DeskTicket, _ paused: Bool) async {
        guard let key = ticket.session?.key, !key.isEmpty else { return }
        busy = true
        defer { busy = false }
        if paused {
            _ = try? await model.api.post("/api/key", ["key": key], body: ["key": "esc"])
        }
        if let error = await model.desk.post("/api/desk/pause", ["ticket": ticket.id, "paused": paused], api: model.api) { model.flash(error); return }
        if paused {
            model.flash(L("已暂停处理会话"))
        } else {
            _ = model.send(key, text: L("继续处理这张工单。"), images: [])
            model.flash(L("已让处理会话继续"))
        }
    }

    /// 底部浮在内容上的玻璃按钮（不再垫一条磨砂底栏）：打开会话 + 主操作。
    /// 处理中也能直接「标记完成」（12-05 反馈：会话已经做完了还显示处理中，只能改指派，走不通）；不处理挪到上面「处理」里
    @ViewBuilder
    private func bottomBar(_ ticket: DeskTicket) -> some View {
        let key = ticket.session?.key ?? ""
        if !key.isEmpty || ticket.status == "review" || ticket.status == "doing" {
            DeskGlassGroup {
                HStack(spacing: 10) {
                    if !key.isEmpty {
                        // 不撑开：旁边主按钮字长、优先级高，会把它挤成一个空方块（iPhone 实测）
                        Button(L("打开会话")) { open(.chat(key)) }.buttonStyle(DeskButtonStyle(big: true)).fixedSize(horizontal: true, vertical: false)
                    }
                    if ticket.status == "review" {
                        Button(L("已发版，标记完成")) { completingHere = [ticket.id] }.buttonStyle(DeskButtonStyle(primary: true, big: true)).layoutPriority(1)
                    } else if ticket.status == "doing" {
                        Button(L("标记完成")) { completingHere = [ticket.id] }.buttonStyle(DeskButtonStyle(primary: true, big: true)).layoutPriority(1)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 8)
        }
    }

    /// 进度记录：建单时间、交付时间、完成时间 + 处理过程里的事件（最近 8 条）
    private func history(_ ticket: DeskTicket) -> some View {
        var events: [(Double, String)] = ticket.history.suffix(8).map { ($0.ts, $0.text) }
        if events.isEmpty {
            events.append((ticket.createdAt, L("已创建，已告知%@", ticket.creator)))
            if let at = ticket.feedback?.at, at > 0 { events.append((at, L("处理完成，待发版"))) }
            if ticket.doneAt > 0 { events.append((ticket.doneAt, L("已完成"))) }
        }
        return VStack(alignment: .leading, spacing: 8) {
            if ticket.status == "dropped" {
                Text("已标为不处理").font(.ui(.footnote)).foregroundStyle(.secondary)
            }
            ForEach(Array(events.reversed().enumerated()), id: \.offset) { index, event in
                HStack(alignment: .top, spacing: 10) {
                    Circle().fill(index == 0 ? DeskStyle.brand : DeskStyle.hair2).frame(width: 6, height: 6).padding(.top, 5)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(event.1).font(.ui(.footnote)).foregroundStyle(index == 0 ? .primary : .secondary)
                        Text(DeskStyle.time(event.0)).font(.ui(.caption2)).foregroundStyle(.tertiary)
                    }
                }
            }
            if ticket.status == "review" && ticket.doneAt == 0 {
                Text(L("发版上线后点「已完成」，客服告诉%@「您之前反馈的「%@」，我们已经处理好了」", ticket.creator, ticket.askText)).font(.ui(.caption2)).foregroundStyle(.tertiary)
            }
        }
    }
}

// MARK: - 小部件

struct DeskSection<Content: View>: View {
    /// nil = 没有小标题
    let title: String?
    var trailing: String? = nil
    var trailingColor: Color = .secondary
    var last = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                HStack {
                    Text(title).font(.ui(.caption).weight(.semibold)).foregroundStyle(.tertiary)
                    Spacer()
                    if let trailing { Text(trailing).font(.ui(.caption)).foregroundStyle(trailingColor) }
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .overlay(alignment: .top) { if title != nil { DeskRule().padding(.horizontal, 16) } }
        .padding(.bottom, last ? 8 : 0)
    }
}

/// 两列的小表（左列 70 宽灰字）；一行可以是链接（主题色，点了打开）或灰字补充
struct DeskKV: View {
    struct Row {
        var label: String
        var value: String
        var link = false
        var dim = false
        var action: (() -> Void)? = nil

        init(_ label: String, _ value: String, link: Bool = false, dim: Bool = false, action: (() -> Void)? = nil) {
            self.label = label; self.value = value; self.link = link; self.dim = dim; self.action = action
        }
    }

    let rows: [Row]

    init(rows: [Row]) { self.rows = rows }
    init(rows: [(String, String)]) { self.rows = rows.map { Row($0.0, $0.1) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 10) {
                    // 英文标签长（Handling session、Affected platforms）：左列放宽，不截断
                    Text(row.label).foregroundStyle(.tertiary).frame(width: Lang.shared.isEnglish ? 116 : 70, alignment: .leading)
                    if let action = row.action {
                        Button(action: action) {
                            Text(row.value).foregroundStyle(row.link ? DeskStyle.brand : .primary).multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text(row.value).foregroundStyle(row.dim ? .tertiary : .primary).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .font(.ui(.footnote))
            }
        }
    }
}

/// 工单里的按钮：Mac 一律是主程序的统一按钮（KiteButtonStyle：primary 主题色亮起；block / big 标准高 32 撑满，其余紧凑 26）；
/// iPhone / iPad 保留触控尺寸（圆角 8、主题色实心）
/// 工单页里原来用主程序统一按钮（kiteButton）的地方：Mac 照旧；iPhone / iPad 换成液态玻璃胶囊（12-05 反馈：工单系统每个页面都按液态玻璃来），
/// 选中 / 主操作是主题色实心外罩玻璃
extension View {
    @ViewBuilder func deskKite(prominent: Bool = false, expand: Bool = false) -> some View {
        #if os(macOS)
        kiteButton(prominent: prominent, expand: expand)
        #else
        buttonStyle(DeskGlassKiteStyle(prominent: prominent, expand: expand))
        #endif
    }
}

#if !os(macOS)
struct DeskGlassKiteStyle: ButtonStyle {
    let prominent: Bool
    let expand: Bool

    func makeBody(configuration: Configuration) -> some View {
        DeskGlassKiteBody(configuration: configuration, prominent: prominent, expand: expand)
    }

    private struct DeskGlassKiteBody: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        let expand: Bool
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let label = configuration.label
                .font(.app(size: 13, weight: .semibold))
                .foregroundStyle(prominent ? Color.white : Color.primary)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(maxWidth: expand ? .infinity : nil, minHeight: 32)
                .contentShape(Capsule())
                .environment(\.kiteProminent, prominent)
            Group {
                if prominent {
                    label.background(Capsule().fill(Theme.claude)).deskGlass(in: Capsule(), interactive: true)
                } else {
                    label.deskGlass(in: Capsule(), interactive: true)
                }
            }
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(enabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
            .animation(configuration.isPressed ? .easeOut(duration: 0.12) : Liquid.press, value: configuration.isPressed)
        }
    }
}
#endif

/// 没发出去的客服回复 / 插话：「重发」再发一次给提问人（12-05 反馈：没有重发按钮啊）。发成了「没发出去」自己消失，没成弹原因
struct DeskResendButton: KLView {
    @EnvModel private var model
    let conv: String
    let item: DeskItem
    @State private var busy = false

    var klBody: some View {
        Button {
            busy = true
            Task {
                var failure: String?
                do {
                    let reply = try await model.api.post("/api/desk/resend", body: ["conv": conv, "id": item.id])
                    if reply["sent"] as? Bool != true {
                        failure = (reply["error"] as? String).flatMap { $0.isEmpty ? nil : L($0) } ?? L("还是没发出去，稍后再试")
                    }
                } catch {
                    failure = error.localizedDescription
                }
                await model.desk.loadConv(conv, api: model.api, read: false)
                busy = false
                if let failure { model.flash(failure) }
            }
        } label: {
            HStack(spacing: 4) {
                if busy { ProgressView().controlSize(.mini) } else { Image(systemName: "arrow.clockwise") }
                Text(busy ? L("重发中…") : L("重发"))
            }
        }
        .buttonStyle(DeskButtonStyle(tight: true))
        .disabled(busy)
    }
}

struct DeskButtonStyle: ButtonStyle {
    var primary = false
    var ghost = false
    var big = false
    var block = false
    var tight = false

    func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
        KiteButtonStyle(prominent: primary, size: big || block ? .regular : .compact, expand: big || block).makeBody(configuration: configuration)
        #else
        // iPhone / iPad：液态玻璃胶囊（12-05 反馈：工单系统每个页面都按液态玻璃来）。主操作是主题色实心胶囊外罩一层玻璃（同 DeskProminentGlassButton），
        // 其余是玻璃胶囊；iOS 26 以前退回磨砂
        let large = big || (block && primary)
        let label = configuration.label
            .font(.ui(big ? .callout : large ? .subheadline : .footnote).weight(primary || big ? .semibold : .medium))
            .foregroundStyle(primary ? Color.white : ghost ? Color.secondary : Color.primary)
            .lineLimit(1)
            .padding(.horizontal, tight ? 10 : big ? 18 : 14)
            .frame(maxWidth: big || block ? .infinity : nil, minHeight: big ? 46 : large ? 38 : tight ? 26 : 32)
            .contentShape(Capsule())
        Group {
            if ghost {
                label
            } else if primary {
                label.background(Capsule().fill(DeskStyle.brand)).deskGlass(in: Capsule(), interactive: true)
            } else {
                label.deskGlass(in: Capsule(), interactive: true)
            }
        }
        .scaleEffect(configuration.isPressed ? 0.96 : 1)
        .opacity(configuration.isPressed ? 0.85 : 1)
        .animation(configuration.isPressed ? .easeOut(duration: 0.12) : Liquid.press, value: configuration.isPressed)
        #endif
    }
}

extension View {
    /// 工单页里的按钮（筛选、抬头操作）在 iPhone / iPad 上用小号：系统默认的大号按钮在这一排里太占地方、会折行；Mac 本来就是紧凑的
    @ViewBuilder func deskSmall() -> some View {
        #if os(macOS)
        self
        #else
        controlSize(.small).font(.ui(.footnote))
        #endif
    }
}
