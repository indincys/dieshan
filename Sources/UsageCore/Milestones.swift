import Foundation

/// Round totals worth marking. Counted, never estimated.
public enum Milestone: Sendable, Equatable {
    /// Today reached this many hundred millions.
    case day(Int)
    /// Today passed the best day before it, which had this many tokens.
    case record(Int64)
    /// Everything ever recorded reached this many billions.
    case lifetime(Int)

    public static let lantern: Int64 = 100_000_000
    public static let summit: Int64 = 1_000_000_000

    /// How much of an occasion it is: 1 a hundred million, 2 a billion, 3 ten billion.
    public var rank: Int {
        switch self {
        case .day(let n): n % 10 == 0 ? 2 : 1
        case .record: 1
        case .lifetime(let n): n % 10 == 0 ? 3 : 2
        }
    }
}

/// What has been marked already, so that each milestone is marked once, across restarts too.
public struct MilestoneLog: Codable, Sendable, Equatable {
    public var day: Date
    public var lanterns: Int
    public var summits: Int
    public var record: Bool

    /// Takes in new totals and says which milestone they reached, if any. When several were passed at once only
    /// the greatest is worth interrupting for. The first call ever only notes where things stand.
    public static func advance(_ old: MilestoneLog?, day: Date, today: Int64, lifetime: Int64, best: Int64?) -> (MilestoneLog, Milestone?) {
        let lanterns = Int(today / Milestone.lantern), summits = Int(lifetime / Milestone.summit)
        // Beating a day of next to nothing is no record.
        let record = best.map { $0 >= Milestone.lantern && today > $0 } ?? false
        let now = MilestoneLog(day: day, lanterns: lanterns, summits: summits, record: record)
        guard let old else { return (now, nil) }
        let same = old.day == day
        // A rescan can lower a total for a moment; what was marked stays marked.
        let log = MilestoneLog(day: day, lanterns: max(lanterns, same ? old.lanterns : 0), summits: max(summits, old.summits),
                               record: record || same && old.record)
        var reached: [Milestone] = []
        if log.summits > old.summits {
            // Of several billions passed together, a round ten is the one to name.
            let ten = log.summits / 10 * 10
            reached.append(.lifetime(ten > old.summits ? ten : log.summits))
        }
        if log.lanterns > (same ? old.lanterns : 0) {
            let ten = log.lanterns / 10 * 10
            reached.append(.day(ten > (same ? old.lanterns : 0) ? ten : log.lanterns))
        }
        if log.record, !(same && old.record), let best { reached.append(.record(best)) }
        // Ties go to the later entry: a record is rarer than one more hundred million.
        var greatest: Milestone?
        for m in reached where m.rank >= greatest?.rank ?? 0 { greatest = m }
        return (log, greatest)
    }
}

/// Everything so far, day by day, and when each billion was reached.
public struct Journey: Sendable {
    public struct Point: Sendable {
        public var day: Date
        public var total: Int64
    }
    public struct Summit: Sendable, Identifiable {
        /// In billions.
        public var id: Int
        public var day: Date
        /// Days since the billion before it; nil for the first.
        public var took: Int?
    }
    public var total: Int64 = 0
    public var path: [Point] = []
    public var summits: [Summit] = []
    /// Hundred millions reached within single days.
    public var lanterns = 0
    /// Days with at least a hundred million.
    public var bigDays = 0
    public var best: Point?
    /// Average of the last seven whole days.
    public var pace: Int64 = 0
    public init() {}

    /// Days until a total at the recent pace; nil when nothing is moving.
    public func days(to target: Int64) -> Int? {
        pace > 0 && target > total ? Int((Double(target - total) / Double(pace)).rounded(.up)) : nil
    }
}

extension Stats {
    public func journey(now: Date = Date()) -> Journey {
        var out = Journey()
        for d in days.keys.sorted() {
            let n = days[d]!.tokens
            guard n > 0 else { continue }
            let before = Int(out.total / Milestone.summit)
            out.total += n
            out.path.append(.init(day: d, total: out.total))
            out.lanterns += Int(n / Milestone.lantern)
            if n >= Milestone.lantern { out.bigDays += 1 }
            if n > out.best?.total ?? 0 { out.best = .init(day: d, total: n) }
            let after = Int(out.total / Milestone.summit)
            if after > before {
                for s in (before + 1)...after {
                    let took = out.summits.last.map { calendar.dateComponents([.day], from: $0.day, to: d).day! }
                    out.summits.append(.init(id: s, day: d, took: took))
                }
            }
        }
        let today = calendar.startOfDay(for: now)
        let week = (1...7).map { days[calendar.date(byAdding: .day, value: -$0, to: today)!]?.tokens ?? 0 }
        out.pace = week.reduce(0, +) / 7
        return out
    }
}
