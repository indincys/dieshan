import CoreServices
import Foundation
import os

/// Everything the interface needs, copied out of the index.
public struct Snapshot: Sendable {
    /// Sorted by time.
    public var events = EventList()
    /// History cc-switch has for sessions that were deleted; sorted by time.
    public var backfill: [Event] = []
    public var tools: [ToolCount] = []
    public var names: [Int32: String] = [:]
    /// What conversations are called, by session.
    public var titles: Titles = [:]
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
        /// Clients may keep these files open and add to them. A database is noticed by the log that appears beside it.
        var grows = false
    }

    private let queue = DispatchQueue(label: "usage.engine", qos: .utility)
    private let sources: [Source]
    private let store: Store
    private var snapshot = Snapshot()
    private var stream: FSEventStreamRef?
    private var timer: DispatchSourceTimer?
    private let ledgerPath: String
    private var toolsCounted = Date.distantPast
    private var close = false
    /// Files written to lately, and what each looked like when last seen. A client that keeps its session open while it
    /// writes sets off no file event until it closes it, so these are looked at again and again.
    private var hot: [String: Hot] = [:]
    private struct Hot { let client: Client, signature: String, modified: Int }
    private static let hotFor = 2 * 86400
    private var walked = Date.distantPast
    /// When the files that grow were last gone through for ones written to since.
    private var sought = Date.distantPast
    private var poll: DispatchSourceTimer?
    private let onChange: @Sendable (Snapshot) -> Void

    public init(home: String, database: String, onChange: @escaping @Sendable (Snapshot) -> Void) throws {
        let jsonl: @Sendable (String) -> Bool = { $0.hasSuffix(".jsonl") }
        let rollout: @Sendable (String) -> Bool = { $0.hasSuffix(".jsonl") || $0.hasSuffix(".jsonl.zst") }
        let db: @Sendable (String) -> Bool = { $0.hasSuffix(".db") }
        sources = [
            Source(client: .claude, dir: home + "/.claude/projects", matches: jsonl, grows: true),
            Source(client: .codex, dir: home + "/.codex/sessions", matches: rollout, grows: true),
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
        try? store.readTimings(since: Int(Date().timeIntervalSince1970) - 7 * 86400)
        snapshot.titles = Titles(index: database)
        self.onChange = onChange
    }

    /// Shows what is already indexed, catches up, then follows changes.
    public func start() {
        queue.async { [self] in
            snapshot.quota = store.quota
            reload(since: 0, full: true, recount: true)
            watch()
            scanAll()
            let t = DispatchSource.makeTimerSource(queue: queue)
            // File events and the look at the hot files do the real work; this only catches anything they missed.
            t.schedule(deadline: .now() + 3600, repeating: 3600, leeway: .seconds(300))
            t.setEventHandler { [weak self] in self?.scanAll() }
            t.resume()
            timer = t
            glance()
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

    private func scanAll() { process(walk(), full: true) }

    /// Goes through all the folders for files that changed since they were read.
    private func walk() -> [Job] {
        (walked, sought) = (Date(), Date())
        let old = Int(walked.timeIntervalSince1970) - Self.hotFor
        hot = hot.filter { $0.value.modified > old }
        return go(through: sources)
    }

    /// Finds old sessions taken up again, which are not among the hot files yet. Cheap: what was not written to since
    /// the last time is passed over unread.
    private func seek() -> [Job] {
        let since = Int(sought.timeIntervalSince1970) - 2
        sought = Date()
        return go(through: sources.filter(\.grows), since: since)
    }

    private func go(through sources: [Source], since: Int = .min) -> [Job] {
        var jobs: [Job] = []
        for s in sources {
            guard let root = strdup(s.dir) else { continue }
            defer { free(root) }
            var argv: [UnsafeMutablePointer<CChar>?] = [root, nil]
            guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_COMFOLLOW | FTS_NOCHDIR, nil) else { continue }
            defer { fts_close(fts) }
            while let e = fts_read(fts) {
                guard Int32(e.pointee.fts_info) == FTS_F, let st = e.pointee.fts_statp, st.pointee.st_mtimespec.tv_sec >= since else { continue }
                let path = String(cString: e.pointee.fts_path)
                if s.matches(path), let j = job(s.client, path, st.pointee) { jobs.append(j) }
            }
        }
        return jobs
    }

    /// Looks at the hot files every second while someone is watching, and now and then for the figure in the menu bar.
    private func glance() {
        poll?.cancel()
        let t = DispatchSource.makeTimerSource(queue: queue), every = close ? 1.0 : 15
        t.schedule(deadline: .now() + every, repeating: every, leeway: .milliseconds(close ? 200 : 5000))
        t.setEventHandler { [weak self] in self?.lookAgain() }
        t.resume()
        poll = t
    }

    private func lookAgain() {
        var jobs: [Job] = []
        if close, Date().timeIntervalSince(walked) > 120 {
            jobs = walk()
        } else {
            for (path, h) in hot {
                var st = stat()
                guard lstat(path, &st) == 0 else {
                    hot[path] = nil
                    continue
                }
                // One that could not be read is tried again when it changes, not every second.
                if Self.look(h.client, path, st).signature != h.signature, let j = job(h.client, path, st) { jobs.append(j) }
            }
            if Date().timeIntervalSince(sought) > (close ? 3 : 60) {
                let known = Set(jobs.map(\.path))
                jobs += seek().filter { !known.contains($0.path) }
            }
        }
        if !jobs.isEmpty { process(jobs, full: false) }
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
        let (sig, modified) = Self.look(client, path, st)
        if modified > Int(Date().timeIntervalSince1970) - Self.hotFor { hot[path] = Hot(client: client, signature: sig, modified: modified) }
        if store.signature(of: path) == sig { return nil }
        return Job(client: client, path: path, signature: sig, modified: modified)
    }

    private static func look(_ client: Client, _ path: String, _ st: stat) -> (signature: String, modified: Int) {
        var sig = "\(st.st_size).\(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec)"
        var modified = st.st_mtimespec.tv_sec
        if client == .antigravity || client == .opencode {
            var w = stat()
            if stat(path + "-wal", &w) == 0, w.st_size > 0 {
                sig += "+\(w.st_size).\(w.st_mtimespec.tv_sec).\(w.st_mtimespec.tv_nsec)"
                modified = max(modified, w.st_mtimespec.tv_sec)
            }
        }
        return (sig, modified)
    }

    private func process(_ unsorted: [Job], full: Bool) {
        // Newest first, so today is right within seconds even on the very first run.
        let jobs = unsorted.sorted { $0.modified > $1.modified }
        var failures = 0
        var dirty: Int64?
        var lastPublish = Date()
        var publishCost = 0.0
        let step = 32
        // Counted again from scratch now and then; in between, new calls are added one by one.
        let recount = full && (jobs.count > step || Date().timeIntervalSince(toolsCounted) > 60)
        for start in stride(from: 0, to: jobs.count, by: step) {
            let part = Array(jobs[start..<min(start + step, jobs.count)])
            var results = [Store.Batch?](repeating: nil, count: part.count)
            let known = part.map { store.state(of: $0.path) }
            results.withUnsafeMutableBufferPointer { buf in
                nonisolated(unsafe) let slots = buf
                // Two at a time: each may hold a file's worth of lines, and the disk is not faster for more.
                let next = OSAllocatedUnfairLock(initialState: 0)
                DispatchQueue.concurrentPerform(iterations: min(2, part.count)) { _ in
                    while true {
                        let i = next.withLock { n in
                            n += 1
                            return n - 1
                        }
                        guard i < part.count else { return }
                        autoreleasepool { slots[i] = Self.read(part[i], known[i]) }
                    }
                }
            }
            let done = results.compactMap { $0 }
            failures += part.count - done.count
            do {
                let wrote = try store.write(done)
                if let t = wrote.since { dirty = min(dirty ?? t, t) }
                if !recount { count(wrote.tools) }
                for d in done {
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
        reload(since: dirty, full: full, recount: recount)
        // malloc keeps the big read buffers of a long scan for reuse; an app that idles all day should not.
        store.rest()
        malloc_zone_pressure_relief(nil, 0)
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
    private func reload(since: Int64?, full: Bool = false, recount: Bool = false) {
        if let since {
            // Work goes on in today's sessions; what is older seldom changes and need not be kept at hand.
            let today = Int64(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)
            try? snapshot.events.replace(since: since, settled: today) { try store.events(since: since, $0) }
        }
        if full {
            if let rows = try? Ledger.read(ledgerPath) { try? store.write(ledger: rows) }
            let rows = (try? store.ledger()) ?? []
            snapshot.backfill = Ledger.missing(rows, events: snapshot.events, names: store.names,
                                               id: { (try? self.store.id($0)) ?? 0 }, calendar: .current, now: Date())
            snapshot.files = (try? store.fileCounts()) ?? [:]
        }
        if recount {
            snapshot.tools = (try? store.toolCounts()) ?? []
            toolsCounted = Date()
        }
        snapshot.names = store.names
        onChange(snapshot)
    }

    /// Adds single calls to the daily counts, which were counted in full at the last full pass.
    private func count(_ calls: [Store.ToolCall]) {
        for c in calls {
            let day = Int64(Calendar.current.startOfDay(for: Date(timeIntervalSince1970: Double(c.time))).timeIntervalSince1970)
            if let i = snapshot.tools.lastIndex(where: { $0.day == day && $0.name == c.name && $0.project == c.project && $0.client == c.client }) {
                snapshot.tools[i].count += 1
            } else {
                snapshot.tools.append(ToolCount(day: day, client: c.client, project: c.project, name: c.name, count: 1))
            }
        }
    }

    // MARK: Watching

    /// Someone is looking: requests show up within a second or so instead of being gathered for a few.
    public func follow(closely: Bool) {
        queue.async { [self] in
            guard closely != close else { return }
            close = closely
            guard let old = stream else { return }
            glance()
            let last = FSEventStreamGetLatestEventId(old)
            FSEventStreamFlushSync(old)
            FSEventStreamStop(old)
            FSEventStreamInvalidate(old)
            FSEventStreamRelease(old)
            stream = nil
            watch(since: last)
        }
    }

    private func watch(since: FSEventStreamEventId = FSEventStreamEventId(kFSEventStreamEventIdSinceNow)) {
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
                                     since, close ? 1 : 4, UInt32(flags))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
    }
}
