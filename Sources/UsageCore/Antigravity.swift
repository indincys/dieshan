import Foundation
import SQLite3

/// Antigravity keeps one SQLite file per conversation, with protobuf blobs and no published schema.
/// Field numbers below were worked out from real files and checked against each other:
///   gen_metadata.data  1.4 usage · 1.19 model id · 1.21 model name
///                      1.11 time to the first token · 1.12 time from there to the end, both seconds and nanoseconds
///   usage              2 input · 3 output (= 9 + 10) · 4 cache write · 5 cache read · 9 thinking · 11 response id
///   steps.metadata     1.1 unix seconds · 9 the same usage message · 4.1 tool call id · 4.2 tool name
///   trajectory_metadata_blob.data  1.1 workspace URI · 1.3.1 repository name · 5 parent · 6 top conversation
enum Antigravity {
    static func parse(_ path: String, _ state: inout FileState) throws -> Parsed {
        let file = try SQLiteFile(path)
        let db = file.db
        let own = ((path as NSString).lastPathComponent as NSString).deletingPathExtension

        if state.cwd == nil {
            try file.each("SELECT data FROM trajectory_metadata_blob LIMIT 1") { st in
                guard let b = blob(st, 0) else { return }
                state.cwd = workspace(b)
                state.session = b.string(6)
                state.subagent = b.string(5) != nil
            }
        }

        // Rows near the last read may have been filled in since, so step back a little.
        var out = Parsed()
        let project = state.cwd ?? "", session = stableKey(.antigravity, state.session ?? own)
        var times: [String: Int64] = [:]
        var latest: Int64 = 0
        var lastStep = state.lastStep
        try file.each("SELECT idx, metadata FROM steps WHERE idx > ? ORDER BY idx", [state.lastStep - 20]) { st in
            lastStep = max(lastStep, sqlite3_column_int64(st, 0))
            guard let md = blob(st, 1), let t = md.message(1)?.varint(1) else { return }
            latest = Int64(t)
            if let u = md.message(9), let id = u.string(11) ?? u.string(7) { times[id] = Int64(t) }
            if let call = md.message(4), let id = call.string(1), let name = call.string(2) {
                out.tools.append(ToolEvent(key: stableKey(.antigravity, own, id), client: .antigravity, time: Int64(t),
                                           project: project, name: name))
            }
        }

        var lastGen = state.lastGen
        // Some of these rows run to many megabytes. Read them into one buffer of our own: going through
        // sqlite3_column_blob left hundreds of megabytes parked in malloc after a full scan.
        var rows: [(idx: Int64, rowid: Int64)] = []
        try file.each("SELECT idx, rowid FROM gen_metadata WHERE idx > ? ORDER BY idx", [state.lastGen - 5]) { st in
            rows.append((sqlite3_column_int64(st, 0), sqlite3_column_int64(st, 1)))
        }
        var handle: OpaquePointer?
        defer { sqlite3_blob_close(handle) }
        var buffer = PageBuffer()
        defer { buffer.free() }
        for row in rows {
            let opened = handle == nil
                ? sqlite3_blob_open(db, "main", "gen_metadata", "data", row.rowid, 0, &handle)
                : sqlite3_blob_reopen(handle, row.rowid)
            guard opened == SQLITE_OK else { throw file.failure }
            let size = Int(sqlite3_blob_bytes(handle))
            buffer.reserve(size)
            guard sqlite3_blob_read(handle, buffer.base, Int32(size), 0) == SQLITE_OK else { throw ReadError.sqlite(path) }
            lastGen = max(lastGen, row.idx)
            guard let g = Proto(UnsafeRawBufferPointer(start: buffer.base, count: size)).message(1), let u = g.message(4),
                  let id = u.string(11) ?? u.string(7), let time = times[id] ?? (latest > 0 ? latest : nil) else { continue }
            let t = Tokens(input: Int64(u.varint(2) ?? 0), output: Int64(u.varint(3) ?? 0),
                           cacheRead: Int64(u.varint(5) ?? 0), cacheWrite: Int64(u.varint(4) ?? 0),
                           reasoning: Int64(u.varint(9) ?? 0))
            guard t.total > 0 else { continue }
            let model = modelName(g.string(21), id: g.string(19))
            if let first = milliseconds(g.message(11)), let rest = milliseconds(g.message(12)) {
                out.timings.append(Timing(key: stableKey(.antigravity, id), took: first + rest, first: first))
            }
            out.events.append(UsageEvent(key: stableKey(.antigravity, id), client: .antigravity, time: time, project: project,
                                         model: model, session: session, subagent: state.subagent, tokens: t))
        }
        state.lastGen = lastGen
        state.lastStep = lastStep
        return out
    }

    private static func milliseconds(_ d: Proto?) -> Int64? {
        guard let d, d.varint(1) != nil || d.varint(2) != nil else { return nil }
        return Int64(d.varint(1) ?? 0) * 1000 + Int64(d.varint(2) ?? 0) / 1_000_000
    }

    static let summaries = "/conversation_summaries.db"

    /// Names live in one database for all conversations. Those without one show their opening message, as the app does.
    static func titles(_ path: String, _ state: inout FileState) throws -> Parsed {
        var out = Parsed(), latest = state.offset
        try SQLiteFile(path).each("""
            SELECT conversation_id, coalesce(nullif(title, ''), preview), unixepoch(last_modified_time)
            FROM conversation_summaries WHERE unixepoch(last_modified_time) >= ?
            """, [state.offset]) { st in
            latest = max(latest, sqlite3_column_int64(st, 2))
            if let id = SQLiteFile.text(st, 0), let t = Title(stableKey(.antigravity, id), SQLiteFile.text(st, 1)) { out.titles.append(t) }
        }
        state.offset = latest
        return out
    }

    /// Shown as "Gemini 4 Neon (High)", "Gemini Neon (High)" or "Claude Sonnet 5.5 (Medium)": the effort is not
    /// part of the model, and the version is sometimes left out. Returns the id used in price lists.
    static func modelName(_ shown: String?, id: String?) -> String {
        guard var name = shown else { return id ?? "" }
        if let p = name.range(of: " (") { name = String(name[..<p.lowerBound]) }
        if name.hasPrefix("Gemini "), !name.contains(where: \.isNumber),
           let version = id?.split(separator: "-").dropFirst().first, version.first?.isNumber == true {
            name = "Gemini \(version) " + name.dropFirst(7)
        }
        name = name.lowercased().replacingOccurrences(of: " ", with: "-")
        return name.hasPrefix("claude") ? name.replacingOccurrences(of: ".", with: "-") : name
    }

    private static func workspace(_ b: Proto) -> String? {
        guard let w = b.message(1), let uri = w.string(1) else { return nil }
        let path = uri.hasPrefix("file://") ? (String(uri.dropFirst(7)).removingPercentEncoding ?? uri) : uri
        // A swarm worktree is named after its task; the repository name says which project it is.
        if path.contains("/antigravity/worktrees/"), let repo = w.message(3)?.string(1)?.split(separator: "/").last {
            return "/antigravity/worktrees/" + repo
        }
        return path
    }

    /// Valid only until the statement steps again, which is all the callers need.
    private static func blob(_ st: OpaquePointer, _ col: Int32) -> Proto? {
        guard let p = sqlite3_column_blob(st, col) else { return nil }
        return Proto(UnsafeRawBufferPointer(start: p, count: Int(sqlite3_column_bytes(st, col))))
    }
}

/// Just enough protobuf to look up a field by number.
struct Proto {
    private let b: UnsafeRawBufferPointer
    init(_ b: UnsafeRawBufferPointer) { self.b = b }

    private enum Value { case varint(UInt64), bytes(UnsafeRawBufferPointer) }

    private func find(_ field: Int, bytes wantBytes: Bool) -> Value? {
        var i = 0
        func varint() -> UInt64? {
            var r: UInt64 = 0, s: UInt64 = 0
            while i < b.count, s < 64 {
                let x = b[i]
                i += 1
                r |= UInt64(x & 127) << s
                if x < 128 { return r }
                s += 7
            }
            return nil
        }
        while i < b.count {
            guard let k = varint() else { return nil }
            let hit = Int(k >> 3) == field
            switch k & 7 {
            case 0:
                guard let v = varint() else { return nil }
                if hit, !wantBytes { return .varint(v) }
            case 1: i += 8
            case 5: i += 4
            case 2:
                guard let n = varint(), n <= UInt64(b.count - i) else { return nil }
                if hit, wantBytes { return .bytes(UnsafeRawBufferPointer(rebasing: b[i..<i + Int(n)])) }
                i += Int(n)
            default: return nil
            }
        }
        return nil
    }

    func varint(_ f: Int) -> UInt64? {
        if case .varint(let v)? = find(f, bytes: false) { v } else { nil }
    }
    func message(_ f: Int) -> Proto? {
        if case .bytes(let v)? = find(f, bytes: true) { Proto(v) } else { nil }
    }
    func string(_ f: Int) -> String? {
        if case .bytes(let v)? = find(f, bytes: true), !v.isEmpty { String(decoding: v, as: UTF8.self) } else { nil }
    }
}
