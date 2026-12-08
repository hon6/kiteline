#if KITELINE_MAC
import SwiftUI
import AppKit

// MARK: 项目各有一套标签（Mac 新版界面，11-20 反馈：切项目时中间的会话标签也要跟着切，不然 A 项目下出现 B 项目的会话很不协调；
// 上面那排改成项目，点了快速切换）

/// 新版界面里每个项目一套分屏（怎么分、每块开着哪些标签），切项目就整套换掉（同 VS Code 换工作区）。
/// 没选项目时是「""」那一套。经典界面不分项目：切到新版时把经典那套存起来，切回去原样放回。
/// 只有正显示的那套画在屏幕上，别的只是存着的几百字节
@MainActor
public final class ProjectSpaces: KLObservable {
    public let _klRegistrar = KLRegistrar.make()
    let panes: ChatPanes
    /// 新版界面开着（分项目）
    @Tracked public private(set) var enabled = false
    /// 正显示的那个项目（项目的 id；"" = 没选项目）
    @Tracked public private(set) var active: String = ""
    @Tracked private var layouts: [String: Data] = [:]
    /// 每套最后一次存的时间（同一个项目在几个 id 底下各存了一份时，挑最近用过的那份）
    private var stamps: [String: Date] = [:]
    /// 经典界面那一套（新版开着时存在这）
    @Tracked private var classic: Data?
    private var store: (defaults: UserDefaults, key: String)?

    private struct Stored: Codable {
        var enabled: Bool
        var active: String
        var layouts: [String: Data]
        var classic: Data?
        var stamps: [String: Date]?
    }

    init(panes: ChatPanes) { self.panes = panes }

    /// 切到新版界面（on）/ 经典界面；切到新版时显示 project 那一套
    public func setEnabled(_ on: Bool, project: String, seed: [String]) {
        guard on != enabled else { return }
        panes.dropWarm()   // 换界面整个重建，留着的那几套用不上
        if on {
            classic = panes.isPristine ? nil : panes.layout()
            enabled = true
            active = "\u{1}"   // 让下面的 activate 一定换
            layouts["\u{1}"] = nil
            panes.adopt(space: "")   // 经典那套不留（上面已经存起来了）
            activate(project, seed: seed, stash: false)
        } else {
            stashActive()
            enabled = false
            panes.load(classic)
            panes.adopt(space: "")   // 经典界面不分套
            classic = nil
            panes.save()
            save()
        }
    }

    /// 切到某个项目那一套（"" = 没选项目）。那个项目还没有自己的一套：开一块，放 seed 里第一个会话（没有就是「选择会话」）。
    /// stash：先把正显示的那套存回它自己的项目
    public func activate(_ project: String, seed: [String], stash: Bool = true) {
        guard enabled, project != active else { return }
        if stash { stashActive() }
        merge(into: project)
        active = project
        lastUsed[project] = Date()
        // 带上「这套是谁的」：换下去的那套视图留着不拆，切回来直接显示（见 ChatPanes.Warm）
        if let saved = layouts[project] {
            panes.load(saved, space: Self.space(project))
        } else {
            panes.load(nil, space: Self.space(project))
            if let first = seed.first { panes.show(first) }
        }
        panes.save()
        save()
        if let focused = panes.focused { KitelineKit.openSession(focused) }
        schedulePrewarm()
    }

    // MARK: 空闲时把别的项目那几套提前建好

    /// 头一回切到某个项目要现建现排每一列（三列长对话约半秒），切回来的才是留着的。所以电脑空闲时把别的开过的项目
    /// 那几套也提前建好藏着（最近用过的先来；留一个名额给真切走的那套），头一回切过去也不用等（12-02 起把冷的也做掉）。
    /// 一次建一套、隔两秒看一次、用户正在动键盘鼠标就先不建（建的那一下主线程要忙几百毫秒）
    static var prewarms = true
    private var lastUsed: [String: Date] = [:]
    private var prewarmTask: Task<Void, Never>?

    private func schedulePrewarm() {
        prewarmTask?.cancel()
        guard enabled, Self.prewarms else { return }
        prewarmTask = Task { [weak self] in
            var skipped: Set<String> = []
            var pending: [String] = []   // 预热那几套里对话还没读到的（刚启动时来源没连上会读不到，下一轮再读）
            for _ in 0..<60 {
                try? await Task.sleep(seconds: 2)
                guard !Task.isCancelled, let self, self.enabled, Self.prewarms else { return }
                if let model = KitelineKit.model {
                    pending = pending.filter { !model.chat($0).loaded }
                    for key in pending { model.preload(key) }
                }
                guard self.panes.warm.count < ChatPanes.warmLimit - 1 else { if pending.isEmpty { return }; continue }
                // 只看 Kiteline 自己收到的键盘鼠标（用户在别的程序里忙不碍事）；最近一秒半有动静就等下一轮
                if let last = NSApp.currentEvent?.timestamp, ProcessInfo.processInfo.systemUptime - last < 1.5 { continue }
                let held = Set(self.panes.warm.map(\.id))
                let next = self.layouts.keys
                    .filter { $0 != self.active && $0 != "\u{1}" && !held.contains(Self.space($0)) && !skipped.contains($0) }
                    .sorted { (self.lastUsed[$0] ?? .distantPast, $1) > (self.lastUsed[$1] ?? .distantPast, $0) }
                    .first
                guard let next, let data = self.layouts[next] else { if pending.isEmpty { return }; continue }
                // 窗口还没量出大小（刚启动）：下一轮再来；别的原因建不了的跳过它
                guard self.panes.bounds.width > 0, self.panes.bounds.height > 0 else { continue }
                guard let keys = self.panes.prewarm(space: Self.space(next), data: data) else { skipped.insert(next); continue }
                for key in keys { KitelineKit.model?.preload(key) }
                pending += keys
            }
        }
    }

    /// 把某个标签换成另一个 key：先看正显示的那套，没有再找存着的别的项目的那几套（新会话草稿发出后切走了项目，
    /// 会话开出来要接回它原来的项目，不能显示到现在切到的项目里）。返回是不是换成了
    @discardableResult
    public func replaceTab(_ old: String, with new: String) -> Bool {
        if panes.pane(holding: old) != nil { panes.replace(old, with: new); return true }
        for (project, data) in layouts {
            if let changed = ChatPanes.layout(data, replacing: old, with: new) {
                layouts[project] = changed
                panes.dropWarm(Self.space(project))   // 存着的那份改了：留着的视图还是旧的，扔掉
                save()
                return true
            }
        }
        return false
    }

    private func stashActive() {
        layouts[active] = panes.isPristine ? nil : panes.layout()
        stamps[active] = layouts[active] == nil ? nil : Date()
    }

    // MARK: 项目的 id 会变（12-02 反馈：每次重启完，多列全被清掉了）

    /// 几台设备上的同一个项目合成一项，这一项的 id 是几个里最小的那个。某台设备的同名项目晚到一步（重启后本机先连上、
    /// 虚拟机的后到）或者掉线不在了，这一项的 id 就换了；按 id 存的那套标签跟着对不上，切过去是一套空的 / 很早以前的。
    /// Mac 主程序给：这个项目合在一起的那几个 id（含它自己）
    public static var aliases: ((String) -> [String])?

    /// 正显示的这套项目换了 id：改个名，视图不动。新 id 底下早先存的那份（上次 id 换来换去时留下的）作废
    public func rename(_ old: String, to new: String) {
        guard enabled, old != new, active == old else { return }
        for alias in Set((Self.aliases?(new) ?? []) + [new]) where alias != old {
            layouts[alias] = nil
            stamps[alias] = nil
            panes.dropWarm(Self.space(alias))
        }
        layouts[new] = layouts.removeValue(forKey: old)
        stamps[new] = stamps.removeValue(forKey: old)
        lastUsed[new] = lastUsed.removeValue(forKey: old)
        active = new
        panes.adopt(space: Self.space(new))
        save()
    }

    /// 切到 project 之前：同一个项目在别的 id 底下存着的几份合成一份，留最近存的（旧数据没记时间的，留东西多的那份）
    private func merge(into project: String) {
        let aliases = (Self.aliases?(project) ?? []).filter { $0 != project && $0 != active && layouts[$0] != nil }
        guard !aliases.isEmpty else { return }
        let rank = { (id: String) in (self.stamps[id] ?? .distantPast, self.layouts[id]?.count ?? 0) }
        let best = ([project] + aliases).filter { layouts[$0] != nil }.max { rank($0) < rank($1) } ?? project
        let data = layouts[best], stamp = stamps[best]
        for alias in aliases {
            layouts[alias] = nil
            stamps[alias] = nil
            panes.dropWarm(Self.space(alias))
        }
        if best != project {
            layouts[project] = data
            stamps[project] = stamp
            panes.dropWarm(Self.space(project))
        }
    }

    /// 这个项目有没有存着的一套
    public func hasLayout(_ project: String) -> Bool { layouts[project] != nil || project == active }

    /// 开着标签（会话详情、文件、新会话草稿）的项目 id：正显示的那套看分屏，别的看存着的那份。
    /// 顶上那排项目只列这些和有会话在跑的（12-08 反馈：没打开的不要显示）。按存着的几份缓存，界面重画时不用每次都解一遍
    public var tabbed: Set<String> {
        var result: Set<String> = []
        if !active.isEmpty, !panes.keys.isEmpty { result.insert(active) }
        if tabbedCache?.layouts != layouts {
            tabbedCache = (layouts, Set(layouts.filter { !ChatPanes.tabs(in: $0.value).isEmpty }.keys))
        }
        return result.union(tabbedCache?.ids.filter { $0 != active && $0 != "" && $0 != "\u{1}" } ?? [])
    }
    private var tabbedCache: (layouts: [String: Data], ids: Set<String>)?

    /// 项目从顶上那排关掉了：它那一套也扔掉（再打开时重新开）
    public func forget(_ project: String) {
        guard project != active else { return }
        for id in Set((Self.aliases?(project) ?? []) + [project]) where id != active {
            layouts[id] = nil
            stamps[id] = nil
            panes.dropWarm(Self.space(id))
        }
        save()
    }

    /// 这个项目那一套在分屏里叫什么（ChatPanes.spaceID）
    static func space(_ project: String) -> String { "p:" + project }

    public func remember(in defaults: UserDefaults, key: String) {
        store = (defaults, key)
        guard let data = defaults.data(forKey: key), let saved = try? JSONDecoder().decode(Stored.self, from: data) else { return }
        enabled = saved.enabled
        active = saved.active
        layouts = saved.layouts
        classic = saved.classic
        stamps = saved.stamps ?? [:]
        if enabled { panes.adopt(space: Self.space(active)); schedulePrewarm() }
    }

    private func save() {
        guard let store, let data = try? JSONEncoder().encode(Stored(enabled: enabled, active: active, layouts: layouts, classic: classic, stamps: stamps)) else { return }
        store.defaults.set(data, forKey: store.key)
    }
}

extension KitelineKit {
    public static let projectSpaces = ProjectSpaces(panes: panes)
    /// 顶上那排项目（Mac 主程序画，参数是高度）：新版界面时倒挂在窗口顶边、横跨整个分屏
    public static var projectStrip: ((CGFloat) -> AnyView)?
    /// 顶上留不留那排项目的高
    static var showsProjectStrip: Bool { projectSpaces.enabled && projectStrip != nil }
    /// 分屏「选择会话」里列不列这个会话（Mac 主程序给：新版界面开着某个项目时只列这个项目的会话，
    /// 11-21 自测看到 shop-app 下的「+」还列着 admin、weekly 的会话——正是用户说的 A 项目下出现 B 项目的会话）
    public static var pickerKeeps: ((String) -> Bool)?
}
#endif
