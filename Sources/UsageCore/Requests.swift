import Foundation
import SQLite3

/// How long a request took. Kept beside the requests: most records say it, some only let it be worked out, some do neither.
struct Timing: Sendable, Equatable {
    var key: Int64
    /// Milliseconds from asking to the end of the reply.
    var took: Int64?
    /// Milliseconds to the first token, only where the client measured it.
    var first: Int64?
    /// The client did not note when it asked; counted from the last thing the model was given.
    var guess = false
}

/// One request as the log shows it.
public struct RequestRow: Identifiable, Sendable, Equatable {
    /// The request itself; its order among those of the same second.
    public var id: Int64
    public var time: Date
    public var client: Client
    public var model: String
    public var project: String
    public var projectName: String
    public var folder: String
    public var session: Int64
    public var title: String?
    public var subagent: Bool
    /// False when only the start of the reply was saved, so the output is too low.
    public var complete: Bool
    public var tokens: Tokens
    /// Nil when the model has no price.
    public var cost: Double?
    public var paid = Paid()
    /// Seconds.
    public var took: Double?
    public var first: Double?
    public var guess = false

    /// Tokens written per second, waiting included.
    public var speed: Double? { took.flatMap { $0 > 0 && complete && tokens.output > 0 ? Double(tokens.output) / $0 : nil } }
}

public struct RequestFilter: Sendable, Hashable {
    /// Whole days, both ends included.
    public var from: Date
    public var to: Date
    public var client: Client?
    public var project: String?
    public var model: String?
    public var session: Int64?
    public init(from: Date, to: Date, client: Client? = nil, project: String? = nil, model: String? = nil, session: Int64? = nil) {
        (self.from, self.to, self.client, self.project, self.model, self.session) = (from, to, client, project, model, session)
    }
}

extension Stats {
    /// Single requests, the latest first, read from the index a page at a time and never kept.
    public func requests(_ f: RequestFilter, after last: RequestRow? = nil, limit: Int) -> [RequestRow] {
        guard let index = snapshot.titles.path, var filter = condition(f) else { return [] }
        if let last { filter += " AND (e.time, e.key) < (\(Int64(last.time.timeIntervalSince1970)), \(last.id))" }
        var out: [RequestRow] = []
        try? SQLiteFile(index: index).each("""
            SELECT e.key, e.time, e.client, e.project, e.model, e.session, e.subagent, e.complete, e.input, e.output, e.cread, e.cwrite,
                e.cwrite1h, e.reasoning, t.took, t.first, t.guess, n.text
            FROM events e LEFT JOIN timings t ON t.key = e.key LEFT JOIN titles n ON n.session = e.session
            WHERE \(filter) ORDER BY e.time DESC, e.key DESC LIMIT \(limit)
            """) { st in
            func n(_ i: Int32) -> Int64 { sqlite3_column_int64(st, i) }
            func seconds(_ i: Int32) -> Double? { sqlite3_column_type(st, i) == SQLITE_NULL ? nil : Double(n(i)) / 1000 }
            // The index may already hold projects and models newer than these figures; the next pass brings them.
            guard let c = Client(rawValue: Int(n(2))), Int(n(3)) < groups.count, groups[Int(n(3))] != 0, Int(n(4)) < prices.count else { return }
            let e = Event(time: n(1), session: n(5), project: Int32(n(3)), model: Int32(n(4)), client: c, subagent: n(6) != 0, complete: n(7) != 0,
                          tokens: Tokens(input: n(8), output: n(9), cacheRead: n(10), cacheWrite: n(11), cacheWrite1h: n(12), reasoning: n(13)))
            let g = groupNames[Int(groups[Int(e.project)])], price = prices[Int(e.model)]
            var row = RequestRow(id: n(0), time: Date(timeIntervalSince1970: Double(e.time)), client: c, model: modelName(e.model), project: g.key, projectName: g.name,
                                 folder: snapshot.names[e.project] ?? "", session: e.session, title: SQLiteFile.text(st, 17), subagent: e.subagent, complete: e.complete,
                                 tokens: e.tokens, took: seconds(14), first: seconds(15), guess: n(16) != 0)
            if let price {
                row.cost = Self.amount(e, price).cost
                price.split(e, &row.paid)
            }
            out.append(row)
        }
        return out
    }

    public func requestCount(_ f: RequestFilter) -> Int {
        guard let index = snapshot.titles.path, let filter = condition(f) else { return 0 }
        var n = 0
        try? SQLiteFile(index: index).each("SELECT count(*) FROM events e WHERE \(filter)") { n = Int(sqlite3_column_int64($0, 0)) }
        return n
    }

    /// Nil when nothing can match. Holds numbers only, so there is nothing to escape.
    private func condition(_ f: RequestFilter) -> String? {
        var out = "e.time >= \(Int64(f.from.timeIntervalSince1970)) AND e.time < \(Int64(calendar.date(byAdding: .day, value: 1, to: f.to)!.timeIntervalSince1970))"
        func among(_ column: String, _ ids: [Int]) -> Bool {
            out += " AND e.\(column) IN (\(ids.map(String.init).joined(separator: ",")))"
            return !ids.isEmpty
        }
        if let c = f.client { out += " AND e.client = \(c.rawValue)" }
        if let s = f.session { out += " AND e.session = \(s)" }
        if let p = f.project, !among("project", groups.indices.filter { snapshot.names[Int32($0)] != nil && groupNames[Int(groups[$0])].key == p }) { return nil }
        if let m = f.model, !among("model", prices.indices.filter { snapshot.names[Int32($0)] != nil && modelName(Int32($0)) == m }) { return nil }
        return out
    }
}
