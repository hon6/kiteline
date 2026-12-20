#if !KITELINE_MAC
import SwiftUI

// MARK: 项目页「新建项目」（11-29）
// 右上角「+」两种：打开电脑上的文件夹（一层层点进去选，在那里新建会话）、让 Agent 新建项目（选放在哪、起名、说要做什么，
// 先在电脑上建好文件夹，再在里面开一个新会话，把要求填好交给 Agent）。
// VS Code 里跑的会话：扩展第一次进新文件夹会弹「信任此文件夹」。Kiteline 替用户打开的文件夹电脑端会自动按「信任」
// （EditorAlerts / alerts.py，5 分钟内替用户开过的项目算熟悉）；万一电脑上还是弹了，要用户去电脑上点，所以页面上写明。
// 后台 CLI 运行的电脑（hosted == on）没有这个框，不提示

enum NewProject {
    /// VS Code 模式下的信任提示；后台 CLI 运行的电脑返回 nil
    static func trustNote(_ source: SourceInfo) -> String? {
        source.hosted == "on" ? nil
            : L("「%@」在 VS Code 中运行会话：新文件夹首次打开时，Kiteline 会自动确认「信任此文件夹」；若电脑上仍弹出信任提示，请在电脑上点「信任」，否则会话无法开始。", source.name)
    }
}

/// 右上角「+」菜单
struct NewProjectMenu: KLView {
    @EnvModel private var model
    @Binding var browsing: SourceInfo?
    @Binding var creating: Bool

    var klBody: some View {
        let online = model.sources.filter(\.online)
        Menu {
            if online.count > 1 {
                Menu {
                    ForEach(online, id: \.id) { source in Button(source.name) { browsing = source } }
                } label: { Label("打开电脑上的文件夹", systemImage: "folder.badge.plus") }
            } else {
                Button { browsing = online.first } label: { Label("打开电脑上的文件夹", systemImage: "folder.badge.plus") }
                    .disabled(online.isEmpty)
            }
            Button { creating = true } label: { Label("让 Agent 新建项目", systemImage: "sparkles") }
                .disabled(online.isEmpty)
        } label: { Image(systemName: "plus").topBarIcon().probeSize("项目页新建") }
        .accessibilityLabel("新建项目")
    }
}

/// 打开电脑上的文件夹：选好后进新会话页（项目定下），VS Code 模式时上面提示信任
struct OpenFolderPage: KLView {
    @Environment(\.openRoute) private var open
    let source: SourceInfo
    let start: String
    let done: () -> Void

    var klBody: some View {
        FolderPicker(sourceId: source.id, machine: source.name, start: start) { path in
            done()
            open(.newTask(NewTaskSeed(preset: ProjectInfo(picked: path, source: source))))
        }
        .safeAreaInset(edge: .bottom) {
            if let note = NewProject.trustNote(source) { TrustNote(text: note).padding(.horizontal, 16).padding(.bottom, 8) }
        }
    }
}

/// 让 Agent 新建项目：哪台电脑、放在哪个文件夹下、项目名、要做什么
struct NewProjectSheet: KLView {
    @EnvModel private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openRoute) private var open
    /// 这台电脑上已有项目的路径（推算默认放在哪）
    let cwds: [String: [String]]
    @State private var sourceId = ""
    @State private var parent = ""
    @State private var name = ""
    @State private var brief = ""
    @State private var browsing = false
    @State private var busy = false
    @State private var error: String?
    /// 使用 Git 控制版本（12-05 反馈：新建的文件夹还没有 Git，默认开、可以关）
    @State private var useGit = true
    @FocusState private var nameFocused: Bool

    var klBody: some View {
        let online = model.sources.filter(\.online)
        let source = online.first { $0.id == sourceId } ?? online.first
        KLNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if online.count > 1 {
                        field(L("电脑")) {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(online, id: \.id) { s in
                                        DeviceChip(symbol: ProjectCard.deviceSymbol(s.kind), name: s.name, online: true, selected: s.id == source?.id) {
                                            sourceId = s.id
                                            parent = FolderStart.usual(cwds[s.id] ?? [])
                                        }
                                    }
                                }
                                .padding(.vertical, 3).padding(.horizontal, GlassInset.side)
                            }
                            .padding(.horizontal, -GlassInset.side)
                        }
                    }
                    field(L("放在")) {
                        Button { browsing = true } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "folder").foregroundStyle(Theme.claude)
                                Text(parent.isEmpty ? L("主目录") : parent).font(.ui(.subheadline, design: .monospaced)).klFontDesign(nil)
                                    .foregroundStyle(.primary).lineLimit(1).truncationMode(.head)
                                Spacer(minLength: 4)
                                Text("更改").font(.ui(.footnote)).foregroundStyle(Theme.claude)
                            }
                            .padding(14)
                            .pageGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(PressableStyle())
                    }
                    field(L("项目名称")) {
                        TextField("例如 my-app", text: $name)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .focused($nameFocused)
                            .padding(14)
                            .pageGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    field(L("要做什么")) {
                        TextField("例如：用 SwiftUI 做一个记账 App，先搭好工程和首页", text: $brief, axis: .vertical)
                            .lineLimit(3...8)
                            .padding(14)
                            .pageGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    if model.hostFeatures.contains("gitEnable") {
                        Toggle(isOn: $useGit) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("使用 Git 控制版本")
                                Text("在项目文件夹里建立本地 Git 仓库，Agent 改坏了可以回滚").font(.ui(.caption)).foregroundStyle(.secondary)
                            }
                        }
                        .tint(Theme.claude)
                        .padding(14)
                        .pageGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    Text("将在电脑上新建这个文件夹，并在其中开始一个新会话，由 Agent 按你的描述创建项目；发送前还可以选择 Agent、模型和模式。")
                        .font(.ui(.footnote)).foregroundStyle(.secondary)
                    if let source, let note = NewProject.trustNote(source) { TrustNote(text: note) }
                    if let error { Label(error, systemImage: "exclamationmark.triangle").font(.ui(.footnote)).foregroundStyle(Theme.removed) }
                }
                .padding(16)
            }
            .background(Theme.pageBackground)
            .navigationTitle("让 Agent 新建项目")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(busy ? L("创建中…") : L("下一步")) { Task { await create(source) } }
                        .disabled(busy || source == nil || cleanName.isEmpty)
                }
            }
            .navigationDestination(isPresented: $browsing) {
                if let source {
                    FolderPicker(sourceId: source.id, machine: source.name, start: parent) { path in
                        parent = path
                        browsing = false
                    }
                }
            }
        }
        .onAppear {
            if sourceId.isEmpty, let first = online.first {
                sourceId = first.id
                parent = FolderStart.usual(cwds[first.id] ?? [])
            }
            nameFocused = true
        }
    }

    private var cleanName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: "\\", with: "-")
    }

    private func field<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.ui(.footnote)).foregroundStyle(.secondary).padding(.horizontal, 4)
            content()
        }
    }

    /// 先在电脑上建文件夹（/api/dirs mkdir，返回新文件夹本身的列表），再推新会话页：项目定下、要求填好
    private func create(_ source: SourceInfo?) async {
        guard let source else { return }
        busy = true
        defer { busy = false }
        do {
            let reply = try await model.api.post("/api/dirs", body: ["sourceId": source.id, "path": parent, "mkdir": cleanName, "hidden": false])
            let listing = try JSONDecoder().decode(FolderListing.self, from: JSONSerialization.data(withJSONObject: reply))
            let sep = listing.sep == "\\" ? "\\" : "/"
            // watcher 建好文件夹后回的是新文件夹本身的列表（12-05 实测；以前当成上一级再拼一次名字，成了 gitdemo/gitdemo）
            let trimmed = listing.path.hasSuffix(sep) ? String(listing.path.dropLast()) : listing.path
            let path = trimmed.components(separatedBy: sep).last == cleanName ? trimmed
                : listing.entries.first { $0.name == cleanName }?.path ?? trimmed + sep + cleanName
            if model.hostFeatures.contains("gitEnable") {
                // 开着：先建本地仓库（空文件夹，一下就好）；关了：记下这个文件夹不自动建。没成功不拦着往下走，新会话页上还能再开
                _ = try? await model.api.post("/api/git-enable", body: ["sourceId": source.id, "cwd": path, "on": useGit])
            }
            let text = brief.trimmingCharacters(in: .whitespacesAndNewlines)
            let prompt = text.isEmpty
                ? L("这是一个新建的空项目「%@」。请先问清楚我想做什么，再创建项目结构。", cleanName)
                : L("这是一个新建的空项目「%@」。请按下面的要求创建项目（搭好工程结构、写好 README，能运行起来）：\n%@", cleanName, text)
            dismiss()
            open(.newTask(NewTaskSeed(preset: ProjectInfo(picked: path, source: source), initialText: prompt)))
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// 信任文件夹的提示条
private struct TrustNote: View {
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark.shield").foregroundStyle(Theme.claude)
            Text(text).font(.ui(.footnote)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pageGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
#endif
