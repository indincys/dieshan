import AppKit
import SwiftUI
import UsageCore

/// The rows of the request log in a system table: only what is in view exists, however far one scrolls. As SwiftUI
/// rows a few hundred requests took forty megabytes.
struct RequestTable: NSViewRepresentable {
    let rows: [RequestRow]
    let picked: Int64?
    /// Rows that have just come in and light up once.
    let fresh: Set<Int64>
    /// Another subject starts over at the top; another `rise` only goes there.
    let subject: RequestFilter?
    let rise: Int
    let today: Bool
    let pick: (Int64) -> Void
    let atTop: (Bool) -> Void
    let nearEnd: () -> Void
    @Environment(\.lively) private var lively

    func makeCoordinator() -> Keeper { Keeper() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = Table(), scroll = NSScrollView(), k = context.coordinator
        let column = NSTableColumn(identifier: .init("request"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        (table.headerView, table.style, table.intercellSpacing) = (nil, .plain, .zero)
        (table.backgroundColor, table.selectionHighlightStyle, table.refusesFirstResponder) = (.clear, .none, true)
        (table.dataSource, table.delegate, table.target, table.action) = (k, k, k, #selector(Keeper.clicked))
        table.setAccessibilityLabel("请求日志")
        k.table = table
        scroll.documentView = table
        (scroll.drawsBackground, scroll.hasVerticalScroller, scroll.scrollerStyle) = (false, true, .overlay)
        scroll.contentInsets.bottom = 8
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(k, selector: #selector(Keeper.scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        // A mouse being plugged in brings back the kind that takes up room.
        if scroll.scrollerStyle != .overlay { scroll.scrollerStyle = .overlay }
        let k = context.coordinator
        (k.pick, k.atTop, k.nearEnd, k.today) = (pick, atTop, nearEnd, today)
        k.show(rows, picked, fresh, subject, rise, lively)
    }

    static func dismantleNSView(_ v: NSScrollView, coordinator: Keeper) { NotificationCenter.default.removeObserver(coordinator) }
}

@MainActor final class Keeper: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    fileprivate weak var table: Table?
    var pick: (Int64) -> Void = { _ in }
    var atTop: (Bool) -> Void = { _ in }
    var nearEnd: () -> Void = {}
    var today = false
    private var items: [Int64] = []
    private var rows: [Int64: RequestRow] = [:]
    private var picked: Int64?
    private var fresh: Set<Int64> = []
    private var lit: Set<Int64> = []
    private var subject: RequestFilter?
    private var rise = 0
    private var top = true
    static let height: CGFloat = 27

    func show(_ list: [RequestRow], _ chosen: Int64?, _ new: Set<Int64>, _ about: RequestFilter?, _ up: Int, _ lively: Bool) {
        guard let table else { return }
        let before = items, old = rows
        rows = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        items = list.map(\.id)
        picked = chosen
        if new != fresh { (fresh, lit) = (new, new) }
        if about != subject || before.isEmpty {
            (subject, rise) = (about, up)
            table.reloadData()
            table.scroll(.zero)
            return
        }
        if items != before {
            let d = items.difference(from: before)
            func at(_ c: [CollectionDifference<Int64>.Change]) -> IndexSet { IndexSet(c.map { if case .insert(let i, _, _) = $0 { i } else if case .remove(let i, _, _) = $0 { i } else { 0 } }) }
            NSAnimationContext.runAnimationGroup { c in
                c.duration = lively ? 0.2 : 0
                table.beginUpdates()
                table.removeRows(at: at(d.removals), withAnimation: lively ? .effectFade : [])
                // What is added at the end is out of sight.
                table.insertRows(at: at(d.insertions), withAnimation: lively && d.insertions.count < 20 ? [.effectFade, .slideDown] : [])
                table.endUpdates()
            }
        }
        table.enumerateAvailableRowViews { _, i in
            guard self.items.indices.contains(i), let r = self.rows[self.items[i]], let cell = table.view(atColumn: 0, row: i, makeIfNecessary: false) as? RequestCell else { return }
            if old[r.id] != r || cell.today != self.today { cell.show(r, today: self.today) }
            cell.chosen = r.id == chosen
        }
        if up != rise {
            rise = up
            table.scroll(.zero)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }
    func tableView(_ t: NSTableView, heightOfRow i: Int) -> CGFloat { Self.height }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row i: Int) -> NSView? {
        let name = NSUserInterfaceItemIdentifier("row"), id = items[i], cell = t.makeView(withIdentifier: name, owner: nil) as? RequestCell ?? RequestCell(name)
        guard let r = rows[id] else { return nil }
        cell.press = { [weak self] in self?.pick(id) }
        cell.over = false
        cell.chosen = id == picked
        cell.show(r, today: today)
        cell.light(lit.remove(id) != nil)
        return cell
    }

    @objc func clicked() {
        guard let i = table?.clickedRow, items.indices.contains(i) else { return }
        pick(items[i])
    }

    @objc func scrolled() {
        guard let table else { return }
        table.point()
        let seen = table.visibleRect, up = seen.minY < 6
        // Never while the view is being updated, which is when a reset scrolls.
        if up != top {
            top = up
            DispatchQueue.main.async { self.atTop(up) }
        }
        if seen.maxY > table.bounds.height - 900 { DispatchQueue.main.async { self.nearEnd() } }
    }
}

/// Follows the pointer itself: rows also move under one that rests.
private final class Table: NSTableView {
    private weak var under: RequestCell?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for a in trackingAreas where a.owner === self && a.options.contains(.inVisibleRect) && a.options.contains(.mouseMoved) { removeTrackingArea(a) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with e: NSEvent) { point() }
    override func mouseEntered(with e: NSEvent) { point() }
    override func mouseExited(with e: NSEvent) { mark(nil) }
    func point() {
        guard let window else { return }
        let p = convert(window.mouseLocationOutsideOfEventStream, from: nil), i = visibleRect.contains(p) ? row(at: p) : -1
        mark(i >= 0 ? view(atColumn: 0, row: i, makeIfNecessary: false) as? RequestCell : nil)
    }
    private func mark(_ c: RequestCell?) {
        guard c !== under else { return }
        under?.over = false
        under = c
        c?.over = true
    }
}

/// One request: a small picture for each figure, each no larger than its words.
final class RequestCell: NSView {
    private let plate = CALayer(), glow = CALayer(), rule = CALayer(), mark = CALayer(), pill = CALayer()
    private var words: [CALayer] = []
    private var row: RequestRow?
    private(set) var today = false
    private var drawn: CGFloat = 0
    var press: () -> Void = {}
    var over = false { didSet { if over != oldValue { colour() } } }
    /// The one whose details stand beside the list.
    var chosen = false { didSet { if chosen != oldValue { colour() } } }

    init(_ name: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        identifier = name
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        for l in [glow, plate, rule, pill, mark] { layer!.addSublayer(l) }
        for l in [glow, plate] { l.cornerRadius = 6 }
        glow.opacity = 0
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    func show(_ r: RequestRow, today: Bool) {
        (row, self.today, drawn) = (r, today, 0)
        needsLayout = true
    }

    /// Lights up once and fades.
    func light(_ on: Bool) {
        glow.removeAllAnimations()
        guard on else { return }
        let a = CABasicAnimation(keyPath: "opacity")
        (a.fromValue, a.toValue, a.duration, a.beginTime, a.fillMode) = (1, 0, 1.6, glow.convertTime(CACurrentMediaTime(), from: nil) + 0.5, .backwards)
        glow.add(a, forKey: "light")
    }

    override func viewDidChangeEffectiveAppearance() { again() }
    override func viewDidChangeBackingProperties() { again() }
    private func again() {
        drawn = 0
        needsLayout = true
    }

    private func colour() {
        still {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                let ink = NSColor.labelColor
                plate.backgroundColor = chosen ? NSColor(Theme.accent).withAlphaComponent(0.2).cgColor : ink.withAlphaComponent(over ? 0.055 : 0).cgColor
                rule.backgroundColor = ink.withAlphaComponent(0.05).cgColor
                pill.backgroundColor = ink.withAlphaComponent(0.07).cgColor
                glow.backgroundColor = NSColor(Theme.gold).withAlphaComponent(0.22).cgColor
            }
        }
    }

    private func still(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        guard let row, bounds.width > 0, bounds.width != drawn else { return }
        drawn = bounds.width
        colour()
        still { effectiveAppearance.performAsCurrentDrawingAppearance { arrange(row) } }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(([Format.clock(row.time), row.client.name, ModelName.shown(row.model), row.projectName, row.title ?? ""] + Columns.all.map { "\($0.name) \($0.value(row))" }).joined(separator: "，"))
    }
    override func accessibilityPerformPress() -> Bool {
        press()
        return true
    }

    private func arrange(_ r: RequestRow) {
        let wide = bounds.width - Self.margin, c = Columns(width: wide, today: today), high = bounds.height, scale = window?.backingScaleFactor ?? 2
        let space = window?.screen?.colorSpace?.cgColorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        for l in [glow, plate] { l.frame = CGRect(x: 0, y: 0, width: wide, height: high) }
        rule.frame = CGRect(x: 0, y: high - 1, width: wide, height: 1)
        var used = 0
        /// Returns how wide the words turned out.
        @discardableResult func write(_ s: String, _ x: CGFloat, _ width: CGFloat, _ color: NSColor = .labelColor, _ weight: NSFont.Weight = .regular, size: CGFloat = 11, right: Bool = false, middle: Bool = false) -> CGFloat {
            if used == words.count {
                words.append(CALayer())
                layer!.addSublayer(words[used])
            }
            let l = words[used]
            used += 1
            guard let (image, w) = Self.words(s, NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight), color, width, middle, scale, space) else {
                l.contents = nil
                return 0
            }
            (l.contents, l.contentsScale) = (image, scale)
            let at = right ? x + width - w : x
            l.frame = CGRect(x: (at * scale).rounded() / scale, y: ((high - Self.line) / 2 * scale).rounded() / scale, width: CGFloat(image.width) / scale, height: Self.line)
            return w
        }
        var x: CGFloat = 8
        write(today ? Format.clock(r.time) : Format.shortDay(r.time) + " " + Format.clock(r.time), x, c.time, .secondaryLabelColor)
        x += c.time + Columns.gap
        mark.contents = ClientMark.image(r.client, 15, NSColor.labelColor, space)
        mark.frame = CGRect(x: x, y: (high - 15) / 2, width: 15, height: 15)
        if c.wide { write(r.client.name, x + 21, c.client - 21) }
        x += c.client + Columns.gap
        write(ModelName.shown(r.model), x, Columns.model, .labelColor, .medium, middle: true)
        x += Columns.model + Columns.gap
        let end = x + c.project, tag: CGFloat = r.subagent ? 44 : 0
        x += write(r.projectName, x, max(0, min(c.project * 0.6, end - x - tag)), middle: true) + 7
        if let t = r.title, end - x - tag > 24 { x += write(t, x, end - x - tag, .secondaryLabelColor) + 7 }
        pill.isHidden = !r.subagent
        if r.subagent {
            let w = write("子代理", x + 4, 36, .secondaryLabelColor, size: 10)
            pill.frame = CGRect(x: x, y: (high - 13) / 2, width: w + 8, height: 13)
            pill.cornerRadius = 6.5
        }
        x = end + Columns.gap
        for (i, column) in c.shown.enumerated() {
            let value = column.value(r)
            write(value, x, column.width, value == "—" ? .tertiaryLabelColor : .labelColor, i == 0 ? .semibold : .regular, right: true)
            x += column.width + Columns.gap
        }
        for l in words[used...] { l.contents = nil }
    }

    private static let line: CGFloat = 16
    /// Left free on the right for the scroll bar.
    static let margin: CGFloat = 12

    /// All on the same line whatever is in them: Chinese letters stand taller than figures.
    private static func words(_ s: String, _ font: NSFont, _ color: NSColor, _ room: CGFloat, _ middle: Bool, _ scale: CGFloat, _ space: CGColorSpace) -> (CGImage, CGFloat)? {
        guard !s.isEmpty, room > 4 else { return nil }
        let look: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(cgColor: color.cgColor) ?? color]
        var text = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: look))
        if CTLineGetTypographicBounds(text, nil, nil, nil) > room, let short = CTLineCreateTruncatedLine(text, room, middle ? .middle : .end, CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: look))) { text = short }
        let width = ceil(CTLineGetTypographicBounds(text, nil, nil, nil))
        guard let cg = CGContext(data: nil, width: max(1, Int(width * scale)), height: Int(line * scale), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        cg.scaleBy(x: scale, y: scale)
        cg.textPosition = CGPoint(x: 0, y: ((line - font.capHeight) / 2 * scale).rounded() / scale)
        CTLineDraw(text, cg)
        return cg.makeImage().map { ($0, width) }
    }
}
