import SwiftUI

/// 输入框上方的排队列表：Claude 正忙时发的消息先排在这里，等它做完当前这一步（正在跑的工具）再读到。
/// 每条可以上移、下移、编辑、删除；最右边「强插」= 中断 Claude 当前这一步，排队的消息马上发送（这一条排到最前）。
/// 参照 Cursor 的排队样式；Windows / Linux 客户端（desktop/client/Views/QueueStrip.cs）、小程序（pages/chat）同一套布局和图标
struct QueueStrip: KLView {
    @EnvModel private var model
    let key: String
    let session: SessionInfo?
    let chat: ChatStore
    @Environment(\.chatWidth) private var chatWidth
    @State private var editing: String?
    @State private var draft = ""
    @State private var busy: String?
    @FocusState private var focused: Bool

    #if os(macOS)
    private static let corner: CGFloat = 12
    private static let button: CGFloat = 24
    #else
    private static let corner: CGFloat = 14
    private static let button: CGFloat = 30
    #endif

    var klBody: some View {
        let rows = chat.queueRows(session)
        if !rows.isEmpty {
            VStack(spacing: 0) {
                header(count: rows.count)
                if !chat.queueCollapsed {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 0.5).padding(.leading, 12)
                        line(row, index: index, count: rows.count)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
            #if os(macOS)
            // 同任务进展条：白底细边、浅阴影，最宽 832 居中
            .background(MacPalette.surface, in: RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Self.corner, style: .continuous).hairlineBorder(MacPalette.separator).allowsHitTesting(false))
            .shadow(color: .black.opacity(0.06), radius: 5, y: 2)
            .frame(maxWidth: 832)
            .padding(.horizontal, Bar.spacing)   // 同输入框的左右边距（11-21 反馈：间距一致）
            .frame(maxWidth: .infinity)
            #else
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Self.corner, style: .continuous).hairlineBorder(Color.primary.opacity(0.08)).allowsHitTesting(false))
            .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
            .padding(.horizontal, 10)
            #endif
            .animation(.klSnappy(duration: 0.22), value: rows)
            .animation(.klSnappy(duration: 0.22), value: chat.queueCollapsed)
            // 编辑到一半离开了这一页：放开那条，别一直拦着不交
            .onDisappear {
                if let id = editing {
                    editing = nil
                    Task { await model.queueAction(key, id, "release") }
                }
            }
        }
    }

    /// 标题行：⏱ 排队中 N 条 · 当前这一步完成后读到 …… ⌄
    private func header(count: Int) -> some View {
        Button { chat.queueCollapsed.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: "clock").font(.app(size: 11, weight: .semibold))
                Text(L("排队中 %@ 条", "\(count)")).fontWeight(.semibold)
                if chatWidth == 0 || chatWidth >= 340 {
                    Text(session?.isClaude == false ? L("会话空闲后发送") : L("当前这一步完成后读到")).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.app(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(chat.queueCollapsed ? 180 : 0))
            }
            .font(.ui(.footnote))
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(chat.queueCollapsed ? L("展开") : L("收起"))
    }

    @ViewBuilder
    private func line(_ row: ChatStore.QueueRow, index: Int, count: Int) -> some View {
        if editing == row.id {
            editor(row)
        } else {
            HStack(spacing: 2) {
                HStack(spacing: 6) {
                    Text(row.text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " "))
                        .font(.ui(.subheadline))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    // 斜杠命令（/effort、/model……）Claude Code 只在一轮做完后执行，插不进这一轮（11-13 反馈「是不是要等会话结束才生效」）
                    if row.paused {
                        Text(L("待重试")).font(.ui(.caption)).foregroundStyle(.orange).fixedSize()
                    } else if Self.isCommand(row.text) {
                        Text(L("这一轮结束后执行"))
                            .font(.ui(.caption))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 6)
                if row.editable {
                    icon("arrow.up", L("上移"), disabled: index == 0) { act(row, "move", dir: -1) }
                    icon("arrow.down", L("下移"), disabled: index == count - 1) { act(row, "move", dir: 1) }
                    icon("pencil", L("编辑")) {
                        draft = row.text
                        editing = row.id
                        focused = true
                        // 编辑期间电脑先别交这条：以前编辑到一半 Claude 这一轮做完、原文先发了，保存又成了一条（11-20）
                        act(row, "hold")
                    }
                    icon("trash", L("删除")) { act(row, "delete") }
                }
                // 强插：一个实心圆圈里一个上箭头（11-11），主题色
                Button { act(row, "now") } label: {
                    Group {
                        if busy == row.id || row.sending { ProgressView().controlSize(.mini) }
                        else { Image(systemName: "arrow.up.circle.fill").font(.app(size: 19, weight: .regular)).foregroundStyle(Theme.claude) }
                    }
                    .frame(width: Self.button, height: Self.button)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, 2)
                .disabled(busy != nil || row.sending)
                .help(session?.isClaude == false ? L("优先发送，不可插入时移到队首") : L("中断 Claude 当前这一步，排队的消息马上发送"))
                .accessibilityLabel(session?.isClaude == false ? L("优先发送") : L("强插"))
                .accessibilityHint(session?.isClaude == false ? L("优先发送，不可插入时移到队首") : L("中断 Claude 当前这一步，排队的消息马上发送"))
            }
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .frame(minHeight: 36)
        }
    }

    /// 编辑：多行输入框 + 取消 / 保存
    private func editor(_ row: ChatStore.QueueRow) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            KLTextField(L("消息内容"), text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.ui(.subheadline))
                .klLineLimit(1...6)
                .focused($focused)
                // 输入框是点了编辑才出现的，同一刻设 focused 不生效：出现后再聚焦，光标放进去直接改（11-23 反馈：还要我点一下输入框）
                .task { try? await Task.sleep(nanoseconds: 60_000_000); focused = true }
                // 回车直接保存（Mac；换行用 ⌥回车）；iPhone 的回车仍是换行，点「保存」
                .onSubmit { save(row) }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            HStack(spacing: 8) {
                Button(L("取消")) {
                    editing = nil
                    act(row, "release")
                }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                Button(L("保存")) { save(row) }
                .buttonStyle(.plain)
                .klFontWeight(.semibold)
                .foregroundStyle(Theme.claude)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .font(.ui(.footnote))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func save(_ row: ChatStore.QueueRow) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        editing = nil
        if text != row.text { act(row, "edit", text: text) } else { act(row, "release") }
    }

    /// 斜杠命令：「/」后面紧跟命令名，再是空白或结尾（开头是路径的「/Users/…」不算）
    static func isCommand(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).range(of: #"^/[\w:.-]+(\s|$)"#, options: .regularExpression) != nil
    }

    private func icon(_ symbol: String, _ label: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.app(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: Self.button, height: Self.button)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled || busy != nil)
        .opacity(disabled ? 0.3 : 1)
        .help(label)
        .accessibilityLabel(label)
    }

    private func act(_ row: ChatStore.QueueRow, _ action: String, text: String? = nil, dir: Int? = nil) {
        if action == "now" { busy = row.id }
        Task {
            await model.queueAction(key, row.id, action, text: text, dir: dir)
            if action == "now" { busy = nil }
        }
    }
}
