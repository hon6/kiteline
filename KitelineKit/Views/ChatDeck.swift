#if os(macOS) && KL_MODERN
import AppKit
import SwiftUI

/// Mac 主包的对话列表：系统滚动区（NSScrollView）+ 每行一个单独的宿主，行自己排成一列。
/// 原来整列消息在一个 SwiftUI 的 VStack 里：来一条新消息、逐字长一截，整列上百行都要重新问一遍尺寸、重排、重建显示列表，
/// 一次 30～50 毫秒，几列同时在跑时叠在一起就是明显的卡顿（12-14 测试台 6 列：每分钟卡 9.5 秒，最长 152 毫秒）。
/// 这里一行变了只更新这一行的宿主，再把它后面的行挪个位置；别的行不动。
/// 行的内容仍是 ChatRowView（和 iPhone / iPad、macOS 12 兼容包同一套），只换了外面这层容器。
/// 贴底、往上翻时保持位置、跳到某条消息都在这里按行的位置直接算，不再经过 SwiftUI 的滚动接口
@MainActor
enum ChatDeckSwitch {
    /// 出问题时的后备：`defaults write <bundle id> chatDeckOff -bool YES` 退回原来的 SwiftUI 滚动区
    static let enabled = !UserDefaults.standard.bool(forKey: "chatDeckOff")
}

/// 各行共用、会变的值：行视图读它，变了只重算读到它的那几处
@MainActor
final class DeckShared: KLObservable {
    let _klRegistrar = KLRegistrar.make()
    /// 消息排版用的宽（同 chatWidth 环境值）
    @Tracked var width: CGFloat = 0
    @Tracked var flashRow: String?
    /// 环境换了一份（深浅色、语言、头像……）：行重新套一遍环境
    @Tracked var envVersion = 0
    var env = EnvironmentValues()
    /// 行里的内容自己变了高（点开「思考」、展开工具输出这类行内状态）：宿主不会报，由行自己量了告诉列表
    var rowHeight: ((String, CGFloat) -> Void)?
}

private struct DeckRowHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// 给对话页调的：滚到底、滚到某一行
@MainActor
final class DeckController {
    fileprivate weak var doc: DeckDocument?

    func scrollTo(_ id: String, anchor: UnitPoint, animated: Bool) {
        doc?.scrollTo(id, anchor: anchor, animated: animated)
    }
}

/// 一行的根视图
private struct DeckRowRoot: KLView {
    let shared: DeckShared
    let slot: RowWindow.Slot
    let key: String
    let row: ChatRow

    var klBody: some View {
        let _ = shared.envVersion
        ChatRowView(key: key, row: row)
            .environment(\.rowSeen, slot.seen)
            .background(shared.flashRow == row.id ? Theme.claude.opacity(0.12) : .clear)
            .frame(width: shared.width > 0 ? shared.width : nil)
            .fixedSize(horizontal: false, vertical: true)
            .background(GeometryReader { Color.clear.preference(key: DeckRowHeightKey.self, value: $0.size.height) })
            .onPreferenceChange(DeckRowHeightKey.self) { [shared, id = row.id] height in shared.rowHeight?(id, height) }
            .environment(\.chatWidth, shared.width)
            .environment(\.self, shared.env)
    }
}

/// 上面那条（查看更早的消息 / 骨架）、下面那条（正在工作）的根视图
private struct DeckEdgeRoot: KLView {
    let shared: DeckShared
    let content: AnyView

    var klBody: some View {
        let _ = shared.envVersion
        content
            .frame(width: shared.width > 0 ? shared.width : nil)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.chatWidth, shared.width)
            .environment(\.self, shared.env)
    }
}

/// 宿主：内容的高度要变时告诉列表重排
private final class DeckHost<Content: View>: NSHostingView<Content> {
    var onResize: (() -> Void)?
    var height: CGFloat = 0
    var dirty = true

    required init(rootView: Content) {
        super.init(rootView: rootView)
        sizingOptions = [.intrinsicContentSize]
        safeAreaRegions = []
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        dirty = true
        onResize?()
    }

    override func layout() {
        PerfTrace.measure("行宿主排版") { super.layout() }
    }
}

/// 滚动区里的那张长条：行从上往下排
@MainActor
final class DeckDocument: NSView {
    override var isFlipped: Bool { true }

    let shared = DeckShared()
    var window_: RowWindow?
    var scroll: ScrollState?
    /// 贴没贴底、是不是翻远了变了（给「新消息 ↓」「回到底部 ↓」）
    var onPosition: ((_ stick: Bool, _ far: Bool) -> Void)?

    private var key = ""
    private var order: [String] = []
    private var rows: [String: ChatRow] = [:]
    private var hosts: [String: DeckHost<DeckRowRoot>] = [:]
    private var header: DeckHost<DeckEdgeRoot>?
    private var footer: DeckHost<DeckEdgeRoot>?
    private var contentHeight: CGFloat = 0
    /// 上次排版时一行多宽（量没挂着的行时用）
    private var laidRowWidth: CGFloat = 0
    private var laidWidth: CGFloat = 0
    /// 自己在挪滚动位置（不是用户在翻）
    private var moving = false
    private var pendingJump: (id: String, anchor: UnitPoint, animated: Bool)?
    private var relayoutQueued = false
    private var lastFar = false
    /// 有行还没建宿主、已经排了队等着建（见 buildSome）
    private var buildQueued = false
    /// 一轮里建行最多花这么久（秒），到了就停、剩下的下一轮接着建。一行消息建出来、量好要 3～10 毫秒，头一回上屏（建平台视图、画字）
    /// 还要二十毫秒上下，所以正在看的地方一轮只建一行、上屏放到下一轮；屏幕外的行只建不上屏，一轮可以多建几行
    private static let buildBudget: CFTimeInterval = 0.002
    private static let farBudget: CFTimeInterval = 0.008
    /// 刚打开时当场建最后这么多行（一屏大致放得下；多建一行开分屏时就多卡几毫秒），更早的排队建
    private static let firstBatch = 8
    /// 只建离正在看的地方这么多行以内的；更远的（全画着几百上千行时）滚到附近再建
    private static let buildReach = 150
    /// 跳到某一行以后这段时间里，行高还在变（刚挂上、图片加载）就重新对齐到它
    private var hold: (id: String, anchor: UnitPoint, until: CFTimeInterval)?
    static let maxWidth: CGFloat = 880
    static let bottomPadding: CGFloat = 4

    private var clip: NSClipView? { enclosingScrollView?.contentView }

    // MARK: 内容

    private var headerKey: String?
    private var footerKey: String?

    func update(key: String, rows list: [ChatRow], headerKey: String, header: () -> AnyView, footerKey: String, footer: () -> AnyView) {
        self.key = key
        guard let window_ else { return }
        // 宽度还没量到（刚打开的头一两轮）：先只记下行，不建——按不限宽排出来的行高是错的
        let ready = shared.width > 0
        // 头一回（刚打开）：当场建最后一屏，等这一轮排版时一起量。之后新来的行排队分几轮建（见 buildSome）
        let first = hosts.isEmpty && ready
        let firstFrom = list.count - Self.firstBatch
        var waiting = false
        var seen = Set<String>()
        seen.reserveCapacity(list.count)
        for (index, row) in list.enumerated() {
            let id = row.id
            seen.insert(id)
            if let host = hosts[id] {
                if rows[id] != row {
                    rows[id] = row
                    host.rootView = DeckRowRoot(shared: shared, slot: window_.slot(id), key: key, row: row)
                    host.dirty = true   // 换了内容一律重量（宿主不一定当场报高度变了；摘下来的挂回去时量）
                }
            } else {
                rows[id] = row
                if first, index >= firstFrom { build(id) } else { waiting = ready }
            }
        }
        if seen.count != rows.count {
            for id in rows.keys where !seen.contains(id) {
                hosts[id]?.removeFromSuperview()
                hosts[id] = nil
                rows[id] = nil
            }
        }
        order = list.map(\.id)
        if waiting { scheduleBuild() }
        if self.headerKey != headerKey || self.header == nil {
            self.headerKey = headerKey
            self.header = edge(self.header, header())
        }
        if self.footerKey != footerKey || self.footer == nil {
            self.footerKey = footerKey
            self.footer = edge(self.footer, footer())
        }
        queueRelayout()
    }

    /// attach = false：先不挂到视图树上（量好高度、等排版时在可视区附近才挂，见 updateAttached）
    @discardableResult
    private func build(_ id: String, attach: Bool = true) -> DeckHost<DeckRowRoot>? {
        guard let window_, let row = rows[id] else { return nil }
        let host = DeckHost(rootView: DeckRowRoot(shared: shared, slot: window_.slot(id), key: key, row: row))
        host.onResize = { [weak self] in self?.queueRelayout() }
        if shared.rowHeight == nil { shared.rowHeight = { [weak self] id, height in self?.rowHeightChanged(id, height) } }
        hosts[id] = host
        if attach { addSubview(host) }
        return host
    }

    /// 行自己量到的高度和上次排的不一样（12-15 点开「思考」后行压在一起：宿主没报高度变了，列表一直按旧高度排）
    private func rowHeightChanged(_ id: String, _ height: CGFloat) {
        guard let host = hosts[id], host.superview != nil, height > 0, abs(height.rounded(.up) - host.height) >= 1 else { return }
        host.dirty = true
        queueRelayout()
    }

    private var pacerKey: String { "deck-\(ObjectIdentifier(self).hashValue)" }

    private func scheduleBuild() {
        guard !buildQueued else { return }
        buildQueued = true
        // 和各会话的更新排同一个队（见 ChatPacer）：一轮只有一列在建行
        ChatPacer.shared.later(pacerKey) { [weak self] in self?.buildSome() }
    }

    /// 建几行还没建的（先建离正在看的地方最近的：贴底时从最后一行往前），到时间就停，剩下的下一轮接着建。
    /// 这里只建、量高度；挂上去、头一回画出来排到下一轮（两样各要十几二十毫秒，放一轮里就超了）
    private func buildSome() {
        buildQueued = false
        let start = CACurrentMediaTime()
        var count = 0
        while let next = nextUnbuilt() {
            guard let host = build(next.id, attach: false) else { break }
            host.height = heightInWindow(host)
            window_?.measured(next.id, host.height)
            count += 1
            if CACurrentMediaTime() - start > (next.far ? Self.farBudget : Self.buildBudget) { break }
        }
        PerfTrace.mark(String(format: "建行 %d 行 %.1fms", count, (CACurrentMediaTime() - start) * 1000))
        if count > 0 { ChatPacer.shared.later(pacerKey + "-show") { [weak self] in self?.queueRelayout() } }
        if nextUnbuilt() != nil { scheduleBuild() }
    }

    /// 量一个没挂着的行：临时挂上量、量完摘下（不在窗口里的宿主报的高度不准：按不折行算，偏小）。
    /// 摘下以后这一轮提交界面时它不在窗口里，不会被画出来，所以只花「建」和「量」的时间
    private func heightInWindow(_ host: DeckHost<DeckRowRoot>) -> CGFloat {
        addSubview(host)
        let height = Self.fit(host, width: laidRowWidth)
        host.removeFromSuperview()
        host.dirty = false
        return height
    }

    /// 正在看的那一行在第几个（贴底时是最后一行）
    private func nearIndex() -> Int {
        if scroll?.stick == false, let clip {
            let top = clip.bounds.minY + (enclosingScrollView?.contentInsets.top ?? 0)
            if let index = order.firstIndex(where: { (hosts[$0]?.frame.maxY ?? 0) > top + 1 }) { return index }
        }
        return order.count - 1
    }

    /// 下一个该建的行；far = 离正在看的地方十几行以外（建了也不上屏）
    private func nextUnbuilt() -> (id: String, far: Bool)? {
        guard hosts.count < order.count else { return nil }
        let near = nearIndex()
        var best: (index: Int, distance: Int)?
        for (index, id) in order.enumerated() where hosts[id] == nil {
            let distance = abs(index - near)
            if best == nil || distance < best!.distance { best = (index, distance) }
        }
        guard let best, best.distance <= Self.buildReach else { return nil }
        return (order[best.index], best.distance > 12)
    }

    /// 宽度、环境换了：摘下来的行不会自己报高度变了，记上，分几轮重量一遍（挂回去时没量完的也会当场量）
    func invalidateDetached() {
        var any = false
        for host in hosts.values where host.superview == nil { host.dirty = true; any = true }
        if any { scheduleRemeasure() }
    }

    private var remeasureQueued = false

    private func scheduleRemeasure() {
        guard !remeasureQueued else { return }
        remeasureQueued = true
        ChatPacer.shared.later(pacerKey + "-measure") { [weak self] in self?.remeasureSome() }
    }

    private func remeasureSome() {
        remeasureQueued = false
        let start = CACurrentMediaTime()
        var changed = false, left = false
        for id in order {
            guard let host = hosts[id], host.dirty, host.superview == nil else { continue }
            if CACurrentMediaTime() - start > Self.farBudget { left = true; break }
            let rounded = heightInWindow(host)
            if rounded != host.height {
                host.height = rounded
                window_?.measured(id, rounded)
                changed = true
            }
        }
        if changed { queueRelayout() }
        if left { scheduleRemeasure() }
    }

    private func edge(_ host: DeckHost<DeckEdgeRoot>?, _ content: AnyView) -> DeckHost<DeckEdgeRoot> {
        let root = DeckEdgeRoot(shared: shared, content: content)
        if let host {
            host.rootView = root
            host.dirty = true
            return host
        }
        let host = DeckHost(rootView: root)
        host.onResize = { [weak self] in self?.queueRelayout() }
        addSubview(host)
        return host
    }

    // MARK: 排版

    func queueRelayout() {
        relayoutQueued = true
        // 每次都标：在一次排版过程中途标的会被系统当场清掉，只看自己的标记会漏掉后面那次
        needsLayout = true
        // 行宿主自己排版时（这张长条已经排过）报高度变了，这一标会被这轮排版清掉、再没人来排：
        // 等这轮结束再标一次（12-15 测试台：后开的列把前两列挤窄后，前两列的行压在一起，直到下一条新消息才恢复）
        if !relayoutRetry {
            relayoutRetry = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.relayoutRetry = false
                if self.relayoutQueued { self.needsLayout = true }
            }
        }
    }
    private var relayoutRetry = false

    override func layout() {
        super.layout()
        if relayoutQueued { relayout() }
    }

    /// 滚动区的大小变了（拖窗口、分屏、输入区变高）
    func viewportChanged() {
        queueRelayout()
    }

    private func relayout() {
        relayoutQueued = false
        guard let clip, let scroll else { return }
        let began = CACurrentMediaTime()
        defer { PerfTrace.mark(String(format: "排版 %d 行 %.1fms", order.count, (CACurrentMediaTime() - began) * 1000)) }
        let bounds = clip.bounds
        guard bounds.width > 0 else { return }
        let insets = enclosingScrollView?.contentInsets ?? NSEdgeInsetsZero
        let visible = max(0, bounds.height - insets.top - insets.bottom)
        let width = shared.width > 0 ? min(shared.width, bounds.width) : min(bounds.width, Self.maxWidth)
        if width != laidRowWidth {
            // 宽度变了：挂着的行也按新宽重量（摘下的由 invalidateDetached 记着）；不等它们自己报，报的时候这轮排版已经过去了
            for host in hosts.values where host.superview != nil { host.dirty = true }
            header?.dirty = true
            footer?.dirty = true
        }
        laidRowWidth = width
        let x = ((bounds.width - width) / 2).rounded(.down)
        // 没贴底：记下可视区顶上那一行，排完还停在它上面（上面的行变高变矮、加载了更早的消息、换了宽度都不跳）
        var anchor: (id: String, offset: CGFloat)?
        if !scroll.stick, pendingJump == nil {
            let top = bounds.minY + insets.top
            if let id = order.first(where: { (hosts[$0]?.frame.maxY ?? 0) > top + 1 }), let host = hosts[id] {
                anchor = (id, host.frame.minY - top)
            }
        }
        // 先量变了的，算总高
        var total: CGFloat = 0
        if let header { total += measure(header) }
        for id in order {
            guard let host = hosts[id] else {
                // 还没建的行：以前量过就先按那个高度留位置（展开更早的消息后又收回、再展开）
                total += window_?.height(id) ?? 0
                continue
            }
            let was = host.height
            let height = measure(host)
            if height != was { window_?.measured(id, height) }
            total += height
        }
        if let footer { total += measure(footer) }
        total += Self.bottomPadding + 6
        // 消息少、不满一屏：贴底放
        var y = max(0, visible - total)
        if let header {
            place(header, x: x, y: y, width: width)
            y += header.height
            window_?.headerHeight = header.height
        }
        for id in order {
            guard let host = hosts[id] else {
                y += window_?.height(id) ?? 0
                continue
            }
            place(host, x: x, y: y, width: width)
            y += host.height
        }
        if let footer {
            place(footer, x: x, y: y, width: width)
            y += footer.height
        }
        contentHeight = total
        let size = NSSize(width: bounds.width, height: max(total, visible))
        if frame.size != size { setFrameSize(size) }
        laidWidth = bounds.width
        // 滚动位置
        if let jump = pendingJump {
            pendingJump = nil
            scrollTo(jump.id, anchor: jump.anchor, animated: jump.animated)
        } else if scroll.stick {
            move(to: bottomY())
        } else if let hold, CACurrentMediaTime() < hold.until, let y = position(of: hold.id, anchor: hold.anchor) {
            move(to: y)
        } else if let anchor, let host = hosts[anchor.id] {
            move(to: host.frame.minY - anchor.offset - insets.top)
        }
        updateAttached(force: true)
        report()
    }

    private var attachedAt: CGFloat = -.greatestFiniteMagnitude

    /// 只把可视区上下各一屏以内的行挂在视图树上，远处的摘下来（宿主和内容留着，位置、高度照旧记着，滚到附近再挂回）。
    /// 挂着的行越多，窗口每提交一次界面越慢：6 列各挂七八十行时，哪一列动一行都要二三十毫秒，只挂看得见的那些就只剩几毫秒（12-15 测试台）
    private func updateAttached(force: Bool) {
        guard let clip else { return }
        let top = clip.bounds.minY, height = clip.bounds.height
        guard height > 0 else { return }
        if !force, abs(top - attachedAt) < height * 0.25 { return }
        attachedAt = top
        let from = top - height, to = top + height * 2
        var changed = false
        for id in order {
            guard let host = hosts[id] else { continue }
            let near = host.frame.maxY >= from && host.frame.minY <= to
            if near {
                if host.superview == nil {
                    addSubview(host)
                    changed = changed || host.dirty
                }
            } else if host.superview != nil {
                host.removeFromSuperview()
            }
        }
        if changed { queueRelayout() }
        if !buildQueued, nextUnbuilt() != nil { scheduleBuild() }
    }

    private func measure<V: View>(_ host: DeckHost<V>) -> CGFloat {
        // 摘下来的行先按上次量的高度算，挂回去时再量
        if host.dirty, host.superview != nil {
            host.height = Self.fit(host, width: laidRowWidth)
        }
        return host.height
    }

    /// 量高度：先按真实宽度排一遍版再量。直接读 intrinsicContentSize 的话，里面的文字控件（RichTextHost）还没拿到宽度，
    /// 按一行字报高度，量出来偏小（整页内容高只有该有的四成，「查看更早的消息」那条的字溢出到上沿外）
    private static func fit<V: View>(_ host: DeckHost<V>, width: CGFloat) -> CGFloat {
        let w = width > 0 ? width : host.frame.width   // 宽度变了时按新宽量
        if w > 0, host.frame.width != w { host.setFrameSize(NSSize(width: w, height: max(host.frame.height, 40))) }
        host.layoutSubtreeIfNeeded()
        host.dirty = false
        let height = host.fittingSize.height
        host.dirty = false
        return height.isFinite && height > 0 ? height.rounded(.up) : 0
    }

    private func place<V: View>(_ host: DeckHost<V>, x: CGFloat, y: CGFloat, width: CGFloat) {
        let frame = NSRect(x: x, y: y, width: width, height: host.height)
        if host.frame != frame { host.frame = frame }
    }

    // MARK: 滚动

    private func bottomY() -> CGFloat {
        guard let clip else { return 0 }
        let insets = enclosingScrollView?.contentInsets ?? NSEdgeInsetsZero
        return max(-insets.top, frame.height - clip.bounds.height + insets.bottom)
    }

    private func move(to y: CGFloat, animated: Bool = false) {
        guard let clip, let scrollView = enclosingScrollView else { return }
        let insets = scrollView.contentInsets
        let target = min(max(-insets.top, y), bottomY())
        guard abs(clip.bounds.minY - target) > 0.5 else { return }
        moving = true
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                clip.animator().setBoundsOrigin(NSPoint(x: 0, y: target))
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    self?.moving = false
                    scrollView.reflectScrolledClipView(clip)
                }
            }
        } else {
            clip.setBoundsOrigin(NSPoint(x: 0, y: target))
            scrollView.reflectScrolledClipView(clip)
            moving = false
        }
    }

    func scrollTo(_ id: String, anchor: UnitPoint, animated: Bool) {
        if id != "bottom", hosts[id] == nil, rows[id] != nil { build(id) }   // 要去的那一行还在排队：先建它
        if relayoutQueued || (id != "bottom" && hosts[id] == nil) {
            // 行还没排好（刚把更早的行放出来）：排完再滚
            pendingJump = (id, anchor, animated)
            queueRelayout()
            return
        }
        if id == "bottom" {
            hold = nil
            move(to: bottomY(), animated: animated)
            return
        }
        guard let y = position(of: id, anchor: anchor) else { return }
        hold = (id, anchor, CACurrentMediaTime() + 0.8)
        move(to: y, animated: animated)
    }

    /// 把这一行摆到可视区的上沿 / 中间 / 下沿时滚动位置该是多少
    private func position(of id: String, anchor: UnitPoint) -> CGFloat? {
        guard let clip, let host = hosts[id] else { return nil }
        let insets = enclosingScrollView?.contentInsets ?? NSEdgeInsetsZero
        let visible = clip.bounds.height - insets.top - insets.bottom
        if anchor == .center { return host.frame.midY - visible / 2 - insets.top }
        if anchor == .bottom { return host.frame.maxY - visible - insets.top }
        return host.frame.minY - insets.top
    }

    /// 滚动位置变了（用户翻的、自己挪的都会来）
    func scrolled() {
        guard let clip, let scroll else { return }
        let insets = enclosingScrollView?.contentInsets ?? NSEdgeInsetsZero
        let top = clip.bounds.minY + insets.top
        let visible = clip.bounds.height - insets.top - insets.bottom
        window_?.scrolled(top: top, height: visible)
        // 只认用户在翻（滚轮、触控板、拖滚动条、翻页键，见 MacScrollInput）：窗口被系统挪动、内容变高带来的位置变化不改「贴不贴底」
        if !moving, MacScrollInput.recent {
            hold = nil
            // 离底部 160 以内算贴底
            let distance = frame.height - (clip.bounds.maxY - insets.bottom)
            scroll.stick = distance < 160
            report()
        }
        updateAttached(force: false)
    }

    private func report() {
        guard let clip, let scroll else { return }
        let insets = enclosingScrollView?.contentInsets ?? NSEdgeInsetsZero
        let distance = frame.height - (clip.bounds.maxY - insets.bottom)
        let far = !scroll.stick && distance > ChatView.farUpDistance
        if far != lastFar || scroll.stick {
            lastFar = far
            onPosition?(scroll.stick, far)
        }
    }

    /// 自测用：行数（建了几行、挂着几行）、内容高、滚动位置；行有没有按顺序一行接一行排着
    var debugState: String {
        let y = clip?.bounds.minY ?? 0
        let attached = hosts.values.filter { $0.superview != nil }.count
        var last: CGFloat = -1, ordered = true, gaps = 0, note = ""
        for (index, id) in order.enumerated() {
            guard let host = hosts[id] else { continue }
            if host.frame.minY < last - 0.5 {
                if ordered { note = "（第 \(index) 行顶 \(Int(host.frame.minY)) 上一行底 \(Int(last)) 高 \(Int(host.height)) 框高 \(Int(host.frame.height)) 挂着 \(host.superview != nil)）" }
                ordered = false
            }
            if last >= 0, host.frame.minY > last + 0.5 { gaps += 1 }
            last = host.frame.maxY
        }
        let visibleRows = order.filter { id in
            guard let host = hosts[id], let clip else { return false }
            return host.superview != nil && host.frame.intersects(clip.bounds)
        }.count
        let zero = order.enumerated().filter { (hosts[$0.element]?.height ?? 0) < 1 }.map { "\($0.offset):\($0.element.prefix(10))" }
        let zeroNote = zero.isEmpty ? "" : " 零高 \(zero.count) 个 \(zero.prefix(6).joined(separator: ","))"
        return "\(key.suffix(6))\(zeroNote) 行 \(order.count) 已建 \(hosts.count) 挂着 \(attached) 可见 \(visibleRows) 内容高 \(Int(contentHeight)) 位置 \(Int(y)) 可视高 \(Int(clip?.bounds.height ?? 0)) 贴底 \(scroll?.stick ?? false) 顺序\(ordered ? "对" : "乱")\(note) 空档 \(gaps) 宽 \(Int(shared.width)) 滚动区在窗口 \(enclosingScrollView.map { NSStringFromRect($0.convert($0.bounds, to: nil)) } ?? "-") 留白上 \(Int(enclosingScrollView?.contentInsets.top ?? -1)) 窗口内容区 \(window.map { NSStringFromRect($0.contentLayoutRect) } ?? "-")"
    }

    static func allStates() -> [String] {
        var out: [String] = []
        func walk(_ view: NSView) {
            if let doc = view as? DeckDocument { out.append(doc.debugState); return }
            for sub in view.subviews { walk(sub) }
        }
        for window in NSApp.windows { if let content = window.contentView { walk(content) } }
        return out
    }
}

private final class DeckScrollView: NSScrollView {
    var onResize: (() -> Void)?
    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { onResize?() }
    }

    /// 系统按标题栏改了留白
    override var contentInsets: NSEdgeInsets {
        didSet { onResize?() }
    }
}

/// 对话列表（见文件开头）
struct ChatDeck: NSViewRepresentable {
    let key: String
    let rows: [ChatRow]
    let window: RowWindow
    let flashRow: String?
    let width: CGFloat
    /// 上面那条（查看更早的消息 / 骨架）、下面那条（正在工作）：key 变了才重建
    let headerKey: String
    let header: () -> AnyView
    let footerKey: String
    let footer: () -> AnyView
    let scroll: ScrollState
    let controller: DeckController
    let onPosition: (_ stick: Bool, _ far: Bool) -> Void

    final class Coordinator {
        var observer: NSObjectProtocol?
        var signature = ""
        deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let view = DeckScrollView()
        view.drawsBackground = false
        view.hasVerticalScroller = true
        view.hasHorizontalScroller = false
        view.scrollerStyle = .overlay
        view.autohidesScrollers = true
        view.verticalScrollElasticity = .allowed
        view.horizontalScrollElasticity = .none
        // 顶上按窗口标题栏自动留白（同原来的 SwiftUI 滚动区）：内容从标题条下面开始，往上滚时从它底下穿过去
        view.automaticallyAdjustsContentInsets = true
        let doc = DeckDocument()
        doc.window_ = window
        doc.scroll = scroll
        view.documentView = doc
        view.contentView.postsBoundsChangedNotifications = true
        context.coordinator.observer = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: view.contentView, queue: nil) { [weak doc] _ in
            MainActor.assumeIsolated { doc?.scrolled() }
        }
        view.onResize = { [weak doc] in doc?.viewportChanged() }
        controller.doc = doc
        apply(doc, context)
        return view
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        guard let doc = view.documentView as? DeckDocument else { return }
        controller.doc = doc
        apply(doc, context)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }

    private func apply(_ doc: DeckDocument, _ context: Context) {
        let env = context.environment
        doc.onPosition = onPosition
        // 环境整份带给每一行；只有这几样变了才让所有行重新套（别的值变了新建的行会用上新的）
        let signature = "\(env.colorScheme)|\(env.locale.identifier)|\(env.chatAgent)|\(String(describing: env.chatFace))|\(env.layoutDirection)|\(env.displayScale)"
        doc.shared.env = env
        if context.coordinator.signature != signature {
            context.coordinator.signature = signature
            doc.shared.envVersion += 1
            doc.invalidateDetached()
        }
        if doc.shared.width != width {
            doc.shared.width = width
            doc.invalidateDetached()
        }
        if doc.shared.flashRow != flashRow { doc.shared.flashRow = flashRow }
        doc.update(key: key, rows: rows, headerKey: headerKey, header: header, footerKey: footerKey, footer: footer)
    }
}
#endif
