import AppKit
import SwiftUI
import UsageCore

struct DieshanApp: App {
    @State private var model: AppModel

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        // `--stats` opens the statistics window at launch; `--panel` shows the menu bar panel in a window; `--celebrate N`
        // plays the celebration for N billion; `--dark` looks as it does at night.
        let args = CommandLine.arguments
        Task { @MainActor in
            if args.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
            if args.contains("--stats") { WindowKeeper.shared.showStats(model) }
            if args.contains("--panel") { WindowKeeper.shared.show("今天", TodayPanel(model: model), resizable: false) }
            if let i = args.firstIndex(of: "--celebrate"), i + 1 < args.count, let n = Int(args[i + 1]) {
                while model.updated == nil || model.working { try? await Task.sleep(for: .milliseconds(200)) }
                Celebrations.shared.show(n > 0 ? .lifetime(n) : .day(1), model: model)
            }
        }
    }

    var body: some Scene {
        MenuBarExtra {
            TodayPanel(model: model)
        } label: {
            Image(nsImage: Peaks.glyph(Double(model.today.amount.tokens.total % Milestone.lantern) / Double(Milestone.lantern)))
                .accessibilityLabel("叠山")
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
        show("叠山", StatsView(model: model), resizable: true) { model.windowOpen = false }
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
            if resizable {
                // The landscape runs up behind the window's buttons.
                w.styleMask.insert(.fullSizeContentView)
                w.titlebarAppearsTransparent = true
                w.titleVisibility = .hidden
                let room = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
                w.setContentSize(NSSize(width: min(1400, room.width - 40), height: min(960, room.height - 20)))
            }
            w.center()
            if resizable { w.setFrameAutosaveName("statistics page") }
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
        // What the window took goes back to the system, not into a store for the next one.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { malloc_zone_pressure_relief(nil, 0) }
    }
}
