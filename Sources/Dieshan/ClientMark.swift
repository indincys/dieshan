import SwiftUI
import UsageCore

/// A client's own mark, or a dot in its colour where the app carries none.
struct ClientMark: View {
    let client: Client
    var size: CGFloat = 12
    /// On the landscape and other dark plates, whatever the appearance.
    var onSky = false

    var body: some View { Mark(name: "\(client)", dot: client.color, size: size, onSky: onSky) }

    /// The same as a finished picture, for what is not drawn by SwiftUI. `ink` colours the marks that have no colour.
    @MainActor static func image(_ client: Client, _ size: CGFloat, _ ink: NSColor, _ space: CGColorSpace) -> CGImage? {
        if let p = Mark.picture("\(client)", size), client != .dsh { return p }
        let side = Int(size * 2), all = CGRect(x: 0, y: 0, width: side, height: side)
        guard let cg = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        if let p = Mark.picture("\(client)", size) {
            cg.draw(p, in: all)
            cg.setBlendMode(.sourceIn)
            cg.setFillColor(ink.withAlphaComponent(0.85).cgColor)
            cg.fill([all])
        } else {
            cg.setFillColor(NSColor(client.color).cgColor)
            cg.fillEllipse(in: all.insetBy(dx: all.width / 4, dy: all.width / 4))
        }
        return cg.makeImage()
    }
}

/// The mark of a model's maker; for one the app does not know, that of the client it ran in.
struct ModelMark: View {
    let id: String
    let client: Client
    var size: CGFloat = 12

    var body: some View { Mark(name: ModelName.mark(id) ?? "\(client)", dot: client.color, size: size, onSky: false) }
}

private struct Mark: View {
    let name: String
    let dot: Color
    let size: CGFloat
    let onSky: Bool

    var body: some View {
        Group {
            if let picture = Self.picture(name, size) {
                // The whale is black by design and takes the colour of the text beside it.
                Image(decorative: picture, scale: 2)
                    .renderingMode(name == "dsh" ? .template : .original)
                    .foregroundStyle(onSky ? Color.white : Color.primary.opacity(0.85))
            } else {
                Circle().fill(dot).frame(width: size * 0.5, height: size * 0.5)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private struct Key: Hashable { let name: String, size: CGFloat }
    @MainActor private static var pictures: [Key: CGImage] = [:]

    /// Scaled once to the size it is shown at: shrunk on the fly the thin rays would flicker.
    @MainActor static func picture(_ name: String, _ size: CGFloat) -> CGImage? {
        let key = Key(name: name, size: size)
        if let p = pictures[key] { return p }
        guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Marks"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil), let whole = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let cg = CGContext(data: nil, width: Int(size * 2), height: Int(size * 2), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        cg.interpolationQuality = .high
        cg.draw(whole, in: CGRect(x: 0, y: 0, width: size * 2, height: size * 2))
        let p = cg.makeImage()
        pictures[key] = p
        return p
    }
}
