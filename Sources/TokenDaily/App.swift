import AppKit
import SwiftUI
import UsageCore

struct TokenDailyApp: App {
    @State private var model: AppModel

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        // `--stats` opens the statistics window at launch; `--panel` shows the menu bar panel in a window.
        let args = CommandLine.arguments
        Task { @MainActor in
            if args.contains("--stats") { WindowKeeper.shared.showStats(model) }
            if args.contains("--panel") { WindowKeeper.shared.show("今天", TodayPanel(model: model), resizable: false) }
        }
    }

    var body: some Scene {
        MenuBarExtra {
            TodayPanel(model: model)
        } label: {
            Image(systemName: "chart.bar.xaxis")
            if let text = model.menuBarText { Text(text) }
        }
        .menuBarExtraStyle(.window)
    }
}

/// Opens ordinary windows from an app that otherwise lives in the menu bar. While one is open the app has a
/// Dock icon, so the window can be found again.
@MainActor
final class WindowKeeper: NSObject, NSWindowDelegate {
    static let shared = WindowKeeper()
    private var windows: [String: NSWindow] = [:]
    private var closing: [String: () -> Void] = [:]

    func showStats(_ model: AppModel) {
        model.windowOpen = true
        show("Token 日课", StatsView(model: model), resizable: true) { model.windowOpen = false }
    }

    func show(_ title: String, _ view: some View, resizable: Bool, onClose: @escaping () -> Void = {}) {
        NSApp.setActivationPolicy(.regular)
        if windows[title] == nil {
            let host = NSHostingController(rootView: view)
            let w = NSWindow(contentViewController: host)
            w.title = title
            w.styleMask = resizable ? [.titled, .closable, .miniaturizable, .resizable] : [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            if resizable { w.setContentSize(NSSize(width: 1080, height: 900)) }
            w.center()
            if resizable { w.setFrameAutosaveName("statistics") }
            windows[title] = w
            closing[title] = onClose
        }
        NSApp.activate()
        windows[title]?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ n: Notification) {
        guard let w = n.object as? NSWindow, let title = windows.first(where: { $0.value === w })?.key else { return }
        closing.removeValue(forKey: title)?()
        windows[title] = nil
        if windows.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }
}
