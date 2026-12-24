import Foundation
import Observation
import StoreKit

/// 订阅（Kiteline Pro，StoreKit 2）。Mac 端不做任何限制，只在手机上分（10-29）：
/// - 免费版：在电脑所在的 Wi-Fi（局域网）里全部功能都能用——看、回复、语音、发图、点允许、新建任务……
/// - 订阅后：不在同一个 Wi-Fi 也能连（远程访问：点对点 / 中继 / Tailscale）。不设免费试用：局域网本来就免费（10-29）
@MainActor
final class Store: KLObservable {
    let _klRegistrar = KLRegistrar.make()
    static let shared = Store()

    /// App Store Connect 里建的订阅（同一个订阅组「Kiteline Pro」）
    static let productIds = ["com.mrhong.tars.pro.monthly", "com.mrhong.tars.pro.yearly"]
    /// 使用条款：自己的页面（订阅说明 + 免责），里面引用苹果的标准许可协议（EULA）；页面在 relay/site/，用 relay/site.sh 发布
    static var termsURL: URL { Lang.site("terms") }   // 英文界面跳到页面里的英文部分
    static var privacyURL: URL { Lang.site("privacy") }   // 英文界面跳到页面里的英文部分
    static var supportURL: URL { Lang.site("support") }   // 英文界面跳到页面里的英文部分

    enum Reason { case remote, settings }

    @Tracked private(set) var products: [Product] = []
    /// App Store 里确实买了、还在有效期
    @Tracked private(set) var entitled = false
    /// 买的是哪个方案：year / month（报给电脑的使用统计，运营后台分年付、月付）；没买是 nil
    @Tracked private(set) var plan: String?
    @Tracked private(set) var loadingProducts = false
    @Tracked private(set) var purchasing: String?
    /// 首次免费试用还能不能用（每个 Apple ID 只有一次）
    @Tracked private(set) var trialEligible = true
    @Tracked var message: String?
    /// 当前有效订阅的 App Store 签名凭证（JWS）：替连着的电脑开通 Kiteline Pro 时交给 Kiteline 服务器核验（ComputerPro）
    private(set) var receipt: String?
    /// 付费页开着，以及为什么弹的
    @Tracked var paywall: Reason?

    /// 开发版（Xcode 装的）默认全部放开，免得还没在 App Store Connect 建好商品就把自己锁住；
    /// 设置里打开「模拟免费版」才按真的订阅状态来。
    /// KL_DEVBUILD：ios/build.sh device 装到手机上的开发版（含 CONFIG=Release 的优化版）都带这个标记，同样放开；App Store / TestFlight 版不带
    #if DEBUG || KL_DEVBUILD
    @Tracked var simulateFree = UserDefaults.standard.bool(forKey: "simulateFree") {
        didSet { UserDefaults.standard.set(simulateFree, forKey: "simulateFree"); publish() }
    }
    #endif

    /// 订阅了（或开发版没开「模拟免费版」）
    var isPro: Bool {
        #if KITELINE_MAC
        return true   // Mac 端不做任何限制
        #else
        // 演示模式：所有功能都能试（不连 Mac，不涉及真的操作）
        if Demo.active { return true }
        #if SNAPSHOT
        return ProcessInfo.processInfo.environment["TARS_DEMO_FREE"] == nil
        #elseif DEBUG || KL_DEVBUILD
        return !simulateFree || entitled
        #else
        return entitled
        #endif
        #endif
    }

    @Tracked private var updates: Task<Void, Never>?
    private var expiryCheck: Task<Void, Never>?
    private var refreshID = 0

    func start() {
        publish()
        guard updates == nil else { return }
        updates = Task.detached { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let transaction) = result { await transaction.finish() }
                await self?.refresh()
            }
        }
        Task {
            await refresh()
            await loadProducts()
        }
    }

    func loadProducts() async {
        guard !loadingProducts else { return }
        loadingProducts = true
        defer { loadingProducts = false }
        do {
            products = try await Product.products(for: Self.productIds).sorted { $0.price < $1.price }
            // 之前加载失败留下的提示：这次读到了就清掉（不然付费页一直显示「订阅信息加载失败」）
            if !products.isEmpty, message?.hasPrefix(L("订阅信息加载失败：%@", "").replacingOccurrences(of: "%@", with: "")) == true { message = nil }
            if let first = products.first { trialEligible = await first.subscription?.isEligibleForIntroOffer ?? false }
        } catch {
            message = L("订阅信息加载失败：%@", "\(error.localizedDescription)")
        }
    }

    /// 重新看一遍现在有没有有效订阅（启动、买完、恢复购买、续费 / 退款通知来了）
    func refresh() async {
        refreshID &+= 1
        let current = refreshID
        var active = false
        var plan: String?
        var receipt: String?
        var nextExpiry: Date?
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result, Self.productIds.contains(transaction.productID), transaction.revocationDate == nil {
                active = true
                if let date = transaction.expirationDate {
                    nextExpiry = min(nextExpiry ?? date, date)
                }
                // 同时有两个（升级过渡）时按年付算
                if plan != "year" {
                    plan = transaction.productID.contains("year") ? "year" : "month"
                    receipt = result.jwsRepresentation
                }
            }
        }
        guard current == refreshID else { return }
        scheduleExpiryCheck(nextExpiry)
        entitled = active
        self.plan = plan
        self.receipt = receipt
        publish()
        ProGate.markChecked()
        if isPro { paywall = nil }
    }

    /// 关闭续订后自然到期不一定有新交易。到点重新查询权益，续订和宽限期仍以 StoreKit 为准。
    private func scheduleExpiryCheck(_ date: Date?) {
        expiryCheck?.cancel()
        expiryCheck = nil
        guard let date else { return }
        let remaining = date.timeIntervalSinceNow
        // StoreKit 暂时还保留过期交易（例如账单宽限期）时，避免立即反复查询。
        let delay = remaining > 0 ? remaining + 0.5 : 60
        expiryCheck = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            catch { return }
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    func buy(_ product: Product) async {
        purchasing = product.id
        message = nil
        defer { purchasing = nil }
        do {
            switch try await product.purchase() {
            case .success(let verification):
                guard case .verified(let transaction) = verification else {
                    message = L("此次购买未通过 App Store 验证，请稍后轻点「恢复购买」")
                    return
                }
                await transaction.finish()
                await refresh()
            case .pending:
                message = L("等待批准后生效（例如家人共享中需家长同意）")
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            message = L("购买失败：%@", "\(error.localizedDescription)")
        }
    }

    func restore() async {
        message = nil
        do {
            try await AppStore.sync()
            await refresh()
            if !entitled { message = L("此 Apple 账户暂无有效的 Kiteline Pro 订阅") }
        } catch {
            message = L("恢复购买失败：%@", "\(error.localizedDescription)")
        }
    }

    private var published: Bool?

    /// 进出演示模式：订阅状态跟着变（演示里全部放开）
    func demoChanged() { publish() }

    /// 告诉网络层现在有没有订阅（网络层不在主线程，读不了这里）；变了就通知（开 / 关远程访问）
    private func publish() {
        let now = isPro
        ProGate.set(now)
        // 报给电脑的方案：买了的写 year / month；没买却放开了（开发版、演示）写 unlocked，后台不算付费
        ProGate.setPlan(entitled ? plan : now ? "unlocked" : nil)
        if let published, published != now { NotificationCenter.default.post(name: .tarsProChanged, object: nil) }
        published = now
    }
}

#if !KITELINE_MAC
/// 替连着的电脑开通 Kiteline Pro（多 agent 协作第三期：电脑之间连不上时经 Kiteline 中继，要 Pro）。
/// 电脑端不卖：这台 iPhone / iPad 订阅了，每次连上电脑时问它 GET /api/pro 拿设备码，没开通（或一天没对过）就把订阅凭证交给
/// Kiteline 服务器 POST /mp/pay/apple（服务器向苹果的证书链核验，见 relay/push/proapple.go），再叫电脑 POST /api/pro/refresh 马上取通行证。
/// 一个订阅最多给 5 台电脑开通（服务器管）。老版本电脑没有 /api/pro，取不到就不做。
enum ComputerPro {
    static var gateway: String {
        #if DEBUG || KL_DEVBUILD || SNAPSHOT
        if let value = ProcessInfo.processInfo.environment["TARS_PRO_GATEWAY"], !value.isEmpty { return value }
        #endif
        return "https://tars.betac.cn"
    }

    /// 订阅凭证。调试版可用 TARS_TEST_APPLE_JWS 换成测试证书签的（模拟器里没有真的订阅；服务器也要配测试根证书才认）
    @MainActor private static var receipt: String? {
        #if DEBUG || KL_DEVBUILD || SNAPSHOT
        if let value = ProcessInfo.processInfo.environment["TARS_TEST_APPLE_JWS"], !value.isEmpty { return value }
        #endif
        return Store.shared.entitled ? Store.shared.receipt : nil
    }

    private static let recheck: TimeInterval = 24 * 3600
    private static let doneKey = "computerProBound"   // 设备码 → 上次替它开通成功的时间

    @MainActor static func sync(_ api: MacAPI) async {
        guard let jws = receipt else { return }
        guard let status = try? await api.get("/api/pro"), let device = status["device"] as? String, device.count == 20 else { return }
        var done = UserDefaults.standard.dictionary(forKey: doneKey) as? [String: Double] ?? [:]
        let now = Date().timeIntervalSince1970
        if status["pro"] as? Bool == true, now - (done[device] ?? 0) < recheck { return }
        guard let url = URL(string: gateway + "/mp/pay/apple") else { return }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["device": device, "jws": jws, "platform": "computer"])
        guard let (data, response) = try? await URLSession.shared.data(for: request) else {
            NetLog.note("computer_pro", ["result": "unreachable"]); return
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard code == 200, reply["pro"] as? Bool == true else {
            // 402 = 订阅过期 / 退款，403 = 凭证无效，409 = 这个订阅开通的电脑已满
            NetLog.note("computer_pro", ["result": "\(code)", "error": reply["error"] as? String ?? ""]); return
        }
        done[device] = now
        UserDefaults.standard.set(done, forKey: doneKey)
        _ = try? await api.post("/api/pro/refresh")
        NetLog.note("computer_pro", ["result": "ok", "was": status["pro"] as? Bool == true ? "pro" : "free"])
    }
}
#endif

/// 网络层用的远程访问开关（网络层不在主线程，读不了 Store）：没订阅时只走局域网，不走点对点、中继和 Tailscale
enum ProGate {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var unlocked = true
    nonisolated(unsafe) private static var checked = false

    static var isUnlocked: Bool { lock.withLock { unlocked } }
    static func set(_ value: Bool) { lock.withLock { unlocked = value } }
    /// 订阅状态（报给电脑的使用统计）：启动后第一次查完订阅之前是 nil，免得报错
    static var reported: Bool? { lock.withLock { checked ? unlocked : nil } }
    static func markChecked() { lock.withLock { checked = true } }
    nonisolated(unsafe) private static var plan: String?
    static func setPlan(_ value: String?) { lock.withLock { plan = value } }
    /// 订阅方案（X-Kiteline-Plan）：year / month / unlocked；查完订阅之前、没订阅时是 nil
    static var reportedPlan: String? { lock.withLock { checked ? plan : nil } }
}

extension AppModel {
    /// 远程访问是订阅功能：没订阅就弹付费页，返回 false
    func requirePro(_ reason: Store.Reason = .remote) -> Bool {
        if Store.shared.isPro { return true }
        Haptics.tap()
        Store.shared.paywall = reason
        return false
    }
}

extension Notification.Name {
    /// 订阅状态变了（买了、过期了、开发版切了「模拟免费版」）
    static let tarsProChanged = Notification.Name("tarsProChanged")
}
