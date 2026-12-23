import SwiftUI
import UsageCore

/// What the money went on: which kind of token, and whether the conversation itself or its subagents spent it.
struct CostCard: View {
    let model: AppModel
    private struct Part: Identifiable {
        let id: String
        let tokens: Int64
        let cost: Double
        let help: String
    }

    var body: some View {
        let r = model.report, t = r.amount.tokens, prices = model.hasPrices
        let kinds = [Part(id: "输出", tokens: t.output, cost: r.paid.output, help: TokenKind.output.help), Part(id: "新输入", tokens: t.input, cost: r.paid.input, help: TokenKind.input.help),
                     Part(id: "缓存写入", tokens: t.cacheWrite, cost: r.paid.cacheWrite, help: TokenKind.cacheWrite.help), Part(id: "缓存读取", tokens: t.cacheRead, cost: r.paid.cacheRead, help: TokenKind.cacheRead.help)]
            .filter { $0.tokens > 0 }.sorted { (prices ? $0.cost : Double($0.tokens)) > (prices ? $1.cost : Double($1.tokens)) }
        // A backfilled day does not say who used it, so it stands on its own.
        let own = Part(id: "主会话", tokens: t.total - r.subagent - r.backfilled.tokens.total, cost: max(0, r.amount.cost - r.subagentCost - r.backfilled.cost), help: "你直接对话的会话")
        let who = [own, Part(id: "子代理", tokens: r.subagent, cost: r.subagentCost, help: "会话派出去的子代理"), Part(id: "补录", tokens: r.backfilled.tokens.total, cost: r.backfilled.cost, help: "补录的用量分不清是主会话还是子代理")]
            .filter { $0.tokens > 0 }
        VStack(alignment: .leading, spacing: 5) {
            Heading(text: prices ? "钱花在哪" : "用在哪") { Text(prices ? "API 价 " + Format.money(r.amount.cost) : Format.text(t.total)).monospacedDigit().help(prices ? "按 API 公开价折算，不是实际账单" : "") }
            if t.total == 0 {
                Text("这段时间没有记录").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ViewThatFits(in: .vertical) {
                    list(kinds, who, r, roomy: true)
                    list(kinds, who, r, roomy: false)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func list(_ kinds: [Part], _ who: [Part], _ r: Report, roomy: Bool) -> some View {
        VStack(spacing: roomy ? 4 : 2) {
            ForEach(kinds) { line($0, r, roomy: roomy) }
            Text("谁花的").font(.caption2).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.top, roomy ? 5 : 1)
            ForEach(who) { line($0, r, roomy: false) }
        }
        .animation(.easeOut(duration: 0.25), value: r.amount.cost)
    }

    private func line(_ p: Part, _ r: Report, roomy: Bool) -> some View {
        let ofTokens = Double(p.tokens) / Double(max(1, r.amount.tokens.total)), ofCost = r.amount.cost > 0 ? p.cost / r.amount.cost : 0, prices = model.hasPrices
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Text(p.id)
                Spacer(minLength: 2)
                Text(Format.percent(prices ? ofCost : ofTokens)).foregroundStyle(.secondary)
                Text(prices ? Format.money(p.cost) : Format.text(p.tokens)).fontWeight(.semibold).frame(minWidth: 46, alignment: .trailing)
            }
            .font(.caption)
            if roomy, prices {
                Text("\(Format.text(p.tokens)) Token，占 \(Format.percent(ofTokens))").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: roomy ? 29 : 18.5)
        .background(alignment: .leading) {
            GeometryReader { g in RoundedRectangle(cornerRadius: 5).fill(Theme.heat[1].opacity(0.42)).frame(width: max(3, g.size.width * min(1, prices ? ofCost : ofTokens))) }
        }
        .help("\(p.id)：\(p.help)\n\(Format.text(p.tokens)) Token，占 \(Format.percent(ofTokens))" + (prices ? "\n按 API 价 \(Format.money(p.cost))，占 \(Format.percent(ofCost))" : ""))
        .accessibilityElement(children: .combine)
    }
}
