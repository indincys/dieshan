import Foundation
import UsageCore

/// `--report` counts everything from scratch and prints whole-history totals as JSON, so they can be checked
/// against an independent count. `--prices FILE` prices them with a models.dev download.
enum ReportCommand {
    static func run() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("report-\(getpid()).sqlite").path
        defer { for s in ["", "-wal", "-shm"] { unlink(file + s) } }
        let start = Date()
        let snapshot = try UsageEngine(home: realHome, database: file) { _ in }.scanOnce()
        var prices = PriceList.empty
        if let i = CommandLine.arguments.firstIndex(of: "--prices") {
            prices = try PriceList(modelsDev: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[i + 1])), fetched: Date())
        }
        let scanned = Date()
        let stats = Stats(snapshot, prices: prices, home: realHome)
        let built = Date()
        let r = stats.report(Query(from: stats.firstDay, to: Calendar.current.startOfDay(for: Date())))
        let reported = Date()
        func dict(_ t: Tokens) -> [String: Int64] {
            ["input": t.input, "output": t.output, "cacheRead": t.cacheRead, "cacheWrite": t.cacheWrite, "cacheWrite1h": t.cacheWrite1h]
        }
        var out: [String: Any] = [
            "seconds": scanned.timeIntervalSince(start), "indexSeconds": built.timeIntervalSince(scanned),
            "reportSeconds": reported.timeIntervalSince(built), "failures": snapshot.failures,
            "sessions": r.sessions, "activeMinutes": r.activeMinutes, "toolCalls": r.toolCalls, "incomplete": r.incomplete,
            "cost": r.amount.cost, "saved": r.amount.saved, "unpriced": r.amount.unpriced, "subagent": r.subagent,
            "models": Dictionary(uniqueKeysWithValues: r.models.map { ($0.id, ["cost": $0.cost, "total": Double($0.total), "requests": Double($0.requests)]) }),
            "topProjects": r.projects.prefix(12).map { "\($0.name) \($0.total) sessions=\($0.sessions) active=\($0.activeMinutes)" },
            "topTools": r.tools.prefix(12).map { "\($0.name) \($0.count)" },
        ]
        // Files and backfill apart: only the first can be recounted from the files.
        var clients: [String: Any] = [:]
        var filesOnly = snapshot
        filesOnly.backfill = []
        let fileStats = Stats(filesOnly, prices: prices, home: realHome)
        for c in stats.coverage() {
            var t = Tokens(), b = Tokens()
            for e in snapshot.events where e.client == c.id { t += e.tokens }
            for e in snapshot.backfill where e.client == c.id { b += e.tokens }
            let own = fileStats.report(Query(from: stats.firstDay, to: Calendar.current.startOfDay(for: Date()), client: c.id))
            clients[c.id.name] = ["costs": Dictionary(uniqueKeysWithValues: own.models.map { ($0.id, $0.cost) }), "saved": own.amount.saved,
                                  "sessions": own.sessions, "activeMinutes": own.activeMinutes, "toolCalls": own.toolCalls,
                                  "subagent": own.subagent, "incomplete": own.incomplete, "files": dict(t), "requests": c.requests, "backfill": dict(b), "backfillRequests": c.backfilledRequests]
        }
        out["clients"] = clients
        if let q = snapshot.quota { out["quota"] = q.windows.map { "\($0.minutes)min \($0.usedPercent)% resets \($0.resets)" } }
        let data = try JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: data, as: UTF8.self))
    }
}
