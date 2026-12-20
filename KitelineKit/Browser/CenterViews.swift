import SwiftUI
#if os(macOS)
import AppKit
#endif

/// 调度中心（12-11 用户要的）：agent 打开的浏览器、模拟器都列在一个独立窗口里——占多少内存和 CPU、开了多久、谁在用、
/// 多久后回收，旁边是调度日志；每一项是一张实时预览的小屏，点了弹出正常大小的窗口，可以看、可以接管。
/// 数据：GET /api/center（电脑端逐台问 watcher 的 center_status 合起来）；画面、接管走 BrowserStore（编号以 center| 开头的
/// 条目它改走 /api/center，按「哪台电脑上的哪一个」找，不经会话——一个会话的浏览器和模拟器可以同时看，没有会话持有的模拟器也在）。
struct CenterItem: Identifiable, Hashable {
    let id: String
    /// nil = 浏览器；ios / android = 模拟器
    var device: String?
    var title: String
    var url: String
    var computer: String
    var sessionKey: String?
    var sessionTitle: String?
    var sessionId: String
    /// 毫秒
    var started: Double
    var used: Double
    var memMB: Int?
    var cpu: Double?
    /// ready / booting（只有模拟器）
    var state: String
    /// 模拟器是不是 Kiteline 开的（借用已经开着的那种用完不关）
    var ours: Bool
    /// 开着、但不是经 Kiteline 调度开的模拟器（Agent 直接启动的，或者别人开的）
    var external = false
    var ask: String?
    var controlBy: String?
    /// 再没人用，多少秒后回收
    var closeIn: Int?
    var last: String
    var actions: Int
    var tabs: Int
    var errors: Int
    /// 浏览器的画面事件是按会话 key 来的
    var frameKey: String?
    var computerId: String
    /// 占多少硬盘（浏览器：登录状态、缓存、录像；iOS 模拟器：它的数据目录），还没量好是 nil
    var diskMB: Int?
    /// 能不能在我们自己的画面上点按（iOS 模拟器要电脑上装了 AXe；本机的 iOS 模拟器点开是 Xcode 的 Device Hub，不靠它）
    var touch: Bool
    /// 模拟器的设备号（iOS 是 UDID，安卓是 emulator-5554 这种）
    var deviceID: String?

    var info: BrowserInfo {
        BrowserInfo(url: url, title: title, last: last, actions: actions, ask: ask, since: started, errors: errors, device: device)
    }

    /// 第二行：哪个会话在用（没有会话的写清是哪种）
    var owner: String {
        if let sessionTitle, !sessionTitle.isEmpty { return sessionTitle }
        if external { return L("不是经 Kiteline 调度打开的") }
        if device != nil, sessionId.isEmpty { return L("没有会话在用") }
        if sessionId == "shared" { return L("未归属会话") }
        return sessionId.isEmpty ? "" : L("会话 %@", String(sessionId.prefix(8)))
    }
}

struct CenterLogRow: Identifiable, Hashable {
    let id: String
    var time: Double
    var kind: String
    var event: String
    var subject: String
    var computer: String
    var computerId: String = ""
    var why: String
    var number: Int?
    var by: String
    var text: String
    var secs: Int?
    var waited: Int?
    var mb: Int?

    /// 这一条说的是什么（按界面语言拼）
    var message: String {
        let device = kind == "device"
        var out: String
        switch event {
        case "open": out = waited.map { L("打开浏览器（排队 %@）", CenterFormat.span(Double($0))) } ?? L("打开浏览器")
        case "queue": out = device ? L("模拟器已开满或内存不足，排队等待") : L("浏览器已开满，排队等待")
        case "close": out = device ? L("关机") : L("关闭浏览器")
        case "ask": out = L("Agent 请你接管")
        case "takeover": out = by.isEmpty ? L("开始接管") : L("%@ 开始接管", by)
        case "handback": out = L("交还给 Agent")
        case "boot": out = L("开机")
        case "ready": out = secs.map { L("开机完成（%@）", CenterFormat.span(Double($0))) } ?? L("开机完成")
        case "boot_failed": out = L("开机失败")
        case "reuse": out = L("交给新的会话接着用（不用重新开机）")
        case "borrow": out = L("借用已经开着的（用完不关）")
        case "release": out = L("从会话收回")
        case "adopt": out = L("Agent 自己开的，已纳入调度")
        case "kill": out = L("结束遗留的浏览器进程")
        case "clean": out = L("删除了 %lld 个会话的浏览器数据，释放 %@", number ?? 0, CenterFormat.memory(mb ?? 0))
        case "clean_recs": out = L("删除了 %lld 段回放，释放 %@", number ?? 0, CenterFormat.memory(mb ?? 0))
        default: out = event
        }
        let reason: String
        switch why {
        case "evict": reason = L("为其他会话腾出位置")
        case "agent": reason = L("Agent 用完了")
        case "session_ended": reason = L("会话已结束")
        case "idle": reason = number.map { L("空闲 %lld 分钟", $0) } ?? L("空闲")
        case "low_mem": reason = L("可用内存不足")
        case "user": reason = L("手动关闭")
        case "exited": reason = L("进程已退出")
        case "unused": reason = L("收回后没有会话接手")
        case "blank": reason = L("没打开网页，空着没用")
        case "external": reason = L("被其他程序关闭")
        default: reason = ""
        }
        if !reason.isEmpty { out += " · " + reason }
        if !text.isEmpty { out += " · " + text }
        if event == "close", let secs, secs > 0 { out += " · " + L("共运行 %@", CenterFormat.span(Double(secs))) }
        return out
    }
}

/// 遗留的浏览器进程：用着 Kiteline 的浏览器数据目录、却不在调度器手里（没被回收）
struct CenterOrphan: Identifiable, Hashable {
    let id: String
    var pid: Int
    var title: String
    var computer: String
    var computerId: String
    var memMB: Int?
    var cpu: Double?
    /// 不是遗留的，而是不经 Kiteline 调度、自己带调试端口跑着的浏览器（agent 或脚本直接连它）
    var external = false
    var port = 0
    /// 开着几个标签页（问不到是 nil）、最前面那个的标题
    var tabs: Int?
    var tabTitle = ""
    /// 数据目录的名字
    var dir = ""
    var secs: Int?
    /// 谁开的（往上找到的第一个说得出名字的进程 + 它的目录，如「uvicorn · mpwechat/backend」），找不到是空
    var owner = ""
}

/// 一个会话的浏览器数据（登录状态、缓存、操作录像）：浏览器关了也留在硬盘上
struct CenterStorageRow: Identifiable, Hashable {
    let id: String
    var name: String
    var title: String
    var computer: String
    var computerId: String
    /// 还没量好是 nil
    var bytes: Double?
    var lastUsed: Double
    var open: Bool
    /// 浏览器操作录像（回放），一次打开浏览器是一段
    var recs: [CenterRec]

    var recBytes: Double { recs.reduce(0) { $0 + $1.bytes } }
}

struct CenterRec: Identifiable, Hashable {
    /// 开始录的时刻（毫秒）
    let id: String
    var bytes: Double
    /// 正在录（删不了）
    var live: Bool
}

struct CenterComputer: Identifiable, Hashable {
    let id: String
    var name: String
    var totalMB: Int?
    var freeMB: Int?
    /// 用户数据所在那块硬盘：总共、还能用（MB）
    var diskTotalMB: Int?
    var diskFreeMB: Int?
    var browserLimit: Int
    var browserQueued: Int
    var deviceLimit: Int
    var deviceQueued: Int
    /// 这台能开模拟器（装了 Xcode 或安卓 SDK）
    var hasDevices: Bool
    /// 就是正在用的这台电脑
    var local: Bool
    /// 这台的 ssh 地址（远端来源才有）
    var host = ""
    /// 这台装着的浏览器（名字 + 版本）
    var browser = ""
    /// 这台上的模拟器（开着的、用过的在前）
    var sims: [CenterSim] = []
    /// 剩余性能（可用内存 GB × CPU 空闲比例），Agent 优先去大的那台
    var spare = 0.0
    var canOpenIOS = false
    var canOpenAndroid = false
    var hasIOS = false
    var hasAndroid = false
    var deviceRunning = 0
}

/// 清单里的一台模拟器
struct CenterSim: Identifiable, Hashable {
    let id: String
    /// ios / android
    var kind: String
    var name: String
    /// iOS 27.0 / API 34
    var version: String
    /// Booted / Shutdown / Removed（用过、现在已经删了）
    var state: String
    /// 有会话在用（nil = 没开或不在调度里；空 = 开着、已收回）
    var holder: String?
    var times: Int
    var lastUsed: Double?
    /// 机型（iPhone 17 Pro），安卓没有
    var model = ""
    /// 这台电脑上同机型、同系统的一共几台（含自己）；多于 1 就是重复的，Agent 按机型申请时只会用其中用得最多的那台
    var twins = 1
}

enum CenterFormat {
    /// 毫秒时刻 → 月日 时分
    static func day(_ ms: Double) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "M-d HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: ms / 1000))
    }

    /// 一段时间：45 秒 / 12 分钟 / 2 小时 5 分
    static func span(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        if s < 60 { return L("%lld 秒", s) }
        if s < 3600 { return L("%lld 分钟", s / 60) }
        let hours = s / 3600, minutes = (s % 3600) / 60
        return minutes == 0 ? L("%lld 小时", hours) : L("%lld 小时 %lld 分", hours, minutes)
    }

    static func memory(_ mb: Int?) -> String {
        guard let mb, mb > 0 else { return "—" }
        return mb >= 1024 ? String(format: "%.1f GB", Double(mb) / 1024) : "\(mb) MB"
    }

    static func bytes(_ value: Double) -> String { value <= 0 ? "0 MB" : memory(max(1, Int(value / 1_048_576))) }

    static func cpu(_ value: Double?) -> String {
        guard let value else { return "—" }
        return value >= 10 ? "\(Int(value.rounded()))%" : String(format: "%.1f%%", value)
    }

    static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()

    static func time(_ ms: Double) -> String {
        let date = Date(timeIntervalSince1970: ms / 1000)
        return Calendar.current.isDateInToday(date) ? clock.string(from: date) : day.string(from: date)
    }
}

@MainActor
final class CenterStore: KLObservable {
    let _klRegistrar = KLRegistrar.make()
    static let shared = CenterStore()

    @Tracked private(set) var browsers: [CenterItem] = []
    @Tracked private(set) var devices: [CenterItem] = []
    @Tracked private(set) var log: [CenterLogRow] = []
    @Tracked private(set) var computers: [CenterComputer] = []
    @Tracked private(set) var orphans: [CenterOrphan] = []
    @Tracked private(set) var storage: [CenterStorageRow] = []
    /// 浏览器数据多少天没用自动清（0 = 没开自动清）
    @Tracked private(set) var storageDays = 0
    /// 正在一键关闭 / 清理
    @Tracked private(set) var working = false
    /// 还没拿到第一份
    @Tracked private(set) var loaded = false
    @Tracked private(set) var failure: String?
    /// 0 = 浏览器，1 = 模拟器，2 = 占用空间
    /// 0 浏览器 1 模拟器 2 占用空间 3 清单 4 全部（默认：浏览器和模拟器一起列）
    @Tracked var tab = 4
    /// 只看哪台电脑（顶栏点选；nil = 全部电脑）
    @Tracked var only: String?
    /// 底部的调度日志展开着没有（默认收起）
    @Tracked var showLog = false

    private var polling: Task<Void, Never>?
    private var watchers = 0

    func item(_ id: String) -> CenterItem? { browsers.first { $0.id == id } ?? devices.first { $0.id == id } }

    /// 窗口开着才轮询（调度中心窗口、放大的那个窗口各算一个）
    func start(_ model: AppModel) {
        watchers += 1
        guard polling == nil else { return }
        polling = Task { [weak self, weak model] in
            while !Task.isCancelled {
                guard let self, let model else { return }
                await self.refresh(model)
                try? await Task.sleep(seconds: 2)
            }
        }
    }

    func stop() {
        watchers = max(0, watchers - 1)
        guard watchers == 0 else { return }
        polling?.cancel()
        polling = nil
    }

    func refresh(_ model: AppModel) async {
        do {
            let reply = try await model.api.get("/api/center")
            apply(reply, model)
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
        loaded = true
    }

    private static func number(_ value: Any?) -> Double? { (value as? Double) ?? (value as? Int).map(Double.init) }
    private static func int(_ value: Any?) -> Int? { (value as? Int) ?? (value as? Double).map { Int($0) } }

    private func apply(_ reply: [String: Any], _ model: AppModel) {
        func parse(_ row: [String: Any], device: Bool) -> CenterItem? {
            guard let id = row["id"] as? String else { return nil }
            let session = row["session"] as? [String: Any]
            let kind = device ? (row["kind"] as? String ?? "ios") : nil
            var title = row["title"] as? String ?? ""
            if let kind { title = (kind == "ios" ? L("iOS 模拟器") : L("安卓模拟器")) + " · " + (row["name"] as? String ?? "") }
            return CenterItem(id: id, device: kind, title: title, url: device ? "" : (row["url"] as? String ?? ""),
                              computer: row["computer"] as? String ?? "", sessionKey: session?["key"] as? String,
                              sessionTitle: session?["title"] as? String,
                              sessionId: (device ? row["holder"] : row["sessionId"]) as? String ?? "",
                              started: Self.number(row["started"]) ?? 0, used: Self.number(row["used"]) ?? 0,
                              memMB: Self.int(row["memMB"]), cpu: Self.number(row["cpu"]),
                              state: row["state"] as? String ?? "ready", ours: row["ours"] as? Bool ?? true,
                              external: row["external"] as? Bool ?? false,
                              ask: (row["ask"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                              controlBy: (row["control"] as? [String: Any]).map { $0["by"] as? String ?? "" },
                              closeIn: Self.int(row["closeIn"]), last: row["last"] as? String ?? "",
                              actions: Self.int(row["actions"]) ?? 0, tabs: Self.int(row["tabs"]) ?? 0,
                              errors: Self.int(row["errors"]) ?? 0, frameKey: row["frameKey"] as? String,
                              computerId: row["computerId"] as? String ?? "", diskMB: Self.int(row["diskMB"]),
                              touch: device ? (row["touch"] as? Bool ?? false) : true,
                              deviceID: device ? Self.deviceID(id) : nil)
        }
        let newBrowsers = (reply["browsers"] as? [[String: Any]] ?? []).compactMap { parse($0, device: false) }
        let newDevices = (reply["devices"] as? [[String: Any]] ?? []).compactMap { parse($0, device: true) }
        if newBrowsers != browsers { browsers = newBrowsers }
        if newDevices != devices { devices = newDevices }
        var alias: [String: String] = [:]
        for item in newBrowsers { if let key = item.frameKey { alias[key] = item.id } }
        model.browsers.centerAlias = alias
        let many = (reply["computers"] as? [[String: Any]] ?? []).count > 1
        let rows = (reply["log"] as? [[String: Any]] ?? []).map { row -> CenterLogRow in
            let time = Self.number(row["t"]) ?? 0
            let computer = row["computer"] as? String ?? ""
            let sessionId = row["sessionId"] as? String ?? ""
            let title = row["title"] as? String ?? ""
            var subject = row["name"] as? String ?? ""
            let who = !title.isEmpty ? title : (sessionId.isEmpty || sessionId == "shared" ? "" : String(sessionId.prefix(8)))
            if subject.isEmpty { subject = who } else if !who.isEmpty { subject += " · " + who }
            return CenterLogRow(id: "\(row["computerId"] as? String ?? "")|\(Int(time))", time: time,
                                kind: row["kind"] as? String ?? "browser", event: row["ev"] as? String ?? "", subject: subject,
                                computer: many ? computer : "", computerId: row["computerId"] as? String ?? "", why: row["why"] as? String ?? "", number: Self.int(row["n"]),
                                by: row["by"] as? String ?? "", text: row["text"] as? String ?? "",
                                secs: Self.int(row["secs"]), waited: Self.int(row["waited"]), mb: Self.int(row["mb"]))
        }
        if rows != log { log = rows }
        let newComputers = (reply["computers"] as? [[String: Any]] ?? []).compactMap { row -> CenterComputer? in
            guard let id = row["id"] as? String else { return nil }
            let browser = row["browser"] as? [String: Any] ?? [:], device = row["device"] as? [String: Any] ?? [:]
            let tools = device["tools"] as? [String] ?? []
            var computer = CenterComputer(id: id, name: row["name"] as? String ?? "", totalMB: Self.int(row["totalMB"]),
                                  freeMB: Self.int(row["freeMB"]), browserLimit: Self.int(browser["limit"]) ?? 0,
                                  browserQueued: Self.int(browser["queued"]) ?? 0, deviceLimit: Self.int(device["limit"]) ?? 0,
                                  deviceQueued: Self.int(device["queued"]) ?? 0,
                                  hasDevices: tools.contains("xcrun") || tools.contains("emulator"),
                                  local: row["local"] as? Bool ?? false)
            computer.host = row["host"] as? String ?? ""
            computer.diskTotalMB = Self.int(row["diskTotalMB"])
            computer.diskFreeMB = Self.int(row["diskFreeMB"])
            if let inventory = row["inventory"] as? [String: Any] {
                let found = inventory["browser"] as? [String: Any] ?? [:]
                computer.browser = [found["name"] as? String ?? "", found["version"] as? String ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
                let pool = inventory["device"] as? [String: Any] ?? [:]
                let can = pool["canOpen"] as? [String: Any] ?? [:], has = pool["has"] as? [String: Any] ?? [:]
                computer.canOpenIOS = can["ios"] as? Bool ?? false
                computer.canOpenAndroid = can["android"] as? Bool ?? false
                computer.hasIOS = has["ios"] as? Bool ?? false
                computer.hasAndroid = has["android"] as? Bool ?? false
                computer.deviceRunning = Self.int(pool["running"]) ?? 0
                computer.spare = Self.number(inventory["spare"]) ?? 0
                computer.sims = (inventory["simulators"] as? [[String: Any]] ?? []).enumerated().map { index, sim in
                    let kind = sim["kind"] as? String ?? "ios", name = sim["name"] as? String ?? ""
                    return CenterSim(id: "\(id)|\(kind)|\(sim["id"] as? String ?? "")|\(name)|\(index)", kind: kind, name: name,
                                     version: sim["version"] as? String ?? "", state: sim["state"] as? String ?? "Shutdown",
                                     holder: sim["holder"] as? String, times: Self.int(sim["times"]) ?? 0,
                                     lastUsed: Self.number(sim["lastUsed"]), model: sim["model"] as? String ?? "")
                }
                // 同机型同系统的几台互相标出来（删掉的不算）
                var same: [String: Int] = [:]
                for sim in computer.sims where !sim.model.isEmpty && sim.state != "Removed" { same[sim.model + "|" + sim.version, default: 0] += 1 }
                for index in computer.sims.indices where !computer.sims[index].model.isEmpty && computer.sims[index].state != "Removed" {
                    computer.sims[index].twins = same[computer.sims[index].model + "|" + computer.sims[index].version] ?? 1
                }
            }
            return computer
        }
        if newComputers != computers { computers = newComputers }
        if let only, !newComputers.isEmpty, !newComputers.contains(where: { $0.id == only }) { self.only = nil }
        func title(_ row: [String: Any], _ name: String) -> String {
            if let text = (row["session"] as? [String: Any])?["title"] as? String, !text.isEmpty { return text }
            return name == "shared" ? L("未归属会话") : L("会话 %@", String(name.prefix(8)))
        }
        let newOrphans = (reply["orphans"] as? [[String: Any]] ?? []).compactMap { row -> CenterOrphan? in
            guard let pid = Self.int(row["pid"]) else { return nil }
            let computerId = row["computerId"] as? String ?? ""
            let external = row["external"] as? Bool ?? false
            var orphan = CenterOrphan(id: "\(computerId)|\(pid)", pid: pid,
                                      title: external ? row["name"] as? String ?? "" : title(row, row["name"] as? String ?? ""),
                                      computer: row["computer"] as? String ?? "", computerId: computerId,
                                      memMB: Self.int(row["memMB"]), cpu: Self.number(row["cpu"]))
            orphan.external = external
            orphan.port = Self.int(row["port"]) ?? 0
            orphan.tabs = Self.int(row["tabs"])
            orphan.tabTitle = row["tabTitle"] as? String ?? ""
            orphan.dir = row["dir"] as? String ?? ""
            orphan.secs = Self.int(row["secs"])
            orphan.owner = row["owner"] as? String ?? ""
            return orphan
        }
        if newOrphans != orphans { orphans = newOrphans }
        let newStorage = (reply["storage"] as? [[String: Any]] ?? []).compactMap { row -> CenterStorageRow? in
            guard let name = row["name"] as? String else { return nil }
            let computerId = row["computerId"] as? String ?? ""
            return CenterStorageRow(id: "\(computerId)|\(name)", name: name, title: title(row, name),
                                    computer: row["computer"] as? String ?? "", computerId: computerId,
                                    bytes: Self.number(row["bytes"]), lastUsed: Self.number(row["lastUsed"]) ?? 0,
                                    open: row["open"] as? Bool ?? false,
                                    recs: (row["recs"] as? [[String: Any]] ?? []).compactMap { rec in
                                        guard let id = rec["id"] as? String else { return nil }
                                        return CenterRec(id: id, bytes: Self.number(rec["bytes"]) ?? 0, live: rec["live"] as? Bool ?? false)
                                    })
        }
        .sorted { ($0.bytes ?? 0) > ($1.bytes ?? 0) }
        if newStorage != storage { storage = newStorage }
        storageDays = Self.int(reply["storageDays"]) ?? 0
    }

    /// 一键关闭：这一类（浏览器连同遗留进程 / 模拟器）在各台电脑上全部关掉
    func closeAll(device: Bool, _ model: AppModel) async {
        working = true
        for computer in computers where only == nil || computer.id == only {
            _ = try? await model.api.post("/api/center", [:], body: ["computer": computer.id, "op": "close_all", "kind": device ? "device" : "browser"])
        }
        await refresh(model)
        working = false
    }

    func kill(_ orphan: CenterOrphan, _ model: AppModel) async {
        _ = try? await model.api.post("/api/center", [:], body: ["computer": orphan.computerId, "op": "kill", "pid": orphan.pid, "external": orphan.external])
        await refresh(model)
    }

    /// 调度中心编号 center|<来源>|d:ios:<UDID> → 设备号（电脑端汇总时 id 已经换成调度中心编号，设备号只在这里面）
    static func deviceID(_ id: String) -> String? {
        guard let mark = id.range(of: "|d:") else { return nil }
        let key = id[mark.upperBound...]
        guard let colon = key.firstIndex(of: ":") else { return nil }
        return String(key[key.index(after: colon)...])
    }

    /// 删回放（浏览器操作录像）：row 为空 = 所有会话的；rec 给了只删那一段。正在录的那段电脑那边不会删
    func cleanRecs(_ row: CenterStorageRow?, rec: String? = nil, _ model: AppModel) async {
        working = true
        var freed = 0.0, removed = 0
        for computerId in row.map({ [$0.computerId] }) ?? computers.map(\.id).filter({ only == nil || $0 == only }) {
            var body: [String: Any] = ["computer": computerId, "op": "clean", "recs": true]
            if let row { body["names"] = [row.name] }
            if let rec { body["rec"] = rec }
            if let reply = try? await model.api.post("/api/center", [:], body: body) {
                freed += Self.number(reply["freed"]) ?? 0
                removed += Self.int(reply["removed"]) ?? 0
            }
        }
        await refresh(model)
        working = false
        model.flash(removed > 0 ? L("已删除 %lld 段回放，释放 %@", removed, CenterFormat.bytes(freed)) : L("没有可以删除的回放"))
    }

    /// 删一批会话的回放（占用空间页按时间段删）
    func cleanRecs(rows: [CenterStorageRow], _ model: AppModel) async {
        working = true
        var freed = 0.0, removed = 0
        for (computerId, group) in Dictionary(grouping: rows, by: \.computerId) {
            let body: [String: Any] = ["computer": computerId, "op": "clean", "recs": true, "names": group.map(\.name)]
            if let reply = try? await model.api.post("/api/center", [:], body: body) {
                freed += Self.number(reply["freed"]) ?? 0
                removed += Self.int(reply["removed"]) ?? 0
            }
        }
        await refresh(model)
        working = false
        model.flash(removed > 0 ? L("已删除 %lld 段回放，释放 %@", removed, CenterFormat.bytes(freed)) : L("没有可以删除的回放"))
    }

    /// 删浏览器数据：rows 为空 = 没在用的全删（一键清理）。开着的电脑那边不会删
    func clean(_ rows: [CenterStorageRow], _ model: AppModel) async {
        working = true
        var freed = 0.0, removed = 0
        let targets: [(String, [String]?)] = rows.isEmpty ? computers.filter { only == nil || $0.id == only }.map { ($0.id, nil) }
            : Dictionary(grouping: rows, by: \.computerId).map { ($0.key, $0.value.map(\.name)) }
        for (computerId, names) in targets {
            var body: [String: Any] = ["computer": computerId, "op": "clean"]
            if let names { body["names"] = names }
            if let reply = try? await model.api.post("/api/center", [:], body: body) {
                freed += Self.number(reply["freed"]) ?? 0
                removed += Self.int(reply["removed"]) ?? 0
            }
        }
        await refresh(model)
        working = false
        model.flash(removed > 0 ? L("已删除 %lld 个会话的浏览器数据，释放 %@", removed, CenterFormat.memory(Int(freed / 1_048_576)))
                    : L("没有可以删除的浏览器数据"))
    }

    func close(_ item: CenterItem, _ model: AppModel) async {
        await model.browsers.closeBrowser(item.id)
        await refresh(model)
    }
}

/// 调度中心的图标（12-11）：斜着分成两半，左上是浏览器的地球，右下是手机
public struct CenterGlyph: View {
    var size: CGFloat
    public init(size: CGFloat = 20) { self.size = size }

    public var body: some View {
        ZStack {
            Image(systemName: "globe").font(.system(size: size * 0.56, weight: .regular))
                .frame(width: size, height: size, alignment: .topLeading)
            Image(systemName: "iphone").font(.system(size: size * 0.6, weight: .regular))
                .frame(width: size, height: size, alignment: .bottomTrailing)
            Path { path in
                path.move(to: CGPoint(x: size * 0.92, y: size * 0.1))
                path.addLine(to: CGPoint(x: size * 0.1, y: size * 0.92))
            }
            .stroke(style: StrokeStyle(lineWidth: max(1, size * 0.06), lineCap: .round))
            .opacity(0.55)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 调度中心整页：顶栏（标题、浏览器 / 模拟器 / 占用空间三个页签、各台电脑的内存和名额）+ 一行汇总和一键操作
/// + 左边一格格实时预览（占用空间页签是列表）+ 右边调度日志
struct CenterPage: KLView {
    @EnvModel private var model
    /// 顶栏铺进窗口标题栏：左边让出红黄绿钮
    var titlebar: CGFloat = 0
    let open: (CenterItem) -> Void
    let openSession: (String) -> Void
    @State private var store = CenterStore.shared
    @State private var confirmCloseAll = false
    @State private var confirmClean = false
    @State private var confirmRecs = false

    var klBody: some View {
        let all = store.tab == 4
        let items = all ? browsers + devices : (store.tab == 0 ? browsers : devices)
        let orphans = all || store.tab == 0 ? self.orphans : []
        VStack(spacing: 0) {
            header
            Divider()
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    if !store.loaded {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if store.tab == 2 {
                        storagePage
                    } else if store.tab == 3 {
                        inventoryPage
                    } else if items.isEmpty && orphans.isEmpty {
                        empty
                    } else {
                        summaryBar(items, orphans)
                        Divider()
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 360), spacing: 14, alignment: .top)], spacing: 14) {
                                ForEach(items) { item in
                                    CenterTile(item: item, many: many, open: { open(item) }, openSession: openSession)
                                }
                                ForEach(orphans) { orphan in
                                    CenterOrphanTile(orphan: orphan, many: many)
                                }
                            }
                            .padding(16)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                CenterLogList(rows: store.log.filter { (store.tab == 4 || ($0.kind == "device") == (store.tab == 1 || store.tab == 3)) && (store.only == nil || $0.computerId == store.only) },
                              many: many)
            }
        }
        .background(BrowserChrome.shell)
        .task {
            store.start(model)
        }
        .onDisappear { store.stop() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("调度中心").font(.ui(.headline))
            HStack(spacing: 2) {
                tabButton(4, L("全部"), "square.grid.2x2", "\(browsers.count + orphans.count + devices.count)")
                tabButton(0, L("浏览器"), "globe", "\(browsers.count + orphans.count)")
                tabButton(1, L("模拟器"), "iphone", "\(devices.count)")
                tabButton(2, L("占用空间"), "internaldrive", CenterFormat.bytes(storage.compactMap(\.bytes).reduce(0, +)))
                tabButton(3, L("清单"), "list.bullet.rectangle", "\(computers.reduce(0) { $0 + $1.sims.count })")
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 8).fill(BrowserChrome.field))
            .overlay(RoundedRectangle(cornerRadius: 8).hairlineBorder(BrowserChrome.edge.opacity(0.7)))
            Spacer(minLength: 8)
            ForEach(shownComputers) { computer in
                computerChip(computer)
            }
        }
        .padding(.leading, titlebar > 0 ? 84 : 16).padding(.trailing, 14)
        .frame(height: max(titlebar, 44))
    }

    // 顶栏选了一台电脑：下面各页签、数字、日志、一键操作都只管这一台
    private var many: Bool { store.only == nil && store.computers.count > 1 }
    private var browsers: [CenterItem] { store.browsers.filter { store.only == nil || $0.computerId == store.only } }
    private var devices: [CenterItem] { store.devices.filter { store.only == nil || $0.computerId == store.only } }
    private var orphans: [CenterOrphan] { store.orphans.filter { store.only == nil || $0.computerId == store.only } }
    private var storage: [CenterStorageRow] { store.storage.filter { store.only == nil || $0.computerId == store.only } }
    private var computers: [CenterComputer] { store.computers.filter { store.only == nil || $0.id == store.only } }

    /// 清单：每台电脑上有什么浏览器、哪些模拟器（系统版本、开没开、谁在用、用过几次），还能不能再开。
    /// Agent 那边用 device fleet 看到的是同一份
    private var inventoryPage: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("每台电脑上已有的浏览器和模拟器").font(.ui(.footnote).weight(.semibold))
                Text("Agent 需要模拟器时会先查看这份清单：别的电脑上已经有的直接去那台使用，不再另外安装；那台还有余量就再开一台，没有余量就排队。")
                    .font(.ui(.caption)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, 10)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(computers) { computer in
                        inventoryHead(computer)
                        if computer.sims.isEmpty {
                            Text("这台电脑上没有模拟器").font(.ui(.caption)).foregroundStyle(.secondary)
                                .padding(.horizontal, 16).padding(.vertical, 10)
                        }
                        ForEach(computer.sims) { sim in
                            inventoryRow(sim)
                            Divider().padding(.leading, 44)
                        }
                    }
                }
            }
        }
    }

    private func inventoryHead(_ computer: CenterComputer) -> some View {
        var parts: [String] = []
        if !computer.browser.isEmpty { parts.append(computer.browser) }
        if computer.hasIOS { parts.append(computer.canOpenIOS ? L("iOS 模拟器可以再开") : L("iOS 模拟器需要排队")) }
        if computer.hasAndroid { parts.append(computer.canOpenAndroid ? L("安卓模拟器可以再开") : L("安卓模拟器需要排队")) }
        return HStack(spacing: 8) {
            Image(systemName: "desktopcomputer").font(.app(size: 12)).foregroundStyle(.secondary)
            Text(computer.name).font(.ui(.footnote).weight(.semibold))
            if !computer.host.isEmpty { Text(computer.host).font(.ui(.caption)).foregroundStyle(.secondary) }
            if preferred(computer) {
                Text("Agent 优先使用").font(.app(size: 10, weight: .semibold)).foregroundStyle(Theme.claude)
                    .padding(.horizontal, 6).frame(height: 16).background(Capsule().fill(Theme.claude.opacity(0.14)))
                    .help(L("这台电脑剩余的内存和 CPU 最多，Agent 需要模拟器时优先到这台使用"))
            }
            Spacer(minLength: 8)
            Text(parts.joined(separator: " · ")).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
            // 这台上 iOS、安卓模拟器各有几台
            ForEach([false, true], id: \.self) { android in
                let count = computer.sims.filter { ($0.kind == "android") == android }.count
                if count > 0 {
                    HStack(spacing: 4) {
                        CenterSystemMark(android: android, size: 11)
                        Text("\(count)").font(.ui(.caption).weight(.semibold)).monospacedDigit()
                    }
                    .padding(.horizontal, 7).frame(height: 20)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(android ? L("安卓模拟器") : L("iOS 模拟器"))
                    .accessibilityValue("\(count)")
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(BrowserChrome.field.opacity(0.6))
    }

    /// 这台是不是 Agent 用某类模拟器时的首选（和电脑那边 fleet_rank 同一个口径：有这类、还能再开的里面剩余性能最多）。只有一台电脑时不标
    private func preferred(_ computer: CenterComputer) -> Bool {
        guard store.computers.count > 1 else { return false }
        for android in [false, true] {
            let having = store.computers.filter { row in row.sims.contains { ($0.kind == "android") == android && $0.state != "Removed" } }
            let ready = having.filter { android ? $0.canOpenAndroid : $0.canOpenIOS }
            if (ready.isEmpty ? having : ready).max(by: { $0.spare < $1.spare })?.id == computer.id { return true }
        }
        return false
    }

    private func inventoryRow(_ sim: CenterSim) -> some View {
        var state = L("未开机")
        if sim.state == "Removed" { state = L("已删除") }
        else if let holder = sim.holder { state = holder.isEmpty ? L("开着，空闲") : L("会话使用中") }
        else if sim.state == "Booted" { state = L("开着，不在调度中") }
        var used = L("没有用过")
        if sim.times > 0 {
            used = L("用过 %lld 次", sim.times)
            if let last = sim.lastUsed, last > 0 { used += " · " + L("最近 %@", CenterFormat.day(last)) }
        }
        return HStack(spacing: 10) {
            CenterSystemMark(android: sim.kind == "android").frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(sim.name).font(.ui(.footnote).weight(.medium)).lineLimit(1)
                HStack(spacing: 6) {
                    Text([sim.kind == "android" ? L("安卓模拟器") : L("iOS 模拟器"), sim.model, sim.version].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
                    if sim.twins > 1, sim.state != "Removed" {
                        Text(L("同机型 %lld 台", sim.twins)).font(.app(size: 10, weight: .medium)).foregroundStyle(Theme.claude)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(Theme.claude.opacity(0.12)))
                            .help(L("这台电脑上有 %lld 台机型和系统都相同的模拟器。Agent 按机型申请时只使用其中用得最多的那一台，其余的可以删除。", sim.twins))
                    }
                }
            }
            Spacer(minLength: 8)
            Text(used).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
            HStack(spacing: 5) {
                Circle().fill(sim.state == "Booted" ? Color.green : Color.secondary.opacity(0.4)).frame(width: 6, height: 6)
                Text(state).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 130, alignment: .leading)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    /// 模拟器页签只列能开模拟器的电脑（或者上面正有模拟器的）
    private var shownComputers: [CenterComputer] {
        guard store.tab == 1 else { return store.computers }
        let busy = Set(store.devices.map(\.computerId))
        return store.computers.filter { $0.hasDevices || busy.contains($0.id) || $0.id == store.only }
    }

    private func tabButton(_ index: Int, _ title: String, _ icon: String, _ count: String) -> some View {
        let on = store.tab == index
        return Button { store.tab = index } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.app(size: 11))
                Text(title).font(.ui(.footnote).weight(on ? .semibold : .regular))
                Text(count).font(.app(size: 10, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(on ? Theme.claude : Color.secondary)
            }
            .padding(.horizontal, 10).frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? Theme.claude.opacity(0.14) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 6).hairlineBorder(on ? Theme.claude.opacity(0.4) : .clear, width: 1))
            .foregroundStyle(on ? Theme.claude : Color.primary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(count)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// 一台电脑，点一下只看这台（再点一下看全部）：名字右边一条内存占用，右上角标是这一页签在它上面开着几个
    private func computerChip(_ computer: CenterComputer) -> some View {
        let device = store.tab == 1 || store.tab == 3
        let everything = store.tab == 4
        let running = (everything ? store.browsers + store.devices : (device ? store.devices : store.browsers)).filter { $0.computerId == computer.id }.count
        let queued = everything ? computer.deviceQueued + computer.browserQueued : (device ? computer.deviceQueued : computer.browserQueued)
        let on = store.only == computer.id
        var used: Double?
        var tip = computer.name
        if let free = computer.freeMB, let total = computer.totalMB, total > 0 {
            used = min(1, max(0, Double(total - free) / Double(total)))
            tip = L("%@：内存已用 %@，共 %@", computer.name, CenterFormat.memory(total - free), CenterFormat.memory(total))
        }
        return Button { store.only = on ? nil : computer.id } label: {
            HStack(spacing: 7) {
                Image(systemName: "desktopcomputer").font(.app(size: 10)).foregroundStyle(on ? Theme.claude : Color.secondary)
                Text(computer.name).font(.ui(.caption).weight(on ? .semibold : .medium)).lineLimit(1)
                if let used {
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.12))
                        Capsule().fill(used > 0.9 ? Theme.claude : Color.secondary.opacity(0.75)).frame(width: max(3, 46 * used))
                    }
                    .frame(width: 46, height: 4)
                }
                if queued > 0, store.tab != 2 {
                    Text(L("排队 %lld", queued)).font(.ui(.caption).weight(.semibold)).monospacedDigit().foregroundStyle(Theme.claude)
                }
            }
            .padding(.horizontal, 9).frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 7).fill(on ? Theme.claude.opacity(0.14) : BrowserChrome.field))
            .overlay(RoundedRectangle(cornerRadius: 7).hairlineBorder(on ? Theme.claude.opacity(0.4) : BrowserChrome.edge.opacity(0.7), width: on ? 1 : 0.5))
            .foregroundStyle(on ? Theme.claude : Color.primary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if running > 0 {
                Text("\(running)").font(.app(size: 9, weight: .bold)).monospacedDigit().foregroundStyle(.white)
                    .padding(.horizontal, 4).frame(minWidth: 14, minHeight: 14)
                    .background(Capsule().fill(Theme.claude))
                    .offset(x: 5, y: -5)
                    .allowsHitTesting(false)
            }
        }
        .fixedSize()
        .help(tip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(computer.name)
        .accessibilityValue(tip + (running > 0 ? " · " + L("已开 %lld", running) : ""))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    /// 这一页签合计占多少（内存、CPU、硬盘）+ 一键关闭
    private func summaryBar(_ items: [CenterItem], _ orphans: [CenterOrphan]) -> some View {
        let device = store.tab == 1
        let everything = store.tab == 4
        let memory = items.compactMap(\.memMB).reduce(0, +) + orphans.compactMap(\.memMB).reduce(0, +)
        let cpu = items.compactMap(\.cpu).reduce(0, +) + orphans.compactMap(\.cpu).reduce(0, +)
        let disk = items.compactMap(\.diskMB).reduce(0, +)
        return HStack(spacing: 14) {
            Text(everything ? L("%lld 个浏览器和模拟器", items.count + orphans.count)
                 : device ? L("%lld 台模拟器", items.count) : L("%lld 个浏览器", items.count + orphans.count))
                .font(.ui(.footnote).weight(.semibold))
            summaryStat("memorychip", L("内存 %@", CenterFormat.memory(memory)))
            summaryStat("cpu", "CPU " + CenterFormat.cpu(cpu))
            if disk > 0 { summaryStat("internaldrive", L("硬盘 %@", CenterFormat.memory(disk))) }
            if orphans.contains(where: { !$0.external }) {
                Label(L("%lld 个遗留进程没有回收", orphans.filter { !$0.external }.count), systemImage: "exclamationmark.triangle.fill")
                    .font(.ui(.caption).weight(.medium)).foregroundStyle(Theme.claude)
            }
            if orphans.contains(where: \.external) {
                Text(L("%lld 个不在调度中", orphans.filter(\.external).count)).font(.ui(.caption)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(L("全部关闭")) { confirmCloseAll = true }
                .kiteButton().controlSize(.small).disabled(store.working)
                .confirmationDialog(everything ? L("关闭全部浏览器和模拟器？") : device ? L("关闭全部模拟器？") : L("关闭全部浏览器？"), isPresented: $confirmCloseAll) {
                    Button(L("全部关闭"), role: .destructive) {
                        Task {
                            if everything { await store.closeAll(device: false, model) }
                            await store.closeAll(device: device || everything, model)
                        }
                    }
                } message: {
                    Text(everything ? L("Agent 正在进行的网页和模拟器操作会中断，它们再次使用时会重新打开。不在调度中的浏览器和模拟器不受影响。")
                         : device ? L("Agent 正在模拟器上进行的操作会中断，它再次申请时会重新开机。不是 Kiteline 开的模拟器只从会话收回，不会关机。")
                         : L("Agent 正在进行的网页操作会中断，它再次使用浏览器时会重新打开（登录状态保留）。遗留的浏览器进程也会一并结束。不在调度中的浏览器不受影响。"))
                }
        }
        .padding(.horizontal, 16).frame(height: 40)
    }

    private func summaryStat(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.app(size: 10)).foregroundStyle(.secondary)
            Text(text).font(.ui(.caption)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
        }
    }

    // 占用空间：每个会话的浏览器数据（登录状态、缓存、录像），浏览器关了也留在硬盘上
    private var storagePage: some View {
        let total = storage.compactMap(\.bytes).reduce(0, +)
        let idle = storage.filter { !$0.open }
        let cleanable = idle.compactMap(\.bytes).reduce(0, +)
        let recCount = storage.reduce(0) { $0 + $1.recs.filter { !$0.live }.count }
        let recBytes = storage.reduce(0.0) { $0 + $1.recs.filter { !$0.live }.reduce(0) { $0 + $1.bytes } }
        return VStack(spacing: 0) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("浏览器数据共 %@，其中 %@ 没有在使用，可以删除", CenterFormat.bytes(total), CenterFormat.bytes(cleanable)))
                        .font(.ui(.footnote).weight(.semibold)).lineLimit(1)
                    Text(store.storageDays > 0
                         ? L("包含登录状态、缓存和操作录像；删除后 Agent 再次使用时需要重新登录。超过 %lld 天没有使用的会自动清理。", store.storageDays)
                         : L("包含登录状态、缓存和操作录像；删除后 Agent 再次使用时需要重新登录。"))
                        .font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 8)
                Button(L("删除全部回放")) { confirmRecs = true }
                    .kiteButton().controlSize(.small).disabled(store.working || recCount == 0)
                    .confirmationDialog(L("删除全部 %lld 段回放（%@）？", recCount, CenterFormat.bytes(recBytes)), isPresented: $confirmRecs) {
                        Button(L("删除"), role: .destructive) { Task { await store.cleanRecs(nil, model) } }
                    } message: {
                        Text("只删除浏览器操作的录像，登录状态保留。正在录制的那一段不受影响。")
                    }
                Button(L("一键清理")) { confirmClean = true }
                    .kiteButton(prominent: true).controlSize(.small).disabled(store.working || idle.isEmpty)
                    .confirmationDialog(L("删除 %lld 个会话的浏览器数据（%@）？", idle.count, CenterFormat.bytes(cleanable)), isPresented: $confirmClean) {
                        Button(L("删除"), role: .destructive) { Task { await store.clean([], model) } }
                    } message: {
                        Text("正在使用的浏览器不受影响。删除后这些会话的网页登录状态和操作录像不再保留。")
                    }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            Divider()
            diskRow
            if storage.isEmpty {
                Text("没有浏览器数据").font(.ui(.footnote)).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(storageGroups, id: \.0) { group in
                            CenterStorageGroup(title: group.1, rows: group.2, many: many, live: group.0 == 0)
                            Divider()
                        }
                    }
                }
            }
        }
    }

    /// 每台电脑一张硬盘饼图（已用 / 浏览器数据 / 可用），点一下只看这台，再点一下看全部
    @ViewBuilder private var diskRow: some View {
        let shown = store.computers.filter { $0.diskTotalMB ?? 0 > 0 }
        if !shown.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(shown) { computer in
                        let on = store.only == computer.id
                        let data = store.storage.filter { $0.computerId == computer.id }.compactMap(\.bytes).reduce(0, +) / 1_048_576
                        Button { store.only = on ? nil : computer.id } label: {
                            CenterDiskCard(computer: computer, dataMB: data, on: on)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(computer.name)
                        .accessibilityValue(L("硬盘共 %@，可用 %@", CenterFormat.memory(computer.diskTotalMB), CenterFormat.memory(computer.diskFreeMB)))
                        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
            Divider()
        }
    }

    /// 浏览器数据按最后使用时间分段汇总：正在使用 / 24 小时内 / 1～7 天 / 7～30 天 / 超过 30 天
    private var storageGroups: [(Int, String, [CenterStorageRow])] {
        let now = Date().timeIntervalSince1970 * 1000
        let titles = [L("正在使用"), L("24 小时内使用过"), L("1～7 天前使用过"), L("7～30 天前使用过"), L("超过 30 天没有使用")]
        var groups: [[CenterStorageRow]] = Array(repeating: [], count: titles.count)
        for row in storage {
            let days = (now - row.lastUsed) / 86_400_000
            groups[row.open ? 0 : days < 1 ? 1 : days < 7 ? 2 : days < 30 ? 3 : 4].append(row)
        }
        return titles.indices.filter { !groups[$0].isEmpty }.map { ($0, titles[$0], groups[$0]) }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            CenterGlyph(size: 44).foregroundStyle(.secondary)
            Text(store.tab == 4 ? L("现在没有 Agent 打开的浏览器和模拟器") : store.tab == 0 ? L("现在没有 Agent 打开的浏览器") : L("现在没有 Agent 使用的模拟器"))
                .font(.ui(.headline))
            Text(store.tab == 4 ? L("Agent 操作网页、申请 iOS 或安卓模拟器时由 Kiteline 调度：用时才开、空闲回收、满了排队。开着以后会出现在这里。")
                 : store.tab == 0 ? L("Agent 操作网页时由 Kiteline 调度浏览器：用时才开、空闲回收、满了排队。打开后会出现在这里。")
                 : L("Agent 申请 iOS 或安卓模拟器时由 Kiteline 调度：按内存放行、满了排队、闲置回收。开机后会出现在这里。"))
                .font(.ui(.footnote)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
            if let failure = store.failure {
                Text(failure).font(.ui(.caption)).foregroundStyle(Theme.removed).multilineTextAlignment(.center).frame(maxWidth: 380)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 占用空间里的一行：哪个会话、多大、最后什么时候用过、删除
/// 系统标志：iOS 用苹果标志，安卓用小机器人（系统符号里没有，自己画）
struct CenterSystemMark: KLView {
    let android: Bool
    var size: CGFloat = 14

    var klBody: some View {
        if android {
            CenterAndroidShape().fill(Color(red: 0.24, green: 0.86, blue: 0.52), style: FillStyle(eoFill: true)).frame(width: size * 1.1, height: size)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "apple.logo").font(.app(size: size)).foregroundStyle(.primary).accessibilityHidden(true)
        }
    }
}

/// 安卓机器人的头：半圆脑袋、两根天线、两只眼睛（按奇偶填充镂空；Path.subtracting 要 macOS 14，不用）
private struct CenterAndroidShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var path = Path()
        let radius = w * 0.46, base = rect.minY + h * 0.92
        path.move(to: CGPoint(x: rect.midX - radius, y: base))
        path.addArc(center: CGPoint(x: rect.midX, y: base), radius: radius, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        path.closeSubpath()
        for side in [-1.0, 1.0] {
            var line = Path()
            line.move(to: CGPoint(x: rect.midX + side * w * 0.26, y: rect.minY + h * 0.40))
            line.addLine(to: CGPoint(x: rect.midX + side * w * 0.40, y: rect.minY + h * 0.06))
            path.addPath(line.strokedPath(StrokeStyle(lineWidth: max(1, h * 0.09), lineCap: .round)))
        }
        let eye = max(1, h * 0.085)
        var eyes = Path()
        for side in [-1.0, 1.0] {
            eyes.addEllipse(in: CGRect(x: rect.midX + side * w * 0.21 - eye, y: rect.minY + h * 0.66 - eye, width: eye * 2, height: eye * 2))
        }
        path.addPath(eyes)
        return path
    }
}

/// 一台电脑的硬盘：饼图（别的占用 / 浏览器数据 / 可用）+ 总共多大、还能用多少
private struct CenterDiskCard: KLView {
    let computer: CenterComputer
    /// 这台上浏览器数据合计（MB）
    let dataMB: Double
    let on: Bool

    var klBody: some View {
        let total = Double(max(1, computer.diskTotalMB ?? 1)), free = Double(computer.diskFreeMB ?? 0)
        let freePart = min(1, max(0, free / total))
        // 浏览器数据通常只占千分之几，画出来至少给一点宽度，不然看不见
        let dataPart = dataMB > 0 ? min(1 - freePart, max(0.012, dataMB / total)) : 0
        let low = freePart < 0.1
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(Color.primary.opacity(0.10))
                CenterPieSlice(from: 0, to: 1 - freePart - dataPart).fill(low ? Theme.claude.opacity(0.75) : Color.secondary.opacity(0.7))
                CenterPieSlice(from: 1 - freePart - dataPart, to: 1 - freePart).fill(Theme.claude)
            }
            .frame(width: 46, height: 46)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(computer.name).font(.ui(.footnote).weight(.semibold)).lineLimit(1)
                Text(L("可用 %@", CenterFormat.memory(computer.diskFreeMB))).font(.ui(.caption).weight(.medium)).monospacedDigit()
                    .foregroundStyle(low ? Theme.claude : Color.primary).lineLimit(1)
                Text(L("共 %@ · 浏览器数据 %@", CenterFormat.memory(computer.diskTotalMB), CenterFormat.bytes(dataMB * 1_048_576)))
                    .font(.ui(.caption)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 9).fill(on ? Theme.claude.opacity(0.14) : BrowserChrome.field))
        .overlay(RoundedRectangle(cornerRadius: 9).hairlineBorder(on ? Theme.claude.opacity(0.4) : BrowserChrome.edge.opacity(0.7), width: on ? 1 : 0.5))
        .contentShape(Rectangle())
        .fixedSize()
    }
}

/// 饼图的一块：从 12 点方向顺时针，from / to 是 0～1
private struct CenterPieSlice: Shape {
    var from: Double
    var to: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard to > from else { return path }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        path.move(to: center)
        path.addArc(center: center, radius: min(rect.width, rect.height) / 2,
                    startAngle: .degrees(from * 360 - 90), endAngle: .degrees(to * 360 - 90), clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// 占用空间页的一个时间段：几个会话、合计多大、几段回放，一键删这一段的；点开看里面每个会话
private struct CenterStorageGroup: KLView {
    @EnvModel private var model
    let title: String
    let rows: [CenterStorageRow]
    let many: Bool
    /// 正在使用的那一组：数据删不了
    let live: Bool
    @State private var expanded = false
    @State private var confirm = false
    @State private var confirmRecs = false

    var klBody: some View {
        let bytes = rows.compactMap(\.bytes).reduce(0, +)
        let recs = rows.flatMap { $0.recs.filter { !$0.live } }
        let recBytes = recs.reduce(0.0) { $0 + $1.bytes }
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { expanded.toggle() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.app(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary).frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).font(.ui(.footnote).weight(.semibold)).lineLimit(1)
                            Text(L("%lld 个会话", rows.count) + (recs.isEmpty ? "" : " · " + L("%lld 段回放 %@", recs.count, CenterFormat.bytes(recBytes))))
                                .font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Text(CenterFormat.bytes(bytes)).font(.ui(.subheadline).weight(.semibold)).monospacedDigit()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityValue(CenterFormat.bytes(bytes))
                Button(L("删除回放")) { confirmRecs = true }
                    .kiteButton().controlSize(.small).disabled(recs.isEmpty || CenterStore.shared.working)
                    .confirmationDialog(L("删除「%@」的 %lld 段回放（%@）？", title, recs.count, CenterFormat.bytes(recBytes)), isPresented: $confirmRecs) {
                        Button(L("删除"), role: .destructive) { Task { await CenterStore.shared.cleanRecs(rows: rows, model) } }
                    } message: {
                        Text("只删除浏览器操作的录像，登录状态保留。正在录制的那一段不受影响。")
                    }
                Button(L("全部删除")) { confirm = true }
                    .kiteButton().controlSize(.small).disabled(live || CenterStore.shared.working)
                    .help(live ? L("浏览器正在使用，先关闭它才能删除") : L("删除这个时间段里全部会话的浏览器数据"))
                    .confirmationDialog(L("删除「%@」的 %lld 个会话的浏览器数据（%@）？", title, rows.count, CenterFormat.bytes(bytes)), isPresented: $confirm) {
                        Button(L("删除"), role: .destructive) { Task { await CenterStore.shared.clean(rows, model) } }
                    } message: {
                        Text("删除后这些会话的网页登录状态和操作录像不再保留。")
                    }
            }
            .padding(.horizontal, 16).padding(.vertical, 11)
            if expanded {
                ForEach(rows) { row in
                    Divider().padding(.leading, 44)
                    CenterStorageLine(row: row, many: many)
                }
                .background(BrowserChrome.field.opacity(0.35))
            }
        }
    }
}

private struct CenterStorageLine: KLView {
    @EnvModel private var model
    let row: CenterStorageRow
    let many: Bool
    @State private var confirm = false
    private var deletable: [CenterRec] { row.recs.filter { !$0.live } }

    var klBody: some View {
        HStack(spacing: 10) {
            Image(systemName: "globe").font(.app(size: 13)).foregroundStyle(.secondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.ui(.footnote).weight(.medium)).lineLimit(1)
                HStack(spacing: 4) {
                    Text(row.open ? L("正在使用") : L("最后使用 %@", CenterFormat.time(row.lastUsed)))
                        .foregroundStyle(row.open ? Theme.claude : Color.secondary)
                    if !row.recs.isEmpty { Text("· " + L("%lld 段回放 %@", row.recs.count, CenterFormat.bytes(row.recBytes))) }
                    if many { Text("· " + row.computer) }
                }
                .font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(row.bytes.map { CenterFormat.bytes($0) } ?? L("计算中…")).font(.ui(.footnote)).monospacedDigit().foregroundStyle(.secondary)
            // 回放一段一段列着（一次打开浏览器是一段），可以只删某一段，也可以这个会话的全删
            Menu {
                Button(L("全部 %lld 段（%@）", deletable.count, CenterFormat.bytes(deletable.reduce(0) { $0 + $1.bytes }))) {
                    Task { await CenterStore.shared.cleanRecs(row, model) }
                }
                Divider()
                ForEach(row.recs) { rec in
                    Button(CenterFormat.time(Double(rec.id) ?? 0) + " · " + CenterFormat.bytes(rec.bytes) + (rec.live ? " · " + L("正在录制") : "")) {
                        Task { await CenterStore.shared.cleanRecs(row, rec: rec.id, model) }
                    }
                    .disabled(rec.live)
                }
            } label: {
                Text("删除回放").font(.ui(.caption))
            }
            .klMenuButtonStyle().fixedSize()
            .disabled(deletable.isEmpty || CenterStore.shared.working)
            .help(L("删除这个会话的浏览器操作录像，登录状态保留"))
            Button(L("删除")) { confirm = true }
                .kiteButton().controlSize(.small).disabled(row.open || CenterStore.shared.working)
                .help(row.open ? L("浏览器正在使用，先关闭它才能删除") : L("删除这个会话的浏览器数据"))
                .confirmationDialog(L("删除「%@」的浏览器数据？", row.title), isPresented: $confirm) {
                    Button(L("删除"), role: .destructive) { Task { await CenterStore.shared.clean([row], model) } }
                } message: {
                    Text("这个会话的网页登录状态和操作录像不再保留。")
                }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .accessibilityElement(children: .contain)
    }
}

/// 遗留的浏览器进程（没有画面可看）：占多少、结束它
/// 不在调度中的浏览器的实时预览（电脑上的 watcher 连它的调试端口截最前面那个标签页）；有窗口的点一下把它的窗口调出来
private struct CenterForeignPreview: KLView {
    @EnvModel private var model
    let key: String
    let canOpen: Bool
    let open: () -> Void
    @State private var token = UUID()
    @State private var hovering = false

    var klBody: some View {
        Button(action: open) {
            ZStack {
                BrowserChrome.canvas
                if let frame = model.browsers.frames[key] {
                    Image(platform: frame.image).resizable().aspectRatio(contentMode: .fit)
                } else {
                    ProgressView().controlSize(.small)
                }
                if canOpen {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.app(size: 10, weight: .semibold))
                                .foregroundStyle(.white).padding(5)
                                .background(Circle().fill(.black.opacity(0.5)))
                                .opacity(hovering ? 1 : 0)
                                .padding(6)
                        }
                    }
                }
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canOpen)
        .onHover { hovering = $0 }
        .accessibilityLabel(canOpen ? L("打开这个浏览器的窗口") : L("浏览器实时画面"))
        .task(id: key) { model.browsers.watch(key, token: token, level: "thumb") }
        .onDisappear { model.browsers.unwatch(key, token: token) }
    }
}

/// 看不到画面的浏览器：和有画面的卡片一样大的占位，写明为什么看不到
private struct CenterNoPreview: View {
    let icon: String
    let text: String

    var body: some View {
        ZStack {
            BrowserChrome.canvas
            VStack(spacing: 6) {
                Image(systemName: icon).font(.app(size: 16)).foregroundStyle(.tertiary)
                Text(text).font(.ui(.caption)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .lineLimit(2).padding(.horizontal, 16)
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .frame(maxWidth: .infinity)
    }
}

private struct CenterOrphanTile: KLView {
    @EnvModel private var model
    let orphan: CenterOrphan
    let many: Bool
    @State private var confirm = false

    /// 不在调度中的浏览器：端口、标签页、数据目录各一段
    private var detail: String {
        var parts = [orphan.owner.isEmpty ? L("不是经 Kiteline 调度打开的") : L("由 %@ 打开", orphan.owner)]
        if many { parts.append(orphan.computer) }
        if orphan.port > 0 { parts.append(L("调试端口 %@", String(orphan.port))) }
        if let tabs = orphan.tabs { parts.append(L("%lld 个标签页", tabs)) }
        if !orphan.dir.isEmpty { parts.append(orphan.dir) }
        return parts.joined(separator: " · ")
    }

    /// 看画面、点一下打开的编号（和模拟器、会话浏览器一样走 /api/center）
    private var frameKey: String { "center|\(orphan.computerId)|x:\(orphan.pid)" }

    /// 这是这台 Mac 上有窗口的浏览器 → 点预览就是把它自己的窗口调到前面（没有窗口的无界面浏览器、别的电脑上的，只看画面）
    private var windowApp: AnyObject? {
        #if os(macOS)
        guard orphan.external, CenterStore.shared.computers.first(where: { $0.id == orphan.computerId })?.local ?? false,
              let app = NSRunningApplication(processIdentifier: pid_t(orphan.pid)), app.activationPolicy == .regular else { return nil }
        return app
        #else
        return nil
        #endif
    }

    private func openWindow() {
        #if os(macOS)
        (windowApp as? NSRunningApplication)?.activate(options: [.activateIgnoringOtherApps])
        #endif
    }

    var klBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            if orphan.external, orphan.port > 0 {
                CenterForeignPreview(key: frameKey, canOpen: windowApp != nil, open: openWindow)
            } else {
                CenterNoPreview(icon: orphan.external ? "eye.slash" : "exclamationmark.triangle",
                                text: orphan.external ? L("无界面浏览器，没有开放调试端口，看不到画面")
                                                      : L("遗留的浏览器进程，已不在调度中"))
            }
            VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: orphan.external ? "globe" : "exclamationmark.triangle.fill").font(.app(size: 11))
                    .foregroundStyle(orphan.external ? Color.secondary : Theme.claude)
                Text(orphan.external ? orphan.title : L("遗留的浏览器进程")).font(.ui(.footnote).weight(.semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Button(L("结束这个进程")) { if orphan.external { confirm = true } else { Task { await CenterStore.shared.kill(orphan, model) } } }
                    .kiteButton().controlSize(.small).fixedSize()
                    .confirmationDialog(L("结束「%@」？", orphan.title), isPresented: $confirm) {
                        Button(L("结束这个进程"), role: .destructive) { Task { await CenterStore.shared.kill(orphan, model) } }
                    } message: {
                        Text("这个浏览器不是经 Kiteline 调度打开的，可能有 Agent 或脚本正在使用它。结束后它不会自动重新打开。")
                    }
            }
            Text(orphan.external ? detail : L("没有被回收，不在调度中 · %@", orphan.title) + (many ? " · " + orphan.computer : ""))
                .font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(2)
            if orphan.external, !orphan.tabTitle.isEmpty {
                Text(orphan.tabTitle).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack(spacing: 10) {
                Label(CenterFormat.memory(orphan.memMB), systemImage: "memorychip").lineLimit(1).fixedSize()
                Label(CenterFormat.cpu(orphan.cpu), systemImage: "cpu").lineLimit(1).fixedSize()
                if orphan.external, let secs = orphan.secs {
                    Label(CenterFormat.span(Double(secs)), systemImage: "clock").lineLimit(1).fixedSize()
                } else {
                    Text(verbatim: "PID \(orphan.pid)").lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .font(.ui(.caption)).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(BrowserChrome.field))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).hairlineBorder(orphan.external ? BrowserChrome.edge : Theme.claude.opacity(0.5), width: 1))
    }
}

/// 一项：上面实时预览（小屏），下面名字、哪个会话在用、内存 / CPU / 开了多久、状态；点预览放大
private struct CenterTile: KLView {
    @EnvModel private var model
    let item: CenterItem
    let many: Bool
    let open: () -> Void
    let openSession: (String) -> Void
    @State private var token = UUID()
    @State private var confirmClose = false
    @State private var hovering = false

    var klBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: open) { preview }
                .buttonStyle(.plain)
                .accessibilityLabel(L("放大 %@", item.title.isEmpty ? L("浏览器") : item.title))
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: item.device != nil ? "iphone" : (item.url.hasPrefix("https://") ? "lock.fill" : "globe"))
                        .font(.app(size: 10)).foregroundStyle(.secondary)
                    Text(item.title.isEmpty ? (item.url.isEmpty ? L("浏览器") : item.info.shortURL) : item.title)
                        .font(.ui(.footnote).weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    if item.errors > 0 {
                        Label("\(item.errors)", systemImage: "exclamationmark.circle.fill")
                            .font(.app(size: 10, weight: .semibold)).foregroundStyle(Theme.removed)
                            .help(L("网页有 %lld 个错误", item.errors))
                    }
                }
                HStack(spacing: 4) {
                    Text(item.owner).lineLimit(1)
                    if many { Text("· " + item.computer).lineLimit(1).layoutPriority(-1) }
                }
                .font(.ui(.caption)).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    stat("memorychip", CenterFormat.memory(item.memMB), L("内存"))
                    stat("cpu", CenterFormat.cpu(item.cpu), "CPU")
                    stat("clock", CenterFormat.span(Date().timeIntervalSince1970 - item.started / 1000), L("已运行"))
                    if let disk = item.diskMB, disk > 0 { stat("internaldrive", CenterFormat.memory(disk), L("硬盘")) }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    Circle().fill(statusColor).frame(width: 6, height: 6)
                    Text(status).font(.ui(.caption)).foregroundStyle(item.ask != nil ? Theme.claude : Color.secondary).lineLimit(1)
                    Spacer(minLength: 4)
                    if let key = item.sessionKey {
                        iconButton("bubble.left", L("打开这个会话")) { openSession(key) }
                    }
                    iconButton("stop.circle", item.device != nil ? L("关闭模拟器") : L("关闭浏览器")) { confirmClose = true }
                }
            }
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 8)
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(BrowserChrome.field))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).hairlineBorder(item.ask != nil ? Theme.claude.opacity(0.7) : BrowserChrome.edge, width: 1))
        .onHover { hovering = $0 }
        .task(id: item.id) { model.browsers.watch(item.id, token: token, level: "thumb") }
        .onDisappear { model.browsers.unwatch(item.id, token: token) }
        .confirmationDialog(item.device != nil ? L("关闭这台模拟器？") : L("关闭这个会话的浏览器？"), isPresented: $confirmClose) {
            Button(item.device != nil ? L("关闭模拟器") : L("关闭浏览器"), role: .destructive) {
                Task { await CenterStore.shared.close(item, model) }
            }
        } message: {
            Text(item.external ? L("这台模拟器不在 Kiteline 的调度中，关闭后会直接关机，正在上面进行的操作会中断。")
                 : item.device != nil ? (item.ours ? L("Agent 正在这台模拟器上进行的操作会中断，它再次申请时会重新开机。")
                                       : L("这台模拟器不是 Kiteline 开的：只从会话收回，不会关机。"))
                 : L("Agent 正在进行的网页操作会中断，它再次使用浏览器时会重新打开（登录状态保留）。"))
        }
    }

    private var preview: some View {
        ZStack {
            BrowserChrome.canvas
            if item.device == nil, item.url == "about:blank" {
                VStack(spacing: 6) {
                    Image(systemName: "doc").font(.app(size: 16)).foregroundStyle(.tertiary)
                    Text("空白页").font(.ui(.caption)).foregroundStyle(.secondary)
                }
            } else if let frame = model.browsers.frames[item.id] {
                Image(platform: frame.image).resizable().aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .padding(item.device != nil ? 6 : 0)
            } else if item.state == "booting" {
                VStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("正在开机…").font(.ui(.caption)).foregroundStyle(.secondary)
                }
            } else {
                ProgressView().controlSize(.small)
            }
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.app(size: 10, weight: .semibold))
                        .foregroundStyle(.white).padding(5)
                        .background(Circle().fill(.black.opacity(0.5)))
                        .opacity(hovering ? 1 : 0)
                        .padding(6)
                }
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)   // 浏览器画面是 16:9；模拟器是竖的，居中放在里面
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    private func stat(_ icon: String, _ value: String, _ label: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.app(size: 9)).foregroundStyle(.secondary)
            Text(value).font(.ui(.caption)).monospacedDigit().lineLimit(1)
        }
        .help(label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label + " " + value)
    }

    private func iconButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.app(size: 12)).frame(width: 22, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(.secondary).help(label).accessibilityLabel(label)
    }

    private var idleSeconds: Double { max(0, Date().timeIntervalSince1970 - item.used / 1000) }

    private var statusColor: Color {
        if item.ask != nil || item.controlBy != nil { return Theme.claude }
        return idleSeconds < 60 && item.state == "ready" && !(item.device != nil && item.sessionId.isEmpty) ? Color.green : Color.secondary.opacity(0.5)
    }

    private var status: String {
        if let ask = item.ask { return L("请你接管") + (ask.isEmpty ? "" : " · " + ask) }
        if let by = item.controlBy { return by.isEmpty ? L("正在接管") : L("%@ 正在接管", by) }
        if item.state == "booting" { return L("正在开机") }
        if item.external { return L("不在调度中") }
        if item.device != nil, item.sessionId.isEmpty {
            return item.closeIn.map { L("已收回 · %@后关机", CenterFormat.span(Double($0))) } ?? L("已收回")
        }
        if idleSeconds < 60 { return L("Agent 使用中") }
        let idle = L("空闲 %@", CenterFormat.span(idleSeconds))
        if let left = item.closeIn { return idle + " · " + L("%@后回收", CenterFormat.span(Double(left))) }
        return idle
    }
}

/// 调度日志的一行：图标、对象、发生了什么、哪台电脑、时间
private struct CenterLogLine: KLView {
    let row: CenterLogRow
    let many: Bool

    var klBody: some View {
        HStack(spacing: 8) {
            Image(systemName: CenterLogList.icon(row.event)).font(.app(size: 10))
                .foregroundStyle(CenterLogList.strong(row.event) ? Theme.claude : Color.secondary).frame(width: 14)
            Text(row.subject.isEmpty ? (row.kind == "device" ? L("模拟器") : L("浏览器")) : row.subject)
                .font(.ui(.caption).weight(.medium)).lineLimit(1).truncationMode(.middle)
                .frame(width: 260, alignment: .leading)
            Text(row.message).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            if many, !row.computer.isEmpty {
                Text(row.computer).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(CenterFormat.time(row.time)).font(.app(size: 10)).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 84, alignment: .trailing)
        }
        .padding(.horizontal, 16).frame(height: 22)
        .accessibilityElement(children: .combine)
    }
}

/// 调度日志：像浏览器的控制台。平时收成底部一条，点一下从底部展开；展开后上边缘能上下拖动调高度，右上角 ✕ 收起。
/// 新的在上面，先列 10 条，滚到底自动再接 10 条
private struct CenterLogList: KLView {
    let rows: [CenterLogRow]
    /// 同时看着好几台电脑：每条记录后面标是哪台
    var many = true
    @State private var store = CenterStore.shared
    @AppStorage("kitelineCenterLogHeight") private var height = 240.0
    /// 拖动开始时的高度
    @State private var dragFrom: Double?
    @State private var limit = CenterLogList.step
    static let step = 10

    var klBody: some View {
        if store.showLog { drawer } else { bar }
    }

    /// 收起时：底部一条，整条都能点
    private var bar: some View {
        Button { limit = Self.step; store.showLog = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.up").font(.app(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                Text("调度日志").font(.ui(.caption).weight(.semibold))
                Text(L("%lld 条记录", rows.count)).font(.ui(.caption)).foregroundStyle(.secondary).monospacedDigit()
                if let last = rows.last {
                    Text(verbatim: "·").foregroundStyle(.secondary)
                    Text((last.subject.isEmpty ? "" : last.subject + " · ") + last.message)
                        .font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).frame(height: 28)
            .frame(maxWidth: .infinity)
            .background(BrowserChrome.field.opacity(0.35))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L("展开调度日志"))
        .accessibilityLabel(L("展开调度日志"))
    }

    private var drawer: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 上边缘的把手连同标题这一条：按住上下拖，调高度（同浏览器控制台，整条都能拖）
            VStack(spacing: 0) {
                Capsule().fill(Color.primary.opacity(0.18)).frame(width: 36, height: 3).frame(height: 6)
                HStack(spacing: 10) {
                    Text("调度日志").font(.ui(.footnote).weight(.semibold))
                    Text(L("%lld 条记录", rows.count)).font(.ui(.caption)).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Button { store.showLog = false } label: {
                        Image(systemName: "xmark").font(.app(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                            .frame(width: 22, height: 22).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L("收起调度日志"))
                    .accessibilityLabel(L("收起调度日志"))
                }
                .padding(.leading, 16).padding(.trailing, 10).frame(height: 28)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { value in
                    let from = dragFrom ?? height
                    dragFrom = from
                    height = min(560, max(110, from - Double(value.translation.height)))
                }
                .onEnded { _ in dragFrom = nil })
            #if os(macOS)
            .onHover { inside in if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
            #endif
            .accessibilityHint(L("拖动调整调度日志的高度"))
            Divider()
            if rows.isEmpty {
                Text("还没有调度记录").font(.ui(.footnote)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(rows.suffix(limit).reversed()) { row in
                            CenterLogLine(row: row, many: many)
                        }
                        if limit < rows.count {
                            // 滚到这里就再接一批
                            ProgressView().controlSize(.small).frame(maxWidth: .infinity).frame(height: 26)
                                .onAppear { limit = min(rows.count, limit + Self.step) }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .frame(height: height)
        .background(BrowserChrome.field.opacity(0.35))
    }

    static func icon(_ event: String) -> String {
        switch event {
        case "open", "boot", "ready", "adopt": "play.circle"
        case "close": "stop.circle"
        case "queue": "hourglass"
        case "ask": "hand.raised"
        case "takeover": "hand.tap"
        case "handback", "reuse", "borrow", "release": "arrow.uturn.backward.circle"
        case "boot_failed": "exclamationmark.triangle"
        default: "circle"
        }
    }

    static func strong(_ event: String) -> Bool { ["queue", "ask", "takeover", "boot_failed"].contains(event) }
}

#if os(macOS)
/// 点了一项弹出的窗口（12-11）：就像把原来的浏览器 / 模拟器窗口弹了出来——只有画面本身，打开就由你操作：
/// 鼠标点、拖、滚轮和键盘直接作用在画面上，不另设输入框；浏览器多一条地址栏（后退 / 前进 / 刷新 / 网址），模拟器只有屏幕。
/// 关窗口 = 把控制交还给 agent，浏览器、模拟器照常开着（真要关掉在调度中心那一项上点关闭）
struct CenterViewerPage: KLView {
    @EnvModel private var model
    let id: String
    let close: () -> Void
    @State private var store = CenterStore.shared
    @State private var token = UUID()
    /// 这一项没了（被回收、关掉）以后还留着最后的样子，写明已经关闭
    @State private var last: CenterItem?
    @State private var url = ""
    @State private var focusTick = 0
    @FocusState private var editingURL: Bool

    var klBody: some View {
        let item = store.item(id)
        VStack(spacing: 0) {
            if let item {
                if item.device == nil { addressBar(item) ; Divider() }
                if let ask = item.ask { note("hand.raised.fill", L("Agent 请你接管") + (ask.isEmpty ? "" : "：" + ask)) }
                if !item.touch { note("eye", L("这里只能观看这台模拟器的画面，不能点按。")) }
                screen(item)
            } else if store.loaded {
                VStack(spacing: 10) {
                    Image(systemName: "stop.circle").font(.app(size: 30)).foregroundStyle(.secondary)
                    Text(last?.device != nil ? L("这台模拟器已经关闭") : L("这个浏览器已经关闭")).font(.ui(.headline))
                    Button(L("关闭窗口"), action: close).kiteButton()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(BrowserChrome.shell)
        .task {
            store.start(model)
            model.browsers.watch(id, token: token, level: "full")
            await model.browsers.takeOver(id)   // 打开就是由你操作
        }
        .onDisappear {
            store.stop()
            model.browsers.unwatch(id, token: token)
            Task { await model.browsers.handBack(id) }   // 关窗口 = 交还，不关浏览器 / 模拟器
        }
        .task(id: item) { if let item { last = item } }
    }

    private func currentURL(_ item: CenterItem) -> String { model.browsers.frames[id]?.url.isEmpty == false ? model.browsers.frames[id]!.url : item.url }

    // 浏览器的地址栏：后退 / 前进 / 刷新 + 网址（改了回车就去）
    private func addressBar(_ item: CenterItem) -> some View {
        let now = currentURL(item)
        return HStack(spacing: 2) {
            navButton("chevron.left", L("后退")) { model.browsers.input(id, ["type": "nav", "action": "back"]) }
            navButton("chevron.right", L("前进")) { model.browsers.input(id, ["type": "nav", "action": "forward"]) }
            navButton("arrow.clockwise", L("刷新")) { model.browsers.input(id, ["type": "nav", "action": "reload"]) }
            HStack(spacing: 6) {
                Image(systemName: now.hasPrefix("https://") ? "lock.fill" : "globe").font(.app(size: 10)).foregroundStyle(.secondary)
                TextField(L("输入网址"), text: $url)
                    .textFieldStyle(.plain).font(.ui(.footnote))
                    .focused($editingURL)
                    .onSubmit {
                        if !url.isEmpty { model.browsers.input(id, ["type": "nav", "action": "goto", "url": url]) }
                        editingURL = false
                        focusTick += 1   // 键盘回到画面上
                    }
            }
            .padding(.horizontal, 10).frame(height: 26).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 8).fill(BrowserChrome.field))
            .overlay(RoundedRectangle(cornerRadius: 8).hairlineBorder(BrowserChrome.edge.opacity(0.7)))
            .padding(.leading, 6)
        }
        .padding(.horizontal, 8).frame(height: 38)
        .task(id: now) { if !editingURL { url = now } }
        .klOnChange(of: editingURL) { _, editing in if !editing { url = now } }
    }

    private func navButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.app(size: 13, weight: .medium)).frame(width: 28, height: 28).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    private func note(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(Theme.claude)
            Text(text).font(.ui(.caption)).lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Theme.claude.opacity(0.08))
    }

    // 画面铺满窗口（按比例）；鼠标、键盘直接送进去
    private func screen(_ item: CenterItem) -> some View {
        GeometryReader { geo in
            ZStack {
                item.device != nil ? Color.black : BrowserChrome.canvas
                if let frame = model.browsers.frames[id] {
                    let fit = BrowserViewer.fitted(frame.image.size, in: geo.size).size
                    Image(platform: frame.image).resizable()
                        .frame(width: fit.width, height: fit.height)
                        .overlay {
                            if item.touch {
                                CenterInputLayer(device: item.device != nil, focusTick: focusTick) { body in
                                    model.browsers.input(id, body)
                                }
                            }
                        }
                } else {
                    VStack(spacing: 8) {
                        ProgressView()
                        Text(item.state == "booting" ? L("正在开机…") : L("正在连接画面…")).font(.ui(.footnote)).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

/// 画面上的输入层：鼠标点、拖、滚轮，键盘打字（走系统输入法，中文也能输入）和常用键，直接送进浏览器 / 模拟器
private struct CenterInputLayer: NSViewRepresentable {
    let device: Bool
    let focusTick: Int
    let send: ([String: Any]) -> Void

    func makeNSView(context: Context) -> CenterInputView {
        let view = CenterInputView()
        view.device = device
        view.send = send
        return view
    }

    func updateNSView(_ view: CenterInputView, context: Context) {
        view.device = device
        view.send = send
        if view.focusTick != focusTick {
            view.focusTick = focusTick
            DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        }
    }
}

final class CenterInputView: NSView, NSTextInputClient {
    var send: (([String: Any]) -> Void)?
    var device = false
    var focusTick = 0
    private var downAt: CGPoint?
    private var dragging = false
    private var lastMove = Date.distantPast
    private var wheel = CGSize.zero
    private var wheelAt = CGPoint.zero
    private var wheelPending = false
    private var marked = ""
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in self?.window?.makeFirstResponder(self) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    /// 画面上的位置 → 0～1 的比例
    private func place(_ point: CGPoint) -> [String: Any] {
        guard bounds.width > 0, bounds.height > 0 else { return ["x": 0, "y": 0] }
        return ["x": Double(min(1, max(0, point.x / bounds.width))), "y": Double(min(1, max(0, point.y / bounds.height)))]
    }

    private func emit(_ type: String, _ point: CGPoint, _ more: [String: Any] = [:]) {
        var body = place(point)
        body["type"] = type
        for (key, value) in more { body[key] = value }
        send?(body)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        downAt = convert(event.locationInWindow, from: nil)
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = downAt else { return }
        let point = convert(event.locationInWindow, from: nil)
        if !dragging, hypot(point.x - start.x, point.y - start.y) > 4 {
            dragging = true
            emit("down", start)
        }
        // 移动最多每秒 30 次（拖滑块够顺，又不把连接灌满）
        if dragging, Date().timeIntervalSince(lastMove) > 0.033 {
            lastMove = Date()
            emit("move", point, ["pressed": true])
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard downAt != nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        if dragging { emit("up", point) } else { emit("click", point, ["count": max(1, event.clickCount)]) }
        downAt = nil
        dragging = false
    }

    /// 鼠标悬停（只有浏览器有悬停效果）
    override func mouseMoved(with event: NSEvent) {
        guard !device, Date().timeIntervalSince(lastMove) > 0.06 else { return }
        lastMove = Date()
        emit("move", convert(event.locationInWindow, from: nil))
    }

    /// 滚轮 / 触控板：攒一小段再发（浏览器 30 毫秒；模拟器每次是一次滑动，攒 180 毫秒）
    override func scrollWheel(with event: NSEvent) {
        let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 16
        wheel.width -= event.scrollingDeltaX * scale
        wheel.height -= event.scrollingDeltaY * scale
        wheelAt = convert(event.locationInWindow, from: nil)
        guard !wheelPending else { return }
        wheelPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + (device ? 0.18 : 0.03)) { [weak self] in
            guard let self else { return }
            self.wheelPending = false
            let delta = self.wheel
            self.wheel = .zero
            if abs(delta.width) >= 1 || abs(delta.height) >= 1 {
                self.emit("wheel", self.wheelAt, ["dx": Double(delta.width), "dy": Double(delta.height)])
            }
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "v":
                // 粘贴：把剪贴板里的文字送进去
                if let text = NSPasteboard.general.string(forType: .string), !text.isEmpty { send?(["type": "text", "text": text]) }
            case "r": send?(["type": "nav", "action": "reload"])
            case "h" where device && event.modifierFlags.contains(.shift): send?(["type": "nav", "action": "reload"])   // 模拟器：回主屏幕
            case "[": send?(["type": "nav", "action": "back"])
            case "]": send?(["type": "nav", "action": "forward"])
            case "w": window?.performClose(nil)
            default: super.keyDown(with: event)
            }
            return
        }
        interpretKeyEvents([event])   // 走输入法：打出来的字进 insertText，功能键进 doCommand
    }

    private func key(_ name: String, shift: Bool = false) {
        var body: [String: Any] = ["type": "key", "key": name]
        if shift { body["modifiers"] = 8 }
        send?(body)
    }

    override func doCommand(by selector: Selector) {
        switch selector {
        case #selector(insertNewline(_:)), #selector(insertLineBreak(_:)): key("Enter")
        case #selector(deleteBackward(_:)): key("Backspace")
        case #selector(deleteForward(_:)): key("Delete")
        case #selector(insertTab(_:)): key("Tab")
        case #selector(insertBacktab(_:)): key("Tab", shift: true)
        case #selector(cancelOperation(_:)): key("Escape")
        case #selector(moveLeft(_:)): key("ArrowLeft")
        case #selector(moveRight(_:)): key("ArrowRight")
        case #selector(moveUp(_:)): key("ArrowUp")
        case #selector(moveDown(_:)): key("ArrowDown")
        case #selector(scrollPageUp(_:)), #selector(pageUp(_:)): key("PageUp")
        case #selector(scrollPageDown(_:)), #selector(pageDown(_:)): key("PageDown")
        case #selector(moveToBeginningOfLine(_:)), #selector(scrollToBeginningOfDocument(_:)): key("Home")
        case #selector(moveToEndOfLine(_:)), #selector(scrollToEndOfDocument(_:)): key("End")
        default: break
        }
    }

    // MARK: NSTextInputClient（只为接住输入法：拼音还没选字时不送，选定了整段送过去）
    func insertText(_ string: Any, replacementRange: NSRange) {
        marked = ""
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        if !text.isEmpty { send?(["type": "text", "text": text]) }
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        marked = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
    }

    func unmarkText() { marked = "" }
    func selectedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }
    func markedRange() -> NSRange { marked.isEmpty ? NSRange(location: NSNotFound, length: 0) : NSRange(location: 0, length: (marked as NSString).length) }
    func hasMarkedText() -> Bool { !marked.isEmpty }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func characterIndex(for point: NSPoint) -> Int { NSNotFound }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        // 输入法的候选框放在画面左下角
        guard let window else { return .zero }
        return window.convertToScreen(convert(NSRect(x: 12, y: bounds.height - 24, width: 1, height: 16), to: nil))
    }
}
#endif

#if KITELINE_MAC
/// 调度中心窗口的内容（Mac 的 CenterWindow 放这个）。open：点了某一项，弹出放大的窗口；openSession：主窗口打开那个会话
public struct TarsCenterView: KLView {
    let titlebar: CGFloat
    let open: (TarsCenterTarget) -> Void
    let openSession: (String) -> Void
    public init(titlebar: CGFloat = 0, open: @escaping (TarsCenterTarget) -> Void, openSession: @escaping (String) -> Void) {
        self.titlebar = titlebar
        self.open = open
        self.openSession = openSession
    }

    public var klBody: some View {
        if let model = KitelineKit.model {
            CenterPage(titlebar: titlebar, open: { open(KitelineKit.centerTarget($0)) }, openSession: openSession)
                .font(.ui(.body))
                .tint(Theme.claude)
                .environment(\.appModelSlot, model)
        }
    }
}

/// 放大的窗口的内容
public struct TarsCenterViewer: KLView {
    let id: String
    let close: () -> Void
    public init(id: String, close: @escaping () -> Void) {
        self.id = id
        self.close = close
    }

    public var klBody: some View {
        if let model = KitelineKit.model {
            CenterViewerPage(id: id, close: close)
                .font(.ui(.body))
                .tint(Theme.claude)
                .environment(\.appModelSlot, model)
        }
    }
}

/// 调度中心里点开的那一项（给 Mac 决定弹哪种窗口）
public struct TarsCenterTarget {
    public let id: String
    public let title: String
    /// nil = 浏览器；ios / android = 模拟器
    public let device: String?
    /// 模拟器的设备号（iOS 是 UDID）
    public let deviceID: String?
    /// 在正在用的这台电脑上
    public let local: Bool
}

extension KitelineKit {
    static func centerTarget(_ item: CenterItem) -> TarsCenterTarget {
        TarsCenterTarget(id: item.id, title: item.title.isEmpty ? L("浏览器") : item.title, device: item.device, deviceID: item.deviceID,
                         local: CenterStore.shared.computers.first { $0.id == item.computerId }?.local ?? false)
    }

    /// 自测截图用：切到浏览器（0）/ 模拟器（1）页签
    public static func centerTab(_ index: Int) { CenterStore.shared.tab = index }
    /// 自测用：只看第几台电脑（-1 = 全部）
    /// 自测用：展开底部的调度日志（false = 收起）
    public static func centerLog(_ shown: Bool) { CenterStore.shared.showLog = shown }
    public static func centerOnly(_ index: Int) {
        let store = CenterStore.shared
        store.only = store.computers.indices.contains(index) ? store.computers[index].id : nil
    }
    /// 自测用：关掉第几项（同点那一项的关闭再确认）
    public static func centerClose(_ index: Int) {
        let store = CenterStore.shared
        let items = store.tab == 4 ? store.browsers + store.devices : (store.tab == 0 ? store.browsers : store.devices)
        guard items.indices.contains(index), let model else { return }
        Task { await store.close(items[index], model) }
    }
    /// 自测截图用：第几项的编号（放大它）
    public static func centerItem(_ index: Int) -> TarsCenterTarget? {
        let store = CenterStore.shared
        let items = store.tab == 4 ? store.browsers + store.devices : (store.tab == 0 ? store.browsers : store.devices)
        return items.indices.contains(index) ? centerTarget(items[index]) : nil
    }
    /// 自测用：按名字找（标题里含这几个字的第一项），免得按序号点到别人的设备
    public static func centerItem(named name: String) -> TarsCenterTarget? {
        let store = CenterStore.shared
        return (store.tab == 4 ? store.browsers + store.devices : (store.tab == 0 ? store.browsers : store.devices)).first { $0.title.contains(name) }.map { centerTarget($0) }
    }
}
#endif
