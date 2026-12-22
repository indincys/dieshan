import Foundation
import SQLite3

private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

struct FileRecord {
    var signature: String
    var state: FileState
}

/// The app's own index. Holds counts, project paths, model and tool names, and what conversations are called;
/// never anything else that was said in them.
/// It outlives the clients' own cleanup of old sessions, so a schema change must migrate it, not rebuild it.
/// Not thread-safe; the engine owns it.
final class Store {
    private var db: OpaquePointer!
    private var statements: [String: OpaquePointer] = [:]
    private var nameIDs: [String: Int32] = [:]
    private(set) var names: [Int32: String] = [:]
    private(set) var titles: [Int64: String] = [:]
    private var chosen: Set<Int64> = []

    init(path: String) throws {
        guard sqlite3_open(path, &db) == SQLITE_OK else { throw ReadError.sqlite(path) }
        sqlite3_busy_timeout(db, 3000)
        try exec("""
            PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;
            CREATE TABLE IF NOT EXISTS names(id INTEGER PRIMARY KEY, text TEXT NOT NULL UNIQUE);
            CREATE TABLE IF NOT EXISTS events(
                key INTEGER PRIMARY KEY, client INTEGER NOT NULL, time INTEGER NOT NULL, project INTEGER NOT NULL,
                model INTEGER NOT NULL, session INTEGER NOT NULL, subagent INTEGER NOT NULL, complete INTEGER NOT NULL,
                input INTEGER NOT NULL, output INTEGER NOT NULL, cread INTEGER NOT NULL, cwrite INTEGER NOT NULL,
                cwrite1h INTEGER NOT NULL, reasoning INTEGER NOT NULL);
            CREATE INDEX IF NOT EXISTS events_time ON events(time);
            CREATE TABLE IF NOT EXISTS tools(
                key INTEGER PRIMARY KEY, client INTEGER NOT NULL, time INTEGER NOT NULL, project INTEGER NOT NULL, name INTEGER NOT NULL);
            CREATE TABLE IF NOT EXISTS files(path TEXT PRIMARY KEY, client INTEGER NOT NULL, signature TEXT NOT NULL, state TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS ledger(
                day TEXT NOT NULL, client INTEGER NOT NULL, model TEXT NOT NULL, requests INTEGER NOT NULL, input INTEGER NOT NULL,
                output INTEGER NOT NULL, cread INTEGER NOT NULL, cwrite INTEGER NOT NULL, PRIMARY KEY(day, client, model));
            CREATE TABLE IF NOT EXISTS titles(session INTEGER PRIMARY KEY, text TEXT NOT NULL, chosen INTEGER NOT NULL);
            CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
            """)
        try loadNames()
        // Files read before titles were kept are read once more; keys keep their requests from counting twice.
        try exec("""
            BEGIN;
            UPDATE files SET signature='', state='' WHERE client IN (1,4,5) AND NOT EXISTS (SELECT 1 FROM meta WHERE key='titles');
            INSERT OR IGNORE INTO meta VALUES('titles','1');
            COMMIT;
            """)
        try query("SELECT session, text, chosen FROM titles") { st in
            let s = sqlite3_column_int64(st, 0)
            titles[s] = String(cString: sqlite3_column_text(st, 1))
            if sqlite3_column_int(st, 2) != 0 { chosen.insert(s) }
        }
    }

    deinit {
        statements.values.forEach { sqlite3_finalize($0) }
        sqlite3_close(db)
    }

    private func loadNames() throws {
        nameIDs.removeAll()
        names.removeAll()
        try query("SELECT id, text FROM names") { st in
            let id = sqlite3_column_int(st, 0), text = String(cString: sqlite3_column_text(st, 1))
            nameIDs[text] = id
            names[id] = text
        }
    }

    func loadFiles() throws -> [String: FileRecord] {
        var out: [String: FileRecord] = [:]
        let dec = JSONDecoder()
        try query("SELECT path, signature, state FROM files") { st in
            let state = try? dec.decode(FileState.self, from: Data(String(cString: sqlite3_column_text(st, 2)).utf8))
            out[String(cString: sqlite3_column_text(st, 0))] =
                FileRecord(signature: String(cString: sqlite3_column_text(st, 1)), state: state ?? FileState())
        }
        return out
    }

    struct Batch {
        var path: String
        var client: Client
        var record: FileRecord
        var parsed: Parsed
    }

    /// Writes a batch atomically, so a file is never marked read without its events.
    /// Returns the earliest time touched.
    func write(_ batch: [Batch]) throws -> Int64? {
        var earliest: Int64?
        let enc = JSONEncoder()
        try transaction {
            for item in batch {
                for e in item.parsed.events {
                    earliest = min(earliest ?? e.time, e.time)
                    let t = e.tokens
                    try run("""
                        INSERT INTO events VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(key) DO UPDATE SET
                        input=max(input,excluded.input), output=max(output,excluded.output),
                        cread=max(cread,excluded.cread), cwrite=max(cwrite,excluded.cwrite),
                        cwrite1h=max(cwrite1h,excluded.cwrite1h), reasoning=max(reasoning,excluded.reasoning),
                        complete=max(complete,excluded.complete)
                        """, [e.key, Int64(e.client.rawValue), e.time, Int64(try id(e.project)), Int64(try id(e.model)), e.session,
                              e.subagent ? 1 : 0, e.complete ? 1 : 0, t.input, t.output, t.cacheRead, t.cacheWrite, t.cacheWrite1h, t.reasoning] as [Int64])
                }
                for t in item.parsed.tools {
                    try run("INSERT OR IGNORE INTO tools VALUES(?,?,?,?,?)",
                            [t.key, Int64(t.client.rawValue), t.time, Int64(try id(t.project)), Int64(try id(t.name))] as [Int64])
                }
                for t in item.parsed.titles where t.chosen || !chosen.contains(t.session) {
                    if t.chosen { chosen.insert(t.session) } else if titles[t.session] == t.text { continue }
                    titles[t.session] = t.text
                    try run("INSERT OR REPLACE INTO titles VALUES(?,?,?)", [t.session, t.text, Int64(t.chosen ? 1 : 0)] as [Any])
                }
                let state = String(decoding: try enc.encode(item.record.state), as: UTF8.self)
                try run("INSERT OR REPLACE INTO files VALUES(?,?,?,?)", [item.path, Int64(item.client.rawValue), item.record.signature, state])
            }
        }
        return earliest
    }

    func events(since: Int64) throws -> [Event] {
        var out: [Event] = []
        try query("""
            SELECT time, session, project, model, client, subagent, complete, input, output, cread, cwrite, cwrite1h, reasoning
            FROM events WHERE time >= \(since) ORDER BY time
            """) { st in
            func n(_ i: Int32) -> Int64 { sqlite3_column_int64(st, i) }
            guard let c = Client(rawValue: Int(n(4))) else { return }
            out.append(Event(time: n(0), session: n(1), project: Int32(n(2)), model: Int32(n(3)), client: c, subagent: n(5) != 0,
                             complete: n(6) != 0, tokens: Tokens(input: n(7), output: n(8), cacheRead: n(9), cacheWrite: n(10),
                                                                 cacheWrite1h: n(11), reasoning: n(12))))
        }
        return out
    }

    /// Tool calls per day, in local days.
    func toolCounts() throws -> [ToolCount] {
        var out: [ToolCount] = []
        try query("""
            SELECT unixepoch(date(time,'unixepoch','localtime'),'utc') AS d, client, project, name, count(*) FROM tools GROUP BY 1,2,3,4 ORDER BY 1
            """) { st in
            guard let c = Client(rawValue: Int(sqlite3_column_int(st, 1))) else { return }
            out.append(ToolCount(day: sqlite3_column_int64(st, 0), client: c, project: sqlite3_column_int(st, 2),
                                 name: sqlite3_column_int(st, 3), count: Int(sqlite3_column_int64(st, 4))))
        }
        return out
    }

    func fileCounts() throws -> [Client: Int] {
        var out: [Client: Int] = [:]
        // The lists of names are not sessions.
        try query("SELECT client, count(*) FROM files WHERE path NOT LIKE '%\(Parser.codexIndex)' AND path NOT LIKE '%\(Antigravity.summaries)' GROUP BY client") { st in
            if let c = Client(rawValue: Int(sqlite3_column_int(st, 0))) { out[c] = Int(sqlite3_column_int64(st, 1)) }
        }
        return out
    }

    // MARK: Ledger and settings

    /// Keeps the larger figure for a day, so a ledger that is pruned or removed later takes nothing away.
    func write(ledger rows: [LedgerRow]) throws {
        try transaction {
            for r in rows {
                try run("""
                    INSERT INTO ledger VALUES(?,?,?,?,?,?,?,?) ON CONFLICT(day,client,model) DO UPDATE SET requests=excluded.requests,
                    input=excluded.input, output=excluded.output, cread=excluded.cread, cwrite=excluded.cwrite
                    WHERE excluded.requests >= requests
                    """, [r.day, Int64(r.client.rawValue), r.model, r.requests, r.tokens.input, r.tokens.output, r.tokens.cacheRead, r.tokens.cacheWrite])
            }
        }
    }

    func ledger() throws -> [LedgerRow] {
        var out: [LedgerRow] = []
        try query("SELECT * FROM ledger") { st in
            func n(_ i: Int32) -> Int64 { sqlite3_column_int64(st, i) }
            guard let c = Client(rawValue: Int(n(1))) else { return }
            out.append(LedgerRow(day: String(cString: sqlite3_column_text(st, 0)), client: c, model: String(cString: sqlite3_column_text(st, 2)),
                                 requests: n(3), tokens: Tokens(input: n(4), output: n(5), cacheRead: n(6), cacheWrite: n(7))))
        }
        return out
    }

    var quota: Quota? {
        get {
            var v: Quota?
            try? query("SELECT value FROM meta WHERE key='quota'") { st in
                v = try? JSONDecoder().decode(Quota.self, from: Data(String(cString: sqlite3_column_text(st, 0)).utf8))
            }
            return v
        }
        set {
            guard let newValue, let d = try? JSONEncoder().encode(newValue) else { return }
            try? run("INSERT OR REPLACE INTO meta VALUES('quota',?)", [String(decoding: d, as: UTF8.self)])
        }
    }

    // MARK: SQLite

    func id(_ text: String) throws -> Int32 {
        if let i = nameIDs[text] { return i }
        // Another copy of the app may have added it since this one started.
        try run("INSERT OR IGNORE INTO names(text) VALUES(?)", [text])
        let st = try prepared("SELECT id FROM names WHERE text = ?")
        defer { sqlite3_reset(st) }
        sqlite3_bind_text(st, 1, text, -1, transient)
        guard sqlite3_step(st) == SQLITE_ROW else { throw failure() }
        let i = sqlite3_column_int(st, 0)
        nameIDs[text] = i
        names[i] = text
        return i
    }

    private func transaction(_ body: () throws -> Void) throws {
        try exec("BEGIN IMMEDIATE")
        do {
            try body()
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            // Names added inside the failed transaction no longer exist.
            try loadNames()
            throw error
        }
    }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }

    private func failure() -> ReadError { .sqlite(String(cString: sqlite3_errmsg(db))) }

    private func prepared(_ sql: String) throws -> OpaquePointer {
        if let s = statements[sql] { return s }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, let st else { throw failure() }
        statements[sql] = st
        return st
    }

    private func run(_ sql: String, _ args: [Int64]) throws {
        let st = try prepared(sql)
        defer { sqlite3_reset(st) }
        for (i, a) in args.enumerated() { sqlite3_bind_int64(st, Int32(i + 1), a) }
        guard sqlite3_step(st) == SQLITE_DONE else { throw failure() }
    }

    private func run(_ sql: String, _ args: [Any]) throws {
        let st = try prepared(sql)
        defer { sqlite3_reset(st) }
        for (i, a) in args.enumerated() {
            if let n = a as? Int64 { sqlite3_bind_int64(st, Int32(i + 1), n) }
            else if let s = a as? String { sqlite3_bind_text(st, Int32(i + 1), s, -1, transient) }
        }
        guard sqlite3_step(st) == SQLITE_DONE else { throw failure() }
    }

    private func query(_ sql: String, _ row: (OpaquePointer) -> Void) throws {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, let st else { throw failure() }
        defer { sqlite3_finalize(st) }
        while sqlite3_step(st) == SQLITE_ROW { row(st) }
    }
}
