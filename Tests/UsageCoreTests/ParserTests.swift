import Foundation
import SQLite3
import Testing
@testable import UsageCore

private func temp(_ name: String, _ text: String) throws -> String {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let p = dir.appendingPathComponent(name).path
    try text.write(toFile: p, atomically: true, encoding: .utf8)
    return p
}

private func claudeLine(_ id: String, out: Int, cwd: String = "/w/app", stop: Bool = true) -> String {
    #"{"cwd":"\#(cwd)","sessionId":"s","isSidechain":true,"message":{"id":"\#(id)","model":"claude-x","stop_reason":\#(stop ? "\"end_turn\"" : "null"),"content":[{"type":"tool_use","id":"t-\#(id)","name":"Read"}],"usage":{"input_tokens":2,"cache_creation_input_tokens":10,"cache_creation":{"ephemeral_1h_input_tokens":4},"cache_read_input_tokens":100,"output_tokens":\#(out)}},"type":"assistant","timestamp":"2026-12-22T04:00:00.000Z"}"# + "\n"
}

@Suite struct ClaudeTests {
    @Test func repeatedLinesCountOnceWithTheFinalOutput() throws {
        let p = try temp("a.jsonl", claudeLine("m1", out: 5, stop: false) + claudeLine("m1", out: 50) + claudeLine("m2", out: 7, stop: false))
        var s = FileState()
        let r = try Parser.claude(p, &s)
        let e = r.events.sorted { $0.tokens.output > $1.tokens.output }
        #expect(Set(r.tools.map(\.key)).count == 2 && r.tools[0].name == "Read")
        #expect(e.map(\.complete) == [true, false], "a reply without its end has too low an output count")
        #expect(e[0].tokens.cacheWrite1h == 4 && e[0].subagent && e[0].session == stableKey(.claude, "s"))
        #expect(e.count == 2)
        #expect(e.map(\.tokens.output).sorted() == [7, 50])
        #expect(e.first?.tokens.cacheWrite == 10)
    }

    @Test func resumesAfterTheLastCompleteLine() throws {
        let second = claudeLine("m2", out: 7, cwd: "/w/app/sub")
        let p = try temp("a.jsonl", claudeLine("m1", out: 5) + second.prefix(40))
        var s = FileState()
        #expect(try Parser.claude(p, &s).events.count == 1)
        let h = FileHandle(forWritingAtPath: p)!
        h.seekToEndOfFile()
        h.write(Data(second.dropFirst(40).utf8))
        try h.close()
        let e = try Parser.claude(p, &s).events
        #expect(e.map(\.key) == [stableKey(.claude, "m2")])
        #expect(e[0].project == "/w/app", "a later cd must not change the project")
    }

    @Test func aChosenNameOutranksAGeneratedOne() throws {
        let p = try temp("a.jsonl", #"""
            {"type":"ai-title","aiTitle":"Guess","sessionId":"s"}
            {"type":"custom-title","customTitle":"Mine\n  here","sessionId":"s"}
            {"type":"ai-title","aiTitle":"Later guess","sessionId":"s"}

            """#)
        var s = FileState()
        let r = try Parser.claude(p, &s)
        let db = try temp("i.sqlite", "")
        _ = try Store(path: db).write([Store.Batch(path: p, client: .claude, record: FileRecord(signature: "s", state: s), parsed: r)])
        #expect(Titles(index: db).of([stableKey(.claude, "s")]) == [stableKey(.claude, "s"): "Mine here"])
    }

    @Test func movedSessionAndNonAssistantUsage() throws {
        let moved = #"{"type":"relocated","relocatedCwd":"/w/new"}"# + "\n"
        let tool = #"{"type":"user","toolUseResult":{"type":"assistant","usage":{"input_tokens":999}},"message":{"id":"x"}}"# + "\n"
        let p = try temp("a.jsonl", claudeLine("m1", out: 1) + moved + tool + claudeLine("m2", out: 2))
        var s = FileState()
        let e = try Parser.claude(p, &s).events.sorted { $0.tokens.output < $1.tokens.output }
        #expect(e.map(\.project) == ["/w/app", "/w/new"])
    }
}

@Suite struct CodexTests {
    let meta = #"{"timestamp":"2026-12-22T04:00:00.000Z","type":"session_meta","payload":{"id":"t","cwd":"/w/shop"}}"# + "\n"
    func usage(_ i: Int, _ c: Int, _ o: Int) -> String { #"{"input_tokens":\#(i),"cached_input_tokens":\#(c),"output_tokens":\#(o),"total_tokens":\#(i + o)}"# }
    func count(_ total: String, _ last: String, _ sec: Int) -> String {
        #"{"timestamp":"2026-12-22T04:00:0\#(sec).000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":\#(total),"last_token_usage":\#(last)}}}"# + "\n"
    }

    @Test func cachedInputIsNotCountedTwice() throws {
        let rec = #"{"timestamp":"2026-12-22T04:00:01.000Z","type":"token_usage_record","payload":{"response_id":"r1","model":"gpt","usage":\#(usage(100, 80, 9))}}"# + "\n"
        let p = try temp("r.jsonl", meta + rec + count(usage(100, 80, 9), usage(100, 80, 9), 1))
        var s = FileState()
        let e = try Parser.codex(p, &s).events
        #expect(e.count == 1, "the older counter repeats the record")
        #expect(e[0].tokens == Tokens(input: 20, output: 9, cacheRead: 80))
        #expect(e[0].project == "/w/shop")
    }

    @Test func olderFilesUseCountersAndSkipRepeats() throws {
        let parent = meta.replacingOccurrences(of: "/w/shop", with: "/w/parent")
        let a = count(usage(100, 0, 1), usage(100, 0, 1), 1)
        let p = try temp("r.jsonl", meta + parent + a + a + count(usage(300, 0, 3), usage(200, 0, 2), 3))
        var s = FileState()
        let e = try Parser.codex(p, &s).events
        #expect(e.map(\.tokens.input) == [100, 200])
        #expect(e[0].project == "/w/shop")
    }
}

@Suite struct CodexExtrasTests {
    @Test func toolsQuotaAndSubagentSession() throws {
        let p = try temp("r.jsonl", #"""
            {"timestamp":"2026-12-22T04:00:00.000Z","type":"session_meta","payload":{"id":"child","session_id":"root","cwd":"/w","source":{"subagent":{}}}}
            {"timestamp":"2026-12-22T04:00:01.000Z","type":"response_item","payload":{"type":"function_call","call_id":"c1","name":"exec"}}
            {"timestamp":"2026-12-22T04:00:01.000Z","type":"response_item","payload":{"type":"function_call_output","call_id":"c1"}}
            {"timestamp":"2026-12-22T04:00:02.000Z","type":"token_usage_record","payload":{"response_id":"r","model":"gpt","usage":{"input_tokens":9,"output_tokens":1}}}
            {"timestamp":"2026-12-22T04:00:02.000Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"plan_type":"plus","primary":{"used_percent":58.5,"window_minutes":300,"resets_at":1797921490}}}}

            """#)
        var s = FileState()
        let r = try Parser.codex(p, &s)
        #expect(r.tools.map(\.name) == ["exec"])
        #expect(r.events[0].subagent && r.events[0].session == stableKey(.codex, "root"))
        #expect(r.quota?.windows == [Quota.Window(usedPercent: 58.5, minutes: 300, resets: Date(timeIntervalSince1970: 1_797_921_490))])
    }
}

@Suite struct OpencodeTests {
    @Test func bothGenerationsOfTablesCountOnce() throws {
        let p = try temp("o.db", "")
        var db: OpaquePointer?
        sqlite3_open(p, &db)
        let tokens = #""tokens":{"input":5,"output":7,"reasoning":3,"cache":{"read":11,"write":2}}"#
        sqlite3_exec(db, """
            CREATE TABLE session(id, directory, parent_id, title); CREATE TABLE session_v2(id, directory, parent_id, title);
            CREATE TABLE message(id, session_id, time_created, time_updated, data);
            CREATE TABLE session_message(id, session_id, type, time_created, time_updated, data);
            CREATE TABLE part(session_id, time_created, time_updated, data);
            INSERT INTO session VALUES('s','/w',NULL,'old'); INSERT INTO session_v2 VALUES('s','/w',NULL,'Shop'),('k','/w','s','child');
            INSERT INTO message VALUES('m1','s',1000000,1000000,'{"role":"assistant","modelID":"deepseek/v4",\(tokens)}');
            INSERT INTO session_message VALUES('m1','s','assistant',1000000,1000000,'{"model":{"id":"deepseek/v4"},\(tokens)}');
            INSERT INTO session_message VALUES('m2','k','assistant',2000000,2000000,'{"model":{"id":"x"},"content":[{"type":"tool","id":"c","name":"bash"}],\(tokens)}');
            """, nil, nil, nil)
        sqlite3_close(db)
        var s = FileState()
        let r = try Parser.opencode(p, &s)
        let byKey = Dictionary(r.events.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        #expect(byKey.count == 2)
        let m = byKey[stableKey(.opencode, "m2")]!
        #expect(m.tokens == Tokens(input: 5, output: 10, cacheRead: 11, cacheWrite: 2, reasoning: 3), "thinking is recorded beside the output")
        #expect(m.subagent && m.session == stableKey(.opencode, "s"))
        #expect(byKey[stableKey(.opencode, "m1")]!.model == "v4" && r.tools.map(\.name) == ["bash"])
        #expect(s.offset == 2_000_000)
        #expect(r.titles.last?.text == "Shop")
    }
}

@Suite struct AntigravityTests {
    func field(_ n: Int, _ v: UInt64) -> Data { varint(UInt64(n << 3)) + varint(v) }
    func field(_ n: Int, _ v: Data) -> Data { varint(UInt64(n << 3 | 2)) + varint(UInt64(v.count)) + v }
    func field(_ n: Int, _ v: String) -> Data { field(n, Data(v.utf8)) }
    func varint(_ v: UInt64) -> Data {
        var v = v, d = Data()
        while v > 127 { d.append(UInt8(v & 127 | 128)); v >>= 7 }
        d.append(UInt8(v))
        return d
    }

    @Test func readsUsageTimeProjectAndModel() throws {
        let p = try temp("c.db", "")
        var db: OpaquePointer?
        sqlite3_open(p, &db)
        func hex(_ d: Data) -> String { "x'" + d.map { String(format: "%02x", $0) }.joined() + "'" }
        let use = field(2, 2514) + field(3, 318) + field(5, 83300) + field(9, 61) + field(11, "resp")
        let step = field(1, field(1, 1_796_727_931)) + field(9, use)
        let gen = field(2, "x") + field(1, field(4, use) + field(19, "gemini-4-neon") + field(21, "Gemini Neon (High)"))
        let ws = field(1, field(1, "file:///w/%E6%B5%8B%E8%AF%95"))
        sqlite3_exec(db, """
            CREATE TABLE steps(idx, metadata); CREATE TABLE gen_metadata(idx, data); CREATE TABLE trajectory_metadata_blob(id, data);
            INSERT INTO steps VALUES(0,\(hex(step))); INSERT INTO gen_metadata VALUES(0,\(hex(gen)));
            INSERT INTO trajectory_metadata_blob VALUES('main',\(hex(ws)));
            """, nil, nil, nil)
        sqlite3_close(db)
        var s = FileState()
        let e = try Antigravity.parse(p, &s).events
        #expect(e == [UsageEvent(key: stableKey(.antigravity, "resp"), client: .antigravity, time: 1_796_727_931, project: "/w/测试",
                                 model: "gemini-4-neon", session: stableKey(.antigravity, "c"), tokens: Tokens(input: 2514, output: 318, cacheRead: 83300, reasoning: 61))])
        #expect(s.lastGen == 0)
    }
}

@Suite struct TitleListTests {
    @Test func codexAndAntigravityKeepNamesBesideTheSessions() throws {
        var s = FileState()
        let index = try temp("session_index.jsonl", #"{"id":"a","thread_name":"One"}"# + "\n" + #"{"id":"a","thread_name":"Two"}"# + "\n")
        #expect(try Parser.parse(.codex, path: index, state: &s).titles.last == Title(stableKey(.codex, "a"), "Two"))
        let p = try temp("conversation_summaries.db", "")
        var db: OpaquePointer?
        sqlite3_open(p, &db)
        sqlite3_exec(db, """
            CREATE TABLE conversation_summaries(conversation_id, title, preview, last_modified_time);
            INSERT INTO conversation_summaries VALUES('x','','Opening line','2026-12-22 07:24:35.612272+00:00'),('y','Named','p','2026-12-22 07:24:30+00:00');
            """, nil, nil, nil)
        sqlite3_close(db)
        s = FileState()
        let t = try Parser.parse(.antigravity, path: p, state: &s).titles
        #expect(t.map(\.text) == ["Opening line", "Named"] && s.offset == 1_797_924_275)
    }
}

@Suite struct StatsTests {
    var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }
    func at(_ day: Int, _ hour: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))! }
    func event(_ d: Date, _ n: Int64, client: Client = .codex, project: Int32 = 1, session: Int64 = 1) -> Event {
        Event(time: Int64(d.timeIntervalSince1970), session: session, project: project, model: 2, client: client, subagent: false,
              complete: true, tokens: Tokens(output: n))
    }
    func snapshot(_ events: [Event]) -> Snapshot {
        var s = Snapshot()
        s.names = [1: "/h/w/app", 2: "m", 3: "/h/w/site"]
        s.events = EventList(events.sorted { $0.time < $1.time })
        return s
    }

    @Test func todayStreakAndUsualPace() {
        // Nine days in a row; each has 100 in the morning and 900 at night.
        let s = snapshot((12...20).flatMap { [event(at($0, 9), 100), event(at($0, 22), 900)] } + [event(at(21, 9), 250)])
        let st = Stats(s, prices: .empty, home: "/h", calendar: cal)
        let t = st.today(now: at(21, 14))
        #expect(t.streak == 10 && t.longestStreak == 10)
        #expect(t.amount.tokens.total == 250 && t.slots[36][.codex] == 250)
        #expect(t.usualByNow == 100, "evenings have not happened yet today")
        #expect(t.previousBest?.total == 1000)
        #expect(st.today(now: at(22, 1)).streak == 10, "a new day does not break the streak until it ends")
        #expect(st.today(now: at(23, 1)).streak == 0)
        let week = st.report(Query(from: at(15, 0), to: at(21, 0)))
        #expect(week.bars.map { $0.tokens[.codex] } == [1000, 1000, 1000, 1000, 1000, 1000, 250])
        #expect(week.activeMinutes == 13 * 5 && week.activeDays == 7)
        #expect(week.rhythm[0][9] == 250, "the 21st is a Monday")
    }

    @Test func filtersCombine() {
        let st = Stats(snapshot([event(at(20, 9), 1), event(at(20, 9), 10, client: .claude, session: 2),
                                 event(at(20, 10), 100, project: 3, session: 3), event(at(21, 0), 1000)]), prices: .empty, home: "/h", calendar: cal)
        let day = Query(from: at(20, 0), to: at(20, 0))
        #expect(st.report(day).amount.tokens.total == 111 && st.report(day).sessions == 3)
        var q = day
        q.project = "/h/w/app"
        #expect(st.report(q).amount.tokens.total == 11)
        q.client = .claude
        #expect(st.report(q).amount.tokens.total == 10 && st.report(q).projects.map(\.name) == ["app"])
    }

    @Test func eachProjectListsItsBiggestSessions() {
        var s = snapshot((1...5).map { event(at(20, 9), Int64($0 * 10), session: Int64($0)) } + [event(at(20, 8), 25, session: 2), event(at(20, 9), 999, project: 3, session: 9)])
        s.titles = [2: "Two"]
        let r = Stats(s, prices: .empty, home: "/h", calendar: cal).report(Query(from: at(20, 0), to: at(20, 0)))
        let app = r.projects.first { $0.name == "app" }!
        #expect(app.top.map(\.id) == [5, 2, 4, 3, 1] && app.top.map(\.total) == [50, 45, 40, 30, 10] && app.sessions == 5)
        #expect(app.top[1].title == "Two" && app.top[1].start == at(20, 8) && app.top[0].title == nil)
    }

    @Test func ledgerOnlyFillsWhatIsMissing() {
        func row(_ day: Int, _ client: Client, _ n: Int64, _ out: Int64) -> LedgerRow {
            LedgerRow(day: "2026-12-\(day)", client: client, model: "m", requests: n, tokens: Tokens(output: out))
        }
        // The 10th lost a session; the 11th is complete although the ledger disagrees on tokens; the 20th is too recent.
        let events = [event(at(10, 9), 100), event(at(11, 9), 100), event(at(11, 10), 100)]
        let rows = [row(10, .codex, 3, 350), row(11, .codex, 2, 900), row(12, .claude, 1, 7), row(20, .codex, 5, 50)]
        let r = Ledger.missing(rows, events: EventList(events), names: [2: "m"], id: { _ in 2 }, calendar: cal, now: at(21, 14))
        #expect(r.map(\.tokens.output) == [250, 7] && r.map(\.requests) == [2, 1])
        var s = snapshot(events)
        s.backfill = r
        let st = Stats(s, prices: .empty, home: "/h", calendar: cal)
        let ten = st.report(Query(from: at(10, 0), to: at(10, 0)))
        #expect(ten.amount.tokens.total == 350 && ten.amount.requests == 3 && ten.backfilled.tokens.total == 250)
        #expect(ten.bars.reduce(0) { $0 + ($1.tokens[.codex] ?? 0) } == 100, "a day's total has no hour")
        #expect(ten.sessions == 1)
    }

    @Test func pricesFollowPromptLengthAndCacheLifetime() throws {
        let filler = (0..<12).map { #""p\#($0)":{"models":{}}"# }.joined(separator: ",")
        let json = #"""
            {\#(filler),"anthropic":{"models":{"a":{"cost":{"input":4,"output":20,"cache_read":0.2,"cache_write":5}}}},
            "openai":{"models":{"g":{"cost":{"input":2,"output":10,"cache_read":0.1,"tiers":[{"input":4,"output":15,"cache_read":0.2,"tier":{"type":"context","size":1000}}]}}}},
            "r1":{"models":{"x/a":{"cost":{"input":99,"output":99}},"x/o":{"cost":{"input":1,"output":2}}}},
            "r2":{"models":{"o":{"cost":{"input":1,"output":2,"cache_read":0.5}}}},"r3":{"models":{"o":{"cost":{"input":7,"output":9}}}}}
            """#
        let list = try PriceList(modelsDev: Data(json.utf8), fetched: Date())
        let a = list.price("a")!
        #expect(a.source == "anthropic", "a reseller never replaces the maker's price")
        let million = Tokens(input: 1_000_000, output: 1_000_000, cacheRead: 1_000_000, cacheWrite: 2_000_000, cacheWrite1h: 1_000_000)
        let c = a.cost(million, claude: true, backfilled: false)
        #expect(abs(c.cost - (4 + 20 + 0.2 + 5 + 8)) < 1e-9 && abs(c.uncachedPrompt - 16) < 1e-9)
        let g = list.price("g")!
        #expect(abs(g.cost(Tokens(input: 600, cacheRead: 400), claude: false, backfilled: false).cost - 0.00124) < 1e-12)
        #expect(abs(g.cost(Tokens(input: 601, cacheRead: 400), claude: false, backfilled: false).cost - 0.002484) < 1e-12, "the whole request moves to the higher rate")
        #expect(list.price("o")!.rates[0].cacheRead == 0.5 && list.price("o-free") == list.price("o"))
        #expect(list.price("unknown") == nil)
    }

    @Test func worktreesJoinTheirProject() {
        let r = ProjectName.resolve([
            1: "/h/w/Shop", 2: "/h/w/Shop/.claude/worktrees/fix", 3: "/h/.codex/worktrees/ab12/Shop",
            4: "/h/.gemini/antigravity/worktrees/Shop", 5: "/h/.codex/worktrees/cd/Unknown", 6: "/h/a/site", 7: "/h/b/site",
            8: "/h/Documents/Codex/2026-10-07/ui", 9: "",
        ], home: "/h")
        #expect(Set([1, 2, 3, 4].map { r[$0]!.key }) == ["/h/w/Shop"])
        #expect(r[5]!.name == "Unknown")
        #expect(r[6]!.name == "a/site" && r[7]!.name == "b/site")
        #expect(r[8]!.key == "codex-chats" && r[9] == .unknown)
    }

    @Test func copiesOfARequestCountOnce() throws {
        let store = try Store(path: try temp("i.sqlite", ""))
        let e = UsageEvent(key: 1, client: .claude, time: 3600, project: "p", model: "m", session: 0, complete: false, tokens: Tokens(output: 5))
        var later = e
        later.tokens.output = 8
        later.complete = true
        let r = FileRecord(signature: "s", state: FileState())
        _ = try store.write([("a", e), ("b", later), ("c", e)].map { Store.Batch(path: $0.0, client: .claude, record: r, parsed: Parsed(events: [$0.1])) })
        var b: [Event] = []
        try store.events(since: 0) { b.append($0) }
        #expect(b.count == 1 && b[0].tokens.output == 8 && b[0].complete)
        #expect(try store.fileCounts()[.claude] == 3)
    }

    @Test func twoCopiesOfTheAppShareTheIndex() throws {
        let p = try temp("i.sqlite", "")
        let a = try Store(path: p), b = try Store(path: p)
        let r = FileRecord(signature: "s", state: FileState())
        func e(_ k: Int64) -> UsageEvent { UsageEvent(key: k, client: .codex, time: 0, project: "same", model: "m", session: 0, tokens: Tokens(output: 1)) }
        _ = try a.write([Store.Batch(path: "a", client: .codex, record: r, parsed: Parsed(events: [e(1)]))])
        _ = try b.write([Store.Batch(path: "b", client: .codex, record: r, parsed: Parsed(events: [e(2)]))])
        var n = 0
        try a.events(since: 0) { _ in n += 1 }
        #expect(n == 2)
    }
}
