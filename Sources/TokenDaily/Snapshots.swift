import AppKit
import SwiftUI
import UsageCore

/// `--snapshot` draws the panel and the statistics window off screen with real data, in both appearances,
/// and prints where the pictures are. For checking the layout without clicking through it.
@MainActor enum Snapshots {
    static func run() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let model = AppModel()
        Task { @MainActor in
            while model.updated == nil || model.indexing != nil || model.fetchingPrices { try? await Task.sleep(for: .milliseconds(200)) }
            model.windowOpen = true
            for dark in [false, true] {
                await draw(TodayPanel(model: model), "panel", dark)
                for (p, tab) in [(Preset.week, StatsView.Tab.projects), (.all, .models), (.month, .rhythm), (.today, .tools), (.all, .data)] {
                    model.choose(p)
                    await draw(StatsView(model: model, tab: tab).frame(width: 1040, height: 860), "stats-\(tab.id)", dark)
                }
            }
            exit(0)
        }
        app.run()
    }

    private static func draw(_ content: some View, _ name: String, _ dark: Bool) async {
        let view = NSHostingView(rootView: content.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -5000, y: -5000), size: view.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = view
        window.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(900))
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
            try? rep.representation(using: .png, properties: [:])?.write(to: file)
            print(file.path)
        }
        window.close()
    }
}
