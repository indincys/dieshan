import Foundation

/// Dollars per million tokens.
public struct Price: Codable, Sendable, Equatable {
    public struct Rate: Codable, Sendable, Equatable {
        public var input: Double
        public var output: Double
        public var cacheRead: Double
        public var cacheWrite: Double
        /// The rate applies to requests whose prompt is longer than this.
        public var over: Int64 = 0
    }
    /// Shortest prompts first; never empty.
    public var rates: [Rate]
    /// The model's own provider, or how many resellers the figure was taken from.
    public var source: String
}

/// Prices from models.dev, reduced to what is needed here.
public struct PriceList: Codable, Sendable, Equatable {
    public var fetched: Date
    public var prices: [String: Price]

    public static let empty = PriceList(fetched: .distantPast, prices: [:])

    init(fetched: Date, prices: [String: Price]) {
        self.fetched = fetched
        self.prices = prices
    }

    /// The makers' own prices come first. A model they do not list is priced at what most resellers charge.
    public init(modelsDev data: Data, fetched: Date) throws {
        guard let all = try JSONSerialization.jsonObject(with: data) as? [String: Any], all.count > 10 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.fetched = fetched
        prices = [:]
        let makers = ["anthropic", "openai", "google", "deepseek"]
        var others: [String: [Price.Rate]] = [:]
        for (provider, value) in all {
            guard let models = (value as? [String: Any])?.dict("models") else { continue }
            for (id, value) in models {
                guard let cost = (value as? [String: Any])?.dict("cost") else { continue }
                let rates = Self.rates(cost)
                guard let base = rates.first else { continue }
                if makers.contains(provider) {
                    prices[id] = Price(rates: rates, source: provider)
                } else if base.input > 0 {
                    others[Parser.bareModel(id), default: []].append(base)
                }
            }
        }
        for (id, rates) in others where prices[id] == nil {
            let groups = Dictionary(grouping: rates) { "\($0.input)/\($0.output)" }
            // Most common price; the lower one on a tie, since resellers add a margin.
            guard let best = groups.values.max(by: { ($0.count, -$0[0].input) < ($1.count, -$1[0].input) }) else { continue }
            let rate = best.max { a, b in (a.cacheRead < a.input ? 1 : 0) < (b.cacheRead < b.input ? 1 : 0) }!
            prices[id] = Price(rates: [rate], source: "\(rates.count) 家转售商")
        }
        guard !prices.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
    }

    private static func rates(_ cost: [String: Any]) -> [Price.Rate] {
        func rate(_ c: [String: Any], over: Int64) -> Price.Rate? {
            func n(_ k: String) -> Double? { (c[k] as? NSNumber)?.doubleValue }
            guard let input = n("input"), let output = n("output") else { return nil }
            // Without a cache price, cached tokens cost the same as any other input.
            return Price.Rate(input: input, output: output, cacheRead: n("cache_read") ?? input, cacheWrite: n("cache_write") ?? input, over: over)
        }
        let tiers = (cost["tiers"] as? [[String: Any]] ?? []).compactMap { t -> Price.Rate? in
            guard let tier = t.dict("tier"), tier.str("type") == "context" else { return nil }
            return rate(t, over: tier.int("size"))
        }
        return ([rate(cost, over: 0)].compactMap { $0 } + tiers).sorted { $0.over < $1.over }
    }

    /// Free variants are priced like the model they are a variant of: the question is what the work would have cost.
    public func price(_ model: String) -> Price? {
        prices[model] ?? (model.hasSuffix("-free") ? prices[String(model.dropLast(5))] : nil)
    }
}

extension Price {
    /// What a request would have cost at API prices, and what its prompt would have cost with no caching at all.
    /// Each request is priced on its own, at the rate for its own prompt length.
    func cost(_ t: Tokens, claude: Bool, backfilled: Bool) -> (cost: Double, uncachedPrompt: Double, prompt: Double) {
        var r = rates[0]
        // A day's total says nothing about how long each prompt was, so backfill uses the lowest rate.
        if !backfilled { for x in rates where t.prompt > x.over { r = x } }
        // Anthropic charges twice the input price to keep something cached for an hour.
        let hour = claude ? t.cacheWrite1h : 0
        let prompt = (Double(t.input) * r.input + Double(t.cacheRead) * r.cacheRead
            + Double(t.cacheWrite - hour) * r.cacheWrite + Double(hour) * r.input * 2) / 1e6
        return (prompt + Double(t.output) * r.output / 1e6, Double(t.prompt) * r.input / 1e6, prompt)
    }
}
