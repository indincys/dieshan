import AppKit
import SwiftUI
import UsageCore

/// `--snapshot` draws the panel and the statistics window off screen with real data, in both appearances,
/// and prints where the pictures are. For checking the layout without clicking through it. `--light`, `--dark` and
/// `--scenes` (other hours and the celebrations) draw just that part, so the parts can run side by side.
@MainActor enum Snapshots {
    static func run() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let model = AppModel()
        model.celebrates = false
        Task { @MainActor in
            while model.updated == nil || model.indexing != nil || model.fetchingPrices { try? await Task.sleep(for: .milliseconds(200)) }
            model.windowOpen = true
            let only = CommandLine.arguments
            for dark in [false, true] where !only.contains("--scenes") && !only.contains(dark ? "--light" : "--dark") {
                await draw(TodayPanel(model: model), "panel", dark)
                await draw(StatsView(model: model).frame(width: 1180, height: 840), "stats-smallest", dark)
                model.page = .log
                await draw(StatsView(model: model).frame(width: 1180, height: 840), "log-smallest", dark)
                model.page = .overview
                for p in [Preset.today, .week, .month, .all] {
                    model.choose(p)
                    while model.working { try? await Task.sleep(for: .milliseconds(50)) }
                    await draw(StatsView(model: model).frame(width: 1400, height: 871), "stats-\(p.rawValue)", dark)
                }
            }
            if only.contains("--light") || only.contains("--dark") { exit(0) }
            for h in [2.0, 7, 12, 18] { await draw(SkySample(model: model, hour: h), "sky-\(Int(h))", false) }
            for h in [9.0, 12, 17] { await draw(RangeScene(model: model, hour: h).frame(width: 1400, height: 184), "scene-\(Int(h))", false) }
            await draw(LanternCard(words: .init(.day(4), model), sky: Sky(Date()), moment: 1.9, open: {}, dismiss: {}).frame(width: 360, height: 156), "card", false)
            for (m, name) in [(Milestone.lifetime(96), "grand"), (.lifetime(90), "greatest")] {
                for t in [2.05, 5.5] { await draw(LanternSky(words: .init(m, model), rank: m.rank, moment: t).frame(width: 1440, height: 900), "\(name)-\(t)", false) }
            }
            exit(0)
        }
        app.run()
    }

    /// `--out FOLDER` says where to; otherwise the temporary folder.
    private static let folder: URL = {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--out"), i + 1 < a.count { return URL(fileURLWithPath: a[i + 1]) }
        return FileManager.default.temporaryDirectory
    }()

    /// The landscape at another hour.
    private struct SkySample: View {
        let model: AppModel
        let hour: Double
        var body: some View {
            let sky = Sky(hour: hour)
            ZStack(alignment: .topLeading) {
                Backdrop(sky: sky, water: 26, moves: false, live: false)
                Ridges(terrain: Terrain(model.today.slots.map { s in Client.stack.map { Double(s[$0] ?? 0) } }, layers: Client.stack.count),
                       colors: Client.stack.map(\.color), height: 104, water: 26, sky: sky)
                Text("3.39").font(Theme.numeral(62, .bold)).foregroundStyle(.white).padding(20)
            }
            .frame(width: 420, height: 312)
        }
    }

    private static func draw(_ content: some View, _ name: String, _ dark: Bool) async {
        let view = NSHostingView(rootView: content.environment(\.lively, false).background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -5000, y: -5000), size: view.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = view
        window.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(1100))
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            let file = folder.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
            try? rep.representation(using: .png, properties: [:])?.write(to: file)
            print(file.path)
        }
        window.close()
    }
}
