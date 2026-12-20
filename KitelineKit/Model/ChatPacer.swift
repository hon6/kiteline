import Foundation

/// 把各个会话的界面更新错开：主线程每一轮（从被唤醒到界面提交完）只放行一个会话的更新，其余排到后面几轮。
/// 电脑一次推来好几个会话的新内容时（watcher 每 0.2 秒看一遍，几个在跑的会话常常同时有新消息、同时在逐字输出），
/// 原来几列对话页在同一轮里一起重算、一起排版，每列十几毫秒叠起来就是一次几十上百毫秒的停顿（12-15 Mac 测试台 6 列：最长 161 毫秒）。
/// 错开以后每一轮只做一列的活，中间界面照常提交、照常响应键盘鼠标；只有一个会话在更新时当场执行，不多等。
/// 同一个会话排着的几次更新一起放行（先后次序不变），主线程忙不过来时逐字的那几次自然合成一次重画。
/// 只在 Mac 主包启用；iPhone / iPad、macOS 12 兼容包照旧当场执行
@MainActor
final class ChatPacer {
    static let shared = ChatPacer()

    private var queue: [(key: String, work: [() -> Void])] = []
    /// 这一轮已经放行过一个
    private var taken = false
    private var observer: CFRunLoopObserver?
    private var kicked = false

    static var enabled: Bool {
        #if os(macOS) && KL_MODERN
        true
        #else
        false
        #endif
    }

    func run(_ key: String, _ work: @escaping () -> Void) {
        guard Self.enabled else { work(); return }
        install()
        if !taken, queue.isEmpty {
            taken = true
            PerfTrace.mark("当场 \(key.prefix(14))")
            work()
            return
        }
        if let index = queue.firstIndex(where: { $0.key == key }) {
            queue[index].work.append(work)
        } else {
            queue.append((key, [work]))
        }
    }

    /// 排到后面的轮次里做，不当场执行（正在界面更新过程中、不能当场动界面时用）
    func later(_ key: String, _ work: @escaping () -> Void) {
        guard Self.enabled else { DispatchQueue.main.async(execute: work); return }
        install()
        if let index = queue.firstIndex(where: { $0.key == key }) {
            queue[index].work.append(work)
        } else {
            queue.append((key, [work]))
        }
    }

    /// 这个会话排着的更新现在就做完（要清空、重读它之前）
    func flush(_ key: String) {
        guard let index = queue.firstIndex(where: { $0.key == key }) else { return }
        let item = queue.remove(at: index)
        for work in item.work { work() }
    }

    var pending: Int { queue.count }

    private func install() {
        guard observer == nil else { return }
        // 排在系统提交界面（Core Animation、SwiftUI 的那几个观察者）之后：这一轮的界面交出去了，再放下一个
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max) { _, _ in
            MainActor.assumeIsolated { ChatPacer.shared.turnEnded() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.observer = observer
    }

    private func turnEnded() {
        taken = false
        guard !queue.isEmpty, !kicked else { return }
        kicked = true
        DispatchQueue.main.async { [self] in
            kicked = false
            guard !taken, !queue.isEmpty else { return }
            taken = true
            let item = queue.removeFirst()
            PerfTrace.mark("放行 \(item.key.prefix(14)) ×\(item.work.count) 还排着 \(queue.count)")
            for work in item.work { work() }
        }
    }
}
