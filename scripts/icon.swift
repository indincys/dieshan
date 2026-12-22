// Draws the app icon: a small usage calendar. Usage: swift icon.swift out.iconset
import AppKit
let out = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
let levels = [[0, 1, 2, 3], [1, 0, 3, 4], [1, 2, 4, 3], [0, 3, 4, 4]]
let ramp: [UInt32] = [0x24352A, 0x137A2B, 0x22AE40, 0x5ED277, 0xB5F5BF]
func color(_ h: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(h >> 16) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
}
for (pt, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let px = pt * scale
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let u = CGFloat(px) / 1024
    color(0x111A14).setFill()
    NSBezierPath(roundedRect: NSRect(x: 100 * u, y: 100 * u, width: 824 * u, height: 824 * u), xRadius: 186 * u, yRadius: 186 * u).fill()
    for (r, row) in levels.enumerated() {
        for (c, l) in row.enumerated() {
            color(ramp[l]).setFill()
            NSBezierPath(roundedRect: NSRect(x: (230 + CGFloat(c) * 145) * u, y: (665 - CGFloat(r) * 145) * u, width: 125 * u, height: 125 * u),
                         xRadius: 28 * u, yRadius: 28 * u).fill()
        }
    }
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"))
}
