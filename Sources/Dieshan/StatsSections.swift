import SwiftUI
import UsageCore

private struct Empty: View {
    var text = "这段时间没有记录"
    var body: some View { Text(text).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
}

extension Row {
    /// The client that did most of it decides the colour.
    var main: Client { clients.max { ($0.value, $1.key.rawValue) < ($1.value, $0.key.rawValue) }?.key ?? .claude }
    var ink: Color { main.color }
}

/// How the last row of a list accounts for everything that did not fit.
private struct Others: View {
    let count: Int
    let what: String
    let total: String
    var help = ""

    var body: some View {
        HStack {
            Text("其他 \(count) \(what)")
            Text(total).monospacedDigit().fontWeight(.medium)
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .help(help)
    }
}

// MARK: Findings

/// The five figures that matter most, each compared with the days before where there are any.
struct FindingsRow: View {
    let model: AppModel
    @State private var opened: Int?

    var body: some View {
        let f = model.findings, r = model.report
        let days = (Calendar.current.dateComponents([.day], from: model.covered.from, to: model.covered.to).day ?? 0) + 1
        let today = model.covered.to == Calendar.current.startOfDay(for: Date())
        let span = days == 1 ? (today ? "昨天同一时刻" : "前一天") : "前 \(days) 天" + (today ? "同一时刻" : "")
        let t = r.amount.tokens, daily = Int64(max(1, r.activeDays))
        HStack(spacing: 12) {
            tile(0, "sum", "Token 总数", Format.text(t.total), f.before.flatMap { $0 > 0 ? "\(Self.signed(Double(f.total - $0) / Double($0)))，\(span) \(Format.text($0))" : nil } ?? "\(r.activeDays) 天有用量，平均每天 \(Format.text(t.total / daily))",
                 "精确数字 \(t.total.formatted())\n输出 + 新输入 + 缓存写入 + 缓存读取" + (f.before != nil && today ? "\n今天还没过完，所以只和那几天的同一时刻比" : ""), look: f.movers.count > 1 ? AnyView(movers(f, span)) : nil)
            tile(1, "bolt", "缓存命中 Token", Format.text(t.cacheRead), t.total == 0 ? "没有记录" : model.hasPrices ? "省下 \(Format.money(r.amount.saved))" : "占全部 Token 的 \(Format.share(t.cacheRead, t.total))",
                 "从缓存里重复读取、不用重新计算的内容" + (model.hasPrices ? "\n同样的内容全部按新输入计价，会多花 \(Format.money(r.amount.saved))" : ""),
                 look: t.cacheRead == 0 ? nil : AnyView(Look(title: "缓存命中来自哪些模型", detail: "占比是占全部命中的 Token") {
                     VStack(spacing: 0) {
                         ForEach(r.models.filter { $0.amount.tokens.cacheRead > 0 }.sorted { $0.amount.tokens.cacheRead > $1.amount.tokens.cacheRead }.prefix(8)) { m in
                             PartLine(name: ModelName.shown(m.id, among: r.models), detail: "命中率 " + Format.percent(m.amount.tokens.hitRate), ink: m.ink, model: m,
                                      share: Double(m.amount.tokens.cacheRead) / Double(t.cacheRead), value: Format.text(m.amount.tokens.cacheRead), cost: model.hasPrices ? "省 " + Format.money(m.amount.saved) : nil)
                         }
                     }
                 }))
            tile(2, "target", "缓存命中率", Format.percent(t.hitRate), t.prompt == 0 ? "没有记录" : zip2(t.hitRate, f.beforeHitRate).map { "那时 " + Format.percent($1) + "，" + Self.points($0 - $1) } ?? "没命中的有 \(Format.text(t.prompt - t.cacheRead))",
                 "发给模型的内容里，从缓存读取的占比。越高越省" + (f.beforeHitRate == nil ? "" : "\n“那时”是\(span)"), look: t.prompt == t.cacheRead ? nil : AnyView(missed(r)))
            tile(3, "dollarsign", "换算 API 价格", model.hasPrices ? Format.money(r.amount.cost) : "—",
                 !model.hasPrices ? "没有价格表" : f.beforeCost.flatMap { $0 > 0 ? "\(Self.signed((f.cost - $0) / $0))，\(span) \(Format.money($0))" : nil } ?? "平均每天 \(Format.money(r.amount.cost / Double(daily)))",
                 "假如这些请求按 API 公开价付费要花多少，不是实际账单" + (r.amount.unpriced > 0 ? "\n有 \(r.amount.unpriced.formatted()) 次请求的模型查不到价格，没有计入" : ""),
                 look: model.hasPrices && r.amount.cost > 0 ? AnyView(prices(f, r)) : nil)
            if let s = f.large.first {
                tile(4, "bubble.left.and.text.bubble.right", "用量最高的会话", Format.text(s.total), s.title ?? Format.day(s.start) + " 开始，没有标题",
                     "\(s.title ?? "没有标题")\n\(s.client.name)，\(s.project)，\(s.requests.formatted()) 次请求" + (model.hasPrices ? "，按 API 价 \(Format.money(s.cost))" : ""),
                     look: AnyView(Look(title: "用量最高的会话", detail: "占比是占所选范围的全部 Token") {
                         VStack(spacing: 0) { ForEach(f.large) { SessionLine(use: $0, whole: Double(max(1, t.total)), hasPrices: model.hasPrices, project: true) } }
                     }))
            } else {
                tile(4, "bubble.left.and.text.bubble.right", "用量最高的会话", "—", "没有记录", "")
            }
        }
    }

    private func zip2(_ a: Double?, _ b: Double?) -> (Double, Double)? { a.flatMap { a in b.map { (a, $0) } } }
    private static func points(_ x: Double) -> String { (x >= 0 ? "+" : "−") + (abs(x) * 100).formatted(.number.precision(.fractionLength(1)).locale(Format.zh)) + " 个百分点" }

    /// The conversations that cost the most, then the months.
    private func prices(_ f: Findings, _ r: Report) -> some View {
        Look(title: "换算 API 价格", detail: "按 API 公开价折算，不是实际账单") {
            VStack(alignment: .leading, spacing: 0) {
                caption("最贵的会话，占比是占所选范围")
                ForEach(f.dear.prefix(5)) { SessionLine(use: $0, whole: r.amount.cost, hasPrices: true, byCost: true, project: true) }
                if model.project == nil, model.client == nil {
                    let was = f.lastMonth?.cost ?? 0
                    caption("每个月" + (f.month.map { was > 0 ? "，本月比上月同期 \(Self.signed(($0.cost - was) / was))" : "" } ?? "")).padding(.top, 5)
                    MonthList(days: model.stats?.days ?? [:])
                }
            }
        }
    }

    /// Where what the cache did not hold came from.
    private func missed(_ r: Report) -> some View {
        func miss(_ p: Row) -> Int64 { p.amount.tokens.prompt - p.amount.tokens.cacheRead }
        let all = Double(max(1, r.amount.tokens.prompt - r.amount.tokens.cacheRead))
        return Look(title: "没命中的内容来自哪些项目", detail: "没命中的要按新输入或缓存写入计价。占比是占全部没命中的 Token") {
            VStack(spacing: 0) {
                ForEach(r.projects.filter { miss($0) > 0 }.sorted { miss($0) > miss($1) }.prefix(8)) { p in
                    PartLine(name: p.name, detail: "命中率 " + Format.percent(p.amount.tokens.hitRate), share: Double(miss(p)) / all, value: Format.text(miss(p)))
                }
            }
        }
    }

    private func caption(_ s: String) -> some View { Text(s).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 7).frame(height: 19) }

    private func movers(_ f: Findings, _ span: String) -> some View {
        Look(title: "变化最大的项目", detail: "和\(span)相比，增减最多的 \(f.movers.count) 个") { MoverList(movers: f.movers) }
    }

    private static func signed(_ x: Double) -> String { (x >= 0 ? "+" : "−") + Format.change(abs(x)) }

    private func tile(_ i: Int, _ icon: String, _ name: String, _ value: String, _ detail: String, _ help: String, look: AnyView? = nil) -> some View {
        Button { if look != nil { withAnimation(.easeOut(duration: 0.14)) { opened = i } } } label: { Finding(icon: icon, name: name, value: value, detail: detail, opens: look != nil) }
            .buttonStyle(Press())
            .looks(Binding(get: { opened == i && look != nil }, set: { if !$0 { opened = nil } })) { look }
            .help(help)
            .enters(i)
            .accessibilityElement(children: .combine)
    }
}

private struct Finding: View {
    let icon: String
    let name: String
    let value: String
    let detail: String
    let opens: Bool
    @State private var over = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.gold)
                // Not a symbol effect: those bring in the graphics card's renderer, at 260 MB.
                .scaleEffect(over ? 1.16 : 1)
                .animation(.spring(response: 0.28, dampingFraction: 0.4), value: over)
                .frame(width: 32, height: 32)
                .background(Theme.gold.opacity(over ? 0.24 : 0.13), in: .circle)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.caption).foregroundStyle(.secondary)
                Text(value).font(Theme.numeral(22, .bold)).minimumScaleFactor(0.7).truncationMode(.middle)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if opens { Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.tertiary).offset(x: over ? 2 : 0) }
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .surface(13)
        .onHover { over = $0 }
        .animation(.snappy, value: value)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: over)
    }
}

// MARK: Projects

/// The project that used the most, large, then the ones after it as far as there is room.
struct ProjectBoard: View {
    let model: AppModel
    @State private var order = Order.total
    /// The project whose conversations are showing.
    @State private var opened: String?
    @Environment(\.lively) private var lively

    enum Order: String, CaseIterable, Identifiable {
        case total = "Token", cost = "按 API 价", time = "活跃时长", output = "输出", hit = "缓存命中", sessions = "会话", last = "最近使用"
        var id: String { rawValue }
        func key(_ r: Row) -> Double {
            switch self {
            case .total: Double(r.total)
            case .cost: r.cost
            case .time: Double(r.activeMinutes)
            case .output: Double(r.output)
            case .hit: r.hitRate
            case .sessions: Double(r.sessions)
            case .last: r.last.timeIntervalSince1970
            }
        }
        /// The figure in the middle column is always the one the list is sorted by.
        func show(_ r: Row) -> String {
            switch self {
            case .total, .cost, .time: r.activeMinutes > 0 ? Format.duration(r.activeMinutes) : "—"
            case .output: "输出 " + Format.text(r.output)
            case .hit: "命中 " + Format.percent(r.amount.tokens.hitRate)
            case .sessions: "\(r.sessions.formatted()) 个会话"
            case .last: Format.day(r.last)
            }
        }
    }

    var body: some View {
        let rows = model.everyProject.projects.sorted { (order.key($0), $1.id) > (order.key($1), $0.id) }
        VStack(alignment: .leading, spacing: 6) {
            Heading(text: "项目", count: rows.count) {
                Picker("排序", selection: $order) { ForEach(Order.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.menu).controlSize(.mini).fixedSize()
            }
            if rows.isEmpty {
                Empty()
            } else {
                GeometryReader { g in
                    // An open project takes its room from the last ones in the list, never from itself.
                    let open = rows.first { $0.id == opened }, inside = open.map { CGFloat(min(5, $0.top.count) + 1) * PartLine.height + 6 } ?? 0
                    let lead: CGFloat = open == nil ? 62 : open?.id == rows[0].id ? 50 : 36, left = g.size.height - lead - 4 - inside, room = max(1, Int(left / (open == nil ? 27 : 23))), line = min(34, left / CGFloat(room))
                    let fit = rows.count - 1 <= room ? rows.count - 1 : room - 1
                    let shown = Self.first(fit + 1, of: rows, with: opened), rest = rows.filter { r in !shown.contains { $0.id == r.id } }
                    VStack(spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { i, r in
                            Button { toggle(r) } label: {
                                ProjectLine(open: opened == r.id, row: r, middle: order.show(r), hasPrices: model.hasPrices, large: i == 0 && (open == nil || open?.id == r.id), room: i == 0 ? lead : line,
                                            chosen: model.project == r.id, faded: model.project != nil && model.project != r.id)
                            }
                            .buttonStyle(Press())
                            .frame(height: i == 0 ? lead : line)
                            .padding(.bottom, i == 0 ? 4 : 0)
                            .help(help(r))
                            .accessibilityAddTraits(model.project == r.id ? .isSelected : [])
                            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 12)), removal: .opacity))
                            if opened == r.id { conversations(r).frame(height: inside, alignment: .top).transition(.opacity) }
                        }
                        if !rest.isEmpty {
                            Others(count: rest.count, what: "个项目",
                                   total: Format.text(rest.reduce(0) { $0 + $1.total }) + (model.hasPrices ? " · " + Format.money(rest.reduce(0) { $0 + $1.cost }) : ""),
                                   help: rest.prefix(30).map { "\($0.name) \(Format.text($0.total))" }.joined(separator: "\n"))
                                .padding(.horizontal, 10)
                                .frame(height: line)
                        }
                    }
                    .contentTransition(.identity)
                    .animation(lively ? .spring(response: 0.5, dampingFraction: 0.8) : nil, value: shown.map(\.id))
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .onChange(of: model.project, initial: true) { if let p = model.project { opened = p } }
    }

    /// The first rows, with the open one among them even if it comes later.
    private static func first(_ n: Int, of rows: [Row], with open: String?) -> [Row] {
        let head = rows.prefix(max(1, n))
        guard let open, !head.contains(where: { $0.id == open }), let r = rows.first(where: { $0.id == open }) else { return Array(head) }
        return head.dropLast(head.count > 1 ? 1 : 0) + [r]
    }

    private func toggle(_ r: Row) {
        model.hold()
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { opened = opened == r.id ? nil : r.id }
    }

    /// What most of a project's tokens went into.
    private func conversations(_ r: Row) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(r.top.prefix(5)) { SessionLine(use: $0, whole: Double(max(1, r.total)), hasPrices: model.hasPrices) }
            HStack(spacing: 10) {
                Button(model.project == r.id ? "看全部项目" : "整页只看这个项目") { pick(r) }.buttonStyle(.link)
                Spacer(minLength: 0)
                if r.sessions > 5 { Text("另有 \((r.sessions - 5).formatted()) 个会话，共 " + Format.text(r.total - r.top.prefix(5).reduce(0) { $0 + $1.total })).foregroundStyle(.secondary) }
                if r.top.isEmpty { Text("补录的用量没有会话信息").foregroundStyle(.secondary) }
            }
            .font(.caption)
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 7)
            .frame(height: PartLine.height)
        }
        .padding(.leading, 20)
        .padding(.trailing, 3)
    }

    private func pick(_ r: Row) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { model.project = model.project == r.id ? nil : r.id }
    }

    private func help(_ r: Row) -> String {
        [r.detail, "\(r.sessions.formatted()) 个会话，活跃 \(Format.duration(r.activeMinutes))，最近 \(Format.day(r.last))",
         "输出 \(Format.text(r.output))，缓存命中 \(Format.percent(r.amount.tokens.hitRate))",
         Client.stack.filter { (r.clients[$0] ?? 0) > 0 }.map { "\($0.name) \(Format.text(r.clients[$0]!))" }.joined(separator: "，"),
         "点一下看主要会话"].joined(separator: "\n")
    }
}

private struct ProjectLine: View {
    let open: Bool
    let row: Row
    let middle: String
    let hasPrices: Bool
    let large: Bool
    /// The height the row takes up. A small row's contents keep theirs, so that they move without being laid out again.
    let room: CGFloat
    static let height: CGFloat = 22
    let chosen: Bool
    let faded: Bool
    @State private var over = false

    var body: some View {
        Group {
            if large {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Fold(open: open)
                            ClientMark(client: row.main, size: 16)
                            Text(row.name).font(.system(size: 17, weight: .bold)).truncationMode(.middle)
                        }
                        Text("\(middle) · \(row.sessions.formatted()) 个会话 · 命中 \(Format.percent(row.amount.tokens.hitRate))").font(.caption).foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(Format.text(row.total)).font(Theme.numeral(21, .bold))
                        if hasPrices { Text(Format.money(row.cost)).font(.caption).foregroundStyle(.secondary) }
                    }
                    .layoutPriority(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .frame(maxHeight: .infinity)
                .background { Hills(row: row).opacity(over ? 0.5 : 0.28).padding(.top, 8) }
                .background(row.ink.opacity(over ? 0.14 : 0.08))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                HStack(spacing: 8) {
                    Fold(open: open)
                    ClientMark(client: row.main, size: 13)
                    Text(row.name).font(.callout.weight(.medium)).truncationMode(.middle).frame(minWidth: 60, maxWidth: 108, alignment: .leading).layoutPriority(1)
                    // The figures stand right beside the name; what room is left goes to the picture.
                    Text(Format.text(row.total)).font(Theme.numeral(13)).frame(width: 60, alignment: .trailing)
                    if hasPrices { Text(Format.money(row.cost)).font(.callout).foregroundStyle(.secondary).frame(width: 52, alignment: .trailing) }
                    Text(middle).font(.callout).foregroundStyle(.secondary).frame(width: 76, alignment: .trailing)
                    Hills(row: row).frame(height: 17).frame(minWidth: 26, maxWidth: .infinity).opacity(over ? 1 : 0.85)
                }
                .padding(.horizontal, 10)
                .frame(height: Self.height)
                .background(Color.primary.opacity(over ? 0.055 : 0), in: .rect(cornerRadius: 7))
                .padding(.vertical, max(0, (room - Self.height) / 2))
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .overlay {
            if chosen {
                RoundedRectangle(cornerRadius: large ? 10 : 7, style: .continuous).strokeBorder(Theme.gold, lineWidth: 1.8)
                    .shadow(color: Theme.gold.opacity(0.7), radius: 5)
                    .transition(.scale(scale: 1.06).combined(with: .opacity))
            }
        }
        .opacity(faded && !over ? 0.45 : 1)
        .contentShape(Rectangle())
        .onHover { over = $0 }
        .animation(.easeOut(duration: 0.16), value: over)
    }
}

/// One project's use over the chosen days. Each project is drawn to its own highest bar: the shape says when, the figure how much.
struct Hills: View {
    let row: Row
    @Environment(\.lively) private var lively

    var body: some View {
        Shape(terrain: Terrain(row.trend.map { [Double($0)] }, layers: 1), color: row.ink)
            .animation(lively ? .spring(response: 0.7, dampingFraction: 0.82) : nil, value: row.trend)
            .accessibilityHidden(true)
    }

    private struct Shape: View, Animatable {
        var terrain: Terrain
        let color: Color
        nonisolated var animatableData: Terrain {
            get { terrain }
            set { terrain = newValue }
        }
        var body: some View {
            Sketch { ctx, size in
                let n = Terrain.samples
                guard terrain.v.count >= n else { return }
                let points = (0..<n).map { CGPoint(x: size.width * CGFloat($0) / CGFloat(n - 1), y: size.height - 1 - (size.height - 3) * CGFloat(max(0, terrain.v[$0]))) }
                var area = Path()
                area.addLines([CGPoint(x: 0, y: size.height)] + points + [CGPoint(x: size.width, y: size.height)])
                ctx.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.7), color.opacity(0.12)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                var crest = Path()
                crest.addLines(points)
                ctx.stroke(crest, with: color, lineWidth: 1.4)
            }
        }
    }
}

// MARK: Models

/// How the whole divides among models: one strip, and the names under it.
struct ModelBoard: View {
    let model: AppModel
    private var report: Report { model.report }
    private var hasPrices: Bool { model.hasPrices }
    /// The model whose projects are showing.
    @State private var opened: String?
    @State private var hovered: String?
    @Environment(\.lively) private var lively

    var body: some View {
        let rows = report.models, total = max(1, report.amount.tokens.total)
        VStack(alignment: .leading, spacing: 7) {
            Heading(text: "模型", count: rows.count) { EmptyView() }
            if rows.isEmpty {
                Empty()
            } else {
                GeometryReader { g in
                    let inside = rows.contains { $0.id == opened } ? 5 * PartLine.height + 6 : 0, strip: CGFloat = 20
                    let left = g.size.height - strip - 7 - inside, room = max(2, Int(left / (inside > 0 ? 22 : 26))), line = min(34, left / CGFloat(room))
                    let head = rows.prefix(rows.count <= room ? rows.count : room - 1), out = head.contains { $0.id == opened } ? nil : rows.first { $0.id == opened }
                    let shown = out.map { head.dropLast() + [$0] } ?? Array(head), rest = rows.filter { r in !shown.contains { $0.id == r.id } }
                    VStack(spacing: 0) {
                        bar(shown, total, g.size.width).frame(height: strip).padding(.bottom, 7)
                        ForEach(Array(shown.enumerated()), id: \.element.id) { i, r in
                            Button { model.hold(); withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { opened = opened == r.id ? nil : r.id } } label: { entry(r, total, line, share: g.size.width > 290) }
                                .buttonStyle(Press())
                                .frame(height: line)
                                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 10)), removal: .opacity))
                            if opened == r.id {
                                SliceList(model: model, slice: .model(r.id), projects: 4, sessions: 0, paid: true)
                                    .padding(.leading, 14).frame(height: inside, alignment: .top).transition(.opacity)
                            }
                        }
                        if !rest.isEmpty {
                            Others(count: rest.count, what: "个模型",
                                   total: Format.text(rest.reduce(0) { $0 + $1.total }) + (hasPrices ? " · " + Format.money(rest.reduce(0) { $0 + $1.cost }) : ""),
                                   help: rest.map { "\($0.name) \(Format.text($0.total))" }.joined(separator: "\n"))
                                .padding(.horizontal, 7)
                                .frame(height: line)
                        }
                    }
                    .contentTransition(.identity)
                    .animation(lively ? .spring(response: 0.55, dampingFraction: 0.8) : nil, value: shown.map(\.total))
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func bar(_ rows: [Row], _ total: Int64, _ width: CGFloat) -> some View {
        HStack(spacing: 2) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                Rectangle().fill(tint(rows, i))
                    .frame(width: max(1, (width - CGFloat(rows.count) * 2) * CGFloat(r.total) / CGFloat(total)))
                    .opacity(hovered == nil || hovered == r.id ? 1 : 0.3)
                    .onHover { on in withAnimation(.easeOut(duration: 0.15)) { if on { hovered = r.id } else if hovered == r.id { hovered = nil } } }
            }
            Rectangle().fill(Theme.track)
        }
        .overlay { if lively { Sheen(every: 6, strength: 0.28).allowsHitTesting(false) } }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityHidden(true)
    }

    private func entry(_ r: Row, _ total: Int64, _ room: CGFloat, share: Bool) -> some View {
        let on = hovered == r.id
        return HStack(spacing: 7) {
            Fold(open: opened == r.id)
            ModelMark(id: r.id, client: r.main, size: 13).scaleEffect(on ? 1.15 : 1)
            Text(ModelName.shown(r.id, among: report.models)).font(.callout.weight(on ? .semibold : .medium)).truncationMode(.middle)
            Spacer(minLength: 4)
            // The tint behind the row says as much where there is no room.
            if share { Text(Format.percent(Double(r.total) / Double(total))).font(.caption).foregroundStyle(.secondary) }
            Text(Format.text(r.total)).font(Theme.numeral(13)).frame(width: 56, alignment: .trailing)
            if hasPrices { Text(r.price == nil ? "无价格" : Format.money(r.cost)).font(.caption).foregroundStyle(.secondary).frame(width: 42, alignment: .trailing) }
        }
        .lineLimit(1)
        .monospacedDigit()
        .padding(.horizontal, 7)
        .frame(height: ProjectLine.height)
        .background(alignment: .leading) {
            // As far as its share, so that the name and its figures read as one.
            GeometryReader { g in RoundedRectangle(cornerRadius: 6).fill(r.ink.opacity(on ? 0.26 : 0.14)).frame(width: max(3, g.size.width * Double(r.total) / Double(total))) }
        }
        .background(Color.primary.opacity(on ? 0.055 : 0.02), in: .rect(cornerRadius: 6))
        .padding(.vertical, max(0, (room - ProjectLine.height) / 2))
        .contentShape(Rectangle())
        .onHover { on in withAnimation(.easeOut(duration: 0.15)) { if on { hovered = r.id } else if hovered == r.id { hovered = nil } } }
        .help(help(r))
        .accessibilityElement(children: .combine)
    }

    /// Colour means the client; a client's models are lighter one after another.
    private func tint(_ rows: [Row], _ i: Int) -> Color {
        let before = rows[..<i].filter { $0.main == rows[i].main }.count
        return rows[i].ink.opacity([1, 0.68, 0.46, 0.32, 0.22][min(4, before)])
    }

    private func help(_ r: Row) -> String {
        var lines = ["\(r.name)，在 \(Client.stack.filter { r.clients[$0] != nil }.map(\.name).joined(separator: "、")) 里用", "\(r.requests.formatted()) 次请求，平均上下文 \(Format.text(r.amount.tokens.prompt / Int64(max(1, r.requests))))，缓存命中 \(Format.percent(r.amount.tokens.hitRate))"]
        guard let p = r.price else { return lines.joined(separator: "\n") }
        lines.append("每百万 Token 单价：新输入 \(Format.rate(p.rates[0].input))，缓存读取 \(Format.rate(p.rates[0].cacheRead))，输出 \(Format.rate(p.rates[0].output))，来源 \(p.source)")
        for x in p.rates.dropFirst() { lines.append("上下文超过 \(Format.text(x.over)) 时：\(Format.rate(x.input))，\(Format.rate(x.cacheRead))，\(Format.rate(x.output))") }
        return lines.joined(separator: "\n")
    }
}

// MARK: Rhythm

/// When the work happens: weekday by hour, each dot's area following its figure.
struct RhythmCard: View {
    let model: AppModel
    private var report: Report { model.report }
    private struct Hour { let day, hour: Int }
    /// The hour being looked into.
    @State private var opened: Hour?
    /// The fact below being looked into.
    @State private var looking: Int?
    @State private var hovered: (day: Int, hour: Int)?
    @Environment(\.lively) private var lively
    private static let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]

    var body: some View {
        let r = report, peak = Double(max(1, r.rhythm.flatMap { $0 }.max() ?? 0))
        VStack(alignment: .leading, spacing: 5) {
            Heading(text: "节奏") {
                if let c = hovered {
                    Text("\(Self.names[c.day]) \(c.hour):00–\(c.hour + 1):00  " + Format.text(r.rhythm[c.day][c.hour])).monospacedDigit().foregroundStyle(.primary)
                } else {
                    Text(headline)
                }
            }
            GeometryReader { g in
                let left: CGFloat = 30, w = (g.size.width - left) / 24, h = (g.size.height - 14) / 7
                Dots(values: Terrain(v: r.rhythm.flatMap { $0.map { Double($0) / peak } }), hovered: hovered.map { $0.day * 24 + $0.hour }, left: left, w: w, h: h)
                    .animation(lively ? .spring(response: 0.7, dampingFraction: 0.68) : nil, value: r.rhythm)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        var over: (day: Int, hour: Int)?
                        if case .active(let p) = phase, p.x > left, p.y < h * 7 { over = (min(6, max(0, Int(p.y / h))), min(23, max(0, Int((p.x - left) / w)))) }
                        if over?.day != hovered?.day || over?.hour != hovered?.hour { hovered = over }
                    }
                    .onTapGesture { p in
                        let c = (day: min(6, max(0, Int(p.y / h))), hour: min(23, max(0, Int((p.x - left) / w))))
                        guard p.x > left, p.y < h * 7, r.rhythm[c.day][c.hour] > 0 else { return }
                        Touch.tap()
                        withAnimation(.easeOut(duration: 0.14)) { opened = Hour(day: c.day, hour: c.hour) }
                    }
                    .looks(Binding(get: { opened != nil }, set: { if !$0 { opened = nil } })) {
                        let c = opened ?? Hour(day: 0, hour: 0)
                        Look(title: "\(Self.names[c.day]) \(c.hour):00–\(c.hour + 1):00", detail: "所选日子里，每个\(Self.names[c.day])这个钟头的用量加起来，共 " + Format.text(r.rhythm[c.day][c.hour])) {
                            SliceList(model: model, slice: .hour(weekday: c.day, hour: c.hour))
                        }
                    }
            }
            .accessibilityElement()
            .accessibilityLabel("一周里每个钟头的用量，" + headline)
            facts
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var facts: some View {
        let f = model.findings
        return HStack {
            if let s = f.stretch, s.minutes > 0 {
                fact(0, "最长不间断", Format.duration(s.minutes), Self.moment(s) + "\n有请求接连发生的最长一段，中间停顿不超过 15 分钟。同时跑着的任务和自动任务也算") {
                    Look(title: "最长不间断 " + Format.duration(s.minutes), detail: Self.moment(s) + "，这段时间里在做什么") {
                        SliceList(model: model, slice: .span(s.start, s.end))
                        Button("整页只看这一天") {
                            looking = nil
                            let d = Calendar.current.startOfDay(for: s.start)
                            model.choose(from: d, to: d)
                        }
                        .buttonStyle(.link).font(.caption).padding(.horizontal, 7)
                    }
                }
            }
            Spacer(minLength: 4)
            if let n = f.night, n > 0 {
                fact(1, "凌晨 0–6 点", Format.percent(n), "补录的用量只知道日期，不知道时刻，不算在内") {
                    Look(title: "凌晨 0–6 点", detail: "深夜的用量来自哪里，占比是占凌晨用量") { SliceList(model: model, slice: .night) }
                }
            }
        }
        .frame(height: 15)
    }

    private static func moment(_ s: Findings.Stretch) -> String {
        func t(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
        let over = Calendar.current.isDate(s.start, inSameDayAs: s.end)
        return "\(Format.day(s.start)) \(t(s.start)) 到\(over ? " " : Format.day(s.end) + " ")\(t(s.end))"
    }

    private struct Dots: View, Animatable {
        var values: Terrain
        let hovered: Int?
        let left, w, h: CGFloat
        nonisolated var animatableData: Terrain {
            get { values }
            set { values = newValue }
        }
        var body: some View {
            Sketch { ctx, _ in
                let most = min(w * 1.35, h) - 1.5
                for d in 0..<7 {
                    let y = (CGFloat(d) + 0.5) * h
                    ctx.draw(RhythmCard.names[d], color: hovered.map { $0 / 24 == d } == true ? .primary : .secondary, at: CGPoint(x: 0, y: y))
                    for x in 0..<24 where values.v.count > d * 24 + x {
                        let v = max(0, values.v[d * 24 + x]), on = hovered == d * 24 + x
                        let size = v > 0 ? max(2.2, most * sqrt(v)) : 1.6
                        let box = CGRect(x: left + (CGFloat(x) + 0.5) * w - size / 2, y: y - size / 2, width: size, height: size)
                        if on { ctx.fill(Path(ellipseIn: box.insetBy(dx: -4, dy: -4)), with: .color(Theme.gold.opacity(0.28))) }
                        ctx.fill(Path(ellipseIn: box), with: .color(on ? Theme.gold : v > 0 ? Theme.heat[2] : Color.primary.opacity(0.13)))
                    }
                }
                for x in stride(from: 0, to: 24, by: 6) {
                    ctx.draw("\(x) 点", color: .secondary, at: CGPoint(x: left + CGFloat(x) * w, y: h * 7 + 7))
                }
            }
        }
    }

    private func fact(_ i: Int, _ name: String, _ value: String, _ help: String, @ViewBuilder _ look: @escaping () -> some View) -> some View {
        Button { withAnimation(.easeOut(duration: 0.14)) { looking = i } } label: {
            HStack(spacing: 4) {
                Text(name).foregroundStyle(.secondary)
                Text(value).fontWeight(.semibold).monospacedDigit()
                Image(systemName: "chevron.right").font(.system(size: 7, weight: .bold)).foregroundStyle(.tertiary)
            }
            .font(.caption)
            .lineLimit(1)
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .looks(Binding(get: { looking == i }, set: { if !$0 { looking = nil } })) { look() }
        .help(help)
        .accessibilityElement(children: .combine)
    }

    private var headline: String {
        var best: (Int64, Int, Int) = (0, 0, 0)
        for d in 0..<7 { for h in 0..<24 where report.rhythm[d][h] > best.0 { best = (report.rhythm[d][h], d, h) } }
        return best.0 > 0 ? "\(Self.names[best.1]) \(best.2)–\(best.2 + 1) 点最忙" : ""
    }
}

// MARK: Milestones

/// The climb so far, with a lantern where each ten billion was reached, what comes next, and how long each billion took.
struct JourneyCard: View {
    let journey: Journey
    let streak: Int
    @State private var hovered: Date?
    @State private var billion: Int?
    @State private var drawn = 0.0
    @Environment(\.lively) private var lively

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { g in climb(g.size) }.frame(height: 146)
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 7) {
                    leg((journey.total / Milestone.summit + 1) * Milestone.summit, Milestone.summit)
                    leg((journey.total / (Milestone.summit * 10) + 1) * Milestone.summit * 10, Milestone.summit * 10)
                }
                tempo.frame(maxWidth: 190)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onAppear { withAnimation(.easeInOut(duration: 1.7).delay(0.45)) { drawn = 1 } }
    }

    private func leg(_ target: Int64, _ step: Int64) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text("到 \((target / Milestone.lantern).formatted()) 亿").fontWeight(.semibold)
                Spacer(minLength: 4)
                Text("还差 " + Format.text(target - journey.total) + (journey.days(to: target).map { " · 估算 \($0) 天" } ?? "")).foregroundStyle(.secondary)
            }
            .font(.caption)
            .monospacedDigit()
            .lineLimit(1)
            GlowBar(part: Double(journey.total - target + step) / Double(step), height: 6)
        }
        .help("还差多少是数出来的。天数是估算：按最近 7 个整天平均每天 \(Format.text(journey.pace)) 推算")
        .accessibilityElement(children: .combine)
    }

    /// Whole days between one billion and the next, for the latest ones.
    private var tempo: some View {
        let last = journey.summits.filter { $0.took != nil }.suffix(14), most = Double(max(1, last.compactMap(\.took).max() ?? 1))
        let at = last.first { $0.id == billion } ?? last.last
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(at.map { "第 \(($0.id * 10).formatted()) 亿" } ?? "每 10 亿").foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(at.map { $0.took! == 0 ? "当天又破" : "隔 \($0.took!) 天" } ?? "—").fontWeight(.semibold)
            }
            .font(.caption)
            .monospacedDigit()
            .lineLimit(1)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(last) { s in
                    let on = s.id == at?.id
                    UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3)
                        .fill(on ? AnyShapeStyle(Theme.gold) : AnyShapeStyle(Theme.heat[1]))
                        .frame(height: s.took! == 0 ? 2 : 34 * Double(s.took!) / most)
                        .frame(maxWidth: .infinity, maxHeight: 34, alignment: .bottom)
                        .contentShape(Rectangle())
                        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { if h { billion = s.id } else if billion == s.id { billion = nil } } }
                }
            }
            .frame(height: 34)
        }
        .help("每多 10 亿隔了几天，按日期算。柱子越矮越快")
        .accessibilityElement(children: .combine)
    }

    private func climb(_ size: CGSize) -> some View {
        let path = journey.path, first = path.first?.day ?? Date(), span = max(1, (path.last?.day ?? first).timeIntervalSince(first)), total = Double(max(1, journey.total))
        let base = size.height - 17, high = base - 30, left: CGFloat = 14, wide = size.width - 40
        func x(_ d: Date) -> CGFloat { left + wide * d.timeIntervalSince(first) / span }
        func y(_ n: Int64) -> CGFloat { base - high * Double(n) / total }
        let near = hovered.flatMap { h in path.last { $0.day <= h } }, big = journey.summits.filter { $0.id % 10 == 0 }
        return ZStack(alignment: .topLeading) {
            LinearGradient(gradient: Sky(hour: 20.5).gradient, startPoint: .top, endPoint: .bottom)
            Trail(progress: lively ? drawn : 1, line: path.count > 1 ? path.map { CGPoint(x: x($0.day), y: y($0.total)) } : [], base: base, high: high,
                  lamps: big.map { ("\(($0.id * 10).formatted()) 亿", CGPoint(x: x($0.day), y: y(Int64($0.id) * Milestone.summit))) }, months: months(path, x, size.width - 24))
            if lively, let last = path.last, path.count > 1 { Beacon().frame(width: 1, height: 1).position(x: x(last.day), y: y(last.total)).opacity(drawn >= 1 ? 1 : 0) }
            if let p = near {
                Rectangle().fill(.white.opacity(0.6)).frame(width: 1, height: base - y(p.total)).position(x: x(p.day), y: (base + y(p.total)) / 2)
                Circle().fill(.white).frame(width: 9, height: 9).shadow(color: Lantern.flame, radius: 6).position(x: x(p.day), y: y(p.total))
            }
            text(near).padding(.horizontal, 14).padding(.vertical, 10)
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if case .active(let p) = phase { hovered = first.addingTimeInterval(span * min(1, max(0, (p.x - left) / wide))) } else { hovered = nil }
        }
        .accessibilityElement()
        .accessibilityLabel("累计 \(Format.text(journey.total)) Token，" + big.map { "\(Format.day($0.day))破 \($0.id * 10) 亿" }.joined(separator: "，"))
    }

    private func text(_ near: Journey.Point?) -> some View {
        let n = Format.reached(near?.total ?? journey.total)
        return VStack(alignment: .leading, spacing: 1) {
            Text(near.map { "到 " + $0.day.formatted(.dateTime.year().month().day().locale(Format.zh)) } ?? "累计").font(.caption).opacity(0.9)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Rolling(text: n.value, font: Theme.numeral(34, .bold), tracking: -1)
                Text(n.unit).font(Theme.title(16))
            }
            if let s = near.flatMap({ p in journey.summits.last { $0.day == p.day } }) {
                Text("这天破了 \((s.id * 10).formatted()) 亿").font(.caption.weight(.semibold)).foregroundStyle(Lantern.flame)
            } else if near == nil {
                Text("\(journey.lanterns.formatted()) 盏灯 · \(journey.bigDays) 天单日破亿").font(.caption).opacity(0.9).help("单日每满 1 亿点一盏灯")
                Text((journey.best.map { "单日最高 \(Format.text($0.total))，\(Format.day($0.day)) · " } ?? "") + "最长连续 \(streak) 天").font(.caption).opacity(0.9)
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.3), radius: 4)
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
    }

    private func months(_ path: [Journey.Point], _ x: (Date) -> CGFloat, _ limit: CGFloat) -> [(String, CGFloat)] {
        var out: [(String, CGFloat)] = [], month = -1
        for p in path {
            let m = Calendar.current.component(.month, from: p.day)
            if m != month, x(p.day) < limit, x(p.day) - (out.last?.1 ?? -99) > 26 { out.append(("\(m) 月", x(p.day))) }
            month = m
        }
        return out
    }

    /// Draws itself from the first day to the last; each lantern lights as the line reaches it.
    private struct Trail: View, Animatable {
        var progress: Double
        let line: [CGPoint]
        let base, high: CGFloat
        let lamps: [(name: String, at: CGPoint)]
        let months: [(String, CGFloat)]
        nonisolated var animatableData: Double {
            get { progress }
            set { progress = newValue }
        }
        var body: some View {
            Sketch { ctx, size in
                for i in 0..<70 {
                    ctx.fill(Path(ellipseIn: CGRect(x: scatter(i) * size.width, y: scatter(i, 1) * base * 0.85, width: 1.3, height: 1.3)), with: .color(.white.opacity(0.2 + scatter(i, 2) * 0.5)))
                }
                for m in months { ctx.draw(m.0, color: .white.opacity(0.8), at: CGPoint(x: m.1, y: base + 9)) }
                guard line.count > 1 else { return }
                let edge = line[0].x + (line.last!.x - line[0].x) * progress
                var c = ctx
                c.clip(to: Path(CGRect(x: 0, y: 0, width: edge + (progress >= 1 ? 4 : 0), height: size.height)))
                var area = Path()
                area.addLines([CGPoint(x: line[0].x, y: base)] + line + [CGPoint(x: line.last!.x, y: base)])
                c.fill(area, with: .linearGradient(Gradient(colors: [Color(red: 0.5, green: 0.55, blue: 0.96).opacity(0.8), Color(red: 0.16, green: 0.18, blue: 0.45).opacity(0.6)]),
                                                   startPoint: CGPoint(x: 0, y: base - high), endPoint: CGPoint(x: 0, y: base)))
                var crest = Path()
                crest.addLines(line)
                var glow = c
                glow.addShadow(color: Lantern.flame.opacity(0.9), radius: 5)
                glow.stroke(crest, with: .white.opacity(0.92), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                var last = CGFloat.infinity
                for l in lamps.reversed() {
                    // Pops a little past its size as it lights.
                    let k = min(1, max(0, (edge - l.at.x) / 26)), size = 14 * (k + sin(k * .pi) * 0.5)
                    if k > 0 { Lantern.draw(ctx, at: CGPoint(x: l.at.x, y: l.at.y - 10), size: max(1, size), glow: 1 + sin(k * .pi)) }
                    // Names only where they do not run into the next one.
                    if last - l.at.x > 50, k >= 1 {
                        ctx.draw(l.name, weight: .semibold, color: .white, at: CGPoint(x: l.at.x - 10, y: l.at.y - 14), anchor: 1)
                    }
                    if last - l.at.x > 50 { last = l.at.x - 36 }
                }
            }
        }
    }
}

// MARK: Sources

/// Where the figures come from and what is known to be missing, in one line; pointing at a part explains it.
struct SourcesLine: View {
    @Bindable var model: AppModel

    var body: some View {
        let rows = model.stats?.coverage() ?? []
        HStack(spacing: 14) {
            Text("数据来源").fontWeight(.semibold).foregroundStyle(.primary)
            ForEach(rows) { r in
                HStack(spacing: 4) {
                    ClientMark(client: r.id, size: 12)
                    Text(r.id.name + " " + (r.files > 0 ? "\(r.files.formatted()) 个文件" : "补录"))
                }
                .help(detail(r))
            }
            if let c = rows.first(where: { $0.incomplete > 0 }) {
                Text("\(c.incomplete.formatted()) 次请求输出偏低").underline(pattern: .dot)
                    .help("\(c.id.name) 有 \(c.incomplete.formatted()) 次请求只存下了回复的开头，多数是子代理。它们的输出数偏低，应用不做估算。")
            }
            Text("不含 Claude 项目").underline(pattern: .dot)
                .help("Claude 项目能在本地文件夹里干活，但请求是从云端发出的，用量没有记在这台 Mac 上。")
            Spacer(minLength: 0)
            Button(model.fetchingPrices ? "正在更新价格" : model.hasPrices ? "价格 \(Format.day(model.prices.fetched))更新" : "没有价格表") { model.refreshPrices(force: true) }
                .buttonStyle(.plain)
                .disabled(!model.pricesOnline || model.fetchingPrices)
                .help("价格取自 models.dev，历史用量也按这份价格折算。点一下现在更新" + (model.priceError.map { "。上次更新失败：\($0)" } ?? ""))
            Toggle("联网更新", isOn: $model.pricesOnline).toggleStyle(.switch).controlSize(.mini).fixedSize()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .lineLimit(1)
        .padding(.horizontal, 4)
    }

    private func detail(_ r: Coverage) -> String {
        var lines = ["\(r.id.name)：\(r.requests.formatted()) 次请求，\(Format.text(r.total)) Token"]
        if let a = r.first, let b = r.last { lines.append("会话文件覆盖 \(Format.day(a)) 到 \(Format.day(b))") }
        if r.backfilledTotal > 0 { lines.append("另有补录 \(Format.text(r.backfilledTotal))：会话文件已删除或没有直接读取，取自 cc-switch 的每日账本，没有项目和时段") }
        return lines.joined(separator: "\n")
    }
}
