import Foundation

/// 这台电脑的 Kiteline Pro（多 agent 协作第三期，同 desktop/kiteline/pro.py）。
///
/// 电脑自己不卖：在小程序或 iPhone 上买过就算。电脑有一个设备码（20 位小写字母数字，第一次用到时随机生成，存配置目录），
/// 已订阅的 iPhone / 小程序连着这台电脑时，凭 GET /api/pro 拿到设备码，替它在 Kiteline 服务器上绑定（relay/push/proapple.go、mpdevice.go）；
/// 电脑再凭设备码 GET <服务器>/mp/pay/device?d= 取通行证，出示给中继的小程序通道（/mp/c/，中继验 Pro，见 PeerRelay.swift）。
///
/// 用途：电脑之间连不上（不在同一网络、对方没有公网地址）时经 Kiteline 中继连接；局域网 / 公网 IP / 自己的组网照旧免费。
/// 通行证 30 天有效，开通了每 6 小时刷新一次；没开通时每天看一次（手机替它开通后会马上叫它刷新）。
final class ProPass {
    static let shared = ProPass()

    static var gateway: String {
        let env = ProcessInfo.processInfo.environment
        if let value = env["KITELINE_PRO_GATEWAY"], !value.isEmpty { return value.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
        if let pair = env["CCPULSE_PAIR_GATEWAY"], pair.hasSuffix("/pair") { return String(pair.dropLast("/pair".count)) }
        return "https://tars.betac.cn"
    }

    private static let refreshEvery: TimeInterval = 6 * 3600
    private static let checkEvery: TimeInterval = 24 * 3600
    private static let minGap: TimeInterval = 60

    private struct State: Codable {
        var pass: String?
        var until: Double = 0
        var bound = false
        var checked: Double = 0
        var error: String?
    }

    private let lock = NSLock()
    private var state: State
    private var lastTry: Date = .distantPast
    private var timer: Timer?
    /// 状态变了（设置页、来源页刷新；主线程）
    var onChange: (() -> Void)?

    private var fileURL: URL { AppConfig.directoryURL.appendingPathComponent("kiteline-pro.json") }
    private var deviceURL: URL { AppConfig.directoryURL.appendingPathComponent("kiteline-pro-device") }

    private init() {
        let url = AppConfig.directoryURL.appendingPathComponent("kiteline-pro.json")
        state = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
    }

    private static func writePrivate(_ url: URL, _ data: Data) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// 设备码：已订阅的手机凭它替这台电脑开通（只给本机和配对过的手机看）
    var device: String {
        lock.lock(); defer { lock.unlock() }
        if let text = try? String(contentsOf: deviceURL, encoding: .utf8) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.count == 20, value.allSatisfy({ ($0 >= "a" && $0 <= "z") || ($0 >= "0" && $0 <= "9") }) { return value }
        }
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        var value = ""
        for _ in 0..<20 { value.append(alphabet[Int.random(in: 0..<alphabet.count)]) }   // SystemRandomNumberGenerator：系统安全随机数
        Self.writePrivate(deviceURL, Data(value.utf8))
        return value
    }

    var isPro: Bool {
        lock.lock(); defer { lock.unlock() }
        return state.pass != nil && state.until > Date().timeIntervalSince1970
    }

    var until: Date? {
        lock.lock(); defer { lock.unlock() }
        return state.until > 0 ? Date(timeIntervalSince1970: state.until) : nil
    }

    var lastError: String? {
        lock.lock(); defer { lock.unlock() }
        return state.error
    }

    /// 给手机 / 本机界面：{device, pro, until, bound, checked, error, gateway}
    func status() -> [String: Any] {
        let device = self.device
        lock.lock()
        let s = state
        lock.unlock()
        return ["device": device, "pro": s.pass != nil && s.until > Date().timeIntervalSince1970, "until": s.until, "bound": s.bound,
                "checked": s.checked, "error": s.error ?? "", "gateway": Self.gateway]
    }

    /// 给微信扫的小程序码（进订阅页并绑定这台电脑）
    var bindCodeURL: URL? { URL(string: "\(Self.gateway)/mp/pay/bindcode?d=\(device)&k=computer") }

    /// 现在能出示给中继的通行证；没有 / 过期了返回 nil（顺手在后台查一次）
    func pass() -> String? {
        lock.lock()
        let token = state.pass, until = state.until
        lock.unlock()
        if let token, until > Date().timeIntervalSince1970 { return token }
        refresh(force: false, completion: nil)
        return nil
    }

    /// 向 Kiteline 服务器查这台电脑的订阅、取通行证。force = false 时一分钟内只查一次
    func refresh(force: Bool, completion: (([String: Any]) -> Void)?) {
        lock.lock()
        if !force, Date().timeIntervalSince(lastTry) < Self.minGap {
            lock.unlock()
            if let completion { DispatchQueue.main.async { completion(self.status()) } }
            return
        }
        lastTry = Date()
        lock.unlock()
        guard var components = URLComponents(string: Self.gateway + "/mp/pay/device") else { return }
        components.queryItems = [URLQueryItem(name: "d", value: device)]
        guard let url = components.url else { return }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Kiteline (mac)", forHTTPHeaderField: "User-Agent")
        let before = (isPro, until)
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            self.lock.lock()
            if status == 200, let json {
                let pro = json["pro"] as? Bool == true
                self.state = State(pass: pro ? json["pass"] as? String : nil, until: (json["until"] as? NSNumber)?.doubleValue ?? 0,
                                   bound: json["bound"] as? Bool == true, checked: Date().timeIntervalSince1970, error: nil)
            } else {
                // 查不到：保留上次的通行证（服务器临时连不上不影响已开通的）
                self.state.error = error.map { "连不上 Kiteline 服务器（\($0.localizedDescription)）" } ?? "Kiteline 服务器返回 \(status)"
                self.state.checked = Date().timeIntervalSince1970
            }
            let saved = try? JSONEncoder().encode(self.state)
            self.lock.unlock()
            if let saved { Self.writePrivate(self.fileURL, saved) }
            let after = (self.isPro, self.until)
            if before.0 != after.0 || before.1 != after.1 {
                let day = after.1.map { DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .none) } ?? ""
                Log.write("Kiteline Pro（电脑之间经中继）：\(after.0 ? "已开通，到 \(day)" : "未开通")")
            }
            DispatchQueue.main.async {
                if before.0 != after.0 || before.1 != after.1 {
                    self.onChange?()
                    if after.0 { PeerComputers.shared.refreshAll() }   // 刚开通：连不上的电脑马上试中继
                }
                completion?(self.status())
            }
        }.resume()
    }

    func start() {
        guard timer == nil else { return }
        let tick = { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let s = self.state
            self.lock.unlock()
            let age = Date().timeIntervalSince1970 - s.checked
            if age >= (s.pass != nil || s.bound ? Self.refreshEvery : Self.checkEvery) { self.refresh(force: true, completion: nil) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: tick)
        let timer = Timer(timeInterval: 600, repeats: true) { _ in tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
