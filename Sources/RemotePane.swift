import AppKit
import SwiftUI
import KitelineKit

/// 设置 → 远程访问：点对点直连 + 中继兜底，不需要账号。这里开关、填自建中继、看哪些手机能远程连
struct RemotePane: KLView {
    @StateObject private var model = RemoteModel()
    @State private var relay = AppState.shared.config.mobile.relayURL
    @State private var showLogs = false

    var klBody: some View {
        Form {
            Section {
                Toggle("开启远程访问", isOn: Binding(get: { model.enabled }, set: { model.setEnabled($0) }))
            } footer: {
                Text("手机不在同一 Wi-Fi 时（如办公室、外出、4G/5G 网络）也能连接这台 Mac。优先直连，无法直连时经中继转发；全程端到端加密，中继无法查看内容。无需注册账号。")
                    .foregroundStyle(.secondary)
            }
            if model.enabled {
                Section("状态") {
                    KLLabeledContent("连接") {
                        HStack(spacing: 6) {
                            Circle().fill(model.status.online ? Color.green : (model.status.state == "starting" ? .orange : .red))
                                .frame(width: 8, height: 8)
                            Text(label)
                        }
                    }
                    if let relay = model.status.relay, !relay.isEmpty {
                        KLLabeledContent("中继", value: relay.replacingOccurrences(of: ".link./", with: ".link").replacingOccurrences(of: "https://", with: ""))
                    }
                    if let error = model.status.error, !error.isEmpty {
                        Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    }
                    KLLabeledContent("可远程连接的手机") {
                        Text(model.phones.isEmpty ? L("暂无（在同一 Wi-Fi 下完成配对后显示）") : model.phones.joined(separator: "、"))
                            .foregroundStyle(model.phones.isEmpty ? .secondary : .primary)
                    }
                    HStack {
                        Spacer()
                        Button("查看日志") { showLogs = true }
                    }
                }
                Section {
                    TextField("中继地址", text: $relay, prompt: Text("留空则使用 Kiteline 中继（tars.betac.cn）"))
                    HStack {
                        Spacer()
                        Button("应用") { model.setRelay(relay) }
                            .disabled(relay.trimmingCharacters(in: .whitespaces) == AppState.shared.config.mobile.relayURL)
                    }
                } header: {
                    Text("中继服务器")
                } footer: {
                    Text("无法直连时经中继转发，中继仅转发加密数据，无法查看内容。默认使用 Kiteline 官方中继（上海）；如需使用自建中继，请填写其地址，例如 https://relay.example.com。修改后，手机将在下次连接时自动切换。")
                        .foregroundStyle(.secondary)
                }
                peerRelaySection
            }
        }
        .klFormStyleGrouped()
        .frame(width: SettingsWindowController.width)
        .onAppear { model.reload() }
        .sheetPanel(isPresented: $showLogs) {
            VStack(alignment: .leading, spacing: 10) {
                Text("远程访问日志").font(.app(size: 13, weight: .bold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .panelDragArea()
                ScrollView {
                    Text(P2P.shared.logs.isEmpty ? L("（暂无日志）") : P2P.shared.logs)
                        .font(.app(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack { Spacer(); Button("关闭") { showLogs = false }.keyboardShortcut(.defaultAction).tarsButton() }
            }
            .padding(16)
            .panelFrame(width: 640, height: 420)
        }
    }

    /// 电脑之间经中继（多 agent 协作第三期）：这台电脑的 Kiteline Pro 状态和开通引导。电脑端不卖，在 iPhone / 小程序上买过就算
    private var peerRelaySection: some View {
        Section {
            KLLabeledContent("Kiteline Pro") {
                HStack(spacing: 6) {
                    Circle().fill(model.pro ? Color.green : Color.secondary.opacity(0.5)).frame(width: 8, height: 8)
                    Text(model.pro ? L("已开通，有效期至 %@", model.untilText) : L("未开通"))
                }
            }
            if !model.pro {
                HStack(alignment: .top, spacing: 14) {
                    if let url = ProPass.shared.bindCodeURL {
                        AsyncImage(url: url) { phase in
                            if let image = phase.image {
                                image.resizable().interpolation(.high).scaledToFit()
                            } else {
                                // 取不到小程序码（没联网、服务器暂时不可用）：写明，别留一块空白
                                RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08))
                                    .overlay(Text(phase.error == nil ? L("正在加载小程序码…") : L("小程序码加载失败，请点「刷新状态」重试"))
                                        .font(.app(size: 10.5)).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(8))
                            }
                        }
                        .id(model.checking ? "loading" : url.absoluteString)
                        .frame(width: 112, height: 112)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("开通方式").font(.app(size: 12, weight: .semibold))
                        Text("1. 已在 iPhone 或 iPad 上订阅：打开 Kiteline 连接这台电脑一次，即自动开通。")
                        Text("2. 已在微信小程序中订阅：在小程序中连接这台电脑一次，即自动开通。")
                        Text("3. 尚未订阅：用微信扫描左侧小程序码，订阅后即为这台电脑开通。")
                    }
                    .font(.app(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
            }
            HStack {
                if let error = model.proError, !error.isEmpty, !model.pro {
                    Text(error).font(.app(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                Button(model.checking ? L("正在查询…") : L("刷新状态")) { model.refreshPro() }
                    .disabled(model.checking)
            }
        } header: {
            Text("电脑之间经中继")
        } footer: {
            Text("互联的电脑在同一网络中，或可通过公网地址、自建组网直接连接时，免费使用。都无法直接连接时，经 Kiteline 中继连接（端到端加密），需要 Kiteline Pro。电脑端不单独购买，在 iPhone、iPad 或微信小程序上订阅即可。")
                .foregroundStyle(.secondary)
        }
    }

    private var label: String {
        switch model.status.state {
        case "online": return L("已连接，手机可通过外部网络连接")
        case "starting": return L("正在连接中继…")
        case "error": return L("出错")
        default: return L("未运行")
        }
    }
}

/// 把远程访问的状态接给 SwiftUI
final class RemoteModel: ObservableObject {
    @Published var status = P2P.shared.status
    @Published var enabled = AppState.shared.config.mobile.remoteEnabled
    @Published var phones: [String] = []
    @Published var pro = ProPass.shared.isPro
    @Published var untilText = ""
    @Published var proError: String?
    @Published var checking = false

    init() {
        P2P.shared.onChange = { [weak self] status in self?.status = status }
        ProPass.shared.onChange = { [weak self] in self?.reload() }
        reload()
        ProPass.shared.refresh(force: false) { [weak self] _ in self?.reload() }
    }

    func reload() {
        status = P2P.shared.status
        phones = DeviceStore.shared.all.filter { $0.p2pId != nil }.map(\.name)
        pro = ProPass.shared.isPro
        untilText = ProPass.shared.until.map { DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .none) } ?? ""
        proError = ProPass.shared.lastError
    }

    func refreshPro() {
        checking = true
        ProPass.shared.refresh(force: true) { [weak self] _ in
            self?.checking = false
            self?.reload()
        }
    }

    func setEnabled(_ on: Bool) {
        AppState.shared.updatePreferences { $0.mobile.remoteEnabled = on }
        enabled = on
        let mobile = AppState.shared.config.mobile
        if on { P2P.shared.start(relay: mobile.effectiveRelay, httpsPort: mobile.effectiveHTTPSPort) } else { P2P.shared.stop() }
    }

    func setRelay(_ relay: String) {
        let clean = relay.trimmingCharacters(in: .whitespacesAndNewlines)
        AppState.shared.updatePreferences { $0.mobile.relayURL = clean }
        let mobile = AppState.shared.config.mobile
        if mobile.remoteEnabled { P2P.shared.start(relay: mobile.effectiveRelay, httpsPort: mobile.effectiveHTTPSPort) }
    }
}
