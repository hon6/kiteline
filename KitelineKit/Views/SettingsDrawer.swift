#if os(iOS) && !KITELINE_MAC
import SwiftUI

/// 左侧抽屉「我」（11-29 改版）：第一层是头像、电脑（运行环境直接改）和一张分类卡片；点分类左右滑进二级页（11-29 用户改主意：还是要二级），
/// 二级页里是这一类的全部选项，能直接改。
///   顶上：头像、名字、Pro，右上角「绑定电脑」（扫码添加另一台 Kiteline 电脑）
///   电脑：各台电脑一块，细线隔开；每台下面「Claude Code 运行环境」（VS Code / CLI 后台）、
///         当前 VS Code 几个 / CLI 几个会话；VS Code 里有会话时叹号提示要开着 VS Code 窗口，选了 CLI 后台时提示里有「转到 CLI」（先确认）
///   已配对的设备、就绪检查、通知、对话、外观与语言、隐私与存储、订阅、关于，最底下断开配对
///   时间、开关、选项都在行上直接改；长列表（通知记录、定时任务、操作记录、更新记录）原地展开最近几条。
///   要打字、要扫码的（改名字、Bark 地址、快捷短语、选文件夹……）弹各自原来的小面板，不推页面
struct SettingsDrawer: KLView {
    @EnvModel private var model
    @Environment(\.openURL) private var openURL
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage(KeepAwake.key) private var keepAwake = true
    @AppStorage(PeerPrefs.flightsKey) private var flights = true
    @AppStorage(PeerPrefs.cardsKey) private var peerCards = true
    @State private var info = MacInfo()
    @State private var bark = BarkConfig()
    @State private var readiness: [ReadinessItem]?
    @State private var devices: [PairedDevice] = []
    @State private var liveOn = LiveActivities.shared.enabled
    @State private var storageUsed = ""
    @State private var panel: DrawerPanel?
    @State private var addingDevice = false
    @State private var confirmUnpair = false
    @State private var revoking: PairedDevice?
    @State private var removingLinked: LinkedStatus?
    @State private var moving: SourceInfo?
    @State private var pushing: String?
    @State private var open: Set<String> = []
    @State private var inbox: [InboxEntry]?
    @State private var schedules: [ScheduleTask]?
    @State private var audit: [AuditEntry]?
    @State private var releases: [ChangelogRelease]?

    /// 二级页（11-29 反馈：设置还是分二级，子选项放到二级页里）：nil = 第一层
    @State private var page: DrawerPage?
    @Environment(\.drawerShown) private var drawerShown
    /// 二级页往右滑返回时手指拖了多远
    @State private var backDrag: CGFloat = 0
    @State private var paneWidth: CGFloat = 320
    private var backProgress: CGFloat { min(1, backDrag / max(1, paneWidth)) }

    var klBody: some View {
        ZStack(alignment: .top) {
            // 往右滑返回时第一层从左边跟着露出来（同系统导航的手势返回）
            if page == nil || backDrag > 0 {
                topPage
                    .offset(x: page == nil ? 0 : -60 * (1 - backProgress))
                    .opacity(page == nil ? 1 : 0.3 + 0.7 * backProgress)
                    .allowsHitTesting(page == nil)
                    .transition(.asymmetric(insertion: .move(edge: .leading).combined(with: .opacity),
                                            removal: .move(edge: .leading).combined(with: .opacity)))
            }
            if let page {
                subPage(page)
                    .modifier(SwipeBack(drag: $backDrag) { withAnimation(Liquid.flow) { self.page = nil; backDrag = 0 } })
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                            removal: .move(edge: .trailing).combined(with: .opacity)))
            }
        }
        .klOnGeometryChange(for: CGFloat.self) { $0.size.width } action: { paneWidth = $0 }
        .preference(key: DrawerSubPageKey.self, value: page != nil)
        .clipped()
        // 抽屉收起后再拉出来回到第一层
        .klOnChange(of: drawerShown) { _, shown in if !shown { page = nil; backDrag = 0 } }
        .task { restore(); await load() }
        .sheet(item: $panel) { panel in
            KLNavigationStack { panel.view }
                .environment(\.appModelSlot, model)
        }
        .fullScreenCover(isPresented: $addingDevice) { PairView(adding: { try await model.addLinked($0) }) }
        .confirmationDialog("断开后需要重新扫码配对", isPresented: $confirmUnpair, titleVisibility: .visible) {
            Button("断开配对", role: .destructive) { MacStore.shared.forget() }
        }
        .confirmationDialog(L("停用「%@」", revoking?.name ?? ""), isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }),
                            titleVisibility: .visible, presenting: revoking) { device in
            Button("停用", role: .destructive) { Task { await revoke(device) } }
        } message: { _ in Text("停用后这台设备需要重新扫码配对。") }
        .confirmationDialog(L("移除「%@」", removingLinked?.name ?? ""), isPresented: Binding(get: { removingLinked != nil }, set: { if !$0 { removingLinked = nil } }),
                            titleVisibility: .visible, presenting: removingLinked) { item in
            Button("移除", role: .destructive) { model.removeLinked(item.id) }
        } message: { _ in Text("移除后这台电脑上的会话不再显示在手机上；需要时可重新添加。") }
        .alert(L("转到 CLI 后台运行？"), isPresented: Binding(get: { moving != nil }, set: { if !$0 { moving = nil } }), presenting: moving) { source in
            Button("取消", role: .cancel) {}
            Button("转换") { Task { await moveToCLI(source) } }
        } message: { source in
            let count = vsSessions(source).count
            Text(L("「%@」上有 %lld 个 Claude Code 会话在 VS Code 里，转换后不再需要开着 VS Code 窗口。正在处理中的会话请等这一轮完成后再转。", source.name, count))
        }
    }

    // MARK: 第一层、二级页

    /// 第一层：头像、电脑（运行环境直接改），下面一张卡片列各个分类（图标、名字、一句状态、›），最底下断开配对
    private var topPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                header
                // 11-29 反馈：第一层别收得太狠——内容多、要再点进去的（电脑、已配对的设备、就绪检查、隐私与存储）收成二级，
                // 通知、对话、外观、订阅、关于照原来直接摊在第一层
                VStack(spacing: 0) {
                    ForEach(Array(DrawerPage.nested.enumerated()), id: \.element) { index, item in
                        if index > 0 { Divider().padding(.leading, 40) }
                        Button { go(item) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: item.symbol).font(.app(size: 16, weight: .medium)).foregroundStyle(.secondary)
                                    .frame(width: 22)
                                Text(item.title).font(.ui(.subheadline)).foregroundStyle(.primary).lineLimit(1)
                                Spacer(minLength: 6)
                                let value = summary(item)
                                Text(value.text).font(.ui(.footnote)).foregroundStyle(value.warn ? Color.orange : .secondary).lineLimit(1)
                                Image(systemName: "chevron.right").font(.ui(.caption).weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(LiquidPressStyle(scale: 0.98))
                    }
                }
                .padding(.horizontal, 12)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.top, 8)
                notifications
                conversation
                appearanceSection
                subscription
                about
                danger
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
    }

    /// 二级页：顶上「‹」+ 分类名，下面是这一类的全部选项（同原来展开在抽屉里的那块）
    private func subPage(_ item: DrawerPage) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { go(nil) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.left").font(.app(size: 15, weight: .semibold))
                        .frame(width: 34, height: 34)
                        .background(Color.primary.opacity(0.06), in: Circle())
                    Text(item.title).font(.ui(.title3).weight(.bold))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.primary)
                .contentShape(Rectangle())
            }
            .buttonStyle(LiquidPressStyle(scale: 0.97))
            .accessibilityLabel(Text("返回"))
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    switch item {
                    case .computers: computers
                    case .devices: pairedDevices
                    case .readiness: readinessSection
                    case .notifications: notifications
                    case .conversation: conversation
                    case .appearance: appearanceSection
                    case .privacy: privacy
                    case .subscription: subscription
                    case .about: about
                    case .inbox: inboxPage
                    case .schedules: schedulesPage
                    case .changelog: changelogPage
                    }
                }
                .environment(\.drawerSectionHeads, false)
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 30)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func go(_ next: DrawerPage?) {
        Haptics.tap()
        withAnimation(Liquid.flow) { page = next; backDrag = 0 }
    }

    /// 第一层每一类右边那句：几台设备、几项要处理、免打扰时段、占用空间、订阅状态、版本
    private func summary(_ item: DrawerPage) -> (text: String, warn: Bool) {
        switch item {
        case .computers:
            let total = model.sources.count + model.linkedStatus.count
            let offline = model.sources.filter { !$0.online }.count + model.linkedStatus.filter { !$0.online }.count
            return (offline > 0 ? L("%lld 台离线", count: offline) : total == 0 ? "" : L("%lld 台", count: total), offline > 0)
        case .devices: return (devices.isEmpty ? "" : L("%lld 台", count: devices.count), false)
        case .readiness:
            guard let readiness else { return ("", false) }
            let bad = readiness.filter { $0.level != "ok" }.count
            return (bad == 0 ? L("全部正常") : L("%lld 项要处理", count: bad), bad > 0)
        case .notifications: return (info.quietStart.isEmpty ? "" : L("免打扰 %@–%@", info.quietStart, info.quietEnd), false)
        case .conversation: return ("", false)
        case .appearance: return ([("light", L("浅色")), ("dark", L("深色"))].first { $0.0 == appearance }?.1 ?? L("跟随系统"), false)
        case .privacy: return (storageUsed, false)
        case .subscription:
            let store = Store.shared
            // 演示模式里 isPro 也是真：别显示「开发版」（App Store 版的演示里会让人困惑）
            return (MacStore.shared.isDemo ? L("演示中") : store.entitled ? L("已订阅") : (store.isPro ? L("开发版") : L("免费版")), false)
        case .inbox: return (inbox.map { L("%lld 条", count: $0.count) } ?? "", false)
        case .schedules: return (schedules.map { L("%lld 个", count: $0.count) } ?? "", false)
        case .changelog: return (releases?.first?.version ?? "", false)
        case .about:
            let newer = AppUpdates.shared.hostOffer != nil || AppUpdates.shared.appOffer != nil
            return (newer ? L("有新版本") : (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""), newer)
        }
    }

    // MARK: 顶部

    private var header: some View {
        HStack(spacing: 12) {
            Button { panel = .profile } label: {
                HStack(spacing: 12) {
                    MyAvatar(size: 54)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(model.me?.name ?? L("我")).font(.ui(.title3).weight(.bold)).foregroundStyle(.primary).lineLimit(1)
                            if Store.shared.entitled || Store.shared.isPro {
                                Text(verbatim: "Pro").font(.ui(.caption2).weight(.bold)).foregroundStyle(Theme.claude)
                                    .padding(.horizontal, 7).padding(.vertical, 2).background(Theme.claude.opacity(0.14), in: Capsule())
                            }
                        }
                        Text("轻点修改头像与名字").font(.ui(.caption)).foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(LiquidPressStyle(scale: 0.97))
            Spacer(minLength: 6)
            if !MacStore.shared.isDemo {
                Button { addingDevice = true } label: {
                    Label("绑定电脑", systemImage: "qrcode").font(.ui(.footnote).weight(.semibold))
                        .foregroundStyle(Color(uiColor: .systemBackground))
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Color.primary, in: Capsule())
                }
                .buttonStyle(LiquidPressStyle(scale: 0.92))
            }
        }
        .padding(.horizontal, 4).padding(.bottom, 6)
    }

    // MARK: 电脑

    private var computers: some View {
        let sources = model.sources.sorted { ($0.kind == "local" ? 0 : 1) < ($1.kind == "local" ? 0 : 1) }
        return DrawerSection(symbol: "desktopcomputer", title: L("电脑"), note: L("每台电脑的设置各管各的")) {
            VStack(spacing: 0) {
                ForEach(Array(sources.enumerated()), id: \.element.id) { index, source in
                    if index > 0 { Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 1).padding(.horizontal, -12) }
                    computer(source)
                }
                ForEach(model.linkedStatus) { item in
                    Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 1).padding(.horizontal, -12)
                    DrawerRow(symbol: "desktopcomputer", title: item.name,
                              sub: item.online ? [L("另一台 Kiteline 电脑"), item.version.map { "v" + $0 }].compactMap { $0 }.joined(separator: " · ") : (item.error ?? L("正在连接…"))) {
                        Button(L("移除")) { removingLinked = item }.buttonStyle(DrawerLinkStyle(destructive: true))
                    }
                }
                if sources.isEmpty, model.linkedStatus.isEmpty {
                    Text(model.connected ? "暂无电脑" : "未连接电脑").font(.ui(.subheadline)).foregroundStyle(.secondary).padding(.vertical, 12)
                }
            }
        }
    }

    private func computer(_ source: SourceInfo) -> some View {
        let claude = model.sessions.filter { $0.sourceId == source.id && $0.agent == Agents.defaultID }
        let vs = claude.filter(\.inVSCode).count
        let cli = claude.count - vs
        let local = source.kind == "local"
        let sub = !source.online ? (source.status ?? L("离线"))
            : local ? [model.connected ? model.routeLabel : nil, model.net.rtt.map { "\(Int($0)) ms" }].compactMap { $0 }.joined(separator: " · ")
            : L("经 SSH · 在线")
        return VStack(alignment: .leading, spacing: 8) {
            DrawerRow(symbol: source.kind == "ssh" ? "server.rack" : "desktopcomputer", title: source.name, sub: sub.isEmpty ? L("在线") : sub) {
                Text(source.online ? (local ? L("使用中") : L("在线")) : L("离线"))
                    .font(.ui(.caption).weight(.semibold))
                    .foregroundStyle(source.online ? Theme.claude : Color.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background((source.online ? Theme.claude : Color.primary).opacity(source.online ? 0.12 : 0.06), in: Capsule())
            }
            if source.online {
                // 这台电脑装了哪些 Agent、还能装哪些：点开一键安装（安装、登录在电脑终端里进行）
                Button { panel = .agents(source.id) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "cpu").font(.ui(.subheadline)).frame(width: 16)
                        Text("Agent").font(.ui(.subheadline).weight(.semibold))
                        Spacer(minLength: 6)
                        Text("查看与安装").font(.ui(.footnote)).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.ui(.caption).weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(LiquidPressStyle(scale: 0.97))
                .padding(.leading, 32)
                .padding(.bottom, source.hosted != nil || !claude.isEmpty ? 4 : 10)
            }
            if source.hosted != nil || !claude.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        AgentGlyph(Agents.defaultID, size: 14)
                        Text("Claude Code 运行环境").font(.ui(.subheadline).weight(.semibold))
                    }
                    if source.hosted != nil {
                        LiquidSegment(items: [.init(key: false, title: L("VS Code")), .init(key: true, title: L("CLI 后台"))],
                                      selection: Binding(get: { source.hosted == "on" }, set: { on in
                                          // 开后台运行要先检测出口、确认（同原来的后台运行面板）；关直接关
                                          if on { panel = .hosted(source.id) } else { Task { await model.setHosted(sourceId: source.id, on: false) } }
                                      }))
                            .disabled(!source.online)
                    }
                    HStack(spacing: 6) {
                        CardTag(symbol: "chevron.left.forwardslash.chevron.right", text: L("VS Code %lld 个", count: vs), tint: vs > 0 ? Theme.claude : nil)
                        CardTag(symbol: "terminal", text: L("CLI %lld 个", count: cli))
                    }
                    if vs > 0 {
                        HStack(alignment: .center, spacing: 8) {
                            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.claude)
                            Text("有会话在 VS Code 里：电脑上需保持 VS Code 窗口开着").font(.ui(.footnote)).foregroundStyle(Theme.claude)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if source.hosted == "on", !vsSessions(source).isEmpty {
                                Button("转到 CLI") { moving = source }.buttonStyle(DecisionStyle(prominent: true))
                            }
                        }
                        .padding(10)
                        .background(Theme.claude.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                    }
                }
                .padding(.leading, 32)
                .padding(.bottom, 10)
                .animation(Liquid.flow, value: vs)
            }
        }
        .opacity(source.online ? 1 : 0.55)
    }

    /// 能转到后台的：在 VS Code 里跑、电脑端说能转的 Claude Code 会话
    private func vsSessions(_ source: SourceInfo) -> [SessionInfo] {
        model.sessions.filter { $0.sourceId == source.id && $0.hostable }
    }

    private func moveToCLI(_ source: SourceInfo) async {
        let list = vsSessions(source)
        let ready = list.filter { !$0.isBusy && !$0.isWaiting }
        var moved = 0
        for session in ready {
            if (try? await model.api.post("/api/hosted/move", ["key": session.key])) != nil { moved += 1 }
        }
        let busy = list.count - ready.count
        model.flash(busy > 0 ? L("已转 %lld 个；%lld 个正在处理，请这一轮完成后再转", moved, busy) : L("已把 %lld 个会话转到 CLI 后台", count: moved))
    }

    // MARK: 已配对的设备、就绪检查

    private var pairedDevices: some View {
        DrawerSection(symbol: "iphone", title: L("已配对的设备")) {
            if devices.isEmpty {
                Text(MacStore.shared.isDemo ? "演示模式下无已配对的设备" : "暂无已配对的设备").font(.ui(.subheadline)).foregroundStyle(.secondary).padding(.vertical, 12)
            }
            ForEach(Array(devices.enumerated()), id: \.element.id) { index, device in
                if index > 0 { Divider() }
                DrawerRow(symbol: device.name.contains("iPad") ? "ipad" : device.name.contains("小程序") ? "message" : "iphone",
                          title: device.name + (device.current ? L("（本机）") : ""),
                          sub: device.online ? L("在线") : L("最后使用 %@", "\(Bytes.relative(device.lastSeen))")) {
                    if !device.current {
                        Button(L("停用")) { revoking = device }.buttonStyle(DrawerLinkStyle(destructive: true))
                    }
                }
            }
        }
    }

    private var readinessSection: some View {
        DrawerSection(symbol: "checkmark.seal", title: L("就绪检查")) {
            if let readiness {
                ForEach(Array(readiness.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Divider() }
                    DrawerRow(title: item.title, sub: item.level == "ok" ? nil : (item.fix ?? item.detail)) {
                        Image(systemName: item.level == "ok" ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(item.level == "ok" ? Theme.added : item.level == "bad" ? Theme.removed : .orange)
                    }
                }
            } else {
                Text("检查中…").font(.ui(.subheadline)).foregroundStyle(.secondary).padding(.vertical, 12)
            }
        }
    }

    // MARK: 通知

    private var notifications: some View {
        DrawerSection(symbol: "bell", title: L("通知")) {
            DrawerRow(title: L("免打扰时段")) {
                Menu {
                    ForEach([("23:00", "08:00"), ("22:00", "08:00"), ("00:00", "07:00")], id: \.0) { start, end in
                        Button("\(start) – \(end)") { Task { await setQuiet(start, end) } }
                    }
                    Button("关闭免打扰", role: .destructive) { Task { await setQuiet("", "") } }
                } label: {
                    DrawerPill(info.quietStart.isEmpty ? L("关") : "\(info.quietStart)–\(info.quietEnd)")
                }
            }
            Divider()
            DrawerRow(title: L("实时活动")) {
                Toggle("", isOn: $liveOn).labelsHidden().tint(Theme.claude)
                    .klOnChange(of: liveOn) { _, on in LiveActivities.shared.setEnabled(on) }
            }
            Divider()
            if info.prefsEditable {
                DrawerRow(title: L("确认超时再次提醒"), sub: L("等待确认 10 分钟、30 分钟时")) {
                    Toggle("", isOn: Binding(get: { info.remindWaiting }, set: { on in
                        Task { await HostPrefs.set(model, "remindWaiting", on, info: $info) { $0.remindWaiting = on } }
                    })).labelsHidden().tint(Theme.claude)
                }
            } else {
                DrawerRow(title: L("确认超时再次提醒"), sub: L("在电脑上的 Kiteline 中设置")) { DrawerValue(info.remindWaiting ? L("10 / 30 分钟") : L("关")) }
            }
            Divider()
            DrawerRow(title: L("每日推送")) {
                Button(pushing == "digest" ? L("汇总中…") : L("立即推送")) { Task { await push("digest") } }
                    .buttonStyle(DrawerLinkStyle()).disabled(pushing != nil)
                prefTime(info.digestTime, key: "digestTime", presets: HostPrefs.digestTimes) { $0.digestTime = $1 }
            }
            Divider()
            DrawerRow(title: L("早安简报")) {
                Button(pushing == "morning" ? L("汇总中…") : L("立即推送")) { Task { await push("morning") } }
                    .buttonStyle(DrawerLinkStyle()).disabled(pushing != nil)
                prefTime(info.morningTime, key: "morningTime", presets: HostPrefs.morningTimes) { $0.morningTime = $1 }
            }
            Divider()
            DrawerRow(title: L("Bark 备用推送")) {
                Button { panel = .bark } label: { DrawerPill(!bark.valid ? L("未设置") : (["attention": L("仅待确认"), "all": L("全部"), "off": L("已暂停")][bark.mode] ?? "")) }
            }
            Divider()
            DrawerRow(title: L("Apple Watch")) {
                Button { panel = .watch } label: { DrawerPill(WatchStatus.shared.summary) }
            }
            Divider()
            navRow(.inbox)
        }
    }

    // MARK: 对话

    private var conversation: some View {
        @KLBindable var speaker = Speaker.shared
        return DrawerSection(symbol: "text.bubble", title: L("对话")) {
            if info.prefsEditable {
                DrawerRow(title: L("发送方式")) {
                    PrefSubmitMenu(submit: info.submitOnSend, pick: { on in
                        Task { await HostPrefs.set(model, "submitOnSend", on, info: $info) { $0.submitOnSend = on } }
                    }) { DrawerPill(info.submitOnSend ? L("发送即提交") : L("仅填入输入框")) }
                }
            } else {
                DrawerRow(title: L("发送方式"), sub: L("在电脑上的 Kiteline 中设置")) { DrawerValue(info.submitOnSend ? L("发送即提交") : L("仅填入输入框")) }
            }
            Divider()
            DrawerRow(title: L("朗读模式")) { Toggle("", isOn: $speaker.autoRead).labelsHidden().tint(Theme.claude) }
            Divider()
            DrawerRow(title: L("朗读声音")) {
                Button(speaker.speaking == "sample" ? L("停止") : L("试听")) { speaker.toggle(Speaker.sample, id: "sample") }.buttonStyle(DrawerLinkStyle())
                Button { panel = .voice } label: {
                    DrawerPill(speaker.engine == "device" ? L("iPhone 语音") : (speaker.voiceId.hasPrefix("edge:") || speaker.voiceId.isEmpty ? L("电脑自动选择") : L("电脑语音")))
                }
            }
            Divider()
            DrawerRow(title: L("消息翻译")) { Button { panel = .translate } label: { DrawerPill(Translator.shared.summary) } }
            Divider()
            DrawerRow(title: L("会话之间的消息"), sub: L("纸鸢传信、对话中的信件")) {
                Toggle("", isOn: Binding(get: { flights && peerCards }, set: { flights = $0; peerCards = $0 })).labelsHidden().tint(Theme.claude)
            }
            if let on = info.autoCloseIdle {
                Divider()
                if info.prefsEditable {
                    DrawerRow(title: L("自动关闭闲置会话"), sub: L("24 小时未查看")) {
                        Toggle("", isOn: Binding(get: { on }, set: { value in
                            Task { await HostPrefs.set(model, "autoCloseIdle", value, info: $info) { $0.autoCloseIdle = value } }
                        })).labelsHidden().tint(Theme.claude)
                    }
                } else {
                    DrawerRow(title: L("自动关闭闲置会话"), sub: L("在电脑上的 Kiteline 中设置")) { DrawerValue(on ? L("24 小时未查看") : L("关")) }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("快捷短语").font(.ui(.subheadline))
                FlowLayout(spacing: 6) {
                    ForEach(model.quickReplies, id: \.self) { phrase in
                        Text(phrase).font(.ui(.footnote)).lineLimit(1)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                    }
                    Button { panel = .phrases } label: {
                        Label(model.quickReplies.isEmpty ? L("添加") : L("编辑"), systemImage: "plus").font(.ui(.footnote))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Theme.claude.opacity(0.12), in: Capsule())
                            .foregroundStyle(Theme.claude)
                    }
                    .buttonStyle(LiquidPressStyle(scale: 0.92))
                }
            }
            .padding(.vertical, 10)
            Divider()
            navRow(.schedules)
        }
    }

    // MARK: 外观与语言

    private var appearanceSection: some View {
        let look = Look.shared
        return DrawerSection(symbol: "paintpalette", title: L("外观与语言")) {
            DrawerRow(title: L("外观")) {
                // 11-29 反馈：所有页签的选中都用液态玻璃（LiquidSegment），不用系统分段
                LiquidSegment(items: [.init(key: "system", title: L("跟随")), .init(key: "light", title: L("浅色")), .init(key: "dark", title: L("深色"))],
                              selection: $appearance, compact: true)
                    .frame(width: 190)
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("主题色").font(.ui(.subheadline))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(LookTheme.all, id: \.id) { theme in
                            let on = look.themeID == theme.id
                            Button { withAnimation(Liquid.flow) { look.themeID = theme.id } } label: {
                                Circle().fill(Color(hex: theme.accent)).frame(width: 24, height: 24)
                                    .overlay(Circle().strokeBorder(Color.primary, lineWidth: on ? 2 : 0).padding(-4))
                                    .padding(4)
                            }
                            .buttonStyle(LiquidPressStyle(scale: 0.85))
                            .accessibilityLabel(theme.name)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .padding(.vertical, 10)
            Divider()
            DrawerRow(title: L("字号")) {
                LiquidSegment(items: [.init(key: LookSize.system, title: L("跟随")), .init(key: "s", title: L("小")), .init(key: "l", title: L("标准")), .init(key: "xl", title: L("大"))],
                              selection: Binding(get: { look.sizeID }, set: { look.sizeID = $0 }), compact: true)
                    .frame(width: 210)
            }
            Divider()
            DrawerRow(title: L("语言")) {
                LiquidSegment(items: Lang.Choice.allCases.map { .init(key: $0, title: $0 == .system ? L("跟随") : Lang.title($0)) },
                              selection: KLBindable(Lang.shared).choice, compact: true)
                    .frame(width: 210)
            }
            Divider()
            DrawerRow(title: L("屏幕常亮"), sub: L("显示在屏幕上时不自动锁屏")) { Toggle("", isOn: $keepAwake).labelsHidden().tint(Theme.claude) }
            Divider()
            DrawerRow(title: L("字体与配色方案")) { Button { panel = .look } label: { DrawerPill(look.font.name) } }
        }
    }

    // MARK: 隐私与存储

    private var privacy: some View {
        DrawerSection(symbol: "lock.shield", title: L("隐私与存储")) {
            ForEach(PermissionKind.allCases) { kind in
                PermissionRow(kind: kind)
                Divider()
            }
            accordion("audit", title: L("操作记录"), value: audit.map { L("%lld 条", count: $0.count) } ?? "") {
                if let audit {
                    ForEach(Array(audit.prefix(5).enumerated()), id: \.offset) { _, entry in
                        AccordionLine(time: Format.listTime(entry.ts), text: [entry.action, entry.target].compactMap { $0 }.joined(separator: " · "), bad: !entry.ok)
                    }
                    if audit.isEmpty { AccordionLine(time: "", text: L("暂无操作记录")) }
                }
                Button(L("查看全部")) { panel = .audit }.buttonStyle(DrawerLinkStyle()).padding(.vertical, 6)
            } load: {
                audit = (try? await model.api.get(AuditReply.self, "/api/audit", ["limit": "20"]))?.entries ?? []
            }
            Divider()
            DrawerRow(title: L("手机存储空间")) {
                DrawerValue(storageUsed)
                Button(L("清理")) { panel = .storage }.buttonStyle(DrawerLinkStyle())
            }
            Divider()
            DrawerRow(title: L("电脑上的存储")) { Button(L("查看")) { panel = .computerStorage }.buttonStyle(DrawerLinkStyle()) }
        }
    }

    // MARK: 订阅、关于、断开

    private var subscription: some View {
        let store = Store.shared
        return DrawerSection(symbol: "star", title: L("订阅")) {
            let demo = MacStore.shared.isDemo
            DrawerRow(title: "Kiteline Pro",
                      sub: demo ? L("全部功能可用，连接电脑后可订阅") : store.entitled ? nil : (store.isPro ? L("开发版 · 已解锁全部功能") : L("免费版可在电脑所在的 Wi-Fi 中使用全部功能"))) {
                if store.entitled { DrawerValue(L("已订阅")) }
                else if demo { DrawerValue(L("演示中")).fixedSize() }   // 演示里不弹付费页
                // fixedSize：说明文字长时按钮会被挤成竖排「订 / 阅」（12-06 模拟器上看到）
                else { Button(L("订阅")) { store.paywall = .settings }.buttonStyle(DecisionStyle(prominent: true)).fixedSize() }
            }
            Divider()
            DrawerRow(title: L("恢复购买")) {
                Button(L("恢复")) { Task { await store.restore(); if let message = store.message { model.flash(message) } } }.buttonStyle(DrawerLinkStyle())
            }
        }
    }

    private var about: some View {
        DrawerSection(symbol: "info.circle", title: L("关于")) {
            DrawerRow(title: L("Kiteline 版本")) {
                if let newer = AppUpdates.shared.hostOffer {
                    Button { panel = .updateHost } label: { DrawerPill(L("%@ · 可更新至 %@", newer.current, newer.version), tint: Theme.claude) }
                } else {
                    DrawerValue(model.version.isEmpty ? (info.version.isEmpty ? "—" : info.version) : model.version)
                }
            }
            Divider()
            DrawerRow(title: L("App 版本")) {
                if let newer = AppUpdates.shared.appOffer {
                    Button { panel = .updateApp } label: { DrawerPill(L("%@ · 可更新至 %@", newer.current, newer.version), tint: Theme.claude) }
                } else {
                    DrawerValue(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                }
            }
            Divider()
            navRow(.changelog)
            Divider()
            DrawerRow(title: L("开源许可")) { Button(L("查看")) { panel = .licenses }.buttonStyle(DrawerLinkStyle()) }
            Divider()
            FlowLayout(spacing: 6) {
                linkChip(L("隐私政策"), Store.privacyURL)
                linkChip(L("使用条款"), Store.termsURL)
                linkChip(L("支持与反馈"), Store.supportURL)
                linkChip(L("在 GitHub 点星"), URL(string: "https://github.com/hon6/kiteline")!)
            }
            .padding(.vertical, 10)
            Link(destination: URL(string: "https://beian.miit.gov.cn/")!) { Text(verbatim: "陕ICP备2026016429号-2A") }
                .font(.ui(.caption)).foregroundStyle(.tertiary).padding(.bottom, 10)
        }
    }

    private func linkChip(_ title: String, _ url: URL) -> some View {
        Button { openURL(url) } label: {
            Text(title).font(.ui(.footnote)).padding(.horizontal, 10).padding(.vertical, 5)
                .background(Color.primary.opacity(0.07), in: Capsule())
                .foregroundStyle(.primary)
        }
        .buttonStyle(LiquidPressStyle(scale: 0.92))
    }

    private var danger: some View {
        Button {
            if MacStore.shared.isDemo { MacStore.shared.forget() } else { confirmUnpair = true }
        } label: {
            Text(MacStore.shared.isDemo ? "退出演示模式" : "断开与这台电脑的配对")
                .font(.ui(.subheadline).weight(.medium)).foregroundStyle(Theme.removed)
                .frame(maxWidth: .infinity).padding(.vertical, 13)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(LiquidPressStyle(scale: 0.97))
        .padding(.top, 6)
    }

    // MARK: 第一层里点进二级页的一行、这几页的内容

    /// 一组里的一行「名称 … 值 ›」：点了推进二级页（同第一层的分类行）
    private func navRow(_ item: DrawerPage) -> some View {
        Button { go(item) } label: {
            HStack(spacing: 8) {
                Text(item.title).font(.ui(.subheadline)).foregroundStyle(.primary)
                Spacer(minLength: 6)
                Text(summary(item).text).font(.ui(.footnote)).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.ui(.caption).weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(LiquidPressStyle(scale: 0.98))
    }

    private var inboxPage: some View {
        DrawerSection(symbol: "tray", title: L("通知记录")) {
            if let inbox {
                if inbox.isEmpty { Text("暂无通知").font(.ui(.subheadline)).foregroundStyle(.secondary).padding(.vertical, 12) }
                ForEach(Array(inbox.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 { Divider() }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(entry.title).font(.ui(.subheadline).weight(.medium)).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(Format.listTime(entry.ts)).font(.ui(.caption).monospacedDigit()).foregroundStyle(.tertiary)
                        }
                        if !entry.body.isEmpty { Text(entry.body).font(.ui(.footnote)).foregroundStyle(.secondary).lineLimit(3) }
                    }
                    .padding(.vertical, 10)
                }
                Button(L("查看全部")) { panel = .inbox }.buttonStyle(DrawerLinkStyle()).padding(.vertical, 10)
            } else {
                Text("读取中…").font(.ui(.subheadline)).foregroundStyle(.secondary).padding(.vertical, 12)
            }
        }
        .task { inbox = (try? await model.api.get(InboxReply.self, "/api/inbox", ["limit": "50"]))?.entries ?? inbox ?? [] }
    }

    private var schedulesPage: some View {
        DrawerSection(symbol: "alarm", title: L("定时任务")) {
            if let schedules {
                if schedules.isEmpty { Text("暂无定时任务").font(.ui(.subheadline)).foregroundStyle(.secondary).padding(.vertical, 12) }
                ForEach(Array(schedules.enumerated()), id: \.element.id) { index, task in
                    if index > 0 { Divider() }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(task.label).font(.ui(.subheadline).weight(.medium)).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(task.enabled ? L("运行中") : L("已暂停")).font(.ui(.caption)).foregroundStyle(task.enabled ? Theme.claude : .secondary)
                        }
                        Text(task.name + " · " + task.prompt).font(.ui(.footnote)).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .padding(.vertical, 10)
                }
                Button(L("管理定时任务")) { panel = .schedules }.buttonStyle(DrawerLinkStyle()).padding(.vertical, 10)
            } else {
                Text("读取中…").font(.ui(.subheadline)).foregroundStyle(.secondary).padding(.vertical, 12)
            }
        }
        .task { schedules = (try? await model.api.get(SchedulesReply.self, "/api/schedules"))?.schedules ?? schedules ?? [] }
    }

    private var changelogPage: some View {
        DrawerSection(symbol: "clock.arrow.circlepath", title: L("更新记录")) {
            if let releases {
                ForEach(Array(releases.prefix(3).enumerated()), id: \.offset) { index, release in
                    if index > 0 { Divider() }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(release.version).font(.ui(.subheadline).weight(.semibold))
                        ForEach(Array(release.sections.flatMap(\.items).prefix(6).enumerated()), id: \.offset) { _, item in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Circle().fill(Color.secondary.opacity(0.5)).frame(width: 4, height: 4)
                                Text(item.parts.title ?? item.parts.body).font(.ui(.footnote)).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                    }
                    .padding(.vertical, 10)
                }
                Button(L("全部版本")) { panel = .changelog }.buttonStyle(DrawerLinkStyle()).padding(.vertical, 10)
            } else {
                Text("读取中…").font(.ui(.subheadline)).foregroundStyle(.secondary).padding(.vertical, 12)
            }
        }
        .task { if let reply = try? await model.api.get("/api/changelog") { releases = Changelog.parse(reply["text"] as? String ?? "") } }
    }

    // MARK: 原地展开

    private func accordion<Content: View>(_ id: String, title: String, value: String, @ViewBuilder content: @escaping () -> Content,
                                          load: @escaping () async -> Void) -> some View {
        let isOpen = open.contains(id)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                Haptics.tap()
                withAnimation(Liquid.flow) { if isOpen { open.remove(id) } else { open.insert(id) } }
                if !isOpen { Task { await load() } }
            } label: {
                HStack(spacing: 8) {
                    Text(title).font(.ui(.subheadline)).foregroundStyle(.primary)
                    Spacer(minLength: 6)
                    Text(value).font(.ui(.footnote)).foregroundStyle(.secondary)
                    Image(systemName: "chevron.down").font(.ui(.caption).weight(.semibold)).foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(LiquidPressStyle(scale: 0.98))
            if isOpen {
                VStack(alignment: .leading, spacing: 0) { content() }
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .clipped()
    }

    // MARK: 数据

    private func restore() {
        if let cached = model.api.cached(MacInfo.self, "/api/info") { info = cached }
        if let cached = model.api.cached(BarkConfig.self, "/api/bark") { bark = cached }
        if let items = model.cachedReadiness() { readiness = items }
        if let cached = model.api.cached(DevicesReply.self, "/api/devices") { devices = cached.devices }
        #if SNAPSHOT
        if let name = ProcessInfo.processInfo.environment["TARS_DEMO_DRAWER"] { page = DrawerPage(rawValue: name) }   // 截图版直接打开某个二级页
        #endif
    }

    private func load() async {
        async let info = try? model.api.getCaching(MacInfo.self, "/api/info")
        async let bark = try? model.api.getCaching(BarkConfig.self, "/api/bark")
        async let ready = try? model.readiness()
        async let devices = try? model.api.getCaching(DevicesReply.self, "/api/devices")
        if let info = await info { self.info = info }
        if let bark = await bark { self.bark = bark }
        if let items = await ready { readiness = items }
        if let list = await devices { self.devices = list.devices }
        let bytes = await Task.detached(priority: .utility) {
            ImageDisk.usage().reduce(0) { $0 + $1.bytes } + Offline.chatSizes().values.reduce(0, +)
        }.value
        storageUsed = Bytes.size(bytes)
        // 第一层那几行右边的条数（通知记录、定时任务）
        async let inboxReply = try? model.api.get(InboxReply.self, "/api/inbox", ["limit": "50"])
        async let scheduleReply = try? model.api.get(SchedulesReply.self, "/api/schedules")
        if let list = await inboxReply { inbox = list.entries }
        if let list = await scheduleReply { schedules = list.schedules }
    }

    private func setQuiet(_ start: String, _ end: String) async {
        do {
            try await model.api.post("/api/quiet", body: ["start": start, "end": end])
            model.flash(start.isEmpty ? L("已关闭免打扰") : L("免打扰 %@–%@", "\(start)", "\(end)"))
            if let fresh = try? await model.api.getCaching(MacInfo.self, "/api/info") { info = fresh }
        } catch { model.show(error) }
    }

    /// 推送时间：电脑支持就是可点的菜单（几个常用时间 + 关闭），旧版电脑只显示
    @ViewBuilder
    private func prefTime(_ time: String, key: String, presets: [String], apply: @escaping (inout MacInfo, String) -> Void) -> some View {
        let text = time.isEmpty ? L("已关闭") : time
        if info.prefsEditable {
            PrefTimeMenu(current: time, presets: presets, pick: { value in
                Task { await HostPrefs.set(model, key, value, info: $info) { apply(&$0, value) } }
            }) { DrawerPill(text) }
        } else {
            DrawerValue(text)
        }
    }

    private func push(_ kind: String) async {
        pushing = kind
        defer { pushing = nil }
        do {
            let reply = try await model.api.post(kind == "digest" ? "/api/digest/push" : "/api/morning/push")
            model.flash(reply["message"] as? String ?? L("已推送"))
        } catch { model.show(error) }
    }

    private func revoke(_ device: PairedDevice) async {
        do {
            try await model.api.post("/api/devices/revoke", body: ["id": device.id])
            model.flash(L("已停用「%@」", "\(device.name)"))
            if let list = try? await model.api.getCaching(DevicesReply.self, "/api/devices") { devices = list.devices }
        } catch { model.show(error) }
    }
}

/// 抽屉第一层列的分类（点了进二级页）
enum DrawerPage: String, CaseIterable, Hashable {
    case computers, devices, readiness, notifications, conversation, appearance, privacy, subscription, about
    /// 第一层某一组里的一行点进去的（11-29 反馈：通知记录做成二级页；定时任务、更新记录同样）
    case inbox, schedules, changelog
    var title: String {
        switch self {
        case .computers: L("电脑")
        case .devices: L("已配对的设备")
        case .readiness: L("就绪检查")
        case .notifications: L("通知")
        case .conversation: L("对话")
        case .appearance: L("外观与语言")
        case .privacy: L("隐私与存储")
        case .subscription: L("订阅")
        case .about: L("关于")
        case .inbox: L("通知记录")
        case .schedules: L("定时任务")
        case .changelog: L("更新记录")
        }
    }
    /// 第一层上收成一行「›」、点进二级页的几类；其余直接摊在第一层
    static let nested: [DrawerPage] = [.computers, .devices, .readiness, .privacy]

    var symbol: String {
        switch self {
        case .computers: "desktopcomputer"
        case .devices: "iphone"
        case .readiness: "checkmark.seal"
        case .notifications: "bell"
        case .conversation: "text.bubble"
        case .appearance: "paintpalette"
        case .privacy: "lock.shield"
        case .subscription: "star"
        case .about: "info.circle"
        case .inbox: "tray"
        case .schedules: "alarm"
        case .changelog: "clock.arrow.circlepath"
        }
    }
}

extension EnvironmentValues {
    /// 抽屉的区块写不写小标题（二级页里不写）
    @Entry var drawerSectionHeads = true
}

/// 抽屉里要打字、扫码的那几样：弹原来的小面板（不是推进去的二级页）
enum DrawerPanel: Identifiable, Hashable {
    case profile, bark, watch, voice, translate, phrases, schedules, inbox, audit, storage, computerStorage, look, changelog, licenses, updateHost, updateApp
    case hosted(String)
    case agents(String)
    var id: String { "\(self)" }

    @MainActor @ViewBuilder var view: some View {
        switch self {
        case .profile: ProfileView()
        case .bark: BarkView()
        case .watch: WatchSettingsView()
        case .voice: VoicePickerView()
        case .translate: TranslateSettingsPage()
        case .phrases: PhrasesEditor()
        case .schedules: SchedulesView()
        case .inbox: InboxView()
        case .audit: AuditView()
        case .storage: StorageView()
        case .computerStorage: ComputerStorageView()
        case .look: LookSettingsView()
        case .changelog: ChangelogView()
        case .licenses: LicensesView()
        case .updateHost: UpdateOfferPage(app: false)
        case .updateApp: UpdateOfferPage(app: true)
        case .hosted(let id): HostedSetupSheet(sourceId: id)
        case .agents(let id): AgentSetupSheet(source: id)
        }
    }
}

/// 一个区块：小标题（图标 + 字，右边可带一句说明）+ 一块圆角卡片
private struct DrawerSection<Content: View>: View {
    let symbol: String
    let title: String
    var note: String? = nil
    @ViewBuilder let content: Content

    /// 二级页里不再写小标题（页顶已经是分类名）
    @Environment(\.drawerSectionHeads) private var heads

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if heads || note != nil {
                HStack(spacing: 6) {
                    if heads {
                        Image(systemName: symbol).font(.app(size: 12, weight: .medium))
                        Text(title)
                    }
                    Spacer()
                    if let note { Text(note).font(.ui(.caption2)).foregroundStyle(.tertiary) }
                }
                .font(.ui(.footnote))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .padding(.top, 8)
            }
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }
}

/// 一行：（图标）标题、小字说明，右边是开关 / 值 / 按钮
private struct DrawerRow<Trailing: View>: View {
    var symbol: String? = nil
    let title: String
    var sub: String? = nil
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            if let symbol { Image(systemName: symbol).font(.app(size: 17)).frame(width: 22).foregroundStyle(.primary) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.ui(.subheadline)).foregroundStyle(.primary).lineLimit(1)
                if let sub, !sub.isEmpty { Text(sub).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(2) }
            }
            .layoutPriority(1)
            Spacer(minLength: 6)
            HStack(spacing: 8) { trailing }
        }
        .padding(.vertical, 10)
    }
}

/// 行右边可点的值（时间、声音……）：灰底胶囊
private struct DrawerPill: View {
    let text: String
    var tint: Color? = nil
    init(_ text: String, tint: Color? = nil) { self.text = text; self.tint = tint }
    var body: some View {
        Text(text).font(.ui(.footnote).monospacedDigit()).lineLimit(1)
            .foregroundStyle(tint ?? Color.primary)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background((tint ?? Color.primary).opacity(tint == nil ? 0.08 : 0.12), in: Capsule())
    }
}

/// 行右边只读的值（在电脑上改的）
private struct DrawerValue: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.ui(.footnote)).foregroundStyle(.secondary).lineLimit(1) }
}

/// 行右边的文字按钮（立即推送、停用、移除……）
private struct DrawerLinkStyle: ButtonStyle {
    var destructive = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.ui(.footnote).weight(.semibold))
            .foregroundStyle(destructive ? Theme.removed : Theme.claude)
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(configuration.isPressed ? .easeOut(duration: 0.1) : Liquid.press, value: configuration.isPressed)
    }
}

/// 原地展开里的一行：左边时间（或标签），右边内容
private struct AccordionLine: View {
    let time: String
    let text: String
    var bad = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if !time.isEmpty { Text(time).font(.ui(.caption).monospacedDigit()).foregroundStyle(.tertiary).lineLimit(1) }
            Text(text).font(.ui(.footnote)).foregroundStyle(bad ? Theme.removed : Color.secondary).lineLimit(1)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Divider() }
    }
}
#endif
