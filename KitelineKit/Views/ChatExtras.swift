import SwiftUI

/// 对话页上的附加部件（和手机网页版一样）：对话内搜索、离开期间小结、可能卡住了、上下文快满了

// MARK: 对话内搜索

/// 「查找聊天记录」：「全部」按关键词全文搜；其余页签列出这段对话里的图片、文件、视频、音频、链接、网页、回复（电脑上分好类，/api/finds），
/// 搜索框在这些页签里按名字、路径、网址、正文筛。轻点哪一条都跳回对话里那条消息
struct ChatSearchSheet: KLView {
    @EnvModel private var model
    @PanelDismiss private var dismiss
    @Environment(\.openURL) private var openURL
    let key: String
    let jump: (String) -> Void
    @State private var query = ""
    @State private var tab: FindTab = .all
    @State private var hits: [Hit]?
    @State private var truncated = false
    @State private var error: String?
    @State private var finds: [String: [Find]]?
    @State private var counts: [String: Int] = [:]
    @State private var findsError: String?

    struct Hit: Identifiable, Hashable {
        var id: String
        var t: String
        var snippet: String
        var ts: Double?
    }

    enum FindTab: String, CaseIterable, Identifiable {
        case all, image, file, video, audio, link, html, reply
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return L("全部")
            case .image: return L("图片")
            case .file: return L("文件")
            case .video: return L("视频")
            case .audio: return L("音频")
            case .link: return L("链接")
            case .html: return L("网页")
            case .reply: return L("回复")
            }
        }
    }

    /// 一条分好类的（/api/finds 的一项）：item 是所在消息，ref = 对话里的图 / 网页，path = 提到的电脑文件，url = 链接
    struct Find: Identifiable, Hashable {
        var id: String
        var item: String
        var ts: Double?
        var t: String
        var ref: String?
        var path: String?
        var url: String?
        var name: String?
        var title: String?
        var text: String

        init?(_ json: [String: Any], kind: String) {
            guard let item = json["id"] as? String else { return nil }
            self.item = item
            ts = (json["ts"] as? NSNumber)?.doubleValue
            t = json["t"] as? String ?? ""
            ref = json["ref"] as? String
            path = json["path"] as? String
            url = json["url"] as? String
            name = json["name"] as? String
            title = json["title"] as? String
            text = json["text"] as? String ?? ""
            id = kind + "|" + (ref ?? path ?? url ?? item)
        }

        func matches(_ q: String) -> Bool {
            guard !q.isEmpty else { return true }
            return [name, path, url, title, text].contains { $0?.localizedCaseInsensitiveContains(q) == true }
        }
    }

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }
    @State private var folder: FolderTarget?

    /// 自检切页签（Mac 自检步骤 findtab:<页签>）
    static let tabRequest = Notification.Name("kiteline.findTab")

    var klBody: some View {
        KLNavigationStack {
            content
                .safeAreaInset(edge: .top, spacing: 0) { tabBar }
                .panelSearch($query, prompt: tab == .all ? L("你的消息与 %@ 的回复", "\(speaker)") : L("按名称、路径、网址或内容筛选"), alwaysShown: true, focus: true)
                .onSubmit(of: [.search, .text]) { if tab == .all { Task { await search() } } }
                .navigationTitle("查找聊天记录")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .doneButton { dismiss() }
                .task(id: query) {
                    guard tab == .all else { return }
                    guard !trimmed.isEmpty else { hits = nil; return }
                    try? await Task.sleep(milliseconds: 450)
                    guard !Task.isCancelled else { return }
                    await search()
                }
                .task { await loadFinds() }
                .onReceive(NotificationCenter.default.publisher(for: Self.tabRequest)) { note in
                    // 页签名；q=关键词 = 在搜索框里输入；go=n = 点当前页签第 n 条（跳回对话）
                    guard let raw = note.object as? String else { return }
                    if let next = FindTab(rawValue: raw) { tab = next }
                    else if raw.hasPrefix("q=") { query = String(raw.dropFirst(2)) }
                    else if raw.hasPrefix("go="), let n = Int(raw.dropFirst(3)) {
                        let shown = (finds?[tab.rawValue] ?? []).filter { $0.matches(trimmed) }
                        let ids = tab == .all ? (hits ?? []).map(\.id) : shown.map(\.item)
                        if ids.indices.contains(n - 1) { dismiss(); jump(ids[n - 1]) }
                    }
                }
                .klOnChange(of: tab) { _, now in
                    if now == .all, !trimmed.isEmpty, hits == nil { Task { await search() } }
                }
        }
        .sheetPanel(item: $folder) { FileFolderSheet(target: $0) }
        #if os(macOS)
        .panelFrame(width: 600, height: 620)
        #else
        .klPresentationDetents([.medium, .large])
        #endif
    }

    private var speaker: String { model.session(key)?.speaker ?? "Claude" }

    // MARK: 页签

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(FindTab.allCases) { item in
                    let selected = item == tab
                    Button { tab = item } label: {
                        HStack(spacing: 4) {
                            Text(item.title)
                            if item != .all, let n = counts[item.rawValue], n > 0 {
                                Text(verbatim: n > 999 ? "999+" : "\(n)").foregroundStyle(selected ? Theme.claude.opacity(0.8) : Color.secondary)
                            }
                        }
                        .font(.ui(.footnote).weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Theme.claude : Color.primary)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(selected ? Theme.claude.opacity(0.1) : Color.primary.opacity(0.05), in: Capsule())
                        .overlay(Capsule().stroke(selected ? Theme.claude.opacity(0.35) : Color.clear, lineWidth: 0.5))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.steady(.plain))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
        .background(Theme.barFill)
    }

    // MARK: 内容

    @ViewBuilder private var content: some View {
        if tab == .all {
            keywordList
        } else if let finds {
            let shown = (finds[tab.rawValue] ?? []).filter { $0.matches(trimmed) }
            if shown.isEmpty {
                List { Text(empty).foregroundStyle(.secondary) }
            } else if tab == .image {
                imageGrid(shown)
            } else {
                List {
                    Section {
                        ForEach(shown) { find in row(find) }
                    } header: {
                        Text(header(shown.count)).textCase(nil).font(.sectionHeader)
                    }
                }
            }
        } else if let findsError {
            List { Text(findsError).foregroundStyle(.secondary) }
        } else {
            VStack { ProgressView() }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var empty: String {
        if !trimmed.isEmpty { return L("没有符合「%@」的%@", trimmed, tab.title) }
        return L("此对话中还没有%@", tab.title)
    }

    private func header(_ shown: Int) -> String {
        let total = counts[tab.rawValue] ?? shown
        let base = trimmed.isEmpty ? L("共 %@ 项", "\(total)") : L("找到 %@ 项", "\(shown)")
        return base + (total > (finds?[tab.rawValue]?.count ?? 0) ? L("（仅列出最近的部分）") : "")
    }

    private var keywordList: some View {
        List {
            if let hits {
                Section {
                    ForEach(hits) { hit in
                        Button {
                            go(hit.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                who(hit.t, hit.ts)
                                highlighted(hit.snippet).font(.ui(.subheadline)).foregroundStyle(.primary).lineLimit(4)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.steady(.plain))
                    }
                } header: {
                    Text(hits.isEmpty ? L("此对话中未找到「%@」", "\(query)") : L("找到 %@ 处", "\(hits.count)") + (truncated ? L("（仅列出部分）") : "")).textCase(nil).font(.sectionHeader)
                }
            } else if let error {
                Text(error).foregroundStyle(.secondary)
            } else {
                Text("输入关键词搜索这段对话，或选上方的分类查看图片、文件、链接等").font(.ui(.footnote)).foregroundStyle(.secondary)
            }
        }
    }

    private func who(_ t: String, _ ts: Double?) -> some View {
        HStack {
            Text(t == "user" ? (model.me?.name ?? L("我")) : speaker).font(.ui(.caption).weight(.semibold))
                .foregroundStyle(t == "user" ? Theme.wechatGreen : Theme.claude)
            Spacer()
            Text(ts.map(Format.messageTime) ?? "").font(.ui(.caption2)).foregroundStyle(.tertiary)
        }
    }

    private func go(_ item: String) {
        guard TouchTravel.isTap else { return }
        dismiss()
        jump(item)
    }

    @ViewBuilder private func row(_ find: Find) -> some View {
        Button { go(find.item) } label: {
            if tab == .reply {
                VStack(alignment: .leading, spacing: 4) {
                    who(find.t, find.ts)
                    highlighted(find.text).font(.ui(.subheadline)).foregroundStyle(.primary).lineLimit(4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            } else {
                HStack(alignment: .top, spacing: 10) {
                    FindIcon(key: key, find: find, tab: tab)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(primary(find)).font(.ui(.subheadline).weight(.medium)).foregroundStyle(.primary).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 6)
                            Text(find.ts.map(Format.messageTime) ?? "").font(.ui(.caption2)).foregroundStyle(.tertiary)
                        }
                        if let second = secondary(find) {
                            Text(second).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        if !find.text.isEmpty {
                            highlighted(find.text).font(.ui(.caption)).foregroundStyle(.tertiary).lineLimit(2)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.steady(.plain))
        .contextMenu { menu(find) }
    }

    private func primary(_ find: Find) -> String {
        if let url = find.url { return URL(string: url)?.host ?? url }
        if find.ref != nil, tab == .html { return find.title?.isEmpty == false ? find.title! : (find.name ?? L("网页")) }
        return find.path.map(FileLink.displayName) ?? find.name ?? ""
    }

    private func secondary(_ find: Find) -> String? {
        if let url = find.url { return url }
        if let path = find.path { return path }
        if tab == .html, find.ref != nil { return L("%@ 发来的网页", speaker) }
        return nil
    }

    @ViewBuilder private func menu(_ find: Find) -> some View {
        Button { go(find.item) } label: { Label(L("定位到聊天位置"), systemImage: "text.bubble") }
        if let path = find.path {
            Button { dismiss(); FileOpener.shared.open(model, key: key, path: path) } label: { Label(L("打开预览"), systemImage: "eye") }
            if model.hostFeatures.contains("folder") || FileCardActions.isLocal(model, key) {
                Button {
                    FileCardActions.revealFolder(model, key: key, ref: path, info: FileCardStore.shared.info(key, path)) { folder = $0 }
                } label: { Label(L("打开所在文件夹"), systemImage: "folder") }
            }
            Button { Clipboard.copy(path) } label: { Label(L("拷贝路径"), systemImage: "doc.on.doc") }
        }
        if let url = find.url, let link = URL(string: url) {
            Button { openURL(link) } label: { Label(L("打开链接"), systemImage: "safari") }
            Button { Clipboard.copy(url) } label: { Label(L("拷贝链接"), systemImage: "doc.on.doc") }
        }
        if tab == .reply {
            Button { Clipboard.copy(find.text) } label: { Label(L("拷贝"), systemImage: "doc.on.doc") }
        }
    }

    private func imageGrid(_ shown: [Find]) -> some View {
        // 组头放在滚动区外面：Mac 上滚动区顶上那段会被页签栏盖住
        VStack(spacing: 0) {
            Text(header(shown.count)).font(.sectionHeader).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 8)
            ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96, maximum: 160), spacing: 3)], spacing: 3) {
                ForEach(shown) { find in
                    Button { go(find.item) } label: {
                        Color.primary.opacity(0.05)
                            .aspectRatio(1, contentMode: .fit)
                            .overlay { FindImage(key: key, find: find) }
                            .clipped()
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.steady(.plain))
                    .contextMenu { menu(find) }
                }
            }
            .padding(.horizontal, 3).padding(.bottom, 12)
            }
        }
    }

    private func highlighted(_ text: String) -> Text {
        let q = trimmed
        guard !q.isEmpty, let range = text.range(of: q, options: .caseInsensitive) else { return Text(text) }
        return Text(String(text[..<range.lowerBound])) + Text(String(text[range])).foregroundColor(Theme.claude).bold() + Text(String(text[range.upperBound...]))
    }

    // MARK: 取数据

    private func loadFinds() async {
        guard finds == nil else { return }
        do {
            let reply = try await model.api.get("/api/finds", ["key": key])
            var parsed: [String: [Find]] = [:]
            for (kind, raw) in reply["kinds"] as? [String: Any] ?? [:] {
                parsed[kind] = (raw as? [[String: Any]] ?? []).compactMap { Find($0, kind: kind) }
            }
            counts = (reply["counts"] as? [String: Any] ?? [:]).compactMapValues { ($0 as? NSNumber)?.intValue }
            finds = parsed
            findsError = nil
        } catch {
            findsError = error.localizedDescription
        }
    }

    private func search() async {
        let q = trimmed
        guard !q.isEmpty else { return }
        do {
            let reply = try await model.api.get("/api/search", ["key": key, "q": q])
            guard q == trimmed else { return }
            let first = (reply["results"] as? [[String: Any]])?.first
            let raw = first?["hits"] as? [[String: Any]] ?? []
            // 新的在前
            hits = raw.reversed().compactMap { h in
                guard let id = h["id"] as? String else { return nil }
                return Hit(id: id, t: h["t"] as? String ?? "", snippet: h["snippet"] as? String ?? "", ts: h["ts"] as? Double)
            }
            truncated = reply["truncated"] as? Bool ?? false
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// 查找结果左边的小图：视频、图片文件用电脑上做的预览图，其余按文件类型画图标
private struct FindIcon: KLView {
    @EnvModel private var model
    let key: String
    let find: ChatSearchSheet.Find
    let tab: ChatSearchSheet.FindTab

    var klBody: some View {
        let path = find.path
        let thumb = path.flatMap { FileCardStore.shared.thumb(key, $0) }
        ZStack {
            if let thumb {
                Image(platform: thumb).resizable().scaledToFill()
            } else {
                Image(systemName: symbol).font(.system(size: 16)).foregroundStyle(Theme.claude)
            }
        }
        .frame(width: 40, height: 40)
        .background(Theme.claude.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.primary.opacity(thumb == nil ? 0 : 0.12), lineWidth: 0.5))
        .overlay(alignment: .bottomTrailing) {
            if tab == .video, thumb != nil {
                Image(systemName: "play.fill").font(.system(size: 9)).foregroundStyle(.white).padding(3)
            }
        }
        .task(id: path) {
            guard let path, tab == .video || tab == .image else { return }
            await FileCardStore.shared.loadThumb(model, key: key, ref: path, size: 160)
        }
    }

    private var symbol: String {
        switch tab {
        case .link: return "link"
        case .html: return find.ref != nil ? "chart.bar.doc.horizontal" : "globe"
        default: return find.path.map { FileKind.of($0).symbol } ?? "doc"
        }
    }
}

/// 图片页签的一格：对话里的图按方形缩略图取，提到的电脑上的图片文件取预览图
private struct FindImage: KLView {
    @EnvModel private var model
    let key: String
    let find: ChatSearchSheet.Find

    var klBody: some View {
        if let ref = find.ref {
            RemoteImage(path: "/api/media", query: ["key": key, "ref": ref], variant: .square)
        } else if let path = find.path {
            ZStack {
                if let thumb = FileCardStore.shared.thumb(key, path) {
                    Image(platform: thumb).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").font(.system(size: 20)).foregroundStyle(.tertiary)
                }
            }
            .task(id: path) { await FileCardStore.shared.loadThumb(model, key: key, ref: path, size: 320) }
        }
    }
}

// MARK: 离开期间小结

/// 「离开 2 小时 · Claude 回复 5 次 · 改了 3 个文件 · 测试 2 次（1 次失败）↑」，点了跳到「以下是新消息」
extension View {
    /// 浮在对话上面的小条（离开后的回顾、「新消息 ↓」）：厚一点的磨砂 + 细边 + 淡阴影。
    /// 原来是 regularMaterial，下面的橙色头像、卡片会透上来，左端像染了一块橙色
    func floatingPill() -> some View {
        background(Theme.thickFloatFill, in: Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.1), radius: 6, y: 2)
    }
}

struct CatchupPill: KLView {
    let chat: ChatStore
    let since: Double
    /// 对话里怎么称呼这个 agent（Claude、Codex……）
    var speaker = "Claude"
    /// 浮几秒自己收起：右边一圈倒计时转完就调这个
    let expire: () -> Void
    let tap: () -> Void
    /// 什么时候出来的：倒计时圈按过去了多久直接画
    @State private var shownAt = Date()

    static let lifetime: Double = 8

    private static let testCommand = try? NSRegularExpression(pattern: #"\b(pytest|jest|vitest|mocha|go test|cargo test|npm (run )?test|pnpm (run )?test|yarn test|rspec|phpunit|unittest|run-integration|xcodebuild test|swift test)\b"#)

    var klBody: some View {
        let s = stats
        if s.replies + s.tools + s.images + s.errors > 0 {
            Button(action: tap) {
                HStack(spacing: 8) {
                    Text("离开 \(away)").font(.ui(.caption).weight(.semibold)).foregroundStyle(Theme.claude)
                    Text(describe(s)).font(.ui(.caption)).foregroundStyle(.primary).lineLimit(1)
                    Spacer(minLength: 0)
                    // 倒计时圈：转完这条就收起；点一下跳到离开后的第一条
                    ZStack {
                        Circle().stroke(Color.primary.opacity(0.12), lineWidth: 2)
                        // 圈按过去了多久每帧直接画，不靠动画：原来 withAnimation(8 秒) 一开，同一时刻别的变化也跟着走 8 秒——
                        // 转横屏时整条重新排版，文字、底、圈各自慢慢飘到新位置（10-27 在 iPhone 上看到）
                        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                            Circle().trim(from: 0, to: max(0, 1 - context.date.timeIntervalSince(shownAt) / Self.lifetime))
                                .stroke(Theme.claude, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        Image(systemName: "arrow.up").font(.app(size: 9, weight: .bold)).foregroundStyle(.secondary)
                    }
                    .frame(width: 20, height: 20)
                }
                .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 6)
                .floatingPill()
            }
            .buttonStyle(.steady(.plain))
            .padding([.horizontal, .top], 12)   // 离标题栏和左右一样远
            .onAppear { shownAt = Date() }
            .task {
                try? await Task.sleep(seconds: Self.lifetime)
                if !Task.isCancelled { expire() }
            }
        }
    }

    private var away: String {
        let minutes = Int((Date().timeIntervalSince1970 * 1000 - since) / 60000)
        if minutes < 60 { return L("%lld 分钟", count: minutes) }
        if minutes < 48 * 60 { return L("%@ 小时", "\(Int((Double(minutes) / 60).rounded()))") }
        return L("%@ 天", "\(Int((Double(minutes) / 1440).rounded()))")
    }

    private struct Stats { var replies = 0, tools = 0, tests = 0, failed = 0, images = 0, errors = 0; var files = Set<String>() }

    private var stats: Stats {
        var s = Stats()
        for item in chat.items.values where (item.ts ?? 0) > since {
            switch item.t {
            case "text": s.replies += 1
            case "agent_image": s.images += 1
            case "event" where item.level == "error": s.errors += 1
            case "tool":
                s.tools += 1
                let input = item.input
                if ["Edit", "MultiEdit", "Write", "NotebookEdit"].contains(item.name ?? ""), let path = input?["file_path"]?.string ?? input?["notebook_path"]?.string {
                    s.files.insert(path)
                }
                if item.name == "Bash", let command = input?["command"]?.string,
                   Self.testCommand?.firstMatch(in: command, range: NSRange(location: 0, length: (command as NSString).length)) != nil {
                    s.tests += 1
                    if let toolId = item.toolId, chat.results[toolId]?.isError == true { s.failed += 1 }
                }
            default: break
            }
        }
        return s
    }

    private func describe(_ s: Stats) -> String {
        var bits: [String] = []
        if s.replies > 0 { bits.append(L("回复 %@ 次", "\(s.replies)")) }
        if !s.files.isEmpty { bits.append(L("修改 %@ 个文件", "\(s.files.count)")) }
        if s.tests > 0 { bits.append(L("测试 %@ 次", "\(s.tests)") + (s.failed > 0 ? L("（%@ 次失败）", "\(s.failed)") : "")) }
        if s.images > 0 { bits.append(L("%lld 张图", count: s.images)) }
        if s.errors > 0 { bits.append(L("出错 %@ 次", "\(s.errors)")) }
        if s.files.isEmpty, s.tests == 0, s.tools > 0 { bits.append(L("调用工具 %@ 次", "\(s.tools)")) }
        return speaker + " " + bits.joined(separator: " · ")
    }
}

extension SessionInfo {
    /// 正在干活却 20 分钟以上没动静：可能卡在不会自己结束的命令上（npm run dev、watch 模式的测试……）
    var stuckMinutes: Int? {
        guard isBusy, let updatedAt else { return nil }
        let minutes = Int((Date().timeIntervalSince1970 * 1000 - updatedAt) / 60000)
        return minutes >= 20 ? minutes : nil
    }
}
