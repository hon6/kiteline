import AppKit
import SwiftUI
import KitelineKit
import UniformTypeIdentifiers

/// Mac 上的「新任务」：选项目 + 写要求，按选中的 Agent 新建会话
struct NewTaskSheet: KLView {
    struct Project: Identifiable, Hashable {
        var sourceId: String
        var sourceName: String
        var kind: String
        var cwd: String
        var name: String
        var title: String?
        var live: Int
        var open: Bool
        var lastActive: Double
        var id: String { "\(sourceId)\n\(cwd)" }

        /// 「打开其他文件夹」选的：还没在这台电脑上用过 Claude Code
        init(picked cwd: String, source: SourceConfig) {
            sourceId = source.id
            sourceName = ServerLang.machine(source.displayName)
            kind = source.kind.rawValue
            self.cwd = cwd
            name = (cwd as NSString).lastPathComponent
            live = 0
            open = false
            lastActive = 0
        }

        init?(_ item: [String: Any]) {
            guard let sourceId = item["sourceId"] as? String, let cwd = item["cwd"] as? String,
                  item["exists"] as? Bool != false else { return nil }
            self.sourceId = sourceId
            self.cwd = cwd
            sourceName = ServerLang.machine(item["sourceName"] as? String ?? "")
            kind = item["kind"] as? String ?? "local"
            name = item["name"] as? String ?? (cwd as NSString).lastPathComponent
            title = item["title"] as? String
            live = item["live"] as? Int ?? 0
            open = item["open"] as? Bool ?? false
            lastActive = Digest.number(item["lastActive"])
        }
    }

    @ObservedObject var model = KitelineModel.shared
    @State private var projects: [Project] = []
    @State private var selection: Project.ID?
    /// 从链接、会话带进来的选中项：列表长、它排在下面时滚到眼前（不然看着像没选中）
    @State private var reveal: Project.ID?
    @State private var query = ""
    /// 设备（来源 id）、项目（项目名 = 目录最后一级）筛选，空 = 全部：打开时带入侧栏会话列表正筛着的，在这里改不影响侧栏
    @State private var sourceFilter = ""
    @State private var projectFilter = ""
    @AppStorage("listSource") private var listSource = ""
    @AppStorage("listProject") private var listProject = ""
    @State private var text = ""
    /// 附的图：开始时先传到那台机器（watcher 的 inbox），任务里附上路径，Claude 自己去读（同手机新任务、发消息）
    @State private var images: [TarsTaskImage] = []
    @State private var loading = true
    @State private var sending = false
    @State private var message: String?
    /// 超过每日花费上限时，再点一次「开始」才真的开
    @State private var capConfirmed = false
    /// 在独立分支（git worktree）里做
    @State private var isolated = false
    /// 用哪个 agent：除了 Claude Code，还能选那台电脑上装着、能在后台运行的（Hosted.launchable，按电脑记）
    @State private var launchable: [String: [LaunchAgent]] = [:]
    @State private var agent = NewTaskSheet.initialAgent
    /// 打开时选的 agent：平时是 Claude Code（这台没装时问到列表后换成第一个能新建的）；离屏自检用 TARS_RENDER_AGENT 指定
    static var initialAgent = "claude-code"

    struct LaunchAgent: Identifiable, Equatable {
        let id: String
        let name: String
        var viaUI = false
        /// 装了、却不能从 Kiteline 新建：给用户看的原因（列表里灰着，选中时显示在下面、「开始」不可点）
        var reason: String? = nil
        /// 新建时能选的模型、思考强度、权限模式（Codex：watcher 的 launch_choices，原样的 JSON，交给 KitelineKit 的新会话输入区解析）
        var options: Data? = nil

        /// watcher 的 launchable 回复 → 新任务里的 Agent 列表：Claude Code（watcher 说这台没装就不列，12-08 反馈：没装过的别总列在第一个；
        /// 老版本 watcher 不说，当装了）、能新建的各家、新建不了的各家（带原因）。viaUI：要不要列「经界面新建」的那种（新会话草稿页不列）
        static func list(_ info: [String: Any], viaUI allowUI: Bool = true) -> [LaunchAgent] {
            var out: [LaunchAgent] = []
            if info["claude"] as? Bool != false {
                out.append(LaunchAgent(id: "claude-code", name: Agents.info("claude-code").name))
            }
            for row in info["agents"] as? [[String: Any]] ?? [] {
                guard let id = row["id"] as? String, !id.isEmpty, id != "claude-code" else { continue }
                let ui = row["via"] as? String == "ui"
                if ui, !allowUI { continue }
                let options = (row["options"] as? [String: Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
                out.append(LaunchAgent(id: id, name: row["name"] as? String ?? id, viaUI: ui, options: options))
            }
            for row in info["unavailable"] as? [[String: Any]] ?? [] {
                guard let id = row["id"] as? String, !id.isEmpty, !out.contains(where: { $0.id == id }) else { continue }
                let zh = row["reason"] as? String ?? ""
                let text = Lang.shared.isEnglish ? (row["reasonEn"] as? String ?? ServerLang.ui(zh)) : zh
                out.append(LaunchAgent(id: id, name: row["name"] as? String ?? id, reason: text.isEmpty ? L("无法从 Kiteline 新建") : text))
            }
            return out
        }

        /// 列表里显示的名字：新建不了的后面注明
        var label: String { reason == nil ? name : L("%@（无法新建）", name) }
    }

    /// 这台电脑上能选的 agent（含 Claude Code；还没问到、没有就是空）
    private var agentChoices: [LaunchAgent] { selected.flatMap { launchable[$0.sourceId] } ?? [] }
    /// 选了别家 agent（定时任务只做 Claude Code）
    private var otherAgent: LaunchAgent? { timing == "now" ? agentChoices.first { $0.id == agent && $0.id != "claude-code" } : nil }
    @State private var launchMode: CodexDraftMode?
    @State private var launchModel = ""
    @State private var launchEffort = ""

    private var codexOptions: AgentOptionsInfo? {
        guard let choice = otherAgent, choice.id == "codex", choice.reason == nil, let data = choice.options else { return nil }
        return try? JSONDecoder().decode(AgentOptionsInfo.self, from: data)
    }

    private func resetLaunch() {
        launchMode = selected.flatMap { agent == "codex" && timing == "now" ? CodexDraftMode(sourceId: $0.sourceId, cwd: $0.cwd) : nil }
        launchModel = ""
        launchEffort = ""
    }

    private func efforts(_ options: AgentOptionsInfo) -> [String] {
        let levels = options.models?.first { $0.id == launchModel }?.efforts ?? []
        return levels.isEmpty ? ["low", "medium", "high", "xhigh"] : levels
    }

    private var selectedLaunch: [String: String]? {
        guard let options = codexOptions else { return nil }
        var values: [String: String] = [:]
        if let project = selected, let choice = launchMode, choice.matches(project.sourceId, project.cwd) {
            values["mode"] = choice.allowed(options.modes)
        }
        if options.models?.contains(where: { $0.id == launchModel }) == true { values["model"] = launchModel }
        if efforts(options).contains(launchEffort) { values["effort"] = launchEffort }
        return values.isEmpty ? nil : values
    }

    private func codexPickers(_ options: AgentOptionsInfo) -> some View {
        let modes = ["read-only": L("只读"), "workspace": L("需要批准"), "auto-review": L("自动批准"), "full-access": L("完全访问")]
        let labels = ["none": L("不思考"), "minimal": L("极低"), "low": L("低"), "medium": L("中"), "high": L("高"),
                      "xhigh": L("超高"), "max": L("最高"), "ultra": L("极致"), "persistent": L("持续")]
        return HStack(spacing: 8) {
            Picker("权限模式", selection: Binding(get: { launchMode?.allowed(options.modes) ?? "" },
                                               set: { launchMode?.value = $0 })) {
                Text(verbatim: L("默认模式")).tag("")
                ForEach(options.modes ?? [], id: \.self) { id in Text(verbatim: modes[id] ?? id).tag(id) }
            }
            if let models = options.models, !models.isEmpty {
                Picker("模型", selection: $launchModel) {
                    Text(verbatim: L("默认模型")).tag("")
                    ForEach(models, id: \.id) { item in Text(verbatim: item.name).tag(item.id) }
                }
                .klOnChange(of: launchModel) { _, _ in launchEffort = "" }
            }
            Picker("思考强度", selection: $launchEffort) {
                Text(verbatim: L("默认强度")).tag("")
                ForEach(efforts(options), id: \.self) { id in Text(verbatim: labels[id] ?? id).tag(id) }
            }
        }
        .labelsHidden().pickerStyle(.menu).disabled(sending)
    }

    /// 选中的这家新建不了：原因
    private var blockedReason: String? { otherAgent?.reason }
    /// now / daily / weekdays / hourly / once
    @State private var timing = NewTaskSheet.initialTiming
    /// 打开时选中的时机：平时是「现在开始」；离屏自检（--render newtask，TARS_RENDER_TIMING）截别的时机用
    static var initialTiming = "now"
    @State private var when = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date().addingTimeInterval(86400)) ?? Date()
    /// 「每隔几小时」：隔几小时、当天最后一次不晚于几点（开始时间用上面的 when）
    @State private var every = 2
    @State private var until = Calendar.current.date(bySettingHour: 23, minute: 0, second: 0, of: Date()) ?? Date()
    /// 「打开其他文件夹」：在远端电脑上一层层点（本机用系统的选文件夹框）
    @State private var browsing: Browse?

    struct Browse: Identifiable {
        var source: SourceConfig
        var start: String
        var id: String { source.id }
    }

    /// 系统共享菜单发来、在「发送到会话」里选了「新建会话」的文件（PDF、Excel……）：传到项目所在电脑，消息里写成「[附件] 路径」
    struct SharedFile: Identifiable {
        let id = UUID()
        let name: String
        let data: Data
    }
    @State private var files: [SharedFile] = []

    init(attach: [TarsTaskImage] = []) {
        _images = State(initialValue: attach)
    }

    private var selected: Project? { projects.first { $0.id == selection } }
    /// 搜索词筛过的（设备、项目两排的个数按它算）
    private var searched: [Project] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return projects }
        return projects.filter { "\($0.name) \($0.cwd) \($0.sourceName) \($0.title ?? "")".lowercased().contains(q) }
    }
    private var shown: [Project] {
        searched.filter { (sourceFilter.isEmpty || $0.sourceId == sourceFilter) && (projectFilter.isEmpty || $0.name == projectFilter) }
    }

    /// 设备那排：有项目的设备，按侧栏的先后；个数跟着项目筛选走
    private var sourceOptions: [ScopeBar.Option] {
        let rank = Dictionary(model.sources.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        var names: [String: String] = [:]
        for project in projects where names[project.sourceId] == nil { names[project.sourceId] = project.sourceName }
        let inProject = searched.filter { projectFilter.isEmpty || $0.name == projectFilter }
        return names.keys.sorted { (rank[$0] ?? .max, names[$0] ?? "") < (rank[$1] ?? .max, names[$1] ?? "") }.map { id in
            ScopeBar.Option(id: id, title: names[id] ?? id, count: inProject.filter { $0.sourceId == id }.count)
        }
    }

    /// 项目那排：按列表里的先后（最近用过的在前），个数跟着设备筛选走；筛着的那个这台设备上没有也列着
    private var projectOptions: [ScopeBar.Option] {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for project in searched where sourceFilter.isEmpty || project.sourceId == sourceFilter {
            if counts[project.name] == nil { order.append(project.name) }
            counts[project.name, default: 0] += 1
        }
        if !projectFilter.isEmpty, counts[projectFilter] == nil { order.insert(projectFilter, at: 0) }
        return order.map { ScopeBar.Option(id: $0, title: $0, count: counts[$0] ?? 0) }
    }

    /// 项目列表的理想高度：一行约 43 点（两行字 + 头像，跟着字号缩放），连「打开其他文件夹…」一起，2～6 行
    private var listIdealHeight: CGFloat {
        let rows = loading ? 4 : shown.count + 1 + (shown.isEmpty ? 1 : 0)
        return CGFloat(min(max(rows, 2), 6)) * 43 * max(1, Look.shared.textScale) + 10
    }

    var klBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 标题「新任务」在面板的标题栏里（同别的弹窗）；这一行是说明和搜索
            HStack(alignment: .center, spacing: 12) {
                Text(verbatim: L("选择项目并填写任务内容，可附截图。"))
                    .font(.app(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                TextField("搜索项目", text: $query).textFieldStyle(.roundedBorder).frame(width: 200)
            }
            .panelDragBackground()   // 这一行的空白处按住能拖动面板
            scopeBars
            ScrollViewReader { proxy in
                List(selection: $selection) {
                    ForEach(shown) { project in
                        row(project).tag(project.id)
                    }
                    if !loading {
                        if projects.isEmpty {
                            Text("暂无项目。").foregroundStyle(.secondary).klSelectionDisabled()
                        } else if shown.isEmpty {
                            Text("没有匹配的项目").foregroundStyle(.secondary).klSelectionDisabled()
                        }
                        otherFolderRow.klSelectionDisabled()
                    }
                }
                .klOnChange(of: reveal) { _, id in
                    guard let id else { return }
                    reveal = nil
                    DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) }
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: false))
            // 理想高度按行数（最多约 6 行）：项目少时不留大片空白、多时不急着在里面滚；面板高度随之自适应（11-08）。
            // 面板拉高时多出来的给项目列表
            .frame(minHeight: 100, idealHeight: listIdealHeight, maxHeight: .infinity)
            .overlay { if loading { SkeletonShape(style: .list(4, trail: .none)).padding(12).frame(maxHeight: .infinity, alignment: .top).transition(.opacity) } }
            .animation(.skeletonFade, value: loading)   // 读回来时骨架淡出、内容淡入
            // 选中的被筛掉了就不选；筛得只剩一个时直接选上
            .klOnChange(of: shown.map(\.id)) { _, ids in
                if let current = selection, !ids.contains(current) { selection = nil }
                if selection == nil, ids.count == 1 { selection = ids[0] }
            }
            if !files.isEmpty { fileChips }
            // 多行文字（⌘V 贴截图）、听写、图片一栏（拖进来、粘贴、选文件、从「照片」）：同 Mac 的「加入待办」
            TarsTaskInput(text: $text, images: $images,
                          placeholder: selected.map { project in
                              otherAgent.map { L("请描述需要 %@ 在「%@」中完成的任务", $0.name, "\(project.name)") }
                                  ?? L("请描述需要 Claude 在「%@」中完成的任务", "\(project.name)")
                          } ?? L("请先在上方选择项目"),
                          enabled: !sending, submitTitle: timing == "now" ? L("开始") : L("创建"), onSubmit: start)
            HStack(spacing: 10) {
                LookSegmented(selection: $timing, options: [("now", L("现在开始")), ("daily", L("每天")), ("weekdays", L("工作日")), ("hourly", L("按小时")), ("once", L("仅一次"))])
                .labelsHidden()
                .frame(width: Lang.shared.isEnglish ? 400 : 380)   // 五段（「按小时」= 每隔几小时）
                Spacer()
                if timing == "now", agentChoices.contains(where: { $0.id != "claude-code" }) {
                    Picker("Agent", selection: $agent) {
                        ForEach(agentChoices) { Text(verbatim: $0.label).tag($0.id) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    // 限宽、长名字省略（12-12：原来 fixedSize 按最长的选项定宽，远端列出「xxx（无法新建）」这类长名字时整页被撑宽、左右被裁）
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: Lang.shared.isEnglish ? 140 : 160)
                    .help("除 Claude Code 外，也可选择这台电脑上已安装的其他命令行 Agent，由 Kiteline 在后台运行")
                }
            }
            if let options = codexOptions { codexPickers(options) }
            // 定时任务的时间单独一行（和五段的时机选择挤在一行时 600 宽放不下）
            if timing != "now" {
                HStack(spacing: 8) {
                    DatePicker(timing == "hourly" ? "从" : "时间", selection: $when, displayedComponents: timing == "once" ? [.date, .hourAndMinute] : [.hourAndMinute])
                        .fixedSize()
                    if timing == "hourly" {
                        // 每隔几小时：从这个时间起，每隔这么久一次，到结束时间为止，天天如此（每次都开一个新会话）
                        DatePicker("至", selection: $until, displayedComponents: [.hourAndMinute])
                            .fixedSize()
                        Picker("", selection: $every) {
                            ForEach([1, 2, 3, 4, 6, 8, 12], id: \.self) { hours in Text(L("每 %lld 小时", count: hours)).tag(hours) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    Spacer()
                }
            }
            // 单独一行：和定时、Agent 挤在一行时 600 宽放不下，会被压成竖排
            HStack {
                Toggle("在独立分支中进行（git worktree）", isOn: $isolated)
                    .toggleStyle(.checkbox)
                    .font(.app(size: 12))
                    .fixedSize()
                    .disabled(timing != "now")
                    .help("在仓库旁新建 worktree 及以 tars/ 开头的分支，Claude 仅在其中修改，不影响主目录中正在进行的改动")
                Spacer()
            }
            HStack {
                if let message = message {
                    Label(message, systemImage: "exclamationmark.triangle").font(.app(size: 11.5)).foregroundStyle(.orange)
                        .lineLimit(2)
                } else if let blockedReason {
                    Label(blockedReason, systemImage: "info.circle").font(.app(size: 11.5)).foregroundStyle(.secondary)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                } else if let otherAgent {
                    Text(otherAgent.viaUI ? L("将在电脑上的 %@ 中新建任务并发送（会短暂切到 %@）", otherAgent.name, otherAgent.name)
                         : L("将在电脑后台运行 %@，可在手机上查看和操作", otherAgent.name))
                        .font(.app(size: 11.5)).foregroundStyle(.secondary)
                } else if let project = selected {
                    Text(project.open || project.live > 0 ? "在已打开的 VS Code 窗口里新建会话"
                         : "将先打开此项目的 VS Code 窗口\(project.kind == "ssh" ? "（Remote-SSH，要十几秒）" : "")")
                        .font(.app(size: 11.5)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消") { close() }.keyboardShortcut(.cancelAction).tarsButton()
                // 文字框里回车是换行（任务常常是一整段），⌘回车开始
                Button(sending ? "正在新建…" : (timing == "now" ? "开始" : "创建定时任务")) { start() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .tarsButton(prominent: true)
                    .disabled(!canStart)
            }
        }
        .padding(DialogMetric.pad)   // 弹窗边距规范
        // 打开时 600 宽，能拖边改大小
        .frame(minWidth: 520, idealWidth: 600, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .navigationTitle(L("新任务"))   // 放进面板的标题栏
        .onAppear(perform: load)
        .klOnChange(of: agent) { _, _ in resetLaunch() }
        .klOnChange(of: timing) { _, _ in resetLaunch() }
        .klOnChange(of: selected?.id) { _, _ in resetLaunch() }
        .klOnChange(of: selected?.sourceId) { _, sourceId in
            // 换了电脑：先回到 Claude Code，问一次那台电脑上还能选哪几家（问过的记着）
            if let sourceId, !agentChoices.contains(where: { $0.id == agent }) { agent = agentChoices.first(where: { $0.reason == nil })?.id ?? "claude-code" }
            guard let sourceId, launchable[sourceId] == nil else { return }
            Hosted.launchInfo(sourceId: sourceId) { info in
                let found = LaunchAgent.list(info)
                DispatchQueue.main.async {
                    launchable[sourceId] = found
                    guard selected?.sourceId == sourceId else { return }
                    // 这台没装 Claude Code：默认选第一个能新建的
                    if Self.initialAgent != "claude-code", found.contains(where: { $0.id == Self.initialAgent }) {
                        agent = Self.initialAgent   // 离屏自测预选的那家
                    } else if !found.contains(where: { $0.id == agent }) || (agent == "claude-code" && !found.isEmpty && found.first?.id != "claude-code") {
                        agent = found.first(where: { $0.reason == nil })?.id ?? "claude-code"
                    }
                }
            }
        }
        .sheetPanel(item: $browsing) { target in
            TarsFolderPicker(sourceId: target.source.id, machine: ServerLang.machine(target.source.displayName), start: target.start) { path in
                adopt(path, source: target.source)
            }
        }
    }

    /// 选了项目、写了字或附了图（只附图时 Claude 收到「请查看我发来的图片」，同手机）
    private var canStart: Bool {
        !sending && selected != nil && blockedReason == nil && (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty || !files.isEmpty)
    }

    /// 共享来的文件：一排小卡片，能移除
    private var fileChips: some View {
        KiteHScroll {   // 鼠标滚轮也能横着滚（见 WheelToHorizontal）
            HStack(spacing: 8) {
                ForEach(files) { file in
                    HStack(spacing: 6) {
                        Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: (file.name as NSString).pathExtension) ?? .data))
                            .resizable().frame(width: 20, height: 20)
                        Text(file.name).font(.app(size: 12)).lineLimit(1).truncationMode(.middle).frame(maxWidth: 180, alignment: .leading)
                        Text(ByteCountFormatter.string(fromByteCount: Int64(file.data.count), countStyle: .file))
                            .font(.app(size: 10.5)).foregroundStyle(.secondary)
                        Button { files.removeAll { $0.id == file.id } } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .help("移除")
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.1)))
                }
            }
        }
    }

    /// 设备、项目两排胶囊（同侧栏会话列表）：不止一台设备、不止一个项目时才有
    @ViewBuilder private var scopeBars: some View {
        let sources = sourceOptions
        let names = projectOptions
        if sources.count > 1 || !sourceFilter.isEmpty || names.count > 1 || !projectFilter.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if sources.count > 1 || !sourceFilter.isEmpty {
                    ScopeBar(symbol: "desktopcomputer", allTitle: L("全部设备"), options: sources, selection: $sourceFilter, bleed: 0)
                }
                if names.count > 1 || !projectFilter.isEmpty {
                    ScopeBar(symbol: "folder", allTitle: L("全部项目"), options: names, selection: $projectFilter, bleed: 0)
                }
            }
        }
    }

    private func row(_ project: Project) -> some View {
        HStack(spacing: 10) {
            SessionAvatar(key: project.id, title: project.name, activity: .idle, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(project.name).font(.app(size: 13, weight: .semibold)).lineLimit(1)
                Text("\(project.sourceName) · \(project.cwd)").font(.app(size: 11)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 6)
            if project.live > 0 {
                tag(L("%lld 个会话", count: project.live), .tarsBrand)
            } else if project.open {
                tag(L("已打开"), .green)
            }
            if project.lastActive > 0 {
                Text(Format.short(project.lastActive)).font(.app(size: 10.5)).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }

    /// 列表最后一行「打开其他文件夹…」：没在列表里的目录（还没用过 Claude Code、新建的项目）。
    /// 筛着某台设备就在它上面选；没筛、在线的不止一台时先挑电脑
    @ViewBuilder private var otherFolderRow: some View {
        let live = AppState.shared.liveSources.map(\.config)
        let targets = live.filter { $0.id == sourceFilter }.isEmpty ? live : live.filter { $0.id == sourceFilter }
        let label = HStack(spacing: 10) {
            Image(systemName: "plus").font(.app(size: 13, weight: .semibold)).foregroundStyle(Color.tarsBrand)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.tarsBrand.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
            VStack(alignment: .leading, spacing: 1) {
                Text("打开其他文件夹…").font(.app(size: 13, weight: .semibold)).foregroundStyle(Color.tarsBrand)
                Text(targets.count == 1 ? L("在「%@」上选择任意文件夹，在其中新建会话", ServerLang.machine(targets[0].displayName))
                     : L("选择任意电脑上的任意文件夹，在其中新建会话"))
                    .font(.app(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        if targets.count > 1 {
            Menu {
                ForEach(targets, id: \.id) { source in
                    Button(ServerLang.machine(source.displayName)) { browse(source) }
                }
            } label: { label }
            .klMenuButtonStyle()
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
        } else {
            Button { if let source = targets.first { browse(source) } } label: { label }
                .buttonStyle(.plain)
                .disabled(targets.isEmpty)
        }
    }

    /// 本机：系统的选文件夹框（能新建文件夹）；远端：Kiteline 自己的浏览面板。都从常用项目所在的文件夹开始
    private func browse(_ source: SourceConfig) {
        let start = FolderStart.usual(projects.filter { $0.sourceId == source.id }.map(\.cwd))
        // 测试实例：CCPULSE_TEST_BROWSE_LOCAL=1 本机也用自己的浏览面板（系统的选文件夹框会出现在用户屏幕上）
        let inApp = AppConfig.isolated && ProcessInfo.processInfo.environment["CCPULSE_TEST_BROWSE_LOCAL"] == "1"
        guard source.kind == .local, !inApp else {
            browsing = Browse(source: source, start: start)
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L("打开")
        panel.message = L("选择要在其中新建会话的文件夹")
        if !start.isEmpty { panel.directoryURL = URL(fileURLWithPath: start, isDirectory: true) }
        let done: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK, let url = panel.url { adopt(url.path, source: source) }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: done) } else { done(panel.runModal()) }
    }

    /// 选好的文件夹放进列表最前面并选中（已经在列表里的直接选中）；筛选和它对不上的放开，免得看不见
    private func adopt(_ path: String, source: SourceConfig) {
        let picked = Project(picked: path, source: source)
        if !projects.contains(where: { $0.id == picked.id }) { projects.insert(picked, at: 0) }
        let project = projects.first { $0.id == picked.id } ?? picked
        query = ""
        if !sourceFilter.isEmpty, sourceFilter != project.sourceId { sourceFilter = "" }
        if !projectFilter.isEmpty, projectFilter != project.name { projectFilter = "" }
        selection = project.id
        reveal = project.id
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text).font(.app(size: 10.5, weight: .medium)).foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }

    private func load() {
        // 从提示词链接来的：提示词先填进去（用户看过、改好再开始）
        // 只读不清（面板关了才清，见 KitelineModel.newTaskClosed）：面板被系统重建再弹一份时，新的那份照样带得上
        let link = model.newTaskLink
        if let link, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text = link.prompt }
        // 系统共享菜单发来的（「发送到会话」里选了「新建会话」）：文字、图、文件放进来
        if let share = model.newTaskShare {
            text = share.text
            images = share.images
            files = share.files
        }
        Projects.collect { payload in
            projects = ((payload["projects"] as? [[String: Any]]) ?? []).compactMap(Project.init)
            loading = false
            // 带入侧栏正筛着的设备、项目（侧栏当没筛的——机器不在了、项目里已没有运行中的会话——这里也不筛）
            if model.sources.contains(where: { $0.id == listSource }), projects.contains(where: { $0.sourceId == listSource }) {
                sourceFilter = listSource
            }
            if model.sessions.contains(where: { $0.project == listProject }), projects.contains(where: { $0.name == listProject }) {
                projectFilter = listProject
            }
            if let preset = model.newTaskPreset, let project = projects.first(where: { $0.sourceId == preset.sourceId && $0.cwd == preset.cwd }) {
                // 指定了项目（从某个会话、项目页、项目栏来的）：设备、项目两排直接筛成它（11-20 反馈：选了项目后新建，上面的选项应该默认选中）
                sourceFilter = project.sourceId
                projectFilter = project.name
                selection = project.id
                reveal = project.id
            }
            // 链接里写了项目：只对上一个就选中，几台电脑上都有就筛出来让你挑
            if let hint = link?.project {
                let found = projects.filter { PromptLink.matches(hint, cwd: $0.cwd, name: $0.name) }
                if found.count == 1 {
                    sourceFilter = ""
                    projectFilter = ""
                    selection = found[0].id
                    reveal = found[0].id
                } else if let first = found.first {
                    sourceFilter = ""
                    projectFilter = first.name
                }
            }
        }
    }

    private func start() {
        guard canStart, let project = selected,
              let source = AppState.shared.config.sources.first(where: { $0.id == project.sourceId }) else { return }
        sending = true
        message = nil
        // 现在开始的先看今天的花费上限（定时的到点才花钱，不查）
        guard timing != "now" || capConfirmed else {
            SpendGuard.check { reason in
                capConfirmed = true
                if let reason = reason {
                    sending = false
                    message = L("%@。再次点击「开始」仍将新建。", "\(reason)")
                } else {
                    submit(project, source)
                }
            }
            return
        }
        submit(project, source)
    }

    /// 附的图先传到那台机器，任务正文后面附上路径（定时任务也是现在传好：inbox 里的图不会被清掉，到点照样读得到）
    private func submit(_ project: Project, _ source: SourceConfig) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let attachments = images.map { Delivery.Attachment(name: $0.name, data: $0.data) }
            + files.map { Delivery.Attachment(name: $0.name, data: $0.data, file: true) }
        Delivery.stage(attachments, via: AppState.shared.source(withId: project.sourceId)) { staged in
            switch staged {
            case .success(let paths): create(project, source, prompt: Delivery.compose(text: text, paths: paths, attachments: attachments))
            case .failure(let error):
                sending = false
                message = files.isEmpty ? L("图片传送失败：%@", "\(error.description)") : L("图片或文件传送失败：%@", "\(error.description)")
            }
        }
    }

    private func create(_ project: Project, _ source: SourceConfig, prompt: String) {
        if timing != "now" {
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: when)
            let time = String(format: "%02d:%02d", parts.hour ?? 9, parts.minute ?? 0)
            let date = String(format: "%04d-%02d-%02d", parts.year ?? 2026, parts.month ?? 1, parts.day ?? 1)
            let last = Calendar.current.dateComponents([.hour, .minute], from: until)
            let untilText = String(format: "%02d:%02d", last.hour ?? 23, last.minute ?? 0)
            switch Scheduler.shared.add(sourceId: project.sourceId, cwd: project.cwd, prompt: prompt, repeatMode: timing, time: time, date: date,
                                        every: timing == "hourly" ? every : nil, until: timing == "hourly" ? untilText : nil) {
            case .success: close()
            case .failure(let error):
                sending = false
                message = error.message
            }
            return
        }
        func launch(_ cwd: String, _ prompt: String) {
            guard let otherAgent else {
                NewSession.start(source: source, cwd: cwd, prompt: prompt, submit: true) { outcome in
                    sending = false
                    if outcome.ok { close() } else { message = outcome.message }
                }
                return
            }
            // 别家 agent：在那台电脑的后台运行它，起不来就把原因留在面板上
            let options = selectedLaunch
            let choice = launchMode
            MobileServer.startAgent(source, cwd: cwd, prompt: prompt, submit: true, sessionId: nil, agent: otherAgent.id,
                                    launch: options, accepted: { _ in }) { outcome in
                DispatchQueue.main.async {
                    sending = false
                    if outcome.ok, otherAgent.id == "codex", let choice, choice.matches(project.sourceId, project.cwd),
                       choice.value == (options?["mode"] ?? "") { choice.remember() }
                    if outcome.ok { close() } else { message = outcome.message }
                }
            }
        }
        guard isolated else { launch(project.cwd, prompt); return }
        guard let connection = AppState.shared.source(withId: project.sourceId) else {
            sending = false; message = L("目标机器离线"); return
        }
        Worktree.prepare(connection, cwd: project.cwd, prompt: prompt) { result in
            switch result {
            case .success(let prepared): launch(prepared.cwd, prepared.prompt)
            case .failure(let error): sending = false; message = L("独立分支创建失败：%@", "\(error.description)")
            }
        }
    }

    private func close() {
        model.showNewTask = false
        model.newTaskClosed()
    }
}
