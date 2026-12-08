import Foundation
import QuartzCore

/// 只在调试版里、并且启动时带 TARS_PERF_TRACE=1 才工作：主线程一轮忙超过 30 ms（滑动时就是掉帧），
/// 把这一轮里做过的事（处理了哪个推送事件、各花多少毫秒、哪些页面重算了几次）打到控制台。
/// 真机经 Wi-Fi 时 Instruments 连不上，用 `xcrun devicectl device process launch --console` 收这些打印来查卡在哪
enum PerfTrace {
    #if DEBUG
    @MainActor static let enabled = ProcessInfo.processInfo.environment["TARS_PERF_TRACE"] == "1"
    @MainActor private static var trail: [String] = []
    @MainActor private static var bodies: [String: Int] = [:]
    @MainActor private static var observer: CFRunLoopObserver?
    #endif

    /// 记一件事（只有这一轮卡了才打印）
    @MainActor static func mark(_ text: @autoclosure () -> String) {
        #if DEBUG
        guard enabled else { return }
        trail.append(text())
        if trail.count > 60 { trail.removeFirst(trail.count - 60) }
        #endif
    }

    /// 量一段代码花了多久，超过 0.5 ms 才记
    @MainActor static func measure<T>(_ name: @autoclosure () -> String, _ work: () -> T) -> T {
        #if DEBUG
        guard enabled else { return work() }
        let start = CACurrentMediaTime()
        let result = work()
        let ms = (CACurrentMediaTime() - start) * 1000
        if ms > 0.5 { mark(String(format: "%@ %.1fms", name(), ms)) }
        return result
        #else
        return work()
        #endif
    }

    /// 某个页面的 body 又算了一次
    @MainActor static func body(_ name: String) {
        #if DEBUG
        guard enabled else { return }
        bodies[name, default: 0] += 1
        #endif
    }

    @MainActor static func start() {
        #if DEBUG
        guard enabled, observer == nil else { return }
        var wokeAt: CFTimeInterval = 0
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue,
                                                          true, Int.max) { _, activity in
            MainActor.assumeIsolated {
                let now = CACurrentMediaTime()
                if activity == .afterWaiting {
                    wokeAt = now
                    trail.removeAll(keepingCapacity: true)
                    bodies.removeAll(keepingCapacity: true)
                    MainSampler.shared.begin()
                } else if wokeAt > 0 {
                    let ms = (now - wokeAt) * 1000
                    let hot = MainSampler.shared.end()
                    if ms > 30 {
                        let counts = bodies.sorted { $0.value > $1.value }.map { "\($0.key)×\($0.value)" }.joined(separator: " ")
                        print("[卡 \(Int(ms))ms] \(trail.joined(separator: " | "))  ‖ body: \(counts)")
                        if !hot.isEmpty { print("[热点 \(Int(ms))ms] " + hot) }
                    }
                    wokeAt = 0
                }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.observer = observer
        if ProcessInfo.processInfo.environment["TARS_PERF_SAMPLE"] == "1" { MainSampler.shared.install() }
        print("[PerfTrace] 开始记录")
        #endif
    }
}

#if DEBUG && os(iOS) && arch(arm64)
import Darwin

/// 主线程采样（调试版、TARS_PERF_TRACE=1 且 TARS_PERF_SAMPLE=1）：真机经 Wi-Fi 用不了 Instruments，自己当采样器。
/// 主线程一轮忙超过 20 ms 起，后台线程每 4 ms 停一下主线程、沿帧指针抓一次调用栈；这一轮结束时按「自己代码里最深的那一帧」
/// 统计次数，打出前几名（Swift 符号是没解开的名字，在 Mac 上 `swift demangle` 解）
final class MainSampler: @unchecked Sendable {
    static let shared = MainSampler()
    private let lock = NSLock()
    private var main: thread_act_t = 0
    private var since: CFTimeInterval = 0
    private var samples: [[UInt]] = []
    private var ownStart: UInt = 0, ownEnd: UInt = 0

    func install() {
        main = mach_thread_self()
        var info = Dl_info()
        if dladdr(#dsohandle, &info) != 0, let base = info.dli_fbase { ownStart = UInt(bitPattern: base); ownEnd = ownStart + 512 * 1024 * 1024 }
        let thread = Thread { [self] in
            while true {
                usleep(4000)
                lock.lock(); let start = since; lock.unlock()
                guard start > 0, CACurrentMediaTime() - start > 0.02 else { continue }
                if let stack = sample() { lock.lock(); if since == start { samples.append(stack) }; lock.unlock() }
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func begin() { lock.lock(); since = CACurrentMediaTime(); samples.removeAll(keepingCapacity: true); lock.unlock() }

    /// 这一轮结束：热点（最深的自己代码那一帧 × 次数，前 6 名；外加最深的系统那一帧前 3 名）
    func end() -> String {
        lock.lock(); let taken = samples; since = 0; samples = []; lock.unlock()
        guard !taken.isEmpty else { return "" }
        var own: [String: Int] = [:], top: [String: Int] = [:]
        for stack in taken {
            // 最深的几帧记「库名+偏移」（系统库的符号在真机上是 <redacted>，拿到 Mac 上按设备符号解）
            let deep = stack.prefix(8).map(where_).joined(separator: "<")
            top[deep, default: 0] += 1
            if let mine = stack.first(where: { $0 >= ownStart && $0 < ownEnd }) { own[name(mine), default: 0] += 1 }
        }
        for stack in taken { print("[栈] " + stack.prefix(24).map(where_).joined(separator: " ")) }
        let fmt = { (d: [String: Int], n: Int) in d.sorted { $0.value > $1.value }.prefix(n).map { "\($0.value)× \($0.key)" }.joined(separator: " ; ") }
        return "采样 \(taken.count) 次 ‖ 自己: \(fmt(own, 6))"
    }

    /// 库名+偏移（相对库的加载地址）
    private func where_(_ address: UInt) -> String {
        var info = Dl_info()
        guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0, let file = info.dli_fname, let base = info.dli_fbase else { return String(format: "0x%lx", address) }
        let image = (String(cString: file) as NSString).lastPathComponent
        return String(format: "%@+0x%lx", image, address - UInt(bitPattern: base))
    }

    private func name(_ address: UInt) -> String {
        var info = Dl_info()
        guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0, let symbol = info.dli_sname else { return String(format: "0x%lx", address) }
        return String(cString: symbol)
    }

    private func sample() -> [UInt]? {
        guard thread_suspend(main) == KERN_SUCCESS else { return nil }
        defer { thread_resume(main) }
        var state = arm_thread_state64_t()
        var count = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<UInt32>.size)
        let kr = withUnsafeMutablePointer(to: &state) {
            $0.withMemoryRebound(to: natural_t.self, capacity: Int(count)) { thread_get_state(main, ARM_THREAD_STATE64, $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return nil }
        let strip: (UInt64) -> UInt = { UInt($0 & 0x0000_007F_FFFF_FFFF) }
        var stack = [strip(state.__pc), strip(state.__lr)]
        var fp = UInt(state.__fp)
        let sp = UInt(state.__sp)
        for _ in 0..<96 {
            guard fp >= sp, fp & 7 == 0, fp < sp + 8 * 1024 * 1024 else { break }
            guard let frame = UnsafePointer<UInt>(bitPattern: fp) else { break }
            let next = frame[0], ret = strip(UInt64(frame[1]))
            if ret == 0 { break }
            stack.append(ret)
            if next <= fp { break }
            fp = next
        }
        return stack
    }
}
#else
final class MainSampler {
    static let shared = MainSampler()
    func install() {}
    func begin() {}
    func end() -> String { "" }
}
#endif
