import AppKit
import Foundation
import KitelineKit

/// 全局状态容器：持有配置、所有来源连接和会话判定中枢，供 UI 与通知回调共用。
final class AppState {
    static let shared = AppState()

    private(set) var config: AppConfig
    private(set) var store: SessionStore
    private var sources: [String: SourceConnection] = [:]

    var onStoreUpdate: ((SessionStore) -> Void)?
    var onConfigChange: ((AppConfig) -> Void)?

    /// 手机端服务（网页 App + API）
    private(set) var mobile: MobileServer

    /// 各台机器的 CPU、内存、网速（来源 id → watcher 每 5 秒报的那条 sys）。变得太勤，不放进 state（不然整份会话列表
    /// 每 5 秒重推一次）：GET /api/state 时附上一份，之后的变化单独以 sys 事件推。来源断开就清掉（主线程）
    private(set) var machineStats: [String: [String: Any]] = [:]

    private init() {
        var config = AppConfig.load()
        // 升级到带修改时间的版本：改过的开关先记一个时间并存下（见 SkillSettings.migrate），不然每次启动都算「刚改的」
        if SkillSettings.migrate(&config.mobile) { config.save() }
        self.config = config
        self.store = SessionStore(config: config)
        self.mobile = MobileServer(config: config.mobile)
        AgentSkill.times = config.mobile.skillTimes
        AgentSkill.enabled = config.mobile.installAgentSkill
        AgentSkill.testEnabled = config.mobile.installTestSkill
        AgentSkill.todoEnabled = config.mobile.installTodoSkill
        AgentSkill.stageEnabled = config.mobile.installStageSkill
        AgentSkill.bridgeMod = config.mobile.installBridgeMod
        AgentSkill.usageMod = config.mobile.installUsageMod
        AgentSkill.openCodePlugin = config.mobile.installOpenCodePlugin
        AgentSkill.shrinkImages = config.mobile.shrinkAgentImages
        AgentSkill.compactWindow = config.mobile.compactWindow
        AgentSkill.storage = (config.mobile.storageAuto, config.mobile.storageDays)
        AgentSkill.gitAuto = config.mobile.gitAuto
        AgentSkill.browser = (config.mobile.browserOn, config.mobile.browserMax, config.mobile.browserIdle, config.mobile.browserRecord)
        AgentSkill.device = (config.mobile.deviceMax, config.mobile.deviceIdle)
        store.delegate = self
        mobile.onClientsChange = { [weak self] in
            guard let self = self else { return }
            self.onStoreUpdate?(self.store)
        }
    }

    // MARK: - 生命周期

    func start() {
        guard claimSingleInstance() else {
            // 两个实例会抢同一个手机端口：本次不启动。不弹框（脚本、登录项在后台拉起时没人点「好」，框一直挂在屏幕上），
            // 把已经在跑的那个叫到前台就行
            Log.write("已有另一个 Kiteline 实例在运行，本次启动退出（两个实例会抢同一个手机端口）")
            if !CommandLine.arguments.contains("--background"),
               let text = try? String(contentsOf: AppConfig.directoryURL.appendingPathComponent("instance.pid"), encoding: .utf8),
               let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                NSRunningApplication(processIdentifier: pid)?.activate()
            }
            exit(0)
        }
        LocalNetwork.startMonitoring()
        NotificationCenterBridge.shared.bootstrap()
        rebuildSources()
        if config.connectOnLaunch {
            sources.values.forEach { $0.start() }
        }
        mobile.start()
        PeerComputers.shared.start()   // 互联的别的 Kiteline 电脑：定时问它有哪些来源，同步成本机的来源
        ProPass.shared.start()   // 这台电脑的 Kiteline Pro（电脑之间经中继要用）：定时取通行证
        PluginStore.shared.start()   // Agent 插件：定时查官方索引，自动更新在用的插件
        // 远程访问（点对点）。测试实例（dry-run、另一个配置目录）默认不开，免得自测时也去连中继；测远程访问时设 CCPULSE_P2P=1
        let env = ProcessInfo.processInfo.environment
        let testInstance = env["CCPULSE_DRY_RUN"] != nil || env["CCPULSE_CONFIG_DIR"] != nil
        if config.mobile.enabled, config.mobile.remoteEnabled, !testInstance || env["CCPULSE_P2P"] == "1" {
            P2P.shared.start(relay: config.mobile.effectiveRelay, httpsPort: config.mobile.effectiveHTTPSPort)
        }
        DailyReport.shared.start()
        LimitResume.shared.start()   // 额度用完后：到恢复时间自动继续，或移交给另一家 agent
        BudgetWatch.shared.start()
        Scheduler.shared.start()
        WaitingReminder.shared.start()
        StuckWatch.shared.start()
        // 24 小时没在 Kiteline 里打开过详情的会话：自动关掉，进历史会话（见 IdleClose.swift）
        IdleClose.shared.start()
        // VS Code 弹着对话框、到某台机器的连接断了：告诉手机，能重连的给「尝试重连」
        EditorAlerts.shared.start()
        // 手机「按住说话」要用 Mac 的语音识别：启动时就把授权弹窗弹出来，免得第一次说话时卡在等授权。
        // 测试实例不提前要：改了 bundle id 的副本系统当成新 App，每起一个就弹一次（真转写时 Transcriber 自己会再要）
        if config.mobile.enabled, !testInstance { Transcriber.requestIfNeeded() }
        // 用过「按住说话」的（普通话）：启动就在后台把本机识别模型下好（约 1 GB，下过就跳过）；测试实例不下
        if config.mobile.enabled, config.mobile.voiceLocale == "zh-CN",
           ProcessInfo.processInfo.environment["CCPULSE_CONFIG_DIR"] == nil,
           FileManager.default.fileExists(atPath: VoiceStore.directory.path) {
            LocalASR.prepare()
        }
    }

    func reconnect() {
        sources.values.forEach { $0.stop() }
        sources.removeAll()
        rebuildSources()
        sources.values.forEach { $0.start() }
    }

    /// 插件变了：各来源换个 watcher 进程载入，会话照旧显示、不报离线（SourceConnection.reload）；来源有增减就整个重连
    func reloadWatchers() {
        let enabled = config.sources.filter { $0.enabled }
        guard Set(enabled.map { $0.id }) == Set(sources.keys) else { reconnect(); return }
        enabled.forEach { sources[$0.id]?.reload() }
    }

    /// 用 pid 文件做单实例判断；上一个实例异常退出时（pid 已不存在）会接管。
    /// 重启后 pid 会被系统进程复用（11-16 实例：重启后 475 成了 liveactivitiesd，Kiteline 一直「已有实例」退出、打不开），
    /// 所以除了进程活着，还要它的可执行文件和自己同名才算另一个 Kiteline
    private func claimSingleInstance() -> Bool {
        let lockURL = AppConfig.directoryURL.appendingPathComponent("instance.pid")
        try? FileManager.default.createDirectory(at: AppConfig.directoryURL, withIntermediateDirectories: true)
        if let text = try? String(contentsOf: lockURL, encoding: .utf8),
           let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)),
           pid > 0, pid != getpid(), Self.isKitelineProcess(pid) {
            return false
        }
        try? "\(getpid())".write(to: lockURL, atomically: true, encoding: .utf8)
        return true
    }

    /// pid 活着、且可执行文件名是 Kiteline（11-24 前的版本叫 TARS，升级那一刻新旧两个名字都可能在跑，都算）。
    /// 读不到路径（别的用户的进程等）一律不算
    private static func isKitelineProcess(_ pid: Int32) -> Bool {
        guard kill(pid, 0) == 0 || errno == EPERM else { return false }
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return false }
        let other = URL(fileURLWithPath: String(cString: buf)).lastPathComponent
        let mine = Bundle.main.executableURL?.lastPathComponent ?? ProcessInfo.processInfo.processName
        return other == mine || ["Kiteline", "TARS"].contains(other)
    }

    /// 照某台电脑上存的技能设置改本机的（只改比我们记的不旧的项，连同修改时间）；改完 AgentSkill 会再带给其他连着的电脑
    func adoptSkillSettings(_ items: [String: Any], from source: SourceConnection) {
        DispatchQueue.main.async {
            var probe = self.config.mobile
            let changed = SkillSettings.adopt(items, into: &probe)
            guard !changed.isEmpty else { return }
            Log.write("[\(source.config.displayName)] 技能设置按那台电脑上更晚改的同步：" + changed.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))
            self.updatePreferences { _ = SkillSettings.adopt(items, into: &$0.mobile) }
        }
    }

    func shutdown() {
        sources.values.forEach { $0.stop() }
        sources.removeAll()
        mobile.stop()
    }

    func apply(newConfig incoming: AppConfig) {
        var newConfig = incoming
        SkillSettings.stamp(old: config.mobile, new: &newConfig.mobile)   // 技能开关记下修改时间（几台电脑端以最后改的为准）
        config = newConfig
        config.save()
        AgentSkill.times = newConfig.mobile.skillTimes
        AgentSkill.enabled = newConfig.mobile.installAgentSkill
        AgentSkill.testEnabled = newConfig.mobile.installTestSkill
        AgentSkill.todoEnabled = newConfig.mobile.installTodoSkill
        AgentSkill.stageEnabled = newConfig.mobile.installStageSkill
        AgentSkill.bridgeMod = newConfig.mobile.installBridgeMod
        AgentSkill.usageMod = newConfig.mobile.installUsageMod
        AgentSkill.openCodePlugin = newConfig.mobile.installOpenCodePlugin
        AgentSkill.shrinkImages = newConfig.mobile.shrinkAgentImages
        AgentSkill.compactWindow = newConfig.mobile.compactWindow
        AgentSkill.storage = (newConfig.mobile.storageAuto, newConfig.mobile.storageDays)
        AgentSkill.gitAuto = newConfig.mobile.gitAuto
        AgentSkill.browser = (newConfig.mobile.browserOn, newConfig.mobile.browserMax, newConfig.mobile.browserIdle, newConfig.mobile.browserRecord)
        AgentSkill.device = (newConfig.mobile.deviceMax, newConfig.mobile.deviceIdle)
        mobile.update(config: newConfig.mobile)
        // 端口、令牌可能变了：主窗口的原生对话页跟着重连（没变时什么也不做）
        DispatchQueue.main.async { NativeConversation.setUp() }
        store.config = newConfig
        store.applySourceConfigs(newConfig.sources)
        onConfigChange?(newConfig)
        reconnect()
    }

    func reloadConfigFromDisk() {
        apply(newConfig: AppConfig.load())
    }

    func openConfigFile() {
        let url = AppConfig.fileURL
        if !FileManager.default.fileExists(atPath: url.path) {
            config.save()
        }
        NSWorkspace.shared.open(url)
    }

    func delegateRefresh() {
        onStoreUpdate?(store)
    }

    // MARK: - 来源

    private func rebuildSources() {
        for sourceConfig in config.sources where sourceConfig.enabled {
            let connection: SourceConnection
            switch sourceConfig.kind {
            case .local:
                connection = LocalSource(config: sourceConfig)
            case .ssh:
                connection = RemoteSession(config: sourceConfig)
            case .kiteline:
                connection = KitelineSource(config: sourceConfig)
            }
            connection.delegate = self
            sources[sourceConfig.id] = connection
            store.apply(sourceConfig: sourceConfig, state: .stopped)
        }
    }

    func source(withId id: String) -> SourceConnection? { sources[id] }

    /// 在线的来源（今日动态要逐个去问）
    var liveSources: [SourceConnection] {
        config.sources.compactMap { sources[$0.id] }.filter { $0.state.isLive }
    }

    /// 手动往某个来源部署 watcher（仅 SSH 来源有意义）
    func redeployWatcher(on sourceId: String) {
        (sources[sourceId] as? RemoteSession)?.deployWatcherForcibly()
    }

    /// 菜单/面板用的一行手机端状态
    var mobileStatusLine: String {
        guard config.mobile.enabled else { return "手机访问已关闭" }
        let count = mobile.clientCount
        return count > 0 ? "已连接 \(count) 台手机" : "手机未连接（端口 \(config.mobile.effectiveHTTPSPort)）"
    }

    /// 只改偏好（提醒、发送方式、识别语言…）：保存并生效，不重连来源
    func updatePreferences(_ mutate: (inout AppConfig) -> Void) {
        var next = config
        mutate(&next)
        SkillSettings.stamp(old: config.mobile, new: &next.mobile)   // 技能开关记下修改时间（几台电脑端以最后改的为准）
        config = next
        config.save()
        store.config = next
        AgentSkill.times = next.mobile.skillTimes
        AgentSkill.enabled = next.mobile.installAgentSkill
        AgentSkill.testEnabled = next.mobile.installTestSkill
        AgentSkill.todoEnabled = next.mobile.installTodoSkill
        AgentSkill.stageEnabled = next.mobile.installStageSkill
        AgentSkill.bridgeMod = next.mobile.installBridgeMod
        AgentSkill.usageMod = next.mobile.installUsageMod
        AgentSkill.openCodePlugin = next.mobile.installOpenCodePlugin
        AgentSkill.shrinkImages = next.mobile.shrinkAgentImages
        AgentSkill.compactWindow = next.mobile.compactWindow
        AgentSkill.storage = (next.mobile.storageAuto, next.mobile.storageDays)
        AgentSkill.gitAuto = next.mobile.gitAuto
        AgentSkill.browser = (next.mobile.browserOn, next.mobile.browserMax, next.mobile.browserIdle, next.mobile.browserRecord)
        AgentSkill.device = (next.mobile.deviceMax, next.mobile.deviceIdle)
        mobile.update(config: next.mobile)
        mobile.publishState()   // 快捷短语等设置要同步到已连着的手机
        onConfigChange?(next)
    }

    /// 添加 Remote-SSH 来源：先确认能免密 ssh 过去
    func addSSHSource(host: String, name: String, port: Int? = nil, completion: @escaping (Result<Void, RemoteError>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
            process.arguments = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=8", "-o", "StrictHostKeyChecking=accept-new"]
                + (port.map { ["-p", String($0)] } ?? []) + [host, "command -v python3 >/dev/null && echo TARS_OK"]
            let pipe = Pipe(), errPipe = Pipe()
            process.standardOutput = pipe
            process.standardError = errPipe
            process.standardInput = FileHandle.nullDevice
            var output = "", errors = ""
            do {
                try process.run()
                process.waitUntilExit()
                output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                errors = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            } catch {
                errors = error.localizedDescription
            }
            DispatchQueue.main.async {
                guard output.contains("TARS_OK") else {
                    let reason = errors.split(separator: "\n").last.map(String.init)
                        ?? (process.terminationStatus == 0 ? "远端未安装 python3" : "ssh 退出码 \(process.terminationStatus)")
                    completion(.failure(RemoteError(reason)))
                    return
                }
                var next = self.config
                next.sources.removeAll { $0.id == "ssh:\(host)" }
                var added = SourceConfig.ssh(host: host, name: name.isEmpty ? nil : name)
                added.sshPort = port
                next.sources.append(added)
                self.apply(newConfig: next)
                Log.write("已添加来源：\(host)")
                completion(.success(()))
            }
        }
    }

    func setSource(_ id: String, enabled: Bool) {
        var next = config
        guard let index = next.sources.firstIndex(where: { $0.id == id }) else { return }
        next.sources[index].enabled = enabled
        apply(newConfig: next)
    }

    /// 改来源的显示名（清空 = 用默认名：本机 / 主机名）。手机上、会话里的来源名都跟着变。
    /// 别名以设备所在的电脑为准：互联电脑的来源交给那台去改（对方是老版本、不认改名时才记在本机）
    func renameSource(_ id: String, to name: String) {
        var next = config
        guard let index = next.sources.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if next.sources[index].kind == .kiteline, PeerComputers.shared.renameAtPeer(next.sources[index], to: trimmed) { return }
        guard next.sources[index].name != trimmed else { return }
        next.sources[index].name = trimmed
        apply(newConfig: next)
    }

    /// 互联电脑的来源（kind = .kiteline）跟上对方报的：只增删这一类，名字、停用沿用本机改过的；
    /// 只起停增删的那几个连接，别的来源不重连（apply(newConfig:) 会全部重连）
    /// keepNames：本机记的名字还要沿用的来源（对方是老版本、没有别名；对方有别名的以对方为准，本机不另存）。
    /// namesChanged：对方改了别名（本机配置不变、显示名变了）也要推给手机和界面
    func applyPeerSources(_ desired: [SourceConfig], keepNames: Set<String>? = nil, namesChanged: Bool = false) {
        var next = config
        let existing = Dictionary(next.sources.filter { $0.kind == .kiteline }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let merged = desired.map { item -> SourceConfig in
            var item = item
            if let old = existing[item.id] {
                if keepNames?.contains(item.id) ?? true { item.name = old.name }
                item.enabled = old.enabled; item.pathPrefixes = old.pathPrefixes
            }
            return item
        }
        next.sources = next.sources.filter { $0.kind != .kiteline } + merged
        guard next.sources != config.sources else {
            if namesChanged { onConfigChange?(config); delegateRefresh() }
            return
        }
        config = next
        config.save()
        store.config = next
        store.applySourceConfigs(next.sources)
        let wanted = Set(merged.filter { $0.enabled }.map { $0.id })
        for (id, connection) in sources where connection is KitelineSource && !wanted.contains(id) {
            connection.stop()
            sources.removeValue(forKey: id)
            updateMachineStats(id, nil)
        }
        for item in merged where item.enabled && sources[item.id] == nil {
            let connection = KitelineSource(config: item)
            connection.delegate = self
            sources[item.id] = connection
            store.apply(sourceConfig: item, state: .stopped)
            connection.start()
        }
        onConfigChange?(next)
        delegateRefresh()
    }

    func removeSource(_ id: String) {
        var next = config
        next.sources.removeAll { $0.id == id }
        apply(newConfig: next)
    }

    /// 排障用的一份完整状态
    func diagnostics() -> String {
        var lines: [String] = ["Kiteline \(AppVersion.app) · 观察器 \(AppVersion.watcherScriptVersion)", "来源：\(store.healthLine)", ""]
        lines.append("== 来源 ==")
        for (source, linkState) in sourceSummaries {
            lines.append("• \(source.displayName)（\(source.kind == .local ? "本机" : "ssh \(source.sshHost ?? "")")）→ \(linkState.shortLabel)")
            if let remote = sources[source.id] as? RemoteSession { lines.append("    \(remote.debugCommandLine)") }
        }
        lines.append("")
        lines.append("== 手机访问 ==")
        lines.append("服务：\(mobile.statusText) · HTTPS：\(mobile.secureStatus) · \(mobileStatusLine)")
        lines.append("推送订阅：\(mobile.push.subscriptions.count) · 辅助功能：\(AXIsProcessTrusted() ? "已授权" : "未授权") · 语音识别：\(Transcriber.status)")
        lines.append("")
        lines.append("== 会话（\(store.records.count)）==")
        for record in store.records {
            let s = record.snapshot
            lines.append("• [\(record.sourceName)] \(s.displayTitle)（\(s.name)）[\(s.act.label)] \(s.cwdShort) · \(s.entrypoint ?? "?")")
            if let reason = s.blockingDescription { lines.append("    等待：\(reason)") }
        }
        lines.append("")
        lines.append("== 日志尾部 ==")
        lines.append(Log.tail(60))
        return lines.joined(separator: "\n")
    }

    /// 重置配对令牌：所有已配对的手机都要重新配对
    func resetMobileToken() {
        var next = config
        next.mobile.token = MobileConfig.makeToken()
        DeviceStore.shared.revokeAll()
        mobile.disconnectAll()
        apply(newConfig: next)
        Log.write("已重置手机配对令牌")
    }

    var sourceSummaries: [(config: SourceConfig, state: LinkState)] {
        config.sources.map { ($0, sources[$0.id]?.state ?? .stopped) }
    }

    // MARK: - 通知点击

    func handleNotificationTap(sessionKey: String?) {
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.post(name: .ccpulseShowPanel, object: nil,
                                        userInfo: sessionKey.map { ["sessionKey": $0] } ?? [:])
    }

    // MARK: - 回复路由（Mac 面板上的回复框）

    /// 面板回复框：精确投递到会话所在窗口，只预填不提交（面板上还能再看一眼）
    func sendReply(_ text: String, to record: SessionRecord, completion: @escaping (Delivery.Outcome) -> Void) {
        Delivery.send(text: text, attachments: [], to: record, source: sources[record.sourceId],
                      submit: false, completion: completion)
    }

    /// 只发一个回车（用于接受确认）
    func sendEnter(to record: SessionRecord, completion: @escaping (Delivery.Outcome) -> Void) {
        Delivery.press(key: "enter", record: record, source: sources[record.sourceId], completion: completion)
    }

    func jumpToWorkspace(for record: SessionRecord) {
        Actions.jumpToWorkspace(record: record, config: config)
    }

    // MARK: - 手机端数据

    /// 手机上会话列表需要的全部数据
    func mobileStatePayload() -> [String: Any] {
        let sessions: [[String: Any]] = store.records.map { record in
            let snap = record.snapshot
            var item: [String: Any] = [
                "key": record.key,
                "sessionId": snap.sessionId,
                "sourceId": record.sourceId,
                "sourceName": record.sourceName,
                "sourceKind": record.kind.rawValue,
                "name": snap.name,
                "title": snap.displayTitle,
                "cwd": snap.cwd,
                "cwdShort": snap.cwdShort,
                "activity": snap.act.rawValue,
                "entrypoint": snap.entrypoint ?? "",
                "agent": snap.agentID,
                "canReply": snap.canReply(local: record.kind == .local),
            ]
            if let seat = Groups.shared.seatOf(record.key) { item["seatOf"] = seat }   // Kiteline 为群开的会话：各端默认不放进会话列表
            if let value = snap.reason { item["reason"] = value }
            if let value = snap.branch, !value.isEmpty { item["branch"] = value }
            if let value = snap.worktree, !value.isEmpty { item["worktree"] = value }
            if let value = snap.activityText { item["activityText"] = value }
            // 任务做到第几步（忙、等确认时才有）；任务阶段技能关着时只有「正在调哪个工具」，单独放 doing（老版本的手机、小程序不认识就不显示）
            if let stage = snap.liveStage { if stage.doing { item["doing"] = stage.doingPayload } else { item["stage"] = stage.payload } }
            if let goal = snap.goal, goal.valid { item["goal"] = goal.payload }   // 目标（/goal）：在做的、结束不久的
            // 排队等 Claude 读的消息（输入框上方的排队列表）；没有这个字段 = 改不了（老 mod），客户端只看本地记下的
            if let queue = snap.queue {
                item["queue"] = queue.map { q -> [String: Any] in
                    var row: [String: Any] = ["id": q.id, "text": q.text]
                    if q.paused == true { row["paused"] = true }
                    return row
                }
            }
            if let value = snap.message { item["preview"] = value }
            if let effort = snap.effort {
                if let level = effort.effort { item["effort"] = level }
                if let on = effort.ultracode { item["ultracode"] = on }
                if let mode = effort.mode { item["permissionMode"] = mode }
            }
            if let options = snap.agentOptions { item["agentOptions"] = options.payload }   // Codex 的模型、强度、模式（现在用的 + 能选的）
            if let count = snap.subagents, count > 0 { item["subagents"] = count }
            if snap.readOnly == true { item["readOnly"] = true }   // 只能看、不能远程操作（Proma 这类）
            if let reason = snap.readOnlyReason, !reason.isEmpty {
                item["readOnlyReason"] = reason
                if let english = snap.readOnlyReasonEn, !english.isEmpty { item["readOnlyReasonEn"] = english }
            }
            // 终端（term）开在会话所在的机器上，哪家 agent 的会话都能开；只有这一版起的电脑端才有，手机见到才显示终端按钮
            item["caps"] = snap.capsPayload + ["term"]
            // 开着的终端：会话所在那台上的 + 开在别的电脑上、挂在这个会话下的（term run --on）
            let terminals = (snap.terminals ?? 0) + TermRelay.shared.count(record.key)
            if terminals > 0 { item["terminals"] = terminals }
            if let browser = BrowserRelay.shared.payload(snapshot: snap.browser, sessionId: snap.sessionId,
                                                         local: record.kind == .local || !AgentSkill.browserOnClient) { item["browser"] = browser }   // agent 在用 Kiteline 的浏览器：对话页浮出实时画面小窗
            if let options = snap.pendingOptions, !options.isEmpty, snap.act == .waiting { item["pendingOptions"] = options.map(\.payload) }
            if let error = snap.error, snap.act == .idle {
                item["error"] = error.display
                item["errorKind"] = error.kind
                if error.kind == "limit", let resume = LimitResume.shared.payload(record.key) { item["autoResume"] = resume }
            }
            if let value = snap.blockingDescription, snap.act == .waiting { item["blocking"] = value }
            if let value = snap.pendingTool { item["pendingTool"] = value }
            if let value = snap.askHidden, snap.act == .waiting { item["askHidden"] = value }
            if let value = snap.transcriptUpdatedAt ?? snap.statusUpdatedAt ?? snap.updatedAt { item["updatedAt"] = value }
            if let value = snap.startedAt { item["startedAt"] = value }
            // 新消息怎么算（各端）：最后一次在任何一端看过的时间；最近一轮是别的会话来信引起的（会话之间的往来，不算给你的新消息）
            if let value = IdleClose.shared.viewedAt(record.key) { item["viewedAt"] = value }
            if snap.fromPeer { item["fromPeer"] = true }
            if let usage = snap.usage { item["usage"] = usage.payload }
            if Hosted.hostable(record) { item["hostable"] = true }   // 能转到后台运行（会话页提示「支持后台托管」）
            // 开着后台运行却起不来、改在 VS Code 中打开的：会话页顶上说原因和办法
            if let issue = Hosted.issue(for: record) { item["hostedIssue"] = issue.payload }
            return item
        }
        let sourceList: [[String: Any]] = store.sourceConfigs.map { source in
            let linkState = store.sourceStates[source.id] ?? .stopped
            var item: [String: Any] = ["id": source.id, "name": source.displayName, "kind": source.kind.rawValue,
                                       "online": linkState.isLive, "status": linkState.shortLabel]
            // 这台能后台运行 Claude Code 时才带：on / off（远端按设备开，本机默认开，见 Hosted）
            if Hosted.capable(source) { item["hosted"] = Hosted.on(source.id) ? "on" : "off" }
            if let issue = Hosted.issue(source.id) { item["hostedIssue"] = issue.payload }   // 最近一次后台启动没成功的原因
            return item
        }
        return [
            "ok": true,
            "host": Host.current().localizedName ?? "电脑",
            "version": AppVersion.app,
            "submitOnSend": config.mobile.submitOnSend,
            "quickReplies": config.mobile.quickReplies,
            "watch": config.mobile.watch.payload,
            "me": Profile.mePayload(config.mobile),
            "muted": config.mobile.mutedSessions,
            "pinned": config.mobile.pinnedSessions,
            "marked": config.mobile.markedSessions,
            "quietActive": config.mobile.inQuietHours(),
            "sources": sourceList,
            "alerts": EditorAlerts.shared.payload,
            "sessions": Relay.shared.merge(sessions),   // 接力过的会话只留原会话那一行（见 Relay）
            "agents": PluginStore.shared.agentCards,
            "faces": AgentFaces.shared.payload,
            // 这版电脑端能做的（手机按它决定给不给入口）：files = 收手机发来的文件（PDF、Excel……）、按路径取回文件
            // groups = 会话群（拉群、群里发言、历史群恢复）；groupMedia = 群里能发图、文件；
            // hostUpdate = 手机上能看这台电脑的新版本、让它下载安装和重启（/api/host-update）
            // hostedSetup = 远端电脑上后台运行 Claude Code：按设备检测出口、开关，把会话转到后台（/api/hosted/*）
            // translate = 能代手机翻译消息（/api/translate）；translateLocal = 能只在电脑本机翻（macOS 26 起的系统翻译）
            // renameSource = 手机能给设备起别名（/api/sources/rename，记在设备所在的电脑上）
            // center = 有调度中心（/api/center：agent 开的浏览器、模拟器、调度日志；12-11 先只有 Mac 有，Windows / Linux 做好后再加）
            // platform：这台电脑是哪一端（macos / windows / linux）。Mac 以前不带（手机把「没带」当 Mac），12-11 起明确写上，
            // 手机按它和 features 决定展示哪些功能
            "platform": "macos",
            // editorWindows = 能列出、关掉没有会话在运行的 VS Code 窗口（/api/editor/windows，hosted.closeEditor 是自动关的开关）
            "features": ["files", "groups", "groupMedia", "groupRoles", "groupBoard", "groupTemplates", "groupPrompts", "limitResume", "groupSteer", "hostUpdate", "share", "dirs", "hostedSetup", "translate", "brag", "renameSource", "restart", "editorWindows", "favoriteEdit", "newSessionOnce", "fileCards", "folder", "gitEnable", "center", "relay", "relay2", "relayBack", "relayFork", "relayProject"]
                + (HostTranslate.localAvailable ? ["translateLocal"] : []),
            "hosted": ["tipOff": config.mobile.hostedTipOff, "closeEditor": config.mobile.hostedCloseEditor],
        ]
    }

    /// 某台机器报来新的性能数据（nil = 断开了，清掉）：记下，推给手机和 Mac 主窗口（主线程）
    func updateMachineStats(_ sourceId: String, _ stats: [String: Any]?) {
        if let stats {
            machineStats[sourceId] = stats
        } else if machineStats.removeValue(forKey: sourceId) == nil {
            return
        }
        var payload: [String: Any] = ["id": sourceId]
        if let stats { payload["stats"] = stats }
        mobile.publish(event: "sys", payload: payload)
    }
}

extension Notification.Name {
    static let ccpulseShowPanel = Notification.Name("ccpulse.showPanel")
}

extension AppState {
    /// 标记 / 取消标记会话（新标记的排在标记里的最前）
    func setMarked(_ key: String, _ on: Bool) {
        guard on != config.mobile.markedSessions.contains(key) else { return }
        updatePreferences { config in
            config.mobile.markedSessions.removeAll { $0 == key }
            if on { config.mobile.markedSessions.insert(key, at: 0) }
            config.mobile.markedSessions = Array(config.mobile.markedSessions.prefix(50))
        }
        KitelineModel.shared.refresh()
    }

    /// 会话从列表里消失（关掉、结束了）：一分钟后还没回来、它那台机器也还连着，就取消标记。
    /// 等一会儿是怕 VS Code 重新加载窗口这类短暂消失又回来的，把标记弄丢
    func sessionsDisappeared(_ gone: [SessionRecord]) {
        let marked = gone.filter { config.mobile.markedSessions.contains($0.key) }
        guard !marked.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            guard let self else { return }
            for record in marked where self.store.record(withKey: record.key) == nil && self.sources[record.sourceId]?.state.isLive == true {
                self.setMarked(record.key, false)
            }
        }
    }
}

extension AppState: SessionStoreDelegate {
    func sessionStoreDidUpdate(_ store: SessionStore) {
        Relay.shared.scan(hostedOnly: true)
        onStoreUpdate?(store)
        IdleClose.shared.storeUpdated(store.records)
        mobile.publishState()
    }

    func sessionStore(_ store: SessionStore, didLose records: [SessionRecord]) {
        sessionsDisappeared(records)
    }

    func sessionStore(_ store: SessionStore, wantsNotificationFor record: SessionRecord, transition: SessionTransition) {
        Log.write("提醒 \(record.sourceName)/\(record.snapshot.name)：\(transition)")
        // 静音的会话：Mac 上也不弹结论、目标的通知（需要确认的照弹）
        let quiet: Bool
        switch transition {
        case .concluded, .goalEnded: quiet = config.mobile.mutedSessions.contains(record.key)
        default: quiet = false
        }
        if !quiet {
            NotificationCenterBridge.shared.deliver(record: record, transition: transition, config: config)
        }
        switch transition {
        case .needsAttention(let reason):
            mobile.notify(kind: "attention", title: record.snapshot.displayTitle, body: reason, key: record.key)
        case .concluded(let message):
            if let error = record.snapshot.error {
                // 不是结论，是 Claude 出错停下了（用量上限、上下文太长、接口过载…）
                mobile.notify(kind: "error", title: record.snapshot.displayTitle, body: error.display, key: record.key)
            } else {
                mobile.notify(kind: "conclusion", title: record.snapshot.displayTitle, body: message, key: record.key)
            }
        case .goalEnded(let goal):
            mobile.notifyGoal(title: record.snapshot.displayTitle, head: GoalText.head(goal.state),
                              body: goal.pushBody(english: false), bodyEn: goal.pushBody(english: true), key: record.key)
        default:
            return
        }
    }
}

extension AppState: SourceConnectionDelegate {
    func source(_ source: SourceConnection, didChange state: LinkState) {
        PeerComputers.shared.tap(sourceId: source.config.id, kind: source.config.kind, state: state)
        store.apply(sourceConfig: source.config, state: state)
        if case .failed = state {
            store.dropSessions(from: source.config.id)
        }
        if !state.isLive { updateMachineStats(source.config.id, nil) }
        if state.isLive {
            DispatchQueue.main.async { PeerLinks.shared.backfill(source) }
            // 刚连上：把 agent 的待办给它一份（agent 在这台电脑上 todo list / done 用得上）
            Todos.shared.pushToAgents(only: source)
            // 会话群的名单也给一份（group say / info 核对成员）
            Groups.shared.pushToAgents(only: source)
            // 工单模式：本机 watcher 连上就带着钥匙串里的密钥开起来（见 Desk）
            Desk.shared.sourceLive(source)
        }
    }

    func source(_ source: SourceConnection, didReceive event: WatcherEvent) {
        // 本机自己的来源：照抄给互联的别的 Kiteline 电脑（它们在收这台的会话）
        PeerComputers.shared.tap(sourceId: source.config.id, kind: source.config.kind, raw: event.raw)
        switch event.kind {
        case "sys":
            var stats = event.raw
            stats.removeValue(forKey: "event")
            DispatchQueue.main.async { self.updateMachineStats(source.config.id, stats) }
        case "agent_queue_results":
            guard let results = event.raw["results"] as? [String: String] else { return }
            DispatchQueue.main.async { Groups.shared.queueResults(results) }
        case "agent_queue_ready":
            guard source.config.kind != .kiteline, let sid = event.raw["sessionId"] as? String,
                  let qid = event.raw["qid"] as? String, qid.hasPrefix("kq-") else { return }
            DispatchQueue.main.async {
                guard let record = self.store.record(withKey: "\(source.config.id)#\(sid)"),
                      !Relay.shared.superseded(record.key), Delivery.viaAgent(record) else { return }
                Delivery.queue(action: "flush", qid: qid, text: nil, dir: nil, record: record, source: source) { result in
                    if !result.ok && !result.gone { Log.write("排队消息未能送达，已暂停自动发送") }
                }
            }
        case "skill_settings":
            // 那台电脑上存的技能设置比我们新（别的电脑端改得更晚）：照它改（见 SkillSettings）
            guard source.config.kind != .kiteline, let items = event.raw["items"] as? [String: Any] else { return }
            adoptSkillSettings(items, from: source)
        case "plugin_error", "plugin_retired":
            // Agent 插件出错：弹窗问要不要发报告；外部插件被 watcher 停用了，本机的文件退回上一版本（别的电脑的插件由那台自己管）
            guard source.config.kind != .kiteline else { return }
            DispatchQueue.main.async { PluginStore.shared.handle(event, from: source) }
        case "peers":
            // 会话之间的消息：换成会话 key 记下，转给手机（Mac 主窗口也经同一条实时连接收到）
            let raw = event.raw["links"] as? [[String: Any]] ?? []
            DispatchQueue.main.async {
                let links = PeerLinks.shared.ingest(sourceId: source.config.id, raw)
                if !links.isEmpty { self.mobile.publish(event: "peers", payload: ["links": links]) }
            }
        case "term", "term_exit", "term_open", "term_meta":
            // 会话里的终端：输出、结束、agent 新开的（term run）转给手机和主窗口，键与会话列表里的 key 一致；
            // 开在别的电脑上的（term run --on）归到发起的会话下、输出转回发起那台（见 TermRelay）
            TermRelay.shared.event(event.kind, event.raw, from: source)
        case "browser_state":
            // 本机 watcher 开着的浏览器：远端会话（浏览器开在这台电脑上）的小窗靠它补地址、标题
            if source.config.kind == .local { BrowserRelay.shared.update(event.raw) }
        case "device_frame":
            // 调度中心在看的模拟器画面（按设备发，不经会话）：编号换成调度中心里那一项的
            guard let deviceKey = event.raw["key"] as? String else { return }
            var payload = event.raw
            payload.removeValue(forKey: "event")
            // target 有值（不在调度中的浏览器 x:<进程号>）就直接用，没有的是模拟器 d:<设备 key>
            payload["key"] = MobileServer.centerID(source.config.id, event.raw["target"] as? String ?? "d:" + deviceKey)
            DispatchQueue.main.async { self.mobile.publish(event: "center_frame", payload: payload) }
        case "browser_frame", "browser_ask":
            // 会话浏览器：画面（有人在看时才有）原样转给手机和主窗口；agent 请用户接管时按「需要确认」提醒。
            // 远端会话的画面是本机 watcher 推的：按会话 id 找到它的 key
            guard let sessionId = event.raw["sessionId"] as? String else { return }
            let key = BrowserRelay.shared.key(source: source, sessionId: sessionId)
            var payload = event.raw
            payload.removeValue(forKey: "event")
            payload.removeValue(forKey: "sessionId")
            payload["key"] = key
            DispatchQueue.main.async {
                self.mobile.publish(event: event.kind, payload: payload)
                if event.kind == "browser_ask", let record = self.store.record(withKey: key) {
                    let note = (event.raw["note"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    self.mobile.notify(kind: "attention", title: record.snapshot.displayTitle,
                                       body: note.isEmpty ? "请接管浏览器" : "请接管浏览器：\(note)", key: key)
                }
            }
        case "desk", "desk_push", "desk_assign", "desk_followup":
            // 工单模式（引擎在本机 watcher 里）：有变化、要推送、新工单要开处理会话
            Desk.shared.event(event, from: source)
        case "term_run":
            TermRelay.shared.run(event.raw, from: source)
        case "term_run_cancel":
            TermRelay.shared.cancel(event.raw, from: source)
        case "live":
            // 正在生成的文字（逐字显示，见 watcher 的 LiveTap）：原样转给手机和主窗口，键换成会话 key
            guard let sessionId = event.raw["sessionId"] as? String else { return }
            var payload = event.raw
            payload.removeValue(forKey: "event")
            payload.removeValue(forKey: "sessionId")
            payload["key"] = "\(source.config.id)#\(sessionId)"
            DispatchQueue.main.async {
                if Relay.shared.handedAt("\(source.config.id)#\(sessionId)") != nil { return }   // 已经交给别的 agent 接着做：原会话后来冒出的不再显示
                self.mobile.publish(event: "live", payload: payload)
                Relay.shared.mirror("live", key: "\(source.config.id)#\(sessionId)", payload: payload)   // 接手的会话：按原会话再发一份
            }
        case "entries", "reset":
            // 对话增量直接转给手机，键与会话列表里的 key 一致
            guard let sessionId = event.raw["sessionId"] as? String else { return }
            let key = "\(source.config.id)#\(sessionId)"
            DispatchQueue.main.async {
                if event.kind == "entries" {
                    // 交出去以后原会话冒出的不再显示（见 Relay.handedAt）
                    let items = Relay.shared.afterHandoff(key, event.raw["items"] as? [[String: Any]] ?? [])
                    if items.isEmpty { return }
                    let own = Relay.shared.ownItems(key, items)
                    if !own.isEmpty { self.mobile.publish(event: "entries", payload: ["key": key, "items": own]) }
                    Relay.shared.mirror("entries", key: key, payload: ["key": key, "items": items])   // 接手的会话：按原会话再发一份
                    self.agentItems(key: key, items: items)
                } else {
                    self.mobile.publish(event: "reset", payload: ["key": key])
                    Relay.shared.mirror("reset", key: key, payload: ["key": key])
                }
            }
        default:
            if event.kind == "hello" {
                Groups.shared.noteHello(sourceId: source.config.id, raw: event.raw)
                Desk.shared.noteHello(sourceId: source.config.id, raw: event.raw)
            }
            DispatchQueue.main.async {
                self.store.apply(sourceConfig: source.config, event: event)
                // 早先记的 agent 待办没有项目目录、agent：会话还在的趁这时补上（按项目 / 按 Agent 分组用）
                if event.kind == "snapshots" {
                    Todos.shared.fillSessionMeta()
                    // 会话群：成员开了 / 关了，排着的群消息接着投或改成恢复时补上
                    Groups.shared.sessionsChanged()
                    // 工单的处理会话等你确认：工单标要你介入
                    Desk.shared.sessionsChanged()
                }
            }
        }
    }

    /// agent 经 watcher 子命令主动发来的：图推到手机锁屏；要用户做的事（todo --user）记成提示、推一条问「现在处理 / 加入待办」；
    /// agent 自己的待办（todo）记进「agent 的待办」、更新（todo start / progress / done）按编号改，都不推送；关键信息（keyinfo）推一条，不带具体的值
    private func agentItems(key: String, items: [[String: Any]]) {
        let record = store.record(withKey: key)
        let title = record?.snapshot.displayTitle ?? "会话"
        let speaker = Agents.info(record?.snapshot.agentID).speaker
        for item in items {
            switch item["t"] as? String {
            case "agent_image":
                // 回别的会话来信的那一轮里发的图：是会话之间的往来，对话里照常显示，不推送
                guard record?.snapshot.fromPeer != true else { continue }
                let caption = item["text"] as? String ?? ""
                mobile.notify(kind: "image", title: title, body: caption.isEmpty ? "\(speaker) 发来一张图片" : caption, key: key)
            case "agent_page":
                // agent 发来的网页（send-page）：同发图，推一条（推送开关也跟发图走）
                guard record?.snapshot.fromPeer != true else { continue }
                let caption = item["caption"] as? String ?? ""
                let name = item["title"] as? String ?? "网页"
                mobile.notify(kind: "image", title: title, body: caption.isEmpty ? "\(speaker) 发来网页「\(name)」" : "\(name)：\(caption)", key: key)
            case "agent_todo":
                guard let id = item["id"] as? String, let text = item["text"] as? String, !text.isEmpty else { continue }
                let ts = Digest.number(item["ts"])
                let detail = item["detail"] as? String ?? ""
                if item["forUser"] as? Bool == true {
                    if Todos.shared.suggestForUser(key: key, itemId: id, title: title, machine: record?.sourceName, ts: ts > 0 ? ts : nil,
                                                   text: text, detail: detail, ref: item["ref"] as? String ?? "") {
                        mobile.notify(kind: "todo", title: title, body: "需要你处理：\(text)", key: key)
                    }
                } else {
                    Todos.shared.addAgentTask(key: key, itemId: id, text: text, detail: detail, ref: item["ref"] as? String ?? "", ts: ts > 0 ? ts : nil)
                }
            case "agent_todo_update":
                guard let ref = item["ref"] as? String, !ref.isEmpty else { continue }
                if ref.hasPrefix("u-") {
                    // agent 撤回给你的提醒（todo done u-xxxxxx "原因"）：你已经处理好、或者不需要了。静默，不推送
                    if item["status"] as? String == "done" {
                        Todos.shared.resolveAsk(ref: ref, note: item["progress"] as? String ?? "", key: key)
                    }
                    continue
                }
                Todos.shared.updateAgentTask(ref: ref, status: item["status"] as? String ?? "doing", progress: item["progress"] as? String ?? "", key: key)
            case "agent_key":
                let name = item["title"] as? String ?? ""
                mobile.notify(kind: "keyinfo", title: title, body: "\(speaker) 发来关键信息：\(name)。可在对话中查看、收藏。", key: key)
            case "group_say", "group_op":
                // 发到会话群的（watcher 的 group say）、负责人调整成员（group role）：转给群里其他会话 / 改名单
                Groups.shared.agentSaid(key: key, item: item)
            case "ticket_done":
                // 工单的处理会话交付（ticket done）：转给工单引擎 → 待发版、推送团队
                Desk.shared.delivered(key: key, item: item)
            default:
                continue
            }
        }
    }

    func source(_ source: SourceConnection, didLog message: String) {
        Log.write("[\(source.config.displayName)] \(message)")
    }
}
