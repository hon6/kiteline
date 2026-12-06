import AppKit
import SwiftUI
import KitelineKit

/// 工单模式使用引导（12-06 反馈：「工单功能，做详细使用说明，用户打开工单功能后，弹出使用引导。引导用户配置，如何使用。
/// 引导教程左下角可以勾选不再提示」）。五页：概览（流程）、接入机器人、设置客服、接待与建单、处理与完成。
/// 版式同「多 Agent 协作」教程（TeamGuide.swift）：顶上步骤条、示意图、编号步骤；文案里的按钮名和工单窗口一致
/// （界面改了字要同步这里和客户端 DeskGuideWindow.cs）。
/// 什么时候弹：设置 →「实验性功能」打开「启用工单」时（Desk.setEnabled(true)）；左下角勾了「不再提示」就不再自动弹（偏好 deskGuideHidden）。
/// 「实验性功能」页的「使用说明」随时能再开（勾过也能开）。最后一页「去配置」打开工单窗口的「客服设置 → 渠道与项目」。
/// 测试实例不自动弹（CCPULSE_DESK_GUIDE=1 才弹）；自测截图 `deskguide:<0-4>:<png>`
final class DeskGuideWindowController: NSWindowController, NSWindowDelegate {
    static let shared = DeskGuideWindowController()
    static let hiddenKey = "deskGuideHidden"
    let model = DeskGuideModel()

    private init() {
        let hosting = NSHostingController(rootView: DeskGuideFlow(model: model).tarsLook(wrapButtons: true))
        if #available(macOS 13, *) { hosting.sizingOptions = [] }
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.title = L("工单使用说明")
        window.setContentSize(NSSize(width: 800, height: 720))
        window.contentMinSize = NSSize(width: 720, height: 560)
        window.isReleasedWhenClosed = false
        NotificationCenter.default.addObserver(forName: Lang.didChange, object: nil, queue: .main) { [weak window] _ in
            window?.title = L("工单使用说明")
        }
        super.init(window: window)
        window.delegate = self
    }

    required init?(coder: NSCoder) { fatalError() }

    static var hidden: Bool {
        get { AppConfig.defaults.bool(forKey: hiddenKey) }
        set { AppConfig.defaults.set(newValue, forKey: hiddenKey) }
    }

    /// 打开工单功能时调：没勾「不再提示」就弹
    static func showIfWanted() {
        let forced = ProcessInfo.processInfo.environment["CCPULSE_DESK_GUIDE"] == "1"
        guard !AppConfig.isolated || forced else { return }
        guard !hidden else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            Log.write("工单使用说明：打开工单功能，自动弹出")
            shared.show()
        }
    }

    /// 自测：打开时不弹到前面（见 SelfTest 的 deskguide:quiet）
    static var quiet = false

    func show(step: DeskGuideModel.Step = .overview) {
        model.step = step
        model.hide = Self.hidden
        Log.write("工单使用说明：打开（第 \(step.rawValue) 页）")
        if Self.quiet { _ = showForCapture(step: step); return }
        NSApp.setActivationPolicy(.regular)
        if let window, window.isVisible != true {
            // 从工单窗口顶栏「?」打开：居中压在工单窗口上；工单窗口置顶了，说明也跟着浮在上面，不然被它挡住
            if let desk = DeskWindowController.shared.window, desk.isVisible {
                window.setFrameOrigin(NSPoint(x: desk.frame.midX - window.frame.width / 2, y: desk.frame.midY - window.frame.height / 2))
                window.level = desk.level
            } else {
                window.center()
                window.level = .normal
            }
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 自测截图用：切到某一页、放到屏幕里压在最底下、全透明鼠标穿透（用户看不见）
    func showForCapture(step: DeskGuideModel.Step) -> NSWindow? {
        model.step = step
        model.hide = Self.hidden
        window?.alphaValue = 0
        window?.ignoresMouseEvents = true
        window?.setFrameOrigin(NSPoint(x: 60, y: 60))
        window?.orderBack(nil)
        return window
    }

    /// 「去配置」：打开工单窗口，切到「客服设置 → 渠道与项目」（同 DeskPage 的 @AppStorage）
    func goConfigure(showDesk: Bool = true) {
        UserDefaults.standard.set("settings", forKey: "deskTab")
        UserDefaults.standard.set("channels", forKey: "deskSettingsSection")
        close()
        if showDesk { DeskWindowController.shared.show() }
    }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async {
            if !MainWindowController.shared.isVisible && !SettingsWindowController.shared.isVisible && !DeskWindowController.shared.isVisible {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
}

final class DeskGuideModel: ObservableObject {
    enum Step: Int, CaseIterable, Identifiable {
        case overview, channel, setup, chat, ticket
        var id: Int { rawValue }

        var ordinal: String {
            switch self {
            case .overview: return L("概览")
            case .channel: return L("第一步")
            case .setup: return L("第二步")
            case .chat: return L("第三步")
            case .ticket: return L("第四步")
            }
        }

        var title: String {
            switch self {
            case .overview: return L("怎么运转")
            case .channel: return L("接入机器人")
            case .setup: return L("设置客服")
            case .chat: return L("接待与建单")
            case .ticket: return L("处理与完成")
            }
        }
    }

    @Published var step = Step.overview
    /// 左下角「不再提示」：勾上马上记住
    @Published var hide = false {
        didSet { if hide != oldValue { DeskGuideWindowController.hidden = hide } }
    }
}

// MARK: - 窗口内容

struct DeskGuideFlow: KLView {
    @ObservedObject var model: DeskGuideModel
    private static let readable: CGFloat = 940

    var klBody: some View {
        VStack(spacing: 0) {
            DGStepBar(model: model)
                .frame(maxWidth: Self.readable)
                .padding(.top, 18)
                .padding(.horizontal, 32)
            ScrollView {
                Group {
                    switch model.step {
                    case .overview: DGOverviewPage()
                    case .channel: DGChannelPage()
                    case .setup: DGSetupPage()
                    case .chat: DGChatPage()
                    case .ticket: DGTicketPage()
                    }
                }
                .padding(.horizontal, 40)
                .padding(.vertical, 24)
                .frame(maxWidth: Self.readable, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .id(model.step)
            Divider()
            footer
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
        }
        .frame(minWidth: 720, minHeight: 560)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Toggle("不再提示", isOn: $model.hide)
                .toggleStyle(.checkbox)
                .help(L("勾选后打开工单功能时不再自动弹出；可在设置 →「实验性功能」中点「使用说明」再次查看"))
            Spacer()
            if let previous = DeskGuideModel.Step(rawValue: model.step.rawValue - 1) {
                Button("上一步") { model.step = previous }.tarsButton().controlSize(.large)
            }
            if let next = DeskGuideModel.Step(rawValue: model.step.rawValue + 1) {
                Button("下一步") { model.step = next }.tarsButton(prominent: true).controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("去配置") { DeskGuideWindowController.shared.goConfigure() }
                    .tarsButton(prominent: true).controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// 顶上的五页（同多 Agent 协作教程的步骤条）
private struct DGStepBar: KLView {
    @ObservedObject var model: DeskGuideModel

    var klBody: some View {
        HStack(spacing: 8) {
            ForEach(DeskGuideModel.Step.allCases) { step in
                let current = step == model.step
                let done = step.rawValue < model.step.rawValue
                Button { model.step = step } label: {
                    HStack(spacing: 9) {
                        ZStack {
                            Circle().fill(current || done ? Color.tarsBrand : Color.primary.opacity(0.08))
                            if done {
                                Image(systemName: "checkmark").font(.appFixed(size: 10, weight: .bold)).foregroundStyle(.white)
                            } else {
                                Text("\(step.rawValue + 1)").font(.appFixed(size: 11, weight: .bold))
                                    .foregroundStyle(current ? Color.white : Color.secondary)
                            }
                        }
                        .frame(width: 22, height: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(step.ordinal).font(.app(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                            Text(step.title).font(.app(size: 12.5, weight: current ? .semibold : .regular))
                                .foregroundStyle(current ? Color.primary : Color.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(current ? Color.tarsBrand.opacity(0.14) : Color.clear))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .hairlineBorder(current ? Color.tarsBrand.opacity(0.32) : Color.primary.opacity(0.08)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - 共用的小部件

private enum DGLook {
    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                           blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        })
    }

    /// 示意图的底、卡片（同多 Agent 协作教程）
    static let stage = dynamic(light: 0xF1ECE4, dark: 0x15130F)
    static let card = dynamic(light: 0xFFFFFF, dark: 0x26231F)
    static let ok = Color(hex: 0x34C759)
    static let green = Color(hex: 0x07C160)
}

private struct DGHeader: KLView {
    let title: String
    let detail: String

    var klBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.app(size: 21, weight: .semibold))
            Text(detail).font(.app(size: 13)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct DGStage<Content: View>: KLView {
    @ViewBuilder let content: () -> Content

    var klBody: some View {
        content()
            .padding(.vertical, 22)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
            .background(DGLook.stage, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).hairlineBorder(Color.primary.opacity(0.08)))
    }
}

/// 编号的几条「怎么做」
private struct DGSteps: KLView {
    let items: [String]

    var klBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, text in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(index + 1)").font(.appFixed(size: 10.5, weight: .bold)).foregroundStyle(Color.tarsBrand)
                        .frame(width: 19, height: 19)
                        .overlay(Circle().hairlineBorder(Color.tarsBrand.opacity(0.55)))
                    Text(text).font(.app(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 1)
                }
            }
        }
        .tarsCard(padding: 16)
    }
}

private struct DGCard<Content: View>: KLView {
    var width: CGFloat? = nil
    @ViewBuilder let content: () -> Content

    var klBody: some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .padding(14)
            .frame(width: width, alignment: .leading)
            .background(DGLook.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).hairlineBorder(Color.primary.opacity(0.08)))
            .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
    }
}

/// 小标签（状态、项目）
private struct DGPill: KLView {
    let text: String
    var symbol: String? = nil
    var color: Color = .secondary
    var solid = false

    var klBody: some View {
        HStack(spacing: 3) {
            if let symbol { Image(systemName: symbol).font(.appFixed(size: 8.5, weight: .medium)) }
            Text(text).lineLimit(1)
        }
        .font(.app(size: 10, weight: solid ? .semibold : .regular))
        .foregroundStyle(solid ? Color.white : color)
        .padding(.horizontal, 7).frame(height: 18)
        .background(solid ? color : color.opacity(0.1), in: Capsule(style: .circular))
    }
}

/// 一个圆角图标块 + 两行字（流程图里的一站）
private struct DGNode: KLView {
    let symbol: String
    let title: String
    let sub: String
    var tint: Color = .tarsBrand

    var klBody: some View {
        VStack(spacing: 7) {
            Image(systemName: symbol).font(.app(size: 17, weight: .medium)).foregroundStyle(tint)
                .frame(width: 42, height: 42)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).hairlineBorder(tint.opacity(0.3)))
            Text(title).font(.app(size: 12, weight: .semibold)).lineLimit(1)
            Text(sub).font(.app(size: 10)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 104)
    }
}

private struct DGArrow: KLView {
    var klBody: some View {
        Image(systemName: "arrow.right").font(.app(size: 11, weight: .semibold)).foregroundStyle(Color.primary.opacity(0.3))
            .padding(.top, 14)
    }
}

private func dgPoint(_ symbol: String, _ title: String, _ detail: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
        Image(systemName: symbol).font(.app(size: 15)).foregroundStyle(Color.tarsBrand)
        Text(title).font(.app(size: 13, weight: .semibold))
        Text(detail).font(.app(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .tarsCard(padding: 14)
}

// MARK: 概览

private struct DGOverviewPage: KLView {
    var klBody: some View {
        VStack(alignment: .leading, spacing: 18) {
            DGHeader(title: L("用 AI 客服接待提问，问题自动变成工单"),
                     detail: L("把企业微信智能机器人或飞书自建应用接到 Kiteline：AI 客服在群聊和私聊里接待提问人，按知识库答疑、内部核实问题；确认是系统问题或需求时提交工单，并自动开一个会话处理。处理完、你发版上线后标记完成，客服再告诉提问人。"))
            DGStage {
                HStack(alignment: .top, spacing: 6) {
                    DGNode(symbol: "person.2", title: L("提问人"), sub: L("企业微信 / 飞书里提问"))
                    DGArrow()
                    DGNode(symbol: "bubble.left.and.bubble.right", title: L("AI 客服"), sub: L("答疑、内部核实"))
                    DGArrow()
                    DGNode(symbol: "doc.text", title: L("工单"), sub: L("按规则自动指派"))
                    DGArrow()
                    DGNode(symbol: "terminal", title: L("处理会话"), sub: L("改代码、交付测试报告"))
                    DGArrow()
                    DGNode(symbol: "checkmark.seal", title: L("你"), sub: L("发版后标记完成"), tint: DGLook.ok)
                }
            }
            HStack(alignment: .top, spacing: 12) {
                dgPoint("lock.shield", L("只排查、不动手"), L("客服只读知识库和项目资料，查询数据只用于内部核实，不把查到的数据发给提问人。"))
                dgPoint("checkmark.shield", L("工单只在团队内部"), L("提问人看不到工单和编号，只在问题处理好时收到告知。"))
                dgPoint("bolt.horizontal", L("直连、免费"), L("机器人从值守电脑直连企业微信或飞书，不经 Kiteline 服务器。"))
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: 第一步 接入机器人

private struct DGChannelPage: KLView {
    var klBody: some View {
        VStack(alignment: .leading, spacing: 18) {
            DGHeader(title: L("第一步：接入机器人"),
                     detail: L("在工单窗口的「客服设置 → 渠道与项目」里添加渠道。机器人连在值守电脑上（默认是这台电脑），这台电脑开着，客服才在线。"))
            DGStage {
                HStack(alignment: .top, spacing: 14) {
                    DGCard(width: 260) {
                        HStack(spacing: 7) {
                            Image(systemName: "message").font(.app(size: 13)).foregroundStyle(DGLook.green)
                            Text("企业微信").font(.app(size: 12.5, weight: .semibold))
                        }
                        Text("管理后台 → 应用管理 → 智能机器人 → 创建，连接方式选「长连接」").font(.app(size: 10.5)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        field("Bot ID")
                        field("Secret")
                    }
                    DGCard(width: 260) {
                        HStack(spacing: 7) {
                            Image(systemName: "paperplane").font(.app(size: 13)).foregroundStyle(Color.blue)
                            Text("飞书").font(.app(size: 12.5, weight: .semibold))
                        }
                        Text("开放平台 → 企业自建应用 → 添加「机器人」能力，事件用长连接接收").font(.app(size: 10.5)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        field("App ID")
                        field("App Secret")
                    }
                }
            }
            DGSteps(items: [
                L("打开工单窗口，切到顶部的「客服设置」，在左边选「渠道与项目」，点「添加渠道」。"),
                L("企业微信：在企业微信管理后台 → 应用管理 → 智能机器人中创建机器人，连接方式选「长连接」，把 Bot ID 和 Secret 填进来。"),
                L("飞书：在飞书开放平台创建企业自建应用并添加「机器人」能力；事件订阅选「使用长连接接收事件」，订阅「接收消息」和「用户进入与机器人的会话」；开通读取与发送单聊、群聊消息、获取用户基本信息的权限（要收图片和文件，再开通「获取与上传图片或文件资源」）；发布应用后把 App ID 和 App Secret 填进来。"),
                L("在渠道里勾选「服务的项目」：客服会查阅这些项目的文档和项目记忆来回答，工单也会开在对应的项目里。服务多个项目时，客服会先问清是哪个项目。"),
                L("保存后打开左上角「工单模式」总开关，机器人即开始接待。密钥只保存在值守电脑上。"),
            ])
        }
    }

    private func field(_ label: String) -> some View {
        HStack {
            Text(verbatim: label).font(.app(size: 10.5)).foregroundStyle(.secondary)
            Spacer()
            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.06)).frame(width: 130, height: 20)
        }
    }
}

// MARK: 第二步 设置客服

private struct DGSetupPage: KLView {
    var klBody: some View {
        VStack(alignment: .leading, spacing: 18) {
            DGHeader(title: L("第二步：设置客服怎么接待"),
                     detail: L("「客服设置」左边每一节管一件事，都有默认值，可以先用默认值跑起来，再按需要调整。改完点「保存」。"))
            DGStage {
                DGCard(width: 520) {
                    row("bubble.left.and.bubble.right", L("渠道与项目"), L("接入的机器人、各自服务的项目"))
                    row("cpu", L("客服与模型"), L("客服用的 Agent 和模型，锁成只读"))
                    row("books.vertical", L("知识与口径"), L("知识库文件夹、回答的口径和边界"))
                    row("magnifyingglass", L("数据查询"), L("内部核实用的只读查询"))
                    row("clock", L("工作时间"), L("几点到几点受理、时区、休息话术"))
                    row("text.bubble", L("接待话术"), L("欢迎语、兜底话术、完成告知"))
                    row("arrow.triangle.branch", L("自动指派"), L("建单后开在哪台电脑、哪个项目、用哪个 Agent"))
                    row("bell", L("推送"), L("哪些事推送给你"))
                }
            }
            DGSteps(items: [
                L("知识与口径：选一个知识库文件夹（产品说明、常见问题都放进去），客服按它回答；超出范围的会请你插话。"),
                L("自动指派：按工单类型和影响端添加规则，选好电脑、项目文件夹和 Agent；机器人绑了项目时直接开在那个项目里。"),
                L("工作时间：设置受理时段和时区，其他时间自动回复休息话术。"),
                L("接待话术：改欢迎语、兜底话术和问题处理好后告诉提问人的话。"),
                L("值守电脑：左下角可以换一台电脑值守，对话、工单、设置和知识库会一起搬过去。"),
            ])
        }
    }

    private func row(_ symbol: String, _ title: String, _ sub: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.app(size: 12)).foregroundStyle(Color.tarsBrand).frame(width: 22)
            Text(title).font(.app(size: 12, weight: .semibold)).frame(width: 84, alignment: .leading)
            Text(sub).font(.app(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}

// MARK: 第三步 接待与建单

private struct DGChatPage: KLView {
    var klBody: some View {
        VStack(alignment: .leading, spacing: 18) {
            DGHeader(title: L("第三步：接待提问、创建工单"),
                     detail: L("每位提问人一段独立的对话。客服自动回复，你可以随时插话；需要你处理的对话排在最前面。"))
            DGStage {
                VStack(alignment: .leading, spacing: 10) {
                    bubble(L("这个套餐我想改一下次数，要怎么操作？"), mine: false)
                    bubble(L("已记录下来，稍后由同事回复您。"), mine: true)
                    HStack(spacing: 10) {
                        Image(systemName: "lightbulb").font(.app(size: 12)).foregroundStyle(Color.tarsBrand)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("建议创建工单").font(.app(size: 11.5, weight: .semibold))
                            Text("提问人需要修改套餐次数，系统暂不支持").font(.app(size: 10.5)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Text("忽略").font(.app(size: 11)).foregroundStyle(.secondary)
                        Text("一键创建工单").font(.app(size: 11, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 10).frame(height: 24)
                            .background(Color.tarsBrand, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .padding(10)
                    .background(Color.tarsBrand.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).hairlineBorder(Color.tarsBrand.opacity(0.3)))
                }
                .frame(maxWidth: 520)
            }
            DGSteps(items: [
                L("客服确认是系统问题时，会以提问人的名义提交工单并自动开会话处理，不用你操作。"),
                L("提问人提的是需求时，客服先核实现状，再提醒你「建议创建工单」：点「一键创建工单」，在弹出的窗口里勾选相关聊天记录、修改标题、补充给处理会话的说明，确认后建单；不需要就点「忽略」，自己回复提问人。"),
                L("在对话里直接输入即可插话，提问人看到的仍是客服；可以发常用话术、语音、图片和文件。"),
                L("对话右侧的「工单」页签列出这位提问人的全部工单；下方「创建工单」可随时勾选聊天记录手动建单。"),
            ])
        }
    }

    private func bubble(_ text: String, mine: Bool) -> some View {
        HStack {
            if mine { Spacer(minLength: 60) }
            Text(text).font(.app(size: 11.5))
                .foregroundStyle(mine ? Color.white : Color.primary)
                .padding(.horizontal, 11).padding(.vertical, 7)
                .background(mine ? Color.tarsBrand : DGLook.card, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            if !mine { Spacer(minLength: 60) }
        }
    }
}

// MARK: 第四步 处理与完成

private struct DGTicketPage: KLView {
    var klBody: some View {
        VStack(alignment: .leading, spacing: 18) {
            DGHeader(title: L("第四步：跟进处理、发版后标记完成"),
                     detail: L("工单按自动指派规则开会话处理。处理会话交付原因、改动和测试报告后，工单进入「待发版」并推送给你。"))
            DGStage {
                DGCard(width: 470) {
                    HStack(spacing: 7) {
                        Text(verbatim: "T-0012").font(.appFixed(size: 10.5, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary)
                        Text("套餐次数支持修改").font(.app(size: 12.5, weight: .semibold))
                        Spacer()
                        DGPill(text: L("待发版"), color: DGLook.ok, solid: true)
                    }
                    HStack(spacing: 0) {
                        stage(L("已创建"), done: true)
                        line(true)
                        stage(L("处理中"), done: true)
                        line(true)
                        stage(L("待发版"), done: true, current: true)
                        line(false)
                        stage(L("已完成"), done: false)
                    }
                    HStack(spacing: 6) {
                        DGPill(text: "web", symbol: "folder")
                        DGPill(text: L("测试 5/5"), color: DGLook.ok)
                        Spacer()
                        Text("已发版，标记完成").font(.app(size: 11, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 10).frame(height: 24)
                            .background(Color.tarsBrand, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                }
            }
            DGSteps(items: [
                L("工单详情顶上是处理会话：点开就是平常的会话页，可以继续发消息；会话回复完毕后工单自动回到「待发版」。"),
                L("处理中的工单可以暂停、继续、改派到其他指派规则，或标记为不处理。"),
                L("发版上线后，在「工单」页勾选工单点「已完成」（可附带版本号、修改告知内容），客服会告诉提问人问题已经处理好。"),
                L("iPhone、iPad 和微信小程序上同步显示工单入口，可以在手机上接待、插话和跟进工单。"),
            ])
        }
    }

    private func stage(_ title: String, done: Bool, current: Bool = false) -> some View {
        VStack(spacing: 4) {
            Circle().fill(done ? (current ? Color.tarsBrand : DGLook.ok) : Color.primary.opacity(0.12)).frame(width: 10, height: 10)
            Text(title).font(.app(size: 10, weight: current ? .semibold : .regular)).foregroundStyle(current ? Color.primary : Color.secondary)
                .lineLimit(1).fixedSize()
        }
    }

    private func line(_ done: Bool) -> some View {
        Rectangle().fill(done ? DGLook.ok.opacity(0.6) : Color.primary.opacity(0.12)).frame(height: 1.5).frame(maxWidth: .infinity)
            .padding(.bottom, 16)
    }
}
