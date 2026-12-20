#if (DEBUG || SNAPSHOT) && os(iOS)
import ActivityKit
import SwiftUI
import UIKit
#if canImport(Translation)
import Translation
#endif

/// 只在调试版、截图版里：从 Mac 上发 Darwin 通知遥控 App（点不了屏幕时测排版用）。
///   模拟器：xcrun simctl spawn <设备> notifyutil -p tars.demo.<动作>
///   真机：  xcrun devicectl device notification post --device <设备> --name tars.demo.<动作>
/// 动作：sidebar.hide / sidebar.show = 收起、拉出左栏（同点左上角的侧栏按钮）；rotate.landscape / rotate.portrait = 转屏（iPad 真机上系统不让 App 自己转）；
/// dump = 把窗口大小、各个滚动区的位置、大小、内容高、滚到哪写进 TARS_DEMO_DUMP（默认 App 的 Library/Caches/remote-dump.txt，
/// 真机用 devicectl device copy from --domain-type appDataContainer 取回来）；
/// cmd = 执行 Library/Caches/remote-cmd.txt 里的一行（真机用 devicectl device copy to 放进去）：
///   open <会话标题> / split <会话标题> / route today|usage|history|projects|inbox|todos|favorites|schedules|overview / back / home
///   page <会话标题> = 打开这个会话里最近一张网页卡片（agent_page）
///   link <网址> = 当作点了这条提示词链接（kiteline://new#p=… 或 https://tars.betac.cn/new#…，见 PromptLink）
///   live <content-state JSON> | live end = 照电脑推来的内容在本机开 / 更新 / 结束实时活动（模拟器收不到实时活动推送，看排版用）
///   dragpane <从第几块> <到第几块> <center|leading|trailing|top|bottom> [停几秒] = 照手势拖分屏的标题条；panes = 分屏现在的样子写进 remote-panes.txt
///   list [hide] = 横着的 iPhone 拉出 / 收起浮着的会话列表；settings = 横着的 iPhone 在浮着的列表里打开设置；
///   hint topLeft|topRight|portrait = 当作手里的手机转到那个方向（看转屏提示，见 RotationHint）
///   （这几样由 MainView 接，见 command）；scroll <第几个滚动区> <点数> = 把那个滚动区往下滚（负数往上）；focus = 点进输入框（弹出键盘）
///   world / flow = 打开世界模式 / 数据流大屏（会话列表接）；worldjs <脚本> = 在世界网页里执行一段脚本（如 World.openSession(key)）
///   inbound <路径> = 当作别的 App「用其他应用打开」发来这个文件（弹发送面板，见 InboundShare）；
///   inboundsend session|project <补充说明> = 在发送面板里填好说明、点「发送」（发给选中的会话 / 第一个项目新建会话）；
///   openfile / sharefile / forwardfile <会话 key> <路径> = 当作在消息里点了这个文件路径 / 长按「转发文件」/ 卡片「转发到会话」（见 FileOpener；InboundShareHost 接）
///   folder <路径> = 对话里这张文件卡片「打开所在文件夹」；media <n>:play|pause|rate=1.5|seek=10|turn|full|state = 对话里第 n 个音视频播放器
///   route <IP>...（以数字开头或带冒号）= 每个地址走哪张网卡、算不算直连 / 走隧道（记进 remote-notes.txt）；free on|off = 模拟免费版开 / 关
///   translated = 每条翻译的状态、试过的服务和失败原因、语言包状态记进 remote-notes.txt
///   tap <按钮上的字>[#第几个] = 点一下这个按钮（同 VoiceOver 双击，走无障碍的「激活」；先找字完全一样的，没有再找以它开头的；同名的分区标题排在前面时写「订阅#2」）；
///   pair <配对链接> = 照扫码配对；mac = 现在连的电脑和同组的其他电脑记进 remote-notes.txt（电脑互联）
///   labels = 屏幕上能点的东西的字记进 remote-notes.txt（tap 找不到时看看叫什么）；type <文字> = 往第一个输入框里打字（筛选框、搜索框）
///   hit <x> <y> = 这一点上命中测试落到哪个视图（往上几层带位置）记进 remote-notes.txt：排查「按钮点不动、被透明层挡住」
private extension UIView {
    func superview<T: UIView>(of type: T.Type) -> T? {
        var view = superview
        while let current = view {
            if let match = current as? T { return match }
            view = current.superview
        }
        return nil
    }
}

enum DebugRemote {
    static let actions = ["sidebar.hide", "sidebar.show", "rotate.landscape", "rotate.portrait", "rotate.fake", "dump", "cmd"]
    /// live 命令：照电脑推来的内容在本机开 / 更新 / 结束实时活动（看锁屏卡片和灵动岛的排版）
    private static func live(_ arg: String) async {
        #if targetEnvironment(macCatalyst)
        note("截图版（Mac Catalyst）没有实时活动")   // ActivityKit 在 Mac Catalyst 上不可用
        #else
        if arg == "end" {
            for activity in Activity<KitelineLiveAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
            return
        }
        let state: KitelineLiveAttributes.ContentState
        do {
            state = try JSONDecoder().decode(KitelineLiveAttributes.ContentState.self, from: Data(arg.utf8))
        } catch {
            note("live 内容解析不了：\(error)")
            return
        }
        let content = ActivityContent(state: state, staleDate: nil)
        if let current = Activity<KitelineLiveAttributes>.activities.first {
            await current.update(content)
            note("live 已更新 \(current.id)")
        } else {
            do {
                let activity = try Activity.request(attributes: KitelineLiveAttributes(host: "Mac Studio"), content: content)
                note("live 已开始 \(activity.id)，系统允许实时活动：\(ActivityAuthorizationInfo().areActivitiesEnabled)")
            } catch {
                note("live 开不了：\(error)，系统允许实时活动：\(ActivityAuthorizationInfo().areActivitiesEnabled)")
            }
        }
        #endif
    }

    /// SwiftUI 只在开着辅助功能时才建无障碍节点：照 XCTest 的做法在本进程里打开（第一次要等一会儿节点才建好）
    @MainActor private static var accessibilityOn = false
    @MainActor private static func withAccessibility(_ body: @escaping @MainActor () -> Void) {
        guard !accessibilityOn else { body(); return }
        accessibilityOn = true
        if let lib = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW) {
            typealias Setter = @convention(c) (Int32) -> Void
            for name in ["_AXSSetAutomationEnabled", "_AXSApplicationAccessibilitySetEnabled"] {
                if let symbol = dlsym(lib, name) { unsafeBitCast(symbol, to: Setter.self)(1) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { body() }
    }

    /// 各窗口里的无障碍元素（SwiftUI 的按钮、行、工具栏按钮都在里面），最上面的窗口在前
    @MainActor private static func accessibilityNodes() -> [NSObject] {
        var out: [NSObject] = []
        var seen = Set<ObjectIdentifier>()
        func walk(_ node: NSObject, _ depth: Int) {
            guard depth < 300, seen.insert(ObjectIdentifier(node)).inserted else { return }
            if node.accessibilityLabel?.isEmpty == false { out.append(node) }
            var kids = (node.accessibilityElements as? [NSObject]) ?? []
            if kids.isEmpty {
                let count = node.accessibilityElementCount()
                if count != NSNotFound, count > 0 { kids = (0..<count).compactMap { node.accessibilityElement(at: $0) as? NSObject } }
            }
            if let view = node as? UIView { kids += view.subviews.filter { !$0.isHidden && $0.alpha > 0.01 } }
            for kid in kids { walk(kid, depth + 1) }
        }
        for root in roots() { walk(root, 0) }
        return out
    }

    /// 从上往下找东西的起点：各窗口里弹出的页面（新任务这类 sheet，最上面那层在前），再是窗口本身
    /// menus 命令：找出挂着下拉菜单的按钮（UIButton.menu、工具栏的 UIBarButtonItem.menu），逐层写出菜单项和状态
    @MainActor private static func dumpMenus(_ only: String?) async {
        var menus: [(String, UIMenu)] = []
        func walk(_ view: UIView) {
            if let button = view as? UIButton, let menu = button.menu {
                menus.append((button.accessibilityLabel ?? button.currentTitle ?? "\(type(of: button))", menu))
            }
            if let bar = view as? UINavigationBar {
                for item in bar.items ?? [] {
                    for bbi in (item.leftBarButtonItems ?? []) + (item.rightBarButtonItems ?? []) {
                        if let menu = bbi.menu { menus.append((bbi.accessibilityLabel ?? bbi.title ?? "barItem", menu)) }
                    }
                }
            }
            view.subviews.forEach(walk)
        }
        roots().forEach(walk)
        var out: [String] = []
        func elements(_ menu: UIMenu) async -> [UIMenuElement] {
            var list: [UIMenuElement] = []
            for child in menu.children { list.append(child) }
            return list
        }
        func dump(_ menu: UIMenu, depth: Int) async {
            for child in await elements(menu) {
                let pad = String(repeating: "  ", count: depth)
                if let sub = child as? UIMenu {
                    out.append("\(pad)▸ \(sub.title.isEmpty ? "（分组）" : sub.title)" + (sub.options.contains(.displayInline) ? "（内联）" : ""))
                    await dump(sub, depth: depth + 1)
                } else if let action = child as? UIAction {
                    out.append("\(pad)- \(action.title)" + (action.attributes.contains(.disabled) ? " [禁用]" : "") + (action.state == .on ? " [✓]" : ""))
                } else if let command = child as? UICommand {
                    out.append("\(pad)- \(command.title)" + (command.attributes.contains(.disabled) ? " [禁用]" : "") + (command.state == .on ? " [✓]" : ""))
                } else {
                    out.append("\(pad)- \(type(of: child))")
                }
            }
        }
        for (label, menu) in menus where (only == nil || label.hasPrefix(only!)) && !menu.children.isEmpty {
            out.append("【\(label)】")
            await dump(menu, depth: 1)
        }
        // 已经弹出来的菜单（SwiftUI 的菜单打开时才生成）：逐行写出，禁用的标 [禁用]
        for (cell, _, _) in menuCells() {
            let traits = cell.accessibilityTraits
            let label = menuLabel(cell)
            out.append("· \(label)" + (traits.contains(.notEnabled) ? " [禁用]" : "") + (traits.contains(.selected) ? " [✓]" : "")
                       + (cell.isUserInteractionEnabled ? "" : " [不接点击]"))
        }
        // 开关是不是系统 UISwitch（防误触靠窗口手势判断它）
        var switches: [String] = []
        func findSwitches(_ view: UIView) {
            if let control = view as? UISwitch {
                switches.append("\(type(of: control)) on=\(control.isOn) tint=\(control.onTintColor.map { "\($0)" } ?? "nil")")
            }
            view.subviews.forEach(findSwitches)
        }
        roots().forEach(findSwitches)
        out.append("UISwitch ×\(switches.count)：" + switches.prefix(3).joined(separator: " | "))
        note("menus\n" + (out.isEmpty ? "没找到挂菜单的按钮" : out.joined(separator: "\n")))
    }

    /// 弹出来的下拉菜单里的每一行（系统的 _UIContextMenuCell），连同所在的列表和位置
    @MainActor private static func menuCells() -> [(UICollectionViewCell, UICollectionView, IndexPath)] {
        var out: [(UICollectionViewCell, UICollectionView, IndexPath)] = []
        func walk(_ view: UIView) {
            if let list = view as? UICollectionView, "\(type(of: list))".contains("ContextMenu") || list.visibleCells.contains(where: { "\(type(of: $0))".contains("ContextMenu") }) {
                for cell in list.visibleCells.sorted(by: { $0.frame.minY < $1.frame.minY }) {
                    if let path = list.indexPath(for: cell) { out.append((cell, list, path)) }
                }
                return
            }
            view.subviews.forEach(walk)
        }
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).forEach(walk)
        return out
    }

    /// 菜单一行上的字（系统把字放在行里的 _UIContextMenuCellContentView 上）
    @MainActor private static func menuLabel(_ cell: UIView) -> String {
        func find(_ view: UIView) -> String? {
            if "\(type(of: view))".contains("ContentView"), let label = view.accessibilityLabel, !label.isEmpty { return label }
            return view.subviews.lazy.compactMap(find).first
        }
        return cell.accessibilityLabel ?? find(cell) ?? ""
    }

    /// menutap <字>：在弹出的菜单里选这一行（子菜单就展开它），同手指点
    @MainActor private static func menuTap(_ text: String) {
        guard let (cell, list, path) = menuCells().first(where: { menuLabel($0.0).hasPrefix(text) }) else {
            note("menutap \(text)：没找到（菜单里有：\(menuCells().map { menuLabel($0.0) }.joined(separator: " | "))）"); return
        }
        let allowed = list.delegate?.collectionView?(list, shouldSelectItemAt: path) ?? true
        list.selectItem(at: path, animated: false, scrollPosition: [])
        list.delegate?.collectionView?(list, didSelectItemAt: path)
        note("menutap \(text)：\(allowed ? "已选" : "系统不让选（禁用）")（\(menuLabel(cell))）")
    }

    @MainActor private static func roots() -> [UIView] {
        var out: [UIView] = []
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).filter { !$0.isHidden }
        for window in windows.reversed() {
            var top = window.rootViewController
            var stack: [UIViewController] = []
            while let next = top?.presentedViewController { stack.append(next); top = next }
            out += stack.reversed().compactMap(\.view)
            out.append(window)
        }
        return out
    }

    @MainActor private static func tap(_ raw: String) {
        let nodes = accessibilityNodes()
        // 「订阅#2」= 字完全一样的第 2 个（同名的分区标题排在按钮前面时用）
        var label = raw, nth = 1
        if let mark = raw.lastIndex(of: "#"), let n = Int(raw[raw.index(after: mark)...]), n > 0 { label = String(raw[..<mark]); nth = n }
        let exact = nodes.filter { $0.accessibilityLabel == label }
        guard let hit = (exact.count >= nth ? exact[nth - 1] : nil) ?? (nth == 1 ? nodes.first(where: { $0.accessibilityLabel?.hasPrefix(label) == true }) : nil) else {
            note("tap \(label)：没找到")
            return
        }
        var done = hit.accessibilityActivate()
        if !done, let control = hit as? UIControl {
            control.sendActions(for: .touchUpInside)
            done = true
        }
        // 系统菜单（Menu）里的项是列表单元格：照系统选中那一格的路子交给列表的代理
        var view = hit as? UIView
        while !done, let current = view {
            if let cell = current as? UICollectionViewCell, let list = cell.superview(of: UICollectionView.self), let index = list.indexPath(for: cell) {
                if list.delegate?.collectionView?(list, shouldSelectItemAt: index) != false {
                    list.selectItem(at: index, animated: false, scrollPosition: [])
                    list.delegate?.collectionView?(list, didSelectItemAt: index)
                    done = true
                }
            }
            view = current.superview
        }
        var chain: [String] = []
        var up = hit as? UIView
        while let current = up, chain.count < 12 { chain.append(String(describing: type(of: current)) + (current.gestureRecognizers?.isEmpty == false ? "[手势 \(current.gestureRecognizers!.map { String(describing: type(of: $0)) }.joined(separator: ","))]" : "")); up = current.superview }
        note("tap \(label)：\(done ? "已点" : "找到了但点不了")（\(type(of: hit))，\(hit.accessibilityLabel ?? "")）" + (done ? "" : " 上层：" + chain.joined(separator: " < ")))
    }

    /// 导航类的命令转给 MainView（object 是整行命令）
    static let command = Notification.Name("TARSDebugRemoteCommand")
    @MainActor private static var listening = false
    private static var caches: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0] }

    /// 窗口里的滚动区（从上到下、从左到右）
    @MainActor private static func scrollViews(in window: UIWindow) -> [UIScrollView] {
        var found: [UIScrollView] = []
        func walk(_ view: UIView) {
            if let scroll = view as? UIScrollView, !(scroll is UITextView), scroll.bounds.height > 100, !scroll.isHidden { found.append(scroll) }
            view.subviews.forEach(walk)
        }
        walk(window)
        return found
    }

    /// 排查用的一行记录：追加到 Library/Caches/remote-notes.txt（带时间），真机用 devicectl device copy from 取回
    static func note(_ text: String) {
        let url = caches.appendingPathComponent("remote-notes.txt")
        let line = "\(Date().formatted(date: .omitted, time: .standard)) \(text)\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    @MainActor static func listen() {
        guard !listening else { return }
        listening = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        for action in actions {
            CFNotificationCenterAddObserver(center, nil, { _, _, name, _, _ in
                guard let name = name?.rawValue as String? else { return }
                let action = String(name.dropFirst("tars.demo.".count))
                Task { @MainActor in DebugRemote.run(action) }
            }, "tars.demo.\(action)" as CFString, nil, .deliverImmediately)
        }
    }

    @MainActor private static func run(_ action: String) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.compactMap(\.keyWindow).first else { return }
        func splitController(_ controller: UIViewController?) -> UISplitViewController? {
            guard let controller else { return nil }
            if let split = controller as? UISplitViewController { return split }
            return controller.children.lazy.compactMap { splitController($0) }.first
        }
        switch action {
        case "sidebar.hide": splitController(window.rootViewController)?.hide(.primary)
        case "sidebar.show": splitController(window.rootViewController)?.show(.primary)
        case "rotate.landscape", "rotate.portrait":
            // 普通 iPhone 走首页旋转按钮同一条路（只竖屏的 App 不放开方向转不过去）
            if Rotation.shared.available {
                Rotation.shared.set(action == "rotate.landscape")
            } else {
                window.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: action == "rotate.landscape" ? .landscapeRight : .portrait))
            }
        case "rotate.fake":
            // 模拟器里的 iPad 窗口转不动（没有 Simulator.app、系统也不让 App 自己转）：把窗口按横屏尺寸布局再顺时针转 90°，
            // 截图后在电脑上逆时针转回来，就是一张真实横屏排版的图（只在截图版 / 调试版里，拍宣传图用）
            let b = window.screen.bounds
            window.bounds = CGRect(x: 0, y: 0, width: b.height, height: b.width)
            window.center = CGPoint(x: b.width / 2, y: b.height / 2)
            window.transform = CGAffineTransform(rotationAngle: .pi / 2)
            window.rootViewController?.view.setNeedsLayout()
        case "dump":
            let insets = window.safeAreaInsets
            var lines = ["window \(Int(window.bounds.width))x\(Int(window.bounds.height)) safe=\(Int(insets.top)),\(Int(insets.left)),\(Int(insets.bottom)),\(Int(insets.right))"]
            for (index, scroll) in scrollViews(in: window).enumerated() {
                let frame = scroll.convert(scroll.bounds, to: window)
                lines.append("#\(index) \(type(of: scroll)) frame=\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
                             + " content=\(Int(scroll.contentSize.width))x\(Int(scroll.contentSize.height))"
                             + " offset=\(Int(scroll.contentOffset.x)),\(Int(scroll.contentOffset.y))"
                             + " inset=\(Int(scroll.adjustedContentInset.top)),\(Int(scroll.adjustedContentInset.bottom))"
                             // 左右也记：横着时刘海那侧的安全区有没有被滚动区再让一次
                             + " insetLR=\(Int(scroll.adjustedContentInset.left)),\(Int(scroll.adjustedContentInset.right))"
                             + " safeLR=\(Int(scroll.safeAreaInsets.left)),\(Int(scroll.safeAreaInsets.right))"
                             + " firstChildX=\(Int(scroll.subviews.first.map { $0.convert($0.bounds, to: window).minX } ?? -1))")
            }
            let path = ProcessInfo.processInfo.environment["TARS_DEMO_DUMP"] ?? caches.appendingPathComponent("remote-dump.txt").path
            try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        case "cmd":
            let path = ProcessInfo.processInfo.environment["TARS_DEMO_CMD"] ?? caches.appendingPathComponent("remote-cmd.txt").path
            guard let line = (try? String(contentsOfFile: path, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines), !line.isEmpty else { return }
            let parts = line.split(separator: " ").map(String.init)
            if parts.first == "focus" {
                func field(_ view: UIView) -> UIView? {
                    if let text = view as? UITextView, text.isEditable { return text }
                    if view is UITextField { return view }
                    return view.subviews.lazy.compactMap(field).first
                }
                field(window)?.becomeFirstResponder()
            } else if parts.first == "blur" {
                // 收起键盘（type 之后键盘会挡住对话，截图看不到）
                window.endEditing(true)
            } else if parts.first == "route", parts.count >= 2, parts[1].first?.isNumber == true || parts[1].contains(":") {
                // route 后面跟地址才是这条；route usage 之类的页面名转给 MainView
                // 每个地址走哪张网卡（免费版不经 VPN 隧道连局域网的判断，见 LocalRoute），写进 remote-notes.txt
                note("route " + LocalRoute.explain(Array(parts.dropFirst())))
            } else if parts.first == "tp", parts.count >= 2 {
                // tp context / tp rewind:1：打开当前对话页的上下文构成、第 N 轮的撤回面板（见 TransparencyRequest）
                TransparencyRequest.shared.ask = parts[1]
            } else if parts.first == "pair", parts.count >= 2 {
                // pair <配对链接>：照扫码配对（模拟器里点不了屏幕；测电脑互联、换电脑用）
                Task {
                    guard let link = PairingLink(parts[1]) else { note("pair：链接解析不了"); return }
                    do {
                        let mac = try await Pairing.pair(link)
                        UserDefaults.standard.set(true, forKey: "onboarded")
                        MacStore.shared.save(mac)
                        note("pair：已配对「\(mac.name)」")
                    } catch { note("pair 失败：\(error.localizedDescription)") }
                }
            } else if parts.first == "demo" {
                // demo / demo off：进出演示模式（模拟器里点不了「体验演示模式」；测演示提示条用）
                if parts.count > 1, parts[1] == "off" { MacStore.shared.forget() } else { UserDefaults.standard.set(true, forKey: "onboarded"); MacStore.shared.enterDemo() }
                note("demo：\(MacStore.shared.isDemo ? "演示中" : "已退出")")
            } else if parts.first == "mac" {
                // mac：现在连的是哪台电脑、同组的其他电脑（电脑互联，见 MacStore.others）
                let mac = MacStore.shared.current
                note("mac 当前「\(mac?.name ?? "无")」\(mac?.computerId ?? "-") \(mac?.addresses.map(\.absoluteString).joined(separator: ",") ?? "")；其他："
                     + (mac?.others ?? []).map { "「\($0.name)」\($0.computerId ?? "-") \($0.addresses.first?.absoluteString ?? "")" }.joined(separator: "，"))
            } else if parts.first == "trhost" {
                // trhost [local] <英文>：直接交给连着的电脑翻，看结果（不受当前翻译服务设置影响）
                let local = parts.count > 1 && parts[1] == "local"
                let text = parts.dropFirst(local ? 2 : 1).joined(separator: " ")
                Task {
                    guard let host = Translator.shared.hostTranslate else { note("trhost：电脑没有翻译功能"); return }
                    let t0 = Date()
                    do { note("trhost\(local ? " local" : "")：\(try await host(text, "auto", "zh-Hans", local))（\(String(format: "%.2f", Date().timeIntervalSince(t0))) 秒）") }
                    catch { note("trhost 失败：\((error as? TranslateError)?.message ?? "\(error)")") }
                }
            } else if parts.first == "trprobe" {
                // probeApple 只在调试版里有（截图版带 SNAPSHOT 不带 DEBUG，没有这个方法）
                #if DEBUG
                Task { await Translator.shared.probeApple() }
                #endif
            } else if parts.first == "translated" {
                // 每条翻译的状态、试过哪些服务、为什么换下一个 / 失败，加上当前设置和系统翻译语言包状态
                let t = Translator.shared
                note("translate 设置 \(t.source)→\(t.target) \(t.engine.rawValue) auto=\(t.auto)：\(t.debugStates)")
                #if canImport(Translation)
                if #available(iOS 18, *) {
                    Task {
                        let a = LanguageAvailability()
                        for (from, to) in [("en", "zh-Hans"), ("zh-Hans", "en")] {
                            let status = await a.status(from: Locale.Language(identifier: from), to: Locale.Language(identifier: to))
                            note("translate 语言包 \(from)→\(to)：\(status)")
                        }
                    }
                }
                #endif
            } else if parts.first == "free", parts.count == 2 {
                // 模拟免费版开 / 关（同设置里的开关；截图版没有这个开关）
                #if DEBUG
                Store.shared.simulateFree = parts[1] == "on"
                #endif
                note("free \(parts[1]) isPro=\(Store.shared.isPro)")
            } else if parts.first == "store" {
                // store：订阅状态；store buy <第几个>：买（系统的确认框要人点）；store restore：恢复购买（沙盒实测用）
                let store = Store.shared
                Task {
                    if parts.count >= 3, parts[1] == "buy", let index = Int(parts[2]) {
                        if store.products.isEmpty { await store.loadProducts() }
                        guard store.products.indices.contains(index) else { note("store buy：没有第 \(index) 个"); return }
                        await store.buy(store.products[index])
                    } else if parts.count >= 2, parts[1] == "restore" {
                        await store.restore()
                    } else {
                        await store.refresh()
                        if store.products.isEmpty { await store.loadProducts() }
                    }
                    note("store isPro=\(store.isPro) plan=\(store.plan ?? "-") 商品=\(store.products.map { "\($0.id) \($0.displayPrice)" }) 提示=\(store.message ?? "-")")
                }
            } else if parts.first == "termfocus" {
                // 点一下终端（弹出键盘和辅助键条）
                func terminal(_ view: UIView) -> UIView? {
                    if String(describing: type(of: view)) == "TerminalView" { return view }
                    return view.subviews.lazy.compactMap(terminal).first
                }
                _ = terminal(window)?.becomeFirstResponder()
            } else if parts.first == "inbound", parts.count >= 2 {
                InboundFiles.shared.receive(URL(fileURLWithPath: String(line.dropFirst("inbound ".count))))
            } else if parts.first == "link", parts.count == 2, let url = URL(string: parts[1]) {
                // 当作点了这条提示词链接（模拟器里 simctl openurl 会先弹「在 Kiteline 中打开？」，点不了）
                PromptLinks.shared.receive(url)
            } else if parts.first == "live", parts.count >= 2 {
                // 实时活动排版：live <电脑生成的 content-state JSON> = 本地开一个或更新现有的；live end = 结束全部
                // （模拟器收不到实时活动推送：App 没被允许通知时 simctl push 报 2003）
                Task { await Self.live(String(line.dropFirst("live ".count))) }
            } else if parts.first == "hit", parts.count == 3, let x = Double(parts[1]), let y = Double(parts[2]) {
                // hit x y：屏幕上这一点被哪个视图接住（查「按钮看得见点不动」），记下它往上几层
                var chain: [String] = []
                var view = window.hitTest(CGPoint(x: x, y: y), with: nil)
                while let current = view, chain.count < 8 {
                    let f = current.convert(current.bounds, to: window)
                    chain.append("\(type(of: current))[\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))]")
                    view = current.superview
                }
                note("hit \(Int(x)),\(Int(y))：" + chain.joined(separator: " ← "))
            } else if parts.first == "frame", parts.count >= 2 {
                // frame <标签>：屏幕上这些控件的位置大小（比对各页标题字号）
                let label = String(line.dropFirst("frame ".count))
                let found = accessibilityNodes().filter { $0.accessibilityLabel == label }
                note("frame \(label)：" + found.map { let f = $0.accessibilityFrame; return "\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))" }.joined(separator: "；"))
            } else if parts.first == "tap", parts.count >= 2 {
                withAccessibility { tap(String(line.dropFirst("tap ".count))) }
            } else if parts.first == "menus" {
                // menus [按钮上的字] = 把屏幕上按钮挂的下拉菜单（含子菜单）逐项写进 remote-notes.txt，标出禁用的 [禁用] 和打勾的 [✓]
                // （模拟器里点不开子菜单，看「发灰」靠它，12-03 反馈筛选菜单发灰）
                let only = parts.count >= 2 ? String(line.dropFirst("menus ".count)) : nil
                Task { @MainActor in await dumpMenus(only) }
            } else if parts.first == "menutap", parts.count >= 2 {
                menuTap(String(line.dropFirst("menutap ".count)))
            } else if parts.first == "type", parts.count >= 2 {
                // 往第一个输入框里打字（筛选框、搜索框、多行的任务内容框）：type 关键词
                withAccessibility {
                    func field(_ view: UIView) -> UIView? {
                        if let text = view as? UITextField, !text.isHidden { return text }
                        if let text = view as? UITextView, text.isEditable, !text.isHidden { return text }
                        return view.subviews.lazy.compactMap(field).first
                    }
                    guard let target = roots().lazy.compactMap(field).first else { note("type：没有输入框"); return }
                    target.becomeFirstResponder()
                    let words = String(line.dropFirst("type ".count))
                    if let text = target as? UITextField { text.text = ""; text.insertText(words); note("type 打进了 UITextField：\(text.text ?? "")") }
                    if let text = target as? UITextView { text.text = ""; text.insertText(words); note("type 打进了 UITextView：\(text.text ?? "")") }
                }
            } else if parts.first == "popgesture" {
                // popgesture = 各导航控制器的左边缘返回手势：开没开、代理是谁、现在会不会开始（藏了导航栏的对话页要能右滑返回）
                func navs(_ vc: UIViewController?) -> [UINavigationController] {
                    guard let vc else { return [] }
                    return (vc is UINavigationController ? [vc as! UINavigationController] : []) + vc.children.flatMap(navs) + navs(vc.presentedViewController)
                }
                let rows = navs(window.rootViewController).filter { $0.viewControllers.count > 1 }.map { nav -> String in
                    guard let pop = nav.interactivePopGestureRecognizer else { return "\(nav.viewControllers.count) 页：没有返回手势" }
                    let begin = pop.delegate?.gestureRecognizerShouldBegin?(pop) ?? true
                    return "\(nav.viewControllers.count) 页 导航栏\(nav.isNavigationBarHidden ? "藏着" : "显示") 手势 enabled=\(pop.isEnabled) delegate=\(pop.delegate.map { String(describing: type(of: $0)) } ?? "nil") shouldBegin=\(begin)"
                }
                note("popgesture " + (rows.isEmpty ? "没有推进去的页面" : rows.joined(separator: " ; ")))
            } else if parts.first == "labels" {
                withAccessibility {
                    note("labels " + accessibilityNodes().compactMap(\.accessibilityLabel).map { $0.replacingOccurrences(of: "\n", with: " ") }.joined(separator: " | "))
                }
            } else if parts.first == "hit", parts.count == 3, let x = Double(parts[1]), let y = Double(parts[2]) {
                // hit <x> <y> = 这一点（窗口坐标，单位点）上系统命中测试落到哪个视图，连同往上几层、各自的位置记进 remote-notes.txt（排查「点不动」）
                let point = CGPoint(x: x, y: y)
                var chain: [String] = []
                var view = window.hitTest(point, with: nil)
                while let current = view, chain.count < 14 {
                    let frame = current.convert(current.bounds, to: window)
                    chain.append("\(type(of: current)) \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))×\(Int(frame.height))")
                    view = current.superview
                }
                note("hit \(Int(x)),\(Int(y))：" + chain.joined(separator: " ← "))
                // SwiftUI 里的东西在 UIKit 那层只看得到宿主视图：再列出盖着这一点的无障碍元素（框住这一点的，带位置和字）
                withAccessibility {
                    var found: [String] = []
                    var seen = Set<ObjectIdentifier>()
                    func walk(_ node: NSObject, _ depth: Int) {
                        guard depth < 300, found.count < 40, seen.insert(ObjectIdentifier(node)).inserted else { return }
                        let frame = node.accessibilityFrame
                        if frame.contains(point), !(node is UIView) || node.accessibilityLabel?.isEmpty == false {
                            found.append("\(type(of: node))「\(node.accessibilityLabel ?? "")」\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))×\(Int(frame.height))")
                        }
                        var kids = (node.accessibilityElements as? [NSObject]) ?? []
                        if kids.isEmpty {
                            let count = node.accessibilityElementCount()
                            if count != NSNotFound, count > 0 { kids = (0..<count).compactMap { node.accessibilityElement(at: $0) as? NSObject } }
                        }
                        if let view = node as? UIView { kids += view.subviews.filter { !$0.isHidden && $0.alpha > 0.01 } }
                        for kid in kids { walk(kid, depth + 1) }
                    }
                    walk(window, 0)
                    note("hit \(Int(x)),\(Int(y)) 无障碍：" + found.joined(separator: " | "))
                }
            } else if parts.first == "media", parts.count >= 2 {
                // media <第几个>:play / rate=1.5 / seek=10 / turn / full / state（同 Mac 自检的 media 步骤），结果记进 remote-notes.txt
                note("media \(parts[1])：\(MediaPlayback.debug(String(parts[1])))")
            } else if parts.first == "worldjs" {
                WorldBridge.current?.evaluate(String(line.dropFirst("worldjs".count)))
            } else if parts.first == "scroll", parts.count == 3, let index = Int(parts[1]), let delta = Double(parts[2]) {
                let list = scrollViews(in: window)
                guard list.indices.contains(index) else { note("scroll：只有 \(list.count) 个滚动区"); return }
                let scroll = list[index]
                let lowest = -scroll.adjustedContentInset.top
                let highest = max(lowest, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
                let y = min(max(scroll.contentOffset.y + delta, lowest), highest)
                note("scroll \(index)/\(list.count)：内容高 \(Int(scroll.contentSize.height)) \(Int(scroll.contentOffset.y))→\(Int(y))")
                scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: true)
            } else {
                NotificationCenter.default.post(name: command, object: line)
            }
        default: break
        }
    }
}
#endif
