import SwiftUI

// 额度用完后的接续（电脑端 Sources/LimitResume.swift、desktop/kiteline/limit_resume.py）：
// 会话因为订阅额度用完停下时，对话页输入框上方一条：几点恢复后自动继续 / 取消 / 现在继续 / 交给另一家 agent 接着做。

extension AppModel {
    /// 连着的电脑会在额度恢复后自动继续、能移交给另一家 agent
    var supportsLimitResume: Bool { hostFeatures.contains("limitResume") }
    /// 连着的电脑能在群里「打断并纠偏」某位成员
    var supportsGroupSteer: Bool { hostFeatures.contains("groupSteer") }

    /// action：cancel 不自动继续 / schedule 到点自动继续 / now 现在就继续 / handoff 交给 agent
    func limitResume(_ key: String, action: String, agent: String? = nil, agentName: String? = nil) async {
        var body: [String: Any] = ["action": action]
        if let agent { body["agent"] = agent }
        do {
            if action == "handoff" {
                try await postRelay(key, path: "/api/limit-resume", body: body)
            } else {
                _ = try await api.postData("/api/limit-resume", ["key": key], body: body)
            }
            switch action {
            case "now": flash(L("已发送「继续」"))
            case "handoff": flash(L("已交给 %@，它会先读交接记录、检查项目现状再接着做", agentName ?? agent ?? ""))
            case "cancel": flash(L("已取消自动继续"))
            default: flash(L("额度恢复后会自动继续"))
            }
        } catch is CancellationError {
            return
        } catch {
            show(error)
        }
    }
}

/// 对话页输入框上方的额度条
struct LimitStrip: KLView {
    @EnvModel private var model
    @Environment(\.chatWidth) private var chatWidth
    let session: SessionInfo
    let resume: AutoResume

    /// 同一台电脑上能在后台开会话的别家 agent
    private var others: [GroupAgent] {
        model.groups.agents.filter { agent in
            agent.id != session.agent && agent.devices.contains { $0.sourceId == session.sourceId && $0.ok }
        }
    }

    var klBody: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: resume.state == "handoff" ? "arrow.triangle.branch" : "hourglass")
                .font(.app(size: 13, weight: .semibold)).foregroundStyle(Theme.claude)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("额度已用完")).fontWeight(.semibold).foregroundStyle(Theme.claude).lineLimit(1)
                Text(detail).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(chatWidth > 0 && chatWidth < 300 ? 2 : 1)
            }
            Spacer(minLength: 4)
            menu
        }
        .font(.ui(.footnote))
        .padding(.horizontal, 12).padding(.vertical, 7)
        .frame(minHeight: 34)
        .deckCard()
        .task { await model.groups.loadAgents(model.api) }
    }

    private var when: String {
        let date = Date(timeIntervalSince1970: (resume.at - 60_000) / 1000)   // at 是恢复后一分钟（自动发的时间），显示恢复时间，和对话里的提示一致
        return date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)
    }

    private var detail: String {
        switch resume.state {
        case "waiting": return L("%@ 恢复后自动继续", when)
        case "sent": return L("已自动发送「继续」")
        case "handoff": return L("已交给 %@ 接着做", Agents.info(resume.to).name)
        default: return L("%@ 恢复，到时不会自动继续", when)
        }
    }

    private var menu: some View {
        Menu {
            if resume.state == "waiting" {
                Button { act("cancel") } label: { Label(L("取消自动继续"), systemImage: "xmark.circle") }
            } else if resume.state == "off" {
                Button { act("schedule") } label: { Label(L("恢复后自动继续"), systemImage: "clock.arrow.circlepath") }
            }
            Button { act("now") } label: { Label(L("现在继续"), systemImage: "play") }
            if !others.isEmpty {
                Menu {
                    ForEach(others) { agent in
                        Button(agent.name) { act("handoff", agent: agent) }
                    }
                } label: { Label(L("交给其他 Agent 接着做"), systemImage: "arrow.triangle.branch") }
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.app(size: 17)).foregroundStyle(.secondary)
                .frame(width: 30, height: 30).contentShape(Rectangle())
        }
        #if os(macOS)
        .klMenuButtonStyle()
        .buttonStyle(.plain)
        #endif
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L("额度接续选项"))
    }

    private func act(_ action: String, agent: GroupAgent? = nil) {
        Task { await model.limitResume(session.key, action: action, agent: agent?.id, agentName: agent?.name) }
    }
}
