import AppKit
import SwiftUI
import KitelineKit

/// 来源页的「添加设备 / Agent」引导（12-05 反馈：新用户上手门槛要低，添加都走引导）：
/// 第一步选类型 —— 在电脑上安装 Agent / Linux、Mac 服务器（SSH）/ 另一台 Kiteline 电脑；之后各走各的几步。
/// 会话列表空着时的「添加设备 / Agent」按钮也打开它（SourcesGuide.shared.open）
final class SourcesGuide: ObservableObject {
    static let shared = SourcesGuide()
    enum Step: Equatable { case choose, agents, ssh, peer }
    /// 非空 = 来源页弹出引导，并停在这一步
    @Published var step: Step?

    /// 打开设置的来源页并弹出引导
    static func open(_ step: Step = .choose) {
        SettingsWindowController.shared.show(tab: .sources)
        DispatchQueue.main.async { shared.step = step }
    }
}

struct AddSourceWizard: KLView {
    @ObservedObject var guide = SourcesGuide.shared

    var klBody: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            switch guide.step ?? .choose {
            case .choose: chooser
            case .agents:
                // Agent 一多（已安装 + 还可以安装）就比屏幕高：面板最高只到屏幕高减一点，里面要能滚（12-22 截图：无法滚动）。
                // 标题行留在外面不跟着滚
                ScrollView(.vertical) {
                    TarsAgentSetup { guide.step = nil }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(.trailing, 4)   // 别让滚动条压住行尾的「已登录」按钮
                }
                .frame(minHeight: 360, alignment: .top)
            case .ssh: SSHAddFlow { guide.step = nil }
            case .peer: AddPeerCard { guide.step = nil }
            }
        }
        .padding(22)
        .frame(width: 600, alignment: .topLeading)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            if guide.step != .choose {
                Button { guide.step = .choose } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.borderless)
                    .help("返回")
                    .padding(.top, 3)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.app(size: 16, weight: .semibold))
                Text(subtitle).font(.app(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button { guide.step = nil } label: { Image(systemName: "xmark").font(.app(size: 11, weight: .semibold)) }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("关闭")
        }
    }

    private var title: String {
        switch guide.step ?? .choose {
        case .choose: return L("添加设备 / Agent")
        case .agents: return L("一键安装 Agent")
        case .ssh: return L("添加 Linux / Mac 服务器")
        case .peer: return L("添加另一台 Kiteline 电脑")
        }
    }

    private var subtitle: String {
        switch guide.step ?? .choose {
        case .choose: return L("Kiteline 会自动发现这些设备上的 Agent 会话，让你在手机和电脑上随时查看、回复和审批。请选择要添加的类型：")
        case .agents: return L("选择要安装的编程 Agent。安装使用各家官方推荐的方式，在终端中进行，过程清晰可见；安装完成后会引导你登录。")
        case .ssh: return L("填写服务器的用户名、地址和密码，Kiteline 会先连接检查，再一键配置免密登录。密码只用于这一次连接，不会被保存。")
        case .peer: return L("把另一台装了 Kiteline 的电脑加进来，在这里查看并操作它的会话。")
        }
    }

    private var chooser: some View {
        VStack(spacing: 10) {
            option("sparkles", L("在电脑上安装 Agent"),
                   L("还没有 Agent？一键安装 Claude Code、Codex 等，并引导登录。"), recommended: true) { guide.step = .agents }
            option("server.rack", L("Linux / Mac 服务器（SSH）"),
                   L("在服务器上运行 Agent？填写用户名、IP 和密码即可连接，可一键配置免密登录。")) { guide.step = .ssh }
            option("desktopcomputer", L("另一台 Kiteline 电脑"),
                   L("用对方电脑「手机访问」页上的 6 位验证码互联，合并查看两台电脑的会话。")) { guide.step = .peer }
        }
    }

    private func option(_ symbol: String, _ title: String, _ text: String, recommended: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.app(size: 18))
                    .foregroundStyle(recommended ? Color.tarsBrand : Color.primary)
                    .frame(width: 40, height: 40)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title).font(.app(size: 13.5, weight: .semibold))
                        if recommended {
                            Text("新用户推荐").font(.app(size: 10.5, weight: .medium)).foregroundStyle(Color.tarsBrand)
                                .padding(.horizontal, 6).padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.tarsBrand.opacity(0.12)))
                        }
                    }
                    Text(text).font(.app(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.app(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.035)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).hairlineBorder(Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }
}

/// SSH 服务器三步：填信息 → 连接检查 → 一键免密并添加
struct SSHAddFlow: KLView {
    var done: () -> Void
    @State private var user = ""
    @State private var host = ""
    @State private var port = ""
    @State private var password = ""
    @State private var name = ""
    @State private var stage = 0          // 0 填写 / 1 已用密码连上，等一键免密
    @State private var busy = false
    @State private var message = ""
    @State private var failed = false

    private var target: SSHSetup.Target {
        var h = host.trimmingCharacters(in: .whitespaces)
        var u = user.trimmingCharacters(in: .whitespaces)
        if let at = h.lastIndex(of: "@"), u.isEmpty { u = String(h[..<at]); h = String(h[h.index(after: at)...]) }
        return SSHSetup.Target(user: u, host: h, port: Int(port.trimmingCharacters(in: .whitespaces)).flatMap { $0 == 22 ? nil : $0 })
    }

    var klBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            steps
            if stage == 0 { form } else { connected }
            if !message.isEmpty {
                Label(message, systemImage: failed ? "exclamationmark.triangle" : "info.circle")
                    .font(.app(size: 12)).foregroundStyle(failed ? Color.red : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var steps: some View {
        HStack(spacing: 6) {
            ForEach(Array([L("填写信息"), L("连接检查"), L("免密登录")].enumerated()), id: \.offset) { index, text in
                let current = stage == 0 ? (busy ? 1 : 0) : 2
                HStack(spacing: 4) {
                    Image(systemName: index < current ? "checkmark.circle.fill" : "\(index + 1).circle\(index == current ? ".fill" : "")")
                        .foregroundStyle(index <= current ? Color.tarsBrand : Color.secondary)
                    Text(text).foregroundStyle(index <= current ? .primary : .secondary)
                }
                .font(.app(size: 11.5, weight: index == current ? .semibold : .regular))
                if index < 2 { Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 18, height: 1) }
            }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                field("用户名") { TextField("如 root、ubuntu", text: $user) }
                field("IP 或域名") {
                    HStack(spacing: 8) {
                        TextField("如 192.168.1.20", text: $host)
                        Text("端口").foregroundStyle(.secondary)
                        TextField("22", text: $port).frame(width: 60)
                    }
                }
                field("密码") { SecureField("服务器的登录密码（已配置免密时可不填）", text: $password) }
                field("显示名") { TextField("可选，如「公司服务器」", text: $name) }
            }
            .font(.app(size: 12.5))
            .textFieldStyle(.roundedBorder)
            Text("服务器需已开启 SSH 并安装 python3（大多数 Linux 发行版和 macOS 自带）。")
                .font(.app(size: 11.5)).foregroundStyle(.tertiary)
            HStack {
                Spacer()
                Button("取消", action: done).tarsButton()
                Button(busy ? "正在连接…" : "连接") { connect() }
                    .tarsButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
                    .disabled(busy || target.host.isEmpty)
            }
        }
    }

    /// 一行：左边标签（右对齐、固定宽），右边输入框（不用 Grid：macOS 13 才有）
    private func field<Content: View>(_ label: LocalizedStringKey, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(label).frame(width: 72, alignment: .trailing)
            content()
        }
    }

    private var connected: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.app(size: 18))
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("已连接 %@", target.destination)).font(.app(size: 13, weight: .semibold))
                    Text("密码正确，服务器环境满足要求。").font(.app(size: 11.5)).foregroundStyle(.secondary)
                }
            }
            Text("Kiteline 需要免密登录才能持续连接这台服务器。点「一键免密并添加」会把本机的 SSH 公钥（~/.ssh/id_ed25519.pub，没有时自动生成）加入服务器的 ~/.ssh/authorized_keys，之后 Kiteline 和 VS Code 都能免密连接。")
                .font(.app(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("返回修改") { stage = 0; message = ""; failed = false }.tarsButton()
                Spacer()
                Button(busy ? "正在配置…" : "一键免密并添加") { trust() }
                    .tarsButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
                    .disabled(busy)
            }
        }
        .tarsCard(padding: 14)
    }

    private func connect() {
        let t = target
        busy = true; failed = false
        message = L("正在通过 ssh 连接 %@…", t.destination)
        SSHSetup.check(t, password: password) { result in
            busy = false
            switch result {
            case .success(.keyless):
                message = L("这台服务器已可免密登录，正在添加…")
                add()
            case .success(.password):
                message = ""
                stage = 1
            case .failure(let error):
                failed = true
                message = error.description
            }
        }
    }

    private func trust() {
        busy = true; failed = false
        message = L("正在配置免密登录…")
        SSHSetup.installKey(target, password: password) { result in
            switch result {
            case .success:
                password = ""
                message = L("免密登录已配置，正在添加…")
                add()
            case .failure(let error):
                busy = false
                failed = true
                message = error.description
            }
        }
    }

    private func add() {
        let t = target
        busy = true
        AppState.shared.addSSHSource(host: t.destination, name: name.trimmingCharacters(in: .whitespaces), port: t.port) { result in
            busy = false
            switch result {
            case .success:
                password = ""
                KitelineKit.flash(L("已添加「%@」，首次连接会自动部署观察器", name.isEmpty ? t.destination : name))
                done()
            case .failure(let error):
                failed = true
                message = L("无法连接：%@", error.description)
            }
        }
    }
}

// MARK: - 会话列表空着时的引导

/// 各台在线设备上有没有装好的 agent（会话列表空着时判断要不要引导「添加设备 / Agent」）。
/// 问各台 watcher 的 agent_setup；老版本 watcher 不认的当作「有」（不乱引导）。空列表显示着时 30 秒再问一次
final class AgentPresence: ObservableObject {
    static let shared = AgentPresence()
    /// nil = 还没问到
    @Published private(set) var hasAgent: Bool?
    private var asking = false
    private var askedAt = Date.distantPast

    /// 自测截图用：当作已经问过、结果就是这个（30 秒内不再去问）
    func pretend(_ value: Bool) { hasAgent = value; askedAt = Date() }

    func refresh(force: Bool = false) {
        guard !asking, force || Date().timeIntervalSince(askedAt) > 30 else { return }
        let live = AppState.shared.config.sources.filter { $0.enabled && $0.kind != .kiteline }
            .compactMap { AppState.shared.source(withId: $0.id) }.filter { $0.state.isLive }
        guard !live.isEmpty else {
            // 一台在线的都没有（本机的观察器还没起来）：先不下结论
            return
        }
        asking = true
        askedAt = Date()
        let group = DispatchGroup()
        var found = false, unknown = false
        for connection in live {
            group.enter()
            connection.request(["cmd": "agent_setup"], timeout: 20) { result in
                switch result {
                case .success(let reply):
                    let agents = reply["agents"] as? [[String: Any]] ?? []
                    if agents.contains(where: { $0["installed"] as? Bool == true }) { found = true }
                case .failure:
                    unknown = true
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            self.asking = false
            self.hasAgent = found || unknown
        }
    }
}

/// 会话列表空着时居中显示（12-05）：没有 agent / 设备 → 「添加设备 / Agent」（打开来源页的引导）；
/// 没有项目 → 「打开项目」；都有 → 原来的提示 + 「打开项目」
struct EmptySessionsGuide: KLView {
    @ObservedObject var model: KitelineModel
    @ObservedObject var presence = AgentPresence.shared
    @ObservedObject var projects = ProjectsModel.shared
    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var klBody: some View {
        VStack(spacing: 12) {
            if presence.hasAgent == false {
                card("sparkles", L("还没有可用的 Agent"),
                     L("安装 Claude Code、Codex 等编程 Agent，或添加一台已经装好 Agent 的服务器、电脑。"),
                     L("添加设备 / Agent")) { SourcesGuide.open(.choose) }
            } else if projects.loaded && projects.projects.isEmpty {
                card("folder.badge.plus", L("还没有项目"),
                     L("打开电脑上的一个项目文件夹，选择 Agent，开始第一个任务。"),
                     L("打开项目")) { model.showOpenProject = true }
                Button("添加设备 / Agent") { SourcesGuide.open(.choose) }
                    .buttonStyle(.borderless).font(.app(size: 11.5)).foregroundStyle(.secondary)
            } else {
                card("moon.stars", L("没有运行中的会话"),
                     L("打开一个项目开始新任务；在 VS Code 或终端中运行的 Agent 会话也会自动出现在这里。"),
                     L("打开项目")) { model.showOpenProject = true }
                Button("添加设备 / Agent") { SourcesGuide.open(.choose) }
                    .buttonStyle(.borderless).font(.app(size: 11.5)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: 280)
        .onAppear {
            presence.refresh(force: presence.hasAgent != true)
            if !projects.loaded { projects.load() }
        }
        .onReceive(timer) { _ in presence.refresh() }
        .klOnChange(of: model.sources.filter(\.online).count) { _, _ in presence.refresh(force: true) }
    }

    private func card(_ symbol: String, _ title: String, _ text: String, _ action: String, perform: @escaping () -> Void) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.app(size: 26, weight: .light)).foregroundStyle(.secondary)
            Text(title).font(.app(size: 13.5, weight: .semibold))
            Text(text).font(.app(size: 11.5)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .lineLimit(nil)   // 经典版排在侧栏列表里（列表行默认只排一行）也要看全
                .fixedSize(horizontal: false, vertical: true)
            Button(action, action: perform).tarsButton(prominent: true).padding(.top, 2)
        }
    }
}
