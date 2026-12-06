#if os(iOS) && !KITELINE_MAC
import Foundation
import UIKit

/// 手机重启后、第一次解锁之前 App 被系统在后台叫起来（手表发请求、实时活动换令牌、推送……）时的守卫。
///
/// 那段时间钥匙串（配对令牌）和 App 的设置文件都还是加密的、读不出来：钥匙串报 errSecInteractionNotAllowed，
/// UserDefaults 全是默认值。原来照常启动，配对读不到就当成「没配对」，用户解锁后打开 App 就要重新输配对码；
/// 这期间谁往 UserDefaults 写一笔，系统还会拿这份「空设置」盖掉原来的设置（12-02 反馈：重启后配对、设置全丢）。
///
/// 现在一启动先看数据能不能读：读不了就什么都不做（不连手表、不起推送和实时活动、界面只画一块底色），
/// 等系统发「受保护数据可用」（解锁）再把这些照常启动、重读配对。
@MainActor
final class ProtectedLaunch: KLObservable {
    let _klRegistrar = KLRegistrar.make()
    static let shared = ProtectedLaunch()

    /// 还在等第一次解锁：界面别显示配对页 / 引导页，后台的事先别做
    @Tracked private(set) var waiting = false
    private var pending: [() -> Void] = []
    private var observers: [NSObjectProtocol] = []

    private init() {}

    /// 现在能不能读受保护的数据（钥匙串、设置、缓存文件）
    static var available: Bool {
        #if DEBUG
        // 调试：模拟「重启后还没解锁」（KITELINE_FAKE_LOCKED=秒数，到时间当作解锁了）
        if let fake = ProcessInfo.processInfo.environment["KITELINE_FAKE_LOCKED"], let seconds = Double(fake),
           Date().timeIntervalSince(launchedAt) < seconds { return false }
        #endif
        return UIApplication.shared.isProtectedDataAvailable
    }

    #if DEBUG
    private static let launchedAt = Date()
    #endif

    /// 要读设置 / 钥匙串的启动步骤都经这里：数据能读就马上做，不能读就排到解锁之后
    func run(_ work: @escaping () -> Void) {
        if waiting || !Self.available {
            begin()
            pending.append(work)
        } else {
            work()
        }
    }

    private func begin() {
        guard !waiting else { return }
        waiting = true
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { ProtectedLaunch.shared.check() }
            },
            // 解锁的通知万一没收到（App 挂起时错过），回到前台时再看一次
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { ProtectedLaunch.shared.check() }
            },
        ]
        #if DEBUG
        // 模拟锁定时没有系统通知：每秒看一次
        if ProcessInfo.processInfo.environment["KITELINE_FAKE_LOCKED"] != nil {
            Task { @MainActor in
                while ProtectedLaunch.shared.waiting {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    ProtectedLaunch.shared.check()
                }
            }
        }
        #endif
    }

    private func check() {
        guard waiting, Self.available else { return }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        // 先重读配对，再放开界面：不会闪一下配对页
        MacStore.shared.reload()
        let work = pending
        pending = []
        work.forEach { $0() }
        waiting = false
    }
}
#endif
