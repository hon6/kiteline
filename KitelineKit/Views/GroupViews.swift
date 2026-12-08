import SwiftUI
import UniformTypeIdentifiers

// 会话群的界面（手机、iPad、Mac 主窗口同一套；数据见 Model/Groups.swift）：
// 列表里的群行和群头像、群聊页（成员、往来消息、在群里发话）、拉群 / 加成员的面板、全部群（进行中 + 历史群）、
// 把一个会话拖到另一个会话上拉群（groupDrop）

// MARK: - 头像

/// 成员的小头像：会话换过头像就画它，没换是标题首字（同会话列表）
struct GroupMemberFace: KLView {
    @EnvModel private var model
    let member: GroupMember
    var size: CGFloat = 36

    var klBody: some View {
        // 会话换过头像就画它，没换是 agent 的标志（一眼看出是哪家 agent）
        AgentFaceView(agent: member.agent ?? Agents.defaultID, face: model.faces.sessions[member.key], size: size, corner: 0.23)
    }
}

/// 群头像（同微信）：成员头像拼在一个圆角方块里，两个并排、三个上一下二、四个以上田字格
struct GroupAvatar: KLView {
    let members: [GroupMember]
    var size: CGFloat = 48
    /// 历史群：淡一点
    var dim = false

    var klBody: some View {
        let shown = Array(members.prefix(4))
        let gap = max(1.5, size * 0.04)
        let cell = (size - gap * 3) / 2
        ZStack {
            Theme.tile
            VStack(spacing: gap) {
                if shown.count >= 3 {
                    row(Array(shown.prefix(shown.count == 3 ? 1 : 2)), cell: cell, gap: gap)
                    row(Array(shown.suffix(2)), cell: cell, gap: gap)
                } else {
                    row(shown, cell: cell, gap: gap)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
        .opacity(dim ? 0.55 : 1)
    }

    private func row(_ list: [GroupMember], cell: CGFloat, gap: CGFloat) -> some View {
        HStack(spacing: gap) {
            ForEach(list) { GroupMemberFace(member: $0, size: cell) }
        }
    }
}

// MARK: - 列表里的一行

/// 会话列表、全部群里的一行（同会话行的样子）：群头像，群名（人数）+ 时间，下面是最后一条群消息；历史群标「历史」
struct GroupRow: KLView {
    @EnvModel private var model
    let group: GroupInfo
    var compact = false
    /// iPhone Tab 栏首页的玻璃卡片样子：和会话卡片一样的头像大小、标题字重、上下留白（11-29 反馈：群行和会话卡片不一致）
    var card = false

    var klBody: some View {
        let live = model.isLive(group)
        HStack(alignment: card ? .top : .center, spacing: compact ? 10 : (card ? 11 : 12)) {
            GroupAvatar(members: group.members, size: compact ? 32 : (card ? 38 : 48), dim: !live)
            VStack(alignment: .leading, spacing: compact ? 2 : (card ? 3 : 5)) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "person.2.fill").font(.app(size: compact ? 10 : 12)).foregroundStyle(.secondary)
                    Text(group.name).font(.app(size: compact ? 13 : (card ? 16.5 : 17), weight: card ? .semibold : .regular)).lineLimit(1)
                    Text("(\(group.members.count))").font(.app(size: compact ? 11.5 : 14)).foregroundStyle(.secondary).fixedSize()
                    if group.marked { MarkStar() }
                    #if KITELINE_MAC
                    // Mac 左边栏：已经开成标签的群，名字后一个小标签页图标（同会话行）
                    if compact { TarsOpenedTabMark(key: GroupKey.make(group.id)) }
                    #endif
                    Spacer(minLength: 4)
                    Text(Format.listTime(group.updatedAt)).font(.app(size: compact ? 10.5 : 12)).foregroundStyle(.tertiary).fixedSize()
                }
                HStack(spacing: 6) {
                    preview(live).font(.app(size: compact ? 11.5 : 14)).lineLimit(1)
                    Spacer(minLength: 0)
                    if group.muted {
                        Image(systemName: "bell.slash").font(.app(size: compact ? 10.5 : 12)).foregroundStyle(.tertiary)
                    }
                    if !live {
                        Text("历史").font(.ui(.caption2)).foregroundStyle(.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                    }
                }
            }
        }
        .padding(.vertical, compact ? 5 : (card ? 11 : 10))
    }

    private func preview(_ live: Bool) -> Text {
        // 列表里的一行（compact）只说状态：成员在干什么，不放最后一条群消息（截短了看不全，11-10 用户）
        if compact { return status(live) }
        if group.paused {
            return Text("\(Text("[已暂停转发]").foregroundColor(.orange)) \(Text("轻点查看").foregroundColor(.secondary))")
        }
        guard let last = group.last, !last.system else {
            let names = group.members.map { model.title(of: $0) }.joined(separator: L("、"))
            return Text(names).foregroundColor(.secondary)
        }
        let who = last.mine ? L("我") : (group.member(last.from).map { group.label($0, title: model.title(of: $0)) } ?? last.fromTitle)
        let text = last.text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return Text("\(who)：\(text)").foregroundColor(.secondary)
    }
}

extension GroupRow {
    /// 「3 个成员 · 1 个待确认 · 2 个在工作」；转发暂停了说暂停；成员都关了说已结束
    func status(_ live: Bool) -> Text {
        if group.paused { return Text("已暂停转发").foregroundColor(.orange) }
        guard live else { return Text("成员会话都已结束").foregroundColor(.secondary) }
        let faces = group.members.compactMap { model.sessionSlot($0.key).tab }
        let waiting = faces.filter { $0.activity == "waiting" }.count
        let busy = faces.filter { $0.activity == "busy" }.count
        let failed = faces.filter(\.failed).count
        var parts = [L("%lld 个成员", count: group.members.count)]
        if waiting > 0 { parts.append(L("%lld 个待确认", count: waiting)) }
        if failed > 0 { parts.append(L("%lld 个出错", count: failed)) }
        if busy > 0 { parts.append(L("%lld 个在工作", count: busy)) }
        if waiting + busy + failed == 0 { parts.append(L("空闲")) }
        return Text(parts.joined(separator: " · ")).foregroundColor(waiting > 0 ? Color.orange : (busy > 0 ? Theme.claude : Color.secondary))
    }
}

// MARK: - 群聊页

struct GroupChatView: KLView {
    @EnvModel private var model
    @Environment(\.openRoute) private var open
    /// 开在分屏里（同会话一样是一个标签）：群名、成员按钮、菜单在标签栏 / 标题条上（GroupPaneButtons），不往导航栏放
    @Environment(\.chatPane) private var pane
    let id: String
    /// 只发给这几个成员（空 = 全部）
    @State private var recipients: Set<String> = []
    @State private var showAdd = false
    @State private var showRename = false
    @State private var confirmDelete = false
    @State private var removing: GroupMember?
    /// 别的会话正拖在群聊页上（松开 = 进群）
    @State private var dropping = false
    /// 截图、自测用：打开群聊页时直接展开成员面板（iPhone 截图版 TARS_DEMO_GROUP_MEMBERS=1，Mac 自测步骤 group:members）
    nonisolated(unsafe) static var startWithMembers = ProcessInfo.processInfo.environment["TARS_DEMO_GROUP_MEMBERS"] == "1"
    #if os(iOS)
    /// 按住说话（同会话的输入栏）：录音层盖住整页，松开转成文字发到群里
    @State private var voice = VoiceSession()
    @State private var homeBottom: CGFloat = 0
    #endif
    @State private var chatWidth: CGFloat = 0
    /// 成员面板（连着的电脑有 groupRoles 时用它）：开在名单页还是某个成员的设置页；nil = 收着
    @State private var roster: GroupRosterRoute?
    /// 够宽时进来自动把成员栏放在右边（只自动一次，用户收起后不再弹）
    @State private var autoOpened = false

    /// 手机：成员面板从底部弹出；电脑、iPad 上放在群聊右边（这一列窄的时候从顶上落下来）
    private var phoneLayout: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }
    /// 够宽：成员栏常驻在右边，不盖对话
    private var pinnedRoster: Bool { !phoneLayout && chatWidth >= 900 }

    private var rosterInset: CGFloat { pinnedRoster && roster != nil ? 348 : 0 }

    private func toggleMembers() {
        if model.supportsGroupRoles {
            withAnimation(.klSnappy(duration: 0.3)) { roster = roster == nil ? .list : nil }
        } else {
            withAnimation(.klSnappy(duration: 0.28)) { showMembers.toggle() }
        }
    }

    /// 右边滑出的成员面板（同 QQ 群）：记在 model 上，标签栏上的成员按钮跟着变实心
    private var showMembers: Bool {
        get { model.groupDrawers.contains(id) }
        nonmutating set { if newValue { model.groupDrawers.insert(id) } else { model.groupDrawers.remove(id) } }
    }

    /// 往导航栏上放群名、成员按钮、菜单：单独推进来的页面；iPad 分屏里只有当前块放。Mac 分屏里这些都在标签栏上
    private var ownsBar: Bool {
        #if KITELINE_MAC
        pane == nil
        #else
        pane?.ownsBar ?? true
        #endif
    }

    var klBody: some View {
        if let group = model.groups.group(id) {
            page(group)
        } else {
            KLUnavailableView(L("群已解散"), systemImage: "person.2.slash")
        }
    }

    private func page(_ group: GroupInfo) -> some View {
        let live = model.isLive(group)
        // notice 是电脑单独说给某个成员的提示（「你是负责人」），不是群里的往来，不显示
        let messages = (model.groups.messages[id] ?? []).filter { $0.event != "notice" }
        // 还在等确认的计划：最新那张计划卡片带按钮
        let activePlan = group.planState == "pending" ? messages.last(where: \.plan)?.id : nil
        return ScrollViewReader { proxy in
                ScrollView {
                    // 不用 LazyVStack（同会话的对话页，见 ChatView）：懒加载的行高是估算的，消息异步取回来后贴底滚动
                    // 按估算高度滚过了头，停在内容外面，整页空白、要手指碰一下才弹回来
                    VStack(alignment: .leading, spacing: 14) {
                        if let topic = group.topic, !topic.isEmpty, messages.isEmpty {
                            Text(topic).font(.ui(.footnote)).foregroundStyle(.secondary)
                        }
                        ForEach(messages) { message in
                            GroupMessageRow(group: group, message: message, activePlan: message.id == activePlan).id(message.id)
                        }
                        ForEach(Array((model.groups.sending[id] ?? []).enumerated()), id: \.offset) { _, text in
                            GroupBubbleMine(text: text, footnote: L("发送中…"), failed: false)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    // 正文字号、行高同会话的对话页（见 ChatType）：不套的话气泡里落回系统默认字，和会话里看着不一样
                    .font(ChatType.body)
                    .lineSpacing(ChatType.lineSpacing)
                }
                .klDefaultScrollAnchor(.bottom)
                .klScrollDismissesKeyboard(.interactively)
                .klOnChange(of: messages.count) { old, _ in
                    // 刚取回来（从 0 条变成有内容）直接到底、不做动画；之后来新消息再带动画滚
                    if old == 0 {
                        DispatchQueue.main.async { proxy.scrollTo("bottom", anchor: .bottom) }
                    } else {
                        withAnimation(.klSnappy) { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                }
                .klOnChange(of: model.groups.sending[id]?.count ?? 0) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
                // 输入区同会话的对话页：贴在底部，消息滚到它下面
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: 0) {
                        notice(group, live: live)
                        GroupPrompts(group: group)
                        composer
                    }
                    .environment(\.chatWidth, chatWidth - rosterInset)
                }
                // 顶上一排成员：负责人、各自的角色，点一下进它的设置
                .safeAreaInset(edge: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        if model.supportsGroupRoles, !(pinnedRoster && roster != nil && roster != .board) {   // 名单常驻在右边时不再重复摆一排（右边是任务板时照摆）
                            GroupMemberStrip(group: group, pick: { member in withAnimation(.klSnappy(duration: 0.3)) { roster = .member(member.key) } },
                                             manage: { withAnimation(.klSnappy(duration: 0.3)) { roster = .list } })
                        }
                        // 任务板的进度（有任务或计划等确认时）：轻点打开任务板
                        if model.supportsGroupBoard, GroupBoardStrip.shows(group) {
                            GroupBoardStrip(group: group) { withAnimation(.klSnappy(duration: 0.3)) { roster = roster == .board ? nil : .board } }
                        }
                    }
                }
        }
        // 成员栏常驻在右边时，对话、输入栏整块让出它的位置
        .padding(.trailing, rosterInset)
        .klOnGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            chatWidth = width
            if width >= 900, !autoOpened, !phoneLayout, model.supportsGroupRoles {
                autoOpened = true
                roster = .list
            }
        }
        .klOnChange(of: roster != nil && roster != .board) { _, open in if model.supportsGroupRoles { showMembers = open } }
        #if os(iOS)
        .klOnGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { homeBottom = $0 }
        .environment(\.homeBottom, homeBottom)
        .overlay { if voice.active { VoiceOverlay(voice: voice) } }
        #endif
        #if KITELINE_MAC
        // 把图拖进群聊页：加进要发的图（同会话的对话页）
        .onDrop(of: [.fileURL, .image], isTargeted: nil) { providers in
            let chat = model.chat(GroupKey.make(id))
            Task { @MainActor in MacComposer.attach(await DroppedImages.load(providers), to: chat) }
            return true
        }
        #endif
        .background(Theme.groupBackground)
        // 成员：右边滑出来的面板（同 QQ 群），盖在对话上
        .overlay { if model.supportsGroupRoles { rosterLayer(group) } else { drawer(group) } }
        // 把别的会话拖进群聊页：松开直接进群（开在分屏里时由分屏接：拖到中间进群、拖到四边分屏，见 PaneView）
        .overlay { if dropping { dropHint(group) } }
        .modifier(GroupJoinDrop(enabled: pane == nil, dropping: $dropping) { join($0) })
        .navigationTitle(ownsBar ? group.name : "")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            #if os(macOS) && !KL_MODERN
            // 兼容包：macOS 12 的工具栏里不能写 if（buildIf 要 13）：条目常在，按钮按条件出现
            ToolbarItem(placement: .primaryAction) { if ownsBar { membersButton(group) } }
            ToolbarItem(placement: .primaryAction) { if ownsBar { menu(group) } }
            #else
            if ownsBar {
                ToolbarItem(placement: .primaryAction) { membersButton(group) }
                ToolbarItem(placement: .primaryAction) { menu(group) }
            }
            #endif
        }
        // 标签栏、标题条上点的成员、添加成员、改群名、解散：在这里弹
        .klOnChange(of: model.groupAction?.token) { _, _ in
            guard let request = model.groupAction, request.id == id else { return }
            model.groupAction = nil
            switch request.action {
            case .members: toggleMembers()
            case .add: showAdd = true
            case .rename: showRename = true
            case .disband: confirmDelete = true
            case .board: withAnimation(.klSnappy(duration: 0.3)) { roster = .board }
            case .firstMember:
                if let key = model.groups.group(id)?.members.first?.key { withAnimation(.klSnappy(duration: 0.3)) { roster = .member(key) } }
            }
        }
        .task(id: id) { await model.groups.loadMessages(id, api: model.api) }
        .onAppear {
            model.viewingGroup = id
            if Self.startWithMembers { showMembers = true }
        }
        .onDisappear { if model.viewingGroup == id { model.viewingGroup = nil } }
        .sheetPanel(isPresented: $showAdd) { GroupPickerSheet(mode: .add(id)) { _ in }.environment(\.appModelSlot, model) }
        .sheetPanel(isPresented: $showRename) { GroupRenameSheet(id: id, name: group.name).environment(\.appModelSlot, model) }
        .confirmPanel(GroupDisband.message, isPresented: $confirmDelete, confirm: L("解散群"), destructive: true) {
            Task { await model.deleteGroup(id) }
        }
        .confirmPanel(L("将「%@」移出群？之后它收不到群消息。", removing.map { model.title(of: $0) } ?? ""),
                      isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), confirm: L("移出"), destructive: true) {
            if let key = removing?.key { Task { await model.removeFromGroup(id, key: key) } }
        }
    }

    /// 群成员：人形图标 + 人数，点开右边滑出成员面板
    private func membersButton(_ group: GroupInfo) -> some View {
        Button { toggleMembers() } label: {
            HStack(spacing: 3) {
                Image(systemName: showMembers ? "person.2.fill" : "person.2")
                Text("\(group.members.count)").font(.ui(.subheadline).monospacedDigit())
            }
        }
        .accessibilityLabel(L("群成员"))
    }

    private func menu(_ group: GroupInfo) -> some View {
        Menu {
            Button { showAdd = true } label: { Label(L("添加成员"), systemImage: "person.badge.plus") }
            if model.supportsGroupBoard {
                Button { withAnimation(.klSnappy(duration: 0.3)) { roster = .board } } label: { Label(L("任务板"), systemImage: "checklist") }
            }
            Button { showRename = true } label: { Label(L("修改群名"), systemImage: "pencil") }
            Button { model.markGroup(id, !group.marked) } label: {
                Label(group.marked ? L("取消标记") : L("标记"), systemImage: group.marked ? "star.slash" : "star")
            }
            Button { model.muteGroup(id, !group.muted) } label: {
                Label(group.muted ? L("取消免打扰") : L("免打扰"), systemImage: group.muted ? "bell" : "bell.slash")
            }
            if group.paused {
                Button { Task { await model.pauseGroup(id, false) } } label: { Label(L("继续转发"), systemImage: "play") }
            } else {
                Button { Task { await model.pauseGroup(id, true) } } label: { Label(L("暂停转发"), systemImage: "pause") }
            }
            Divider()
            Button(role: .destructive) { confirmDelete = true } label: { Label(L("解散群"), systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel(L("群设置"))
    }

    /// 拖进来的会话进群（已经在群里的不重复加；拖来的是群不算）
    private func join(_ key: String) {
        guard GroupKey.id(key) == nil else { return }
        guard let group = model.groups.group(id), group.member(key) == nil else {
            model.flash(L("已在群里")); return
        }
        Task {
            if await model.addToGroup(id, keys: [key]) { model.flash(L("已加入群：%@", model.session(key)?.title ?? key)) }
        }
    }

    /// 拖着会话停在群聊页上：整页一层淡色、中间「松开加入群「名」」
    private func dropHint(_ group: GroupInfo) -> some View {
        ZStack {
            Theme.claude.opacity(0.08)
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Theme.claude, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                .padding(10)
            Label(L("松开加入群「%@」", group.name), systemImage: "person.2.fill")
                .font(.ui(.subheadline).weight(.semibold)).foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Theme.claude, in: Capsule())
        }
        .allowsHitTesting(false)
    }

    /// 新的成员面板放哪：手机从底部弹出；电脑、iPad 在群聊右边（够宽常驻、不盖对话；窄的一列从顶上落下来，只盖这一列）
    @ViewBuilder
    private func rosterLayer(_ group: GroupInfo) -> some View {
        if roster != nil {
            let close = { withAnimation(.klSnappy(duration: 0.28)) { roster = nil } }
            let board = roster == .board
            if phoneLayout {
                GroupRosterSheet(close: close) { rosterContent(board, inSheet: true) }
            } else if chatWidth < 560 {
                GroupRosterSheet(top: true, close: close) { rosterContent(board, inSheet: true) }
            } else {
                ZStack(alignment: .trailing) {
                    if !pinnedRoster {
                        Color.black.opacity(0.12).contentShape(Rectangle()).onTapGesture(perform: close).transition(.opacity)
                    }
                    VStack(spacing: 0) {
                        HStack {
                            if board {
                                Text("任务板").font(.ui(.headline))
                                if group.boardTotal > 0 {
                                    Text(L("%lld/%lld 完成", group.boardDone, group.boardTotal)).font(.ui(.subheadline).monospacedDigit()).foregroundStyle(.secondary)
                                }
                            } else {
                                Text("群成员").font(.ui(.headline))
                                Text("\(group.members.count)").font(.ui(.subheadline).monospacedDigit()).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(action: close) {
                                Image(systemName: "xmark").font(.ui(.footnote).weight(.semibold)).foregroundStyle(.secondary)
                                    .frame(width: 28, height: 28).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(L("收起"))
                        }
                        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
                        ScrollView { rosterContent(board, inSheet: false) }
                    }
                    .frame(width: 332)
                    .frame(maxHeight: .infinity)
                    .background {
                        // 实底的栏：里面是名单和一页设置项，透着对话看不清
                        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
                        shape.fill(Theme.groupPanel).overlay(shape.stroke(Color.primary.opacity(0.1), lineWidth: 1))
                    }
                    .shadow(color: .black.opacity(pinnedRoster ? 0.06 : 0.16), radius: 18, y: 4)
                    .padding(.vertical, 8).padding(.trailing, 8)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            }
        }
    }

    /// 成员面板或任务板（同一处放：手机底部弹出、电脑和 iPad 右边一栏）
    @ViewBuilder
    private func rosterContent(_ board: Bool, inSheet: Bool) -> some View {
        if board {
            GroupBoardPanel(id: id, showsTitle: inSheet)
        } else {
            GroupRosterPanel(id: id, route: $roster) { recipients = [$0] }
        }
    }

    /// 成员面板（同 QQ 群）：从群聊页右边滑出的一张液态玻璃卡片，只占群聊这一块（不盖标题栏、不贴满整个窗口）。
    /// 成员一行一个（头像、标题、在跑没有、哪台电脑哪个项目），轻点打开那个会话，右键 / 长按移出；顶上「+」加别的会话。点卡片外面收起
    @ViewBuilder
    private func drawer(_ group: GroupInfo) -> some View {
        if showMembers {
            GeometryReader { geometry in
                ZStack(alignment: .trailing) {
                    Color.black.opacity(0.12)
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation(.klSnappy(duration: 0.28)) { showMembers = false } }
                        .transition(.opacity)
                    members(group)
                        .frame(width: min(300, geometry.size.width * 0.82))
                        .frame(maxHeight: .infinity)
                        .drawerGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .shadow(color: .black.opacity(0.16), radius: 18, y: 4)
                        .padding(.vertical, 8).padding(.trailing, 8)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
    }

    private func members(_ group: GroupInfo) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("群成员").font(.ui(.headline))
                Text("\(group.members.count)").font(.ui(.subheadline).monospacedDigit()).foregroundStyle(.secondary)
                Spacer(minLength: 6)
                Button { withAnimation(.klSnappy(duration: 0.28)) { showMembers = false } } label: {
                    Image(systemName: "xmark").font(.ui(.footnote).weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("收起"))
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    Button { showAdd = true } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "plus").font(.ui(.body).weight(.medium)).foregroundStyle(Theme.claude)
                                .frame(width: 36, height: 36)
                                .background(Theme.iconTile, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            Text("添加成员").font(.ui(.subheadline))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowButtonStyle())
                    ForEach(group.members) { member in memberRow(member) }
                    #if os(macOS)
                    Text("把左边的会话拖到群聊里即可加入。").font(.ui(.caption)).foregroundStyle(.secondary)
                        .padding(.horizontal, 12).padding(.top, 10)
                    #endif
                }
                .padding(.horizontal, 6).padding(.bottom, 16)
            }
        }
    }

    private func memberRow(_ member: GroupMember) -> some View {
        let session = model.session(member.key)
        let status = session == nil ? L("已结束") : (session!.isBusy ? L("工作中") : (session!.isWaiting ? L("待确认") : L("空闲")))
        let dot = session == nil ? Color.secondary.opacity(0.5) : (session!.isBusy ? Theme.claude : (session!.isWaiting ? Color.orange : Theme.added))
        return Button { open(.chat(member.key)) } label: {
            HStack(spacing: 10) {
                GroupMemberFace(member: member, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.title(of: member)).font(.ui(.subheadline).weight(.medium)).lineLimit(1)
                    HStack(spacing: 4) {
                        Circle().fill(dot).frame(width: 6, height: 6)
                        Text(member.place.isEmpty ? status : "\(status) · \(member.place)").lineLimit(1)
                    }
                    .font(.ui(.caption)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
        .contextMenu {
            Button { open(.chat(member.key)) } label: { Label(L("打开会话"), systemImage: "bubble.left") }
            Button(role: .destructive) { removing = member } label: { Label(L("移出群"), systemImage: "person.badge.minus") }
        }
    }

    /// 输入框上方的说明：转发暂停了（点继续）；成员都关了（发话会恢复它们）
    @ViewBuilder
    private func notice(_ group: GroupInfo, live: Bool) -> some View {
        if group.paused {
            HStack(spacing: 10) {
                Image(systemName: "pause.circle.fill").foregroundStyle(.orange)
                Text("agent 之间往来较多，已暂停转发。").font(.ui(.footnote))
                Spacer(minLength: 4)
                Button(L("继续转发")) { Task { await model.pauseGroup(id, false) } }.font(.ui(.footnote).weight(.semibold))
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Color.orange.opacity(0.12))
        } else if !live {
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                Text("成员会话都已关闭。发消息后会在原来的项目里恢复它们，接着协作。").font(.ui(.footnote)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Color.primary.opacity(0.04))
        }
    }

    /// 输入栏：就是会话的输入栏（发图、粘贴截图、常用语、按住说话都一样），发到群里；下面那排是「发给全部成员 ⌄」
    @ViewBuilder
    private var composer: some View {
        let target = ComposeGroup(id: id, recipients: $recipients)
        #if os(iOS)
        if voice.converting { ConvertingHint() }
        Composer(key: target.key, session: nil, chat: model.chat(target.key), voice: voice, group: target)
        #elseif KITELINE_MAC
        MacComposer(key: target.key, session: nil, chat: model.chat(target.key), group: target)
            .padding(.top, 8)
            .background(Theme.chatBackground)
        #endif
    }
}

/// 群里的一条：系统提示居中小字；我说的在右边；agent 说的在左边（头像、名字、在哪台电脑哪个项目），下面一行写投递到了没有
struct GroupMessageRow: KLView {
    @EnvModel private var model
    @Environment(\.openRoute) private var open
    let group: GroupInfo
    let message: GroupMessage
    /// 这是群里最新的、还在等确认的计划卡片（带「确认派发 / 提意见」）
    var activePlan = false

    var klBody: some View {
        if message.system, message.plan {
            GroupPlanCard(group: group, message: message, active: activePlan)
        } else if message.system, message.invite != nil {
            GroupInviteCard(group: group, message: message)
        } else if message.system {
            Text(message.eventText).font(.ui(.caption)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Color.primary.opacity(0.05), in: Capsule())
                .frame(maxWidth: .infinity)
        } else if message.mine {
            GroupBubbleMine(text: message.text, footnote: delivery, failed: failed, time: message.ts, group: group.id,
                            images: message.images, files: message.files)
        } else {
            agent
        }
    }

    private var agent: some View {
        let member = group.member(message.from)
        return HStack(alignment: .top, spacing: 8) {
            Button { open(.chat(message.from)) } label: {
                if let member { GroupMemberFace(member: member, size: 36) } else { Avatar(text: Format.initials(message.fromTitle), size: 36) }
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(member.map { group.label($0, title: model.title(of: $0)) } ?? message.fromTitle).font(.ui(.caption).weight(.semibold)).lineLimit(1)
                    if let place = member?.place, !place.isEmpty { Text(place).font(.ui(.caption2)).foregroundStyle(.tertiary).lineLimit(1) }
                    if let to = message.to, !to.isEmpty {
                        Text(L("→ %@", to.compactMap { group.member($0).map { group.label($0, title: model.title(of: $0)) } }.joined(separator: L("、"))))
                            .font(.ui(.caption2)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Text(Format.listTime(message.ts)).font(.ui(.caption2)).foregroundStyle(.tertiary).fixedSize()
                }
                // 同会话里 agent 的气泡（内边距、圆角、菜单都一样）
                Bubble(mine: false, text: message.text, actions: [
                    MenuAction(title: L("打开这个会话"), symbol: "bubble.left") { open(.chat(message.from)) },
                ], selectable: true) {
                    MarkdownView(message.text, fill: false)
                }
                if !delivery.isEmpty {
                    Text(delivery).font(.ui(.caption2)).foregroundStyle(failed ? Theme.removed : Color.secondary)
                }
            }
            Spacer(minLength: 40)
        }
    }

    private var failed: Bool { message.states.values.contains("failed") }

    /// 「已送达 A、B」「A 已关闭，恢复时补上」「未送达 A：原因」……
    private var delivery: String {
        let name: (String) -> String = { key in group.member(key).map { group.label($0, title: model.title(of: $0)) } ?? L("会话") }
        var parts: [String] = []
        if message.steer, let to = message.to, !to.isEmpty { parts.append(L("打断并纠偏 %@", to.map(name).joined(separator: L("、")))) }
        let by = Dictionary(grouping: message.states.keys.sorted(), by: { message.states[$0] ?? "" })
        if let keys = by["sent"], !keys.isEmpty { parts.append(L("已送达 %@", keys.map(name).joined(separator: L("、")))) }
        if let keys = by["filled"], !keys.isEmpty { parts.append(L("已填入 %@ 的输入框，未提交", keys.map(name).joined(separator: L("、")))) }
        if let keys = by["pending"], !keys.isEmpty {
            let resuming = keys.filter { message.notes[$0] != nil }
            // 在等你确认的会话：确认完才投（回车会替你点允许）
            let held = keys.filter { message.notes[$0] == nil && model.session($0)?.isWaiting == true }
            let waiting = keys.filter { message.notes[$0] == nil && model.session($0)?.isWaiting != true }
            if !waiting.isEmpty { parts.append(L("正在送达 %@", waiting.map(name).joined(separator: L("、")))) }
            if !held.isEmpty { parts.append(L("%@ 确认后送达", held.map(name).joined(separator: L("、")))) }
            if !resuming.isEmpty { parts.append(L("正在恢复 %@", resuming.map(name).joined(separator: L("、")))) }
        }
        if let keys = by["paused"], !keys.isEmpty { parts.append(L("暂停转发，未送达 %@", keys.map(name).joined(separator: L("、")))) }
        if let keys = by["ended"], !keys.isEmpty {
            let notes = keys.compactMap { message.notes[$0] }
            parts.append(L("%@ 已关闭，恢复时补上", keys.map(name).joined(separator: L("、"))) + (notes.first.map { L("（%@）", L($0)) } ?? ""))
        }
        if let keys = by["failed"], !keys.isEmpty {
            parts.append(L("未送达 %@", keys.map(name).joined(separator: L("、"))) + (keys.compactMap { message.notes[$0] }.first.map { L("：%@", L($0)) } ?? ""))
        }
        return parts.joined(separator: " · ")
    }
}

/// 我在群里说的（右边的绿气泡；带的图在气泡上面、文件一个一张卡片，同会话里我发的），下面一行投递情况
struct GroupBubbleMine: KLView {
    @EnvModel private var model
    let text: String
    var footnote: String
    var failed: Bool
    var time: Double? = nil
    var group: String? = nil
    var images: [GroupMedia] = []
    var files: [GroupMedia] = []

    var klBody: some View {
        HStack {
            Spacer(minLength: 48)
            VStack(alignment: .trailing, spacing: 4) {
                if let time { Text(Format.listTime(time)).font(.ui(.caption2)).foregroundStyle(.tertiary) }
                if let group, !images.isEmpty {
                    MessageImages(key: GroupKey.make(group), images: images.map { ChatImage(ref: $0.ref, mime: nil, name: $0.name) },
                                  path: "/api/groups/media")
                }
                if let group {
                    ForEach(files, id: \.ref) { file in
                        FileChip(name: file.name, size: file.size, mine: true)
                            .foregroundStyle(Theme.meText)
                            .padding(.horizontal, ChatType.padH).padding(.vertical, ChatType.padV)
                            .background(Theme.meBubble, in: RoundedRectangle(cornerRadius: ChatType.radius, style: .continuous))
                            .onTapGesture { guard TouchTravel.isTap else { return }; FileOpener.shared.openGroupFile(model, group: group, file: file) }
                            .accessibilityAddTraits(.isButton)
                    }
                }
                if !text.isEmpty {
                    Bubble(mine: true, text: text) { Text(text).fixedSize(horizontal: false, vertical: true) }
                }
                if !footnote.isEmpty {
                    Text(footnote).font(.ui(.caption2)).foregroundStyle(failed ? Theme.removed : Color.secondary).multilineTextAlignment(.trailing)
                }
            }
        }
    }
}

extension View {
    /// 成员面板的底：iOS 26 / macOS 26 起是液态玻璃，更早的系统用磨砂材质 + 细边
    @ViewBuilder
    fileprivate func drawerGlass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26.0, macOS 26.0, *), Theme.liquidGlass {
            glassEffect(.regular, in: shape)
        } else {
            background(Theme.floatFill, in: shape)
                .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 0.6))
        }
    }
}

// MARK: - 改群名

struct GroupRenameSheet: KLView {
    @EnvModel private var model
    @PanelDismiss private var dismiss
    let id: String
    @State var name: String

    var klBody: some View {
        FitSheet(title: L("修改群名"), cancel: true) {
            VStack(alignment: .leading, spacing: 12) {
                TextField(L("群名"), text: $name)
                    .textFieldStyle(.plain).font(.ui(.body))
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .onSubmit(save)
                Text("改过之后，agent 不会再自动起名。").font(.ui(.caption)).foregroundStyle(.secondary)
                Button(action: save) {
                    Text("保存").font(.ui(.body).weight(.semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 46)
                        .background(Theme.wechatGreen.opacity(blank ? 0.4 : 1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(PressableStyle())
                .disabled(blank)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var blank: Bool { name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func save() {
        guard !blank else { return }
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            await model.renameGroup(id, value)
            dismiss()
        }
    }
}

// MARK: - 拉群 / 加成员

struct GroupPickerSheet: KLView {
    enum Mode: Hashable {
        /// 新建：先勾上的会话（拖到一起的两个、右键点的那个）
        case create([String])
        /// 往这个群里加
        case add(String)
    }

    @EnvModel private var model
    @PanelDismiss private var dismiss
    #if !KITELINE_MAC
    @Environment(\.closeCreate) private var closeCreate
    @Environment(\.createRoom) private var createRoom
    /// 嵌在新建面板里时，上半截（说明到协作要求）多高：放得下全显示，放不下在里面滚，建群按钮固定在底下
    /// 新建面板里这页上次量到的内容高度：新开的这页先用它，不再先按 0 缩一下、量出来再弹开（12-05 反馈：切换时闪）。
    /// 面板一打开就在后台先量一遍（CreateHost 里藏着的那份）
    @MainActor static var cardHeight: CGFloat = 0
    @State private var formHeight: CGFloat = GroupPickerSheet.cardHeight
    #endif
    let mode: Mode
    /// 嵌在底栏「+」的新建面板里（顶上切到「新协作群」），不是单独弹出的面板：不要标题行，关的时候收起新建面板
    let inCard: Bool
    /// 建好 / 加进了哪个群（交给弹出它的地方打开群聊页）
    let done: (String) -> Void
    @State private var picked: Set<String> = []
    @State private var topic = ""
    @State private var busy = false
    /// 只列某台设备 / 某个项目的会话（空 = 全部；同会话列表的筛选）。筛掉的已勾选的照样算在里面
    @State private var sourceFilter = ""
    @State private var projectFilter = ""
    /// 阵容模板（电脑上存的常用成员组合）：点一个就照它建群
    @State private var templates: [GroupTemplate] = []
    /// 新拉的 agent（Kiteline 在那台电脑的项目里后台新开会话加入群）：一个在跑的会话都没有也能建群
    @State private var seats: [SeatDraft] = []
    /// 正在给哪个「电脑 + agent」选项目（SeatDraft.slot）
    @State private var seatSlot: String?
    /// 「其他文件夹…」给哪个「电脑 + agent」选
    @State private var folderFor: (agent: GroupAgent, sourceId: String, machine: String)?
    /// 建群面板里点「开启」：给这台电脑打开后台运行的设置（开了以后 Claude Code 就能拉进群）
    @State private var hostedFor: String?
    @State private var agentsRead = false

    struct SeatDraft: Identifiable, Equatable {
        let id = UUID()
        var agent: String
        var agentName: String
        var sourceId: String
        var machine: String
        var cwd: String
        var project: String { (cwd as NSString).lastPathComponent }
        static func slot(_ agent: String, _ sourceId: String) -> String { sourceId + "|" + agent }
    }

    init(mode: Mode, inCard: Bool = false, done: @escaping (String) -> Void) {
        self.mode = mode
        self.inCard = inCard
        self.done = done
        if case .create(let keys) = mode { _picked = State(initialValue: Set(keys)) }
    }

    private var groupId: String? { if case .add(let id) = mode { id } else { nil } }
    private var existing: Set<String> { Set(groupId.flatMap { model.groups.group($0) }?.members.map(\.key) ?? []) }

    var klBody: some View {
        #if !KITELINE_MAC
        if inCard { cardBody } else { sheetBody }
        #else
        sheetBody
        #endif
    }

    private var sheetBody: some View {
        FitSheet(title: groupId == nil ? L("拉群协作") : L("添加成员"), cancel: true) {
            form
        } bottom: {
            // 浮在面板底部：会话再多、往下滚，建群按钮一直在
            commitButton
        }
    }

    #if !KITELINE_MAC
    /// 新建面板里的样子（同「新会话」那页）：上面一句标题，中间能滚，「建群」固定在最下面、始终在键盘上方
    private var cardBody: some View {
        let room = min(UIScreen.main.bounds.height * 0.8, createRoom ?? .infinity) - 12 - 46 - 20
        return VStack(spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(canSeat ? "拉会话或 Agent 组队协作" : "拉几个会话组队协作").font(.ui(.title3).weight(.bold)).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    form
                }
                .klOnGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                    if inCard, groupId == nil { Self.cardHeight = h }
                    guard abs(h - formHeight) > 0.5 else { return }
                    if formHeight == 0 { formHeight = h } else { withAnimation(Liquid.page) { formHeight = h } }
                }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.immediately)
            .frame(height: formHeight == 0 ? nil : min(formHeight, max(150, room)))
            commitButton
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .padding(.bottom, 18)
    }
    #endif

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            if groupId == nil {
                Text(canSeat ? "勾选在跑的会话，或者选电脑上的 Agent 和项目新开会话，拉进一个群；它们可以在不同设备、不同项目里互相发消息协作，你在群里能看到全部往来，也能直接发话。"
                             : "把几个会话拉进一个群，它们可以在不同设备、不同项目里互相发消息协作；你在群里能看到全部往来，也能直接发话。")
                    .font(.ui(.footnote)).foregroundStyle(.secondary)
                joinable
                templateList
            }
            filters
            sessions
            if groupId == nil { topicEditor }
        }
        .task {
            guard canSeat else { return }
            // 先用上次读到的（打开新建面板时已在后台预读），列表不再先空着再跳出来
            if !model.groups.agents.isEmpty { agentsRead = true }
            await model.groups.loadAgents(model.api)
            agentsRead = true
            if model.home.projects.isEmpty { await model.home.refresh(model.api) }
        }
        .sheetPanel(isPresented: Binding(get: { folderFor != nil }, set: { if !$0 { folderFor = nil } })) {
            if let target = folderFor {
                FolderPicker(sourceId: target.sourceId, machine: target.machine, opensSession: false, cancel: { folderFor = nil }) { path in
                    addSeat(target.agent, sourceId: target.sourceId, machine: target.machine, cwd: path)
                    folderFor = nil
                }
                .environment(\.appModelSlot, model)
            }
        }
        .sheetPanel(isPresented: Binding(get: { hostedFor != nil }, set: { if !$0 { hostedFor = nil } })) {
            if let id = hostedFor {
                HostedSetupSheet(sourceId: id)
                    .environment(\.appModelSlot, model)
                    .onDisappear { Task { await model.groups.loadAgents(model.api) } }
            }
        }
    }

    /// 能直接拉 agent 建群（电脑支持建群时带 seats：阵容模板那一版起就有）
    private var canSeat: Bool { groupId == nil && model.supportsGroupTemplates }

    private var commitButton: some View {
        Button(action: commit) {
            Text(buttonTitle).font(.ui(.body).weight(.semibold)).foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 46)
                .background(Theme.wechatGreen.opacity(ready && !busy ? 1 : 0.4), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .disabled(!ready || busy)
        .keyboardShortcut(.defaultAction)
    }

    /// 各块的底：单独的面板是卡片色；嵌在新建面板的玻璃上用淡底（同「新会话」那页的项目 / 输入框块）
    private var blockFill: Color { inCard ? Color.primary.opacity(0.05) : Theme.card }

    /// 关掉自己：单独弹的面板照常关；嵌在新建面板里的收起新建面板
    private func close() {
        #if !KITELINE_MAC
        if inCard { closeCreate?(); return }
        #endif
        dismiss()
    }

    /// 用阵容模板建群：按模板在各自的电脑、项目里开会话，角色、模型、只读、负责人都照模板
    @ViewBuilder
    private var templateList: some View {
        Group {
            if !templates.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("用阵容模板建群").font(.ui(.caption).weight(.semibold)).foregroundStyle(.secondary)
                    VStack(spacing: 0) {
                        ForEach(templates) { template in
                            Button {
                                busy = true
                                Task {
                                    let id = await model.createGroup(keys: [], topic: topic.trimmingCharacters(in: .whitespacesAndNewlines),
                                                                     name: template.name, seats: template.seats)
                                    busy = false
                                    if let id { close(); done(id) }
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "person.3").font(.ui(.subheadline)).foregroundStyle(.secondary).frame(width: 24)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(template.name).font(.ui(.subheadline)).lineLimit(1)
                                        Text(L("%lld 个成员", count: template.seats.count) + (template.summary.isEmpty ? "" : " · " + template.summary))
                                            .font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12).padding(.vertical, 9).contentShape(Rectangle())
                            }
                            .buttonStyle(RowButtonStyle())
                            .disabled(busy)
                            .contextMenu {
                                Button(role: .destructive) {
                                    Task { await model.deleteGroupTemplate(template.id); templates = await model.groupTemplates() }
                                } label: { Label(L("删除模板"), systemImage: "trash") }
                            }
                            if template.id != templates.last?.id { Divider().padding(.leading, 46) }
                        }
                    }
                    .background(blockFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Text(L("或者勾选在跑的会话建群：")).font(.ui(.caption).weight(.semibold)).foregroundStyle(.secondary).padding(.top, 6)
                }
            }
        }
        .task { if model.supportsGroupTemplates { templates = await model.groupTemplates() } }
    }

    /// 能选的会话（筛选前）
    private var candidates: [SessionInfo] { model.sessions }

    private static func project(_ session: SessionInfo) -> String { session.cwd.map { ($0 as NSString).lastPathComponent } ?? "" }

    /// 筛着的设备、项目（列表里已经没有它就当没筛）
    private var activeSource: String? {
        sourceFilter.isEmpty || !candidates.contains(where: { $0.sourceId == sourceFilter }) ? nil : sourceFilter
    }
    private var activeProject: String? {
        projectFilter.isEmpty || !candidates.contains(where: { Self.project($0) == projectFilter }) ? nil : projectFilter
    }

    /// 项目那排：按列表里的先后（筛着设备时只列这台设备上的）
    private func projectNames(_ source: String?) -> [String] {
        var names: [String] = []
        for session in candidates where source == nil || session.sourceId == source {
            let name = Self.project(session)
            if !name.isEmpty, !names.contains(name) { names.append(name) }
        }
        return names
    }

    /// 设备、项目两排胶囊（同会话列表）：不止一台设备 / 不止一个项目时才有；个数跟着另一排的筛选走
    @ViewBuilder
    private var filters: some View {
        let source = activeSource, project = activeProject
        let machines = candidates.reduce(into: [(id: String, name: String)]()) { list, s in
            if !list.contains(where: { $0.id == s.sourceId }) { list.append((s.sourceId, s.sourceName)) }
        }
        let projects = projectNames(source)
        if machines.count > 1 || projects.count > 1 {
            VStack(alignment: .leading, spacing: 8) {
                if machines.count > 1 {
                    ScopeBar(symbol: "desktopcomputer", allTitle: L("全部设备"),
                             options: machines.map { m in
                                 ScopeBar.Option(id: m.id, title: m.name.isEmpty ? L("未知设备") : m.name,
                                                 count: candidates.filter { $0.sourceId == m.id && (project == nil || Self.project($0) == project) }.count)
                             },
                             selection: $sourceFilter)
                }
                if projects.count > 1 || project != nil {
                    ScopeBar(symbol: "folder", allTitle: L("全部项目"),
                             options: projects.map { name in
                                 ScopeBar.Option(id: name, title: name,
                                                 count: candidates.filter { Self.project($0) == name && (source == nil || $0.sourceId == source) }.count)
                             },
                             selection: $projectFilter)
                }
            }
        }
    }

    private var fresh: [String] { picked.filter { !existing.contains($0) }.sorted() }
    private var memberCount: Int { picked.count + seats.count }
    private var ready: Bool { groupId == nil ? memberCount >= 2 : !fresh.isEmpty }
    private var buttonTitle: String {
        if groupId != nil { return fresh.isEmpty ? L("请选择要添加的会话") : L("添加 %lld 个会话", count: fresh.count) }
        if canSeat { return memberCount >= 2 ? L("建群（%lld 个成员）", count: memberCount) : L("至少选择两个成员") }
        return picked.count >= 2 ? L("建群（%lld 个会话）", count: picked.count) : L("至少选择两个会话")
    }

    /// 只拖 / 点了一个会话：它还没在的进行中的群，可以直接加进去
    @ViewBuilder
    private var joinable: some View {
        if case .create(let keys) = mode, keys.count == 1, let key = keys.first {
            let groups = model.groups.items.filter { model.isLive($0) && $0.member(key) == nil }
            if !groups.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("加入已有的群").font(.ui(.caption).weight(.semibold)).foregroundStyle(.secondary)
                    VStack(spacing: 0) {
                        ForEach(groups) { group in
                            Button {
                                busy = true
                                Task {
                                    let ok = await model.addToGroup(group.id, keys: [key])
                                    busy = false
                                    if ok { close(); done(group.id) }
                                }
                            } label: {
                                GroupRow(group: group, compact: true).padding(.horizontal, 12).contentShape(Rectangle())
                            }
                            .buttonStyle(RowButtonStyle())
                            if group.id != groups.last?.id { Divider().padding(.leading, 54) }
                        }
                    }
                    .background(blockFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Text("或者新建一个群：").font(.ui(.caption).weight(.semibold)).foregroundStyle(.secondary).padding(.top, 6)
                }
            }
        }
    }

    /// 在跑的会话，按电脑分开列（不止一台时）；只读的会话收不到群消息，不能选。上面筛了设备、项目的只列筛剩的。
    /// 能拉 agent 时每台电脑下面先列它装着、能在后台开会话的 agent（点了选项目，Kiteline 在那里新开会话进群），再列在跑的会话
    private var sessions: some View {
        let source = activeSource, project = activeProject
        let all = candidates.filter { (source == nil || $0.sourceId == source) && (project == nil || Self.project($0) == project) }
        var machines = all.reduce(into: [(id: String, name: String)]()) { list, s in
            if !list.contains(where: { $0.id == s.sourceId }) { list.append((s.sourceId, s.sourceName)) }
        }
        if canSeat {
            // 能开会话的电脑，加上在线、装着 agent 但暂时开不了的（灰着写明原因，比如没开后台运行）
            for device in model.groups.agents.flatMap(\.devices) where (device.ok || device.live) && (source == nil || device.sourceId == source) {
                if !machines.contains(where: { $0.id == device.sourceId }) { machines.append((device.sourceId, device.name)) }
            }
        }
        let headed = machines.count > 1 || canSeat
        return VStack(alignment: .leading, spacing: 10) {
            if machines.isEmpty {
                Text(canSeat && !agentsRead ? L("正在读取电脑上的会话和 Agent…")
                     : canSeat ? L("没有在跑的会话，电脑上也没有能在后台开会话的 Agent")
                     : (candidates.isEmpty ? L("没有运行中的会话") : L("没有符合筛选条件的会话")))
                    .font(.ui(.footnote)).foregroundStyle(.secondary)
            }
            ForEach(machines, id: \.id) { machine in
                VStack(alignment: .leading, spacing: 6) {
                    if headed {
                        Label(machine.name.isEmpty ? L("未知设备") : machine.name, systemImage: "desktopcomputer")
                            .font(.ui(.caption).weight(.semibold)).foregroundStyle(.secondary)
                    }
                    if canSeat { agentBlock(machine.id, machine.name) }
                    let list = all.filter { $0.sourceId == machine.id }
                    if !list.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(list) { session in
                                row(session)
                                if session.key != list.last?.key { Divider().padding(.leading, 82) }
                            }
                        }
                        .background(blockFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
        }
    }

    /// 这台电脑上装着的 agent：能由 Kiteline 在后台开会话的在前，开不了的（灰着、写原因）在后
    private func agentsOn(_ sourceId: String) -> [(agent: GroupAgent, device: GroupAgentDevice)] {
        let all: [(agent: GroupAgent, device: GroupAgentDevice)] = model.groups.agents.compactMap { agent in
            agent.devices.first { $0.sourceId == sourceId }.map { (agent: agent, device: $0) }
        }
        return all.filter { $0.device.ok } + all.filter { !$0.device.ok }
    }

    /// 一台电脑的 agent：每个一行，点了在下面选项目；选好的项目一行一个（能删），同一个 agent 可以拉好几个
    @ViewBuilder
    private func agentBlock(_ sourceId: String, _ machine: String) -> some View {
        let agents = agentsOn(sourceId)
        if !agents.isEmpty {
            VStack(spacing: 0) {
                ForEach(agents, id: \.agent.id) { item in
                    let agent = item.agent
                    let slot = SeatDraft.slot(agent.id, sourceId)
                    if item.device.ok {
                        agentRow(agent, sourceId: sourceId, machine: machine, open: seatSlot == slot)
                    } else {
                        blockedRow(agent, item.device)
                    }
                    ForEach(seats.filter { $0.agent == agent.id && $0.sourceId == sourceId }) { seat in
                        seatRow(seat)
                    }
                    if seatSlot == slot { projectChips(agent, sourceId: sourceId, machine: machine) }
                    if agent.id != agents.last?.agent.id { Divider().padding(.leading, 82) }
                }
            }
            .background(blockFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func agentRow(_ agent: GroupAgent, sourceId: String, machine: String, open: Bool) -> some View {
        Button {
            Haptics.select()
            // 上面筛了项目、这台电脑上正好有它：直接拉进那个项目，不用再选
            if let project = activeProject, let cwd = model.home.projects.first(where: { $0.sourceId == sourceId && $0.name == project })?.cwd {
                addSeat(agent, sourceId: sourceId, machine: machine, cwd: cwd)
                return
            }
            let slot = SeatDraft.slot(agent.id, sourceId)
            withAnimation(.klSnappy(duration: 0.3)) { seatSlot = seatSlot == slot ? nil : slot }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: open ? "minus.circle" : "plus.circle")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(Theme.wechatGreen)
                    .frame(width: 24)
                AgentGlyph(agent.id, size: 18)
                    .frame(width: 34, height: 34)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 34 * 0.23, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(agent.name).font(.ui(.subheadline)).lineLimit(1)
                    Text(open ? L("选择在哪个项目里开") : L("新开一个会话加入群"))
                        .font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
    }

    /// 装着但这会儿开不了会话的 agent：灰着、写原因；Claude Code 只是这台电脑没开后台运行的，右边「开启」直接去开
    private func blockedRow(_ agent: GroupAgent, _ device: GroupAgentDevice) -> some View {
        let source = model.sources.first { $0.id == device.sourceId }
        let canEnable = agent.id == "claude-code" && device.live && source?.hosted != nil && source?.hosted != "on"
        return HStack(spacing: 10) {
            Image(systemName: "plus.circle")
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(.secondary.opacity(0.5))
                .frame(width: 24)
            AgentGlyph(agent.id, size: 18)
                .frame(width: 34, height: 34)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 34 * 0.23, style: .continuous))
                .opacity(0.55)
            VStack(alignment: .leading, spacing: 2) {
                Text(agent.name).font(.ui(.subheadline)).foregroundStyle(.secondary).lineLimit(1)
                Text(canEnable ? L("这台电脑没有开启后台运行，开启后才能新开会话加入群") : L(device.reason ?? "暂时不能加入群"))
                    .font(.ui(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if canEnable {
                Button {
                    Haptics.select()
                    hostedFor = device.sourceId
                } label: {
                    Text("开启").font(.ui(.footnote).weight(.semibold))
                        .padding(.horizontal, 12).frame(height: 30)
                        .foregroundStyle(Theme.wechatGreen)
                        .background(Theme.wechatGreen.opacity(0.12), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }

    /// 选好的一个：勾着，右边能删
    private func seatRow(_ seat: SeatDraft) -> some View {
        HStack(spacing: 10) {
            Color.clear.frame(width: 24, height: 1)
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 18, weight: .light)).foregroundStyle(Theme.wechatGreen)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(seat.project.isEmpty ? seat.cwd : seat.project).font(.ui(.subheadline)).lineLimit(1)
                Text(L("加入群时新开会话")).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                withAnimation(.klSnappy(duration: 0.3)) { seats.removeAll { $0.id == seat.id } }
            } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundStyle(.secondary)
                    .frame(width: 32, height: 32).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("移除"))
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    /// 这台电脑上的项目（最近用过的在前）+「其他文件夹…」；点一个就拉进去
    private func projectChips(_ agent: GroupAgent, sourceId: String, machine: String) -> some View {
        let projects = Array(model.home.projects.filter { $0.sourceId == sourceId }.prefix(8))
        return FlowLayout(spacing: 7) {
            ForEach(projects) { project in
                seatChip(project.name) { addSeat(agent, sourceId: sourceId, machine: machine, cwd: project.cwd) }
            }
            seatChip(L("其他文件夹…")) { folderFor = (agent, sourceId, machine) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 80).padding(.trailing, 12).padding(.top, 2).padding(.bottom, 12)
    }

    private func seatChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.ui(.footnote)).lineLimit(1)
                .padding(.horizontal, 12).frame(height: 32)
                .foregroundStyle(Color.primary.opacity(0.85))
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func addSeat(_ agent: GroupAgent, sourceId: String, machine: String, cwd: String) {
        Haptics.select()
        withAnimation(.klSnappy(duration: 0.3)) {
            seats.append(SeatDraft(agent: agent.id, agentName: agent.name, sourceId: sourceId, machine: machine, cwd: cwd))
            seatSlot = nil
        }
    }

    private func row(_ session: SessionInfo) -> some View {
        let member = existing.contains(session.key)
        let enabled = !member && session.canReply
        let on = member || picked.contains(session.key)
        return Button {
            guard enabled else { return }
            if picked.contains(session.key) { picked.remove(session.key) } else { picked.insert(session.key) }
            Haptics.select()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(on ? Theme.wechatGreen.opacity(enabled ? 1 : 0.45) : Color.secondary)
                    .frame(width: 24)
                if let face = model.faces.sessions[session.key], !face.avatar.isEmpty {
                    AgentFaceView(agent: session.agent, face: face, size: 34, corner: 0.23)
                } else {
                    Avatar(text: Format.initials(session.title), size: 34)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        AgentGlyph(session.agent, size: 12).foregroundStyle(.secondary)
                        Text(session.title).font(.ui(.subheadline)).lineLimit(1)
                    }
                    Text(member ? L("已在群里") : (!session.canReply ? L("只读，收不到群消息")
                                                    : [session.cwd.map { ($0 as NSString).lastPathComponent }, session.isBusy ? L("工作中") : nil]
                                                        .compactMap { $0 }.joined(separator: " · ")))
                        .font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .opacity(enabled || member ? 1 : 0.5)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
    }

    private var topicEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("要它们协作什么（可选）").font(.ui(.caption).weight(.semibold)).foregroundStyle(.secondary)
            KLTextField(L("例如：右边用完虚拟机后告诉左边，左边再开始搬迁"), text: $topic, axis: .vertical)
                .klLineLimit(3...8)
                .textFieldStyle(.plain).font(.ui(.body))
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(blockFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            #if os(iOS)
            HoldToDictate { said in topic = Dictation.append(said, to: topic) }
            #else
            MacDictateButton { said in topic = Dictation.append(said, to: topic) }
            #endif
            Text("填写后作为第一条群消息发给所有成员；不填就等你在群里发话。群名会由 agent 按协作的事自动起。")
                .font(.ui(.caption)).foregroundStyle(.secondary)
        }
    }

    private func commit() {
        busy = true
        Task {
            if let groupId {
                let ok = await model.addToGroup(groupId, keys: fresh)
                busy = false
                if ok { close(); done(groupId) }
            } else if let id = await model.createGroup(keys: Array(picked), topic: topic.trimmingCharacters(in: .whitespacesAndNewlines),
                                                       seats: seats.map { ["agent": $0.agent, "sourceId": $0.sourceId, "cwd": $0.cwd] }) {
                busy = false
                close()
                done(id)
            } else {
                busy = false
            }
        }
    }
}

/// 单独的群聊页接住拖来的会话（松开 = 进群）。开在分屏里时不挂：交给分屏算落点（中间进群、四边分屏），不然这一层把落点截走
private struct GroupJoinDrop: KLViewModifier {
    let enabled: Bool
    @Binding var dropping: Bool
    let join: (String) -> Void

    func klBody(content: Content) -> some View {
        if enabled {
            content.onDrop(of: [PaneDrag.type], isTargeted: $dropping) { providers in
                guard let provider = providers.first else { return false }
                provider.loadDataRepresentation(forTypeIdentifier: PaneDrag.type.identifier) { data, _ in
                    guard let data, let drag = PaneDrag.decode(data) else { return }
                    DispatchQueue.main.async { join(drag.key) }
                }
                return true
            }
        } else {
            content
        }
    }
}

// MARK: - 群聊页的输入栏（就是会话的输入栏 Composer / MacComposer，带上 group）

/// 输入栏发到群里：发给哪几个成员（空 = 全部）。和会话的输入栏一样能发图、常用语、语音；
/// 输入框下面那排没有权限模式、模型、上下文，换成「发给全部成员 ⌄」
struct ComposeGroup {
    let id: String
    let recipients: Binding<Set<String>>

    /// 草稿、附图、「+」面板开没开记在这个 key 上（同会话按会话 key 记）
    var key: String { GroupKey.make(id) }
    /// recipients 里放这个 = 明确要发给全部成员（有负责人的群，不选时默认只发给负责人）
    static let everyone = "*"
    /// recipients 里放这个 = 打断并纠偏：先停下点名的成员手上的事，再把这句话送进去（只在点了名时有效）
    static let steer = "!steer"
}

extension AppModel {
    /// 输入栏里点了发送（文字、常用语、语音转好的字）：发到群里；没发出去把字放回输入框
    func send(_ target: ComposeGroup, text: String, images: [(name: String, data: Data, preview: Data)] = [], files: [(name: String, data: Data)] = []) {
        // 有负责人的群：不点名时只发给负责人（由它拆任务、派活）；选了「全部成员」（*）才发给所有人
        var picked = target.recipients.wrappedValue
        let steer = picked.remove(ComposeGroup.steer) != nil && !picked.isEmpty && !picked.contains(ComposeGroup.everyone)
        if steer { target.recipients.wrappedValue.remove(ComposeGroup.steer) }   // 纠偏只管这一句
        let lead = supportsGroupRoles ? groups.group(target.id)?.lead : nil
        let to: [String]? = picked.contains(ComposeGroup.everyone) ? nil : (picked.isEmpty ? lead.map { [$0] } : Array(picked))
        Task {
            if !(await sendToGroup(target.id, text: text, to: to, images: images, files: files, steer: steer)), !text.isEmpty, (drafts[target.key] ?? "").isEmpty {
                setDraft(target.key, text)
            }
        }
    }
}

/// 输入框下面那排的「发给全部成员 ⌄」（样子同会话那排的小按钮）：选只发给哪几个成员
struct GroupRecipientsChip: KLView {
    @EnvModel private var model
    @Environment(\.chipHeight) private var height
    let target: ComposeGroup

    var klBody: some View {
        if let group = model.groups.group(target.id) {
            let recipients = target.recipients
            let picked = group.members.filter { recipients.wrappedValue.contains($0.key) }
            // 有负责人的群：不选时默认只发给负责人，「全部成员」要点一下
            let lead = model.supportsGroupRoles ? group.lead.flatMap { group.member($0) } : nil
            let everyone = recipients.wrappedValue.contains(ComposeGroup.everyone) || (lead == nil && picked.isEmpty)
            let steer = !picked.isEmpty && recipients.wrappedValue.contains(ComposeGroup.steer)
            let name: (GroupMember) -> String = { group.label($0, title: model.title(of: $0)) }
            Menu {
                if lead != nil {
                    Button { recipients.wrappedValue = [] } label: {
                        if picked.isEmpty && !everyone { Label(L("负责人（默认）"), systemImage: "checkmark") } else { Text(L("负责人（默认）")) }
                    }
                }
                Button { recipients.wrappedValue = lead == nil ? [] : [ComposeGroup.everyone] } label: {
                    if everyone { Label(L("全部成员"), systemImage: "checkmark") } else { Text(L("全部成员")) }
                }
                Divider()
                ForEach(group.roster) { member in
                    Button {
                        recipients.wrappedValue.remove(ComposeGroup.everyone)
                        if recipients.wrappedValue.contains(member.key) { recipients.wrappedValue.remove(member.key) } else { recipients.wrappedValue.insert(member.key) }
                    } label: {
                        if recipients.wrappedValue.contains(member.key) { Label(name(member), systemImage: "checkmark") } else { Text(name(member)) }
                    }
                }
                // 打断并纠偏：点了名的成员先停下手上的事（等确认的等于拒绝），再收到这句话，并被提醒先查现状
                if model.supportsGroupSteer, !picked.isEmpty {
                    Divider()
                    Button {
                        if steer { recipients.wrappedValue.remove(ComposeGroup.steer) } else { recipients.wrappedValue.insert(ComposeGroup.steer) }
                    } label: {
                        if steer { Label(L("打断并纠偏"), systemImage: "checkmark") } else { Label(L("打断并纠偏"), systemImage: "hand.raised") }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: steer ? "hand.raised.fill" : picked.isEmpty ? "person.2" : "person").font(.app(size: 11, weight: .semibold))
                    Text(everyone ? L("发给全部成员") : (picked.isEmpty ? L("发给负责人") : (steer ? L("打断并纠偏 %@", picked.map(name).joined(separator: L("、"))) : L("只发给 %@", picked.map(name).joined(separator: L("、"))))))
                        .font(.chip).lineLimit(1)
                    Image(systemName: "chevron.down").font(.app(size: 9, weight: .semibold))
                }
                .foregroundStyle(picked.isEmpty ? Color.primary.opacity(0.75) : Theme.claude)
                .chipFace(height: height)
                .contentShape(Capsule())
            }
            #if os(macOS)
            .klMenuButtonStyle()
            .buttonStyle(.plain)
            #endif
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(L("选择发给哪些成员"))
        }
    }
}

// MARK: - 分屏里的群（同会话一样是一个标签）

/// 标签栏右边 / 横着的 iPhone 标题条上群的按钮：标记、成员（人形 + 人数，点开右边滑出成员面板）。点了交给群聊页去做
struct GroupPaneButtons: KLView {
    @EnvModel private var model
    let id: String
    /// 块窄了：只留成员按钮（标记折进「更多」）
    var membersOnly = false

    var klBody: some View {
        if let group = model.groups.group(id) {
            let open = model.groupDrawers.contains(id)
            #if os(macOS)
            if !membersOnly {
                TarsPaneButton(group.marked ? "star.fill" : "star", help: group.marked ? L("已标记，点按取消标记") : L("标记：排在所有列表的最上面")) {
                    withAnimation(.klSnappy) { model.markGroup(id, !group.marked) }
                }
                .foregroundStyle(group.marked ? AnyShapeStyle(Theme.claude) : AnyShapeStyle(.primary))
            }
            GroupMembersButton(count: group.members.count, open: open) { model.groupAction = (id, .members, UUID()) }
            #else
            HStack(spacing: 0) {
                Button { model.groupAction = (id, .members, UUID()) } label: {
                    HStack(spacing: 3) {
                        Image(systemName: open ? "person.2.fill" : "person.2")
                        Text("\(group.members.count)").monospacedDigit()
                    }
                    .frame(height: 30).padding(.horizontal, 6).contentShape(Rectangle())
                }
                .accessibilityLabel(L("群成员"))
                Menu { GroupPaneMenu(id: id, folded: false) } label: {
                    Image(systemName: "ellipsis").frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .accessibilityLabel(L("群设置"))
            }
            .font(.ui(.subheadline))
            .foregroundStyle(.primary)
            .buttonStyle(.plain)
            #endif
        }
    }
}

#if os(macOS)
/// 标签栏上的成员按钮：人形 + 人数（成员面板开着时实心），样子同旁边的小图标按钮
private struct GroupMembersButton: KLView {
    let count: Int
    let open: Bool
    let action: () -> Void
    @State private var hovering = false

    var klBody: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: open ? "person.2.fill" : "person.2").font(.system(size: 12, weight: .medium))
                Text("\(count)").font(.system(size: 11.5, weight: .medium).monospacedDigit())
            }
            .padding(.horizontal, 6)
            .frame(minWidth: 26, minHeight: 24)
            .background(Color.primary.opacity(hovering ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(L("群成员"))
        .accessibilityLabel(L("群成员"))
    }
}
#endif

/// 群的「更多」菜单（标签栏的 ⋯、右键标签）：folded = 块太窄、标签栏上的按钮折进来了，成员排最前面
struct GroupPaneMenu: KLView {
    @EnvModel private var model
    let id: String
    let folded: Bool

    var klBody: some View {
        if let group = model.groups.group(id) {
            if folded {
                Button { model.groupAction = (id, .members, UUID()) } label: { Label(L("群成员"), systemImage: "person.2") }
            }
            Button { model.groupAction = (id, .add, UUID()) } label: { Label(L("添加成员"), systemImage: "person.badge.plus") }
            if model.supportsGroupBoard {
                Button { model.groupAction = (id, .board, UUID()) } label: { Label(L("任务板"), systemImage: "checklist") }
            }
            Button { model.groupAction = (id, .rename, UUID()) } label: { Label(L("修改群名"), systemImage: "pencil") }
            Button { model.markGroup(id, !group.marked) } label: {
                Label(group.marked ? L("取消标记") : L("标记"), systemImage: group.marked ? "star.slash" : "star")
            }
            Button { model.muteGroup(id, !group.muted) } label: {
                Label(group.muted ? L("取消免打扰") : L("免打扰（群消息不推送）"), systemImage: group.muted ? "bell" : "bell.slash")
            }
            if group.paused {
                Button { Task { await model.pauseGroup(id, false) } } label: { Label(L("继续转发"), systemImage: "play") }
            } else {
                Button { Task { await model.pauseGroup(id, true) } } label: { Label(L("暂停转发"), systemImage: "pause") }
            }
            Divider()
            Button(role: .destructive) { model.groupAction = (id, .disband, UUID()) } label: { Label(L("解散群"), systemImage: "trash") }
        }
    }
}

extension AppModel {
    /// 会话拖到显示着群的那块中间：还不在群里、能回复的会话松开就进群（同原来拖进群聊页），返回那个群；
    /// 已经在群里的、拖的是群、拖到四边的照常开标签、分屏
    func joinableGroup(_ key: String?, into paneKey: String?) -> GroupInfo? {
        guard let key, GroupKey.id(key) == nil, let id = GroupKey.id(paneKey), let group = groups.group(id),
              group.member(key) == nil, session(key)?.canReply == true else { return nil }
        return group
    }

    /// 能进就进群，返回 true；不能进返回 false（交回去照常放）
    func joinDropped(_ key: String, into paneKey: String?) -> Bool {
        guard let group = joinableGroup(key, into: paneKey) else { return false }
        Task {
            if await addToGroup(group.id, keys: [key]) { flash(L("已加入群：%@", session(key)?.title ?? key)) }
        }
        return true
    }
}

extension SessionCard {
    /// 拖着群走的卡片：群名、几个成员、最后一句
    init(group: GroupInfo, model: AppModel) {
        let line = group.last.map { $0.text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression) } ?? ""
        self.init(title: group.name, status: L("%lld 个成员", count: group.members.count), line: line,
                  detail: group.members.map { model.title(of: $0) }.joined(separator: L("、")), dot: Theme.claude)
    }
}

// MARK: - 全部群

/// 「会话群」页：进行中的群在上，成员都关了的历史群在下
struct GroupsView: KLView {
    @EnvModel private var model
    @Environment(\.openRoute) private var open
    @State private var showPicker = false
    /// 这次打开从电脑读过一回（之前空着是「正在读取」，不是「还没有会话群」）
    @State private var groupsFetched = false
    @State private var deleting: GroupInfo?

    var klBody: some View {
        let live = model.groups.items.filter { model.isLive($0) }
        let past = model.groups.items.filter { !model.isLive($0) }
        List {
            if !live.isEmpty {
                Section(L("进行中")) { ForEach(live) { row($0) } }
            }
            if !past.isEmpty {
                Section {
                    ForEach(past) { row($0) }
                } header: {
                    Text("历史群")
                } footer: {
                    Text("成员会话都已关闭的群。在群里发消息，会在原来的项目里恢复它们接着协作。")
                }
            }
        }
        .overlay {
            if model.groups.items.isEmpty, !groupsFetched {
                SkeletonPage(style: .list(5, sections: true))
            } else if model.groups.items.isEmpty {
                KLUnavailableView {
                    Label(L("还没有会话群"), systemImage: "person.2")
                } description: {
                    Text("把一个会话拖到另一个会话上，或在会话的菜单里选「拉群协作」，让不同设备、不同项目里的会话互相沟通。")
                } actions: {
                    Button(L("拉群协作")) { showPicker = true }
                }
            }
        }
        .animation(.skeletonFade, value: groupsFetched)   // 读回来时骨架淡出、内容淡入
        .navigationTitle(L("会话群"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showPicker = true } label: { Label(L("拉群协作"), systemImage: "person.2.badge.plus") }
            }
        }
        .task { await model.groups.load(model.api); groupsFetched = true }
        // 面板里显式带上 model：从推进来的页面弹出时，系统不一定把环境里的对象传进面板（截图版实测会崩）
        .sheetPanel(isPresented: $showPicker) { GroupPickerSheet(mode: .create([])) { open(.group($0)) }.environment(\.appModelSlot, model) }
        .confirmPanel(GroupDisband.message,
                      isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), confirm: L("解散群"), destructive: true) {
            if let id = deleting?.id { Task { await model.deleteGroup(id) } }
        }
    }

    private func row(_ group: GroupInfo) -> some View {
        Button { open(.group(group.id)) } label: { GroupRow(group: group).contentShape(Rectangle()) }
            .buttonStyle(RowButtonStyle())
            .groupRowActions(group) { deleting = group }
    }
}

/// 解散群的确认文字（各处同一句）
enum GroupDisband {
    static var message: String { L("解散后群里的消息记录一并删除，成员会话不受影响。") }
}

/// 群那一行的标记、免打扰、解散（长按菜单里、Mac 侧栏右键菜单里）；解散先交给列表弹确认
struct GroupMenuItems: KLView {
    @EnvModel private var model
    let group: GroupInfo
    let disband: () -> Void

    var klBody: some View {
        Button { let id = group.id, on = !group.marked; afterRowAction(lift: GroupKey.make(id)) { model.markGroup(id, on) } } label: {
            Label(group.marked ? L("取消标记") : L("标记"), systemImage: group.marked ? "star.slash" : "star")
        }
        Button { model.muteGroup(group.id, !group.muted) } label: {
            Label(group.muted ? L("取消免打扰") : L("免打扰（群消息不推送）"), systemImage: group.muted ? "bell" : "bell.slash")
        }
        Divider()
        Button(role: .destructive, action: disband) { Label(L("解散群"), systemImage: "trash") }
    }
}

/// 从列表行的左右滑按钮、长按菜单里改会让这一行换位置的开关（标记、置顶）：等滑出的按钮收回、菜单收起（约 0.35 秒）再改，
/// 这一行带动画滑过去（标记滑到顶上、取消标记滑回原处），别的行同时让位。
/// 滑动按钮还在往回收时就挪走，列表会把它和挪过去那一格的行画在同一个位置、原位空一块（用户 11-13、11-16 截图）；
/// 系统列表自己的挪动动画也不行：这一行内容同时变了（星标、底色），它当成删掉再插入，原位直接消失、从别处冒出来、
/// 还画在别的行底下。所以这一行由 RowLift 拍快照浮在最上层滑过去，落地后再换回真的那一行
/// lift：这一行的标识（会话 key / 群 key，和 rowLift(_:) 对应），没有就只是延后带动画改
@MainActor func afterRowAction(lift: String? = nil, _ change: @escaping @MainActor () -> Void) {
    Task { @MainActor in
        try? await Task.sleep(milliseconds: 350)
        #if os(iOS)
        if let lift, await RowLift.shared.fly(lift, change) { return }
        #endif
        withAnimation(.easeInOut(duration: 0.45)) { change() }
    }
}

/// 正在挪位置的那一行：真的那一行先藏起来（rowLift），快照浮在列表上从原位置滑到新位置
@MainActor final class RowLift: KLObservable {
    let _klRegistrar = KLRegistrar.make()
    static let shared = RowLift()
    /// 藏起来的那一行
    @Tracked var hidden: String?
    #if os(iOS)
    /// 每一行垫着的标记视图（key → 视图），用它找到这一行现在在列表里的哪一格
    private var markers: [String: WeakView] = [:]
    final class WeakView { weak var view: UIView?; init(_ v: UIView) { view = v } }

    func register(_ key: String, _ view: UIView) { markers[key] = WeakView(view) }

    /// 这一行现在所在的列表格子和列表
    private func locate(_ key: String) -> (UIView, UIScrollView)? {
        guard let marker = markers[key]?.view, marker.window != nil else { return nil }
        var v: UIView? = marker.superview
        while let cur = v, !(cur is UICollectionViewCell || cur is UITableViewCell) { v = cur.superview }
        guard let cell = v, cell.superview != nil else { return nil }
        var list: UIView? = cell.superview
        while let cur = list, !(cur is UIScrollView) { list = cur.superview }
        guard let list = list as? UIScrollView else { return nil }
        return (cell, list)
    }

    /// 拍快照、改、把快照滑到新位置；这一行不在屏幕上（找不到格子）时返回 false，交给系统动画
    func fly(_ key: String, _ change: @MainActor () -> Void) async -> Bool {
        guard let (cell, list) = locate(key), let shot = cell.snapshotView(afterScreenUpdates: false) else { return false }
        let start = cell.frame
        let card = UIView(frame: start)
        card.backgroundColor = .systemBackground
        card.layer.zPosition = 1000
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0
        card.layer.shadowRadius = 10
        card.layer.shadowOffset = CGSize(width: 0, height: 3)
        shot.frame = card.bounds
        card.addSubview(shot)
        list.addSubview(card)
        hidden = key
        withAnimation(.easeInOut(duration: 0.45)) { change() }
        // 等列表排好新顺序，再看这一行落到哪一格
        try? await Task.sleep(milliseconds: 40)
        var target = start
        if let (newCell, newList) = locate(key), newList === list {
            target = newCell.frame
        } else {
            // 新位置滚出屏幕了：往那个方向滑出可见区域
            let visible = list.bounds
            target.origin.y = start.minY > visible.midY ? visible.maxY : visible.minY - start.height
        }
        UIView.animate(withDuration: 0.12) { card.layer.shadowOpacity = 0.18 }
        UIView.animate(withDuration: 0.45, delay: 0, options: [.curveEaseInOut]) {
            card.frame.origin.y = target.minY
        } completion: { _ in
            if self.hidden == key { self.hidden = nil }
            UIView.animate(withDuration: 0.15, animations: { card.alpha = 0 }) { _ in card.removeFromSuperview() }
        }
        return true
    }
    #endif
}

extension View {
    /// 列表行：挪位置期间藏起来（快照替它滑，见 afterRowAction），并垫个标记视图让快照找得到这一行在哪一格
    @ViewBuilder func rowLift(_ key: String) -> some View {
        #if os(iOS)
        self.opacity(RowLift.shared.hidden == key ? 0 : 1)
            .background { RowMarker(key: key) }
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct RowMarker: UIViewRepresentable {
    let key: String
    func makeUIView(context: Context) -> UIView { let v = UIView(); v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ view: UIView, context: Context) { RowLift.shared.register(key, view) }
}
#endif

extension View {
    /// 群那一行的左右滑和长按菜单，交互同会话行：右滑标记（主题色）/ 取消标记（红，要点）；左滑解散（红）、免打扰（橙）
    func groupRowActions(_ group: GroupInfo, split: ((Bool) -> Void)? = nil, disband: @escaping () -> Void) -> some View {
        modifier(GroupRowActions(group: group, split: split, disband: disband))
    }
}

private struct GroupRowActions: KLViewModifier {
    @EnvModel private var model
    let group: GroupInfo
    /// 左右分栏、群还没开在右边：长按菜单里「在右侧 / 下方分屏打开」（参数 = 往下分）
    var split: ((Bool) -> Void)?
    let disband: () -> Void

    func klBody(content: Content) -> some View {
        content
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(action: disband) { Text("解散") }
                    .tint(Theme.removed)
                Button { model.muteGroup(group.id, !group.muted) } label: { Text(group.muted ? "取消免打扰" : "免打扰") }
                    .tint(Color(hex: 0xF2A33A))
            }
            .swipeActions(edge: .leading, allowsFullSwipe: !group.marked) {
                Button { let id = group.id, on = !group.marked; afterRowAction(lift: GroupKey.make(id)) { model.markGroup(id, on) } } label: {
                    Label(group.marked ? "取消标记" : "标记", systemImage: group.marked ? "star.slash.fill" : "star.fill")
                }
                .tint(group.marked ? Theme.removed : Theme.claude)
            }
            .contextMenu {
                if let split {
                    Button { split(false) } label: { Label("在右侧分屏打开", systemImage: "square.split.2x1") }
                    #if os(iOS)
                    if !ChatPanes.sideBySideOnly {
                        Button { split(true) } label: { Label("在下方分屏打开", systemImage: "square.split.1x2") }
                    }
                    #endif
                    Divider()
                }
                GroupMenuItems(group: group, disband: disband)
            }
    }
}

/// 列表里的群拖得进右边的分屏（只在左右分栏时）
struct GroupRowDrag: KLViewModifier {
    let enabled: Bool
    let key: String
    let card: SessionCard

    func klBody(content: Content) -> some View {
        if enabled { content.sessionDrag(key: key, card: card) } else { content }
    }
}

// MARK: - 拖到一起拉群

/// 会话行接住拖过来的另一个会话：松开 = 拉这两个会话建群（弹面板确认、可写要协作的事）。拖着经过时画虚线框和「松开拉群」
struct GroupDropTarget: KLViewModifier {
    let key: String
    var label = L("松开拉群")
    let perform: (String) -> Void
    @State private var targeted = false

    func klBody(content: Content) -> some View {
        content
            .overlay {
                // 拖的是群（拖进分屏用的）：不画「松开拉群」
                if targeted, GroupKey.id(PaneDrag.current?.key) == nil {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Theme.claude, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .overlay(alignment: .trailing) {
                            Label(label, systemImage: "person.2.fill")
                                .font(.ui(.caption).weight(.semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Theme.claude, in: Capsule())
                                .padding(.trailing, 8)
                        }
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [PaneDrag.type], isTargeted: $targeted) { providers in
                guard let provider = providers.first else { return false }
                let target = key
                provider.loadDataRepresentation(forTypeIdentifier: PaneDrag.type.identifier) { data, _ in
                    guard let data, let drag = PaneDrag.decode(data), drag.key != target, GroupKey.id(drag.key) == nil else { return }
                    DispatchQueue.main.async { perform(drag.key) }
                }
                return true
            }
    }
}

extension View {
    /// 把别的会话拖到这一行上拉群（电脑端不支持会话群时不接）
    @ViewBuilder
    func groupDrop(key: String, enabled: Bool, label: String = L("松开拉群"), perform: @escaping (String) -> Void) -> some View {
        if enabled { modifier(GroupDropTarget(key: key, label: label, perform: perform)) } else { self }
    }
}

/// 列表里「拉群」面板要先勾上的会话（拖到一起的两个 / 右键点的那个）
struct GroupSeed: Identifiable {
    let id = UUID()
    let keys: [String]
}

// MARK: - 会话对话里的群消息

/// 电脑送进会话的群消息（Sources/Groups.swift 的 compose）认出来：群名、带没带群说明、一条条谁说了什么。
/// 格式：可选的「【Kiteline 会话群「名」】……」说明段（到空行为止），然后每条「【群「名」· 谁】」一行 + 内容，最后可能有「（回复群里：…）」
enum GroupText {
    struct Part: Hashable {
        var who: String
        var text: String
    }

    struct Inbound: Hashable {
        var name: String
        var brief: Bool
        var parts: [Part]
    }

    static func parse(_ text: String) -> Inbound? {
        guard text.hasPrefix("【Kiteline 会话群「") || text.hasPrefix("【群「") else { return nil }
        var name = ""
        var brief = false
        var inBrief = false
        var parts: [Part] = []
        var current: Part?
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("【Kiteline 会话群「") {
                name = between(line, "「", "」")
                brief = true
                inBrief = true
                continue
            }
            if inBrief {
                if line.isEmpty { inBrief = false }
                continue
            }
            if line.hasPrefix("【群「"), let close = line.range(of: "】") {
                if let current { parts.append(current) }
                let head = String(line[..<close.lowerBound])
                if name.isEmpty { name = between(head, "「", "」") }
                let who = head.range(of: "」· ").map { String(head[$0.upperBound...]) } ?? ""
                let rest = String(line[close.upperBound...])
                current = Part(who: who, text: rest.hasPrefix("（只发给你）") ? "" : rest)
                continue
            }
            if line.hasPrefix("（回复群里：") { continue }
            if current != nil {
                current!.text += (current!.text.isEmpty ? "" : "\n") + raw
            }
        }
        if let current { parts.append(current) }
        guard !name.isEmpty else { return nil }
        return Inbound(name: name, brief: brief, parts: parts.map { Part(who: $0.who, text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines)) })
    }

    private static func between(_ text: String, _ open: String, _ close: String) -> String {
        guard let a = text.range(of: open), let b = text.range(of: close, range: a.upperBound..<text.endIndex) else { return "" }
        return String(text[a.upperBound..<b.lowerBound])
    }
}

/// 找群：按 id，老 watcher 没带 id 的按这个会话在的群、群名
private extension AppModel {
    func groupFor(_ key: String, id: String?, name: String?) -> GroupInfo? {
        if let id, !id.isEmpty, let group = groups.group(id) { return group }
        let mine = groups.groups(containing: key)
        return mine.first { $0.name == name } ?? mine.first
    }
}

/// 卡片顶上一行：群标志、「发到群 / 来自群」+ 群名，轻点打开群聊页
private struct GroupCardHead: KLView {
    @Environment(\.openRoute) private var open
    let label: String
    let name: String
    let group: GroupInfo?

    var klBody: some View {
        Button {
            if let group { open(.group(group.id)) }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "person.2.fill").font(.ui(.caption2))
                Text(label).foregroundStyle(.secondary)
                Text(name).fontWeight(.semibold).lineLimit(1)
                if group != nil { Image(systemName: "chevron.right").font(.ui(.caption2)).foregroundStyle(.tertiary) }
            }
            .font(.ui(.caption))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// agent 发到群里的（group say）：一张「发到群」卡片，正文、只发给了谁
struct GroupSayMessage: KLView {
    @EnvModel private var model
    let key: String
    let item: ChatItem

    var klBody: some View {
        let group = model.groupFor(key, id: item.group, name: nil)
        Bubble(mine: false, text: item.text, selectable: true) {
            VStack(alignment: .leading, spacing: 8) {
                GroupCardHead(label: L("发到群"), name: group?.name ?? item.group ?? L("会话群"), group: group)
                if let to = item.to, !to.isEmpty, let group {
                    Text(L("只发给 %@", to.compactMap { group.member($0).map { model.title(of: $0) } }.joined(separator: L("、"))))
                        .font(.ui(.caption2)).foregroundStyle(.secondary)
                }
                MarkdownView(item.text ?? "", fill: false)
            }
        }
    }
}

/// Kiteline 送进这个会话的群消息（对话记录里是一条用户消息）：居中一张「来自群」卡片，一条条谁说了什么；
/// 群说明、回复方法是写给 agent 看的，这里只标一句
struct GroupInboundMessage: KLView {
    @EnvModel private var model
    let key: String
    let item: ChatItem
    let inbound: GroupText.Inbound

    var klBody: some View {
        let group = model.groupFor(key, id: nil, name: inbound.name)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                GroupCardHead(label: L("来自群"), name: inbound.name, group: group)
                Spacer(minLength: 6)
                if let ts = item.ts { Text(Format.listTime(ts)).font(.ui(.caption2)).foregroundStyle(.tertiary) }
            }
            if inbound.brief {
                Text("已附上群说明：成员、所在设备与项目、发群消息的方法").font(.ui(.caption2)).foregroundStyle(.secondary)
            }
            ForEach(Array(inbound.parts.enumerated()), id: \.offset) { _, part in
                VStack(alignment: .leading, spacing: 3) {
                    Text(part.who).font(.ui(.caption).weight(.semibold)).foregroundStyle(.secondary)
                    MarkdownView(part.text, fill: false).environment(\.markdownSelectable, true)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .frame(maxWidth: 560, alignment: .leading)
        .background(Theme.card.opacity(0.9), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).hairlineBorder(Color.primary.opacity(0.08)))
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .contextMenu { Button { Clipboard.copy(item.text ?? "") } label: { Label(L("复制"), systemImage: "doc.on.doc") } }
    }
}

// MARK: - 成员在等确认：输入栏上方直接处理（借鉴 Antumi 的委派请求卡片）

/// 群里有成员停下来等你（权限确认、批准计划、回答提问）：卡片就是对话页输入框上方那张 PromptCard，
/// 不用点进收在群里的席位会话；几位成员同时在等时上面一排标签，每位一个
struct GroupPrompts: KLView {
    @EnvModel private var model
    let group: GroupInfo
    @State private var picked: String?

    private var waiting: [(member: GroupMember, session: SessionInfo)] {
        group.members.compactMap { member in
            guard let session = model.session(member.key), session.isWaiting, session.canReply else { return nil }
            return (member, session)
        }
    }

    var klBody: some View {
        let list = waiting
        if let shown = list.first(where: { $0.member.key == picked }) ?? list.first {
            VStack(alignment: .leading, spacing: 6) {
                if list.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(list, id: \.member.key) { entry in
                                let on = entry.member.key == shown.member.key
                                Button { picked = entry.member.key } label: {
                                    Text(entry.member.role ?? entry.member.title)
                                        .font(.ui(.caption).weight(on ? .semibold : .regular))
                                        .lineLimit(1)
                                        .padding(.horizontal, 10).padding(.vertical, 5)
                                        .background(on ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05), in: Capsule())
                                        .overlay(Capsule().strokeBorder(on ? Color.accentColor.opacity(0.45) : .clear, lineWidth: 1))
                                        .foregroundStyle(on ? Color.accentColor : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 14)
                    }
                } else {
                    Text(L("%@ 在等你确认", shown.member.role ?? shown.member.title))
                        .font(.ui(.caption)).foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                }
                PromptCard(session: shown.session, chat: model.chat(shown.session.key))
            }
            .padding(.top, 8)
            // 确认卡片要看这一轮停在哪个工具上：席位会话没在别处打开过，这里把它的对话取下来
            .task(id: "\(shown.session.key)|\(shown.session.blocking ?? "")") {
                await model.loadHistory(shown.session.key, older: false)
            }
        }
    }
}
