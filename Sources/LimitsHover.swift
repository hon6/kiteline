import AppKit
import Combine
import SwiftUI
import KitelineKit

/// 鼠标停在状态栏「今日用量」那一段上时浮出来的完整额度面板（新版界面，12-02 起）。
///
/// 状态栏上一行只放得下「本周 33%」这样的缩写；停上去 0.25 秒出面板：今天的 token 和花费、每台电脑每家 agent 的各个额度窗口
/// （横条 + 重置时间）、余额，内容同侧栏的「今日用量」卡片（TarsLimitsPanel）。面板出在鼠标停的地方（左右跟着鼠标，不固定居中），
/// 不抢焦点；鼠标能移进面板里（移进去不收，点一下打开用量报表），离开这一段和面板才收；点状态栏那一段照旧打开用量报表
struct LimitsHover: KLViewModifier {
    /// 面板出在这一段的上面（状态栏在窗口底部）还是下面（状态栏拖到了顶部）
    var above = true
    /// 点面板：打开用量报表（同点状态栏那一段）
    var open: () -> Void
    @State private var pending: DispatchWorkItem?
    @State private var anchor = LimitsHoverAnchor.Box()

    func klBody(content: Content) -> some View {
        content
            .background(LimitsHoverAnchor(box: anchor))
            .onHover { inside in
                pending?.cancel()
                pending = nil
                // 面板已经开着（鼠标从面板回到这一段）：不重开，免得跟着鼠标跳；离开交给面板自己盯（见 show）
                guard inside, !LimitsHoverPanel.isShown else { return }
                let work = DispatchWorkItem {
                    // 鼠标已经移开了就不出（移出时的「离开」有时收不到，见 HoverTip）
                    guard let view = anchor.view, LimitsHoverPanel.mouseInside(view) else { return }
                    LimitsHoverPanel.show(over: view, above: above, open: open)
                }
                pending = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
            }
            // 点了（打开用量报表）、这一段消失：面板收起来
            .simultaneousGesture(TapGesture().onEnded {
                pending?.cancel()
                LimitsHoverPanel.hide()
            })
            .onDisappear {
                pending?.cancel()
                LimitsHoverPanel.hide()
            }
    }
}

extension View {
    /// 鼠标停上去浮出完整的额度面板（见 LimitsHover）；open：点面板做什么
    func limitsHover(above: Bool = true, open: @escaping () -> Void) -> some View { modifier(LimitsHover(above: above, open: open)) }
}

/// 垫在状态栏那一段后面的空视图：拿它在屏幕上的位置给面板定位
private struct LimitsHoverAnchor: NSViewRepresentable {
    final class Box { weak var view: NSView? }
    let box: Box

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        LimitsHoverPanel.lastAnchor = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { box.view = view }
}

/// 额度面板的浮窗：同一时间只有一个
enum LimitsHoverPanel {
    private static var panel: NSPanel?
    private static weak var anchor: NSView?
    private static var above = true
    /// 面板中线对着的横坐标（屏幕坐标）：开出来那一刻鼠标的位置
    private static var pointX: CGFloat?
    private static var open: (() -> Void)?
    private static var watch: Timer?
    /// 鼠标连着几次不在这一段、面板上（斜着划过去时中间会短暂出界，连着两次才收）
    private static var misses = 0
    private static var changes: AnyCancellable?
    /// 玻璃底外面留的一圈（放阴影）
    private static let margin: CGFloat = 18
    /// 玻璃底离状态栏那一段的距离
    private static let gap: CGFloat = 6

    static var isShown: Bool { panel != nil }

    /// 这一段在屏幕上的位置
    private static func screenRect(_ view: NSView) -> CGRect? {
        guard let window = view.window else { return nil }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }

    static func mouseInside(_ view: NSView) -> Bool {
        screenRect(view)?.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation) ?? false
    }

    /// 鼠标在不在「这一段 + 面板的玻璃底 + 两者之间那道缝」里：在就不收
    static func keepsOpen(_ point: CGPoint) -> Bool {
        if let anchor, let rect = screenRect(anchor), rect.insetBy(dx: -2, dy: -2).contains(point) { return true }
        guard let panel else { return false }
        let card = panel.frame.insetBy(dx: margin, dy: margin)
        // 往状态栏那头补上中间那道缝
        let bridged = above ? CGRect(x: card.minX, y: card.minY - gap - 2, width: card.width, height: card.height + gap + 2)
                            : CGRect(x: card.minX, y: card.minY, width: card.width, height: card.height + gap + 2)
        return bridged.insetBy(dx: -2, dy: -2).contains(point)
    }

    /// 自测截图用：状态栏那一段的定位视图（没有真鼠标可移，截图脚本直接对着它出面板）
    static weak var lastAnchor: NSView?
    /// 自测截图用：把面板对着状态栏那一段开出来、不盯鼠标（走的是同一个 show），返回面板窗口；
    /// at：假装鼠标停在这一段的哪儿（0 最左、1 最右）
    static func showForCapture(above: Bool, at fraction: CGFloat = 0.5, open: @escaping () -> Void = {}) -> NSPanel? {
        guard let view = lastAnchor, let rect = screenRect(view) else { return nil }
        show(over: view, above: above, open: open, pinned: true, x: rect.minX + rect.width * fraction)
        return panel
    }

    /// 自测用：在面板的玻璃底里按一下（同真鼠标点）
    static func clickForTest() {
        guard let panel else { return }
        let point = CGPoint(x: panel.frame.width / 2, y: panel.frame.height / 2)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                panel.sendEvent(event)
            }
        }
    }

    static func show(over view: NSView, above: Bool, open: @escaping () -> Void, pinned: Bool = false, x: CGFloat? = nil) {
        hide()
        let panel = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.contentView = Host(rootView: AnyView(Card().tarsLook()))
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = true
        // 透明的那圈（放阴影）不接鼠标，点到的是底下的窗口
        panel.ignoresMouseEvents = false
        self.panel = panel
        anchor = view
        self.above = above
        self.open = open
        pointX = x ?? NSEvent.mouseLocation.x
        misses = 0
        place()
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        // 自测截图时主窗口是全透明放在屏幕里的：面板也不显出来（照样截得到）
        if !pinned || (view.window?.alphaValue ?? 1) > 0 {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                panel.animator().alphaValue = 1
            }
        }
        // 鼠标离开这一段、也不在面板上就收（连着两次不在，约 0.3 秒，斜着移进面板时中间短暂出界不算）；
        // 「离开」事件会丢（鼠标很快划出窗口、窗口被别的盖住），所以自己盯着，不靠 onHover
        if !pinned { watch = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { _ in
            MainActor.assumeIsolated {
                if keepsOpen(NSEvent.mouseLocation) { misses = 0; return }
                misses += 1
                if misses >= 2 { hide() }
            }
        } }
        // 开着的时候读数到了（一分钟一次、点了刷新）：行数可能变，重新量大小、摆位置
        changes = SidebarStats.shared.objectWillChange.receive(on: DispatchQueue.main).sink { _ in
            MainActor.assumeIsolated { place() }
        }
    }

    /// 点了面板：收起、回到主窗口、打开用量报表
    fileprivate static func activate() {
        let action = open
        let window = anchor?.window
        hide()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        action?()
    }

    /// 量出面板大小，摆在这一段的上面（或下面），中线对着鼠标停的地方，左右不出屏幕
    private static func place() {
        guard let panel, let anchor, let rect = screenRect(anchor) else { return }
        let measure = NSHostingController(rootView: Card().tarsLook())
        let fit = measure.sizeThatFits(in: CGSize(width: TarsLimitsPanel.width + margin * 2, height: 4000))
        let size = CGSize(width: ceil(fit.width), height: ceil(fit.height))
        // 按这一段所在的屏幕收边（窗口跨两块屏幕时 window.screen 是占得多的那块，不一定是状态栏这头的）
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) }
            ?? anchor.window?.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        let center = min(max(pointX ?? rect.midX, rect.minX), rect.maxX)
        // 玻璃底离这一段 gap；外面那圈是透明的，算位置时扣掉
        var origin = CGPoint(x: center - size.width / 2,
                             y: above ? rect.maxY + gap - margin : rect.minY - gap + margin - size.height)
        origin.x = min(max(origin.x, visible.minX + 8 - margin), visible.maxX - 8 + margin - size.width)
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
    }

    static func hide() {
        watch?.invalidate()
        watch = nil
        changes = nil
        panel?.orderOut(nil)
        panel = nil
        anchor = nil
        open = nil
        pointX = nil
    }

    /// 面板的内容视图：不在前台时第一下点击也算数（面板不抢焦点，没有「先点一下激活」）；
    /// 透明的那圈（放阴影）点不着，让给底下的窗口
    private final class Host: NSHostingView<AnyView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            let local = convert(point, from: superview)
            guard bounds.insetBy(dx: margin, dy: margin).contains(local) else { return nil }
            return super.hitTest(point)
        }
    }

    /// 面板的底：macOS 26 起是系统液态玻璃（自带投影）；之前的系统是毛玻璃材质，自己补一圈投影
    private struct Surface: KLViewModifier {
        func klBody(content: Content) -> some View {
            if #available(macOS 26.0, *) {
                content.tarsGlass(cornerRadius: 12)
            } else {
                content.tarsGlass(cornerRadius: 12).compositingGroup().shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            }
        }
    }

    private struct Card: KLView {
        @ObservedObject private var stats = SidebarStats.shared
        @State private var hovering = false

        var klBody: some View {
            let usage = stats.usage
            TarsLimitsPanel(json: stats.limits,
                            tokens: (usage?.tokens ?? 0) > 0 ? L("%@ token", UsageInfo.compact(Int(usage!.tokens))) : "",
                            detail: usage.map { L("%@ · %@ 输出 · %@ 次", UsageReportModel.money($0.cost), UsageInfo.compact(Int($0.output)), "\(Int($0.requests))") } ?? "",
                            linkActive: hovering)
                .modifier(Surface())
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .onHover { hovering = $0 }
                .onTapGesture { LimitsHoverPanel.activate() }
                .accessibilityAddTraits(.isButton)
                .padding(margin)
        }
    }
}
