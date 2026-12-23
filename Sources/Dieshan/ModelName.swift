import Foundation
import UsageCore

/// Names people use for models, made from the identifiers the clients write down. One that follows no known pattern
/// is shown as it is.
enum ModelName {
    static func shown(_ id: String) -> String {
        let p = id.split(separator: "-").map(String.init)
        guard p.count > 1, p.allSatisfy({ $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == ".") } }) else { return id }
        func words(_ w: some Sequence<String>) -> String { w.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ") }
        func number(_ s: String) -> Bool { !s.isEmpty && s.count < 5 && s.allSatisfy { $0.isNumber || $0 == "." } }
        var rest = Array(p.dropFirst())
        switch p[0] {
        case "claude":
            // claude-opus-5-6, claude-haiku-4-5-20251001 and the older claude-3-5-sonnet-20241022
            if let d = rest.last, d.count == 8, d.allSatisfy(\.isNumber) { rest.removeLast() }
            let version = rest.filter(number), family = rest.filter { !number($0) }
            guard (1...2).contains(version.count), family.count == 1 else { return id }
            return words(family) + " " + version.joined(separator: ".")
        case "gpt":
            guard rest[0].first?.isNumber == true else { return id }
            return (["GPT-" + rest[0]] + (rest.count > 1 ? [words(rest.dropFirst())] : [])).joined(separator: " ")
        case "gemini": return "Gemini " + words(rest)
        case "deepseek": return "DeepSeek " + words(rest)
        case "codex": return "Codex " + words(rest)
        default: return id
        }
    }

    /// Two models that would read the same keep their identifiers.
    static func shown(_ id: String, among all: [Row]) -> String {
        let name = shown(id)
        return all.contains { $0.id != id && shown($0.id) == name } ? id : name
    }

    /// Whose mark stands beside it: the maker's, whichever client the model ran in.
    static func mark(_ id: String) -> String? {
        for (start, mark) in [("claude-", "claude"), ("gpt-", "codex"), ("codex-", "codex"), ("gemini-", "gemini"), ("deepseek-", "dsh")] where id.hasPrefix(start) { return mark }
        return nil
    }
}
