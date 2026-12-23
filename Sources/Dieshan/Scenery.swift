import AppKit
import SwiftUI
import UsageCore

/// The landscape both windows share. Everything in it is a figure: the ridges are usage stacked by client, the sun
/// or moon stands at the present hour, and each lantern is a hundred million tokens reached.

struct RGB: Equatable {
    var r, g, b: Double
    init(_ r: Double, _ g: Double, _ b: Double) { (self.r, self.g, self.b) = (r, g, b) }
    init(_ h: UInt32) { (r, g, b) = (Double(h >> 16 & 255) / 255, Double(h >> 8 & 255) / 255, Double(h & 255) / 255) }
    func mix(_ o: RGB, _ t: Double) -> RGB {
        var c = self
        c.r += (o.r - r) * t
        c.g += (o.g - g) * t
        c.b += (o.b - b) * t
        return c
    }
    var color: Color { Color(.sRGB, red: r, green: g, blue: b) }
    func cg(_ alpha: Double = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: alpha) }
}

/// The colours of the sky at an hour of the day. The top stays deep at all hours, so white text always reads on it.
struct Sky {
    var top, mid, low: RGB
    /// 0 by day, 1 at night.
    var night: Double
    let hour: Double

    private static let keys: [(hour: Double, top: UInt32, mid: UInt32, low: UInt32, night: Double)] = [
        (0, 0x0B1136, 0x1C2160, 0x443B86, 1), (4.5, 0x111743, 0x2C2C70, 0x6B4E8C, 1),
        (6.2, 0x27357A, 0x7C5C96, 0xF2A07C, 0.35), (8, 0x1F5497, 0x4F8FC4, 0xF3D9B8, 0),
        (12, 0x155C9E, 0x3F93CC, 0xC4E4EE, 0), (15.5, 0x1B5694, 0x5290C0, 0xEBDDBE, 0),
        (17.6, 0x2A3A83, 0x8E5B93, 0xFFA873, 0.15), (18.6, 0x1E2766, 0x5C4287, 0xD9727A, 0.6),
        (20, 0x10173F, 0x272767, 0x6A4A8C, 1), (24, 0x0B1136, 0x1C2160, 0x443B86, 1),
    ]

    init(hour: Double) {
        let h = min(24, max(0, hour)), i = max(1, Self.keys.firstIndex { $0.hour >= h } ?? 1)
        let a = Self.keys[i - 1], b = Self.keys[i], t = (h - a.hour) / (b.hour - a.hour)
        top = RGB(a.top).mix(RGB(b.top), t)
        mid = RGB(a.mid).mix(RGB(b.mid), t)
        low = RGB(a.low).mix(RGB(b.low), t)
        night = a.night + (b.night - a.night) * t
        self.hour = h
    }

    init(_ date: Date) { self.init(hour: Self.hour(date)) }

    static func hour(_ d: Date) -> Double { d.timeIntervalSince(Calendar.current.startOfDay(for: d)) / 3600 }

    var gradient: Gradient {
        Gradient(stops: [.init(color: top.color, location: 0), .init(color: mid.color, location: 0.55), .init(color: low.color, location: 1)])
    }
}

/// Repeatable scatter, so stars and lanterns keep their places.
func scatter(_ i: Int, _ salt: Int = 0) -> Double {
    var x = UInt64(truncatingIfNeeded: i &* 7919 &+ salt &* 104_729 &+ 13) &* 0x9E37_79B9_7F4A_7C15
    x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
    x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
    return Double((x ^ (x >> 31)) >> 11) / Double(1 << 53)
}

// MARK: Ridges

/// The outline of each layer sampled at even steps, lowest layer first. Being a vector, one landscape can turn
/// into another of a different span without the points having to match up.
struct Terrain: VectorArithmetic {
    static let samples = 481
    var v: [Double]

    static var zero: Terrain { Terrain(v: []) }
    static func + (a: Terrain, b: Terrain) -> Terrain { join(a, b, +) }
    static func - (a: Terrain, b: Terrain) -> Terrain { join(a, b, -) }
    private static func join(_ a: Terrain, _ b: Terrain, _ f: (Double, Double) -> Double) -> Terrain {
        let n = max(a.v.count, b.v.count)
        return Terrain(v: (0..<n).map { f($0 < a.v.count ? a.v[$0] : 0, $0 < b.v.count ? b.v[$0] : 0) })
    }
    mutating func scale(by k: Double) { for i in v.indices { v[i] *= k } }
    var magnitudeSquared: Double { v.reduce(0) { $0 + $1 * $1 } }

    init(v: [Double]) { self.v = v }

    /// `stacks` holds, for every bar, the layers' values from the bottom up. Heights are strictly in proportion: over
    /// its bar the line stands exactly as high as the bar's total, and in between it only leads from one to the next.
    /// A few bars stand apart as peaks; many join into one line.
    init(_ stacks: [[Double]], layers: Int) {
        v = [Double](repeating: 0, count: layers * Self.samples)
        let peak = stacks.map { $0.reduce(0, +) }.max() ?? 0, n = stacks.count
        guard peak > 0 else { return }
        let sums = stacks.map { stack in (0..<layers).map { k in stack[...k].reduce(0, +) / peak } }
        for s in 0..<Self.samples {
            let u = Double(s) / Double(Self.samples - 1) * Double(n) - 0.5
            let a = min(n - 1, max(0, Int(u.rounded(.down)))), b = min(n - 1, a + 1), t = min(1, max(0, u - Double(a)))
            for k in 0..<layers {
                let l = sums[a][k], r = sums[b][k], y: Double
                if n <= 12 {
                    // Falls away to a low saddle halfway, but never under the lower neighbour's own height.
                    let near = t < 0.5 ? l : r, d = min(t, 1 - t) * 2
                    let slope = u < 0 || u > Double(n - 1) ? abs(u - Double(a)) * 2 : d
                    let floor = min(l, r) * 0.35
                    y = floor + (near - floor) * pow(0.5 + 0.5 * cos(.pi * min(1, slope)), 1.25)
                } else {
                    y = l + (r - l) * (0.5 - 0.5 * cos(.pi * t))
                }
                v[k * Self.samples + s] = y
            }
        }
    }
}

/// Draws the ridges and their reflection. The horizon lies `water` above the bottom edge.
struct Ridges: View, Animatable {
    var terrain: Terrain
    let colors: [Color]
    let height: CGFloat
    let water: CGFloat
    let sky: Sky
    /// Where the pointer is, as a share of the width; the rest steps back.
    var focus: ClosedRange<Double>?

    nonisolated var animatableData: Terrain {
        get { terrain }
        set { terrain = newValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Sketch { ctx, size in draw(ctx, size, mirrored: false) }.frame(height: height + 2)
            Sketch { ctx, size in draw(ctx, size, mirrored: true) }.frame(height: water).blur(radius: 1.2).clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(_ ctx: Pen, _ size: CGSize, mirrored: Bool) {
            let horizon = mirrored ? 0 : size.height, n = Terrain.samples
            guard terrain.v.count >= n * colors.count, !colors.isEmpty else { return }
            func line(_ k: Int, _ sign: CGFloat) -> [CGPoint] {
                (0..<n).map { s in
                    CGPoint(x: size.width * CGFloat(s) / CGFloat(n - 1),
                            y: horizon - sign * height * CGFloat(k < 0 ? 0 : max(0, terrain.v[k * n + s])))
                }
            }
            func draw(_ c: Pen, _ sign: CGFloat) {
                for k in colors.indices {
                    let upper = line(k, sign), lower = line(k - 1, sign)
                    var band = Path()
                    band.addLines(upper + lower.reversed())
                    band.closeSubpath()
                    c.fill(band, with: .color(colors[k]))
                }
                guard sign > 0 else { return }
                var whole = Path()
                let crest = line(colors.count - 1, sign)
                whole.addLines([CGPoint(x: 0, y: horizon)] + crest + [CGPoint(x: size.width, y: horizon)])
                // Air between the eye and the foot of the mountains.
                c.fill(whole, with: .linearGradient(Gradient(colors: [.white.opacity(0.16), .clear, sky.low.color.opacity(0.42)]),
                                                    startPoint: CGPoint(x: 0, y: horizon - height), endPoint: CGPoint(x: 0, y: horizon)))
                var edge = Path()
                for (a, b) in zip(crest, crest.dropFirst()) where min(a.y, b.y) < horizon - 1 {
                    edge.move(to: a)
                    edge.addLine(to: b)
                }
                c.stroke(edge, with: .white.opacity(0.55), lineWidth: 1)
            }
            if mirrored {
                var mirror = ctx
                mirror.opacity = 0.3
                draw(mirror, -0.45)
            } else if let f = focus {
                var dim = ctx
                dim.opacity = 0.42
                draw(dim, 1)
                var lit = ctx
                lit.clip(to: Path(CGRect(x: size.width * f.lowerBound, y: 0, width: size.width * (f.upperBound - f.lowerBound), height: size.height)))
                draw(lit, 1)
            } else {
                draw(ctx, 1)
            }
    }
}

// MARK: Sky and water

/// Everything behind the ridges.
struct Backdrop: View {
    let sky: Sky
    let water: CGFloat
    /// False for people who asked for less motion, and for pictures.
    let moves: Bool
    let live: Bool
    var lean = CGSize.zero
    /// How far the sun and moon rise, as a share of the sky; less where text stands in the middle.
    var climb = 0.34

    var body: some View {
        ZStack {
            GeometryReader { g in
                let horizon = g.size.height - water, p = Self.sunPlace(sky.hour, g.size, horizon, climb), day = sky.hour >= 6 && sky.hour < 18.6
                let glow = day ? Color(red: 1, green: 0.88, blue: 0.62) : Color(red: 0.8, green: 0.85, blue: 1), reach: CGFloat = day ? 130 : 90, r: CGFloat = day ? 15 : 12
                ZStack(alignment: .topLeading) {
                    LinearGradient(gradient: sky.gradient, startPoint: .top, endPoint: .bottom).frame(height: horizon)
                    Circle().fill(RadialGradient(colors: [glow.opacity(day ? 0.6 : 0.34), glow.opacity(0.12), glow.opacity(0)], center: .center, startRadius: 6, endRadius: reach))
                        .frame(width: reach * 2, height: reach * 2).position(p)
                    Circle().fill(day ? Color(red: 1, green: 0.95, blue: 0.82) : Color(red: 0.95, green: 0.95, blue: 1)).frame(width: r * 2, height: r * 2).position(p)
                    LinearGradient(colors: [sky.low.mix(sky.top, 0.5).color, sky.top.color], startPoint: .top, endPoint: .bottom).frame(height: water).offset(y: horizon)
                }
            }
            if moves {
                Glimmer(sky: sky, water: water, live: live).offset(x: lean.width * -3, y: lean.height * -2)
            } else {
                Sketch { ctx, size in
                    for m in Marks.stars(size, size.height - water, sky) + Marks.glints(size, water, sky).map({ $0.moved(size.height - water) }) {
                        ctx.fill(Path(roundedRect: m.box, cornerRadius: m.box.height / 2), with: .color(m.ink.color.opacity(m.opacity)))
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    static func sunPlace(_ hour: Double, _ size: CGSize, _ horizon: CGFloat, _ climb: Double = 0.34) -> CGPoint {
        let day = hour >= 6 && hour < 18.6
        // It climbs from one end of its shift to the middle and sinks again.
        let t = day ? (hour - 6) / 12.6 : ((hour + 24 - 18.6).truncatingRemainder(dividingBy: 24)) / 11.4
        return CGPoint(x: min(size.width - 24, max(24, size.width * hour / 24)), y: horizon - 22 - sin(.pi * t) * horizon * climb)
    }

}

// MARK: Lanterns

enum Lantern {
    static let flame = Color(red: 1, green: 0.72, blue: 0.3)

    /// A paper sky lantern `size` points tall, centred on `p`.
    static func draw(_ ctx: Pen, at p: CGPoint, size s: CGFloat, tilt: Double = 0, glow: Double = 1, opacity: Double = 1) {
        var c = ctx
        c.opacity = opacity
        c.translateBy(x: p.x, y: p.y)
        let halo = s * 1.9
        c.fill(Path(ellipseIn: CGRect(x: -halo, y: -halo, width: halo * 2, height: halo * 2)),
               with: .radialGradient(Gradient(colors: [flame.opacity(0.5 * glow), flame.opacity(0.13 * glow), .clear]), center: .zero, startRadius: s * 0.2, endRadius: halo))
        c.rotate(by: .radians(tilt))
        c.fill(paper(s), with: .linearGradient(Gradient(colors: [Color(red: 0.98, green: 0.6, blue: 0.27), Color(red: 1, green: 0.77, blue: 0.4), Color(red: 1, green: 0.94, blue: 0.72)]),
                                               startPoint: CGPoint(x: 0, y: -s / 2), endPoint: CGPoint(x: 0, y: s / 2)))
        guard s > 9 else { return }
        var rib = Path()
        for x in [-0.14, 0.14] {
            rib.move(to: CGPoint(x: x * s, y: -s * 0.47))
            rib.addQuadCurve(to: CGPoint(x: x * s * 0.8, y: s * 0.44), control: CGPoint(x: x * s * 1.7, y: -s * 0.05))
        }
        c.stroke(rib, with: Color(red: 0.75, green: 0.3, blue: 0.1).opacity(0.28), lineWidth: 0.6)
        c.fill(Path(roundedRect: CGRect(x: -s * 0.25, y: s * 0.43, width: s * 0.5, height: s * 0.07), cornerRadius: s * 0.03), with: .color(Color(red: 0.55, green: 0.2, blue: 0.1)))
    }

    static func paper(_ s: CGFloat) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: -s * 0.24, y: s * 0.47))
        p.addCurve(to: CGPoint(x: -s * 0.2, y: -s * 0.48), control1: CGPoint(x: -s * 0.36, y: s * 0.1), control2: CGPoint(x: -s * 0.52, y: -s * 0.4))
        p.addQuadCurve(to: CGPoint(x: s * 0.2, y: -s * 0.48), control: CGPoint(x: 0, y: -s * 0.54))
        p.addCurve(to: CGPoint(x: s * 0.24, y: s * 0.47), control1: CGPoint(x: s * 0.52, y: -s * 0.4), control2: CGPoint(x: s * 0.36, y: s * 0.1))
        p.closeSubpath()
        return p
    }
}

/// The menu bar's glyph: two peaks under a moon, filled as far as the next hundred million is along.
enum Peaks {
    static func glyph(_ share: Double) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 17), flipped: true) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            let foot = 15.2, top = 5.4, outline = CGMutablePath()
            outline.addLines(between: [CGPoint(x: 1.2, y: foot), CGPoint(x: 6.6, y: top), CGPoint(x: 9.6, y: 10.6), CGPoint(x: 11.7, y: 7.5), CGPoint(x: 16.8, y: foot)])
            outline.closeSubpath()
            c.saveGState()
            c.addPath(outline)
            c.clip()
            c.setFillColor(gray: 0, alpha: 0.22)
            c.fill(CGRect(x: 0, y: 0, width: 18, height: 17))
            c.setFillColor(gray: 0, alpha: 1)
            let high = (foot - top) * min(1, max(0, share))
            c.fill(CGRect(x: 0, y: foot - high, width: 18, height: high + 1))
            c.restoreGState()
            c.addPath(outline)
            c.setStrokeColor(gray: 0, alpha: 1)
            c.setLineWidth(1.2)
            c.setLineJoin(.round)
            c.strokePath()
            c.setFillColor(gray: 0, alpha: 1)
            c.fillEllipse(in: CGRect(x: 11.9, y: 1.4, width: 3.8, height: 3.8))
            return true
        }
        image.isTemplate = true
        return image
    }
}

// MARK: Whether anyone is looking

/// Reports whether the window is actually on screen, so nothing moves while nobody can see it.
struct OnScreen: NSViewRepresentable {
    /// Whether it can be seen, and whether the window is open at all, seen or not.
    let change: (_ seen: Bool, _ open: Bool) -> Void

    func makeNSView(context: Context) -> Probe { Probe(change) }
    func updateNSView(_ v: Probe, context: Context) { v.change = change }

    final class Probe: NSView {
        var change: (Bool, Bool) -> Void
        private var shown = false
        init(_ change: @escaping (Bool, Bool) -> Void) {
            self.change = change
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            NotificationCenter.default.removeObserver(self)
            if let window {
                NotificationCenter.default.addObserver(self, selector: #selector(look), name: NSWindow.didChangeOcclusionStateNotification, object: window)
            }
            look()
        }

        @objc private func look() {
            let now = window?.occlusionState.contains(.visible) ?? false
            guard now != shown else { return }
            shown = now
            let open = window?.isVisible ?? false
            DispatchQueue.main.async { [change] in change(now, open) }
        }
    }
}
