import Foundation
import SQLite3

/// Where a file's last read stopped, plus what later lines still need from earlier ones.
struct FileState: Codable, Equatable, Sendable {
    var offset: Int64 = 0
    var cwd: String?
    var model: String?
    var session: String?
    var subagent = false
    /// Codex: this file has per-request records, so the older cumulative counters are ignored.
    var hasRecords = false
    var lastTotal: String?
    /// Antigravity: last rows read.
    var lastGen: Int64 = -1
    var lastStep: Int64 = -1
    // Optional, as everything added later must be: states saved without them still have to be readable.
    /// Claude Code: when the latest requests were sent, in milliseconds, by their id.
    var asked: [String: Int64]?
    /// Codex: when the model was last given something, and the first reply of the turn.
    var heard: Int64?
    var opening: Int64?
}

enum Parser {
    static func parse(_ client: Client, path: String, state: inout FileState) throws -> Parsed {
        if path.hasSuffix(codexIndex) { return try codexTitles(path, &state) }
        if path.hasSuffix(Antigravity.summaries) { return try Antigravity.titles(path, &state) }
        return switch client {
        case .claude: try claude(path, &state)
        case .codex: try codex(path, &state)
        case .dsh: try dsh(path)
        case .antigravity: try Antigravity.parse(path, &state)
        case .opencode: try opencode(path, &state)
        case .workbuddy: Parsed()
        }
    }

    // MARK: Claude Code

    /// One request spans several lines that repeat its usage. The last one has the final output count and a
    /// stop reason; some versions never wrote it for subagents, leaving a count of a few tokens.
    static func claude(_ path: String, _ state: inout FileState) throws -> Parsed {
        var byID: [String: UsageEvent] = [:]
        var out = Parsed()
        var cwd = state.cwd
        var asked = state.asked ?? [:], took: [String: Int64] = [:]
        state.offset = try LineReader.forEachLine(path: path, from: state.offset, zstd: false) { line in
            autoreleasepool {
                if line.contains("\"type\":\"api-request\"", within: 64) {
                    if let o = line.json(), let id = o.str("id"), let t = epochMS(o.str("timestamp")) { asked[id] = t }
                    return
                }
                if line.contains("\"type\":\"relocated\"", within: 64), let to = line.json()?.str("relocatedCwd") {
                    cwd = to
                    return
                }
                if line.contains("-title\"", within: 64), let o = line.json(), let id = o.str("sessionId") {
                    let own = o.str("customTitle")
                    if let t = Title(stableKey(.claude, id), own ?? o.str("aiTitle"), chosen: own != nil) { out.titles.append(t) }
                    return
                }
                let isUsage = line.contains("\"usage\":{") && line.contains("\"type\":\"assistant\"")
                // The session's first folder names the project; later `cd`s into subfolders do not.
                guard isUsage || (cwd == nil && line.contains("\"cwd\":\"")), let o = line.json() else { return }
                if cwd == nil { cwd = o.str("cwd") }
                guard isUsage, o.str("type") == "assistant", let m = o.dict("message"), let u = m.dict("usage"),
                      let id = m.str("id"), let time = epoch(o.str("timestamp")) else { return }
                let model = m.str("model") ?? ""
                if model == "<synthetic>" { return }
                // Each part of the reply is saved when it is finished, so the last one marks the end.
                if let ref = o.str("requestRef"), let began = asked[ref], let t = epochMS(o.str("timestamp")), t >= began { took[id] = max(took[id] ?? 0, t - began) }
                for case let c as [String: Any] in m["content"] as? [Any] ?? [] where c.str("type") == "tool_use" {
                    guard let call = c.str("id"), let name = c.str("name") else { continue }
                    out.tools.append(ToolEvent(key: stableKey(.claude, call), client: .claude, time: time, project: cwd ?? "", name: name))
                }
                let t = Tokens(input: u.int("input_tokens"), output: u.int("output_tokens"),
                               cacheRead: u.int("cache_read_input_tokens"),
                               cacheWrite: u.int("cache_creation_input_tokens"),
                               cacheWrite1h: u.dict("cache_creation")?.int("ephemeral_1h_input_tokens") ?? 0,
                               reasoning: u.dict("output_tokens_details")?.int("thinking_tokens") ?? 0)
                let done = m.str("stop_reason") != nil
                if var e = byID[id] {
                    e.tokens.keepLarger(t)
                    e.complete = e.complete || done
                    byID[id] = e
                } else {
                    byID[id] = UsageEvent(key: stableKey(.claude, id), client: .claude, time: time, project: cwd ?? "", model: model,
                                          session: stableKey(.claude, o.str("sessionId") ?? path),
                                          subagent: o["isSidechain"] as? Bool ?? false, complete: done, tokens: t)
                }
            }
        }
        state.cwd = cwd
        // The reply to the last few may still be on its way.
        state.asked = asked.isEmpty ? nil : Dictionary(uniqueKeysWithValues: asked.sorted { $0.value > $1.value }.prefix(4).map { ($0.key, $0.value) })
        out.events = Array(byID.values)
        out.timings = took.map { Timing(key: stableKey(.claude, $0.key), took: $0.value) }
        return out
    }

    // MARK: Codex

    static func codex(_ path: String, _ state: inout FileState) throws -> Parsed {
        var out = Parsed()
        var s = state
        let end = try LineReader.forEachLine(path: path, from: s.offset, zstd: path.hasSuffix(".zst")) { line in
            autoreleasepool {
                let head = 256
                func event(_ key: Int64, _ time: Int64, _ u: [String: Any]) {
                    // Cached tokens are counted inside input_tokens.
                    let read = u.int("cached_input_tokens"), write = u.int("cache_write_input_tokens")
                    let t = Tokens(input: max(0, u.int("input_tokens") - read - write), output: u.int("output_tokens"),
                                   cacheRead: read, cacheWrite: write, reasoning: u.int("reasoning_output_tokens"))
                    guard t.total > 0 else { return }
                    out.events.append(UsageEvent(key: key, client: .codex, time: time, project: s.cwd ?? "", model: s.model ?? "",
                                                 session: stableKey(.codex, s.session ?? path), subagent: s.subagent, tokens: t))
                }
                if line.contains("\"type\":\"token_usage_record\"", within: head) {
                    guard let o = line.json(), let p = o.dict("payload"), let u = p.dict("usage"),
                          let id = p.str("response_id"), let time = epoch(o.str("timestamp")) else { return }
                    s.hasRecords = true
                    if let m = p.str("model") { s.model = m }
                    let key = stableKey(.codex, id)
                    event(key, time, u)
                    if let began = s.heard, let t = epochMS(o.str("timestamp")), t > began {
                        // Faster than any model writes: something was noted late, so the time says nothing.
                        if u.int("output_tokens") <= t - began { out.timings.append(Timing(key: key, took: t - began, guess: true)) }
                    }
                    if s.opening == nil { s.opening = key }
                } else if line.contains("\"type\":\"token_count\"", within: head) {
                    guard let o = line.json(), let p = o.dict("payload"), let stamp = o.str("timestamp"), let time = epoch(stamp) else { return }
                    if let q = quota(p.dict("rate_limits"), time) { out.quota = q }
                    guard !s.hasRecords, let info = p.dict("info"), let total = info.dict("total_token_usage"),
                          let last = info.dict("last_token_usage") else { return }
                    let sum = "\(total.int("input_tokens"))/\(total.int("output_tokens"))/\(total.int("total_tokens"))"
                    // The same counter is written again without a new request.
                    if sum == s.lastTotal { return }
                    s.lastTotal = sum
                    event(stableKey(.codex, stamp, sum), time, last)
                } else if line.contains("_call_output\"", within: head) || line.contains("\"type\":\"compacted\"", within: head) {
                    if let t = epochMS(line.stamp) { s.heard = t }
                } else if line.contains("\"type\":\"task_complete\"", within: head) {
                    // The client times the first token once a turn, for the turn's first reply.
                    if let key = s.opening, let first = (line.json()?.dict("payload")?["time_to_first_token_ms"] as? NSNumber)?.int64Value { out.timings.append(Timing(key: key, first: first)) }
                } else if line.contains("_call\"", within: head), !line.contains("_call_output\"", within: head),
                          line.contains("\"type\":\"response_item\"", within: head) {
                    guard let o = line.json(), let p = o.dict("payload"), let type = p.str("type"), type.hasSuffix("_call"),
                          let id = p.str("call_id") ?? p.str("id"), let time = epoch(o.str("timestamp")) else { return }
                    out.tools.append(ToolEvent(key: stableKey(.codex, id), client: .codex, time: time, project: s.cwd ?? "",
                                               name: p.str("name") ?? type))
                } else if s.session == nil, line.contains("\"type\":\"session_meta\"", within: head) {
                    // A forked thread repeats its parent's meta after its own; the first one is this thread's.
                    guard let p = line.json()?.dict("payload") else { return }
                    s.cwd = p.str("cwd")
                    s.session = p.str("session_id") ?? p.str("id")
                    s.subagent = p.dict("source")?["subagent"] != nil
                } else if line.contains("\"type\":\"turn_context\"", within: head) {
                    if let t = epochMS(line.stamp) { (s.heard, s.opening) = (t, nil) }
                    if !s.hasRecords, let m = line.json()?.dict("payload")?.str("model") { s.model = m }
                }
            }
        }
        s.offset = end
        state = s
        return out
    }

    static let codexIndex = "/session_index.jsonl"

    /// Names live beside the sessions, one line per naming.
    private static func codexTitles(_ path: String, _ state: inout FileState) throws -> Parsed {
        var out = Parsed()
        state.offset = try LineReader.forEachLine(path: path, from: state.offset, zstd: false) { line in
            guard let o = line.json(), let id = o.str("id"), let t = Title(stableKey(.codex, id), o.str("thread_name")) else { return }
            out.titles.append(t)
        }
        return out
    }

    private static func quota(_ r: [String: Any]?, _ time: Int64) -> Quota? {
        guard let r, r.str("limit_id") ?? "codex" == "codex" else { return nil }
        let windows = ["primary", "secondary"].compactMap { k -> Quota.Window? in
            guard let w = r.dict(k), let used = (w["used_percent"] as? NSNumber)?.doubleValue, w.int("resets_at") > 0 else { return nil }
            return Quota.Window(usedPercent: used, minutes: Int(w.int("window_minutes")),
                                resets: Date(timeIntervalSince1970: Double(w.int("resets_at"))))
        }
        return windows.isEmpty ? nil : Quota(plan: r.str("plan_type") ?? "", windows: windows, seen: Date(timeIntervalSince1970: Double(time)))
    }

    // MARK: DeepSeek Harness

    static func dsh(_ path: String) throws -> Parsed {
        var out = Parsed()
        var cwd = "", session: Int64 = 0, subagent = false, began: Int64?
        _ = try LineReader.forEachLine(path: path, zstd: true) { line in
            autoreleasepool {
                if line.contains("\"type\":\"session\"", within: 32) {
                    guard let o = line.json() else { return }
                    cwd = o.str("cwd") ?? ""
                    subagent = o.int("delegationDepth") > 0
                    session = stableKey(.dsh, (subagent ? o.str("parentSession") : nil) ?? o.str("id") ?? path)
                } else if !subagent, line.contains("\"type\":\"session/title\"", within: 64) {
                    if let t = Title(session, line.json()?.dict("data")?.str("title")) { out.titles.append(t) }
                } else if line.contains("\"type\":\"step/start\"", within: 64) {
                    began = line.json()?.int("time")
                } else if line.contains("\"type\":\"tool/call\"", within: 64) {
                    guard let o = line.json(), let d = o.dict("data"), let id = d.str("callId"), let name = d.str("name") else { return }
                    out.tools.append(ToolEvent(key: stableKey(.dsh, id, String(o.int("time"))), client: .dsh, time: o.int("time") / 1000,
                                               project: cwd, name: name))
                } else if line.contains("\"type\":\"assistant/message\"", within: 64) {
                    guard let o = line.json(), let d = o.dict("data"), let u = d.dict("usage"),
                          let m = d.dict("message"), let id = m.str("id") else { return }
                    if let b = began, b > 0, o.int("time") >= b {
                        let first = (d["stream"] as? [Any])?.first.flatMap { ($0 as? [String: Any])?.int("time") }
                        out.timings.append(Timing(key: stableKey(.dsh, id), took: o.int("time") - b, first: first.flatMap { $0 >= b ? $0 - b : nil }))
                    }
                    began = nil
                    out.events.append(UsageEvent(
                        key: stableKey(.dsh, id), client: .dsh, time: o.int("time") / 1000, project: cwd,
                        model: bareModel(m.dict("source")?.str("model")), session: session, subagent: subagent,
                        tokens: Tokens(input: u.int("inputTokens"), output: u.int("outputTokens"),
                                       cacheRead: u.int("cacheReadTokens"), cacheWrite: u.int("cacheWriteTokens"),
                                       reasoning: u.int("reasoningTokens"))))
                }
            }
        }
        return out
    }

    /// Gateways prefix the vendor: "deepseek/deepseek-v4-flash".
    static func bareModel(_ m: String?) -> String { m?.split(separator: "/").last.map(String.init) ?? "" }

    // MARK: opencode

    /// Two generations of tables hold the same messages under the same ids; the newer also has later ones.
    static func opencode(_ path: String, _ state: inout FileState) throws -> Parsed {
        let file = try SQLiteFile(path)
        var out = Parsed()
        var tables: Set<String> = []
        try file.each("SELECT name FROM sqlite_master WHERE type='table'") { st in
            if let n = SQLiteFile.text(st, 0) { tables.insert(n) }
        }
        // `offset` holds the newest update seen, in milliseconds; a minute's overlap covers messages still being written.
        let since = max(0, state.offset - 60_000)
        for (messages, sessions, filter) in [("message", "session", ""), ("session_message", "session_v2", " AND m.type='assistant'")]
        where tables.isSuperset(of: [messages, sessions]) {
            try file.each("""
                SELECT m.id, m.data, m.time_created, m.time_updated, s.directory, coalesce(s.parent_id, s.id), s.parent_id IS NOT NULL
                FROM \(messages) m JOIN \(sessions) s ON s.id = m.session_id WHERE m.time_updated > ?\(filter)
                """, [since]) { st in
                state.offset = max(state.offset, sqlite3_column_int64(st, 3))
                guard let id = SQLiteFile.text(st, 0), let o = SQLiteFile.json(st, 1) else { return }
                let time = sqlite3_column_int64(st, 2) / 1000, project = SQLiteFile.text(st, 4) ?? ""
                for case let c as [String: Any] in o["content"] as? [Any] ?? [] where c.str("type") == "tool" {
                    guard let call = c.str("id"), let name = c.str("name") else { continue }
                    out.tools.append(ToolEvent(key: stableKey(.opencode, call), client: .opencode, time: time, project: project, name: name))
                }
                guard let t = o.dict("tokens") else { return }
                let cache = t.dict("cache") ?? [:], thinking = t.int("reasoning")
                let tokens = Tokens(input: t.int("input"), output: t.int("output") + thinking, cacheRead: cache.int("read"),
                                    cacheWrite: cache.int("write"), reasoning: thinking)
                guard tokens.total > 0 else { return }
                if let t = o.dict("time"), t.int("created") > 0, t.int("completed") > t.int("created") { out.timings.append(Timing(key: stableKey(.opencode, id), took: t.int("completed") - t.int("created"))) }
                out.events.append(UsageEvent(
                    key: stableKey(.opencode, id), client: .opencode, time: time, project: project,
                    model: bareModel(o.str("modelID") ?? o.dict("model")?.str("id")),
                    session: stableKey(.opencode, SQLiteFile.text(st, 5) ?? ""), subagent: sqlite3_column_int(st, 6) != 0, tokens: tokens))
            }
        }
        for sessions in ["session", "session_v2"] where tables.contains(sessions) {
            try file.each("SELECT id, title FROM \(sessions) WHERE parent_id IS NULL") { st in
                if let id = SQLiteFile.text(st, 0), let t = Title(stableKey(.opencode, id), SQLiteFile.text(st, 1)) { out.titles.append(t) }
            }
        }
        if tables.contains("part") {
            try file.each("""
                SELECT json_extract(p.data,'$.callID'), json_extract(p.data,'$.tool'), p.time_created, s.directory
                FROM part p JOIN session s ON s.id = p.session_id
                WHERE p.time_updated > ? AND json_extract(p.data,'$.type') = 'tool'
                """, [since]) { st in
                guard let call = SQLiteFile.text(st, 0), let name = SQLiteFile.text(st, 1) else { return }
                out.tools.append(ToolEvent(key: stableKey(.opencode, call), client: .opencode, time: sqlite3_column_int64(st, 2) / 1000,
                                           project: SQLiteFile.text(st, 3) ?? "", name: name))
            }
        }
        return out
    }
}
