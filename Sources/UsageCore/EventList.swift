import Foundation
import SQLite3

/// Every request, sorted by time. All but the latest days lie in a file and are mapped only while they are being
/// summed: half a million requests would otherwise take more memory than the rest of the app together.
public struct EventList: Sendable {
    private var file: EventFile?
    /// How many of the file's records belong to this list. Later ones may have been added for a newer list.
    private(set) var filed = 0
    /// The latest requests, still changing.
    private var tail: [Record] = []

    public init() {}
    /// `events` must be sorted by time.
    public init(_ events: [Event]) { tail = events.map(Record.init) }

    public var count: Int { filed + tail.count }

    /// One request in 56 bytes. No single request comes near four billion tokens.
    struct Record {
        var session: Int64
        var time: Int64
        var project: Int32
        var model: Int32
        var input, output, cacheRead, cacheWrite, cacheWrite1h, reasoning: UInt32
        var client: UInt8
        var flags: UInt8

        init(_ e: Event) {
            session = e.session
            time = e.time
            project = e.project
            model = e.model
            input = UInt32(e.tokens.input)
            output = UInt32(e.tokens.output)
            cacheRead = UInt32(e.tokens.cacheRead)
            cacheWrite = UInt32(e.tokens.cacheWrite)
            cacheWrite1h = UInt32(e.tokens.cacheWrite1h)
            reasoning = UInt32(e.tokens.reasoning)
            client = UInt8(e.client.rawValue)
            flags = (e.subagent ? 1 : 0) | (e.complete ? 2 : 0)
        }

        var event: Event {
            Event(time: time, session: session, project: project, model: model, client: Client(rawValue: Int(client))!,
                  subagent: flags & 1 != 0, complete: flags & 2 != 0,
                  tokens: Tokens(input: Int64(input), output: Int64(output), cacheRead: Int64(cacheRead), cacheWrite: Int64(cacheWrite),
                                 cacheWrite1h: Int64(cacheWrite1h), reasoning: Int64(reasoning)))
        }
    }

    // MARK: Reading

    /// The requests with `from <= time < to`, in order.
    public func each(_ from: Int64 = .min, _ to: Int64 = .max, _ body: (Event) -> Void) {
        if let file, filed > 0 {
            let a = file.lower(from, filed), b = to == .max ? filed : file.lower(to, filed)
            file.read(a..<b) { for r in $0 { body(r.event) } }
        }
        for r in tail[Self.lower(tail, from)..<(to == .max ? tail.count : Self.lower(tail, to))] { body(r.event) }
    }

    /// Those in the file only, from the `start`th on; and the rest.
    func eachFiled(from start: Int, _ body: (Event) -> Void) { file?.read(start..<filed) { for r in $0 { body(r.event) } } }
    func eachLatest(_ body: (Event) -> Void) { for r in tail { body(r.event) } }
    func sharesFile(with other: EventList) -> Bool { file === other.file }

    private static func lower(_ a: [Record], _ t: Int64) -> Int {
        var lo = 0, hi = a.count
        while lo < hi {
            let m = (lo + hi) / 2
            if a[m].time < t { lo = m + 1 } else { hi = m }
        }
        return lo
    }

    // MARK: Changing

    /// Replaces everything from `since` on with what `read` delivers, in order. What is older than `settled` is filed away.
    mutating func replace(since: Int64, settled: Int64, _ read: ((Event) -> Void) throws -> Void) throws {
        var out = self
        let old = out.file.map { $0.lower(since, out.filed) } ?? 0
        if old < out.filed {
            // The file is shared with lists still being summed, so what is in it never changes.
            let copy = try EventFile()
            try out.file!.read(0..<old) { try copy.append($0) }
            out.file = copy
            out.filed = old
        }
        out.tail.removeSubrange(Self.lower(out.tail, since)...)
        try out.settle(settled)
        var batch: [Record] = [], failure: Error?
        try read { e in
            if e.time >= settled || !out.tail.isEmpty { out.tail.append(Record(e)); return }
            batch.append(Record(e))
            if batch.count == 4096 {
                do { try out.file(&batch) } catch { failure = failure ?? error }
            }
        }
        try out.file(&batch)
        if let failure { throw failure }
        self = out
    }

    private mutating func settle(_ t: Int64) throws {
        let n = Self.lower(tail, t)
        guard n > 0 else { return }
        var old = Array(tail[..<n])
        try file(&old)
        tail = Array(tail[n...])
    }

    private mutating func file(_ records: inout [Record]) throws {
        guard !records.isEmpty else { return }
        // Two lists that share a file must not both add to it.
        if file == nil || file!.count != filed {
            let copy = try EventFile()
            if let file { try file.read(0..<filed) { try copy.append($0) } }
            file = copy
        }
        try records.withUnsafeBufferPointer { try file!.append($0) }
        filed += records.count
        records.removeAll(keepingCapacity: true)
    }
}

/// Records in a file that has no name: it is gone when the app is, however that ends. Only ever added to.
private final class EventFile: @unchecked Sendable {
    typealias Record = EventList.Record
    private static let size = MemoryLayout<Record>.stride
    private let fd: Int32
    /// Only the engine adds, on its own queue; readers go by the count in their list.
    private(set) var count = 0

    init() throws {
        var name = Array((NSTemporaryDirectory() + "events.XXXXXX").utf8CString)
        fd = mkstemp(&name)
        guard fd >= 0 else { throw ReadError.open(String(cString: name)) }
        unlink(name)
    }

    deinit { close(fd) }

    func append(_ r: UnsafeBufferPointer<Record>) throws {
        let bytes = UnsafeRawBufferPointer(r)
        var done = 0
        while done < bytes.count {
            let n = pwrite(fd, bytes.baseAddress! + done, bytes.count - done, off_t(count * Self.size + done))
            guard n > 0 else { throw ReadError.open("events") }
            done += n
        }
        count += r.count
    }

    /// Maps a part of the file at a time, and lets go of it again.
    func read(_ range: Range<Int>, _ body: (UnsafeBufferPointer<Record>) throws -> Void) rethrows {
        let page = Int(getpagesize()), step = 1 << 16
        var at = range.lowerBound
        while at < range.upperBound {
            let end = min(range.upperBound, at + step), first = at * Self.size / page * page, length = end * Self.size - first
            guard let p = mmap(nil, length, PROT_READ, MAP_SHARED, fd, off_t(first)), p != MAP_FAILED else { fatalError("cannot read events: \(errno)") }
            defer { munmap(p, length) }
            try body(UnsafeBufferPointer(start: (p + (at * Self.size - first)).assumingMemoryBound(to: Record.self), count: end - at))
            at = end
        }
    }

    /// The first of `n` records that is not before `t`.
    func lower(_ t: Int64, _ n: Int) -> Int {
        var lo = 0, hi = n
        while lo < hi {
            let m = (lo + hi) / 2
            var time: Int64 = 0
            pread(fd, &time, 8, off_t(m * Self.size + MemoryLayout<Record>.offset(of: \.time)!))
            if time < t { lo = m + 1 } else { hi = m }
        }
        return lo
    }
}

/// What conversations are called. Looked up in the index when needed: there are tens of thousands, a few are shown.
public struct Titles: Sendable, ExpressibleByDictionaryLiteral {
    private(set) var path: String?
    private var known: [Int64: String] = [:]
    public init(dictionaryLiteral elements: (Int64, String)...) { known = Dictionary(uniqueKeysWithValues: elements) }
    init(index path: String) { self.path = path }

    func of(_ sessions: [Int64]) -> [Int64: String] {
        guard let path, !sessions.isEmpty else { return known }
        var out: [Int64: String] = [:]
        try? SQLiteFile(index: path).each("SELECT session, text FROM titles WHERE session IN (\(sessions.map(String.init).joined(separator: ",")))") { st in
            out[sqlite3_column_int64(st, 0)] = SQLiteFile.text(st, 1)
        }
        return out
    }
}
