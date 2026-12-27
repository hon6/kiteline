import Foundation
import KitelineKit

/// 额度用完后的接续（电脑端同名 desktop/kiteline/limit_resume.py）：
/// 会话因为订阅额度用完停下（watcher 认出的 error.kind = limit，带恢复时间 resetAt），
///  · 默认到恢复时间过一分钟自动发「继续」（设置里能关；每个会话能单独取消、改成现在就继续）；
///  · 或者交给另一家 agent 接力（见 Relay）：在同一台电脑、同一个项目里后台开它，对话接在原会话里往下走。
/// 不碰任何 agent 的凭证和登录：只是到点往会话里发一句话、或者开一个新会话。
final class LimitResume {
    static let shared = LimitResume()

    struct Item: Codable {
        var resetAt: Double
        var at: Double
        /// waiting 到点自动继续 / off 不自动继续 / sent 已发「继续」/ handoff 已移交给 to
        var state: String
        var to: String?
    }

    private struct Store: Codable {
        var on: Bool
        var items: [String: Item]
    }

    static let afterReset: Double = 60 * 1000   // 恢复时间过一分钟再发：服务端的额度窗口不一定准点放开
    static let stale: Double = 30 * 60 * 1000    // 第一次看到时已经过了恢复时间半小时以上的，不自动继续
    static let continueText = "继续"

    private(set) var on = true
    private var items: [String: Item] = [:]
    private var timer: Timer?
    private var url: URL { AppConfig.directoryURL.appendingPathComponent("limit-resume.json") }

    private init() {
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode(Store.self, from: data) {
            on = saved.on
            items = saved.items
        }
    }

    /// 主线程调用：每 15 秒看一遍
    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.scan() }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(Store(on: on, items: items)) else { return }
        try? FileManager.default.createDirectory(at: AppConfig.directoryURL, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// 会话停在额度用完上：返回恢复时间（毫秒），否则 nil
    private static func limit(_ record: SessionRecord) -> Double? {
        guard record.snapshot.act == .idle, let error = record.snapshot.error, error.kind == "limit", let reset = error.resetAt, reset > 0 else { return nil }
        return reset
    }

    /// 看一遍：新停在额度上的排上（开着自动继续时），到点的发「继续」，已经不停在额度上的（你说过话了、会话关了）撤掉
    func scan() {
        let now = Date().timeIntervalSince1970 * 1000
        Relay.shared.scan()   // 接力时没回会话编号的：认领新出现的会话
        let records = Dictionary(AppState.shared.store.records.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        var changed = false
        var due: [SessionRecord] = []
        for (key, item) in items {
            let record = records[key]
            let reset = record.flatMap(Self.limit)
            // 不停在这次额度上了（你说过话了、又跑起来了、会话关了），或者已经交给别家 agent 接力了
            if reset == nil || reset != item.resetAt || Relay.shared.superseded(key) {
                items[key] = nil
                changed = true
            }
        }
        for (key, record) in records {
            // 已经交给别家 agent 接力了的：恢复后不再叫它起来，免得两个 agent 同时改
            guard let reset = Self.limit(record), items[key] == nil, !Relay.shared.superseded(key) else { continue }
            // 第一次看到时恢复时间早就过了（电脑刚开机、Kiteline 刚启动看到的旧错误）：不自动发，免得一开机把一堆旧会话都叫起来
            let fresh = now < reset + Self.stale
            items[key] = Item(resetAt: reset, at: reset + Self.afterReset, state: on && fresh ? "waiting" : "off")
            changed = true
        }
        for (key, item) in items where item.state == "waiting" && now >= item.at {
            items[key]?.state = "sent"
            if let record = records[key] { due.append(record) }
            changed = true
        }
        guard changed else { return }
        save()
        due.forEach(send)
        AppState.shared.mobile.publishState()   // 会话列表里的「到点自动继续」跟着变
    }

    private func send(_ record: SessionRecord) {
        Log.write("额度接续：「\(record.snapshot.name)」额度已恢复，自动发「继续」")
        Delivery.send(text: Self.continueText, attachments: [], to: record, source: AppState.shared.source(withId: record.sourceId), submit: true) { outcome in
            if !outcome.ok { Log.write("额度接续：「\(record.snapshot.name)」发「继续」失败：\(outcome.message)") }
        }
    }

    /// 会话列表里的一项带上：{at, state, to?}
    func payload(_ key: String) -> [String: Any]? {
        guard let item = items[key] else { return nil }
        var out: [String: Any] = ["at": item.at, "state": item.state]
        if let to = item.to { out["to"] = to }
        return out
    }

    // MARK: - 接口 /api/limit-resume（会话用 ?key= 指定）

    func handle(_ request: HTTPRequest, respond: @escaping (HTTPResponse) -> Void) {
        DispatchQueue.main.async { self.route(request, respond: respond) }
    }

    private func route(_ request: HTTPRequest, respond: @escaping (HTTPResponse) -> Void) {
        scan()
        if request.method == "GET" {
            respond(.json(["ok": true, "on": on, "items": items.map { key, item in (payload(key) ?? [:]).merging(["key": key, "resetAt": item.resetAt]) { a, _ in a } }]))
            return
        }
        let body = request.jsonBody ?? [:]
        if let value = body["on"] as? Bool {
            on = value
            for (key, item) in items where item.state == "waiting" || item.state == "off" { items[key]?.state = value ? "waiting" : "off" }
            save()
            AppState.shared.mobile.publishState()
            respond(.json(["ok": true, "on": on])); return
        }
        let key = request.query["key"] ?? ""
        guard let record = AppState.shared.store.record(withKey: key), items[key] != nil else {
            respond(.error("这个会话没有停在额度上", status: 400)); return
        }
        let reply = { (item: Item?) in
            self.save()
            AppState.shared.mobile.publishState()
            respond(.json(["ok": true, "item": self.payload(key).map { $0.merging(["key": key]) { a, _ in a } } ?? [:]]))
        }
        switch body["action"] as? String {
        case "cancel", "schedule":
            items[key]?.state = body["action"] as? String == "cancel" ? "off" : "waiting"
            reply(items[key])
        case "now":
            items[key]?.state = "sent"
            send(record)
            reply(items[key])
        case "handoff":
            // 交给别家 agent：走接力（Relay），对话接在原会话里往下走
            let agent = body["agent"] as? String ?? ""
            Relay.shared.start(key: key, agent: agent, testKey: Delivery.dryRun ? body["testKey"] as? String : nil,
                               consent: body["projectConsent"] as? [String: String]) { status, result in
                DispatchQueue.main.async {
                    guard status == 200 else { respond(.error(result["error"] as? String ?? "接力失败", status: status)); return }
                    if result["projectRequired"] != nil { respond(.json(result)); return }
                    self.items[key]?.state = "handoff"
                    self.items[key]?.to = agent
                    reply(self.items[key])
                }
            }
        default:
            respond(.error("不认识的操作", status: 400))
        }
    }
}
