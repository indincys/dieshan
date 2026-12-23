import Foundation
import Testing
@testable import UsageCore

/// Whatever is opened up has to add up to the figure it was opened from.
@Suite struct BreakdownTests {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }()
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))! }

    private func stats() -> Stats {
        func event(_ d: Date, _ project: Int32, _ model: Int32, _ session: Int64, _ client: Client = .claude) -> Event {
            Event(time: Int64(d.timeIntervalSince1970), session: session, project: project, model: model, client: client, subagent: false, complete: true,
                  tokens: Tokens(input: 700 * session, output: 90, cacheRead: 400, cacheWrite: 60, cacheWrite1h: 20))
        }
        var s = Snapshot()
        s.names = [1: "/h/w/app", 2: "m", 3: "/h/w/site", 4: "n", 5: "Read"]
        s.events = EventList([event(at(20, 2), 1, 2, 1), event(at(20, 5, 59), 3, 2, 2), event(at(20, 6), 1, 4, 1), event(at(20, 23, 59), 1, 2, 3, .codex),
                              event(at(21, 2, 30), 1, 2, 4), event(at(21, 9), 3, 4, 2)])
        var old = event(at(20, 12), 0, 2, 0)
        old.backfilled = true
        s.backfill = [old]
        s.titles = [2: "Two"]
        s.tools = [ToolCount(day: Int64(at(20, 0).timeIntervalSince1970), client: .claude, project: 1, name: 5, count: 4),
                   ToolCount(day: Int64(at(21, 0).timeIntervalSince1970), client: .claude, project: 3, name: 5, count: 7)]
        func price(_ k: Double) -> Price {
            Price(rates: [.init(input: k, output: 5 * k, cacheRead: k / 10, cacheWrite: k * 1.25), .init(input: 2 * k, output: 8 * k, cacheRead: k / 5, cacheWrite: 3 * k, over: 1500)], source: "t")
        }
        return Stats(s, prices: PriceList(fetched: Date(), prices: ["m": price(3), "n": price(7)]), home: "/h", calendar: cal)
    }

    @Test func partsAddUpToTheWhole() {
        let st = stats(), q = Query(from: at(20, 0), to: at(21, 0)), r = st.report(q)
        for m in r.models {
            let b = st.breakdown(q, .model(m.id))
            #expect(b.amount.tokens == m.amount.tokens && b.amount.requests == m.requests && abs(b.amount.cost - m.cost) < 1e-12)
            #expect(b.projects.reduce(0) { $0 + $1.total } == m.total)
            #expect(abs(b.paid.input + b.paid.output + b.paid.cacheRead + b.paid.cacheWrite - m.cost) < 1e-12, "the kinds make up the price")
        }
        #expect(abs(r.paid.input + r.paid.output + r.paid.cacheRead + r.paid.cacheWrite - r.amount.cost) < 1e-12)
        #expect(abs(st.findings(q).cost - r.amount.cost) < 1e-12)
        let large = st.findings(q).large
        #expect(large.map(\.total) == large.map(\.total).sorted(by: >) && large.first?.total == r.projects.flatMap(\.top).map(\.total).max())
        for d in 0..<7 { for h in 0..<24 { #expect(st.breakdown(q, .hour(weekday: d, hour: h)).amount.tokens.total == r.rhythm[d][h]) } }
        let night = st.breakdown(q, .night)
        #expect(night.sessions.map(\.id) == [4, 2, 1] && night.sessions[1].title == "Two" && night.sessions[1].project == "site", "six o'clock is morning")
        #expect(abs(Double(night.amount.tokens.total) / Double(r.amount.tokens.total - r.backfilled.tokens.total) - st.findings(q).night!) < 1e-12)
    }

    @Test func sharesAgreeWithTheReportAndIgnoreThePickedClient() {
        let st = stats()
        for (from, to) in [(20, 21), (20, 20), (21, 21), (22, 22)] {
            for project in [nil] + st.report(Query(from: at(20, 0), to: at(21, 0))).projects.map({ Optional($0.id) }) {
                var q = Query(from: at(from, 0), to: at(to, 0), project: project)
                let r = st.report(q)
                q.client = .codex
                let s = st.shares(q)
                #expect(s.mapValues(\.tokens) == r.clients.mapValues(\.tokens.total))
                #expect(s.allSatisfy { abs($1.cost - r.clients[$0]!.cost) < 1e-12 })
            }
        }
    }

    @Test func aSpanIncludesBothEndsAndFiltersApply() {
        let st = stats(), q = Query(from: at(20, 0), to: at(21, 0))
        #expect(st.breakdown(q, .span(at(20, 5, 59), at(20, 6))).amount.requests == 2)
        var one = q
        one.client = .codex
        #expect(st.breakdown(one, .model("m")).sessions.map(\.id) == [3])
        one.client = nil
        one.project = "/h/w/site"
        #expect(st.breakdown(one, .model("m")).projects.map(\.name) == ["site"])
    }

    @Test func sumsCarryOverFromOneSnapshotToTheNext() throws {
        // Old days lie in the file, the latest ones do not, and a late arrival for an old day still counts.
        let a = Tokens(output: 5)
        func e(_ d: Date, _ s: Int64) -> Event { Event(time: Int64(d.timeIntervalSince1970), session: s, project: 1, model: 2, client: .codex, subagent: false, complete: true, tokens: a) }
        func total(_ s: Stats) -> Int64 { s.days.values.reduce(0) { $0 + $1.tokens } }
        let settled = Int64(at(21, 0).timeIntervalSince1970)
        var s = Snapshot()
        s.names = [1: "/h/w/app", 2: "m"]
        try s.events.replace(since: 0, settled: settled) { add in (0..<9000).forEach { add(e(at(19, 0).addingTimeInterval(Double($0)), 1)) }; add(e(at(21, 1), 2)) }
        let first = Stats(s, prices: .empty, home: "/h", calendar: cal)
        #expect(s.events.count == 9001 && total(first) == 45005)
        try s.events.replace(since: Int64(at(21, 1).timeIntervalSince1970), settled: settled) { $0(e(at(21, 1), 2)); $0(e(at(21, 2), 2)) }
        let second = Stats(s, prices: .empty, home: "/h", calendar: cal, after: first)
        #expect(s.events.count == 9002 && total(second) == 45010)
        let since = at(19, 0).addingTimeInterval(8999)
        try s.events.replace(since: Int64(since.timeIntervalSince1970), settled: settled) { $0(e(since, 1)); $0(e(at(20, 3), 3)); $0(e(at(21, 1), 2)) }
        let third = Stats(s, prices: .empty, home: "/h", calendar: cal, after: second)
        #expect(s.events.count == 9002 && total(third) == 45010 && third.days.count == 3)
        #expect(total(first) == 45005 && first.report(Query(from: at(19, 0), to: at(21, 0))).amount.requests == 9001, "an older view keeps its own records")
        // A day later, yesterday's requests move into the file.
        try s.events.replace(since: Int64(at(22, 1).timeIntervalSince1970), settled: Int64(at(22, 0).timeIntervalSince1970)) { $0(e(at(22, 1), 4)) }
        #expect(total(Stats(s, prices: .empty, home: "/h", calendar: cal, after: third)) == 45015)
    }

    @Test func comparesTheHitRateAndTheMonthUpToTheSameMoment() {
        func e(_ month: Int, _ d: Int, _ h: Int, _ t: Tokens) -> Event {
            let at = cal.date(from: DateComponents(year: 2026, month: month, day: d, hour: h))!
            return Event(time: Int64(at.timeIntervalSince1970), session: Int64(d), project: 1, model: 2, client: .codex, subagent: false, complete: true, tokens: t)
        }
        var s = Snapshot()
        s.names = [1: "/h/w/app", 2: "m"]
        s.events = EventList([e(10, 1, 1, Tokens(output: 1)), e(11, 3, 9, Tokens(output: 10)), e(11, 21, 9, Tokens(output: 100)), e(11, 21, 11, Tokens(output: 1000)),
                    e(12, 20, 9, Tokens(input: 1, cacheRead: 3)), e(12, 20, 12, Tokens(input: 100)), e(12, 21, 9, Tokens(input: 1, cacheRead: 9))])
        let price = Price(rates: [.init(input: 1, output: 2, cacheRead: 0.1, cacheWrite: 1)], source: "t")
        let st = Stats(s, prices: PriceList(fetched: Date(), prices: ["m": price]), home: "/h", calendar: cal), day = at(21, 0), now = at(21, 10)
        let f = st.findings(Query(from: day, to: day), months: true, now: now)
        #expect(f.beforeHitRate == 0.75, "noon yesterday has no counterpart yet")
        #expect(f.month?.tokens == 114 && f.lastMonth?.tokens == 110)
        #expect(f.lastMonth.map { abs($0.cost - 220 / 1e6) < 1e-15 } == true)
        #expect(st.findings(Query(from: day, to: day), now: now).month == nil)
    }
}
