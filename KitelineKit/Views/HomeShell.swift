#if !KITELINE_MAC
import SwiftUI
import UIKit

// 11-29 首页改版（用户先看可点原型、确认「按照原型实现，交互要一样」）：
//   底部 Tab 栏：会话 / 项目 / 中间深色「+」（点了弹新建会话面板，不切页签）/ 待办收藏 / 概览
//   「我」不再占页签：会话页左上角头像（或从屏幕左边缘往右滑）拉出左侧抽屉，抽屉里直接是全部设置
//   所有交互带液态动画：按下微缩松手回弹、选中块流到新位置、抽屉带回弹滑出、面板高度弹性跟随内容

extension EnvironmentValues {
    /// 拉出左侧抽屉（「我」）：会话页左上角头像点它
    @Entry var openDrawer: (() -> Void)? = nil
    /// 打开新建会话面板（中间「+」、会话页空状态等）
    @Entry var openCreate: (() -> Void)? = nil
    /// 左侧抽屉拉出来了没有（抽屉收起后设置回到第一层）
    @Entry var drawerShown = false
    /// 收起新建会话面板（面板里开始了会话、点了遮罩）
    @Entry var closeCreate: (() -> Void)? = nil
    /// 新建会话面板里的内容最多能有多高（屏幕减去键盘、拖动条、上下留白）
    @Entry var createRoom: CGFloat? = nil
}

/// 新建会话面板用 sheet(item:) 弹：每次「+」都是一张新的
extension NewTaskSeed: Identifiable {}

/// 液态动画的几组弹簧：位置流动带一点回弹、按下回弹更弹、面板高度跟随内容
enum Liquid {
    /// 选中块、页面切换：流过去、略冲过头再回来
    static let flow = Animation.spring(response: 0.48, dampingFraction: 0.72)
    /// 抽屉、面板：更稳一点
    static let sheet = Animation.spring(response: 0.52, dampingFraction: 0.8)
    /// 面板里换页（新会话 ⇄ 新协作群）：不回弹，高度和内容一起稳稳过去
    static let page = Animation.spring(response: 0.4, dampingFraction: 1)
    /// 左侧抽屉：同原型 cubic-bezier(.25,1.35,.45,1) 0.55 秒，滑进来略冲过头再回来
    /// 抽屉拉出 / 收起：回弹收小（11-29 反馈：拉出来左边冲过头一下再弹回去，看得到后面）
    static let drawer = Animation.spring(response: 0.42, dampingFraction: 1)   // 不回弹：推拉门不冲过头
    /// 松手回弹
    static let press = Animation.spring(response: 0.34, dampingFraction: 0.55)
}

/// 按下微缩、松手弹回（所有可点的块都挂这个，同原型）；在滚动列表里也不误触（PressableStyle 管）
struct LiquidPressStyle: ButtonStyle {
    var scale: CGFloat = 0.94
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(configuration.isPressed ? .easeOut(duration: 0.12) : Liquid.press, value: configuration.isPressed)
    }
}

/// 中间那个「+」的图：深色实心圆 + 白色加号（深色模式反过来：浅色圆 + 深色加号）。
/// 系统 Tab 栏把图当模板染色，要用原色图（alwaysOriginal）；深浅两张按当前外观挑（UIImageAsset 合成的图会丢掉倍数，画出来大三倍）
enum CreateTabIcon {
    static let light = draw(dark: false)
    static let dark = draw(dark: true)

    static func image(dark: Bool) -> UIImage { dark ? Self.dark : Self.light }

    private static func draw(dark: Bool) -> UIImage {
        let side: CGFloat = 34
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            let ink = UIColor(red: 0.067, green: 0.067, blue: 0.075, alpha: 1)
            (dark ? UIColor(white: 0.96, alpha: 1) : ink).setFill()
            UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: side, height: side)).fill()
            (dark ? ink : .white).setStroke()
            let plus = UIBezierPath()
            plus.lineWidth = 2.4
            plus.lineCapStyle = .round
            let c = side / 2, r: CGFloat = 6.5
            plus.move(to: CGPoint(x: c, y: c - r)); plus.addLine(to: CGPoint(x: c, y: c + r))
            plus.move(to: CGPoint(x: c - r, y: c)); plus.addLine(to: CGPoint(x: c + r, y: c))
            plus.stroke()
        }.withRenderingMode(.alwaysOriginal)
    }
}

/// 新建会话面板（同原型 .sheet）：底边离屏幕 22、宽 min(398, 屏宽 - 32) 的浮动玻璃卡片，盖住 Tab 栏；
/// 从「+」那里长出来（横 0.14、竖 0.1 → 1，圆角 40 → 28，弹一下），收起反过来；后面变暗、点了收起，往下拖也收起。
/// 卡片高度就是内容高度，里面换页、展开模式 / 模型 / 强度 / 目标时跟着弹性变（系统半屏弹窗换高度是瞬间的）。
/// 12-03 反馈：建群不要藏在长按里——面板顶上一条液态分段「新会话 | 新协作群」，切过去就是建群（GroupPickerSheet 的面板内样式）
struct CreateHost: ViewModifier {
    @Binding var seed: NewTaskSeed?
    let model: AppModel
    /// 建好了群：打开群聊页
    var openGroup: (String) -> Void = { _ in }
    enum Kind: Hashable { case session, group }
    /// 面板里现在是哪一页（每次打开回到「新会话」）
    @State private var kind = Kind.session
    /// 分段上选中的那格：分段自己带弹的动画；页面跟着换用 Liquid.page（不弹），两者分开（12-05 反馈：切换时闪、动画怪）
    @State private var segment = Kind.session
    /// 每换一次页加一，新页面的高度说了算（PageStack）
    @State private var pageSeq = 0
    /// 「新会话」那页推进了选项目 / 设备 / Agent 的列表：分段先收起来，那一页有自己的返回
    @State private var subPage = false
    /// 正在显示的那张（收起动画放完才清掉）
    @State private var shown: NewTaskSeed?
    @State private var on = false
    @State private var dragY: CGFloat = 0
    /// 键盘弹着：点遮罩、点拖动条先收键盘，不直接关面板（12-02 反馈：键盘收不起来）
    @State private var keyboardUp = false

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { geo in
                    let width = min(398, geo.size.width - 32)
                    ZStack(alignment: .bottom) {
                        Color.black.opacity(on ? 0.32 : 0)
                            .ignoresSafeArea()
                            .allowsHitTesting(on)
                            .onTapGesture { if keyboardUp { hideKeyboard() } else { close() } }
                        if let shown {
                            VStack(spacing: 0) {
                                Capsule().fill(Color.secondary.opacity(0.5)).frame(width: 38, height: 5)
                                    .padding(.top, 10).padding(.bottom, 10)
                                    .frame(maxWidth: .infinity)
                                    .contentShape(Rectangle())
                                    .onTapGesture { hideKeyboard() }
                                    .gesture(DragGesture(minimumDistance: 4)
                                        .onChanged { dragY = max(0, $0.translation.height) }
                                        .onEnded { value in
                                            if value.translation.height > 90 || value.predictedEndTranslation.height > 220 { close() }
                                            withAnimation(Liquid.sheet) { dragY = 0 }
                                        })
                                let tabs = model.supportsGroups && !subPage
                                if tabs {
                                    LiquidSegment(items: [.init(key: Kind.session, title: L("新会话")), .init(key: Kind.group, title: L("新协作群"))],
                                                  selection: $segment)
                                        .padding(.horizontal, 16).padding(.bottom, 12)
                                        .transition(.opacity.combined(with: .move(edge: .top)))
                                }
                                // 拖动条 25、底边留白 22、顶上至少留 8；分段再占 56
                                let room = max(240, geo.size.height - 25 - 22 - 8 - (tabs ? 56 : 0))
                                // 换页时旧页面还在退场，卡片高度只跟新页面走（ZStack 会取两页里高的那个，退场完再一下子缩回去，看着就是闪一下）
                                PageStack {
                                    if kind == .group && model.supportsGroups {
                                        GroupPickerSheet(mode: .create([]), inCard: true) { id in openGroup(id) }
                                            .layoutValue(key: PageSeqKey.self, value: pageSeq)
                                            .transition(Self.pageSwap(x: 56))
                                    } else {
                                        NewSessionSheet(seed: shown)
                                            .layoutValue(key: PageSeqKey.self, value: pageSeq)
                                            .transition(Self.pageSwap(x: -56))
                                    }
                                }
                                // 停在「新会话」时，后台藏着一份建群页先把高度量好（顺带读好各电脑的 Agent），切过去卡片一次到位
                                .background(alignment: .top) {
                                    if kind == .session && model.supportsGroups && !subPage {
                                        GroupPickerSheet(mode: .create([]), inCard: true) { _ in }
                                            .hidden().allowsHitTesting(false).accessibilityHidden(true)
                                    }
                                }
                                .clipped()
                                .environment(\.appModelSlot, model)
                                .environment(\.closeCreate, { close() })
                                .environment(\.createRoom, room)
                                .onPreferenceChange(CreateSubPageKey.self) { on in withAnimation(Liquid.flow) { subPage = on } }
                            }
                            .fixedSize(horizontal: false, vertical: true)   // 卡片高度 = 内容高度（不撑满）
                            .frame(width: width)
                            // 点面板里的空白处收起键盘
                            .background { CreateGlass(corner: on ? 28 : 40).onTapGesture { hideKeyboard() } }
                            .clipShape(RoundedRectangle(cornerRadius: on ? 28 : 40, style: .continuous))
                            .scaleEffect(x: on ? 1 : 0.14, y: on ? 1 : 0.1, anchor: UnitPoint(x: 0.5, y: 0.94))
                            .opacity(on ? 1 : 0)
                            .offset(y: dragY)
                            .padding(.bottom, 22)
                            .allowsHitTesting(on)
                            .transition(.identity)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .ignoresSafeArea(.container, edges: .bottom)
                }
            }
            .klOnChange(of: segment) { _, value in
                guard value != kind else { return }
                if keyboardUp { hideKeyboard() }
                withAnimation(Liquid.page) {
                    pageSeq += 1
                    kind = value
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
            .klOnChange(of: seed?.id) { _, id in
                if id != nil, let seed {
                    shown = seed
                    dragY = 0
                    kind = .session
                    segment = .session
                    subPage = false
                    // 先放进来（缩着、透明），下一帧再弹开，才有从「+」长出来的过程
                    DispatchQueue.main.async { withAnimation(.spring(response: 0.55, dampingFraction: 0.74)) { on = true } }
                } else if id == nil, on {
                    close()
                }
            }
    }

    /// 换页的过渡：旧页 0.1 秒就淡没（不和新页叠着糊成一片）；新页稍等一下再从旁边滑一点、淡进来（12-05 反馈：切换时闪）
    private static func pageSwap(x: CGFloat) -> AnyTransition {
        .asymmetric(insertion: .offset(x: x).combined(with: .opacity.animation(.easeOut(duration: 0.22).delay(0.08))),
                    removal: .opacity.animation(.easeOut(duration: 0.1)))
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func close() {
        guard shown != nil else { return }
        withAnimation(.spring(response: 0.42, dampingFraction: 0.9)) { on = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            if !on { shown = nil; seed = nil }
        }
    }
}

/// 新建面板里换页用：几页叠在一起（同 ZStack 顶对齐），但自己的高度只取最新那页（PageSeqKey 最大的），
/// 退场中的旧页不撑高卡片——卡片高度从旧页平滑变到新页，不会先停在两页里高的那个、退场完再跳
struct PageStack: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let current = subviews.max(by: { $0[PageSeqKey.self] < $1[PageSeqKey.self] }) else { return .zero }
        let size = current.sizeThatFits(proposal)
        return CGSize(width: proposal.width ?? size.width, height: size.height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews {
            view.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}

struct PageSeqKey: LayoutValueKey {
    static let defaultValue = 0
}

/// 「新会话」那页是不是推进了选项目 / 设备 / Agent 的列表（NewSessionSheet 往上报，CreateHost 据此收起顶上的分段）
struct CreateSubPageKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// 新建面板的底：同原型 glass-strong（白 78% + 模糊）；圆角跟着动画变
private struct CreateGlass: View, Animatable {
    var corner: CGFloat
    var animatableData: CGFloat {
        get { corner }
        set { corner = newValue }
    }
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        ZStack {
            shape.fill(Theme.floatFill)
            shape.fill(Theme.card.opacity(0.55))
        }
        .overlay(shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.18), radius: 30, y: 10)
    }
}

/// 中间「+」在系统 Tab 栏这一层就拦下：不让它切到那个空页签（只在 SwiftUI 的 selection 里拦，系统已经先切过去了，
/// 会白屏闪一下，11-29 用户真机）。做法：给 SwiftUI 的 UITabBarController 套一层代理，「+」那格回答「不选」并弹面板，
/// 其余的全部原样转给 SwiftUI 自己的代理
final class CreateTabGuard: NSObject, UITabBarControllerDelegate {
    static let shared = CreateTabGuard()
    /// 「+」是第几格（会话 / 项目 / + / 待办收藏 / 概览）
    var index = 2
    var onCreate: (() -> Void)?
    private weak var original: UITabBarControllerDelegate?

    /// 找到窗口里的 Tab 栏控制器、套上代理（已经套过就不动；SwiftUI 换了代理就重新套）
    @MainActor func install() {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        for window in windows {
            guard let tabs = Self.find(window.rootViewController) else { continue }
            if tabs.delegate !== self {
                original = tabs.delegate
                tabs.delegate = self
            }
            return
        }
    }

    private static func find(_ controller: UIViewController?) -> UITabBarController? {
        guard let controller else { return nil }
        if let tabs = controller as? UITabBarController { return tabs }
        for child in controller.children { if let found = find(child) { return found } }
        return find(controller.presentedViewController)
    }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        if tabBarController.viewControllers?.firstIndex(of: viewController) == index { onCreate?(); return false }
        return original?.tabBarController?(tabBarController, shouldSelect: viewController) ?? true
    }

    @available(iOS 18.0, *)
    func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
        if tabBarController.tabs.firstIndex(of: tab) == index { onCreate?(); return false }
        return original?.tabBarController?(tabBarController, shouldSelectTab: tab) ?? true
    }

    override func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false)
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        original?.responds(to: aSelector) == true ? original : nil
    }
}

/// 液态分段：选中的那格底色是一块会流动的玻璃（matchedGeometryEffect + 弹簧），同原型的「待办 / 收藏」
struct LiquidSegment<Key: Hashable>: KLView {
    struct Item: Identifiable {
        let key: Key
        let title: String
        var count: Int? = nil
        /// 要你处理的件数：右上角红色角标（同底部页签的角标，两格加起来 = 页签上的数）
        var badge = 0
        var id: Key { key }
    }
    let items: [Item]
    @Binding var selection: Key
    /// 小号（抽屉一行右边那种）：字小一号、上下窄一点
    var compact = false
    @Namespace private var space

    var klBody: some View {
        HStack(spacing: 4) {
            ForEach(items) { item in
                let on = item.key == selection
                Button {
                    Haptics.tap()
                    withAnimation(Liquid.flow) { selection = item.key }
                } label: {
                    HStack(spacing: 5) {
                        Text(item.title)
                        if let count = item.count { Text("\(count)").monospacedDigit().fontWeight(.semibold) }
                    }
                    .font(.ui(compact ? .footnote : .subheadline).weight(.medium))
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(on ? Color.primary : Color.secondary)
                    .overlay(alignment: .topTrailing) {
                        if item.badge > 0 {
                            Text("\(item.badge)").font(.app(size: 11, weight: .bold)).monospacedDigit().foregroundStyle(.white)
                                .padding(.horizontal, 5).frame(minWidth: 17, minHeight: 17)
                                .background(Color.red, in: Capsule())
                                .offset(x: 16, y: -9)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, compact ? 6 : 8)
                    .background {
                        if on {
                            SelectionGlass(shape: RoundedRectangle(cornerRadius: compact ? 10 : 12, style: .continuous))
                                .matchedGeometryEffect(id: "blob", in: space)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(LiquidPressStyle(scale: 0.95))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .pageGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// 「待办收藏」页签：顶上一条液态分段，下面是待办或收藏（各自原来的页面，标题统一写「待办收藏」）
struct TodoFavoritesView: KLView {
    @EnvModel private var model
    @AppStorage("todoFavTab") private var tab = "todos"

    var klBody: some View {
        let todoCount = model.todos.items.filter { !$0.done }.count + model.todos.suggestions.reduce(0) { $0 + $1.asks.count }
        Group {
            if tab == "favorites" {
                FavoritesView(title: "").transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
            } else {
                TodosView(title: "").transition(.asymmetric(insertion: .move(edge: .leading).combined(with: .opacity), removal: .opacity))
            }
        }
        // 同原型：靠左的大标题「待办收藏」（同会话页），不用居中的小标题
        .tabTitleBar(L("待办收藏"))
        .safeAreaInset(edge: .top, spacing: 0) {
            // 11-29 反馈：页签上的角标要看得出是待办还是收藏的——要你处理的数标在对应那格上，底部页签上是两格加起来
            // （收藏没有要处理的状态，现在只有待办格会有角标）
            LiquidSegment(items: [.init(key: "todos", title: L("待办"), count: todoCount, badge: TabBadges.todoBadge(model)),
                                  .init(key: "favorites", title: L("收藏"), count: model.favorites.items.count, badge: TabBadges.favoriteBadge(model))],
                          selection: $tab)
                .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 8)
        }
    }
}

/// 底部 Tab 栏四个页签共用的顶栏左边：圆形头像（右下角齿轮，点了拉出左侧抽屉「我」）+ 靠左的大标题（11-29 反馈：
/// 会话、项目、待办收藏、概览顶栏要一个样子，不要有的居中小标题、有的靠左大标题）
struct TabTitle: View {
    let title: String
    @Environment(\.openDrawer) private var openDrawer
    @Environment(\.coveredByPush) private var covered

    var body: some View {
        HStack(spacing: 10) {
            Button { openDrawer?() } label: {
                MyAvatar(size: 38)
                    .clipShape(Circle())
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "gearshape.fill")
                            .font(.app(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 16)
                            .background(Color(uiColor: .systemBackground), in: Circle())
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                            .shadow(color: .black.opacity(0.12), radius: 1.5, y: 0.5)
                            .offset(x: 3, y: 3)
                    }
            }
            .buttonStyle(LiquidPressStyle(scale: 0.88))
            .accessibilityLabel("我")
            // 字号直接算成点数（标题档 × 设置里的文字缩放），不按环境里的文字大小：项目、待办收藏、概览页的这一项放在系统导航栏里，
            // 拿到的文字大小和会话页（顶栏画在页面里）不一样，标题大一号，切页签时标题跳（12-09 反馈：都按会话页的大小）
            Text(title).font(Look.shared.font(size: Look.baseSize(.title) * Look.shared.textScale, weight: .bold, design: nil))
                .lineLimit(1).fixedSize()
                .probeSize("标题 " + title)
        }
        .fadeWhenCovered()
    }
}

/// 页签顶栏右上角的一组按钮（会话、项目页共用，12-09 反馈：两页按钮大小、间距要一样）：
/// 每个按钮 38×44（topBarIcon），图标 17 号大一档（同系统导航栏），外面一个胶囊
struct TopBarCapsule<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 0) { content }
            // 明确用普通按钮样式：放进系统工具栏（项目页）时，默认的工具栏样式给每个按钮再加约 20 点边距，比会话页松（12-09 实测）
            .buttonStyle(.borderless)
            .menuStyle(.button)
            .font(.system(size: 17))
            .imageScale(.large)
            .padding(.horizontal, 4)
            .frame(height: 44)
            .background(Capsule().fill(Theme.floatFill))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
    }
}

extension View {
    /// TopBarCapsule 里一个按钮的点击区
    func topBarIcon() -> some View { frame(width: 38, height: 44).contentShape(Rectangle()) }
}

private struct FadeWhenCovered: ViewModifier {
    @Environment(\.coveredByPush) private var covered
    func body(content: Content) -> some View {
        // 立刻藏、不做淡出：转场一开始系统就拿顶栏的快照，淡到一半的会一直留在快照里
        content.opacity(covered ? 0 : 1).transaction { $0.animation = nil }
    }
}

extension View {
    /// 调试版带 TARS_FLICKER_PROBE=1 启动时打印这块在屏幕上的位置大小（比对各页顶栏标题、按钮）
    func probeSize(_ name: String) -> some View {
        #if DEBUG && os(iOS)
        klOnGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { f in
            if RowWindow.flickerProbe { print("[顶栏] \(name) \(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))") }
        }
        #else
        self
        #endif
    }

    /// 页签根页面的顶栏项：一推进新页面就淡掉，不等转场做完
    func fadeWhenCovered() -> some View { modifier(FadeWhenCovered()) }
}

extension View {
    /// 页签根页面的顶栏：左边头像 + 大标题，系统标题不显示
    func tabTitleBar(_ title: String) -> some View {
        self.navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }.titleBare()
                ToolbarItem(placement: .topBarLeading) { TabTitle(title: title) }.titleBare()
            }
    }
}

/// 左侧抽屉（「我」）：点头像或从屏幕左边缘往右滑拉出，跟手；抽屉上往左滑或点右边空白处收起。
/// 拉出时后面的主界面往右让一点、缩一点、变暗（同原型）；抽屉宽 min(340, 屏宽 86%)，右边大圆角
struct DrawerHost<Drawer: View>: ViewModifier {
    @Binding var open: Bool
    /// 左边缘往右滑能不能拉出（推进了二级页时不行：那时左边缘是系统的返回手势）
    let edgeEnabled: Bool
    @ViewBuilder let drawer: () -> Drawer
    /// 手指拖着时的进度（0 收起 … 1 拉出）；nil = 没在拖，按 open 走
    @State private var dragProgress: CGFloat?
    /// 抽屉里推进了二级页：抽屉上的横滑交给二级页（返回第一层），不再收起抽屉
    @State private var inSubPage = false

    func body(content: Content) -> some View {
        GeometryReader { geo in
            let width = min(340, geo.size.width * 0.86)
            let progress = dragProgress ?? (open ? 1 : 0)
            // 同原型：抽屉一直在（收起时在屏幕左外、横向压到 0.9），拉出时带回弹滑进来、右边圆角从 80 收到 30；
            // 里面的内容晚一点从左边 22 点处淡入；后面的主界面往右让 56 点、缩到 0.97、变暗。
            // 11-29 反馈：之前抽屉收起时直接移出视图树，拉出 / 收起都是一下出现、一下消失，没有滑动
            let p = max(0, progress)
            ZStack(alignment: .leading) {
                // 11-29 反馈：主界面跟着抽屉一起往右推开、收起时一起滑回来——两边用同一个位移，像推拉门。
                // 只平移不缩放、不淡入（每帧缩放、改透明度整页玻璃卡片都要重画，拉出时卡）
                content
                    .allowsHitTesting(progress == 0)
                    .overlay {
                        // 变暗的遮罩跟着主界面走：点了收起
                        Color.black.opacity(0.28 * p)
                            .ignoresSafeArea()
                            .allowsHitTesting(progress > 0)
                            .onTapGesture { withAnimation(Liquid.drawer) { open = false } }
                            .gesture(dragGesture(width: width, fromOpen: true))
                    }
                    .offset(x: p * width)
                drawer()
                    .environment(\.drawerShown, open)
                    .frame(width: width)
                    .frame(maxHeight: .infinity)
                    .background { DrawerGlass(corner: 30).ignoresSafeArea() }
                    .offset(x: -(1 - p) * width)
                    .onPreferenceChange(DrawerSubPageKey.self) { inSubPage = $0 }
                    .gesture(dragGesture(width: width, fromOpen: true), including: inSubPage ? .subviews : .all)
                    .allowsHitTesting(progress > 0)
                    .accessibilityHidden(progress == 0)
                    .zIndex(2)
                // 左边缘一条：往右拖拉出
                if edgeEnabled, progress == 0 {
                    Color.clear.frame(width: 18).contentShape(Rectangle())
                        .gesture(dragGesture(width: width, fromOpen: false))
                        .ignoresSafeArea()
                }
            }
        }
    }

    private func dragGesture(width: CGFloat, fromOpen: Bool) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { value in
                let dx = value.translation.width
                if fromOpen {
                    guard dx < 0 || dragProgress != nil else { return }
                    dragProgress = min(1, max(0, 1 + dx / width))
                } else {
                    dragProgress = min(1, max(0, dx / width))
                }
            }
            .onEnded { value in
                guard let p = dragProgress else { return }
                let velocity = value.predictedEndTranslation.width - value.translation.width
                let shouldOpen = velocity > 120 ? true : velocity < -120 ? false : p > 0.5
                withAnimation(Liquid.drawer) {
                    open = shouldOpen
                    dragProgress = nil
                }
                if shouldOpen != (fromOpen) || !fromOpen { Haptics.tap() }
            }
    }
}

/// 抽屉里是不是推进了二级页（SettingsDrawer 往上报，DrawerHost 据此把横滑交给二级页）
struct DrawerSubPageKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// 二级页的手势返回（11-29 反馈：二级页要能手势返回；抽屉二级页里横滑回第一层，不关抽屉）：
/// 横着拖（往右、往左都算）二级页跟着手指往右滑开、底下第一层露出来；拖过 90 点或甩得快就返回，不够就弹回去。
/// 竖着滚动不受影响（先判断是横拖才接手）
struct SwipeBack: ViewModifier {
    @Binding var drag: CGFloat
    let back: () -> Void
    @State private var tracking: Bool?

    func body(content: Content) -> some View {
        content
            .offset(x: drag)
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { value in
                        let dx = value.translation.width, dy = value.translation.height
                        if tracking == nil { tracking = abs(dx) > abs(dy) * 1.3 }
                        guard tracking == true else { return }
                        drag = abs(dx)
                    }
                    .onEnded { value in
                        defer { tracking = nil }
                        guard tracking == true else { return }
                        let fling = abs(value.predictedEndTranslation.width) - abs(value.translation.width)
                        if drag > 90 || fling > 160 {
                            Haptics.tap()
                            back()
                        } else {
                            withAnimation(Liquid.flow) { drag = 0 }
                        }
                    }
            )
    }
}

/// 抽屉的玻璃（铺到状态栏、底边）：iOS 26 起系统液态玻璃，更早的系统用磨砂；右边大圆角
private struct DrawerGlass: View, Animatable {
    /// 右边圆角：收起时 80、拉出 30（跟着动画变）
    var corner: CGFloat = 30
    var animatableData: CGFloat {
        get { corner }
        set { corner = newValue }
    }
    var body: some View {
        let shape = UnevenRoundedRectangle(cornerRadii: .init(bottomTrailing: corner, topTrailing: corner), style: .continuous)
        if #available(iOS 26.0, *), Theme.liquidGlass {
            Color.clear.glassEffect(.regular, in: shape)
        } else {
            shape.fill(Theme.floatFill)
        }
    }
}
#endif
