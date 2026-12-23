import Foundation

/// A part of a report to look into.
public enum Slice: Sendable, Hashable {
    case model(String)
    /// Midnight to six.
    case night
    /// One hour of one weekday, Monday being 0.
    case hour(weekday: Int, hour: Int)
    /// From one request to another, both included.
    case span(Date, Date)
}

/// What a slice is made of. Its parts add up to the figure it was opened from.
public struct Breakdown: Sendable {
    public struct Part: Identifiable, Sendable {
        public var id: String
        public var name: String
        public var total: Int64 = 0
        public var cost = 0.0
    }
    public var amount = Amount()
    /// What each kind of token would have cost.
    public var paid = Paid()
    /// Largest first, all of them.
    public var projects: [Part] = []
    /// The conversations that used the most, at most six.
    public var sessions: [SessionUse] = []
    public var sessionCount = 0
    public init() {}
}

public struct Paid: Sendable, Equatable {
    public var output = 0.0
    public var input = 0.0
    public var cacheWrite = 0.0
    public var cacheRead = 0.0
}

extension Stats {
    /// Looks into one part of what `report` counts for the same query.
    public func breakdown(_ q: Query, _ slice: Slice) -> Breakdown {
        var out = Breakdown()
        let from = Int64(q.from.timeIntervalSince1970), to = Int64(calendar.date(byAdding: .day, value: 1, to: q.to)!.timeIntervalSince1970)
        var span = (from, to), hours: Range<Int64>?, weekday: Int?, wantedModels: Set<Int32>?
        switch slice {
        case .model(let name): wantedModels = Set(prices.indices.map(Int32.init).filter { modelName($0) == name })
        case .night: break
        case .hour(let d, let h): (weekday, hours) = (d, h == 23 ? 23 * 3600..<Int64.max : Int64(h) * 3600..<Int64(h + 1) * 3600)
        case .span(let a, let b): span = (max(from, Int64(a.timeIntervalSince1970)), min(to, Int64(b.timeIntervalSince1970) + 1))
        }
        var parts: [Int32: (total: Int64, cost: Double)] = [:], uses: [Int64: SessionUse] = [:]
        var day: Int64 = .max, six: Int64 = 0, end: Int64 = .min, today = 0

        func add(_ e: Event) {
            if let c = q.client, e.client != c { return }
            if let m = wantedModels, !m.contains(e.model) { return }
            let group = e.backfilled ? 0 : groups[Int(e.project)]
            if let p = q.project, groupNames[Int(group)].key != p { return }
            if slice == .night || hours != nil {
                if e.time >= end || e.time < day {
                    let d = calendar.startOfDay(for: Date(timeIntervalSince1970: Double(e.time)))
                    day = Int64(d.timeIntervalSince1970)
                    six = Int64(calendar.date(byAdding: .hour, value: 6, to: d)!.timeIntervalSince1970)
                    end = Int64(calendar.date(byAdding: .day, value: 1, to: d)!.timeIntervalSince1970)
                    today = (calendar.component(.weekday, from: d) + 5) % 7
                }
                if let hours { if today != weekday || !hours.contains(e.time - day) { return } } else if e.time >= six { return }
            }
            let price = prices[Int(e.model)], a = Self.amount(e, price)
            out.amount += a
            if let price { price.split(e, &out.paid) }
            parts[group, default: (0, 0)].total += a.tokens.total
            parts[group]!.cost += a.cost
            if !e.backfilled { uses[e.session, default: SessionUse(e, groupNames[Int(group)].name)].add(e, a.cost) }
        }

        // A day's total has no hours, so it only belongs to slices that do not ask for any.
        if wantedModels != nil { for e in backfill(from, to) { add(e) } }
        snapshot.events.each(span.0, span.1, add)
        out.projects = parts.map { Breakdown.Part(id: groupNames[Int($0.key)].key, name: groupNames[Int($0.key)].name, total: $0.value.total, cost: $0.value.cost) }
            .sorted { ($0.total, $1.id) > ($1.total, $0.id) }
        out.sessionCount = uses.count
        out.sessions = titled(Array(uses.values.sorted { ($0.total, $1.id) > ($1.total, $0.id) }.prefix(6)))
        return out
    }

    func titled(_ uses: [SessionUse]) -> [SessionUse] {
        let titles = snapshot.titles.of(uses.map(\.id))
        return uses.map {
            var u = $0
            u.title = titles[u.id]
            return u
        }
    }

    func modelName(_ id: Int32) -> String { snapshot.names[id].flatMap { $0.isEmpty ? nil : $0 } ?? "未知模型" }
}

extension SessionUse {
    init(_ e: Event, _ project: String) {
        let when = Date(timeIntervalSince1970: Double(e.time))
        self.init(id: e.session, client: e.client, start: when, last: when, project: project)
    }

    mutating func add(_ e: Event, _ cost: Double) {
        total += e.tokens.total
        self.cost += cost
        requests += 1
        last = Date(timeIntervalSince1970: Double(e.time))
    }
}

extension Price {
    /// The same sum as `cost`, kind by kind.
    func split(_ e: Event, _ out: inout Paid) {
        var r = rates[0]
        if !e.backfilled { for x in rates where e.tokens.prompt > x.over { r = x } }
        let t = e.tokens, hour = e.client == .claude ? t.cacheWrite1h : 0
        out.output += Double(t.output) * r.output / 1e6
        out.input += Double(t.input) * r.input / 1e6
        out.cacheWrite += (Double(t.cacheWrite - hour) * r.cacheWrite + Double(hour) * r.input * 2) / 1e6
        out.cacheRead += Double(t.cacheRead) * r.cacheRead / 1e6
    }
}
