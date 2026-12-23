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
    /// The whole days it covers; nil for an hour.
    public var days: ClosedRange<Date>?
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
    public var requests = 0
    /// First and last request within what was asked about.
    public var start: Date
    public var last: Date
    public var project = ""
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
    /// The six conversations that used the most; only for projects.
    public var top: [SessionUse] = []
    /// Tokens in each bar of the report.
    public var trend: [Int64] = []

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
    public var subagentCost = 0.0
    /// What each kind of token would have cost.
    public var paid = Paid()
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
    public var toolCalls = 0
    /// Tokens used by subagents.
    public var subagent: Int64 = 0
    /// Quarter hours of the day.
    public var slots: [[Client: Int64]] = Array(repeating: [:], count: 96)
    /// When each hundred million of the day was reached.
    public var lanterns: [Date] = []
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
    let groups: [Int32]
    let groupNames: [ProjectName]
    let prices: [Price?]
    /// Every day with records, and the totals the calendar shows.
    public let days: [Date: DayTotal]
    /// Everything ever recorded, by project.
    public let projectTotals: [String: Int64]

    /// What the filed requests of each day add up to. They no longer change, so the next `Stats` can take them over.
    private let settled: DaySums
    private let latest: DaySums

    public init(_ s: Snapshot, prices list: PriceList, home: String, calendar: Calendar = .current, after old: Stats? = nil) {
        snapshot = s
        self.calendar = calendar
        let size = Int(s.names.keys.max() ?? 0) + 1
        var used = [Bool](repeating: false, count: size)
        var prices = [Price?](repeating: nil, count: size)
        for (id, name) in s.names { prices[Int(id)] = list.price(name) }
        self.prices = prices
        var settled = DaySums(), latest = DaySums(), start = 0
        if let old, old.calendar == calendar, old.snapshot.events.sharesFile(with: s.events), old.snapshot.events.filed <= s.events.filed,
           zip(old.prices, prices).allSatisfy(==) {
            settled = old.settled
            start = old.snapshot.events.filed
        }
        s.events.eachFiled(from: start) { settled.add($0, prices[Int($0.model)], calendar) }
        s.events.eachLatest { latest.add($0, prices[Int($0.model)], calendar) }
        self.settled = settled
        self.latest = latest
        for c in [settled, latest] { for k in c.sums.keys { used[Int(k.project)] = true } }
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

        var days: [Date: DayTotal] = [:], totals = [Int64](repeating: 0, count: names.count)
        for e in s.backfill {
            let day = calendar.startOfDay(for: Date(timeIntervalSince1970: Double(e.time)))
            days[day, default: DayTotal()].tokens += e.tokens.total
            days[day]!.cost += Self.amount(e, prices[Int(e.model)]).cost
            days[day]!.backfilled += e.tokens.total
            totals[0] += e.tokens.total
        }
        for c in [settled, latest] {
            for (k, v) in c.sums {
                let day = Date(timeIntervalSince1970: Double(k.day))
                days[day, default: DayTotal()].tokens += v.total
                days[day]!.cost += v.cost
                totals[Int(groups[Int(k.project)])] += v.total
            }
        }
        self.days = days
        projectTotals = Dictionary(zip(names.map(\.key), totals), uniquingKeysWith: +)
    }

    public struct Share: Sendable, Equatable {
        public var tokens: Int64 = 0
        public var cost = 0.0
    }

    /// What each client used over the days and project of a query, whichever client it names. From the daily sums, so it costs next to nothing.
    public func shares(_ q: Query) -> [Client: Share] {
        let from = Int64(q.from.timeIntervalSince1970), to = Int64(calendar.date(byAdding: .day, value: 1, to: q.to)!.timeIntervalSince1970)
        var out: [Client: Share] = [:]
        func add(_ c: Client, _ tokens: Int64, _ cost: Double) {
            out[c, default: Share()].tokens += tokens
            out[c]!.cost += cost
        }
        for part in [settled, latest] {
            for (k, v) in part.sums where k.day >= from && k.day < to && (q.project == nil || groupNames[Int(groups[Int(k.project)])].key == q.project) { add(k.client, v.total, v.cost) }
        }
        for e in snapshot.backfill where e.time >= from && e.time < to && (q.project == nil || groupNames[0].key == q.project) {
            add(e.client, e.tokens.total, Self.amount(e, prices[Int(e.model)]).cost)
        }
        return out
    }

    public var firstDay: Date { days.keys.min() ?? calendar.startOfDay(for: Date()) }

    static func amount(_ e: Event, _ price: Price?) -> Amount {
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

    func backfill(_ from: Int64, _ to: Int64) -> [Event] { snapshot.backfill.filter { $0.time >= from && $0.time < to } }

    public func report(_ q: Query) -> Report {
        var r = Report()
        let from = Int64(q.from.timeIntervalSince1970)
        let to = Int64(calendar.date(byAdding: .day, value: 1, to: q.to)!.timeIntervalSince1970)
        let edges = bars(q.from, q.to)
        r.bars = edges.bars
        r.barUnit = edges.unit

        // Plain arrays by number instead of dictionaries: a long range holds half a million requests.
        struct Tally {
            var amount = Amount()
            var clients = [Int64](repeating: 0, count: Self.kinds)
            var met = [Bool](repeating: false, count: Self.kinds)
            var last: Int64 = .min
            static let kinds = (Client.allCases.map(\.rawValue).max() ?? 0) + 1
            mutating func add(_ a: Amount, _ e: Event) {
                amount += a
                clients[e.client.rawValue] += a.tokens.total
                met[e.client.rawValue] = true
                last = max(last, e.time)
            }
        }
        struct Pair: Hashable { var a: Int32; var b: Int64 }
        let kinds = Tally.kinds, count = r.bars.count
        var byProject = [Tally?](repeating: nil, count: groupNames.count), byModel = [Tally?](repeating: nil, count: prices.count)
        var byClient = [Amount?](repeating: nil, count: kinds)
        var barTokens = [Int64](repeating: 0, count: count * kinds), barCost = [Double](repeating: 0, count: count * kinds), barMet = [Bool](repeating: false, count: count * kinds)
        var trends = [Int64](repeating: 0, count: count * groupNames.count)
        var uses: [SessionUse] = [], useOf: [Pair: Int] = [:]
        var slot: Int64 = .min, slots = 0, projectSlot = [Int64](repeating: .min, count: groupNames.count), projectSlots = [Int](repeating: 0, count: groupNames.count)
        var dayStart: Int64 = .max, dayEnd: Int64 = .min, weekday = 0, seenDays = Set<Int64>()
        let only = q.project.map { p in groupNames.map { $0.key == p } }

        func add(_ e: Event, bar: Int?) {
            let group = e.backfilled ? 0 : Int(groups[Int(e.project)])
            if let only, !only[group] { return }
            if let c = q.client, e.client != c { return }
            let price = prices[Int(e.model)], a = Self.amount(e, price), total = e.tokens.total, client = e.client.rawValue
            r.amount += a
            if let price { price.split(e, &r.paid) }
            byClient[client, default: Amount()] += a
            if let bar {
                let i = bar * kinds + client
                barTokens[i] += total
                barCost[i] += a.cost
                barMet[i] = true
                r.bars[bar].kinds += e.tokens
                trends[group * count + bar] += total
            }
            if e.time >= dayEnd || e.time < dayStart {
                let d = calendar.startOfDay(for: Date(timeIntervalSince1970: Double(e.time)))
                dayStart = Int64(d.timeIntervalSince1970)
                dayEnd = Int64(calendar.date(byAdding: .day, value: 1, to: d)!.timeIntervalSince1970)
                weekday = (calendar.component(.weekday, from: d) + 5) % 7
                seenDays.insert(dayStart)
            }
            byProject[group, default: Tally()].add(a, e)
            byModel[Int(e.model), default: Tally()].add(a, e)
            if e.backfilled {
                r.backfilled += a
                return
            }
            if !e.complete { r.incomplete += 1 }
            if e.subagent {
                r.subagent += total
                r.subagentCost += a.cost
            }
            r.longestPrompt = max(r.longestPrompt, e.tokens.prompt)
            r.rhythm[weekday][min(23, Int((e.time - dayStart) / 3600))] += total
            // Requests come in order of time, so a new five minutes is one that differs from the last.
            let five = e.time / 300
            if five != slot { (slot, slots) = (five, slots + 1) }
            if five != projectSlot[group] { (projectSlot[group], projectSlots[group]) = (five, projectSlots[group] + 1) }
            let key = Pair(a: Int32(group), b: e.session)
            let i = useOf[key] ?? {
                uses.append(SessionUse(e, groupNames[group].name))
                useOf[key] = uses.count - 1
                return uses.count - 1
            }()
            uses[i].add(e, a.cost)
        }

        var bar = 0
        func place(_ t: Int64) -> Int {
            if t < edges.starts[bar] { bar = 0 }
            while bar + 1 < edges.starts.count, t >= edges.starts[bar + 1] { bar += 1 }
            return bar
        }
        // A backfilled day has no hours to be placed on.
        for e in backfill(from, to) { add(e, bar: edges.hourly ? nil : place(e.time)) }
        snapshot.events.each(from, to) { add($0, bar: place($0.time)) }

        for c in Client.allCases {
            if let a = byClient[c.rawValue] { r.clients[c] = a }
            for b in 0..<count where barMet[b * kinds + c.rawValue] {
                r.bars[b].tokens[c] = barTokens[b * kinds + c.rawValue]
                r.bars[b].cost[c] = barCost[b * kinds + c.rawValue]
            }
        }
        func fill(_ row: inout Row, _ t: Tally) {
            row.amount = t.amount
            for c in Client.allCases where t.met[c.rawValue] { row.clients[c] = t.clients[c.rawValue] }
            row.last = Date(timeIntervalSince1970: Double(t.last))
        }
        var most = [[Int]](repeating: [], count: groupNames.count)
        for (key, i) in useOf { most[Int(key.a)].append(i) }
        for (g, t) in byProject.enumerated() {
            guard let t else { continue }
            let n = groupNames[g]
            var row = Row(id: n.key, name: n.name, detail: n.detail, trend: Array(trends[g * count..<(g + 1) * count]))
            fill(&row, t)
            row.sessions = most[g].count
            row.top = most[g].map { uses[$0] }.sorted { ($0.total, $1.id) > ($1.total, $0.id) }.prefix(6).map { $0 }
            row.activeMinutes = projectSlots[g] * 5
            r.projects.append(row)
        }
        let titles = snapshot.titles.of(r.projects.flatMap { $0.top.map(\.id) })
        for p in r.projects.indices { for i in r.projects[p].top.indices { r.projects[p].top[i].title = titles[r.projects[p].top[i].id] } }
        for (m, t) in byModel.enumerated() {
            guard let t else { continue }
            let n = modelName(Int32(m))
            var row = Row(id: n, name: n, detail: "", price: prices[m])
            fill(&row, t)
            r.models.append(row)
        }
        r.projects.sort { ($0.total, $1.id) > ($1.total, $0.id) }
        r.models.sort { ($0.total, $1.id) > ($1.total, $0.id) }
        r.sessions = Set(useOf.keys.map(\.b)).count
        r.activeMinutes = slots * 5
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
        func add(_ d: Date, _ title: String, _ tick: String?, days: ClosedRange<Date>? = nil) {
            dates.append(d)
            bars.append(Bar(id: bars.count, title: title, tick: tick, days: days))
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
                add(d, name(d, "M月d日 EEE"), tick, days: d...d)
            }
        } else {
            unit = "每周"
            var month = -1
            var d = calendar.dateInterval(of: .weekOfYear, for: from)!.start
            while d <= to {
                let m = calendar.component(.month, from: d)
                let end = calendar.date(byAdding: .day, value: 6, to: d)!
                add(d, name(d, "M月d日") + "–" + name(end, "M月d日"), m == month ? nil : "\(m) 月", days: max(d, from)...max(d, from, min(end, to)))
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
        out.toolCalls = r.toolCalls
        out.subagent = r.subagent
        out.projects = r.projects
        out.models = r.models

        let start = Int64(today.timeIntervalSince1970), time = Int64(now.timeIntervalSince1970)
        var sum: Int64 = 0
        snapshot.events.each(start) { e in
            sum += e.tokens.total
            while sum / Milestone.lantern > out.lanterns.count { out.lanterns.append(Date(timeIntervalSince1970: Double(e.time))) }
            out.slots[min(95, Int((e.time - start) / 900))][e.client, default: 0] += e.tokens.total
        }

        // Compared with the same hours of the last seven days, not with whole days.
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: today)!
        if firstDay <= weekAgo {
            var sum: Int64 = 0
            for i in 1...7 {
                let d = Int64(calendar.date(byAdding: .day, value: -i, to: today)!.timeIntervalSince1970)
                snapshot.events.each(d, d + time - start) { sum += $0.tokens.total }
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
        for c in [settled, latest] {
            for (k, v) in c.sums {
                let a = Date(timeIntervalSince1970: Double(v.first)), b = Date(timeIntervalSince1970: Double(v.last))
                out[k.client]!.requests += v.requests
                out[k.client]!.total += v.total
                out[k.client]!.incomplete += v.incomplete
                out[k.client]!.first = min(out[k.client]!.first ?? a, a)
                out[k.client]!.last = max(out[k.client]!.last ?? b, b)
            }
        }
        for e in snapshot.backfill {
            out[e.client]!.backfilledRequests += Int(e.requests)
            out[e.client]!.backfilledTotal += e.tokens.total
        }
        for (c, n) in snapshot.files { out[c]!.files = n }
        return Client.allCases.map { out[$0]! }.filter { $0.requests + $0.backfilledRequests > 0 }
    }
}

private extension Array {
    /// Like a dictionary's: the element, or a new one where there is none yet.
    subscript<T>(i: Int, default new: @autoclosure () -> T) -> T where Element == T? {
        get { self[i] ?? new() }
        _modify {
            if self[i] == nil { self[i] = new() }
            yield &self[i]!
        }
    }
}

/// Totals by day, client and project: a couple of thousand entries where there are half a million requests.
struct DaySums: Sendable {
    struct Key: Hashable {
        var day: Int64
        var client: Client
        var project: Int32
    }
    struct Sum {
        var total: Int64 = 0
        var cost = 0.0
        var requests = 0
        var incomplete = 0
        var first: Int64 = .max
        var last: Int64 = .min
    }
    private(set) var sums: [Key: Sum] = [:]
    private var day: Int64 = .max
    private var end: Int64 = .min

    mutating func add(_ e: Event, _ price: Price?, _ calendar: Calendar) {
        if e.time >= end || e.time < day {
            let d = calendar.startOfDay(for: Date(timeIntervalSince1970: Double(e.time)))
            day = Int64(d.timeIntervalSince1970)
            end = Int64(calendar.date(byAdding: .day, value: 1, to: d)!.timeIntervalSince1970)
        }
        let cost = Stats.amount(e, price).cost
        func add(_ s: inout Sum) {
            s.total += e.tokens.total
            s.cost += cost
            s.requests += 1
            if !e.complete { s.incomplete += 1 }
            s.first = min(s.first, e.time)
            s.last = max(s.last, e.time)
        }
        add(&sums[Key(day: day, client: e.client, project: e.project), default: Sum()])
    }
}
