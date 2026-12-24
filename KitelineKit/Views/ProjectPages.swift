import PhotosUI
import SwiftUI

/// 项目详情、改动报告、对比、测试报告、项目文件（只读）、新任务（和手机网页版一样）

// MARK: 项目详情

extension EnvironmentValues {
    /// 弹底栏「+」的新建会话面板，带预先选好的项目 / 设备 / Agent（只在 iPhone 的 Tab 栏界面里有；没有时为 nil）
    @Entry var openCreateWith: ((NewTaskSeed) -> Void)? = nil
}

struct ProjectDetailView: KLView {
    @EnvModel private var model
    @Environment(\.openRoute) private var open
    let project: ProjectInfo
    @State private var past: [PastSession]?
    @State private var pastError: String?
    @State private var showNew = false
    @Environment(\.openCreateWith) private var openCreateWith
    /// 头卡片以下的内容出来了没有（进页面时稍晚一点从下面滑上来）
    @State private var shown = false
    /// 刚在这里启用了 Git（项目信息要等列表刷新才变）
    @State private var gitEnabled = false
    /// 右上角「隐藏项目」的确认框
    @State private var askHide = false
    @Environment(\.dismiss) private var dismissPage

    /// 这个项目正在跑的会话，最近有动静的在上（行上显示的就是这个时间；同 Mac 项目栏 recentFirst）
    private var lives: [SessionInfo] {
        model.sessions.filter { $0.sourceId == project.sourceId && $0.projectCwd == project.cwd }
            .sorted { ($0.updatedAt ?? 0) != ($1.updatedAt ?? 0) ? ($0.updatedAt ?? 0) > ($1.updatedAt ?? 0) : $0.key < $1.key }
    }
    private var key: String? { lives.first?.key ?? project.sessionKey }

    // 11-29 反馈：项目详情同项目页的液态玻璃风格——浅灰底、玻璃卡片、无头像；功能格同项目卡片，
    // 改动 / 文件 / 分支 / 历史进同一个代码页的不同页签
    var klBody: some View {
        let p = project
        let git = p.hasGit && !p.gitTimeout
        let agents = Array(Set(lives.map(\.agent))).sorted()
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 头：名称、状态、设备与 Agent、路径
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(p.name).font(.ui(.title2).weight(.bold)).lineLimit(1)
                        Spacer(minLength: 6)
                        if let state = liveState { Text(state.0).font(.ui(.caption).weight(.semibold)).foregroundStyle(state.1)
                            .padding(.horizontal, 9).padding(.vertical, 3).background(state.1.opacity(0.12), in: Capsule()) }
                    }
                    HStack(spacing: 6) {
                        Image(systemName: ProjectCard.deviceSymbol(model.sources.first { $0.id == p.sourceId }?.kind)).foregroundStyle(.secondary)
                        Text(p.sourceName).foregroundStyle(.secondary)
                        ForEach(agents, id: \.self) { agent in
                            Text("·").foregroundStyle(.tertiary)
                            AgentGlyph(agent, size: 13)
                            Text(Agents.info(agent).name).foregroundStyle(.secondary)
                        }
                    }
                    .font(.ui(.subheadline)).lineLimit(1)
                    Text(Bytes.shortPath(p.cwd)).font(.ui(.caption, design: .monospaced)).klFontDesign(nil).foregroundStyle(.tertiary)
                        .lineLimit(1).truncationMode(.head)
                    HStack(spacing: 6) {
                        if p.exists { FeatureTile(symbol: "square.and.pencil", title: L("新建任务")) { showNew = true } }
                        if let key, git { FeatureTile(symbol: "doc.text.magnifyingglass", title: L("改动"), badge: p.changed + p.untracked) { open(.code(key: key, start: .scm)) } }
                        if let key, p.exists { FeatureTile(symbol: "folder", title: L("文件")) { open(.code(key: key, start: .explorer(""))) } }
                        if let key, git { FeatureTile(symbol: "clock.arrow.circlepath", title: L("历史")) { open(.code(key: key, start: .history)) } }
                        if let key, git { FeatureTile(symbol: "arrow.triangle.branch", title: L("分支")) { open(.code(key: key, start: .branches)) } }
                    }
                    .padding(.top, 6)
                }
                .padding(16)
                .cardGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))

                // 下面的内容：卡片展开到顶上以后，从下面追上来
                VStack(alignment: .leading, spacing: 14) {
                // Git
                if p.gitTimeout {
                    PageNote(text: HostPlatform.isMac ? L("读取 Git 状态超时：位于「文稿」「桌面」或网络磁盘中的项目，需先在电脑上允许 Kiteline 访问该文件夹（系统设置 → 隐私与安全性 → 文件与文件夹）。") : L("读取 Git 状态超时：项目可能位于网络磁盘中，或电脑响应缓慢，请稍后重试。"), color: .orange)
                } else if p.hasGit {
                    group(L("Git")) {
                        infoRow("arrow.triangle.branch", L("分支"), (p.branch ?? L("(无分支)")) + (p.upstream.map { " → \($0)" } ?? L("（无远端）")))
                        divider
                        infoRow("pencil.line", L("未提交"), p.changed + p.untracked > 0
                                ? [p.changed > 0 ? L("%lld 个改动", count: p.changed) : nil, p.untracked > 0 ? L("%lld 个新文件", count: p.untracked) : nil].compactMap { $0 }.joined(separator: " · ")
                                : L("无，已全部提交"), tint: p.changed + p.untracked > 0 ? Theme.claude : nil)
                        if p.upstream != nil {
                            divider
                            infoRow("arrow.up.arrow.down", L("与远端对比"), p.ahead + p.behind > 0
                                    ? [p.ahead > 0 ? L("领先 %@ 个提交（未推送）", "\(p.ahead)") : nil, p.behind > 0 ? L("落后 %@ 个", "\(p.behind)") : nil].compactMap { $0 }.joined(separator: "，")
                                    : L("一致"))
                        }
                        if let commit = p.lastCommit {
                            divider
                            infoRow("smallcircle.filled.circle", L("最近提交"), commit + (p.lastCommitAt.map { " · \(Bytes.relative($0))" } ?? ""))
                        }
                    }
                } else {
                    PageNote(text: L("此目录不是 Git 仓库（或该机器未安装 Git）。"))
                    if p.exists, model.hostFeatures.contains("gitEnable") {
                        Button {
                            Task { if await model.enableGit(sourceId: p.sourceId, cwd: p.cwd) { gitEnabled = true } }
                        } label: {
                            Label(gitEnabled ? L("已启用 Git") : L("启用 Git（建立本地仓库并提交初始快照）"), systemImage: "arrow.triangle.branch")
                                .frame(maxWidth: .infinity)
                        }
                        .kiteButton(prominent: true)
                        .disabled(gitEnabled)
                    }
                }

                // 12-05 反馈：会话分段上面放一条「新建会话」，进的就是新建会话页，这台电脑、这个项目已经选好
                if p.exists { newSessionCard }

                // 11-29 反馈：会话的分段和顺序同会话列表——需要你处理 / 进行中 / 刚完成 / 空闲，卡片样子也一样；最下面是历史
                let attention = lives.filter { $0.isWaiting || $0.error != nil }
                let busy = lives.filter { $0.isBusy && !$0.isWaiting && $0.error == nil }
                let others = lives.filter { !$0.isWaiting && $0.error == nil && !$0.isBusy }
                let done = others.filter { model.isUnread($0) }
                let idle = others.filter { !model.isUnread($0) }
                ForEach([(L("需要你处理"), attention), (L("进行中"), busy), (L("刚完成"), done), (L("空闲"), idle)], id: \.0) { title, list in
                    if !list.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(title)
                                Spacer()
                                Text("\(list.count)").monospacedDigit()
                            }
                            .font(.ui(.footnote)).foregroundStyle(.secondary).padding(.horizontal, 4)
                            ForEach(list) { s in sessionCard(s) }
                        }
                    }
                }

                group(L("历史")) {
                    if let past {
                        let ended = past.filter { !$0.live }
                        if ended.isEmpty { Text(lives.isEmpty ? L("暂无会话记录") : L("暂无已结束的会话")).font(.ui(.subheadline)).foregroundStyle(.secondary).padding(.vertical, 12) }
                        ForEach(Array(ended.prefix(5).enumerated()), id: \.element.id) { i, s in
                            if i > 0 { divider }
                            Button { open(.chat(s.key)) } label: {
                                SessionMini(title: s.title, sub: s.firstPrompt ?? "", time: s.lastActive, activity: nil, glyph: nil)
                                    .padding(.vertical, 10).contentShape(Rectangle())
                            }
                            .buttonStyle(PressableStyle())
                        }
                        if !ended.isEmpty || p.sessions > 0 {
                            divider
                            // 历史会话页按这个项目、这台设备筛好
                            Button {
                                UserDefaults.standard.set(p.name, forKey: "historyProject")
                                UserDefaults.standard.set(p.sourceName, forKey: "historySource")
                                open(.history)
                            } label: {
                                HStack {
                                    Image(systemName: "clock.arrow.circlepath").foregroundStyle(Theme.claude)
                                    Text(p.sessions > 0 ? L("查看全部历史会话（共 %@ 个）", "\(p.sessions)") : L("查看全部历史会话"))
                                        .foregroundStyle(Theme.claude)
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.ui(.caption).weight(.semibold)).foregroundStyle(.tertiary)
                                }
                                .font(.ui(.subheadline))
                                .padding(.vertical, 12).contentShape(Rectangle())
                            }
                            .buttonStyle(PressableStyle())
                        }
                    } else {
                        Text(pastError ?? L("读取中…")).font(.ui(.subheadline)).foregroundStyle(.secondary).padding(.vertical, 12)
                    }
                }
                }
                .offset(y: shown ? 0 : 60)
                .opacity(shown ? 1 : 0)
            }
            .padding(16)
        }
        .background(Theme.pageBackground)
        .modifier(HeroDestination(id: p.id))
        .onAppear {
            guard !shown else { return }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.86).delay(0.18)) { shown = true }
        }
        .navigationTitle(p.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await loadPast() }
        .refreshable { await loadPast() }
        // 几个人共用一台电脑时把别人的项目藏起来：右上角「⋯」里（项目列表长按卡片也有）
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { askHide = true } label: { Label(L("隐藏项目"), systemImage: "eye.slash") }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .confirmationDialog(L("隐藏「%@」？", p.name), isPresented: $askHide, titleVisibility: .visible) {
            Button(L("隐藏项目")) { Task { await hide(p) } }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(L("隐藏的项目不显示会话、不发提醒，可在项目列表底部「已隐藏」里恢复。"))
        }
        #if os(iOS)
        // iPhone / iPad：推进「新会话」页（项目已定，不再选）
        .klOnChange(of: showNew) { _, on in
            guard on else { return }
            showNew = false
            open(.newTask(NewTaskSeed(preset: p)))
        }
        #else
        .sheetPanel(isPresented: $showNew) { NewTaskView(preset: p) }
        #endif
    }

    private func hide(_ p: ProjectInfo) async {
        do {
            _ = try await model.api.post("/api/projects/hide", body: ["sourceId": p.sourceId, "cwd": p.cwd, "hidden": true])
            model.flash(L("已隐藏「%@」", p.name))
            NotificationCenter.default.post(name: .klProjectsHidden, object: nil)
            dismissPage()
        } catch { model.show(error) }
    }

    /// 「新建会话」一行：同会话卡片的玻璃底。iPhone 上弹底栏「+」那个新建会话面板，项目、设备、Agent（这个项目最近在用的）都预先选好；
    /// 没有那个面板的地方（Mac、iPad 分栏）同顶上「新建任务」
    private var newSessionCard: some View {
        Button {
            if let openCreateWith {
                let recent = lives.first?.agent
                openCreateWith(NewTaskSeed(preset: project, agent: recent))
            } else {
                showNew = true
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus").font(.app(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 32, height: 32).background(Theme.claude, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("新建会话")).font(.ui(.subheadline).weight(.semibold)).foregroundStyle(.primary)
                    Text(L("在 %@ 下开始新的对话", project.name)).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right").font(.ui(.caption).weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .cardGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }

    /// 一个开着的会话：手机上和会话列表同一张卡片（Agent 标志、状态点、预览、小标签，待确认的直接带「拒绝 / 查看 / 允许」）；Mac 用简单一行
    @ViewBuilder private func sessionCard(_ s: SessionInfo) -> some View {
        #if KITELINE_MAC
        Button { open(.chat(s.key)) } label: {
            SessionMini(title: s.title, sub: s.activityText ?? s.preview ?? "", time: s.updatedAt, activity: s.activity, glyph: s.agent)
                .padding(.vertical, 10).padding(.horizontal, 14).contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .cardGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        #else
        // 不包成按钮：卡片里有「拒绝 / 查看 / 允许」，按钮套按钮点不准，标志也会被按钮染灰
        SessionRow(session: s).environment(\.sessionCard, true)
            .padding(.horizontal, 14)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .cardGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .onTapGesture { open(.chat(s.key)) }
            .accessibilityAddTraits(.isButton)
        #endif
    }

    /// 有待确认的 > 进行中 > 开着；都没有不标
    private var liveState: (String, Color)? {
        if lives.contains(where: \.isWaiting) { return (L("待确认"), Theme.claude) }
        if lives.contains(where: \.isBusy) { return (L("进行中"), Theme.added) }
        return nil
    }

    private var divider: some View { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5) }

    /// 一组：小标题 + 一张玻璃卡片
    private func group<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.ui(.footnote)).foregroundStyle(.secondary).padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 0) { content() }
                .padding(.horizontal, 14)
                .cardGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func infoRow(_ symbol: String, _ title: String, _ value: String, tint: Color? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).font(.ui(.subheadline)).foregroundStyle(.secondary).frame(width: 20)
            Text(title).font(.ui(.subheadline))
            Spacer(minLength: 8)
            Text(value).font(.ui(.subheadline)).foregroundStyle(tint ?? .secondary).multilineTextAlignment(.trailing).lineLimit(2)
        }
        .padding(.vertical, 11)
    }

    private func loadPast() async {
        do {
            past = try await model.api.get(PastSessionsReply.self, "/api/sessions", ["source": project.sourceId, "cwd": project.cwd]).sessions
            pastError = nil
        } catch { pastError = error.localizedDescription }
    }
}

/// 会话的一行（项目详情里用）
struct SessionMini: KLView {
    let title: String
    let sub: String
    let time: Double?
    /// 开着的会话的状态（进行中 / 待确认 / 空闲）；nil = 已关闭，不标
    let activity: String?
    /// 给了就在左边画这家 Agent 的标志（项目详情的玻璃卡片里，不用首字头像）；nil 且 activity 为 nil 时也不画头像
    var glyph: String? = nil
    var plain = false

    init(title: String, sub: String, time: Double?, activity: String?) {
        self.title = title; self.sub = sub; self.time = time; self.activity = activity
    }

    init(title: String, sub: String, time: Double?, activity: String?, glyph: String?) {
        self.title = title; self.sub = sub; self.time = time; self.activity = activity; self.glyph = glyph; self.plain = true
    }

    var klBody: some View {
        HStack(spacing: 10) {
            if !plain { Avatar(text: Format.initials(title), size: 36) }
            else if let glyph {
                AgentGlyph(glyph, size: 16).foregroundStyle(.primary)
                    .frame(width: 32, height: 32)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(title).foregroundStyle(.primary).lineLimit(1)
                    if let activity { SessionStateTag(activity: activity) }
                    Spacer()
                    Text(Format.listTime(time)).font(.ui(.caption)).foregroundStyle(.tertiary)
                }
                if !sub.isEmpty { Text(sub).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
    }
}

/// 等宽的操作格子：图标在上、字在下（项目详情顶上）
struct ActionTile: KLView {
    let title: String
    let symbol: String
    let action: () -> Void

    var klBody: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                TarsIcon(symbol: symbol, size: 32)
                Text(title).font(.ui(.caption).weight(.medium)).lineLimit(1)
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .background(Theme.tile, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}

/// 一排操作按钮里的一个（浅色胶囊）
struct ActionChip: KLView {
    let title: String
    let symbol: String
    let action: () -> Void

    var klBody: some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.ui(.footnote).weight(.medium))
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Theme.tile, in: Capsule())
        }
    }
}

// MARK: 改动报告

struct ChangesView: KLView {
    @EnvModel private var model
    @Environment(\.openRoute) private var open
    let key: String
    @State private var report: GitReport?
    @State private var error: String?
    @State private var asking: GitAsk?

    enum GitAsk: String, Identifiable {
        case commit, push
        var id: String { rawValue }
        var label: String { self == .commit ? L("让 Claude 提交") : L("让 Claude 推送") }
        var confirm: String { self == .commit ? L("让 Claude 把当前改动提交到 Git（只提交，不推送）") : L("让 Claude 把已提交的改动推送到远端（不会强推）") }
        /// 交给 Claude 去做（它会看 diff、写提交信息），手机上不直接动仓库（和网页版同样的话）
        var text: String {
            self == .commit
                ? L("请把当前的改动提交到 git：先看 git status 和 git diff，只提交和这次任务相关的文件，写一条简洁的中文提交信息，然后 git commit。先不要推送，提交完告诉我提交号和改了哪些文件。")
                : L("请把已经提交的改动推送到远端：先用 git status -sb 确认当前分支和要推的远端，然后 git push。推送失败或需要强推时先停下来告诉我，不要自行使用 --force。")
        }
    }

    var klBody: some View {
        List {
            if let r = report {
                if r.repo == nil {
                    Text(r.reason ?? L("此会话的目录不是 Git 仓库")).foregroundStyle(.secondary)
                } else {
                    Section {
                        HStack {
                            Text("⎇ \(r.branch ?? "(无分支)")" + (r.upstream.map { " → \($0)" } ?? "") + (r.ahead > 0 ? " · ↑\(r.ahead)" : "") + (r.behind > 0 ? " · ↓\(r.behind)" : ""))
                                .font(.ui(.footnote).monospaced()).klFontDesign(nil)
                            Spacer()
                            Text((r.repo.map { ($0 as NSString).lastPathComponent }) ?? "").font(.ui(.footnote)).foregroundStyle(.secondary)
                        }
                        Group {
                            if r.files.isEmpty { Text("工作区干净，无未提交的改动") }
                            else { Text("\(r.files.count) 个文件改动 · ") + Text("+\(r.totalAdd)").foregroundColor(Theme.added) + Text(" −\(r.totalDel)").foregroundColor(Theme.removed) }
                        }
                        .font(.ui(.subheadline))
                        if r.untrackedCount > 0 { Text("\(r.untrackedCount) 个新文件").font(.ui(.subheadline)) }
                        if model.session(key)?.canReply == true, !r.files.isEmpty || r.untrackedCount > 0 || r.ahead > 0 {
                            HStack(spacing: 10) {
                                if !r.files.isEmpty || r.untrackedCount > 0 { ActionChip(title: L("让 Claude 提交"), symbol: "checkmark.circle") { asking = .commit } }
                                if r.ahead > 0 { ActionChip(title: L("让 Claude 推送（↑%@）", "\(r.ahead)"), symbol: "arrow.up.circle") { asking = .push } }
                            }
                            .buttonStyle(.steady(.plain))
                        }
                    }
                    if !r.files.isEmpty || !r.untracked.isEmpty {
                        Section {
                            ForEach(r.files, id: \.path) { f in
                                fileRow(f.path, status: f.status, add: f.add ?? 0, del: f.del ?? 0)
                            }
                            ForEach(r.untracked, id: \.self) { path in fileRow(path, status: "??", add: 0, del: 0) }
                        } header: {
                            Text("未提交的改动").font(.sectionHeader)
                        }
                    }
                    if !r.commits.isEmpty {
                        Section {
                            ForEach(r.commits, id: \.hash) { c in
                                Button { open(.diff(key: key, path: nil, commit: c.hash, title: c.subject)) } label: {
                                    HStack(spacing: 8) {
                                        Text(c.hash).font(.ui(.caption).monospaced()).klFontDesign(nil).foregroundStyle(.secondary)
                                        Text(c.subject).foregroundStyle(.primary).lineLimit(1)
                                        Spacer()
                                        Text(Bytes.relative(c.ts)).font(.ui(.caption)).foregroundStyle(.tertiary)
                                    }
                                }
                                .buttonStyle(RowButtonStyle())
                            }
                        } header: {
                            Text("最近提交").font(.sectionHeader)
                        }
                    }
                }
            }
        }
        .overlay { if report == nil { if let error { LoadFailed(error: error) { await load() } } else { SkeletonPage(style: .changes(8)) } } }
        .animation(.skeletonFade, value: report == nil)   // 读回来时骨架淡出、内容淡入
        .navigationTitle("改动报告")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await load() }
        .refreshable { await load() }
        .confirmPanel(asking?.confirm ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), confirm: asking?.label ?? "") {
            guard let ask = asking else { return }
            model.send(key, text: ask.text, images: [])
            model.flash(L("已发送给 Claude"))
        }
    }

    private func fileRow(_ path: String, status: String, add: Int, del: Int) -> some View {
        let name = (path as NSString).lastPathComponent
        let dir = String(path.dropLast(name.count))
        let mark = ["M": L("改"), "A": L("增"), "D": L("删"), "R": L("名"), "C": L("复"), "U": L("冲"), "??": L("新")][status] ?? status
        let color: Color = status == "D" ? Theme.removed : (status == "??" || status == "A" ? Theme.added : .orange)
        return Button { open(.diff(key: key, path: path, commit: nil, title: name)) } label: {
            HStack(spacing: 8) {
                Text(mark).font(.ui(.caption2).weight(.bold)).foregroundStyle(color)
                    .frame(width: 20, height: 20).background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                (Text(dir).foregroundColor(.secondary) + Text(name).foregroundColor(.primary))
                    .font(.ui(.footnote).monospaced()).klFontDesign(nil).lineLimit(1).truncationMode(.head)
                Spacer()
                if add + del > 0 {
                    (Text("+\(add)").foregroundColor(Theme.added) + Text(" −\(del)").foregroundColor(Theme.removed)).font(.ui(.caption).monospacedDigit())
                }
            }
        }
        .buttonStyle(RowButtonStyle())
    }

    private func load() async {
        do { report = try await model.api.get(GitReport.self, "/api/git", ["key": key]); error = nil } catch { self.error = error.localizedDescription }
    }
}

// MARK: 对比（diff）

struct GitDiffView: KLView {
    @EnvModel private var model
    let key: String
    let path: String?
    let commit: String?
    let title: String
    @State private var lines: [String]?
    @State private var error: String?

    var klBody: some View {
        ScrollView {
            if let lines {
                if lines.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                    PageNote(text: L("无差异")).padding()
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            let (fg, bg) = colors(line)
                            Text(line.isEmpty ? " " : line)
                                .font(.app(size: 12, design: .monospaced)).klFontDesign(nil)
                                .foregroundStyle(fg)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(bg)
                        }
                    }
                    .padding(.vertical, 8)
                }
            } else if let error {
                LoadFailed(error: error) { await load() }.padding(.top, 40)
            } else {
                SkeletonPage(style: .code(18))
            }
        }
        .navigationTitle(title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await load() }
        // Claude 还在改：下拉刷新看最新的改动
        .refreshable { await load() }
    }

    private func load() async {
        do {
            var query = ["key": key]
            if let path { query["path"] = path }
            if let commit { query["commit"] = commit }
            let reply = try await model.api.get("/api/git/diff", query)
            lines = Array((reply["diff"] as? String ?? "").components(separatedBy: "\n").prefix(4000))
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func colors(_ line: String) -> (Color, Color) {
        if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("diff --git") || line.hasPrefix("index ") || line.hasPrefix("new file") {
            return (.secondary, .clear)
        }
        if line.hasPrefix("@@") { return (.secondary, Color.primary.opacity(0.05)) }
        if line.hasPrefix("+") { return (.primary, Theme.added.opacity(0.14)) }
        if line.hasPrefix("-") { return (.primary, Theme.removed.opacity(0.12)) }
        return (.primary, .clear)
    }
}

// MARK: 测试报告

struct TestsView: KLView {
    @EnvModel private var model
    let key: String
    @State private var runs: [TestRunInfo]?
    @State private var error: String?
    @State private var opened: TestRunInfo?

    var klBody: some View {
        List {
            if let runs {
                if runs.isEmpty {
                    // 空状态照系统样式（图标 + 标题 + 说明），不塞在卡片里
                    KLUnavailableView {
                        Label("尚未运行测试", systemImage: "checkmark.seal")
                    } description: {
                        Text("Claude 在此会话中运行 pytest、jest、vitest、go test、cargo test、npm test 等命令后，结果会显示在这里。")
                    }
                    .listRowBackground(Color.clear)
                } else {
                    let ok = runs.filter { $0.ok == true }.count
                    let bad = runs.filter { $0.ok == false }.count
                    Section {
                        ForEach(runs) { run in
                            #if KITELINE_MAC
                            // Mac 上测试报告开在面板里：NavigationLink { 详情 } 会推到主窗口右侧内容区（没有返回键、退不出来，11-13），
                            // 改成按钮 + 本页的 navigationDestination，只在面板自己的导航栈里推
                            Button { opened = run } label: {
                                HStack { row(run); Spacer(minLength: 6); Image(systemName: "chevron.right").font(.ui(.caption)).foregroundStyle(.tertiary) }
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            #else
                            NavigationLink { TestRunDetail(run: run) } label: { row(run) }
                            #endif
                        }
                    } header: {
                        Text(L("最近 %@ 次 · %@ 次通过", "\(runs.count)", "\(ok)") + (bad > 0 ? L(" · %@ 次失败", "\(bad)") : "")).textCase(nil).font(.sectionHeader)
                    }
                }
            }
        }
        .overlay { if runs == nil { if let error { LoadFailed(error: error) { await load() } } else { SkeletonPage(style: .list(5, lead: .icon)) } } }
        .animation(.skeletonFade, value: runs == nil)   // 读回来时骨架淡出、内容淡入
        .navigationTitle("测试报告")
        .klNavigationDestination(item: $opened) { TestRunDetail(run: $0) }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await load() }
        // 刚跑完一轮测试：下拉刷新，不用退出重进
        .refreshable { await load() }
    }

    private func load() async {
        do { runs = try await model.api.get(TestsReply.self, "/api/tests", ["key": key]).runs; error = nil } catch { self.error = error.localizedDescription }
    }

    private func row(_ run: TestRunInfo) -> some View {
        HStack(spacing: 10) {
            Group {
                if run.running { Image(systemName: "hourglass").foregroundStyle(Theme.claude) }
                else { Text(run.ok == true ? "✓" : (run.ok == false ? "✗" : "•")) }
            }
            .font(.ui(.headline)).foregroundStyle(run.ok == true ? Theme.added : (run.ok == false ? Theme.removed : .secondary))
            .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(run.title).lineLimit(1)
                let counts = run.passed.map { L("%@ 通过", "\($0)") + ((run.failed ?? 0) > 0 ? L(" · %@ 失败", "\(run.failed!)") : "") } ?? (run.summary ?? "")
                Text([Bytes.relative(run.ts), counts].filter { !$0.isEmpty }.joined(separator: " · ")).font(.ui(.caption)).foregroundStyle(.secondary)
            }
        }
    }
}

struct TestRunDetail: KLView {
    let run: TestRunInfo

    var klBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(text: L("命令"))
                MonoBlock(text: run.command)
                if let summary = run.summary, !summary.isEmpty {
                    SectionLabel(text: L("结果"))
                    PageNote(text: summary)
                }
                SectionLabel(text: L("输出（末尾）"))
                MonoBlock(text: run.output?.isEmpty == false ? run.output! : L("（无输出）"), error: run.ok == false)
            }
            .padding(16)
        }
        .navigationTitle(String(run.title.prefix(40)))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

// MARK: 项目文件（只读）

struct FilesView: KLView {
    @EnvModel private var model
    @Environment(\.openRoute) private var open
    let key: String
    @State var path: String
    @State private var list: FileList?
    @State private var error: String?
    @State private var query = ""
    @State private var found: FindReply?

    var klBody: some View {
        List {
            if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                if let found {
                    Section {
                        ForEach(found.results, id: \.self) { rel in
                            Button { open(.file(key: key, path: rel)) } label: {
                                FileRowLabel(name: (rel as NSString).lastPathComponent, sub: (rel as NSString).deletingLastPathComponent.isEmpty ? "./" : (rel as NSString).deletingLastPathComponent, dir: false, git: nil)
                            }
                            .buttonStyle(RowButtonStyle())
                        }
                    } header: {
                        Text(found.results.isEmpty ? L("未找到文件名包含「%@」的文件", "\(query)") : L("找到 %@ 个文件", "\(found.results.count)") + (found.truncated ? L("（仅列出部分结果）") : "")).textCase(nil).font(.sectionHeader)
                    }
                } else {
                    Text("正在搜索…").foregroundStyle(.secondary)
                }
            } else if let list {
                Section {
                    if list.entries.isEmpty { Text("空目录").foregroundStyle(.secondary) }
                    ForEach(list.entries, id: \.name) { e in
                        let rel = list.path.isEmpty ? e.name : "\(list.path)/\(e.name)"
                        Button {
                            if e.type == "dir" { path = rel } else { open(.file(key: key, path: rel)) }
                        } label: {
                            FileRowLabel(name: e.name + (e.link ? " ↪︎" : ""), sub: (e.type == "dir" ? "" : Bytes.size(e.size) + " · ") + Bytes.relative(e.mtime),
                                         dir: e.type == "dir", git: e.git)
                                .opacity(e.name.hasPrefix(".") ? 0.55 : 1)
                        }
                        .buttonStyle(RowButtonStyle())
                    }
                } header: {
                    // 当前路径当组头（单独一张卡片只放一个目录名太空）；路径深了左右滑
                    KiteHScroll {
                        HStack(spacing: 4) {
                            crumb((list.root as NSString).lastPathComponent.isEmpty ? L("项目") : (list.root as NSString).lastPathComponent, target: "")
                            let parts = list.path.split(separator: "/").map(String.init)
                            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                                Text("/").foregroundStyle(.tertiary)
                                crumb(part, target: parts.prefix(index + 1).joined(separator: "/"))
                            }
                        }
                    }
                    .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)   // 路径深了别把一排的总宽往上报
                    .textCase(nil)
                } footer: { Group {
                        if list.truncated { Text("此目录文件过多，仅列出前 2000 个。") }
                    }
                    .font(.ui(.footnote))
                }
            }
        }
        // 去掉分组列表给第一组留的那一大截上边距：路径紧跟在搜索框下面
        .klContentMargins(.top, 4, for: .scrollContent)
        .overlay { if list == nil, query.isEmpty { if let error { LoadFailed(error: error) { await load() } } else { SkeletonPage(style: .files(10)) } } }
        .animation(.skeletonFade, value: list == nil)   // 读回来时骨架淡出、内容淡入
        .panelSearch($query, prompt: L("按文件名搜索（多个关键词以空格分隔）"))
        .navigationTitle("项目文件")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: path) { await load() }
        // Claude 刚建了 / 删了文件：下拉刷新当前目录
        .refreshable { await load() }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            found = nil
            guard !q.isEmpty else { return }
            try? await Task.sleep(milliseconds: 400)
            guard !Task.isCancelled else { return }
            found = try? await model.api.get(FindReply.self, "/api/files/find", ["key": key, "q": q])
        }
    }

    private func crumb(_ label: String, target: String) -> some View {
        Button(label) { path = target }
            .font(.ui(.footnote).weight(target == path ? .semibold : .regular))
            .foregroundStyle(target == path ? Color.primary : Theme.claude)
            .buttonStyle(.steady(.plain))
    }

    private func load() async {
        do { list = try await model.api.get(FileList.self, "/api/files", ["key": key, "path": path]); error = nil } catch { self.error = error.localizedDescription }
    }
}

struct FileRowLabel: KLView {
    let name: String
    let sub: String
    let dir: Bool
    let git: String?

    var klBody: some View {
        HStack(spacing: 10) {
            if dir {
                TarsIcon(symbol: "folder.fill", size: 30)
            } else {
                // 文件：扩展名写在淡橙底上（和图标同一种双色）
                let ext = String(((name as NSString).pathExtension.isEmpty ? "·" : (name as NSString).pathExtension).prefix(4))
                Text(ext).font(.appFixed(size: 9, weight: .bold)).foregroundStyle(Theme.claude)
                    .frame(width: 30, height: 30).background(Theme.iconTile, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(name).foregroundStyle(.primary).lineLimit(1)
                if !sub.isEmpty { Text(sub).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
            if let git, let mark = ["M": L("改"), "A": L("增"), "D": L("删"), "R": L("名"), "?": L("新"), "•": "•"][git] {
                Text(mark).font(.ui(.caption2).weight(.bold)).foregroundStyle(git == "D" ? Theme.removed : (git == "?" || git == "A" ? Theme.added : .orange))
            }
            if dir { Image(systemName: "chevron.right").font(.ui(.caption).weight(.semibold)).foregroundStyle(.tertiary) }
        }
    }
}

struct FileView: KLView {
    @EnvModel private var model
    @Environment(\.dismiss) private var dismiss
    let key: String
    let path: String
    @State private var content: FileContent?
    @State private var error: String?
    @State private var showSource = false
    /// 0 = 内容，1 = 改动记录
    @State private var tab = 0

    private var name: String { (path as NSString).lastPathComponent }
    private var ext: String { (name as NSString).pathExtension.lowercased() }

    var klBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(path).font(.ui(.caption).monospaced()).klFontDesign(nil).foregroundStyle(.secondary)
                if let c = content {
                    Text([Bytes.size(c.size), c.lines > 0 ? L("%@ 行", "\(c.lines)") : "", Bytes.relative(c.mtime)].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.ui(.caption)).foregroundStyle(.secondary)
                    let edits = FileChanges.edits(model, key, path).count
                    LookSegmented(selection: $tab, options: [(0, L("内容")), (1, edits > 0 ? L("改动记录 %@", "\(edits)") : L("改动记录"))])
                    if tab == 1 {
                        FileChanges(key: key, path: path)
                    } else {
                    HStack(spacing: 10) {
                        if model.session(key)?.canReply == true {
                            ActionChip(title: L("在对话中引用"), symbol: "quote.opening") {
                                // Claude Code 认 @路径：把文件加进上下文
                                let draft = model.drafts[key] ?? ""
                                model.setDraft(key, (draft.trimmingCharacters(in: .whitespaces).isEmpty ? "" : draft.trimmingCharacters(in: .whitespaces) + " ") + "@\(path) ")
                                model.flash(L("已填入对话输入框"))
                            }
                        }
                        if let text = c.text { ActionChip(title: L("复制内容"), symbol: "doc.on.doc") { Clipboard.copy(text) } }
                        if ext == "md", c.text != nil { ActionChip(title: showSource ? L("查看预览") : L("查看源码"), symbol: "chevron.left.forwardslash.chevron.right") { showSource.toggle() } }
                    }
                    .buttonStyle(.steady(.plain))
                    body(c)
                    }
                } else if let error {
                    LoadFailed(error: error) { await load(reveal: false) }.padding(.top, 40)
                } else {
                    SkeletonPage(style: .code(20))
                }
            }
            .padding(14)
        }
        .navigationTitle(name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await load(reveal: false) }
        // Claude 刚改过这个文件：下拉刷新（看过的密钥文件刷新后重新遮住）
        .refreshable { await load(reveal: false) }
    }

    @ViewBuilder
    private func body(_ c: FileContent) -> some View {
        if c.secret {
            PageNote(text: L("此文件可能包含密钥或密码（.env、证书、私钥等），默认不显示。"), color: .orange)
            Button("仍然查看") { Task { await load(reveal: true) } }
        } else if c.image, let data = c.data.flatMap({ Data(base64Encoded: $0) }), ImageDisk.tooLarge(data) {
            // 文件不大、声明的像素却极多的图（见 ImageDisk.maxPixels）：整张解码会把手机内存吃光
            PageNote(text: L("图片尺寸过大（超过 6000 万像素），无法在手机上查看。"))
        } else if c.image, let data = c.data.flatMap({ Data(base64Encoded: $0) }), let image = PlatformImage(data: data) {
            Image(platform: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10))
                #if os(macOS)
                .frame(maxWidth: min(image.size.width, .infinity), alignment: .leading)   // 小图不拉大
                .zoomableOnClick([.local(data)], name: name)   // 点开能放大缩小、拖着看
                #endif
        } else if c.binary || c.tooLarge {
            PageNote(text: c.binary ? L("二进制文件，无法直接查看。") : L("图片过大（超过 6MB），无法在手机上查看。"))
        } else if let text = c.text {
            if ext == "md", !showSource {
                MarkdownView(text)
            } else {
                CodeView(text: text, hashComments: ["py", "sh", "bash", "zsh", "rb", "yml", "yaml", "toml", "conf", "ini", "r", "pl"].contains(ext) || name == "Dockerfile" || name == "Makefile")
            }
            if c.truncated { PageNote(text: L("文件超过 512KB，仅读取了前面部分")) }
        }
    }

    private func load(reveal: Bool) async {
        do {
            var query = ["key": key, "path": path]
            if reveal { query["reveal"] = "1" }
            content = try await model.api.get(FileContent.self, "/api/file", query)
        } catch { self.error = error.localizedDescription }
    }
}

/// 带行号、简单着色的代码（关键字、字符串、注释、数字）
struct CodeView: KLView {
    let text: String
    let hashComments: Bool

    private static let keywords: Set<String> = Set(("const let var function return if else for while do switch case break continue new class extends import from export default async await try catch finally throw typeof instanceof in of null undefined true false this super static public private protected interface type enum implements def lambda None True False self elif pass raise with as yield func guard struct protocol extension init nil package go defer chan range fn mut impl pub use mod match where crate then end local fi esac done echo").split(separator: " ").map(String.init))

    var klBody: some View {
        let lines = text.components(separatedBy: "\n")
        let shown = Array(lines.prefix(3000))
        LazyVStack(alignment: .leading, spacing: 1) {
            ForEach(Array(shown.enumerated()), id: \.offset) { index, line in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(index + 1)").foregroundStyle(.tertiary).frame(minWidth: 28, alignment: .trailing)
                    Text(highlight(line)).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.app(size: 12, design: .monospaced)).klFontDesign(nil)
            }
        }
        .padding(10)
        .background(Theme.code, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .copyCorner(text)
        if lines.count > shown.count { PageNote(text: L("仅显示前 3000 行（共 %@ 行）", "\(lines.count)")) }
    }

    // 代码高亮：深色模式下用亮一档的颜色（浅色的那几种压在深底上只有 3:1 左右，看不清）
    private static let stringColor = Theme.dynamic(light: 0xC2410C, dark: 0xFB923C)
    private static let numberColor = Theme.dynamic(light: 0x7C3AED, dark: 0xA78BFA)
    private static let keywordColor = Theme.dynamic(light: 0xBE185D, dark: 0xF472B6)

    // 分词的正则编译一次反复用：原来每一行都重新编译，几千行的文件打开、滑动都慢
    private static let hashTokens = try? NSRegularExpression(pattern: #"(#.*$|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|\b\d+(?:\.\d+)?\b|\b[A-Za-z_]\w*\b)"#)
    private static let slashTokens = try? NSRegularExpression(pattern: #"(//.*$|/\*.*?\*/|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`(?:\\.|[^`\\])*`|\b\d+(?:\.\d+)?\b|\b[A-Za-z_]\w*\b)"#)

    private func highlight(_ line: String) -> AttributedString {
        var out = AttributedString(line.isEmpty ? " " : line)
        guard let regex = hashComments ? Self.hashTokens : Self.slashTokens else { return out }
        let ns = line as NSString
        for match in regex.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
            let token = ns.substring(with: match.range)
            let color: Color?
            if token.hasPrefix("//") || token.hasPrefix("/*") || token.hasPrefix("#") { color = .secondary }
            else if token.hasPrefix("\"") || token.hasPrefix("'") || token.hasPrefix("`") { color = Self.stringColor }
            else if token.first?.isNumber == true { color = Self.numberColor }
            else if Self.keywords.contains(token) { color = Self.keywordColor }
            else { color = nil }
            guard let color, let range = Range(match.range, in: line),
                  let lower = AttributedString.Index(range.lowerBound, within: out),
                  let upper = AttributedString.Index(range.upperBound, within: out) else { continue }
            out[lower..<upper].foregroundColor = color
        }
        return out
    }
}

// MARK: 新任务

/// 新任务从哪个项目来（待办「创建会话」：原会话所在的机器和目录）
struct TaskOrigin: Hashable {
    var sourceId: String
    var cwd: String
}

struct NewTaskView: KLView {
    @EnvModel private var model
    @PanelDismiss private var dismiss
    var preset: ProjectInfo? = nil
    /// 从「定时任务」进来：只能建定时任务
    var scheduleOnly = false
    /// 从待办「创建会话」进来：任务内容先填好（选了哪个项目都带进去，用户看过、改好再开始），能找到原项目就直接选中
    var initialText: String? = nil
    var match: TaskOrigin? = nil
    /// 从提示词链接进来：链接里写的项目（目录名、路径或 owner/repo）。只对上一个就直接选中，几台电脑上都有就筛出来让你挑
    var hint: String? = nil
    @State private var projects: [ProjectInfo]?
    @State private var error: String?
    @State private var query = ""
    @State private var picked: ProjectInfo?
    /// 设备（来源 id）、项目（项目名 = 目录最后一级）筛选，空 = 全部：打开时带入会话列表正筛着的，在这里改不影响会话列表
    @State private var sourceFilter = ""
    @State private var projectFilter = ""
    @AppStorage("listSource") private var listSource = ""
    @AppStorage("listProject") private var listProject = ""
    /// 「打开其他文件夹」：在哪台电脑上一层层点
    @State private var browsing: SourceInfo?

    var klBody: some View {
        KLNavigationStack {
            Group {
                if let picked {
                    ComposeTask(project: picked, scheduleOnly: scheduleOnly, change: { self.picked = nil }) { dismiss() }
                } else {
                    projectList
                }
            }
            .klNavigationDestination(item: $browsing) { source in
                FolderPicker(sourceId: source.id, machine: source.name,
                             start: FolderStart.usual((projects ?? []).filter { $0.sourceId == source.id }.map(\.cwd))) { path in
                    adopt(path, source: source)
                }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.panelToolbarButton() } }
        }
        .task {
            if let preset { picked = preset }
            // 先用上次取到的列表（项目不常变），马上能选；后台再取新的换上（每次打开都从头等电脑问一圈太慢，11-20 反馈）
            if let cached = model.api.cached(ProjectsReply.self, "/api/projects") { adoptProjects(cached.projects, first: true) }
            do {
                let reply = try await model.api.getCaching(ProjectsReply.self, "/api/projects")
                adoptProjects(reply.projects, first: projects == nil)
            } catch { if projects == nil { self.error = error.localizedDescription } }
        }
        .klOnChange(of: picked?.id) { _, _ in fill() }
        .onAppear { fill() }
        .paywallHost()
        #if os(macOS)
        .panelFrame(width: 600, height: 640)
        #endif
    }

    /// 列表到了。first：头一次到（缓存或刚取的）才带入筛选、按待办 / 链接预选；后面换新列表时不动你已经筛的、选的
    private func adoptProjects(_ list: [ProjectInfo], first: Bool) {
        projects = list.filter(\.exists)
        guard first else { return }
        if picked == nil, let match, let found = projects?.first(where: { $0.sourceId == match.sourceId && $0.cwd == match.cwd }) {
            picked = found
        }
        carryFilters()
        if picked == nil, let hint {
            let found = projects?.filter { PromptLink.matches(hint, cwd: $0.cwd, name: $0.name) } ?? []
            if found.count == 1 {
                picked = found[0]
            } else if let first = found.first {
                sourceFilter = ""
                projectFilter = first.name
            }
        }
    }

    /// 选中项目时把带来的内容填进它的草稿（那个项目已经有草稿就不盖掉）
    private func fill() {
        guard let initialText, !initialText.isEmpty, let picked else { return }
        let key = ComposeTask.draftKey(picked)
        if (model.drafts[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { model.setDraft(key, initialText) }
    }

    /// 带入会话列表正筛着的设备、项目（列表当没筛的——机器不在了、项目里已没有运行中的会话——这里也不筛）；
    /// 已经定了项目（从项目页、待办来的）时，和它对不上的那一项放开，回来换项目时看得见它
    private func carryFilters() {
        let all = projects ?? []
        if model.sources.contains(where: { $0.id == listSource }), all.contains(where: { $0.sourceId == listSource }) {
            sourceFilter = listSource
        }
        if model.sessions.contains(where: { $0.projectName == listProject }),
           all.contains(where: { $0.name == listProject }) {
            projectFilter = listProject
        }
        if let picked {
            if !sourceFilter.isEmpty, sourceFilter != picked.sourceId { sourceFilter = "" }
            if !projectFilter.isEmpty, projectFilter != picked.name { projectFilter = "" }
        }
    }

    /// 设备那排：有项目的设备，按会话列表的先后；个数跟着项目筛选走
    private func sourceOptions(_ searched: [ProjectInfo]) -> [ScopeBar.Option] {
        let rank = Dictionary(model.sources.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        var names: [String: String] = [:]
        for p in projects ?? [] where names[p.sourceId] == nil { names[p.sourceId] = p.sourceName }
        let inProject = searched.filter { projectFilter.isEmpty || $0.name == projectFilter }
        return names.keys.sorted { (rank[$0] ?? .max, names[$0] ?? "") < (rank[$1] ?? .max, names[$1] ?? "") }.map { id in
            ScopeBar.Option(id: id, title: names[id] ?? id, count: inProject.filter { $0.sourceId == id }.count)
        }
    }

    /// 项目那排：按列表里的先后（最近用过的在前），个数跟着设备筛选走；筛着的那个这台设备上没有也列着
    private func projectOptions(_ searched: [ProjectInfo]) -> [ScopeBar.Option] {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for p in searched where sourceFilter.isEmpty || p.sourceId == sourceFilter {
            if counts[p.name] == nil { order.append(p.name) }
            counts[p.name, default: 0] += 1
        }
        if !projectFilter.isEmpty, counts[projectFilter] == nil { order.insert(projectFilter, at: 0) }
        return order.map { ScopeBar.Option(id: $0, title: $0, count: counts[$0] ?? 0) }
    }

    private var projectList: some View {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let searched = (projects ?? []).filter { p in q.isEmpty || "\(p.name) \(p.cwd) \(p.sourceName) \(p.title ?? "")".lowercased().contains(q) }
        let shown = searched.filter { (sourceFilter.isEmpty || $0.sourceId == sourceFilter) && (projectFilter.isEmpty || $0.name == projectFilter) }
        let sources = sourceOptions(searched)
        let names = projectOptions(searched)
        let bySource = sources.count > 1 || !sourceFilter.isEmpty
        let byProject = names.count > 1 || !projectFilter.isEmpty
        return List {
            // 设备、项目两排胶囊（同会话列表）：不止一台设备、不止一个项目时才有
            if bySource || byProject {
                VStack(alignment: .leading, spacing: 8) {
                    if bySource {
                        ScopeBar(symbol: "desktopcomputer", allTitle: L("全部设备"), options: sources, selection: $sourceFilter)
                    }
                    if byProject {
                        ScopeBar(symbol: "folder", allTitle: L("全部项目"), options: names, selection: $projectFilter)
                    }
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                .klListRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            Section {
                ForEach(shown) { p in
                    Button { picked = p } label: { ProjectPickRow(project: p) }.buttonStyle(RowButtonStyle())
                }
                if projects != nil, shown.isEmpty {
                    Text(projects?.isEmpty == true ? "暂无项目。" : "无匹配的项目").foregroundStyle(.secondary)
                }
                if projects != nil, model.hostFeatures.contains("dirs") { otherFolderRow }
            } footer: {
                // 读取中上面盖着骨架：说明等读回来再出，不然和骨架叠在一起（11-16）
                if projects != nil {
                    Text("各机器上最近使用过 Claude Code 的目录、正在运行的会话，以及电脑上已打开的 VS Code 窗口。")
                        .font(.ui(.footnote))
                }
            }
        }
        .overlay { if projects == nil { if let error { Text(error).foregroundStyle(.secondary) } else { SkeletonPage("正在读取项目…", style: .list(5, trail: .none)) } } }
        .animation(.skeletonFade, value: projects == nil)   // 读回来时骨架淡出、内容淡入
        .panelSearch($query, prompt: L("搜索项目"))
        .navigationTitle(scheduleOnly ? "定时任务 · 选择项目" : "新任务 · 选择项目")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

extension NewTaskView {
    /// 列表最后一行「打开其他文件夹…」：没在列表里的目录（还没用过 Claude Code、新建的项目）。
    /// 筛着某台设备就在它上面选；没筛、在线的不止一台时先挑电脑
    @ViewBuilder fileprivate var otherFolderRow: some View {
        let online = model.sources.filter(\.online)
        let targets = online.filter { $0.id == sourceFilter }.isEmpty ? online : online.filter { $0.id == sourceFilter }
        let label = HStack(spacing: 10) {
            Image(systemName: "plus").font(.ui(.body).weight(.semibold)).foregroundStyle(Theme.claude)
                .frame(width: 38, height: 38)
                .background(Circle().strokeBorder(Theme.claude.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
            VStack(alignment: .leading, spacing: 2) {
                Text("打开其他文件夹…").foregroundStyle(Theme.claude).lineLimit(1)
                Text(targets.count == 1 ? L("在「%@」上选择任意文件夹，在其中新建会话", targets[0].name) : L("选择任意电脑上的任意文件夹，在其中新建会话"))
                    .font(.ui(.caption)).foregroundStyle(Color.secondary).lineLimit(1)   // 做成菜单时标签整体染主题色：用定死的灰
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        if targets.count > 1 {
            Menu {
                ForEach(targets, id: \.id) { source in
                    Button(source.name) { browsing = source }
                }
            } label: { label }
        } else {
            Button { browsing = targets.first } label: { label }
                .buttonStyle(RowButtonStyle())
                .disabled(targets.isEmpty)
        }
    }

    /// 选好的文件夹放进列表最前面（换项目时看得见），直接去写任务
    fileprivate func adopt(_ path: String, source: SourceInfo) {
        let project = projects?.first { $0.sourceId == source.id && $0.cwd == path } ?? ProjectInfo(picked: path, source: source)
        if projects?.contains(where: { $0.id == project.id }) == false { projects?.insert(project, at: 0) }
        browsing = nil
        picked = project
    }
}

struct ProjectPickRow: KLView {
    let project: ProjectInfo

    var klBody: some View {
        let p = project
        HStack(spacing: 10) {
            Avatar(text: Format.initials(p.name), size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(p.name).foregroundStyle(.primary).lineLimit(1)
                Text("\(p.sourceName) · \(Bytes.shortPath(p.cwd))").font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                if p.live > 0 { Text("\(p.live) 个会话").font(.ui(.caption2)).foregroundStyle(Theme.added) }
                else if p.open { Text("已打开").font(.ui(.caption2)).foregroundStyle(Theme.claude) }
                Text(Bytes.relative(p.lastActive)).font(.ui(.caption2)).foregroundStyle(.tertiary)
            }
        }
    }
}

/// 写新任务：现在开始（可附图、可放进独立分支）或定时
struct ComposeTask: KLView {
    @EnvModel private var model
    let project: ProjectInfo
    let scheduleOnly: Bool
    let change: () -> Void
    let done: () -> Void
    @State private var when = "now"
    @State private var repeatMode = ComposeTask.initialRepeat
    /// 定时任务默认的重复方式。截图版可用 KITELINE_DEMO_REPEAT 预选（模拟器点测时系统菜单里的选项点不到）
    #if SNAPSHOT
    static let initialRepeat = ProcessInfo.processInfo.environment["KITELINE_DEMO_REPEAT"] ?? "daily"
    #else
    static let initialRepeat = "daily"
    #endif
    @State private var date = Date().addingTimeInterval(86400)
    @State private var time = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()
    /// 「每隔几小时」：隔几小时、当天最后一次不晚于几点（开始时间用上面的 time）
    @State private var every = 2
    @State private var until = Calendar.current.date(bySettingHour: 23, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var isolated = false
    @State private var canIsolate = false
    @State private var worktrees = 0
    // 使用 Git 控制版本（12-05 用户，同 NewSessionPage）：已是仓库 → 开着灰掉；不是 → 默认开、可关；nil = 不显示
    @State private var gitState: Bool?
    @State private var useGit = true
    @State private var picks: [KLPhotoItem] = []
    @State private var attachments: [ComposeAttachment] = []
    /// 剪贴板里有图：附图那一栏多一行「粘贴」
    @State private var clipboardImage = false
    @State private var busy = false
    @State private var overCap: String?
    /// 除了 Claude Code 还能选的 agent（这台电脑上装着、可以在后台运行的，见 GET /api/launchable）；空 = 不显示选择
    @State private var agents: [LaunchableAgent] = []
    @State private var agent = "claude-code"
    /// 那台电脑有没有 Claude Code（没有就不列它）
    @State private var hasClaude = true
    @FocusState private var focused: Bool

    struct LaunchableAgent: Identifiable, Equatable {
        let id: String
        let name: String
        /// 桌面应用经界面新建（如 WorkBuddy）：会在电脑上切到它、填好并发送，不是在后台运行
        var viaUI = false
        /// 装了、却不能从 Kiteline 新建：原因（列表里注明「无法新建」，选中时说明、不能开始）
        var reason: String? = nil
        /// 新建时能选的模型、思考强度、权限模式（Codex：watcher 的 launch_choices）；nil = 这家只能用默认的
        var options: AgentOptions? = nil

        var label: String { reason == nil ? name : L("%@（无法新建）", name) }

        /// GET /api/launchable 的回复 → (那台电脑有没有 Claude Code, 除 Claude Code 外的各家：能新建的在前、新建不了的带原因在后)。
        /// 老版本电脑端不给 claude，当有（12-08 反馈：没装 Claude Code 的电脑别把它当默认）
        static func parse(_ reply: [String: Any]?) -> (claude: Bool, agents: [LaunchableAgent]) {
            var out: [LaunchableAgent] = []
            for row in reply?["agents"] as? [[String: Any]] ?? [] {
                guard let id = row["id"] as? String, !id.isEmpty, id != "claude-code" else { continue }
                let options = (row["options"] as? [String: Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
                    .flatMap { try? JSONDecoder().decode(AgentOptions.self, from: $0) }
                out.append(LaunchableAgent(id: id, name: row["name"] as? String ?? id, viaUI: row["via"] as? String == "ui", options: options))
            }
            for row in reply?["unavailable"] as? [[String: Any]] ?? [] {
                guard let id = row["id"] as? String, !id.isEmpty, !out.contains(where: { $0.id == id }) else { continue }
                let zh = row["reason"] as? String ?? ""
                let text = Lang.shared.isEnglish ? (row["reasonEn"] as? String ?? zh) : zh
                out.append(LaunchableAgent(id: id, name: row["name"] as? String ?? id, reason: text.isEmpty ? L("无法从 Kiteline 新建") : text))
            }
            return (reply?["claude"] as? Bool != false, out)
        }
    }

    /// 输入框那一节的最后一行（键盘弹出后滚到这里）
    private static let inputEnd = "compose-input-end"
    static func draftKey(_ project: ProjectInfo) -> String { "new:\(project.sourceId)\n\(project.cwd)" }
    private var draftKey: String { Self.draftKey(project) }
    private var text: Binding<String> { Binding(get: { model.drafts[draftKey] ?? "" }, set: { model.setDraft(draftKey, $0) }) }
    private var ready: Bool { project.open || project.live > 0 }
    private var scheduled: Bool { scheduleOnly || when == "sched" }
    /// 输入框上面那几节有几行（变了就把输入框重新滚到键盘上方）
    private var optionsShape: String { "\(scheduled)|\(repeatMode == "once")|\(attachments.count)|\(clipboardImage)|\(canIsolate)|\(agents.count)" }
    /// 选了别家 agent（定时任务只做 Claude Code）
    private var otherAgent: LaunchableAgent? { scheduled ? nil : agents.first { $0.id == agent } }

    var klBody: some View {
        // 输入框在最后一节：键盘弹出后系统只保证光标那一行露出来，这里再把整个输入框连同「按住说话」滚到键盘上方
        ScrollViewReader { proxy in
            Form {
                Section {
                    Button(action: change) { ProjectPickRow(project: project) }.buttonStyle(RowButtonStyle())
                    if !scheduleOnly {
                        Picker("执行时间", selection: $when) {
                            Text("现在开始").tag("now")
                            Text("定时").tag("sched")
                        }
                        .pickerStyle(.segmented)
                    }
                    if !scheduled, !agents.isEmpty {
                        Picker("Agent", selection: $agent) {
                            if hasClaude { Text(verbatim: "Claude Code").tag("claude-code") }
                            ForEach(agents) { Text(verbatim: $0.label).tag($0.id) }
                        }
                        .pickerStyle(.menu)
                    }
                }
                #if os(macOS)
                // Mac 的面板没有键盘挡住的问题：保持原来的顺序（输入框在选项上面）和底部的「开始」按钮
                inputSection
                #endif
                if scheduled {
                    Section {
                        Picker("重复", selection: $repeatMode) {
                            Text("每天").tag("daily")
                            Text("工作日（周一至周五）").tag("weekdays")
                            Text("每隔几小时").tag("hourly")
                            Text("仅一次").tag("once")
                        }
                        if repeatMode == "once" { DatePicker("日期", selection: $date, displayedComponents: .date) }
                        if repeatMode == "hourly" {
                            // 每隔几小时：从开始时间起每隔这么久一次，到结束时间为止，天天如此
                            Picker("间隔", selection: $every) {
                                ForEach([1, 2, 3, 4, 6, 8, 12], id: \.self) { hours in Text(L("每 %lld 小时", count: hours)).tag(hours) }
                            }
                            DatePicker("开始时间", selection: $time, displayedComponents: .hourAndMinute)
                            DatePicker("结束时间", selection: $until, displayedComponents: .hourAndMinute)
                        } else {
                            DatePicker("时间", selection: $time, displayedComponents: .hourAndMinute)
                        }
                    } footer: { Group {
                            Text("到达设定时间后，Kiteline 将在该项目的 VS Code 窗口中新建会话并发送任务（电脑需保持开机；因睡眠错过的任务会在 1 小时内补执行）。")
                        }
                        .font(.ui(.footnote))
                    }
                } else {
                    Section {
                        KLPhotosPicker(selection: $picks, maxSelectionCount: 6) { Label("附图片", systemImage: "photo") }
                        // 剪贴板里有图（刚截的屏、别处拷的图）：系统输入框只粘贴文字，另给一个「粘贴」（同发消息、加待办）
                        if clipboardImage, attachments.count < 6 {
                            HStack(spacing: 10) {
                                Label("剪贴板里有图片", systemImage: "doc.on.clipboard").foregroundStyle(.secondary)
                                Spacer(minLength: 8)
                                PasteButton(supportedContentTypes: [.image]) { providers in
                                    Task {
                                        ClipboardImage.handled = ClipboardImage.changeCount
                                        clipboardImage = false
                                        let images = await DroppedImages.load(providers)
                                        if images.isEmpty { model.flash(L("无法读取剪贴板里的图片")) }
                                        for raw in images where attachments.count < 6 {
                                            guard let prepared = ImagePrep.prepare(raw) else { continue }
                                            attachments.append(ComposeAttachment(name: "image-\(attachments.count + 1).jpg", data: prepared.jpeg, preview: prepared.preview))
                                        }
                                    }
                                }
                                .labelStyle(.titleAndIcon)
                                .klButtonBorderShape(.capsule)
                                .controlSize(.small)
                            }
                        }
                        if !attachments.isEmpty {
                            KiteHScroll {
                                HStack(spacing: 8) {
                                    ForEach(attachments) { item in
                                        if let image = PlatformImage(data: item.preview) {
                                            Image(platform: image).resizable().scaledToFill().frame(width: 60, height: 60)
                                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                                .overlay(alignment: .topTrailing) {
                                                    Button { attachments.removeAll { $0.id == item.id } } label: {
                                                        Image(systemName: "xmark.circle.fill").foregroundStyle(.white, .black.opacity(0.6))
                                                            .frame(width: 30, height: 30, alignment: .topTrailing).contentShape(Rectangle())
                                                    }
                                                    .buttonStyle(.steady(.plain))
                                                    .accessibilityLabel("移除图片")
                                                }
                                        }
                                    }
                                }
                            }
                            .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)   // 图多了别把一排的总宽往上报
                        }
                        if let hasGit = gitState {
                            Toggle(isOn: hasGit ? .constant(true) : $useGit) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("使用 Git 控制版本")
                                    Text(hasGit ? L("此项目已在使用 Git") : L("在项目文件夹里建立本地 Git 仓库，并先提交一次当前文件作为初始快照，Agent 改坏了可以回滚"))
                                        .font(.ui(.caption)).foregroundStyle(.secondary)
                                }
                            }
                            .disabled(hasGit)
                        }
                        if canIsolate {
                            Toggle(isOn: $isolated) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("在独立分支里做")
                                    Text(L("新建 Git worktree（分支以 tars/ 开头），Claude 仅在其中修改，不影响主目录中正在进行的改动") + (worktrees > 0 ? L("（此仓库已有 %@ 个 Kiteline 分支）", "\(worktrees)") : ""))
                                        .font(.ui(.caption)).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } footer: { Group {
                            if let reason = otherAgent?.reason {
                                Text(reason)
                            } else if let otherAgent {
                                Text(otherAgent.viaUI ? L("将在电脑上的 %@ 中新建任务并发送（会短暂切到 %@）", otherAgent.name, otherAgent.name)
                                     : L("将在电脑后台运行 %@，可在手机上查看和操作", otherAgent.name))
                            } else {
                                Text(isolated ? L("会在电脑上为新分支打开一个新的 VS Code 窗口") + (project.kind == "ssh" ? L("（Remote-SSH，约需十余秒）") : "")
                                     : (ready ? L("在已打开的 VS Code 窗口里新建会话") : L("将先在电脑上打开此项目的 VS Code 窗口") + (project.kind == "ssh" ? L("（Remote-SSH，约需十余秒）") : "")))
                            }
                        }
                        .font(.ui(.footnote))
                    }
                }
                #if os(macOS)
                Section {
                    Button {
                        Task { await go(override: false) }
                    } label: {
                        Text(busy ? (scheduled ? "正在创建…" : (ready || otherAgent != nil ? "正在新建会话…" : "正在打开 VS Code…")) : (scheduled ? "创建定时任务" : "开始"))
                            .font(.ui(.headline)).frame(maxWidth: .infinity)
                    }
                    .disabled(busy)
                }
                #else
                // 输入框放在最后：键盘弹出时它正好在键盘上方，附图、分支这些选项在上面
                inputSection
                #endif
            }
            #if os(iOS)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                guard focused else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.inputEnd, anchor: .bottom) }
            }
            // 上面的选项多了一行、少了一行（切到定时、附了图、读到是 Git 仓库）：输入框跟着挪，仍贴着键盘
            .klOnChange(of: optionsShape) { _, _ in
                guard focused else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.inputEnd, anchor: .bottom) }
                }
            }
            #endif
        }
        .navigationTitle(scheduled ? "定时任务" : "新任务")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        #if os(iOS)
        // 「开始」放在右上角：键盘弹着也点得到（接了键盘时 ⌘↩）
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if busy { ProgressView() } else {
                    Button(scheduled ? "创建" : "开始") { Task { await go(override: false) } }
                        .fontWeight(.semibold)
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
        }
        #endif
        .onAppear {
            focused = true
            clipboardImage = ClipboardImage.offer
        }
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in clipboardImage = ClipboardImage.offer }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in clipboardImage = ClipboardImage.offer }
        #endif
        .task {
            guard let info = try? await model.api.get("/api/repo-info", ["sourceId": project.sourceId, "cwd": project.cwd]) else { return }
            let repo = info["repo"] as? String != nil || info["repo"] as? Bool == true
            if model.hostFeatures.contains("gitEnable") {
                gitState = repo
                useGit = info["gitDefault"] as? Bool ?? true
            }
            guard repo else { return }
            canIsolate = true
            worktrees = (info["worktrees"] as? [Any])?.count ?? 0
        }
        .task(id: project.sourceId) {
            // 这台电脑上还能选哪几家 agent（老版本电脑端、Windows 电脑为空，就不显示选择）
            let reply = try? await model.api.get("/api/launchable", ["sourceId": project.sourceId])
            (hasClaude, agents) = LaunchableAgent.parse(reply)
            if !agents.contains(where: { $0.id == agent }) || (agent == "claude-code" && !hasClaude) {
                agent = hasClaude ? "claude-code" : (agents.first { $0.reason == nil }?.id ?? "claude-code")
            }
        }
        .klOnChange(of: picks) { _, items in
            guard !items.isEmpty else { return }
            picks = []
            Task {
                for item in items {
                    if let raw = try? await item.loadTransferable(type: Data.self), let prepared = ImagePrep.prepare(raw) {
                        attachments.append(ComposeAttachment(name: "image-\(attachments.count + 1).jpg", data: prepared.jpeg, preview: prepared.preview))
                    }
                }
            }
        }
        .confirmPanel(overCap.map { L("%@。仍要开始吗？", $0) } ?? "", isPresented: Binding(get: { overCap != nil }, set: { if !$0 { overCap = nil } }),
                      confirm: L("仍然开始")) { Task { await go(override: true) } }
    }

    /// 任务输入框那一节：iPhone / iPad 排在最后（贴着键盘），Mac 排在选项上面
    @ViewBuilder private var inputSection: some View {
        #if os(iOS)
        Section {
            inputField
            // 说出来转成文字接在后面（同对话页的「转文字」），改好再点开始
            HoldToDictate { said in text.wrappedValue = Dictation.append(said, to: text.wrappedValue) }
                .klListRowSeparator(.hidden)
                .id(Self.inputEnd)
        } footer: {
            // 「开始」在右上角：发出去之后的进展写在输入框下面（键盘上方看得到）
            if busy {
                Text(scheduled ? "正在创建…" : (ready || otherAgent != nil ? "正在新建会话…" : "正在打开 VS Code…")).font(.ui(.footnote))
            }
        }
        #else
        Section {
            inputField
            MacDictateButton { said in text.wrappedValue = Dictation.append(said, to: text.wrappedValue) }
        }
        #endif
    }

    private var inputField: some View {
        KLTextField(otherAgent.map { L("请描述需要 %@ 在此项目中完成的任务", $0.name) } ?? L("请描述需要 Claude 在此项目中完成的任务"),
                  text: text, axis: .vertical)
            .klLineLimit(5...12)
            .focused($focused)
    }

    private func go(override: Bool) async {
        let prompt = (model.drafts[draftKey] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty || (!scheduled && !attachments.isEmpty) else { model.flash(L("请先填写任务内容")); focused = true; return }
        if let reason = otherAgent?.reason { model.flash(reason); return }
        busy = true
        defer { busy = false }
        // 使用 Git 控制版本：还不是仓库时，开着先建本地仓库并提交初始快照；关了记下这个文件夹不自动建
        if gitState == false {
            do {
                _ = try await model.api.post("/api/git-enable", body: ["sourceId": project.sourceId, "cwd": project.cwd, "on": useGit])
            } catch {
                if useGit { model.flash(L("未能启用 Git：%@", error.localizedDescription)) }
            }
        }
        if scheduled {
            let c = Calendar.current.dateComponents([.hour, .minute], from: time)
            let d = Calendar.current.dateComponents([.year, .month, .day], from: date)
            do {
                var body: [String: Any] = [
                    "sourceId": project.sourceId, "cwd": project.cwd, "prompt": prompt, "repeat": repeatMode,
                    "time": String(format: "%02d:%02d", c.hour ?? 9, c.minute ?? 0),
                    "date": String(format: "%04d-%02d-%02d", d.year ?? 2026, d.month ?? 1, d.day ?? 1),
                ]
                if repeatMode == "hourly" {
                    let last = Calendar.current.dateComponents([.hour, .minute], from: until)
                    body["every"] = every
                    body["until"] = String(format: "%02d:%02d", last.hour ?? 23, last.minute ?? 0)
                }
                let reply = try await model.api.post("/api/schedules", body: body)
                model.setDraft(draftKey, "")
                model.flash(L("已创建：%@", "\((reply["schedule"] as? [String: Any])?["label"] as? String ?? "定时任务")"))
                done()
            } catch { model.show(error) }
            return
        }
        Haptics.tap()
        do {
            var body: [String: Any] = [
                "sourceId": project.sourceId, "cwd": project.cwd, "text": prompt,
                "images": attachments.map { ["name": $0.name, "data": $0.data.base64EncodedString()] },
                "override": override, "worktree": isolated && canIsolate,
            ]
            if let otherAgent { body["agent"] = otherAgent.id }
            let reply = try await model.api.post("/api/new-session", body: body)
            model.setDraft(draftKey, "")
            model.awaitNewSession(sourceId: project.sourceId, cwd: reply["cwd"] as? String ?? project.cwd)
            if let branch = reply["branch"] as? String { model.flash(L("已在独立分支 %@ 开始", "\(branch)")) }
            else { model.flash(reply["submitted"] as? Bool == true ? L("已开始，等待新会话出现…") : (reply["message"] as? String ?? L("已新建会话"))) }
            done()
        } catch let error as APIError where error.data["capExceeded"] as? Bool == true {
            overCap = error.message
        } catch {
            model.show(error)
        }
    }
}

/// 文件的改动记录：Git 里还没提交的改动，加上这次对话里 Claude 对它的每一次修改（新的在上）
struct FileChanges: KLView {
    @EnvModel private var model
    @Environment(\.openRoute) private var open
    let key: String
    /// 相对会话目录的路径
    let path: String
    @State private var git: GitReport?
    @State private var loaded = false
    @State private var expanded: Set<String> = []

    /// 对话里改这个文件的那些步骤（Edit / MultiEdit / Write），新的在前
    @MainActor
    static func edits(_ model: AppModel, _ key: String, _ path: String) -> [ChatItem] {
        let cwd = model.session(key)?.cwd ?? model.pastMeta[key]?.cwd
        let full = cwd.map { ($0 as NSString).appendingPathComponent(path) }
        return model.chat(key).items.values
            .filter { item in
                guard item.t == "tool", ["Edit", "MultiEdit", "Write"].contains(item.name ?? ""),
                      let target = item.input?["file_path"]?.string else { return false }
                if let full { return (target as NSString).standardizingPath == (full as NSString).standardizingPath }
                return target == path || target.hasSuffix("/" + path)
            }
            .sorted { ChatItem.ordered($1, $0) }
    }

    var klBody: some View {
        let edits = Self.edits(model, key, path)
        VStack(alignment: .leading, spacing: 12) {
            gitSection
            if edits.isEmpty {
                PageNote(text: L("已加载的对话中，Claude 未修改过此文件。"))
            } else {
                Text("本次对话中修改了 \(edits.count) 次").font(.ui(.footnote).weight(.semibold)).foregroundStyle(.secondary)
                ForEach(edits) { item in editCard(item) }
            }
        }
        .task {
            git = try? await model.api.get(GitReport.self, "/api/git", ["key": key])
            loaded = true
        }
    }

    /// 相对仓库根目录的路径（Git 那边认这个；会话目录可能是仓库里的子目录）
    private var repoPath: String {
        guard let repo = git?.repo, let cwd = model.session(key)?.cwd ?? model.pastMeta[key]?.cwd else { return path }
        let full = ((cwd as NSString).appendingPathComponent(path) as NSString).standardizingPath
        let root = (repo as NSString).standardizingPath + "/"
        return full.hasPrefix(root) ? String(full.dropFirst(root.count)) : path
    }

    @ViewBuilder
    private var gitSection: some View {
        let rel = repoPath
        let changed = git?.files.first { $0.path == rel }
        let untracked = git?.untracked.contains(rel) == true
        if changed != nil || untracked {
            Button { open(.diff(key: key, path: rel, commit: nil, title: (path as NSString).lastPathComponent)) } label: {
                HStack(spacing: 10) {
                    TarsIcon(symbol: "arrow.triangle.branch", size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(untracked ? "新文件，尚未提交" : "有尚未提交的改动").foregroundStyle(.primary)
                        if let changed, changed.add != nil || changed.del != nil {
                            HStack(spacing: 6) {
                                Text("+\(changed.add ?? 0)").foregroundStyle(Theme.added)
                                Text("−\(changed.del ?? 0)").foregroundStyle(Theme.removed)
                            }
                            .font(.ui(.caption).monospacedDigit())
                        }
                    }
                    Spacer()
                    Text("查看 diff").font(.ui(.subheadline)).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.ui(.caption).weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding(12)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(RowButtonStyle())
        } else if loaded, git?.repo != nil {
            PageNote(text: L("此文件在 Git 中无未提交的改动。"))
        }
    }

    private func editCard(_ item: ChatItem) -> some View {
        let open = expanded.contains(item.id)
        let stat = Tools.diffStat(item)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.klSnappy(duration: 0.2)) { if open { expanded.remove(item.id) } else { expanded.insert(item.id) } }
            } label: {
                HStack(spacing: 8) {
                    Text(item.name == "Write" ? "写入整个文件" : (item.name == "MultiEdit" ? "多处修改" : "修改")).foregroundStyle(.primary)
                    if let stat {
                        Text("+\(stat.added)").foregroundStyle(Theme.added)
                        Text("−\(stat.removed)").foregroundStyle(Theme.removed)
                    }
                    Spacer()
                    if let ts = item.ts { Text(Format.messageTime(ts)).foregroundStyle(.secondary) }
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.ui(.caption).weight(.semibold)).foregroundStyle(.tertiary)
                }
                .font(.ui(.subheadline).monospacedDigit())
                .contentShape(Rectangle())
            }
            .buttonStyle(.steady(.plain))
            if open { ToolInput(item: item) }
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

extension Notification.Name {
    /// 在项目详情里隐藏了项目：项目列表重新读
    static let klProjectsHidden = Notification.Name("klProjectsHidden")
    /// 项目卡片 / 详情里启用了 Git：项目列表重新拉，卡片换成分支、改动
    static let klProjectsGit = Notification.Name("klProjectsGit")
}
