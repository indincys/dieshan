import AppKit
import SwiftUI
import UsageCore

extension Color {
    init(light: UInt32, dark: UInt32) {
        func make(_ h: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
        }
        self.init(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? make(dark) : make(light) })
    }
}

enum Theme {
    static let hairline = Color.primary.opacity(0.09)
    static let track = Color.primary.opacity(0.07)

    /// Low to high, in the indigo of the night sky.
    static let heat: [Color] = [
        Color(light: 0xD3DAF6, dark: 0x2A3162), Color(light: 0x9DABEA, dark: 0x4353A0),
        Color(light: 0x5B6CD0, dark: 0x6F83E0), Color(light: 0x2A3488, dark: 0xBAC6FF),
    ]
    /// Lantern light: milestones only.
    static let gold = Color(light: 0xE08A00, dark: 0xFFC04D)
    /// What is chosen.
    static let accent = Color(light: 0x4653D3, dark: 0x6674F0)
    static let page = Color(light: 0xF7F8FC, dark: 0x14162A)
    static let marker = Color(light: 0xFFFFFF, dark: 0x434B85)
    static let card = Color(light: 0xFFFFFF, dark: 0x1E2140)

    /// Figures in the landscape and the headings under it.
    static func numeral(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font { .system(size: size, weight: weight).monospacedDigit() }
    static func title(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold) }
}

/// A row of choices with one marker that slides to the chosen one.
struct Pills<T: Hashable>: View {
    let label: String
    let options: [(value: T, name: String)]
    @Binding var choice: T?
    /// On the landscape it is glass; on the page it follows the appearance.
    var onSky = false
    var small = false
    /// The chosen one is filled: for what decides what the whole window shows.
    var strong = false
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { o in
                let on = choice == o.value
                Button {
                    withAnimation(still ? nil : .spring(response: 0.34, dampingFraction: 0.78)) { choice = o.value }
                } label: {
                    Text(o.name)
                        .font(small ? .callout : .body)
                        .fontWeight(on ? .semibold : .regular)
                        .foregroundStyle(strong ? (on ? .white : .primary.opacity(0.75)) : onSky ? (on ? Color(red: 0.1, green: 0.13, blue: 0.32) : .white) : (on ? .primary : .secondary))
                        .padding(.horizontal, small ? 10 : 13)
                        .frame(height: small ? 20 : 26)
                        .background {
                            if on {
                                Capsule().fill(strong ? Theme.accent : onSky ? Color.white.opacity(0.92) : Theme.marker)
                                    .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "marker", in: space)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(onSky ? Color.black.opacity(0.24) : Color.primary.opacity(0.07), in: .capsule)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// Presses in a little and brightens under the pointer.
struct SkyButton: ButtonStyle {
    @State private var over = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .frame(minWidth: 26, minHeight: 26)
            .background(.black.opacity(over ? 0.36 : 0.22), in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
            .onHover { over = $0 }
            .contentShape(Capsule())
    }
}

/// Token kinds in one hue, because colours always mean clients. Brightest is what cost the most to make.
enum TokenKind: String, CaseIterable, Identifiable {
    case output = "输出", input = "新输入", cacheWrite = "缓存写入", cacheRead = "缓存读取"
    var id: String { rawValue }

    /// What was written shines like a lantern; the rest goes from bright to deep.
    var sky: Color {
        switch self {
        case .output: Color(red: 1, green: 0.72, blue: 0.3)
        case .input: Color(red: 0.78, green: 0.83, blue: 0.97)
        case .cacheWrite: Color(red: 0.55, green: 0.62, blue: 0.88)
        case .cacheRead: Color(red: 0.33, green: 0.39, blue: 0.7)
        }
    }

    func value(_ t: Tokens) -> Int64 {
        switch self {
        case .output: t.output
        case .input: t.input
        case .cacheWrite: t.cacheWrite
        case .cacheRead: t.cacheRead
        }
    }

    var help: String {
        switch self {
        case .output: "模型写出的内容，含思考"
        case .input: "第一次读到、没有命中缓存的内容"
        case .cacheWrite: "存入缓存供后续复用。只有 Claude Code 会记录这一项"
        case .cacheRead: "从缓存里重复读取的上下文"
        }
    }
}

extension Client {
    /// Stacked in this order; checked for colour-blind separation between neighbours in both appearances.
    static let stack: [Client] = [.codex, .claude, .antigravity, .dsh, .opencode, .workbuddy]

    /// Taken from each client's own mark.
    var color: Color {
        switch self {
        case .claude: Color(light: 0xE8633C, dark: 0xEC6B43)
        case .codex: Color(light: 0x5B57F0, dark: 0x7470FF)
        case .antigravity: Color(light: 0x38A3F5, dark: 0x42A5F5)
        case .dsh: Color(light: 0x6B7390, dark: 0x6E7590)
        case .opencode: Color(light: 0xEDA100, dark: 0xD28E05)
        case .workbuddy: Color(light: 0x0BBF95, dark: 0x12A886)
        }
    }
}
