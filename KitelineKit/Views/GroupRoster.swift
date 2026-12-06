import SwiftUI

// 会话群的成员（手机、iPad、Mac 主窗口同一套；连着的电脑有 groupRoles 时才用，老版本电脑端还是 GroupViews 里原来的成员面板）：
// - 成员条：群聊页顶上一排成员（agent 的标志、角色、在不在干活），负责人排最前；点成员进它的设置，末尾「管理成员」
// - 成员面板：两页。名单页以 agent 为单位列出来，勾上 = 参与，下面是装着它的电脑；点 agent 进设置页（在这里选电脑、项目、
//   负责人、角色、职责、模型、思考强度、锁定），改完要点「确定」才生效，然后回名单页
// - 手机上面板从底部弹出、高度跟着当前这页的内容变（GroupRosterSheet）；宽的地方放在群聊右边（见 GroupChatView）
// 数据和接口见 Model/Groups.swift；电脑上的逻辑见 Sources/Groups.swift、desktop/kiteline/groups.py

/// 成员面板开在哪一页
enum GroupRosterRoute: Equatable {
    case list
    /// 某个成员的设置
    case member(String)
    /// 任务板（12-02 第二期）：和成员面板放在同一处（手机底部弹出、电脑和 iPad 右边一栏）
    case board
}

extension Theme {
    /// 群聊页的底色：比会话的对话页暖一点，一眼分得出这是群
    static let groupBackground = dynamic(light: 0xF1ECE4, dark: 0x15130F)
    /// 常驻在群聊右边的成员栏：比群聊底色亮一档的实底
    static let groupPanel = dynamic(light: 0xFAF7F2, dark: 0x1F1C17)
    /// 群的标签、列表行上的那一点暖色
    static let groupTint = dynamic(light: 0xB8742A, dark: 0xD9A05B)
}

/// 成员头像：agent 的标志（用户给这个会话换过头像就按换的画），右下角一个点 = 在干活 / 等确认
struct GroupAgentFace: KLView {
    @EnvModel private var model
    let agent: String
    var key: String?
    var size: CGFloat = 36

    var klBody: some View {
        let session = key.flatMap { model.session($0) }
        AgentFaceView(agent: agent, face: key.flatMap { model.faces.sessions[$0] }, size: size, corner: 0.26)
            .overlay(alignment: .bottomTrailing) {
                if let session, session.isBusy || session.isWaiting {
                    Circle().fill(session.isWaiting ? Color.orange : Theme.added)
                        .frame(width: size * 0.28, height: size * 0.28)
                        .overlay(Circle().stroke(Theme.card, lineWidth: 1.5))
                        .offset(x: 2, y: 2)
                }
            }
    }
}

// MARK: - 成员条

struct GroupMemberStrip: KLView {
    @EnvModel private var model
    let group: GroupInfo
    let pick: (GroupMember) -> Void
    let manage: () -> Void

    var klBody: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(group.roster) { member in
                    Button { pick(member) } label: { chip(member) }.buttonStyle(.plain)
                }
                ForEach(group.starting) { seat in
                    HStack(spacing: 7) {
                        ProgressView().controlSize(.small).frame(width: 26, height: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(seat.role ?? Agents.info(seat.agent).speaker).font(.ui(.caption).weight(.semibold)).lineLimit(1)
                            Text("正在启动…").font(.ui(.caption2)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .padding(.leading, 6).padding(.trailing, 10).frame(height: 40)
                    .background(Theme.card.opacity(0.7), in: Capsule())
                }
                Button(action: manage) {
                    Text("管理成员").font(.ui(.caption).weight(.medium)).foregroundStyle(.secondary)
                        .padding(.horizontal, 12).frame(height: 40)
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
        }
        .background(Theme.groupBackground)
    }

    private func chip(_ member: GroupMember) -> some View {
        let lead = member.key == group.lead
        let agent = member.agent ?? Agents.defaultID
        let model_ = member.model.map { modelName($0) }
        return HStack(spacing: 7) {
            GroupAgentFace(agent: agent, key: member.key, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(group.label(member, title: model.title(of: member))).font(.ui(.caption).weight(.semibold)).lineLimit(1)
                Text([Agents.info(agent).speaker, model_].compactMap { $0 }.joined(separator: " · "))
                    .font(.ui(.caption2)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.leading, 6).padding(.trailing, 11).frame(height: 40)
        .background(Theme.card, in: Capsule())
        .overlay(Capsule().strokeBorder(lead ? Theme.groupTint.opacity(0.7) : Color.primary.opacity(0.06), lineWidth: lead ? 1.2 : 0.6))
        .contentShape(Capsule())
        .accessibilityLabel(group.label(member, title: model.title(of: member)))
    }
}

// MARK: - 成员面板

struct GroupRosterPanel: KLView {
    @EnvModel private var model
    @Environment(\.openRoute) private var open
    let id: String
    @Binding var route: GroupRosterRoute?
    /// 「@ 这位成员」：只发给它（群聊页把它放进收件人）
    let mention: (String) -> Void

    /// 设置页正在看的：哪个 agent、哪台电脑、哪个成员（nil = 这台电脑上还没有，打开「参与」就是拉它进群）
    @State private var agentId: String?
    @State private var sourceId = ""
    @State private var memberKey: String?
    @State private var draft = Draft()
    @State private var base = Draft()
    @State private var customRole = false
    @State private var pickFolder = false
    @State private var saving = false
    @State private var dropping: GroupAgentRow?

    /// 设置页上能改的几项（先改在这里，点「确定」才生效）
    struct Draft: Equatable {
        var joined = false
        var cwd = ""
        var lead = false
        var role = ""
        var duty = ""
        /// 空 = 跟随会话自己的
        var model = ""
        var effort = ""
        var lock = false
        /// nil = 跟着角色走（评审、调研默认只读，同电脑端 _review_role）
        var readOnly: Bool?
    }

    /// 评审、调研这类角色默认只读（判断和电脑端一致）
    static func reviewRole(_ role: String) -> Bool {
        role.range(of: "评审|审查|审核|审阅|调研|研究|review|research|audit", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// 名单页的一行：一个 agent、它装在哪几台电脑上、群里哪几个成员是它
    struct GroupAgentRow: Identifiable, Equatable {
        var id: String
        var name: String
        var devices: [GroupAgentDevice]
        var members: [GroupMember]
        var usable: Bool { devices.contains(where: \.ok) }
    }

    var klBody: some View {
        if let group = model.groups.group(id) {
            ZStack(alignment: .top) {
                if let agentId, let row = rows(group).first(where: { $0.id == agentId }) {
                    detail(group, row).transition(.asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .trailing)).combined(with: .opacity))
                } else {
                    list(group).transition(.asymmetric(insertion: .move(edge: .leading), removal: .move(edge: .leading)).combined(with: .opacity))
                }
            }
            .clipped()
            .task { await model.groups.loadAgents(model.api) }
            .task { if model.home.projects.isEmpty { await model.home.refresh(model.api) } }
            .onAppear { follow(group) }
            .klOnChange(of: route) { _, _ in follow(group) }
            .sheetPanel(isPresented: $pickFolder) {
                FolderPicker(sourceId: sourceId, machine: deviceName(group), opensSession: false, cancel: { pickFolder = false }) { path in
                    draft.cwd = path
                    pickFolder = false
                }
                .environment(\.appModelSlot, model)
            }
            .confirmPanel(L("将 %@ 移出群？它在这个群里的 %@ 位成员都会退出。", dropping?.name ?? "", "\(dropping?.members.count ?? 0)"),
                          isPresented: Binding(get: { dropping != nil }, set: { if !$0 { dropping = nil } }), confirm: L("移出"), destructive: true) {
                guard let keys = dropping?.members.map(\.key) else { return }
                Task { for key in keys { await model.removeFromGroup(id, key: key) } }
            }
        }
    }

    /// 外面要求打开某个成员的设置（点了成员条上的成员）
    private func follow(_ group: GroupInfo) {
        guard case .member(let key) = route, let member = group.member(key) else { return }
        guard memberKey != key else { return }
        show(group, agent: member.agent ?? Agents.defaultID, source: member.sourceId, member: key, animated: false)
    }

    // MARK: 名单页

    private func rows(_ group: GroupInfo) -> [GroupAgentRow] {
        var out: [GroupAgentRow] = model.groups.agents.map { agent in
            GroupAgentRow(id: agent.id, name: agent.name, devices: agent.devices, members: group.members.filter { ($0.agent ?? Agents.defaultID) == agent.id })
        }
        // 电脑还没回 agent 列表、或成员的 agent 不在列表里（那台电脑离线了）：按群里的成员凑出来，至少看得到、改得了
        for member in group.members {
            let agent = member.agent ?? Agents.defaultID
            if !out.contains(where: { $0.id == agent }) {
                out.append(GroupAgentRow(id: agent, name: Agents.info(agent).speaker, devices: [], members: group.members.filter { ($0.agent ?? Agents.defaultID) == agent }))
            }
        }
        // 已经在群里的排前面，再是能拉的，最后是拉不了的
        return out.sorted { rank($0) < rank($1) }
    }

    private func rank(_ row: GroupAgentRow) -> Int { row.members.isEmpty ? (row.usable ? 1 : 2) : 0 }

    private func list(_ group: GroupInfo) -> some View {
        let all = rows(group)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("选择参与的 agent").font(.ui(.headline))
                Spacer(minLength: 8)
                Text(L("已选 %@ 位", "\(group.members.count)")).font(.ui(.footnote)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)
            ForEach(all) { row in agentCard(group, row) }
            if all.isEmpty {
                HStack { Spacer(); ProgressView(); Spacer() }.padding(.vertical, 24)
            }
            Text("勾选即参与；轻点 agent 设置角色、模型，装在多台电脑上的在里面选电脑。")
                .font(.ui(.caption)).foregroundStyle(.secondary).padding(.horizontal, 4).padding(.top, 2)
            // 存成阵容模板：下次新建群时一键照这套成员（电脑、项目、角色、模型、只读、负责人）开会话
            if model.supportsGroupTemplates, group.members.contains(where: { $0.cwd?.isEmpty == false }) {
                Button {
                    Task { _ = await model.saveGroupTemplate(group.id, name: group.name) }
                } label: {
                    Label(L("存为阵容模板"), systemImage: "square.and.arrow.down")
                        .font(.ui(.subheadline)).frame(maxWidth: .infinity).frame(height: 40)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(PressableStyle())
                .padding(.top, 6)
            }
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 18)
    }

    private func agentCard(_ group: GroupInfo, _ row: GroupAgentRow) -> some View {
        let on = !row.members.isEmpty
        let starting = group.starting.filter { $0.agent == row.id }
        let blocked = !on && !row.usable
        let subtitle: String = {
            if on { return row.members.map { group.label($0, title: model.title(of: $0)) }.joined(separator: L("、")) }
            if !starting.isEmpty { return L("正在启动…") }
            if blocked { return row.devices.compactMap(\.reason).first ?? L("暂时不能加入群") }
            return L("未加入")
        }()
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 11) {
                Button {
                    if on { dropping = row } else if !blocked { enter(group, row, device: nil, joining: true) }
                } label: {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22)).foregroundStyle(on ? Theme.claude : Color.secondary.opacity(0.5))
                        .frame(width: 30, height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(on ? L("移出群") : L("加入群"))
                // 标志、名字、箭头是一个按钮（进设置）：旁白、键盘、遥控口都能点；勾选框是另一个
                Button { if !blocked { enter(group, row, device: nil, joining: false) } } label: {
                    HStack(spacing: 11) {
                        AgentFaceView(agent: row.id, size: 36, corner: 0.26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name).font(.ui(.subheadline).weight(.semibold)).lineLimit(1)
                            Text(subtitle).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 4)
                        if !blocked { Image(systemName: "chevron.right").font(.ui(.footnote).weight(.semibold)).foregroundStyle(.tertiary) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(blocked)
            }
            if !row.devices.isEmpty, !blocked {
                FlowLayout(spacing: 6) {
                    ForEach(row.devices) { device in
                        let mine = row.members.filter { $0.sourceId == device.sourceId }
                        Button { enter(group, row, device: device.sourceId, joining: false) } label: {
                            HStack(spacing: 4) {
                                if mine.contains(where: { model.session($0.key)?.isBusy == true }) { Circle().fill(Theme.added).frame(width: 6, height: 6) }
                                Text(device.name).font(.ui(.caption)).lineLimit(1)
                            }
                            .padding(.horizontal, 9).frame(height: 26)
                            .foregroundStyle(mine.isEmpty ? Color.secondary : Theme.claude)
                            .background(mine.isEmpty ? Color.primary.opacity(0.05) : Theme.claude.opacity(0.1), in: Capsule())
                            .overlay(Capsule().strokeBorder(mine.isEmpty ? Color.clear : Theme.claude.opacity(0.35), lineWidth: 0.8))
                            .opacity(device.ok || !mine.isEmpty ? 1 : 0.5)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.leading, 41)
            }
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? Theme.claude.opacity(0.3) : Color.clear, lineWidth: 1))
        .opacity(blocked ? 0.55 : 1)
        .contentShape(Rectangle())
        .onTapGesture { if !blocked { enter(group, row, device: nil, joining: false) } }
    }

    /// 进某个 agent 的设置页：没指定电脑就先到它已经参与的那台，没有就第一台能用的
    private func enter(_ group: GroupInfo, _ row: GroupAgentRow, device: String?, joining: Bool) {
        let source = device ?? row.members.first?.sourceId ?? row.devices.first(where: \.ok)?.sourceId ?? row.devices.first?.sourceId ?? ""
        let member = row.members.first { $0.sourceId == source }
        show(group, agent: row.id, source: source, member: member?.key, animated: true)
        if joining, member == nil { draft.joined = true }
    }

    private func show(_ group: GroupInfo, agent: String, source: String, member: String?, animated: Bool) {
        var fresh = Draft()
        if let member, let found = group.member(member) {
            fresh = Draft(joined: true, cwd: found.cwd ?? "", lead: group.lead == member, role: found.role ?? "", duty: found.duty ?? "",
                          model: found.model ?? "", effort: found.effort ?? "", lock: found.lock, readOnly: found.readOnly)
        }
        sourceId = source
        memberKey = member
        draft = fresh
        base = fresh
        customRole = false
        if animated { withAnimation(.klSnappy(duration: 0.3)) { agentId = agent } } else { agentId = agent }
    }

    private func back() {
        withAnimation(.klSnappy(duration: 0.3)) { agentId = nil }
        memberKey = nil
        if route != .list { route = .list }
    }

    // MARK: 设置页

    private func deviceName(_ group: GroupInfo) -> String {
        model.groups.agents.flatMap(\.devices).first { $0.sourceId == sourceId }?.name ?? model.sources.first { $0.id == sourceId }?.name ?? ""
    }

    private func detail(_ group: GroupInfo, _ row: GroupAgentRow) -> some View {
        let device = row.devices.first { $0.sourceId == sourceId }
        let member = memberKey.flatMap { group.member($0) }
        let here = row.members.filter { $0.sourceId == sourceId }
        let dirty = draft != base
        let machine = device?.name ?? member?.machine ?? deviceName(group)
        // 新拉进群：要这台电脑能后台开会话、选好了项目
        let ready = member != nil || !draft.joined || (device?.ok == true && !draft.cwd.isEmpty)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button(action: back) {
                    HStack(spacing: 2) {
                        Image(systemName: "chevron.left").font(.ui(.subheadline).weight(.semibold))
                        Text("成员")
                    }
                    .frame(height: 34).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Theme.claude)
                Spacer()
                Text(row.name).font(.ui(.headline)).lineLimit(1)
                Spacer()
                Button(L("确定")) { save(group, row, member) }
                    .buttonStyle(.plain).font(.ui(.body).weight(.semibold))
                    .foregroundStyle(dirty && ready && !saving ? Theme.claude : Color.secondary.opacity(0.5))
                    .disabled(!dirty || !ready || saving)
                    .frame(height: 34)
            }
            .padding(.bottom, 6)

            if !row.devices.isEmpty {
                caption(row.devices.count > 1 ? L("电脑（每台单独设置）") : L("电脑"), nil)
                FlowLayout(spacing: 7) {
                    ForEach(row.devices) { item in
                        let joined = row.members.contains { $0.sourceId == item.sourceId }
                        option(item.name + (joined ? " ✓" : ""), on: item.sourceId == sourceId) {
                            show(group, agent: row.id, source: item.sourceId, member: row.members.first { $0.sourceId == item.sourceId }?.key, animated: false)
                        }
                    }
                }
            }
            // 同一台电脑上这个 agent 有好几个成员（不同项目）：选改哪一个，或再拉一个
            if here.count > 1 || (here.count == 1 && memberKey == nil) {
                caption(L("这台电脑上的成员"), nil)
                FlowLayout(spacing: 7) {
                    ForEach(here) { item in
                        option(group.label(item, title: model.title(of: item)) + (item.project.map { " · " + $0 } ?? ""), on: item.key == memberKey) {
                            show(group, agent: row.id, source: sourceId, member: item.key, animated: false)
                        }
                    }
                    option(L("＋ 再拉一个"), on: memberKey == nil) {
                        show(group, agent: row.id, source: sourceId, member: nil, animated: false)
                        draft.joined = true
                    }
                }
            }

            toggle(L("在这台电脑上参与"), [machine, member.flatMap { model.session($0.key) }.map { $0.isBusy ? L("进行中") : L("空闲") }].compactMap { $0 }.joined(separator: " · "),
                   isOn: $draft.joined)
                .padding(.top, 14)
            if member == nil, let reason = device?.reason, device?.ok != true {
                note(reason)
            }

            if draft.joined {
                caption(L("项目"), nil)
                if let member {
                    Text(member.cwd ?? member.project ?? L("未知")).font(.ui(.footnote)).foregroundStyle(.secondary).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    FlowLayout(spacing: 7) {
                        let projects = Array(model.home.projects.filter { $0.sourceId == sourceId }.prefix(8))
                        ForEach(projects) { project in
                            option(project.name, on: draft.cwd == project.cwd) { draft.cwd = project.cwd }
                        }
                        if !draft.cwd.isEmpty, !projects.contains(where: { $0.cwd == draft.cwd }) {
                            option((draft.cwd as NSString).lastPathComponent, on: true) {}
                        }
                        option(L("其他文件夹…"), on: false) { pickFolder = true }
                    }
                }

                toggle(L("群负责人"), L("负责拆任务、派活、验收；一个群只有一位"), isOn: $draft.lead).padding(.top, 14)

                caption(L("角色"), draft.lock && member != nil ? L("已锁定，负责人不能改") : L("负责人可以调整"))
                FlowLayout(spacing: 7) {
                    let presets = model.groups.roles.isEmpty ? ["前端", "后端", "测试", "设计", "文档", "审查"] : model.groups.roles
                    ForEach(presets + (draft.role.isEmpty || presets.contains(draft.role) ? [] : [draft.role]), id: \.self) { role in
                        option(role, on: draft.role == role) {
                            draft.role = draft.role == role ? "" : role
                            customRole = false
                        }
                    }
                    option(L("＋ 自定义"), on: customRole) { customRole.toggle() }
                }
                if customRole {
                    field(L("角色名称（12 个字以内）"), text: Binding(get: { draft.role }, set: { draft.role = String($0.prefix(12)) }))
                        .padding(.top, 8)
                }

                caption(L("职责（一句话，成员都看得到）"), nil)
                field(L("例如：订单接口与数据表"), text: Binding(get: { draft.duty }, set: { draft.duty = String($0.prefix(120)) }))

                let models = device?.models ?? []
                caption(L("模型"), models.isEmpty ? nil : L("按 %@ 上的账号列出", machine))
                FlowLayout(spacing: 7) {
                    option(models.isEmpty ? L("跟随 %@ 的设置", row.name) : L("跟随设置"), on: draft.model.isEmpty) { draft.model = "" }
                    ForEach(models + (draft.model.isEmpty || models.contains(draft.model) ? [] : [draft.model]), id: \.self) { item in
                        option(modelName(item), on: draft.model == item) { draft.model = item }
                    }
                }

                caption(L("思考强度"), nil)
                let efforts = device?.efforts ?? []
                if efforts.isEmpty, draft.effort.isEmpty {
                    Text(L("%@ 不支持调整思考强度", row.name)).font(.ui(.footnote)).foregroundStyle(.secondary)
                } else {
                    FlowLayout(spacing: 7) {
                        ForEach([""] + efforts + (draft.effort.isEmpty || efforts.contains(draft.effort) ? [] : [draft.effort]), id: \.self) { level in
                            option(EffortLevel.name(level.isEmpty ? nil : level), on: draft.effort == level) { draft.effort = level }
                        }
                    }
                }

                toggle(L("锁定"), L("角色、模型、思考强度只有我能改"), isOn: $draft.lock).padding(.top, 14)
                toggle(L("只读"), L("只读代码、给结论，不改文件；评审、调研默认只读"),
                       isOn: Binding(get: { draft.readOnly ?? Self.reviewRole(draft.role) }, set: { draft.readOnly = $0 })).padding(.top, 10)

                if let member, model.session(member.key)?.isBusy == true, draft.model != base.model || draft.effort != base.effort {
                    note(L("正在进行中：模型和思考强度等这一步结束后生效"))
                }
                if member == nil, draft.cwd.isEmpty {
                    note(L("请先选择项目。确定后，Kiteline 会在这台电脑的这个项目里后台开一个会话加入群。"))
                }
            } else if member == nil {
                note(L("打开上面的开关，这台电脑上的 %@ 就加入群。", row.name))
            } else {
                note(L("确定后，它会退出这个群，之后收不到群消息。"))
            }

            HStack(spacing: 10) {
                if let member {
                    Button {
                        mention(member.key)
                        route = nil
                    } label: { action(L("@ 这位成员"), primary: false) }
                    .buttonStyle(.plain)
                    if member.seat || model.session(member.key) != nil {
                        Button {
                            route = nil
                            open(.chat(member.key))
                        } label: { action(L("查看过程"), primary: false) }
                        .buttonStyle(.plain)
                    }
                }
                Button { if dirty { save(group, row, member) } else { back() } } label: {
                    action(saving ? L("正在保存…") : (dirty ? L("确定并返回") : L("返回")), primary: dirty && ready)
                }
                .buttonStyle(.plain)
                .disabled(saving || (dirty && !ready))
            }
            .padding(.top, 18)
        }
        .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 18)
    }

    private func save(_ group: GroupInfo, _ row: GroupAgentRow, _ member: GroupMember?) {
        guard !saving else { return }
        let now = draft, was = base, agent = row.id, source = sourceId
        saving = true
        Task {
            defer { saving = false }
            var ok = true
            if let member {
                if !now.joined {
                    await model.removeFromGroup(id, key: member.key)
                } else {
                    var changes: [String: Any] = [:]
                    if now.role != was.role { changes["role"] = now.role }
                    if now.duty != was.duty { changes["duty"] = now.duty }
                    if now.model != was.model { changes["model"] = now.model.isEmpty ? NSNull() : now.model as Any }
                    if now.effort != was.effort { changes["effort"] = now.effort.isEmpty ? NSNull() : now.effort as Any }
                    if now.lock != was.lock { changes["lock"] = now.lock }
                    if now.lead != was.lead { changes["lead"] = now.lead }
                    if let readOnly = now.readOnly, readOnly != (was.readOnly ?? false) { changes["readOnly"] = readOnly }
                    ok = await model.setGroupMember(id, key: member.key, changes: changes)
                }
            } else if now.joined {
                var settings: [String: Any] = [:]
                if !now.role.isEmpty { settings["role"] = now.role }
                if !now.duty.isEmpty { settings["duty"] = now.duty }
                if !now.model.isEmpty { settings["model"] = now.model }
                if !now.effort.isEmpty { settings["effort"] = now.effort }
                if now.lock { settings["lock"] = true }
                if now.lead { settings["lead"] = true }
                if let readOnly = now.readOnly { settings["readOnly"] = readOnly }
                ok = await model.seatGroupAgent(id, agent: agent, sourceId: source, cwd: now.cwd, settings: settings)
                if ok { model.flash(L("正在启动 %@，启动后自动加入群", row.name)) }
            }
            if ok { back() }
        }
    }

    // MARK: 小零件

    private func caption(_ title: String, _ trailing: String?) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 8)
            if let trailing { Text(trailing).lineLimit(1) }
        }
        .font(.ui(.caption)).foregroundStyle(.secondary)
        .padding(.top, 16).padding(.bottom, 7)
    }

    private func option(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.ui(.footnote)).lineLimit(1)
                .padding(.horizontal, 12).frame(height: 32)
                .foregroundStyle(on ? Theme.claude : Color.primary.opacity(0.85))
                .background(on ? Theme.claude.opacity(0.1) : Theme.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(on ? Theme.claude.opacity(0.45) : Color.primary.opacity(0.07), lineWidth: 0.8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func toggle(_ title: String, _ detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn.animation(.klSnappy(duration: 0.3))) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.ui(.subheadline).weight(.medium))
                if !detail.isEmpty { Text(detail).font(.ui(.caption)).foregroundStyle(.secondary) }
            }
        }
        .tint(Theme.claude)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func field(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .textFieldStyle(.plain).font(.ui(.footnote))
            .padding(.horizontal, 12).frame(height: 38)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8))
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.ui(.caption)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
    }

    private func action(_ title: String, primary: Bool) -> some View {
        Text(title).font(.ui(.subheadline).weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity).frame(height: 44)
            .foregroundStyle(primary ? Color.white : Color.primary.opacity(0.85))
            .background(primary ? Theme.claude : Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
    }
}

// MARK: - 手机上从底部弹出的面板

/// 自己画的底部面板（不用系统的 sheet：它换高度没有动画）：高度跟着里面那一页的内容走、带动画，最高到屏幕的 84%，再多就滚；
/// 点外面、往下拖顶上那条都收起
struct GroupRosterSheet<Content: View>: KLView {
    /// 电脑上分屏里的窄列：从这一列的顶上落下来，只盖这一列
    var top = false
    let close: () -> Void
    let content: Content
    @State private var height: CGFloat = 320
    @State private var drag: CGFloat = 0

    init(top: Bool = false, close: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.top = top
        self.close = close
        self.content = content()
    }

    var klBody: some View {
        GeometryReader { geometry in
            ZStack(alignment: top ? .top : .bottom) {
                Color.black.opacity(top ? 0.14 : 0.3).ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: close)
                    .transition(.opacity)
                VStack(spacing: 0) {
                    Capsule().fill(Color.primary.opacity(top ? 0 : 0.2)).frame(width: 36, height: top ? 2 : 5)
                        .padding(.top, 8).padding(.bottom, 6)
                        .frame(maxWidth: .infinity).contentShape(Rectangle())
                        .gesture(DragGesture()
                            .onChanged { drag = max(0, $0.translation.height) }
                            .onEnded { value in
                                if value.translation.height > 90 { close() }
                                withAnimation(.klSnappy(duration: 0.25)) { drag = 0 }
                            })
                    ScrollView {
                        content
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .klOnGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
                                withAnimation(.klSnappy(duration: 0.3)) { height = new }
                            }
                    }
                    .klScrollBounceBehavior(.basedOnSize)
                    .frame(height: min(max(height, 120), geometry.size.height * (top ? 0.8 : 0.84)))
                }
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: top ? 16 : 22, style: .continuous).fill(Theme.groupPanel)
                        .padding(.bottom, top ? 0 : -40)
                        .ignoresSafeArea(edges: top ? [] : .bottom)
                        .shadow(color: .black.opacity(0.18), radius: 16, y: top ? 4 : -2)
                )
                .padding(top ? 8 : 0)
                .offset(y: drag)
                .transition(.move(edge: top ? .top : .bottom).combined(with: .opacity))
            }
        }
    }
}
