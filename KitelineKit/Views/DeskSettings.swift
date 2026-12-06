import SwiftUI

// 工单窗口的「客服设置」页签（设计稿「电脑 · 客服设置」）：接入渠道、客服用哪个 agent、知识库与口径、权限（锁定）、
// 数据查询（只读）、工作时间、接待话术、自动指派、推送。密钥只经 /api/desk/config 交给电脑保存（只在那台电脑上），
// 读回来只知道「存过没有」（secretsSet），不回传明文。

struct DeskChannelConfig: Codable, Hashable, Identifiable {
    var id = ""
    var kind = "wecom"
    var name = ""
    var botId: String?
    var appId: String?
    /// 飞书 / Lark：https://open.feishu.cn（默认）或 https://open.larksuite.com
    var domain: String?
    /// 企业微信长连接地址（测试时指向模拟服务；界面上不显示，保存时原样带回）
    var endpoint: String?
    var enabled: Bool? = true
    /// 这个机器人服务的项目（可多选）：工单带上项目、按项目指派；多个时客服先问清是哪个项目
    var projects: [DeskProjectRef]?
}

/// 渠道绑的一个项目：哪台电脑（sourceId，同 /api/projects）、哪个文件夹
struct DeskProjectRef: Codable, Hashable {
    var name = ""
    var cwd = ""
    var sourceId: String?
    var machine: String?
}

struct DeskQueryConfig: Codable, Hashable {
    var name = ""
    var desc: String? = ""
    /// http（GET，URL 里写 {参数}）/ command（参数各占一个，不经 shell）
    var kind: String? = "http"
    var url: String? = ""
    var argv: [String]? = []
    var params: [String]? = []
}

struct DeskRuleConfig: Codable, Hashable {
    var kind: String? = ""
    var platform: String? = ""
    /// 哪台电脑（来源名字；空 = 本机）
    var machine: String? = ""
    var cwd: String? = ""
    var agent: String? = "claude-code"
}

struct DeskAgentConfig: Codable, Hashable {
    var kind: String? = "claude"
    var model: String? = ""
}

struct DeskPushConfig: Codable, Hashable {
    var review = true
    var attention = true
    var handoff = true
    var blocked = true
}

/// 整份设置（同 watcher 的 DESK_DEFAULT_CONFIG；读回来缺的项用这里的默认值）
struct DeskConfig: Codable, Hashable {
    var enabled = false
    var brand = ""
    var channels: [DeskChannelConfig] = []
    var agent = DeskAgentConfig()
    var kbDir = ""
    var rules = ""
    var welcome = ""
    var restReply = ""
    var fallback = ""
    var doneText = ""
    var doneUpdateHint = true
    var updateHint = ""
    var hours = DeskHours()
    var queries: [DeskQueryConfig] = []
    var assign: [DeskRuleConfig] = []
    var push = DeskPushConfig()
    var bannedWords: [String] = []
    var maxParallel = 3

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.fields()
        enabled = c.truthy("enabled")
        brand = c.text("brand") ?? ""
        channels = c.list("channels")
        agent = c.one("agent") ?? DeskAgentConfig()
        kbDir = c.text("kbDir") ?? ""
        rules = c.text("rules") ?? ""
        welcome = c.text("welcome") ?? ""
        restReply = c.text("restReply") ?? ""
        fallback = c.text("fallback") ?? ""
        doneText = c.text("doneText") ?? ""
        doneUpdateHint = (c.one("doneUpdateHint") as Bool?) ?? true
        updateHint = c.text("updateHint") ?? ""
        hours = c.one("hours") ?? DeskHours()
        queries = c.list("queries")
        assign = c.list("assign")
        push = c.one("push") ?? DeskPushConfig()
        bannedWords = c.list("bannedWords")
        maxParallel = max(1, c.int("maxParallel") == 0 ? 3 : c.int("maxParallel"))
    }
}

/// 工单时区的选项：常用的几个；显示「北京时间 UTC+8」
enum DeskZones {
    static let common = ["Asia/Shanghai", "Asia/Hong_Kong", "Asia/Taipei", "Asia/Tokyo", "Asia/Singapore", "Asia/Dubai",
                         "Europe/London", "Europe/Berlin", "America/New_York", "America/Chicago", "America/Los_Angeles", "Australia/Sydney", "UTC"]
    /// 每次现取（切换语言后跟着变）
    static var names: [String: String] {
        ["Asia/Shanghai": L("北京时间"), "Asia/Hong_Kong": L("香港"), "Asia/Taipei": L("台北"), "Asia/Tokyo": L("东京"),
         "Asia/Singapore": L("新加坡"), "Asia/Dubai": L("迪拜"), "Europe/London": L("伦敦"), "Europe/Berlin": L("柏林"),
         "America/New_York": L("纽约"), "America/Chicago": L("芝加哥"), "America/Los_Angeles": L("洛杉矶"), "Australia/Sydney": L("悉尼"), "UTC": "UTC"]
    }

    static func label(_ id: String) -> String {
        let seconds = TimeZone(identifier: id)?.secondsFromGMT() ?? 0
        let hours = seconds / 3600, minutes = abs(seconds / 60 % 60)
        let offset = "UTC" + (seconds >= 0 ? "+" : "-") + "\(abs(hours))" + (minutes > 0 ? String(format: ":%02d", minutes) : "")
        let name = names[id] ?? id
        return name == "UTC" ? name : name + " " + offset
    }
}

/// 能做值守的一台电脑（/api/desk/hosts）
struct DeskHostChoice: Identifiable {
    let id: String          // 空 = 电脑端自己
    let sourceId: String    // 来源本身的 id（按它在 /api/groups/agents 里找这台能用的模型）
    let name: String
    let online: Bool
    let current: Bool

    init(_ raw: [String: Any]) {
        id = raw["id"] as? String ?? ""
        sourceId = raw["sourceId"] as? String ?? ""
        name = L(raw["name"] as? String ?? "")
        online = raw["online"] as? Bool ?? false
        current = raw["current"] as? Bool ?? false
    }

    var label: String { online ? name : name + L("（不在线）") }
}

/// 下拉选择的显示：当前值 + 上下箭头（同「模型」那一行）
struct DeskPickLabel: View {
    let text: String
    var body: some View {
        HStack(spacing: 6) {
            Text(text).foregroundStyle(.secondary)
            Image(systemName: "chevron.up.chevron.down").font(.ui(.caption)).foregroundStyle(.secondary)
        }
    }
}

struct DeskSettingsView: KLView {
    @EnvModel private var model
    @State private var config = DeskConfig()
    @State private var saved = DeskConfig()
    @State private var secretsSet: [String: Bool] = [:]
    /// 这次填的密钥：渠道 id（新渠道是 new-xxx）→ 密钥
    @State private var secrets: [String: String] = [:]
    /// 数据查询的请求头（存在电脑上）：查询名 → 「Header: 值」
    @State private var querySecrets: [String: String] = [:]
    @State private var loaded = false
    @State private var error: String?
    @State private var saving = false
    @State private var editing: DeskChannelConfig?
    /// 能做值守的电脑（/api/desk/hosts）、要换到哪台（确认框）、正在搬
    @State private var hosts: [DeskHostChoice] = []
    /// 值守那台电脑上 Claude Code 能选的模型（/api/groups/agents 里它那一行的 models，带版本号）
    @State private var hostModels: [String] = []
    /// 能绑给机器人的项目（/api/projects：各台电脑上的项目）
    @State private var projectChoices: [DeskProjectRef] = []
    @State private var moveTarget: DeskHostChoice?
    @State private var moving = false
    /// 左边导航选中的一节
    @AppStorage("deskSettingsSection") private var section = "channels"

    var klBody: some View {
        HStack(spacing: 0) {
            nav.frame(width: 224).background(DeskStyle.side)
            DeskRule(vertical: true)
            ScrollView {
                if !loaded {
                    SkeletonShape(style: .list(6)).padding(28)
                } else {
                    VStack(alignment: .leading, spacing: 16) {
                        if let error {
                            Text(error).font(.ui(.caption)).foregroundStyle(DeskStyle.brand)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text(sectionTitle(section)).font(.app(size: 20, weight: .semibold))
                            Text(sectionNote(section)).font(.ui(.footnote)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        sectionBody
                    }
                    .frame(maxWidth: 760, alignment: .leading)
                    .padding(.horizontal, 32).padding(.top, 24).padding(.bottom, 96)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(DeskStyle.content)
            .overlay(alignment: .bottom) { if loaded && dirty { saveBar } }
        }
        .task { await load(); await loadHosts(); await loadProjects() }
        .alert(L("换值守电脑？"), isPresented: Binding(get: { moveTarget != nil }, set: { if !$0 { moveTarget = nil } })) {
            Button(L("取消"), role: .cancel) { moveTarget = nil }
            Button(L("换过去")) {
                if let target = moveTarget { Task { await move(to: target) } }
                moveTarget = nil
            }
        } message: {
            Text(L("客服换到「%@」，对话和工单一起搬过去。", moveTarget?.name ?? ""))
        }
        .sheet(item: $editing) { channel in
            DeskChannelEditor(channel: channel, secretSet: secretsSet[channel.id] == true, projectChoices: projectChoices) { result, secret in
                editing = nil
                guard let result else { return }
                if let index = config.channels.firstIndex(where: { $0.id == channel.id }) {
                    config.channels[index] = result
                } else {
                    config.channels.append(result)
                }
                if let secret, !secret.isEmpty { secrets[result.id] = secret }
            } remove: {
                editing = nil
                config.channels.removeAll { $0.id == channel.id }
            }
        }
    }

    private var dirty: Bool { config != saved || !secrets.isEmpty || !querySecrets.isEmpty }

    // MARK: 左边导航

    private var nav: some View {
        VStack(alignment: .leading, spacing: 2) {
            // 总开关
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("工单模式").font(.ui(.footnote).weight(.semibold))
                    Text(config.enabled ? L("已启用") : L("未启用：配好渠道后打开")).font(.ui(.caption2)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                DeskSwitch(on: $config.enabled)
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .background(DeskStyle.field, in: RoundedRectangle(cornerRadius: DeskStyle.radius + 2, style: .continuous))
            .padding(.bottom, 10)
            navItem("channels", "bubble.left.and.bubble.right", trailing: config.channels.isEmpty ? nil : "\(config.channels.count)",
                    alert: config.channels.contains { ($0.projects ?? []).isEmpty })
            navItem("agent", "cpu")
            navItem("knowledge", "books.vertical")
            navItem("queries", "tablecells", trailing: config.queries.isEmpty ? nil : "\(config.queries.count)")
            Color.clear.frame(height: 10)
            navItem("hours", "clock", trailing: config.hours.enabled ? config.hours.span : L("全天"))
            navItem("replies", "text.bubble")
            navItem("assign", "arrow.triangle.branch", trailing: config.assign.isEmpty ? nil : "\(config.assign.count)")
            navItem("push", "bell")
            Spacer(minLength: 12)
            hostCard
        }
        .padding(8)
    }

    private func navItem(_ id: String, _ symbol: String, trailing: String? = nil, alert: Bool = false) -> some View {
        let on = section == id
        return Button { section = id } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.app(size: 12, weight: .medium)).frame(width: 16)
                    .foregroundStyle(on ? Theme.claude : Color.secondary)
                Text(sectionTitle(id)).font(.ui(.footnote).weight(on ? .semibold : .regular)).lineLimit(1)
                Spacer(minLength: 4)
                if alert { Circle().fill(DeskStyle.brand).frame(width: 6, height: 6) }
                if let trailing { Text(trailing).font(.ui(.caption2)).foregroundStyle(.tertiary).lineLimit(1) }
            }
            .padding(.horizontal, 8).frame(height: 30)
            .deskRow(selected: on)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// 导航底部：值守电脑（换一台 = 菜单）
    private var hostCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("值守电脑").font(.ui(.caption2)).foregroundStyle(.tertiary)
            HStack(spacing: 7) {
                Circle().fill(model.desk.online ? DeskStyle.ok : DeskStyle.gray).frame(width: 7, height: 7)
                Text(hosts.first(where: \.current)?.name ?? L("这台电脑")).font(.ui(.footnote).weight(.semibold)).lineLimit(1)
            }
            if moving {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text(L("正在搬到新电脑…")).font(.ui(.caption2)).foregroundStyle(.secondary) }
            } else {
                Menu {
                    ForEach(hosts) { host in
                        Button { pickHost(host) } label: {
                            if host.current { Label(host.label, systemImage: "checkmark") } else { Text(host.label) }
                        }
                        .disabled(host.current || !host.online)
                    }
                    Divider()
                    Text(L("值守电脑连着机器人、跑 AI 客服；换电脑时对话、工单、设置和知识库一起搬过去"))
                } label: {
                    Text("机器人从这台电脑直连 · 换一台").font(.ui(.caption2)).foregroundStyle(.secondary).lineLimit(2)
                }
                .klMenuButtonStyle().menuIndicator(.hidden).buttonStyle(.plain).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(DeskStyle.content, in: RoundedRectangle(cornerRadius: DeskStyle.radius + 2, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DeskStyle.radius + 2, style: .continuous).hairlineBorder(DeskStyle.hair))
    }

    private func sectionTitle(_ id: String) -> String {
        switch id {
        case "agent": return L("客服与模型")
        case "knowledge": return L("知识与口径")
        case "queries": return L("数据查询")
        case "hours": return L("工作时间")
        case "replies": return L("接待话术")
        case "assign": return L("自动指派")
        case "push": return L("推送")
        default: return L("渠道与项目")
        }
    }

    private func sectionNote(_ id: String) -> String {
        switch id {
        case "agent": return L("客服用值守电脑上的 Claude Code，锁成只读：只看知识库、不改文件、不执行命令、不联网。")
        case "knowledge": return L("客服按知识库和口径回答；超出范围的转给你插话，回复前过一遍安全检查。")
        case "queries": return L("只用于内部核实是否有问题：客服只能用提问人在对话里给出的订单号、设备码、账号去查，值不在对话里的一律拒绝；查到的数据不发给提问人，只告诉他「是 / 不是我们这边的问题」；每次查询和结论记在那条对话里，团队可见。")
        case "hours": return L("工作时间外自动回复休息话术，不受理；工作时间、AI 客服说的日期和时间都按这里的时区。")
        case "replies": return L("欢迎语、兜底话术、完成告知。客服接待时的其他回答由 AI 按知识库和口径生成。")
        case "assign": return L("建单后按规则自动开会话处理。机器人绑了项目时直接开在那个项目里；从上往下第一条类型、影响端都对得上的规则优先。")
        case "push": return L("只推要你介入的。新对话、有人打开窗口、自动发出的进展通知都不推送，只在工单窗口里显示。")
        default: return L("接入企业微信智能机器人或飞书自建应用，直连、免费。每个机器人选它服务的项目：工单带上项目，在对应项目里开会话处理。")
        }
    }

    @ViewBuilder
    private var sectionBody: some View {
        switch section {
        case "agent": agentSection
        case "knowledge": knowledgeSection
        case "queries": querySection
        case "hours": hoursSection
        case "replies": repliesSection
        case "assign": assignSection
        case "push": pushSection
        default: channelSection
        }
    }

    // MARK: 渠道与项目

    private var channelSection: some View {
        DeskGroup(title: config.channels.isEmpty ? L("还没接入渠道") : L("已接入 · %lld", config.channels.count), trailing: L("密钥只保存在值守电脑上")) {
            ForEach(config.channels) { channel in
                channelRow(channel)
                DeskRule()
            }
            Button {
                editing = DeskChannelConfig(id: "new-\(UUID().uuidString.prefix(6).lowercased())", kind: "wecom")
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "plus").font(.app(size: 14, weight: .medium)).foregroundStyle(.secondary)
                        .frame(width: 36, height: 36)
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(DeskStyle.hair2, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                    Text("添加渠道").font(.ui(.subheadline))
                    Spacer()
                    Text("企业微信智能机器人 · 飞书自建应用").font(.ui(.caption)).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func channelRow(_ channel: DeskChannelConfig) -> some View {
        let live = model.desk.state.channels.first { $0.id == channel.id }
        let status = live?.status ?? ""
        let off = channel.enabled == false
        let statusText: String = {
            if off { return L("已停用") }
            switch status {
            case "online": return L("已连接")
            case "connecting": return live?.error.isEmpty == false ? L("正在重连") : L("正在连接")
            case "error": return L("连接出错")
            default: return channel.id.hasPrefix("new-") ? L("保存后连接") : L("未连接")
            }
        }()
        let idLine = channel.kind == "feishu" ? "App ID \(mask(channel.appId))" : "Bot ID \(mask(channel.botId))"
        let projects = channel.projects ?? []
        return HStack(alignment: .top, spacing: 12) {
            DeskChannelTile(kind: channel.kind, size: 36)
            VStack(alignment: .leading, spacing: 5) {
                Text(channel.name.isEmpty ? DeskChannel.kindName(channel.kind) + (channel.kind == "feishu" ? L(" · 自建应用机器人") : L(" · 智能机器人")) : channel.name)
                    .font(.ui(.subheadline).weight(.semibold)).lineLimit(1)
                HStack(spacing: 5) {
                    Circle().fill(!off && status == "online" ? DeskStyle.ok : !off && status == "error" ? DeskStyle.brand : DeskStyle.gray).frame(width: 6, height: 6)
                    Text(statusText).foregroundStyle(!off && status == "online" ? DeskStyle.ok : !off && status == "error" ? DeskStyle.brand : Color.secondary)
                    Text("· " + DeskChannel.kindName(channel.kind) + " · " + idLine + " · "
                         + (secretsSet[channel.id] == true || secrets[channel.id] != nil ? L("密钥已保存") : L("还没填密钥")))
                        .foregroundStyle(.tertiary).lineLimit(1)
                }
                .font(.ui(.caption))
                if let error = live?.error, !error.isEmpty, !off {
                    Text(error).font(.ui(.caption)).foregroundStyle(DeskStyle.brand).lineLimit(2)
                }
                HStack(spacing: 5) {
                    if projects.isEmpty {
                        DeskPill(text: L("还没绑定项目"), kind: .soft, symbol: "folder")
                    } else {
                        ForEach(Array(projects.prefix(4).enumerated()), id: \.offset) { _, ref in DeskPill(text: ref.name, symbol: "folder") }
                        if projects.count > 4 { DeskPill(text: "+\(projects.count - 4)") }
                    }
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 8)
            DeskSwitch(on: Binding(get: { channel.enabled != false }, set: { value in
                if let index = config.channels.firstIndex(where: { $0.id == channel.id }) { config.channels[index].enabled = value }
            }))
            .padding(.top, 9)
            .help(L("停用后这个机器人不再接待"))
            Button(L("编辑")) { editing = channel }.deskKite().padding(.top, 4)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }

    private func mask(_ value: String?) -> String {
        guard let value, value.count > 6 else { return value ?? "—" }
        return String(value.prefix(3)) + "••••" + String(value.suffix(3))
    }

    // MARK: 客服与模型

    private var agentSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            DeskGroup(title: L("客服")) {
                DeskField(L("Agent")) {
                    Menu {
                        Button { } label: { Label("Claude Code", systemImage: "checkmark") }
                        Divider()
                        Text(L("目前只支持 Claude Code：客服要能锁成只读（不改文件、不执行命令、不联网）"))
                    } label: { DeskPickLabel(text: "Claude Code") }
                    .klMenuButtonStyle().menuIndicator(.hidden).fixedSize()
                }
                DeskField(L("电脑")) {
                    if moving {
                        HStack(spacing: 6) { ProgressView().controlSize(.small); Text(L("正在搬到新电脑…")).foregroundStyle(.secondary) }
                    } else {
                        Menu {
                            ForEach(hosts) { host in
                                Button { pickHost(host) } label: {
                                    if host.current { Label(host.label, systemImage: "checkmark") } else { Text(host.label) }
                                }
                                .disabled(host.current || !host.online)
                            }
                            Divider()
                            Text(L("值守电脑连着机器人、跑 AI 客服；换电脑时对话、工单、设置和知识库一起搬过去"))
                        } label: { DeskPickLabel(text: (hosts.first(where: \.current)?.name ?? L("这台电脑")) + L("（值守）")) }
                        .klMenuButtonStyle().menuIndicator(.hidden).fixedSize()
                    }
                }
                DeskField(L("模型")) {
                    // 值守那台电脑上能用的（带版本号，Claude Code 出了新版本、那台用过就列得出）；默认 = 跟随那台电脑上 Claude Code 自己的设置
                    let current = config.agent.model ?? ""
                    Menu {
                        Button { config.agent.model = "" } label: {
                            if current.isEmpty { Label(L("默认"), systemImage: "checkmark") } else { Text(L("默认")) }
                        }
                        Divider()
                        if !current.isEmpty, !current.hasPrefix("claude-") {
                            Button { } label: { Label(current, systemImage: "checkmark") }
                        }
                        ForEach(ModelChoice.choices(seen: hostModels, current: current), id: \.id) { choice in
                            Button { config.agent.model = choice.id } label: {
                                if choice.id == current { Label(choice.name, systemImage: "checkmark") } else { Text(choice.name) }
                            }
                        }
                        Divider()
                        Text(L("列的是值守电脑上能用的模型；默认跟随那台电脑上 Claude Code 的设置"))
                    } label: { DeskPickLabel(text: modelText(current)) }
                    .klMenuButtonStyle().menuIndicator(.hidden).fixedSize()
                }
                DeskField(L("对外名称")) {
                    TextField(L("如 Kiteline（客服自称「Kiteline 客服」）"), text: $config.brand).textFieldStyle(.plain).multilineTextAlignment(.trailing)
                }
                DeskField(L("同时最多几位客服在回复"), last: true) {
                    Stepper(value: $config.maxParallel, in: 1...10) { Text("\(config.maxParallel)") }.fixedSize()
                }
            }
            DeskGroup(title: L("权限（锁定）")) {
                FlowLayout(spacing: 6) {
                    ForEach([L("只读知识库"), L("不改文件"), L("不执行命令"), L("不联网"), L("数据只读、只内部核实、不返回"), L("只能以提问人名义提交工单")], id: \.self) { text in
                        DeskPill(text: text, symbol: "lock")
                    }
                }
                .padding(.vertical, 12)
            }
        }
    }

    // MARK: 知识与口径

    private var knowledgeSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            DeskGroup(title: L("知识库")) {
                DeskField(L("知识库文件夹"), last: true) {
                    TextField(L("默认：数据目录里的 kiteline-desk/kb"), text: $config.kbDir).textFieldStyle(.plain).multilineTextAlignment(.trailing)
                }
            }
            DeskTextArea(title: L("口径补充（团队自己写的回答规矩）"), text: $config.rules,
                         placeholder: L("例：退款、账号、订单类一律回复「需要同事协助处理，已为您转接」；不评价其他产品……"))
            DeskGroup(title: L("安全检查")) {
                DeskField(L("回复里不许出现的词（逗号分隔）"), last: true) {
                    TextField(L("如 保证、绝对"), text: list($config.bannedWords)).textFieldStyle(.plain).multilineTextAlignment(.trailing)
                }
            }
        }
    }

    // MARK: 数据查询

    private var querySection: some View {
        DeskGroup(title: config.queries.isEmpty ? L("还没有查询") : L("只读查询 · %lld", config.queries.count)) {
            ForEach(config.queries.indices, id: \.self) { index in
                DeskQueryEditor(query: $config.queries[index], header: Binding(
                    get: { querySecrets[config.queries[index].name] ?? "" },
                    set: { querySecrets[config.queries[index].name] = $0 })) {
                    config.queries.remove(at: index)
                }
                DeskRule()
            }
            Button { config.queries.append(DeskQueryConfig()) } label: {
                Label(L("添加查询"), systemImage: "plus").font(.ui(.footnote)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: 工作时间

    private var hoursSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            DeskGroup(title: L("受理时间")) {
                DeskField(L("按工作时间受理")) { DeskSwitch(on: $config.hours.enabled) }
                DeskField(L("受理日")) {
                    HStack(spacing: 6) {
                        ForEach(1...7, id: \.self) { day in
                            let on = (config.hours.days ?? [1, 2, 3, 4, 5]).contains(day)
                            Button {
                                var days = config.hours.days ?? [1, 2, 3, 4, 5]
                                if on { days.removeAll { $0 == day } } else { days.append(day); days.sort() }
                                config.hours.days = days
                            } label: {
                                Text([L("一"), L("二"), L("三"), L("四"), L("五"), L("六"), L("日")][day - 1]).font(.ui(.caption))
                                    .foregroundStyle(on ? .primary : .tertiary)
                                    .frame(width: 26, height: 26)
                                    .deskRow(selected: on, radius: 13)
                                    .overlay { if !on { Circle().hairlineBorder(DeskStyle.hair2) } }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .disabled(!config.hours.enabled)
                DeskField(L("受理时间")) {
                    HStack(spacing: 4) {
                        TextField("09:00", text: $config.hours.start).textFieldStyle(.plain).frame(width: 46).multilineTextAlignment(.trailing)
                        Text("–").foregroundStyle(.tertiary)
                        TextField("18:00", text: $config.hours.end).textFieldStyle(.plain).frame(width: 46)
                    }
                }
                .disabled(!config.hours.enabled)
                DeskField(L("休息日（逗号分隔）")) {
                    TextField(L("如 2026-10-01, 2026-10-02"), text: list($config.hours.holidays)).textFieldStyle(.plain).multilineTextAlignment(.trailing)
                }
                .disabled(!config.hours.enabled)
                // 时区：工作时间、AI 客服说的「今天」「几点」都按它；默认跟随这台电脑（值守电脑的系统时区可能不一样）
                DeskField(L("时区"), last: true) {
                    Menu {
                        Button { config.hours.tz = ""; config.hours.utcOffset = nil } label: {
                            let text = L("跟随这台电脑（%@）", DeskZones.label(TimeZone.current.identifier))
                            if config.hours.tz.isEmpty { Label(text, systemImage: "checkmark") } else { Text(text) }
                        }
                        Divider()
                        ForEach(DeskZones.common, id: \.self) { id in
                            Button {
                                config.hours.tz = id
                                config.hours.utcOffset = (TimeZone(identifier: id)?.secondsFromGMT() ?? 0) / 60
                            } label: {
                                if config.hours.tz == id { Label(DeskZones.label(id), systemImage: "checkmark") } else { Text(DeskZones.label(id)) }
                            }
                        }
                        Divider()
                        Text(L("工作时间、AI 客服说的日期和时间都按这个时区"))
                    } label: { DeskPickLabel(text: config.hours.tz.isEmpty ? L("跟随这台电脑（%@）", DeskZones.label(TimeZone.current.identifier)) : DeskZones.label(config.hours.tz)) }
                    .klMenuButtonStyle().menuIndicator(.hidden).fixedSize()
                }
            }
            DeskTextArea(title: L("休息时间自动回复"), text: $config.restReply, placeholder: L("您好，现在是休息时间……"))
        }
    }

    // MARK: 接待话术

    private var repliesSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            DeskTextArea(title: L("有人打开窗口时的欢迎语（空 = 不发）"), text: $config.welcome, placeholder: L("您好，我是在线客服，请问有什么可以帮您？"))
            DeskTextArea(title: L("回复被拦下、客服出错时发的兜底话术"), text: $config.fallback, placeholder: L("收到，稍后由同事回复您。"))
            DeskTextArea(title: L("处理完成的告知"), text: $config.doneText, placeholder: L("您之前反馈的「{问题}」，我们已经处理好了{处理}。{更新}请您再留意，有问题随时反馈。"))
            Text(L("对方看不到工单，告知里不提工单：「{问题}」会换成对方反馈的问题，「{处理}」换成处理会话写的处理结果，「{更新}」换成下面那句更新提示。同一位提问人一起完成的几张合成一条。"))
                .font(.ui(.caption)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true).padding(.top, -10)
            DeskGroup(title: L("完成告知")) {
                DeskField(L("告知里默认加「更新到最新版本」")) { DeskSwitch(on: $config.doneUpdateHint) }
                DeskField(L("那句话"), last: true) {
                    TextField(L("更新到最新版本即可。"), text: $config.updateHint).textFieldStyle(.plain).multilineTextAlignment(.trailing)
                }
            }
        }
    }

    // MARK: 自动指派

    private var assignSection: some View {
        DeskGroup(title: config.assign.isEmpty ? L("还没有规则") : L("指派规则 · %lld", config.assign.count),
                  trailing: L("从上往下第一条对得上的生效")) {
            ForEach(config.assign.indices, id: \.self) { index in
                DeskRuleEditor(rule: $config.assign[index], sources: model.sources, projects: projectChoices) { config.assign.remove(at: index) }
                DeskRule()
            }
            Button { config.assign.append(DeskRuleConfig()) } label: {
                Label(L("添加规则"), systemImage: "plus").font(.ui(.footnote)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: 推送

    private var pushSection: some View {
        DeskGroup(title: L("推送到手机")) {
            DeskField(L("工单处理完成，待你发版")) { DeskSwitch(on: $config.push.review) }
            DeskField(L("处理会话等你确认、出错或停滞")) { DeskSwitch(on: $config.push.attention) }
            DeskField(L("超出客服范围，需要你插话")) { DeskSwitch(on: $config.push.handoff) }
            DeskField(L("回复被安全检查拦下"), last: true) { DeskSwitch(on: $config.push.blocked) }
        }
    }

    private var saveBar: some View {
        HStack(spacing: 8) {
            Text("有改动还没保存").font(.ui(.subheadline))
            Spacer()
            Button(L("还原")) { config = saved; secrets = [:]; querySecrets = [:] }.buttonStyle(DeskButtonStyle())
            Button(saving ? L("正在保存…") : L("保存并应用")) { Task { await save() } }
                .buttonStyle(DeskButtonStyle(primary: true)).disabled(saving)
                .keyboardShortcut("s", modifiers: .command)
        }
        .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 10)
        .frame(maxWidth: 760)
        .background(DeskStyle.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).hairlineBorder(DeskStyle.hair2))
        .shadow(color: .black.opacity(0.2), radius: 16, y: 6)
        .padding(.horizontal, 32).padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 读写

    private func load() async {
        do {
            let reply = try await model.api.get("/api/desk/config")
            if reply["ok"] as? Bool == false {
                error = reply["error"] as? String ?? L("读取设置失败")
                loaded = true
                return
            }
            let raw = reply["config"] as? [String: Any] ?? [:]
            let data = try JSONSerialization.data(withJSONObject: raw)
            let decoded = try JSONDecoder().decode(DeskConfig.self, from: data)
            config = decoded
            saved = decoded
            secretsSet = reply["secretsSet"] as? [String: Bool] ?? [:]
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
    }

    private func loadProjects() async {
        guard let reply = try? await model.api.get("/api/projects"), let list = reply["projects"] as? [[String: Any]] else { return }
        var seen = Set<String>()
        projectChoices = list.compactMap { item in
            guard let cwd = item["cwd"] as? String, !cwd.isEmpty, item["exists"] as? Bool != false else { return nil }
            let source = item["sourceId"] as? String ?? ""
            guard seen.insert(source + "#" + cwd).inserted else { return nil }
            return DeskProjectRef(name: item["name"] as? String ?? (cwd as NSString).lastPathComponent, cwd: cwd,
                                  sourceId: source, machine: item["sourceName"] as? String)
        }
        .sorted { ($0.machine ?? "", $0.name.lowercased()) < ($1.machine ?? "", $1.name.lowercased()) }
    }

    private func loadHosts() async {
        guard let reply = try? await model.api.get("/api/desk/hosts"), let list = reply["hosts"] as? [[String: Any]] else { return }
        hosts = list.map(DeskHostChoice.init)
        let source = hosts.first(where: \.current)?.sourceId ?? ""
        guard let agents = try? await model.api.get("/api/groups/agents"),
              let claude = (agents["agents"] as? [[String: Any]])?.first(where: { $0["id"] as? String == "claude-code" }),
              let device = (claude["devices"] as? [[String: Any]])?.first(where: { $0["sourceId"] as? String == source }) else { return }
        hostModels = device["models"] as? [String] ?? []
    }

    /// 模型那一格显示的：默认 / Opus 5.5（认不出的原样，如旧版填的 opus）
    private func modelText(_ id: String) -> String {
        id.isEmpty ? L("默认") : id.hasPrefix("claude-") ? modelName(id) : id
    }

    private func pickHost(_ host: DeskHostChoice) {
        guard !dirty else { model.flash(L("先保存或还原改动，再换电脑")); return }
        moveTarget = host
    }

    private func move(to host: DeskHostChoice) async {
        moving = true
        defer { moving = false }
        do {
            let reply = try await model.api.post("/api/desk/host", body: ["id": host.id])
            guard reply["ok"] as? Bool == true else {
                model.flash(L(reply["error"] as? String ?? "换电脑失败"))
                return
            }
            await load()
            await loadHosts()
            await model.desk.refresh(model.api)
            model.flash(L("客服已换到「%@」", host.name))
        } catch {
            model.flash(error.localizedDescription)
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            var cleaned = config
            cleaned.queries = cleaned.queries.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
            cleaned.assign = cleaned.assign.filter { !($0.cwd ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
            let data = try JSONEncoder().encode(cleaned)
            let body = try JSONSerialization.jsonObject(with: data)
            let reply = try await model.api.post("/api/desk/config", body: ["config": body, "secrets": secrets, "querySecrets": querySecrets])
            if reply["ok"] as? Bool == false {
                model.flash(reply["error"] as? String ?? L("保存失败"))
                return
            }
            secrets = [:]
            querySecrets = [:]
            await load()
            await model.desk.refresh(model.api)
            model.flash(L("已保存，客服按新设置运行"))
        } catch {
            model.flash(error.localizedDescription)
        }
    }

    private func list(_ binding: Binding<[String]>) -> Binding<String> {
        Binding(get: { binding.wrappedValue.joined(separator: ", ") },
                set: { binding.wrappedValue = $0.components(separatedBy: CharacterSet(charactersIn: ",，、")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } })
    }
}

// MARK: - 部件

struct DeskBox<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, 14).padding(.vertical, 2)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).hairlineBorder(DeskStyle.hair))
    }
}

/// 设置里的一组：小标题（左）+ 说明（右）+ 一个框
struct DeskGroup<Content: View>: View {
    let title: String
    var trailing: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.ui(.caption).weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if let trailing { Text(trailing).font(.ui(.caption)).foregroundStyle(.tertiary) }
            }
            .padding(.horizontal, 14).frame(height: 34)
            DeskRule()
            VStack(alignment: .leading, spacing: 0) { content }.padding(.horizontal, 14)
        }
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).hairlineBorder(DeskStyle.hair))
    }
}

struct DeskField<Content: View>: View {
    let title: String
    var last = false
    @ViewBuilder let content: Content

    init(_ title: String, last: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self.last = last
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(title).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 10)
            content
        }
        .font(.ui(.footnote))
        .frame(minHeight: 40)
        .overlay(alignment: .bottom) { if !last { DeskRule() } }
    }
}

struct DeskTextArea: View {
    let title: String
    @Binding var text: String
    let placeholder: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.ui(.caption).weight(.semibold)).foregroundStyle(.secondary)
            KLTextField(placeholder, text: $text, axis: .vertical)
                .textFieldStyle(.plain).font(.ui(.footnote)).klLineLimit(3...10)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(DeskStyle.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).hairlineBorder(DeskStyle.hair2))
        }
    }
}

/// 一条数据查询：名称、说明、方式（只读接口 / 本机命令）、地址或命令、参数名、请求头（存在电脑上）
struct DeskQueryEditor: View {
    @Binding var query: DeskQueryConfig
    @Binding var header: String
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField(L("名称，如「订阅状态」"), text: $query.name).textFieldStyle(.plain).font(.ui(.subheadline).weight(.semibold))
                Picker("", selection: Binding(get: { query.kind ?? "http" }, set: { query.kind = $0 })) {
                    Text("只读接口").tag("http")
                    Text("本机命令").tag("command")
                }
                .labelsHidden().fixedSize()
                Button(action: remove) { Image(systemName: "minus.circle").foregroundStyle(.secondary) }.buttonStyle(.plain)
            }
            TextField(L("说明：什么时候用，如「提问人说付了钱没生效时，按订单号查」"), text: Binding(get: { query.desc ?? "" }, set: { query.desc = $0 }))
                .textFieldStyle(.plain).font(.ui(.footnote)).foregroundStyle(.secondary)
            if (query.kind ?? "http") == "http" {
                TextField(L("地址（GET），参数写成 {订单号}"), text: Binding(get: { query.url ?? "" }, set: { query.url = $0 }))
                    .textFieldStyle(.plain).font(.ui(.footnote, design: .monospaced))
                SecureField(L("请求头，如 Authorization: Bearer …；不改留空"), text: $header)
                    .textFieldStyle(.plain).font(.ui(.footnote))
            } else {
                TextField(L("命令，各段用空格分开，参数写成 {订单号}"), text: Binding(
                    get: { (query.argv ?? []).joined(separator: " ") },
                    set: { query.argv = $0.split(separator: " ").map(String.init) }))
                    .textFieldStyle(.plain).font(.ui(.footnote, design: .monospaced))
            }
            TextField(L("参数名（逗号分隔），只能用提问人亲口给出的值"), text: Binding(
                get: { (query.params ?? []).joined(separator: ", ") },
                set: { query.params = $0.components(separatedBy: CharacterSet(charactersIn: ",，、")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }))
                .textFieldStyle(.plain).font(.ui(.footnote))
        }
        .padding(.vertical, 8)
    }
}

/// 一条自动指派规则：类型 + 影响端 → 哪台电脑、哪个项目、哪个 agent 开会话处理
struct DeskRuleEditor: KLView {
    @EnvModel private var model
    @Binding var rule: DeskRuleConfig
    /// 各台电脑（规则里存的是电脑名，空 = 本机）
    let sources: [SourceInfo]
    /// 各台电脑上已有的项目（选文件夹的菜单里先列这台电脑的）
    let projects: [DeskProjectRef]
    let remove: () -> Void
    @State private var browsing = false

    private var machines: [String] { sources.filter { $0.kind != "local" }.map(\.name) }
    /// 规则选的那台电脑（空 = 本机）
    private var source: SourceInfo? {
        let name = rule.machine ?? ""
        return name.isEmpty ? sources.first { $0.kind == "local" } ?? sources.first : sources.first { $0.name == name }
    }
    private var machineProjects: [DeskProjectRef] {
        guard let source else { return [] }
        return projects.filter { ($0.sourceId ?? "") == source.id }
    }

    var klBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField(L("类型，如 缺陷"), text: field(\.kind)).textFieldStyle(.plain).frame(width: 90)
                Text("·").foregroundStyle(.tertiary)
                // 影响端是补充说明：常规字重、次要色（类型才是这一条的标题）
                TextField(L("影响端，如 iPhone、iPad（空 = 不限）"), text: field(\.platform)).textFieldStyle(.plain)
                    .font(.ui(.subheadline)).foregroundStyle(.secondary)
                Button(action: remove) { Image(systemName: "minus.circle").foregroundStyle(.secondary) }.buttonStyle(.plain)
            }
            .font(.ui(.subheadline).weight(.semibold))
            HStack(spacing: 8) {
                Menu {
                    Button(L("本机")) { rule.machine = "" }
                    ForEach(machines, id: \.self) { name in Button(name) { rule.machine = name } }
                } label: {
                    Text((rule.machine ?? "").isEmpty ? L("本机") : rule.machine!).font(.ui(.footnote))
                }
                .klMenuButtonStyle().fixedSize()
                // 路径放进带底色的小输入框，看得出能改；右边的文件夹按钮：先列这台电脑上已有的项目，也能一层层浏览挑文件夹
                HStack(spacing: 4) {
                    TextField(L("项目文件夹（那台电脑上的路径）"), text: field(\.cwd)).textFieldStyle(.plain).font(.ui(.footnote, design: .monospaced))
                        .foregroundStyle(.primary)
                    folderMenu
                }
                .padding(.leading, 8).padding(.trailing, 2).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(DeskStyle.field))
                Menu {
                    ForEach(["claude-code", "codex"], id: \.self) { id in Button(Agents.info(id).name) { rule.agent = id } }
                } label: {
                    Text(Agents.info((rule.agent ?? "").isEmpty ? nil : rule.agent).name).font(.ui(.footnote))
                }
                .klMenuButtonStyle().fixedSize()
            }
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
        // 挂在整行上（挂在菜单上时 Mac 的菜单会把它吞掉）
        .sheetPanel(isPresented: $browsing) {
            if let source {
                FolderPicker(sourceId: source.id, machine: source.name, start: startFolder, opensSession: false, cancel: { browsing = false }) { path in
                    rule.cwd = path
                    browsing = false
                }
                .environment(\.appModelSlot, model)
            }
        }
    }

    private func field(_ path: WritableKeyPath<DeskRuleConfig, String?>) -> Binding<String> {
        Binding(get: { rule[keyPath: path] ?? "" }, set: { rule[keyPath: path] = $0 })
    }

    /// 路径框右边：▾ 这台电脑上已有的项目（有才显示）、📁 一层层浏览挑文件夹
    private var folderMenu: some View {
        HStack(spacing: 0) {
            let list = machineProjects
            if !list.isEmpty {
                Menu {
                    Section(L("这台电脑上的项目")) {
                        ForEach(list, id: \.self) { project in
                            Button { rule.cwd = project.cwd } label: {
                                if project.cwd == rule.cwd { Label(project.name, systemImage: "checkmark") } else { Text(project.name) }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "chevron.down").font(.app(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                        .frame(width: 20, height: 20).contentShape(Rectangle())
                }
                .deskBareMenu()
                .help(L("这台电脑上的项目"))
            }
            Button { browsing = true } label: {
                Image(systemName: "folder").font(.app(size: 11)).foregroundStyle(.secondary).frame(width: 22, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(source == nil)
            .help(L("浏览文件夹…"))
            .accessibilityLabel(Text(L("浏览文件夹…")))
        }
    }

    /// 浏览从哪开始：已填的路径的上一级，没填就从这台电脑上项目最常放的文件夹开始
    private var startFolder: String {
        let cwd = (rule.cwd ?? "").trimmingCharacters(in: .whitespaces)
        if !cwd.isEmpty {
            let sep: Character = cwd.contains("\\") ? "\\" : "/"
            if let cut = cwd.lastIndex(of: sep), cut > cwd.startIndex { return String(cwd[..<cut]) }
        }
        return FolderStart.usual(machineProjects.map(\.cwd))
    }
}

/// 添加 / 编辑渠道：企业微信智能机器人（Bot ID + Secret）、飞书自建应用（App ID + App Secret）
struct DeskChannelEditor: View {
    @State var channel: DeskChannelConfig
    let secretSet: Bool
    /// 能绑的项目（各台电脑上的）；已绑但列表里没有的（那台电脑不在线）也照样显示、能取消
    let projectChoices: [DeskProjectRef]
    let done: (DeskChannelConfig?, String?) -> Void
    let remove: () -> Void
    @State private var secret = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(channel.id.hasPrefix("new-") ? L("添加渠道") : L("编辑渠道")).font(.ui(.headline))
            Picker("", selection: $channel.kind) {
                Text("企业微信").tag("wecom")
                Text("飞书").tag("feishu")
            }
            .pickerStyle(.segmented).labelsHidden()
            .disabled(!channel.id.hasPrefix("new-"))
            Text(channel.kind == "feishu"
                 ? L("飞书开放平台 → 创建企业自建应用 → 添加「机器人」能力；事件订阅选「使用长连接接收事件」，订阅「接收消息」「用户进入与机器人的会话」；权限开通读取与发送单聊、群聊消息，获取用户基本信息。")
                 : L("企业微信管理后台 → 应用管理 → 智能机器人 → 创建，连接方式选「长连接」，复制 Bot ID 和 Secret。"))
                .font(.ui(.footnote)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            DeskBox {
                DeskField(L("名称")) {
                    TextField(L("如 Kiteline 客服"), text: $channel.name).textFieldStyle(.plain).multilineTextAlignment(.trailing)
                }
                if channel.kind == "feishu" {
                    DeskField("App ID") {
                        TextField("cli_…", text: Binding(get: { channel.appId ?? "" }, set: { channel.appId = $0.trimmingCharacters(in: .whitespaces) }))
                            .textFieldStyle(.plain).multilineTextAlignment(.trailing)
                    }
                    DeskField("App Secret") {
                        SecureField(secretSet ? L("已保存，不改留空") : L("必填"), text: $secret).textFieldStyle(.plain).multilineTextAlignment(.trailing)
                    }
                    DeskField(L("版本"), last: true) {
                        Picker("", selection: Binding(get: { channel.domain ?? "" }, set: { channel.domain = $0.isEmpty ? nil : $0 })) {
                            Text("飞书").tag("")
                            Text("Lark").tag("https://open.larksuite.com")
                        }
                        .labelsHidden().fixedSize()
                    }
                } else {
                    DeskField("Bot ID") {
                        TextField(L("必填"), text: Binding(get: { channel.botId ?? "" }, set: { channel.botId = $0.trimmingCharacters(in: .whitespaces) }))
                            .textFieldStyle(.plain).multilineTextAlignment(.trailing)
                    }
                    DeskField("Secret", last: true) {
                        SecureField(secretSet ? L("已保存，不改留空") : L("必填"), text: $secret).textFieldStyle(.plain).multilineTextAlignment(.trailing)
                    }
                }
            }
            Text("密钥只保存在这台电脑上；保存后机器人从这台电脑直连，不经 Kiteline 服务器。")
                .font(.ui(.caption)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            projectPicker
            HStack {
                if !channel.id.hasPrefix("new-") {
                    Button(L("删除渠道"), role: .destructive, action: remove).buttonStyle(DeskButtonStyle())
                }
                Spacer()
                Button(L("取消")) { done(nil, nil) }.buttonStyle(DeskButtonStyle()).keyboardShortcut(.cancelAction)
                Button(L("好")) { done(channel, secret) }.buttonStyle(DeskButtonStyle(primary: true)).disabled(!valid)
            }
        }
        .padding(DialogMetric.pad)
        .frame(minWidth: 440, idealWidth: 480)
    }

    /// 服务的项目（多选）：提问人反馈的问题建成工单时带上项目，按项目指派处理
    private var projectPicker: some View {
        let picked = channel.projects ?? []
        let missing = picked.filter { ref in !projectChoices.contains { same($0, ref) } }
        let rows = projectChoices + missing
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("服务的项目").font(.ui(.subheadline).weight(.semibold))
                Spacer()
                Text(picked.isEmpty ? L("未选") : L("已选 %lld 个", picked.count)).font(.ui(.footnote)).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if rows.isEmpty {
                        Text("还没有项目：先在电脑上用 Claude Code 打开一个项目。").font(.ui(.footnote)).foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    }
                    // 按电脑分组：「● 本机」「● Mac Studio」下面各列它的项目
                    ForEach(Array(machines(rows).enumerated()), id: \.offset) { _, group in
                        HStack(spacing: 6) {
                            Circle().fill(DeskStyle.ok).frame(width: 6, height: 6)
                            Text(group.machine.isEmpty ? L("本机") : group.machine).font(.ui(.caption2).weight(.semibold)).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)
                        ForEach(Array(group.refs.enumerated()), id: \.offset) { _, ref in
                            let on = picked.contains { same($0, ref) }
                            Button { toggle(ref) } label: {
                                HStack(spacing: 10) {
                                    DeskCheck(on: on)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(ref.name).font(.ui(.footnote).weight(on ? .semibold : .regular)).lineLimit(1)
                                        Text(ref.cwd).font(.ui(.caption2)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 8).padding(.vertical, 6)
                                .deskRow(selected: on)
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 2)
                        }
                    }
                }
                .padding(.bottom, 6)
            }
            .frame(maxHeight: 240)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).hairlineBorder(DeskStyle.hair))
            Text("可多选。工单会带上项目、按项目指派处理；服务多个项目时，客服会先问清是哪个项目再建单。")
                .font(.ui(.caption)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 按电脑分组（保持原来的顺序：本机先）
    private func machines(_ rows: [DeskProjectRef]) -> [(machine: String, refs: [DeskProjectRef])] {
        var order: [String] = []
        var groups: [String: [DeskProjectRef]] = [:]
        for ref in rows {
            let key = ref.machine ?? ""
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(ref)
        }
        return order.map { (machine: $0, refs: groups[$0] ?? []) }
    }

    private func same(_ a: DeskProjectRef, _ b: DeskProjectRef) -> Bool {
        a.cwd == b.cwd && (a.sourceId ?? "") == (b.sourceId ?? "")
    }

    private func toggle(_ ref: DeskProjectRef) {
        var list = channel.projects ?? []
        if let index = list.firstIndex(where: { same($0, ref) }) { list.remove(at: index) } else { list.append(ref) }
        channel.projects = list.isEmpty ? nil : list
    }

    private var valid: Bool {
        let id = channel.kind == "feishu" ? channel.appId : channel.botId
        return !(id ?? "").isEmpty && (secretSet || !secret.isEmpty)
    }
}

extension View {
    /// 只有一个小图标的菜单（不画按钮底、不要小箭头）
    @ViewBuilder func deskBareMenu() -> some View {
        #if os(macOS)
        menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        #else
        menuIndicator(.hidden).fixedSize()
        #endif
    }
}
