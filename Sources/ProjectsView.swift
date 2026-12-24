import SwiftUI
import KitelineKit

/// 项目总览里的一个项目（某台机器上的一个工作目录）
struct ProjectItem: Identifiable, Hashable {
    struct Git: Hashable {
        var branch: String?
        var upstream: String?
        var ahead = 0
        var behind = 0
        var changed = 0
        var untracked = 0
        var lastHash: String?
        var lastSubject: String?
        var lastTs: Double = 0
        /// git 读超时（多半是 macOS 在等用户授权访问「文稿」/ 网络卷）
        var timeout = false
        var dirty: Bool { changed > 0 || untracked > 0 }
    }

    var sourceId: String
    var sourceName: String
    var cwd: String
    var name: String
    var sessionId: String?
    var exists: Bool
    var lastActive: Double
    var sessions: Int
    var today: Int
    var title: String?
    var git: Git?
    /// 项目目录里 .kiteline/project.json 的 id（watcher 生成）：几台电脑挂载路径不同也认得出是同一个项目
    var projectId: String?
    var id: String { "\(sourceId)\n\(cwd)" }

    init?(_ item: [String: Any]) {
        guard let sourceId = item["sourceId"] as? String, let cwd = item["cwd"] as? String else { return nil }
        self.sourceId = sourceId
        self.cwd = cwd
        sourceName = ServerLang.machine(item["sourceName"] as? String ?? sourceId)
        name = item["name"] as? String ?? (cwd as NSString).lastPathComponent
        sessionId = item["sessionId"] as? String
        exists = item["exists"] as? Bool ?? true
        lastActive = Digest.number(item["lastActive"])
        sessions = Int(Digest.number(item["sessions"]))
        today = Int(Digest.number(item["today"]))
        title = item["title"] as? String
        projectId = item["projectId"] as? String
        if let g = item["git"] as? [String: Any] {
            let last = g["last"] as? [String: Any]
            git = Git(branch: g["branch"] as? String, upstream: g["upstream"] as? String,
                      ahead: Int(Digest.number(g["ahead"])), behind: Int(Digest.number(g["behind"])),
                      changed: Int(Digest.number(g["changed"])), untracked: Int(Digest.number(g["untracked"])),
                      lastHash: last?["hash"] as? String, lastSubject: last?["subject"] as? String, lastTs: Digest.number(last?["ts"]),
                      timeout: g["timeout"] as? Bool ?? false)
        }
    }
}

final class ProjectsModel: ObservableObject {
    static let shared = ProjectsModel()
    @Published private(set) var projects: [ProjectItem] = [] {
        // 合成一项的 id 可能换了（某台设备的同名项目刚出现 / 不在了）：新版界面的当前项目跟着换，那一套标签原样带过去
        didSet { if projects != oldValue { DispatchQueue.main.async { KitelineModel.shared.followProjectID() } } }
    }
    @Published private(set) var errors: [String] = []
    @Published private(set) var loading = false
    /// 读回来过一次（之前列表空着是「正在读取」）
    @Published private(set) var loaded = false
    @Published private(set) var cost7: [String: Double] = [:]
    /// 每个项目今天用了多少（各家 agent 合计）：token 总数（输入 + 输出 + 读写缓存）和花费。项目栏顶上那行用量用
    @Published private(set) var today: [String: (tokens: Double, cost: Double)] = [:]
    @Published private(set) var past: [String: [PastItem]] = [:]
    @Published var filter = "all"
    /// 隐藏了的项目（ProjectHide）：项目列表最下面收起的「已隐藏」一节，点「取消隐藏」恢复
    @Published private(set) var hidden: [ProjectItem] = []
    @Published var expanded: String?
    private var seq = 0

    // 上次读到的项目、最近的会话记在磁盘上：重启后先显示它，再后台刷新（11-21 反馈：每次重启项目列表都要转好久）
    private static var cacheFile: URL { AppConfig.directoryURL.appendingPathComponent("projects-cache.json") }
    private var rawProjects: [[String: Any]] = []
    private var rawPast: [String: [[String: Any]]] = [:]
    private var emptyRetries = 0

    private init() {
        if let root = Self.cachedRoot() {
            rawProjects = root["projects"] as? [[String: Any]] ?? []
            rawPast = root["past"] as? [String: [[String: Any]]] ?? [:]
            projects = rawProjects.compactMap(ProjectItem.init)
            past = rawPast.mapValues { $0.compactMap(PastItem.init) }
        }
        // 后台问来的新项目到了：换上（这时各台电脑的缓存是新的，马上读得回来）
        NotificationCenter.default.addObserver(forName: Projects.refreshed, object: nil, queue: .main) { [weak self] _ in
            self?.loadProjects()
        }
    }

    private static func cachedRoot() -> [String: Any]? {
        guard let data = try? Data(contentsOf: cacheFile) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// 上次存盘的项目（Projects.collect 重启后拿它垫着）
    static func cachedRaw() -> [[String: Any]] { cachedRoot()?["projects"] as? [[String: Any]] ?? [] }

    /// 启动后这么久之内，还没连上的电脑的项目照上次的显示（它们正在连）；过了还没连上的算离线，不显示（存盘的留着）
    private static let startedAt = ProcessInfo.processInfo.systemUptime
    private static let connectGrace: TimeInterval = 90

    private func saveCache() {
        let root: [String: Any] = ["projects": rawProjects, "past": rawPast]
        guard JSONSerialization.isValidJSONObject(root), let data = try? JSONSerialization.data(withJSONObject: root) else { return }
        try? FileManager.default.createDirectory(at: AppConfig.directoryURL, withIntermediateDirectories: true)
        try? data.write(to: Self.cacheFile, options: .atomic)
    }

    func load() {
        loadProjects()
        loadUsage()
    }

    private func loadProjects() {
        seq += 1
        let current = seq
        loading = true
        Projects.collect(detail: true) { [weak self] payload in
            guard let self = self, current == self.seq else { return }
            var rawFound = (payload["projects"] as? [[String: Any]]) ?? []
            // 这次没答上来的电脑（刚启动还没连上、超时）：它的项目留着上次读到的，别因为别的电脑先回了就把它的冲掉
            // （11-29 截图：重启后本机先连上，虚拟机上的项目从列表里消失，等它算完才回来）
            let answered = Set(payload["answered"] as? [String] ?? [])
            let configured = Set(AppState.shared.config.sources.map(\.id))
            let foundIds = Set(rawFound.map { "\($0["sourceId"] as? String ?? "")\n\($0["cwd"] as? String ?? "")" })
            let kept = self.rawProjects.filter { item in
                guard let id = item["sourceId"] as? String else { return false }
                return configured.contains(id) && !answered.contains(id)
                    && !foundIds.contains("\(id)\n\(item["cwd"] as? String ?? "")")
            }
            let stale = Set(kept.compactMap { $0["sourceId"] as? String })
            rawFound += kept
            // 一台电脑都还没连上时读回来是空的：别拿空的盖掉缓存
            if !rawFound.isEmpty { self.rawProjects = rawFound; self.saveCache() }
            // 过了刚启动那一阵还没连上的电脑：项目不显示（点了也打不开）；连着、只是这次超时的照显示
            if ProcessInfo.processInfo.systemUptime - Self.startedAt > Self.connectGrace {
                let live = Set(AppState.shared.liveSources.map(\.id))
                rawFound.removeAll { stale.contains($0["sourceId"] as? String ?? "") && !live.contains($0["sourceId"] as? String ?? "") }
            }
            // 电脑还没连上时读回来是空的：留着缓存里的，等连上再刷新
            // 刚启动时各台电脑还没连好，读回来是空的：留着缓存里的，过几秒再读（11-21 自测：重启后列表被空结果冲掉）
            if rawFound.isEmpty, !self.projects.isEmpty, self.emptyRetries < 15 {
                self.emptyRetries += 1
                self.loading = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.load() }
                return
            }
            // 隐藏的项目：没答上来的电脑留着的旧缓存里也可能有，一并拿掉
            let hiddenList = AppState.shared.config.mobile.hiddenProjects
            self.hidden = (payload["hiddenProjects"] as? [[String: Any]] ?? []).compactMap(ProjectItem.init)
            let found = rawFound.compactMap(ProjectItem.init)
                .filter { $0.exists || self.live($0).count > 0 }
                .filter { !ProjectHide.covers(hiddenList, sourceId: $0.sourceId, cwd: $0.cwd) }
            // 「打开项目」刚选的：各台电脑报上来的里面有了就不用再记，还没有的接着排在最前面
            self.adopted.removeAll { item in found.contains { $0.id == item.id } }
            self.projects = self.adopted + found
            self.errors = payload["errors"] as? [String] ?? []
            // 用的是缓存、后台还在问新的：接着显示「更新中」，问到了（Projects.refreshed）再读一次
            self.loading = payload["refreshing"] as? Bool ?? false
            self.loaded = true
        }
    }

    private func loadUsage() {
        UsageReport.collect(days: 7) { [weak self] payload in
            var map: [String: Double] = [:]
            for item in payload["projects"] as? [[String: Any]] ?? [] {
                map["\(item["sourceId"] as? String ?? "")\n\(item["cwd"] as? String ?? "")"] = Digest.number(item["cost"])
            }
            self?.cost7 = map
        }
        UsageReport.collect(days: 1) { [weak self] payload in
            var map: [String: (tokens: Double, cost: Double)] = [:]
            for item in payload["projects"] as? [[String: Any]] ?? [] {
                let tokens = ["input", "output", "cacheRead", "cacheWrite"].reduce(0.0) { $0 + Digest.number(item[$1]) }
                map["\(item["sourceId"] as? String ?? "")\n\(item["cwd"] as? String ?? "")"] = (tokens, Digest.number(item["cost"]))
            }
            self?.today = map
        }
    }

    /// 隐藏 / 取消隐藏（合成一项的几台设备一起）：列表先改，再存盘、重新过滤会话、刷新
    func setHidden(_ group: [ProjectItem], _ hide: Bool) {
        for item in group { ProjectHide.set(sourceId: item.sourceId, cwd: item.cwd, hidden: hide) }
        let list = AppState.shared.config.mobile.hiddenProjects
        adopted.removeAll { ProjectHide.covers(list, sourceId: $0.sourceId, cwd: $0.cwd) }
        projects.removeAll { ProjectHide.covers(list, sourceId: $0.sourceId, cwd: $0.cwd) }
        hidden = ProjectHide.payload().compactMap(ProjectItem.init)
        if let pane = KitelineModel.shared.projectPane, ProjectHide.covers(list, sourceId: Self.place(pane)?.sourceId ?? "", cwd: Self.place(pane)?.cwd ?? "") {
            KitelineModel.shared.toggleProject(pane)   // 正开着的项目被藏了：收起
        }
    }

    func toggle(_ project: ProjectItem) {
        expanded = expanded == project.id ? nil : project.id
        guard expanded != nil else { return }
        PastSessions.list(sourceId: project.sourceId, cwd: project.cwd) { [weak self] payload in
            let running = Set(KitelineModel.shared.sessions.map(\.id))
            self?.past[project.id] = ((payload["sessions"] as? [[String: Any]]) ?? []).compactMap(PastItem.init).filter { !running.contains($0.key) }
        }
    }

    // MARK: 左边栏「项目」页签、二级侧边栏（ProjectPane.swift）

    /// 「打开项目」刚选的文件夹：还没有会话记录、各台电脑报上来的项目里还没有它，先自己记着排在最前面
    private var adopted: [ProjectItem] = []

    /// 「打开项目」刚开的项目：二级侧边栏先看「会话」一栏（平时先看文件）；它的会话一出现右边就打开
    var startOnSessions: Set<String> = []
    var selectWhenReady: Set<String> = []

    /// 项目的 id 拆回哪台电脑、哪个目录
    static func place(_ id: String) -> (sourceId: String, cwd: String)? {
        let parts = id.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }

    static func id(sourceId: String, cwd: String) -> String { "\(sourceId)\n\(cwd)" }

    func project(_ id: String) -> ProjectItem? { projects.first { $0.id == id } }

    /// 「打开项目」选了一个列表里没有的文件夹：先放进列表（它的会话开出来、下次刷新时就是正经的一项了）
    func adopt(sourceId: String, sourceName: String, cwd: String) {
        let id = Self.id(sourceId: sourceId, cwd: cwd)
        guard project(id) == nil, let item = ProjectItem(["sourceId": sourceId, "sourceName": sourceName, "cwd": cwd, "exists": true,
                                                          "lastActive": Date().timeIntervalSince1970 * 1000]) else { return }
        adopted.insert(item, at: 0)
        projects.insert(item, at: 0)
    }

    /// 二级侧边栏的文件、Git 按会话找电脑和目录：用这个项目里正在跑的会话，没有就用它最近的一次会话。
    /// 定下来就不换（换了右边开着的代码标签要重开）；一个会话都还没有（刚打开的新项目，会话还在启动）返回 nil
    private var codeKeys: [String: String] = [:]

    func codeKey(_ id: String) -> String? {
        if let key = codeKeys[id] { return key }
        guard let place = Self.place(id) else { return nil }
        let key = KitelineModel.shared.sessions.first { $0.sourceId == place.sourceId && $0.projectCwd == place.cwd }?.id
            ?? project(id)?.sessionId.map { "\(place.sourceId)#\($0)" }
        if let key { codeKeys[id] = key }
        return key
    }

    /// 项目栏「最近的会话」：合成一项的几台设备上的都拉来，按时间合在一起（键是这一项的 id）
    func loadPast(_ id: String, attempt: Int = 0) {
        let places = members(id).map { ($0.sourceId, $0.cwd) }
        let list = places.isEmpty ? [Self.place(id)].compactMap { $0 } : places
        var got: [[PastItem]] = []
        var rawGot: [[String: Any]] = []
        var failed = false
        for place in list {
            PastSessions.list(sourceId: place.0, cwd: place.1) { [weak self] payload in
                // 只去掉列表里正显示着的会话：电脑端记着的会话不止在跑的（一天里开过的都在），按「记着」去掉的话，
                // 当天用得多的项目最近 40 个全被去掉，「最近的会话」是空的（11-21 自测 ccpulse 一直空）
                let running = Set(KitelineModel.shared.sessions.map(\.id))
                let raw = ((payload["sessions"] as? [[String: Any]]) ?? []).filter { !running.contains($0["key"] as? String ?? "") }
                if !((payload["errors"] as? [String]) ?? []).isEmpty { failed = true }
                rawGot += raw
                got.append(raw.compactMap(PastItem.init))
                guard let self, got.count == list.count else { return }
                let merged = got.flatMap { $0 }.sorted { $0.lastActive > $1.lastActive }
                // 一台电脑都没连上时读回来是空的：已有缓存就先留着
                // 有电脑没答上来（刚启动、连接还没好）：别拿空的盖掉，过几秒再取
                if merged.isEmpty, failed || self.past[id]?.isEmpty == false {
                    if attempt < 5 { DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.loadPast(id, attempt: attempt + 1) } }
                    if self.past[id] == nil, attempt >= 5 { self.past[id] = [] }
                    return
                }
                self.rawPast[id] = Array(rawGot.prefix(40)); self.saveCache()
                self.past[id] = merged
            }
        }
    }

    // MARK: 同一个项目挂在几台设备上（新版界面合成一项，11-20 用户）

    /// 是不是同一个项目：不同设备、文件夹名一样，路径末尾至少三级对得上（同一个文件夹经 sshfs / 网络盘挂到虚拟机上：
    /// /Users/u/Documents/x/app 和 /home/u/mnt/Users/u/Documents/x/app）。只比末尾，两台机器上碰巧都叫 ~/projects/app 的不会被合起来
    /// （「projects/app」只有两级，用户名那一级也得一样）
    static func same(_ a: ProjectItem, _ b: ProjectItem) -> Bool {
        // 两边都有项目 id（.kiteline/project.json，12-20 用户）：按 id 认，挂载路径、文件夹名不同也是同一个；id 不同就不是
        if let x = a.projectId, let y = b.projectId { return x == y }
        return a.name == b.name && same(sourceA: a.sourceId, a.cwd, sourceB: b.sourceId, b.cwd)
    }

    /// 两个项目 id 是不是同一个项目（同上；一个已经不在列表里了也能比，比如那台设备掉线了）
    func same(_ a: String, _ b: String) -> Bool {
        if let x = project(a) ?? cached(a), let y = project(b) ?? cached(b), x.projectId != nil, y.projectId != nil { return Self.same(x, y) }
        return Self.same(a, b)
    }

    /// 存盘的项目里找（那台设备掉线、列表里已经没有了）
    private func cached(_ id: String) -> ProjectItem? {
        rawProjects.lazy.compactMap(ProjectItem.init).first { $0.id == id }
    }

    static func same(_ a: String, _ b: String) -> Bool {
        guard let x = place(a), let y = place(b) else { return false }
        return (x.cwd as NSString).lastPathComponent == (y.cwd as NSString).lastPathComponent && same(sourceA: x.sourceId, x.cwd, sourceB: y.sourceId, y.cwd)
    }

    private static func same(sourceA: String, _ cwdA: String, sourceB: String, _ cwdB: String) -> Bool {
        func parts(_ path: String) -> [Substring] { path.split(whereSeparator: { $0 == "/" || $0 == "\\" }) }
        let x = parts(cwdA), y = parts(cwdB)
        let n = min(x.count, y.count)
        guard n >= 3 else { return false }
        var matched = 0
        while matched < n, x[x.count - 1 - matched] == y[y.count - 1 - matched] { matched += 1 }
        guard sourceA == sourceB else { return matched >= 3 }
        // 同一台设备上两条路径通到同一个文件夹（12-20 反馈：虚拟机上 /run/user/1000/gvfs/sftp:…/ccpulse 和
        // ~/文档/AMD/run/user/1000/gvfs/sftp:…/ccpulse 各成一项）：短的那条整个是长的末尾、至少四级，才算同一个
        return x.count != y.count && matched == n && n >= 4
    }

    /// 合成一项的几个写成「本机 · 虚拟机」：同一台设备上的几条路径只写一次
    static func deviceNames(_ items: [ProjectItem]) -> String {
        var seen = Set<String>()
        return items.map(\.sourceName).filter { seen.insert($0).inserted }.joined(separator: " · ")
    }

    /// 合成一项的几个（第一个是这一项的 id：几个里 id 最小的，排序变了也不换）
    private var groupCache: (source: [ProjectItem], groups: [[ProjectItem]])?

    var groups: [[ProjectItem]] {
        if let cache = groupCache, cache.source == projects { return cache.groups }
        var groups: [[ProjectItem]] = []
        for item in projects {
            // 和几组都对得上就把这几组并起来（12-20：同一台设备上的两条路径互不相认，原来先到的那条自成一组、后到的合进本机那组，按到达先后分成两项）
            let hits = groups.indices.filter { at in groups[at].contains { Self.same($0, item) } }
            guard let first = hits.first else { groups.append([item]); continue }
            groups[first].append(item)
            for at in hits.dropFirst().reversed() { groups[first] += groups.remove(at: at) }
        }
        groups = groups.map { $0.sorted { $0.id < $1.id } }
        groupCache = (projects, groups)
        return groups
    }

    /// 这一项（或其中任一个）合在一起的几个；还没读回来的（刚「打开项目」）就它自己。
    /// 列表里已经没有它了（那台设备掉线）：找它合进去过的那一项（12-02：不然当前项目的 id 对不上，标签整套换掉）
    func members(_ id: String) -> [ProjectItem] {
        groups.first { $0.contains { $0.id == id } } ?? project(id).map { [$0] }
            ?? groups.first { $0.contains { self.same($0.id, id) } } ?? []
    }

    /// 某个项目所在那一项的 id
    func groupID(_ id: String) -> String { members(id).first?.id ?? id }

    /// 新版界面的项目列表：合成后的每项（第一个当代表），按「有待确认 > 有在忙 > 有会话 > 最近用过」排
    var groupedShown: [[ProjectItem]] {
        groups.filter { group in group.contains { matches($0, filter) } }
            .sorted { a, b in
                let ra = a.map(rank).max() ?? 0, rb = b.map(rank).max() ?? 0
                return ra != rb ? ra > rb : (a.map(\.lastActive).max() ?? 0) > (b.map(\.lastActive).max() ?? 0)
            }
    }

    /// 这一项在几台设备上正在跑的会话
    func live(group: [ProjectItem]) -> [SessionItem] { group.flatMap(live) }

    /// 文件、Git 看哪台设备上的那份：用户选过就用选的，否则有会话在跑的那台，再否则第一个
    @Published var fileSource: [String: String] = [:]

    func fileMember(_ id: String) -> ProjectItem? {
        let group = members(id)
        if let chosen = fileSource[groupID(id)], let item = group.first(where: { $0.id == chosen }) { return item }
        return group.first { !live($0).isEmpty } ?? group.first
    }

    /// 这个项目里正在跑的会话（实时的，跟着侧栏变）
    func live(_ project: ProjectItem) -> [SessionItem] {
        KitelineModel.shared.sessions.filter { $0.sourceId == project.sourceId && $0.projectCwd == project.cwd }
    }

    func rank(_ project: ProjectItem) -> Int {
        let sessions = live(project)
        if sessions.contains(where: { $0.activity == .waiting }) { return 3 }
        if sessions.contains(where: { $0.activity == .busy }) { return 2 }
        return sessions.isEmpty ? 0 : 1
    }

    /// 筛选：active 有活动（有会话在跑、今天开过会话）/ dirty 有改动（没提交的、没推送的）/ 别的 = 全部
    func matches(_ project: ProjectItem, _ filter: String) -> Bool {
        switch filter {
        case "active": return !live(project).isEmpty || project.today > 0
        case "dirty": return project.git.map { $0.dirty || $0.ahead > 0 } ?? false
        default: return true
        }
    }

    var shown: [ProjectItem] {
        projects.filter { matches($0, filter) }
        .sorted { a, b in rank(a) != rank(b) ? rank(a) > rank(b) : a.lastActive > b.lastActive }
    }

    var summary: String {
        let running = projects.filter { live($0).contains { $0.activity == .busy } }.count   // 只数在干活的
        let waiting = projects.filter { live($0).contains { $0.activity == .waiting } }.count
        let dirty = projects.filter { $0.git?.dirty ?? false }.count
        let unpushed = projects.filter { ($0.git?.ahead ?? 0) > 0 }.count
        return [L("%lld 个项目", count: projects.count), L("%lld 个进行中", count: running), waiting > 0 ? L("%lld 个待确认", count: waiting) : nil,
                dirty > 0 ? L("%lld 个有未提交改动", count: dirty) : nil, unpushed > 0 ? L("%lld 个未推送", count: unpushed) : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// 自测渲染用
    func inject(_ items: [ProjectItem], cost: [String: Double] = [:], expanded: String? = nil, past: [String: [PastItem]] = [:], hidden: [ProjectItem] = []) {
        projects = items
        self.hidden = hidden
        cost7 = cost
        self.expanded = expanded
        self.past = past
        loading = false
    }
}

/// 主窗口右侧的「项目」：所有机器上的项目，在跑的会话、未提交的改动、没推送的提交、最近一次提交
struct ProjectsView: KLView {
    @ObservedObject var model = ProjectsModel.shared
    @ObservedObject var tars = KitelineModel.shared

    var klBody: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                LookSegmented(selection: $model.filter, options: [("all", L("全部")), ("active", L("有活动")), ("dirty", L("有改动"))])
                    .frame(width: Lang.shared.isEnglish ? 330 : 240)   // 英文「Has Activity」放不进 240
                Text(model.summary).font(.app(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if model.loading, model.loaded { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
            if model.projects.isEmpty, !model.loaded {
                SkeletonPage("正在读取各设备上的项目…", style: .projects(7))
            } else {
            List {
                ForEach(model.shown) { project in
                    ProjectCard(project: project, live: model.live(project), cost: model.cost7[project.id] ?? 0,
                                expanded: model.expanded == project.id, past: model.past[project.id])
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation(.easeOut(duration: 0.18)) { model.toggle(project) } }
                        .contextMenu {
                            Button("隐藏项目") { model.setHidden([project], true) }
                        }
                }
                if model.shown.isEmpty && !model.loading {
                    Text(model.projects.isEmpty ? "暂无项目。" : "没有符合条件的项目。").foregroundStyle(.secondary)
                }
                ForEach(model.errors, id: \.self) { Label(ServerLang.ui($0), systemImage: "exclamationmark.triangle").font(.app(size: 11.5)).foregroundStyle(.secondary) }
                HiddenProjectsSection(model: model)
            }
            .listStyle(.inset)
            }
        }
        .animation(.skeletonFade, value: model.loaded)   // 读回来时骨架淡出、内容淡入
        .modifier(PageChrome(title: L("项目"), subtitle: model.summary) {
            Button { model.load() } label: { Label("刷新", systemImage: "arrow.clockwise") }.help(L("刷新"))
        })
        .liveReload(every: 120) { model.load() }
    }
}

struct ProjectCard: KLView {
    let project: ProjectItem
    let live: [SessionItem]
    let cost: Double
    let expanded: Bool
    let past: [PastItem]?

    var klBody: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                SessionAvatar(key: project.id, title: project.name, activity: state, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(project.name).font(.app(size: 13, weight: .semibold)).lineLimit(1)
                    Text("\(project.sourceName) · \(Format.shortPath(project.cwd))").font(.app(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 6)
                if let tag = tag {
                    Text(tag.0).font(.app(size: 10.5, weight: .medium)).foregroundStyle(tag.1)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(tag.1.opacity(0.13), in: Capsule())
                }
                Text(Format.short(project.lastActive)).font(.app(size: 10.5)).foregroundStyle(.tertiary)
                Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.app(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
            }
            VStack(alignment: .leading, spacing: 3) {
                if let git = project.git {
                    gitLine(git)
                    if let subject = git.lastSubject {
                        HStack(spacing: 6) {
                            Text(git.lastHash ?? "").font(.app(size: 11, design: .monospaced)).foregroundStyle(.tertiary)
                            Text(subject).font(.app(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                            Text(Format.short(git.lastTs)).font(.app(size: 10.5)).foregroundStyle(.tertiary)
                        }
                    }
                } else if let title = project.title {
                    Text(title).font(.app(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                let foot = [project.today > 0 ? L("今天 %@ 个会话", "\(project.today)") : nil, project.sessions > 0 ? L("共 %@ 个", "\(project.sessions)") : nil,
                            cost > 0 ? L("7 天 %@", "\(UsageReportModel.money(cost))") : nil].compactMap { $0 }
                if !foot.isEmpty { Text(foot.joined(separator: " · ")).font(.app(size: 11)).foregroundStyle(.tertiary) }
            }
            .padding(.leading, 40)
            if expanded { detail.padding(.leading, 40).padding(.top, 4) }
        }
        .padding(.vertical, 4)
    }

    private var state: Activity {
        if live.contains(where: { $0.activity == .waiting }) { return .waiting }
        if live.contains(where: { $0.activity == .busy }) { return .busy }
        return live.isEmpty ? .unknown : .idle
    }

    private var tag: (String, Color)? {
        let waiting = live.filter { $0.activity == .waiting }.count
        let busy = live.filter { $0.activity == .busy }.count
        if waiting > 0 { return (waiting > 1 ? L("%lld 个待确认", count: waiting) : L("待确认"), .orange) }
        if busy > 0 { return (busy > 1 ? L("%lld 个进行中", count: busy) : L("进行中"), .tarsBrand) }
        // 只开着、没在干活的不标（11-29 反馈：做完好几天的还显示「运行中」）
        return nil
    }

    private func gitLine(_ git: ProjectItem.Git) -> some View {
        if git.timeout {
            return (Text("git 状态读取超时").foregroundColor(.orange).bold() + Text(" · 可能需要允许 Kiteline 访问该文件夹（系统设置 → 隐私与安全性 → 文件与文件夹）").foregroundColor(.secondary))
                .font(.app(size: 12)).lineLimit(1)
        }
        var text = Text("⎇ \(git.branch ?? "(无分支)")").foregroundColor(.secondary)
        if git.ahead > 0 { text = text + Text(" ↑\(git.ahead)").foregroundColor(.tarsBrand).bold() }
        if git.behind > 0 { text = text + Text(" ↓\(git.behind)").foregroundColor(.red).bold() }
        if git.changed > 0 { text = text + Text(" · ").foregroundColor(.secondary) + Text("\(git.changed) 个改动").foregroundColor(.orange).bold() }
        if git.untracked > 0 { text = text + Text(" · \(git.untracked) 个新文件").foregroundColor(.secondary) }
        if !git.dirty { text = text + Text(" · ").foregroundColor(.secondary) + Text("已全部提交").foregroundColor(.green) }
        return text.font(.app(size: 12)).lineLimit(1)
    }

    @ViewBuilder private var detail: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if project.exists {
                    Button { KitelineModel.shared.newTask(sourceId: project.sourceId, cwd: project.cwd) } label: {
                        Label("在此新建任务", systemImage: "square.and.pencil")
                    }
                }
                if let git = project.git, let upstream = git.upstream {
                    Text(git.ahead == 0 && git.behind == 0 ? L("和 %@ 一致", "\(upstream)")
                         : [git.ahead > 0 ? L("领先 %@ 个提交（未推送）", "\(git.ahead)") : nil, git.behind > 0 ? L("落后 %@ 个", "\(git.behind)") : nil]
                            .compactMap { $0 }.joined(separator: "，"))
                        .font(.app(size: 11.5)).foregroundStyle(.secondary)
                }
            }
            .controlSize(.small)
            if !live.isEmpty {
                Text("未关闭的会话").font(.app(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 2)
                ForEach(live) { session in
                    HStack(spacing: 8) {
                        Circle().fill(session.activity.color).frame(width: 6, height: 6)
                        Text(session.title).font(.app(size: 12.5)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(session.activity.sectionTitle).font(.app(size: 10.5)).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { KitelineModel.shared.selection = session.id }
                }
            }
            Text("最近的会话").font(.app(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 2)
            if let past = past {
                if past.isEmpty { Text("没有已结束的会话").font(.app(size: 12)).foregroundStyle(.tertiary) }
                ForEach(past.prefix(8)) { item in
                    PastRow(item: item).contentShape(Rectangle()).onTapGesture { HistoryModel.shared.open(item) }
                }
            } else {
                SkeletonShape(style: .list(3))
            }
        }
    }
}


/// 项目列表最下面「已隐藏 N」：默认收起，展开后每个隐藏的项目一行，点「取消隐藏」恢复（见 ProjectHide）
struct HiddenProjectsSection: KLView {
    @ObservedObject var model: ProjectsModel
    var leading: CGFloat = 0
    @ObservedObject private var collapse = PanelCollapse.shared

    var klBody: some View {
        if !model.hidden.isEmpty {
            Section {
                if collapse.has("projects.hidden.open") {
                    ForEach(model.hidden) { item in
                        HStack(spacing: 8) {
                            Image(systemName: "eye.slash").font(.system(size: 11)).foregroundStyle(.tertiary).frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name).font(.app(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
                                Text("\(item.sourceName) · \(Format.shortPath(item.cwd))").font(.app(size: 10.5)).foregroundStyle(.tertiary)
                                    .lineLimit(1).truncationMode(.middle)
                            }
                            Spacer(minLength: 6)
                            Button(L("取消隐藏")) { model.setHidden([item], false) }
                                .kiteButton()
                                .help(L("重新显示这个项目的会话，并恢复提醒"))
                        }
                        .padding(.leading, leading).padding(.vertical, 2)
                        .klListRowSeparator(.hidden)
                    }
                }
            } header: {
                Button { withAnimation(.klSnappy(duration: 0.18)) { collapse.toggle("projects.hidden.open") } } label: {
                    HStack(spacing: 4) {
                        PanelSectionTitle(title: L("已隐藏"), count: model.hidden.count)
                        Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
                            .rotationEffect(.degrees(collapse.has("projects.hidden.open") ? 90 : 0))
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("隐藏的项目不显示会话、不发提醒"))
                .padding(.leading, leading).padding(.vertical, 4)
            }
            .klListSectionSeparator(.hidden)
        }
    }
}
