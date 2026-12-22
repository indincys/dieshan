import SwiftUI
import UsageCore

/// The statistics window. The calendar at the top chooses the days; everything below follows it.
struct StatsView: View {
    @Bindable var model: AppModel
    @State var tab = Tab.projects

    enum Tab: String, CaseIterable, Identifiable {
        case projects = "项目", models = "模型", rhythm = "节奏", tools = "工具", data = "数据来源"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            YearCalendar(model: model).padding(.top, 14).layoutPriority(1)
            Divider().padding(.vertical, 16)
            headline
            Figures(report: model.report, hasPrices: model.hasPrices).padding(.top, 14)
            Timeline(report: model.report, measure: model.measure).padding(.top, 18)
            ClientLegend(model: model).padding(.top, 10)
            Picker("明细", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(.top, 20)
            .padding(.bottom, 10)
            Group {
                switch tab {
                case .projects: ProjectTable(model: model)
                case .models: ModelTable(rows: model.report.models)
                case .rhythm: RhythmView(report: model.report)
                case .tools: ToolList(report: model.report)
                case .data: DataView(model: model)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 160, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
        .frame(minWidth: 1040, minHeight: 800)
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Picker("时间范围", selection: Binding(get: { model.preset }, set: { if let p = $0 { model.choose(p) } })) {
                ForEach(Preset.allCases) { Text($0.rawValue).tag(Preset?.some($0)) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Text("在日历上点一天，或拖选一段").font(.callout).foregroundStyle(.secondary)
            Spacer()
            Picker("按什么看", selection: $model.measure) {
                ForEach(Measure.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(!model.hasPrices)
        }
    }

    private var headline: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(Format.range(model.from, model.to)).font(.title2.weight(.semibold))
            if let p = model.project {
                chip(model.everyProject.projects.first { $0.id == p }?.name ?? "项目") { model.project = nil }
            }
            if let c = model.client { chip(c.name) { model.client = nil } }
            Spacer()
            if model.report.backfilled.requests > 0 {
                Text("含补录 \(Format.text(model.report.backfilled.tokens.total))").font(.callout).foregroundStyle(.secondary)
                    .help("会话文件已删除或没有直接读取的用量，取自 cc-switch 的每日账本。只知道日期、模型和数量，所以不计入会话、活跃时长和时段分布")
            }
        }
    }

    private func chip(_ text: String, clear: @escaping () -> Void) -> some View {
        Button(action: clear) {
            HStack(spacing: 4) {
                Text(text).lineLimit(1)
                Image(systemName: "xmark").imageScale(.small)
            }
        }
        .controlSize(.small)
        .help("取消筛选")
    }
}

/// A year of days that doubles as the range picker.
struct YearCalendar: View {
    let model: AppModel
    @State private var hovered: Date?
    @State private var anchor: Date?
    @State private var dragged: Date?
    private let weeks = 53
    private let gap: CGFloat = 3

    var body: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let first = cal.date(byAdding: .weekOfYear, value: 1 - weeks, to: cal.dateInterval(of: .weekOfYear, for: today)!.start)!
        let days = (0..<weeks * 7).map { cal.date(byAdding: .day, value: $0, to: first)! }
        let totals = model.stats?.days ?? [:]
        let cost = model.measure == .cost
        func value(_ d: Date) -> Double? { totals[d].map { cost ? $0.cost : Double($0.tokens) } }
        let sorted = days.compactMap(value).filter { $0 > 0 }.sorted()
        let cuts = sorted.isEmpty ? [] : [1, 2, 3].map { sorted[min(sorted.count - 1, sorted.count * $0 / 4)] }
        let lo = anchor.map { min($0, dragged ?? $0) } ?? model.from, hi = anchor.map { max($0, dragged ?? $0) } ?? model.to

        return GeometryReader { g in
            let step = g.size.width / CGFloat(weeks)
            let cell = step - gap
            let top: CGFloat = 18
            let date: (CGPoint) -> Date = { p in
                let i = min(weeks - 1, max(0, Int(p.x / step))) * 7 + min(6, max(0, Int((p.y - top) / step)))
                return days[i] <= today ? days[i] : today
            }
            VStack(alignment: .leading, spacing: 0) {
                Canvas { ctx, _ in
                    var month = cal.component(.month, from: days[0])
                    for w in 1..<weeks {
                        let m = cal.component(.month, from: days[w * 7])
                        if m != month {
                            ctx.draw(Text("\(m) 月").font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: CGFloat(w) * step, y: 6), anchor: .leading)
                        }
                        month = m
                    }
                    for (i, d) in days.enumerated() where d <= today {
                        let r = CGRect(x: CGFloat(i / 7) * step, y: top + CGFloat(i % 7) * step, width: cell, height: cell)
                        let shape = Path(roundedRect: r, cornerRadius: 3)
                        let chosen = d >= lo && d <= hi
                        if let v = value(d), v > 0 {
                            ctx.fill(shape, with: .color(Theme.heat[cuts.filter { v >= $0 }.count].opacity(chosen ? 1 : 0.4)))
                        } else {
                            ctx.fill(shape, with: .color(.primary.opacity(chosen ? 0.12 : 0.05)))
                        }
                        if d == hovered {
                            ctx.stroke(Path(roundedRect: r.insetBy(dx: -1, dy: -1), cornerRadius: 4), with: .color(.primary.opacity(0.8)), lineWidth: 1.5)
                        }
                    }
                }
                .frame(height: top + step * 7)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let p) = phase, p.y >= top { hovered = date(p) } else { hovered = nil }
                }
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        anchor = anchor ?? date(g.startLocation)
                        dragged = date(g.location)
                        hovered = dragged
                    }
                    .onEnded { _ in
                        if let a = anchor { model.choose(from: a, to: dragged ?? a) }
                        anchor = nil
                        dragged = nil
                    })
                .accessibilityElement()
                .accessibilityLabel("近一年每日用量，共 \(sorted.count) 天有记录")
                HStack(spacing: 6) {
                    if let h = hovered {
                        Text(Format.dayAndWeekday(h)).foregroundStyle(.secondary)
                        if let t = totals[h] {
                            Text(Format.text(t.tokens) + " Token").fontWeight(.medium)
                            if model.hasPrices { Text("约 " + Format.money(t.cost)).foregroundStyle(.secondary) }
                            if t.backfilled > 0 { Text("补录 \(Format.text(t.backfilled))").foregroundStyle(.secondary) }
                        } else {
                            Text("没有记录")
                        }
                    }
                    Spacer()
                    Text("少").foregroundStyle(.secondary)
                    ForEach(0..<4, id: \.self) { RoundedRectangle(cornerRadius: 2).fill(Theme.heat[$0]).frame(width: 10, height: 10) }
                    Text("多").foregroundStyle(.secondary)
                }
                .font(.caption)
                .monospacedDigit()
                .frame(height: 18)
            }
        }
        // Seven rows of squares as wide as the window makes them, plus month names and the caption.
        .aspectRatio(CGFloat(weeks) / 8.95, contentMode: .fit)
    }
}

struct Figures: View {
    let report: Report
    let hasPrices: Bool

    var body: some View {
        let r = report, t = r.amount.tokens
        HStack(alignment: .top, spacing: 0) {
            figure("Token", Format.text(t.total), "输出 + 新输入 + 缓存写入 + 缓存读取")
            figure("按 API 价", hasPrices ? Format.money(r.amount.cost) : "—",
                   "假如这些请求按 API 公开价付费要花多少，不是你的实际花费" + (r.amount.unpriced > 0 ? "。有 \(r.amount.unpriced.formatted()) 次请求的模型查不到价格，没有计入" : ""))
            figure("缓存省下", hasPrices ? Format.money(r.amount.saved) : "—", "同样的内容全部按新输入计价，会多花这么多")
            figure("缓存命中", Format.percent(t.hitRate), "发给模型的内容里，从缓存读取的占比")
            figure("输出", Format.text(t.output), "模型写出的内容，其中思考 \(Format.text(t.reasoning))"
                + (r.incomplete > 0 ? "。有 \(r.incomplete.formatted()) 次请求客户端没存下完整的输出数，实际会更多" : ""))
            figure("活跃时长", Format.duration(r.activeMinutes), "有请求发生的 5 分钟时段加起来")
            figure("会话", r.sessions.formatted(), "有过请求的对话，子代理算在发起它的对话里，自动任务每跑一次算一个")
            figure("请求", r.amount.requests.formatted(), "向模型发出并得到回应的次数")
            figure("工具调用", r.toolCalls.formatted(), "模型调用工具的次数，例如读文件、运行命令")
        }
    }

    private func figure(_ name: String, _ value: String, _ help: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.callout).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7).contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .help(help)
        .accessibilityElement(children: .combine)
    }
}

struct Timeline: View {
    let report: Report
    let measure: Measure
    @State private var hovered: Int?
    @State private var byKind = false
    private let height: CGFloat = 130

    private func value(_ b: Bar) -> Double {
        measure == .cost ? b.cost.values.reduce(0, +) : Double(b.tokens.values.reduce(0, +))
    }

    private func show(_ v: Double) -> String { measure == .cost ? Format.money(v) : Format.text(Int64(v)) }

    /// Bottom to top.
    private func parts(_ b: Bar) -> [(name: String, color: Color, value: Double)] {
        if byKind, measure == .tokens {
            return TokenKind.allCases.map { ($0.rawValue, $0.ink, Double($0.value(b.kinds))) }.filter { $0.2 > 0 }
        }
        return Client.stack.compactMap { c in
            let v = measure == .cost ? b.cost[c] ?? 0 : Double(b.tokens[c] ?? 0)
            return v > 0 ? (c.name, c.color, v) : nil
        }
    }

    var body: some View {
        let bars = report.bars, top = bars.map(value).max() ?? 0
        VStack(alignment: .leading, spacing: 6) {
            caption(top)
            GeometryReader { g in
                let slot = g.size.width / CGFloat(max(1, bars.count))
                let w = min(24, max(3, slot - max(2, slot * 0.28)))
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(bars) { b in
                        column(b, top)
                            .frame(width: w)
                            .frame(width: slot, height: height, alignment: .bottom)
                            .opacity(hovered == nil || hovered == b.id ? 1 : 0.4)
                            .accessibilityElement()
                            .accessibilityLabel(b.title)
                            .accessibilityValue(show(value(b)))
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let p) = phase, !bars.isEmpty { hovered = min(bars.count - 1, max(0, Int(p.x / slot))) } else { hovered = nil }
                }
            }
            .frame(height: height)
            Rectangle().fill(Theme.hairline).frame(height: 1)
            ticks
        }
        .onChange(of: report.bars.count) { hovered = nil }
    }

    /// Doubles as the tooltip, so nothing floats over the bars.
    private func caption(_ top: Double) -> some View {
        HStack(spacing: 12) {
            if let h = hovered, report.bars.indices.contains(h) {
                let b = report.bars[h]
                Text(b.title).foregroundStyle(.secondary)
                Text(show(value(b))).fontWeight(.medium)
                ForEach(parts(b), id: \.name) { p in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(p.color).frame(width: 7, height: 7)
                        Text("\(p.name) \(show(p.value))").foregroundStyle(.secondary)
                    }
                }
            } else {
                Text(report.barUnit + (measure == .cost ? "金额" : "用量")).fontWeight(.medium)
                if top > 0 { Text("最高 " + show(top)).foregroundStyle(.secondary) }
                if byKind, measure == .tokens {
                    ForEach(TokenKind.allCases) { k in
                        HStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 2).fill(k.ink).frame(width: 7, height: 7)
                            Text("\(k.rawValue) \(Format.text(k.value(report.amount.tokens)))").foregroundStyle(.secondary)
                        }
                        .help(k.help)
                    }
                }
            }
            Spacer(minLength: 0)
            if measure == .tokens {
                Picker("怎样分层", selection: $byKind) {
                    Text("按客户端").tag(false)
                    Text("按类型").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
        }
        .font(.callout)
        .monospacedDigit()
        .lineLimit(1)
        .frame(height: 22)
    }

    private func column(_ b: Bar, _ top: Double) -> some View {
        let shown = parts(b), total = value(b)
        let h = total > 0 && top > 0 ? max(2, height * total / top) : 0
        let gaps = h > 14 ? CGFloat(max(0, shown.count - 1)) : 0
        return VStack(spacing: gaps > 0 ? 1 : 0) {
            ForEach(shown.reversed(), id: \.name) { p in
                Rectangle().fill(p.color).frame(height: (h - gaps) * p.value / max(total, .leastNonzeroMagnitude))
            }
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: min(4, h / 2), topTrailingRadius: min(4, h / 2)))
    }

    private var ticks: some View {
        GeometryReader { g in
            let bars = report.bars, slot = g.size.width / CGFloat(max(1, bars.count))
            ForEach(bars.filter { $0.tick != nil }) { b in
                let x = slot * (CGFloat(b.id) + 0.5)
                Text(b.tick!).fixedSize().position(x: min(g.size.width - 16, max(16, x)), y: 7)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}

/// Legend, figures and filter in one.
struct ClientLegend: View {
    let model: AppModel

    var body: some View {
        let r = model.report
        let shown = Client.stack.filter { r.clients[$0] != nil || model.client == $0 }
        HStack(spacing: 6) {
            ForEach(shown) { c in
                let a = r.clients[c] ?? Amount()
                Button {
                    model.client = model.client == c ? nil : c
                } label: {
                    HStack(spacing: 6) {
                        Circle().fill(c.color).frame(width: 8, height: 8)
                        Text(c.name)
                        Text(model.measure == .cost ? Format.money(a.cost) : Format.text(a.tokens.total)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(model.client == c ? Color.primary.opacity(0.1) : .clear, in: .capsule)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(model.client == c ? "取消筛选" : "只看 \(c.name)，占 \(Format.share(a.tokens.total, r.amount.tokens.total))")
                .accessibilityAddTraits(model.client == c ? .isSelected : [])
            }
        }
        .font(.callout)
        .lineLimit(1)
        .padding(.leading, -9)
    }
}
