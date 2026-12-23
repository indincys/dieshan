import Foundation
import Testing
@testable import UsageCore

@Suite struct RequestTests {
    func file(_ name: String, _ text: String) throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let p = dir.appendingPathComponent(name).path
        try text.write(toFile: p, atomically: true, encoding: .utf8)
        return p
    }

    @Test func claudeIsTimedFromAskingToItsLastPartAcrossTwoReads() throws {
        func part(_ at: String, _ out: Int) -> String {
            #"{"cwd":"/w","sessionId":"s","requestRef":"q1","message":{"id":"m1","model":"claude-x","usage":{"input_tokens":2,"output_tokens":\#(out)}},"type":"assistant","timestamp":"2026-12-22T04:00:\#(at)Z"}"# + "\n"
        }
        let ask = #"{"type":"api-request","id":"q1","timestamp":"2026-12-22T04:00:00.250Z"}"# + "\n"
        let p = try file("a.jsonl", ask + part("03.000", 5))
        var s = FileState()
        let first = try Parser.claude(p, &s)
        let h = FileHandle(forWritingAtPath: p)!
        h.seekToEndOfFile()
        h.write(Data(part("08.750", 50).utf8))
        try h.close()
        // As it is between two reads of the real thing: written down and read back.
        s = try JSONDecoder().decode(FileState.self, from: JSONEncoder().encode(s))
        let second = try Parser.claude(p, &s), key = stableKey(.claude, "m1")
        #expect(first.timings == [Timing(key: key, took: 2750)])
        #expect(second.timings == [Timing(key: key, took: 8500)], "the reply went on after the first read")
    }

    @Test func codexTimesAreGuessesAndOnlyTheTurnsFirstReplyHasAFirstToken() throws {
        func record(_ id: String, _ at: String) -> String {
            #"{"timestamp":"2026-12-22T04:00:\#(at)Z","type":"token_usage_record","payload":{"response_id":"\#(id)","model":"gpt","usage":{"input_tokens":9,"output_tokens":7}}}"# + "\n"
        }
        let p = try file("r.jsonl", #"{"timestamp":"2026-12-22T04:00:00.000Z","type":"session_meta","payload":{"id":"t","cwd":"/w"}}"# + "\n"
            + #"{"timestamp":"2026-12-22T04:00:01.000Z","type":"turn_context","payload":{"model":"gpt"}}"# + "\n" + record("r1", "05.000")
            + #"{"timestamp":"2026-12-22T04:00:06.500Z","type":"response_item","payload":{"type":"function_call_output","call_id":"c"}}"# + "\n" + record("r2", "09.000")
            + #"{"timestamp":"2026-12-22T04:00:09.100Z","type":"event_msg","payload":{"type":"task_complete","time_to_first_token_ms":1234}}"# + "\n")
        var s = FileState()
        let t = try Parser.codex(p, &s).timings, a = stableKey(.codex, "r1"), b = stableKey(.codex, "r2")
        #expect(t == [Timing(key: a, took: 4000, guess: true), Timing(key: b, took: 2500, guess: true), Timing(key: a, first: 1234)])
    }

    @Test func pagesNeitherRepeatNorSkipRequestsOfTheSameSecond() throws {
        let path = try file("i.sqlite", ""), store = try Store(path: path), cal = Calendar.current
        let day = cal.startOfDay(for: Date(timeIntervalSince1970: 1_797_900_000)), at = Int64(day.timeIntervalSince1970) + 3600
        func e(_ k: Int64, _ time: Int64, project: String = "/Users/x/work/a", model: String = "m", session: Int64 = 1, _ c: Client = .claude) -> UsageEvent {
            UsageEvent(key: k, client: c, time: time, project: project, model: model, session: session, tokens: Tokens(input: 10, output: 20, cacheRead: 70))
        }
        var parsed = Parsed()
        parsed.events = (1...7).map { e($0, at) } + [e(8, at + 5, project: "/Users/x/work/b", model: "n", session: 2, .codex), e(9, at - 7200), e(-10, at)]
        parsed.timings = [Timing(key: 8, took: 4000, guess: true), Timing(key: 8, took: 2000), Timing(key: 8, first: 500), Timing(key: 1, took: 3000), Timing(key: 1, took: 5000), Timing(key: 1, took: 9000, guess: true)]
        parsed.titles = [Title(1, "one")!]
        _ = try store.write([Store.Batch(path: "p", client: .claude, record: FileRecord(signature: "s", state: FileState()), parsed: parsed)])
        var snap = Snapshot()
        snap.names = store.names
        try snap.events.replace(since: 0, settled: 0) { try store.events(since: 0, $0) }
        snap.titles = Titles(index: path)
        let stats = Stats(snap, prices: .empty, home: "/Users/x"), all = RequestFilter(from: day, to: day)
        var seen: [RequestRow] = []
        while true {
            let next = stats.requests(all, after: seen.last, limit: 3)
            seen += next
            if next.count < 3 { break }
        }
        #expect(seen.map(\.id) == [8, 7, 6, 5, 4, 3, 2, 1, -10])
        #expect(stats.requestCount(all) == 9, "the day before is left out")
        #expect(seen[0].took == 2 && seen[0].first == 0.5 && !seen[0].guess && seen[0].speed == 10, "a measured time replaces a guess")
        #expect(seen[7].took == 5 && seen[7].title == "one" && seen[1].took == nil && seen[1].speed == nil && seen[1].cost == nil)
        #expect(stats.requests(RequestFilter(from: day, to: day, client: .codex), limit: 9).map(\.id) == [8])
        #expect(stats.requests(RequestFilter(from: day, to: day, project: seen[0].project), limit: 9).map(\.id) == [8])
        #expect(stats.requests(RequestFilter(from: day, to: day, model: seen[0].model), limit: 9).map(\.id) == [8])
        #expect(stats.requestCount(RequestFilter(from: day, to: day, session: 1)) == 8)
        #expect(stats.requestCount(RequestFilter(from: day, to: day, model: "none such")) == 0)
    }
}
