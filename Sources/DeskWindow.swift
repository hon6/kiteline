import AppKit
import SwiftUI
import KitelineKit

/// 工单窗口（12-03）：新版图标栏「项目」下面的「工单」、经典界面的「工单」格子打开。
/// 内容是共用的 DeskPage（KitelineKit/Views/DeskViews.swift，经 KitelineKit.TarsDeskView）：对话 / 工单 / 客服设置，
/// 和 iPad 横屏同一套；点处理会话 = 主窗口打开那个会话
final class DeskWindowController: NSWindowController, NSWindowDelegate {
    static let shared = DeskWindowController()

    private init() {
        let hosting = NSHostingController(rootView: DeskRoot(titlebar: 0))
        if #available(macOS 13, *) { hosting.sizingOptions = [] }   // 窗口大小由用户拖，不跟内容走
        let window = NSWindow(contentViewController: hosting)
        // 设计稿的顶栏（40 高：「工单」+ 右边工作状态、渠道、值守电脑）铺进标题栏：透明标题栏 + 内容铺满，
        // 空工具栏（紧凑）把标题栏撑到 40 左右、红黄绿钮在里面上下居中；标题字不显示（顶栏自己写），窗口菜单里还叫「工单」
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.toolbar = NSToolbar(identifier: "KitelineDeskToolbar")
        window.toolbarStyle = .unifiedCompact
        window.title = L("工单")
        NotificationCenter.default.addObserver(forName: Lang.didChange, object: nil, queue: .main) { [weak window] _ in
            window?.title = L("工单")
        }
        window.minSize = NSSize(width: 900, height: 560)
        window.setContentSize(NSSize(width: 1280, height: 800))
        window.isReleasedWhenClosed = false
        if !window.setFrameUsingName("KitelineDesk") { window.center() }
        window.setFrameAutosaveName("KitelineDesk")
        super.init(window: window)
        window.delegate = self
        // 标题栏多高要从窗口量（GeometryReader 忽略安全区量出来的不准，见主窗口 TitlebarInset）
        let band = window.frame.height - window.contentLayoutRect.maxY
        hosting.rootView = DeskRoot(titlebar: band > 20 ? band : 40)
        WindowRim.attach(to: window)
        DeskPinButton.apply(UserDefaults.standard.bool(forKey: DeskPinButton.key), to: window)   // 上次点了置顶就照旧
    }

    required init?(coder: NSCoder) { fatalError() }

    var isVisible: Bool { window?.isVisible == true }

    /// 自测截图：放出来但看不见、不接鼠标（测试实例的窗口不上屏）
    func showForCapture(size: NSSize? = nil) -> NSWindow? {
        if let size { window?.setContentSize(size) }
        window?.alphaValue = 0
        window?.ignoresMouseEvents = true
        window?.setFrameOrigin(NSPoint(x: 60, y: 60))
        window?.orderBack(nil)
        return window
    }

    func show() {
        NSApp.setActivationPolicy(.regular)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async {
            if !MainWindowController.shared.isVisible && !SettingsWindowController.shared.isVisible {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
}

/// 窗口外沿一圈细描边（12-03 反馈：工单窗口叠在主窗口上「不显眼，容易看不清楚」——深色底叠深色底，系统阴影几乎看不出）。
/// 激活时品牌色、不激活时淡灰；贴着系统窗口圆角画（macOS 26 起 16，之前约 10），盖在最上层、不接鼠标
final class WindowRim: NSView {
    static func attach(to window: NSWindow) {
        guard let frame = window.contentView?.superview else { return }
        let rim = WindowRim(frame: frame.bounds)
        rim.autoresizingMask = [.width, .height]
        frame.addSubview(rim, positioned: .above, relativeTo: nil)
        rim.radius = systemRadius(window)
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak rim] _ in rim?.needsDisplay = true }
        }
    }

    /// 系统窗口圆角：能读到就用系统的（私有键，读之前先问有没有），读不到按系统版本估
    private static func systemRadius(_ window: NSWindow) -> CGFloat {
        if window.responds(to: NSSelectorFromString("_cornerRadius")), let value = window.value(forKey: "_cornerRadius") as? CGFloat, value > 0 { return value }
        return ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 ? 16 : 10
    }

    var radius: CGFloat = 10 { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var wantsUpdateLayer: Bool { true }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    override func updateLayer() {
        guard let layer else { return }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let key = window?.isKeyWindow == true
        let color: NSColor = key ? NSColor(Color.tarsBrand).withAlphaComponent(dark ? 0.75 : 0.6)
                                 : (dark ? NSColor.white.withAlphaComponent(0.2) : NSColor.black.withAlphaComponent(0.16))
        layer.cornerRadius = radius
        layer.borderWidth = key ? 1.5 : 1
        layer.borderColor = color.cgColor
    }
}

private struct DeskRoot: KLView {
    let titlebar: CGFloat

    var klBody: some View {
        TarsDeskView(titlebar: titlebar) { key in
            // 处理会话在主窗口里打开（工单窗口留着，方便来回看）
            MainWindowController.shared.show(select: key)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.container, edges: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .tarsLook()
    }
}
