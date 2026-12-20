import Darwin
import Foundation

/// 内存冲高时留个记录，好查是什么操作引起的（12-15）。
///
/// 12-15 量用户开了 1 天 18 小时的正式版：占用 639 MB，默认堆里还在用的只有 211 MB，另有 280 MB 是峰值过后释放了、
/// malloc 却没还给系统的空闲块（碎片率 58%），历史峰值 3.7 GB。测试实例空闲 73 MB、开一个会话约 105 MB、六列约 260 MB，
/// 和对话长短无关（只载入最近一页）。试过空闲时调 malloc_zone_pressure_relief 让 malloc 还空页：这台 Mac 的系统上它什么都不还
/// （造 1.8 GB、释放六成后调用，返回 0），所以没做。要降下来得找到冲高的那次操作，这里只记日志、不动任何东西：
/// 每 30 秒读一次自己的占用（一次 task_info），过了 1 GB 且比上次记的高出 256 MB 才写一行；watcher 发来的特别大的一条另见 WatcherLineReader。
/// KL_MEMWATCH_MB 改起记的门槛（测试用）。
enum MemoryWatch {
    private static let queue = DispatchQueue(label: "kiteline.memwatch", qos: .utility)
    private static var timer: DispatchSourceTimer?
    private static var logged = 0

    static func start() {
        guard timer == nil else { return }
        let floor = Int(ProcessInfo.processInfo.environment["KL_MEMWATCH_MB"] ?? "") ?? 1024
        let tick = DispatchSource.makeTimerSource(queue: queue)
        tick.schedule(deadline: .now() + 30, repeating: 30, leeway: .seconds(5))
        tick.setEventHandler {
            let now = footprintMB()
            guard now >= floor, now >= logged + 256 || logged == 0 else { return }
            logged = now
            Log.write("内存占用升到 \(now) MB（启动以来最高），前后几行日志就是当时在做的事")
        }
        tick.resume()
        timer = tick
    }

    /// 本进程的内存占用（活动监视器「内存」一栏那个数）
    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint >> 20) : 0
    }
}
