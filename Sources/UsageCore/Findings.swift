import Foundation

/// What stands out in the chosen days. Every one is counted from single requests; what cannot be told is nil.
public struct Findings: Sendable {
    public struct Riser: Sendable {
        public var name: String
        public var now: Int64
        public var before: Int64
    }
    public struct Stretch: Sendable, Equatable {
        public var start: Date
        public var end: Date
        /// Between the two times as a clock shows them.
        public var minutes: Int { Int(end.timeIntervalSince1970) / 60 - Int(start.timeIntervalSince1970) / 60 }
    }
    public var total: Int64 = 0
    /// The same number of days just before. When the last day is today, it stops at the same time of day too.
    public var before: Int64?
    /// Dollars at API prices for the same two stretches.
    public var cost = 0.0
    public var beforeCost: Double?
    /// Share of what was sent that came from cache, in the stretch before.
    public var beforeHitRate: Double?
    /// Since the first of the month, and last month up to the same day and time. Nil when not asked for, the second
    /// also when the records do not reach back to the start of last month.
    public var month: (tokens: Int64, cost: Double)?
    public var lastMonth: (tokens: Int64, cost: Double)?
    /// The project that gained most over those days.
    public var riser: Riser?
    /// Every project that changed, the largest change first, at most eight.
    public var movers: [Riser] = []
    /// The longest run of requests without a pause of more than 15 minutes.
    public var stretch: Stretch?
    /// The conversation that would have cost the most at API prices.
    public var dearest: SessionUse?
    /// That one and the next ones, at most six.
    public var dear: [SessionUse] = []
    /// The conversations that used the most tokens, at most six.
    public var large: [SessionUse] = []
    /// Share of the tokens used between midnight and six.
    public var night: Double?
    public init() {}
}

extension Stats {
    static let pause: Int64 = 15 * 60

    public func findings(_ q: Query, months: Bool = false, now: Date = Date()) -> Findings {
        var out = Findings()
        let from = Int64(q.from.timeIntervalSince1970), to = Int64(calendar.date(byAdding: .day, value: 1, to: q.to)!.timeIntervalSince1970)
        func wanted(_ e: Event) -> Bool {
            if let c = q.client, e.client != c { return false }
            if let p = q.project, groupNames[e.backfilled ? 0 : Int(groups[Int(e.project)])].key != p { return false }
            return true
        }

        var projects: [Int32: Int64] = [:], sessions: [Int64: SessionUse] = [:]
        var known: Int64 = 0, late: Int64 = 0, run: (from: Int64, to: Int64)?, best: (from: Int64, to: Int64)?
        var day: Int64 = .max, six: Int64 = 0, end: Int64 = .min
        func cost(_ e: Event) -> Double { Self.amount(e, prices[Int(e.model)]).cost }
        for e in backfill(from, to) where wanted(e) {
            out.total += e.tokens.total
            out.cost += cost(e)
        }
        if months {
            func since(_ a: Date, _ b: Date) -> (Int64, Double) {
                let a = Int64(a.timeIntervalSince1970), b = Int64(b.timeIntervalSince1970)
                var tokens: Int64 = 0, sum = 0.0
                func add(_ e: Event) {
                    guard wanted(e) else { return }
                    tokens += e.tokens.total
                    sum += cost(e)
                }
                backfill(a, b).forEach(add)
                snapshot.events.each(a, b, add)
                return (tokens, sum)
            }
            let first = calendar.dateInterval(of: .month, for: now)!.start, last = calendar.date(byAdding: .month, value: -1, to: first)!
            out.month = since(first, calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!)
            if firstDay <= last { out.lastMonth = since(last, calendar.date(byAdding: .month, value: -1, to: now)!) }
        }
        snapshot.events.each(from, to) { e in
            guard wanted(e) else { return }
            let n = e.tokens.total
            out.total += n
            known += n
            projects[groups[Int(e.project)], default: 0] += n
            if e.time >= end || e.time < day {
                let d = calendar.startOfDay(for: Date(timeIntervalSince1970: Double(e.time)))
                day = Int64(d.timeIntervalSince1970)
                six = Int64(calendar.date(byAdding: .hour, value: 6, to: d)!.timeIntervalSince1970)
                end = Int64(calendar.date(byAdding: .day, value: 1, to: d)!.timeIntervalSince1970)
            }
            if e.time < six { late += n }
            let c = cost(e)
            out.cost += c
            sessions[e.session, default: SessionUse(e, groupNames[Int(groups[Int(e.project)])].name)].add(e, c)
            if let r = run, e.time - r.to <= Self.pause { run = (r.from, e.time) } else { run = (e.time, e.time) }
            if run!.to - run!.from > (best.map { $0.to - $0.from } ?? 0) { best = run }
        }
        if known > 0 { out.night = Double(late) / Double(known) }
        out.stretch = best.map { .init(start: Date(timeIntervalSince1970: Double($0.from)), end: Date(timeIntervalSince1970: Double($0.to))) }
        out.dear = titled(Array(sessions.values.sorted { ($0.cost, $0.total, $1.id) > ($1.cost, $1.total, $0.id) }.prefix(6)))
        out.dearest = out.dear.first
        out.large = titled(Array(sessions.values.sorted { ($0.total, $1.id) > ($1.total, $0.id) }.prefix(6)))

        // Without a full stretch of history before it there is nothing fair to compare with.
        let n = calendar.dateComponents([.day], from: q.from, to: q.to).day! + 1
        let start = calendar.date(byAdding: .day, value: -n, to: q.from)!
        guard firstDay <= start else { return out }
        let stop = q.to == calendar.startOfDay(for: now) ? calendar.date(byAdding: .day, value: -n, to: now)! : q.from
        let a = Int64(start.timeIntervalSince1970), b = Int64(stop.timeIntervalSince1970)
        var before: Int64 = 0, earlier: [Int32: Int64] = [:]
        var beforeCost = 0.0, sent = Tokens()
        for e in backfill(a, b) where wanted(e) {
            before += e.tokens.total
            beforeCost += cost(e)
            sent += e.tokens
        }
        snapshot.events.each(a, b) { e in
            guard wanted(e) else { return }
            before += e.tokens.total
            beforeCost += cost(e)
            sent += e.tokens
            earlier[groups[Int(e.project)], default: 0] += e.tokens.total
        }
        out.before = before
        out.beforeCost = beforeCost
        out.beforeHitRate = sent.hitRate
        if q.project == nil {
            let all = Set(projects.keys).union(earlier.keys).map { Findings.Riser(name: groupNames[Int($0)].name, now: projects[$0] ?? 0, before: earlier[$0] ?? 0) }
            out.movers = Array(all.filter { $0.now != $0.before }.sorted { (abs($0.now - $0.before), $1.name) > (abs($1.now - $1.before), $0.name) }.prefix(8))
            out.riser = all.filter { $0.now > $0.before }.max { ($0.now - $0.before, $1.name) < ($1.now - $1.before, $0.name) }
        }
        return out
    }
}
