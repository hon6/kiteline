import AppKit
import SwiftUI
import KitelineKit

// 顶上那排项目（Mac 新版界面，11-20 反馈：上面的会话组变成项目，点了快速切换项目；展示所有项目，除非用户关掉）。
// 倒挂在窗口顶边、横跨整个分屏（ChatPanes 的 groupStrip 位置，原来是会话组那一排）。最前面「全部」= 不选项目那一套；
// 只列有没关闭的会话、或开着会话详情（标签）的项目，加上正显示的那个（12-08 反馈：项目太多，没打开的不显示；11-21 起是「打开过的都列」，越攒越多）。
// 每个一格：文件夹（有会话等确认是橙色、在忙是主题色）、名字、等确认的数、×（一直显示，12-08 反馈：要有关闭按钮）；
// 关掉后不再列，它又开了新会话、或再打开那个项目时自动回来。
// 点一格 = 切到那个项目：中间的标签整套换成它的（ProjectSpaces），项目栏显示它的会话和文件

@MainActor
final class ProjectStripState: ObservableObject {
    static let shared = ProjectStripState()
    /// 点 × 关掉的项目（项目的 id → 关的时候它正在跑的会话）。顶上那排自己列「有没关闭的会话 / 开着会话详情」的项目
    /// （12-08 反馈：项目太多，只显示这两种，没打开的不显示），关掉的不再列；之后它又开了新会话、或用户打开这个项目时回来。
    /// 原来是反过来记「打开过的项目」（11-21），打开过一次就一直挂着，越攒越多
    @Published private(set) var closed: [String: [String]] = (AppConfig.defaults.dictionary(forKey: "projectStripClosed") as? [String: [String]]) ?? [:]
    /// 顶上那排的先后（项目的 id）：同浏览器标签，排好就不动，新出现的排最后（11-22 反馈：顺序不要来回变；原来按最近活动排，
    /// 哪个项目一有动静就跳到前面，点的时候它还在挪）。头一次没有记录时按当时的最近活动排一次，之后固定
    @Published private(set) var order: [String] = AppConfig.defaults.stringArray(forKey: "projectStripOrder") ?? []

    /// 这一排里有、但还没排过位置的项目：按传进来的先后接到最后（显示前调；已经排过的不动）
    func adopt(_ ids: [String]) {
        let missing = ids.filter { !order.contains($0) }
        guard !missing.isEmpty else { return }
        order += missing
        AppConfig.defaults.set(order, forKey: "projectStripOrder")
    }

    /// 关掉后还挡着：关的时候记下的会话之外没有新开的（ids = 合在一起的几个 id）
    func hides(_ ids: [String], live: [String]) -> Bool {
        guard let seen = ids.lazy.compactMap({ self.closed[$0] }).first else { return false }
        return live.allSatisfy(seen.contains)
    }

    /// 点 × 关掉：不再列，live = 它这时正在跑的会话（这些还在也不再列，有新的才回来）
    func close(_ id: String, live: [String]) {
        closed[id] = live
        AppConfig.defaults.set(closed, forKey: "projectStripClosed")
        // 关掉的也从顺序里拿掉：再出现时排到最后（同浏览器重新打开的标签）
        order.removeAll { $0 == id }
        AppConfig.defaults.set(order, forKey: "projectStripOrder")
    }

    /// 项目合成一项的 id 换了（见 KitelineModel.followProjectID）：记着的关掉、先后跟着换，位置不变
    func rename(_ old: String, to new: String) {
        if let seen = closed.removeValue(forKey: old) {
            closed[new] = seen
            AppConfig.defaults.set(closed, forKey: "projectStripClosed")
        }
        if let at = order.firstIndex(of: old) {
            order.removeAll { $0 == new }
            order[order.firstIndex(of: old) ?? at] = new
            AppConfig.defaults.set(order, forKey: "projectStripOrder")
        }
    }

    /// 打开了这个项目（项目列表里点它、打开项目、跳到它的会话）：关过的不再挡着
    func reopen(_ id: String) {
        let ids = Set(ProjectsModel.shared.members(id).map(\.id) + [id])
        guard closed.keys.contains(where: ids.contains) else { return }
        for key in ids { closed[key] = nil }
        AppConfig.defaults.set(closed, forKey: "projectStripClosed")
    }

    static func install() {
        KitelineKit.projectStrip = { height in AnyView(ProjectStrip(height: height)) }
        // 同一个项目合在一起的几个 id：哪个 id 底下存着它那一套标签都认（见 ProjectSpaces.aliases）
        ProjectSpaces.aliases = { id in ProjectsModel.shared.members(id).map(\.id) }
        // 分屏「选择会话」：新版界面开着项目时只列这个项目的会话
        KitelineKit.pickerKeeps = { key in
            MainActor.assumeIsolated {
                let model = KitelineModel.shared
                guard model.newLayout, let project = model.projectPane else { return true }
                return model.projectID(of: key) == project
            }
        }
    }
}

struct ProjectStrip: KLView {
    let height: CGFloat
    @ObservedObject private var model = KitelineModel.shared
    @ObservedObject private var projects = ProjectsModel.shared
    @ObservedObject private var state = ProjectStripState.shared
    /// 亮着的是哪一格（"@all" = 全部）：点下去马上换、高亮滑过去，真正切项目（整套标签换掉）放到下一帧，
    /// 不然要等那边换完界面才动，看着像没点上（11-22 反馈：点了反应慢、要点好几次）
    @State private var lit = "@all"
    @Namespace private var glide

    var klBody: some View {
        // 固定顺序（同浏览器标签，见 ProjectStripState.order）；关掉的不列，当前项目哪怕关过也列
        let items = ordered(tabbed: KitelineKit.projectSpaces.tabbed)
        ScrollViewReader { proxy in
            KiteHScroll {
                HStack(alignment: .top, spacing: 3) {
                    ProjectStripTab(title: L("全部"), symbol: "square.stack", state: .unknown, waiting: 0, active: lit == "@all",
                                    height: height, closable: false, glide: glide, close: {}) { pick(nil) }
                        .help(L("全部会话（不按项目分）"))
                        .id("@all")
                    ForEach(items, id: \.first!.id) { group in
                        let id = group[0].id
                        let live = projects.live(group: group)
                        ProjectStripTab(title: group[0].name, symbol: nil, state: Self.state(live), waiting: live.filter { $0.activity == .waiting }.count,
                                        active: lit == id, height: height, closable: true, glide: glide,
                                        close: { close(id) }) {
                            pick(id)
                        }
                        .help(group.count > 1 ? group[0].name + " · " + group.map(\.sourceName).joined(separator: " · ") : group[0].name + " · " + group[0].sourceName)
                        .contextMenu {
                            Button("关闭") { close(id) }
                            Button("关闭其他项目") { for other in items where other[0].id != id { close(other[0].id) } }
                            Button("关闭没有会话在跑的项目") { for other in items where projects.live(group: other).isEmpty { close(other[0].id) } }
                            Divider()
                            Button("在此项目中新建会话") { newSession(group) }
                        }
                        .id(id)
                    }
                    Button { model.showOpenProject = true } label: {
                        Image(systemName: "plus").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                            .frame(width: 24, height: height - 4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L("打开项目…"))
                }
            }
            .klOnChange(of: model.projectPane, initial: true) { _, id in
                // 别处切的项目（项目列表、跳到别的项目的会话……）：高亮跟过去
                let target = id ?? "@all"
                if lit != target { withAnimation(.klSnappy(duration: 0.28)) { lit = target } }
                proxy.scrollTo(target)
            }
            // 新出现的项目接到最后，排过的位置不再变
            .klOnChange(of: items.map { $0[0].id }, initial: true) { _, ids in state.adopt(ids) }
        }
        .frame(height: height, alignment: .top)
        .onAppear { if !projects.loaded { projects.load() } }
    }

    /// 点了一格：高亮先滑过去，下一帧再切（切项目要整套换标签、开对话，同步做完才刷新界面）
    private func pick(_ id: String?) {
        let target = id ?? "@all"
        guard lit != target || id != model.projectPane else { return }
        withAnimation(.klSnappy(duration: 0.28)) { lit = target }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
            guard lit == target else { return }   // 这期间又点了别的：以最后点的为准
            if let id { model.openProject(id, showList: false) } else { model.projectPane = nil }
        }
    }

    /// 顶上列哪些：正显示的项目；有没关闭的会话、或开着标签（会话详情、文件）的项目——点 × 关掉的除外
    private func ordered(tabbed: Set<String>) -> [[ProjectItem]] {
        let shown = projects.groups.filter { group in
            if group.contains(where: { $0.id == model.projectPane }) { return true }
            let live = projects.live(group: group).map(\.id)
            guard !live.isEmpty || group.contains(where: { tabbed.contains($0.id) }) else { return false }
            return !state.hides(group.map(\.id), live: live)
        }
        let rank = Dictionary(state.order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        // 排过的按记下的先后；还没排过的（头一次、刚打开的）先按最近活动接在后面，随后 adopt 记下来就固定了
        let keyed: [(group: [ProjectItem], rank: Int, at: Double)] = shown.map { group in
            // 按合在一起的几个里排得最前的那个（这一项的 id 换了也不挪位置）
            (group, group.compactMap { rank[$0.id] }.min() ?? Int.max, Self.lastActive(group))
        }
        let sorted = keyed.sorted { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            if a.at != b.at { return a.at > b.at }
            return a.group[0].name.localizedStandardCompare(b.group[0].name) == .orderedAscending
        }
        return sorted.map(\.group)
    }

    /// 这个项目最近一次活动（毫秒）：项目记录的时间和正在跑的会话最新动静，取最新的
    private static func lastActive(_ group: [ProjectItem]) -> Double {
        let recorded = group.map(\.lastActive).max() ?? 0
        let live = ProjectsModel.shared.live(group: group).compactMap(\.updatedAt).max() ?? 0
        return max(recorded, live)
    }

    static func state(_ live: [SessionItem]) -> Activity {
        if live.contains(where: { $0.activity == .waiting }) { return .waiting }
        if live.contains(where: { $0.activity == .busy }) { return .busy }
        return live.isEmpty ? .unknown : .idle
    }

    /// 关掉一个项目：不再列；正显示的就是它的话切到旁边那个（没有就「全部」），它那一套标签扔掉
    private func close(_ id: String) {
        let group = projects.members(id)
        let before = ordered(tabbed: KitelineKit.projectSpaces.tabbed).map { $0[0].id }
        state.close(id, live: projects.live(group: group).map(\.id))
        if group.contains(where: { $0.id == model.projectPane }) || model.projectPane == id {
            // 切到右边那个（没有就左边那个，都没有回「全部」），同浏览器关标签
            let at = before.firstIndex(of: id) ?? 0
            let rest = before.filter { $0 != id }
            model.projectPane = rest.isEmpty ? nil : rest[min(at, rest.count - 1)]
        }
        // 正显示的那套要等切走后（下一轮）才扔得掉（forget 不扔正显示的）
        DispatchQueue.main.async { KitelineKit.projectSpaces.forget(id) }
    }

    private func newSession(_ group: [ProjectItem]) {
        let member = group.first { !projects.live($0).isEmpty } ?? group[0]
        model.openProject(group[0].id, showList: false)
        model.selection = NewDraftKey.make(.init(sourceId: member.sourceId, cwd: member.cwd,
                                                 agent: projects.live(member).first?.agent ?? "claude-code"))
    }
}

/// 顶上那排的一格：倒挂（上沿贴窗口顶、下面两角圆）；当前项目底亮一档、顶上一道强调色；指着出现 ×
private struct ProjectStripTab: KLView {
    let title: String
    let symbol: String?
    let state: Activity
    let waiting: Int
    let active: Bool
    let height: CGFloat
    let closable: Bool
    /// 当前项目那块高亮在各格之间滑动（matchedGeometryEffect）
    let glide: Namespace.ID
    let close: () -> Void
    let action: () -> Void
    @State private var hovering = false

    var klBody: some View {
        let shape = KLUnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 6, bottomTrailingRadius: 6, topTrailingRadius: 0, style: .continuous)
        let scheme = Look.shared.scheme
        let activeFill = Color.tarsBrand.opacity(0.18)   // 当前项目整块染主题色（11-21）
        HStack(spacing: SideMetric.gap - 1) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            } else {
                ProjectFolderMark(state: state, size: 10.5)
            }
            Text(title).font(.app(size: SideMetric.Text.row, weight: active ? .semibold : .medium)).lineLimit(1)
                .foregroundStyle(active ? Color.primary : Color.secondary)
                .frame(maxWidth: 140, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
            if waiting > 0 {
                Text("\(waiting)").font(.system(size: 9, weight: .bold).monospacedDigit()).foregroundStyle(.white)
                    .padding(.horizontal, 4).frame(minWidth: 14, minHeight: 14)
                    .background(Color.tarsOrange, in: Capsule())
            }
            if closable {
                // × 一直显示（12-08 反馈：要有关闭按钮；原来只在指着时出来，看不出能关），平时淡一点，指着 / 当前项目时清楚
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
                        .frame(width: 14, height: 14).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(hovering || active ? 1 : 0.55)
                .help(L("关闭（不在这一排显示，开了新会话或再打开这个项目时会回来）"))
            }
        }
        .padding(.leading, SideMetric.pad).padding(.trailing, closable ? 4 : SideMetric.pad)
        .frame(height: height - 3)
        .background(Color.primary.opacity(hovering && !active ? 0.1 : 0.05), in: shape)
        // 当前项目整块染主题色，不画顶上那一道（11-21 反馈：单边色条是 AI 样式）；点别的项目时这块从原来那格滑过去
        .background {
            if active {
                shape.fill(activeFill)
                    .overlay { shape.strokeBorder(Color.tarsBrand.opacity(0.5), lineWidth: 1) }
                    .matchedGeometryEffect(id: "projectStripActive", in: glide)
            }
        }
        // 不裁成格子的形状：高亮滑动时要能画到格子外面（滑的路上）
        .contentShape(shape)
        .onTapGesture(perform: action)
        .onHover { on in
            // 指着时窗口拖不动（同会话标签的 TabWindowLock）：不然按下去先被系统当成拖窗口，要点好几次
            if hovering != on { TabWindowLock.hold(on) }
            hovering = on
        }
        .onDisappear { if hovering { TabWindowLock.hold(false); hovering = false } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, action)
    }
}
