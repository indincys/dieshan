import Foundation
import SQLite3

/// One day's total for one client and model, from cc-switch.
struct LedgerRow: Sendable, Equatable {
    var day: String
    var client: Client
    var model: String
    var requests: Int64
    var tokens: Tokens
}

/// cc-switch reads the same session files and keeps daily totals, including for sessions deleted since.
/// Its totals agree with ours wherever the files still exist, so they can fill in what was deleted.
enum Ledger {
    /// opencode is left out on purpose: cc-switch has been seen with ten times the requests opencode itself
    /// recorded for a day, with no deleted sessions to account for them.
    private static let clients: [String: Client] = ["claude": .claude, "codex": .codex, "workbuddy": .workbuddy]

    static func read(_ path: String) throws -> [LedgerRow] {
        let file = try SQLiteFile(path)
        var out: [LedgerRow] = []
        // input_token_semantics 1 means the input count includes cached tokens.
        try file.each("""
            SELECT day, app, model, sum(n), sum(CASE sem WHEN 1 THEN max(0, i - r - w) ELSE i END), sum(o), sum(r), sum(w) FROM (
              SELECT date AS day, app_type AS app, model, request_count AS n, input_token_semantics AS sem, input_tokens AS i,
                     output_tokens AS o, cache_read_tokens AS r, cache_creation_tokens AS w FROM usage_daily_rollups
              UNION ALL
              SELECT date(created_at,'unixepoch','localtime'), app_type, model, 1, input_token_semantics, input_tokens,
                     output_tokens, cache_read_tokens, cache_creation_tokens FROM proxy_request_logs
            ) GROUP BY day, app, model
            """) { st in
            guard let day = SQLiteFile.text(st, 0), let c = SQLiteFile.text(st, 1).flatMap({ clients[$0] }) else { return }
            func n(_ i: Int32) -> Int64 { sqlite3_column_int64(st, i) }
            out.append(LedgerRow(day: day, client: c, model: Parser.bareModel(SQLiteFile.text(st, 2)), requests: n(3),
                                 tokens: Tokens(input: n(4), output: n(5), cacheRead: n(6), cacheWrite: n(7))))
        }
        return out
    }

    /// What the ledger has beyond the events, per day, client and model. Days on which the events already have
    /// at least as many requests are complete; the last two days are skipped because both sides are still counting.
    static func missing(_ rows: [LedgerRow], events: [Event], names: [Int32: String], id: (String) -> Int32,
                        calendar: Calendar, now: Date) -> [Event] {
        struct Key: Hashable { var day: Int64; var client: Client; var model: String }
        struct Day: Hashable { var day: Int64; var client: Client }
        let parse = DateFormatter()
        parse.calendar = calendar
        parse.timeZone = calendar.timeZone
        parse.locale = Locale(identifier: "en_US_POSIX")
        parse.dateFormat = "yyyy-MM-dd"
        let limit = Int64(calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now))!.timeIntervalSince1970)

        var have: [Key: (n: Int64, t: Tokens)] = [:], haveDay: [Day: Int64] = [:]
        var start: Int64 = 0, end: Int64 = 0
        for e in events where e.time < limit {
            if e.time >= end || e.time < start {
                let d = calendar.startOfDay(for: Date(timeIntervalSince1970: Double(e.time)))
                start = Int64(d.timeIntervalSince1970)
                end = Int64(calendar.date(byAdding: .day, value: 1, to: d)!.timeIntervalSince1970)
            }
            let k = Key(day: start, client: e.client, model: names[e.model] ?? "")
            have[k, default: (0, Tokens())].n += 1
            have[k]!.t += e.tokens
            haveDay[Day(day: start, client: e.client), default: 0] += 1
        }
        var ledgerDay: [Day: Int64] = [:]
        let dated = rows.compactMap { r in parse.date(from: r.day).map { (Int64($0.timeIntervalSince1970), r) } }.filter { $0.0 < limit }
        for (d, r) in dated { ledgerDay[Day(day: d, client: r.client), default: 0] += r.requests }
        return dated.compactMap { d, r in
            let day = Day(day: d, client: r.client)
            guard ledgerDay[day]! > haveDay[day] ?? 0 else { return nil }
            let mine = have[Key(day: d, client: r.client, model: r.model)] ?? (0, Tokens())
            guard r.requests > mine.n else { return nil }
            let t = Tokens(input: max(0, r.tokens.input - mine.t.input), output: max(0, r.tokens.output - mine.t.output),
                           cacheRead: max(0, r.tokens.cacheRead - mine.t.cacheRead), cacheWrite: max(0, r.tokens.cacheWrite - mine.t.cacheWrite))
            guard t.total > 0 else { return nil }
            return Event(time: d + 43200, session: 0, project: id(""), model: id(r.model), requests: Int32(r.requests - mine.n),
                         client: r.client, subagent: false, complete: true, backfilled: true, tokens: t)
        }.sorted { $0.time < $1.time }
    }
}
