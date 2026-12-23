import AppKit
import SwiftUI
import UsageCore

/// The menu bar icon and the windows are the app's own; SwiftUI contributes the usual menus.
struct DieshanApp: App {
    @NSApplicationDelegateAdaptor private var delegate: Delegate

    var body: some Scene {
        Settings { EmptyView() }.commands { CommandGroup(replacing: .appSettings) {} }
    }

    final class Delegate: NSObject, NSApplicationDelegate {
        private var model: AppModel?

        func applicationDidFinishLaunching(_ n: Notification) {
            let model = AppModel()
            self.model = model
            MenuBar.shared.start(model)
            // `--stats` opens the statistics window at launch; `--panel` the panel under the icon; `--celebrate N`
            // plays the celebration for N billion; `--dark` looks as it does at night.
            let args = CommandLine.arguments
            if args.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
            if args.contains("--stats") { WindowKeeper.shared.showStats(model) }
            if args.contains("--panel") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MenuBar.shared.open(model) } }
            if let i = args.firstIndex(of: "--celebrate"), i + 1 < args.count, let n = Int(args[i + 1]) {
                Task { @MainActor in
                    while model.updated == nil || model.working { try? await Task.sleep(for: .milliseconds(200)) }
                    Celebrations.shared.show(n > 0 ? .lifetime(n) : .day(1), model: model)
                }
            }
        }

        func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

        /// Opening the app again, from the Finder or the Dock, brings up the window.
        func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
            if let model { WindowKeeper.shared.showStats(model) }
            return false
        }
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
        show("叠山", StatsView(model: model), resizable: true) {
            model.windowOpen = false
            // Opened again it starts with everything, not with what was looked for the last time.
            model.unfilter()
        }
    }

    func show(_ title: String, _ view: some View, resizable: Bool, onClose: @escaping () -> Void = {}) {
        MenuBar.shared.close()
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
