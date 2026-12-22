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

    /// Low to high.
    static let heat: [Color] = [
        Color(light: 0xBFE8C5, dark: 0x0F4A1C), Color(light: 0x74CC82, dark: 0x137A2B),
        Color(light: 0x23A03A, dark: 0x22AE40), Color(light: 0x006C1C, dark: 0x86E596),
    ]
}

/// Token kinds in greys, because colour always means a client. Darkest is what cost the most to make.
enum TokenKind: String, CaseIterable, Identifiable {
    case output = "输出", input = "新输入", cacheWrite = "缓存写入", cacheRead = "缓存读取"
    var id: String { rawValue }

    var ink: Color {
        switch self {
        case .output: .primary.opacity(0.85)
        case .input: .primary.opacity(0.55)
        case .cacheWrite: .primary.opacity(0.34)
        case .cacheRead: .primary.opacity(0.16)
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
    static let stack: [Client] = [.claude, .codex, .antigravity, .dsh, .opencode, .workbuddy]

    var color: Color {
        switch self {
        case .claude: Color(light: 0xF47230, dark: 0xE76624)
        case .codex: Color(light: 0x257DE0, dark: 0x338CED)
        case .antigravity: Color(light: 0x00B894, dark: 0x00A888)
        case .dsh: Color(light: 0x6A4CE2, dark: 0x9887EF)
        case .opencode: Color(light: 0xF2A600, dark: 0xD28E05)
        case .workbuddy: Color(light: 0xEE7FAC, dark: 0xE24D8B)
        }
    }
}
