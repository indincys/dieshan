import AppKit
import SwiftUI

/// How things arrive, answer the pointer and glow. Whatever repeats forever is a layer moved by the window server;
/// SwiftUI only animates in answer to something happening.

extension EnvironmentValues {
    /// Off for people who asked for less motion, and for pictures.
    @Entry var lively = true
}

private struct Enter: ViewModifier {
    let order: Int
    @State private var here = false
    @Environment(\.lively) private var lively

    func body(content: Content) -> some View {
        let on = here || !lively
        content
            .opacity(on ? 1 : 0)
            .offset(y: on ? 0 : 16)
            // Quick enough that the figures are there at once.
            .onAppear { withAnimation(.spring(response: 0.42, dampingFraction: 0.8).delay(Double(order) * 0.025)) { here = true } }
    }
}

/// A surface that lifts under the pointer, with a light that follows it.
private struct Surface: ViewModifier {
    let radius: CGFloat
    let lift: Bool
    @State private var on = false
    @Environment(\.lively) private var lively
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            // The shadow is the plate's alone: cast by the whole card it would be worked out anew with every letter that moves.
            .background {
                shape.fill(Theme.card)
                    .shadow(color: Color(red: 0.13, green: 0.15, blue: 0.4).opacity(on && lift ? 0.16 : 0.05), radius: on && lift ? 13 : 4, y: on && lift ? 6 : 1.5)
            }
            .overlay { if lively { Glow(radius: radius, dark: scheme == .dark).allowsHitTesting(false) } }
            .overlay { shape.strokeBorder(Color.primary.opacity(0.055)).allowsHitTesting(false) }
            .offset(y: on && lift && lively ? -2 : 0)
            .animation(.spring(response: 0.32, dampingFraction: 0.72), value: on)
            .onHover { on = $0 }
    }
}

/// The light itself: two layers the pointer moves directly. As state of the card it had the whole card worked out
/// again with every step of the pointer, just when a list was opening under it.
private struct Glow: NSViewRepresentable {
    let radius: CGFloat
    let dark: Bool

    func makeNSView(context: Context) -> Field { Field() }
    func updateNSView(_ v: Field, context: Context) { v.dress(radius, dark) }

    final class Field: NSView {
        private let light = CAGradientLayer(), rim = CAGradientLayer(), edge = CAShapeLayer(), border = CALayer()

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layer!.masksToBounds = true
            layer!.cornerCurve = .continuous
            for (g, r) in [(light, 210.0), (rim, 170.0)] {
                g.type = .radial
                (g.startPoint, g.endPoint) = (CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 1))
                g.bounds = CGRect(x: 0, y: 0, width: r * 2, height: r * 2)
            }
            (edge.fillColor, edge.strokeColor, edge.lineWidth) = (nil, .black, 2.4)
            border.mask = edge
            border.addSublayer(rim)
            layer!.addSublayer(light)
            layer!.addSublayer(border)
            layer!.opacity = 0
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }

        func dress(_ radius: CGFloat, _ dark: Bool) {
            layer!.cornerRadius = radius
            let blue = CGColor(srgbRed: 0.55, green: 0.6, blue: 1, alpha: 1), gold = NSColor(Theme.gold).usingColorSpace(.sRGB)?.cgColor ?? blue
            light.colors = [blue.copy(alpha: dark ? 0.13 : 0.075)!, blue.copy(alpha: 0)!]
            rim.colors = [gold.copy(alpha: 0.85)!, gold.copy(alpha: 0)!]
        }
        override func layout() {
            super.layout()
            still {
                (border.frame, edge.frame) = (bounds, bounds)
                edge.path = CGPath(roundedRect: bounds, cornerWidth: min(layer!.cornerRadius, bounds.width / 2), cornerHeight: min(layer!.cornerRadius, bounds.height / 2), transform: nil)
            }
        }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with e: NSEvent) { follow(e); show(true) }
        override func mouseMoved(with e: NSEvent) { follow(e) }
        override func mouseExited(with e: NSEvent) { show(false) }

        private func show(_ on: Bool) {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.25)
            layer!.opacity = on ? 1 : 0
            CATransaction.commit()
        }
        private func follow(_ e: NSEvent) {
            let p = convert(e.locationInWindow, from: nil)
            still { (light.position, rim.position) = (p, p) }
        }
        private func still(_ change: () -> Void) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            change()
            CATransaction.commit()
        }
    }
}

extension View {
    /// Rises into place after those before it.
    func enters(_ order: Int) -> some View { modifier(Enter(order: order)) }
    func surface(_ radius: CGFloat = 14, lift: Bool = true) -> some View { modifier(Surface(radius: radius, lift: lift)) }
}

/// A large figure whose digits roll over when it changes. Each digit is drawn once and then moved. The system's own
/// numeric transition draws every digit anew at every size it passes through and keeps them all: 45 MB in a minute.
struct Rolling: View {
    let text: String
    let font: Font
    var tracking: CGFloat = 0
    @Environment(\.lively) private var lively
    private static let roll = AnyTransition.asymmetric(insertion: .move(edge: .bottom), removal: .move(edge: .top)).combined(with: .opacity)

    private struct Place: Identifiable {
        let id: Int
        let character: String
    }
    private var places: [Place] { text.enumerated().map { Place(id: text.count - $0.offset, character: String($0.element)) } }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: tracking) {
            // Counted from the right, so that units stay units when the figure grows a digit.
            ForEach(places) { p in
                ZStack { Text(p.character).font(font).id(p.character).transition(Self.roll) }.clipped()
            }
        }
        .animation(lively ? .spring(response: 0.5, dampingFraction: 0.86) : nil, value: text)
        .accessibilityElement()
        .accessibilityLabel(text)
    }
}

/// Gives under the finger, and springs back.
struct Press: ButtonStyle {
    var depth = 0.97
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? depth : 1)
            .brightness(configuration.isPressed ? -0.03 : 0)
            .animation(.spring(response: 0.26, dampingFraction: 0.55), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, down in if down { Touch.tap() } }
    }
}

/// Taps on a trackpad that can be felt.
@MainActor enum Touch {
    static func tap() { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
    static func tick() { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
}

/// A bar that fills with a spring, with light running along it.
struct GlowBar: View {
    let part: Double
    var height: CGFloat = 7
    var track = Theme.track
    @State private var filled = 0.0
    @Environment(\.lively) private var lively

    var body: some View {
        GeometryReader { g in
            let w = max(height, g.size.width * min(1, max(0, lively ? filled : part)))
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(LinearGradient(colors: [Color(red: 0.95, green: 0.4, blue: 0.22), Color(red: 1, green: 0.62, blue: 0.27), Color(red: 1, green: 0.84, blue: 0.45)], startPoint: .leading, endPoint: .trailing))
                    .overlay { if lively { Sheen().clipShape(Capsule()) } }
                    .frame(width: w)
                    .shadow(color: Lantern.flame.opacity(0.55), radius: 4)
                Circle().fill(Color(red: 1, green: 0.97, blue: 0.86)).frame(width: height * 0.64, height: height * 0.64)
                    .shadow(color: Lantern.flame, radius: 4).offset(x: w - height * 0.82)
            }
        }
        .frame(height: height)
        .onAppear { withAnimation(.spring(response: 1.1, dampingFraction: 0.78).delay(0.35)) { filled = part } }
        .onChange(of: part) { withAnimation(.spring(response: 0.8, dampingFraction: 0.75)) { filled = part } }
        .accessibilityHidden(true)
    }
}

/// A band of light that crosses now and then.
struct Sheen: NSViewRepresentable {
    var every = 3.6
    var strength = 0.6

    func makeNSView(context: Context) -> Field { Field(every, strength) }
    func updateNSView(_ v: Field, context: Context) {}

    final class Field: Still {
        private let light = CAGradientLayer()
        private let every: Double
        init(_ every: Double, _ strength: Double) {
            self.every = every
            super.init(frame: .zero)
            let white = NSColor.white
            light.colors = [white.withAlphaComponent(0).cgColor, white.withAlphaComponent(strength).cgColor, white.withAlphaComponent(0).cgColor]
            (light.startPoint, light.endPoint) = (CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5))
            layer!.addSublayer(light)
            layer!.masksToBounds = true
        }
        required init?(coder: NSCoder) { nil }
        private var width: CGFloat = 0

        override func layout() {
            super.layout()
            guard abs(bounds.width - width) > 1 else { return }
            width = bounds.width
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let band = max(24, min(120, width * 0.4))
            light.frame = CGRect(x: -band, y: 0, width: band, height: bounds.height)
            let a = CAKeyframeAnimation(keyPath: "position.x")
            (a.values, a.keyTimes, a.duration, a.repeatCount) = ([-band, -band, width + band], [0, 0.6, 1], every, .infinity)
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 40)
            a.isRemovedOnCompletion = false
            light.add(a, forKey: "cross")
            CATransaction.commit()
        }
    }
}

/// Rings spreading from a point, for the place where things stand now.
struct Beacon: NSViewRepresentable {
    func makeNSView(context: Context) -> Field { Field() }
    func updateNSView(_ v: Field, context: Context) {}

    final class Field: Still {
        override init(frame: NSRect) {
            super.init(frame: frame)
            for i in 0..<2 {
                let ring = CALayer()
                ring.frame = CGRect(x: -5, y: -5, width: 10, height: 10)
                ring.cornerRadius = 5
                ring.borderWidth = 1.4
                ring.borderColor = NSColor(red: 1, green: 0.85, blue: 0.5, alpha: 1).cgColor
                let grow = CABasicAnimation(keyPath: "transform.scale"), fade = CABasicAnimation(keyPath: "opacity"), all = CAAnimationGroup()
                (grow.fromValue, grow.toValue, fade.fromValue, fade.toValue) = (0.4, 3.4, 0.9, 0)
                (all.animations, all.duration, all.repeatCount, all.timeOffset) = ([grow, fade], 2.6, .infinity, Double(i) * 1.3)
                all.timingFunction = CAMediaTimingFunction(name: .easeOut)
                all.isRemovedOnCompletion = false
                ring.add(all, forKey: "spread")
                layer!.addSublayer(ring)
            }
        }
        required init?(coder: NSCoder) { nil }
    }
}

// MARK: Answers to a click

struct Burst: Equatable {
    enum Kind { case sparks, lantern }
    var id: Int
    var at: CGPoint
    var kind: Kind
}

/// Throws sparks, or lets a small lantern go, wherever it is told to.
struct BurstField: NSViewRepresentable {
    let last: Burst?

    func makeNSView(context: Context) -> Field { Field() }
    func updateNSView(_ v: Field, context: Context) { v.show(last) }

    final class Field: Still {
        private var seen = 0

        func show(_ b: Burst?) {
            guard let b, b.id > seen else { return }
            seen = b.id
            sparks(b.at, b.kind == .sparks ? 1 : 0.45)
            if b.kind == .lantern { release(b.at) }
        }

        private static let dot: CGImage? = paint(CGSize(width: 8, height: 8)) { ctx, _ in
            ctx.fill(Path(ellipseIn: CGRect(x: 0, y: 0, width: 8, height: 8)), with: .radialGradient(Gradient(colors: [.white, .white.opacity(0.7), .clear]), center: CGPoint(x: 4, y: 4), startRadius: 0, endRadius: 4))
        }

        private func sparks(_ p: CGPoint, _ force: Double) {
            let e = CAEmitterLayer()
            e.emitterPosition = p
            e.beginTime = CACurrentMediaTime()
            e.renderMode = .oldestLast
            e.emitterCells = [(1.0, 0.82, 0.42), (1.0, 0.56, 0.25), (1.0, 0.93, 0.7)].map { c in
                let s = CAEmitterCell()
                s.contents = Self.dot
                (s.birthRate, s.lifetime, s.lifetimeRange) = (Float(190 * force), 1.1, 0.5)
                (s.velocity, s.velocityRange, s.emissionRange, s.yAcceleration) = (150 * force + 25, 70, 2 * .pi, 150)
                (s.scale, s.scaleRange, s.scaleSpeed, s.alphaSpeed) = (0.75, 0.4, -0.45, -0.8)
                s.color = NSColor(red: c.0, green: c.1, blue: c.2, alpha: 1).cgColor
                return s
            }
            layer!.addSublayer(e)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { e.birthRate = 0 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { e.removeFromSuperlayer() }
        }

        private func release(_ p: CGPoint) {
            let l = CALayer(), size: CGFloat = 17, seconds = 5.5
            l.contents = Lantern.picture(size)
            l.bounds = CGRect(x: 0, y: 0, width: size * 4, height: size * 4)
            l.position = CGPoint(x: p.x, y: -60)
            let path = CAKeyframeAnimation(keyPath: "position")
            path.values = (0...16).map { i in
                let t = Double(i) / 16
                return NSValue(point: CGPoint(x: p.x + sin(t * 7) * 16 * t, y: p.y + (-60 - p.y) * (t * t * 0.5 + t * 0.5)))
            }
            path.calculationMode = .cubic
            let grow = CAKeyframeAnimation(keyPath: "transform.scale"), fade = CAKeyframeAnimation(keyPath: "opacity"), all = CAAnimationGroup()
            (grow.values, grow.keyTimes) = ([0.2, 1.15, 1, 0.75], [0, 0.07, 0.14, 1])
            (fade.values, fade.keyTimes) = ([0, 1, 1, 0], [0, 0.05, 0.75, 1])
            (all.animations, all.duration) = ([path, grow, fade], seconds)
            l.opacity = 0
            l.add(all, forKey: "rise")
            layer!.addSublayer(l)
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { l.removeFromSuperlayer() }
        }
    }
}
