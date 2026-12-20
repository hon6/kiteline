import Foundation

/// 给各家编程 agent 装技能：截图（screenshots）、网页测试报告（playwright）、待办与关键信息（todos）、任务阶段（stages）。
///
/// 技能正文和装到哪由 watcher 管（watcher/kiteline-watch.py 的 SKILLS_BUILTIN，是一份 JSON 数据，可经插件索引下发新版）：
/// 每台电脑上的 watcher 自己装到这台电脑上各家 agent 的技能目录（Claude Code、Codex、DeepSeek Harness、Qwen Code；
/// OpenCode 读 Claude 的那份），带版本标记，关掉的按标记删。
/// 这里只把设置里哪几个开着经环境变量 CCPULSE_SKILLS 带给 watcher（本机、远端都是）；开关一变，让在线的 watcher 当场照着装 / 删。
enum AgentSkill {
    /// 由 AppState 按配置设置；来源对象拿不到完整配置，用这几个开关传进来
    static var enabled = true { didSet { if enabled != oldValue { syncLive() } } }
    static var testEnabled = true { didSet { if testEnabled != oldValue { syncLive() } } }
    static var todoEnabled = true { didSet { if todoEnabled != oldValue { syncLive() } } }
    static var stageEnabled = true { didSet { if stageEnabled != oldValue { syncLive() } } }
    /// Claude Code 的两个插件（后台送达、额度记录）：关了在技能列表里带 nobridge / nousage，watcher 按标记删（老电脑端不带标记 = 照旧装）
    static var bridgeMod = true { didSet { if bridgeMod != oldValue { syncLive() } } }
    static var usageMod = true { didSet { if usageMod != oldValue { syncLive() } } }
    /// 节省 token（设置 → 节省 token，都默认关）：图片先缩小再给 agent 看；上下文到多少 token 自动整理（0 = 不设）。
    /// 和技能同一条通道带给 watcher（images、compact:<N>，见 ccpulse-watch.py 的 sync_savers）
    static var shrinkImages = false { didSet { if shrinkImages != oldValue { syncLive() } } }
    static var compactWindow = 0 { didSet { if compactWindow != oldValue { syncLive() } } }
    /// 使用 Git 控制版本：随技能那条通道（CCPULSE_SKILLS 里的 git）带给 watcher，没有 Git 的项目自动建本地仓库
    static var gitAuto = true { didSet { if gitAuto != oldValue { syncLive() } } }
    /// 给 OpenCode 装 Kiteline 插件（watcher 来装，见 ccpulse-watch.py 的 install_opencode_plugin）：同样由 AppState 按配置设置
    static var openCodePlugin = true
    /// 会话浏览器（设置 → Agent 浏览器）：开在哪（client 用户这台电脑 / server agent 所在的电脑）、最多几个、空闲几分钟回收。
    /// 开在哪变了要重连远端（ssh 的反向转发和远端 watcher 的环境变量都在启动时定）；上限、回收时间当场告诉在线的 watcher
    /// 存储清理（设置 → 存储）：自动清开不开、超过几天没用的清；经环境变量带给 watcher（下次启动 watcher 时生效），Mac 自己的图片缓存由 StorageCleaner 按同一设置清
    static var storage: (auto: Bool, days: Int) = (true, 14)
    static var browser: (on: String, max: Int, idle: Int, record: Bool) = ("client", 4, 10, true) {
        didSet {
            guard browser != oldValue else { return }
            let placeChanged = browser.on != oldValue.on
            DispatchQueue.main.async {
                for source in AppState.shared.liveSources {
                    if placeChanged, source.config.kind != .local {
                        source.reload()   // 换进程：ssh 的反向转发和远端的环境变量跟着换
                    } else {
                        source.request(["cmd": "browser_config", "max": browser.max, "idle": browser.idle, "record": browser.record], timeout: 10) { _ in }
                    }
                }
                AppState.shared.mobile.publishState()
            }
        }
    }
    /// 模拟器（设置 → 模拟器）：最多同时开几台（0 = 自动，各台电脑按自己的内存定）、持有的会话多少分钟没用就收回。
    /// 启动 watcher 时经环境变量带过去，改了当场告诉在线的 watcher（device_config）
    static var device: (max: Int, idle: Int) = (0, 30) {
        didSet {
            guard device != oldValue else { return }
            DispatchQueue.main.async {
                for source in AppState.shared.liveSources {
                    source.request(["cmd": "device_config", "max": device.max == 0 ? "auto" : String(device.max), "idle": device.idle],
                                   timeout: 10) { _ in }
                }
            }
        }
    }
    /// 按内存建议最多同时开几台模拟器（同 watcher 的 device_suggest）：给系统、编辑器、agent 留 8 GB，其余按每台约 2.5 GB，1～6 台
    static func deviceSuggest(memoryMB: Double = Double(ProcessInfo.processInfo.physicalMemory) / 1_048_576) -> Int {
        max(1, min(6, Int((memoryMB - 8192) / 2560)))
    }
    /// 远端会话的浏览器开在用户这台电脑上（远端 watcher 不起浏览器，经 ssh 反向转发接回来）
    static var browserOnClient: Bool { browser.on != "server" }

    /// 各项开关的修改时间（MobileConfig.skillTimes），和技能一起带给 watcher（见 SkillSettings）
    static var times: [String: Double] = [:]

    /// 开着的技能（id 同 watcher 的技能数据）
    static var skillIds: [String] {
        // 在会话终端里跑命令（term run）、用 Kiteline 的浏览器（browser，也让 Playwright MCP 连它）跟着主技能开关：不另设开关
        // 拆开写：一个长表达式里串太多三目，编译器类型检查超时
        var ids: [String] = enabled ? ["screenshots", "terminal", "browser"] : []
        if testEnabled { ids.append("playwright") }
        if todoEnabled { ids.append("todos") }
        if stageEnabled { ids.append("stages") }
        if shrinkImages { ids.append("images") }
        if compactWindow > 0 { ids.append("compact:\(compactWindow)") }
        if gitAuto { ids.append("git") }
        if !bridgeMod { ids.append("nobridge") }
        if !usageMod { ids.append("nousage") }
        return ids
    }

    /// 启动 watcher 时带的环境变量：哪些技能开着；OpenCode 插件关掉了就让它删掉装过的
    static var watcherEnvironment: [String: String] {
        // 设置 → 插件里关掉的插件也随环境变量带过去（本机、远端都走这里）
        var env = (openCodePlugin ? [:] : ["CCPULSE_OPENCODE_PLUGIN": "0"]).merging(PluginStore.shared.watcherEnvironment) { _, new in new }
        if manages {
            env["CCPULSE_SKILLS"] = skillIds.joined(separator: ",")
            env["CCPULSE_SKILLS_AT"] = SkillSettings.encode(times)   // 可以是空的：空 = 都没改过，也要带（不带 = 老电脑端，照旧各装各的）
        }
        env["CCPULSE_BROWSER_MAX"] = String(browser.max)
        env["CCPULSE_BROWSER_IDLE"] = String(browser.idle)
        env["CCPULSE_BROWSER_REC"] = browser.record ? "1" : "0"
        env["CCPULSE_DEVICE_MAX"] = String(device.max)   // 0 = 自动（watcher 按那台电脑的内存定）
        env["CCPULSE_DEVICE_IDLE"] = String(device.idle)
        env["CCPULSE_STORAGE_AUTO"] = storage.auto ? "1" : "0"   // 存储清理：watcher 每天自动清超过 N 天没用的浏览器数据等
        env["CCPULSE_STORAGE_DAYS"] = String(storage.days)
        // 测试实例的入口不用 9339（见 BrowserRelay.gatePort）
        if BrowserRelay.gatePort != 9339 { env["CCPULSE_BROWSER_PORT"] = String(BrowserRelay.gatePort) }
        return env
    }

    /// 隔离的测试实例不动这台电脑真的技能目录（不带 CCPULSE_SKILLS 的 watcher 不装也不删）；测技能本身时用 KITELINE_SKILL_TEST=1 放开
    private static var manages: Bool {
        !AppConfig.isolated || ProcessInfo.processInfo.environment["KITELINE_SKILL_TEST"] == "1"
    }

    /// 在线的 watcher 马上照新开关装 / 删（不在线的下次连上时按环境变量来）。AppState 初始化时也会走到这里，所以放到下一轮再取
    private static func syncLive() {
        guard manages else { return }
        DispatchQueue.main.async {
            for source in AppState.shared.liveSources {
                source.request(["cmd": "skills", "enabled": skillIds, "at": times.mapValues { Int64($0) }], timeout: 20) { result in
                    switch result {
                    case .failure(let error): Log.write("[\(source.config.displayName)] 同步技能失败：\(error)")
                    case .success(let reply):
                        // 那台电脑上存的设置比我们新（别的电脑端改得更晚）：照它改
                        if let items = reply["settings"] as? [String: Any], !items.isEmpty { AppState.shared.adoptSkillSettings(items, from: source) }
                    }
                }
            }
        }
    }
}

/// 技能开关以最后改的为准（12-12）：几台电脑端连着同一台电脑时，原来各按各的设置装 / 删，开着的一台装上、关着的一台一连上就删掉，来回打架
/// （每删一次、装一次，Claude Code 都给那台电脑上所有开着的会话发一条插件重载通知）。现在每项记下修改时间、随技能带给 watcher，
/// 那台电脑上存一份每项最新的，装 / 删按它来；存的比这里新时 watcher 发 skill_settings，这里照着改（连同修改时间，不会再顶回去），
/// 改完再经 syncLive 带给连着的其他电脑，几台电脑、几个电脑端最后都是最新那份。
enum SkillSettings {
    /// 项名同 watcher 的 SKILL_SETTING_KEYS；值一律折成整数比较（开关 1 / 0，compact 是自动整理的窗口）
    static let defaults: [String: Int] = ["skills": 1, "playwright": 1, "todos": 1, "stages": 1, "bridge": 1, "usage": 1,
                                          "images": 0, "compact": 0, "git": 1]

    static func values(_ m: MobileConfig) -> [String: Int] {
        ["skills": m.installAgentSkill ? 1 : 0, "playwright": m.installTestSkill ? 1 : 0, "todos": m.installTodoSkill ? 1 : 0,
         "stages": m.installStageSkill ? 1 : 0, "bridge": m.installBridgeMod ? 1 : 0, "usage": m.installUsageMod ? 1 : 0,
         "images": m.shrinkAgentImages ? 1 : 0, "compact": m.compactWindow, "git": m.gitAuto ? 1 : 0]
    }

    static func set(_ key: String, _ value: Int, in m: inout MobileConfig) {
        switch key {
        case "skills": m.installAgentSkill = value != 0
        case "playwright": m.installTestSkill = value != 0
        case "todos": m.installTodoSkill = value != 0
        case "stages": m.installStageSkill = value != 0
        case "bridge": m.installBridgeMod = value != 0
        case "usage": m.installUsageMod = value != 0
        case "images": m.shrinkAgentImages = value != 0
        case "compact": m.compactWindow = [200_000, 300_000, 400_000].contains(value) ? value : 0
        case "git": m.gitAuto = value != 0
        default: break
        }
    }

    static var nowMs: Double { (Date().timeIntervalSince1970 * 1000).rounded() }

    /// 保存设置前：值变了、修改时间没被一起改（不是照别的电脑改的）的项记成现在
    static func stamp(old: MobileConfig, new: inout MobileConfig) {
        let before = values(old), after = values(new)
        let now = nowMs
        for (key, value) in after where before[key] != value && old.skillTimes[key] == new.skillTimes[key] {
            new.skillTimes[key] = now
        }
    }

    /// 升级到带修改时间的版本：和默认值不一样的项是用户改过的，记成现在（比别的电脑端没改过的默认值新）。返回是否改了
    static func migrate(_ m: inout MobileConfig) -> Bool {
        let now = nowMs
        var changed = false
        for (key, value) in values(m) where value != defaults[key] && m.skillTimes[key] == nil {
            m.skillTimes[key] = now
            changed = true
        }
        return changed
    }

    /// watcher 发来的 {项: {value, at}}：比我们记的不旧的项照着改。返回改了哪些（项名 → 新值）
    static func adopt(_ items: [String: Any], into m: inout MobileConfig) -> [String: Int] {
        var changed: [String: Int] = [:]
        let current = values(m)
        for (key, raw) in items {
            guard defaults[key] != nil, let row = raw as? [String: Any] else { continue }
            let value = (row["value"] as? Bool).map { $0 ? 1 : 0 } ?? (row["value"] as? NSNumber)?.intValue
            let at = (row["at"] as? NSNumber)?.doubleValue ?? 0
            guard let value, at >= (m.skillTimes[key] ?? 0), current[key] != value else { continue }
            set(key, value, in: &m)
            if at > 0 { m.skillTimes[key] = at } else { m.skillTimes.removeValue(forKey: key) }
            changed[key] = value
        }
        return changed
    }

    /// 带给 watcher 的写法：images:<毫秒>,git:<毫秒>（没改过的项不写）
    static func encode(_ times: [String: Double]) -> String {
        times.filter { defaults[$0.key] != nil && $0.value > 0 }.sorted { $0.key < $1.key }
            .map { "\($0.key):\(Int64($0.value))" }.joined(separator: ",")
    }
}
