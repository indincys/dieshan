import AppKit
import SwiftUI

/// Drawing with plain Core Graphics, in the manner of SwiftUI's `Canvas`. A `Canvas`, however small, sets up a renderer
/// on the graphics card that takes 260 MB while it works; this takes four bytes for each pixel and nothing else.
struct Pen {
    enum Ink {
        case color(Color)
        case linearGradient(Gradient, startPoint: CGPoint, endPoint: CGPoint)
        case radialGradient(Gradient, center: CGPoint, startRadius: CGFloat, endRadius: CGFloat)
    }

    private let cg: CGContext
    private let environment: EnvironmentValues
    private var transform = CGAffineTransform.identity
    private var clips: [CGPath] = []
    private var shadow: (color: Color, radius: CGFloat, y: CGFloat)?
    var opacity = 1.0

    init(_ cg: CGContext, _ environment: EnvironmentValues) {
        self.cg = cg
        self.environment = environment
    }

    // Copies are independent, so a change made to one needs no undoing.
    mutating func translateBy(x: CGFloat, y: CGFloat) { transform = transform.translatedBy(x: x, y: y) }
    mutating func rotate(by a: Angle) { transform = transform.rotated(by: a.radians) }
    mutating func clip(to p: Path) { clips.append(p.applying(transform).cgPath) }
    mutating func addShadow(color: Color, radius: CGFloat, y: CGFloat = 0) { shadow = (color, radius, y) }

    func fill(_ p: Path, with ink: Ink) { paint(p.cgPath, ink) }

    func stroke(_ p: Path, with color: Color, style: StrokeStyle) {
        // Stroked as it is: filling the outline of a line with hundreds of points takes ten times as long.
        within {
            cg.addPath(p.cgPath)
            cg.setStrokeColor(resolved(color))
            cg.setLineWidth(style.lineWidth)
            cg.setLineCap(style.lineCap)
            cg.setLineJoin(style.lineJoin)
            cg.setMiterLimit(style.miterLimit)
            cg.strokePath()
        }
    }
    func stroke(_ p: Path, with color: Color, lineWidth: CGFloat = 1) { stroke(p, with: color, style: StrokeStyle(lineWidth: lineWidth)) }

    /// A small label. `anchor` is 0 to begin at the point and 1 to end there; it is centred on it vertically.
    func draw(_ s: String, size: CGFloat = 10, weight: NSFont.Weight = .regular, color: Color, at p: CGPoint, anchor: CGFloat = 0) {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: NSColor(cgColor: resolved(color))!]))
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        within {
            // Letters stand up the other way in a context that counts from the top.
            cg.translateBy(x: p.x - width * anchor, y: p.y + (font.ascender + font.descender) / 2)
            cg.scaleBy(x: 1, y: -1)
            cg.textPosition = .zero
            CTLineDraw(line, cg)
        }
    }

    private func resolved(_ c: Color) -> CGColor { c.resolve(in: environment).cgColor }

    private func within(_ body: () -> Void) {
        cg.saveGState()
        for c in clips {
            cg.addPath(c)
            cg.clip()
        }
        if let s = shadow {
            // Shadows are measured in pixels, whatever the scale.
            let scale = abs(cg.userSpaceToDeviceSpaceTransform.a)
            cg.setShadow(offset: CGSize(width: 0, height: -s.y * scale), blur: s.radius * 2 * scale, color: resolved(s.color))
        }
        cg.concatenate(transform)
        cg.setAlpha(opacity)
        body()
        cg.restoreGState()
    }

    private func paint(_ p: CGPath, _ ink: Ink) {
        within {
            cg.addPath(p)
            switch ink {
            case .color(let c):
                cg.setFillColor(resolved(c))
                cg.fillPath()
            case .linearGradient(let g, let a, let b):
                cg.clip()
                if let g = gradient(g) { cg.drawLinearGradient(g, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]) }
            case .radialGradient(let g, let c, let r0, let r1):
                cg.clip()
                if let g = gradient(g) { cg.drawRadialGradient(g, startCenter: c, startRadius: r0, endCenter: c, endRadius: r1, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]) }
            }
        }
    }

    /// Fading to clear keeps the colour it fades from; clear on its own would be black.
    private func gradient(_ g: Gradient) -> CGGradient? {
        var colors = g.stops.map { resolved($0.color) }
        for i in colors.indices where colors[i].alpha == 0 {
            if let near = [i - 1, i + 1].first(where: { colors.indices.contains($0) && colors[$0].alpha > 0 }) { colors[i] = colors[near].copy(alpha: 0)! }
        }
        return CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: g.stops.map(\.location))
    }
}

/// A view drawn with a `Pen`: drawn again whenever what it is made from changes.
struct Sketch: NSViewRepresentable {
    let draw: (Pen, CGSize) -> Void
    init(_ draw: @escaping (Pen, CGSize) -> Void) { self.draw = draw }

    func makeNSView(context: Context) -> Field { context.environment.lively ? Field() : Pictured() }
    func updateNSView(_ v: Field, context: Context) {
        v.content = (draw, context.environment)
        v.refresh()
    }

    /// Hands its layer a finished picture. Left to `draw(_:)`, the system draws anything large on the graphics card,
    /// which costs as much as a `Canvas`.
    class Field: Still {
        var content: ((Pen, CGSize) -> Void, EnvironmentValues)?
        private var drawn = CGSize.zero

        func refresh() {
            guard let content, bounds.width > 0, bounds.height > 0 else { return }
            drawn = bounds.size
            let scale = window?.backingScaleFactor ?? 2
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer!.contentsScale = scale
            // In the screen's own colours, or the system converts every picture once more on its way there.
            layer!.contents = paint(bounds.size, scale, content.1, in: window?.screen?.colorSpace?.cgColorSpace, content.0)
            CATransaction.commit()
        }
        override func layout() {
            super.layout()
            guard bounds.size != drawn else { return }
            NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(settled), object: nil)
            // On its way from one size to another the picture is stretched, and drawn afresh once it has arrived.
            let w = bounds.width / max(1, drawn.width), h = bounds.height / max(1, drawn.height)
            if stretches, 0.4...2.5 ~= w, 0.4...2.5 ~= h {
                perform(#selector(settled), with: nil, afterDelay: 0.1, inModes: [.common])
            } else {
                refresh()
            }
        }
        var stretches: Bool { true }
        @objc private func settled() { if bounds.size != drawn { refresh() } }
        override func viewDidChangeBackingProperties() { refresh() }
    }

    /// Pictures of a window are taken by asking its views to draw.
    final class Pictured: Field {
        override var stretches: Bool { false }
        override func refresh() { needsDisplay = true }
        override func draw(_ dirty: NSRect) {
            guard let content, let cg = NSGraphicsContext.current?.cgContext else { return }
            content.0(Pen(cg, content.1), bounds.size)
        }
    }
}

/// A picture made with a `Pen`, `scale` pixels to the point.
@MainActor func paint(_ size: CGSize, _ scale: CGFloat = 2, _ environment: EnvironmentValues = EnvironmentValues(), in space: CGColorSpace? = nil, _ draw: (Pen, CGSize) -> Void) -> CGImage? {
    let w = Int((size.width * scale).rounded(.up)), h = Int((size.height * scale).rounded(.up))
    guard w > 0, h > 0, let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                           bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
    cg.translateBy(x: 0, y: CGFloat(h))
    cg.scaleBy(x: scale, y: -scale)
    draw(Pen(cg, environment), size)
    return cg.makeImage()
}
