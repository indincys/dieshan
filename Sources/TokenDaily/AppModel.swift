import AppKit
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

@MainActor @Observable
final class AppModel {
    private(set) var today = Today()
    private(set) var stats: Stats?
    /// For the chosen days, client and project.
    private(set) var report = Report()
    /// The same without the project filter: the project table stays whole while one of its rows is picked.
    private(set) var everyProject = Report()
    private(set) var indexing: Double?
    private(set) var updated: Date?
    private(set) var failures = 0
    private(set) var quota: Quota?
    private(set) var startError: String?

    private(set) var from = Calendar.current.startOfDay(for: Date())
    private(set) var to = Calendar.current.startOfDay(for: Date())
    /// Set while the range is one of the fixed ones, so that "today" moves on at midnight.
    private(set) var preset: Preset? = .week
    var project: String? { didSet { if project != oldValue { recompute() } } }
    var client: Client? { didSet { if client != oldValue { recompute() } } }
    var measure = Measure.tokens
    /// The report behind the window is only worked out while someone is looking.
    var windowOpen = false { didSet { if windowOpen { recompute() } } }

    var metric: MenuBarMetric { didSet { UserDefaults.standard.set(metric.rawValue, forKey: "metric") } }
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
    private var engine: UsageEngine?
    private var work: Task<Void, Never>?
    private var again = false
    private let folder: URL

    init() {
        let defaults = UserDefaults.standard
        metric = defaults.string(forKey: "metric").flatMap(MenuBarMetric.init) ?? .total
        pricesOnline = defaults.object(forKey: "pricesOnline") as? Bool ?? true
        folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("TokenDaily")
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
        recompute()
    }

    func choose(from a: Date, to b: Date) {
        preset = nil
        from = min(a, b)
        to = max(a, b)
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

    // MARK: Results

    private func receive(_ s: Snapshot) {
        snapshot = s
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
        let s = snapshot, p = prices, open = windowOpen, all = preset == .all
        var q = Query(from: from, to: to, project: project, client: client)
        work = Task.detached(priority: .userInitiated) { [weak self] in
            let stats = Stats(s, prices: p, home: realHome)
            let today = stats.today()
            var report: Report?, every: Report?
            if open {
                if all { q.from = stats.firstDay }
                let r = stats.report(q)
                report = r
                if q.project != nil {
                    q.project = nil
                    every = stats.report(q)
                } else {
                    every = r
                }
            }
            await self?.finish(stats, today, report, every)
        }
    }

    private func finish(_ s: Stats, _ t: Today, _ r: Report?, _ e: Report?) {
        stats = s
        today = t
        if let r, let e {
            report = r
            everyProject = e
        }
        if preset == .all { from = s.firstDay }
        work = nil
        if again {
            again = false
            recompute()
        }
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
        if let d = try? JSONEncoder().encode(list) { try? d.write(to: pricesFile, options: .atomic) }
        recompute()
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Launch at login: \(error)")
        }
        launchesAtLogin = SMAppService.mainApp.status == .enabled
    }
}
