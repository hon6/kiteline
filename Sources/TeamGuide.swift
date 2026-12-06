import AppKit
import SwiftUI
import KitelineKit

/// 「多 Agent 协作」教程（12-03 起：多 agent 怎么用要有引导教程，电脑端第一次要弹）。五页：
/// 概览（你 → 负责人 → 成员）、建群、拉 Agent 分工、交代需求（计划卡片）、跟进验收（任务板、等确认、其他电脑上的 Agent）。
/// 示意图照真实界面画的简化版，文案里的按钮名和界面上一致（界面改了字要同步这里和客户端 TeamGuideWindow.cs）。
/// 什么时候弹：主窗口出现时弹一次（新手引导开着就先不弹，等它点「开始使用」回到主窗口再弹；中途关掉也算弹过）；
/// 菜单「Kiteline → 多 Agent 协作…」、主窗口欢迎页随时能再开。最后一页「开始组队」打开拉群面板。
/// 测试实例不自动弹（CCPULSE_TEAM_GUIDE=1 才弹，每次都弹；=capture 照正式版的规矩判断、弹成看不见的自测窗口）；自测截图 `teamguide:<0-4>:<png>`
final class TeamGuideWindowController: NSWindowController, NSWindowDelegate {
    static let shared = TeamGuideWindowController()
    private static let shownKey = "teamGuideShown"
    let model = TeamGuideModel()

    private init() {
        let hosting = NSHostingController(rootView: TeamGuideFlow(model: model).tarsLook(wrapButtons: true))
        if #available(macOS 13, *) { hosting.sizingOptions = [] }
        let window = NSWindow(contentViewController: hosting)
        // 同新手引导：有标题栏、红黄绿钮都能用
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.title = L("多 Agent 协作")
        window.setContentSize(NSSize(width: 800, height: 720))
        window.contentMinSize = NSSize(width: 720, height: 560)
        window.isReleasedWhenClosed = false
        NotificationCenter.default.addObserver(forName: Lang.didChange, object: nil, queue: .main) { [weak window] _ in
            window?.title = L("多 Agent 协作")
        }
        super.init(window: window)
        window.delegate = self
    }

    required init?(coder: NSCoder) { fatalError() }

    var isVisible: Bool { window?.isVisible == true }

    /// 主窗口每次出来时调：没弹过就在它上面弹一次。新手引导开着（刚装好第一次打开）先不弹、不记，
    /// 等用户走完引导点「开始使用」（会再调主窗口的 show）时再弹，免得两个窗口叠在一起
    static func showOnce() {
        let mode = ProcessInfo.processInfo.environment["CCPULSE_TEAM_GUIDE"]
        let forced = mode == "1", capture = mode == "capture"
        guard !AppConfig.isolated || forced || capture else { return }
        guard forced || !AppConfig.defaults.bool(forKey: shownKey) else { return }
        // 等主窗口先出来；新手引导是主窗口出来 0.8 秒后弹的，这里晚一点再看它开没开
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            guard forced || !AppConfig.defaults.bool(forKey: shownKey) else { return }
            guard !OnboardingWindowController.shared.isVisible, MainWindowController.shared.isVisible, !shared.isVisible else { return }
            AppConfig.defaults.set(true, forKey: shownKey)
            Log.write("多 Agent 协作教程：第一次打开主窗口，自动弹出")
            if capture { _ = shared.showForCapture(step: .overview) } else { shared.show() }
        }
    }

    func show(step: TeamGuideModel.Step = .overview) {
        model.step = step
        NSApp.setActivationPolicy(.regular)
        if window?.isVisible != true { window?.center() }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 自测截图用：切到某一页、放到屏幕里压在最底下（不激活、不抢焦点）、全透明鼠标穿透（用户看不见），返回窗口
    func showForCapture(step: TeamGuideModel.Step) -> NSWindow? {
        model.step = step
        window?.alphaValue = 0
        window?.ignoresMouseEvents = true
        window?.setFrameOrigin(NSPoint(x: 60, y: 60))
        window?.orderBack(nil)
        return window
    }

    /// 「开始组队」：回到主窗口打开拉群面板（自测时 showMain = false：主窗口在屏幕外，不去激活它）
    func startTeam(showMain: Bool = true) {
        close()
        if showMain { MainWindowController.shared.show() }
        DispatchQueue.main.async { KitelineModel.shared.groupSeed = [] }
    }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async {
            if !MainWindowController.shared.isVisible && !SettingsWindowController.shared.isVisible { NSApp.setActivationPolicy(.accessory) }
        }
    }
}

final class TeamGuideModel: ObservableObject {
    enum Step: Int, CaseIterable, Identifiable {
        case overview, create, members, plan, follow
        var id: Int { rawValue }

        var ordinal: String {
            switch self {
            case .overview: return L("概览")
            case .create: return L("第一步")
            case .members: return L("第二步")
            case .plan: return L("第三步")
            case .follow: return L("第四步")
            }
        }

        var title: String {
            switch self {
            case .overview: return L("组队方式")
            case .create: return L("建群")
            case .members: return L("拉 Agent")
            case .plan: return L("交代需求")
            case .follow: return L("跟进验收")
            }
        }
    }

    @Published var step = Step.overview
}

// MARK: - 侧栏「群」页签第一行

/// 侧栏「群」页签最上面一行「＋ 创建多 Agent 协作群」（12-03 反馈：建群放在顶部第一个，原来是页签右边的小按钮）：点了弹拉群面板。
/// 悬停只换底色，不增删控件、不改尺寸（侧栏触控板滚动的规矩）
struct NewTeamGroupRow: KLView {
    let action: () -> Void
    @State private var hover = false

    var klBody: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "plus").font(.appFixed(size: 13, weight: .semibold)).foregroundStyle(Color.tarsBrand)
                    .frame(width: 32, height: 32)
                    .background(Color.tarsBrand.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).hairlineBorder(Color.tarsBrand.opacity(0.35)))
                VStack(alignment: .leading, spacing: 1) {
                    Text("创建多 Agent 协作群").font(.app(size: 13, weight: .semibold)).foregroundStyle(Color.tarsBrand).lineLimit(1)
                    Text("拉几个 Agent 组队，负责人分工派活").font(.app(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hover ? Color.primary.opacity(0.06) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(L("把几个会话或 Agent 拉进一个群，指定负责人分工协作"))
    }
}

// MARK: - 颜色（同群聊页：暖一点的底、负责人的描边色）

private enum GuideLook {
    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                           blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        })
    }

    /// 群聊页底色（Theme.groupBackground）
    static let stage = dynamic(light: 0xF1ECE4, dark: 0x15130F)
    /// 负责人描边（Theme.groupTint）
    static let tint = dynamic(light: 0xB8742A, dark: 0xD9A05B)
    /// 卡片、气泡
    static let card = dynamic(light: 0xFFFFFF, dark: 0x26231F)
    /// 建群按钮的绿（同拉群面板）
    static let green = Color(hex: 0x07C160)
    static let done = Color(hex: 0x34C759)
}

// MARK: - 窗口内容

struct TeamGuideFlow: KLView {
    @ObservedObject var model: TeamGuideModel
    private static let readable: CGFloat = 940

    var klBody: some View {
        VStack(spacing: 0) {
            TeamStepBar(model: model)
                .frame(maxWidth: Self.readable)
                .padding(.top, 18)
                .padding(.horizontal, 32)
            ScrollView {
                Group {
                    switch model.step {
                    case .overview: OverviewPage()
                    case .create: CreatePage()
                    case .members: MembersPage()
                    case .plan: PlanPage()
                    case .follow: FollowPage()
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
            Button("稍后再说") { TeamGuideWindowController.shared.close() }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            Text("可随时在菜单「Kiteline → 多 Agent 协作」中再次打开")
                .font(.app(size: 11)).foregroundStyle(.tertiary)
            Spacer()
            if let previous = TeamGuideModel.Step(rawValue: model.step.rawValue - 1) {
                Button("上一步") { model.step = previous }.tarsButton().controlSize(.large)
            }
            if let next = TeamGuideModel.Step(rawValue: model.step.rawValue + 1) {
                Button("下一步") { model.step = next }.tarsButton(prominent: true).controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("开始组队") { TeamGuideWindowController.shared.startTeam() }
                    .tarsButton(prominent: true).controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// 顶上的五页（同新手引导的步骤条）
private struct TeamStepBar: KLView {
    @ObservedObject var model: TeamGuideModel

    var klBody: some View {
        HStack(spacing: 8) {
            ForEach(TeamGuideModel.Step.allCases) { step in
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

private struct GuideHeader: KLView {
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

/// 示意图的底：群聊页那种暖底、圆角、细边，内容居中
private struct GuideStage<Content: View>: KLView {
    @ViewBuilder let content: () -> Content

    var klBody: some View {
        content()
            .padding(.vertical, 22)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
            .background(GuideLook.stage, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).hairlineBorder(Color.primary.opacity(0.08)))
    }
}

/// 「怎么做」：编号的几条
private struct GuideSteps: KLView {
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

/// 成员条上的一个成员：agent 标志 + 角色 + 「Agent · 在哪」；负责人暖色描边，在干活的右下角一个绿点
private struct GuideChip: KLView {
    let agent: String
    let role: String
    let sub: String
    var lead = false
    var busy = false

    var klBody: some View {
        HStack(spacing: 7) {
            TarsAgentLogo(agent: agent, size: 26)
                .overlay(alignment: .bottomTrailing) {
                    if busy {
                        Circle().fill(GuideLook.done).frame(width: 8, height: 8)
                            .overlay(Circle().stroke(GuideLook.card, lineWidth: 1.5))
                            .offset(x: 2, y: 2)
                    }
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(role).font(.app(size: 11.5, weight: .semibold)).lineLimit(1)
                Text(sub).font(.app(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.leading, 6).padding(.trailing, 12).frame(height: 38)
        .background(GuideLook.card, in: Capsule(style: .circular))
        .overlay(Capsule(style: .circular).strokeBorder(lead ? GuideLook.tint.opacity(0.75) : Color.primary.opacity(0.08), lineWidth: lead ? 1.2 : 0.6))
        .fixedSize()
    }
}

/// 白底小卡片（面板、计划卡片的样子）
private struct GuideCard<Content: View>: KLView {
    var width: CGFloat? = nil
    @ViewBuilder let content: () -> Content

    var klBody: some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .padding(14)
            .frame(width: width, alignment: .leading)
            .background(GuideLook.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).hairlineBorder(Color.primary.opacity(0.08)))
            .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
    }
}

private struct GuideCheck: KLView {
    let on: Bool

    var klBody: some View {
        ZStack {
            Circle().fill(on ? GuideLook.green : Color.clear)
            Circle().strokeBorder(on ? Color.clear : Color.primary.opacity(0.25), lineWidth: 1)
            if on { Image(systemName: "checkmark").font(.appFixed(size: 8.5, weight: .bold)).foregroundStyle(.white) }
        }
        .frame(width: 17, height: 17)
    }
}

private struct GuideTag: KLView {
    let text: String
    var on = false

    var klBody: some View {
        Text(text).font(.app(size: 10, weight: on ? .semibold : .regular))
            .foregroundStyle(on ? Color.tarsBrand : Color.secondary)
            .padding(.horizontal, 7).frame(height: 18)
            .background(on ? Color.tarsBrand.opacity(0.12) : Color.primary.opacity(0.05), in: Capsule(style: .circular))
            .overlay(Capsule(style: .circular).hairlineBorder(on ? Color.tarsBrand.opacity(0.35) : Color.clear))
    }
}

/// 示意图里的连线：从上方中间分叉到下面 count 列的正中
private struct ForkLines: Shape {
    let count: Int

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let mid = rect.midY
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: mid))
        let step = rect.width / CGFloat(count)
        let first = step / 2, last = rect.width - step / 2
        path.move(to: CGPoint(x: first, y: mid))
        path.addLine(to: CGPoint(x: last, y: mid))
        for index in 0..<count {
            let x = step * (CGFloat(index) + 0.5)
            path.move(to: CGPoint(x: x, y: mid))
            path.addLine(to: CGPoint(x: x, y: rect.maxY))
        }
        return path
    }
}

private let claude = "claude-code"

// MARK: 概览

private struct OverviewPage: KLView {
    var klBody: some View {
        VStack(alignment: .leading, spacing: 18) {
            GuideHeader(title: L("让几个 Agent 组队干活"),
                        detail: L("把不同电脑、不同项目里的 Agent 拉进一个会话群，指定一位负责人：它把你的需求拆成任务、派给成员、验收交付。你只需要说清楚要做什么、确认计划，进度在电脑和手机上都看得到。"))
            GuideStage {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "person.crop.circle.fill").font(.app(size: 24)).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("你").font(.app(size: 11.5, weight: .semibold))
                            Text("说需求 · 确认计划 · 处理确认").font(.app(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.leading, 7).padding(.trailing, 12).frame(height: 38)
                    .background(GuideLook.card, in: Capsule(style: .circular))
                    .overlay(Capsule(style: .circular).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6))
                    Rectangle().fill(Color.primary.opacity(0.22)).frame(width: 1, height: 18)
                    GuideChip(agent: claude, role: L("负责人"), sub: L("Claude Code · 拆任务、派活、验收"), lead: true, busy: true)
                    ForkLines(count: 3).stroke(Color.primary.opacity(0.22), lineWidth: 1).frame(height: 26)
                    HStack(spacing: 0) {
                        GuideChip(agent: "codex", role: L("前端"), sub: L("Codex · 这台电脑"), busy: true).frame(maxWidth: .infinity)
                        GuideChip(agent: claude, role: L("后端"), sub: L("Claude Code · 另一台电脑"), busy: true).frame(maxWidth: .infinity)
                        GuideChip(agent: "gemini-cli", role: L("评审"), sub: L("Gemini CLI · 只读")).frame(maxWidth: .infinity)
                    }
                }
                .frame(maxWidth: 600)
            }
            HStack(alignment: .top, spacing: 12) {
                point("desktopcomputer", L("跨电脑、跨项目"), L("成员可以在不同电脑、不同项目里，各用各的 Agent 和模型。"))
                point("list.bullet.rectangle", L("负责人统筹"), L("负责人拆任务、按依赖派活、验收交付，你只需确认计划。"))
                point("iphone", L("手机上也能跟"), L("iPhone、iPad 和微信小程序上同样能看群、确认计划、处理确认。"))
            }
        }
    }

    private func point(_ symbol: String, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).font(.app(size: 15)).foregroundStyle(Color.tarsBrand)
            Text(title).font(.app(size: 13, weight: .semibold))
            Text(detail).font(.app(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .tarsCard(padding: 14)
    }
}

// MARK: 第一步 建群

private struct CreatePage: KLView {
    var klBody: some View {
        VStack(alignment: .leading, spacing: 18) {
            GuideHeader(title: L("第一步：建一个会话群"),
                        detail: L("群是协作的地方：成员的往来、任务和进度都在群里。先用正在运行的会话建群，之后再按需要拉更多 Agent。"))
            GuideStage {
                GuideCard(width: 380) {
                    Text("拉群协作").font(.app(size: 13, weight: .semibold))
                    VStack(spacing: 0) {
                        row(claude, L("重构登录接口"), L("api-server · 这台电脑"), on: true)
                        Divider().padding(.leading, 64)
                        row("codex", L("首页改版"), L("web · 这台电脑"), on: true)
                        Divider().padding(.leading, 64)
                        row(claude, L("数据迁移"), L("infra · 另一台电脑"), on: false)
                    }
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    Text(L("建群（%lld 个会话）", count: 2)).font(.app(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 32)
                        .background(GuideLook.green, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
            GuideSteps(items: [
                L("在主窗口左边栏切到「群」，点最上面的「创建多 Agent 协作群」；也可以在会话上右键选「拉群协作…」。"),
                L("勾选要一起协作的会话（至少两个，可以在不同电脑、不同项目），可按电脑、项目筛选；把一个会话拖到另一个会话上也能直接建群。"),
                L("「要它们协作什么」可以先空着，建好后在群里说。"),
                L("保存过阵容模板的，点模板一键建群：成员、角色、模型都照模板开好。"),
            ])
        }
    }

    private func row(_ agent: String, _ title: String, _ sub: String, on: Bool) -> some View {
        HStack(spacing: 10) {
            GuideCheck(on: on)
            TarsAgentLogo(agent: agent, size: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.app(size: 12, weight: .medium))
                Text(sub).font(.app(size: 10)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
    }
}

// MARK: 第二步 拉 Agent、分工

private struct MembersPage: KLView {
    var klBody: some View {
        VStack(alignment: .leading, spacing: 18) {
            GuideHeader(title: L("第二步：拉 Agent 进群、分好工"),
                        detail: L("拉进群的是 Agent，不是现成的会话：选好电脑和项目，Kiteline 会在那里后台为它开一个会话。每个成员可以有自己的角色、模型和思考强度。"))
            GuideStage {
                VStack(spacing: 16) {
                    HStack(spacing: 8) {
                        GuideChip(agent: claude, role: L("负责人"), sub: "Claude Code · Opus", lead: true)
                        GuideChip(agent: "codex", role: L("前端"), sub: "Codex")
                        Text("管理成员").font(.app(size: 11, weight: .medium)).foregroundStyle(.secondary)
                            .padding(.horizontal, 12).frame(height: 38)
                            .overlay(Capsule(style: .circular).strokeBorder(Color.tarsBrand.opacity(0.8), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])))
                    }
                    HStack(alignment: .top, spacing: 14) {
                        GuideCard(width: 250) {
                            Text("选择参与的 agent").font(.app(size: 12, weight: .semibold))
                            agentRow(claude, "Claude Code", [L("这台电脑"), L("另一台电脑")], on: true)
                            agentRow("codex", "Codex", [L("这台电脑")], on: true)
                            agentRow("gemini-cli", "Gemini CLI", [L("这台电脑")], on: false)
                        }
                        GuideCard(width: 270) {
                            HStack(spacing: 7) {
                                TarsAgentLogo(agent: "codex", size: 20)
                                Text("Codex · 这台电脑").font(.app(size: 12, weight: .semibold))
                            }
                            field(L("项目"), "web")
                            HStack {
                                Text("群负责人").font(.app(size: 11)).foregroundStyle(.secondary)
                                Spacer()
                                Capsule(style: .circular).fill(Color.primary.opacity(0.12)).frame(width: 28, height: 16)
                                    .overlay(alignment: .leading) { Circle().fill(.white).frame(width: 13, height: 13).padding(.leading, 1.5).shadow(radius: 0.5) }
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                Text("角色").font(.app(size: 11)).foregroundStyle(.secondary)
                                HStack(spacing: 5) {
                                    GuideTag(text: L("前端"), on: true)
                                    GuideTag(text: L("后端"))
                                    GuideTag(text: L("测试"))
                                    GuideTag(text: L("评审"))
                                }
                            }
                            field(L("模型"), L("跟随设置"))
                            field(L("思考强度"), "high")
                            Text("确定并返回").font(.app(size: 11.5, weight: .semibold)).foregroundStyle(.white)
                                .frame(maxWidth: .infinity).frame(height: 26)
                                .background(Color.tarsBrand, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                    }
                }
            }
            GuideSteps(items: [
                L("打开群聊页，点标题下成员条末尾的「管理成员」。"),
                L("勾选要参与的 Agent，Kiteline 会在你选的电脑和项目里后台为它开一个会话；同一个 Agent 装在多台电脑上时，点进去选电脑。"),
                L("点一个 Agent 设置群负责人、角色、职责、模型、思考强度，点「确定」才生效。"),
                L("一个群只有一位负责人。评审、调研类角色默认只读；打开「锁定」后负责人不能改它的角色和模型。"),
                L("常用的组合可以在名单页「存为阵容模板」，下次一键建群。"),
            ])
        }
    }

    private func agentRow(_ agent: String, _ name: String, _ devices: [String], on: Bool) -> some View {
        HStack(spacing: 8) {
            GuideCheck(on: on)
            TarsAgentLogo(agent: agent, size: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: name).font(.app(size: 11.5, weight: .medium))
                HStack(spacing: 4) { ForEach(devices, id: \.self) { GuideTag(text: $0) } }
            }
            Spacer(minLength: 0)
        }
    }

    private func field(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.app(size: 11)).foregroundStyle(.secondary)
            Spacer()
            HStack(spacing: 3) {
                Text(value).font(.app(size: 11))
                Image(systemName: "chevron.up.chevron.down").font(.appFixed(size: 8)).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: 第三步 交代需求

private struct PlanPage: KLView {
    var klBody: some View {
        VStack(alignment: .leading, spacing: 18) {
            GuideHeader(title: L("第三步：把需求交给负责人"),
                        detail: L("在群里像平常一样说要做什么。负责人会拆成任务、排好先后，把计划发到群里等你确认，确认后才派给成员。"))
            GuideStage {
                VStack(alignment: .trailing, spacing: 12) {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("做一个带登录的待办应用：前端用 React，接口用 Go，做完互相评审。")
                            .font(.app(size: 12)).foregroundStyle(.white)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(Color.tarsBrand, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .frame(maxWidth: 330, alignment: .trailing)
                        Text("发给负责人").font(.app(size: 10)).foregroundStyle(.secondary)
                    }
                    HStack {
                        GuideCard(width: 400) {
                            HStack(spacing: 7) {
                                TarsAgentLogo(agent: claude, size: 20)
                                Text("负责人提交了计划").font(.app(size: 12, weight: .semibold))
                                Spacer()
                                Text("等你确认").font(.app(size: 10, weight: .medium)).foregroundStyle(Color.tarsOrange)
                            }
                            VStack(alignment: .leading, spacing: 6) {
                                task("T1", L("接口与数据表"), L("后端"))
                                task("T2", L("登录页与待办列表"), L("前端 · 等 T1"))
                                task("T3", L("代码评审"), L("评审 · 等 T1、T2"))
                            }
                            HStack(spacing: 8) {
                                Spacer()
                                Text("提意见").font(.app(size: 11.5, weight: .medium))
                                    .padding(.horizontal, 12).frame(height: 26)
                                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                Text("确认派发").font(.app(size: 11.5, weight: .semibold)).foregroundStyle(.white)
                                    .padding(.horizontal, 12).frame(height: 26)
                                    .background(Color.tarsBrand, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
                .frame(maxWidth: 560)
            }
            GuideSteps(items: [
                L("在群里直接说要做什么。有负责人时消息默认只发给负责人；输入「@」可以点名某个成员，或选「所有人」。"),
                L("负责人拆好任务后把计划发到群里：点「确认派发」开始执行，点「提意见」让它修改。"),
                L("不想每次都确认，可以在任务板里关掉「计划先给我确认」。"),
                L("负责人想拉新的 Agent 进群时会发来请求，每次都要你点「允许」。"),
            ])
        }
    }

    private func task(_ id: String, _ title: String, _ sub: String) -> some View {
        HStack(spacing: 8) {
            Circle().strokeBorder(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [2, 2])).frame(width: 13, height: 13)
            Text(verbatim: id).font(.appFixed(size: 10.5, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary)
            Text(title).font(.app(size: 11.5))
            Spacer(minLength: 6)
            Text(sub).font(.app(size: 10)).foregroundStyle(.secondary)
        }
    }
}

// MARK: 第四步 跟进验收

private struct FollowPage: KLView {
    var klBody: some View {
        VStack(alignment: .leading, spacing: 18) {
            GuideHeader(title: L("第四步：看进度、验收交付"),
                        detail: L("任务板记着每项任务的执行者、先后和状态。成员交付后由负责人验收，全部完成时通知你。"))
            GuideStage {
                GuideCard(width: 420) {
                    HStack(spacing: 8) {
                        Text(verbatim: "2/5").font(.app(size: 12, weight: .semibold))
                        GeometryReader { proxy in
                            HStack(spacing: 0) {
                                Rectangle().fill(GuideLook.done).frame(width: proxy.size.width * 0.4)
                                Rectangle().fill(Color.tarsBrand).frame(width: proxy.size.width * 0.2)
                                Rectangle().fill(Color.primary.opacity(0.1))
                            }
                            .clipShape(Capsule(style: .circular))
                        }
                        .frame(height: 5)
                        Text("1 项待验收 · 1 项受阻").font(.app(size: 10.5)).foregroundStyle(.secondary).fixedSize()
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        task(.done, "T1", L("接口与数据表"), L("后端 · 已完成"))
                        task(.done, "T2", L("登录页与待办列表"), L("前端 · 已完成"))
                        task(.review, "T3", L("接口文档"), L("后端 · 待验收"))
                        task(.blocked, "T4", L("部署到测试环境"), L("后端 · 受阻：缺少服务器地址"))
                        task(.todo, "T5", L("代码评审"), L("评审 · 等 T3、T4"))
                    }
                }
            }
            GuideSteps(items: [
                L("成员条下面的进度条显示完成了几项、几项待验收或受阻，点它打开任务板。"),
                L("成员交付后由负责人验收；全部完成时推送通知，负责人会在群里向你汇报。"),
                L("成员停下来等你确认（权限、提问）时，确认卡片直接出现在群聊输入栏上方。"),
                L("成员的会话收在群里，不占会话列表；点成员 →「查看过程」可以看它的完整对话。"),
            ])
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "desktopcomputer").font(.app(size: 18)).foregroundStyle(Color.tarsBrand).frame(width: 24)
                VStack(alignment: .leading, spacing: 6) {
                    Text("拉其他电脑上的 Agent").font(.app(size: 13, weight: .semibold))
                    Text("在「设置 → 来源」中点「添加 Kiteline 电脑」，那台电脑上的 Agent 就能拉进群。能直接连通（同一局域网、公网地址或自己的组网）时免费；连不上时经中继连接，需要 Kiteline Pro。")
                        .font(.app(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("添加 Kiteline 电脑") { SettingsWindowController.shared.show(tab: .sources) }
                        .tarsButton().controlSize(.small)
                        .padding(.top, 2)
                }
            }
            .tarsCard(padding: 16)
        }
    }

    private enum Mark { case done, review, blocked, todo }

    private func task(_ mark: Mark, _ id: String, _ title: String, _ sub: String) -> some View {
        HStack(spacing: 8) {
            Group {
                switch mark {
                case .done:
                    Circle().fill(GuideLook.done)
                        .overlay(Image(systemName: "checkmark").font(.appFixed(size: 7, weight: .bold)).foregroundStyle(.white))
                case .review:
                    Circle().fill(Color.tarsBrand)
                case .blocked:
                    Circle().fill(Color.tarsOrange)
                        .overlay(Image(systemName: "exclamationmark").font(.appFixed(size: 7.5, weight: .bold)).foregroundStyle(.white))
                case .todo:
                    Circle().strokeBorder(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                }
            }
            .frame(width: 13, height: 13)
            Text(verbatim: id).font(.appFixed(size: 10.5, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary)
            Text(title).font(.app(size: 11.5)).lineLimit(1)
            Spacer(minLength: 6)
            Text(sub).font(.app(size: 10)).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}
