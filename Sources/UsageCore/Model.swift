import Foundation

public enum Client: Int, CaseIterable, Sendable, Identifiable {
    // Raw values are stored in the index; never renumber.
    case claude = 1, codex = 2, antigravity = 3, dsh = 4, opencode = 5, workbuddy = 6

    public var id: Int { rawValue }

    public var name: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        case .dsh: "dsh"
        case .opencode: "opencode"
        case .workbuddy: "WorkBuddy"
        }
    }
}

public struct Tokens: Sendable, Equatable {
    /// Input that was not served from cache and not written to it.
    public var input: Int64 = 0
    /// Everything the model wrote, thinking included.
    public var output: Int64 = 0
    public var cacheRead: Int64 = 0
    public var cacheWrite: Int64 = 0
    /// Part of `cacheWrite`: kept for an hour, which costs more. Only Claude Code records it.
    public var cacheWrite1h: Int64 = 0
    /// Part of `output`; never added to the total.
    public var reasoning: Int64 = 0

    public init(input: Int64 = 0, output: Int64 = 0, cacheRead: Int64 = 0, cacheWrite: Int64 = 0,
                cacheWrite1h: Int64 = 0, reasoning: Int64 = 0) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
        self.cacheWrite1h = cacheWrite1h
        self.reasoning = reasoning
    }

    /// What was sent to the model.
    public var prompt: Int64 { input + cacheRead + cacheWrite }
    public var total: Int64 { prompt + output }
    /// Share of everything sent that came from cache.
    public var hitRate: Double? { prompt > 0 ? Double(cacheRead) / Double(prompt) : nil }

    public static func += (a: inout Tokens, b: Tokens) {
        a.input += b.input
        a.output += b.output
        a.cacheRead += b.cacheRead
        a.cacheWrite += b.cacheWrite
        a.cacheWrite1h += b.cacheWrite1h
        a.reasoning += b.reasoning
    }

    mutating func keepLarger(_ b: Tokens) {
        input = max(input, b.input)
        output = max(output, b.output)
        cacheRead = max(cacheRead, b.cacheRead)
        cacheWrite = max(cacheWrite, b.cacheWrite)
        cacheWrite1h = max(cacheWrite1h, b.cacheWrite1h)
        reasoning = max(reasoning, b.reasoning)
    }
}

/// One model request, as recorded by the client.
struct UsageEvent: Sendable, Equatable {
    /// Identity of the request itself, so copies in forked, resumed or archived sessions count once.
    var key: Int64
    var client: Client
    var time: Int64
    var project: String
    var model: String
    /// The conversation it belongs to; a subagent's work belongs to the conversation that started it.
    var session: Int64
    var subagent = false
    /// False when the client only saved the start of the reply, so the output count is too low.
    var complete = true
    var tokens: Tokens
}

/// One tool call made by a model.
struct ToolEvent: Sendable, Equatable {
    var key: Int64
    var client: Client
    var time: Int64
    var project: String
    var name: String
}

/// What a conversation is called in its client.
struct Title: Sendable, Equatable {
    var session: Int64
    var text: String
    /// A name the person chose beats one that was made up; among equals the latest wins.
    var chosen = false

    /// Opening messages stand in for names, so keep to one short line.
    init?(_ session: Int64, _ raw: String?, chosen: Bool = false) {
        guard let raw else { return nil }
        let line = raw.prefix(300).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if line.isEmpty { return nil }
        self.session = session
        text = String(line.prefix(80))
        self.chosen = chosen
    }
}

struct Parsed: Sendable {
    var events: [UsageEvent] = []
    var tools: [ToolEvent] = []
    var titles: [Title] = []
    var timings: [Timing] = []
    var quota: Quota?
}

/// How much of a subscription was used, as the service told the client with its last reply.
public struct Quota: Codable, Sendable, Equatable {
    public struct Window: Codable, Sendable, Equatable {
        public var usedPercent: Double
        public var minutes: Int
        public var resets: Date
    }
    public var plan: String
    public var windows: [Window]
    public var seen: Date
}

/// A request as the statistics see it: names replaced by numbers, ready to sum by the hundred thousand.
public struct Event: Sendable {
    public var time: Int64
    public var session: Int64
    public var project: Int32
    public var model: Int32
    public var requests: Int32 = 1
    public var client: Client
    public var subagent: Bool
    public var complete: Bool
    /// From cc-switch's daily totals: the day is known, the hour, project and conversation are not.
    public var backfilled = false
    public var tokens: Tokens
}

public struct ToolCount: Sendable {
    public var day: Int64
    public var client: Client
    public var project: Int32
    public var name: Int32
    public var count: Int
}

func stableKey(_ client: Client, _ parts: String...) -> Int64 {
    var h: UInt64 = 0xcbf2_9ce4_8422_2325
    func mix(_ b: UInt8) { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
    mix(UInt8(client.rawValue))
    for p in parts {
        for b in p.utf8 { mix(b) }
        mix(0)
    }
    return Int64(bitPattern: h)
}
