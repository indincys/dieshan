import Foundation

public struct Amount: Sendable, Equatable {
    public var tokens = Tokens()
    public var requests = 0
    /// Dollars at API prices, for the requests whose model has a price.
    public var cost = 0.0
    /// What caching took off that.
    public var saved = 0.0
    public var unpriced = 0

    public init(tokens: Tokens = Tokens(), requests: Int = 0) {
        self.tokens = tokens
        self.requests = requests
    }

    static func += (a: inout Amount, b: Amount) {
        a.tokens += b.tokens
        a.requests += b.requests
        a.cost += b.cost
        a.saved += b.saved
        a.unpriced += b.unpriced
    }
}

public struct Bar: Identifiable, Sendable {
    public var id: Int
    public var title: String
    public var tick: String?
    public var tokens: [Client: Int64] = [:]
    public var cost: [Client: Double] = [:]
    public var kinds = Tokens()
}

public struct SessionUse: Identifiable, Sendable {
    public var id: Int64
    /// Nil when the client recorded none.
    public var title: String?
    public var client: Client
    public var total: Int64 = 0
    public var cost = 0.0
    /// First request within the days asked about.
    public var start: Date
}

public struct Row: Identifiable, Sendable {
    public var id: String
    public var name: String
    public var detail: String
    public var amount = Amount()
    public var clients: [Client: Int64] = [:]
    public var sessions = 0
    public var activeMinutes = 0
    public var last: Date = .distantPast
    public var price: Price?
    /// The three conversations that used the most; only for projects.
    public var top: [SessionUse] = []

    // Sort keys for tables.
    public var total: Int64 { amount.tokens.total }
    public var output: Int64 { amount.tokens.output }
    public var cost: Double { amount.cost }
    public var hitRate: Double { amount.tokens.hitRate ?? -1 }
    public var requests: Int { amount.requests }
}

public struct Query: Sendable, Equatable {
    /// Whole days, both ends included.
    public var from: Date
    public var to: Date
    public var project: String?
    public var client: Client?
    public init(from: Date, to: Date, project: String? = nil, client: Client? = nil) {
        self.from = from
        self.to = to
        self.project = project
        self.client = client
    }
}

public struct Report: Sendable {
    public var amount = Amount()
    public var clients: [Client: Amount] = [:]
    public var bars: [Bar] = []
    public var barUnit = ""
    public var projects: [Row] = []
    public var models: [Row] = []
    public var tools: [(name: String, count: Int)] = []
    public var toolCalls = 0
    public var sessions = 0
    public var activeMinutes = 0
    /// Days with any record.
    public var activeDays = 0
    public var subagent: Int64 = 0
    public var longestPrompt: Int64 = 0
    /// Tokens by weekday (Monday first) and hour.
    public var rhythm = [[Int64]](repeating: [Int64](repeating: 0, count: 24), count: 7)
    /// The part known only by day.
    public var backfilled = Amount()
    /// Requests whose reply was only partly saved.
    public var incomplete = 0
    public init() {}
}

public struct DayTotal: Sendable {
    public var tokens: Int64 = 0
    public var cost = 0.0
    public var backfilled: Int64 = 0
}

/// Today at a glance, and how it compares.
public struct Today: Sendable {
    public var amount = Amount()
    public var sessions = 0
    public var activeMinutes = 0
    /// Quarter hours of the day.
    public var slots: [[Client: Int64]] = Array(repeating: [:], count: 96)
    public var projects: [Row] = []
    public var models: [Row] = []
    /// Days in a row with any work, counting today once it has some.
    public var streak = 0
    public var longestStreak = 0
    /// The best day other than today.
    public var previousBest: (day: Date, total: Int64)?
    /// Average of the last 7 days up to this time of day; nil without a full week of history.
    public var usualByNow: Int64?
    public init() {}
}

public struct Coverage: Identifiable, Sendable {
    public var id: Client
    public var files = 0
    public var requests = 0
    public var total: Int64 = 0
    public var first: Date?
    public var last: Date?
    public var incomplete = 0
    public var backfilledRequests = 0
    public var backfilledTotal: Int64 = 0
}

/// An immutable view over every request. Everything shown is summed from single requests, so any combination
/// of days, project and client is exact.
public struct Stats: Sendable {
    let snapshot: Snapshot
    let calendar: Calendar
    private let projects: [Int32: ProjectName]
    private let groups: [Int32]
    private let groupNames: [ProjectName]
    private let prices: [Price?]
    /// Every day with records, and the totals the calendar shows.
    public let days: [Date: DayTotal]

    public init(_ s: Snapshot, prices list: PriceList, home: String, calendar: Calendar = .current) {
        snapshot = s
        self.calendar = calendar
        let size = Int(s.names.keys.max() ?? 0) + 1
        var used = [Bool](repeating: false, count: size)
        for e in s.events { used[Int(e.project)] = true }
        for t in s.tools { used[Int(t.project)] = true }
        projects = ProjectName.resolve(s.names.filter { used[Int($0.key)] }, home: home)
        var index: [String: Int32] = [:], names: [ProjectName] = [.backfilled]
        var groups = [Int32](repeating: 0, count: size)
        for (id, p) in projects {
            if index[p.key] == nil {
                index[p.key] = Int32(names.count)
                names.append(p)
            }
            groups[Int(id)] = index[p.key]!
        }
        self.groups = groups
        groupNames = names
        var prices = [Price?](repeating: nil, count: size)
        for (id, name) in s.names { prices[Int(id)] = list.price(name) }
        self.prices = prices

        var days: [Date: DayTotal] = [:]
        var day = Date.distantPast, end: Int64 = .min
        for e in s.backfill + s.events {
            if e.time >= end || Double(e.time) < day.timeIntervalSince1970 {
                day = calendar.startOfDay(for: Date(timeIntervalSince1970: Double(e.time)))
                end = Int64(calendar.date(byAdding: .day, value: 1, to: day)!.timeIntervalSince1970)
            }
            var d = days[day] ?? DayTotal()
            d.tokens += e.tokens.total
            d.cost += Self.amount(e, prices[Int(e.model)]).cost
            if e.backfilled { d.backfilled += e.tokens.total }
            days[day] = d
        }
        self.days = days
    }

    public var firstDay: Date { days.keys.min() ?? calendar.startOfDay(for: Date()) }

    private static func amount(_ e: Event, _ price: Price?) -> Amount {
        var a = Amount(tokens: e.tokens, requests: Int(e.requests))
        if let p = price {
            let c = p.cost(e.tokens, claude: e.client == .claude, backfilled: e.backfilled)
            a.cost = c.cost
            a.saved = c.uncachedPrompt - c.prompt
        } else {
            a.unpriced = Int(e.requests)
        }
        return a
    }

    /// Events are sorted, so a range of days is a slice.
    private func slice(_ all: [Event], _ from: Int64, _ to: Int64) -> ArraySlice<Event> {
        func lower(_ t: Int64) -> Int {
            var a = 0, b = all.count
            while a < b {
                let m = (a + b) / 2
                if all[m].time < t { a = m + 1 } else { b = m }
            }
            return a
        }
        return all[lower(from)..<lower(to)]
    }

    public func report(_ q: Query) -> Report {
        var r = Report()
        let from = Int64(q.from.timeIntervalSince1970)
        let to = Int64(calendar.date(byAdding: .day, value: 1, to: q.to)!.timeIntervalSince1970)
        let edges = bars(q.from, q.to)
        r.bars = edges.bars
        r.barUnit = edges.unit

        struct Pair: Hashable { var a: Int32; var b: Int64 }
        var projectAmounts = [Int32: Row](), modelAmounts = [Int32: Row]()
        var sessions = Set<Int64>(), slots = Set<Int64>(), seenDays = Set<Int64>()
        var projectSessions = [Pair: SessionUse](), projectSlots = Set<Pair>()
        var dayStart: Int64 = .max, dayEnd: Int64 = .min, weekday = 0

        func add(_ e: Event, bar: Int?) {
            let group = e.backfilled ? 0 : groups[Int(e.project)]
            if let p = q.project, groupNames[Int(group)].key != p { return }
            if let c = q.client, e.client != c { return }
            let a = Self.amount(e, prices[Int(e.model)])
            let total = e.tokens.total
            r.amount += a
            r.clients[e.client, default: Amount()] += a
            if let bar {
                r.bars[bar].tokens[e.client, default: 0] += total
                r.bars[bar].cost[e.client, default: 0] += a.cost
                r.bars[bar].kinds += e.tokens
            }
            if e.time >= dayEnd || e.time < dayStart {
                let d = calendar.startOfDay(for: Date(timeIntervalSince1970: Double(e.time)))
                dayStart = Int64(d.timeIntervalSince1970)
                dayEnd = Int64(calendar.date(byAdding: .day, value: 1, to: d)!.timeIntervalSince1970)
                weekday = (calendar.component(.weekday, from: d) + 5) % 7
                seenDays.insert(dayStart)
            }
            let when = Date(timeIntervalSince1970: Double(e.time))
            let n = groupNames[Int(group)]
            projectAmounts[group, default: Row(id: n.key, name: n.name, detail: n.detail)].add(a, e.client, when)
            let m = snapshot.names[e.model].flatMap { $0.isEmpty ? nil : $0 } ?? "未知模型"
            modelAmounts[e.model, default: Row(id: m, name: m, detail: "", price: prices[Int(e.model)])].add(a, e.client, when)
            if e.backfilled {
                r.backfilled += a
                return
            }
            if !e.complete { r.incomplete += 1 }
            if e.subagent { r.subagent += total }
            r.longestPrompt = max(r.longestPrompt, e.tokens.prompt)
            r.rhythm[weekday][min(23, Int((e.time - dayStart) / 3600))] += total
            let slot = e.time / 300
            sessions.insert(e.session)
            slots.insert(slot)
            var use = projectSessions[Pair(a: group, b: e.session)] ?? SessionUse(id: e.session, client: e.client, start: when)
            use.total += total
            use.cost += a.cost
            projectSessions[Pair(a: group, b: e.session)] = use
            projectSlots.insert(Pair(a: group, b: slot))
        }

        var bar = 0
        func place(_ t: Int64) -> Int {
            if t < edges.starts[bar] { bar = 0 }
            while bar + 1 < edges.starts.count, t >= edges.starts[bar + 1] { bar += 1 }
            return bar
        }
        // A backfilled day has no hours to be placed on.
        for e in slice(snapshot.backfill, from, to) { add(e, bar: edges.hourly ? nil : place(e.time)) }
        for e in slice(snapshot.events, from, to) { add(e, bar: place(e.time)) }

        for (group, uses) in Dictionary(grouping: projectSessions, by: \.key.a) {
            projectAmounts[group]!.sessions = uses.count
            projectAmounts[group]!.top = uses.map(\.value).sorted { ($0.total, $1.id) > ($1.total, $0.id) }.prefix(3).map {
                var use = $0
                use.title = snapshot.titles[use.id]
                return use
            }
        }
        for p in projectSlots { projectAmounts[p.a]!.activeMinutes += 5 }
        r.projects = projectAmounts.values.sorted { ($0.total, $1.id) > ($1.total, $0.id) }
        r.models = modelAmounts.values.sorted { ($0.total, $1.id) > ($1.total, $0.id) }
        r.sessions = sessions.count
        r.activeMinutes = slots.count * 5
        r.activeDays = seenDays.count

        var tools: [Int32: Int] = [:]
        for t in snapshot.tools where t.day >= from && t.day < to {
            if let c = q.client, t.client != c { continue }
            if let p = q.project, projects[t.project]?.key != p { continue }
            tools[t.name, default: 0] += t.count
        }
        r.tools = tools.map { (snapshot.names[$0.key] ?? "?", $0.value) }.sorted { ($0.1, $1.0) > ($1.1, $0.0) }
        r.toolCalls = tools.values.reduce(0, +)
        return r
    }

    private func bars(_ from: Date, _ to: Date) -> (starts: [Int64], bars: [Bar], unit: String, hourly: Bool) {
        var dates: [Date] = [], bars: [Bar] = []
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "zh_CN")
        func name(_ d: Date, _ format: String) -> String {
            f.dateFormat = format
            return f.string(from: d)
        }
        func add(_ d: Date, _ title: String, _ tick: String?) {
            dates.append(d)
            bars.append(Bar(id: bars.count, title: title, tick: tick))
        }
        let n = calendar.dateComponents([.day], from: from, to: to).day! + 1
        var unit = "每天"
        if n == 1 {
            unit = "每小时"
            for h in 0..<24 {
                add(calendar.date(byAdding: .hour, value: h, to: from)!, String(format: "%02d:00–%02d:00", h, h + 1), h % 3 == 0 ? "\(h) 时" : nil)
            }
        } else if n <= 62 {
            for i in 0..<n {
                let d = calendar.date(byAdding: .day, value: i, to: from)!
                let tick = n <= 10 ? name(d, "EEE d日") : (n - 1 - i) % 7 == 0 ? name(d, "M/d") : nil
                add(d, name(d, "M月d日 EEE"), tick)
            }
        } else {
            unit = "每周"
            var month = -1
            var d = calendar.dateInterval(of: .weekOfYear, for: from)!.start
            while d <= to {
                let m = calendar.component(.month, from: d)
                let end = calendar.date(byAdding: .day, value: 6, to: d)!
                add(d, name(d, "M月d日") + "–" + name(end, "M月d日"), m == month ? nil : "\(m) 月")
                month = m
                d = calendar.date(byAdding: .weekOfYear, value: 1, to: d)!
            }
        }
        return (dates.map { Int64($0.timeIntervalSince1970) }, bars, unit, n == 1)
    }

    public func today(now: Date = Date()) -> Today {
        var out = Today()
        let today = calendar.startOfDay(for: now)
        let r = report(Query(from: today, to: today))
        out.amount = r.amount
        out.sessions = r.sessions
        out.activeMinutes = r.activeMinutes
        out.projects = r.projects
        out.models = r.models

        let start = Int64(today.timeIntervalSince1970), time = Int64(now.timeIntervalSince1970)
        for e in slice(snapshot.events, start, .max) {
            out.slots[min(95, Int((e.time - start) / 900))][e.client, default: 0] += e.tokens.total
        }

        // Compared with the same hours of the last seven days, not with whole days.
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: today)!
        if firstDay <= weekAgo {
            var sum: Int64 = 0
            for i in 1...7 {
                let d = Int64(calendar.date(byAdding: .day, value: -i, to: today)!.timeIntervalSince1970)
                for e in slice(snapshot.events, d, d + time - start) { sum += e.tokens.total }
            }
            out.usualByNow = sum / 7
        }

        for (d, n) in days where d != today && n.tokens > out.previousBest?.total ?? 0 { out.previousBest = (d, n.tokens) }
        func before(_ d: Date) -> Date { calendar.date(byAdding: .day, value: -1, to: d)! }
        var d = days[today] == nil ? before(today) : today
        while days[d] != nil {
            out.streak += 1
            d = before(d)
        }
        var run = 0, last: Date?
        for day in days.keys.sorted() {
            run = last == before(day) ? run + 1 : 1
            last = day
            out.longestStreak = max(out.longestStreak, run)
        }
        return out
    }

    public func coverage() -> [Coverage] {
        var out = Dictionary(uniqueKeysWithValues: Client.allCases.map { ($0, Coverage(id: $0)) })
        for e in snapshot.events {
            let t = Date(timeIntervalSince1970: Double(e.time))
            out[e.client]!.requests += 1
            out[e.client]!.total += e.tokens.total
            if !e.complete { out[e.client]!.incomplete += 1 }
            if out[e.client]!.first == nil { out[e.client]!.first = t }
            out[e.client]!.last = t
        }
        for e in snapshot.backfill {
            out[e.client]!.backfilledRequests += Int(e.requests)
            out[e.client]!.backfilledTotal += e.tokens.total
        }
        for (c, n) in snapshot.files { out[c]!.files = n }
        return Client.allCases.map { out[$0]! }.filter { $0.requests + $0.backfilledRequests > 0 }
    }
}

private extension Row {
    mutating func add(_ a: Amount, _ c: Client, _ t: Date) {
        amount += a
        clients[c, default: 0] += a.tokens.total
        last = max(last, t)
    }
}
