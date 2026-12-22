import CoreServices
import Foundation

/// Everything the interface needs, copied out of the index.
public struct Snapshot: Sendable {
    /// Sorted by time.
    public var events: [Event] = []
    /// History cc-switch has for sessions that were deleted; sorted by time.
    public var backfill: [Event] = []
    public var tools: [ToolCount] = []
    public var names: [Int32: String] = [:]
    /// What conversations are called, by session.
    public var titles: [Int64: String] = [:]
    public var files: [Client: Int] = [:]
    public var quota: Quota?
    public var updated = Date.distantPast
    /// Nil when idle; otherwise the share of files read so far.
    public var progress: Double?
    /// Files that could not be read this time. They are retried on their next change and on the hourly scan.
    public var failures = 0
    public init() {}
}

/// Finds session files, reads what changed, and keeps the snapshot current. Reads local files only.
public final class UsageEngine: @unchecked Sendable {
    struct Source {
        let client: Client
        /// A folder to search, or the one file itself.
        let dir: String
        let matches: @Sendable (String) -> Bool
    }

    private let queue = DispatchQueue(label: "usage.engine", qos: .utility)
    private let sources: [Source]
    private let store: Store
    private var files: [String: FileRecord]
    private var snapshot = Snapshot()
    private var stream: FSEventStreamRef?
    private var timer: DispatchSourceTimer?
    private let ledgerPath: String
    private var toolsRead = Date.distantPast
    private let onChange: @Sendable (Snapshot) -> Void

    public init(home: String, database: String, onChange: @escaping @Sendable (Snapshot) -> Void) throws {
        let jsonl: @Sendable (String) -> Bool = { $0.hasSuffix(".jsonl") }
        let rollout: @Sendable (String) -> Bool = { $0.hasSuffix(".jsonl") || $0.hasSuffix(".jsonl.zst") }
        let db: @Sendable (String) -> Bool = { $0.hasSuffix(".db") }
        sources = [
            Source(client: .claude, dir: home + "/.claude/projects", matches: jsonl),
            Source(client: .codex, dir: home + "/.codex/sessions", matches: rollout),
            Source(client: .codex, dir: home + "/.codex/archived_sessions", matches: rollout),
            Source(client: .antigravity, dir: home + "/.gemini/antigravity/conversations", matches: db),
            Source(client: .antigravity, dir: home + "/.gemini/antigravity-cli/conversations", matches: db),
            Source(client: .codex, dir: home + "/.codex" + Parser.codexIndex, matches: jsonl),
            Source(client: .antigravity, dir: home + "/.gemini/antigravity" + Antigravity.summaries, matches: db),
            Source(client: .antigravity, dir: home + "/.gemini/antigravity-cli" + Antigravity.summaries, matches: db),
            Source(client: .dsh, dir: home + "/.dsh/sessions", matches: { $0.hasSuffix(".jsonl.zstd") }),
            Source(client: .opencode, dir: home + "/.local/share/opencode/opencode.db", matches: db),
        ]
        ledgerPath = home + "/.cc-switch/cc-switch.db"
        store = try Store(path: database)
        files = try store.loadFiles()
        self.onChange = onChange
    }

    /// Shows what is already indexed, catches up, then follows changes.
    public func start() {
        queue.async { [self] in
            snapshot.quota = store.quota
            reload(since: 0, full: true)
            watch()
            scanAll()
            let t = DispatchSource.makeTimerSource(queue: queue)
            // File events do the real work; this only catches anything they missed.
            t.schedule(deadline: .now() + 3600, repeating: 3600, leeway: .seconds(300))
            t.setEventHandler { [weak self] in self?.scanAll() }
            t.resume()
            timer = t
        }
    }

    public func refresh() { queue.async { self.scanAll() } }

    /// One full pass on the calling thread, for the command-line check.
    public func scanOnce() -> Snapshot {
        queue.sync {
            scanAll()
            return snapshot
        }
    }

    // MARK: Scanning

    private struct Job {
        let client: Client
        let path: String
        let signature: String
        let modified: Int
    }

    private func scanAll() {
        var jobs: [Job] = []
        for s in sources {
            guard let root = strdup(s.dir) else { continue }
            defer { free(root) }
            var argv: [UnsafeMutablePointer<CChar>?] = [root, nil]
            guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_COMFOLLOW | FTS_NOCHDIR, nil) else { continue }
            defer { fts_close(fts) }
            while let e = fts_read(fts) {
                guard Int32(e.pointee.fts_info) == FTS_F, let st = e.pointee.fts_statp else { continue }
                let path = String(cString: e.pointee.fts_path)
                if s.matches(path), let j = job(s.client, path, st.pointee) { jobs.append(j) }
            }
        }
        process(jobs, full: true)
    }

    private func scan(_ changed: Set<String>) {
        var jobs: [Job] = []
        for path in changed {
            guard let s = sources.first(where: { (path == $0.dir || path.hasPrefix($0.dir + "/")) && $0.matches(path) }) else { continue }
            var st = stat()
            if lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFREG, let j = job(s.client, path, st) { jobs.append(j) }
        }
        if !jobs.isEmpty { process(jobs, full: false) }
    }

    /// Nil when the file is exactly as it was last read.
    private func job(_ client: Client, _ path: String, _ st: stat) -> Job? {
        var sig = "\(st.st_size).\(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec)"
        var modified = st.st_mtimespec.tv_sec
        if client == .antigravity || client == .opencode {
            var w = stat()
            if stat(path + "-wal", &w) == 0, w.st_size > 0 {
                sig += "+\(w.st_size).\(w.st_mtimespec.tv_sec).\(w.st_mtimespec.tv_nsec)"
                modified = max(modified, w.st_mtimespec.tv_sec)
            }
        }
        if files[path]?.signature == sig { return nil }
        return Job(client: client, path: path, signature: sig, modified: modified)
    }

    private func process(_ unsorted: [Job], full: Bool) {
        // Newest first, so today is right within seconds even on the very first run.
        let jobs = unsorted.sorted { $0.modified > $1.modified }
        var failures = 0
        var dirty: Int64?
        var lastPublish = Date()
        var publishCost = 0.0
        let step = 96
        for start in stride(from: 0, to: jobs.count, by: step) {
            let part = Array(jobs[start..<min(start + step, jobs.count)])
            var results = [Store.Batch?](repeating: nil, count: part.count)
            let known = part.map { files[$0.path]?.state }
            results.withUnsafeMutableBufferPointer { buf in
                nonisolated(unsafe) let slots = buf
                DispatchQueue.concurrentPerform(iterations: part.count) { i in
                    slots[i] = Self.read(part[i], known[i])
                }
            }
            let done = results.compactMap { $0 }
            failures += part.count - done.count
            do {
                if let t = try store.write(done) { dirty = min(dirty ?? t, t) }
                for d in done {
                    files[d.path] = d.record
                    if let q = d.parsed.quota, q.seen > snapshot.quota?.seen ?? .distantPast {
                        snapshot.quota = q
                        store.quota = q
                    }
                }
            } catch {
                failures += done.count
            }
            // Summing gets slower as the index fills; keep it to a small share of the work.
            if jobs.count > step, Date().timeIntervalSince(lastPublish) > max(1.5, publishCost * 15) {
                let began = Date()
                snapshot.progress = Double(start + part.count) / Double(jobs.count)
                reload(since: dirty)
                dirty = nil
                lastPublish = Date()
                publishCost = lastPublish.timeIntervalSince(began)
            }
        }
        snapshot.progress = nil
        snapshot.failures = failures
        snapshot.updated = Date()
        reload(since: dirty, full: full)
        // malloc keeps the big read buffers of a long scan for reuse; an app that idles all day should not.
        if jobs.count > step { malloc_zone_pressure_relief(nil, 0) }
    }

    private static func read(_ job: Job, _ known: FileState?) -> Store.Batch? {
        var state = known ?? FileState()
        if job.client != .antigravity, job.client != .opencode {
            // A file shorter than what was read has been rewritten: start over. Keys keep it from counting twice.
            let size = Int64(job.signature.prefix { $0 != "." }) ?? 0
            if size < state.offset { state = FileState() }
        }
        guard let parsed = try? Parser.parse(job.client, path: job.path, state: &state) else { return nil }
        return Store.Batch(path: job.path, client: job.client, record: FileRecord(signature: job.signature, state: state), parsed: parsed)
    }

    /// Re-reads events from `since` on and publishes. A full pass also refreshes the backfill and tool counts.
    private func reload(since: Int64?, full: Bool = false) {
        if let since, let fresh = try? store.events(since: since) {
            // Sorted by time, so what changed is always at the end.
            var keep = snapshot.events.count
            while keep > 0, snapshot.events[keep - 1].time >= since { keep -= 1 }
            snapshot.events.removeSubrange(keep...)
            snapshot.events += fresh
        }
        if full {
            if let rows = try? Ledger.read(ledgerPath) { try? store.write(ledger: rows) }
            let rows = (try? store.ledger()) ?? []
            snapshot.backfill = Ledger.missing(rows, events: snapshot.events, names: store.names,
                                               id: { (try? self.store.id($0)) ?? 0 }, calendar: .current, now: Date())
            snapshot.files = (try? store.fileCounts()) ?? [:]
        }
        if full || Date().timeIntervalSince(toolsRead) > 60 {
            snapshot.tools = (try? store.toolCounts()) ?? []
            toolsRead = Date()
        }
        snapshot.names = store.names
        snapshot.titles = store.titles
        onChange(snapshot)
    }

    // MARK: Watching

    private func watch() {
        let dirs = sources.map(\.dir).filter { FileManager.default.fileExists(atPath: $0) }
        guard !dirs.isEmpty else { return }
        var ctx = FSEventStreamContext()
        ctx.info = Unmanaged.passUnretained(self).toOpaque()
        let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
            let me = Unmanaged<UsageEngine>.fromOpaque(info!).takeUnretainedValue()
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            me.scan(Set(list.map { $0.hasSuffix(".db-wal") ? String($0.dropLast(4)) : $0 }))
        }
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagIgnoreSelf
        stream = FSEventStreamCreate(nil, callback, &ctx, dirs as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 4, UInt32(flags))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
    }
}
