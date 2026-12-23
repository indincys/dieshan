import AppKit
import SwiftUI

/// Where celebrations play. Every lantern, spark and star is a layer of its own that is only moved about, so filling a
/// whole screen takes no picture of the whole screen.
@MainActor final class Stage {
    private final class Mark: CALayer { var ink: RGB? }
    private final class Beam: CAGradientLayer { var ink: RGB? }

    fileprivate let host: CALayer
    private var dots = Pool<Mark>(), rings = Pool<Mark>(), lamps = Pool<Mark>(), beams = Pool<Beam>(), glows = Pool<Beam>()
    private var sun: CALayer?
    private var sunUsed = false
    private var order: CGFloat = 0
    private var pictures: [CGFloat: CGImage] = [:]

    fileprivate init(_ host: CALayer) { self.host = host }

    /// Layers are taken up again from one frame to the next.
    private struct Pool<L: CALayer> {
        var all: [L] = []
        var used = 0
        mutating func next(_ host: CALayer) -> L {
            if used == all.count {
                all.append(L())
                host.addSublayer(all[used])
            }
            used += 1
            let l = all[used - 1]
            if l.isHidden { l.isHidden = false }
            return l
        }
        mutating func rest() {
            for l in all[used...] where !l.isHidden { l.isHidden = true }
            used = 0
        }
    }

    fileprivate func frame(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        (order, sunUsed) = (0, false)
        body()
        dots.rest()
        rings.rest()
        lamps.rest()
        beams.rest()
        glows.rest()
        sun?.isHidden = !sunUsed
        CATransaction.commit()
    }

    /// What is drawn later lies on top.
    private func place(_ l: CALayer, _ p: CGPoint, _ size: CGSize, _ opacity: Double) {
        order += 1
        if l.zPosition != order { l.zPosition = order }
        l.bounds.size = size
        l.position = p
        l.opacity = Float(opacity)
    }

    // MARK: What there is to draw

    func dot(_ p: CGPoint, _ r: CGFloat, _ ink: RGB, _ opacity: Double) {
        guard opacity > 0.004 else { return }
        let l = dots.next(host)
        if l.ink != ink { (l.ink, l.backgroundColor) = (ink, ink.cg()) }
        place(l, p, CGSize(width: 2 * r, height: 2 * r), opacity)
        l.cornerRadius = r
    }

    /// A streak from `a` to `b`; `fading` lets it thin out towards `a`.
    func line(_ a: CGPoint, _ b: CGPoint, _ width: CGFloat, _ ink: RGB, _ opacity: Double, fading: Bool = false) {
        guard opacity > 0.004 else { return }
        let l = beams.next(host)
        if l.ink != ink || (l.colors?.count == 2) != true || (l.locations?.first == 0) != fading {
            l.ink = ink
            l.colors = [ink.cg(fading ? 0 : 1), ink.cg()]
            // Marks whether it fades: a whole streak needs no place for its first colour.
            l.locations = [fading ? 0 : 0.001, 1]
            (l.startPoint, l.endPoint) = (CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5))
        }
        place(l, CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), CGSize(width: hypot(b.x - a.x, b.y - a.y) + width, height: width), opacity)
        l.cornerRadius = width / 2
        l.transform = CATransform3DMakeRotation(atan2(b.y - a.y, b.x - a.x), 0, 0, 1)
    }

    /// Light that is strongest in the middle.
    func glow(_ p: CGPoint, _ r: CGFloat, _ ink: RGB, _ opacity: Double) {
        guard opacity > 0.004 else { return }
        let l = glows.next(host)
        if l.ink != ink {
            l.ink = ink
            l.type = .radial
            l.colors = [ink.cg(), ink.cg(0)]
            (l.startPoint, l.endPoint) = (CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 1))
        }
        place(l, p, CGSize(width: 2 * r, height: 2 * r), opacity)
    }

    /// One ring, spreading and thinning as `k` goes from 0 to 1.
    func ring(_ c: CGPoint, _ far: Double, _ k: Double) {
        guard k > 0, k < 1 else { return }
        let l = rings.next(host), w = 0.5 + 6 * (1 - k), r = far * (1 - pow(1 - k, 3)) + w / 2, ink = RGB(1, 0.88, 0.62)
        if l.ink != ink { (l.ink, l.borderColor) = (ink, ink.cg()) }
        place(l, c, CGSize(width: 2 * r, height: 2 * r), 0.75 * pow(1 - k, 1.6))
        (l.cornerRadius, l.borderWidth) = (r, w)
    }

    func lantern(_ p: CGPoint, _ size: CGFloat, tilt: Double = 0, _ opacity: Double = 1) {
        guard opacity > 0.01 else { return }
        let l = lamps.next(host), sizes: [CGFloat] = [10, 18, 32, 56, 90], fit = sizes.first { $0 >= size } ?? 90
        if pictures[fit] == nil { pictures[fit] = Lantern.paint(fit) }
        l.contents = pictures[fit]
        place(l, p, CGSize(width: size * 4, height: size * 4), opacity)
        l.transform = CATransform3DMakeRotation(tilt, 0, 0, 1)
    }

    /// Slow beams from behind something.
    func rays(_ c: CGPoint, _ far: Double, _ turn: Double, _ opacity: Double) {
        guard opacity > 0.004 else { return }
        let l = sun ?? {
            let l = CAGradientLayer(), shape = CAShapeLayer(), p = CGMutablePath(), m = CGPoint(x: far, y: far), ink = RGB(1, 0.85, 0.55)
            for i in 0..<16 {
                let a = Double(i) / 16 * 2 * .pi, w = 0.05 + scatter(i, 130) * 0.07
                p.addLines(between: [m, CGPoint(x: far + cos(a - w) * far, y: far + sin(a - w) * far), CGPoint(x: far + cos(a + w) * far, y: far + sin(a + w) * far)])
                p.closeSubpath()
            }
            shape.path = p
            l.type = .radial
            l.colors = [ink.cg(), ink.cg(0)]
            (l.startPoint, l.endPoint) = (CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 1))
            l.mask = shape
            host.addSublayer(l)
            sun = l
            return l
        }()
        sunUsed = true
        place(l, c, CGSize(width: 2 * far, height: 2 * far), opacity)
        l.transform = CATransform3DMakeRotation(turn, 0, 0, 1)
    }

    /// Glowing specks drifting up.
    func embers(_ size: CGSize, _ t: Double, _ n: Int, _ shade: Double) {
        for i in 0..<n {
            let k = (t * (0.09 + scatter(i, 140) * 0.13) + scatter(i, 141)).truncatingRemainder(dividingBy: 1)
            dot(CGPoint(x: scatter(i, 143) * size.width + sin(t * (0.8 + scatter(i, 144)) + Double(i)) * 14, y: size.height * (1.02 - k)),
                0.7 + scatter(i, 142) * 1.8, RGB(1, 0.74, 0.4), shade * sin(k * .pi) * (0.45 + 0.55 * abs(sin(t * 5 + Double(i)))))
        }
    }
}

/// Plays `draw` on a stage each time it is given a new moment.
struct Play: NSViewRepresentable {
    /// Pictures of a window leave layers out, so for those they are drawn into it.
    var pictured = false
    let draw: (Stage, CGSize) -> Void

    func makeNSView(context: Context) -> Field { pictured ? Pictured() : Field() }
    func updateNSView(_ v: Field, context: Context) {
        v.draw = draw
        v.play()
    }

    class Field: Still {
        var draw: ((Stage, CGSize) -> Void)?
        private lazy var stage = Stage(layer!)
        func play() {
            guard let draw, bounds.width > 0 else { return }
            stage.frame { draw(stage, bounds.size) }
        }
        override func layout() {
            super.layout()
            play()
        }
    }

    final class Pictured: Field {
        override func draw(_ dirty: NSRect) {
            guard let cg = NSGraphicsContext.current?.cgContext else { return }
            for l in (layer!.sublayers ?? []).filter({ !$0.isHidden }).sorted(by: { $0.zPosition < $1.zPosition }) {
                cg.saveGState()
                cg.translateBy(x: l.position.x, y: l.position.y)
                cg.concatenate(CATransform3DGetAffineTransform(l.transform))
                // Pictures are stored the other way up.
                if l.contents != nil { cg.scaleBy(x: 1, y: -1) }
                cg.translateBy(x: -l.bounds.width / 2, y: -l.bounds.height / 2)
                cg.setAlpha(CGFloat(l.opacity))
                l.render(in: cg)
                cg.restoreGState()
            }
        }
    }
}
