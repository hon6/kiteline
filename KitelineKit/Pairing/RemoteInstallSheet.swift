import SwiftUI

#if !KITELINE_MAC
/// 「帮电脑安装 Kiteline」页（绑定页「尚未安装电脑端？」进来）：选局域网里开着 SSH 的电脑 → 输账号密码 → 一键装好并拿回配对码。
/// 拿到码交给绑定页按地址配对（done）。流程和脚本见 RemoteInstall.swift
struct RemoteInstallSheet: KLView {
    let done: (_ address: String, _ code: String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var finder = SSHFinder()
    @State private var picked: String?
    @State private var manual = ""
    @State private var user = ""
    @State private var password = ""
    @State private var running = false
    @State private var step: RemoteInstall.Step?
    @State private var error: String?
    @State private var showSetup = false
    @State private var task: Task<Void, Never>?
    @FocusState private var focus: Field?

    private enum Field { case address, user, password }

    private var address: String {
        let typed = manual.trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? (picked ?? "") : typed
    }
    private var ready: Bool { !address.isEmpty && !user.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty }

    var klBody: some View {
        ZStack(alignment: .topTrailing) {
            GlassBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("帮电脑安装 Kiteline").font(.appFixed(size: 24, weight: .semibold))
                        .frame(maxWidth: .infinity).padding(.top, 62)
                    Text("手机通过 SSH 连接同一网络中的 Mac 或 Linux 电脑，自动下载安装 Kiteline 并完成绑定。")
                        .font(.ui(.footnote)).foregroundStyle(Palette.secondary)
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)

                    if running || step != nil && error == nil {
                        progress.padding(.top, 24)
                    } else {
                        hostPicker.padding(.top, 22)
                        credentials.padding(.top, 18)
                        if let error {
                            Label(error, systemImage: "exclamationmark.circle")
                                .font(.ui(.footnote)).foregroundStyle(Palette.text)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 14)
                        }
                        PrimaryGlassButton(title: L("连接并安装")) { start() }
                            .disabled(!ready)
                            .opacity(ready ? 1 : 0.5)
                            .padding(.top, 18)
                        requirements.padding(.top, 22)
                        QuietButton(title: L("查看手动安装步骤")) { showSetup = true }
                            .frame(maxWidth: .infinity).padding(.top, 10).padding(.bottom, 30)
                    }
                }
                .frame(maxWidth: 460)
                .padding(.horizontal, 22)
                .frame(maxWidth: .infinity)
            }
            .klScrollDismissesKeyboard(.interactively)
            Button { task?.cancel(); dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).frame(width: 36, height: 36)
            }
            .buttonStyle(.steady(.plain))
            .liquidGlass(in: Circle(), interactive: true)
            .accessibilityLabel(L("关闭"))
            .padding(16)
        }
        .foregroundStyle(Palette.text)
        .environment(\.colorScheme, .dark)
        .animation(.klSmooth, value: finder.hosts)
        .animation(.klSmooth, value: running)
        .onAppear {
            finder.start()
            #if DEBUG
            // 模拟器实测（只在开发版）：KL_TEST_REMOTE_INSTALL="地址|用户名|密码" 自动填好并开始
            if let test = ProcessInfo.processInfo.environment["KL_TEST_REMOTE_INSTALL"]?.components(separatedBy: "|"), test.count == 3 {
                manual = test[0]; user = test[1]; password = test[2]
                start()
            }
            #endif
        }
        .onDisappear { finder.stop(); task?.cancel() }
        .sheet(isPresented: $showSetup) { DesktopSetupSheet() }
    }

    // MARK: 选电脑

    private var hostPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("选择电脑").font(.ui(.subheadline).weight(.semibold))
                if finder.scanning { ProgressView().controlSize(.small).tint(Palette.secondary) }
                Spacer()
            }
            if finder.hosts.isEmpty {
                Text(finder.scanning ? "正在查找当前网络中开启了 SSH 的电脑…" : "未找到开启 SSH 的电脑，可在下方直接输入地址。")
                    .font(.ui(.footnote)).foregroundStyle(Palette.secondary)
            } else {
                // 最多露出四行半，多了在框里滑：下面的账户和按钮不被挤出屏幕（键盘弹出时也看得到）
                ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(finder.hosts.enumerated()), id: \.element.id) { index, host in
                        if index > 0 { Rectangle().fill(Palette.hairline).frame(height: 0.5).padding(.leading, 48) }
                        let on = manual.trimmingCharacters(in: .whitespaces).isEmpty && picked == host.address
                        Button {
                            picked = host.address
                            manual = ""
                            Haptics.tap()
                            if user.isEmpty { focus = .user } else { focus = .password }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "desktopcomputer").foregroundStyle(Palette.secondary).frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(host.name).font(.ui(.callout)).lineLimit(1)
                                    let detail = [host.name != host.address ? host.address : nil,
                                                  host.windows ? L("Windows · 暂不支持") : (host.system.isEmpty ? nil : host.system)].compactMap { $0 }
                                    if !detail.isEmpty {
                                        Text(detail.joined(separator: " · ")).font(.ui(.caption)).foregroundStyle(Palette.tertiary)
                                    }
                                }
                                Spacer(minLength: 8)
                                if on { Image(systemName: "checkmark").font(.ui(.subheadline).weight(.semibold)).foregroundStyle(Palette.accent) }
                            }
                            .padding(.horizontal, 14).padding(.vertical, 11)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.steady(.plain))
                        .disabled(host.windows)
                        .opacity(host.windows ? 0.5 : 1)
                    }
                }
                }
                .frame(height: min(CGFloat(finder.hosts.count) * 57, 250))
                .liquidGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 0.5))
            }
            field(symbol: "network", prompt: L("或输入电脑地址，例如 192.168.1.10"), text: $manual, focused: .address)
        }
    }

    private var credentials: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("电脑的登录账户").font(.ui(.subheadline).weight(.semibold))
            field(symbol: "person", prompt: L("用户名"), text: $user, focused: .user)
            HStack(spacing: 10) {
                Image(systemName: "key").foregroundStyle(Palette.secondary).frame(width: 20)
                SecureField("", text: $password, prompt: Text("密码").foregroundStyle(Palette.tertiary))
                    .focused($focus, equals: .password)
                    .submitLabel(.go)
                    .onSubmit { if ready { start() } }
            }
            .font(.ui(.callout))
            .padding(.horizontal, 16).padding(.vertical, 13)
            .liquidGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 0.5))
            Text("密码仅用于这次安装，不会保存或上传。")
                .font(.ui(.caption)).foregroundStyle(Palette.tertiary)
        }
    }

    private func field(symbol: String, prompt: String, text: Binding<String>, focused: Field) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(Palette.secondary).frame(width: 20)
            TextField("", text: text, prompt: Text(prompt).foregroundStyle(Palette.tertiary))
                .keyboardType(focused == .address ? .URL : .asciiCapable)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: focused)
                .submitLabel(.next)
                .onSubmit { focus = focused == .address ? .user : .password }
        }
        .font(.ui(.callout))
        .padding(.horizontal, 16).padding(.vertical, 13)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 0.5))
    }

    private var requirements: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("使用前请确认").font(.ui(.footnote).weight(.semibold)).foregroundStyle(Palette.secondary)
            requirement("Mac：在「系统设置 › 通用 › 共享」中打开「远程登录」，并保持已登录桌面。")
            requirement("Linux：已安装并启动 openssh-server。")
            requirement("Windows 暂不支持远程安装，请在电脑上下载安装。")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 0.5))
    }

    private func requirement(_ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(Palette.tertiary).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }
            Text(text).font(.ui(.footnote)).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 进度

    private var progress: some View {
        let all = RemoteInstall.Step.allCases
        let current = step.flatMap { all.firstIndex(of: $0) } ?? 0
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(all.enumerated()), id: \.element) { index, item in
                HStack(spacing: 12) {
                    ZStack {
                        if index < current {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.accent)
                        } else if index == current {
                            ProgressView().controlSize(.small).tint(Palette.accent)
                        } else {
                            Circle().strokeBorder(Palette.hairline, lineWidth: 1).frame(width: 16, height: 16)
                        }
                    }
                    .frame(width: 22)
                    Text(item.title).font(.ui(.callout)).foregroundStyle(index <= current ? Palette.text : Palette.tertiary)
                }
            }
            Text("下载和安装需要一两分钟，请保持本页打开。")
                .font(.ui(.footnote)).foregroundStyle(Palette.tertiary).padding(.top, 4)
            QuietButton(title: L("取消")) { task?.cancel() }.frame(maxWidth: .infinity)
        }
        .padding(18)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 0.5))
    }

    // MARK: 安装

    private func start() {
        guard ready, !running else { return }
        focus = nil
        error = nil
        step = .connect
        running = true
        let host = address, user = user.trimmingCharacters(in: .whitespaces), password = password
        task = Task {
            do {
                let result = try await RemoteInstall.install(host: host, user: user, password: password) { value in
                    Task { @MainActor in step = value }
                }
                Haptics.success()
                running = false
                dismiss()
                done(result.address, result.code)
            } catch {
                running = false
                step = nil
                self.error = Task.isCancelled ? nil : error.localizedDescription
            }
        }
    }
}
#endif
