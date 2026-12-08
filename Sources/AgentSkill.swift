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
        if manages { env["CCPULSE_SKILLS"] = skillIds.joined(separator: ",") }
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
                source.request(["cmd": "skills", "enabled": skillIds], timeout: 20) { result in
                    if case .failure(let error) = result { Log.write("[\(source.config.displayName)] 同步技能失败：\(error)") }
                }
            }
        }
    }
}
