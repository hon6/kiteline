import SwiftUI

/// 一键安装 Agent（来源页「添加设备 / Agent」→「安装 Agent」、会话列表空着时的引导）：
/// 选一台设备 → 列出 Kiteline 能对接的各家 agent（装没装）→ 点「一键安装」在那台电脑上开一个终端跑官方推荐的安装命令（看得见进度，要密码时直接输入）→
/// 装好后引导登录（命令行的在终端里跑它自己的登录，Kiteline 不经手账号和凭证）→ 完成。
/// 安装、登录的命令由那台电脑上的 watcher 按系统给出（agent_setup / term open 的 setup、phase）；桌面应用给官方下载页。
struct AgentSetupPanel: KLView {
    @EnvModel private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var scheme
    /// 默认选哪台设备（nil = 本机 / 第一台在线的）
    var initialSource: String?
    var close: (() -> Void)?

    struct Row: Identifiable, Hashable {
        let id: String
        let name: String
        let kind: String          // cli / app / both
        let installed: Bool
        let summary: String
        let install: String?      // 这台电脑上会跑的安装命令（给人看）
        let login: String?        // 登录命令
        let loginNote: String?
        let appURL: String?
        let needs: String?        // 依赖说明（如「需要 Node.js，未安装时会先装上」）
        let recommended: Bool
        let canInstall: Bool
        /// 有 npm 安装包：选了国内镜像时从镜像下载
        let mirrorable: Bool
        /// 已登录（watcher 用各家自己的状态命令判断）；nil = 判断不了或老版本：不放「登录」按钮，登录从右键 / 长按菜单进（12-08）
        let loggedIn: Bool?
        /// 装了但版本低于 Kiteline 实测过的最低版本（watcher 查 --version，12-08）：summary 里是要升级到多少的说明，按钮改「升级」
        let outdated: Bool

        init?(_ raw: [String: Any]) {
            guard let id = raw["id"] as? String else { return nil }
            self.id = id
            name = raw["name"] as? String ?? id
            kind = raw["kind"] as? String ?? "cli"
            installed = raw["installed"] as? Bool ?? false
            let english = Lang.shared.isEnglish
            summary = (english ? raw["summaryEn"] as? String : nil).flatMap { $0.isEmpty ? nil : $0 } ?? raw["summary"] as? String ?? ""
            install = (raw["install"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            login = (raw["login"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            loginNote = ((english ? raw["loginNoteEn"] as? String : nil).flatMap { $0.isEmpty ? nil : $0 } ?? raw["loginNote"] as? String)
                .flatMap { $0.isEmpty ? nil : $0 }
            appURL = (raw["appUrl"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            needs = raw["needs"] as? String
            recommended = raw["recommended"] as? Bool ?? false
            canInstall = raw["canInstall"] as? Bool ?? (install != nil)
            mirrorable = raw["mirrorable"] as? Bool ?? false
            loggedIn = raw["loggedIn"] as? Bool
            outdated = raw["outdated"] as? Bool ?? false
        }
    }

    /// 下载源（12-08 反馈：下载要可以选镜像，最好能测速）：官方 / 国内 npm 镜像；speed 是那台电脑上测出的字节每秒
    struct Mirror: Identifiable, Hashable {
        let id: String
        let name: String
        var ok: Bool?
        var speed: Int?

        init?(_ raw: [String: Any]) {
            guard let id = raw["id"] as? String else { return nil }
            self.id = id
            name = (Lang.shared.isEnglish ? raw["nameEn"] as? String : nil) ?? raw["name"] as? String ?? id
            ok = raw["ok"] as? Bool
            speed = (raw["speed"] as? NSNumber)?.intValue
        }

        /// 「1.8 MB/s」「320 KB/s」「连不上」；还没测是 nil
        var speedText: String? {
            guard let ok else { return nil }
            guard ok, let speed else { return L("连不上") }
            return speed >= 1_000_000 ? String(format: "%.1f MB/s", Double(speed) / 1_000_000) : "\(max(1, speed / 1000)) KB/s"
        }
    }

    /// 正在安装 / 登录的那一家
    struct Run: Equatable {
        var agent: Row
        var phase: String          // install / login
        var termId: String?
        var key: String
        var failed: Int?           // 退出码（失败时）
        var finished = false       // 登录也走完了
        var skippedLogin = false   // 点了「稍后登录」
    }

    @State private var source: String?
    @State private var rows: [Row] = []
    @State private var loading = false
    @State private var error: String?
    @State private var os = ""
    @State private var run: Run?
    @State private var starting = false
    @State private var mirrors: [Mirror] = []
    @State private var mirror = "official"
    @State private var fastest: String?
    @State private var testing = false
    /// 这次打开面板已经测过速的电脑（每台自动测一次，之后点「重新测速」）
    @State private var tested: Set<String> = []

    private var devices: [SourceInfo] {
        model.sources.filter { $0.online && ($0.kind ?? "local") != "kiteline" }
    }

    var klBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let run {
                runView(run)
            } else {
                listView
            }
        }
        .task { if source == nil { pickDefault() }; await load() }
        // 打开时设备列表还没到（刚连上、刚启动）：到了再选一台读一次，免得停在「没有在线的电脑」；选中的那台下线了也换一台
        .klOnChange(of: devices.map(\.id)) {
            guard run == nil, source.map({ id in !devices.contains { $0.id == id } }) ?? true, !devices.isEmpty else { return }
            source = nil
            pickDefault()
            rows = []
            Task { await load() }
        }
        .klOnChange(of: run?.termId.flatMap { model.terminals.exits[$0] }) { _, code in
            guard let code else { return }
            Task { await finished(code: code) }
        }
    }

    // MARK: 列表

    private var listView: some View {
        VStack(alignment: .leading, spacing: 12) {
            if devices.count > 1 {
                // 设备一般就几台：直接平铺成一排标签，点一下切换（12-06 反馈：不要下拉，像 Tab 切换）
                VStack(alignment: .leading, spacing: 6) {
                    Text("安装到").font(.ui(.caption).weight(.medium)).foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(devices, id: \.id) { device in
                                deviceTab(device)
                            }
                        }
                        .padding(.vertical, 8).padding(.horizontal, 1)   // 留出 Mac 角标、描边的位置
                    }
                }
            }
            if mirrors.count > 1 {
                mirrorSection
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").font(.ui(.footnote)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if loading && rows.isEmpty {
                HStack { Spacer(); ProgressView().controlSize(.small); Spacer() }.padding(.vertical, 30)
            } else {
                let installed = rows.filter(\.installed)
                let missing = rows.filter { !$0.installed }
                if !installed.isEmpty {
                    section(L("已安装"), installed)
                }
                if !missing.isEmpty {
                    section(installed.isEmpty ? L("选择要安装的 Agent") : L("还可以安装"), missing)
                }
            }
        }
    }

    /// 下载源：平铺一排胶囊（同设备），每个写上测出的速度；最快的标出来。选了马上存到那台电脑上，之后的安装都用它
    private var mirrorSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("下载源").font(.ui(.caption).weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                if testing {
                    ProgressView().controlSize(.mini)
                    Text("正在测速…").font(.ui(.caption)).foregroundStyle(.secondary)
                } else {
                    Button(tested.contains(source ?? "") ? L("重新测速") : L("测速")) { Task { await testSpeed(force: true) } }
                        .buttonStyle(.plain).font(.ui(.caption).weight(.medium)).foregroundStyle(Theme.claude)
                        .disabled(starting)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(mirrors) { item in
                        ScopeChip(title: mirrorTitle(item), symbol: item.id == fastest ? "bolt.fill" : nil, selected: item.id == mirror) {
                            Task { await choose(item) }
                        }
                    }
                }
                .padding(.vertical, 8).padding(.horizontal, 1)
            }
            Text(mirrorNote).font(.ui(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func mirrorTitle(_ item: Mirror) -> String {
        guard let speed = item.speedText else { return item.name }
        return "\(item.name) · \(speed)"
    }

    private var mirrorNote: String {
        let names = rows.filter { $0.mirrorable }.prefix(3).map(\.name).joined(separator: L("、"))
        if mirror == "official" {
            if let fastest, fastest != "official", let name = mirrors.first(where: { $0.id == fastest })?.name,
               (mirrors.first { $0.id == "official" }?.speed ?? 0) < 1_000_000 {
                return L("官方源在这台电脑上较慢，建议改用「%@」。", name)
            }
            return L("按各 Agent 官方推荐的方式下载安装。")
        }
        return names.isEmpty ? L("有 npm 安装包的 Agent 会从所选镜像下载；其余仍按官方方式安装。")
            : L("%@ 等有 npm 安装包的 Agent 会从所选镜像下载；其余仍按官方方式安装。", names)
    }

    /// 选下载源：存到那台电脑上（watcher 的 setup-mirror.json），之后在那台上点「一键安装」都用它
    private func choose(_ item: Mirror) async {
        guard let source, item.id != mirror, !starting else { return }
        let previous = mirror
        mirror = item.id
        do {
            let reply = try await model.api.getSlow("/api/agent-setup", ["source": source, "mirror": item.id, "speed": "1"])
            guard source == self.source else { return }
            apply(reply)
        } catch {
            mirror = previous
            self.error = error.localizedDescription
        }
    }

    /// 在那台电脑上测各下载源的速度（约 10 秒；watcher 记 10 分钟，force 时重测）
    private func testSpeed(force: Bool) async {
        guard let source, !testing else { return }
        testing = true
        defer { testing = false }
        tested.insert(source)
        do {
            let reply = try await model.api.getSlow("/api/agent-setup", ["source": source, "speed": force ? "force" : "1"])
            guard source == self.source else { return }
            apply(reply)
        } catch {
            if source == self.source { self.error = L("测速失败：%@", error.localizedDescription) }
        }
    }

    private func apply(_ reply: [String: Any]) {
        let found = (reply["mirrors"] as? [[String: Any]] ?? []).compactMap(Mirror.init)
        if !found.isEmpty { mirrors = found }
        mirror = reply["mirror"] as? String ?? mirror
        fastest = reply["fastest"] as? String ?? fastest
    }

    /// 同项目页的设备筛选胶囊（ScopeChip，各端各自的选中样式）；点了立即换列表
    private func deviceTab(_ device: SourceInfo) -> some View {
        ScopeChip(title: device.name, symbol: (device.kind ?? "local") == "ssh" ? "server.rack" : "desktopcomputer",
                  selected: device.id == source) {
            guard device.id != source, !starting else { return }
            source = device.id
            rows = []
            mirrors = []
            fastest = nil
            Task { await load() }
        }
    }

    private func section(_ title: String, _ items: [Row]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.ui(.caption).weight(.medium)).foregroundStyle(.secondary)
            VStack(spacing: 0) {
                ForEach(items) { row in
                    rowView(row)
                    if row.id != items.last?.id { Divider().padding(.leading, 44) }
                }
            }
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func rowView(_ row: Row) -> some View {
        HStack(spacing: 10) {
            AgentGlyph(row.id, size: 18).frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(row.name).font(.ui(.subheadline).weight(.semibold))
                    if row.recommended && !row.installed {
                        Text("推荐").font(.ui(.caption2).weight(.medium)).foregroundStyle(Theme.claude)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Theme.claude.opacity(0.12), in: Capsule())
                    }
                }
                if !row.summary.isEmpty {
                    // 版本太旧时这里是「x 太旧，需要 y 以上……」：用橙色、全文显示，免得被截掉要升级到多少
                    Text(row.summary).font(.ui(.caption)).foregroundStyle(row.outdated ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                        .lineLimit(row.outdated ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if row.installed, row.outdated, row.canInstall {
                // 重新安装就是装最新版
                Button("升级") { Task { await start(row, phase: "install") } }
                    .setupButton(prominent: true)
                    .disabled(starting)
                    .help(L("重新安装最新版"))
            } else if row.installed {
                if row.loggedIn == true {
                    // 已登录：不再给「登录」按钮（12-06），要换账号从右键 / 长按菜单「重新登录」
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text("已登录").foregroundStyle(.secondary)
                    }
                    .font(.ui(.footnote).weight(.medium))
                    .help(L("已安装并已登录"))
                } else {
                    // 只有确定没登录（loggedIn == false）才给「登录」按钮；判断不了的（没有可靠的状态命令 / 老版本 watcher）不显示，
                    // 免得已经登录的也挂着「登录」（12-08 反馈：检测不到登录状态的就不显示登录），要登录从右键 / 长按菜单进
                    if row.login != nil, row.loggedIn == false {
                        Button("登录") { Task { await start(row, phase: "login") } }
                            .setupButton()
                            .disabled(starting)
                    } else {
                        // 没有登录这一步、或判断不了登录状态的：同「已登录」一样写字，不单放一个对号（对号只表示已登录，免得和「登录」按钮并排时看不懂）
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            Text("已安装").foregroundStyle(.secondary)
                        }
                        .font(.ui(.footnote).weight(.medium))
                    }
                }
            } else if row.canInstall {
                Button("一键安装") { Task { await start(row, phase: "install") } }
                    .setupButton(prominent: row.recommended)
                    .disabled(starting)
            } else if let url = row.appURL.flatMap(URL.init(string:)) {
                Button("前往下载") { openURL(url) }.setupButton()
                    .help(L("桌面应用需在那台电脑上下载安装"))
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .contentShape(Rectangle())
        .contextMenu {
            if row.installed, row.loggedIn != false, row.login != nil {
                Button { Task { await start(row, phase: "login") } } label: {
                    Label(row.loggedIn == true ? "重新登录" : "登录", systemImage: "person.crop.circle")
                }
            }
        }
    }

    // MARK: 安装 / 登录

    private func runView(_ run: Run) -> some View {
        let installing = run.phase == "install"
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                AgentGlyph(run.agent.id, size: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(installing ? L("安装 %@", run.agent.name) : L("登录 %@", run.agent.name)).font(.ui(.headline))
                    Text(L("在「%@」上", deviceName)).font(.ui(.caption)).foregroundStyle(.secondary)
                }
                Spacer()
            }
            steps(run)
            if let termId = run.termId, run.failed == nil || model.terminals.lists[run.key]?.contains(where: { $0.id == termId }) == true,
               !run.finished, model.terminals.exits[termId] == nil {
                TermScreen(key: run.key, id: termId, fontSize: 12, dark: scheme == .dark)
                    .frame(minHeight: 260, maxHeight: 320)
                    .background(TerminalColors.background(scheme))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(installing
                     ? L("安装过程中如需输入电脑的登录密码或确认，请直接在上方终端中输入。")
                     : (run.agent.loginNote ?? L("请按终端中的提示完成登录。如需在浏览器中打开链接，可在终端中点击或复制链接。完成后退出即可。")))
                    .font(.ui(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button(installing ? "停止安装" : "结束登录") {
                        let wasInstall = installing
                        Task {
                            await model.terminals.close(run.key, termId)
                            if wasInstall { self.run = nil; await load() } else { await finished(code: 0) }
                        }
                    }
                        .setupButton()
                }
            } else if let code = run.failed {
                Label(L("%@未完成（退出码 %@）。可以查看上面的输出后重试，或换一种安装方式。", installing ? L("安装") : L("登录"), "\(code)"),
                      systemImage: "xmark.octagon").foregroundStyle(.red).font(.ui(.subheadline))
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("返回") { self.run = nil; Task { await load() } }.setupButton()
                    Button("重试") { Task { await start(run.agent, phase: run.phase) } }.setupButton(prominent: true)
                }
            } else if run.finished || !installing {
                // 登录结束后按 watcher 重新查的登录状态说话：确定没登录就别报「已就绪」（12-08 实测直接点「结束登录」也显示已就绪）
                if run.agent.loggedIn == false && run.agent.login != nil {
                    Label(run.skippedLogin ? L("%@ 已安装，登录后即可使用；可以现在登录，也可以稍后再登录。", run.agent.name)
                                           : L("还没有检测到 %@ 已登录。可以重新登录，也可以稍后再登录。", run.agent.name),
                          systemImage: run.skippedLogin ? "checkmark.circle" : "exclamationmark.circle")
                        .foregroundStyle(run.skippedLogin ? Color.secondary : Color.orange).font(.ui(.subheadline))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Label(L("%@ 已就绪。之后在这台电脑上用它工作，会话会自动出现在 Kiteline 中。", run.agent.name), systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green).font(.ui(.subheadline)).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Spacer()
                    if run.agent.loggedIn == false && run.agent.login != nil {
                        Button(run.skippedLogin ? "登录" : "重新登录") { Task { await start(run.agent, phase: "login") } }.setupButton()
                            .disabled(starting)
                    } else {
                        Button("再装一个") { self.run = nil; Task { await load() } }.setupButton()
                    }
                    if let close { Button("完成") { close() }.setupButton(prominent: true) }
                }
            } else {
                // 装好了，下一步登录
                Label(L("%@ 已安装完成。", run.agent.name), systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.ui(.subheadline))
                Text(run.agent.loginNote ?? L("下一步登录你的账号，登录后即可开始使用。"))
                    .font(.ui(.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("稍后登录") { var done = run; done.finished = true; done.skippedLogin = true; self.run = done }.setupButton()
                    Button("登录 \(run.agent.name)") { Task { await start(run.agent, phase: "login") } }.setupButton(prominent: true)
                        .disabled(run.agent.login == nil || starting)
                }
            }
        }
    }

    /// 1 安装 → 2 登录 → 3 完成
    private func steps(_ run: Run) -> some View {
        let current = run.finished ? 3 : (run.phase == "login" ? (run.termId == nil || model.terminals.exits[run.termId ?? ""] != nil ? 3 : 2) : 1)
        let names = [L("安装"), L("登录"), L("完成")]
        return HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { index in
                let state = index + 1 < current ? 2 : (index + 1 == current ? 1 : 0)
                HStack(spacing: 4) {
                    Image(systemName: state == 2 ? "checkmark.circle.fill" : "\(index + 1).circle\(state == 1 ? ".fill" : "")")
                        .foregroundStyle(state == 0 ? Color.secondary : Theme.claude)
                    Text(names[index]).foregroundStyle(state == 0 ? .secondary : .primary)
                }
                .font(.ui(.caption).weight(state == 1 ? .semibold : .regular))
                if index < 2 { Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 18, height: 1) }
            }
        }
    }

    private var deviceName: String { devices.first { $0.id == source }?.name ?? model.sources.first { $0.id == source }?.name ?? L("本机") }

    private func pickDefault() {
        if let initialSource, devices.contains(where: { $0.id == initialSource }) { source = initialSource; return }
        source = devices.first { ($0.kind ?? "local") == "local" }?.id ?? devices.first?.id
    }

    private func load() async {
        guard let source else { error = L("没有在线的电脑"); return }
        loading = true
        defer { loading = false }
        do {
            let reply = try await model.api.get("/api/agent-setup", ["source": source, "auth": "1"])
            guard source == self.source else { return }   // 等回复期间已切到别的设备
            rows = (reply["agents"] as? [[String: Any]] ?? []).compactMap(Row.init)
            os = reply["os"] as? String ?? ""
            apply(reply)
            // 老版本 watcher 不给下载源：不显示这一节；新的每台电脑第一次打开时自动测一次速
            if mirrors.count > 1, !tested.contains(source) { Task { await testSpeed(force: false) } }
            error = rows.isEmpty ? L("这台电脑上的 Kiteline 组件版本较旧，请先更新后再试") : nil
        } catch {
            guard source == self.source else { return }
            self.error = error.localizedDescription
        }
    }

    private func start(_ row: Row, phase: String) async {
        guard let source, !starting else { return }
        starting = true
        defer { starting = false }
        let key = "\(source)#kl-setup-\(String(UUID().uuidString.prefix(8)).lowercased())"
        do {
            guard let term = try await model.terminals.openSetup(key, agent: row.id, phase: phase, cols: 96, rows: 22) else { return }
            run = Run(agent: row, phase: phase, termId: term.id, key: key)
        } catch {
            self.error = error.localizedDescription
            run = nil
        }
    }

    /// 终端跑完了：装好了去登录，没装好标失败；登录跑完就算完成
    private func finished(code: Int) async {
        guard var current = run, current.termId != nil else { return }
        let phase = current.phase
        await load()
        if phase == "install" {
            let installed = rows.first { $0.id == current.agent.id }
            if code == 0 || installed?.installed == true {
                if let installed { current.agent = installed }
                current.termId = nil
                current.failed = nil
                if current.agent.login == nil { current.finished = true }
            } else {
                current.failed = code
            }
        } else {
            // 换成重新查过登录状态的那一行，完成页据此判断是不是真登录上了
            if let fresh = rows.first(where: { $0.id == current.agent.id }) { current.agent = fresh }
            current.finished = true
            current.termId = nil
        }
        run = current
    }
}

#if KITELINE_MAC   // KitelineKit 只在给 Mac 编时才有（MacEmbed.swift）
/// Mac 主窗口、设置里用：和手机同一个面板（这台电脑自己的 MobileServer 当数据源）
public struct TarsAgentSetup: KLView {
    let source: String?
    let close: () -> Void
    public init(source: String? = nil, close: @escaping () -> Void) {
        self.source = source
        self.close = close
    }

    public var klBody: some View {
        if let model = KitelineKit.model {
            AgentSetupPanel(initialSource: source, close: close)
                .tint(Theme.claude)
                .environment(\.appModelSlot, model)
        } else {
            ProgressView()
        }
    }
}
#endif

private extension View {
    /// 面板里的按钮一律统一样式（kiteButton）：Mac 紧凑 26 高 / 12 号粗体；iPhone 上系统 bordered 小号，
    /// 字号同这一行的「已登录」（footnote 粗体）——不写的话系统按正文字号画，比 Agent 名字还大（12-06 截图）。同浏览器面板一行内的按钮
    func setupButton(prominent: Bool = false) -> some View {
        #if os(macOS)
        kiteButton(prominent: prominent)
        #else
        kiteButton(prominent: prominent).controlSize(.small).font(.ui(.footnote).weight(.semibold))
        #endif
    }
}
