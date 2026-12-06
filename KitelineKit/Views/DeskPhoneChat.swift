import SwiftUI

#if os(iOS)
/// iPhone 上的工单对话（12-03 反馈：「手机上工单的对话，交互，样式和会话做成一样的」）：
/// 消息用会话页的 MessageRow + Bubble（同样的头像、气泡、尖角、长按菜单、复制 / 翻译角标，隔 5 分钟才在中间显示一次时间），
/// 输入栏就是会话页的 Composer（语音 / 键盘切换、按住说话、「+」面板里相册 / 拍摄 / 文件 / 常用语，有字时绿色「发送」）。
/// 提问人在左，客服（AI）和以客服身份插话的同事在右；内部核实、建单这类居中显示（同 DeskMessage）。iPad、电脑仍是三栏的工单界面
struct DeskPhoneChat: KLView {
    @EnvModel private var model
    let conv: DeskConv
    @State private var voice = VoiceSession()
    @State private var homeBottom: CGFloat = 0
    @State private var chatWidth: CGFloat = 0

    private var target: ComposeDesk { ComposeDesk(conv: conv.id) }

    var klBody: some View {
        VStack(spacing: 0) {
            DeskPhoneMessages(conv: conv)
                .environment(\.chatWidth, chatWidth)
            if voice.converting { ConvertingHint() }
            Composer(key: target.key, session: nil, chat: model.chat(target.key), voice: voice, desk: target)
        }
        .background(Theme.chatBackground)
        .klOnGeometryChange(for: CGFloat.self) { $0.size.width } action: { chatWidth = $0 }
        .klOnGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { homeBottom = $0 }
        .environment(\.homeBottom, homeBottom)
        .overlay { if voice.active { VoiceOverlay(voice: voice) } }
    }
}

/// 消息列表：同会话页一行一条（MessageRow），同一边连着说的只有第一条带头像和尖角
struct DeskPhoneMessages: KLView {
    @EnvModel private var model
    let conv: DeskConv

    enum Row: Identifiable {
        case time(id: String, text: String)
        case message(DeskItem, first: Bool)
        case center(DeskItem)
        case sending(Int, String, first: Bool)
        case uploading(Int, String, first: Bool)
        case typing(first: Bool)

        var id: String {
            switch self {
            case .time(let id, _): return "t-" + id
            case .message(let item, _), .center(let item): return item.id
            case .sending(let index, _, _): return "s-\(index)"
            case .uploading(let index, _, _): return "u-\(index)"
            case .typing: return "typing"
            }
        }
    }

    /// 排成行：隔 5 分钟插一行时间；「谁在说」换了（提问人 / 客服 / 哪位同事插话）才带头像
    static func rows(items: [DeskItem], sending: [String], uploading: [String], typing: Bool, me: String) -> [Row] {
        var rows: [Row] = []
        var prevTs: Double?
        var prev = ""
        for item in items {
            if item.ts > 0, prevTs == nil || item.ts - prevTs! > 5 * 60 * 1000 {
                rows.append(.time(id: item.id, text: Format.separator(item.ts)))
                prev = ""
            }
            if item.ts > 0 { prevTs = item.ts }
            switch item.role {
            case "user", "ai", "team":
                let who = item.role == "team" ? "team:" + item.by : item.role
                rows.append(.message(item, first: who != prev))
                prev = who
            default:
                rows.append(.center(item))
                prev = ""
            }
        }
        let mine = "team:" + me
        for (index, text) in sending.enumerated() {
            rows.append(.sending(index, text, first: prev != mine))
            prev = mine
        }
        for (index, name) in uploading.enumerated() {
            rows.append(.uploading(index, name, first: prev != mine))
            prev = mine
        }
        if typing { rows.append(.typing(first: prev != "ai")) }
        return rows
    }

    var klBody: some View {
        let items = model.desk.items[conv.id] ?? []
        let sending = model.desk.sending[conv.id] ?? []
        let uploading = model.desk.uploading[conv.id] ?? []
        let typing = conv.busy || !conv.working.isEmpty
        let rows = Self.rows(items: items, sending: sending, uploading: uploading, typing: typing, me: model.me?.name ?? "")
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        view(row).id(row.id)
                    }
                    Color.clear.frame(height: 12).id("end")
                }
            }
            .klDefaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .klOnChange(of: rows.count) { _, _ in
                withAnimation(.klSnappy) { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    @ViewBuilder private func view(_ row: Row) -> some View {
        switch row {
        case .time(_, let text):
            // 同会话页：时间居中、浅灰小字
            Text(text).font(.app(size: 12)).foregroundStyle(.secondary).padding(.top, 16).frame(maxWidth: .infinity)
        case .message(let item, let first):
            message(item, first: first)
        case .center(let item):
            DeskMessage(conv: conv, item: item).padding(.horizontal, 12).padding(.vertical, 10)
        case .sending(_, let text, let first):
            MessageRow(side: .me, first: first, face: teamFace(model.me?.name ?? "")) {
                Bubble(mine: true) { Text(text).fixedSize(horizontal: false, vertical: true) }.opacity(0.7)
                Text("发送中").font(.ui(.caption2)).foregroundStyle(.secondary)
            }
        case .uploading(_, let name, let first):
            MessageRow(side: .me, first: first, face: teamFace(model.me?.name ?? "")) {
                Bubble(mine: true) { FileChip(name: name, mine: true) }.opacity(0.7)
                Text("发送中").font(.ui(.caption2)).foregroundStyle(.secondary)
            }
        case .typing(let first):
            MessageRow(side: .me, first: first, face: Self.aiFace) {
                // 客服在做什么（同提问人那边看到的那一句），虚线气泡 + 跳动的点
                HStack(spacing: 7) {
                    Text(conv.working.isEmpty ? L("客服回复中") : DeskStyle.workingText(conv.working)).lineLimit(1)
                    DeskTyping()
                }
                .font(.ui(.subheadline)).foregroundStyle(.secondary)
                .padding(.horizontal, ChatType.padH).padding(.vertical, ChatType.padV)
                .overlay(RoundedRectangle(cornerRadius: ChatType.radius, style: .continuous)
                    .strokeBorder(DeskStyle.hair2, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            }
        }
    }

    @ViewBuilder private func message(_ item: DeskItem, first: Bool) -> some View {
        let mine = item.role != "user"
        let translator = Translator.shared
        let display = translator.shown(item.id) ?? item.text
        let translate: (text: String, id: String)? = item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : (item.text, item.id)
        let face = item.role == "user" ? AnyView(Avatar(text: conv.initial, size: 40)) : item.role == "ai" ? Self.aiFace : teamFace(item.by)
        MessageRow(side: mine ? .me : .bot, first: first, translate: translate, face: face) {
            if let note = label(item, first: first) {
                Text(note).font(.ui(.caption2)).foregroundStyle(item.failed ? Theme.removed : Color.secondary).lineLimit(1)
            }
            if !display.isEmpty {
                Bubble(mine: mine, text: display, actions: [translator.menuAction(id: item.id, text: item.text)].compactMap { $0 }, selectable: true) {
                    RichText(text: RichBuilder.plain(display, tone: mine ? .mine : .primary), fill: false)
                }
                .translateHost(item.id, text: item.text)
            }
            if item.hasMedia { DeskMedia(conv: conv.id, item: item, mine: mine) }
            if item.blocked { blocked(item) }
            if item.failed && mine && !item.blocked { DeskResendButton(conv: conv.id, item: item) }
        }
    }

    /// 气泡上面一行小字：同事插话（对方看到的是客服；连着几条只在头一条写）、欢迎语 / 休息时间 / 完成告知、没发出去；平常的客服回复不加
    private func label(_ item: DeskItem, first: Bool) -> String? {
        var parts: [String] = []
        if item.role == "team", first { parts.append(item.by.isEmpty ? L("插话 · 对方看到的是客服") : L("%@插话 · 对方看到的是客服", item.by)) }
        if item.welcome { parts.append(L("欢迎语")) }
        if item.rest { parts.append(L("休息时间")) }
        if item.notice { parts.append(L("完成告知")) }
        if item.failed { parts.append(L("没发出去")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// 被安全检查拦下：只给团队看原来想发的
    private func blocked(_ item: DeskItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("回复被拦下，已改发兜底话术").font(.ui(.footnote)).foregroundStyle(DeskStyle.brand)
            if !item.reason.isEmpty { Text(L(item.reason)).font(.ui(.caption)).foregroundStyle(.secondary) }
            if !item.original.isEmpty {
                Text(L("原回复（仅团队可见）：%@", item.original)).font(.ui(.caption)).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .padding(.horizontal, ChatType.padH).padding(.vertical, ChatType.padV)
        .background(DeskStyle.brand.opacity(0.06), in: RoundedRectangle(cornerRadius: ChatType.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChatType.radius, style: .continuous).strokeBorder(DeskStyle.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }

    /// 客服（AI）的头像：同会话页助手头像的样子（主题色方块里白字）
    static var aiFace: AnyView {
        AnyView(RoundedRectangle(cornerRadius: 40 * avatarCorner, style: .continuous).fill(Theme.claude)
            .overlay(Text("AI").font(.appFixed(size: 14, weight: .bold)).foregroundStyle(.white))
            .frame(width: 40, height: 40))
    }

    /// 插话同事的头像：名字首字（同会话页没设头像时我的头像）
    private func teamFace(_ name: String) -> AnyView {
        AnyView(Avatar(text: Format.initials(name.isEmpty ? L("我") : name), size: 40))
    }
}

#endif

/// 输入栏发到工单对话（以客服身份发给提问人）：iPhone 的 Composer、Mac 的 MacComposer 都用（12-06 Mac 工单窗口改用会话页输入栏）
struct ComposeDesk {
    let conv: String
    /// 草稿、附图、「+」面板开没开记在这个 key 上（同会话按会话 key 记）
    var key: String { "desk:" + conv }
}

extension AppModel {
    /// 输入栏里点了发送（文字、常用语、语音转好的字、图片、文件）：以客服身份发给提问人；文字没发出去放回输入框
    func send(_ target: ComposeDesk, text: String, images: [(name: String, data: Data, preview: Data)] = [], files: [(name: String, data: Data)] = []) {
        let by = me?.name ?? ""
        for image in images {
            desk.sendFile(target.conv, name: image.name, data: image.data, api: api, by: by) { [weak self] error in if let error { self?.flash(error) } }
        }
        for file in files {
            desk.sendFile(target.conv, name: file.name, data: file.data, api: api, by: by) { [weak self] error in if let error { self?.flash(error) } }
        }
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        desk.say(target.conv, words, api: api, by: by) { [weak self] error in
            guard let self, let error else { return }
            flash(error)
            if (drafts[target.key] ?? "").isEmpty { setDraft(target.key, words) }
        }
    }
}
