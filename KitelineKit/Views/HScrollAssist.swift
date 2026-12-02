import SwiftUI

// 横向滚动的一排（筛选胶囊、按钮条）的鼠标交互（11-30）：
//  1. 哪边还有内容，哪边就有个箭头若隐若现地缓缓闪动（淡入淡出、往外轻推），点箭头翻一屏；
//  2. 指针停在这一排上：滚动条一直显示、指针变成左右拖动的样子，按住内容拖动或拖滚动条都能横着滚；
//  3. 点了某一项（选中项变了）：这一排把选中项滚到正中间。
// iPhone / iPad 手指划，不需要这些：选中标记只在 Mac 上有人读。

/// 选中的那一项报自己的位置：横向一排读到后把它滚到正中间
struct KiteStripSelectedKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

public extension View {
    /// 标在横向一排里的某一项上：selected 时这一排会把它滚到正中间（Mac）
    func kiteStripSelected(_ selected: Bool) -> some View {
        anchorPreference(key: KiteStripSelectedKey.self, value: .bounds) { selected ? $0 : nil }
    }
}

#if os(macOS)
import AppKit

/// 挂在一个横向 NSScrollView 上的辅助：箭头、悬停时的滚动条和光标、按住拖动、选中项居中
public final class HScrollAssist: NSObject {
    private static var key: UInt8 = 0

    /// 给这个滚动视图挂上（已挂过就只更新参数）。top / bottom：滚动视图里内容上下多出来的空（箭头对着内容竖着居中）
    @discardableResult
    static func attach(_ scroll: NSScrollView, top: CGFloat = 0, bottom: CGFloat = 0) -> HScrollAssist {
        if let assist = objc_getAssociatedObject(scroll, &key) as? HScrollAssist {
            assist.top = top
            assist.bottom = bottom
            return assist
        }
        let assist = HScrollAssist(scroll, top: top, bottom: bottom)
        objc_setAssociatedObject(scroll, &key, assist, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        all.add(assist)
        installMonitor()
        return assist
    }

    public static func of(_ scroll: NSScrollView) -> HScrollAssist? { objc_getAssociatedObject(scroll, &key) as? HScrollAssist }

    private weak var scroll: NSScrollView?
    private var top: CGFloat { didSet { if top != oldValue { layout() } } }
    private var bottom: CGFloat { didSet { if bottom != oldValue { layout() } } }
    private let leftArrow = EdgeArrow(left: true)
    private let rightArrow = EdgeArrow(left: false)
    private var tracking: NSTrackingArea?
    private var observers: [NSObjectProtocol] = []
    fileprivate(set) var hovering = false
    private var flashTimer: Timer?
    /// 上次居中过的选中项（文档里的横坐标、文档宽）：同一项不重复滚
    private var centered: (mid: CGFloat, width: CGFloat)?

    private init(_ scroll: NSScrollView, top: CGFloat, bottom: CGFloat) {
        self.scroll = scroll
        self.top = top
        self.bottom = bottom
        super.init()
        for arrow in [leftArrow, rightArrow] {
            arrow.isHidden = true
            arrow.onClick = { [weak self, weak arrow] in self?.page(arrow?.left == true ? -1 : 1) }
            scroll.addSubview(arrow, positioned: .above, relativeTo: nil)
        }
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.postsFrameChangedNotifications = true
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in self?.refresh() })
        observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: scroll, queue: .main) { [weak self] _ in self?.layout() })
        observeDocument()
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        scroll.addTrackingArea(area)
        tracking = area
        DispatchQueue.main.async { [weak self] in self?.layout() }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        flashTimer?.invalidate()
    }

    private weak var observedDocument: NSView?
    private func observeDocument() {
        guard let doc = scroll?.documentView, doc !== observedDocument else { return }
        observedDocument = doc
        doc.postsFrameChangedNotifications = true
        observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: doc, queue: .main) { [weak self] _ in self?.refresh() })
    }

    // MARK: 尺寸

    /// 还能往右滚多少（0 = 放得下）
    var maxX: CGFloat {
        guard let scroll, let doc = scroll.documentView else { return 0 }
        return max(0, doc.frame.width - scroll.contentView.bounds.width)
    }
    var overflowing: Bool { maxX > 0.5 }
    fileprivate var offset: CGFloat { scroll?.contentView.bounds.origin.x ?? 0 }

    func layout() {
        guard let scroll else { return }
        observeDocument()
        let size: CGFloat = 18
        let contentHeight = max(size, scroll.bounds.height - top - bottom)
        // 对着内容竖着居中（滚动视图翻没翻转坐标都对）
        let fromTop = top + (contentHeight - size) / 2
        let y = scroll.isFlipped ? fromTop : scroll.bounds.height - fromTop - size
        leftArrow.frame = NSRect(x: 2, y: y, width: size, height: size)
        rightArrow.frame = NSRect(x: scroll.bounds.width - size - 2, y: y, width: size, height: size)
        // 别被后加的子视图（滚动条、SwiftUI 的层）压在下面
        if scroll.subviews.last !== rightArrow {
            scroll.addSubview(leftArrow, positioned: .above, relativeTo: nil)
            scroll.addSubview(rightArrow, positioned: .above, relativeTo: nil)
        }
        refresh()
    }

    private func refresh() {
        let maxX = self.maxX, x = offset
        let left = maxX > 0.5 && x > 2, right = maxX > 0.5 && x < maxX - 2
        leftArrow.show(left)
        rightArrow.show(right)
        fade(left: left, right: right)
        if !overflowing, hovering { stopHover() }
    }

    /// 还有内容的那边让内容渐渐淡出（遮罩挂在 clipView 上，什么底色上都对），箭头落在淡出的地方看得清
    private let mask = CAGradientLayer()
    private func fade(left: Bool, right: Bool) {
        guard let clip = scroll?.contentView else { return }
        clip.wantsLayer = true
        guard let layer = clip.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !left && !right {
            if layer.mask != nil { layer.mask = nil }
        } else {
            let width = max(1, clip.bounds.width)
            let edge = min(0.4, 34 / width), solid = min(0.45, 14 / width)
            mask.startPoint = CGPoint(x: 0, y: 0.5)
            mask.endPoint = CGPoint(x: 1, y: 0.5)
            let clear = NSColor.clear.cgColor, opaque = NSColor.black.cgColor
            // 箭头底下那一小段几乎全透明，再往里渐渐显出来
            mask.colors = [left ? clear : opaque, left ? clear : opaque, opaque, opaque, right ? clear : opaque, right ? clear : opaque]
            mask.locations = [0, NSNumber(value: Double(solid)), NSNumber(value: Double(edge)), NSNumber(value: Double(1 - edge)),
                              NSNumber(value: Double(1 - solid)), 1]
            // 遮罩用图层自己的坐标：clipView 滚动时 bounds 原点跟着变，遮罩跟着挪
            mask.frame = layer.bounds
            if layer.mask !== mask { layer.mask = mask }
        }
        CATransaction.commit()
    }

    // MARK: 滚动

    func scrollTo(_ target: CGFloat, animated: Bool) {
        guard let scroll else { return }
        let x = min(maxX, max(0, target))
        let clip = scroll.contentView
        let point = NSPoint(x: x, y: clip.bounds.origin.y)
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.32
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                clip.animator().setBoundsOrigin(point)
            } completionHandler: { [weak self] in
                guard let scroll = self?.scroll else { return }
                scroll.reflectScrolledClipView(scroll.contentView)
                self?.refresh()
            }
        } else {
            clip.setBoundsOrigin(point)
            scroll.reflectScrolledClipView(clip)
            refresh()
        }
    }

    /// 点箭头：翻大半屏
    private func page(_ direction: CGFloat) {
        guard let scroll else { return }
        scrollTo(offset + direction * scroll.contentView.bounds.width * 0.7, animated: true)
        scroll.flashScrollers()
    }

    /// 选中项（文档坐标里的框）滚到正中间；第一次（刚显示）不带动画
    func center(_ rect: CGRect) {
        guard let scroll, let doc = scroll.documentView else { return }
        let mid = rect.midX, width = doc.frame.width
        if let last = centered, abs(last.mid - mid) < 0.5, abs(last.width - width) < 0.5 { return }
        let first = centered == nil
        centered = (mid, width)
        guard overflowing else { return }
        // 拖着的时候别抢
        if HScrollAssist.drag?.assist === self { return }
        scrollTo(mid - scroll.contentView.bounds.width / 2, animated: !first)
    }

    // MARK: 悬停：滚动条常显、左右拖动的光标

    @objc public func mouseEntered(with event: NSEvent) { startHover() }
    @objc public func mouseMoved(with event: NSEvent) { if !hovering { startHover() } else { setCursor() } }
    @objc public func mouseExited(with event: NSEvent) { if HScrollAssist.drag?.assist !== self { stopHover() } }

    private func startHover() {
        guard overflowing, let scroll, scroll.window?.isVisible == true else { return }
        hovering = true
        scroll.flashScrollers()
        setCursor()
        // 悬浮滚动条显示一会儿就自己藏起来：指针在上面时隔一会儿再亮一次，一直看得见
        flashTimer?.invalidate()
        flashTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, self.hovering, let scroll = self.scroll else { return }
            scroll.flashScrollers()
        }
    }

    fileprivate func stopHover() {
        hovering = false
        flashTimer?.invalidate()
        flashTimer = nil
        NSCursor.arrow.set()
    }

    fileprivate func setCursor() {
        guard hovering, let scroll, let window = scroll.window else { return }
        // 指针在滚动条或箭头上用普通箭头光标，其余地方是左右拖动
        let point = window.mouseLocationOutsideOfEventStream
        let hit = window.contentView?.hitTest(point)
        let plain = hit is NSScroller || hit is EdgeArrow
        let cursor: NSCursor = HScrollAssist.drag?.dragging == true ? .closedHand : (plain ? .arrow : .resizeLeftRight)
        cursor.set()
        // SwiftUI 的按钮在同一次事件里可能把光标改回箭头：下一轮再设一次
        DispatchQueue.main.async { if self.hovering { cursor.set() } }
    }

    // MARK: 按住拖动（全局一个本进程的事件监听）

    private static let all = NSHashTable<HScrollAssist>.weakObjects()
    private static var monitor: Any?

    fileprivate struct Drag {
        weak var assist: HScrollAssist?
        let startX: CGFloat      // 按下时指针（窗口坐标）
        let startOffset: CGFloat
        var dragging = false
        var samples: [(time: TimeInterval, x: CGFloat)] = []
    }
    fileprivate static var drag: Drag?

    private static func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .mouseMoved, .cursorUpdate]) { event in
            handle(event) ? nil : event
        }
    }

    /// 处理了（这个事件不再往下传）返回 true；自测也直接调这里
    @discardableResult
    public static func handle(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown:
            drag = nil
            guard let window = event.window, let assist = assist(at: event.locationInWindow, in: window) else { return false }
            drag = Drag(assist: assist, startX: event.locationInWindow.x, startOffset: assist.offset)
            return false   // 按下照常给按钮（没拖动就是一次普通的点击）
        case .leftMouseDragged:
            guard var current = drag, let assist = current.assist, let scroll = assist.scroll, event.window === scroll.window else { return false }
            let dx = event.locationInWindow.x - current.startX
            if !current.dragging {
                guard abs(dx) > 4 else { return false }
                current.dragging = true
                // 已经按下的按钮：在很远的地方松开，按钮收起按下的样子、不触发点击
                if let window = scroll.window, let up = NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: -10_000, y: -10_000),
                    modifierFlags: [], timestamp: event.timestamp, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 0) {
                    window.sendEvent(up)
                }
                if !assist.hovering { assist.hovering = true }
                NSCursor.closedHand.set()
            }
            current.samples.append((event.timestamp, event.locationInWindow.x))
            if current.samples.count > 6 { current.samples.removeFirst() }
            drag = current
            assist.scrollTo(current.startOffset - dx, animated: false)
            return true
        case .leftMouseUp:
            guard let current = drag else { return false }
            drag = nil
            guard current.dragging, let assist = current.assist else { return false }
            // 松手时还在动：顺着惯性再滑一小段
            if let first = current.samples.first, let last = current.samples.last, last.time - first.time > 0.005,
               event.timestamp - last.time < 0.08 {
                let velocity = (last.x - first.x) / CGFloat(last.time - first.time)
                if abs(velocity) > 150 { assist.scrollTo(assist.offset - velocity * 0.18, animated: true) }
            }
            if let window = assist.scroll?.window {
                let inside = assist.scroll.map { $0.bounds.contains($0.convert(window.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
                if inside { assist.setCursor() } else { assist.stopHover() }
            }
            return true
        case .mouseMoved, .cursorUpdate:
            // 指针在拖动光标的一排上时，别的视图（SwiftUI 按钮）改的光标再盖回去
            if let window = event.window, let assist = assist(at: event.locationInWindow, in: window), assist.hovering {
                DispatchQueue.main.async { assist.setCursor() }
            }
            return false
        default:
            return false
        }
    }

    /// 指针下面那一排（放不下、没被弹窗盖住、不是点在滚动条或箭头上）
    private static func assist(at location: NSPoint, in window: NSWindow) -> HScrollAssist? {
        for assist in all.allObjects {
            guard let scroll = assist.scroll, scroll.window === window, !scroll.isHiddenOrHasHiddenAncestor, assist.overflowing,
                  scroll.bounds.contains(scroll.convert(location, from: nil)),
                  let hit = window.contentView?.hitTest(location), hit === scroll || hit.isDescendant(of: scroll),
                  !(hit is NSScroller), !(hit is EdgeArrow) else { continue }
            return assist
        }
        return nil
    }

    // MARK: 自测

    public var debugState: String {
        "偏移 \(Int(offset))/\(Int(maxX))，左箭头 \(leftArrow.wanted)，右箭头 \(rightArrow.wanted)，悬停 \(hovering)"
    }
}

/// 边上的小箭头：圆底 + 细边 + 箭头；显示时缓缓地淡入淡出、往外轻推，提醒那边还有内容
final class EdgeArrow: NSView {
    let left: Bool
    var onClick: (() -> Void)?
    fileprivate(set) var wanted = false
    private let disc = CALayer()
    private let chevron = CAShapeLayer()

    init(left: Bool) {
        self.left = left
        super.init(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
        wantsLayer = true
        layer?.masksToBounds = false
        disc.cornerRadius = 9
        disc.borderWidth = 0.5
        disc.shadowOpacity = 0.18
        disc.shadowRadius = 3
        disc.shadowOffset = CGSize(width: 0, height: -1)
        chevron.fillColor = nil
        chevron.lineWidth = 1.6
        chevron.lineCap = .round
        chevron.lineJoin = .round
        layer?.addSublayer(disc)
        disc.addSublayer(chevron)
        alphaValue = 0
        setAccessibilityLabel(left ? L("向左滚动") : L("向右滚动"))   // 不挂悬停提示：拖动经过箭头时会冒出来
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        disc.frame = bounds
        chevron.frame = disc.bounds
        let path = CGMutablePath()
        let midX = bounds.midX + (left ? -0.6 : 0.6), midY = bounds.midY
        let w: CGFloat = 2.6, h: CGFloat = 4.2
        if left {
            path.move(to: CGPoint(x: midX + w / 2, y: midY - h)); path.addLine(to: CGPoint(x: midX - w / 2, y: midY)); path.addLine(to: CGPoint(x: midX + w / 2, y: midY + h))
        } else {
            path.move(to: CGPoint(x: midX - w / 2, y: midY - h)); path.addLine(to: CGPoint(x: midX + w / 2, y: midY)); path.addLine(to: CGPoint(x: midX - w / 2, y: midY + h))
        }
        chevron.path = path
        CATransaction.commit()
        updateColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            disc.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.92).cgColor
            disc.borderColor = NSColor.separatorColor.cgColor
            disc.shadowColor = NSColor.black.cgColor
            chevron.strokeColor = NSColor.secondaryLabelColor.cgColor
        }
    }

    func show(_ on: Bool) {
        guard on != wanted else { return }
        wanted = on
        if on {
            isHidden = false
            startPulse()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            animator().alphaValue = on ? 1 : 0
        } completionHandler: { [weak self] in
            guard let self, !self.wanted else { return }
            self.isHidden = true
            self.disc.removeAllAnimations()
        }
    }

    /// 若隐若现：透明度 0.45 ↔ 1、往外推 2 点，缓入缓出，来回不停
    private func startPulse() {
        disc.removeAllAnimations()
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.45
        fade.toValue = 1
        let nudge = CABasicAnimation(keyPath: "transform.translation.x")
        nudge.fromValue = 0
        nudge.toValue = left ? -2 : 2
        let group = CAAnimationGroup()
        group.animations = [fade, nudge]
        group.duration = 0.9
        group.autoreverses = true
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        group.isRemovedOnCompletion = false
        disc.add(group, forKey: "pulse")
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }
}

/// 放在横向一排的内容后面：找到外面的 NSScrollView 挂上 HScrollAssist，把选中项的位置交给它居中
struct HScrollAssistHook: NSViewRepresentable {
    var selected: CGRect?
    var top: CGFloat = 0
    var bottom: CGFloat = 0

    func makeNSView(context: Context) -> HookView { HookView() }
    func updateNSView(_ view: HookView, context: Context) {
        view.selected = selected
        view.top = top
        view.bottom = bottom
        view.apply()
    }

    final class HookView: NSView {
        var selected: CGRect?
        var top: CGFloat = 0
        var bottom: CGFloat = 0
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }
        func apply() {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil, let scroll = self.enclosingScrollView else { return }
                let assist = HScrollAssist.attach(scroll, top: self.top, bottom: self.bottom)
                assist.layout()
                // 选中项的框是相对这一排内容的：内容左边就是文档的左边
                if let rect = self.selected { assist.center(rect) }
            }
        }
    }
}

extension View {
    /// 横向一排的内容挂上鼠标交互（箭头、悬停、拖动、选中居中）
    func hscrollAssist(top: CGFloat = 0, bottom: CGFloat = 0) -> some View {
        backgroundPreferenceValue(KiteStripSelectedKey.self) { anchor in
            GeometryReader { proxy in
                HScrollAssistHook(selected: anchor.map { proxy[$0] }, top: top, bottom: bottom)
            }
        }
    }
}
#endif
