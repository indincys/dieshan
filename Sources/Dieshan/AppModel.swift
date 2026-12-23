import AppKit
import OSLog
import PriceLink
import ServiceManagement
import SwiftUI
import UsageCore

enum MenuBarMetric: String, CaseIterable, Identifiable {
    case total = "今日总量", output = "今日输出", cost = "今日金额", none = "仅图标"
    var id: String { rawValue }
}

enum Measure: String, CaseIterable, Identifiable {
    case tokens = "Token", cost = "金额"
    var id: String { rawValue }
}

enum Preset: String, CaseIterable, Identifiable {
    case today = "今天", week = "7 天", month = "30 天", all = "全部"
    var id: String { rawValue }
}

/// What the lower half of the statistics window shows.
enum Page: String, CaseIterable, Identifiable {
    case overview = "概览", log = "请求日志"
    var id: String { rawValue }
}

/// Where milestones are celebrated.
enum Festivity: String, CaseIterable, Identifiable {
    case all = "在屏幕上庆祝", panel = "只在面板里", none = "关闭"
    var id: String { rawValue }
}

@MainActor @Observable
final class AppModel {
    private(set) var today = Today()
    private(set) var journey = Journey()
    private(set) var stats: Stats?
    /// For the chosen days, client and project.
    private(set) var report = Report()
    /// The same without the project filter: the project table stays whole while one of its rows is picked.
    private(set) var everyProject = Report()
    /// The days the report covers; `from` and `to` may already be ahead of it.
    private(set) var covered: (from: Date, to: Date) = (.distantPast, .distantPast)
    private(set) var findings = Findings()
    private(set) var todayFindings = Findings()
    private(set) var indexing: Double?
    private(set) var updated: Date?
    private(set) var failures = 0
    private(set) var quota: Quota?
    private(set) var startError: String?

    private(set) var from = Calendar.current.startOfDay(for: Date())
    private(set) var to = Calendar.current.startOfDay(for: Date())
    /// Set while the range is one of the fixed ones, so that "today" moves on at midnight.
    private(set) var preset: Preset? = .week
    var project: String? { didSet { if project != oldValue { held = .distantPast; recompute() } } }
    var client: Client? { didSet { if client != oldValue { held = .distantPast; recompute() } } }
    var measure = Measure.tokens
    var page = Page.overview
    /// The landscape in kinds of token rather than clients.
    var byKind = false
    /// Every client's part of the chosen days and project, whichever client is picked.
    private(set) var shares: [Client: Stats.Share] = [:]
    /// Narrow the request log only.
    var logModel: String?
    var logSession: LogSession?
    struct LogSession: Equatable { let id: Int64, title: String }
    /// The last few requests, the latest first.
    private(set) var recent: [RequestRow] = []
    /// Moves on whenever there are new figures.
    var recordsVersion: Int { statsVersion }
    /// The panel is open; requests should show up as they come in.
    var panelOpen = false { didSet { engine?.follow(closely: panelOpen || windowOpen) } }
    /// The report behind the window is only worked out while someone is looking.
    var windowOpen = false { didSet { engine?.follow(closely: panelOpen || windowOpen); if windowOpen { recompute() } } }

    var metric: MenuBarMetric { didSet { UserDefaults.standard.set(metric.rawValue, forKey: "metric") } }
    var festivity: Festivity { didSet { UserDefaults.standard.set(festivity.rawValue, forKey: "festivity") } }
    /// Milestones already marked, kept across launches.
    @ObservationIgnored private var marked: MilestoneLog?
    /// Off while pictures are drawn, so that checking the layout neither celebrates nor uses up a milestone.
    @ObservationIgnored var celebrates = true
    @ObservationIgnored private let log = Logger(subsystem: "local.dieshan", category: "milestones")
    private(set) var launchesAtLogin = SMAppService.mainApp.status == .enabled

    private(set) var prices = PriceList.empty
    private(set) var priceError: String?
    private(set) var fetchingPrices = false
    var pricesOnline: Bool {
        didSet {
            UserDefaults.standard.set(pricesOnline, forKey: "pricesOnline")
            if pricesOnline { refreshPrices() }
        }
    }

    private var snapshot = Snapshot()
    /// Counts changes to the records and prices, so that what has not changed is not summed again.
    private var version = 0
    private var statsVersion = -1
    private var everyQuery: (query: Query, version: Int)?
    private var engine: UsageEngine?
    private var work: Task<Void, Never>?
    private var again = false
    var working: Bool { work != nil }
    private let folder: URL

    init() {
        let defaults = UserDefaults.standard
        metric = defaults.string(forKey: "metric").flatMap(MenuBarMetric.init) ?? .total
        festivity = defaults.string(forKey: "festivity").flatMap(Festivity.init) ?? .all
        marked = defaults.data(forKey: "milestones").flatMap { try? JSONDecoder().decode(MilestoneLog.self, from: $0) }
        pricesOnline = defaults.object(forKey: "pricesOnline") as? Bool ?? true
        folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Dieshan")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // The first version's index lacked sessions and tools; every file it was built from is read again.
            for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(at: folder.appendingPathComponent("index.sqlite" + s)) }
            engine = try UsageEngine(home: realHome, database: folder.appendingPathComponent("usage.sqlite").path) { [weak self] snapshot in
                Task { @MainActor in self?.receive(snapshot) }
            }
        } catch {
            startError = "无法打开索引：\(error)"
        }
        if let d = try? Data(contentsOf: pricesFile), let p = try? JSONDecoder().decode(PriceList.self, from: d) { prices = p }
        engine?.start()
        refreshPrices()
        let timer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPrices() }
        }
        timer.tolerance = 300
        RunLoop.main.add(timer, forMode: .common)
        NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.recompute() }
        }
    }

    var menuBarText: String? {
        switch metric {
        case .total: Format.compact(today.amount.tokens.total)
        case .output: Format.compact(today.amount.tokens.output)
        case .cost: prices.prices.isEmpty ? Format.compact(today.amount.tokens.total) : Format.money(today.amount.cost)
        case .none: nil
        }
    }

    var hasPrices: Bool { !prices.prices.isEmpty }

    func rescan() { engine?.refresh() }

    // MARK: Range

    func choose(_ p: Preset) {
        preset = p
        held = .distantPast
        recompute()
    }

    func choose(from a: Date, to b: Date) {
        preset = nil
        from = min(a, b)
        to = max(a, b)
        held = .distantPast
        recompute()
    }

    private func applyPreset() {
        guard let preset else { return }
        let cal = Calendar.current
        to = cal.startOfDay(for: Date())
        from = switch preset {
        case .today: to
        case .week: cal.date(byAdding: .day, value: -6, to: to)!
        case .month: cal.date(byAdding: .day, value: -29, to: to)!
        case .all: stats?.firstDay ?? to
        }
    }

    /// Something is moving under the pointer: new figures wait until it has come to rest, so that the two do not
    /// compete for the same frames. What is asked for by hand, another range or project, does not wait.
    func hold() { held = Date().addingTimeInterval(0.6) }
    @ObservationIgnored private var held = Date.distantPast

    // MARK: Results

    private func receive(_ s: Snapshot) {
        snapshot = s
        version += 1
        indexing = s.progress
        failures = s.failures
        quota = s.quota
        if s.updated != .distantPast { updated = s.updated }
        recompute()
    }

    /// Works everything out off the main thread. Calls that come in meanwhile are answered by one more pass.
    func recompute() {
        if work != nil {
            again = true
            return
        }
        applyPreset()
        let s = snapshot, p = prices, old = stats, open = windowOpen, all = preset == .all, now = version, same = statsVersion == version
        let had = everyQuery, hadEvery = everyProject
        // Half-read history has wrong totals, and may still be summed when the rest is already in.
        let whole = s.progress == nil && s.updated != .distantPast
        var q = Query(from: from, to: to, project: project, client: client)
        work = Task.detached(priority: .userInitiated) { [weak self] in
            let stats = same ? old! : Stats(s, prices: p, home: realHome, after: old)
            let today = stats.today(), journey = stats.journey(), day = Calendar.current.startOfDay(for: Date())
            let found = stats.findings(Query(from: day, to: day))
            var report: Report?, every: Report?, findings = Findings(), days = (q.from, q.to), shares: [Client: Stats.Share] = [:]
            if open {
                if all { q.from = stats.firstDay }
                days = (q.from, q.to)
                let r = stats.report(q)
                report = r
                shares = stats.shares(q)
                findings = stats.findings(q, months: true)
                if q.project != nil {
                    q.project = nil
                    // Picking a project leaves the list of projects as it was.
                    every = had.map { $0.query == q && $0.version == now } == true ? hadEvery : stats.report(q)
                } else {
                    every = r
                }
            }
            q.project = nil
            let recent = stats.requests(RequestFilter(from: Calendar.current.date(byAdding: .day, value: -30, to: day)!, to: day), limit: 4)
            await self?.settle()
            await self?.finish(stats, recent, today, found, journey, report, every, findings, shares, days, whole, (q, now))
        }
    }

    private func settle() async {
        while held > Date() { try? await Task.sleep(for: .milliseconds(20)) }
    }

    private func finish(_ s: Stats, _ latest: [RequestRow], _ t: Today, _ tf: Findings, _ j: Journey, _ r: Report?, _ e: Report?, _ f: Findings, _ parts: [Client: Stats.Share], _ days: (Date, Date), _ whole: Bool, _ from: (query: Query, version: Int)) {
        stats = s
        statsVersion = from.version
        today = t
        todayFindings = tf
        if latest != recent { recent = latest }
        journey = j
        if whole { mark() }
        if let r, let e {
            report = r
            everyProject = e
            everyQuery = from
            covered = days
            findings = f
            shares = parts
        }
        if preset == .all { self.from = s.firstDay }
        work = nil
        if again {
            again = false
            recompute()
        }
    }

    // MARK: Looking closer

    private var shown: Query { Query(from: covered.from, to: covered.to, project: project, client: client) }

    /// What a part of the report is made of. Read from the records when asked for, not kept.
    func look(_ slice: Slice) async -> Breakdown? {
        guard let stats, covered.to > .distantPast else { return nil }
        let q = shown
        return await Task.detached(priority: .userInitiated) { stats.breakdown(q, slice) }.value
    }

    // MARK: Single requests

    var requestFilter: RequestFilter { RequestFilter(from: covered.from, to: covered.to, client: client, project: project, model: logModel, session: logSession?.id) }

    func requests(_ f: RequestFilter, after last: RequestRow? = nil, limit: Int) async -> [RequestRow] {
        guard let stats, covered.to > .distantPast else { return [] }
        return await Task.detached(priority: .userInitiated) { stats.requests(f, after: last, limit: limit) }.value
    }

    func requestCount(_ f: RequestFilter) async -> Int {
        guard let stats, covered.to > .distantPast else { return 0 }
        return await Task.detached(priority: .userInitiated) { stats.requestCount(f) }.value
    }

    /// Opens the log on everything, whatever was being looked at.
    func openLog() {
        (logModel, logSession, page) = (nil, nil, .log)
    }

    /// Back to everything within the chosen days.
    func unfilter() { (project, client, logModel, logSession) = (nil, nil, nil, nil) }

    // MARK: Milestones

    private func mark() {
        guard celebrates else { return }
        let day = Calendar.current.startOfDay(for: Date())
        let (next, reached) = MilestoneLog.advance(marked, day: day, today: today.amount.tokens.total, lifetime: journey.total, best: today.previousBest?.total)
        guard next != marked else { return }
        marked = next
        do {
            UserDefaults.standard.set(try JSONEncoder().encode(next), forKey: "milestones")
        } catch {
            log.error("Could not save milestones: \(error, privacy: .public)")
        }
        guard let reached else { return }
        log.info("Reached \(String(describing: reached), privacy: .public), shown: \(self.festivity.rawValue, privacy: .public)")
        if festivity == .all { Celebrations.shared.show(reached, model: self) }
    }

    private struct Seen: Codable {
        var day: Date
        var total: Int64
        var lanterns: Int
    }

    /// What the day gained since the panel was last looked at, and notes that it has been seen now.
    func lookAtToday() -> (gained: Int64, lanterns: Int) {
        let day = Calendar.current.startOfDay(for: Date()), total = today.amount.tokens.total
        guard celebrates, total > 0 else { return (0, 0) }
        let old = UserDefaults.standard.data(forKey: "seen").flatMap { try? JSONDecoder().decode(Seen.self, from: $0) }
        UserDefaults.standard.set(try? JSONEncoder().encode(Seen(day: day, total: total, lanterns: today.lanterns.count)), forKey: "seen")
        guard let old, old.day == day else { return (0, today.lanterns.count) }
        return (max(0, total - old.total), max(0, today.lanterns.count - old.lanterns))
    }

    // MARK: Prices

    private var pricesFile: URL { folder.appendingPathComponent("prices.json") }

    func refreshPrices(force: Bool = false) {
        guard pricesOnline, !fetchingPrices, force || Date().timeIntervalSince(prices.fetched) > 6 * 3600 else { return }
        fetchingPrices = true
        nonisolated(unsafe) let c = NSXPCConnection(serviceName: priceServiceName)
        c.remoteObjectInterface = NSXPCInterface(with: PriceFetching.self)
        c.resume()
        let done: @Sendable (Data?, String?) -> Void = { [weak self] data, error in
            let list = data.flatMap { try? PriceList(modelsDev: $0, fetched: Date()) }
            Task { @MainActor in
                c.invalidate()
                self?.received(list, error ?? (list == nil ? "价格表格式无法识别" : nil))
            }
        }
        let proxy = c.remoteObjectProxyWithErrorHandler { done(nil, $0.localizedDescription) } as? PriceFetching
        proxy?.fetchPrices(reply: done)
    }

    private func received(_ list: PriceList?, _ error: String?) {
        guard fetchingPrices else { return }
        fetchingPrices = false
        priceError = error
        guard let list else { return }
        prices = list
        version += 1
        if let d = try? JSONEncoder().encode(list) { try? d.write(to: pricesFile, options: .atomic) }
        recompute()
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            log.error("launch at login: \(String(describing: error), privacy: .public)")
            // Where the person can always change it themselves.
            SMAppService.openSystemSettingsLoginItems()
        }
        launchesAtLogin = SMAppService.mainApp.status == .enabled
    }
}
