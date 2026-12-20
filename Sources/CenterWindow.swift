import AppKit
import SwiftUI
import KitelineKit

/// 调度中心窗口（12-11 用户要的）：新版图标栏底部那组最上面的按钮打开。agent 打开的浏览器、模拟器都列在这里
/// （内存、CPU、开了多久、调度日志），每一项是一张实时预览的小屏；点了弹出正常大小的窗口（CenterViewerWindowController）看、接管。
/// 内容是共用的 CenterPage（KitelineKit/Browser/CenterViews.swift，经 KitelineKit.TarsCenterView）。
/// 窗口关了就把内容换成空的：SwiftUI 的 onDisappear 在窗口只是收起时不触发，不换掉的话还在每 2 秒查状态、续着每一项的画面
final class CenterWindowController: NSWindowController, NSWindowDelegate {
    static let shared = CenterWindowController()
    private let hosting = NSHostingController(rootView: AnyView(EmptyView()))
    private var band: CGFloat = 44

    private init() {
        if #available(macOS 13, *) { hosting.sizingOptions = [] }   // 窗口大小由用户拖，不跟内容走
        let window = NSWindow(contentViewController: hosting)
        // 顶栏（标题、两个页签、各台电脑的内存和名额）铺进标题栏，同工单窗口
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.toolbar = NSToolbar(identifier: "KitelineCenterToolbar")
        window.toolbarStyle = .unifiedCompact
        window.title = L("调度中心")
        NotificationCenter.default.addObserver(forName: Lang.didChange, object: nil, queue: .main) { [weak window] _ in
            window?.title = L("调度中心")
        }
        window.minSize = NSSize(width: 860, height: 520)
        window.setContentSize(NSSize(width: 1180, height: 740))
        window.isReleasedWhenClosed = false
        if !window.setFrameUsingName("KitelineCenter") { window.center() }
        window.setFrameAutosaveName("KitelineCenter")
        super.init(window: window)
        window.delegate = self
        let measured = window.frame.height - window.contentLayoutRect.maxY
        band = measured > 20 ? measured : 44
        WindowRim.attach(to: window)
    }

    required init?(coder: NSCoder) { fatalError() }

    var isVisible: Bool { window?.isVisible == true }

    private func mount() {
        hosting.rootView = AnyView(CenterRoot(titlebar: band))
    }

    func show() {
        mount()
        NSApp.setActivationPolicy(.regular)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 自测截图：放出来但看不见、不接鼠标（测试实例的窗口不上屏）
    func showForCapture(size: NSSize? = nil) -> NSWindow? {
        mount()
        if let size { window?.setContentSize(size) }
        window?.alphaValue = 0
        window?.ignoresMouseEvents = true
        window?.setFrameOrigin(NSPoint(x: 60, y: 60))
        window?.orderBack(nil)
        return window
    }

    func windowWillClose(_ notification: Notification) {
        hosting.rootView = AnyView(EmptyView())
        DispatchQueue.main.async {
            if !MainWindowController.shared.isVisible && !SettingsWindowController.shared.isVisible
                && !CenterViewerWindowController.shared.isVisible {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
}

private struct CenterRoot: KLView {
    let titlebar: CGFloat

    var klBody: some View {
        TarsCenterView(titlebar: titlebar, open: { target in
            CenterViewerWindowController.shared.open(target)
        }, openSession: { key in
            MainWindowController.shared.show(select: key)
        })
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.container, edges: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .tarsLook()
    }
}

/// 点了调度中心里的一项弹出的窗口：就像把那个浏览器 / 模拟器的窗口弹了出来，只有画面，打开就能直接点、打字、滚动
/// （一次看一个，再点别的换内容）。关窗口 = 把控制交还给 agent，浏览器 / 模拟器照常开着
final class CenterViewerWindowController: NSWindowController, NSWindowDelegate {
    static let shared = CenterViewerWindowController()
    private let hosting = NSHostingController(rootView: AnyView(EmptyView()))
    private(set) var currentID: String?
    private var portrait: Bool?

    private init() {
        if #available(macOS 13, *) { hosting.sizingOptions = [] }
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.minSize = NSSize(width: 300, height: 360)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        WindowRim.attach(to: window)
    }

    required init?(coder: NSCoder) { fatalError() }

    var isVisible: Bool { window?.isVisible == true }

    private func mount(id: String, title: String, portrait: Bool) {
        guard let window else { return }
        currentID = id
        window.title = title
        hosting.rootView = AnyView(
            TarsCenterViewer(id: id) { [weak self] in self?.close() }
                .id(id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .tarsLook()
        )
        // 横竖各记各的大小和位置；从一种换到另一种才改窗口大小
        if self.portrait != portrait {
            self.portrait = portrait
            let name = portrait ? "KitelineCenterScreenTall" : "KitelineCenterScreenWide"
            window.setFrameAutosaveName("")
            if !window.setFrameUsingName(name) {
                // 浏览器：16:9 的画面 + 上面一条地址栏；模拟器：只有屏幕，按手机的比例
                window.setContentSize(portrait ? NSSize(width: 410, height: 888) : NSSize(width: 1180, height: 702))
                window.center()
            }
            window.setFrameAutosaveName(name)
        }
    }

    /// Xcode 自带的 Device Hub（Xcode 27 起代替 Simulator.app）：能按设备号直接弹出那台模拟器的窗口，点按、键盘都是官方的。
    /// 链接格式是从它的日志里试出来的（12-11）：devices://device/open?id=<UDID>
    static func deviceHubURL(_ udid: String) -> URL? {
        guard udid.range(of: "^[0-9A-Fa-f-]{36}$", options: .regularExpression) != nil,
              let url = URL(string: "devices://device/open?id=\(udid)"),
              NSWorkspace.shared.urlForApplication(toOpen: url) != nil else { return nil }
        return url
    }

    /// 点了调度中心里的一项。这台电脑上的 iOS 模拟器：直接弹出官方的模拟器窗口（12-11 起：把模拟器那个窗口弹出来就行）；
    /// 浏览器（无界面运行，没有原窗口）、安卓模拟器、别的电脑上的：弹我们自己的画面窗口，一样直接操作
    func open(_ target: TarsCenterTarget) {
        if target.device == "ios", target.local, let udid = target.deviceID, let url = Self.deviceHubURL(udid) {
            NSWorkspace.shared.open(url)
            Log.write("[调度中心] 用 Device Hub 打开模拟器 \(target.title)")
            return
        }
        show(id: target.id, title: target.title, portrait: target.device != nil)
    }

    func show(id: String, title: String, portrait: Bool) {
        mount(id: id, title: title, portrait: portrait)
        NSApp.setActivationPolicy(.regular)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func showForCapture(id: String, title: String, portrait: Bool, size: NSSize? = nil) -> NSWindow? {
        mount(id: id, title: title, portrait: portrait)
        if let size { window?.setContentSize(size) }
        window?.alphaValue = 0
        window?.ignoresMouseEvents = true
        window?.setFrameOrigin(NSPoint(x: 80, y: 80))
        window?.orderBack(nil)
        return window
    }

    func windowWillClose(_ notification: Notification) {
        // 换成空的：里面的视图消失，停掉画面续订，接管着的交还
        hosting.rootView = AnyView(EmptyView())
        currentID = nil
        DispatchQueue.main.async {
            if !MainWindowController.shared.isVisible && !SettingsWindowController.shared.isVisible
                && !CenterWindowController.shared.isVisible {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
}
