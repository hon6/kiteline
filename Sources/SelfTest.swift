import AppKit
import SwiftUI
import KitelineKit
import Foundation
import WebKit

/// 自检工具：离屏渲染界面为 PNG，并可选地走一遍真实的提醒链路。
///
/// 为什么需要它：开发环境的进程拿不到屏幕录制权限，无法截图；而界面正确性
/// 又必须验证。这里把 NSView 直接渲染成图片，既能在本机核对，也能给用户看。
enum SelfTest {

    // MARK: - 合成会话

    /// 造出跨来源的演示数据：本机两个 + 远端一台，用来核对来源标识与排序
    static func fakeRecords() -> [SessionRecord] {
        let localConfig = SourceConfig.local()
        let sshConfig = SourceConfig.ssh(host: "dev-vm", name: "虚拟机")
        return fakeSessions().enumerated().map { index, snapshot in
            let isLocal = index == 3   // 最后一个当本机，其余当远端
            let config = isLocal ? localConfig : sshConfig
            return SessionRecord(sourceId: config.id,
                                 sourceName: config.displayName,
                                 kind: config.kind,
                                 snapshot: snapshot)
        }
    }

    static func fakeSessions() -> [SessionSnapshot] {
        func make(_ dict: [String: Any]) -> SessionSnapshot {
            let data = try! JSONSerialization.data(withJSONObject: dict)
            return try! JSONDecoder().decode(SessionSnapshot.self, from: data)
        }
        return [
            make([
                "pid": 84980, "sessionId": "aaaa-1111", "name": "admin-72", "title": "订单导出功能",
                "entrypoint": "claude-vscode",
                "cwd": "/home/demo/projects/admin",
                "cwdShort": "~/projects/admin",
                "status": "waiting", "waitingFor": "等待你确认：Bash",
                "activity": "waiting",
                "reason": "等待你确认：Bash",
                "pendingTool": "Bash", "pendingId": "tool_B",
                "message": "我准备重建索引并重启服务，这条命令会修改线上数据。",
                "messageUuid": "msg-1", "version": "2.1.301",
                "startedAt": 1_792_163_612_757.0, "statusUpdatedAt": nowMinus(35),
                "transcriptPath": "/home/demo/.claude/projects/-home-demo-projects-admin/aaaa.jsonl",
            ]),
            make([
                "pid": 2941125, "sessionId": "bbbb-2222", "name": "shop-app-ce", "title": "首页卡片间距",
                "entrypoint": "claude-vscode", "activityText": "Bash: npm test -- --watch=false",
                "cwd": "/home/demo/projects/shop-app",
                "cwdShort": "~/projects/shop-app",
                "status": "busy", "activity": "busy",
                "reason": "正在跑 pnpm build，已持续 1 分 12 秒",
                "message": nil, "messageUuid": nil, "version": "2.1.296",
                "startedAt": 1_792_163_612_757.0, "statusUpdatedAt": nowMinus(72),
                "transcriptPath": "/home/demo/.claude/projects/-home-demo-projects-shop-app/bbbb.jsonl",
            ]),
            make([
                "pid": 2917660, "sessionId": "cccc-3333", "name": "shop-app-be", "title": "会员等级调整",
                "entrypoint": "claude-vscode",
                "cwd": "/home/demo/projects/shop-app",
                "cwdShort": "~/projects/shop-app",
                "status": "idle", "activity": "idle",
                "reason": "构建通过，可以发布了。",
                "message": "**实测效果**：会员等级规则已经改好，单元测试全部通过，代码已提交，main 也已推送。\n截图已发到你手机，确认没问题就可以发布了。",
                "messageUuid": "msg-3", "version": "2.1.296",
                "startedAt": 1_792_163_612_757.0, "statusUpdatedAt": nowMinus(240),
                "transcriptPath": "/home/demo/.claude/projects/-home-demo-projects-shop-app/cccc.jsonl",
            ]),
            make([
                "pid": 3001, "sessionId": "dddd-4444", "name": "tars-7", "title": "Kiteline 桌面客户端",
                "entrypoint": "claude-vscode",
                "cwd": "/Users/demo/Projects/tars", "cwdShort": "~/Projects/tars",
                "status": "idle", "activity": "idle",
                "message": "菜单栏面板和设置窗口都换成了液态玻璃风格，截图已发到你手机。",
                "messageUuid": "msg-4", "version": "2.1.301",
                "startedAt": 1_792_163_612_757.0, "statusUpdatedAt": nowMinus(3600 * 20),
                "transcriptPath": "/Users/demo/.claude/projects/x/dddd.jsonl",
            ]),
        ]
    }

    private static func nowMinus(_ seconds: Double) -> Double {
        (Date().timeIntervalSince1970 - seconds) * 1000
    }

    /// 今日动态的样例数据（和 watcher digest + Digest.collect 合并后的结构一致）
    static func fakeDigest() -> [String: Any] {
        let now = Date().timeIntervalSince1970 * 1000
        let records = fakeRecords()
        func session(_ index: Int, _ title: String, _ cwd: String, prompts: Int, files: [(String, Int)], tests: (Int, Int, Int),
                     tokens: Int, note: String, shots: Int, hoursAgo: Double, span: Double) -> [String: Any] {
            let record = records[index % records.count]
            var item: [String: Any] = [
                "sessionId": record.snapshot.sessionId, "sourceId": record.sourceId, "sourceName": record.sourceName,
                "title": title, "cwd": cwd, "prompts": prompts, "replies": prompts * 3, "requests": prompts * 9,
                "outputTokens": tokens, "fileCount": files.count, "images": shots,
                "files": files.map { ["path": $0.0, "edits": $0.1] },
                "conclusions": [["ts": now - hoursAgo * 3_600_000, "text": note]],
                "shots": (0..<shots).map { ["ref": "o\($0 * 100).0", "caption": "截图 \($0 + 1)", "ts": now] },
                "tests": ["runs": tests.0, "passed": tests.1, "failed": tests.2,
                          "last": tests.0 > 0 ? [["command": "npx vitest run", "description": "跑一遍单元测试",
                                                   "ok": tests.2 == 0, "passed": 12, "failed": tests.2 > 0 ? 1 : 0]] : []],
                "firstAt": now - (hoursAgo + span) * 3_600_000, "lastAt": now - hoursAgo * 3_600_000,
            ]
            if index < 2 { item["key"] = record.key; item["activity"] = record.snapshot.act.rawValue }
            return item
        }
        let sessions = [
            session(0, "首页卡片间距", "/Users/demo/projects/shop-app", prompts: 23,
                    files: [("src/styles/home.css", 3), ("src/components/Card.vue", 2), ("src/pages/index.vue", 1), ("tests/home.test.js", 1), ("README.md", 1), ("src/utils/size.js", 1)],
                    tests: (4, 3, 1), tokens: 186_000,
                    note: "首页卡片间距已经从 **4px 改成 16px**，圆角统一 12px。单元测试 12 项全部通过，截图已发到手机。", shots: 2, hoursAgo: 0.2, span: 3.5),
            session(1, "订单导出 Excel", "/Users/demo/projects/admin", prompts: 11,
                    files: [("server/api/orders/export.ts", 4), ("web/src/views/orders/List.vue", 2)],
                    tests: (2, 2, 0), tokens: 94_000,
                    note: "导出接口做好了：按当前筛选条件流式生成 xlsx，5 万行以上改为后台任务，完成后站内通知。", shots: 1, hoursAgo: 1.4, span: 2),
            session(2, "登录方案调研", "/Users/demo/projects/shop-app", prompts: 4, files: [], tests: (0, 0, 0), tokens: 12_000,
                    note: "对比了手机验证码、微信一键登录、账号密码三种方案，建议先上手机验证码。", shots: 0, hoursAgo: 5, span: 0.5),
        ]
        return ["ok": true, "since": now - 10 * 3_600_000, "until": 0, "generatedAt": now,
                "sessions": sessions, "totals": Digest.totals(sessions), "errors": []]
    }

    /// 额度样例（结构同 Limits.collect）：两台电脑，一台 Claude Code + Codex，一台 Claude Code 快用完
    static func fakeLimits(fable: Bool = false) -> [String: Any] {
        let now = Date().timeIntervalSince1970 * 1000
        func window(_ kind: String, _ percent: Double, _ hours: Double) -> [String: Any] {
            ["kind": kind, "percent": percent, "resetsAt": now + hours * 3_600_000]
        }
        return ["ok": true, "generatedAt": now, "devices": [
            ["sourceId": "local", "name": "本机", "local": true, "agents": [
                ["agent": "claude-code", "at": now - 180_000, "windows": [window("five_hour", 42, 2.5), window("seven_day", 68, 20)]],
                ["agent": "codex", "at": now - 1_500_000, "plan": "plus", "windows": [window("five_hour", 18, 3.5), window("seven_day", 35, 90)]],
                ["agent": "deepseek-harness", "at": now - 300_000, "windows": [Any](), "balances": [
                    ["currency": "CNY", "amount": "18.5200", "kind": "main"], ["currency": "CNY", "amount": "5", "kind": "bonus"]]],
            ]],
            ["sourceId": "vm", "name": "虚拟机", "local": false, "agents": [
                // fable：账号取消了 5 小时限额、只剩「本周」和 Fable 单算的周额度（同一时刻重置）
                ["agent": "claude-code", "at": now - 60_000, "plan": fable ? "max" : "",
                 "windows": fable ? [window("seven_day", 33, 66), window("seven_day_overage_included", 82, 66)]
                    : [window("five_hour", 86, 1), window("seven_day", 57, 130)]],
            ]],
        ]]
    }

    /// 用量报表样例（结构同 UsageReport.collect）
    static func fakeUsage() -> [String: Any] {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let costs: [Double] = [18.2, 42.5, 0, 25.7, 98.8, 61.3, 115.7]
        let days: [[String: Any]] = costs.enumerated().map { index, cost in
            let date = Date().addingTimeInterval(Double(index - 6) * 86400)
            return ["day": formatter.string(from: date), "cost": cost, "estimated": index == 6 ? 87.8 : 0,
                    "requests": cost * 12, "output": cost * 11000, "cacheRead": cost * 2_700_000, "input": 0, "cacheWrite": cost * 30000]
        }
        let total = costs.reduce(0, +)
        return [
            "ok": true, "days": days, "range": 7,
            "totals": ["cost": total, "estimated": 87.8, "requests": total * 12, "output": total * 11000,
                       "cacheRead": total * 2_700_000, "cacheWrite": total * 30000, "input": 6000],
            "models": [["model": "claude-opus-5-5", "cost": total - 4.2, "requests": total * 11, "output": total * 10500, "cacheRead": total * 2_600_000],
                       ["model": "claude-haiku-5-5", "cost": 4.2, "requests": 120, "output": 18000, "cacheRead": 900_000]],
            "projects": [["name": "ccpulse", "cwd": "/home/demo/projects/ccpulse", "sourceName": "虚拟机", "cost": 214.6, "requests": 2400, "output": 2_300_000, "cacheRead": 560_000_000],
                         ["name": "admin", "cwd": "/home/demo/projects/admin", "sourceName": "开发机", "cost": 98.3, "requests": 1100, "output": 900_000, "cacheRead": 210_000_000],
                         ["name": "blog", "cwd": "/home/demo/blog", "sourceName": "虚拟机", "cost": 49.3, "requests": 520, "output": 260_000, "cacheRead": 90_000_000]],
            "sources": [["name": "虚拟机", "cost": 263.9, "requests": 2920], ["name": "开发机", "cost": 98.3, "requests": 1100]],
            "errors": [], "unpriced": [],
        ]
    }

    // MARK: - 离屏渲染

    /// 把界面渲染成 PNG（开发环境拿不到屏幕录制权限，用这个核对界面）。
    /// what：menubar / main / general / phone / sources / permissions / about
    static func render(_ what: String, to path: String, dark: Bool) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        // 截图用的外观：TARS_LOOK=主题,字体,字号（如 ocean,serif,xl）；用单独一份偏好，不动正式 App 的
        if let spec = ProcessInfo.processInfo.environment["TARS_LOOK"], let scratch = UserDefaults(suiteName: "com.mrhong.tars.render") {
            let parts = spec.split(separator: ",").map(String.init)
            // 主题写成 #RRGGBB 就是自定义颜色
            if let first = parts.first, first.hasPrefix("#") {
                scratch.set("custom", forKey: "lookTheme")
                scratch.set(String(first.dropFirst()), forKey: "lookCustom")
            } else {
                scratch.set(parts.first ?? "classic", forKey: "lookTheme")
            }
            scratch.set(parts.count > 1 ? parts[1] : "system", forKey: "lookFont")
            scratch.set(parts.count > 2 ? parts[2] : "l", forKey: "lookSize")
            Look.shared.use(scratch)
        }
        if what == "bridgealert" {
            // 设置里关后台送达插件前弹的确认框（系统提示框，不是 SwiftUI 视图）：排好版后把它的窗口内容画出来
            let alert = SettingsBridgeWarning.alert()
            alert.layout()
            let view = alert.window.contentView!
            alert.window.appearance = app.appearance
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            print("已渲染 \(what) → \(path) (\(Int(view.bounds.width))×\(Int(view.bounds.height)))")
            return
        }
        let state = AppState.shared
        let localConfig = SourceConfig.local()
        let sshConfig = SourceConfig.ssh(host: "dev-vm", name: "虚拟机")
        state.store.applySourceConfigs([localConfig, sshConfig])
        state.store.apply(sourceConfig: localConfig, state: .live(host: "本机", watcher: AppVersion.watcherScriptVersion, sessionCount: 1))
        state.store.apply(sourceConfig: sshConfig, state: .live(host: "dev-vm", watcher: AppVersion.watcherScriptVersion, sessionCount: 3))
        state.store.injectForSelfTest(fakeRecords())
        KitelineModel.shared.refresh()
        // TARS_RENDER_MARK：按标题标记几个会话（逗号隔开，看星星、「标记」一组的样子；要配隔离的配置目录）
        if AppConfig.isolated, let titles = ProcessInfo.processInfo.environment["TARS_RENDER_MARK"] {
            for title in titles.split(separator: ",").reversed() {
                if let key = KitelineModel.shared.sessions.first(where: { $0.title == String(title) })?.id { state.setMarked(key, true) }
            }
        }

        let root: AnyView
        switch what {
        case "menubar": root = AnyView(MenuBarPanel(openMain: { _ in }, close: {}))
        case "general": root = AnyView(GeneralPane())
        case "phrases": root = AnyView(PhrasesPane())
        case "audit": root = AnyView(AuditPane())
        case "devices": root = AnyView(DevicesPane())
        case "watch": root = AnyView(WatchPane().background(Color(nsColor: .windowBackgroundColor)))
        case "schedules": root = AnyView(SchedulesPane())
        case "newtask":
            // 新任务面板：TARS_RENDER_IMAGES 逗号隔开的图片路径（预先附上），TARS_RENDER_SERVER 连上才有「听写」
            let env = ProcessInfo.processInfo.environment
            let server = env["TARS_RENDER_SERVER"].flatMap(URL.init(string:)) ?? URL(string: "http://127.0.0.1:9")!
            MainActor.assumeIsolated { KitelineKit.connect(baseURL: server, token: env["TARS_RENDER_TOKEN"] ?? "") }
            let images = (env["TARS_RENDER_IMAGES"] ?? "").split(separator: ",").compactMap { FileManager.default.contents(atPath: String($0)) }
            // TARS_RENDER_LINK：当作点了这条提示词链接（同 AppDelegate 收到 kiteline://new#…）
            if let raw = env["TARS_RENDER_LINK"], let url = URL(string: raw), let link = PromptLink.parse(url) { KitelineModel.shared.newTaskLink = link }
            // TARS_RENDER_TIMING：打开时选中的时机（daily / weekdays / hourly / once），截定时任务那一行用
            if let timing = env["TARS_RENDER_TIMING"] { NewTaskSheet.initialTiming = timing }
            // TARS_RENDER_LAUNCH：那台电脑的 Agent 列表（watcher launchable 的 JSON）；TARS_RENDER_AGENT：预选哪家（看「无法新建」的说明）
            if let raw = env["TARS_RENDER_LAUNCH"]?.data(using: .utf8),
               let reply = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] { Hosted.selfTestReply = reply }
            if let agent = env["TARS_RENDER_AGENT"] { NewTaskSheet.initialAgent = agent }
            root = AnyView(NewTaskSheet(attach: images.compactMap { TarsTaskImage.make($0) }).background(Color(nsColor: .windowBackgroundColor)))
        case "limitspanel":
            // 状态栏的悬浮额度面板（内容）：TARS_RENDER_FABLE=1 带一条 Fable 单算的周额度；TARS_RENDER_EMPTY=1 还没有读数
            let env = ProcessInfo.processInfo.environment
            let limits: [String: Any] = env["TARS_RENDER_EMPTY"] != nil ? ["devices": [Any]()] : fakeLimits(fable: env["TARS_RENDER_FABLE"] != nil)
            let data = try? JSONSerialization.data(withJSONObject: limits)
            root = AnyView(TarsLimitsPanel(json: data, tokens: L("%@ token", "577.9M"), detail: L("%@ · %@ 输出 · %@ 次", "$83.84", "1.3M", "356"))
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(20).background(Color(nsColor: .windowBackgroundColor)))
        case "usage":
            Limits.inject(fakeLimits())
            UsageReportModel.shared.inject(fakeUsage())
            root = AnyView(UsageReportView().frame(width: 880, height: 1100).background(Color(nsColor: .windowBackgroundColor)))
        case "skeleton":
            // 骨架屏自测：TARS_RENDER_SKELETON=history|today|usage|usageStats|projects|todos|favorites|files|changes|code|text|form|messages|cards|list
            let styles: [String: SkeletonStyle] = [
                "history": .history, "today": .today, "usage": .usage, "usageStats": .usageStats, "projects": .projects(), "todos": .todos(),
                "favorites": .favorites(), "files": .files(), "changes": .changes(), "code": .code(), "text": .text(15), "form": .form(),
                "messages": .messages(), "cards": .cards(), "list": .list(),
            ]
            let style = styles[ProcessInfo.processInfo.environment["TARS_RENDER_SKELETON"] ?? ""] ?? .list()
            root = AnyView(SkeletonPage(style: style).frame(width: 820, height: 760).background(Color(nsColor: .windowBackgroundColor)))
        case "history":
            let now = Date().timeIntervalSince1970 * 1000
            let samples: [[String: Any]] = [
                ["key": "local#a1", "sessionId": "a1", "sourceId": "local", "sourceName": "本机", "cwd": "/Users/demo/projects/shop-app",
                 "title": "首页卡片间距", "firstPrompt": "首页的卡片间距不对，你看下截图", "lastActive": now - 600_000, "live": true],
                ["key": "vm#b2", "sessionId": "b2", "sourceId": "vm", "sourceName": "虚拟机", "cwd": "/home/demo/projects/admin",
                 "title": "订单导出 Excel", "firstPrompt": "加一个订单导出 Excel 的功能，先出个方案", "lastActive": now - 5_400_000, "live": false],
                ["key": "local#c3", "sessionId": "c3", "sourceId": "local", "sourceName": "本机", "cwd": "/Users/demo/projects/shop-app",
                 "title": "登录页按钮改版", "firstPrompt": "登录页的按钮太小了，改大一点", "lastActive": now - 86_400_000 * 1.2, "live": false],
                ["key": "vm#d4", "sessionId": "d4", "sourceId": "vm", "sourceName": "虚拟机", "cwd": "/home/demo/projects/mini-program",
                 "title": "小程序预约推送", "firstPrompt": "小程序预约推送，和服务号推送，我记得有的吧", "lastActive": now - 86_400_000 * 3, "live": false],
            ]
            // TARS_RENDER_HISTORY=loading 画头一回正在读取、=empty 画一个会话都没有
            let state = ProcessInfo.processInfo.environment["TARS_RENDER_HISTORY"]
            if state == "loading" || state == "empty" {
                HistoryModel.shared.inject([], loaded: state == "empty")
            } else
            // TARS_RENDER_QUERY：画搜索结果（按项目名搜到的没有片段，下面写着「项目名称：…」）
            if let query = ProcessInfo.processInfo.environment["TARS_RENDER_QUERY"] {
                var found = samples
                found[0]["match"] = ["project"]
                found[2]["match"] = ["project"]
                found[1]["hits"] = [["id": "1.0", "ts": now - 5_500_000, "t": "user", "snippet": "顺便看下 \(query) 那边的订单接口"]]
                HistoryModel.shared.inject(samples.compactMap(PastItem.init), results: found.compactMap(PastItem.init), query: query)
            } else {
                HistoryModel.shared.inject(samples.compactMap(PastItem.init))
            }
            root = AnyView(HistoryView().frame(width: 820, height: 760).background(Color(nsColor: .windowBackgroundColor)))
        case "projects":
            let now = Date().timeIntervalSince1970 * 1000
            let samples: [[String: Any]] = [
                ["sourceId": "local", "sourceName": "本机", "cwd": "/Users/demo/projects/shop-app", "name": "shop-app", "sessionId": "a1",
                 "lastActive": now - 300_000, "sessions": 24, "today": 3,
                 "git": ["branch": "main", "upstream": "origin/main", "ahead": 2, "behind": 0, "changed": 5, "untracked": 1,
                         "last": ["hash": "3f9c2ab", "subject": "首页卡片改成两列", "ts": now - 3_600_000]]],
                ["sourceId": "vm", "sourceName": "虚拟机", "cwd": "/home/demo/projects/admin", "name": "admin", "sessionId": "b2",
                 "lastActive": now - 5_400_000, "sessions": 41, "today": 1,
                 "git": ["branch": "feat/export", "upstream": "origin/feat/export", "ahead": 0, "behind": 1, "changed": 0, "untracked": 0,
                         "last": ["hash": "b71e004", "subject": "订单导出 Excel：加上筛选条件", "ts": now - 7_200_000]]],
                ["sourceId": "vm", "sourceName": "虚拟机", "cwd": "/home/demo/projects/mini-program", "name": "mini-program", "sessionId": "d4",
                 "lastActive": now - 86_400_000 * 2, "sessions": 9, "today": 0,
                 "git": ["branch": "main", "upstream": "origin/main", "ahead": 0, "behind": 0, "changed": 0, "untracked": 0,
                         "last": ["hash": "0c4d9e1", "subject": "预约推送改用服务号模板消息", "ts": now - 86_400_000 * 2]]],
                ["sourceId": "local", "sourceName": "本机", "cwd": "/Users/demo/notes", "name": "notes", "sessionId": "e5",
                 "lastActive": now - 86_400_000 * 5, "sessions": 3, "today": 0, "title": "整理周报模板"],
            ]
            let items = samples.compactMap(ProjectItem.init)
            let past: [[String: Any]] = [
                ["key": "local#c3", "sessionId": "c3", "sourceId": "local", "sourceName": "本机", "cwd": "/Users/demo/projects/shop-app",
                 "title": "登录页按钮改版", "firstPrompt": "登录页的按钮太小了，改大一点", "lastActive": now - 86_400_000 * 1.2, "live": false],
                ["key": "local#c4", "sessionId": "c4", "sourceId": "local", "sourceName": "本机", "cwd": "/Users/demo/projects/shop-app",
                 "title": "购物车结算页", "firstPrompt": "结算页的优惠券要能叠加", "lastActive": now - 86_400_000 * 2.5, "live": false],
            ]
            // 隐藏了的项目（列表最下面「已隐藏」，展开着看样子）
            let hidden = [["sourceId": "vm", "sourceName": "虚拟机", "cwd": "/home/demo/projects/family-blog", "name": "family-blog"]]
                .compactMap(ProjectItem.init)
            if !PanelCollapse.shared.has("projects.hidden.open") { PanelCollapse.shared.toggle("projects.hidden.open") }
            ProjectsModel.shared.inject(items, cost: [items[0].id: 12.4, items[1].id: 3.85], expanded: items[0].id,
                                        past: [items[0].id: past.compactMap(PastItem.init)], hidden: hidden)
            root = AnyView(ProjectsView().frame(width: 820, height: 760).background(Color(nsColor: .windowBackgroundColor)))
        case "phone": root = AnyView(PhonePane())
        case "sources": root = AnyView(SourcesPane())
        case "addsource":
            // 来源页「添加设备 / Agent」引导：TARS_RENDER_ARG=choose|ssh|peer|agents（默认 choose）
            let step: SourcesGuide.Step = ["ssh": .ssh, "peer": .peer, "agents": .agents][ProcessInfo.processInfo.environment["TARS_RENDER_ARG"] ?? ""] ?? .choose
            SourcesGuide.shared.step = step
            root = AnyView(AddSourceWizard().background(Color(nsColor: .windowBackgroundColor)))
        case "emptyguide":
            // 会话列表空着时的引导：TARS_RENDER_ARG=noagent 当作一个 Agent 都没有
            AgentPresence.shared.pretend(ProcessInfo.processInfo.environment["TARS_RENDER_ARG"] != "noagent")
            root = AnyView(EmptySessionsGuide(model: KitelineModel.shared).frame(width: 300, height: 420)
                .background(Color(nsColor: .windowBackgroundColor)))
        case "permissions": root = AnyView(PermissionsPane())
        case "about": root = AnyView(AboutPane())
        case "licenses":
            // 开源许可窗口；TARS_RENDER_SELECT 选中一个组件（看许可原文）
            root = AnyView(LicensesView(select: ProcessInfo.processInfo.environment["TARS_RENDER_SELECT"])
                .frame(width: 860, height: 640).background(Color(nsColor: .windowBackgroundColor)))
        case "changelog":
            root = AnyView(TarsChangelogView(markdown: ChangelogWindowController.bundledText(), version: AppVersion.app)
                .frame(width: 700, height: Double(ProcessInfo.processInfo.environment["TARS_RENDER_HEIGHT"] ?? "") ?? 1400)
                .background(Color(nsColor: .windowBackgroundColor)))
        case "sidebar":
            Limits.inject(fakeLimits())
            // TARS_RENDER_SELECT：按标题选中一个会话（看选中的样子）
            if let title = ProcessInfo.processInfo.environment["TARS_RENDER_SELECT"] {
                KitelineModel.shared.selection = KitelineModel.shared.sessions.first { $0.title == title }?.id
            }
            // TARS_RENDER_SERVER / TARS_RENDER_TOKEN：连一个测试实例，「按来源」分组时机器名下面有它报的 CPU、内存、网速
            let env = ProcessInfo.processInfo.environment
            if let server = env["TARS_RENDER_SERVER"].flatMap(URL.init(string:)) {
                MainActor.assumeIsolated { KitelineKit.connect(baseURL: server, token: env["TARS_RENDER_TOKEN"] ?? "") }
            }
            // 同主窗口：上面盖一层纸鸢传信、风筝线（会话之间的消息）
            root = AnyView(SidebarView(model: KitelineModel.shared).frame(width: 300, height: 620)
                .background(Color(nsColor: .windowBackgroundColor)))
        case "chat":
            // 原生对话页：连一个正在跑的 Kiteline（测试实例）取数据。TARS_RENDER_SERVER / TARS_RENDER_TOKEN / TARS_RENDER_KEY
            let env = ProcessInfo.processInfo.environment
            if let server = env["TARS_RENDER_SERVER"].flatMap(URL.init(string:)) {
                MainActor.assumeIsolated { KitelineKit.connect(baseURL: server, token: env["TARS_RENDER_TOKEN"] ?? "") }
            }
            root = AnyView(TarsConversationView(key: env["TARS_RENDER_KEY"] ?? "")
                .frame(width: Double(env["TARS_RENDER_WIDTH"] ?? "") ?? 900, height: 820)
                .background(Color(nsColor: .windowBackgroundColor)))
        case "machine", "agentinfo":
            // 设备详情 / Agent 详情面板：连测试实例取数据。TARS_RENDER_SERVER / TARS_RENDER_TOKEN，
            // 设备详情看 TARS_RENDER_SOURCE（来源 id，默认 local），Agent 详情看 TARS_RENDER_KEY（会话 key）
            let env = ProcessInfo.processInfo.environment
            if let server = env["TARS_RENDER_SERVER"].flatMap(URL.init(string:)) {
                MainActor.assumeIsolated { KitelineKit.connect(baseURL: server, token: env["TARS_RENDER_TOKEN"] ?? "") }
            }
            let panel: AnyView = what == "machine" ? AnyView(TarsMachineInfoView(sourceId: env["TARS_RENDER_SOURCE"] ?? "local"))
                                                   : AnyView(TarsAgentInfoView(key: env["TARS_RENDER_KEY"] ?? ""))
            root = AnyView(panel.frame(width: 520, height: Double(env["TARS_RENDER_HEIGHT"] ?? "") ?? 900)
                .background(Color(nsColor: .windowBackgroundColor)))
        case "todos":
            // 待办页：连测试实例取数据（TARS_RENDER_SERVER / TARS_RENDER_TOKEN）。agent 待办的显示方式用 TARS_RENDER_GROUPING /
            // TARS_RENDER_SORTING / TARS_RENDER_SOURCE 指定，存在单独的偏好域里，不动正式版的设置
            let env = ProcessInfo.processInfo.environment
            if let server = env["TARS_RENDER_SERVER"].flatMap(URL.init(string:)) {
                MainActor.assumeIsolated { KitelineKit.connect(baseURL: server, token: env["TARS_RENDER_TOKEN"] ?? "") }
            }
            let prefs = UserDefaults(suiteName: "com.mrhong.tars.render") ?? .standard
            for (name, key) in [("TARS_RENDER_GROUPING", "todosGrouping"), ("TARS_RENDER_SORTING", "todosSorting"), ("TARS_RENDER_SOURCE", "todosSource")] {
                prefs.set(env[name].flatMap { $0.isEmpty ? nil : $0 }, forKey: key)
            }
            root = AnyView(TarsTodosView().defaultAppStorage(prefs)
                .frame(width: Double(env["TARS_RENDER_WIDTH"] ?? "") ?? 560, height: Double(env["TARS_RENDER_HEIGHT"] ?? "") ?? 820)
                .background(Color(nsColor: .windowBackgroundColor)))
        case "todoedit":
            // 「加入待办」面板（从一条消息加）：TARS_RENDER_TEXT 待办内容，TARS_RENDER_IMAGES 逗号隔开的图片路径
            let env = ProcessInfo.processInfo.environment
            let server = env["TARS_RENDER_SERVER"].flatMap(URL.init(string:)) ?? URL(string: "http://127.0.0.1:9")!
            MainActor.assumeIsolated { KitelineKit.connect(baseURL: server, token: env["TARS_RENDER_TOKEN"] ?? "") }
            let images = (env["TARS_RENDER_IMAGES"] ?? "").split(separator: ",").compactMap { FileManager.default.contents(atPath: String($0)) }
            root = AnyView(TarsTodoEditorPreview(text: env["TARS_RENDER_TEXT"] ?? "", source: env["TARS_RENDER_SOURCE"] ?? "iOS 应用 Wi-Fi 断开重连问题",
                                                 images: images)
                .background(Color(nsColor: .windowBackgroundColor)))
        case "today":
            if let report = DigestReport.decode(fakeDigest()) { TodayModel.shared.inject(report) }
            // 离屏渲染时 NSScrollView 不跟随深色外观画背景，这里垫一层窗口底色
            root = AnyView(TodayView().frame(width: 880, height: 1180).background(Color(nsColor: .windowBackgroundColor)))
        default: root = AnyView(MainView().frame(width: 1120, height: 720))
        }
        // 和真窗口一样：设置页、菜单栏面板的按钮包一层 LookButtonStyle，主窗口不包（工具栏）
        let hosting = NSHostingView(rootView: root.tarsLook(wrapButtons: what != "main" && what != "todoedit"))
        hosting.appearance = app.appearance
        let size = hosting.fittingSize
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: max(size.width, 200), height: max(size.height, 200)),
                              styleMask: what == "main" ? [.titled, .fullSizeContentView] : [.borderless],
                              backing: .buffered, defer: false)
        window.appearance = app.appearance
        window.backgroundColor = .windowBackgroundColor
        window.contentView = hosting
        if ProcessInfo.processInfo.environment["TARS_RENDER_ONSCREEN"] != nil {
            // 系统列表只给屏幕上的窗口排行：放进屏幕里，但全透明、鼠标穿透（用户看不见、也点不到）
            window.alphaValue = 0
            window.ignoresMouseEvents = true
            window.setFrameOrigin(NSPoint(x: 60, y: 60))
        }
        window.orderFrontRegardless()
        // 对话页要等它连上、拉完历史
        RunLoop.current.run(until: Date().addingTimeInterval(what == "chat" || ProcessInfo.processInfo.environment["TARS_RENDER_SERVER"] != nil ? 5 : 1.5))
        let view = window.contentView!
        view.layoutSubtreeIfNeeded()
        // 固定按 2 倍出图（接的是非视网膜显示器时系统会按 1 倍画，和别的截图对不上）
        let bounds = view.bounds
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2), pixelsHigh: Int(bounds.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = bounds.size
        view.cacheDisplay(in: bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: path))
        print("已渲染 \(what) → \(path) (\(Int(view.bounds.width))×\(Int(view.bounds.height)))")
    }

    // MARK: - 提醒链路自检

    /// 按真实时间线灌入事件：首次基线 → 转为等待确认 → 出结论。
    /// 用来验证去重、冷却和系统通知是否真的弹出。
    static func runNotificationDrill() {
        let state = AppState.shared
        state.onStoreUpdate = { store in
            Log.write("[drill] \(store.summaryLine) / 等待 \(store.badgeCount)")
        }
        NotificationCenterBridge.shared.bootstrap()

        // 第 1 步：基线（不应提醒）
        state.store.injectForSelfTest(fakeRecords().filter { $0.snapshot.act == .busy })
        Log.write("[drill] 基线已建立（应当没有提醒）")

        // 第 2 步：转成「等你确认」
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            let records = fakeRecords()
            state.store.injectForSelfTest(records.filter { $0.snapshot.act != .idle })
            Log.write("[drill] 注入 waiting（应弹出一条「需要你确认」）")
        }

        // 第 3 步：转成「出结论」
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            state.store.injectForSelfTest(fakeRecords().filter { $0.snapshot.act == .idle })
            Log.write("[drill] 注入 idle+结论（应弹出一条「有结论了」）")
        }
    }
}

// MARK: - 测试实例按脚本截主窗口

extension SelfTest {
    /// 测试实例（CCPULSE_DRY_RUN / 另指定配置目录）里按 TARS_CAPTURE_STEPS 操作主窗口并截图，用来核对原生对话页：
    /// "size:1120x760;select:<会话 key>;wait:4;shot:/tmp/a.png;action:files;wait:2;shot:/tmp/b.png;dark;quit"
    /// 窗口放在屏幕外：不显示在屏幕上、不抢焦点；也不记窗口位置（偏好设置和正式 App 共用这一项）
    @MainActor
    static func runCaptureScript() {
        guard AppConfig.isolated, let script = ProcessInfo.processInfo.environment["TARS_CAPTURE_STEPS"],
              let window = MainWindowController.shared.window else { return }
        window.setFrameAutosaveName("")
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderFrontRegardless()
        NativeConversation.setUp()
        KitelineKit.quietPanels { Log.write("[capture] \($0)") }   // 弹出的面板小窗不出现在用户屏幕上（截图照样截得到）
        KitelineKit.ropesInCapture = true   // 分屏里的信绳是图层，截图画不出来：让它直接画进截图
        // 新任务里预选哪家 agent（列表取回后有它才选，看长名字、「无法新建」的说明）：同离屏自测的 TARS_RENDER_AGENT
        if let agent = ProcessInfo.processInfo.environment["TARS_RENDER_AGENT"] { NewTaskSheet.initialAgent = agent }
        step(script.split(separator: ";").map(String.init)[...], window)
    }

    @MainActor
    private static func step(_ steps: ArraySlice<String>, _ window: NSWindow) {
        guard let current = steps.first else { return }
        let parts = current.split(separator: ":", maxSplits: 1).map(String.init)
        let name = parts[0], arg = parts.count > 1 ? parts[1] : ""
        var delay = 0.3
        var next = window
        MainBusy.step = current
        switch name {
        case "perf":
            // 盯主线程：一轮连续忙超过 30 毫秒就记一笔（时长、当时在跑哪一步）；perf:report 汇总
            if arg == "report" { MainBusy.report() } else { MainBusy.start() }
        case "colpanel":
            // 把右边的分列单独放进一个不激活 App 也能成为 key 的面板（测试实例在后台，主窗口成不了 key，鼠标按下会被吞），
            // 之后的 drag / click / shot 都对这个面板：colpanel:1100x760
            let wh = arg.split(separator: "x").compactMap { Double($0) }
            let size = NSSize(width: wh.first ?? 1100, height: wh.count > 1 ? wh[1] : 760)
            let panel = NSPanel(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size),
                                styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.contentView = NSHostingView(rootView: TarsPanesView().frame(width: size.width, height: size.height))
            panel.orderFrontRegardless()
            panel.makeKey()
            next = panel
            delay = 2
        case "mainpanel":
            // 照主窗口另开一个面板（同样的标题栏、统一工具栏、MainView），不激活 App 也能成为 key：测标题栏那一带真的点不点得着
            //（测试实例在后台，主窗口成不了 key，第一下点击会被吞）。之后的 hit / click / drag / shot 都对它：mainpanel:1300x800
            let wh = arg.split(separator: "x").compactMap { Double($0) }
            let size = NSSize(width: wh.first ?? 1300, height: wh.count > 1 ? wh[1] : 800)
            let hosting = NSHostingController(rootView: MainView().tarsLook())
            if #available(macOS 14, *) { hosting.sceneBridgingOptions = [.toolbars, .title] }
            // 带标题栏的窗口一显示就会被系统挪回屏幕里：OffscreenPanel 不让挪，再设成全透明，万一出现在屏幕上也看不见
            let panel = OffscreenPanel(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size),
                                       styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView, .nonactivatingPanel],
                                       backing: .buffered, defer: false)
            panel.alphaValue = 0
            panel.contentViewController = hosting
            panel.toolbarStyle = .unified
            panel.isReleasedWhenClosed = false
            panel.setContentSize(size)
            panel.setFrameOrigin(NSPoint(x: -20000, y: -20000))
            panel.orderFrontRegardless()
            panel.setFrameOrigin(NSPoint(x: -20000, y: -20000))
            panel.makeKey()
            Log.write("[capture] 主窗口副本在 \(panel.frame.origin)")
            next = panel
            delay = 3
        case "invisible":
            // 放进屏幕里（系统列表只给屏幕上的窗口排行），但全透明、鼠标穿透：用户看不见、也点不到。
            // 对主窗口用时顶上的纸鸢（子窗口）一起透明（kiteshot 按图层画，截出来照样有）
            for item in [window] + (window.childWindows ?? []) {
                item.alphaValue = 0
                item.ignoresMouseEvents = true
            }
            window.setFrameOrigin(NSPoint(x: 60, y: 60))
        case "tabmove":
            // 把会话（按标题）拖到当前块第几个标签的位置：tabmove:订单导出功能:0
            let bits = arg.split(separator: ":").map(String.init)
            if bits.count == 2, let index = Int(bits[1]), let item = KitelineModel.shared.sessions.first(where: { $0.title == bits[0] }) {
                KitelineKit.placeTab(item.id, at: index)
            }
        case "tabcmd":
            // 和按快捷键一样操作当前块的标签：tabcmd:new / close / next / previous / last / 3
            let commands: [String: KitelineKit.TabCommand] = ["new": .new, "close": .close, "next": .next, "previous": .previous, "last": .last]
            if let command = commands[arg] ?? Int(arg).map({ .select($0) }) { Log.write("[capture] 标签 \(arg)：\(KitelineKit.tab(command) ? "已执行" : "无可操作")") }
        case "size":
            let wh = arg.split(separator: "x").compactMap { Double($0) }
            if wh.count == 2 { window.setContentSize(NSSize(width: wh[0], height: wh[1])); window.setFrameOrigin(NSPoint(x: -20000, y: -20000)) }
        case "editorwindows":
            // 会话都在后台后自动关 VS Code 窗口（EditorWindows）的实测，要带 KITELINE_TEST_EDITOR_PID=<测试用 VS Code 的进程号>：
            //   editorwindows:inject:<目录>=hosted|vscode|tmux,<目录>=…   本机来源只留这几条假会话
            //   editorwindows:idle / close                                 列出 / 一次关掉「没有会话在运行」的窗口
            //   editorwindows:moved:<目录> / started:<目录> / closed:<目录>   当作刚对这个项目做完动作（closed、moved 针对目录下那条 vscode 会话）
            let bits = arg.split(separator: ":", maxSplits: 1).map(String.init)
            let local = SourceConfig.local()
            switch bits.first ?? "" {
            case "inject":
                guard let template = SelfTest.fakeSessions().first else { break }
                let records: [SessionRecord] = (bits.count > 1 ? bits[1] : "").split(separator: ",").enumerated().compactMap { index, item in
                    let pair = item.split(separator: "=", maxSplits: 1).map(String.init)
                    guard pair.count == 2 else { return nil }
                    var snap = template
                    snap.sessionId = "ew-\(index)"
                    snap.cwd = pair[0]
                    snap.name = (pair[0] as NSString).lastPathComponent + "-\(index)"
                    snap.activity = "idle"
                    snap.entrypoint = pair[1] == "vscode" ? "claude-vscode" : "cli"
                    snap.hosted = pair[1] == "hosted" ? "h\(index)" : nil
                    snap.tmuxPane = pair[1] == "tmux" ? "%\(index)" : nil
                    return SessionRecord(sourceId: local.id, sourceName: local.displayName, kind: .local, snapshot: snap)
                }
                AppState.shared.store.injectForSelfTest(records)
                Log.write("[capture] editorwindows 假会话：" + records.map { "\($0.snapshot.cwd)（\($0.snapshot.hosted != nil ? "后台" : $0.snapshot.tmuxPane != nil ? "tmux" : "VS Code")）" }.joined(separator: "，"))
            case "idle":
                EditorWindows.idle { Log.write("[capture] editorwindows 没有会话在运行的窗口：\($0)") }
                delay = 2
            case "close":
                EditorWindows.closeIdle { closed, left in Log.write("[capture] editorwindows 关掉 \(closed)，没关掉 \(left)") }
                delay = 4
            case "moved", "started", "closed":
                let cwd = bits.count > 1 ? bits[1] : ""
                let key = AppState.shared.store.records.first { $0.snapshot.cwd == cwd && $0.snapshot.hosted == nil && $0.snapshot.tmuxPane == nil }?.key ?? ""
                let trigger: EditorWindows.Trigger = bits[0] == "moved" ? .moved(key) : bits[0] == "closed" ? .closed(key) : .started
                Log.write("[capture] editorwindows \(bits[0])：\(cwd)（会话 \(key.isEmpty ? "无" : key)）")
                EditorWindows.settle(trigger, cwd: cwd, sourceId: local.id)
                delay = 7
            default: break
            }
        case "fake":
            // 灌入跨来源演示会话（本机 1 + 虚拟机 3，见 fakeRecords）：拍跨电脑会话群这类演示截图。
            // 配合 CCPULSE_SESSIONS_DIR / CCPULSE_PROJECTS_DIR 指空目录，本机来源就只有假会话，画面干净
            let localConfig = SourceConfig.local()
            let sshConfig = SourceConfig.ssh(host: "dev-vm", name: "虚拟机")
            AppState.shared.store.applySourceConfigs([localConfig, sshConfig])
            AppState.shared.store.apply(sourceConfig: localConfig, state: .live(host: "本机", watcher: AppVersion.watcherScriptVersion, sessionCount: 1))
            AppState.shared.store.apply(sourceConfig: sshConfig, state: .live(host: "dev-vm", watcher: AppVersion.watcherScriptVersion, sessionCount: 3))
            AppState.shared.store.injectForSelfTest(SelfTest.fakeRecords())
            KitelineModel.shared.refresh()
            delay = 1
        case "live", "liveleft":
            // 模拟用户拖窗口边缘调大小（系统的实时调整：期间 inLiveResize 为真，一点点变）：live:宽x高 拖右下角；liveleft 拖左边（右边不动）
            let wh = arg.split(separator: "x").compactMap { Double($0) }
            if wh.count == 2 {
                let start = window.frame, from = window.contentRect(forFrameRect: start).size
                let steps = 30
                window.perform(NSSelectorFromString("_startLiveResize"))
                // 每一帧改大小（含排版、重画）花了多久、松手后那一下多久：写进日志（[capture] live 帧 …），比较拖动卡不卡
                var costs: [Double] = []
                for i in 1...steps {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.025 * Double(i)) {
                        let t = CGFloat(i) / CGFloat(steps)
                        var frame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: from.width + (wh[0] - from.width) * t, height: from.height + (wh[1] - from.height) * t))
                        frame.origin = NSPoint(x: name == "liveleft" ? start.maxX - frame.width : start.minX, y: start.maxY - frame.height)
                        let began = CACurrentMediaTime()
                        window.setFrame(frame, display: true)
                        window.contentView?.layoutSubtreeIfNeeded()
                        costs.append((CACurrentMediaTime() - began) * 1000)
                        if i == steps {
                            let ended = CACurrentMediaTime()
                            window.perform(NSSelectorFromString("_endLiveResize"))
                            window.contentView?.layoutSubtreeIfNeeded()
                            window.displayIfNeeded()
                            // 松手后对话页要再按新宽度排一次：排到下一轮主线程空下来为止
                            DispatchQueue.main.async {
                                window.contentView?.layoutSubtreeIfNeeded()
                                window.displayIfNeeded()
                                let settle = (CACurrentMediaTime() - ended) * 1000
                                let sorted = costs.sorted()
                                Log.write(String(format: "[capture] live 帧 平均 %.1f ms，p90 %.1f，最长 %.1f；松手 %.1f ms",
                                                 costs.reduce(0, +) / Double(costs.count), sorted[Int(Double(sorted.count - 1) * 0.9)], sorted.last ?? 0, settle))
                            }
                        }
                    }
                }
                delay = 0.025 * Double(steps) + 1
            }
        case "panelinvisible":
            // 弹出的面板也放进屏幕、全透明、鼠标穿透（同 invisible）：面板里的系统列表在屏幕外算不对行高
            for panel in KitelineKit.openPanels {
                panel.setFrameOrigin(NSPoint(x: 60, y: 60))
                panel.alphaValue = 0
                panel.ignoresMouseEvents = true
                panel.orderBack(nil)
            }
            delay = 1
        case "onscreen":
            // 放到屏幕里、压在所有窗口最底下（系统列表这类只给屏幕上看得见的行算高度，屏幕外截出来行会挤在一起）
            window.setFrameOrigin(NSPoint(x: 40, y: 40))
            window.orderBack(nil)
        case "pluginsexpand":
            // 设置 → 插件：兼容表全部展开（写在 settings:8 之前）
            PluginStore.expandAllForCapture = true
        case "pluginsoptin":
            // 设置 → 插件：只展开「接入方式」（默认不接的插件的说明）
            PluginStore.expandOptInForCapture = true
        case "skill":
            // 技能 / 节省 token 的开关，和设置窗口一样经 updatePreferences 存（会记修改时间，见 SkillSettings）：skill:images:1、skill:compact:300000
            let bits = arg.split(separator: ":").map(String.init)
            if bits.count == 2, let value = Int(bits[1]) {
                AppState.shared.updatePreferences { SkillSettings.set(bits[0], value, in: &$0.mobile) }
                Log.write("[capture] 技能开关 \(bits[0])=\(value)，修改时间 \(Int64(AppState.shared.config.mobile.skillTimes[bits[0]] ?? 0))")
            }
        case "plugin":
            // 插件开关（不经确认框，同确认后）：plugin:<id>:on / plugin:<id>:off
            let bits = arg.split(separator: ":").map(String.init)
            if bits.count == 2 { PluginStore.shared.setEnabled(bits[0], bits[1] == "on") }
        case "pluginerror":
            // 插件出错的弹窗：放进屏幕外、全透明的面板里画（不挂窗口 SwiftUI 不画），存成 pluginerror:<截图路径>
            let view = PluginErrorPanel.captureView()
            let panel = OffscreenPanel(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: view.frame.size),
                                       styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.alphaValue = 0
            panel.contentView = view
            panel.isReleasedWhenClosed = false
            panel.orderFrontRegardless()
            panel.setFrameOrigin(NSPoint(x: -20000, y: -20000))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { MainActor.assumeIsolated { write(view, to: arg); panel.orderOut(nil) } }
            delay = 1.2
        case "settings":
            // 设置窗口：settings:<页序号>:<截图路径>[:<滚到几成，0～1>]（等页面载完再截；长页面下面的分组用第三段滚过去再截）
            let bits = arg.split(separator: ":", maxSplits: 2).map(String.init)
            if let raw = Int(bits[0]), let tab = SettingsTab(rawValue: raw), let settings = SettingsWindowController.shared.showForCapture(tab: tab), bits.count > 1 {
                if bits.count > 2, let fraction = Double(bits[2]) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        MainActor.assumeIsolated {
                            guard let scroll = chatScrollView(in: settings.contentView), let document = scroll.documentView else { return }
                            let range = max(0, document.frame.height - scroll.contentView.bounds.height)
                            scroll.contentView.scroll(to: NSPoint(x: 0, y: range * min(max(fraction, 0), 1)))
                            scroll.reflectScrolledClipView(scroll.contentView)
                        }
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MainActor.assumeIsolated { write(settings.contentView?.superview ?? settings.contentView, to: bits[1]) } }
                delay = 2.6
            }
        case "sourceguide":
            // 来源页的「添加设备 / Agent」引导直接翻到某一步：sourceguide:choose|ssh|peer|agents（之后 settings:7:<png> 截来源页）
            SourcesGuide.shared.step = ["ssh": .ssh, "peer": .peer, "agents": .agents][arg] ?? .choose
        case "onboarding":
            // 新手引导：onboarding:<第几步，0～4（0 了解、1 技能、2 权限、3 手机、4 虚拟屏幕）>:<截图路径>[:none[:<提交的 Agent 名>]]
            // （none = 假装一个 Agent 都没检测到；带名字就填进「你使用的 Agent 不在列表中？」并提交，截提交后的样子）
            let bits = arg.split(separator: ":").map(String.init)
            if let raw = Int(bits[0]), let step = OnboardingModel.Step(rawValue: raw), bits.count > 1,
               let window = OnboardingWindowController.shared.showForCapture(step: step) {
                let model = OnboardingWindowController.shared.model
                OnboardingModel.pretendNone = bits.count > 2 && bits[2] == "none"
                model.detect()
                if bits.count > 3 {
                    model.wanted = bits[3]
                    model.note = "自测提交\n第二行"
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { model.submit() }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated { write(window.contentView?.superview ?? window.contentView, to: bits[1]) } }
                delay = 3.6
            }
        case "deskguide":
            // 工单使用说明：deskguide:<第几页，0～4>:<截图路径>；deskguide:configure 走「去配置」（不弹工单窗口）；deskguide:hide 勾「不再提示」
            if arg == "configure" {
                // deskTab / deskSettingsSection 和正式版共用偏好域：记下结果后还原
                let defaults = UserDefaults.standard
                let old = (defaults.object(forKey: "deskTab"), defaults.object(forKey: "deskSettingsSection"))
                DeskGuideWindowController.shared.goConfigure(showDesk: false)
                Log.write("[capture] 去配置：deskTab=\(defaults.string(forKey: "deskTab") ?? "")，section=\(defaults.string(forKey: "deskSettingsSection") ?? "")")
                defaults.set(old.0, forKey: "deskTab")
                defaults.set(old.1, forKey: "deskSettingsSection")
                break
            }
            // deskguide:quiet 之后点顶栏「?」打开的说明也只放在后面、透明（测试实例别弹到用户眼前），日志里看打没打开
            if arg == "quiet" { DeskGuideWindowController.quiet = true; break }
            if arg == "hide" { DeskGuideWindowController.shared.model.hide = true; Log.write("[capture] 不再提示：\(DeskGuideWindowController.hidden)"); break }
            let parts = arg.split(separator: ":").map(String.init)
            if let raw = Int(parts[0]), let step = DeskGuideModel.Step(rawValue: raw), parts.count > 1,
               let window = DeskGuideWindowController.shared.showForCapture(step: step) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { MainActor.assumeIsolated { write(window.contentView?.superview ?? window.contentView, to: parts[1]) } }
                delay = 2
            }
        case "teamguide":
            // 「多 Agent 协作」教程：teamguide:<第几页，0～4>:<截图路径>；teamguide:start 走「开始组队」（回主窗口开拉群面板）
            if arg == "start" { TeamGuideWindowController.shared.startTeam(showMain: false); delay = 1.5; break }
            if arg == "once" { Log.write("[capture] 主窗口出来（再判断一次要不要弹教程）"); TeamGuideWindowController.showOnce(); delay = 2.5; break }   // 再走一遍「主窗口出来时」的判断
            if arg == "close" { TeamGuideWindowController.shared.close(); Log.write("[capture] 关掉多 Agent 协作教程"); break }
            if arg == "reset" { AppConfig.defaults.removeObject(forKey: "teamGuideShown"); Log.write("[capture] 清掉「教程弹过」标记"); break }
            if arg.hasPrefix("row:") {
                // 侧栏「群」页签第一行单独画一张（侧栏页签是 @AppStorage，测试实例改它会改到正式版的偏好，所以不去切页签）
                let host = NSHostingView(rootView: NewTeamGroupRow {}.padding(10).frame(width: 300)
                    .background(Color(nsColor: .windowBackgroundColor)).tarsLook(wrapButtons: true))
                host.frame = NSRect(x: 0, y: 0, width: 300, height: 64)
                let panel = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                panel.contentView = host
                panel.setFrameOrigin(NSPoint(x: -20000, y: -20000))
                let path = String(arg.dropFirst(4))
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { MainActor.assumeIsolated { write(host, to: path); panel.orderOut(nil) } }
                delay = 1
                break
            }
            if arg == "obclose" { OnboardingWindowController.shared.close(); Log.write("[capture] 关掉新手引导"); break }
            let bits = arg.split(separator: ":").map(String.init)
            if let raw = Int(bits[0]), let step = TeamGuideModel.Step(rawValue: raw), bits.count > 1,
               let window = TeamGuideWindowController.shared.showForCapture(step: step) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { MainActor.assumeIsolated { write(window.contentView?.superview ?? window.contentView, to: bits[1]) } }
                delay = 1.8
            }
        case "select": KitelineModel.shared.selection = arg
        case "panemenu":
            // 标签「更多」菜单按哪个会话出：panemenu:<key>，日志里写找到的会话、能交接回 / 带着内容新开的项（接力过的会话这里曾经是空的，12-20）
            let item = KitelineModel.shared.session(arg)
            Log.write("[capture] panemenu \(arg)：\(item.map { "\($0.title)｜\($0.sourceId)｜canReply=\($0.canReply)" } ?? "没找到会话，菜单是空的")；"
                + "发给 \(KitelineModel.shared.record(arg)?.key ?? "无")；交接回 \(KitelineKit.relayBacks(arg).map(\.label))；新开 \(KitelineKit.forkChoices(arg).map(\.label))；"
                + "列表 \(KitelineModel.shared.sessions.map { "\($0.id)=\($0.title)" })")
        case "layout":
            // 两套界面：layout:new 新版 / layout:classic 经典版；layout:setup 弹布局设置；layout:cols=<几栏几块> 直接摆；layout:top|bottom 状态栏位置
            switch arg {
            case "setup": KitelineModel.shared.showLayoutSetup = true
            case "top": KitelineModel.shared.statusOnTop = true
            case "bottom": KitelineModel.shared.statusOnTop = false
            case let raw where raw.hasPrefix("cols="): KitelineModel.shared.layoutColumns = KitelineModel.parseColumns(String(raw.dropFirst(5)))   // layout:cols=nav,sessions|tabs|files
            default: KitelineModel.shared.newLayout = arg == "new"
            }   // 两套界面：layout:new 新版（图标栏 + 状态栏）/ layout:classic 经典版
        case "newdraft":
            // 把当前标签换成新会话草稿（同「+」里的「新建会话」）
            if let make = KitelineKit.newSessionDraft, let draft = make(nil) { KitelineKit.panes.show(draft) }
            else { Log.write("[capture] 没法开新会话草稿") }
            delay = 2
        case "draftfill": NotificationCenter.default.post(name: .draftTestFill, object: nil, userInfo: ["text": arg]); delay = 0.5
        case "draftattach": NotificationCenter.default.post(name: .draftTestFill, object: nil, userInfo: ["image": arg]); delay = 1
        case "draftopt": NotificationCenter.default.post(name: .draftTestFill, object: nil, userInfo: ["option": arg]); delay = 0.5   // draftopt:mode=auto / model=… / effort=high / goal=…
        case "draftsend": NotificationCenter.default.post(name: .draftTestFill, object: nil, userInfo: ["send": true]); delay = 3
        case "draftadopt":
            // 新会话草稿发出去后接上会话（同 NewSessionDraftView.adopt）：draftadopt:<会话标题> 把开着的草稿标签换成那个会话
            if let draft = KitelineKit.panes.keys.first(where: { $0.hasPrefix("@new:") }), let item = KitelineModel.shared.sessions.first(where: { $0.title == arg }) {
                KitelineKit.panes.replace(draft, with: item.id)
                KitelineModel.shared.selection = item.id
                Log.write("[capture] 草稿 \(draft.prefix(14)) → \(item.title)")
            } else { Log.write("[capture] 没有草稿标签或没找到会话「\(arg)」") }
        case "tp": KitelineKit.openTransparency(arg); delay = 2   // tp:context / tp:rewind:1（过程透明化的两个面板）
        case "favedit": Log.write("[capture] 编辑收藏：\(KitelineKit.editFavorite(Int(arg) ?? 0))"); delay = 2   // 收藏页开着时打开第几条的编辑面板
        case "sidetab": KitelineModel.shared.showSideTab(arg)   // 新版界面左边栏列哪一栏：sidetab:sessions / todos / projects / favorites
        case "project":
            // 二级侧边栏：project:<项目名> 打开那个项目的（同在「项目」页签里点它）；project:off 收起；
            // project:tab:<explorer|scm|sessions|branches> 切到哪一栏；project:file:<相对路径> 打开文件（右边换成编辑区）；project:open 「打开项目」面板；
            // project:split / project:inline 项目的内容拆成单独一列 / 收回左边栏里（默认）
            let projects = ProjectsModel.shared
            if arg == "off" { KitelineModel.shared.projectPane = nil }
            else if arg == "open" { KitelineModel.shared.showOpenProject = true }
            else if arg.hasPrefix("right:"), let id = KitelineModel.shared.projectPane, let key = projects.codeKey(id) {
                // 文件开在右边新分出的一块（同把文件标签拖到右边缘）：project:right:<相对路径>
                _ = KitelineKit.panes.splitFocused(key: KitelineKit.codeTab(file: String(arg.dropFirst(6)), session: key), down: false)
            }
            else if arg.hasPrefix("down:"), let id = KitelineModel.shared.projectPane, let key = projects.codeKey(id) {
                _ = KitelineKit.panes.splitFocused(key: KitelineKit.codeTab(file: String(arg.dropFirst(5)), session: key), down: true)
            }
            else if arg == "split" || arg == "inline" { AppConfig.defaults.set(arg == "split", forKey: "projectPaneSplit") }   // 拆成单独一列 / 收回左边栏里
            else if arg.hasPrefix("tab:") || arg.hasPrefix("file:") {
                guard let id = KitelineModel.shared.projectPane, let key = projects.codeKey(id) else { Log.write("[capture] 二级侧边栏没开，或这个项目还没有会话"); break }
                if arg.hasPrefix("tab:") { KitelineKit.projectActivity(key: key, String(arg.dropFirst(4))) }
                // 新版界面：文件开成中间分屏里的标签（同在项目栏里点它）；经典版的单独一栏放法照旧在 IDE 编辑区开
                else if KitelineModel.shared.newLayout { KitelineModel.shared.selection = KitelineKit.codeTab(file: String(arg.dropFirst(5)), session: key) }
                else { KitelineKit.projectOpenFile(key: key, path: String(arg.dropFirst(5))) }
            }
            else if let found = projects.projects.first(where: { $0.name == arg }) { KitelineModel.shared.openProject(found.id) }
            else { Log.write("[capture] 没找到项目「\(arg)」（先 sidetab:projects 等列表读回来）：\(projects.projects.map(\.name))") }
            delay = 2
        case "group":
            // 会话群：group = 第一个群开进当前块的标签；group:split = 开在右侧分屏；group:drawer = 点标签栏上的成员按钮；group:list = 全部群；group:pick = 拉群面板（先勾上列表里前两个会话）；group:new = 点「建群」（什么都没勾）
            if arg == "list" { KitelineModel.shared.selection = KitelineModel.groupsID }
            else if arg == "new" { KitelineModel.shared.groupSeed = [] }
            else if arg == "members" { KitelineKit.showGroupMembersOnOpen(); if let id = KitelineKit.groupIDs.first { KitelineModel.shared.selection = KitelineModel.groupID(id) } }
            else if arg == "pick" { KitelineModel.shared.groupSeed = Array(KitelineModel.shared.sessions.prefix(2).map(\.id)) }
            else if arg == "split", let id = KitelineKit.groupIDs.first { KitelineKit.openSplit(KitelineModel.groupID(id), down: false); KitelineModel.shared.selection = KitelineModel.groupID(id) }
            else if arg == "drawer", let id = KitelineKit.groupIDs.first { KitelineKit.groupAction(id, "members") }
            else if arg == "member", let id = KitelineKit.groupIDs.first { KitelineKit.groupAction(id, "member") }   // 第一位成员的设置页
            else if arg == "board", let id = KitelineKit.groupIDs.first { KitelineKit.groupAction(id, "board") }   // 任务板（12-02 第二期）
            else if let id = KitelineKit.groupIDs.first { KitelineModel.shared.selection = KitelineModel.groupID(id) }
            else { Log.write("[capture] 还没有会话群") }
        case "title":
            // 按标题选会话（测试数据每次重造，会话 id 会变）
            if let item = KitelineModel.shared.sessions.first(where: { $0.title == arg }) { KitelineModel.shared.selection = item.id }
            else if let past = HistoryModel.shared.sessions.first(where: { $0.displayTitle == arg }) { HistoryModel.shared.open(past) }   // 已结束的（先 select 历史页把列表载进来）
            else { Log.write("[capture] 没找到会话「\(arg)」") }
        case "pick":
            // 同在左边栏点了这一行（pick:<会话标题>）：没开着的开成标签；已经开成标签的切过去，标签边框闪主题色
            if let item = KitelineModel.shared.sessions.first(where: { $0.title == arg }) { KitelineModel.shared.pick(item.id) }
            else { Log.write("[capture] 没找到会话「\(arg)」") }
        case "wait": delay = Double(arg) ?? 1
        case "scheme": Look.shared.schemeID = arg   // VS Code 配色方案：scheme:dark-modern / light-plus / … ；scheme: 空 = 跟随系统
        case "theme": Look.shared.themeID = arg   // 换主题色：theme:ocean（测试实例用自己那份偏好）
        case "font": Look.shared.fontID = arg   // 换字体：font:rounded / system（同设置 → 外观）
        case "lang": Lang.shared.choice = Lang.Choice(rawValue: arg) ?? .system   // 换界面语言：lang:en / zh / system（同设置里点）
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "action": if let action = KitelineKit.Action(rawValue: arg) { KitelineKit.perform(action, key: KitelineModel.shared.selection ?? "") }
        case "menu":
            // 点主菜单里的一项：menu:会话/查找聊天记录…（先记下这一组里每项能不能点）
            let parts = arg.split(separator: "/").map(String.init)
            if let top = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == parts[0] })?.submenu {
                top.update()
                Log.write("[capture] 菜单「\(parts[0])」：" + top.items.filter { !$0.isSeparatorItem }.map { "\($0.title)\($0.isEnabled ? "" : "（灰）")" }.joined(separator: "、"))
                if parts.count > 1, let index = top.items.firstIndex(where: { $0.title == parts[1] }) { top.performActionForItem(at: index) }
            }
        case "range": if let range = DigestRange(rawValue: arg) { TodayModel.shared.range = range }   // 今日动态的范围：today / yesterday / week
        case "mclick":
            // 侧栏多选（12-06）：mclick:cmd|shift|none:<标题>，同按着 ⌘ / ⇧ 点侧栏那一行（顺序按全部会话）
            let parts = arg.split(separator: ":", maxSplits: 1).map(String.init)
            let model = KitelineModel.shared
            if parts.count == 2, let item = model.sessions.first(where: { $0.title == parts[1] }) {
                let flags: NSEvent.ModifierFlags = parts[0] == "cmd" ? .command : parts[0] == "shift" ? .shift : []
                model.click(item.id, in: model.recentFirst(model.sessions).map(\.id), flags: flags)
                Log.write("[capture] 多选：\(model.multi.compactMap { model.session($0)?.title })")
            } else { Log.write("[capture] 没找到会话「\(arg)」") }
        case "batchmenu":
            // 把多选后右键的菜单内容画成图：batchmenu:<标题>:<png>（右键的是哪一行）
            let parts = arg.split(separator: ":", maxSplits: 1).map(String.init)
            let model = KitelineModel.shared
            if parts.count == 2, let item = model.sessions.first(where: { $0.title == parts[0] }), let items = model.batch(for: item.id) {
                let view = VStack(alignment: .leading, spacing: 6) { BatchSessionMenu(model: model, items: items) }
                    .buttonStyle(.plain).padding(14).frame(width: 300, alignment: .leading).background(Color.white).foregroundStyle(.black)
                let host = NSHostingView(rootView: view)
                host.frame = NSRect(origin: .zero, size: host.fittingSize)
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: parts[1]))
                }
                Log.write("[capture] 批量菜单：\(items.count) 个")
            } else { Log.write("[capture] 「\(arg)」不在多选里") }
        case "sidebyside":
            // 多选的几个并排打开（同右键「并排打开」）
            let model = KitelineModel.shared
            model.openSideBySide(model.multi)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { Log.write("[capture] 分屏：\(KitelineKit.panes.summary)") } }
        case "split", "splitdown":
            // 分屏：把当前块一分为二放这个会话（按标题），split 左右分、splitdown 上下分；标题后加「:anim」= 带动画（同点按钮）
            let title = arg.hasSuffix(":anim") ? String(arg.dropLast(5)) : arg
            if let item = KitelineModel.shared.sessions.first(where: { $0.title == title }) {
                let open = { KitelineKit.openSplit(item.id, down: name == "splitdown") }
                if arg.hasSuffix(":anim") ? withAnimation(.klSnappy) { open() } : open() { KitelineModel.shared.selection = item.id } else { Log.write("[capture] 分不下「\(title)」") }
            } else { Log.write("[capture] 没找到会话「\(title)」") }
        case "newpane":
            // 点当前块的「一分为二」：newpane（自己判断方向）/ newpane:down / newpane:right
            if !KitelineKit.panes.splitFocused(down: arg.isEmpty ? nil : arg == "down") { Log.write("[capture] 分不下了") }
        case "uncol":
            // 关掉某一块（按标题）；标题后加「:anim」= 带动画（同点「×」）
            let title = arg.hasSuffix(":anim") ? String(arg.dropLast(5)) : arg
            if let item = KitelineModel.shared.sessions.first(where: { $0.title == title }) {
                if arg.hasSuffix(":anim") { withAnimation(.klSnappy) { KitelineKit.panes.close(key: item.id) } } else { KitelineKit.panes.close(key: item.id) }
            }
        case "drop", "ghost":
            // 把会话放到当前块的某一边（drop:标题:trailing），和从左边拖进来一样；ghost 只画「拖着停在那儿」的样子（ghost: 收起）
            let bits = arg.split(separator: ":").map(String.init)
            let item = bits.first.flatMap { title in KitelineModel.shared.sessions.first { $0.title == title } }
            if name == "drop", let item, bits.count > 1 {
                KitelineKit.dropOnFocused(item.id, zone: bits[1])
                KitelineModel.shared.selection = KitelineKit.panes.focused
            } else if name == "ghost" {
                KitelineKit.previewDrop(item?.id, zone: bits.count > 1 ? bits[1] : "")
            }
        case "deck":
            // Mac 主包的对话列表（ChatDeck）每一列的状态：行数、建了 / 挂着 / 可见几行、内容高、滚动位置、贴没贴底、行的顺序
            for state in KitelineKit.deckStates() { Log.write("[capture] 列表 \(arg) \(state)") }
        case "cols": Log.write("[capture] 分屏：\(KitelineKit.panes.summary)；左边栏选中 \(KitelineModel.shared.selection ?? "-")；当前项目 \(KitelineModel.shared.projectPane?.replacingOccurrences(of: "\n", with: "|") ?? "-")")
        case "fakeproject":
            // 另一台设备上的同名项目到了（fakeproject:<来源 id>|<目录>）：合成一项的 id 可能因此换掉（12-02 重启后多列被清的复现）
            let bits = arg.split(separator: "|", maxSplits: 1).map(String.init)
            if bits.count == 2 { ProjectsModel.shared.adopt(sourceId: bits[0], sourceName: bits[0], cwd: bits[1]) }
            delay = 1
        case "unread":
            // 哪些会话亮着未读红点、哪些开着：unread:<标签>
            Log.write("[capture] 未读 \(arg)：\(KitelineKit.unreadSummary)")
        case "warm":
            // 切走后留着的那几套分屏（切项目不整套重建）：warm 打出现状和窗口里谁拿着输入焦点；warm:keep:<秒> 留多久；warm:limit:<几套>（0 = 不留，回到整套重建）
            let bits = arg.split(separator: ":").map(String.init)
            if bits.first == "keep" { KitelineKit.setWarm(seconds: Double(bits.last ?? "")) }
            else if bits.first == "limit" { KitelineKit.setWarm(limit: Int(bits.last ?? "")) }
            else if bits.first == "prewarm" { KitelineKit.setWarm(prewarm: bits.last != "0") }   // warm:prewarm:0 不提前建别的项目那几套（量头一回切过去要多久）
            else {
                let first = window.firstResponder.map { String(describing: type(of: $0)) } ?? "-"
                let hidden = (window.firstResponder as? NSView).map { view in sequence(first: view, next: \.superview).contains { $0.isHidden || $0.alphaValue == 0 } }
                Log.write("[capture] 留着的分屏：\(KitelineKit.warmSummary)；焦点 \(first)\(hidden == true ? "（在藏着的视图里）" : "")")
            }
        case "jump":
            // ⇧⌘U 跳到待确认 / 出错 / 有新消息的会话
            KitelineKit.jumpToAttention()
            Log.write("[capture] 跳到该看的会话：左边栏选中 \(KitelineModel.shared.selection ?? "-")；分屏 \(KitelineKit.panes.summary)")
        case "chatsleep": KitelineKit.setChatSleep(seconds: Double(arg) ?? 600)   // 对话离开屏幕多久放掉已加载的消息（秒）
        case "ropes": Log.write("[capture] 信绳：\(KitelineKit.ropeReport())")   // 分屏里连着两张信件的绳子在哪（拖它用）
        case "ropehover": KitelineKit.hoverRope(arg != "off")   // 当成鼠标停在第一根绳子那封信上：ropehover / ropehover:off
        case "effort":
            // 和在「模型和思考等级」里点某一档一样：effort:high（连点几次看会不会重复发）
            Log.write("[capture] 思考等级 \(arg)：\(KitelineKit.setEffort(key: KitelineModel.shared.selection ?? "", arg))")
        case "realclick", "realvdrag", "realwheel":
            // 真的鼠标（系统级事件，屏幕上的指针会动、窗口会显示到前面，做完把指针放回原处；只在用户没在用电脑时跑）：
            // realclick:x,y / realvdrag:x,y,dy（按住上下拖）/ realwheel:x,y,距离（往下滚）。坐标从窗口左上角算。
            // 窗口内合成的事件（click / vdrag）进不了 SwiftUI 的拖动手势，拖动只能这样测（12-12 调度中心日志抽屉）
            let n = arg.split(separator: ",").compactMap { Double($0) }
            if n.count >= 2, let screen = NSScreen.screens.first {
                window.alphaValue = 1
                window.ignoresMouseEvents = false
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
                let frame = window.frame, top = screen.frame.maxY
                let start = CGPoint(x: frame.minX + n[0], y: top - frame.maxY + n[1])
                let amount = n.count > 2 ? n[2] : 0
                let back = CGEvent(source: nil)?.location
                func post(_ type: CGEventType, _ point: CGPoint, after: Double) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + after) {
                        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
                    }
                }
                post(.mouseMoved, start, after: 0.4)
                if name == "realwheel" {
                    for i in 0..<12 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7 + 0.05 * Double(i)) {
                            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(-amount / 12), wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
                        }
                    }
                } else {
                    let dy = name == "realvdrag" ? amount : 0
                    post(.leftMouseDown, start, after: 0.7)
                    for i in 1...12 where dy != 0 { post(.leftMouseDragged, CGPoint(x: start.x, y: start.y + dy * Double(i) / 12), after: 0.7 + 0.05 * Double(i)) }
                    post(.leftMouseUp, CGPoint(x: start.x, y: start.y + dy), after: 1.5)
                }
                if let back { DispatchQueue.main.asyncAfter(deadline: .now() + 1.9) { CGWarpMouseCursorPosition(back) } }
                Log.write("[capture] 真鼠标 \(name) 窗口 \(frame.integral) 屏幕点 \(start)")
                delay = 2.6
            }
        case "popshot":
            // popshot:路径 = 截最上面那个弹出框（状态栏负载详情这类 popover，12-15）
            if let pop = Self.popover { capture(pop, to: arg) } else { Log.write("[capture] popshot：没有弹出框") }
        case "click", "drag", "vdrag", "qvdrag", "deskclick", "panelclick", "sheetclick", "popclick":
            // deskclick:x,y = 在工单窗口里点、panelclick:x,y = 在最上面那个面板里点、sheetclick:x,y = 在当前窗口挂着的系统确认框里点（坐标从它左上角算；
            // 工单窗口的按钮在测试实例里拿不到无障碍名字时用，12-06）
            let win = name == "deskclick" ? (DeskWindowController.shared.window ?? window) : name == "panelclick" ? (KitelineKit.openPanels.last ?? window) : name == "sheetclick" ? (window.attachedSheet ?? window) : name == "popclick" ? (Self.popover ?? window) : window
            // qvdrag:x,y,dy = 上下拖，但按下、拖、松手全走 App 的事件队列（SwiftUI 的拖动手势按下后自己从队列里取后面的事件，直接塞给窗口的它收不到）
            let kind = name == "deskclick" || name == "panelclick" || name == "sheetclick" || name == "popclick" ? "click" : name == "qvdrag" ? "vdrag" : name
            // 真的鼠标事件：click:x,y / drag:x,y,dx（左右拖）/ vdrag:x,y,dy（上下拖）（坐标从窗口左上角算）；drag:x,y,0,2 = 双击
            let n = arg.split(separator: ",").compactMap { Double($0) }
            if n.count >= 2 {
                let height = win.contentView?.bounds.height ?? win.frame.height
                let start = NSPoint(x: n[0], y: height - n[1])
                let dx = kind == "drag" && n.count > 2 ? n[2] : 0
                let dy = kind == "vdrag" && n.count > 2 ? -n[2] : 0   // 窗口坐标 y 朝上
                // 拖动直接交给窗口分发（不走系统事件队列）
                let target = kind != "click" && name != "qvdrag" ? win.contentView?.hitTest(win.contentView?.convert(start, from: nil) ?? start) : nil
                func post(_ type: NSEvent.EventType, _ x: Double, _ y: Double, after: Double, clicks: Int = 1) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + after) {
                        guard let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                             windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1) else { return }
                        if target != nil {
                            win.sendEvent(event)
                        } else {
                            NSApp.postEvent(event, atStart: false)
                        }
                    }
                }
                if let target { Log.write("[capture] 拖动：按在 \(type(of: target))，窗口 key=\(win.isKeyWindow)，App 活动=\(NSApp.isActive)") }
                win.makeKey()
                let moving = dx != 0 || dy != 0
                post(.leftMouseDown, start.x, start.y, after: 0)
                for i in 1...10 where moving { post(.leftMouseDragged, start.x + dx * Double(i) / 10, start.y + dy * Double(i) / 10, after: 0.05 * Double(i)) }
                post(.leftMouseUp, start.x + dx, start.y + dy, after: moving ? 0.6 : 0.08)
                if n.count > 3, n[3] == 2 {
                    post(.leftMouseDown, start.x, start.y, after: 0.15, clicks: 2)
                    post(.leftMouseUp, start.x, start.y, after: 0.2, clicks: 2)
                }
                delay = 1
            }
        case "dragto":
            // 按住从一点拖到另一点（坐标从窗口左上角算）：dragto:x1,y1,x2,y2[,停几秒再松手[,1]]——停着的时候后面的步骤照跑，能截到拖到一半的样子。
            // 第六个数写 1：松手那一下走 App 的事件队列（同真鼠标，本地事件监听收得到；测拖标签手势半路被取消后松手能不能收尾）
            let n = arg.split(separator: ",").compactMap { Double($0) }
            if n.count >= 4 {
                let height = window.contentView?.bounds.height ?? window.frame.height
                let start = NSPoint(x: n[0], y: height - n[1]), end = NSPoint(x: n[2], y: height - n[3])
                let hold = n.count > 4 ? n[4] : 0
                let queuedUp = n.count > 5 && n[5] == 1
                func post(_ type: NSEvent.EventType, _ point: NSPoint, after: Double) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + after) {
                        guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) else { return }
                        if type == .leftMouseUp, queuedUp { NSApp.postEvent(event, atStart: false) } else { window.sendEvent(event) }
                    }
                }
                window.makeKey()
                // 真用鼠标时指着标签窗口就拖不动（TabWindowLock）；这里没有悬停，照样先锁上，松手后还原
                let movable = window.isMovable
                window.isMovable = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8 + hold) { window.isMovable = movable }
                post(.leftMouseDown, start, after: 0)
                for i in 1...20 {
                    let t = Double(i) / 20
                    post(.leftMouseDragged, NSPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t), after: 0.03 * Double(i))
                }
                post(.leftMouseUp, end, after: 0.7 + hold)
                delay = hold > 0 ? 0.9 : 1.2
            }
        // 会话浏览器切档 / 接管（先选中在用浏览器的会话）：browser:half / session / app / fullscreen / mini / take / back
        case "browser": KitelineKit.browserStep(KitelineModel.shared.selection ?? "", arg)
        case "copyshown": KitelineKit.showCopyButtons()   // 代码块、命令、思考右上角的拷贝钮都画出来（放在打开会话之前）
        case "dividerhover": KitelineKit.showDividerHandles(arg != "off")   // 分屏的分隔线画成指针停在上面（看把手）；dividerhover:off 收起
        case "tabgeo": Log.write("[capture] 分屏位置：\n\(KitelineKit.tabGeometry)")
        case "tabpeek": KitelineKit.peekTabs(Int(arg))   // 当前块第几个标签（从 0 数）画成指着展开的样子；tabpeek:off 收起
        case "tabhover": KitelineKit.hoverTabs(Int(arg))   // 当成指针挪到当前块第几个标签上（走悬停计时、截短判断）；tabhover:off 移出标签栏
        case "esc":
            // 按一下 Esc（走 App 的事件队列，本地监听收得到）：拖标签拖到一半取消
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
                NSApp.postEvent(event, atStart: false)
            }
        case "tour":
            // 新版界面引导：tour = 从第一步开始；tour:<第几步>（从 0 起）；tour:announce 经典界面的「新版界面上线」卡片；tour:off 关掉
            switch arg {
            case "announce": NewLayoutTour.shared.announcing = true
            case "off": NewLayoutTour.shared.index = nil; NewLayoutTour.shared.announcing = false
            default: NewLayoutTour.shared.index = Int(arg) ?? 0
            }
            delay = 1
        case "hscrollers":
            // 横着滚的一排（筛选条、输入框下面那排按钮……）：有没有横向滚动条、是不是悬浮样式、内容比可视宽多少（能不能横着拖）
            func walkH(_ view: NSView, _ out: inout [NSScrollView]) {
                if let scroll = view as? NSScrollView, scroll.frame.height < 80, scroll.frame.width > 40 { out.append(scroll) }
                for child in view.subviews { walkH(child, &out) }
            }
            var rows: [NSScrollView] = []
            if let root = window.contentView?.superview { walkH(root, &rows) }
            for scroll in rows {
                let doc = scroll.documentView?.frame.width ?? 0
                Log.write("[capture] 横向一排 \(Int(scroll.frame.width))×\(Int(scroll.frame.height))：内容宽 \(Int(doc))，横向滚动条 \(scroll.hasHorizontalScroller)，"
                          + "样式 \(scroll.scrollerStyle == .overlay ? "悬浮" : "常驻")，自动藏 \(scroll.autohidesScrollers)，滚动条下移 \(Int(-scroll.scrollerInsets.bottom))")
            }
        case "scrollers":
            // 排查用：窗口里每个竖着滚的 NSScrollView：内容高、可视高、离底部多远、滚动条位置和长短（切会话组后滚动条位置不对）
            func walk(_ view: NSView, _ out: inout [NSScrollView]) {
                if let scroll = view as? NSScrollView { out.append(scroll) }
                for child in view.subviews { walk(child, &out) }
            }
            var found: [NSScrollView] = []
            if let root = window.contentView?.superview { walk(root, &found) }
            for scroll in found where scroll.frame.height > 300 {
                let doc = scroll.documentView?.frame.height ?? 0
                let clip = scroll.contentView.bounds
                let flipped = scroll.documentView?.isFlipped ?? true
                let fromTop = flipped ? clip.minY : doc - clip.maxY
                let expected = doc > clip.height ? fromTop / (doc - clip.height) : 0
                let bar = scroll.verticalScroller
                Log.write("[capture] 滚动区 x=\(Int(scroll.convert(scroll.bounds, to: nil).minX)) \(type(of: scroll)) 高 \(Int(scroll.frame.height)) 隐藏 \(scroll.isHiddenOrHasHiddenAncestor) 窗口 \(scroll.window === window) 内容 \(Int(doc)) 可视 \(Int(clip.height)) 离顶 \(Int(fromTop)) 应在 \(String(format: "%.2f", expected)) "
                          + "滚动条 \(String(format: "%.2f", bar?.doubleValue ?? -1)) 长 \(String(format: "%.2f", bar?.knobProportion ?? -1))")
            }
        case "hit":
            // 排查用：窗口里这一点（从窗口左上角算）按下去落在哪个视图上：hit:x,y（工具栏那一带有没有挡住下面的标签栏）
            let n = arg.split(separator: ",").compactMap { Double($0) }
            if n.count == 2, let frame = window.contentView?.superview {
                var chain: [String] = []
                var view = frame.hitTest(NSPoint(x: n[0], y: frame.bounds.height - n[1]))
                while let current = view, chain.count < 5 {
                    chain.append(String(describing: type(of: current)).prefix(40) + (current.mouseDownCanMoveWindow ? "（可拖窗口）" : ""))
                    view = current.superview
                }
                Log.write("[capture] 按在 \(Int(n[0])),\(Int(n[1]))：\(chain.isEmpty ? "（无）" : chain.joined(separator: " ← "))")
            }
        case "chrome":
            // 排查用：标题栏 + 工具栏多高；chrome:transparent 把标题栏设成透明再看
            if arg == "transparent" { window.titlebarAppearsTransparent = true }
            if arg == "opaque" { window.titlebarAppearsTransparent = false }
            Log.write("[capture] 标题栏 + 工具栏 \(Int(window.frame.height - window.contentLayoutRect.maxY)) 点，透明 \(window.titlebarAppearsTransparent)，key \(window.isKeyWindow)，位置 \(window.frame.origin)，工具栏 \(window.toolbar.map { "\($0.items.count) 项" } ?? "无")")
        case "toast": KitelineKit.flash(arg)
        // 世界模式：world:on / off；worldjs:<脚本>（在世界的网页里跑，比如 World.world.view('rooms')）；worldshot:<png>（截网页，含 WebGL）
        case "world": KitelineModel.shared.setWorld(arg != "off", page: "world"); delay = 3
        case "flow": KitelineModel.shared.setWorld(arg != "off", page: "flow"); delay = 4
        case "sidebarcollapse": withAnimation(.klSnappy(duration: 0.32)) { SidebarState.shared.toggle() }; delay = 1   // 世界模式左上角的收起 / 展开会话列表
        case "worldjs":
            WorldHost.shared.webView.evaluateJavaScript(arg) { result, error in
                Log.write("[capture] 世界脚本：\(result.map { "\($0)" } ?? "-")\(error.map { " 出错 \($0)" } ?? "")")
            }
        case "worldshot":
            let config = WKSnapshotConfiguration()
            config.afterScreenUpdates = true
            WorldHost.shared.webView.takeSnapshot(with: config) { image, error in
                guard let image, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                      let png = rep.representation(using: .png, properties: [:]) else { Log.write("[capture] 世界截图失败 \(error.map { "\($0)" } ?? "")"); return }
                try? png.write(to: URL(fileURLWithPath: arg))
                Log.write("[capture] 世界截图 \(arg) \(Int(image.size.width))x\(Int(image.size.height))")
            }
            delay = 2
        // AR 模式：ar:on / off；arjs:<脚本>（在 AR 网页里跑，比如 World.ar.focus(World.ar.panels.get("key"))）；
        // ardock:open / close / pin（左上角小球展开的侧栏）；arpass:on / off（穿透）；
        // arshot:<png>[|<当桌面用的图>]：网页截图 + 小球 / 侧栏叠在一张图上（没给桌面图就垫一层深灰渐变，看得出透明的地方）
        case "ar": if arg == "off" { ARMode.shared.exit() } else { ARMode.shared.enter() }; delay = 4
        case "arjs":
            WorldHost.ar.webView.evaluateJavaScript(arg) { result, error in
                Log.write("[capture] AR 脚本：\(result.map { "\($0)" } ?? "-")\(error.map { " 出错 \($0)" } ?? "")")
            }
        case "ardock":
            let dock = ARMode.shared.dock
            withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
                dock.pinned = arg == "pin"
                dock.expanded = arg != "close"
            }
            delay = 1
        case "arpass": ARMode.shared.dock.passthrough = arg != "off"; delay = 1
        case "arshot":
            let parts = arg.split(separator: "|").map(String.init)
            ARMode.shared.snapshot(to: parts[0], backdrop: parts.count > 1 ? parts[1] : nil)
            delay = 2
        case "image":
            // 在当前块打开看大图：image:<本机图片路径>[*张数]（同一张当几张，看翻页按钮）；之后 zoom:in / out / fit / actual / 2（倍数）
            let bits = arg.split(separator: "*").map(String.init)
            if let data = FileManager.default.contents(atPath: bits[0]) {
                KitelineKit.previewImage(Array(repeating: data, count: max(1, Int(bits.count > 1 ? bits[1] : "1") ?? 1)))
            } else { Log.write("[capture] 读不到图片 \(arg)") }
            delay = 2
        case "attach":
            // 往当前块的输入栏附图：attach:<本机图片路径>[*张数]（同粘贴截图）
            let bits = arg.split(separator: "*").map(String.init)
            if let data = FileManager.default.contents(atPath: bits[0]) {
                KitelineKit.attach(key: KitelineModel.shared.selection ?? "", Array(repeating: data, count: max(1, Int(bits.count > 1 ? bits[1] : "1") ?? 1)))
            } else { Log.write("[capture] 读不到图片 \(arg)") }
        case "zoom": Log.write("[capture] 缩放 \(arg)：\(KitelineKit.zoom(arg))")
        // 收藏：favlatest = 收藏当前会话最后一条文字回复和最后一条带图的消息；favopen:<第几条> = 点收藏页那条的「原消息」
        case "translate":
            // translate[:engine]：点当前会话最后一条回复的「翻译」（跳过第一次的设置弹窗）；translate:ask 不跳过（看设置弹窗）
            let key = KitelineModel.shared.selection ?? ""
            Log.write("[capture] 翻译：\(arg == "ask" ? KitelineKit.translateLatest(key: key, configured: false) : KitelineKit.translateLatest(key: key, engine: arg.isEmpty ? nil : arg))")
            delay = 1
        case "autotranslate":
            // autotranslate[:engine|off]：打开（或关闭）「自动翻译」
            KitelineKit.setAutoTranslate(arg != "off", engine: ["", "on", "off"].contains(arg) ? nil : arg)
            delay = 1
        case "translated": Log.write("[capture] 翻译状态：\(KitelineKit.translateStates)")
        case "favlatest": Log.write("[capture] 收藏：\(KitelineKit.favoriteLatest(key: KitelineModel.shared.selection ?? ""))"); delay = 3
        case "favopen": Log.write("[capture] 打开收藏：\(KitelineKit.openFavorite(Int(arg) ?? 0))，左边栏选中 \(KitelineModel.shared.selection ?? "-")"); delay = 3
        case "panelsize":
            // 像用户拖边一样改最上面那个面板的大小（左上角不动）：panelsize:宽x高
            let wh = arg.split(separator: "x").compactMap { Double($0) }
            if wh.count == 2, let panel = KitelineKit.openPanels.last {
                panel.perform(NSSelectorFromString("_startLiveResize"))
                NotificationCenter.default.post(name: NSWindow.willStartLiveResizeNotification, object: panel)
                let frame = panel.frame
                // 拖边时系统先问代理能拖到多大（最小尺寸在这里拦）
                let size = panel.delegate?.windowWillResize?(panel, to: NSSize(width: wh[0], height: wh[1])) ?? NSSize(width: wh[0], height: wh[1])
                panel.setFrame(NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height), display: true)
                panel.perform(NSSelectorFromString("_endLiveResize"))
                Log.write("[capture] 面板改大小：要 \(arg)，实际 \(panel.frame.integral)")
            }
            delay = 1
        case "panel":
            // 之后的 hit / chrome / click / shot 都对最上面那个面板；顺带记下标题、红黄绿钮。
            // panel:vs 顺带挪到虚拟屏幕上（屏幕外的窗口缩放不了：系统按所在屏幕算大小）
            if let panel = KitelineKit.openPanels.last {
                next = panel
                if arg == "vs", let screen = NSScreen.screens.first(where: { $0.localizedName.contains("Kiteline") }) {
                    panel.setFrameOrigin(NSPoint(x: screen.frame.minX + 40, y: screen.frame.maxY - panel.frame.height - 40))
                }
                let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].map { kind -> String in
                    guard let button = panel.standardWindowButton(kind) else { return "无" }
                    return button.isHidden ? "藏" : (button.isEnabled ? "可用" : "灰")
                }
                Log.write("[capture] 面板「\(panel.title)」\(Int(panel.frame.width))×\(Int(panel.frame.height))，关闭/最小化/缩放：\(buttons.joined(separator: "/"))，"
                          + "工具栏 \(panel.toolbar.map { "\($0.items.count) 项" } ?? "无")，内容顶 \(Int(panel.frame.height - panel.contentLayoutRect.maxY)) 点")
            } else {
                Log.write("[capture] 没有开着的面板")
            }
        case "inserttext":
            // 往当前窗口（panel 之后是面板）里有焦点的文字框打字：inserttext:<文字>（\n 换行；看内容变多后面板跟不跟着长高）
            let text = arg.replacingOccurrences(of: "\\n", with: "\n")
            let field = (next.firstResponder as? NSTextView) ?? next.contentView.flatMap { firstTextView(in: $0) }
            if let field { next.makeFirstResponder(field); field.insertText(text, replacementRange: field.selectedRange()) } else { Log.write("[capture] 没有文字框") }
            delay = 1
        case "keys":
            // 按键（发进本 App 的事件队列；弹开的菜单也收得到）：keys:down,down,return（还有 up、esc、space、tab）
            let codes: [String: UInt16] = ["down": 125, "up": 126, "return": 36, "esc": 53, "space": 49, "tab": 48]
            for (i, name) in arg.split(separator: ",").map(String.init).enumerated() {
                guard let code = codes[name] else { Log.write("[capture] 不认识的键：\(name)"); continue }
                for (j, type) in [NSEvent.EventType.keyDown, .keyUp].enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25 * Double(i) + 0.05 * Double(j)) {
                        let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: next.windowNumber, context: nil, characters: name == "return" ? "\r" : "",
                                                     charactersIgnoringModifiers: name == "return" ? "\r" : "", isARepeat: false, keyCode: code)
                        if let event { NSApp.postEvent(event, atStart: false) }
                    }
                }
            }
            delay = 0.3 + 0.25 * Double(arg.split(separator: ",").count)
        case "mainwin":
            // panel 之后切回主窗口：之后的 shot / click 都对主窗口
            if let main = MainWindowController.shared.window { next = main }
        case "folder":
            // 对话里路径是 arg 的文件卡片点「打开所在文件夹」（本机会话在访达中显示，远端会话弹出所在文件夹面板）；folder:!<路径> = 一律用面板
            KitelineKit.fileFolder(arg)
            delay = 2
        case "filedrag":
            // 对话里路径是 arg 的文件卡片拖出去时交出的文件（本机给原文件、远端现取），日志「[拖出]」
            KitelineKit.fileDrag(arg)
            delay = 4
        case "findtab":
            // 「查找聊天记录」面板切页签：findtab:image / file / video / audio / link / html / reply / all；
            // findtab:q=关键词 在搜索框里输入，findtab:go=2 点当前页签第 2 条（跳回对话里那条）
            KitelineKit.findTab(arg)
            delay = 1.5
        case "media":
            // 对话里第 n 个音视频播放器：media:1:play / 2:rate=1.5 / 2:seek=10 / 2:turn / 2:full / 1:state
            Log.write("[capture] media \(arg)：\(KitelineKit.mediaCommand(arg))")
            delay = 0.5
        case "axpress":
            // 按无障碍名字点按钮：axpress:播放#2（第 2 个叫「播放」的；先找面板，再找主窗口），日志列出点了哪个、一共几个
            let label = arg.split(separator: "#").first.map(String.init) ?? arg
            let nth = max(1, Int(arg.split(separator: "#").dropFirst().first ?? "1") ?? 1)
            var hits: [NSObject] = []
            func walk(_ element: NSObject, _ depth: Int) {
                guard depth < 60 else { return }
                if let ax = element as? NSAccessibilityProtocol, ax.accessibilityLabel() == label { hits.append(element) }
                var seen = Set<ObjectIdentifier>()
                var kids = ((element as? NSAccessibilityProtocol)?.accessibilityChildren() ?? []).compactMap { $0 as? NSObject }
                if let view = element as? NSView { kids += view.subviews }   // 不算无障碍元素的视图（滚动容器、托管视图）也往里找
                for child in kids where seen.insert(ObjectIdentifier(child)).inserted { walk(child, depth + 1) }
            }
            for root in (KitelineKit.openPanels.reversed().compactMap(\.contentView) + [window.contentView].compactMap { $0 }) where hits.isEmpty { walk(root, 0) }
            if hits.count >= nth, let ax = hits[nth - 1] as? NSAccessibilityProtocol {
                let ok = ax.accessibilityPerformPress()
                Log.write("[capture] axpress \(label)#\(nth)：共 \(hits.count) 个，点了 \(ok ? "成功" : "失败")")
            } else {
                Log.write("[capture] axpress \(label)：没找到（共 \(hits.count) 个）")
            }
            delay = 1
        case "panelbutton":
            // 点最上面那个面板的红黄绿钮：panelbutton:close / zoom
            let kind: NSWindow.ButtonType = arg == "zoom" ? .zoomButton : .closeButton
            KitelineKit.openPanels.last?.standardWindowButton(kind)?.performClick(nil)
            Log.write("[capture] 点面板的 \(arg)；还开着 \(KitelineKit.openPanels.count) 个面板，最上面的 \(KitelineKit.openPanels.last.map { "\(Int($0.frame.width))×\(Int($0.frame.height))" } ?? "-")")
            delay = 1
        case "panelesc":
            // 对最上面那个面板按 Esc（同用户按）
            if let panel = KitelineKit.openPanels.last,
               let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
                panel.sendEvent(event)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { Log.write("[capture] 按 Esc 后还开着 \(KitelineKit.openPanels.count) 个面板") }
            }
            delay = 1
        case "panelweb":
            // 在最上面那个面板的网页视图（代码编辑器）里跑一段脚本：panelweb:KL.insert('x')
            var found: WKWebView?
            func walk(_ view: NSView) { if found == nil { if let web = view as? WKWebView { found = web } else { view.subviews.forEach(walk) } } }
            if let root = KitelineKit.openPanels.last?.contentView { walk(root) }
            found?.evaluateJavaScript(arg) { result, error in Log.write("[capture] 网页脚本 \(arg)：\(result.map { "\($0)" } ?? "-") \(error.map { "\($0)" } ?? "")") }
            if found == nil { Log.write("[capture] 面板里没有网页视图") }
            delay = 1
        case "update":
            // 检查更新：update:check / auto / begin / restart / phones / show（测试实例要给 CCPULSE_UPDATE_URL、CCPULSE_UPDATE_ANY=1）。
            // auto = 照每小时那次例行检查查（会按「不再提示」、24 小时规则自动弹）；phones = 打开「手机端有新版本」；
            // status = 只记一行状态；close = 关掉更新窗口（轮到手机的会接着弹）；skip = 勾上新版本的「此版本不再提示」
            switch arg {
            case "check": Updater.shared.check(manual: true)
            case "auto": Updater.shared.check()
            case "phones": UpdateWindowController.phones.show()
            case "status": break
            case "close": UpdateWindowController.shared.close()
            case "skip": if let version = Updater.shared.release?.version { Updater.shared.setSkipped(Updater.ownKey(version), true) }
            case "begin": Updater.shared.begin()
            case "restart": Updater.shared.restart()
            case "idle": Log.write("[capture] 自动重启等待：\(Updater.shared.idleBlocker() ?? "无，可以重启")")
            default: UpdateWindowController.shared.show()
            }
            Log.write("[capture] 更新：\(Updater.shared.phase.rawValue) \(Updater.shared.release?.version ?? "-") 已收 \(Updater.shared.received)/\(Updater.shared.total)，自动 \(Updater.shared.auto)、静默 \(Updater.shared.silent)，箭头\(Updater.shared.visible ? "显示" : "不显示")，" +
                      "更新窗口\(UpdateWindowController.shared.window?.isVisible == true ? "开着" : "没开")，手机窗口\(UpdateWindowController.phones.window?.isVisible == true ? "开着" : "没开")，" +
                      "落后 \(Updater.shared.release?.behind ?? 0) 版、说明 \(Updater.shared.release?.history.count ?? 0) 版，手机 \(Updater.shared.phones.map { "\($0.version) \($0.devices.map(\.name))" } ?? "-")")
        case "updateshot":
            if let panel = UpdateWindowController.shared.window { write(panel.contentView?.superview ?? panel.contentView, to: arg) }
        case "phoneshot":
            if let panel = UpdateWindowController.phones.window { write(panel.contentView?.superview ?? panel.contentView, to: arg) }
        case "open": KitelineKit.show(arg, key: KitelineModel.shared.selection ?? "")
        case "link":
            // 当作点了提示词链接：link:kiteline://new#p=…&project=…（同 AppDelegate 收到网址，只是不把窗口拿到前台）
            // 共享扩展发来的 link:kiteline://share?id=…（ShareInbox/<id>/ 和 <id>.json 先放好）：弹「发送到会话」
            if let url = URL(string: arg), let shared = ShareInbox.parse(url) { KitelineModel.shared.receiveShare(shared) }
            else if let url = URL(string: arg), let link = PromptLink.parse(url) { KitelineModel.shared.newTask(link: link) } else { Log.write("[capture] 不是提示词链接：\(arg)") }
            delay = 3
        case "type": KitelineKit.setDraft(key: KitelineModel.shared.selection ?? "", arg)
        case "typekeys":
            // 往这个窗口里有焦点的输入框真的敲字（键盘事件直接发给这个窗口，不走系统全局、不抢前台）：typekeys:文字，「\n」= 回车。
            // 测新会话标签「写第一句话、回车发出」用（11-21）
            let first = window.firstResponder.map { String(describing: type(of: $0)) } ?? "-"
            for ch in arg.replacingOccurrences(of: "\\n", with: "\n") {
                let enter = ch == "\n"
                let chars = enter ? "\r" : String(ch)
                for kind in [NSEvent.EventType.keyDown, .keyUp] {
                    if let event = NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: window.windowNumber, context: nil, characters: chars,
                                                    charactersIgnoringModifiers: chars, isARepeat: false, keyCode: enter ? 36 : 0) {
                        window.sendEvent(event)
                    }
                }
            }
            Log.write("[capture] 敲字 \(arg.count) 个字，焦点在 \(first)")
        case "desk":
            // 工单窗口：desk（打开，看不见）/ desk:1280x800（同时改大小）/ desk:close
            if arg == "close" { DeskWindowController.shared.close(); break }
            // desk:sheet = 之后的 click 对工单窗口弹出的面板（坐标从面板左上角算）；desk:back 切回工单窗口
            if arg == "sheet" || arg == "back" {
                if let desk = DeskWindowController.shared.window { next = arg == "sheet" ? (desk.attachedSheet ?? desk) : desk }
                Log.write("[capture] 点击对象 → \(arg == "sheet" ? "工单面板 \(next.frame.integral)" : "工单窗口")")
                break
            }
            let size = arg.split(separator: "x").compactMap { Double($0) }
            // 之后的 click / key / shot 都对工单窗口（mainwin 切回主窗口）；SwiftUI 在没开辅助功能时不给无障碍树，点按钮用 click:x,y
            if let desk = DeskWindowController.shared.showForCapture(size: size.count == 2 ? NSSize(width: size[0], height: size[1]) : nil) { next = desk }
            Log.write("[capture] 工单窗口 \(DeskWindowController.shared.window?.frame.integral ?? .zero)")
            delay = 2
        case "center":
            // 调度中心窗口：center（打开，看不见）/ center:1180x740 / center:close / center:devices、center:browsers、center:storage（切页签）
            // center:open:<第几项>（弹出放大的窗口，之后的 shot 对它）/ center:take、center:back（放大的那一项接管 / 交还）
            // center:closeviewer（关掉放大的窗口）/ center:closeitem:<第几项>（关掉那个浏览器 / 模拟器）
            if arg == "close" { CenterViewerWindowController.shared.close(); CenterWindowController.shared.close(); break }
            if arg == "devices" || arg == "browsers" || arg == "storage" || arg == "inventory" || arg == "all" { KitelineKit.centerTab(arg == "devices" ? 1 : arg == "storage" ? 2 : arg == "inventory" ? 3 : arg == "all" ? 4 : 0); delay = 1; break }
            // center:only:<第几台电脑>（顶栏只看这台；center:only:-1 看全部）
            // center:log（展开底部的调度日志）/ center:log:hide（收起）
            if arg.hasPrefix("log") { KitelineKit.centerLog(!arg.hasSuffix("hide")); delay = 1; break }
            if arg.hasPrefix("only") { KitelineKit.centerOnly(Int(arg.split(separator: ":").last ?? "") ?? -1); delay = 1; break }
            if arg == "take" || arg == "back" {
                if let id = CenterViewerWindowController.shared.currentID { KitelineKit.browserStep(id, arg) }
                delay = 1
                break
            }
            if arg.hasPrefix("closeitem") { KitelineKit.centerClose(Int(arg.split(separator: ":").last ?? "") ?? 0); delay = 2; break }
            if arg == "closeviewer" { CenterViewerWindowController.shared.close(); next = CenterWindowController.shared.window ?? next; delay = 1; break }
            if arg.hasPrefix("open") {
                let index = Int(arg.split(separator: ":").last ?? "") ?? 0
                // center:open:name=<名字里的几个字>：按名字找，不按序号（列表里有别人的设备时用）
                let named = arg.split(separator: ":").last.flatMap { $0.hasPrefix("name=") ? String($0.dropFirst(5)) : nil }
                func pick() -> TarsCenterTarget? { named.map { KitelineKit.centerItem(named: $0) } ?? KitelineKit.centerItem(index) }
                // center:open:<n> 弹我们自己的画面窗口（看不见）；center:openreal:<n> 走真实点击的路（本机 iOS 模拟器会弹出 Device Hub）
                if arg.hasPrefix("openreal"), let item = pick() {
                    CenterViewerWindowController.shared.open(item)
                    Log.write("[capture] 调度中心点开 \(item.title)（设备 \(item.deviceID ?? "-")，Device Hub \(item.deviceID.flatMap { CenterViewerWindowController.deviceHubURL($0) }?.absoluteString ?? "无")）")
                } else if let item = pick(),
                   let viewer = CenterViewerWindowController.shared.showForCapture(id: item.id, title: item.title, portrait: item.device != nil) {
                    next = viewer
                    Log.write("[capture] 调度中心放大 \(item.title) \(viewer.frame.integral)")
                } else {
                    Log.write("[capture] 调度中心没有第 \(index) 项")
                }
                delay = 2
                break
            }
            let centerSize = arg.split(separator: "x").compactMap { Double($0) }
            if let win = CenterWindowController.shared.showForCapture(size: centerSize.count == 2 ? NSSize(width: centerSize[0], height: centerSize[1]) : nil) { next = win }
            Log.write("[capture] 调度中心窗口 \(CenterWindowController.shared.window?.frame.integral ?? .zero)")
            delay = 2
        case "centershot":
            // 调度中心窗口 / 放大的窗口离屏重画成图：centershot:<路径>（放大的窗口开着就画它）
            let target = CenterViewerWindowController.shared.isVisible ? CenterViewerWindowController.shared.window : CenterWindowController.shared.window
            if let target { write(target.contentView?.superview ?? target.contentView, to: arg) }
        case "deskshot":
            if let desk = DeskWindowController.shared.window {
                write(desk.contentView?.superview ?? desk.contentView, to: arg)
                if let sheet = desk.attachedSheet { write(sheet.contentView?.superview ?? sheet.contentView, to: arg.replacingOccurrences(of: ".png", with: "-sheet.png")) }
            }
        case "desklive":
            // 工单窗口真实合成出来的样子（deskshot 是离屏重画，懒加载列表没画出来的空白它看不出）
            // 第一次先挪到 Kiteline 虚拟屏幕上（用户看不见）真的合成，之后一直留在那里，点按钮、切标签都是真实窗口里的样子
            if let desk = DeskWindowController.shared.window {
                if let screen = NSScreen.screens.first(where: { $0.localizedName.contains("Kiteline") }), !screen.frame.contains(desk.frame.origin) {
                    desk.setFrameOrigin(NSPoint(x: screen.frame.minX + 40, y: screen.frame.maxY - desk.frame.height - 40))
                    desk.alphaValue = 1
                    desk.orderFrontRegardless()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { composited(desk, to: arg) }
                    delay = 2
                } else {
                    composited(desk, to: arg)
                }
            }
        case "deskpress":
            // 在工单窗口（和它弹出的面板）里按无障碍名字点按钮：deskpress:已完成#2
            let label = arg.split(separator: "#").first.map(String.init) ?? arg
            let nth = max(1, Int(arg.split(separator: "#").dropFirst().first ?? "1") ?? 1)
            var hits: [NSObject] = []
            func walk(_ element: NSObject, _ depth: Int) {
                guard depth < 80 else { return }
                if let ax = element as? NSAccessibilityProtocol, ax.accessibilityLabel() == label || (ax.accessibilityTitle() ?? "") == label { hits.append(element) }
                var seen = Set<ObjectIdentifier>()
                var kids = ((element as? NSAccessibilityProtocol)?.accessibilityChildren() ?? []).compactMap { $0 as? NSObject }
                if let view = element as? NSView { kids += view.subviews }
                for child in kids where seen.insert(ObjectIdentifier(child)).inserted { walk(child, depth + 1) }
            }
            let desk = DeskWindowController.shared.window
            for root in ([desk?.attachedSheet?.contentView] + [desk?.contentView]).compactMap({ $0 }) where hits.isEmpty { walk(root, 0) }
            if hits.count >= nth, let ax = hits[nth - 1] as? NSAccessibilityProtocol {
                Log.write("[capture] deskpress \(label)#\(nth)：共 \(hits.count) 个，点了 \(ax.accessibilityPerformPress() ? "成功" : "失败")")
            } else {
                // 没找到：列出窗口里有名字的元素，方便看实际叫什么
                var names: [String] = [], walked = 0
                func list(_ element: NSObject, _ depth: Int) {
                    guard depth < 80, names.count < 60 else { return }
                    walked += 1
                    if let ax = element as? NSAccessibilityProtocol {
                        let text = ax.accessibilityLabel() ?? ax.accessibilityTitle() ?? ""
                        if !text.isEmpty { names.append("\(ax.accessibilityRole()?.rawValue ?? "?"):\(text)") }
                    }
                    var kids = ((element as? NSAccessibilityProtocol)?.accessibilityChildren() ?? []).compactMap { $0 as? NSObject }
                    if let view = element as? NSView { kids += view.subviews }
                    kids.forEach { list($0, depth + 1) }
                }
                if let root = desk?.contentView { list(root, 0) }
                Log.write("[capture] deskpress \(label)：没找到（走了 \(walked) 个元素）有名字的：\(names.joined(separator: " | "))")
            }
            delay = 1.2
        case "desktext":
            // 往工单窗口里提示文字是 <占位> 的输入框打字：desktext:以客服身份插话……=你好
            let parts = arg.components(separatedBy: "=")
            let placeholder = parts[0], text = parts.dropFirst().joined(separator: "=").replacingOccurrences(of: "\\n", with: "\n")
            var found: NSTextField?
            func find(_ view: NSView) {
                if found == nil, let field = view as? NSTextField, field.isEditable, field.placeholderString == placeholder { found = field }
                if found == nil { view.subviews.forEach(find) }
            }
            if let desk = DeskWindowController.shared.window {
                for root in [desk.attachedSheet?.contentView, desk.contentView].compactMap({ $0 }) where found == nil { find(root) }
                if let field = found {
                    (field.window ?? desk).makeFirstResponder(field)
                    field.currentEditor()?.insertText(text)
                    Log.write("[capture] desktext 填进「\(placeholder)」\(text.count) 个字")
                } else {
                    var seen: [String] = []
                    func all(_ view: NSView) {
                        if let field = view as? NSTextField, field.isEditable { seen.append("\(type(of: field)):\(field.placeholderString ?? "-")") }
                        if let text = view as? NSTextView, text.isEditable { seen.append("\(type(of: text))") }
                        view.subviews.forEach(all)
                    }
                    desk.contentView.map(all)
                    Log.write("[capture] desktext 没找到提示文字是「\(placeholder)」的输入框；窗口里的输入框：\(seen.joined(separator: " | "))")
                }
            }
            delay = 1
        case "shot": capture(window, to: arg)
        case "deskon":
            // 设置 →「实验性功能」里的工单开关（同点开关）：deskon:on / deskon:off
            Desk.shared.setEnabled(arg == "on")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                Log.write("[capture] deskon \(arg)：电脑 \(Desk.shared.enabled)，侧栏 \(KitelineKit.deskOn)")
            }
        case "glassshot":
            // 同 kiteshot，再补上液态玻璃（macOS 26 的侧栏）里的内容：整窗截图时系统不画玻璃里面，列表的字又是窗口服务器合成的，
            // 离屏怎么画都是空的——另开一个看不见的普通窗口，用同一份数据把侧栏单独画出来贴回去。要先 invisible（放进屏幕里列表才排行）
            let sidebar = glassSidebar(for: window)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MainActor.assumeIsolated {
                captureWithChildren(window, to: arg, sidebar: sidebar)
                sidebar?.orderOut(nil)
            } }
            delay = 3
        case "kiteshot":
            // 主窗口 + 子窗口拼成一张：离屏时各窗口分别画，再按真实位置叠起来，底下垫一层当桌面（12-08 起顶上的纸鸢已去掉）
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { MainActor.assumeIsolated { captureWithChildren(window, to: arg) } }
            delay = 1
        case "fakelimits":
            // 状态栏的额度和今日用量换成样例（fakelimits:fable 带一条 Fable 单算的周额度）；之后的例行刷新也给这份
            let limits = fakeLimits(fable: arg == "fable")
            Limits.inject(limits)
            SidebarStats.shared.inject(limits: limits, usage: ["totals": ["cost": 83.84, "output": 1_260_000, "requests": 356, "input": 420_000, "cacheRead": 571_000_000, "cacheWrite": 5_200_000]])
        case "limitshover":
            // 状态栏「今日用量」的悬浮额度面板：对着那一段开出来（没有真鼠标，走同一个 show）、另存一张图，记下它和那一段、主窗口的位置。
            // limitshover:0.1:<png> 假装鼠标停在这一段左起一成的地方（面板中线跟着鼠标）
            var path = arg
            var at: CGFloat = 0.5
            if let colon = arg.firstIndex(of: ":"), let value = Double(arg[..<colon]) { at = value; path = String(arg[arg.index(after: colon)...]) }
            let panel = LimitsHoverPanel.showForCapture(above: !KitelineModel.shared.statusOnTop, at: at) {
                KitelineModel.shared.selection = KitelineModel.usageID
                Log.write("[capture] 点了额度面板：打开用量报表")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { MainActor.assumeIsolated {
                guard let panel else { return Log.write("[capture] 额度面板没开出来（状态栏不在）") }
                let anchor = LimitsHoverPanel.lastAnchor.flatMap { view in view.window?.convertToScreen(view.convert(view.bounds, to: nil)) } ?? .zero
                Log.write("[capture] 额度面板 \(panel.frame.integral)，状态栏那一段 \(anchor.integral)，主窗口 \(window.frame.integral)，鼠标假装在 x=\(Int(anchor.minX + anchor.width * at))")
                // 鼠标停在哪些地方面板不收：这一段、缝、面板中间、面板透明边外、远处
                let card = panel.frame.insetBy(dx: 18, dy: 18)
                let up = !KitelineModel.shared.statusOnTop
                let probes: [(String, CGPoint)] = [
                    ("这一段", CGPoint(x: anchor.midX, y: anchor.midY)),
                    ("中间的缝", CGPoint(x: card.midX, y: up ? anchor.maxY + 3 : anchor.minY - 3)),
                    ("面板中间", CGPoint(x: card.midX, y: card.midY)),
                    ("面板底部链接", CGPoint(x: card.maxX - 30, y: up ? card.minY + 10 : card.maxY - 10)),
                    ("面板右边外", CGPoint(x: card.maxX + 12, y: card.midY)),
                    ("面板上方外", CGPoint(x: card.midX, y: up ? card.maxY + 12 : card.minY - 12)),
                ]
                Log.write("[capture] 不收的范围：" + probes.map { "\($0.0)=\(LimitsHoverPanel.keepsOpen($0.1) ? "留" : "收")" }.joined(separator: " "))
                write(panel.contentView, to: path)
                composited(panel, to: path.replacingOccurrences(of: ".png", with: "-live.png"))
            } }
            delay = 1.5
        case "limitsclick":
            // 在开着的额度面板上按一下（发给面板的鼠标事件，同真点）：应打开用量报表、面板收起
            // （新版界面里用量报表是弹出的整页 popupPage，经典版是选中那一页）
            KitelineModel.shared.popupPage = nil
            LimitsHoverPanel.clickForTest()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated {
                let model = KitelineModel.shared
                let opened = model.popupPage == KitelineModel.usageID || model.selection == KitelineModel.usageID
                Log.write("[capture] 点面板后：面板\(LimitsHoverPanel.isShown ? "还开着" : "已收")，用量报表\(opened ? "已打开" : "没打开")")
            } }
            delay = 1
        case "hoverrow":
            // 左边栏标题是 arg 的会话卡片画成鼠标停在上面（看右上角的「×」）
            SessionRow.captureHover = arg
            KitelineModel.shared.refresh()
        case "moveto":
            // 把窗口放到任意位置（Cocoa 坐标，左下角为原点），可选再设透明度：moveto:5300,-1300,0。
            // 查窗口被系统搬去虚拟屏幕又搬回来之后的样子：放上去不挪回来，好让撤屏、建屏时系统像对用户窗口那样搬它
            let values = arg.split(separator: ",").compactMap { Double($0) }
            if values.count >= 2 { window.setFrameOrigin(NSPoint(x: values[0], y: values[1])) }
            if values.count >= 3 { window.alphaValue = values[2] }
            Log.write("[capture] 窗口挪到 \(window.frame.origin)，在\(window.screen?.localizedName ?? "屏幕外")")
        case "sh":
            // 跑一个测试用的脚本（比如往测试数据的对话记录里追加一条新消息）
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-c", arg]
            try? process.run()
            process.waitUntilExit()
        case "views":
            // 排查用：列出窗口里和滚动有关的视图；views:effects 从窗口最外层（含标题栏）列材质、玻璃、分栏相关的视图
            let effects = arg == "effects"
            func walk(_ view: NSView, _ depth: Int) {
                let name = String(describing: type(of: view))
                let wanted = effects ? ["Effect", "Glass", "Backdrop", "Sidebar", "Split", "Titlebar", "Material"].contains { name.contains($0) }
                    : (name.contains("Scroll") || name.contains("Clip"))
                if arg == "all" || wanted {
                    let state = (view.isHidden ? " 隐藏" : "") + (view.alphaValue < 1 ? " 透明度 \(view.alphaValue)" : "")
                    Log.write("[capture] \(String(repeating: " ", count: depth))\(name) \(view.convert(view.bounds, to: nil).integral)\(state)")
                }
                view.subviews.forEach { walk($0, depth + 1) }
            }
            if let root = effects ? (window.contentView?.superview ?? window.contentView) : window.contentView { walk(root, 0) }
        case "layershot":
            // 按图层里现成的内容出图（不重画，和屏幕上合成出来的一样）：查息屏后气泡文字上下颠倒这类「层里画坏了」的问题
            if let root = (window.contentView?.superview ?? window.contentView)?.layer {
                let size = root.bounds.size
                if let ctx = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: 0,
                                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                    ctx.scaleBy(x: 2, y: 2)
                    root.render(in: ctx)
                    if let image = ctx.makeImage() { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: arg)) }
                }
            }
        case "flipdetach":
            // 实验：把 CGDrawingLayer 从图层树上摘下来当场重画再挂回去（模拟屏幕重新配置那一下层不在窗口里）
            var layers: [CALayer] = []
            func collect(_ layer: CALayer) {
                if NSStringFromClass(type(of: layer)).contains("CGDrawingLayer") { layers.append(layer) }
                layer.sublayers?.forEach(collect)
            }
            if let root = (window.contentView?.superview ?? window.contentView)?.layer { collect(root) }
            for layer in layers {
                guard let parent = layer.superlayer, let index = parent.sublayers?.firstIndex(of: layer) else { continue }
                layer.removeFromSuperlayer()
                layer.setNeedsDisplay()
                layer.displayIfNeeded()
                parent.insertSublayer(layer, at: UInt32(index))
            }
            Log.write("[capture] 摘下来重画了 \(layers.count) 个 CGDrawingLayer")
        case "layerhit":
            // 排查用：窗口里这一点（从窗口左上角算）是哪几层画的：layerhit:x,y
            let n = arg.split(separator: ",").compactMap { Double($0) }
            if n.count == 2, let root = (window.contentView?.superview ?? window.contentView)?.layer {
                let point = CGPoint(x: n[0], y: root.isGeometryFlipped ? n[1] : root.bounds.height - n[1])
                var hits: [String] = []
                func walk(_ layer: CALayer, _ depth: Int) {
                    if root.convert(layer.bounds, from: layer).contains(point), layer.contents != nil || layer.sublayers == nil {
                        hits.append("\(depth):\(NSStringFromClass(type(of: layer)).suffix(36))\(layer.contents == nil ? "" : "*")")
                    }
                    layer.sublayers?.forEach { walk($0, depth + 1) }
                }
                walk(root, 0)
                Log.write("[capture] \(Int(n[0])),\(Int(n[1])) 的层：\(hits.suffix(8).joined(separator: " | "))")
            }
        case "send": KitelineKit.send(key: KitelineModel.shared.selection ?? "", arg)
        case "chatstate": Log.write("[capture] chatstate \(KitelineKit.chatState(key: KitelineModel.shared.selection ?? ""))")   // 对话读到哪了（查中间缺一段）
        case "pending": Log.write("[capture] 未回显的消息：\(KitelineKit.pendingStates(key: KitelineModel.shared.selection ?? ""))")
        case "keyhold":
            // 投递期间截键（KeyHold）：截 0.4 秒，期间发一个不带标记的 F18（应截下）和一个带标记的（应放行），再放开、补发给前台程序。
            // F18 没有默认用途，补发到用户正在用的程序里也不会有反应
            KeyHold.begin(limit: 3)
            for marked in [false, true] {
                for down in [true, false] {
                    let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: 79, keyDown: down)
                    if marked { event?.setIntegerValueField(.eventSourceUserData, value: KeyHold.marker) }
                    event?.post(tap: .cghidEventTap)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                Log.write("[capture] 截键：截下 \(KeyHold.heldCount) 个事件（应为 2：不带标记的按下、松开）")
                KeyHold.end(target: nil)
            }
            delay = 1.5
        case "liveshot":
            // 最上面那个面板（没有就主窗口）挪到虚拟屏幕上（用户看不见）真的合成一次再截：液态玻璃的分组底离屏画不出来，
            // 按钮贴不贴边只有这样看得准
            let target = KitelineKit.openPanels.last ?? window
            if let screen = NSScreen.screens.first(where: { $0.backingScaleFactor == 1 && $0.localizedName.contains("Kiteline") }) {
                let origin = target.frame.origin
                target.setFrameOrigin(NSPoint(x: screen.frame.minX + 40, y: screen.frame.maxY - target.frame.height - 40))
                target.alphaValue = 1
                target.orderFrontRegardless()
                // 当前窗口的工具栏才是用户平时看到的样子（没激活的整体发灰）：测试实例在后台，面板要能不激活 App 就成为 key
                (target as? NSPanel)?.styleMask.insert(.nonactivatingPanel)
                target.makeKey()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    composited(target, to: arg)
                    // 挂着的确认框（单独的窗口）另存一张
                    if let sheet = target.attachedSheet { composited(sheet, to: arg.replacingOccurrences(of: ".png", with: "-sheet.png")) }
                    target.setFrameOrigin(origin)
                }
            } else {
                // 没有虚拟屏幕（正式版没在用时会撤掉）：挪到所有屏幕外、临时设成不透明再合成（测试实例的窗口平时透明，原地截是空的；
                // 12-05 液态玻璃的创建工单面板离屏画、原地截都是全透明）。屏幕外的窗口窗口服务器照样合成，用户看不见
                Log.write("[capture] 没有虚拟屏幕，挪到屏幕外截")
                let origin = target.frame.origin
                let alpha = target.alphaValue
                let right = NSScreen.screens.map(\.frame.maxX).max() ?? 0
                target.setFrameOrigin(NSPoint(x: right + 400, y: origin.y))
                target.alphaValue = 1
                target.orderFrontRegardless()
                (target as? NSPanel)?.styleMask.insert(.nonactivatingPanel)
                target.makeKey()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    composited(target, to: arg)
                    target.alphaValue = alpha
                    target.setFrameOrigin(origin)
                }
            }
            delay = 2.5
        case "screenchange":
            // 和显示器接上 / 拔掉时一样发一次「屏幕参数变了」（只在本进程里，不动真的显示器）
            NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        case "redraw":
            let start = Date()
            let count = ScreenRedraw.redrawAll()
            CATransaction.flush()
            Log.write("[capture] 重画 \(count) 个 CGDrawingLayer，用时 \(Int(Date().timeIntervalSince(start) * 1000)) 毫秒")
        case "scrollto":
            // 直接把对话区滚到顶 / 底（top / bottom / 数字 = 离顶多少点）
            // 带 ,user（scrollto:300,user）= 当成人在滚（先记一次滚动操作，见 MacScrollInput）；不带 = 程序 / 系统挪的位置
            let parts = arg.split(separator: ",").map(String.init)
            let arg = parts.first ?? ""
            if parts.contains("user") { KitelineKit.noteScrollInput() }
            if let view = chatScrollView(in: window.contentView), let document = view.documentView {
                let maxY = max(0, document.frame.height - view.contentView.bounds.height)
                let y: CGFloat = arg == "top" ? 0 : (arg == "bottom" ? maxY : CGFloat(Double(arg) ?? 0))
                view.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? y : maxY - y))
                view.reflectScrolledClipView(view.contentView)
                Log.write("[capture] 滚到 \(arg)：可见区域 y=\(Int(view.contentView.bounds.origin.y))，内容高 \(Int(document.frame.height))")
            }
        case "scrollpos":
            // 对话区现在滚在哪：离底部多远（贴底时约为 0）
            if let view = chatScrollView(in: window.contentView), let document = view.documentView {
                let visible = view.contentView.bounds, height = document.frame.height
                let top = document.isFlipped ? visible.minY : height - visible.maxY
                Log.write("[capture] 滚动位置 \(arg)：离顶 \(Int(top))，离底 \(Int(height - top - visible.height))，内容高 \(Int(height))，可视高 \(Int(visible.height))")
            }
        case "wheel":
            // 和 scroll 一样模拟触控板滑动，但事件走本 App 的事件队列（NSApp.postEvent）：和真人滑动一样经过事件监听（见 MacScrollInput）
            if let view = chatScrollView(in: window.contentView) {
                let distance = Double(arg) ?? 600, moves = 10
                let center = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
                let screenTop = (NSScreen.screens.first?.frame.maxY ?? 0)
                let global = window.convertPoint(toScreen: center)
                for index in 0...(moves + 1) {
                    let delta = index == 0 || index == moves + 1 ? 0 : distance / Double(moves)
                    guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(delta), wheel2: 0, wheel3: 0) else { continue }
                    event.location = CGPoint(x: global.x, y: screenTop - global.y)
                    event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
                    event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber))
                    event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                    event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(delta))
                    event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: delta)
                    event.setIntegerValueField(.scrollWheelEventScrollPhase, value: index == 0 ? 1 : (index == moves + 1 ? 4 : 2))
                    if let ns = NSEvent(cgEvent: event) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016 * Double(index)) { NSApp.postEvent(ns, atStart: false) }
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    Log.write("[capture] 队列滑动 \(Int(distance))：可见区域 y=\(Int(view.contentView.bounds.origin.y))")
                }
            }
        case "hscrollui":
            // 横向一排的鼠标交互（11-30）：240 宽小面板里放一排设备胶囊，依次截图：初始（右箭头）、按住拖动后（两边箭头、没触发点击）、
            // 点一个胶囊后（滚到正中间）、悬停（滚动条常显）。hscrollui:<截图目录>
            let dir = arg.isEmpty ? NSTemporaryDirectory() : arg
            let panel = NSPanel(contentRect: NSRect(x: -20000, y: -20000, width: 300, height: 70), styleMask: [.nonactivatingPanel, .titled], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            struct Demo: View {
                @State var selection = ""
                var body: some View {
                    ScopeBar(symbol: "desktopcomputer", allTitle: "全部设备",
                             options: (1...10).map { .init(id: "d\($0)", title: "设备 \($0)", count: $0) }, selection: $selection, bleed: 12)
                        .frame(width: 260).padding(.vertical, 12).padding(.horizontal, 20)
                        .klOnChange(of: selection) { _, new in Log.write("[capture] hscrollui 选中变成 \(new)") }
                }
            }
            panel.contentView = NSHostingView(rootView: Demo())
            panel.orderFrontRegardless()
            panel.makeKey()
            func strip() -> NSScrollView? {
                var found: NSScrollView?
                func walk(_ view: NSView) { if found == nil, let s = view as? NSScrollView { found = s }; view.subviews.forEach(walk) }
                if let root = panel.contentView { walk(root) }
                return found
            }
            func mouse(_ type: NSEvent.EventType, _ point: NSPoint, _ t: TimeInterval) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: t, windowNumber: panel.windowNumber,
                                   context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
            }
            func state(_ tag: String) {
                guard let s = strip(), let a = HScrollAssist.of(s) else { Log.write("[capture] hscrollui \(tag)：没挂上"); return }
                Log.write("[capture] hscrollui \(tag)：\(a.debugState)，可视宽 \(Int(s.contentView.bounds.width))")
            }
            func at(_ d: Double, _ work: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + d) { MainActor.assumeIsolated(work) } }
            at(1.0) { state("初始"); composited(panel, to: dir + "/hs-1-initial.png") }
            at(1.3) {
                guard let s = strip() else { return }
                let start = s.convert(NSPoint(x: s.bounds.midX, y: s.bounds.midY), to: nil)
                let now = ProcessInfo.processInfo.systemUptime
                if let down = mouse(.leftMouseDown, start, now) { if !HScrollAssist.handle(down) { panel.sendEvent(down) } }
                for i in 1...12 {
                    let p = NSPoint(x: start.x - CGFloat(i) * 10, y: start.y)
                    if let e = mouse(.leftMouseDragged, p, now + 0.016 * Double(i)) { if !HScrollAssist.handle(e) { panel.sendEvent(e) } }
                }
                if let up = mouse(.leftMouseUp, NSPoint(x: start.x - 120, y: start.y), now + 0.5) { if !HScrollAssist.handle(up) { panel.sendEvent(up) } }
            }
            at(2.0) { state("拖动 120 后"); composited(panel, to: dir + "/hs-2-dragged.png") }
            at(2.3) {
                guard let s = strip() else { return }
                let p = s.convert(NSPoint(x: s.bounds.maxX - 40, y: s.bounds.midY), to: nil)
                let now = ProcessInfo.processInfo.systemUptime
                for (type, t) in [(NSEvent.EventType.leftMouseDown, now), (.leftMouseUp, now + 0.05)] {
                    if let e = mouse(type, p, t) { if !HScrollAssist.handle(e) { panel.sendEvent(e) } }
                }
            }
            at(3.2) { state("点右边一个之后"); composited(panel, to: dir + "/hs-3-centered.png") }
            at(3.4) { if let s = strip(), let a = HScrollAssist.of(s), let e = mouse(.mouseMoved, .zero, 0) { a.mouseEntered(with: e) } }
            at(3.9) { state("悬停"); composited(panel, to: dir + "/hs-4-hover.png"); NSCursor.arrow.set() }
            // 滚到最右：最后一个胶囊的角标要完整（12-05 被裁掉一半）
            at(4.2) {
                guard let s = strip(), let doc = s.documentView else { return }
                s.contentView.scroll(to: NSPoint(x: max(0, doc.frame.width - s.contentView.bounds.width), y: 0))
                s.reflectScrolledClipView(s.contentView)
            }
            at(4.8) { state("滚到最右"); composited(panel, to: dir + "/hs-5-end.png") }
            at(5.1) { panel.close() }
            delay = 5.4
        case "hscrolltest":
            // KiteHScroll（SwiftUI 横向条）的鼠标滚轮横滚：另开一个 240 宽的小窗放一排放不下的按钮，滚 3 格看位置（11-30）
            let test = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 240, height: 60), styleMask: [.borderless], backing: .buffered, defer: false)
            test.alphaValue = 0
            test.isReleasedWhenClosed = false
            test.contentView = NSHostingView(rootView: KiteHScroll { HStack { ForEach(0..<12) { Text("按钮 \($0)").padding(6) } } }.frame(width: 240, height: 40))
            test.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated {
                var found: NSScrollView?
                func walk(_ view: NSView) { if found == nil, let s = view as? NSScrollView { found = s }; view.subviews.forEach(walk) }
                if let root = test.contentView { walk(root) }
                guard let scroll = found, let doc = scroll.documentView else { Log.write("[capture] KiteHScroll 没找到滚动视图"); return }
                let point = scroll.convert(NSPoint(x: scroll.bounds.midX, y: scroll.bounds.midY), to: nil)
                for lines in [3, 3, -2] {
                    guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: Int32(-lines), wheel2: 0, wheel3: 0),
                          let ns = NSEvent(cgEvent: event) else { continue }
                    let before = scroll.contentView.bounds.origin.x
                    let took = WheelToHorizontal.route(ns, in: test, at: point)
                    Log.write("[capture] KiteHScroll 鼠标滚轮 \(lines) 格：接了 \(took)，横向位置 \(Int(before)) → \(Int(scroll.contentView.bounds.origin.x))（内容宽 \(Int(doc.frame.width))，可视 \(Int(scroll.contentView.bounds.width))）")
                }
                test.close()
            } }
            delay = 1.5
        case "mousewheel":
            // 普通鼠标的竖向滚轮（按行、没有手势阶段）在第几个横向条上滚几格：mousewheel:<第几个，从 0 起>,<格数，正 = 往下>
            // 离屏窗口收不到系统按屏幕坐标派发的事件：横向条是 AppKit 的（筛选条）就交给窗口派发（走真的命中测试），
            // SwiftUI 的（KiteHScroll）走和本地事件监听同一个分派函数。日志写滚动前后的位置（11-30 鼠标滚轮横滚）
            let parts = arg.split(separator: ",").map { Int($0) ?? 0 }
            let index = parts.first ?? 0, lines = parts.count > 1 ? parts[1] : 3
            var strips: [NSScrollView] = []
            func walk(_ view: NSView) {
                if let scroll = view as? NSScrollView, let doc = scroll.documentView, !scroll.isHiddenOrHasHiddenAncestor,
                   doc.frame.width > scroll.contentView.bounds.width + 1, doc.frame.height <= scroll.contentView.bounds.height + 1 { strips.append(scroll) }
                view.subviews.forEach(walk)
            }
            if let root = window.contentView { walk(root) }
            Log.write("[capture] 横向条 \(strips.count) 个：" + strips.map { "\(type(of: $0)) 宽 \(Int($0.bounds.width))/\(Int($0.documentView?.frame.width ?? 0))" }.joined(separator: "；"))
            if index < strips.count {
                let strip = strips[index]
                let before = strip.contentView.bounds.origin.x
                let point = strip.convert(NSPoint(x: strip.bounds.midX, y: strip.bounds.midY), to: nil)
                // 屏幕坐标就写成窗口里的点：没有窗口的事件，locationInWindow 就是这个点
                if let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: Int32(-lines), wheel2: 0, wheel3: 0),
                   let ns = NSEvent(cgEvent: { event.location = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y); return event }()) {
                    let hit = window.contentView?.hitTest(ns.locationInWindow)
                    let swiftUI = String(describing: type(of: strip)).contains("Hosting")
                    Log.write("[capture] 滚轮事件：位置 \(ns.locationInWindow)（条中心 \(point)），精确 \(ns.hasPreciseScrollingDeltas)，dy \(ns.scrollingDeltaY)，指针下在条内 \(hit.map { $0 === strip || $0.isDescendant(of: strip) } ?? false)")
                    if swiftUI {
                        Log.write("[capture] 分派函数接了：\(WheelToHorizontal.route(ns, in: window, at: point))")
                    } else {
                        window.sendEvent(ns)
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    Log.write("[capture] 鼠标滚轮 \(lines) 格：\(type(of: strip)) 横向位置 \(Int(before)) → \(Int(strip.contentView.bounds.origin.x))")
                }
            }
        case "scroll":
            // 在对话区模拟一次触控板滑动：正数往上翻（看更早的），负数往下
            if let view = chatScrollView(in: window.contentView) { swipe(view, by: Double(arg) ?? 600) }
        case "cpumark":
            // 记从上一个 cpumark 到现在进程用了多少 CPU（量一次操作后台总共忙了多久，零碎的小块也算上）：cpumark:<名字>
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            let now = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1000 + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1000
            if let last = CPUMark.last { Log.write(String(format: "[capture] CPU %@：%.0f 毫秒", arg, now - last)) }
            CPUMark.last = now
        case "sidebarscroll":
            // 像真人一样逐帧滚左边的会话列表（往下滚一半时间、再滚回来），记主线程用了多少 CPU：sidebarscroll:<秒>[:hover]
            // hover：鼠标停在列表中间（每帧补一个鼠标移动事件，行从鼠标底下滑过时悬停效果照常进出）
            let bits = arg.split(separator: ":")
            let seconds = bits.first.flatMap { Double($0) } ?? 4
            if let view = sidebarScrollView(in: window.contentView) {
                sidebarScroll(view, seconds: seconds, hover: bits.contains("hover"))
                delay = seconds + 1
            } else {
                Log.write("[capture] 没找到会话列表的滚动视图")
            }
        case "close":
            // 关掉挂着的面板：按一下 Esc（面板小窗关最上面那个）
            if !KitelineKit.openPanels.isEmpty {
                KitelineKit.closeTopPanel()
            } else if let sheet = window.attachedSheet,
               let esc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: sheet.windowNumber,
                                          context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
                sheet.sendEvent(esc)
            }
        case "quit": exit(0)   // 测试实例截完就走（正常退出会被拦下来问）
        default: Log.write("[capture] 不认识的步骤：\(current)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { step(steps.dropFirst(), next) }
    }

    /// 窗口服务器真正合成出来的样子（liveshot）：截自己的窗口不用屏幕录制权限；CGWindowListCreateImage 新 SDK 里标成不可用，按名字取
    @MainActor
    private static func composited(_ window: NSWindow, to path: String) {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        // kCGWindowListOptionIncludingWindow = 8，kCGWindowImageBoundsIgnoreFraming = 1
        if let image = capture(.null, 8, CGWindowID(window.windowNumber), 1)?.takeRetainedValue() {
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            Log.write("[capture] 真实合成截图 \(path)：\(image.width)×\(image.height)")
        } else { Log.write("[capture] 真实合成截图失败") }
    }

    /// 正开着的弹出框（popover 的窗口）
    @MainActor
    private static var popover: NSWindow? {
        NSApp.windows.last { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
    }

    /// 把窗口（连标题栏、工具栏）画成 2 倍图；挂着的面板另存一张 -sheet.png
    @MainActor
    private static func capture(_ window: NSWindow, to path: String) {
        write(window.contentView?.superview ?? window.contentView, to: path)
        if let sheet = window.attachedSheet {
            write(sheet.contentView?.superview ?? sheet.contentView, to: path.replacingOccurrences(of: ".png", with: "-sheet.png"))
        }
        // 弹出的面板小窗（能拖动、改大小的那种）：-panel.png、-panel2.png……，记下它和主窗口的位置（核对是否对着会话居中）
        for (i, panel) in KitelineKit.openPanels.enumerated() {
            write(panel.contentView?.superview ?? panel.contentView, to: path.replacingOccurrences(of: ".png", with: i == 0 ? "-panel.png" : "-panel\(i + 1).png"))
            Log.write("[capture] 面板 \(i + 1)：\(panel.frame.integral)，中心 \(Int(panel.frame.midX)),\(Int(panel.frame.midY))，主窗口 \(window.frame.integral)，可改大小 \(panel.styleMask.contains(.resizable))，工具栏 \(panel.toolbar == nil ? "无" : "有")")
            for item in panel.toolbar?.items ?? [] {
                Log.write("[capture]   工具栏项 \(item.itemIdentifier.rawValue.suffix(40))：view \(item.view.map { "\($0.frame.integral) \(type(of: $0))" } ?? "无")")
            }
        }
        if let toast = KitelineKit.toastView {
            write(toast, to: path.replacingOccurrences(of: ".png", with: "-toast.png"))
            if let panel = toast.window { Log.write("[capture] 小提示在 \(panel.frame.integral)，窗口 \(window.frame.integral)，子窗口 \(window.childWindows?.count ?? 0)") }
        }
    }

    @MainActor
    private static func captureWithChildren(_ window: NSWindow, to path: String, sidebar: NSWindow? = nil) {
        let windows = [window] + (window.childWindows ?? []).filter(\.isVisible)
        let union = windows.reduce(window.frame) { $0.union($1.frame) }.insetBy(dx: -30, dy: -30)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(union.width * 2), pixelsHigh: Int(union.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = union.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGradient(colors: [NSColor(srgbRed: 0.80, green: 0.78, blue: 0.75, alpha: 1), NSColor(srgbRed: 0.55, green: 0.63, blue: 0.74, alpha: 1)])?
            .draw(in: NSRect(origin: .zero, size: union.size), angle: 90)
        for item in windows {
            guard let view = item.contentView?.superview ?? item.contentView else { continue }
            view.layoutSubtreeIfNeeded()
            let bounds = view.bounds
            guard let sub = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2), pixelsHigh: Int(bounds.height * 2),
                                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { continue }
            sub.size = bounds.size
            if item !== window, let content = item.contentView, let layer = content.layer, !(content is NSHostingView<AnyView>) {
                // 图层托管的视图（顶上的纸鸢）：cacheDisplay 画不出自己加的子图层，直接让图层画
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: sub)
                // 位图的 size 是点、像素是 2 倍，上下文已经按 2 倍换算好了
                if let cg = NSGraphicsContext.current?.cgContext { layer.render(in: cg) }
                NSGraphicsContext.restoreGraphicsState()
            } else {
                view.cacheDisplay(in: bounds, to: sub)
                if let sidebar, item === window { drawGlassContents(in: view, onto: sub, sidebar: sidebar) }
            }
            sub.draw(in: NSRect(x: item.frame.minX - union.minX, y: item.frame.minY - union.minY, width: item.frame.width, height: item.frame.height),
                     from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        Log.write("[capture] \(path) 主窗口 \(window.frame.integral)，子窗口 \(windows.dropFirst().map { $0.frame.integral })")
    }

    /// 侧栏单独画在一个看不见的普通窗口里（放进屏幕、全透明、鼠标穿透），大小、上面让出的高度（标题栏 + 搜索框）照主窗口里的玻璃
    @MainActor
    private static func glassSidebar(for window: NSWindow) -> NSWindow? {
        guard #available(macOS 26, *), let root = window.contentView?.superview ?? window.contentView else { return nil }
        func find(_ view: NSView) -> NSGlassEffectView? {
            if let glass = view as? NSGlassEffectView, glass.bounds.width > 200 { return glass }
            return view.subviews.lazy.compactMap(find).first
        }
        guard let glass = find(root) else { return nil }
        let size = glass.bounds.size
        // 列表从搜索框下面开始：滚动视图顶上那条渐隐（BackdropView）的高度
        func backdrop(_ view: NSView) -> CGFloat? {
            if String(describing: type(of: view)) == "BackdropView" { return view.bounds.height }
            return view.subviews.lazy.compactMap(backdrop).first
        }
        let top = backdrop(glass) ?? 98
        let dark = window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        // 新版界面的左边栏是图标栏 + 一栏内容
        let sidebar = KitelineModel.shared.newLayout ? AnyView(RailSidebar(model: KitelineModel.shared)) : AnyView(SidebarView(model: KitelineModel.shared))
        let hosting = NSHostingView(rootView: sidebar.padding(.top, top)
            .frame(width: size.width, height: size.height).tarsLook())
        hosting.appearance = window.effectiveAppearance
        let helper = NSWindow(contentRect: NSRect(x: 60, y: 60, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        helper.appearance = window.effectiveAppearance
        helper.backgroundColor = NSColor(white: dark ? 0.17 : 0.95, alpha: 1)
        helper.contentView = hosting
        helper.alphaValue = 0
        helper.ignoresMouseEvents = true
        helper.isReleasedWhenClosed = false
        helper.orderFrontRegardless()
        return helper
    }

    /// 把单独画好的侧栏贴到主窗口的侧栏玻璃上；再把标题栏那一排（红绿灯、新任务按钮）重画一遍，搜索框按深浅色补画
    @MainActor
    private static func drawGlassContents(in root: NSView, onto rep: NSBitmapImageRep, sidebar: NSWindow) {
        guard #available(macOS 26, *), let side = sidebar.contentView else { return }
        var glasses: [NSGlassEffectView] = []
        var titlebar: NSView?
        var search: NSView?
        func find(_ view: NSView) {
            let name = String(describing: type(of: view))
            if titlebar == nil, name == "NSTitlebarContainerView" { titlebar = view }
            if search == nil, view is NSSearchField { search = view }
            if let glass = view as? NSGlassEffectView { glasses.append(glass) }
            view.subviews.forEach(find)
        }
        find(root)
        let dark = root.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        func snapshot(_ view: NSView) -> NSBitmapImageRep? {
            view.layoutSubtreeIfNeeded()
            let bounds = view.bounds
            guard let piece = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2), pixelsHigh: Int(bounds.height * 2),
                                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
            piece.size = bounds.size
            view.cacheDisplay(in: bounds, to: piece)
            return piece
        }
        let sideImage = snapshot(side)
        let titleImage = titlebar.flatMap(snapshot)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        if let big = glasses.first(where: { $0.bounds.width > 200 }), let sideImage {
            let rect = big.convert(big.bounds, to: root)
            let fill = NSColor(white: dark ? 0.17 : 0.95, alpha: 1)
            fill.setFill()
            rect.fill()
            sideImage.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            // 底部那排按钮（来源、手机、设置）：真窗口里底下有一层模糊，单独画的没有、会和列表叠在一起——垫一条底色（上沿渐隐），
            // 再贴主窗口里原来那一排（玻璃里的内容只有列表画不出来，按钮画得出来）
            let footer = NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: 50)
            NSGradient(starting: fill.withAlphaComponent(0), ending: fill)?.draw(in: NSRect(x: footer.minX, y: footer.maxY, width: footer.width, height: 18), angle: -90)
            fill.setFill()
            footer.fill()
            if let content = big.contentView, let original = snapshot(content) {
                let frame = content.convert(content.bounds, to: root)
                NSGraphicsContext.saveGraphicsState()
                footer.clip()
                original.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        if let titlebar, let titleImage {
            titleImage.draw(in: titlebar.convert(titlebar.bounds, to: root), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            // 标题栏里的玻璃按钮（新任务）：底下补一个圆，再把按钮里的图标画上去
            for glass in glasses where glass.isDescendant(of: titlebar) {
                let rect = glass.convert(glass.bounds, to: root)
                NSColor(white: dark ? 0.26 : 0.99, alpha: 1).setFill()
                NSBezierPath(roundedRect: rect, xRadius: glass.cornerRadius, yRadius: glass.cornerRadius).fill()
                if let content = glass.contentView, let icon = snapshot(content) {
                    icon.draw(in: content.convert(content.bounds, to: root), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
            }
        }
        // 分段控件（今日动态的「今天 / 昨天 / 近 7 天」）：选中那一格也是玻璃，字跟着画不出来——补一块浅色底，把字写上
        var segments: [NSSegmentedControl] = []
        func findSegments(_ view: NSView) {
            if let control = view as? NSSegmentedControl { segments.append(control) }
            view.subviews.forEach(findSegments)
        }
        findSegments(root)
        for control in segments where control.selectedSegment >= 0 && control.segmentCount > 0 {
            let rect = control.convert(control.bounds, to: root)
            let width = rect.width / CGFloat(control.segmentCount)
            let cell = NSRect(x: rect.minX + width * CGFloat(control.selectedSegment), y: rect.minY, width: width, height: rect.height).insetBy(dx: 2, dy: 2)
            NSColor(white: dark ? 0.36 : 1, alpha: 1).setFill()
            NSBezierPath(roundedRect: cell, xRadius: cell.height / 2, yRadius: cell.height / 2).fill()
            let label = NSAttributedString(string: control.label(forSegment: control.selectedSegment) ?? "",
                                           attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor(white: dark ? 0.96 : 0.1, alpha: 1)])
            let size = label.size()
            label.draw(at: NSPoint(x: cell.midX - size.width / 2, y: cell.midY - size.height / 2))
        }
        if let search {
            // 搜索框：玻璃胶囊 + 放大镜 + 提示文字
            let rect = search.convert(search.bounds, to: root)
            NSColor(white: dark ? 0.24 : 0.88, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
            let gray = NSColor(white: dark ? 0.62 : 0.45, alpha: 1)
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular).applying(.init(paletteColors: [gray]))
            if let glassIcon = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                glassIcon.draw(in: NSRect(x: rect.minX + 11, y: rect.midY - glassIcon.size.height / 2, width: glassIcon.size.width, height: glassIcon.size.height))
            }
            let prompt = (search as? NSSearchField)?.placeholderString ?? "搜索会话"
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: gray]
            let text = NSAttributedString(string: prompt, attributes: attributes)
            text.draw(at: NSPoint(x: rect.minX + 32, y: rect.midY - text.size().height / 2))
        }
        NSGraphicsContext.restoreGraphicsState()
        Log.write("[capture] 侧栏贴图 \(glasses.map { $0.convert($0.bounds, to: root).integral })，搜索框 \(search.map { $0.convert($0.bounds, to: root).integral } ?? .zero)")
    }

    @MainActor
    private static func write(_ view: NSView?, to path: String) {
        guard let view else { return }
        view.layoutSubtreeIfNeeded()
        let bounds = view.bounds
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2), pixelsHigh: Int(bounds.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = bounds.size
        view.cacheDisplay(in: bounds, to: rep)
        pasteWebViews(in: view, onto: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        Log.write("[capture] \(path) \(Int(bounds.width))×\(Int(bounds.height))")
    }

    /// 网页视图（代码 IDE 的编辑器、世界模式）在 WebKit 自己的进程里画，cacheDisplay 只截到空白：逐个取快照贴回原位
    @MainActor
    private static func pasteWebViews(in root: NSView, onto rep: NSBitmapImageRep) {
        var webs: [WKWebView] = []
        func walk(_ view: NSView) {
            if let web = view as? WKWebView { webs.append(web); return }
            view.subviews.forEach(walk)
        }
        walk(root)
        guard !webs.isEmpty else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        // SwiftUI 的 .opacity(0) 落在上层视图的图层上（alphaValue 不变）：一路往上乘，看不见的（藏起来的编辑器）别贴
        func opacity(_ view: NSView) -> CGFloat {
            var value: CGFloat = 1
            var node: NSView? = view
            while let current = node, current !== root {
                value *= current.alphaValue * CGFloat(current.layer?.opacity ?? 1)
                node = current.superview
            }
            return value
        }
        for web in webs where !web.isHiddenOrHasHiddenAncestor && opacity(web) > 0.01 && web.bounds.width > 1 {
            var image: NSImage?
            var done = false
            web.takeSnapshot(with: nil) { snapshot, _ in image = snapshot; done = true }
            let deadline = Date().addingTimeInterval(3)
            while !done && Date() < deadline { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
            guard let image else { Log.write("[capture] 网页视图快照失败"); continue }
            var frame = web.convert(web.bounds, to: root)
            if root.isFlipped { frame.origin.y = root.bounds.height - frame.maxY }
            image.draw(in: frame)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    /// 对话区的滚动视图：主窗口右边最大的那个
    private static func chatScrollView(in root: NSView?) -> NSScrollView? {
        guard let root else { return nil }
        var found: [NSScrollView] = []
        func walk(_ view: NSView) {
            if let scroll = view as? NSScrollView { found.append(scroll) }
            view.subviews.forEach(walk)
        }
        walk(root)
        // SwiftUI 的滚动视图（HostingScrollView）里最大的那个；macOS 26 起详情区铺满整个窗口（左边栏浮在上面）
        // Mac 主包的对话列表是自己的滚动区（DeckScrollView，见 ChatDeck.swift）
        return found.filter { String(describing: type(of: $0)).contains("Hosting") || String(describing: type(of: $0)).contains("DeckScroll") }
            .max { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
    }

    /// 一次完整的两指滑动：开始 → 若干次移动 → 结束（和真的触控板一样带手势阶段）
    private static func swipe(_ view: NSScrollView, by distance: Double) {
        let moves = 10
        MainActor.assumeIsolated { KitelineKit.noteScrollInput() }
        for index in 0...(moves + 1) {
            let delta = index == 0 || index == moves + 1 ? 0 : distance / Double(moves)
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(delta), wheel2: 0, wheel3: 0) else { continue }
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(delta))
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: delta)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: index == 0 ? 1 : (index == moves + 1 ? 4 : 2))
            if let ns = NSEvent(cgEvent: event) { view.scrollWheel(with: ns) }
        }
        Log.write("[capture] 滑动 \(Int(distance))：\(type(of: view)) 可见区域 y=\(Int(view.contentView.bounds.origin.y))")
    }

    /// 视图树里第一个能编辑的文字框（inserttext 用）
    private static func firstTextView(in root: NSView) -> NSTextView? {
        if let text = root as? NSTextView, text.isEditable { return text }
        for sub in root.subviews { if let found = firstTextView(in: sub) { return found } }
        return nil
    }

    /// 左边会话列表（系统列表）的滚动视图：文档视图是表格、靠窗口左边的那个
    private static func sidebarScrollView(in root: NSView?) -> NSScrollView? {
        guard let root else { return nil }
        var found: [NSScrollView] = []
        func walk(_ view: NSView) {
            if let scroll = view as? NSScrollView, scroll.documentView is NSTableView { found.append(scroll) }
            view.subviews.forEach(walk)
        }
        walk(root)
        return found.min { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
    }

    /// 逐帧挪会话列表的可见区域（每帧一次，同手指拖着滚），前一半往下滚到底、后一半滚回顶；结束时记这段时间进程用掉的 CPU
    private static func sidebarScroll(_ view: NSScrollView, seconds: Double, hover: Bool = false) {
        let frames = max(Int(seconds * 60), 4)
        let half = frames / 2
        let cpu = { () -> Double in
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1000 + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1000
        }
        let clip = view.contentView
        let top = clip.bounds.origin.y
        let bottom = max(top, (view.documentView?.frame.height ?? 0) - clip.bounds.height)
        Log.write("[capture] 侧栏 \((view.documentView as? NSTableView)?.numberOfRows ?? -1) 行，可滚 \(Int(top))…\(Int(bottom))")
        // 鼠标停在列表正中：每帧发给那一点上的视图一个鼠标移动事件（同真的鼠标不动、内容从底下滑过）
        let window = view.window
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        var loggedTarget = false
        let moveMouse = {
            guard hover, let window, let event = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) else { return }
            // 在列表里找那一点上最深的视图，往上找到第一个 SwiftUI 宿主（列表每行一个）发给它
            let deepest = view.superview.flatMap { view.hitTest($0.convert(point, from: nil)) }
            var target = deepest
            while let current = target, current !== view, !String(describing: type(of: current)).contains("HostingView") { target = current.superview }
            target?.mouseMoved(with: event)
            if !loggedTarget {
                loggedTarget = true
                let chain = sequence(first: deepest, next: { $0?.superview }).prefix(12).compactMap { $0.map { "\(type(of: $0))" } }.joined(separator: " < ")
                Log.write("[capture] 鼠标停在 \(point)，事件发给 \(target.map { "\(type(of: $0))" } ?? "无")；那一点上的视图：\(chain)")
            }
        }
        let startCPU = cpu(), start = CACurrentMediaTime()
        for index in 0...frames {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(index) / 60) {
                MainActor.assumeIsolated {
                    let t = index <= half ? Double(index) / Double(half) : Double(frames - index) / Double(frames - half)
                    clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: top + (bottom - top) * t))
                    view.reflectScrolledClipView(clip)
                    moveMouse()
                    if index == half { Log.write("[capture] 侧栏滚到 y=\(Int(clip.bounds.origin.y))") }
                    if index == frames {
                        Log.write(String(format: "[capture] 侧栏逐帧滚动 %d 帧：用时 %.0f 毫秒，CPU %.0f 毫秒，可见区域 y=%d",
                                         frames, (CACurrentMediaTime() - start) * 1000, cpu() - startCPU, Int(clip.bounds.origin.y)))
                    }
                }
            }
        }
    }
}

/// cpumark 步骤上次记的进程 CPU 时间（毫秒）
@MainActor
private enum CPUMark {
    static var last: Double?
}

/// 自测用的主窗口副本：一直待在屏幕外（带标题栏的窗口默认会被挪回屏幕里）
private final class OffscreenPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// 自测量卡顿：主线程一轮（从被唤醒到再次空闲）超过 30 毫秒就记下来，按步骤汇总
@MainActor
enum MainBusy {
    static var step = ""
    private static var observer: CFRunLoopObserver?
    private static var spans: [(String, Double)] = []
    /// 超过 4 毫秒的每一轮（perf:report 按档位打分布，看离 33 毫秒那条线还有多远）
    private static var all: [Double] = []

    static func start() {
        guard observer == nil else { return }
        var woke: CFTimeInterval = 0
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue,
                                                          true, Int.max) { _, activity in
            MainActor.assumeIsolated {
                let now = CACurrentMediaTime()
                if activity == .afterWaiting { woke = now; return }
                guard woke > 0 else { return }
                let ms = (now - woke) * 1000
                if ms > 4 { all.append(ms) }
                if ms > 30 { spans.append((step, ms)); Log.write(String(format: "[capture] 主线程忙 %.0f 毫秒（%@）", ms, step)) }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.observer = observer
    }

    static func report() {
        var byStep: [String: [Double]] = [:]
        for (step, ms) in spans { byStep[step, default: []].append(ms) }
        for (step, list) in byStep.sorted(by: { $0.value.reduce(0, +) > $1.value.reduce(0, +) }) {
            Log.write(String(format: "[capture] 卡顿汇总 %@：%d 次，最长 %.0f 毫秒，合计 %.0f 毫秒", step, list.count, list.max() ?? 0, list.reduce(0, +)))
        }
        spans.removeAll()
        let edges: [Double] = [4, 8, 16, 25, 33, 50, 100, 1e9]
        var line = ""
        for i in 0..<(edges.count - 1) {
            let part = all.filter { $0 > edges[i] && $0 <= edges[i + 1] }
            line += String(format: " %.0f~%.0f:%d次/%.0fms", edges[i], min(edges[i + 1], 999), part.count, part.reduce(0, +))
        }
        Log.write("[capture] 停顿分布" + line + String(format: " 最长 %.0f 合计 %.0f", all.max() ?? 0, all.reduce(0, +)))
        all.removeAll()
    }
}
