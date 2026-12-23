import SwiftUI
import UsageCore

/// The statistics window. Everything is in view at once: lists show as many rows as there is room for and sum up the
/// rest, so nothing hides behind a tab or below the edge.
struct StatsView: View {
    @Bindable var model: AppModel
    @State private var low = false

    var body: some View {
        VStack(spacing: 0) {
            Toolbar(model: model).frame(height: 46)
            // In a low window the landscape gives way first.
            RangeScene(model: model).frame(height: low ? 154 : 184)
            GeometryReader { g in
                let right = min(540, g.size.width * 0.365)
                VStack(spacing: 11) {
                    Distribution(model: model).frame(height: 70).surface(lift: false).enters(1)
                    FindingsRow(model: model).frame(height: 70)
                    if model.page == .log {
                        RequestLog(model: model).transition(.opacity)
                    } else {
                        HStack(alignment: .top, spacing: 12) {
                            VStack(spacing: 12) {
                                YearCalendar(model: model).padding(.horizontal, 14).padding(.vertical, 9).surface(lift: false).enters(3)
                                HStack(spacing: 12) {
                                    ProjectBoard(model: model).surface(lift: false).enters(5)
                                    ModelBoard(model: model).frame(width: (g.size.width - right) * 0.4).surface(lift: false).enters(6)
                                }
                            }
                            VStack(spacing: 12) {
                                JourneyCard(journey: model.journey, streak: model.today.longestStreak).surface(lift: false).enters(4)
                                HStack(spacing: 12) {
                                    RhythmCard(model: model).surface(lift: false).enters(7)
                                    CostCard(model: model).frame(width: right * 0.41).surface(lift: false).enters(8)
                                }
                            }
                            .frame(width: right)
                        }
                    }
                    SourcesLine(model: model).frame(height: 16).enters(9)
                }
                .padding(.horizontal, 16)
                .padding(.top, 11)
                .padding(.bottom, 9)
            }
        }
        .frame(minWidth: 1180, minHeight: 840)
        .onGeometryChange(for: Bool.self) { $0.size.height < 862 } action: { low = $0 }
        .background(Theme.page)
        .showsLooks()
        .ignoresSafeArea(edges: .top)
    }
}

/// A heading with room for a remark or a control at its end.
struct Heading<End: View>: View {
    let text: String
    var count: Int?
    @ViewBuilder var end: End

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(text).font(Theme.title(14))
            if let count { Text(count.formatted()).font(Theme.numeral(13)).foregroundStyle(.secondary) }
            Spacer(minLength: 0)
            end.font(.caption).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .frame(height: 20)
        .animation(.snappy, value: count)
    }
}

/// The chosen days as peaks. Each stands as high as its total; pointing at one tells its figures and clicking goes there.
struct RangeScene: View {
    @Bindable var model: AppModel
    /// Another hour than the present one, for pictures.
    var hour: Double?
    @State private var live = false
    @State private var grown = false
    @State private var hovered: Int?
    @State private var burst: Burst?
    /// Where the pointer is, from -1 to 1; near things follow it more than far ones.
    @State private var lean = CGSize.zero
    @Environment(\.accessibilityReduceMotion) private var still
    /// `text` is the part of the sky the figures take; the peaks, lanterns and the sun stay below it.
    private static let water: CGFloat = 25, text: CGFloat = 81

    private var bars: [Bar] { model.report.bars }
    private var kinds: Bool { model.byKind && model.measure == .tokens }

    private func value(_ b: Bar) -> Double {
        model.measure == .cost ? b.cost.values.reduce(0, +) : Double(b.tokens.values.reduce(0, +))
    }
    private func show(_ v: Double) -> String { model.measure == .cost ? Format.money(v) : Format.text(Int64(v)) }

    /// Bottom to top. Always as many layers, so that one way of splitting can turn into the other.
    private func layers(_ b: Bar) -> [Double] {
        if kinds { return TokenKind.allCases.map { Double($0.value(b.kinds)) } + [0, 0] }
        return Client.stack.map { model.measure == .cost ? b.cost[$0] ?? 0 : Double(b.tokens[$0] ?? 0) }
    }
    private var colors: [Color] {
        kinds ? TokenKind.allCases.map(\.sky) + [.clear, .clear] : Client.stack.map(\.color)
    }
    private func parts(_ b: Bar) -> [(name: String, color: Color, value: Double)] {
        let names = kinds ? TokenKind.allCases.map(\.rawValue) : Client.stack.map(\.name)
        return zip(zip(names, colors), layers(b)).map { ($0.0, $0.1, $1) }.filter { $0.2 > 0 }
    }

    var body: some View {
        GeometryReader { g in
            let slot = g.size.width / CGFloat(max(1, bars.count)), height = min(76, g.size.height - Self.water - Self.text)
            TimelineView(.periodic(from: .now, by: 60)) { time in
                let sky = hour.map { Sky(hour: $0) } ?? Sky(time.date)
                ZStack(alignment: .topLeading) {
                    Backdrop(sky: sky, water: Self.water, moves: moves, live: live, lean: lean, climb: 0.1)
                    lanterns(g.size, slot, height).offset(x: lean.width * -7, y: lean.height * -4)
                    Ridges(terrain: terrain, colors: colors, height: height, water: Self.water, sky: sky,
                           focus: hovered.map { Double($0) / Double(bars.count)...Double($0 + 1) / Double(bars.count) })
                    ticks(g.size, slot)
                    if moves { BurstField(last: burst) }
                    VStack(spacing: 0) {
                        headline.frame(height: 50)
                        facts.frame(height: 22)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 5)
                    if let h = hovered, bars.indices.contains(h) { tip(h, g.size, slot) }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                var over: Int?
                if case .active(let p) = phase {
                    if !bars.isEmpty, p.y > g.size.height - Self.water - height * 0.9 { over = min(bars.count - 1, max(0, Int(p.x / slot))) }
                    withAnimation(.spring(response: 0.7, dampingFraction: 0.85)) { lean = CGSize(width: p.x / g.size.width * 2 - 1, height: p.y / g.size.height * 2 - 1) }
                } else {
                    withAnimation(.spring(response: 1, dampingFraction: 0.8)) { lean = .zero }
                }
                if over != hovered {
                    if over != nil { Touch.tick() }
                    withAnimation(.easeOut(duration: 0.14)) { hovered = over }
                }
            }
            .onTapGesture { p in
                Touch.tap()
                if let h = hovered, bars.indices.contains(h), let d = bars[h].days, d != model.from...model.to {
                    burst = Burst(id: (burst?.id ?? 0) + 1, at: p, kind: .sparks)
                    model.choose(from: d.lowerBound, to: d.upperBound)
                } else {
                    // The open sky answers with a lantern of its own; it counts for nothing.
                    burst = Burst(id: (burst?.id ?? 0) + 1, at: p, kind: .lantern)
                }
            }
        }
        .animation(still ? nil : .spring(response: 0.75, dampingFraction: 0.82), value: terrain)
        .clipped()
        .background(OnScreen { seen, _ in live = seen })
        .onAppear { grown = true }
        .onChange(of: bars.count) { hovered = nil }
    }

    private var terrain: Terrain {
        guard grown || !model.celebrates else { return Terrain(v: [Double](repeating: 0, count: Client.stack.count * Terrain.samples)) }
        return Terrain(bars.map(layers), layers: Client.stack.count)
    }

    // MARK: Text

    private var headline: some View {
        let r = model.report, cost = model.measure == .cost, n = Format.parts(r.amount.tokens.total)
        return HStack(alignment: .firstTextBaseline, spacing: 5) {
            Rolling(text: cost ? Format.money(r.amount.cost) : n.value, font: Theme.numeral(48, .bold), tracking: -1.4)
            if !cost { Text(n.unit.isEmpty ? "Token" : n.unit).font(Theme.title(19)) }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.25), radius: 5, y: 1)
        .lineLimit(1)
        .fixedSize()
        .animation(still ? nil : .snappy, value: r.amount.tokens.total)
        .animation(still ? nil : .snappy, value: cost)
    }

    /// The other figures of the chosen days, in one line under the main one.
    private var facts: some View {
        let r = model.report, a = r.amount, t = a.tokens
        return HStack(spacing: 14) {
            fact("请求", a.requests.formatted(), "向模型发出并得到回应的次数")
            fact("会话", r.sessions.formatted(), "有过请求的对话，子代理算在发起它的对话里，自动任务每跑一次算一个")
            fact("活跃时长", Format.duration(r.activeMinutes), "有请求发生的 5 分钟时段加起来")
            fact("输出", Format.text(t.output), "模型写出的内容，其中思考 \(Format.text(t.reasoning))"
                + (r.incomplete > 0 ? "。有 \(r.incomplete.formatted()) 次请求客户端没存下完整的输出数，实际会更多" : ""))
            fact("项目", r.projects.filter { $0.sessions > 0 }.count.formatted(), "有用量的项目，补录不算")
            if r.backfilled.requests > 0 {
                fact("含补录", Format.text(r.backfilled.tokens.total), "会话文件已删除或没有直接读取的用量，取自 cc-switch 的每日账本。只知道日期、模型和数量，所以不计入会话、活跃时长和时段分布")
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.3), radius: 4, y: 1)
        .lineLimit(1)
    }

    private func fact(_ name: String, _ value: String, _ help: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(name).font(.caption).opacity(0.8)
            Text(value).font(Theme.numeral(16, .semibold))
        }
        .contentShape(Rectangle())
        .help(help)
        .accessibilityElement(children: .combine)
    }

    private func tip(_ i: Int, _ size: CGSize, _ slot: CGFloat) -> some View {
        let b = bars[i], center = (CGFloat(i) + 0.5) * slot
        // Beside the peak, on whichever side has room.
        let aside: CGFloat = min(slot, 60) / 2 + 103
        let x: CGFloat = center > size.width / 2 ? center - aside : center + aside
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(b.title)
                Spacer(minLength: 14)
                Text(show(value(b))).fontWeight(.bold)
            }
            ForEach(parts(b).reversed(), id: \.name) { p in
                HStack(spacing: 5) {
                    if let c = Client.stack.first(where: { !kinds && $0.name == p.name }) { ClientMark(client: c, size: 12, onSky: true) } else { Circle().fill(p.color).frame(width: 7, height: 7) }
                    Text(p.name)
                    Spacer(minLength: 14)
                    Text(show(p.value))
                }
                .foregroundStyle(.white.opacity(0.9))
            }
        }
        .font(.caption)
        .monospacedDigit()
        .lineLimit(1)
        .foregroundStyle(.white)
        .padding(10)
        .frame(width: 190)
        .background(Color(red: 0.05, green: 0.07, blue: 0.2).opacity(0.88), in: .rect(cornerRadius: 10))
        .position(x: x, y: size.height - Self.water - 66)
        .allowsHitTesting(false)
    }

    private func ticks(_ size: CGSize, _ slot: CGFloat) -> some View {
        ForEach(bars.filter { $0.tick != nil }) { b in
            Text(b.tick!).font(.caption.weight(hovered == b.id ? .bold : .medium)).foregroundStyle(.white.opacity(0.9)).fixedSize()
                .position(x: min(size.width - 22, max(22, slot * (CGFloat(b.id) + 0.5))), y: size.height - Self.water / 2)
        }
        .accessibilityHidden(true)
    }

    /// Over single days there is room for each day's lanterns.
    private func lanterns(_ size: CGSize, _ slot: CGFloat, _ height: CGFloat) -> some View {
        let peak = max(1, bars.map(value).max() ?? 1)
        let shown = bars.count <= 10 && bars.first?.days != nil && model.measure == .tokens
        var all: [Afloat] = []
        for b in shown ? bars : [] {
            let top = size.height - Self.water - height * value(b) / peak
            for i in 0..<min(12, Int(value(b) / Double(Milestone.lantern))) {
                let side = i % 2 == 0 ? -1.0 : 1, row = Double(i / 2), id = b.id * 13 + i
                let x: Double = (Double(b.id) + 0.5) * Double(slot) + side * (20 + row * 13)
                let y: Double = max(Double(Self.text) + 7, Double(top) - 9 + row * 11 - scatter(id, 60) * 16)
                all.append(Afloat(id: id, place: CGPoint(x: x, y: y), size: 14 - row * 0.8))
            }
        }
        return Group {
            if moves {
                LanternField(lanterns: all, live: live)
            } else {
                Sketch { ctx, _ in for a in all { Lantern.draw(ctx, at: a.place, size: a.size) } }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var moves: Bool { !still && model.celebrates }
}

/// A year of days that doubles as the range picker.
struct YearCalendar: View {
    let model: AppModel
    @State private var hovered: Date?
    @State private var anchor: Date?
    @State private var dragged: Date?
    private let weeks = 53
    private let gap: CGFloat = 2.5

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
        let tens = Dictionary(model.journey.summits.filter { $0.id % 10 == 0 }.map { ($0.day, $0.id) }, uniquingKeysWith: max)

        return GeometryReader { g in
            let step = g.size.width / CGFloat(weeks), cell = step - gap, top: CGFloat = 18
            let date: (CGPoint) -> Date = { p in
                let i = min(weeks - 1, max(0, Int(p.x / step))) * 7 + min(6, max(0, Int((p.y - top) / step)))
                return days[i] <= today ? days[i] : today
            }
            VStack(alignment: .leading, spacing: 4) {
                Sketch { ctx, _ in
                    var month = cal.component(.month, from: days[0])
                    for w in 1..<weeks {
                        let m = cal.component(.month, from: days[w * 7])
                        if m != month {
                            ctx.draw("\(m) 月", color: .secondary, at: CGPoint(x: CGFloat(w) * step, y: 6))
                        }
                        month = m
                    }
                    var frame = Path()
                    for (i, d) in days.enumerated() where d <= today {
                        let r = CGRect(x: CGFloat(i / 7) * step, y: top + CGFloat(i % 7) * step, width: cell, height: cell)
                        let shape = Path(roundedRect: r, cornerRadius: 3.5)
                        if let v = value(d), v > 0 {
                            ctx.fill(shape, with: .color(Theme.heat[cuts.filter { v >= $0 }.count]))
                        } else {
                            ctx.fill(shape, with: .color(Theme.track))
                        }
                        if tens[d] != nil {
                            Lantern.draw(ctx, at: CGPoint(x: r.midX, y: r.midY), size: cell * 0.95, glow: 0.5)
                        }
                        // The chosen days get one outline: an edge wherever the neighbour is not chosen.
                        func chosen(_ j: Int) -> Bool { days.indices.contains(j) && days[j] >= lo && days[j] <= hi }
                        if chosen(i) {
                            let o = r.insetBy(dx: -gap / 2, dy: -gap / 2)
                            for (edge, a, b) in [(!chosen(i - 7), CGPoint(x: o.minX, y: o.minY), CGPoint(x: o.minX, y: o.maxY)),
                                                 (!chosen(i + 7), CGPoint(x: o.maxX, y: o.minY), CGPoint(x: o.maxX, y: o.maxY)),
                                                 (i % 7 == 0 || !chosen(i - 1), CGPoint(x: o.minX, y: o.minY), CGPoint(x: o.maxX, y: o.minY)),
                                                 (i % 7 == 6 || !chosen(i + 1), CGPoint(x: o.minX, y: o.maxY), CGPoint(x: o.maxX, y: o.maxY))] where edge {
                                frame.move(to: a)
                                frame.addLine(to: b)
                            }
                        }
                    }
                    var halo = ctx
                    halo.addShadow(color: Theme.gold.opacity(0.8), radius: 4)
                    halo.stroke(frame, with: Theme.gold, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    if let h = hovered, let i = days.firstIndex(of: h) {
                        // The day under the pointer stands out from the rest.
                        let r = CGRect(x: CGFloat(i / 7) * step, y: top + CGFloat(i % 7) * step, width: cell, height: cell).insetBy(dx: -3, dy: -3)
                        let v = value(h) ?? 0
                        var up = ctx
                        up.addShadow(color: .black.opacity(0.3), radius: 4, y: 2)
                        up.fill(Path(roundedRect: r, cornerRadius: 5), with: .color(v > 0 ? Theme.heat[cuts.filter { v >= $0 }.count] : Theme.card))
                        ctx.stroke(Path(roundedRect: r, cornerRadius: 5), with: .white.opacity(0.9), lineWidth: 1.5)
                    }
                }
                .frame(height: top + step * 7 + 2)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    var over: Date?
                    if case .active(let p) = phase, p.y >= top { over = date(p) }
                    if over != hovered {
                        hovered = over
                        if over != nil { Touch.tick() }
                    }
                }
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        anchor = anchor ?? date(g.startLocation)
                        if dragged != date(g.location) { Touch.tick() }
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
                            if let n = tens[h] { Text("累计破 \((n * 10).formatted()) 亿").fontWeight(.medium).foregroundStyle(Theme.gold) }
                        } else {
                            Text("没有记录")
                        }
                    } else {
                        Text("点一天，或拖选一段").foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !tens.isEmpty {
                        Sketch { ctx, s in Lantern.draw(ctx, at: CGPoint(x: s.width / 2, y: s.height / 2), size: 10, glow: 0.4) }.frame(width: 12, height: 12)
                        Text("累计每破 100 亿").foregroundStyle(.secondary).padding(.trailing, 8)
                    }
                    Text("少").foregroundStyle(.secondary)
                    ForEach(0..<4, id: \.self) { RoundedRectangle(cornerRadius: 2.5).fill(Theme.heat[$0]).frame(width: 10, height: 10) }
                    Text("多").foregroundStyle(.secondary)
                }
                .font(.caption)
                .monospacedDigit()
                .lineLimit(1)
                .frame(height: 16)
            }
        }
        // Seven rows of squares as wide as the column makes them, plus month names and the caption.
        .aspectRatio(CGFloat(weeks) / 10.1, contentMode: .fit)
    }
}
