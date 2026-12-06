import Foundation
import KitelineKit

/// 隐藏项目（12-05 反馈：和老婆共用一台 Remote-SSH 电脑，她的 Kiteline 里会列出他的全部项目，她用不着）。
/// 默认全部显示；在项目列表里「隐藏项目」后，这个项目（含子目录、worktree）的会话不进会话列表、不提醒、不推到手机，
/// 历史和搜索里也不出现；项目列表里收进「已隐藏」，点「取消隐藏」恢复。只记在这台电脑上（MobileConfig.hiddenProjects），
/// 连这台电脑的手机、手表、小程序跟着它；别人的 Kiteline 不受影响。
enum ProjectHide {
    /// 记的是「来源 id\n项目目录」（同 ProjectItem.id）
    static func id(sourceId: String, cwd: String) -> String { "\(sourceId)\n\(ProjectRoot.of(cwd))" }

    static func split(_ entry: String) -> (sourceId: String, cwd: String)? {
        let parts = entry.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        return parts.count == 2 && !parts[1].isEmpty ? (parts[0], parts[1]) : nil
    }

    /// 这个目录是不是落在隐藏的项目里（项目本身、它的子目录、它的 worktree）
    static func covers(_ list: [String], sourceId: String, cwd: String) -> Bool {
        guard !list.isEmpty, !cwd.isEmpty else { return false }
        let root = ProjectRoot.of(cwd)
        return list.contains { entry in
            guard let place = split(entry), place.sourceId == sourceId else { return false }
            return root == place.cwd || root.hasPrefix(place.cwd + "/") || root.hasPrefix(place.cwd + "\\")
        }
    }

    /// 这台电脑上隐藏了的项目目录（发给 watcher 让它统计用量时跳过）
    static func roots(sourceId: String) -> [String] {
        AppState.shared.config.mobile.hiddenProjects.compactMap { split($0) }.filter { $0.sourceId == sourceId }.map(\.cwd)
    }

    static func isHidden(sourceId: String, cwd: String) -> Bool {
        covers(AppState.shared.config.mobile.hiddenProjects, sourceId: sourceId, cwd: cwd)
    }

    /// 隐藏 / 取消隐藏：存盘、会话列表马上重新过滤、项目列表刷新、推给手机
    static func set(sourceId: String, cwd: String, hidden: Bool) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { set(sourceId: sourceId, cwd: cwd, hidden: hidden) }
            return
        }
        let entry = id(sourceId: sourceId, cwd: cwd)
        let state = AppState.shared
        guard state.config.mobile.hiddenProjects.contains(entry) != hidden else { return }
        state.updatePreferences { config in
            config.mobile.hiddenProjects.removeAll { $0 == entry }
            if hidden { config.mobile.hiddenProjects.append(entry) }
        }
        Log.write("\(hidden ? "隐藏" : "取消隐藏")项目：\(sourceId) \(ProjectRoot.of(cwd))")
        state.store.refilter()
        Digest.resetCache()
        UsageReport.resetCache()
        ProjectsModel.shared.load()
        state.mobile.publish(event: "projects", payload: ["hidden": state.config.mobile.hiddenProjects])
    }

    /// 项目列表「已隐藏」一节：隐藏的项目（名字、哪台电脑），没有出现在各台电脑报来的项目里的也列出来，免得藏了找不回
    static func payload() -> [[String: Any]] {
        let config = AppState.shared.config
        return config.mobile.hiddenProjects.compactMap { entry in
            guard let place = split(entry) else { return nil }
            let source = config.sources.first { $0.id == place.sourceId }
            return ["sourceId": place.sourceId, "sourceName": source?.displayName ?? place.sourceId,
                    "kind": source?.kind.rawValue ?? "", "cwd": place.cwd,
                    "name": place.cwd.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? place.cwd, "hidden": true]
        }
    }
}
