// Draws the app icon: ridge behind ridge under a moon. Usage: swift icon.swift out.iconset
import AppKit
let out = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(h >> 16) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
}
func gradient(_ top: CGColor, _ bottom: CGColor) -> CGGradient { CGGradient(colorsSpace: space, colors: [top, bottom] as CFArray, locations: [0, 1])! }

/// Peaks with slightly rounded tops, from the left edge to the right. Drawn on 1024 points, counted from the bottom.
func ridge(_ points: [(CGFloat, CGFloat)], _ round: CGFloat) -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 60, y: 60))
    p.addLine(to: CGPoint(x: 60, y: points[0].1))
    for i in 1..<points.count - 1 {
        p.addArc(tangent1End: CGPoint(x: points[i].0, y: points[i].1), tangent2End: CGPoint(x: points[i + 1].0, y: points[i + 1].1), radius: round)
    }
    p.addLine(to: CGPoint(x: 964, y: points.last!.1))
    p.addLine(to: CGPoint(x: 964, y: 60))
    p.closeSubpath()
    return p
}
let ridges: [(path: CGPath, top: CGColor, bottom: CGColor, high: CGFloat)] = [
    (ridge([(60, 430), (250, 560), (400, 455), (690, 650), (964, 400)], 34), color(0x6E7BE8), color(0x3B429C), 650),
    (ridge([(60, 330), (390, 615), (610, 385), (760, 480), (964, 320)], 30), color(0xF09A6B), color(0xB9553A), 615),
    (ridge([(60, 215), (590, 375), (964, 235)], 150), color(0x343A90), color(0x14173F), 375),
]
for (pt, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let px = pt * scale
    let cg = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    cg.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    cg.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil))
    cg.clip()
    cg.drawLinearGradient(gradient(color(0x0D1238), color(0x4A3F8C)), start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 330), options: [.drawsAfterEndLocation])
    let moon = CGPoint(x: 745, y: 785)
    cg.drawRadialGradient(gradient(color(0xFFE9C2, 0.5), color(0xFFE9C2, 0)), startCenter: moon, startRadius: 50, endCenter: moon, endRadius: 200, options: [])
    cg.setFillColor(color(0xFFF1D6))
    cg.fillEllipse(in: CGRect(x: moon.x - 66, y: moon.y - 66, width: 132, height: 132))
    if px >= 64 {
        cg.setFillColor(color(0xFFFFFF, 0.8))
        for (x, y, r) in [(230, 800, 7), (345, 720, 5), (455, 835, 6), (560, 745, 5), (190, 670, 5), (845, 655, 5)] as [(CGFloat, CGFloat, CGFloat)] {
            cg.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }
    }
    for r in ridges {
        cg.saveGState()
        cg.addPath(r.path)
        cg.clip()
        cg.drawLinearGradient(gradient(r.top, r.bottom), start: CGPoint(x: 0, y: r.high), end: CGPoint(x: 0, y: r.high - 420), options: [.drawsAfterEndLocation, .drawsBeforeStartLocation])
        cg.restoreGState()
    }
    let rep = NSBitmapImageRep(cgImage: cg.makeImage()!)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"))
}
