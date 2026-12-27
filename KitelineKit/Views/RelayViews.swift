import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// 换个 Agent 接力（电脑端 Sources/Relay.swift、desktop/kiteline/relay.py）：
// 会话停在出错上（额度用完、登录失效、接口出错……）时，对话里那条红色提示下面一个「换个 Agent 接力」，
// 选另一家 agent 后它在同一台电脑、同一个项目里接着做，对话接在这个会话里往下走；中间一行「以下由 某某 接着做」。

extension AppModel {
    /// 连着的电脑能换个 Agent 接力（/api/relay）
    var supportsRelay: Bool { hostFeatures.contains("relay") }

    /// 第一次请求只允许读取已有编号。缺少编号时由发起端确认，再原样带回主机给出的会话和目录。
    func postRelay(_ key: String, path: String = "/api/relay", body: [String: Any]) async throws {
        guard hostFeatures.contains("relayProject") else {
            throw APIError(message: L("请先更新电脑端，再使用接力"), status: 400)
        }
        var request = body
        request["projectConsent"] = [String: String]()
        let data = try await api.postData(path, ["key": key], body: request)
        let result = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let required = result?["projectRequired"] as? [String: String], let cwd = required["cwd"] else { return }
        hold(nil)
        guard await confirmRelayProject(cwd) else { throw CancellationError() }
        request["projectConsent"] = required
        let reply = try await api.postData(path, ["key": key], body: request)
        if (try JSONSerialization.jsonObject(with: reply) as? [String: Any])?["projectRequired"] != nil {
            throw APIError(message: L("会话或项目已变化，请重新接力"), status: 409)
        }
    }

    private func confirmRelayProject(_ cwd: String) async -> Bool {
        let title = L("允许创建项目标识并接力？")
        let message = L("接力需要在项目目录「%@」下创建 .kiteline 文件夹，并将项目唯一标识写入 .kiteline/project.json。取消后不会创建文件，也不会接力。", cwd)
        let accept = L("创建并接力")
        #if os(macOS)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: L("取消"))
        alert.addButton(withTitle: accept)
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow, window.attachedSheet == nil else { return false }
        return await withCheckedContinuation { continuation in
            alert.beginSheetModal(for: window) { continuation.resume(returning: $0 == .alertSecondButtonReturn) }
        }
        #else
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive && $0.windows.contains(where: { $0.isKeyWindow }) }),
              var presenter = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else { return false }
        while let next = presenter.presentedViewController { presenter = next }
        guard !presenter.isBeingDismissed, !(presenter is UIAlertController) else { return false }
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: L("取消"), style: .cancel) { _ in continuation.resume(returning: false) })
            alert.addAction(UIAlertAction(title: accept, style: .default) { _ in continuation.resume(returning: true) })
            presenter.present(alert, animated: true)
        }
        #endif
    }

    /// 发起接力；成功返回 true（电脑端整理交接记录、在那台电脑上启动，要几秒到几十秒）
    @discardableResult
    func relay(_ key: String, agent: String, agentName: String, sourceId: String? = nil) async -> Bool {
        var body: [String: Any] = ["agent": agent]
        if let sourceId { body["sourceId"] = sourceId }
        return await relayWork(key, L("正在交给 %@，整理交接记录并启动…", agentName)) {
            try await self.postRelay(key, body: body)
            return L("已交给 %@ 接着做，它会先读交接记录、检查项目现状", agentName)
        }
    }

    /// 接力、交接回、带着内容新开都要等电脑端几秒到几十秒：期间提示一直挂着（底部提示 + 会话页底部的「正在……」），
    /// 做完换成结果、出错显示原因；同一个会话上一次还没做完不让再点（12-20 反馈：点了没任何反应）
    private func relayWork(_ key: String, _ note: String, _ work: () async throws -> String) async -> Bool {
        if relayBusy[key] != nil {
            flash(L("上一次交接还在进行，请稍候"))
            return false
        }
        relayBusy[key] = note
        hold(note)
        defer { relayBusy[key] = nil }
        do {
            flash(try await work())
            return true
        } catch is CancellationError {
            hold(nil)
            return false
        } catch {
            show(error)
            return false
        }
    }

    /// 能交接回去的会话（电脑端支持才有）
    func relayBacks(_ key: String) -> [RelayInfo.Back] {
        guard hostFeatures.contains("relayBack"), let session = session(key), session.canReply else { return [] }
        return session.relay?.back ?? []
    }

    /// 交接回前面干过的会话：它自己接着做，中间那几段整理好带给它
    @discardableResult
    func relayBack(_ key: String, to: RelayInfo.Back) async -> Bool {
        await relayWork(key, L("正在交接回 %@，整理中间的内容…", to.label)) {
            try await self.postRelay(key, body: ["backTo": to.key])
            return L("已交接回 %@，它会先读中间的交接记录再接着做", to.label)
        }
    }

    var supportsFork: Bool { hostFeatures.contains("relayFork") }

    /// 带着内容另开会话能选的：各台电脑上能在后台开会话的 agent。别家 agent 排前面，再按同一台电脑、别的电脑
    func forkTargets(_ key: String) -> [RelayTarget] {
        let session = session(key)
        let mine = session?.sourceId ?? String(key.prefix { $0 != "#" })
        var out: [RelayTarget] = []
        for agent in groups.agents {
            for device in agent.devices where device.ok {
                out.append(RelayTarget(agent: agent.id, agentName: agent.name, sourceId: device.sourceId, deviceName: device.sourceId == mine ? nil : device.name))
            }
        }
        func rank(_ t: RelayTarget) -> Int { (t.deviceName == nil ? 0 : 2) + (t.deviceName == nil && t.agent == (session?.agent ?? "") ? 1 : 0) }
        return out.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// 带着这个会话的内容，给选的 agent 另开一个会话；原会话不动。新会话出现后自动打开
    @discardableResult
    func fork(_ key: String, to target: RelayTarget) async -> Bool {
        await relayWork(key, L("正在带着内容新开会话：%@…", target.label)) {
            let data = try await self.api.postData("/api/relay", ["key": key], body: ["fork": true, "agent": target.agent, "sourceId": target.sourceId])
            let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            if let cwd = reply["cwd"] as? String {
                self.awaitNewSession(sourceId: target.sourceId, cwd: cwd, expectId: reply["sessionId"] as? String)
            }
            return L("已新开会话，它会先读一遍内容，再等你安排")
        }
    }

    /// 接力的候选：各台电脑上能在后台开会话的 agent（同一台电脑上的同一家除外）。
    /// 同一台电脑的排前面；另一台电脑上的要能看到同一份项目文件（电脑端接力时再核对，找不到会说明）
    func relayCandidates(_ session: SessionInfo) -> [RelayTarget] {
        let canCross = hostFeatures.contains("relay2")
        // 前面干过的：选它就是交接回它自己的会话（之前的上下文都在），不另开新的
        let backs = relayBacks(session.key)
        var out = backs.map { RelayTarget(agent: $0.agent, agentName: L("交接回 %@", $0.label), sourceId: $0.sourceId, deviceName: nil, back: $0) }
        for agent in groups.agents {
            for device in agent.devices where device.ok {
                if backs.contains(where: { $0.agent == agent.id && $0.sourceId == device.sourceId }) { continue }
                let same = device.sourceId == session.sourceId
                if same && agent.id == session.agent { continue }
                if !same && !canCross { continue }
                out.append(RelayTarget(agent: agent.id, agentName: agent.name, sourceId: device.sourceId, deviceName: same ? nil : device.name))
            }
        }
        return out.sorted { ($0.back != nil ? -1 : $0.deviceName == nil ? 0 : 1, $0.deviceName ?? "") < ($1.back != nil ? -1 : $1.deviceName == nil ? 0 : 1, $1.deviceName ?? "") }
    }

    /// 这条错误提示下面要不要放「换个 Agent 接力」：会话正停在这条错误上（它是对话里最新的一条）、电脑端支持
    func relayOffer(_ key: String, item: ChatItem) -> SessionInfo? {
        guard item.level == "error", supportsRelay, connected, let session = session(key),
              session.error != nil, !session.isBusy, !session.isWaiting, session.canReply else { return nil }
        let newest = chat(key).items.values.filter { !$0.id.hasPrefix("o") }.max(by: ChatItem.ordered)
        return newest?.id == item.id ? session : nil
    }
}

/// 接力的一个候选：哪台电脑上的哪家 agent；deviceName 为 nil = 和原会话同一台
struct RelayTarget: Identifiable, Hashable {
    var agent: String
    var agentName: String
    var sourceId: String
    var deviceName: String?
    var back: RelayInfo.Back? = nil   // 交接回前面干过的那个会话
    var id: String { sourceId + "|" + agent + (back == nil ? "" : "|back") }
    var label: String { deviceName.map { "\(agentName) · \($0)" } ?? agentName }
}

/// 错误提示下面的「换个 Agent 接力」：点开选另一家 agent
struct RelayButton: KLView {
    @EnvModel private var model
    let session: SessionInfo
    /// 选了 agent、电脑端还在整理交接记录和启动：按钮换成转圈和「正在交给 某某…」，不能再点
    @State private var pending: RelayTarget?

    var klBody: some View {
        if let pending {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(pending.back.map { L("正在交接回 %@，整理中间的内容…", $0.label) } ?? L("正在交给 %@，整理交接记录并启动…", pending.label)).lineLimit(1)
            }
            .font(.ui(.caption)).klFontWeight(.semibold)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Theme.claude.opacity(0.06), in: Capsule())
            .fixedSize()
            .accessibilityElement(children: .combine)
        } else {
            menu
        }
    }

    private var menu: some View {
        let others = model.relayCandidates(session)
        return
        Menu {
            if others.isEmpty {
                Text(L("没有可接力的其他 Agent"))
            }
            ForEach(others) { target in
                Button { act(target) } label: {
                    Label(target.label, systemImage: target.back != nil ? "arrow.uturn.backward" : target.deviceName == nil ? "arrow.triangle.branch" : "desktopcomputer")
                }
            }
        } label: {
            Label(L("换个 Agent 接力"), systemImage: "arrow.triangle.branch")
                .font(.ui(.caption)).klFontWeight(.semibold)
                .foregroundStyle(Theme.claude)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Theme.claude.opacity(0.10), in: Capsule())
                .contentShape(Capsule())
        }
        #if os(macOS)
        .klMenuButtonStyle()
        .buttonStyle(.plain)
        #endif
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L("换个 Agent 接力"))
        .task { await model.groups.loadAgents(model.api) }
    }

    private func act(_ target: RelayTarget) {
        pending = target
        Task {
            let ok = if let back = target.back { await model.relayBack(session.key, to: back) } else { await model.relay(session.key, agent: target.agent, agentName: target.label,
                                       sourceId: target.deviceName == nil ? nil : target.sourceId) }
            if ok {
                // 成功后接手的会话出现在列表里、错误提示不再是最新的一条，这个按钮自己就没了；万一迟迟没变，过一会儿恢复成按钮
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
            pending = nil
        }
    }
}

/// 会话页底部、输入栏上面：正在接力 / 交接回 / 带着内容新开时一直挂着的「（转圈）正在……」
struct RelayBusyPill: KLView {
    let text: String

    var klBody: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(text).lineLimit(1)
        }
        .font(.ui(.caption)).klFontWeight(.semibold)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Theme.claude.opacity(0.08), in: Capsule())
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

/// 带着内容新开会话：选哪台电脑上的哪家 agent
struct ForkSheet: KLView {
    @EnvModel private var model
    let key: String
    var onDone: () -> Void = {}
    @State private var pending: RelayTarget?

    var klBody: some View {
        FitSheet(title: L("带着内容新开会话")) {
            VStack(alignment: .leading, spacing: 12) {
                Text(L("把这个会话的内容整理好交给新会话：改过的文件、任务清单、目录现状和对话。原会话保持不变，新会话先读一遍，再等你安排。"))
                    .font(.ui(.footnote)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let pending {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L("正在带着内容新开会话：%@…", pending.label)).font(.ui(.subheadline))
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 18)
                } else {
                    let targets = model.forkTargets(key)
                    if targets.isEmpty {
                        Text(L("没有可用的 Agent")).font(.ui(.subheadline)).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 18)
                    } else {
                        MenuGroup {
                            ForEach(targets) { target in
                                MenuRow(symbol: target.deviceName == nil ? "plus.bubble" : "desktopcomputer", title: target.label, chevron: true) { act(target) }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .task { await model.groups.loadAgents(model.api) }
    }

    private func act(_ target: RelayTarget) {
        pending = target
        Task {
            let ok = await model.fork(key, to: target)
            pending = nil
            if ok { onDone() }
        }
    }
}

#if KITELINE_MAC
/// Mac 侧栏右键菜单用的（菜单在主程序里，见 MainWindow 的 SessionMenu）
extension KitelineKit {
    public struct RelayChoice: Identifiable { public let id: String; public let label: String }

    public static func relayBacks(_ key: String) -> [RelayChoice] {
        (model?.relayBacks(key) ?? []).map { RelayChoice(id: $0.key, label: $0.label) }
    }
    public static func relayBack(_ key: String, to id: String) {
        guard let model, let back = model.relayBacks(key).first(where: { $0.key == id }) else { return }
        Task { await model.relayBack(key, to: back) }
    }
    public static func forkChoices(_ key: String) -> [RelayChoice] {
        guard let model, model.supportsFork else { return [] }
        if model.groups.agents.isEmpty { Task { await model.groups.loadAgents(model.api) } }
        return model.forkTargets(key).map { RelayChoice(id: $0.id, label: $0.label) }
    }
    public static func fork(_ key: String, to id: String) {
        guard let model, let target = model.forkTargets(key).first(where: { $0.id == id }) else { return }
        Task { await model.fork(key, to: target) }
    }
}
#endif

/// 对话里接力的分隔行：两边细线、中间「（标志）以下由 某某 接着做」，轻点看发给它的交接提示
struct RelayDivider: KLView {
    let item: ChatItem
    let mark: RelayMark
    @State private var showPrompt = false

    var klBody: some View {
        HStack(spacing: 8) {
            VStack { Divider() }
            HStack(spacing: 5) {
                AgentGlyph(mark.agent, size: 13)
                Text(L("以下由 %@ 接着做", mark.name ?? Agents.info(mark.agent).name)).lineLimit(1)
                if !(mark.prompt ?? "").isEmpty { Image(systemName: "chevron.right").imageScale(.small) }
            }
            .font(.ui(.caption))
            .foregroundStyle(.secondary)
            .fixedSize()
            VStack { Divider() }
        }
        .padding(.horizontal, 40).padding(.vertical, 12)
        .contentShape(Rectangle())
        .onTapGesture { guard TouchTravel.isTap else { return }; if !(mark.prompt ?? "").isEmpty { showPrompt = true } }
        .sheetPanel(isPresented: $showPrompt) {
            FitSheet(title: L("交接记录"), background: Theme.card) { MonoBlock(text: mark.prompt ?? "") }
        }
        .accessibilityElement(children: .combine)
    }
}
