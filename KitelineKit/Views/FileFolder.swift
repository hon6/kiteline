import SwiftUI

/// 文件卡片「打开所在文件夹」要打开的地方：消息里写的路径（文件或文件夹）
struct FolderTarget: Identifiable {
    let key: String
    let path: String
    /// 文件卡片是在本机找到的（会话在别的电脑上，文件却在这台电脑上）：直接问本机
    var local = false
    var id: String { key + "\n" + path }
}

/// 电脑上一个文件夹里的东西（/api/folder，watcher 的 folder）：文件夹在前，文件带大小、修改时间
struct FolderContents {
    struct Entry: Identifiable, Hashable {
        var name: String
        var path: String
        var dir: Bool
        var size: Int?
        var mtime: Double?
        var secret: Bool
        var id: String { path }
    }

    var path: String
    var parent: String?
    var home: String
    var sep: String
    var host: String
    /// 从文件点进来的：选中这个文件
    var select: String?
    var entries: [Entry]
    var truncated: Bool
    /// 这份是本机给的（会话所在电脑上没有）
    var local: Bool

    init(_ json: [String: Any]) {
        path = json["path"] as? String ?? ""
        parent = json["parent"] as? String
        home = json["home"] as? String ?? ""
        sep = json["sep"] as? String ?? "/"
        host = json["host"] as? String ?? ""
        select = json["select"] as? String
        truncated = json["truncated"] as? Bool ?? false
        local = json["local"] as? Bool ?? false
        entries = (json["entries"] as? [[String: Any]] ?? []).map {
            Entry(name: $0["name"] as? String ?? "", path: $0["path"] as? String ?? "", dir: $0["dir"] as? Bool ?? false,
                  size: ($0["size"] as? NSNumber)?.intValue, mtime: ($0["mtime"] as? NSNumber)?.doubleValue,
                  secret: $0["secret"] as? Bool ?? false)
        }
    }

    var name: String { path.components(separatedBy: sep).last { !$0.isEmpty } ?? path }
}

/// 「打开所在文件夹」：会话在别的电脑上（或在手机上看）时，在 App 里列出那台电脑上的这个文件夹，选中那个文件；
/// 点文件夹往里走、点路径回上一级，点文件打开预览，长按转发、下载、拷贝路径。会话就在这台 Mac 上的直接在访达中显示（不走这里）
struct FileFolderSheet: KLView {
    @EnvModel private var model
    @PanelDismiss private var dismiss
    let target: FolderTarget
    @State private var listing: FolderContents?
    @State private var error: String?
    /// 点进某个文件夹没成功（没权限……）：留在原地，上面提示一句
    @State private var failed: String?
    @State private var query = ""
    @State private var hidden = false
    @State private var loading = false

    var klBody: some View {
        KLNavigationStack {
            ScrollViewReader { proxy in
                List {
                    if let failed {
                        Label(failed, systemImage: "exclamationmark.triangle").font(.ui(.footnote)).foregroundStyle(.orange)
                    }
                    if let listing {
                        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
                        let shown = q.isEmpty ? listing.entries : listing.entries.filter { $0.name.lowercased().contains(q) }
                        Section {
                            ForEach(shown) { entry in
                                row(entry, selected: entry.name == listing.select && !entry.dir)
                                    .id(entry.path)
                            }
                            if shown.isEmpty {
                                Text(q.isEmpty ? L("此文件夹是空的") : L("没有匹配的文件")).foregroundStyle(.secondary)
                            }
                        } header: {
                            crumbs(listing).textCase(nil)
                        } footer: {
                            Group {
                                if listing.truncated { Text("此文件夹内容过多，仅列出前 2000 项。") }
                                #if os(macOS)
                                Text(listing.local ? L("这台电脑上的文件夹。点击文件打开，右键可下载或拷贝路径。")
                                     : L("电脑 %@ 上的文件夹。点击文件打开，右键可下载或拷贝路径。", listing.host))
                                #else
                                Text(listing.local ? L("这台电脑上的文件夹。轻点文件打开预览，长按可转发或下载。")
                                     : L("电脑 %@ 上的文件夹。轻点文件打开预览，长按可转发或下载。", listing.host))
                                #endif
                            }
                            .font(.ui(.footnote))
                        }
                    }
                }
                .klContentMargins(.top, 4, for: .scrollContent)
                .overlay {
                    if listing == nil {
                        if let error { LoadFailed(error: error) { await load(target.path) } } else { SkeletonPage(style: .files(8)) }
                    }
                }
                .animation(.skeletonFade, value: listing == nil)
                .panelSearch($query, prompt: L("筛选文件"))
                .navigationTitle(listing?.name ?? L("所在文件夹"))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .doneButton { dismiss() }
                .toolbar { ToolbarItem(placement: .primaryAction) { moreMenu } }
                .task { await load(target.path, scroll: proxy) }
                .klOnChange(of: hidden) { _, _ in Task { await load(listing?.path ?? target.path) } }
            }
        }
        #if os(macOS)
        .panelFrame(width: 560, height: 600)
        #else
        .klPresentationDetents([.medium, .large])
        #endif
    }

    @ViewBuilder
    private func row(_ entry: FolderContents.Entry, selected: Bool) -> some View {
        if entry.dir {
            Button { Task { await load(entry.path) } } label: {
                HStack(spacing: 10) {
                    Image(systemName: "folder.fill").foregroundStyle(Theme.claude.opacity(0.85)).frame(width: 24).accessibilityHidden(true)
                    Text(entry.name).foregroundStyle(.primary).lineLimit(1).truncationMode(.middle)
                        .opacity(entry.name.hasPrefix(".") ? 0.55 : 1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.ui(.caption2).weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowButtonStyle())
            .contextMenu {
                Button { Clipboard.copy(entry.path) } label: { Label(L("拷贝路径"), systemImage: "doc.on.doc") }
            }
        } else {
            Button { FileOpener.shared.open(model, key: target.key, path: entry.path) } label: {
                HStack(spacing: 10) {
                    Image(systemName: FileLink.symbol(entry.name)).foregroundStyle(.secondary).frame(width: 24).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.name).font(.ui(.body).weight(selected ? .semibold : .regular)).foregroundStyle(.primary)
                            .lineLimit(1).truncationMode(.middle).opacity(entry.name.hasPrefix(".") ? 0.55 : 1)
                        Text(detail(entry)).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowButtonStyle())
            .contextMenu {
                FileCardMenu(key: target.key, ref: entry.path,
                             info: RemoteFileInfo(json: ["ref": entry.path, "path": entry.path, "name": entry.name, "size": entry.size ?? 0]))
            }
            // 从文件点进来的那一个：淡底细边（同列表的选中态）
            .listRowBackground(selected ? Theme.claude.opacity(0.1)
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).hairlineBorder(Theme.claude.opacity(0.35))) : nil)
        }
    }

    private func detail(_ entry: FolderContents.Entry) -> String {
        var parts: [String] = []
        if let size = entry.size { parts.append(Bytes.size(size)) }
        if let mtime = entry.mtime, mtime > 0 {
            parts.append(Date(timeIntervalSince1970: mtime / 1000).formatted(.dateTime.year().month().day().hour().minute()))
        }
        return parts.joined(separator: " · ")
    }

    /// 当前路径当组头（同新任务选文件夹）：放不下时前面几级收成「…」
    private func crumbs(_ listing: FolderContents) -> some View {
        let parts = FolderListing.crumbs(path: listing.path, home: listing.home, sep: listing.sep)
        return KLViewThatFits(in: .horizontal) {
            ForEach(Array((1...max(parts.count, 1)).reversed()), id: \.self) { keep in
                crumbRow(listing, parts: parts, keep: min(keep, parts.count))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func crumbRow(_ listing: FolderContents, parts: [(label: String, path: String)], keep: Int) -> some View {
        let first = parts.count - keep
        let sep = listing.sep == "\\" ? "\\" : "/"
        return HStack(spacing: 4) {
            if first > 0 {
                Button("…") { Task { await load(parts[first - 1].path) } }
                    .font(.ui(.footnote)).foregroundStyle(Theme.claude).buttonStyle(.steady(.plain))
                    .accessibilityLabel(L("上一级"))
                Text(sep).foregroundStyle(.tertiary)
            }
            ForEach(first..<parts.count, id: \.self) { index in
                if index > first { Text(sep).foregroundStyle(.tertiary) }
                let here = index == parts.count - 1
                Button(parts[index].label) { if !here { Task { await load(parts[index].path) } } }
                    .font(.ui(.footnote).weight(here ? .semibold : .regular))
                    .foregroundStyle(here ? Color.primary : Theme.claude)
                    .buttonStyle(.steady(.plain))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .fixedSize(horizontal: keep > 1, vertical: false)
    }

    @ViewBuilder
    private var moreMenu: some View {
        let menu = Menu {
            SwiftUI.Toggle(isOn: $hidden) { Label("显示隐藏文件", systemImage: "eye") }
            if let listing {
                Button { Clipboard.copy(listing.path) } label: { Label(L("拷贝文件夹路径"), systemImage: "doc.on.doc") }
                if let parent = listing.parent {
                    Button { Task { await load(parent) } } label: { Label(L("上一级"), systemImage: "arrow.up") }
                }
            }
        } label: {
            #if os(macOS)
            Image(systemName: "ellipsis")
            #else
            Image(systemName: "ellipsis.circle")
            #endif
        }
        #if os(macOS)
        menu.menuIndicator(.hidden).panelToolbarItem(edge: .horizontal).help(L("更多"))
        #else
        menu
        #endif
    }

    private func load(_ path: String, scroll: ScrollViewProxy? = nil) async {
        loading = true
        defer { loading = false }
        var q = ["key": target.key, "path": path, "hidden": hidden ? "1" : "0"]
        if target.local || listing?.local == true { q["local"] = "1" }
        if let cwd = model.session(target.key)?.cwd ?? model.pastMeta[target.key]?.cwd { q["cwd"] = cwd }
        do {
            let next = FolderContents(try await model.api.get("/api/folder", q))
            listing = next
            error = nil
            failed = nil
            query = ""
            if let select = next.select, let entry = next.entries.first(where: { $0.name == select }), let scroll {
                try? await Task.sleep(milliseconds: 120)
                scroll.scrollTo(entry.path, anchor: .center)
            }
        } catch {
            if listing == nil { self.error = error.localizedDescription } else { failed = error.localizedDescription }
        }
    }
}
