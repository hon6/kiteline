import AppKit
import Combine
import SwiftUI
import KitelineKit

/// 鼠标停在状态栏「今日用量」那一段上时浮出来的完整额度面板（新版界面，12-02 起）。
///
/// 状态栏上一行只放得下「本周 33%」这样的缩写；停上去 0.25 秒出面板：今天的 token 和花费、每台电脑每家 agent 的各个额度窗口
/// （横条 + 重置时间）、余额，内容同侧栏的「今日用量」卡片（TarsLimitsPanel）。面板不抢焦点、不接鼠标，鼠标移开就收；
/// 点状态栏那一段照旧打开用量报表
struct LimitsHover: KLViewModifier {
    /// 面板出在这一段的上面（状态栏在窗口底部）还是下面（状态栏拖到了顶部）
    var above = true
    @State private var pending: DispatchWorkItem?
    @State private var anchor = LimitsHoverAnchor.Box()

    func klBody(content: Content) -> some View {
        content
            .background(LimitsHoverAnchor(box: anchor))
            .onHover { inside in
                pending?.cancel()
                pending = nil
                if inside {
                    let work = DispatchWorkItem {
                        // 鼠标已经移开了就不出（移出时的「离开」有时收不到，见 HoverTip）
                        guard let view = anchor.view, LimitsHoverPanel.mouseInside(view) else { return }
                        LimitsHoverPanel.show(over: view, above: above)
                    }
                    pending = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
                } else {
                    LimitsHoverPanel.hide()
                }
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
    /// 鼠标停上去浮出完整的额度面板（见 LimitsHover）
    func limitsHover(above: Bool = true) -> some View { modifier(LimitsHover(above: above)) }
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
    private static var watch: Timer?
    private static var changes: AnyCancellable?
    /// 玻璃底外面留的一圈（放阴影）
    private static let margin: CGFloat = 18

    /// 这一段在屏幕上的位置
    private static func screenRect(_ view: NSView) -> CGRect? {
        guard let window = view.window else { return nil }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }

    static func mouseInside(_ view: NSView) -> Bool {
        screenRect(view)?.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation) ?? false
    }

    /// 自测截图用：状态栏那一段的定位视图（没有真鼠标可移，截图脚本直接对着它出面板）
    static weak var lastAnchor: NSView?
    /// 自测截图用：把面板对着状态栏那一段开出来、不盯鼠标（走的是同一个 show），返回面板窗口
    static func showForCapture(above: Bool) -> NSPanel? {
        guard let view = lastAnchor else { return nil }
        show(over: view, above: above, pinned: true)
        return panel
    }

    static func show(over view: NSView, above: Bool, pinned: Bool = false) {
        hide()
        let panel = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.contentView = NSHostingView(rootView: Card().tarsLook())
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = true
        self.panel = panel
        anchor = view
        self.above = above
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
        // 「离开」事件丢了（鼠标很快划出窗口、窗口被别的盖住）面板会留在屏幕上：自己盯着，鼠标不在这一段上就收
        if !pinned { watch = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let anchor = LimitsHoverPanel.anchor, mouseInside(anchor) else { return hide() }
            }
        } }
        // 开着的时候读数到了（一分钟一次、点了刷新）：行数可能变，重新量大小、摆位置
        changes = SidebarStats.shared.objectWillChange.receive(on: DispatchQueue.main).sink { _ in
            MainActor.assumeIsolated { place() }
        }
    }

    /// 量出面板大小，摆在这一段的正上方（或正下方），左右不出屏幕
    private static func place() {
        guard let panel, let anchor, let rect = screenRect(anchor) else { return }
        let measure = NSHostingController(rootView: Card().tarsLook())
        let fit = measure.sizeThatFits(in: CGSize(width: TarsLimitsPanel.width + margin * 2, height: 4000))
        let size = CGSize(width: ceil(fit.width), height: ceil(fit.height))
        // 按这一段所在的屏幕收边（窗口跨两块屏幕时 window.screen 是占得多的那块，不一定是状态栏这头的）
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) }
            ?? anchor.window?.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        // 玻璃底离这一段 6；外面那圈是透明的，算位置时扣掉
        var origin = CGPoint(x: rect.midX - size.width / 2,
                             y: above ? rect.maxY + 6 - margin : rect.minY - 6 + margin - size.height)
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

        var klBody: some View {
            let usage = stats.usage
            TarsLimitsPanel(json: stats.limits,
                            tokens: (usage?.tokens ?? 0) > 0 ? L("%@ token", UsageInfo.compact(Int(usage!.tokens))) : "",
                            detail: usage.map { L("%@ · %@ 输出 · %@ 次", UsageReportModel.money($0.cost), UsageInfo.compact(Int($0.output)), "\(Int($0.requests))") } ?? "")
                .modifier(Surface())
                .padding(margin)
        }
    }
}
