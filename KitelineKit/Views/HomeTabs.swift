#if !KITELINE_MAC
import SwiftUI
import UIKit

// 竖着的 iPhone 底部的 Tab 栏（11-13）：首页像微信一样只是会话列表，原来堆在列表上面的用量、战绩、入口方格分到别的页签。
//   会话：会话和群、筛选；顶栏左边搜索（点开在顶栏里展开）、右边「新建会话」
//   项目：各项目，顶上历史会话、定时任务
//   待办：我的待办、Agent 的待办、要你处理的提醒
//   概览：今日用量（额度条）、今日战绩、今日动态、世界和数据流
//   我：原来的设置（头像、就绪检查、收藏、通知记录、订阅、外观……）
// iPad、横着的 iPhone、iPhone Duo 是左右分栏，不用 Tab 栏（左栏照旧）。远程配置 homeTabs 关掉时回到一页式首页。

/// 11-29 改版：会话 / 项目 / 中间深色「+」（新建会话，不是页面）/ 待办收藏 / 概览；「我」不再是页签，改成会话页左上角头像拉出的左侧抽屉
/// （me 还留着：调试遥控、截图版 tab me 打开抽屉）
enum HomeTab: String, Hashable {
    /// desk：工单（12-03，电脑端配好工单才有；Tab 栏右边独立的圆钮，见 DeskTab.swift）
    case sessions, projects, create, todos, overview, me, desk
}

extension EnvironmentValues {
    /// 首页在底部 Tab 栏里：会话列表上面不再放汇总卡片和入口方格，顶栏只有搜索和「新建会话」
    @Entry var homeTabs = false
}

/// 页签上的红色角标，只标要你动手的（红点一直挂着就没人看了）：只有待办 = Agent 刚提醒你做、还没决定加不加的件数
/// （已在清单里的未完成待办，进页签就看得到，不另挂角标）。「会话」不挂数字（11-13），有事的会话行上有小点
struct TabBadges: Equatable {
    var todos = 0
    /// 底部工单按钮：出不出现、角标、状态点
    var desk = DeskTabState()

    /// 「待办」格的角标：Agent 提醒你做、还没决定加不加的件数
    @MainActor static func todoBadge(_ model: AppModel) -> Int { model.todos.suggestions.reduce(0) { $0 + $1.asks.count } }
    /// 「收藏」格的角标：收藏没有要处理的状态，先是 0（以后有了在这里算，页签上自动加进去）
    @MainActor static func favoriteBadge(_ model: AppModel) -> Int { 0 }
}

/// 读待办算角标，数变了才写回 MainView（MainView 自己读模型的话，任何数据一变整个主界面都要重算）
struct TabBadgeProbe: KLView {
    @EnvModel private var model
    @Binding var badges: TabBadges

    var klBody: some View {
        // 「待办收藏」页签上的数 = 待办格 + 收藏格的角标
        // 工单的状态点按工作时间变：一分钟对一次
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let desk = model.desk
            let now = TabBadges(todos: TabBadges.todoBadge(model) + TabBadges.favoriteBadge(model),
                                desk: DeskTabState(shown: desk.configured, badge: desk.badge, phase: desk.phase(at: context.date)))
            Color.clear.klOnChange(of: now, initial: true) { _, value in
                #if !KITELINE_MAC
                LegacyTabBar.forDesk = value.desk.shown
                #endif
                if badges != value { badges = value }
            }
        }
    }
}

/// Tab 栏该不该展开：各页签第一层的列表报滚动方向（TabBarScrollWatch），TabBarMinimize 照着换收起方式
final class TabBarScroll: KLObservable {
    let _klRegistrar = KLRegistrar.make()
    /// 收起方式临时是 .never（系统随即把收起的 Tab 栏展开）
    @Tracked var expand = false
    /// iOS 26 以前自己画的悬浮 Tab 栏（LegacyTabBar）收成了左下角圆钮
    @Tracked var collapsed = false
    private var pulse = 0

    /// 自己画的 Tab 栏收起 / 展开（只左右收，不回弹不上下抖，同小程序）
    func setCollapsed(_ value: Bool) {
        guard collapsed != value else { return }
        withAnimation(LegacyTabBar.fold) { collapsed = value }
    }

    /// 往回滑了：展开 Tab 栏。只临时换一下收起方式就换回来：一直留着 .never 的话，
    /// 下次往下翻到一半才换回 .onScrollDown，系统接不上、那一下不收起
    func expandNow() {
        pulse += 1
        let id = pulse
        if #available(iOS 26.0, *), let bar = Self.tabBarController() {
            // 系统换收起方式时一帧之内直接跳成展开、不走动画（11-14：收起有动画，展开是瞬间的）；
            // 包 withAnimation / UIView.animate 都没用（录屏逐帧看过），只能在展开那一刻自己补一段过渡（grow）
            // 只在真的从圆钮展开时补动画：本来就展开着（没翻多远就往回滑）再揭开一遍会闪一下。
            // 系统没有「是否收起」的公开接口，比较切换前后底栏里看得见的图标、文字横跨多宽
            let before = Self.visibleSpan(bar.tabBar)
            // 收起时底栏里只有圆钮（48×48 的一块），切换后换成整条的托盘，两个不是同一个视图
            let from = Self.platter(bar.tabBar)?.frame
            bar.tabBarMinimizeBehavior = .never
            bar.tabBar.layoutIfNeeded()
            let after = Self.visibleSpan(bar.tabBar)
            let platter = Self.platter(bar.tabBar)
            if Self.animated, after > before + 60 {
                if let platter, let from, platter.frame.width > from.width + 60 {
                    Self.stretch(platter, from: from)
                } else {
                    Self.grow(bar.tabBar)
                }
            }
            Task { @MainActor in
                // 等展开动画（约 0.5 秒）走完再换回，别中途打断
                try? await Task.sleep(milliseconds: 600)
                if self.pulse == id { bar.tabBarMinimizeBehavior = .onScrollDown }
            }
            return
        }
        expand = true
        Task { @MainActor in
            try? await Task.sleep(milliseconds: 400)
            if self.pulse == id { self.expand = false }
        }
    }

    /// 底栏里那块玻璃托盘（装着五个页签按钮的那一块；玻璃底是它自己的图层画的，挂遮罩管不住，录屏看过）。
    /// 收起时它缩成圆钮那么大，展开时撑满
    static func platter(_ bar: UITabBar) -> UIView? {
        bar.subviews.filter { !$0.isHidden && $0.bounds.height > 30 }.max { $0.bounds.width < $1.bounds.width }
    }

    /// 展开动画：托盘从圆钮的位置大小用弹簧撑回整条，玻璃形状跟着变，里面的按钮原地被揭开（内容层随托盘裁切）；
    /// 弹簧略带过冲，到头弹一下，和系统收起成圆钮、点页签时的那一下一样（11-16：展开太快看不到、没有弹一下，
    /// 收起和展开时长要一样）。（用户 11-16 第二次：还是太快，改慢到 0.9 秒；第三次定成 0.25 秒：撑满整条 0.25 秒，录屏量过）
    static func stretch(_ view: UIView, from: CGRect) {
        let to = view.frame
        view.layer.removeAllAnimations()
        // 不在这里重新排版：按钮一直排在整条的位置上，只是被托盘逐渐揭开（排版跟着窄的托盘走，图标会挤成一团，录屏看过）
        UIView.performWithoutAnimation { view.frame = from }
        // 用「感知时长 + 回弹」的弹簧：老接口 0.55 秒 / 阻尼 0.7 前 0.15 秒就撑满了，用户 11-16 仍嫌快
        UIView.animate(springDuration: 0.55, bounce: 0.22, initialSpringVelocity: 0, delay: 0,
                       options: [.allowUserInteraction, .beginFromCurrentState]) {
            view.frame = to
        }
    }

    /// 找不到托盘时的退路：从左下角的圆钮往右揭开成整条（系统收起动画倒着放的样子）：遮罩从圆钮那么宽弹到整条，图标不变形；带一点淡入。
    /// （直接压扁再弹开会把图标挤成细条，录屏看过不好看）
    static func grow(_ view: UIView) {
        let b = view.bounds
        guard b.width > 120 else { return }
        // 往外多留一圈，玻璃的阴影、高光不被切掉
        let full = b.insetBy(dx: -24, dy: -24)
        let mask = UIView(frame: CGRect(x: full.minX, y: full.minY, width: 24 + 84, height: full.height))
        mask.backgroundColor = .black
        mask.layer.cornerRadius = 40
        view.mask = mask
        view.alpha = 0.7
        UIView.animate(withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0,
                       options: [.allowUserInteraction]) {
            mask.frame = full
            mask.layer.cornerRadius = 0
            view.alpha = 1
        } completion: { _ in
            if view.mask === mask { view.mask = nil }
        }
    }

    #if SNAPSHOT
    /// 截图版 KITELINE_DEMO_EXPANDMODE=none：不补动画（系统原样），录屏对照用
    static let animated = ProcessInfo.processInfo.environment["KITELINE_DEMO_EXPANDMODE"] != "none"
    #else
    static let animated = true
    #endif

    /// 底栏里看得见的图标、文字（叶子视图）横跨多宽：收起成圆钮时只有当前那格，展开时五格
    static func visibleSpan(_ root: UIView) -> CGFloat {
        var low = CGFloat.infinity, high = -CGFloat.infinity
        func walk(_ view: UIView, _ depth: Int) {
            guard !view.isHidden, view.alpha > 0.01, depth < 8 else { return }
            if view.subviews.isEmpty, view !== root, view.bounds.width > 0 {
                let r = view.convert(view.bounds, to: root)
                low = min(low, r.minX); high = max(high, r.maxX)
            }
            for child in view.subviews { walk(child, depth + 1) }
        }
        walk(root, 0)
        return high > low ? high - low : 0
    }

    /// SwiftUI 的 TabView 底下就是 UITabBarController：从前台窗口的视图控制器树里找
    static func tabBarController() -> UITabBarController? {
        func find(_ vc: UIViewController?) -> UITabBarController? {
            guard let vc else { return nil }
            if let bar = vc as? UITabBarController { return bar }
            for child in vc.children { if let bar = find(child) { return bar } }
            return nil
        }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return find(windows.first(where: \.isKeyWindow)?.rootViewController) ?? windows.lazy.compactMap { find($0.rootViewController) }.first
    }
}

extension EnvironmentValues {
    @Entry var tabBarScroll: TabBarScroll? = nil
}

/// iOS 26 起往下翻时 Tab 栏缩成小胶囊，把地方让给列表。系统的 .onScrollDown 要滚回顶部才展开，
/// 11-13 改为「只要往下滑页面就直接展开」：往回滑时把收起方式临时换成 .never 一下（系统随即展开）再换回来。
/// 模拟器里用 XCUITest 真拖验证过（程序滚动不会让系统收起，测不了）
struct TabBarMinimize: KLViewModifier {
    let scroll: TabBarScroll

    func klBody(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.tabBarMinimizeBehavior(scroll.expand ? .never : .onScrollDown)
        } else {
            content
        }
    }
}

/// 挂在页签第一层的列表 / 滚动视图上：按方向累计滚过的距离，过了门槛才报，抖一下不算。
/// 顶部下拉、底部回弹那段橡皮筋不算（回弹是往回走，会被当成往回滑）；内容变高变矮（新消息、展开收起）带来的位移也不算。
/// （没用 onScrollPhaseChange 区分手指拖动：List 上它不报）
struct TabBarScrollWatch: KLViewModifier {
    @Environment(\.tabBarScroll) private var bar
    @State private var travel: CGFloat = 0
    /// 这一段往回滑已经展开过了（换方向才重来）
    @State private var fired = false

    private struct Spot: Equatable {
        var y: CGFloat
        var top: CGFloat
        var bottom: CGFloat
    }

    func klBody(content: Content) -> some View {
        if let bar {
            content
                .onScrollGeometryChange(for: Spot.self) { geo in
                    let top = -geo.contentInsets.top
                    return Spot(y: geo.contentOffset.y, top: top,
                                bottom: max(top, geo.contentSize.height + geo.contentInsets.bottom - geo.containerSize.height))
                } action: { old, new in
                    guard old.top == new.top, old.bottom == new.bottom else { travel = 0; return }
                    let from = min(max(old.y, new.top), new.bottom), to = min(max(new.y, new.top), new.bottom)
                    let delta = to - from
                    guard delta != 0 else { return }
                    // 换了方向从零算
                    if (delta > 0) != (travel > 0) { travel = 0; fired = false }
                    travel += delta
                    if #available(iOS 26.0, *), !LegacyTabBar.active {
                        if travel < -12, !fired { fired = true; bar.expandNow() }
                    } else {
                        // 自己画的 Tab 栏：往下翻过 24 点收成圆钮（离顶部不到 40 点不收），往回滑 12 点、回到顶部就展开
                        if to <= new.top + 4 { bar.setCollapsed(false) }
                        else if travel < -12, !fired { fired = true; bar.setCollapsed(false) }
                        else if travel > 24, to > new.top + 40, !fired { fired = true; bar.setCollapsed(true) }
                    }
                }
        } else {
            content
        }
    }
}

extension View {
    /// 页签第一层的滚动视图挂这个：往回滑时 Tab 栏立刻展开
    func tabBarScrollWatch() -> some View { modifier(TabBarScrollWatch()) }
}

/// 「概览」页签：今日用量、今日战绩、今日动态（几个数），下面世界和数据流两个入口
struct DashboardView: KLView {
    @EnvModel private var model
    @Environment(\.openRoute) private var open
    @State private var cover: Cover?

    private struct Cover: Identifiable { let id: String }

    /// 今天的动态（同「今日动态」页那份，直接排在这页里，11-29 用户）
    @State private var digest: DigestPayload?

    // 11-29 反馈：整页液态玻璃（同项目页）；顺序 今日用量 → 全景视图 → 今日战绩 → 今日动态。
    // 今日动态四个数收成一行，点进去那页的会话动态直接排在下面，样子像朋友圈
    var klBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HomeTiles(entries: false, onTile: false, glass: true, brag: false)
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(text: L("全景视图"))
                    HStack(spacing: 10) {
                        Button { cover = Cover(id: "world") } label: {
                            SceneCard(title: L("世界"), detail: L("像素园区")) { WorldGlobeIcon() }
                        }
                        Button { cover = Cover(id: "flow") } label: {
                            SceneCard(title: L("数据流"), detail: L("读写全貌")) {
                                Image(systemName: "point.3.connected.trianglepath.dotted").font(.app(size: 20)).foregroundStyle(.secondary)
                            }
                        }
                        // AR 模式（11-22：手机上也要，也用摄像头）：摄像头画面做背景，会话漂在周围，转动手机环顾
                        Button { cover = Cover(id: "ar") } label: {
                            SceneCard(title: L("AR 模式"), detail: L("会话漂在空中")) {
                                Image(systemName: "cube.transparent").font(.app(size: 20)).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(PressableStyle())
                }
                if model.hostFeatures.contains("brag") { BragStrip(range: .today, glass: true) }
                if let today = model.home.today {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            SectionLabel(text: L("今日动态"))
                            Spacer()
                            Button { open(.today) } label: {
                                HStack(spacing: 2) { Text("昨天、近 7 天"); Image(systemName: "chevron.right") }
                                    .font(.ui(.caption)).foregroundStyle(.secondary)
                            }
                        }
                        Button { open(.today) } label: {
                            HStack(spacing: 0) {
                                miniStat("\(today.prompts)", L("指令"))
                                miniStat("\(today.replies)", L("回复"))
                                miniStat("\(today.files)", L("文件"))
                                miniStat("\(today.testRuns)", today.testFailed > 0 ? L("失败 %@ 次", "\(today.testFailed)") : L("测试"), bad: today.testFailed > 0)
                            }
                            .padding(.vertical, 12)
                            .cardGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                        .buttonStyle(PressableStyle())
                        if let digest {
                            if digest.sessions.isEmpty {
                                PageNote(text: L("此期间暂无 Claude Code 动态。"))
                            } else {
                                MomentFeed(sessions: digest.sessions)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .tabBarScrollWatch()
        .background(Theme.pageBackground)
        .tabTitleBar(L("概览"))
        // 数据启动时就从手机上的缓存填好了（HomeStats.restore），这里取新的时右上角「更新中」
        .updating(model.home.refreshing)
        .refreshable {
            await model.refresh()
            await model.home.refresh(model.api, force: true)
            await model.home.refreshLimits(model.api, fresh: true)
            await loadDigest()
        }
        .task(id: model.connected) {
            // 先显示上次存的今天动态，再静默取新的
            if digest == nil { digest = model.api.cached(DigestPayload.self, "/api/digest", Self.todayQuery) }
            guard model.connected else { return }
            await model.home.refresh(model.api)
            await loadDigest()
        }
        .fullScreenCover(item: $cover) { cover in WorldScreen(page: cover.id).environment(\.appModelSlot, model) }
    }
    private static var todayQuery: [String: String] { ["since": HomeStats.dayStart(0)] }

    private func loadDigest() async {
        if let fresh = try? await model.api.getCaching(DigestPayload.self, "/api/digest", Self.todayQuery) { digest = fresh }
    }

    private func miniStat(_ value: String, _ label: String, bad: Bool = false) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.ui(.title3).weight(.bold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(bad ? Theme.removed : .primary)
            Text(label).font(.ui(.caption)).foregroundStyle(bad ? Theme.removed : .secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }
}

/// 今日动态排成时间轴（11-29 反馈：液态玻璃的时间轴）：左边一条从品牌色渐隐的细线，每个会话一个玻璃小圆点做节点
/// （进行中绿色呼吸、待确认品牌色、结束灰），上面标时间；右边一张玻璃卡片：标题、状态、结论（长的收起「全文」）、
/// 截图一排缩略图（点开全屏看，左右滑看上下一张）、几轮 / 文件 / 测试，最下面设备 · 项目和「查看对话」
struct MomentFeed: KLView {
    @EnvModel private var model
    let sessions: [DigestSession]
    @State private var viewing: ShotViewing?

    struct ShotViewing: Identifiable {
        let session: DigestSession
        let index: Int
        var id: String { session.id + "#\(index)" }
    }

    var klBody: some View {
        VStack(spacing: 0) {
            ForEach(Array(sessions.enumerated()), id: \.element.id) { i, s in
                TimelineEntry(session: s, first: i == 0, last: i == sessions.count - 1) { index in
                    viewing = ShotViewing(session: s, index: index)
                }
            }
        }
        .fullScreenCover(item: $viewing) { v in
            ImageViewer(key: v.session.id, images: v.session.shots.map { ChatImage(ref: $0.ref) }, index: v.index,
                        path: "/api/digest/media", params: ["source": v.session.sourceId, "sid": v.session.sessionId])
                .environment(\.appModelSlot, model)
        }
    }
}

private struct TimelineEntry: KLView {
    let session: DigestSession
    let first: Bool
    let last: Bool
    let openShot: (Int) -> Void
    @State private var expanded = false

    private var tone: Color {
        guard session.live else { return Color.secondary }
        switch session.activity {
        case "waiting": return Theme.claude
        case "busy": return Theme.added
        default: return Theme.claude.opacity(0.75)
        }
    }

    var klBody: some View {
        let s = session
        HStack(alignment: .top, spacing: 10) {
            // 时间轴：时间、玻璃节点、上下两段线（第一条上面不画、最后一条下面不画）
            VStack(spacing: 0) {
                Rectangle().fill(first ? Color.clear : Theme.claude.opacity(0.28)).frame(width: 1.5, height: 14)
                ZStack {
                    Circle().fill(.clear).frame(width: 22, height: 22).pageGlass(in: Circle())
                    Circle().fill(tone).frame(width: 8, height: 8)
                        .shadow(color: tone.opacity(0.6), radius: 4)   // 11-29 反馈：节点别跳（原来进行中的会呼吸，带着位置一起晃）
                }
                Text(s.lastAt.map { Format.clock($0) } ?? "")
                    .font(.app(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(.secondary)
                    .padding(.top, 4)
                Rectangle()
                    .fill(LinearGradient(colors: [Theme.claude.opacity(0.28), Theme.claude.opacity(last ? 0 : 0.28)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 1.5)
                    .frame(maxHeight: .infinity)
                    .padding(.top, 4)
            }
            .frame(width: 40)
            card(s).padding(.bottom, last ? 0 : 12)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func card(_ s: DigestSession) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(s.title).font(.app(size: 16.5, weight: .semibold)).lineLimit(1)   // 12-05 反馈：字号同会话卡片（标题 16.5、正文 14、时间 12）
                Spacer(minLength: 4)
                Text(statusText(s)).font(.app(size: 12, weight: .semibold)).foregroundStyle(tone)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(tone.opacity(0.12), in: Capsule())
            }
            if let raw = s.conclusion, case let note = Self.prose(raw), !note.isEmpty {
                let plain = (try? AttributedString(markdown: note, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(note)
                Text(plain).font(.app(size: 14)).foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(expanded ? nil : 4)
                    .fixedSize(horizontal: false, vertical: true)
                if note.count > 100 {
                    Button(expanded ? L("收起") : L("全文")) { withAnimation(.klSnappy) { expanded.toggle() } }
                        .font(.app(size: 14, weight: .medium)).foregroundStyle(Theme.claude).buttonStyle(.plain)
                }
            }
            if !s.shots.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(s.shots.enumerated()), id: \.element.ref) { i, shot in
                            Button { openShot(i) } label: {
                                RemoteImage(path: "/api/digest/media", query: ["source": s.sourceId, "sid": s.sessionId, "ref": shot.ref], variant: .thumb)
                                    .frame(width: 64, height: 96)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5))
                            }
                            .buttonStyle(PressableStyle())
                            .accessibilityLabel(L("截图 %lld", count: i + 1))
                        }
                    }
                }
                .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)
            }
            Text(facts(s)).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
            HStack(spacing: 6) {
                Text([Optional(s.sourceName), Optional(s.projectLabel)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.ui(.caption)).foregroundStyle(.tertiary).lineLimit(1)
                Spacer(minLength: 4)
                NavigationLink(value: Route.chat(s.id)) {
                    Text(s.live ? "打开对话" : "查看对话").font(.ui(.caption).weight(.medium)).foregroundStyle(Theme.claude)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Theme.claude.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .cardGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    /// 卡片里只放成段的文字：表格行、代码块、标题符号去掉（原样显示是一堆「|」和「```」）
    static func prose(_ text: String) -> String {
        var inCode = false
        var out: [String] = []
        for line in text.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") { inCode.toggle(); continue }
            if inCode || t.hasPrefix("|") { continue }
            out.append(t.hasPrefix("#") ? String(t.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces) : line)
        }
        return out.joined(separator: "\n").replacingOccurrences(of: "\n\n\n", with: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func statusText(_ s: DigestSession) -> String {
        guard s.live else { return L("已结束") }
        return ["waiting": L("待确认"), "busy": L("进行中")][s.activity ?? ""] ?? L("空闲")
    }

    private func facts(_ s: DigestSession) -> String {
        var out = [L("%lld 轮", count: s.prompts)]
        if s.fileCount > 0 { out.append(L("%lld 个文件", count: s.fileCount)) }
        if s.testRuns > 0 { out.append(s.testFailed > 0 ? L("测试 %@ 次 · %@ 失败", "\(s.testRuns)", "\(s.testFailed)") : L("测试 %@ 次通过", "\(s.testRuns)")) }
        if s.images > 0 { out.append(L("%lld 张截图", count: s.images)) }
        if s.outputTokens > 0 { out.append(L("%@ token", Money.compact(Double(s.outputTokens)))) }
        return out.joined(separator: " · ")
    }
}

#if SNAPSHOT
/// 截图版：把主屏 / 锁屏小组件按 iPhone 上的尺寸画出来核对（TARS_DEMO_ROUTE=widgets；数据就是 App 此刻会写给小组件的那份）
struct WidgetGallery: KLView {
    @EnvModel private var model

    /// 从钥匙串里读回来的那份（App 写、小组件读的就是它）：读到了说明写入、读出这条路是通的
    @State private var stored: WidgetSnapshot?
    /// 没等到时直接写一次的结果（钥匙串状态码）
    @State private var probe: String?

    var klBody: some View {
        var computed = WidgetSync.snapshot(model)
        let _ = (computed.at = Date().timeIntervalSince1970 * 1000)
        let snapshot = stored ?? computed
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(stored.map { "钥匙串里读到 \(WidgetTone.clock($0.at)) 写的摘要：\($0.sessions.count) 个会话、\($0.limits.count) 项额度" } ?? ("钥匙串里还没有摘要（画的是现算的）" + (probe ?? "")))
                    .font(.caption).foregroundStyle(.white)
                // 状态概览（12-03）
                HStack(spacing: 16) {
                    tile(OverviewWidgetView(snapshot: snapshot, family: .systemSmall), width: 170, height: 170)
                    lock(OverviewWidgetView(snapshot: snapshot, family: .accessoryRectangular), width: 170)
                }
                tile(OverviewWidgetView(snapshot: snapshot, family: .systemMedium), width: 356, height: 170)
                tile(OverviewWidgetView(snapshot: snapshot, family: .systemLarge), width: 356, height: 380)
                HStack(spacing: 16) {
                    tile(SessionsWidgetView(snapshot: snapshot, family: .systemSmall), width: 170, height: 170)
                    tile(UsageWidgetView(snapshot: snapshot, family: .systemSmall), width: 170, height: 170)
                }
                tile(SessionsWidgetView(snapshot: snapshot, family: .systemMedium), width: 356, height: 170)
                tile(UsageWidgetView(snapshot: snapshot, family: .systemMedium), width: 356, height: 170)
                tile(SessionsWidgetView(snapshot: snapshot, family: .systemLarge), width: 356, height: 380)
                HStack(spacing: 12) {
                    lock(SessionsWidgetView(snapshot: snapshot, family: .accessoryCircular), width: 72)
                    lock(UsageWidgetView(snapshot: snapshot, family: .accessoryCircular), width: 72)
                    lock(SessionsWidgetView(snapshot: snapshot, family: .accessoryRectangular), width: 170)
                }
                HStack(spacing: 12) {
                    lock(UsageWidgetView(snapshot: snapshot, family: .accessoryRectangular), width: 170)
                    tile(SessionsWidgetView(snapshot: nil, family: .systemSmall), width: 170, height: 170)
                }
            }
            .padding(16)
        }
        .background(Color(white: 0.35))
        // 平时会话页一打开就取用量、额度；这里直接进来，自己取一下
        .task {
            await model.home.refresh(model.api, force: true)
            // 等 WidgetProbe 把最新的写进去（只改文字的 20 秒内最多写一次）
            for _ in 0..<30 {
                try? await Task.sleep(seconds: 1)
                if let s = WidgetSnapshot.load(), !s.limits.isEmpty { stored = s; break }
            }
            if stored == nil {
                var test = WidgetSync.snapshot(model)
                test.at = Date().timeIntervalSince1970 * 1000
                let status = test.save()
                probe = "；直接写一次：状态码 \(status)，读回\(WidgetSnapshot.load() == nil ? "失败" : "成功")"
            }
        }
    }

    private func tile(_ content: some View, width: CGFloat, height: CGFloat) -> some View {
        content.padding(16).frame(width: width, height: height)
            .background(WidgetTone.background, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func lock(_ content: some View, width: CGFloat) -> some View {
        content.frame(width: width, height: 72).foregroundStyle(.white).environment(\.colorScheme, .dark)
    }
}
#endif

/// 世界、数据流的入口：左上图标，下面名字和一句说明
private struct SceneCard<Icon: View>: KLView {
    let title: String
    let detail: String
    @ViewBuilder let icon: () -> Icon

    var klBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            icon().frame(width: 28, height: 28, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.ui(.subheadline).weight(.semibold)).foregroundStyle(.primary)
                Text(detail).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .cardGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
// MARK: - iOS 26 以前的悬浮 Tab 栏

extension EnvironmentValues {
    /// 底部是自己画的悬浮 Tab 栏（iOS 26 以前）：各页签第一层藏起系统 Tab 栏、底下给悬浮栏留出位置
    @Entry var legacyTabBar = false
    /// 自己画的悬浮 Tab 栏本身（MainView 给）：挂在各页签第一层页面上，跟着页面走——推进对话等页面时，
    /// 新页面整页滑进来把它和列表一起盖住（12-08 用户真机：原来浮在最上层，推页面时在新页面上面往下滑走，看着一跳）
    @Entry var legacyTabBarView: AnyView? = nil
}

/// iOS 18～25 的系统 Tab 栏是贴底的一整条，和 iOS 26 的悬浮液态玻璃差得远（11-30：低版本效果没变化，至少要和小程序一样）。
/// 这里照 iOS 26 / 小程序画一条：离屏幕两边 16、底下贴着 Home 横条悬浮的玻璃胶囊，高 60；选中的那格底下一块浅色，
/// 换页签时流过去略带回弹，图标弹一下；往下翻收成左下角圆钮（只左右收，高度不动），往回滑、回到顶部、点圆钮展开。
/// 推进去的页面（对话等）不显示，同系统 Tab 栏
struct LegacyTabBar: KLView {
    let selected: HomeTab
    let badge: Int
    /// 当前页签停在第一层
    let shown: Bool
    let scroll: TabBarScroll
    let pick: (HomeTab) -> Void
    /// 工单按钮（电脑端配好工单才出现）：Tab 栏右边并排一颗圆钮，Tab 栏跟着变窄
    var desk = DeskTabState()
    @Environment(\.colorScheme) private var scheme

    /// 收起 / 展开：同小程序 cubic-bezier(0.32, 0.72, 0, 1) 0.36 秒，不回弹
    static let fold = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.36)
    static let height: CGFloat = 60
    /// 页签第一层的列表底下留多少（悬浮栏高出安全区底边的部分 + 一点空隙）
    static let reserve: CGFloat = 56

    /// 用自己画的这条：iOS 26 以前一直用；iOS 26 起电脑端开了工单时也用（右边要并排一颗工单圆钮，
    /// 系统 Tab 栏连同搜索格最多 5 格，放不下第 6 个，多出来的会收进「更多」）
    static var active: Bool { always || forDesk }
    /// 工单圆钮要不要出来（TabBadgeProbe 按电脑端的工单设置改）
    static var forDesk = false

    /// iOS 26 起用系统的液态玻璃 Tab 栏；调试版、截图版可以用 KITELINE_LEGACY_TABBAR=1 在新系统上也换成这条（对照用）
    static let always: Bool = {
        #if DEBUG || SNAPSHOT
        if ProcessInfo.processInfo.environment["KITELINE_LEGACY_TABBAR"] == "1" { return true }
        #endif
        if #available(iOS 26.0, *) { return false }
        return true
    }()

    private struct Item {
        let tab: HomeTab
        let title: String
        let icon: String
        let on: String
    }

    private static let items: [Item] = [
        Item(tab: .sessions, title: "会话", icon: "bubble.left.and.bubble.right", on: "bubble.left.and.bubble.right.fill"),
        Item(tab: .projects, title: "项目", icon: "folder", on: "folder.fill"),
        Item(tab: .create, title: "", icon: "plus", on: "plus"),
        Item(tab: .todos, title: "待办收藏", icon: "checklist", on: "checklist"),
        Item(tab: .overview, title: "概览", icon: "chart.bar", on: "chart.bar.fill"),
    ]

    private var dark: Bool { scheme == .dark }
    private static let ink = Color(red: 0.067, green: 0.067, blue: 0.075)

    var klBody: some View {
        HStack(spacing: 8) {
            bar
            if desk.shown {
                DeskLegacyButton(state: desk, on: selected == .desk) { pick(.desk) }
            }
        }
        .padding(.horizontal, 16)
        // 底下贴着 Home 横条：安全区往下压 14（没有 Home 横条的机型留 8），同小程序
        .padding(.bottom, max(8, bottomInset - 14))
        .offset(y: shown ? 0 : Self.height + 40)
        .opacity(shown ? 1 : 0)
        .animation(.spring(response: 0.38, dampingFraction: 0.9), value: shown)
        .allowsHitTesting(shown)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .ignoresSafeArea(.all, edges: .bottom)
        .ignoresSafeArea(.keyboard)
    }

    private var bar: some View {
        // 选中的是工单（Tab 栏外的圆钮）：Tab 栏里哪格都不亮
        let inBar = Self.items.contains { $0.tab == selected }
        let index = Self.items.firstIndex { $0.tab == selected } ?? 0
        let mini = scroll.collapsed
        return GeometryReader { geo in
            let full = geo.size.width
            let cell = (full - 8) / CGFloat(Self.items.count)
            ZStack(alignment: .topLeading) {
                // 选中的那块浅色底：一块，滑过去（不是每格各自变色）
                Capsule()
                    .fill(dark ? Color.white.opacity(0.12) : Color(red: 120 / 255, green: 120 / 255, blue: 128 / 255).opacity(0.14))
                    .frame(width: cell, height: Self.height - 8)
                    .offset(x: CGFloat(index) * cell)
                    .opacity(mini || !inBar ? 0 : 1)
                    .animation(Liquid.flow, value: index)
                HStack(spacing: 0) {
                    ForEach(Array(Self.items.enumerated()), id: \.offset) { i, item in
                        cellView(item, on: i == index && inBar, mini: mini)
                            .frame(width: cell, height: Self.height - 8)
                    }
                }
            }
            // 收起时一排整体平移，让当前那格落在圆钮正中
            .offset(x: 4 + (mini ? Self.height / 2 - 4 - (CGFloat(index) + 0.5) * cell : 0), y: 4)
            .frame(width: mini ? Self.height : full, height: Self.height, alignment: .topLeading)
            .background { glass }
            .clipShape(Capsule())
            .overlay {
                // 收起时整个圆钮点了展开（同 iOS 26）
                if mini {
                    Capsule().fill(Color.white.opacity(0.001))
                        .onTapGesture { Haptics.tap(); scroll.setCollapsed(false) }
                }
            }
            .shadow(color: .black.opacity(dark ? 0.55 : 0.12), radius: 12, y: 6)
        }
        .frame(height: Self.height)
    }

    private var bottomInset: CGFloat {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return (windows.first(where: \.isKeyWindow) ?? windows.first)?.safeAreaInsets.bottom ?? 0
    }

    /// 玻璃底：磨砂 + 半透明底色 + 细边 + 顶上一道高光（iOS 26 液态玻璃的边缘）
    @ViewBuilder
    private var glass: some View {
        if #available(iOS 26.0, *), Theme.liquidGlass {
            // iOS 26 起（开了工单时也用这条）：系统的液态玻璃，和系统 Tab 栏一个质感
            Capsule().fill(.clear).glassEffect(.regular, in: Capsule())
        } else {
            legacyGlass
        }
    }

    private var legacyGlass: some View {
        ZStack {
            Capsule().fill(Theme.floatFill)
            Capsule().fill(dark ? Color(red: 30 / 255, green: 30 / 255, blue: 32 / 255).opacity(0.6) : Color(red: 249 / 255, green: 249 / 255, blue: 251 / 255).opacity(0.6))
        }
        .overlay(Capsule().strokeBorder(dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08), lineWidth: 0.5))
        .overlay(
            Capsule().strokeBorder(
                LinearGradient(colors: [Color.white.opacity(dark ? 0.18 : 0.7), .clear], startPoint: .top, endPoint: .center),
                lineWidth: 1)
        )
    }

    @ViewBuilder
    private func cellView(_ item: Item, on: Bool, mini: Bool) -> some View {
        if item.tab == .create {
            // 中间深色「+」：新建会话（深色模式反过来：浅色圆、深色加号）
            Button { pick(.create) } label: {
                Circle().fill(dark ? Color(white: 0.95) : Self.ink)
                    .frame(width: 44, height: 44)
                    .overlay(Image(systemName: "plus").font(.system(size: 19, weight: .semibold)).foregroundStyle(dark ? Self.ink : .white))
                    .shadow(color: .black.opacity(0.25), radius: 6, y: 4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(LiquidPressStyle(scale: 0.82))
            .accessibilityLabel(Text("新建会话"))
            .opacity(mini ? 0 : 1)
            .allowsHitTesting(!mini)
        } else {
            Button { pick(item.tab) } label: {
                VStack(spacing: 2) {
                    Image(systemName: on ? item.on : item.icon)
                        .font(.system(size: 19, weight: on ? .semibold : .regular))
                        .frame(height: 24)
                        .symbolEffect(.bounce, value: on)
                        .overlay(alignment: .topTrailing) {
                            if item.tab == .todos, badge > 0 {
                                Text(badge > 99 ? "99+" : "\(badge)")
                                    .font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                                    .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18)
                                    .background(Capsule().fill(Color(red: 1, green: 59 / 255, blue: 48 / 255)))
                                    .offset(x: 12, y: -4)
                            }
                        }
                        // 收起时字淡出，图标挪到圆钮正中
                        .offset(y: mini && on ? 7.5 : 0)
                    Text(LocalizedStringKey(item.title))
                        .font(.system(size: 10, weight: on ? .semibold : .medium))
                        .lineLimit(1)
                        .opacity(mini ? 0 : 1)
                }
                .foregroundStyle(on ? Theme.claude : (dark ? Color.white.opacity(0.92) : Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(LiquidPressStyle(scale: 0.88))
            .accessibilityLabel(Text(LocalizedStringKey(item.title)))
            .accessibilityAddTraits(on ? .isSelected : [])
            .opacity(mini && !on ? 0 : 1)
            .allowsHitTesting(!mini)
        }
    }
}

/// 页签第一层挂这个：用自己画的 Tab 栏时藏起系统 Tab 栏、底下给悬浮栏留位置（推进去的页面不挂，系统那边本来就藏着）
struct LegacyTabRoot: ViewModifier {
    @Environment(\.legacyTabBar) private var on
    @Environment(\.legacyTabBarView) private var bar

    func body(content: Content) -> some View {
        if on {
            content
                .toolbar(.hidden, for: .tabBar)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Color.clear.frame(height: LegacyTabBar.reserve).allowsHitTesting(false)
                }
                .overlay { bar }
        } else {
            content
        }
    }
}

extension View {
    func legacyTabRoot() -> some View { modifier(LegacyTabRoot()) }
}
#else
import SwiftUI

// Mac 版也编待办、项目页（共用代码），但没有底部 Tab 栏
extension View {
    func tabBarScrollWatch() -> some View { self }
    func legacyTabRoot() -> some View { self }
}
#endif
