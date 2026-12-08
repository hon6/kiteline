import SwiftUI

#if !KITELINE_MAC   // 只在手机上用；Mac 上的入口在来源页（AddSourceWizard）

/// 绑定电脑后的「添加 Agent」引导（12-05 反馈：绑定成功后发现电脑里一个 agent 都没有，就提醒可以一键添加，
/// Claude Code、Codex、国内的都能选，选完帮他装好）。真正的安装面板是 AgentSetupPanel（AgentSetup.swift）。
@MainActor
enum AgentWelcome {
    /// 这台电脑上能装 Agent、但一个都没装：返回要装到哪个来源（电脑本机优先）；老电脑端不认 agent-setup、离线、已装过的都返回 nil
    static func missing(_ model: AppModel) async -> String? {
        let sources = model.sources.filter { $0.online && ($0.kind ?? "local") != "kiteline" }
        let ordered = sources.filter { ($0.kind ?? "local") == "local" } + sources.filter { ($0.kind ?? "local") != "local" }
        var first: String?
        for source in ordered.isEmpty ? [nil] : ordered.map(\.id) as [String?] {
            guard let reply = try? await model.api.get("/api/agent-setup", source.map { ["source": $0] } ?? [:]),
                  let agents = reply["agents"] as? [[String: Any]], !agents.isEmpty else { continue }
            if agents.contains(where: { ($0["installed"] as? Bool) == true }) { return nil }
            if first == nil { first = source ?? "local" }
        }
        return first
    }
}

struct AgentWelcomeTarget: Identifiable { let id: String }

/// 弹窗：说明一句 + 安装面板（选 Agent → 终端里装 → 引导登录）
struct AgentWelcomeSheet: KLView {
    let source: String
    @Environment(\.dismiss) private var dismiss

    var klBody: some View {
        KLNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // 标题只在导航栏一处（同「设置 → 连接」打开的安装面板），这里一段说明，字号同面板里的说明
                    Text("Kiteline 没有在这台电脑上找到 Agent。选择一个，Kiteline 会在电脑上按官方推荐方式一键安装，并引导完成登录；也可以稍后在「我 → 电脑 → Agent」中添加。")
                        .font(.ui(.footnote)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    AgentSetupPanel(initialSource: source, close: { dismiss() })
                }
                .padding(DialogMetric.pad)
            }
            .navigationTitle("添加 Agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("稍后") { dismiss() }.panelToolbarButton() } }
        }
    }
}

/// 设备详情里的「安装 Agent」入口：轻点打开同一个安装面板，直接选中这台设备
struct AgentInstallRow: KLView {
    let sourceId: String
    let hasAgents: Bool
    @State private var open = false

    var klBody: some View {
        SheetSection(footer: L("可安装的 Agent 及已安装的情况都在这里查看；安装在这台设备的终端中进行，登录也在其中完成。")) {
            Button { open = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "plus.circle").foregroundStyle(Theme.claude).frame(width: 20)
                    Text(hasAgents ? "安装更多 Agent" : "一键安装 Agent").foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.ui(.caption).weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .sheet(isPresented: $open) { AgentSetupSheet(source: sourceId) }
    }
}

/// 从设备详情、设置「电脑」打开的安装面板
struct AgentSetupSheet: KLView {
    let source: String
    @Environment(\.dismiss) private var dismiss

    var klBody: some View {
        KLNavigationStack {
            ScrollView {
                AgentSetupPanel(initialSource: source, close: { dismiss() })
                    .padding(DialogMetric.pad)
            }
            .navigationTitle("Agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() }.panelToolbarButton() } }
        }
    }
}
#endif
