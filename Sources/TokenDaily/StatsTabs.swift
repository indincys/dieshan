import SwiftUI
import UsageCore

struct ProjectTable: View {
    let model: AppModel
    @State private var order = [KeyPathComparator(\Row.total, order: .reverse)]

    var body: some View {
        let rows = model.everyProject.projects.sorted(using: order)
        Table(rows, selection: Binding(get: { model.project }, set: { model.project = $0 }), sortOrder: $order) {
            TableColumn("项目", value: \.name) { r in
                Text(r.name).lineLimit(1).truncationMode(.middle).help(r.detail)
            }
            .width(min: 140, ideal: 180)
            TableColumn("构成") { r in ClientMix(clients: r.clients).frame(height: 6) }.width(70)
            TableColumn("Token", value: \.total) { r in number(Format.text(r.total)) }.width(min: 70, ideal: 84)
            TableColumn("按 API 价", value: \.cost) { r in number(model.hasPrices ? Format.money(r.cost) : "—") }.width(min: 70, ideal: 84)
            TableColumn("输出", value: \.output) { r in number(Format.text(r.output)) }.width(min: 64, ideal: 78)
            TableColumn("缓存命中", value: \.hitRate) { r in number(Format.percent(r.amount.tokens.hitRate)) }.width(min: 60, ideal: 70)
            TableColumn("活跃时长", value: \.activeMinutes) { r in number(r.activeMinutes > 0 ? Format.duration(r.activeMinutes) : "—") }.width(min: 76, ideal: 90)
            TableColumn("会话", value: \.sessions) { r in number(r.sessions > 0 ? r.sessions.formatted() : "—") }.width(min: 44, ideal: 54)
            TableColumn("最近使用", value: \.last) { r in number(Format.day(r.last)) }.width(min: 70, ideal: 80)
        }
        .overlay { if rows.isEmpty { Text("这段时间没有记录").foregroundStyle(.secondary) } }
    }
}

private func number(_ s: String) -> some View {
    Text(s).monospacedDigit().lineLimit(1).frame(maxWidth: .infinity, alignment: .trailing)
}

struct ModelTable: View {
    let rows: [Row]
    @State private var order = [KeyPathComparator(\Row.total, order: .reverse)]

    var body: some View {
        Table(rows.sorted(using: order), sortOrder: $order) {
            TableColumn("模型", value: \.name) { r in Text(r.name).lineLimit(1).truncationMode(.middle) }.width(min: 140, ideal: 170)
            TableColumn("构成") { r in ClientMix(clients: r.clients).frame(height: 6) }.width(70)
            TableColumn("Token", value: \.total) { r in number(Format.text(r.total)) }.width(min: 70, ideal: 84)
            TableColumn("按 API 价", value: \.cost) { r in number(r.price == nil ? "无价格" : Format.money(r.cost)) }.width(min: 70, ideal: 84)
            TableColumn("请求", value: \.requests) { r in number(r.requests.formatted()) }.width(min: 60, ideal: 70)
            TableColumn("平均上下文") { r in number(Format.text(r.amount.tokens.prompt / Int64(max(1, r.requests)))) }.width(min: 76, ideal: 84)
            TableColumn("缓存命中", value: \.hitRate) { r in number(Format.percent(r.amount.tokens.hitRate)) }.width(min: 60, ideal: 70)
            TableColumn("每百万 Token 单价") { r in
                if let p = r.price {
                    number("\(Format.rate(p.rates[0].input)) / \(Format.rate(p.rates[0].cacheRead)) / \(Format.rate(p.rates[0].output))")
                        .help(help(p))
                } else {
                    number("—")
                }
            }
            .width(min: 130, ideal: 150)
        }
        .overlay { if rows.isEmpty { Text("这段时间没有记录").foregroundStyle(.secondary) } }
    }

    private func help(_ p: Price) -> String {
        var lines = ["新输入 / 缓存读取 / 输出，来源 \(p.source)"]
        for r in p.rates.dropFirst() {
            lines.append("上下文超过 \(Format.text(r.over)) 时：\(Format.rate(r.input)) / \(Format.rate(r.cacheRead)) / \(Format.rate(r.output))")
        }
        return lines.joined(separator: "\n")
    }
}

/// When the work happens: weekday by hour.
struct RhythmView: View {
    let report: Report
    @State private var hovered: (day: Int, hour: Int)?
    private static let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]

    var body: some View {
        let r = report
        let flat = r.rhythm.flatMap { $0 }.filter { $0 > 0 }.sorted()
        let cuts = flat.isEmpty ? [] : [1, 2, 3].map { flat[min(flat.count - 1, flat.count * $0 / 4)] }
        HStack(alignment: .top, spacing: 36) {
            VStack(alignment: .leading, spacing: 4) {
                Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                    ForEach(0..<7, id: \.self) { d in
                        GridRow {
                            Text(Self.names[d]).font(.caption).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
                            ForEach(0..<24, id: \.self) { h in
                                let v = r.rhythm[d][h]
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(v > 0 ? Theme.heat[cuts.filter { v >= $0 }.count] : Theme.track)
                                    .frame(maxWidth: .infinity, minHeight: 20, maxHeight: 26)
                                    .onHover { hovered = $0 ? (d, h) : nil }
                                    .accessibilityLabel("\(Self.names[d]) \(h) 时")
                                    .accessibilityValue(Format.text(v))
                            }
                        }
                    }
                    GridRow {
                        Color.clear.frame(width: 34, height: 1)
                        ForEach(0..<24, id: \.self) { h in
                            Text(h % 3 == 0 ? "\(h)" : "").font(.caption2).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                        }
                    }
                }
                Group {
                    if let c = hovered {
                        Text("\(Self.names[c.day]) \(c.hour):00–\(c.hour + 1):00，\(Format.text(r.rhythm[c.day][c.hour])) Token")
                    } else {
                        HStack(spacing: 5) {
                            Text("少")
                            ForEach(0..<4, id: \.self) { RoundedRectangle(cornerRadius: 2).fill(Theme.heat[$0]).frame(width: 10, height: 10) }
                            Text("多")
                        }
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: 700)
            VStack(alignment: .leading, spacing: 12) {
                fact("最忙的时段", busiest)
                fact("有用量的日子", "\(r.activeDays) 天")
                fact("平均每个活跃日", r.activeDays > 0 ? Format.duration(r.activeMinutes / r.activeDays) : "—")
                fact("子代理承担", Format.share(r.subagent, r.amount.tokens.total - r.backfilled.tokens.total))
                fact("最长的一次上下文", Format.text(r.longestPrompt))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var busiest: String {
        var best: (Int64, Int, Int) = (0, 0, 0)
        for d in 0..<7 { for h in 0..<24 where report.rhythm[d][h] > best.0 { best = (report.rhythm[d][h], d, h) } }
        return best.0 > 0 ? "\(Self.names[best.1]) \(best.2)–\(best.2 + 1) 时" : "—"
    }

    private func fact(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.semibold))
        }
        .accessibilityElement(children: .combine)
    }
}

struct ToolList: View {
    let report: Report

    var body: some View {
        let tools = report.tools, top = tools.first?.count ?? 1
        List(tools, id: \.name) { t in
            HStack(spacing: 12) {
                Text(t.name).lineLimit(1).truncationMode(.middle).frame(width: 240, alignment: .leading)
                GeometryReader { g in
                    Capsule().fill(Color.primary.opacity(0.32)).frame(width: max(3, g.size.width * CGFloat(t.count) / CGFloat(top)), height: 5)
                        .frame(maxHeight: .infinity)
                }
                Text(t.count.formatted()).monospacedDigit().foregroundStyle(.secondary).frame(width: 90, alignment: .trailing)
            }
            .listRowSeparator(.hidden)
            .accessibilityElement(children: .combine)
        }
        .overlay { if tools.isEmpty { Text("这段时间没有工具调用记录").foregroundStyle(.secondary) } }
    }
}

/// Where the figures come from and what is known to be missing.
struct DataView: View {
    @Bindable var model: AppModel

    var body: some View {
        let rows = model.stats?.coverage() ?? []
        HStack(alignment: .top, spacing: 28) {
            Table(rows) {
                TableColumn("客户端") { r in
                    HStack(spacing: 6) {
                        Circle().fill(r.id.color).frame(width: 8, height: 8)
                        Text(r.id.name)
                    }
                }
                .width(min: 100, ideal: 120)
                TableColumn("会话文件") { r in number(r.files > 0 ? r.files.formatted() : "—") }.width(min: 56, ideal: 64)
                TableColumn("请求") { r in number(r.requests.formatted()) }.width(min: 60, ideal: 70)
                TableColumn("Token") { r in number(Format.text(r.total)) }.width(min: 64, ideal: 74)
                TableColumn("补录") { r in number(r.backfilledTotal > 0 ? Format.text(r.backfilledTotal) : "—") }.width(min: 60, ideal: 70)
                TableColumn("文件覆盖") { r in
                    if let a = r.first, let b = r.last { number(Format.day(a) + "–" + Format.day(b)) } else { number("—") }
                }
                .width(min: 130, ideal: 140)
            }
            VStack(alignment: .leading, spacing: 12) {
                note("补录", "有些 Claude Code 和 Codex 会话文件已经删除，WorkBuddy 没有直接读取。这些用量取自 cc-switch 的每日账本，没有项目和时段。")
                if let c = rows.first(where: { $0.incomplete > 0 }) {
                    note("输出偏低", "\(c.id.name) 有 \(c.incomplete.formatted()) 次请求只存下了回复的开头，多数是子代理。它们的输出数偏低，应用不做估算。")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("模型价格").font(.callout.weight(.semibold))
                    Text(priceText).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Toggle("联网更新", isOn: $model.pricesOnline).toggleStyle(.switch).controlSize(.mini)
                        Button("现在更新") { model.refreshPrices(force: true) }.controlSize(.small).disabled(!model.pricesOnline || model.fetchingPrices)
                    }
                    .padding(.top, 2)
                }
            }
            .frame(width: 290, alignment: .leading)
        }
    }

    private var priceText: String {
        if model.fetchingPrices { return "正在从 models.dev 更新" }
        let when = model.hasPrices ? "\(model.prices.fetched.formatted(date: .abbreviated, time: .shortened)) 取自 models.dev，历史用量也按这份价格折算。" : "还没有价格表。"
        return model.priceError.map { when + "上次更新失败：\($0)" } ?? when
    }

    private func note(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout.weight(.semibold))
            Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
