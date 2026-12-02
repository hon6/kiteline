import Foundation

/// 会话目录在 worktree 里时归到原项目（项目列表、项目页的会话都按原项目算，不让每个 worktree 各占一行）：
/// `<父>/<仓库>-worktrees/<名>[/子]` → `<父>/<仓库>[/子]`；Claude Code 自己的 `<仓库>/.claude/worktrees/<名>[/子]` → `<仓库>[/子]`。
/// 纯字符串变换，不碰磁盘；和 watcher 的 project_root 一致（watcher/kiteline-watch.py）。
public enum ProjectRoot {
    private static let sibling = try! NSRegularExpression(pattern: #"^(.*[\\/])([^\\/]+)-worktrees[\\/][^\\/]+(?=$|[\\/])"#)
    private static let claude = try! NSRegularExpression(pattern: #"^(.+?)[\\/]\.claude[\\/]worktrees[\\/][^\\/]+(?=$|[\\/])"#)

    public static func of(_ cwd: String) -> String {
        let ns = cwd as NSString
        let all = NSRange(location: 0, length: ns.length)
        if let m = sibling.firstMatch(in: cwd, range: all) {
            return ns.substring(with: m.range(at: 1)) + ns.substring(with: m.range(at: 2)) + ns.substring(from: m.range.upperBound)
        }
        if let m = claude.firstMatch(in: cwd, range: all) {
            return ns.substring(with: m.range(at: 1)) + ns.substring(from: m.range.upperBound)
        }
        return cwd
    }

    public static func of(_ cwd: String?) -> String? { cwd.map { of($0) } }

    /// 在 worktree 里时 worktree 的名字（会话行上标出来），不在就是 nil
    public static func worktree(_ cwd: String?) -> String? {
        guard let cwd, of(cwd) != cwd else { return nil }
        let ns = cwd as NSString
        for re in [sibling, claude] {
            if let m = re.firstMatch(in: cwd, range: NSRange(location: 0, length: ns.length)) {
                // Windows 电脑上的路径是反斜杠，NSString.lastPathComponent 不认
                return ns.substring(with: m.range).split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init)
            }
        }
        return nil
    }
}
