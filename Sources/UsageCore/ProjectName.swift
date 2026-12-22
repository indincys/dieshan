import Foundation

/// Turns the folder a session ran in into the project a person would name.
/// Works from the path alone: looking inside the folders would mean asking for access to them.
struct ProjectName: Sendable, Equatable {
    var key: String
    var name: String
    var detail: String

    static let unknown = ProjectName(key: "?", name: "未归属项目", detail: "会话没有打开任何文件夹")
    static let backfilled = ProjectName(key: "backfill", name: "补录的用量", detail: "会话文件已删除，或应用没有直接读取。来自 cc-switch 的每日账本，没有项目信息")

    static func resolve(_ paths: [Int32: String], home: String) -> [Int32: ProjectName] {
        var out: [Int32: ProjectName] = [:]
        var repoOnly: [Int32: String] = [:]
        for (id, path) in paths {
            switch classify(path, home: home) {
            case .path(let p): out[id] = ProjectName(key: p, name: (p as NSString).lastPathComponent, detail: short(p, home))
            case .repo(let r): repoOnly[id] = r
            case .fixed(let n): out[id] = n
            }
        }
        // A worktree elsewhere only knows its repository's name: join it to that folder when exactly one matches.
        let byName = Dictionary(grouping: Set(out.values.map(\.key)).filter { $0.hasPrefix("/") }) { ($0 as NSString).lastPathComponent }
        for (id, r) in repoOnly {
            if let hits = byName[r], hits.count == 1 {
                out[id] = ProjectName(key: hits[0], name: r, detail: short(hits[0], home))
            } else {
                out[id] = ProjectName(key: "repo:" + r, name: r, detail: "工作树")
            }
        }
        // Same folder name in two places: show the parent too.
        for (id, p) in out where p.key.hasPrefix("/") && (byName[p.name]?.count ?? 0) > 1 {
            let parent = ((p.key as NSString).deletingLastPathComponent as NSString).lastPathComponent
            out[id]!.name = parent + "/" + p.name
        }
        return out
    }

    private enum Kind { case path(String), repo(String), fixed(ProjectName) }

    private static func classify(_ raw: String, home: String) -> Kind {
        let path = raw.count > 1 && raw.hasSuffix("/") ? String(raw.dropLast()) : raw
        if path.isEmpty { return .fixed(.unknown) }
        if path == home { return .fixed(ProjectName(key: home, name: "主目录", detail: "~")) }
        if path.contains("/Claude/scratch-workspaces/") {
            return .fixed(ProjectName(key: "scratch", name: "临时会话", detail: "未选择文件夹的 Claude 会话"))
        }
        // Codex makes a dated folder for every chat started without a project.
        if path.range(of: #"/Codex/\d{4}-\d{2}-\d{2}(/|$)"#, options: .regularExpression) != nil {
            return .fixed(ProjectName(key: "codex-chats", name: "Codex 日常会话", detail: "未选择项目的 Codex 会话"))
        }
        if path.hasPrefix("/private/tmp/") || path.hasPrefix("/tmp/") || path.hasPrefix("/private/var/folders/") {
            return .fixed(ProjectName(key: "tmp", name: "临时目录", detail: "系统临时文件夹里的会话"))
        }
        if let r = path.range(of: "/.claude/worktrees/") { return .path(String(path[..<r.lowerBound])) }
        if let r = path.range(of: "/.codex/worktrees/") {
            let rest = path[r.upperBound...].split(separator: "/")
            if rest.count > 1 { return .repo(String(rest[1])) }
        }
        if path.contains("/antigravity/worktrees/") { return .repo((path as NSString).lastPathComponent) }
        return .path(path)
    }

    private static func short(_ p: String, _ home: String) -> String {
        p.hasPrefix(home + "/") ? "~" + p.dropFirst(home.count) : p
    }
}
