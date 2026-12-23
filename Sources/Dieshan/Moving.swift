import AppKit
import SwiftUI

/// The parts of the landscape that keep moving. Each is drawn once and then moved by the window server, so an open
/// window costs the app next to nothing.

struct Afloat: Equatable, Identifiable {
    var id: Int
    var place: CGPoint
    var size: CGFloat
    /// Set while it is new: it climbs from here to its place, after a wait.
    var from: CGPoint?
    var wait = 0.0
}

/// Lanterns bobbing in place, and climbing there when they are new.
struct LanternField: NSViewRepresentable {
    let lanterns: [Afloat]
    var raised: Int?
    let live: Bool

    func makeNSView(context: Context) -> Field { Field() }
    func updateNSView(_ v: Field, context: Context) { v.show(lanterns, raised, live) }

    final class Field: Still {
        private var layers: [Int: CALayer] = [:]
        private var shown: [Int: Afloat] = [:]

        func show(_ all: [Afloat], _ raised: Int?, _ live: Bool) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            for (id, l) in layers where !all.contains(where: { $0.id == id }) {
                l.removeFromSuperlayer()
                layers[id] = nil
                shown[id] = nil
            }
            for a in all where shown[a.id] != a {
                let l = layers[a.id] ?? CALayer(), side = a.size * 4
                if layers[a.id] == nil {
                    layer!.insertSublayer(l, at: 0)
                    layers[a.id] = l
                }
                l.contents = Lantern.picture(a.size)
                l.bounds = CGRect(x: 0, y: 0, width: side, height: side)
                l.position = a.place
                if l.animation(forKey: "bob") == nil {
                    let i = a.id
                    l.add(Self.sway("position.x", 3, 9 + scatter(i, 70) * 5, scatter(i, 71)), forKey: "sway")
                    l.add(Self.sway("position.y", 3, 6 + scatter(i, 72) * 3, scatter(i, 73)), forKey: "bob")
                    l.add(Self.sway("transform.rotation.z", 0.06, 7 + scatter(i, 74) * 4, scatter(i, 75)), forKey: "tilt")
                }
                if let from = a.from, shown[a.id]?.from != from { climb(l, from, a) }
                shown[a.id] = a
            }
            for (id, l) in layers {
                CATransaction.setDisableActions(false)
                l.transform = CATransform3DMakeScale(id == raised ? 1.22 : 1, id == raised ? 1.22 : 1, 1)
            }
            run(live)
        }

        private func climb(_ l: CALayer, _ from: CGPoint, _ a: Afloat) {
            let begin = l.convertTime(CACurrentMediaTime(), from: nil) + a.wait
            for (key, away) in [("position.x", from.x - a.place.x), ("position.y", from.y - a.place.y)] {
                let m = CABasicAnimation(keyPath: key)
                (m.fromValue, m.toValue, m.isAdditive, m.duration, m.beginTime, m.fillMode) = (away, 0, true, 3.2, begin, .backwards)
                m.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 0.7, 0.3, 1)
                l.add(m, forKey: "climb " + key)
            }
            let f = CABasicAnimation(keyPath: "opacity")
            (f.fromValue, f.toValue, f.duration, f.beginTime, f.fillMode) = (0, 1, 0.5, begin, .backwards)
            l.add(f, forKey: "appear")
        }
    }
}

/// Twinkling stars and now and then a falling one, clouds by day, and light on the water under the sun or moon.
struct Glimmer: NSViewRepresentable {
    let sky: Sky
    let water: CGFloat
    let live: Bool

    func makeNSView(context: Context) -> Field { Field() }
    func updateNSView(_ v: Field, context: Context) {
        v.set(sky, water)
        v.run(live)
    }

    final class Field: Still {
        private var sky: Sky?
        private var water: CGFloat = 0
        private var drawn: (size: CGSize, hour: Double)?

        func set(_ s: Sky, _ w: CGFloat) {
            (sky, water) = (s, w)
            draw()
        }
        override func layout() {
            super.layout()
            draw()
        }

        private func draw() {
            guard let sky, bounds.width > 0, bounds.height > water else { return }
            // Redrawn when the size settles or the sky has visibly changed, not with every minute.
            if let d = drawn, d.size == bounds.size, abs(d.hour - sky.hour) < 0.15 { return }
            drawn = (bounds.size, sky.hour)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            layer!.sublayers?.forEach { $0.removeFromSuperlayer() }
            let size = bounds.size, water = water, horizon = size.height - water
            func add(_ r: CGRect, _ draw: (Pen, CGSize) -> Void) -> CALayer {
                let l = CALayer()
                l.frame = r
                l.contents = paint(r.size, 2, EnvironmentValues(), draw)
                layer!.addSublayer(l)
                return l
            }
            /// One small layer for each mark: a picture of so much empty sky would take megabytes.
            func strew(_ marks: [Marks.Mark], _ down: CGFloat) -> CALayer {
                let all = CALayer()
                all.allowsGroupOpacity = false
                all.frame = CGRect(x: 0, y: down, width: 0, height: 0)
                for m in marks {
                    let l = CALayer()
                    (l.frame, l.cornerRadius, l.backgroundColor) = (m.box, m.box.height / 2, m.ink.cg(m.opacity))
                    all.addSublayer(l)
                }
                layer!.addSublayer(all)
                return all
            }
            if sky.night > 0.05 {
                for g in 0..<4 {
                    let l = strew(Marks.stars(size, horizon, sky, group: g), 0)
                    let a = CABasicAnimation(keyPath: "opacity")
                    (a.fromValue, a.toValue, a.duration, a.autoreverses, a.repeatCount, a.timeOffset) = (1, 0.35, 1.7 + Double(g) * 0.8, true, .infinity, Double(g))
                    a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    l.add(a, forKey: "twinkle")
                }
            }
            if sky.night > 0.5 {
                for g in 0..<3 { layer!.addSublayer(meteor(size, horizon, g)) }
            }
            if sky.night < 0.6 {
                for g in 0..<5 {
                    let w = 130 + scatter(g, 80) * 170, h = w * 0.2, far = size.width + w * 2
                    let l = add(CGRect(x: -w, y: horizon * (0.12 + scatter(g, 81) * 0.5), width: w, height: h)) { ctx, s in Marks.cloud(ctx, s, g, 0.34 * (1 - sky.night)) }
                    let a = CABasicAnimation(keyPath: "position.x")
                    (a.fromValue, a.toValue, a.duration, a.repeatCount) = (-w, far - w, 150 + scatter(g, 82) * 130, .infinity)
                    a.timeOffset = scatter(g, 83) * a.duration
                    a.isRemovedOnCompletion = false
                    a.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20)
                    l.add(a, forKey: "cross")
                }
            }
            for g in 0..<2 {
                let l = strew(Marks.glints(size, water, sky, group: g), horizon)
                l.add(Self.sway("position.x", 5, 5 + Double(g) * 2.3, Double(g) * 0.4), forKey: "drift")
            }
        }
    }
}

extension Glimmer.Field {
    /// Falls for under a second, then not again for a good while.
    private func meteor(_ size: CGSize, _ horizon: CGFloat, _ g: Int) -> CALayer {
        let l = CAGradientLayer(), white = NSColor.white
        l.colors = [white.withAlphaComponent(0).cgColor, white.withAlphaComponent(0.95).cgColor]
        (l.startPoint, l.endPoint) = (CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5))
        l.frame = CGRect(x: 0, y: 0, width: 84, height: 1.6)
        l.cornerRadius = 0.8
        l.opacity = 0
        let from = CGPoint(x: size.width * (0.25 + scatter(g, 90) * 0.6), y: horizon * (0.05 + scatter(g, 91) * 0.25)), run = 150 + scatter(g, 92) * 110
        l.transform = CATransform3DMakeRotation(.pi - 0.42, 0, 0, 1)
        let every = 13 + Double(g) * 5.5, part = NSNumber(value: 0.85 / every)
        let move = CAKeyframeAnimation(keyPath: "position"), shine = CAKeyframeAnimation(keyPath: "opacity"), all = CAAnimationGroup()
        let to = CGPoint(x: from.x - run, y: from.y + run * 0.446)
        (move.values, move.keyTimes) = ([NSValue(point: from), NSValue(point: to), NSValue(point: to)], [0, part, 1])
        (shine.values, shine.keyTimes) = ([0, 1, 0, 0], [0, NSNumber(value: 0.3 / every), part, 1])
        (all.animations, all.duration, all.repeatCount, all.timeOffset) = ([move, shine], every, .infinity, every - 2.5 - Double(g) * 3)
        all.isRemovedOnCompletion = false
        l.add(all, forKey: "fall")
        return l
    }
}

/// Marks on sky and water that both the moving and the still landscape use.
enum Marks {
    struct Mark {
        var box: CGRect
        var ink: RGB
        var opacity: Double
        func moved(_ y: CGFloat) -> Mark { Mark(box: box.offsetBy(dx: 0, dy: y), ink: ink, opacity: opacity) }
    }

    static func stars(_ size: CGSize, _ horizon: CGFloat, _ sky: Sky, group: Int? = nil) -> [Mark] {
        (0..<Int(size.width / 9)).filter { group == nil || $0 % 4 == group }.map { i in
            let x = scatter(i) * size.width, y = pow(scatter(i, 1), 1.4) * horizon * 0.8, r = 0.5 + scatter(i, 2) * 0.8
            return Mark(box: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), ink: RGB(1, 1, 1), opacity: sky.night * (0.35 + scatter(i, 4) * 0.5))
        }
    }

    static func cloud(_ ctx: Pen, _ size: CGSize, _ i: Int, _ opacity: Double) {
        for k in 0..<6 {
            let w = size.width * (0.24 + scatter(i * 7 + k, 85) * 0.22), h = size.height * (0.3 + scatter(i * 7 + k, 86) * 0.3), soft = size.height * 0.16
            let c = CGPoint(x: size.width * (0.08 + scatter(i * 7 + k, 87) * 0.52) + w / 2, y: size.height * (0.24 + scatter(i * 7 + k, 88) * 0.22) + h / 2)
            // Only the shadow falls inside the picture: a shadow is a soft-edged copy.
            var s = ctx
            s.addShadow(color: .white.opacity(opacity), radius: soft, y: size.height * 3)
            s.fill(Path(ellipseIn: CGRect(x: c.x - w / 2, y: c.y - h / 2 - size.height * 3, width: w, height: h)), with: .color(.white))
        }
    }

    /// Placed with the waterline at 0.
    static func glints(_ size: CGSize, _ water: CGFloat, _ sky: Sky, group: Int? = nil) -> [Mark] {
        let sun = Backdrop.sunPlace(sky.hour, size, size.height - water), light = sky.night > 0.5 ? RGB(1, 1, 1) : RGB(1, 0.92, 0.75)
        let under = (0..<Int(water / 3)).filter { group == nil || $0 % 2 == group }.map { i in
            let w = (16 + CGFloat(i) * 5) * (0.6 + 0.4 * scatter(i, 5))
            return Mark(box: CGRect(x: sun.x - w / 2 + (scatter(i, 6) - 0.5) * 9, y: 2 + CGFloat(i) * 3, width: w, height: 1), ink: light, opacity: 0.34)
        }
        return under + (0..<Int(size.width / 26)).filter { group == nil || $0 % 2 == group }.map { i in
            Mark(box: CGRect(x: scatter(i, 9) * size.width, y: 3 + scatter(i, 7) * (water - 5), width: 8 + scatter(i, 8) * 22, height: 0.8), ink: RGB(1, 1, 1), opacity: 0.13)
        }
    }
}

/// A layer-only view that lets the pointer through and whose motion can be held.
class Still: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer!.masksToBounds = false
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }

    func run(_ on: Bool) {
        guard let l = layer else { return }
        if on, l.speed == 0 {
            let paused = l.timeOffset
            (l.speed, l.timeOffset, l.beginTime) = (1, 0, 0)
            l.beginTime = l.convertTime(CACurrentMediaTime(), from: nil) - paused
        } else if !on, l.speed != 0 {
            let now = l.convertTime(CACurrentMediaTime(), from: nil)
            (l.speed, l.timeOffset) = (0, now)
        }
    }

    static func sway(_ key: String, _ far: Double, _ seconds: Double, _ phase: Double) -> CAAnimation {
        let a = CABasicAnimation(keyPath: key)
        (a.fromValue, a.toValue, a.duration, a.autoreverses, a.repeatCount, a.isAdditive) = (-far, far, seconds / 2, true, .infinity, true)
        a.timeOffset = phase * seconds
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        a.isRemovedOnCompletion = false
        // Too slow for anyone to miss the frames.
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
        return a
    }
}

extension Lantern {
    @MainActor private static var pictures: [Int: CGImage] = [:]

    /// A lantern with its glow, four times as wide as the lantern is tall. Drawn once for each size.
    @MainActor static func picture(_ size: CGFloat) -> CGImage? {
        let key = Int((size * 2).rounded())
        if let p = pictures[key] { return p }
        pictures[key] = paint(size)
        return pictures[key]
    }

    @MainActor static func paint(_ size: CGFloat) -> CGImage? {
        Dieshan.paint(CGSize(width: size * 4, height: size * 4)) { ctx, s in draw(ctx, at: CGPoint(x: s.width / 2, y: s.height / 2), size: size) }
    }
}
