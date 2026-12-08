import SwiftUI

// 会话之间的消息的几样界面（数据见 Model/Peers.swift）：
// - PeerCard：对话里「→ 发给某会话」「← 来自某会话」的卡片，轻点卡头跳到对方会话
// - PeerSettingsSection：设置里的开关（iPhone；Mac 的设置页自己放同样两个开关，存的键一样）
// 会话列表上的纸鸢传信、风筝线、收信闪圈 12-08 已去掉（用户：保证列表流畅；每行滚动时都要报头像位置）

// MARK: - 对话里的卡片

struct PeerCard: KLView {
    @EnvModel private var model
    @Environment(\.openRoute) private var open
    let key: String
    let item: ChatItem
    @State private var expanded = false

    private var peer: PeerInfo { item.peer ?? PeerInfo() }
    private var outgoing: Bool { peer.dir != "in" }
    private var otherKey: String? { model.peerKey(peer.session, near: key) }

    /// 信纸的底色：比普通气泡暖一点、浅一点，一眼看出是一封信
    static let paper = Theme.dynamic(light: 0xFBF8F2, dark: 0x262422)

    var klBody: some View {
        let other = model.peerTitle(otherKey, fallback: peer.name)
        let me = model.sessionTitles[key] ?? L("本会话")
        // 这封信（往来）的 id：发出的那张、收到的那张一样，分屏里两张都看得见时用绳子连起来
        let ropeId = outgoing ? model.peers.link(tool: item.toolId, msgId: model.chat(key).results[item.toolId ?? ""]?.msgId)?.id : peer.msgId
        // 一封信：抬头「致 / 来自 某会话」，右上角盖纸鸢邮戳（寄出时间）；主题、正文；发出的落款是本会话
        VStack(alignment: .leading, spacing: ChatType.px(8)) {
            HStack(alignment: .top, spacing: 8) {
                Button {
                    if let otherKey { open(.chat(otherKey)) }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(outgoing ? L("致") : L("来自")).foregroundStyle(.secondary)
                        Text(other).fontWeight(.semibold).lineLimit(1)
                        if otherKey != nil { Image(systemName: "chevron.right").font(.ui(.caption2)).foregroundStyle(.tertiary) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(otherKey == nil)
                .accessibilityLabel(outgoing ? L("发给 %@", other) : L("来自 %@", other))
                Spacer(minLength: 4)
                PeerPostmark(time: item.ts)
            }
            // 信纸上的一道折痕
            Line().stroke(Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))
                .frame(height: 0.6)
            if let subject = subject, !subject.isEmpty {
                Text(subject).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
            }
            Text(bodyText)
                .lineLimit(expanded ? nil : 5)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if outgoing {
                Text(verbatim: "—— " + me).font(.ui(.footnote)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing).lineLimit(1)
            }
            HStack(spacing: 10) {
                status
                Spacer(minLength: 0)
                if canExpand {
                    Button(expanded ? L("收起") : L("展开全文")) { withAnimation(.klSnappy) { expanded.toggle() } }
                        .buttonStyle(.plain).foregroundStyle(Theme.claude)
                }
            }
            .font(.ui(.caption))
        }
        .padding(.horizontal, ChatType.padH + ChatType.px(2))
        .padding(.vertical, ChatType.padV + ChatType.px(4))
        .frame(maxWidth: ChatType.px(380), alignment: .leading)
        .background(Self.paper, in: RoundedRectangle(cornerRadius: ChatType.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChatType.radius, style: .continuous).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.7).allowsHitTesting(false))
        .peerRopeEnd(ropeId, outgoing: outgoing, peer: otherKey)
    }

    /// 主题：发出的用 SendMessage 的摘要；收到的从往来里找（发信那边写的摘要）
    private var subject: String? {
        if outgoing { return peer.summary }
        return peer.msgId.flatMap { model.peers.links[$0]?.summary }
    }

    /// 发出的全文在工具调用的 input.message；收到的全文在 peer.body
    private var fullText: String {
        outgoing ? (item.input?["message"]?.string ?? peer.text ?? "") : (peer.body ?? peer.text ?? item.text ?? "")
    }
    private var bodyText: String { fullText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canExpand: Bool { bodyText.count > 170 || bodyText.filter { $0 == "\n" }.count > 4 }

    /// 发出的：已发出 → 对方已读 → 已回复；没送到标红。收到的：回过没有
    @ViewBuilder private var status: some View {
        if outgoing {
            let result = model.chat(key).results[item.toolId ?? ""]
            let link = model.peers.link(tool: item.toolId, msgId: result?.msgId)
            if result?.isError == true || link?.ok == false {
                Label("未送达", systemImage: "exclamationmark.circle").foregroundStyle(Theme.removed)
            } else if let link, model.peers.reply(to: link) != nil {
                Label("对方已回复", systemImage: "arrowshape.turn.up.left").foregroundStyle(.secondary)
            } else if link?.readAt != nil {
                Label("对方已读", systemImage: "envelope.open").foregroundStyle(.secondary)
            } else if result != nil || link != nil {
                Label("已送达，等待对方处理", systemImage: "envelope").foregroundStyle(.secondary)
            } else {
                Label("正在发送…", systemImage: "paperplane").foregroundStyle(.tertiary)
            }
        } else if let msgId = peer.msgId, let link = model.peers.links[msgId], model.peers.reply(to: link) != nil {
            Label("已回复", systemImage: "arrowshape.turn.up.left").foregroundStyle(.secondary)
        }
    }
}

/// 信上的邮戳：一圈虚线圆里一只小纸鸢，下面是寄出的时间，略微歪着盖
private struct PeerPostmark: KLView {
    let time: Double?

    var klBody: some View {
        VStack(spacing: 0) {
            KiteMark(color: Theme.claude.opacity(0.8)).frame(width: 15, height: 15)
            if let time { Text(Format.clock(time)).font(.app(size: 8.5, weight: .medium).monospacedDigit()).foregroundStyle(Theme.claude.opacity(0.75)) }
        }
        .frame(width: 38, height: 38)
        .overlay(Circle().strokeBorder(Theme.claude.opacity(0.45), style: StrokeStyle(lineWidth: 0.9, dash: [2.5, 2])))
        .rotationEffect(.degrees(-12))
        .accessibilityHidden(true)
    }
}

/// 一道水平线（折痕）
private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

// MARK: - 设置

/// 设置里的两个开关（Mac 设置页放的是同样的两个，存的键一样）
struct PeerSettingsSection: KLView {
    @AppStorage(PeerPrefs.cardsKey) private var cards = true
    @AppStorage(PeerPrefs.ropesKey) private var ropes = true

    var klBody: some View {
        Section {
            Toggle("对话中的信件", isOn: $cards)
            Toggle("分屏中的信绳", isOn: $ropes).disabled(!cards)
        } header: {
            Text("会话之间的消息")
        } footer: {
            Text("会话之间用 SendMessage 互发消息时，对话中显示为「致 / 来自」某会话的信件，轻点抬头可跳转。iPad 分屏同时打开两个会话时，同一封信的两张信件用一根绳子连起，可以拖动。")
        }
    }
}

