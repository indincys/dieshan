import Foundation
import Testing
@testable import UsageCore

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    return c
}()
private func at(_ day: Int, _ hour: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))! }
private let yi: Int64 = 100_000_000

private func event(_ d: Date, _ n: Int64, project: Int32 = 1) -> Event {
    Event(time: Int64(d.timeIntervalSince1970), session: 1, project: project, model: 2, client: .codex, subagent: false, complete: true, tokens: Tokens(output: n))
}

private func stats(_ events: [Event]) -> Stats {
    var s = Snapshot()
    s.events = EventList(events)
    s.names = [1: "/h/w/app", 2: "m", 3: "/h/w/other"]
    return Stats(s, prices: .empty, home: "/h", calendar: cal)
}

@Suite struct MilestoneTests {
    private func step(_ log: MilestoneLog?, day: Int = 20, _ today: Int64, _ life: Int64, best: Int64? = nil) -> (MilestoneLog, Milestone?) {
        MilestoneLog.advance(log, day: at(day), today: today, lifetime: life, best: best)
    }

    @Test func firstLookOnlyTakesNote() {
        let (log, m) = step(nil, 5 * yi, 961 * yi, best: yi)
        #expect(m == nil && log.lanterns == 5 && log.summits == 96 && log.record)
        #expect(step(log, 5 * yi, 961 * yi, best: yi).1 == nil)
    }

    @Test func eachHundredMillionOnceEvenIfTheTotalDips() {
        var (log, m) = step(step(nil, 0, 0).0, yi - 1, yi - 1)
        #expect(m == nil)
        (log, m) = step(log, yi, yi)
        #expect(m == .day(1))
        (log, m) = step(log, yi - 5, yi - 5)
        #expect(m == nil && log.lanterns == 1)
        (log, m) = step(log, yi + 5, yi + 5)
        #expect(m == nil)
        (log, m) = step(log, 4 * yi, 4 * yi)
        #expect(m == .day(4), "several at once are one occasion")
        (log, m) = step(log, day: 21, yi, 5 * yi)
        #expect(m == .day(1), "a new day starts over")
    }

    @Test func greatestWins() {
        let log = step(nil, 0, 99 * yi).0
        #expect(step(log, yi, 100 * yi).1 == .lifetime(10))
        #expect(step(log, 2 * yi, 135 * yi).1 == .lifetime(10), "the round one is named")
        #expect(step(log, 12 * yi, 99 * yi).1 == .day(10))
        #expect(step(log, 3 * yi, 99 * yi, best: 2 * yi).1 == .record(2 * yi))
        #expect(step(log, 50, 99 * yi, best: 40).1 == nil)
        #expect(Milestone.lifetime(100).rank == 3 && Milestone.lifetime(97).rank == 2 && Milestone.day(10).rank == 2 && Milestone.day(4).rank == 1)
    }

    @Test func journeyDatesEveryBillion() {
        let j = stats([event(at(10, 9), 9 * yi), event(at(12, 9), 2 * yi), event(at(15, 9), 20 * yi), event(at(20, 9), 50)]).journey(now: at(20, 10))
        #expect(j.summits.map(\.id) == [1, 2, 3] && j.summits.map(\.took) == [nil, 3, 0])
        #expect(j.summits.map(\.day) == [at(12), at(15), at(15)])
        #expect(j.lanterns == 31 && j.bigDays == 3 && j.best?.day == at(15) && j.total == 31 * yi + 50)
        #expect(j.pace == 20 * yi / 7, "today is not over, so it does not count")
        #expect(j.days(to: 40 * yi) == 4 && j.days(to: yi) == nil)
        #expect(stats([]).journey(now: at(20)).days(to: yi) == nil)
    }

    @Test func todayKnowsWhenEachLanternRose() {
        let t = stats([event(at(19, 9), 5 * yi), event(at(20, 9), yi / 2), event(at(20, 10), yi / 2), event(at(20, 11), 2 * yi)]).today(now: at(20, 12))
        #expect(t.lanterns == [at(20, 10), at(20, 11), at(20, 11)])
    }

    @Test func projectsCarryTheirOwnTrend() {
        let s = stats([event(at(18, 9), 1), event(at(19, 9), 2, project: 3), event(at(20, 9), 4), event(at(20, 10), 8)])
        let r = s.report(Query(from: at(18), to: at(20)))
        #expect(r.projects.first { $0.name == "app" }?.trend == [1, 0, 12])
        #expect(r.projects.first { $0.name == "other" }?.trend == [0, 2, 0])
        #expect(r.bars.map(\.days) == [at(18)...at(18), at(19)...at(19), at(20)...at(20)])
        #expect(s.projectTotals["/h/w/app"] == 13)
        let weeks = s.report(Query(from: at(1), to: at(20))).bars
        #expect(weeks.count == 20)
        let all = s.report(Query(from: cal.date(byAdding: .day, value: -80, to: at(20))!, to: at(20))).bars
        #expect(all.last?.days?.upperBound == at(20) && all.first?.days?.lowerBound == cal.date(byAdding: .day, value: -80, to: at(20)))
    }
}

@Suite struct FindingsTests {
    private func at(_ day: Int, _ hour: Int, _ minute: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))! }

    @Test func comparesWithTheSameHoursBefore() {
        let s = stats([event(at(17, 9, 0), 5), event(at(18, 9, 0), 10), event(at(19, 9, 0), 30, project: 3), event(at(19, 20, 0), 1000), event(at(20, 9, 0), 40), event(at(21, 9, 0), 60, project: 3)])
        let f = s.findings(Query(from: at(20, 0, 0), to: at(21, 0, 0)), now: at(21, 10, 0))
        #expect(f.total == 100 && f.before == 40, "yesterday evening's counterpart has not come yet")
        #expect(f.riser?.name == "app" || f.riser?.name == "other")
        #expect(f.riser.map { $0.now - $0.before } == 30)
        let past = s.findings(Query(from: at(20, 0, 0), to: at(21, 0, 0)), now: at(25, 10, 0))
        #expect(past.before == 1040)
        #expect(s.findings(Query(from: at(18, 0, 0), to: at(21, 0, 0)), now: at(21, 10, 0)).before == nil, "history does not reach back far enough")
    }

    @Test func longestStretchAllowsShortPauses() {
        let s = stats([event(at(20, 5, 0), 30), event(at(20, 9, 0), 1), event(at(20, 9, 15), 1), event(at(20, 9, 30), 1), event(at(20, 9, 46), 1), event(at(20, 9, 50), 67)])
        let f = s.findings(Query(from: at(20, 0, 0), to: at(20, 0, 0)), now: at(21, 1, 0))
        #expect(f.stretch == .init(start: at(20, 9, 0), end: at(20, 9, 30)) && f.stretch?.minutes == 30)
        #expect(f.night.map { abs($0 - 30.0 / 101) < 1e-9 } == true)
        #expect(f.dearest?.total == 101)
        let none = s.findings(Query(from: at(10, 0, 0), to: at(10, 0, 0)), now: at(21, 1, 0))
        #expect(none.night == nil && none.stretch == nil && none.dearest == nil && none.total == 0)
    }
}
