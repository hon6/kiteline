#if os(iOS) && !KITELINE_MAC
import PhotosUI
import SwiftUI

/// 底栏中间「+」弹出的新建会话面板（11-29 改版，照用户确认的可点原型，交互一样）：
///   顶上一句问候「<名字>，今天要做点什么？」（没设名字就只问后半句）；
///   项目 / 设备 / Agent 三行：点了面板里主页往左滑出、选择列表从右滑入，左上角返回；列表超过一屏才出搜索框（前端过滤）；
///   面板高度跟着内容弹性变化，最高屏幕八成，超出的在里面滚动；
///   输入框：「+」原地展开照片 / 拍照 / 最近截图，剪贴板里有图时才出「粘贴」，「按住说话」转文字；
///   模式 / 模型 / 强度 / 目标四个标签：点了在下面原地展开，选完收起（只对 Claude Code，别家 Agent 灰掉）；
///   「开始」：发起流程同新会话页（NewSessionPage.go：去重编号、launch 参数、/goal、等新会话出现后打开）。
/// 定时任务、独立分支没放进来（原型里没有）：项目详情「新建任务」进的新会话页里照旧有
struct NewSessionSheet: View {
    @EnvModel private var model
    @Environment(\.closeCreate) private var closeCreate
    /// 面板内容最多能有多高（CreateHost 按屏幕减去键盘算好）：键盘弹出来时面板整个收到键盘上方，「开始」不被盖住
    @Environment(\.createRoom) private var createRoom
    let seed: NewTaskSeed

    enum Page: Hashable { case main, project, device, agent }
    @State private var page = Page.main
    /// 换页方向：往里（列表从右滑入）还是返回（主页从左滑回）
    @State private var forward = true

    @State private var projects: [ProjectInfo] = []
    @State private var picked: ProjectInfo?
    @State private var browsing: SourceInfo?
    @State private var agents: [ComposeTask.LaunchableAgent] = []
    /// 那台电脑有没有 Claude Code（没有就不列它，12-08）
    @State private var hasClaude = true
    @State private var agent = Agents.defaultID

    @State private var launchMode: PermissionMode?
    @State private var launchModel: String?
    @State private var launchEffort: String?
    @State private var launchGoal: String?
    /// Codex 的权限模式（read-only / workspace / auto-review / full-access）；Claude 的在 launchMode
    @State private var agentMode: String?
    @State private var goalText = ""
    /// 原地展开的是哪个：mode / model / effort / goal
    @State private var tray: String?
    /// 展开那块现在的高度（换项时跟着弹性变；收起后清掉）
    @State private var trayHeight: CGFloat?

    @State private var attachments: [ComposeAttachment] = []
    @State private var picks: [KLPhotoItem] = []
    @State private var plusOpen = false
    /// 刚截的图（打开面板前 3 分钟内截的、或面板开着时截的）：缩略图浮在「+」上方，点一下加进来
    @State private var recentShot: RecentScreenshot.Shot?
    /// 剪贴板里有图才出「粘贴」：系统 PasteButton 在剪贴板没图时是灰的点不动，截屏又不会进剪贴板，原来几乎一直灰着
    @State private var clipboardHasImage = false
    /// 12-05 反馈：光一个「粘贴」不知道要贴的是什么。剪贴板里有图时先读出来，缩略图气泡浮在「+」上方（同截图气泡），点一下加进来。
    /// 读剪贴板系统会问一次「允许粘贴」（设置里把 Kiteline 的「从其他 App 粘贴」设成「允许」就不问）；不允许就照旧只给「粘贴」按钮
    @State private var clipPreview: ClipboardPreview?
    @State private var showCamera = false
    @State private var query = ""
    @State private var sending = false
    @FocusState private var focused: Bool

    /// 主页上半截（问候到选项托盘）多高：放得下就全显示，放不下（键盘弹起、展开了目标）就在里面滚，「开始」固定在底下
    /// 上次量到的主页高度：从「新协作群」切回来时先用它，不先缩成 0 再弹开
    @MainActor static var lastMainHeight: CGFloat = 0
    @State private var mainHeight: CGFloat = NewSessionSheet.lastMainHeight
    /// 选择列表那一页的列表本身多高（超过可用高度就在里面滚）
    @State private var listHeight: CGFloat = 300
    /// 选择页横滑返回时手指拖了多远
    @State private var pickDrag: CGFloat = 0

    private static let looseDraft = "new:"
    private var draftKey: String { picked.map(ComposeTask.draftKey) ?? Self.looseDraft }
    private var text: Binding<String> { Binding(get: { model.drafts[draftKey] ?? "" }, set: { model.setDraft(draftKey, $0) }) }
    private var isClaude: Bool { agent == Agents.defaultID }
    private var otherAgent: ComposeTask.LaunchableAgent? { agents.first { $0.id == agent } }
    private var maxHeight: CGFloat { min(UIScreen.main.bounds.height * 0.8, createRoom ?? .infinity) }
    private var canStart: Bool {
        guard picked != nil, !sending, otherAgent?.reason == nil else { return false }
        let written = !(model.drafts[draftKey] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return written || !attachments.isEmpty || (isClaude && launchGoal != nil)
    }

    var body: some View {
        ZStack(alignment: .top) {
            if page == .main {
                mainPage
                    .transition(.asymmetric(insertion: .move(edge: .leading).combined(with: .opacity),
                                            removal: .move(edge: .leading).combined(with: .opacity)))
            } else {
                pickerPage
                    .opacity(1 - Double(min(pickDrag, 300) / 600))
                    .modifier(SwipeBack(drag: $pickDrag) { back() })
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                            removal: .move(edge: .trailing).combined(with: .opacity)))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .padding(.bottom, 18)
        // 11-29 反馈：照原型一比一 —— 不是系统半屏弹窗（换高度会一下跳过去），是从「+」长出来的浮动玻璃卡片（见 CreateHost），
        // 内容一变卡片高度跟着弹性过渡；最高屏幕八成（列表页自己在里面滚）
        .clipped()
        .preference(key: CreateSubPageKey.self, value: page != .main)
        .task { await loadProjects() }
        .watchScreenshots($recentShot, enabled: attachments.count < 6)
        .onAppear {
            refreshClipboard()
            // 12-05 反馈：先截图再点「+」开面板，截图不浮出来（原来只盯面板开着时的截屏）。同新会话页：打开时找 3 分钟内没提示过的截图
            guard recentShot == nil else { return }
            Task {
                let shot = await RecentScreenshot.find()
                if let shot, recentShot == nil, attachments.count < 6 { withAnimation(.klSnappy) { recentShot = shot } }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in refreshClipboard() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in refreshClipboard() }
        .task(id: picked?.sourceId) { await loadAgents() }
        .klOnChange(of: picks) { _, items in
            guard !items.isEmpty else { return }
            picks = []
            Task {
                for item in items {
                    if let raw = try? await item.loadTransferable(type: Data.self), let prepared = ImagePrep.prepare(raw), attachments.count < 6 {
                        withAnimation(Liquid.flow) { attachments.append(ComposeAttachment(name: "image-\(attachments.count + 1).jpg", data: prepared.jpeg, preview: prepared.preview)) }
                    }
                }
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { image in
                if let data = image.jpegData(compressionQuality: 0.9), let prepared = ImagePrep.prepare(data), attachments.count < 6 {
                    attachments.append(ComposeAttachment(name: "photo-\(attachments.count + 1).jpg", data: prepared.jpeg, preview: prepared.preview))
                }
            }
            .ignoresSafeArea()
        }
        .sheet(item: $browsing) { source in
            KLNavigationStack {
                FolderPicker(sourceId: source.id, machine: source.name,
                             start: FolderStart.usual(projects.filter { $0.sourceId == source.id }.map(\.cwd)),
                             cancel: { browsing = nil }) { path in
                    let project = projects.first { $0.sourceId == source.id && $0.cwd == path } ?? ProjectInfo(picked: path, source: source)
                    if !projects.contains(where: { $0.id == project.id }) { projects.insert(project, at: 0) }
                    browsing = nil
                    choose(project)
                    go(.main)
                }
            }
            .environment(\.appModelSlot, model)
        }
        .paywallHost()
    }

    // MARK: 主页

    // 12-02 反馈：键盘弹起后面板被盖住一截，「开始」按不到、键盘也收不起来。
    // 上半截放进滚动区（往下拖就收起键盘），高度不超过面板可用高度减「开始」那一截；「开始」固定在最下面，始终在键盘上方
    private var mainPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(greeting).font(.ui(.title3).weight(.bold)).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { dismissKeyboard() }
                    contextRows
                    inputBox
                    optionChips
                    if let tray { trayStage(tray).transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top))) }
                }
                // 点各块之间的空白收起键盘（滚动区会把这些点按吃掉，到不了面板的底）
                .background(Color.clear.contentShape(Rectangle()).onTapGesture { dismissKeyboard() })
                .klOnGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                    Self.lastMainHeight = h
                    guard abs(h - mainHeight) > 0.5 else { return }
                    if mainHeight == 0 { mainHeight = h } else { withAnimation(Liquid.flow) { mainHeight = h } }
                }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.immediately)   // 面板里一拖就收键盘（.interactively 要拖进键盘那块才收，面板里拖不到）
            .frame(height: mainHeight == 0 ? nil : min(mainHeight, max(150, maxHeight - 12 - 46 - 20)))
            startButton
        }
    }

    /// 收起键盘（任务框、目标框哪个弹的都收）
    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private var greeting: String {
        if let name = model.me?.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty { return L("%@，今天要做点什么？", name) }
        return L("今天要做点什么？")
    }

    /// 项目 / 设备 / Agent 三行，一块；右边是现在选的，点了换页去选
    private var contextRows: some View {
        let devices = devicesHaving(picked?.name)
        return VStack(spacing: 0) {
            contextRow(symbol: "folder", title: L("项目"), value: picked?.name ?? L("请选择")) { go(.project) }
            Divider().padding(.leading, 40)
            contextRow(symbol: picked?.kind == "ssh" ? "server.rack" : "desktopcomputer",
                       title: devices.count > 1 ? L("设备 · %lld 台可选", count: devices.count) : L("设备"),
                       value: picked?.sourceName ?? "—") { go(.device) }
            Divider().padding(.leading, 40)
            contextRow(symbol: "cpu", title: startable > 1 ? L("Agent · %lld 个可选", count: startable) : "Agent",
                       value: otherAgent?.label ?? Agents.info(agent).name, glyph: agent) { go(.agent) }
            if let reason = otherAgent?.reason {
                Label(reason, systemImage: "info.circle")
                    .font(.app(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            }
        }
        .padding(.horizontal, 12)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func contextRow(symbol: String, title: String, value: String, glyph: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Group {
                    if let glyph { AgentGlyph(glyph, size: 17) } else { Image(systemName: symbol).font(.app(size: 16)) }
                }
                .frame(width: 22)
                .foregroundStyle(.primary)
                Text(title).font(.ui(.subheadline)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 8)
                Text(value).font(.ui(.subheadline).weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                Image(systemName: "chevron.right").font(.ui(.caption).weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(LiquidPressStyle(scale: 0.98))
    }

    /// 输入框：附件小图、文字、「+ / 粘贴 / 按住说话」，「+」展开照片、拍照、最近截图
    private var inputBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(attachments) { item in
                            ZStack(alignment: .topTrailing) {
                                if let image = UIImage(data: item.preview) {
                                    Image(uiImage: image).resizable().scaledToFill().frame(width: 52, height: 52)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                Button { withAnimation(Liquid.flow) { attachments.removeAll { $0.id == item.id } } } label: {
                                    Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                                        .foregroundStyle(.white, .black.opacity(0.6)).font(.ui(.body))
                                }
                                .offset(x: 5, y: -5)
                                .accessibilityLabel("移除图片")
                            }
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                        }
                    }
                    .padding(.top, 5).padding(.trailing, 5)
                }
            }
            TextField(picked == nil ? L("先选项目，再描述要完成的任务") : (otherAgent.map { L("描述要 %@ 完成的任务", $0.name) } ?? L("描述要完成的任务")),
                      text: text, axis: .vertical)
                .lineLimit(2...6)
                .font(.ui(.body))
                .focused($focused)
            HStack(spacing: 8) {
                Button {
                    focused = false
                    withAnimation(Liquid.flow) { plusOpen.toggle() }
                } label: {
                    Image(systemName: "plus").font(.app(size: 16, weight: .medium))
                        .rotationEffect(.degrees(plusOpen ? 45 : 0))
                        .frame(width: 34, height: 34)
                        .background(Color.primary.opacity(0.07), in: Circle())
                }
                .buttonStyle(LiquidPressStyle(scale: 0.85))
                .accessibilityLabel(plusOpen ? "收起" : "添加照片")
                .overlay(alignment: .bottomLeading) {
                    if let recentShot {
                        RecentShotBubble(shot: recentShot, current: $recentShot) { prepared in
                            guard attachments.count < 6 else { return }
                            withAnimation(Liquid.flow) {
                                attachments.append(ComposeAttachment(name: "screenshot-\(attachments.count + 1).jpg", data: prepared.jpeg, preview: prepared.preview))
                                plusOpen = false
                            }
                        }
                        .fixedSize()
                        .offset(y: -40)
                        .transition(.scale(scale: 0.85, anchor: .bottomLeading).combined(with: .opacity))
                    }
                    if let clipPreview {
                        ClipboardBubble(clip: clipPreview, current: $clipPreview) { prepared in
                            guard attachments.count < 6 else { return }
                            ClipboardImage.handled = clipPreview.changeCount
                            withAnimation(Liquid.flow) {
                                attachments.append(ComposeAttachment(name: "image-\(attachments.count + 1).jpg", data: prepared.jpeg, preview: prepared.preview))
                                clipboardHasImage = false
                                plusOpen = false
                            }
                        }
                        .fixedSize()
                        .offset(x: recentShot == nil ? 0 : 112, y: -40)   // 截图气泡也在时并排放右边
                        .transition(.scale(scale: 0.85, anchor: .bottomLeading).combined(with: .opacity))
                    }
                }
                .zIndex(1)
                if clipboardHasImage, clipPreview == nil {
                    PasteButton(supportedContentTypes: [.image]) { providers in
                        Task {
                            ClipboardImage.handled = ClipboardImage.changeCount
                            withAnimation(.klSnappy) { clipboardHasImage = false }
                            let images = await DroppedImages.load(providers)
                            if images.isEmpty { model.flash(L("剪贴板里没有图片")) }
                            for raw in images where attachments.count < 6 {
                                guard let prepared = ImagePrep.prepare(raw) else { continue }
                                withAnimation(Liquid.flow) { attachments.append(ComposeAttachment(name: "image-\(attachments.count + 1).jpg", data: prepared.jpeg, preview: prepared.preview)) }
                            }
                        }
                    }
                    .labelStyle(.titleAndIcon)
                    .klButtonBorderShape(.capsule)
                    .controlSize(.small)
                    .tint(Theme.wechatGreen)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
                // 12-02 反馈：写死 132 宽时录音中的「松开 转文字」被挤成竖排。占满右边剩下的整段，字不换行
                if RemoteConfig.shared.isOn(.voice) {
                    HoldToDictate { said in text.wrappedValue = Dictation.append(said, to: text.wrappedValue) }
                        .controlSize(.small)
                } else {
                    Spacer(minLength: 4)
                }
            }
            if plusOpen {
                HStack(spacing: 8) {
                    KLPhotosPicker(selection: $picks, maxSelectionCount: max(1, 6 - attachments.count)) {
                        plusTile(symbol: "photo", title: L("照片"))
                    }
                    .buttonStyle(LiquidPressStyle())
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button { plusOpen = false; showCamera = true } label: { plusTile(symbol: "camera", title: L("拍照")) }
                            .buttonStyle(LiquidPressStyle())
                    }
                    Button { Task { await addRecentShot() } } label: { plusTile(symbol: "crop", title: L("最近截图")) }
                        .buttonStyle(LiquidPressStyle())
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func plusTile(symbol: String, title: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.app(size: 20)).symbolRenderingMode(.hierarchical)
            Text(title).font(.ui(.caption2)).foregroundStyle(.secondary)
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    /// 剪贴板里有没有新图（只看类型不弹授权）；有就试着读出来做气泡预览，同一份只读一次
    private func refreshClipboard() {
        let offer = ClipboardImage.offer
        if offer != clipboardHasImage { withAnimation(.klSnappy) { clipboardHasImage = offer } }
        guard offer, attachments.count < 6 else { return }
        let count = ClipboardImage.changeCount
        guard ClipboardPreview.tried != count else { return }
        ClipboardPreview.tried = count
        Task {
            guard let clip = await ClipboardPreview.read(), clip.changeCount == ClipboardImage.changeCount else { return }
            withAnimation(.klSnappy) { clipPreview = clip }
        }
    }

    private func addRecentShot() async {
        guard let shot = await RecentScreenshot.find(since: Date().addingTimeInterval(-1800), includeOffered: true), let data = await RecentScreenshot.data(shot.asset), let prepared = ImagePrep.prepare(data) else {
            model.flash(RecentScreenshot.limited ? L("相册只允许访问部分照片，看不到新截图：请在设置中将 Kiteline 的照片权限改为完全访问")
                                                 : L("最近半小时内没有截图"))
            return
        }
        RecentScreenshot.markOffered(shot.id)
        recentShot = nil
        withAnimation(Liquid.flow) {
            attachments.append(ComposeAttachment(name: "screenshot-\(attachments.count + 1).jpg", data: prepared.jpeg, preview: prepared.preview))
            plusOpen = false
        }
    }

    // MARK: 模式 / 模型 / 强度 / 目标

    /// 选了 Codex 这类能带启动设置的 agent：它的模型列表、强度、模式（launchMode 只给 Claude，Codex 的模式记在 agentMode）
    private var agentOptions: AgentOptions? { otherAgent?.options }

    @ViewBuilder private var optionChips: some View {
        if let options = agentOptions {
            FlowLayout(spacing: 6) {
                optionChip("mode", symbol: CodexMode.symbol(agentMode), text: agentMode.map { CodexMode.title($0) } ?? L("默认模式"),
                           set: agentMode != nil, enabled: true)
                optionChip("model", symbol: "cpu", text: launchModel.map { options.name(of: $0) } ?? L("默认模型"), set: launchModel != nil, enabled: true)
                optionChip("effort", symbol: "bolt", text: L("强度：%@", launchEffort.map { EffortLevel.name($0) } ?? L("默认")),
                           set: launchEffort != nil, enabled: true)
            }
        } else {
            claudeChips
        }
    }

    private var claudeChips: some View {
        FlowLayout(spacing: 6) {
            optionChip("mode", symbol: launchMode?.symbol ?? "shield", text: launchMode.map(\.title) ?? L("默认模式"), set: launchMode != nil, enabled: isClaude)
            optionChip("model", symbol: "cpu", text: launchModel.map(modelName) ?? L("默认模型"), set: launchModel != nil, enabled: isClaude)
            optionChip("effort", symbol: "bolt", text: L("强度：%@", EffortLevel.name(launchEffort)), set: launchEffort != nil, enabled: isClaude)
            optionChip("goal", symbol: "target", text: launchGoal.map { L("目标：%@", String($0.prefix(8)) + ($0.count > 8 ? "…" : "")) } ?? L("目标"),
                       set: launchGoal != nil, enabled: isClaude)
        }
    }

    private func optionChip(_ key: String, symbol: String, text: String, set: Bool, enabled: Bool) -> some View {
        let open = tray == key
        return Button {
            focused = false
            if key == "goal", tray != "goal" { goalText = launchGoal ?? "" }
            if tray == nil { trayHeight = nil }   // 从收着展开：按新内容的高度来，不沿用上次的
            withAnimation(Liquid.flow) { tray = open ? nil : key }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.app(size: 12, weight: .medium))
                Text(text).lineLimit(1)
            }
            .font(.ui(.footnote))
            .foregroundStyle(set ? Theme.claude : Color.primary)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background((set ? Theme.claude.opacity(0.12) : Color.primary.opacity(0.06)), in: Capsule())
            .overlay(Capsule().strokeBorder(open ? Theme.claude.opacity(0.4) : Color.clear, lineWidth: 0.5))
        }
        .buttonStyle(LiquidPressStyle(scale: 0.92))
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }

    /// 展开的那一块（11-29）：从一项换到另一项时旧的往左滑出、新的从右边滑进来，块的高度从旧的弹性变到新的（不是一下跳过去）。
    /// 高度用量出来的新内容高度、外面一层裁掉；滑走的那块量到的高度不算
    private func trayStage(_ key: String) -> some View {
        ZStack(alignment: .top) {
            trayView(key)
                .fixedSize(horizontal: false, vertical: true)
                .klOnGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                    guard tray == key, abs((trayHeight ?? 0) - h) > 0.5 else { return }
                    if trayHeight == nil { trayHeight = h } else { withAnimation(Liquid.flow) { trayHeight = h } }
                }
                .id(key)
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                        removal: .move(edge: .leading).combined(with: .opacity)))
        }
        .frame(height: trayHeight, alignment: .top)
        .clipped()
    }

    @ViewBuilder
    private func trayView(_ key: String) -> some View {
        if let options = agentOptions, key != "goal" {
            agentTray(key, options)
        } else {
            claudeTray(key)
        }
    }

    /// Codex 的：模式四档、它缓存的模型列表、所选模型支持的强度（没选模型按列表第一个）
    @ViewBuilder
    private func agentTray(_ key: String, _ options: AgentOptions) -> some View {
        switch key {
        case "mode":
            optionList(rows: [(nil as String?, L("默认模式"), L("照电脑上 Codex 的默认设置"))]
                       + (options.modes ?? CodexMode.all).map { ($0, CodexMode.title($0), CodexMode.detail($0)) },
                       selected: agentMode) { id in agentMode = id }
        case "model":
            optionList(rows: [(nil as String?, L("默认模型"), L("照电脑上 Codex 的设置"))] + (options.models ?? []).map { ($0.id, $0.name, "") },
                       selected: launchModel) { id in
                launchModel = id
                // 换了模型、原来选的强度它不支持：回到默认
                if let effort = launchEffort, !options.efforts(of: id ?? options.models?.first?.id).contains(effort) { launchEffort = nil }
            }
        default:
            let levels = [nil] + options.efforts(of: launchModel ?? options.models?.first?.id).map { Optional($0) }
            FlowLayout(spacing: 4) {
                ForEach(levels, id: \.self) { level in
                    let on = launchEffort == level
                    Button {
                        withAnimation(Liquid.flow) { launchEffort = level }
                        closeTray(after: 0.26)
                    } label: {
                        Text(level.map { EffortLevel.name($0) } ?? L("默认")).font(.ui(.footnote).weight(.medium))
                            .foregroundStyle(on ? Color.primary : Color.secondary)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(on ? Theme.claude.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(LiquidPressStyle(scale: 0.9))
                }
            }
            .padding(4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    @ViewBuilder
    private func claudeTray(_ key: String) -> some View {
        switch key {
        case "mode":
            optionList(rows: [(nil as String?, L("默认模式"), L("照电脑上 Claude Code 的默认设置"))]
                       + [PermissionMode.plan, .acceptEdits, .auto].map { ($0.rawValue, $0.title, $0.detail) },
                       selected: launchMode?.rawValue) { id in launchMode = id.flatMap(PermissionMode.init(rawValue:)) }
        case "model":
            optionList(rows: [(nil as String?, L("默认模型"), L("照电脑上 Claude Code 的设置"))]
                       + ModelChoice.choices(seen: model.sessions.map { $0.usage?.model }, current: launchModel).map { ($0.id, $0.name, "") },
                       selected: launchModel) { id in launchModel = id }
        case "effort":
            HStack(spacing: 4) {
                ForEach(EffortLevel.all, id: \.id) { level in
                    let on = (launchEffort ?? "auto") == level.id
                    Button {
                        withAnimation(Liquid.flow) { launchEffort = level.id == "auto" ? nil : level.id }
                        closeTray(after: 0.26)
                    } label: {
                        Text(level.id == "auto" ? L("默认") : level.name).font(.ui(.footnote).weight(.medium))
                            .foregroundStyle(on ? Color.primary : Color.secondary)
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                            .background(on ? Theme.claude.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(LiquidPressStyle(scale: 0.9))
                }
            }
            .padding(4)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        default:
            VStack(alignment: .leading, spacing: 8) {
                TextField(L("写下做到什么算完成，例如：全部测试通过并发截图"), text: $goalText, axis: .vertical)
                    .lineLimit(2...5).font(.ui(.subheadline))
                Text("目标只支持文字。图片请加在上面的任务里，会和目标一起发给 Agent。").font(.ui(.caption)).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    if RemoteConfig.shared.isOn(.voice) {
                        HoldToDictate { said in goalText = Dictation.append(said, to: goalText) }
                    } else {
                        Spacer(minLength: 4)
                    }
                    Button("清除") { launchGoal = nil; goalText = ""; withAnimation(Liquid.flow) { tray = nil } }
                        .buttonStyle(DecisionStyle(prominent: false))
                    Button("设为目标") {
                        let goal = goalText.trimmingCharacters(in: .whitespacesAndNewlines)
                        launchGoal = goal.isEmpty ? nil : goal
                        withAnimation(Liquid.flow) { tray = nil }
                    }
                    .buttonStyle(DecisionStyle(prominent: true))
                }
            }
            .padding(12)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func optionList(rows: [(String?, String, String)], selected: String?, pick: @escaping (String?) -> Void) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 { Divider() }
                Button {
                    withAnimation(Liquid.flow) { pick(row.0) }
                    closeTray(after: 0.3)
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.1).font(.ui(.subheadline).weight(.medium)).foregroundStyle(.primary)
                            if !row.2.isEmpty { Text(row.2).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(2) }
                        }
                        Spacer(minLength: 6)
                        if row.0 == selected {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.claude).transition(.scale.combined(with: .opacity))
                        }
                    }
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(LiquidPressStyle(scale: 0.98))
            }
        }
        .padding(.horizontal, 12)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func closeTray(after seconds: Double) {
        Task { @MainActor in
            try? await Task.sleep(milliseconds: Int(seconds * 1000))
            withAnimation(Liquid.flow) { tray = nil }
        }
    }

    private func modelName(_ id: String) -> String {
        ModelChoice.choices(seen: [id], current: id).first { $0.id == id }?.name ?? id
    }

    private var startButton: some View {
        Button { start() } label: {
            Group {
                if sending { ProgressView().tint(.white) } else { Text("开始").font(.ui(.headline)) }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(Theme.claude.opacity(canStart || sending ? 1 : 0.45), in: Capsule())
        }
        .buttonStyle(LiquidPressStyle(scale: 0.96))
        .disabled(!canStart)
    }

    // MARK: 选择页（项目 / 设备 / Agent）

    private struct PickRow: Identifiable {
        let id: String
        let title: String
        let sub: String
        var right = ""
        var on = false
        var disabled = false
        var glyph: String? = nil
        let action: () -> Void
    }

    private var pickerPage: some View {
        let (title, rows, note) = pickerContent(page)
        let q = query.trimmingCharacters(in: .whitespaces)
        let shown = q.isEmpty ? rows : rows.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.sub.localizedCaseInsensitiveContains(q) }
        let searchable = rows.count > 7
        // 可用高度 = 屏幕八成 - 头部 - 搜索框 - 说明 - 上下留白
        let room = maxHeight - 36 - 60 - (searchable ? 48 : 0) - (note == nil ? 0 : 40)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button { go(.main) } label: {
                    Image(systemName: "chevron.left").font(.app(size: 15, weight: .semibold))
                        .frame(width: 34, height: 34).background(Color.primary.opacity(0.07), in: Circle())
                }
                .buttonStyle(LiquidPressStyle(scale: 0.85))
                .accessibilityLabel("返回")
                Text(title).font(.ui(.title3).weight(.bold))
                Spacer()
                Text(L("%lld 个", count: rows.count)).font(.ui(.footnote)).foregroundStyle(.tertiary)
            }
            if searchable {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(L("搜索名称或设备"), text: $query).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.buttonStyle(.plain)
                    }
                }
                .font(.ui(.subheadline))
                .padding(.horizontal, 12).frame(height: 38)
                .background(Color.primary.opacity(0.06), in: Capsule())
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { Divider() }
                        Button(action: row.action) {
                            HStack(spacing: 10) {
                                if let glyph = row.glyph { AgentGlyph(glyph, size: 18).frame(width: 22) }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.title).font(.ui(.body).weight(row.on ? .semibold : .regular)).foregroundStyle(.primary).lineLimit(1)
                                    if !row.sub.isEmpty { Text(row.sub).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1) }
                                }
                                Spacer(minLength: 6)
                                if !row.right.isEmpty { Text(row.right).font(.ui(.caption)).foregroundStyle(.tertiary).lineLimit(1) }
                                if row.on { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.claude) }
                            }
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(LiquidPressStyle(scale: 0.98))
                        .disabled(row.disabled)
                        .opacity(row.disabled ? 0.45 : 1)
                    }
                    if shown.isEmpty {
                        Text("没有符合的结果").font(.ui(.subheadline)).foregroundStyle(.tertiary).frame(maxWidth: .infinity).padding(.vertical, 18)
                    }
                }
                .padding(.horizontal, 12)
                .klOnGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                    // 估的和量的差一点时跟着弹过去，不跳
                    guard abs(h - listHeight) > 0.5 else { return }
                    withAnimation(Liquid.flow) { listHeight = h }
                }
            }
            .frame(height: min(listHeight, max(120, room)))
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            if let note {
                Label { Text(note) } icon: { Image(systemName: "info.circle") }
                    .font(.ui(.caption)).foregroundStyle(.secondary)
            }
        }
    }

    private func pickerContent(_ page: Page) -> (String, [PickRow], String?) {
        switch page {
        case .project:
            // 同名的项目在几台电脑上都有：合成一行，下面写在哪几台上；选了优先用现在这台上的那份
            var order: [String] = []
            var byName: [String: [ProjectInfo]] = [:]
            for p in projects {
                if byName[p.name] == nil { order.append(p.name) }
                byName[p.name, default: []].append(p)
            }
            var rows = order.map { name -> PickRow in
                let copies = byName[name] ?? []
                let last = copies.compactMap(\.lastActive).max()
                return PickRow(id: name, title: name, sub: copies.map(\.sourceName).joined(separator: "、"), right: last.map { Bytes.relative($0) } ?? "",
                               on: picked?.name == name) {
                    let here = copies.first { $0.sourceId == picked?.sourceId } ?? copies[0]
                    choose(here)
                    go(.main)
                }
            }
            if let source = model.sources.first(where: { $0.id == picked?.sourceId }) ?? model.sources.first {
                rows.append(PickRow(id: "\u{1}other", title: L("打开其他文件夹…"), sub: L("在「%@」上浏览任意文件夹", source.name)) { browsing = source })
            }
            return (L("选择项目"), rows, nil)
        case .device:
            let having = Set(devicesHaving(picked?.name))
            let rows = model.sources.map { source in
                let has = having.contains(source.id)
                return PickRow(id: source.id, title: source.name,
                               sub: !source.online ? L("离线") : has ? L("有「%@」这个项目", picked?.name ?? "") : L("没有这个项目"),
                               right: has || !source.online ? "" : L("选它将换项目"),
                               on: picked?.sourceId == source.id, disabled: !source.online) {
                    if let same = projects.first(where: { $0.sourceId == source.id && $0.name == picked?.name }) {
                        choose(same)
                    } else if let other = projects.first(where: { $0.sourceId == source.id }) {
                        choose(other)
                    } else {
                        browsing = source
                        return
                    }
                    go(.main)
                }
            }
            return (L("选择设备"), rows, L("同一个项目在几台电脑上都有时，在这里选在哪台上做。"))
        default:
            let rows = agentChoices.map { id in
                let row = agents.first { $0.id == id }
                return PickRow(id: id, title: row?.label ?? Agents.info(id).name,
                        sub: row?.reason ?? (id == Agents.defaultID ? L("模式、模型、强度、目标都可设")
                                             : row?.options != nil ? L("模式、模型、强度都可设") : L("用这台电脑上的默认设置")),
                        on: agent == id, glyph: id) {
                    if agent != id {
                        // 各家的模型、强度写法不同：换了 agent 就清掉选过的，免得把 Claude 的模型名带给 Codex
                        launchModel = nil
                        launchEffort = nil
                        agentMode = nil
                    }
                    agent = id
                    if id != Agents.defaultID, row?.options == nil { tray = nil }
                    go(.main)
                }
            }
            return (L("选择 Agent"), rows, picked.map { L("只列出「%@」上装了的 Agent。", $0.sourceName) })
        }
    }

    /// 这台电脑上能开的 Agent：Claude Code + 电脑端说能启动的别家
    /// 能新建的有几家（新建不了的也列出来说明原因，但不算「可选」）
    private var startable: Int { agentChoices.filter { id in agents.first { $0.id == id }?.reason == nil }.count }
    private var agentChoices: [String] { (hasClaude ? [Agents.defaultID] : []) + agents.map(\.id) }

    /// 有这个名字的项目的电脑（sourceId）
    private func devicesHaving(_ name: String?) -> [String] {
        guard let name else { return [] }
        var seen = Set<String>()
        return projects.filter { $0.name == name }.map(\.sourceId).filter { seen.insert($0).inserted }
    }

    private func go(_ next: Page) {
        Haptics.tap()
        focused = false
        query = ""
        forward = next != .main
        // 11-29 反馈：点「项目」时面板一下从顶上掉下来——列表高度要等新页量出来才知道，旧值先用了一帧。
        // 换页前先按行数估好高度，和换页放在同一个动画里，面板从原来大小弹性过渡过去
        if next != .main { listHeight = estimatedListHeight(pickerContent(next).1) }
        withAnimation(Liquid.flow) { page = next; pickDrag = 0 }
    }

    /// 手势返回主页（SwipeBack 已经震过）
    private func back() {
        focused = false
        query = ""
        forward = false
        withAnimation(Liquid.flow) { page = .main; pickDrag = 0 }
    }

    /// 选择列表大概多高：每行上下留白 20 + 标题一行（+ 副标题一行）
    private func estimatedListHeight(_ rows: [PickRow]) -> CGFloat {
        let body = UIFont.preferredFont(forTextStyle: .body).lineHeight
        let caption = UIFont.preferredFont(forTextStyle: .caption1).lineHeight
        let total = rows.reduce(CGFloat(0)) { $0 + 20 + body + ($1.sub.isEmpty ? 0 : 2 + caption) }
        return rows.isEmpty ? 60 : total + CGFloat(rows.count - 1) / UIScreen.main.scale
    }

    /// 选上一个项目：没选项目时写的字跟过去
    private func choose(_ p: ProjectInfo) {
        let loose = (model.drafts[Self.looseDraft] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let key = ComposeTask.draftKey(p)
        if picked == nil, !loose.isEmpty, (model.drafts[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            model.setDraft(key, model.drafts[Self.looseDraft] ?? "")
            model.setDraft(Self.looseDraft, "")
        } else if let old = picked, old.id != p.id {
            // 换项目：写着的字跟着走
            let current = model.drafts[ComposeTask.draftKey(old)] ?? ""
            if !current.isEmpty, (model.drafts[key] ?? "").isEmpty {
                model.setDraft(key, current)
                model.setDraft(ComposeTask.draftKey(old), "")
            }
        }
        picked = p
    }

    // MARK: 数据

    private func loadProjects() async {
        if let preset = seed.preset { picked = preset }
        if projects.isEmpty, let cached = model.api.cached(ProjectsReply.self, "/api/projects") { adopt(cached.projects) }
        if let reply = try? await model.api.getCaching(ProjectsReply.self, "/api/projects") { adopt(reply.projects) }
        if let initial = seed.initialText, !initial.isEmpty, (model.drafts[draftKey] ?? "").isEmpty { model.setDraft(draftKey, initial) }
    }

    private func adopt(_ list: [ProjectInfo]) {
        projects = list.filter(\.exists)
        // 没定项目：默认最近用的那个（电脑端已经按开着的、最近的排在前面）
        if picked == nil, let first = projects.first { choose(first) }
    }

    private func loadAgents() async {
        agents = []
        agent = Agents.defaultID
        guard let p = picked else { return }
        let reply = try? await model.api.get("/api/launchable", ["sourceId": p.sourceId])
        guard picked?.sourceId == p.sourceId else { return }
        (hasClaude, agents) = ComposeTask.LaunchableAgent.parse(reply)
        // 这台没装 Claude Code：默认选第一个能新建的
        if !hasClaude { agent = agents.first { $0.reason == nil }?.id ?? Agents.defaultID }
        // 从项目详情「新建会话」来：项目没换就预选它最近在用的 Agent
        if let want = seed.agent, let preset = seed.preset, preset.sourceId == p.sourceId, preset.cwd == p.cwd,
           agentChoices.contains(want) { agent = want }
        #if SNAPSHOT
        // 截图版点不了选单：TARS_DEMO_AGENT 预选某家（看「无法新建」的说明）
        if let want = ProcessInfo.processInfo.environment["TARS_DEMO_AGENT"], agentChoices.contains(want) { agent = want }
        #endif
    }

    // MARK: 开始（同 NewSessionPage.go）

    private func start() {
        if let reason = otherAgent?.reason { model.flash(reason); return }
        guard let project = picked, canStart else { return }
        let prompt = (model.drafts[draftKey] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let images = attachments
        let key = draftKey
        Haptics.tap()
        focused = false
        sending = true
        Task {
            do {
                let goal = isClaude ? launchGoal : nil
                var body: [String: Any] = [
                    "sourceId": project.sourceId, "cwd": project.cwd, "text": goal.map { "/goal " + $0 } ?? prompt,
                    "images": goal != nil ? [] : images.map { ["name": $0.name, "data": $0.data.base64EncodedString()] },
                    "override": false, "worktree": false,
                ]
                if let otherAgent { body["agent"] = otherAgent.id }
                let tuned = isClaude && (launchMode != nil || launchModel != nil || launchEffort != nil || goal != nil)
                if isClaude {
                    var launch: [String: String] = [:]
                    if let launchMode { launch["mode"] = launchMode.rawValue }
                    if let launchModel { launch["model"] = launchModel }
                    if let launchEffort { launch["effort"] = launchEffort }
                    if !launch.isEmpty { body["launch"] = launch }
                } else if agentOptions != nil {
                    // Codex：当它的启动参数带上（-m、-c model_reasoning_effort、-s / -a），会话出来就是选好的，不用再切
                    var launch: [String: String] = [:]
                    if let agentMode { launch["mode"] = agentMode }
                    if let launchModel { launch["model"] = launchModel }
                    if let launchEffort { launch["effort"] = launchEffort }
                    if !launch.isEmpty { body["launch"] = launch }
                }
                let known = Set(model.sessions.map(\.key))
                if model.hostFeatures.contains("newSessionOnce") { body["cid"] = UUID().uuidString }
                let reply = try await model.api.post("/api/new-session", body: body)
                model.awaitNewSession(sourceId: project.sourceId, cwd: reply["cwd"] as? String ?? project.cwd, expectId: reply["sessionId"] as? String)
                if tuned {
                    model.planLaunch(LaunchPlan(sourceId: project.sourceId, cwd: reply["cwd"] as? String ?? project.cwd, known: known,
                                                until: Date().addingTimeInterval(180), expectId: reply["sessionId"] as? String ?? "",
                                                launched: reply["launched"] as? Bool == true, mode: launchMode, model: launchModel,
                                                effort: launchEffort, ultracode: false,
                                                followUp: goal != nil ? prompt : nil, images: goal != nil ? images : []))
                }
                model.setDraft(key, "")
                model.flash(reply["submitted"] as? Bool == true ? L("已开始，等待新会话出现…") : (reply["message"] as? String ?? L("已新建会话")))
                closeCreate?()
            } catch {
                sending = false
                model.show(error)
            }
        }
    }
}

/// 面板里「清除 / 设为目标」这类小按钮：灰底或主题色实心，按下回弹
struct DecisionStyle: ButtonStyle {
    let prominent: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.ui(.footnote).weight(.semibold))
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .padding(.horizontal, 14).frame(height: 34)
            .background(prominent ? Theme.claude : Color.primary.opacity(0.07), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(configuration.isPressed ? .easeOut(duration: 0.12) : Liquid.press, value: configuration.isPressed)
    }
}
/// 剪贴板里那张图：读出来的缩略图和要发的数据（读一次系统会问「允许粘贴」）
struct ClipboardPreview: Identifiable {
    let changeCount: Int
    let thumb: UIImage
    let prepared: (jpeg: Data, preview: Data)
    var id: Int { changeCount }

    /// 哪一份剪贴板内容已经试着读过（不管允不允许）：同一份不反复问
    @MainActor static var tried = -1

    /// 读剪贴板里的图：要在主线程读系统才弹「允许粘贴」（后台线程读直接被拒、不弹框）；不允许 / 读不到返回 nil
    @MainActor static func read() async -> ClipboardPreview? {
        let count = UIPasteboard.general.changeCount
        // 先只看类型（不弹框）挑一种，只读一次：读几次就可能问几次
        let board = UIPasteboard.general
        var data: Data?
        #if SNAPSHOT
        // 模拟器弹不出「允许粘贴」（直接当拒绝）：截图版 TARS_DEMO_CLIPFILE=<图片路径> 当作同意后读到的图，测气泡用
        if let file = ProcessInfo.processInfo.environment["TARS_DEMO_CLIPFILE"], board.hasImages {
            data = try? Data(contentsOf: URL(fileURLWithPath: file))
        }
        #endif
        if data != nil {
        } else if let type = ["public.png", "public.jpeg", "public.heic"].first(where: { board.contains(pasteboardTypes: [$0]) }) {
            data = board.data(forPasteboardType: type)
        } else {
            data = board.image?.pngData()
        }
        guard let data else { return nil }
        let prepared = await Task.detached(priority: .userInitiated) { ImagePrep.prepare(data) }.value
        guard let prepared, let thumb = UIImage(data: prepared.preview) else { return nil }
        return ClipboardPreview(changeCount: count, thumb: thumb, prepared: prepared)
    }
}

/// 剪贴板图片气泡：样子同「最近的截图」，点一下加进要发的图；15 秒没点收起（「粘贴」按钮回来）
struct ClipboardBubble: View {
    let clip: ClipboardPreview
    @Binding var current: ClipboardPreview?
    let onPick: ((jpeg: Data, preview: Data)) -> Void

    var body: some View {
        Button {
            withAnimation(.klSnappy) { current = nil }
            onPick(clip.prepared)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("剪贴板里的图片")).font(.ui(.caption2)).foregroundStyle(.secondary)
                Image(uiImage: clip.thumb).resizable().scaledToFill()
                    .frame(width: 84, height: 136)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .padding(8)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("粘贴剪贴板里的图片")
        .task(id: clip.id) {
            try? await Task.sleep(seconds: 15)
            withAnimation(.klSnappy) { if current?.id == clip.id { current = nil } }
        }
    }
}
#endif
