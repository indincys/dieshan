import Foundation
import SQLite3

/// Reads another program's database without taking a lock or touching its files: a checkpointed
/// database is read as an immutable file, one with live WAL content through read-only shared memory.
final class SQLiteFile {
    let db: OpaquePointer

    init(_ path: String) throws {
        var st = stat()
        let live = stat(path + "-wal", &st) == 0 && st.st_size > 0
        let esc = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        let uri = "file:\(esc)?" + (live ? "mode=ro&readonly_shm=1" : "immutable=1")
        var db: OpaquePointer?
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let db else {
            sqlite3_close(db)
            throw ReadError.sqlite(path)
        }
        sqlite3_busy_timeout(db, 500)
        self.db = db
    }

    /// The app's own index, while the engine may be writing to it.
    init(index path: String) throws {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK, let db else {
            sqlite3_close(db)
            throw ReadError.sqlite(path)
        }
        sqlite3_busy_timeout(db, 3000)
        self.db = db
    }

    deinit { sqlite3_close(db) }

    var failure: ReadError { .sqlite(String(cString: sqlite3_errmsg(db))) }

    func each(_ sql: String, _ args: [Int64] = [], _ row: (OpaquePointer) -> Void) throws {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, let st else { throw failure }
        defer { sqlite3_finalize(st) }
        for (i, a) in args.enumerated() { sqlite3_bind_int64(st, Int32(i + 1), a) }
        while true {
            let r = sqlite3_step(st)
            if r == SQLITE_DONE { return }
            guard r == SQLITE_ROW else { throw failure }
            autoreleasepool { row(st) }
        }
    }

    static func text(_ st: OpaquePointer, _ col: Int32) -> String? {
        sqlite3_column_text(st, col).map { String(cString: $0) }
    }

    static func json(_ st: OpaquePointer, _ col: Int32) -> [String: Any]? {
        guard let p = sqlite3_column_blob(st, col) else { return nil }
        return UnsafeRawBufferPointer(start: p, count: Int(sqlite3_column_bytes(st, col))).json()
    }
}
