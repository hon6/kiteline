import SwiftUI

// 群任务板（12-02 第二期，iPhone / iPad / Mac 共用）：群聊页标题下一条进度、计划卡片、拉人卡片、任务板面板。
// 数据在电脑上（Sources/Groups.swift 末尾、desktop/kiteline/group_board.py），这里只显示和点按钮：
//   计划卡片「确认派发 / 提意见」→ /api/groups/plan；任务「标为完成 / 重新打开 / 取消」→ /api/groups/task；
//   「计划先给我确认」→ /api/groups/board；拉人卡片「允许 / 不同意」→ /api/groups/invite。

/// 任务状态的说法、颜色（少颜色：完成绿、进行中和待验收用主题色、受阻红，其余灰）
enum GroupTaskLook {
    static func label(_ state: String) -> String {
        switch state {
        case "doing": return L("进行中")
        case "review": return L("待验收")
        case "done": return L("已完成")
        case "blocked": return L("受阻")
        case "dropped": return L("已取消")
        default: return L("待派发")
        }
    }

    static func color(_ state: String) -> Color {
        switch state {
        case "done": return Theme.added
        case "doing", "review": return Theme.claude
        case "blocked": return Theme.removed
        default: return Color.secondary
        }
    }
}

/// 任务前面的小圆：待派发虚线、进行中半满、待验收实心、完成打勾、受阻感叹号、取消划线
struct GroupTaskMark: KLView {
    let state: String
    var size: CGFloat = 18

    var klBody: some View {
        let color = GroupTaskLook.color(state)
        ZStack {
            switch state {
            case "done":
                Circle().fill(color)
                Image(systemName: "checkmark").font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(.white)
            case "review":
                Circle().fill(color)
            case "blocked":
                Circle().fill(color)
                Image(systemName: "exclamationmark").font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(.white)
            case "doing":
                Circle().strokeBorder(color, lineWidth: 1.6)
                Circle().trim(from: 0, to: 0.5).fill(color).rotationEffect(.degrees(-90)).padding(3)
            case "dropped":
                Circle().strokeBorder(Color.secondary.opacity(0.5), lineWidth: 1.4)
                Rectangle().fill(Color.secondary.opacity(0.6)).frame(width: size * 0.5, height: 1.4)
            default:
                Circle().strokeBorder(Color.secondary.opacity(0.7), style: StrokeStyle(lineWidth: 1.4, dash: [2.5, 2]))
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(GroupTaskLook.label(state))
    }
}

/// 进度条：完成（绿）+ 待验收（主题色），其余是底色
struct GroupBoardBar: KLView {
    let group: GroupInfo

    var klBody: some View {
        let total = max(group.boardTotal, 1)
        let done = CGFloat(group.boardDone) / CGFloat(total)
        let review = CGFloat(group.tasks.filter { $0.state == "review" }.count) / CGFloat(total)
        GeometryReader { geometry in
            HStack(spacing: 0) {
                Rectangle().fill(Theme.added).frame(width: geometry.size.width * done)
                Rectangle().fill(Theme.claude).frame(width: geometry.size.width * review)
                Spacer(minLength: 0)
            }
            .background(Color.primary.opacity(0.08))
            .clipShape(Capsule())
        }
        .frame(height: 6)
        .animation(.klSnappy(duration: 0.3), value: done + review)
    }
}

/// 群聊页标题下那一条：计划待确认 / 「2/5」+ 进度条 + 待验收、受阻几项。轻点打开任务板
struct GroupBoardStrip: KLView {
    let group: GroupInfo
    let open: () -> Void

    static func shows(_ group: GroupInfo) -> Bool { !group.tasks.isEmpty || group.planState == "pending" }

    var klBody: some View {
        let review = group.tasks.filter { $0.state == "review" }.count
        let blocked = group.tasks.filter { $0.state == "blocked" }.count
        let extra = [review > 0 ? L("%lld 项待验收", count: review) : nil, blocked > 0 ? L("%lld 项受阻", count: blocked) : nil].compactMap { $0 }
        Button(action: open) {
            HStack(spacing: 10) {
                Image(systemName: "checklist").font(.ui(.subheadline)).foregroundStyle(.secondary)
                if group.planState == "pending" {
                    Text("计划待确认").font(.ui(.subheadline).weight(.semibold))
                    Text(L("%lld 项任务", count: group.tasks.filter { $0.state == "todo" }.count)).font(.ui(.caption)).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                } else {
                    Text("\(group.boardDone)/\(group.boardTotal)").font(.ui(.subheadline).weight(.semibold).monospacedDigit())
                    GroupBoardBar(group: group).frame(maxWidth: .infinity)
                    if !extra.isEmpty {
                        Text(extra.joined(separator: L(" · "))).font(.ui(.caption)).foregroundStyle(blocked > 0 ? Theme.removed : Color.secondary)
                            .lineLimit(1).fixedSize()
                    }
                }
                Image(systemName: "chevron.right").font(.ui(.caption).weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12).frame(height: 40)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12).padding(.bottom, 6)
        .background(Theme.groupBackground)
        .accessibilityLabel(L("任务板"))
    }
}

// MARK: - 任务板面板

struct GroupBoardPanel: KLView {
    @EnvModel private var model
    let id: String
    /// 手机底部弹出的面板里自己带标题；电脑、iPad 右边那一栏的标题在外面
    var showsTitle = true
    @State private var tab = 0

    var klBody: some View {
        if let group = model.groups.group(id) {
            content(group)
        }
    }

    private func content(_ group: GroupInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if showsTitle {
                HStack(alignment: .firstTextBaseline) {
                    Text("任务板").font(.ui(.headline))
                    Spacer()
                    if group.boardTotal > 0 {
                        Text(L("%lld/%lld 完成", group.boardDone, group.boardTotal)).font(.ui(.caption).monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            if group.boardTotal > 0 { GroupBoardBar(group: group) }
            segments(group)
            if tab == 0 {
                if group.tasks.isEmpty {
                    empty(group.lead == nil ? L("先在群成员里指定一位负责人：它会把要做的事拆成任务、按依赖派给成员并验收。")
                          : L("负责人还没有拆任务。它拆好后会把计划发到群里，等你确认后再派发。"))
                } else {
                    ForEach(group.tasks) { task in row(task, in: group) }
                }
            } else if group.agreements.isEmpty {
                empty(L("负责人记下的接口、目录、规范等约定会列在这里，派任务时一并发给成员。"))
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(group.agreements.enumerated()), id: \.element.id) { index, agreement in
                        if index > 0 { Divider().opacity(0.6) }
                        Text(agreement.text).font(.ui(.subheadline)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                    }
                }
                .padding(.horizontal, 12)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            Toggle(isOn: Binding(get: { group.confirmPlan }, set: { model.setConfirmPlan(id, $0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("计划先给我确认").font(.ui(.subheadline).weight(.medium))
                    Text("负责人提交的计划经你确认后才派发；关掉后负责人加了任务就直接派发。").font(.ui(.caption)).foregroundStyle(.secondary)
                }
            }
            .tint(Theme.claude)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.top, 4)
        }
        .padding(.horizontal, 14).padding(.bottom, 14).padding(.top, showsTitle ? 4 : 8)
    }

    private func segments(_ group: GroupInfo) -> some View {
        HStack(spacing: 2) {
            ForEach([(0, L("任务 %lld", count: group.tasks.count)), (1, L("约定 %lld", count: group.agreements.count))], id: \.0) { index, title in
                Button { withAnimation(.klSnappy(duration: 0.2)) { tab = index } } label: {
                    Text(title).font(.ui(.footnote).weight(tab == index ? .semibold : .regular))
                        .foregroundStyle(tab == index ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity).frame(height: 28)
                        .background(tab == index ? Theme.card : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(.ui(.footnote)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .background(Theme.card.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func row(_ task: GroupTask, in group: GroupInfo) -> some View {
        let owner = task.owner.flatMap { group.member($0) }.map { group.label($0, title: model.title(of: $0)) } ?? L("未指派")
        let waiting = task.after.filter { dep in group.task(dep).map { !$0.finished } ?? false }
        var meta = [task.id, owner]
        if task.state == "todo", !waiting.isEmpty { meta.append(L("等 %@", waiting.joined(separator: L("、")))) } else { meta.append(GroupTaskLook.label(task.state)) }
        return HStack(alignment: .top, spacing: 10) {
            GroupTaskMark(state: task.state).padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(task.title).font(.ui(.subheadline).weight(.semibold))
                    .strikethrough(task.state == "dropped", color: .secondary)
                    .foregroundStyle(task.state == "dropped" ? Color.secondary : Color.primary)
                Text(meta.joined(separator: " · ")).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
                if let detail = task.detail, !detail.isEmpty, !task.finished {
                    Text(detail).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(2)
                }
                if let note = task.note, !note.isEmpty, ["review", "blocked", "done"].contains(task.state) {
                    Text(note).font(.ui(.caption)).lineLimit(4).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .foregroundStyle(task.state == "blocked" ? Theme.removed : Color.primary.opacity(0.85))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 9).padding(.vertical, 6)
                        .background((task.state == "blocked" ? Theme.removed.opacity(0.1) : Color.primary.opacity(0.05)),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .padding(.top, 3)
                }
            }
            Spacer(minLength: 0)
            Menu { actions(task) } label: {
                Image(systemName: "ellipsis").font(.ui(.footnote).weight(.semibold)).foregroundStyle(.secondary)
                    .frame(width: 26, height: 22).contentShape(Rectangle())
            }
            .menuIndicator(.hidden)
            .klMenuButtonStyle()
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel(L("任务操作"))
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contextMenu { actions(task) }
    }

    @ViewBuilder
    private func actions(_ task: GroupTask) -> some View {
        if task.state != "done" && task.state != "dropped" {
            Button { act(task, "done") } label: { Label(L("标为完成"), systemImage: "checkmark.circle") }
        }
        if ["done", "dropped", "blocked", "review"].contains(task.state) {
            Button { act(task, "reopen") } label: { Label(L("重新打开"), systemImage: "arrow.uturn.backward.circle") }
        }
        if task.state != "dropped" && task.state != "done" {
            Button(role: .destructive) { act(task, "drop") } label: { Label(L("取消任务"), systemImage: "xmark.circle") }
        }
    }

    private func act(_ task: GroupTask, _ action: String) {
        Haptics.tap()
        Task { await model.groupTask(id, task: task.id, action: action) }
    }
}

// MARK: - 群里的卡片

/// 负责人提交的计划：任务一行一项（谁做、等哪几项）；还在等你确认的那张带「提意见 / 确认派发」
struct GroupPlanCard: KLView {
    @EnvModel private var model
    let group: GroupInfo
    let message: GroupMessage
    /// 群里最新的那张计划卡片、而且计划还在等确认：才带按钮
    let active: Bool
    @State private var commenting = false
    @State private var busy = false

    var klBody: some View {
        let tasks = group.tasks.filter { $0.state != "dropped" }
        // 不是最新那张、或已经处理过：右上角写处理结果，正文只写几项任务
        let status = active ? L("等你确认") : (group.planState == "approved" ? L("已确认") : group.planState == "revise" ? L("已提意见") : L("已更新"))
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "checklist").foregroundStyle(Theme.groupTint)
                Text("负责人提交了计划").font(.ui(.subheadline).weight(.semibold))
                Spacer(minLength: 4)
                Text(status).font(.ui(.caption)).foregroundStyle(active ? Theme.claude : Color.secondary)
            }
            if active, let note = group.planNote, !note.isEmpty {
                Text(note).font(.ui(.footnote)).foregroundStyle(.secondary)
            }
            if active {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(tasks.prefix(8))) { task in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(task.id).font(.ui(.caption).monospacedDigit()).foregroundStyle(.secondary).frame(minWidth: 22, alignment: .leading)
                            Text(task.title).font(.ui(.footnote))
                            Text(meta(task)).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    if tasks.count > 8 {
                        Text(L("还有 %lld 项，在任务板里查看", count: tasks.count - 8)).font(.ui(.caption)).foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 8) {
                    Button { commenting = true } label: { pill(L("提意见"), primary: false) }.buttonStyle(.plain)
                    Button {
                        busy = true
                        Task { await model.answerPlan(group.id, approve: true); busy = false }
                    } label: { pill(L("确认派发"), primary: true) }
                    .buttonStyle(.plain)
                    .disabled(busy)
                }
                .padding(.top, 2)
            } else {
                Text(L("共 %lld 项任务，在任务板里查看进度", count: Int(message.args.first ?? "") ?? tasks.count)).font(.ui(.caption)).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: 460, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(active ? Theme.groupTint.opacity(0.5) : Color.primary.opacity(0.06), lineWidth: active ? 1 : 0.6))
        .frame(maxWidth: .infinity)
        .sheetPanel(isPresented: $commenting) { GroupPlanNoteSheet(id: group.id).environment(\.appModelSlot, model) }
    }

    private func meta(_ task: GroupTask) -> String {
        let owner = task.owner.flatMap { group.member($0) }.map { group.label($0, title: model.title(of: $0)) } ?? L("未指派")
        return task.after.isEmpty ? owner : owner + L(" · 等 %@", task.after.joined(separator: L("、")))
    }

    private func pill(_ title: String, primary: Bool) -> some View {
        Text(title).font(.ui(.footnote).weight(.semibold))
            .frame(maxWidth: .infinity).frame(height: 34)
            .foregroundStyle(primary ? Color.white : Color.primary.opacity(0.85))
            .background(primary ? Theme.claude.opacity(busy ? 0.5 : 1) : Color.primary.opacity(0.06), in: Capsule())
            .contentShape(Capsule())
    }
}

/// 负责人想拉新 agent 进群：每次都要你允许
struct GroupInviteCard: KLView {
    @EnvModel private var model
    let group: GroupInfo
    let message: GroupMessage
    @State private var busy = false

    var klBody: some View {
        let invite = group.invites.first { $0.id == message.invite }
        if let invite {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "person.badge.plus").foregroundStyle(Theme.groupTint)
                    Text("负责人想拉新成员").font(.ui(.subheadline).weight(.semibold))
                }
                Text(message.args.first ?? message.text).font(.ui(.footnote))
                if let why = invite.why, !why.isEmpty { Text(why).font(.ui(.caption)).foregroundStyle(.secondary) }
                HStack(spacing: 8) {
                    Button { answer(invite, false) } label: { pill(L("不同意"), primary: false) }.buttonStyle(.plain)
                    Button { answer(invite, true) } label: { pill(L("允许"), primary: true) }.buttonStyle(.plain)
                }
                .disabled(busy)
                .padding(.top, 2)
            }
            .padding(12)
            .frame(maxWidth: 460, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.groupTint.opacity(0.5), lineWidth: 1))
            .frame(maxWidth: .infinity)
        } else {
            // 处理过了：只剩一行提示（允许 / 不同意另有一行）
            Text(message.eventText).font(.ui(.caption)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Color.primary.opacity(0.05), in: Capsule())
                .frame(maxWidth: .infinity)
        }
    }

    private func answer(_ invite: GroupInvite, _ allow: Bool) {
        busy = true
        Task {
            await model.answerInvite(group.id, invite: invite.id, allow: allow)
            busy = false
        }
    }

    private func pill(_ title: String, primary: Bool) -> some View {
        Text(title).font(.ui(.footnote).weight(.semibold))
            .frame(maxWidth: .infinity).frame(height: 34)
            .foregroundStyle(primary ? Color.white : Color.primary.opacity(0.85))
            .background(primary ? Theme.claude.opacity(busy ? 0.5 : 1) : Color.primary.opacity(0.06), in: Capsule())
            .contentShape(Capsule())
    }
}

/// 对计划提意见：作为你的话只发给负责人，它改好后重新提交
struct GroupPlanNoteSheet: KLView {
    @EnvModel private var model
    @PanelDismiss private var dismiss
    let id: String
    @State private var note = ""
    @State private var sending = false

    var klBody: some View {
        FitSheet(title: L("对计划提意见"), cancel: true) {
            VStack(alignment: .leading, spacing: 12) {
                TextEditor(text: $note)
                    .font(.ui(.body))
                    .klScrollContentBackground(.hidden)
                    .frame(height: 120)
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text("意见只发给负责人，它改好后会重新提交计划。").font(.ui(.caption)).foregroundStyle(.secondary)
                Button(action: send) {
                    Text("发送").font(.ui(.body).weight(.semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 46)
                        .background(Theme.claude.opacity(blank || sending ? 0.4 : 1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(PressableStyle())
                .disabled(blank || sending)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var blank: Bool { note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func send() {
        guard !blank else { return }
        sending = true
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            if await model.answerPlan(id, approve: false, note: text) { dismiss() }
            sending = false
        }
    }
}

// MARK: - 输入「@」点名成员

/// 群输入框里打「@」：输入栏上方浮出一排成员（负责人、角色），选了把「@xx」补全、把它加进收件人（同 QQ / 微信群）。
/// iPhone / iPad（Composer）和 Mac（MacComposer）共用；Windows / Linux 客户端见 desktop/client/Views/GroupBoard.cs 的 GroupMention
enum GroupMention {
    /// 「@」后面正在打的字（还没打空格、最多 12 个字）；末尾不是在点名就 nil。@ 前面要是开头或空白，别把邮箱里的 @ 当成点名
    static func query(_ text: String) -> String? {
        guard let at = text.lastIndex(where: { $0 == "@" || $0 == "＠" }) else { return nil }
        let rest = text[text.index(after: at)...]
        if rest.count > 12 || rest.contains(where: \.isWhitespace) { return nil }
        if at != text.startIndex, !text[text.index(before: at)].isWhitespace { return nil }
        return String(rest)
    }

    /// 把末尾正在打的「@xx」换成「@名字 」
    static func apply(_ text: String, name: String) -> String {
        guard let at = text.lastIndex(where: { $0 == "@" || $0 == "＠" }) else { return text + "@" + name + " " }
        return String(text[..<at]) + "@" + name + " "
    }
}

struct GroupMentionList: KLView {
    @EnvModel private var model
    let target: ComposeGroup
    let query: String
    /// 选好以后输入框里该换成的字
    let done: (String) -> Void
    let text: String

    var klBody: some View {
        if let group = model.groups.group(target.id) {
            let q = query.lowercased()
            let rows = group.members.filter { member in
                q.isEmpty || [group.label(member, title: model.title(of: member)), model.title(of: member), member.role ?? ""]
                    .contains { $0.lowercased().contains(q) }
            }
            let everyone = L("所有人")
            let showsAll = q.isEmpty || everyone.contains(q)
            if !rows.isEmpty || showsAll {
                KiteHScroll {
                    HStack(spacing: 8) {
                        if showsAll {
                            chip(nil, everyone) {
                                target.recipients.wrappedValue = [ComposeGroup.everyone]
                                done(GroupMention.apply(text, name: everyone))
                            }
                        }
                        ForEach(rows) { member in
                            let name = group.label(member, title: model.title(of: member))
                            chip(member, name) {
                                var picked = target.recipients.wrappedValue
                                picked.remove(ComposeGroup.everyone)
                                picked.insert(member.key)
                                target.recipients.wrappedValue = picked
                                done(GroupMention.apply(text, name: name))
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                }
                .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)
                .accessibilityLabel(L("选择要 @ 的成员"))
            }
        }
    }

    private func chip(_ member: GroupMember?, _ name: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 6) {
                if let member {
                    GroupAgentFace(agent: member.agent ?? "claude-code", key: member.key, size: 20)
                } else {
                    Image(systemName: "person.2.fill").font(.ui(.caption)).foregroundStyle(.secondary).frame(width: 20, height: 20)
                }
                Text(name).font(.ui(.subheadline)).lineLimit(1)
            }
            .padding(.leading, 6).padding(.trailing, 12).padding(.vertical, 5)
            .pageGlass(in: Capsule())
        }
        .buttonStyle(.steady(.plain))
        .accessibilityLabel(L("@ %@", name))
    }
}
