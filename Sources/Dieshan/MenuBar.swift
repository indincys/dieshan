import AppKit
import Observation
import SwiftUI
import UsageCore

/// The icon in the menu bar. A left click opens today's panel under it, a right click the statistics window. SwiftUI's
/// own menu bar item knows no right click and leaves its panel standing in front of a window opened from it.
@MainActor
final class MenuBar: NSObject {
    static let shared = MenuBar()
    private var model: AppModel?
    private var item: NSStatusItem?
    private var panel: DropPanel?
    private var watchers: [Any] = []

    func start(_ model: AppModel) {
        self.model = model
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        guard let button = item.button else { return }
        button.target = self
        button.action = #selector(clicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.imagePosition = .imageLeading
        button.toolTip = "左键看今天，右键看统计"
        button.setAccessibilityLabel("叠山")
        refresh()
    }

    /// Redraws the icon and the figure beside it whenever one of the values they show changes.
    private func refresh() {
        guard let model, let button = item?.button else { return }
        withObservationTracking {
            button.image = Peaks.glyph(Double(model.today.amount.tokens.total % Milestone.lantern) / Double(Milestone.lantern))
            button.title = model.menuBarText.map { "\u{2009}" + $0 } ?? ""
        } onChange: { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
    }

    @objc private func clicked() {
        guard let model else { return }
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true {
            WindowKeeper.shared.showStats(model)
        } else if panel == nil {
            open(model)
        } else {
            close()
        }
    }

    // MARK: Panel

    func open(_ model: AppModel) {
        guard let button = item?.button, let bar = button.window else { return }
        let host = NSHostingController(rootView: TodayPanel(model: model).clipShape(.rect(cornerRadius: 14)))
        host.sizingOptions = .preferredContentSize
        let p = DropPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.hidesOnDeactivate = false
        p.animationBehavior = .none
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.contentViewController = host
        let icon = bar.convertToScreen(button.convert(button.bounds, to: nil)), size = host.sizeThatFits(in: NSSize(width: 4000, height: 4000))
        let area = (bar.screen ?? NSScreen.main)?.visibleFrame ?? icon
        p.top = min(icon.minY, area.maxY) - 5
        p.setFrame(NSRect(x: max(area.minX + 8, min(icon.minX, area.maxX - size.width - 8)), y: 0, width: size.width, height: size.height), display: false)
        p.leave = { [weak self] in self?.close() }
        panel = p
        p.makeKeyAndOrderFront(nil)
        // The button lets go of its highlight after the click it is still handling.
        DispatchQueue.main.async { [weak self] in if self?.panel != nil { button.highlight(true) } }
        // A click anywhere else puts the panel away; one on the icon is the icon's own to answer.
        let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { if !icon.contains(NSEvent.mouseLocation) { self?.close() } }
        }
        let desktop = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        watchers = [outside as Any, desktop]
    }

    func close() {
        guard let p = panel else { return }
        panel = nil
        if watchers.count == 2 {
            NSEvent.removeMonitor(watchers[0])
            NSWorkspace.shared.notificationCenter.removeObserver(watchers[1])
        }
        watchers = []
        item?.button?.highlight(false)
        p.leave = nil
        p.orderOut(nil)
        // Not at once: the click that closes it may still be on its way through one of its buttons.
        DispatchQueue.main.async {
            p.contentViewController = nil
            p.close()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { malloc_zone_pressure_relief(nil, 0) }
    }
}

/// Hangs from the menu bar: whatever height its content takes, the top edge stays where it is.
private final class DropPanel: NSPanel {
    var top: CGFloat = 0
    var leave: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override func setFrame(_ r: NSRect, display: Bool) {
        super.setFrame(NSRect(x: r.minX, y: top - r.height, width: r.width, height: r.height), display: display)
    }
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
    override func cancelOperation(_ sender: Any?) { leave?() }
    /// One of the app's own windows was clicked or opened.
    override func resignKey() {
        super.resignKey()
        leave?()
    }
}
