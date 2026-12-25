import Charts
import SwiftUI

/// 首页四个汇总卡片点进去的页面：今日动态、用量、历史会话、项目（内容和手机网页版一样）

// MARK: 今日动态

struct TodayView: KLView {
    @EnvModel private var model
    @State private var range = "today"
    @State private var payload: DigestPayload?
    @State private var error: String?
    /// 后台在取新的（页面上先显示着上次存的）
    @State private var refreshing = false

    private var title: String { ["today": L("今日动态"), "yesterday": L("昨日动态"), "week": L("近 7 天动态")][range] ?? L("今日动态") }

    var klBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                #if KITELINE_MAC
                Picker("范围", selection: $range) {
                    Text("今天").tag("today")
                    Text("昨天").tag("yesterday")
                    Text("近 7 天").tag("week")
                }
                .pickerStyle(.segmented)
                #else
                // 手机上页签的选中统一用液态玻璃（11-29）
                LiquidSegment(items: [.init(key: "today", title: L("今天")), .init(key: "yesterday", title: L("昨天")), .init(key: "week", title: L("近 7 天"))],
                              selection: $range)
                #endif
                // 战绩条：跟着上面选的今天 / 昨天 / 近 7 天，数字一眼看到，点了生成分享图（电脑端支持才有）
                if model.hostFeatures.contains("brag") {
                    BragStrip(range: range == "yesterday" ? .yesterday : range == "week" ? .week : .today)
                }
                if let payload {
                    stats(payload.totals)
                    if payload.sessions.isEmpty { PageNote(text: "此期间暂无 Claude Code 动态。") }
                    ForEach(payload.sessions) { DigestCard(session: $0) }
                    ForEach(payload.errors, id: \.self) { PageNote(text: $0) }
                    #if os(iOS) || KL_MODERN
                    NavigationLink(value: Route.usage) {
                        LinkRow(title: L("用量报表（按天、模型、项目）"))
                    }
                    .buttonStyle(.steady(.plain))
                    #else
                    RouteLink(value: Route.usage) {
                        LinkRow(title: L("用量报表（按天、模型、项目）"))
                    }
                    .buttonStyle(.steady(.plain))
                    #endif
                    if let at = payload.generatedAt {
                        Text("生成于 \(Format.messageTime(at)) · 统计所有在线来源，包括已关闭的会话")
                            .font(.ui(.caption)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    }
                } else if let error {
                    LoadFailed(error: error) { await load() }.padding(.top, 40)
                } else {
                    SkeletonPage("正在汇总…", style: .today, padded: false)
                }
            }
            .padding(16)
        }
        .background(Theme.pageBackground)
        .animation(.skeletonFade, value: payload == nil)   // 读回来时骨架淡出、内容淡入
        .navigationTitle(title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .updating(refreshing && payload != nil)
        .task(id: range) {
            // 先显示上次存的这一段（换了范围也是），再静默取新的
            if let cached = model.api.cached(DigestPayload.self, "/api/digest", digestQuery) { payload = cached }
            await load()
        }
        .refreshable { await load() }
    }

    private var digestQuery: [String: String] {
        var query = ["since": HomeStats.dayStart(range == "week" ? -6 : (range == "yesterday" ? -1 : 0))]
        if range == "yesterday" { query["until"] = HomeStats.dayStart(0) }
        return query
    }

    private func stats(_ t: DigestTotals) -> some View {
        StatGrid(cards: [
            StatCard(value: "\(t.sessions)", label: L("个会话", plural: "%lld 个会话", count: t.sessions), sub: L("%lld 个项目", count: t.projects)),
            StatCard(value: "\(t.prompts)", label: L("轮对话", plural: "%lld 轮对话", count: t.prompts), sub: L("%lld 条回复", count: t.replies)),
            StatCard(value: "\(t.files)", label: L("个文件", plural: "%lld 个文件", count: t.files), sub: L("有改动")),
            StatCard(value: "\(t.testRuns)", label: L("次测试", plural: "测试 %lld 次", count: t.testRuns),
                     sub: t.testRuns > 0 ? (t.testFailed > 0 ? L("%lld 次失败", count: t.testFailed) : L("全部通过")) : L("未运行测试"),
                     tone: t.testFailed > 0 ? .bad : (t.testRuns > 0 ? .good : .plain)),
            StatCard(value: "\(t.images)", label: L("张截图", plural: "%lld 张截图", count: t.images), sub: L("Claude 发来的")),
            StatCard(value: Money.compact(Double(t.outputTokens)), label: L("输出 token"), sub: L("%lld 次请求", count: t.requests)),
        ])
    }

    private func load() async {
        refreshing = true
        defer { refreshing = false }
        do {
            payload = try await model.api.getCaching(DigestPayload.self, "/api/digest", digestQuery)
            error = nil
        } catch {
            if payload == nil { self.error = error.localizedDescription }
        }
    }
}

/// 一个会话在这段时间里做了什么：几轮、改了哪些文件、测试、结论、截图
struct DigestCard: KLView {
    let session: DigestSession
    @State private var expanded = false
    @State private var allFiles = false

    var klBody: some View {
        let s = session
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Avatar(text: Format.initials(s.title), size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title).font(.ui(.headline)).lineLimit(1)
                    Text([s.sourceName, Optional(s.projectLabel), span].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                status
            }
            FlowLayout(spacing: 6) {
                Chip(text: L("%lld 轮", count: s.prompts))
                if s.fileCount > 0 { Chip(text: L("%lld 个文件", count: s.fileCount)) }
                if s.testRuns > 0 {
                    Chip(text: L("%@ 测试 %@ 次", "\(s.testFailed > 0 ? "✗" : "✓")", "\(s.testRuns)") + (s.testFailed > 0 ? L(" · %@ 失败", "\(s.testFailed)") : ""),
                         color: s.testFailed > 0 ? Theme.removed : Theme.added)
                }
                if s.images > 0 { Chip(text: L("%lld 张截图", count: s.images)) }
                if s.outputTokens > 0 { Chip(text: L("%@ token", Money.compact(Double(s.outputTokens)))) }
            }
            if let note = s.conclusion, !note.isEmpty {
                MarkdownView(note)
                    .frame(maxHeight: expanded ? nil : 180, alignment: .top)
                    .clipped()
                    .overlay(alignment: .bottom) {
                        if !expanded {
                            LinearGradient(colors: [Theme.tile.opacity(0), Theme.tile], startPoint: .top, endPoint: .bottom).frame(height: 36)
                        }
                    }
                    .padding(12)
                    .background(Theme.tile, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .onTapGesture { guard TouchTravel.isTap else { return }; withAnimation(.klSnappy) { expanded.toggle() } }
            }
            if !s.files.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(allFiles ? s.files : Array(s.files.prefix(4)), id: \.path) { file in fileRow(file) }
                    if s.fileCount > 4, !allFiles {
                        Button("还有 \(s.fileCount - 4) 个文件") { allFiles = true }.font(.ui(.footnote))
                    }
                }
            }
            if let run = s.lastTest {
                let mark = run.ok == false ? "✗" : (run.ok == true ? "✓" : "•")
                let name = run.description ?? (run.command ?? "").components(separatedBy: "\n").first ?? ""
                Text(L("%@ 最近一次测试：%@", "\(mark)", "\(name)") + (run.passed.map { L(" · %@ 通过", "\($0)") } ?? "") + ((run.failed ?? 0) > 0 ? L(" · %@ 失败", "\(run.failed!)") : ""))
                    .font(.ui(.footnote))
                    .foregroundStyle(run.ok == false ? Theme.removed : (run.ok == true ? Theme.added : .secondary))
            }
            if !s.shots.isEmpty {
                KiteHScroll {
                    HStack(spacing: 8) {
                        ForEach(s.shots, id: \.ref) { shot in
                            RemoteImage(path: "/api/digest/media", query: ["source": s.sourceId, "sid": s.sessionId, "ref": shot.ref], variant: .thumb)
                                .frame(width: 100, height: 150)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
                .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)   // 截图多了别把一排的总宽往上报，撑宽整页
            }
            HStack {
                Spacer()
                #if os(iOS) || KL_MODERN
                NavigationLink(value: Route.chat(s.id)) {
                    // 字只有一行高：点击区域上下各扩 8、左边扩 12，排版上再收回来
                    Text(s.live ? "打开对话 ›" : "查看对话 ›").font(.ui(.subheadline).weight(.medium))
                        .padding(.vertical, 8).padding(.leading, 12)
                        .contentShape(Rectangle())
                }
                #else
                RouteLink(value: Route.chat(s.id)) {
                    // 字只有一行高：点击区域上下各扩 8、左边扩 12，排版上再收回来
                    Text(s.live ? "打开对话 ›" : "查看对话 ›").font(.ui(.subheadline).weight(.medium))
                        .padding(.vertical, 8).padding(.leading, 12)
                        .contentShape(Rectangle())
                }
                #endif
            }
            .padding(.vertical, -8)
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var span: String? {
        guard let a = session.firstAt, let b = session.lastAt else { return nil }
        let start = Format.separator(a), end = Format.separator(b)
        if start == end { return start }
        let day = Calendar.current.isDate(Date(timeIntervalSince1970: a / 1000), inSameDayAs: Date(timeIntervalSince1970: b / 1000))
        return day ? "\(start)–\(end.components(separatedBy: " ").last ?? end)" : "\(start)–\(end)"
    }

    @ViewBuilder private var status: some View {
        let (text, color): (String, Color) = !session.live ? (L("已结束"), .secondary)
            : (["waiting": (L("待确认"), Color.orange), "busy": (L("进行中"), Theme.claude)][session.activity ?? ""] ?? (L("空闲"), Theme.added))
        Text(text).font(.ui(.caption).weight(.medium)).foregroundStyle(color)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(color.opacity(0.12), in: Capsule())
    }

    /// 目录太长只留最后两级，保证文件名露出来（和网页版一样）
    private func fileRow(_ file: DigestSession.File) -> some View {
        let name = (file.path as NSString).lastPathComponent
        var dir = file.path.hasSuffix(name) ? String(file.path.dropLast(name.count)) : ""
        if dir.count > 30 { dir = "…/" + dir.split(separator: "/").suffix(2).joined(separator: "/") + "/" }
        return HStack(spacing: 0) {
            Text(dir).foregroundStyle(.secondary)
            Text(name)
            if let edits = file.edits, edits > 1 { Text(" ×\(edits)").foregroundStyle(.secondary).font(.ui(.caption2)) }
        }
        .font(.ui(.footnote, design: .monospaced)).klFontDesign(nil)
        .lineLimit(1)
        .truncationMode(.head)
    }
}

// MARK: 用量

struct UsageView: KLView {
    @EnvModel private var model
    @State var days = 7
    @State private var payload: UsagePayload?
    @State private var budget = Budget()
    @State private var limits: [LimitDevice]?
    @State private var error: String?
    @State private var picking: BudgetKind?
    @State private var showBrag = false
    /// 后台在取新的（页面上先显示着上次存的）
    @State private var refreshing = false

    enum BudgetKind: String, Identifiable { case daily, cap; var id: String { rawValue } }

    var klBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 订阅额度（各台电脑的 5 小时 / 本周）：首页卡片上那几条，宽屏时一台电脑一栏
                let devices = limits ?? model.home.limits
                if !devices.isEmpty {
                    SectionLabel(text: L("订阅额度"))
                    LimitsBoard(devices: devices, wide: true)
                        .padding(14)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                #if KITELINE_MAC
                Picker("范围", selection: $days) {
                    Text("今天").tag(1)
                    Text("7 天").tag(7)
                    Text("30 天").tag(30)
                }
                .pickerStyle(.segmented)
                #else
                LiquidSegment(items: [.init(key: 1, title: L("今天")), .init(key: 7, title: L("7 天")), .init(key: 30, title: L("30 天"))],
                              selection: $days)
                #endif
                // 分享战绩：把用了多少 token、改了多少行画成图发微信（电脑端支持才有）
                if model.hostFeatures.contains("brag") {
                    Button { showBrag = true } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "trophy.fill").foregroundStyle(KiteColor.brand)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("分享战绩")).font(.ui(.subheadline).weight(.semibold)).foregroundStyle(.primary)
                                Text(L("用了多少 Token、改了多少行代码，生成图片发微信好友或朋友圈")).font(.ui(.caption)).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.ui(.caption).weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .padding(12)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if let payload {
                    content(payload)
                } else if let error {
                    LoadFailed(error: error) { await load() }.padding(.top, 40)
                } else {
                    SkeletonPage("正在统计各机器的用量…", style: devices.isEmpty ? .usage : .usageStats, padded: false)
                }
            }
            .padding(16)
        }
        .background(Theme.pageBackground)
        .animation(.skeletonFade, value: payload == nil)   // 读回来时骨架淡出、内容淡入
        .navigationTitle("用量")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheetPanel(isPresented: $showBrag) { BragShareSheet().environment(\.appModelSlot, model) }
        .updating(refreshing && payload != nil)
        .task(id: days) {
            // 先显示上次存的（这个范围的用量、预算、额度），再静默取新的
            if let cached = model.api.cached(UsagePayload.self, "/api/usage", ["days": String(days)]) { payload = cached }
            if let cached = model.api.cached(Budget.self, "/api/budget") { budget = cached }
            if limits == nil, let cached = model.api.cached(LimitsPayload.self, "/api/limits") { limits = cached.devices }
            await load()
        }
        // 额度每 5 分钟重拉一次（同首页）
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(seconds: 300)
                if !Task.isCancelled, let fresh = try? await model.api.getCaching(LimitsPayload.self, "/api/limits") { limits = fresh.devices }
            }
        }
        .refreshable { await load() }
        .confirmationDialog(picking == .cap ? "每日花费上限：超出后将跳过定时任务，新建任务、恢复会话和手机发送消息均需先确认（允许操作与回答提问不受影响）"
                                : "每日花费达到该金额时提醒（达到 80% 时提前提醒一次）",
                            isPresented: Binding(get: { picking != nil }, set: { if !$0 { picking = nil } }),
                            titleVisibility: .visible, presenting: picking) { kind in
            let options = kind == .cap ? [100.0, 200, 300, 500, 1000] : [50.0, 100, 150, 200, 300, 500]
            let current = kind == .cap ? budget.cap : budget.daily
            ForEach(options, id: \.self) { value in
                Button("$\(Int(value))" + (current == value ? L("（当前）") : "")) { Task { await setBudget(kind, value) } }
            }
            Button(kind == .cap ? "不设上限" : "关闭提醒", role: .destructive) { Task { await setBudget(kind, 0) } }
        }
    }

    @ViewBuilder
    private func content(_ r: UsagePayload) -> some View {
        let t = r.totals
        if !budget.capped.isEmpty {
            PageNote(text: L("%@：定时任务已暂停，新建任务和手机发送消息需先确认。", "\(budget.capped)"), color: Theme.removed)
        }
        StatGrid(cards: [
            StatCard(value: Money.cost(t.cost), label: L("花费"), sub: t.estimated > 0 ? L("含估算 %@", "\(Money.cost(t.estimated))") : L("取自 agent 记录")),
            StatCard(value: "\(Int(t.requests.rounded()))", label: L("次请求", plural: "%lld 次请求", count: Int(t.requests.rounded())), sub: L("%lld 个模型", count: r.models.count)),
            StatCard(value: Money.compact(t.output), label: L("输出 token"), sub: L("输入 %@", "\(Money.compact(t.input + t.cacheRead + t.cacheWrite))")),
        ], columns: 3)
        if r.days.count > 1 {
            SectionLabel(text: L("每天花费"))
            #if os(iOS) || KL_MODERN
            Chart {
                ForEach(r.days, id: \.day) { day in
                    BarMark(x: .value("日期", String(day.day.suffix(5)).replacingOccurrences(of: "-", with: "/")),
                            y: .value("花费", max(0, day.cost - day.estimated)))
                        .foregroundStyle(by: .value("类型", L("记录")))
                    BarMark(x: .value("日期", String(day.day.suffix(5)).replacingOccurrences(of: "-", with: "/")),
                            y: .value("花费", day.estimated))
                        .foregroundStyle(by: .value("类型", L("估算")))
                }
            }
            .chartForegroundStyleScale([L("记录"): Theme.added, L("估算"): Theme.added.opacity(0.4)])
            .chartLegend(.hidden)
            .chartYAxis { AxisMarks { value in AxisValueLabel { if let v = value.as(Double.self) { Text(Money.cost(v)) } } } }
            .frame(height: 170)
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            #else
            DailyCostChart(days: r.days)
            .frame(height: 170)
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            #endif
        }
        if r.agents.count > 1 {
            breakdown(L("按 Agent"), r.agents, total: t.cost) { L("%@ 次请求", "\(Int($0.requests.rounded()))") }
        }
        breakdown(L("按模型"), r.models.map { var m = $0; m.unpriced = m.cost == 0 && r.unpriced.contains(m.name); return m }, total: t.cost) { L("%@ 次 · 输出 %@ · 读缓存 %@", "\(Int($0.requests.rounded()))", "\(Money.compact($0.output))", "\(Money.compact($0.cacheRead))") }
        breakdown(L("按项目"), Array(r.projects.prefix(10)), total: t.cost) { L("%@ · %@ 次 · 输出 %@", "\($0.sub)", "\(Int($0.requests.rounded()))", "\(Money.compact($0.output))") }
        if r.sources.count > 1 {
            breakdown(L("按机器"), r.sources, total: t.cost) { L("%@ 次请求", "\(Int($0.requests.rounded()))") }
        }
        VStack(spacing: 0) {
            Button { picking = .daily } label: {
                LinkRow(title: L("每日花费提醒"), value: budget.daily > 0 ? L("超过 %@ 推送", "\(Money.cost(budget.daily))") : L("未开启"), boxed: false)
            }
            Divider().padding(.leading, 16)
            Button { picking = .cap } label: {
                LinkRow(title: L("每日花费上限"), value: budget.cap > 0 ? L("%@，超出后拦截", "\(Money.cost(budget.cap))") : L("不设上限"), boxed: false)
            }
        }
        .buttonStyle(.steady(.plain))
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        PageNote(text: L("花费取自各 agent 自己的记录：Claude Code 的 cost-state（会话结束或恢复时写入；进行中的会话按同一机器、同一模型的平均费率估算，图中浅色部分），以及 OpenCode、Proma、Cursor 记下的花费。Codex、DeepSeek Harness、Qwen Code 不记录花费，只统计 token。"))
        if !r.unpriced.isEmpty { PageNote(text: L("无费率数据的模型仅统计 token：%@", "\(r.unpriced.joined(separator: "、"))")) }
        ForEach(r.errors, id: \.self) { PageNote(text: $0) }
    }

    @ViewBuilder
    private func breakdown(_ title: String, _ items: [UsageItem], total: Double, sub: @escaping (UsageItem) -> String) -> some View {
        if !items.isEmpty {
            SectionLabel(text: title)
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    if index > 0 { Divider().padding(.leading, 16) }
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name).font(.ui(.subheadline).weight(.semibold)).lineLimit(1)
                            Text(sub(item)).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
                            GeometryReader { geo in
                                Capsule().fill(Color.primary.opacity(0.07))
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(Theme.added).frame(width: geo.size.width * (total > 0 ? min(1, item.cost / total) : 0))
                                    }
                            }
                            .frame(height: 4)
                            .opacity(item.unpriced ? 0 : 1)
                        }
                        if item.unpriced {
                            Text("仅 token").font(.ui(.caption)).foregroundStyle(.secondary)
                        } else {
                            Text(Money.cost(item.cost)).font(.ui(.subheadline).monospacedDigit())
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 11)
                }
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func load() async {
        do {
            refreshing = true
            defer { refreshing = false }
            async let usage = model.api.getCaching(UsagePayload.self, "/api/usage", ["days": String(days)])
            async let budget = try? model.api.getCaching(Budget.self, "/api/budget")
            async let limits = try? model.api.getCaching(LimitsPayload.self, "/api/limits")
            payload = try await usage
            self.budget = await budget ?? self.budget
            if let limits = await limits { self.limits = limits.devices }
            error = nil
        } catch {
            if payload == nil { self.error = error.localizedDescription }
        }
    }

    private func setBudget(_ kind: BudgetKind, _ value: Double) async {
        do {
            let reply = try await model.api.post("/api/budget", body: [kind.rawValue: value])
            budget.daily = reply["daily"] as? Double ?? budget.daily
            budget.cap = reply["cap"] as? Double ?? budget.cap
            if kind == .cap {
                model.flash(value > 0 ? L("今日花费达到 %@ 后：跳过定时任务，新建任务和发送消息需先确认", "\(Money.cost(value))") : L("已取消每日上限"))
            } else {
                model.flash(value > 0 ? L("今日花费达到 %@、%@ 时各提醒一次", "\(Money.cost(value * 0.8))", "\(Money.cost(value))") : L("已关闭花费提醒"))
            }
            await load()
        } catch {
            model.show(error)
        }
    }
}

// MARK: 历史会话

struct HistoryView: KLView {
    @EnvModel private var model
    @Environment(\.openRoute) private var open
    @State private var query = ""
    @State private var sessions: [PastSession] = []
    @State private var loaded = false
    @State private var truncated = false
    @State private var errors: [String] = []
    /// 后台在取新的（页面上先显示着上次存的）
    @State private var refreshing = false
    /// 分组：none 按日期 / source 按来源 / project 按项目（同会话列表）
    @AppStorage("historyGrouping") private var grouping = "none"
    /// 按状态筛：all / live 进行中 / ended 已结束（同会话列表的筛选条）
    @AppStorage("historyFilter") private var statusFilter = "all"
    /// 只看某台设备（来源名；空 = 全部设备）
    @AppStorage("historySource") private var sourceFilter = ""
    /// 只看某个项目（项目名 = 目录最后一级，几台设备上同名的算一个；空 = 全部项目）
    @AppStorage("historyProject") private var projectFilter = ""

    var klBody: some View {
        let base = sessions.filter(inScope)
        let shown = base.filter { matches($0, statusFilter) }
        List {
            if !sessions.isEmpty || isFiltering {
                Section {
                    filterRows(base)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: GlassInset.side, bottom: 0, trailing: GlassInset.side))
                }
            }
            ForEach(sections(shown), id: \.title) { day in
                Section {
                    ForEach(day.items) { session in
                        Button {
                            model.rememberPast(session)
                            // 搜到的：打开后跳到命中的那条
                            if !query.isEmpty, let hit = session.hits.first?.id { model.jumpRequests[session.key] = hit }
                            open(.chat(session.key))
                        } label: {
                            // 11-29 反馈：和项目页一样的液态玻璃卡片（无头像）
                            PastRow(session: session, searching: !query.isEmpty, query: query, card: true)
                                .padding(.horizontal, 14).padding(.vertical, 10)
                                .contentShape(Rectangle())
                                .cardGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                        .buttonStyle(PressableStyle())
                        .listRowInsets(GlassInset.row)
                        .listRowBackground(Color.clear)
                        .klListRowSeparator(.hidden)
                    }
                } header: {
                    Text(day.title).font(.ui(.footnote)).foregroundStyle(.secondary).textCase(nil)
                        .listRowInsets(EdgeInsets(top: 6, leading: 4, bottom: 2, trailing: 4))
                }
            }
            if truncated { Text("结果过多，仅显示部分内容；请尝试更具体的关键词。").font(.ui(.footnote)).foregroundStyle(.secondary) }
            ForEach(errors, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.ui(.footnote)).foregroundStyle(.secondary) }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        // 筛选条是第一行：去掉分组列表给第一组留的那一大截上边距（和搜索框之间只留一点）
        .klContentMargins(.top, 4, for: .scrollContent)
        .klContentMargins(.horizontal, GlassInset.listMargin, for: .scrollContent)
        .listSectionSpacing(.custom(6))
        #endif
        .klScrollContentBackground(.hidden)
        .background(Theme.pageBackground)
        .overlay {
            if !loaded {
                SkeletonPage(query.isEmpty ? "正在读取历史会话…" : "正在搜索…", style: query.isEmpty ? .history : .list(8)).background(Theme.pageBackground).allowsHitTesting(false)
            } else if sessions.isEmpty {
                KLUnavailableView(query.isEmpty ? "暂无历史会话" : "未找到「\(query)」", systemImage: "clock.arrow.circlepath")
            } else if shown.isEmpty {
                KLUnavailableView {
                    Label(query.isEmpty ? "暂无\(filterName)" : "\(filterName)中未找到「\(query)」", systemImage: "line.3.horizontal.decrease")
                } actions: {
                    Button(query.isEmpty ? "显示全部" : "在全部会话中搜索") { withAnimation(.klSnappy) { clearFilters() } }
                }
            }
        }
        .animation(.skeletonFade, value: loaded)   // 读回来时骨架淡出、内容淡入
        #if os(iOS)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索标题、项目名称和对话内容")
        #else
        .searchable(text: $query, prompt: L("搜索标题、项目名称和对话内容"))
        #endif
        .navigationTitle("历史会话")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .updating(refreshing && loaded)
        // 搜索词变了重新搜；没在搜时换了项目也重新读（把这个项目的会话取全）
        .task(id: query.isEmpty ? "\n" + projectFilter : query) {
            // 没在搜时先显示上次存的列表（进页面不是空白转圈），再静默取新的（11-13）
            if query.isEmpty, sessions.isEmpty, let cached = model.api.cached(PastSessionsReply.self, "/api/sessions") {
                sessions = cached.sessions
                truncated = cached.truncated
                loaded = true
            }
            // 打字时等一下再搜
            if !query.isEmpty { try? await Task.sleep(milliseconds: 400) }
            guard !Task.isCancelled else { return }
            await load()
        }
        .refreshable { await load() }
    }

    // MARK: 筛选、显示方式（同会话列表：状态筛选条在左，「显示方式」菜单在右；下面是设备、项目两排胶囊）

    private static var statusOptions: [(String, String, Color?)] { [
        ("all", L("全部"), nil), ("live", L("未关闭"), Theme.claude), ("ended", L("已结束"), Color.secondary),
    ] }
    private static var groupOptions: [(String, String)] { [("none", L("按日期")), ("source", L("按来源")), ("project", L("按项目"))] }

    private func matches(_ session: PastSession, _ filter: String) -> Bool {
        switch filter {
        case "live": return session.live
        case "ended": return !session.live
        default: return true
        }
    }

    /// 在筛着的设备、项目里
    private func inScope(_ session: PastSession) -> Bool {
        (activeSource == nil || session.sourceName == activeSource) && (projectFilter.isEmpty || session.project == projectFilter)
    }

    /// 读到的会话来自几台设备（一台就不给按设备筛）
    private var sourceNames: [String] {
        var seen = Set<String>()
        return sessions.map(\.sourceName).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// 筛着的那台设备（读到的会话里已经没有它就当没筛）
    private var activeSource: String? {
        sourceFilter.isEmpty || !sourceNames.contains(sourceFilter) ? nil : sourceFilter
    }

    private var isFiltering: Bool { statusFilter != "all" || activeSource != nil || !projectFilter.isEmpty }

    /// 选了某个项目时按项目、按来源分都只剩一组：不给分组，按日期排（项目选「全部」时才有「按项目」）
    private var effectiveGrouping: String { projectFilter.isEmpty ? grouping : "none" }

    private func clearFilters() {
        statusFilter = "all"
        sourceFilter = ""
        projectFilter = ""
    }

    /// 「虚拟机上「ccpulse」项目里已结束的会话」
    private var filterName: String {
        let status = statusFilter == "all" ? "" : Self.statusOptions.first { $0.0 == statusFilter }?.1 ?? ""
        let place = (activeSource.map { L("%@上", $0) } ?? "") + (projectFilter.isEmpty ? "" : L("「%@」项目里", projectFilter))
        return place + L("%@的会话", status)
    }

    /// 设备那排：个数跟着项目筛选走
    private var sourceOptions: [ScopeBar.Option] {
        let inProject = sessions.filter { projectFilter.isEmpty || $0.project == projectFilter }
        return sourceNames.map { name in ScopeBar.Option(id: name, title: name, count: inProject.filter { $0.sourceName == name }.count) }
    }

    /// 项目那排：最近有动静的在前，个数跟着设备筛选走；筛着的项目这会儿一个都没有也列着
    private var projectOptions: [ScopeBar.Option] {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for s in sessions.sorted(by: { ($0.lastActive ?? 0) > ($1.lastActive ?? 0) }) where activeSource == nil || s.sourceName == activeSource {
            guard !s.project.isEmpty else { continue }
            if counts[s.project] == nil { order.append(s.project) }
            counts[s.project, default: 0] += 1
        }
        if !projectFilter.isEmpty, counts[projectFilter] == nil { order.insert(projectFilter, at: 0) }
        return order.map { ScopeBar.Option(id: $0, title: $0, count: counts[$0] ?? 0) }
    }

    private func filterRows(_ base: [PastSession]) -> some View {
        let projects = projectOptions
        let bySource = sourceNames.count > 1 || activeSource != nil
        // 11-29 反馈：同项目页——状态是一条玻璃概览条，设备、项目是玻璃胶囊
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProjectOverview(cells: Self.statusOptions.map { option in
                    .init(key: option.0, value: base.filter { matches($0, option.0) }.count, label: option.0 == "all" ? L("全部会话") : option.1)
                }, selected: statusFilter) { key in
                    Haptics.tap()
                    withAnimation(.klSnappy) { statusFilter = statusFilter == key && key != "all" ? "all" : key }
                }
                if projectFilter.isEmpty { viewMenu }
            }
            // 不止一台设备、不止一个项目时才有（筛着的时候也留着，好点回全部）
            if bySource {
                chipRow(symbol: "desktopcomputer", allTitle: L("全部设备"), options: sourceOptions, selection: $sourceFilter)
            }
            if projects.count > 1 || !projectFilter.isEmpty {
                chipRow(symbol: "folder", allTitle: L("全部项目"), options: projects, selection: $projectFilter)
            }
        }
        .padding(.vertical, 2)
    }

    private func chipRow(symbol: String, allTitle: String, options: [ScopeBar.Option], selection: Binding<String>) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                DeviceChip(symbol: "square.grid.2x2", name: allTitle, online: nil, selected: selection.wrappedValue.isEmpty) {
                    withAnimation(.klSnappy) { selection.wrappedValue = "" }
                }
                ForEach(options) { option in
                    DeviceChip(symbol: symbol, name: "\(option.title) \(option.count)", online: nil, selected: selection.wrappedValue == option.id) {
                        Haptics.tap()
                        withAnimation(.klSnappy) { selection.wrappedValue = selection.wrappedValue == option.id ? "" : option.id }
                    }
                }
            }
            .padding(.vertical, 3).padding(.horizontal, GlassInset.side)
        }
        .padding(.horizontal, -GlassInset.side)
    }

    /// 「显示方式」：分组放在一个菜单里，按钮上写着现在怎么分
    private var viewMenu: some View {
        Menu {
            Picker("分组", selection: $grouping.animation(.klSnappy)) {
                ForEach(Self.groupOptions, id: \.0) { option in Text(option.1).tag(option.0) }
            }
            .pickerStyle(.inline)
            if grouping != "none" || isFiltering {
                Section {
                    Button {
                        withAnimation(.klSnappy) { grouping = "none"; clearFilters() }
                    } label: { Label("恢复默认", systemImage: "arrow.counterclockwise") }
                }
            }
        } label: {
            ViewMenuLabel(summary: grouping == "none" ? L("显示方式") : Self.groupOptions.first { $0.0 == grouping }?.1 ?? L("显示方式"),
                          isDefault: grouping == "none")
        }
        .fixedSize()
        .accessibilityLabel("显示方式")
    }

    private struct Day { var title: String; var items: [PastSession] }

    /// 不分组 = 按最后活动的那天；按来源 / 按项目 = 组的先后跟着组里最近的那个会话走，标题带个数
    private func sections(_ sessions: [PastSession]) -> [Day] {
        let grouping = effectiveGrouping
        guard grouping != "none" else { return days(sessions) }
        let bySource = grouping == "source"
        let multi = Set(sessions.map(\.sourceName)).count > 1
        var order: [String] = []
        var map: [String: [PastSession]] = [:]
        var names: [String: String] = [:]
        for s in sessions {
            let key = bySource ? s.sourceName : "\(s.sourceName)\n\(s.projectCwd ?? "")"
            if map[key] == nil {
                order.append(key)
                let project = s.projectCwd == nil ? L("（未知目录）") : s.projectName
                names[key] = bySource ? (s.sourceName.isEmpty ? L("未知来源") : s.sourceName) : (multi && !s.sourceName.isEmpty ? "\(project) · \(s.sourceName)" : project)
            }
            map[key, default: []].append(s)
        }
        return order.map { Day(title: "\(names[$0] ?? $0)（\(map[$0]?.count ?? 0)）", items: map[$0] ?? []) }
    }

    /// 按最后活动的那天分组：今天、昨天、星期几、日期
    private func days(_ sessions: [PastSession]) -> [Day] {
        var order: [String] = []
        var map: [String: [PastSession]] = [:]
        for s in sessions {
            let title = s.lastActive.map(dayTitle) ?? L("更早")
            if map[title] == nil { order.append(title) }
            map[title, default: []].append(s)
        }
        return order.map { Day(title: $0, items: map[$0] ?? []) }
    }

    private func dayTitle(_ ms: Double) -> String {
        let d = Date(timeIntervalSince1970: ms / 1000)
        let calendar = Calendar.current
        if calendar.isDateInToday(d) { return L("今天") }
        if calendar.isDateInYesterday(d) { return L("昨天") }
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return c.year == calendar.component(.year, from: Date()) ? L("%@月%@日", "\(c.month ?? 0)", "\(c.day ?? 0)") : L("%@年%@月%@日", "\(c.year ?? 0)", "\(c.month ?? 0)", "\(c.day ?? 0)")
    }

    private func load() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        let project = projectFilter
        do {
            if q.isEmpty { refreshing = true }
            defer { refreshing = false }
            let reply = q.isEmpty ? try await model.api.getCaching(PastSessionsReply.self, "/api/sessions")
                : try await model.api.get(PastSessionsReply.self, "/api/search", ["q": q])
            var list = reply.sessions
            // 按项目筛着时这个项目的会话另外取全，并进列表（各电脑只列最近 120 个，老一些的项目不全）
            if q.isEmpty, !project.isEmpty,
               let more = try? await model.api.get(PastSessionsReply.self, "/api/sessions", ["project": project]) {
                let have = Set(list.map(\.key))
                list += more.sessions.filter { !have.contains($0.key) }
                list.sort { ($0.lastActive ?? 0) > ($1.lastActive ?? 0) }
            }
            guard q == query.trimmingCharacters(in: .whitespaces) else { return }
            sessions = list
            truncated = reply.truncated
            errors = reply.errors
        } catch {
            errors = [error.localizedDescription]
        }
        loaded = true
    }
}

struct PastRow: KLView {
    let session: PastSession
    let searching: Bool
    var query = ""
    /// 玻璃卡片里（历史会话页）：不画首字头像（同项目页）
    var card = false

    var klBody: some View {
        HStack(alignment: .top, spacing: 12) {
            if !card { Avatar(text: Format.initials(session.title), size: 40) }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(session.title).font(.ui(.body)).lineLimit(1)
                    if session.live { SessionStateTag(activity: session.activity) }
                    Spacer(minLength: 4)
                    Text(Format.listTime(session.lastActive)).font(.ui(.caption)).foregroundStyle(.tertiary)
                }
                Text([session.sourceName, Optional(session.projectLabel)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
                if searching {
                    ForEach(Array(session.hits.prefix(2).enumerated()), id: \.offset) { _, hit in
                        Text((hit.t == "user" ? L("我：") : (session.agent == "codex" ? "Codex：" : "Claude：")) + hit.snippet).font(.ui(.footnote)).foregroundStyle(.secondary).lineLimit(2)
                    }
                    // 因为项目名、标题搜到的（没有正文片段）：说一声是哪样对上的
                    if session.hits.isEmpty, let note = matchNote {
                        Text(note).font(.ui(.footnote)).foregroundStyle(.secondary).lineLimit(1)
                    }
                } else if let first = session.firstPrompt, first != session.title {
                    Text(first).font(.ui(.footnote)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
    }

    /// 「项目名称：kiteline」「标题：世界模式页面」，搜索词加粗、品牌色
    private var matchNote: AttributedString? {
        let text: String
        if session.match.contains("project") { text = L("项目名称：%@", session.project) }
        else if session.match.contains("title") { text = L("标题：%@", session.title) }
        else { return nil }
        var out = AttributedString(text)
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty, let range = out.range(of: q, options: .caseInsensitive) {
            out[range].foregroundColor = Theme.claude
            out[range].font = .ui(.footnote).weight(.semibold)
        }
        return out
    }
}

// MARK: 项目

/// 项目页（iPhone 底部「项目」页签）：顶上概览条（数字即筛选）、设备筛选、历史会话 / 定时任务入口，下面一张张玻璃卡片。
/// 11-29 按用户要求改版：液态玻璃、清爽、不要项目头像，卡片上看得到设备、Agent、Git，项目能用的功能做成图标直接点。
struct ProjectsView: KLView {
    @EnvModel private var model
    @Environment(\.openRoute) private var open
    @State private var projects: [ProjectInfo] = []
    @State private var cost7: [String: Double] = [:]
    @State private var loaded = false
    @State private var errors: [String] = []
    /// 整个读失败（不是某台机器读失败）：显示「加载失败 · 重试」，不显示「0 个项目」
    @State private var failed: String?
    /// 概览条选中的那一格：all / busy / waiting / dirty（改版前存的 active 等旧值当 all）
    @AppStorage("projectFilter") private var filter = "all"
    /// 只看哪台设备的（sourceId；空 = 全部设备）
    @AppStorage("projectSource") private var sourceFilter = ""
    /// recent（待确认、进行中在前，再按最近活动）/ name / device
    @AppStorage("projectSort") private var sort = "recent"
    @State private var searching = false
    @State private var query = ""
    @FocusState private var queryFocused: Bool
    /// iPhone 底部「项目」页签的根页面：顶上放历史会话、定时任务两个入口（原来在首页的方格里）
    var tabRoot = false
    /// 后台在取新的（页面上先显示着上次存的）
    @State private var refreshing = false
    /// 新建项目：在哪台电脑上选文件夹 / 让 Agent 新建项目的面板
    @Environment(\.coveredByPush) private var coveredByPush
    @State private var openingFolder: SourceInfo?
    @State private var creatingProject = false
    /// 电脑上隐藏了的项目（不显示会话、不提醒），最下面「已隐藏」一节，默认收起
    @State private var hidden: [ProjectInfo] = []
    @State private var hiddenOpen = ProjectsView.hiddenOpenAtStart
    #if SNAPSHOT
    private static var hiddenOpenAtStart: Bool { ProcessInfo.processInfo.environment["TARS_DEMO_HIDDEN_OPEN"] == "1" }   // 截图版看展开的样子
    #else
    private static let hiddenOpenAtStart = false
    #endif

    private static let filters: Set<String> = ["all", "busy", "waiting", "dirty"]

    var klBody: some View {
        let live = Dictionary(grouping: model.sessions) { "\($0.sourceId)\n\($0.projectCwd ?? "")" }
        let devices = deviceList
        let source = devices.contains { $0.id == sourceFilter } ? sourceFilter : ""
        let scoped = source.isEmpty ? projects : projects.filter { $0.sourceId == source }
        let mode = Self.filters.contains(filter) ? filter : "all"
        let q = query.trimmingCharacters(in: .whitespaces)
        let shown = scoped
            .filter { p in Self.matches(p, mode, live[p.id] ?? []) && (q.isEmpty || p.name.localizedCaseInsensitiveContains(q) || p.cwd.localizedCaseInsensitiveContains(q)) }
            .sorted { order($0, $1, live) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if searching { searchField }
                // 读到了才显示概览：还在读时「0 个项目」像是真的没有
                if loaded, failed == nil {
                    ProjectOverview(cells: [
                        .init(key: "all", value: scoped.count, label: L("全部项目")),
                        .init(key: "busy", value: scoped.filter { live[$0.id]?.contains(where: \.isBusy) == true }.count, label: L("进行中")),
                        .init(key: "waiting", value: scoped.filter { live[$0.id]?.contains(where: \.isWaiting) == true }.count, label: L("待确认"), hot: true),
                        .init(key: "dirty", value: scoped.filter(\.dirty).count, label: L("有改动")),
                    ], selected: mode) { key in withAnimation(.klSnappy) { filter = key == mode ? "all" : key } }
                }
                if devices.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            DeviceChip(symbol: "square.grid.2x2", name: L("全部设备"), online: nil, selected: source.isEmpty) { sourceFilter = "" }
                            ForEach(devices) { d in
                                DeviceChip(symbol: ProjectCard.deviceSymbol(d.kind), name: d.name, online: d.online, selected: source == d.id) {
                                    withAnimation(.klSnappy) { sourceFilter = source == d.id ? "" : d.id }
                                }
                            }
                        }
                        // 玻璃胶囊的亮边、阴影别被滚动区两头切掉：内容往里让 4 点，滚动区往外伸 4 点
                        .padding(.vertical, 3).padding(.horizontal, GlassInset.side)
                    }
                    .padding(.horizontal, -GlassInset.side)
                }
                if tabRoot {
                    HStack(spacing: 10) {
                        EntryPill(symbol: "clock.arrow.circlepath", title: L("历史会话")) { open(.history) }
                        EntryPill(symbol: "calendar.badge.clock", title: L("定时任务")) { open(.schedules) }
                    }
                }
                if loaded, failed == nil, !shown.isEmpty {
                    HStack {
                        Text(sortLabel)
                        Spacer()
                        Text(summary(scoped, live))
                    }
                    .font(.ui(.footnote)).foregroundStyle(.secondary)
                    .padding(.horizontal, 4).padding(.top, 2)
                }
                ForEach(shown) { p in
                    ProjectCard(project: p, lives: live[p.id] ?? [], cost7: cost7[p.id] ?? 0, source: model.sources.first { $0.id == p.sourceId })
                        // 几个人共用一台电脑时，把别人的项目藏起来：不显示会话、不提醒（隐藏记在电脑上）
                        .contextMenu {
                            Button { setHidden(p, true) } label: { Label("隐藏项目", systemImage: "eye.slash") }
                        }
                }
                if loaded, failed == nil, shown.isEmpty { PageNote(text: projects.isEmpty ? L("暂无项目。") : L("无符合条件的项目。")) }
                if let failed, projects.isEmpty { LoadFailed(error: failed) { await load() }.padding(.top, 40) }
                ForEach(errors, id: \.self) { PageNote(text: $0) }
                if !hidden.isEmpty { hiddenSection }
            }
            .padding(16)
        }
        .tabBarScrollWatch()
        .background(Theme.pageBackground)
        .overlay { if !loaded { SkeletonPage("正在读取各机器上的项目…", style: .projectCards(4)).background(Theme.pageBackground).allowsHitTesting(false) } }
        .animation(.skeletonFade, value: !loaded)   // 读回来时骨架淡出、内容淡入
        #if KITELINE_MAC
        .navigationTitle("项目")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    withAnimation(.klSnappy) { searching.toggle() }
                    if searching { queryFocused = true } else { query = "" }
                } label: { Image(systemName: "magnifyingglass") }
                    .accessibilityLabel(Text("搜索"))
                Menu {
                    Picker("排序", selection: $sort) {
                        Label("最近活动", systemImage: "clock").tag("recent")
                        Label("名称", systemImage: "textformat").tag("name")
                        Label("设备", systemImage: "desktopcomputer").tag("device")
                    }
                } label: { Image(systemName: "arrow.up.arrow.down") }
                    .accessibilityLabel(Text("排序"))
            }
        }
        #else
        // 11-29 反馈：顶栏同会话页——左边头像 + 大标题，右边搜索、筛选（同一个图标、同一套菜单写法），再加「新建项目」。
        // iPhone 页签根页面：顶栏画在页面里、不用系统导航栏（同会话页 pageTopBar）。放在系统工具栏里时「筛选」「新建」两个菜单
        // 被系统换成自己的按钮、各撑宽十几到二十点，三个按钮的间距比会话页大（12-09 用户两次指出，改按钮样式也去不掉）
        .barAbove(pageBar) {
            HStack(spacing: 10) {
                TabTitle(title: L("项目"))
                Spacer(minLength: 0)
                topButtons(devices: devices, source: source, mode: mode)
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
            .frame(maxWidth: .infinity)
            .environment(\.coveredByPush, false)
            .background(Theme.pageBackground.ignoresSafeArea(edges: .top))
        }
        .modifier(TabRootTitle(on: tabRoot, title: L("项目")))   // 导航栏藏着时也留着标题：推进去的页面返回钮用它
        .toolbar(pageBar ? .hidden : .automatic, for: .navigationBar)
        .toolbar {
            if !pageBar {
                ToolbarItem(placement: .primaryAction) {
                    topButtons(devices: devices, source: source, mode: mode)
                        .fadeWhenCovered()
                }.titleBare()
            }
        }
        .navigationDestination(item: $openingFolder) { source in
            OpenFolderPage(source: source, start: FolderStart.usual(projects.filter { $0.sourceId == source.id }.map(\.cwd))) { openingFolder = nil }
        }
        .sheet(isPresented: $creatingProject) {
            NewProjectSheet(cwds: Dictionary(grouping: projects, by: \.sourceId).mapValues { $0.map(\.cwd) })
                .environment(\.appModelSlot, model)
                .environment(\.openRoute, open)
        }
        #endif
        .updating(refreshing && loaded)
        .task {
            restore()
            await load()
        }
        .refreshable { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .klProjectsHidden)) { _ in Task { await load() } }
        .onReceive(NotificationCenter.default.publisher(for: .klProjectsGit)) { _ in Task { await load() } }
    }

    /// 「已隐藏 N」：点开列出隐藏的项目，每个一行「取消隐藏」
    private var hiddenSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.klSnappy) { hiddenOpen.toggle() } } label: {
                HStack(spacing: 6) {
                    Text("已隐藏").font(.ui(.footnote).weight(.semibold))
                    Text("\(hidden.count)").font(.ui(.footnote)).foregroundStyle(.tertiary)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(hiddenOpen ? 90 : 0))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 4).padding(.top, 8)
            if hiddenOpen {
                PageNote(text: L("隐藏的项目不显示会话，也不发提醒。"))
                ForEach(hidden) { p in
                    HStack(spacing: 10) {
                        Image(systemName: "eye.slash").foregroundStyle(.tertiary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).font(.ui(.subheadline)).foregroundStyle(.secondary).lineLimit(1)
                            Text("\(p.sourceName) · \(p.cwd)").font(.ui(.caption)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 6)
                        Button(L("取消隐藏")) { setHidden(p, false) }
                            .font(.ui(.footnote).weight(.medium))
                            .buttonStyle(.bordered).klButtonBorderShape(.capsule)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .pageGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
        }
    }

    /// 隐藏 / 取消隐藏：先在页面上挪过去，再告诉电脑（电脑那边从此不列这个项目的会话、不提醒），回来重新读一次
    private func setHidden(_ p: ProjectInfo, _ on: Bool) {
        withAnimation(.klSnappy) {
            if on {
                projects.removeAll { $0.id == p.id }
                if !hidden.contains(where: { $0.id == p.id }) { hidden.append(p) }
            } else {
                hidden.removeAll { $0.id == p.id }
            }
        }
        Task {
            do {
                _ = try await model.api.post("/api/projects/hide", body: ["sourceId": p.sourceId, "cwd": p.cwd, "hidden": on])
                model.flash(on ? L("已隐藏「%@」", p.name) : L("已取消隐藏「%@」", p.name))
            } catch { model.show(error) }
            await load()
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索项目名称或路径", text: $query)
                .textFieldStyle(.plain)
                .focused($queryFocused)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain)
            }
        }
        .font(.ui(.body))
        .padding(.horizontal, 14).padding(.vertical, 10)
        .pageGlass(in: Capsule())
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private static func matches(_ p: ProjectInfo, _ mode: String, _ lives: [SessionInfo]) -> Bool {
        switch mode {
        case "busy": lives.contains(where: \.isBusy)
        case "waiting": lives.contains(where: \.isWaiting)
        case "dirty": p.dirty
        default: true
        }
    }

    /// 有等你确认的排最前，然后是在干活的、开着会话的
    private static func rank(_ lives: [SessionInfo]?) -> Int {
        guard let lives, !lives.isEmpty else { return 0 }
        if lives.contains(where: \.isWaiting) { return 3 }
        if lives.contains(where: \.isBusy) { return 2 }
        return 1
    }

    private func order(_ a: ProjectInfo, _ b: ProjectInfo, _ live: [String: [SessionInfo]]) -> Bool {
        let recent = (Self.rank(live[a.id]), a.lastActive ?? 0) > (Self.rank(live[b.id]), b.lastActive ?? 0)
        switch sort {
        case "name":
            let c = a.name.localizedStandardCompare(b.name)
            return c == .orderedSame ? recent : c == .orderedAscending
        case "device":
            let (x, y) = (deviceIndex(a.sourceId), deviceIndex(b.sourceId))
            return x == y ? recent : x < y
        default:
            return recent
        }
    }

    private func deviceIndex(_ id: String) -> Int { model.sources.firstIndex { $0.id == id } ?? Int.max }

    private var sortLabel: String {
        switch sort {
        case "name": L("按名称")
        case "device": L("按设备")
        default: L("按最近活动")
        }
    }

    /// 「3 台设备 · 2 种 Agent」：Agent 数 = 开着的会话用到的 + 有记录的算 Claude Code（项目历史只扫 Claude Code 的记录）
    private func summary(_ list: [ProjectInfo], _ live: [String: [SessionInfo]]) -> String {
        let devices = Set(list.map(\.sourceId)).count
        var agents = Set(list.flatMap { live[$0.id] ?? [] }.map(\.agent))
        if list.contains(where: { $0.sessions > 0 }) { agents.insert(Agents.defaultID) }
        return [L("%lld 台设备", count: devices), agents.isEmpty ? nil : L("%lld 种 Agent", count: agents.count)].compactMap { $0 }.joined(separator: " · ")
    }

    /// 项目所在的设备（按设置里电脑的顺序），连着几台时显示成一排筛选
    #if !KITELINE_MAC
    /// iPhone 底部「项目」页签的根页面：顶栏画在页面里（见 klBody 里 barAbove）
    private var pageBar: Bool { tabRoot && UIDevice.current.userInterfaceIdiom == .phone }

    /// 右上角搜索、筛选、新建一组（会话页同款 TopBarCapsule）
    @ViewBuilder
    private func topButtons(devices: [ProjectDevice], source: String, mode: String) -> some View {
                TopBarCapsule {
                Button {
                    withAnimation(.klSnappy) { searching.toggle() }
                    if searching { queryFocused = true } else { query = "" }
                } label: { Image(systemName: "magnifyingglass").topBarIcon().probeSize("项目页搜索") }
                    .accessibilityLabel(Text("搜索"))
                Menu {
                    if devices.count > 1 {
                        Menu {
                            Picker("设备", selection: $sourceFilter.animation(.klSnappy)) {
                                Text("全部设备").tag("")
                                ForEach(devices) { d in Text(d.name).tag(d.id) }
                            }
                        } label: { Label("设备", systemImage: "desktopcomputer") }
                    }
                    Menu {
                        Picker("排序", selection: $sort) {
                            Label("最近活动", systemImage: "clock").tag("recent")
                            Label("名称", systemImage: "textformat").tag("name")
                            Label("设备", systemImage: "desktopcomputer").tag("device")
                        }
                    } label: { Label("排序", systemImage: "arrow.up.arrow.down") }
                    if sort != "recent" || !source.isEmpty || mode != "all" {
                        Section {
                            Button {
                                withAnimation(.klSnappy) { sort = "recent"; sourceFilter = ""; filter = "all" }
                            } label: { Label("恢复默认", systemImage: "arrow.counterclockwise") }
                        }
                    }
                } label: {
                    Image(systemName: sort == "recent" && source.isEmpty && mode == "all" ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                        .topBarIcon()
                        .probeSize("项目页筛选")
                }
                .accessibilityLabel("筛选与排序")
                if tabRoot { NewProjectMenu(browsing: $openingFolder, creating: $creatingProject) }
                }
    }
    #endif

    private var deviceList: [ProjectDevice] {
        var seen = Set<String>()
        let ids = projects.map(\.sourceId).filter { seen.insert($0).inserted }
        return ids.map { id in
            let p = projects.first { $0.sourceId == id }
            let s = model.sources.first { $0.id == id }
            return ProjectDevice(id: id, name: s?.name ?? p?.sourceName ?? id, kind: s?.kind ?? p?.kind, online: s?.online ?? true)
        }
        .sorted { deviceIndex($0.id) < deviceIndex($1.id) }
    }

    /// 先显示上次存在手机上的项目和 7 天花费（进页面不是空白转圈），再静默取新的（11-13）
    private func restore() {
        guard projects.isEmpty, let reply = model.api.cached(ProjectsReply.self, "/api/projects", ["detail": "1"]) else { return }
        projects = reply.projects.filter { $0.exists || $0.live > 0 }
        hidden = reply.hidden
        loaded = true
        if let usage = model.api.cached(UsagePayload.self, "/api/usage", ["days": "7"]) {
            cost7 = Dictionary(usage.projects.map { ($0.key, $0.cost) }, uniquingKeysWith: +)
        }
    }

    private func load() async {
        refreshing = true
        defer { refreshing = false }
        do {
            let reply = try await model.api.getCaching(ProjectsReply.self, "/api/projects", ["detail": "1"])
            projects = reply.projects.filter { $0.exists || $0.live > 0 }
            hidden = reply.hidden
            errors = reply.errors
            failed = nil
        } catch {
            // 手上有上次存的就接着显示它，不换成「加载失败」
            if projects.isEmpty { failed = error.localizedDescription }
        }
        loaded = true
        // 7 天花费单独取（要扫 7 天的记录，慢一点），回来后补上
        if let usage = try? await model.api.getCaching(UsagePayload.self, "/api/usage", ["days": "7"]) {
            cost7 = Dictionary(usage.projects.map { ($0.key, $0.cost) }, uniquingKeysWith: +)
        }
    }
}

struct ProjectDevice: Identifiable, Hashable {
    let id: String
    let name: String
    let kind: String?
    let online: Bool
}

extension View {
    /// 列表页的玻璃面：iPhone 上 iOS 26 起用系统液态玻璃，更早的系统用磨砂 + 细边。
    /// Mac 包不编 Glass.swift（这份代码 Mac 也编），所以单写一份，Mac 上只用磨砂
    @ViewBuilder
    func pageGlass<S: InsettableShape>(in shape: S) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *), Theme.liquidGlass {
            // 玻璃垫在后面单独一层（11-29）：直接挂在内容上，玻璃会把里面纯色的图形（Agent 标志等）渲染成半透明的灰
            self.background { Color.clear.glassEffect(.regular, in: shape) }
        } else {
            self.background(Theme.floatFill, in: shape)
                .overlay(shape.strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
        }
        #else
        self.background(Theme.floatFill, in: shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
        #endif
    }
}

extension View {
    /// 列表里的大卡片用的「玻璃」（11-29 反馈：App 明显卡）：系统液态玻璃每张卡片都要实时取景、模糊，一屏十几张滑动时很重。
    /// 页面底色是纯色，取景本来也看不出东西：这里画成半透明白底 + 上亮下淡的细边 + 一点影子，样子和液态玻璃几乎一样，
    /// 滑动时只是普通图层。按钮、胶囊、页签这些小东西照旧用真的液态玻璃（pageGlass）
    func cardGlass<S: InsettableShape>(in shape: S) -> some View {
        modifier(CardGlass(shape: shape))
    }
}

private struct CardGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let dark = scheme == .dark
        content
            .background {
                shape.fill(dark ? Color.white.opacity(0.07) : Color.white.opacity(0.72))
                    .overlay(shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(dark ? 0.22 : 0.95), Color.white.opacity(dark ? 0.05 : 0.35)],
                                                               startPoint: .top, endPoint: .bottom), lineWidth: 0.8))
                    .shadow(color: .black.opacity(dark ? 0.3 : 0.06), radius: 8, y: 3)
            }
    }
}

extension View {
    /// 卡片底：glass 时是液态玻璃（同项目页），否则实色
    @ViewBuilder
    func cardSurface<S: InsettableShape>(glass: Bool, _ fill: Color, in shape: S) -> some View {
        if glass { cardGlass(in: shape) } else { background(fill, in: shape) }
    }
}

/// 底部 Tab 栏各页（会话、待办收藏、概览）列表里的一行：一块液态玻璃卡片、卡片之间留缝，同项目页（11-29 反馈：所有块都用液态玻璃、和项目页一致）。
/// 系统行底透明、不要分隔线；页面底色用 Theme.pageBackground（列表上挂 glassListPage）
struct GlassListRow: KLViewModifier {
    let on: Bool
    func klBody(content: Content) -> some View {
        if on {
            content
                .padding(.horizontal, 14)
                .padding(.vertical, 2)
                .cardGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .listRowInsets(GlassInset.row)
                .listRowBackground(Color.clear)
                .klListRowSeparator(.hidden)
        } else {
            content
        }
    }
}

extension View {
    /// 配 GlassListRow：列表本身的底色换成页面浅灰底（玻璃块在灰底上才看得出一块一块）
    @ViewBuilder
    func glassListPage(_ on: Bool) -> some View {
        if on {
            klScrollContentBackground(.hidden).background(Theme.pageBackground)
                .klContentMargins(.horizontal, GlassInset.listMargin, for: .scrollContent)
        } else { self }
    }
}

#if !KITELINE_MAC
/// 页签根页面用共用顶栏（头像 + 大标题），推进来的照旧居中小标题
struct TabRootTitle: ViewModifier {
    let on: Bool
    let title: String
    func body(content: Content) -> some View {
        if on { content.tabTitleBar(title) } else { content.navigationTitle(title).navigationBarTitleDisplayMode(.inline) }
    }
}
#endif

extension EnvironmentValues {
    /// 页签根页面上面推进了别的页面（11-29 反馈：卡片展开转场时，根页面顶栏的头像标题、搜索筛选要等新页面完全打开才消失，叠在一起很怪）
    @Entry var coveredByPush = false
    /// 项目卡片 → 项目详情的展开转场（11-29 反馈：点了卡片，卡片升到上面变成详情的头，下面的内容再追上来）
    @Entry var heroSpace: Namespace.ID? = nil
}

/// 转场的起点（项目卡片）：iPhone 上系统的 zoom 转场从这张卡片展开
struct HeroSource: ViewModifier {
    let id: String
    @Environment(\.heroSpace) private var space
    func body(content: Content) -> some View {
        #if os(iOS)
        if let space { content.matchedTransitionSource(id: id, in: space) { $0.clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)) } }
        else { content }
        #else
        content
        #endif
    }
}

extension EnvironmentValues {
    /// 会话卡片 → 对话页的展开转场（只在会话页签的导航栈上有；别处推进对话页不找卡片）
    @Entry var chatHeroSpace: Namespace.ID? = nil
}

struct ChatHeroSource: ViewModifier {
    let id: String
    @Environment(\.chatHeroSpace) private var space
    func body(content: Content) -> some View {
        #if os(iOS)
        // 11-29：直接挂在列表里的卡片上，返回后那张卡片会停在转场时的尺寸（比别的宽一截、右边被裁掉）；
        // 改挂在卡片后面一层同样大小的透明底上，卡片自己的排版不受转场影响
        if let space {
            content.background {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.clear)
                    .matchedTransitionSource(id: id, in: space) { $0.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)) }
            }
        } else { content }
        #else
        content
        #endif
    }
}

struct ChatHeroDestination: ViewModifier {
    let id: String
    @Environment(\.chatHeroSpace) private var space
    func body(content: Content) -> some View {
        #if os(iOS)
        if let space { content.navigationTransition(.zoom(sourceID: id, in: space)) } else { content }
        #else
        content
        #endif
    }
}

/// 转场的终点（项目详情页）
struct HeroDestination: ViewModifier {
    let id: String
    @Environment(\.heroSpace) private var space
    func body(content: Content) -> some View {
        #if os(iOS)
        if let space { content.navigationTransition(.zoom(sourceID: id, in: space)) } else { content }
        #else
        content
        #endif
    }
}

/// 列表里的玻璃卡片别贴着单元格边：系统列表会把单元格外的东西裁掉，卡片的亮边、阴影贴边时两侧被切一刀（11-29 截图）。
/// 卡片左右各让 side，列表边距相应收 side，卡片外沿仍和项目页（ScrollView 16 点）对齐
enum GlassInset {
    static let side: CGFloat = 4
    static let listMargin: CGFloat = 16 - side
    static let row = EdgeInsets(top: 5, leading: side, bottom: 5, trailing: side)
}

/// 概览条：四个数，轻点就只看那一类（再点一次回到全部）。11-29 反馈：太占地方 → 数字和名称排成一行；
/// 选中的那格是一块会流动的淡品牌色底（matchedGeometryEffect + 弹簧，同原型的液态选中块），四周留白一致。会话页、项目页共用
struct ProjectOverview: KLView {
    struct Cell: Identifiable {
        let key: String
        let value: Int
        let label: String
        var hot = false
        var id: String { key }
    }
    let cells: [Cell]
    let selected: String
    let pick: (String) -> Void
    @Namespace private var space

    var klBody: some View {
        HStack(spacing: 4) {
            ForEach(cells) { cell in
                let on = cell.key == selected
                let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                Button { pick(cell.key) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(cell.value)").font(.ui(.headline).weight(.semibold).monospacedDigit())
                            .foregroundStyle(cell.hot && cell.value > 0 ? Theme.claude : Color.primary)
                        Text(cell.label).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 4).padding(.vertical, 8)
                    .background {
                        if on {
                            SelectionGlass(shape: shape)
                                .matchedGeometryEffect(id: "blob", in: space)
                        }
                    }
                    .contentShape(shape)
                }
                .buttonStyle(PressableStyle())
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .cardGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .animation(.spring(response: 0.48, dampingFraction: 0.72), value: selected)
    }
}

/// 设备筛选胶囊：在线小绿点 + 设备图标 + 名称
struct DeviceChip: KLView {
    let symbol: String
    let name: String
    /// nil =「全部设备」，不画点
    let online: Bool?
    let selected: Bool
    let action: () -> Void

    var klBody: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let online { Circle().fill(online ? Theme.added : Color.secondary.opacity(0.5)).frame(width: 6, height: 6) }
                Image(systemName: symbol).symbolRenderingMode(.hierarchical)
                Text(name).lineLimit(1)
            }
            .font(.ui(.footnote))
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background { if selected { SelectionGlass(shape: Capsule()) } }
            .pageGlass(in: Capsule())
        }
        .buttonStyle(PressableStyle())
    }
}

/// 历史会话、定时任务：并排两个玻璃按钮
struct EntryPill: KLView {
    let symbol: String
    let title: String
    let action: () -> Void

    var klBody: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.app(size: 19)).symbolRenderingMode(.hierarchical)
                Text(title).font(.ui(.subheadline).weight(.medium)).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.ui(.caption).weight(.semibold)).foregroundStyle(.tertiary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12).padding(.vertical, 11)
            .contentShape(Rectangle())
            .cardGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }
}

/// 项目卡片（玻璃，无头像）：名称、状态、时间；设备 · Agent；路径；Git 小标签、最近提交；功能图标；今天几个会话、7 天花费。
/// 轻点卡片进项目详情，轻点功能图标直接进对应页面
struct ProjectCard: KLView {
    @Environment(\.openRoute) private var open
    @EnvModel private var model
    @State private var enablingGit = false
    let project: ProjectInfo
    let lives: [SessionInfo]
    let cost7: Double
    var source: SourceInfo? = nil

    static func deviceSymbol(_ kind: String?) -> String { kind == "ssh" ? "server.rack" : "desktopcomputer" }

    var klBody: some View {
        let p = project
        let waiting = lives.filter(\.isWaiting).count
        let busy = lives.filter(\.isBusy).count
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                // 卡片整张靠点按手势进详情，读屏（和调试遥控的 tap）从名称进
                Text(p.name).font(.ui(.headline)).foregroundStyle(.primary).lineLimit(1)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { open(.project(p)) }
                Spacer(minLength: 4)
                // 只开着、没在干活的不标（11-29 反馈：做完好几天的还显示「运行中」，像是还在跑）
                if waiting > 0 { stateTag(waiting > 1 ? L("%lld 个待确认", count: waiting) : L("待确认"), hot: true) }   // 整句给翻译，别拼
                else if busy > 0 { stateTag(busy > 1 ? L("%lld 个进行中", count: busy) : L("进行中"), hot: false) }
                Text(Bytes.relative(p.lastActive)).font(.ui(.caption)).foregroundStyle(.tertiary)
            }
            meta.padding(.top, 6)
            Text(Bytes.shortPath(p.cwd)).font(.ui(.caption)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head).padding(.top, 3)
            git
            features
            if !foot.isEmpty {
                Text(foot.joined(separator: " · ")).font(.ui(.caption)).foregroundStyle(.tertiary).padding(.top, 10)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(shape)
        .pageGlass(in: shape)
        .modifier(HeroSource(id: p.id))
        .onTapGesture { open(.project(p)) }
        .accessibilityAddTraits(.isButton)
    }

    private func stateTag(_ text: String, hot: Bool) -> some View {
        HStack(spacing: 5) {
            Circle().frame(width: 6, height: 6)
            Text(text)
        }
        .font(.ui(.caption).weight(.medium))
        .foregroundStyle(hot ? Theme.claude : Color.primary)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(hot ? Theme.claude.opacity(0.12) : Color.primary.opacity(0.06), in: Capsule())
    }

    /// 设备（图标 + 名称，SSH 标出来）· 用到的 Agent（标志 + 名称；不写 ×N，11-29 用户看不懂）
    private var meta: some View {
        let list = agents
        return HStack(spacing: 5) {
            Image(systemName: Self.deviceSymbol(project.kind)).symbolRenderingMode(.hierarchical).accessibilityHidden(true)
            Text(project.sourceName.isEmpty ? L("电脑") : project.sourceName).lineLimit(1)
            if project.kind == "ssh" {
                Text(verbatim: "SSH").font(.ui(.caption2).weight(.medium))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }
            if !list.isEmpty { Text(verbatim: "·").foregroundStyle(.tertiary).accessibilityHidden(true) }
            ForEach(Array(list.prefix(2))) { a in
                HStack(spacing: 3) {
                    AgentGlyph(a.id, size: 13).accessibilityHidden(true)
                    Text(Agents.info(a.id).name).lineLimit(1)
                }
                .layoutPriority(1)
            }
            if list.count > 2 { Text(verbatim: "+\(list.count - 2)").foregroundStyle(.tertiary) }
        }
        .font(.ui(.footnote))
        .foregroundStyle(.secondary)
    }

    /// 开着的会话按 Agent 数；项目有过记录、又没有开着的 Claude Code，补一个 Claude Code（项目历史只扫它的记录）
    private struct AgentCount: Identifiable { let id: String; let count: Int }

    private var agents: [AgentCount] {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for s in lives.sorted(by: { ($0.updatedAt ?? 0) > ($1.updatedAt ?? 0) }) {
            if counts[s.agent] == nil { order.append(s.agent) }
            counts[s.agent, default: 0] += 1
        }
        if project.sessions > 0, counts[Agents.defaultID] == nil { order.append(Agents.defaultID) }
        return order.map { AgentCount(id: $0, count: counts[$0] ?? 0) }
    }

    @ViewBuilder private var git: some View {
        let p = project
        if p.gitTimeout {
            Text(HostPlatform.isMac ? L("Git 状态读取超时 · 可能需要在电脑上允许 Kiteline 访问该文件夹") : L("Git 状态读取超时"))
                .font(.ui(.caption)).foregroundStyle(.orange).padding(.top, 10)
        } else if p.hasGit {
            FlowLayout(spacing: 6) {
                gitChip("arrow.triangle.branch", p.branch ?? L("(无分支)"))
                if p.changed > 0 { gitChip("pencil.line", L("%lld 个改动", count: p.changed), tone: Theme.claude) }
                if p.untracked > 0 { gitChip("doc.badge.plus", L("%lld 个新文件", count: p.untracked)) }
                if p.ahead > 0 { gitChip("icloud.and.arrow.up", L("%lld 个未推送", count: p.ahead), tone: Theme.claude) }
                if p.behind > 0 { gitChip("icloud.and.arrow.down", L("落后 %lld 个", count: p.behind)) }
                if p.changed + p.untracked == 0 { gitChip("checkmark.circle", L("已全部提交"), tone: Theme.added, tinted: false) }
            }
            .padding(.top, 10)
            if let commit = p.lastCommit {
                (Text((p.lastHash ?? "") + "  ").font(.ui(.caption).monospaced()).klFontDesign(nil).foregroundColor(.secondary)
                 + Text(commit).foregroundColor(.secondary))
                    .font(.ui(.caption)).lineLimit(1).padding(.top, 8)
            }
        } else if let title = p.title {
            Text(title).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1).padding(.top, 8)
        }
    }

    /// Git 小标签：要处理的（改动、未推送）品牌色淡底，其余中性灰底
    private func gitChip(_ symbol: String, _ text: String, tone: Color? = nil, tinted: Bool = true) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).imageScale(.small)
            Text(text).lineLimit(1)
        }
        .font(.ui(.caption).monospacedDigit())
        .foregroundStyle(tone ?? Color.secondary)
        .padding(.horizontal, 7).padding(.vertical, 4)
        .background((tone != nil && tinted ? tone! : Color.primary).opacity(tone != nil && tinted ? 0.12 : 0.05),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(text))
    }

    /// 功能图标：能用的才显示。前四个轻点直接进页面；后台运行、VS Code 是状态（亮绿点 = 正在用）
    @ViewBuilder private var features: some View {
        let p = project
        // 和项目详情一样：取最近有动静的会话的目录看改动、文件；没有开着的就用最近一次的记录
        let key = lives.max { ($0.updatedAt ?? 0) < ($1.updatedAt ?? 0) }?.key ?? p.sessionKey
        let git = p.hasGit && !p.gitTimeout
        let hosted = source?.hosted == "on"
        if p.exists || p.open || hosted {
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5).padding(.top, 12)
            // 固定五列（12-05 反馈：只有一两个时别拉满整行，按正常按钮宽度从左排）
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                if p.exists { FeatureTile(symbol: "square.and.pencil", title: L("新建任务")) { open(.newTask(NewTaskSeed(preset: p))) } }
                // 改动、文件、分支进同一个页面的不同页签（11-29 反馈：三个页面结构不一样、页签变来变去）
                if let key, git { FeatureTile(symbol: "doc.text.magnifyingglass", title: L("改动"), badge: p.changed + p.untracked) { open(.code(key: key, start: .scm)) } }
                if let key, p.exists { FeatureTile(symbol: "folder", title: L("文件")) { open(.code(key: key, start: .explorer(""))) } }
                if let key, git { FeatureTile(symbol: "arrow.triangle.branch", title: L("分支")) { open(.code(key: key, start: .branches)) } }
                // 没有 Git：一键建本地仓库（12-05 反馈：否则出问题没法回滚）
                if p.exists, !p.hasGit, !p.gitTimeout, model.hostFeatures.contains("gitEnable") {
                    FeatureTile(symbol: "arrow.triangle.branch", title: enablingGit ? L("启用中…") : L("启用 Git")) {
                        guard !enablingGit else { return }
                        enablingGit = true
                        Task { _ = await model.enableGit(sourceId: p.sourceId, cwd: p.cwd); enablingGit = false }
                    }
                }
                // Claude Code 在哪运行只有一种（11-29 反馈：后台和 VS Code 只能二选一）：电脑设成后台运行就是「后台运行」，否则 VS Code 开着时是「VS Code」
                if hosted { FeatureTile(symbol: "terminal", title: L("后台运行"), lit: true) }
                else if p.open { FeatureTile(symbol: "macwindow", title: "VS Code", lit: true) }
            }
            .padding(.top, 11)
        }
    }

    private var foot: [String] {
        let p = project
        // 今天没有会话时写全「共 N 个会话」（只写「共 N 个」看不出是什么）
        return [p.today > 0 ? L("今天 %@ 个会话", "\(p.today)") : nil,
                p.sessions > 0 ? (p.today > 0 ? L("共 %@ 个", "\(p.sessions)") : L("共 %@ 个会话", "\(p.sessions)")) : nil,
                cost7 > 0 ? L("7 天 %@", "\(Money.cost(cost7))") : nil].compactMap { $0 }
    }
}

/// 项目卡片上的一个功能：具象图标 + 小字；action 为空 = 只是状态（左上角绿点）
struct FeatureTile: KLView {
    let symbol: String
    let title: String
    var badge = 0
    var lit = false
    var action: (() -> Void)? = nil

    var klBody: some View {
        if let action {
            Button(action: action) { face }.buttonStyle(PressableStyle())
        } else {
            face.accessibilityElement(children: .combine)
        }
    }

    private var face: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return VStack(spacing: 3) {
            Image(systemName: symbol).font(.app(size: 19)).symbolRenderingMode(.hierarchical)
                .foregroundStyle(action == nil ? Color.secondary : Color.primary)
                .frame(height: 24)
            Text(title).font(.ui(.caption2)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.05), in: shape)
        .overlay(alignment: .topTrailing) {
            if badge > 0 {
                Text("\(badge)").font(.ui(.caption2).weight(.semibold).monospacedDigit()).foregroundStyle(Theme.claude).padding(.top, 3).padding(.trailing, 6)
            }
        }
        .overlay(alignment: .topLeading) {
            if lit { Circle().fill(Theme.added).frame(width: 5, height: 5).padding(.top, 6).padding(.leading, 7) }
        }
        .contentShape(shape)
    }
}

// MARK: 页面里的小部件

struct StatCard: Hashable {
    enum Tone { case plain, good, bad }
    var value: String
    var label: String
    var sub: String
    var tone: Tone = .plain
}

/// 一格一个数（今日动态、用量顶上那几格）
struct StatGrid: KLView {
    let cards: [StatCard]
    var columns = 3
    var glass = false

    var klBody: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
            ForEach(cards, id: \.self) { card in
                VStack(alignment: .leading, spacing: 3) {
                    Text(card.value).font(.ui(.title2).weight(.bold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundStyle(card.tone == .bad ? Theme.removed : .primary)
                    Text(card.label).font(.ui(.subheadline)).lineLimit(1)
                    Text(card.sub).font(.ui(.caption)).lineLimit(1)
                        .foregroundStyle(card.tone == .bad ? Theme.removed : (card.tone == .good ? Theme.added : .secondary))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .cardSurface(glass: glass, Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }
}

/// 会话列表里的状态小标签：在干活「进行中」、等你「待确认」、开着没干活「空闲」（灰）；关掉的不标。
/// 只开着不等于在跑：11-29 用户看到周五做完的会话还挂着「运行中」
struct SessionStateTag: KLView {
    let activity: String?

    var klBody: some View {
        let (text, color): (String, Color?) = activity == "waiting" ? (L("待确认"), .orange)
            : activity == "busy" ? (L("进行中"), Theme.claude) : (L("空闲"), nil)
        Text(text).font(.ui(.caption2).weight(.medium)).foregroundStyle(color ?? .secondary)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(color == nil ? Color.primary.opacity(0.06) : Theme.tile, in: Capsule())
    }
}

struct Chip: KLView {
    let text: String
    var color: Color? = nil

    var klBody: some View {
        Text(text).font(.ui(.caption))
            .foregroundStyle(color ?? .secondary)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background((color ?? Color.primary).opacity(color == nil ? 0.06 : 0.12), in: Capsule())
    }
}

struct SectionLabel: KLView {
    let text: String
    var klBody: some View {
        Text(text).font(.ui(.footnote).weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 4).padding(.top, 4)
    }
}

struct PageNote: KLView {
    let text: String
    var color: Color? = nil
    var klBody: some View {
        Text(text).font(.ui(.footnote)).foregroundStyle(color ?? .secondary).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }
}

/// 页面已经显示着上次存的数据、后台在取新的：导航栏右边一个小转圈「更新中」，取完消失（11-13：
/// 进页面先给缓存，后台静默更新，更新时在某个位置转个圈）。没有缓存时页面自己照旧在中间转圈
struct UpdatingMark: KLViewModifier {
    let active: Bool

    func klBody(content: Content) -> some View {
        content.toolbar {
            #if os(macOS) && !KL_MODERN
            // 兼容包：macOS 12 的工具栏里不能写 if（buildIf 要 13）：条目常在，转圈按条件出现
            ToolbarItem(placement: .primaryAction) { if active { mark } }
            #else
            if active {
                ToolbarItem(placement: .primaryAction) { mark }
            }
            #endif
        }
    }

    private var mark: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text("更新中").font(.ui(.caption)).foregroundStyle(.secondary)
                .lineLimit(1).fixedSize()   // 11-29 反馈：顶栏挤的时候被折成两行
        }
        .fixedSize()
        .padding(.horizontal, 6)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// 后台更新时导航栏右边显示「更新中」
    func updating(_ active: Bool) -> some View { modifier(UpdatingMark(active: active)) }
}

/// 一组入口（同系统设置的分组卡片）：图标一列对齐、标题、右边的值和「›」，行间细线从文字起
struct EntryRows: KLView {
    struct Entry: Identifiable {
        let symbol: String
        let title: String
        let value: String?
        let action: () -> Void
        var id: String { title }
    }
    let entries: [Entry]

    var klBody: some View {
        VStack(spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                if index > 0 { Divider().padding(.leading, 48) }
                Button(action: entry.action) {
                    HStack(spacing: 12) {
                        Image(systemName: entry.symbol)
                            .font(.app(size: 17))
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                        Text(entry.title).foregroundStyle(.primary)
                        Spacer(minLength: 8)
                        if let value = entry.value { Text(value).foregroundStyle(.secondary).monospacedDigit() }
                        Image(systemName: "chevron.right").font(.ui(.footnote).weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .font(.ui(.body))
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowButtonStyle())
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// 一行「标题 … 值 ›」，可以单独成卡片
struct LinkRow: KLView {
    let title: String
    var value: String? = nil
    var boxed = true

    var klBody: some View {
        HStack {
            Text(title).foregroundStyle(.primary)
            Spacer()
            if let value { Text(value).foregroundStyle(.secondary) }
            Image(systemName: "chevron.right").font(.ui(.footnote).weight(.semibold)).foregroundStyle(.tertiary)
        }
        .font(.ui(.subheadline))
        .padding(.horizontal, 16).padding(.vertical, 13)
        .background(boxed ? Theme.card : Color.clear, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(Rectangle())
    }
}

#if os(iOS) || KL_MODERN
typealias FlowLayout = FlowLayoutImpl
#else
/// 一排排自动换行（标签用）。macOS 12 没有 Layout：排成一行、放不下横着滚（KLFlowFallback）
struct FlowLayout<Content: View>: KLView {
    var spacing: CGFloat = 6
    let content: () -> Content

    init(spacing: CGFloat = 6, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing; self.content = content
    }

    var klBody: some View {
        #if os(macOS) && !KL_MODERN
        if #available(macOS 13, *) {
            FlowLayoutImpl(spacing: spacing) { content() }
        } else {
            KLFlowFallback(spacing: spacing, content: content)
        }
        #elseif os(iOS) || KL_MODERN
        FlowLayoutImpl(spacing: spacing) { content() }
        
        #else
        if #available(macOS 13, iOS 16, *) {
            FlowLayoutImpl(spacing: spacing) { content() }
        } else {
            KLFlowFallback(spacing: spacing, content: content)
        }
        #endif
    }
}
#endif

#if os(iOS) || KL_MODERN
// 主包、iPhone 直接用 AnyLayout（见 Composer.swift），不需要它
#else
/// 能换行就换行、不能就排一行（输入框下那排按钮）：wrap 变了也是同一个视图（AnyLayout），不会重建
struct FlowOrRow<Content: View>: KLView {
    let wrap: Bool
    var spacing: CGFloat = 6
    let content: () -> Content

    init(wrap: Bool, spacing: CGFloat = 6, @ViewBuilder content: @escaping () -> Content) {
        self.wrap = wrap; self.spacing = spacing; self.content = content
    }

    var klBody: some View {
        #if os(macOS) && !KL_MODERN
        if #available(macOS 13, iOS 16, *) {
            AnyLayout(wrap ? AnyLayout(FlowLayoutImpl(spacing: spacing)) : AnyLayout(HStackLayout(spacing: spacing))) { content() }
        } else if wrap {
            KLFlowFallback(spacing: spacing, content: content)
        } else {
            HStack(spacing: spacing) { content() }
        }
        #elseif os(iOS) || KL_MODERN
        AnyLayout(wrap ? AnyLayout(FlowLayoutImpl(spacing: spacing)) : AnyLayout(HStackLayout(spacing: spacing))) { content() }
        #else
        if #available(macOS 13, iOS 16, *) {
            AnyLayout(wrap ? AnyLayout(FlowLayoutImpl(spacing: spacing)) : AnyLayout(HStackLayout(spacing: spacing))) { content() }
        } else if wrap {
            KLFlowFallback(spacing: spacing, content: content)
        } else {
            HStack(spacing: spacing) { content() }
        }
        #endif
    }
}
#endif

@available(macOS 13, iOS 16, *)
struct FlowLayoutImpl: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].items.isEmpty, rows[rows.count - 1].width + spacing + size.width > width {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width += (row.items.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.items.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.items.isEmpty }
    }
}

/// 每天花费的柱状图（记录的 + 估算的叠在一起）。Swift Charts 要 macOS 13：macOS 12 上自己画一排柱子
private struct DailyCostChart: KLView {
    let days: [UsageItem]

    var klBody: some View {
        #if os(macOS) && !KL_MODERN
        if #available(macOS 13, *) { chart } else { bars }
        #elseif os(iOS) || KL_MODERN
        chart
        #else
        if #available(macOS 13, iOS 16, *) { chart } else { bars }
        #endif
    }

    private static func label(_ day: String) -> String { String(day.suffix(5)).replacingOccurrences(of: "-", with: "/") }

    @available(macOS 13, iOS 16, *)
    private var chart: some View {
        Chart {
            ForEach(days, id: \.day) { day in
                BarMark(x: .value("日期", Self.label(day.day)), y: .value("花费", max(0, day.cost - day.estimated)))
                    .foregroundStyle(by: .value("类型", L("记录")))
                BarMark(x: .value("日期", Self.label(day.day)), y: .value("花费", day.estimated))
                    .foregroundStyle(by: .value("类型", L("估算")))
            }
        }
        .chartForegroundStyleScale([L("记录"): Theme.added, L("估算"): Theme.added.opacity(0.4)])
        .chartLegend(.hidden)
        .chartYAxis { AxisMarks { value in AxisValueLabel { if let v = value.as(Double.self) { Text(Money.cost(v)) } } } }
    }

    private var bars: some View {
        let top = max(days.map(\.cost).max() ?? 0, 0.0001)
        return HStack(alignment: .bottom, spacing: 3) {
            ForEach(days, id: \.day) { day in
                VStack(spacing: 4) {
                    GeometryReader { geo in
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            Rectangle().fill(Theme.added.opacity(0.4)).frame(height: geo.size.height * CGFloat(day.estimated / top))
                            Rectangle().fill(Theme.added).frame(height: geo.size.height * CGFloat(max(0, day.cost - day.estimated) / top))
                        }
                    }
                    Text(Self.label(day.day)).font(.ui(.caption2)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
                }
                .help(Money.cost(day.cost))
            }
        }
    }
}


/// 选中块（11-29 反馈：所有页签的选中样式都用液态玻璃，同概览条那块玻璃）：浮起来的一块亮玻璃 + 细亮边 + 淡投影，
/// 不再是主题色淡底细边。概览条、设备胶囊、液态分段（待办 / 收藏、运行环境）共用；配 matchedGeometryEffect 滑过去
struct SelectionGlass<S: InsettableShape>: View {
    let shape: S
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        Group {
            #if os(iOS)
            if #available(iOS 26.0, *), Theme.liquidGlass {
                shape.fill(Theme.claude.opacity(dark ? 0.16 : 0.1))
                    .glassEffect(.regular.tint(Theme.claude.opacity(dark ? 0.2 : 0.14)), in: shape)
            } else {
                shape.fill(Theme.thickFloatFill).overlay(shape.fill(Theme.claude.opacity(dark ? 0.18 : 0.12)))
            }
            #else
            shape.fill(Theme.thickFloatFill).overlay(shape.fill(Theme.claude.opacity(dark ? 0.18 : 0.12)))
            #endif
        }
        // 11-29 反馈：选中色要留着——玻璃上叠淡品牌色底 + 品牌色细边
        .overlay(shape.strokeBorder(Theme.claude.opacity(dark ? 0.45 : 0.35), lineWidth: 0.75))
        .shadow(color: .black.opacity(dark ? 0.35 : 0.1), radius: 6, y: 2)
    }
}
