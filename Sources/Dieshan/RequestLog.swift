import SwiftUI
import UsageCore

/// Single requests as they come in, the latest on top. Follows the days, client and project chosen above it.
struct RequestLog: View {
    @Bindable var model: AppModel
    @State private var rows: [RequestRow] = []
    @State private var total = 0
    /// Everything that was asked for has been read.
    @State private var ended = false
    @State private var loading = false
    /// What came in while the list was scrolled down; it waits so that nothing moves under the eyes.
    @State private var waiting: [RequestRow] = []
    @State private var atTop = true
    @State private var fresh: Set<Int64> = []
    /// The one whose details show; the latest while none is picked.
    @State private var picked: RequestRow?
    /// Counts the times the list was sent back to its top.
    @State private var rise = 0
    @State private var shown: RequestFilter?
    private static let page = 120

    private struct Key: Equatable { let filter: RequestFilter, version: Int }

    var body: some View {
        GeometryReader { g in
            let side = min(400, max(272, g.size.width * 0.23)), columns = Columns(width: g.size.width - side - 12 - 24, today: model.covered.from == model.covered.to)
            HStack(spacing: 12) {
                VStack(spacing: 0) {
                    header.padding(.horizontal, 12).padding(.top, 9).padding(.bottom, 5)
                    columns.titles.padding(.horizontal, 12)
                    if rows.isEmpty, shown != nil {
                        Text("这段时间没有请求记录").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        list(columns)
                    }
                }
                .frame(maxWidth: .infinity)
                .surface(lift: false)
                Group {
                    if let row = picked ?? rows.first { RequestDetails(model: model, row: row, latest: picked == nil) } else { Color.clear }
                }
                .frame(width: side)
                .frame(maxHeight: .infinity, alignment: .top)
                .surface(lift: false)
            }
        }
        .task(id: Key(filter: model.requestFilter, version: model.recordsVersion)) { await refresh() }
    }

    // MARK: Heading

    private var header: some View {
        HStack(spacing: 8) {
            Text("请求日志").font(Theme.title(14))
            Text(total.formatted()).font(Theme.numeral(13)).foregroundStyle(.secondary)
            if model.covered.to == Calendar.current.startOfDay(for: Date()) {
                HStack(spacing: 4) { Pulse(); Text("实时") }.font(.caption).foregroundStyle(.secondary)
                    .help("这台 Mac 上的请求完成后几秒内出现在最上面。\nClaude 项目能在本地文件夹里干活，但请求是从云端发出的，用量没有记在这台 Mac 上，所以不在日志和总量里。")
            }
            if model.report.backfilled.requests > 0, model.logSession == nil, model.logModel == nil {
                Text("补录的 \(Format.text(model.report.backfilled.tokens.total)) 没有逐条记录").font(.caption).foregroundStyle(.secondary)
                    .help("会话文件已删除，只剩 cc-switch 的每日账本，看不到单次请求")
            }
            if let s = model.logSession { chip(s.title) { model.logSession = nil } }
            ModelChoice(models: model.report.models, choice: $model.logModel)
            if outside {
                Button { withAnimation(.easeOut(duration: 0.18)) { model.unfilter() } } label: {
                    HStack(spacing: 4) { Pulse(); Text("筛选外有新请求，看全部") }.font(.caption.weight(.medium)).foregroundStyle(Theme.accent)
                        .padding(.horizontal, 8).frame(height: 20).background(Theme.accent.opacity(0.12), in: .capsule).contentShape(Capsule())
                }
                .buttonStyle(Press())
                .fixedSize()
                .help("现在只看：\(narrowed)")
            } else {
                Text("≈ 是估算，— 是没有记录").font(.caption).foregroundStyle(.secondary)
                    .help("Claude Code、Antigravity、dsh 和 opencode 记下了请求的起止时间。Codex 没记开始时间，从模型上一次收到内容算起，所以标 ≈。\n首字只有 Antigravity 和 dsh 每次都记；Codex 每轮只记第一次；Claude Code 不记。\n耗时从这个版本开始保存，更早的只补读了最近 7 天改动过的会话。")
            }
        }
        .lineLimit(1)
        .frame(height: 22)
    }

    /// The latest request of all is one that a filter set elsewhere leaves out; which model is picked shows right here.
    private var outside: Bool {
        guard let r = model.recent.first, model.covered.to == Calendar.current.startOfDay(for: Date()) else { return false }
        let f = model.requestFilter
        return f.client.map { $0 != r.client } ?? false || f.project.map { $0 != r.project } ?? false || f.session.map { $0 != r.session } ?? false
    }

    private var narrowed: String {
        [model.project.map { p in model.everyProject.projects.first { $0.id == p }?.name ?? p }, model.client?.name, model.logSession?.title].compactMap { $0 }.joined(separator: "、")
    }

    private func chip(_ text: String, clear: @escaping () -> Void) -> some View {
        Button(action: clear) {
            HStack(spacing: 4) {
                Text(text).truncationMode(.middle).frame(maxWidth: 240)
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
            }
            .fixedSize()
            .font(.caption)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(Theme.gold.opacity(0.16), in: .capsule)
            .contentShape(Capsule())
        }
        .buttonStyle(Press())
        .help("取消筛选")
    }

    // MARK: List

    private func list(_ columns: Columns) -> some View {
        RequestTable(rows: rows, picked: picked?.id ?? rows.first?.id, fresh: fresh, subject: shown, rise: rise, today: columns.today,
                     pick: { id in picked = picked?.id == id ? nil : rows.first { $0.id == id } },
                     atTop: { atTop = $0; if $0 { admit() } },
                     nearEnd: { Task { await more() } })
            // The scroll bar keeps to the margin on the right.
            .padding(.leading, 12)
            .overlay(alignment: .top) {
                if !waiting.isEmpty {
                    Button {
                        admit()
                        rise += 1
                    } label: {
                        Label("\(waiting.count) 条新请求", systemImage: "arrow.up").font(.caption.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 12).frame(height: 24).background(Theme.accent, in: .capsule)
                    }
                    .buttonStyle(Press())
                    .padding(.top, 8)
                    .transition(.opacity)
                }
            }
    }

    // MARK: Reading

    /// Another choice starts over; new records only add to what is there.
    private func refresh() async {
        let f = model.requestFilter, first = await model.requests(f, limit: Self.page), n = await model.requestCount(f)
        guard !Task.isCancelled else { return }
        total = n
        guard f == shown else {
            (rows, waiting, fresh, picked, shown, ended) = (first, [], [], nil, f, first.count < Self.page)
            atTop = true
            return
        }
        // Rows that are there already may have grown: a reply is saved part by part.
        let latest = Dictionary(first.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), have = Set(rows.map(\.id))
        for i in rows.indices { if let r = latest[rows[i].id], r != rows[i] { rows[i] = r } }
        if let p = picked, let r = latest[p.id] { picked = r }
        waiting = first.filter { !have.contains($0.id) }
        if atTop { admit() }
    }

    private func admit() {
        guard !waiting.isEmpty else { return }
        let new = waiting
        waiting = []
        fresh = Set(new.map(\.id))
        rows = (new + rows).sorted { ($0.time, $0.id) > ($1.time, $1.id) }
        // Left open all day the list would only grow; what is cut off is read again when scrolled to.
        if rows.count > 600 {
            rows = Array(rows.prefix(300))
            ended = false
        }
    }

    private func more() async {
        guard !loading, !ended, let last = rows.last, let f = shown else { return }
        loading = true
        let next = await model.requests(f, after: last, limit: Self.page)
        loading = false
        guard f == shown, last.id == rows.last?.id else { return }
        let have = Set(rows.map(\.id))
        rows += next.filter { !have.contains($0.id) }
        ended = next.count < Self.page
    }
}

/// The models used most, side by side, as many as there is room for; the rest are in a menu at the end.
private struct ModelChoice: View {
    let models: [Row]
    @Binding var choice: String?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Array(stride(from: min(8, models.count), through: 1, by: -1)), id: \.self) { row($0) }
            Color.clear.frame(width: 0, height: 20)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 8)
    }

    private func row(_ n: Int) -> some View {
        // The one picked from the menu takes the last place.
        let head = Array(models.prefix(n)), out = head.contains { $0.id == choice } ? nil : models.first { $0.id == choice }
        let shown = out.map { head.dropLast() + [$0] } ?? head, rest = models.filter { m in !shown.contains { $0.id == m.id } }
        return HStack(spacing: 5) {
            pill(on: choice == nil, "看全部模型", { choice = nil }) { Text("全部模型") }
            ForEach(shown) { m in
                let on = choice == m.id
                pill(on: on, "\(ModelName.shown(m.id, among: models))，\(Format.text(m.total)) Token\n" + (on ? "再点一下看全部" : "点一下只看它"), { choice = on ? nil : m.id }) {
                    HStack(spacing: 4) {
                        ModelMark(id: m.id, client: m.clients.max { $0.value < $1.value }?.key ?? .claude, size: 12)
                        Text(ModelName.shown(m.id, among: models))
                    }
                }
            }
            if !rest.isEmpty {
                Menu("其他 \(rest.count) 个") {
                    ForEach(rest) { m in Button(ModelName.shown(m.id, among: models)) { choice = m.id } }
                }
                .menuStyle(.button).buttonStyle(.plain).font(.caption).foregroundStyle(.secondary).fixedSize()
            }
        }
        .fixedSize()
    }

    private func pill(on: Bool, _ help: String, _ act: @escaping () -> Void, @ViewBuilder _ face: () -> some View) -> some View {
        Button { withAnimation(.easeOut(duration: 0.18)) { act() } } label: {
            face().font(.caption.weight(on ? .semibold : .medium)).foregroundStyle(on ? .white : .primary.opacity(0.8))
                .padding(.horizontal, 9).frame(height: 20)
                .background(on ? Theme.accent : Color.primary.opacity(0.07), in: .capsule)
                .contentShape(Capsule())
        }
        .buttonStyle(Press())
        .help(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Which columns there is room for, and how wide they are: just wide enough, so that a line can be read across.
struct Columns {
    struct Column {
        let name: String
        let width: CGFloat
        let help: String
        var spare = false
        let value: (RequestRow) -> String
    }
    let width: CGFloat
    let today: Bool
    static let gap: CGFloat = 10, model: CGFloat = 106
    var wide: Bool { width > 960 }
    var time: CGFloat { today ? 56 : 90 }
    var client: CGFloat { wide ? 92 : 15 }
    /// A narrow window leaves out what the details tell as well.
    var shown: [Column] { width > 860 ? Self.all : Self.all.filter { !$0.spare } }
    /// Takes what is left, but no more than a name and a title fill.
    var project: CGFloat { min(380, max(0, width - 16 - time - client - Self.model - Self.gap * 4 - shown.reduce(0) { $0 + $1.width + Self.gap } + Self.gap)) }

    static let all = [
        Column(name: "费用", width: 52, help: "按 API 公开价折算，不是实际账单") { $0.cost.map(Format.fine) ?? "无价格" },
        Column(name: "新输入", width: 46, help: TokenKind.input.help) { Format.text($0.tokens.input) },
        Column(name: "输出", width: 46, help: TokenKind.output.help) { ($0.complete ? "" : "≥") + Format.text($0.tokens.output) },
        Column(name: "缓存命中", width: 52, help: TokenKind.cacheRead.help) { Format.text($0.tokens.cacheRead) },
        Column(name: "缓存写入", width: 50, help: "存入缓存供后续复用的内容", spare: true) { Format.text($0.tokens.cacheWrite) },
        Column(name: "命中率", width: 44, help: "发给模型的内容里，从缓存读取的占比") { Format.percent($0.tokens.hitRate) },
        Column(name: "每秒输出", width: 48, help: "输出 Token 除以总耗时，等待也算在内") { r in r.speed.map { (r.guess ? "≈" : "") + $0.formatted(.number.precision(.fractionLength($0 < 10 ? 1 : 0))) } ?? "—" },
        Column(name: "首字", width: 46, help: "从发出请求到收到第一个字", spare: true) { $0.first.map(Format.seconds) ?? "—" },
        Column(name: "总耗时", width: 56, help: "从发出请求到回复结束") { r in r.took.map { (r.guess ? "≈" : "") + Format.seconds($0) } ?? "—" },
    ]

    var titles: some View {
        HStack(spacing: Self.gap) {
            Text("时间").frame(width: time, alignment: .leading)
            Text(wide ? "客户端" : "").frame(width: client, alignment: .leading)
            Text("模型").frame(width: Self.model, alignment: .leading)
            Text("项目和会话").frame(width: project, alignment: .leading)
            ForEach(shown, id: \.name) { c in Text(c.name).frame(width: c.width, alignment: .trailing).help(c.help) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(height: 25)
        .background(Color.primary.opacity(0.045), in: .rect(cornerRadius: 6))
    }
}

/// Everything known about one request, always in the same place beside the list.
private struct RequestDetails: View {
    let model: AppModel
    let row: RequestRow
    /// Nothing is picked, so this follows what comes in.
    let latest: Bool

    var body: some View {
        let t = row.tokens, about = row.guess ? "≈" : ""
        let parts = [("输出", t.output, row.paid.output), ("新输入", t.input, row.paid.input), ("缓存写入", t.cacheWrite, row.paid.cacheWrite), ("缓存读取", t.cacheRead, row.paid.cacheRead)]
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                if latest { Pulse() }
                Text(latest ? "最新一条" : "选中的请求").font(Theme.title(13))
                Spacer(minLength: 4)
                Text(Format.shortDay(row.time) + " " + Format.clock(row.time)).font(.callout).foregroundStyle(.secondary)
            }
            .frame(height: 20)
            HStack(spacing: 9) {
                ClientMark(client: row.client, size: 26)
                VStack(alignment: .leading, spacing: 0) {
                    Text(ModelName.shown(row.model)).font(.system(size: 16, weight: .bold))
                    Text(row.client.name + (row.subagent ? " · 子代理" : "")).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(row.cost.map(Format.fine) ?? "无价格").font(Theme.numeral(16, .bold))
                    Text(Format.text(t.total) + " Token").font(.callout).foregroundStyle(.secondary)
                }
            }
            VStack(spacing: 2) {
                ForEach(parts, id: \.0) { p in
                    let share = (row.cost ?? 0) > 0 ? p.2 / row.cost! : Double(p.1) / Double(max(1, t.total))
                    HStack(spacing: 6) {
                        Text(p.0).frame(width: 50, alignment: .leading)
                        Text(p.1.formatted()).fontWeight(.semibold).frame(width: 62, alignment: .trailing)
                        if row.cost != nil {
                            Text(Format.fine(p.2)).frame(width: 60, alignment: .trailing)
                            Text(Format.percent(share)).foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 7)
                    .frame(height: 21)
                    .background(alignment: .leading) {
                        GeometryReader { g in RoundedRectangle(cornerRadius: 5).fill(Theme.heat[1].opacity(0.32)).frame(width: max(3, g.size.width * min(1, share))) }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                line("会话", row.title ?? "没有标题", 2)
                line("项目", row.projectName)
                line("位置", row.folder.isEmpty ? "—" : row.folder)
                line("耗时", (row.took.map { about + Format.seconds($0) } ?? "没有记录") + (row.first.map { "，首字 " + Format.seconds($0) } ?? ""))
                line("命中", Format.percent(t.hitRate) + " 从缓存读取")
                if let v = row.speed { line("速度", "每秒输出 " + about + v.formatted(.number.precision(.fractionLength(v < 10 ? 1 : 0))) + " Token") }
                line("型号", row.model)
                if t.reasoning > 0 { line("思考", "输出里占 \(t.reasoning.formatted()) Token") }
                if !row.complete { line("注意", "只存下了回复的开头，输出和费用偏低", 2) }
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                if model.logSession?.id != row.session { Button("只看这个会话") { model.logSession = .init(id: row.session, title: row.title ?? "没有标题的会话") } }
                if model.project != row.project { Button("只看这个项目") { model.project = row.project } }
            }
            .controlSize(.regular)
        }
        .font(.callout)
        .monospacedDigit()
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func line(_ name: String, _ text: String, _ lines: Int = 1) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(name).foregroundStyle(.secondary)
            Text(text).textSelection(.enabled).lineLimit(lines).truncationMode(.middle).help(text)
        }
    }
}

/// A dot that breathes, moved by the window server alone.
struct Pulse: NSViewRepresentable {
    func makeNSView(context: Context) -> Dot { Dot() }
    func updateNSView(_ v: Dot, context: Context) {}
    func sizeThatFits(_ p: ProposedViewSize, nsView: Dot, context: Context) -> CGSize? { CGSize(width: 7, height: 7) }

    final class Dot: NSView {
        private let dot = CALayer()
        init() {
            super.init(frame: .zero)
            wantsLayer = true
            dot.frame = CGRect(x: 0, y: 0, width: 7, height: 7)
            (dot.cornerRadius, dot.backgroundColor) = (3.5, CGColor(srgbRed: 0.1, green: 0.75, blue: 0.45, alpha: 1))
            layer!.addSublayer(dot)
        }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return dot.removeAllAnimations() }
            let a = CABasicAnimation(keyPath: "opacity")
            (a.fromValue, a.toValue, a.duration, a.autoreverses, a.repeatCount) = (1, 0.3, 1.1, true, .infinity)
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            dot.add(a, forKey: "pulse")
        }
    }
}

/// One request in a line, for places beside the log. A click opens the log.
struct RequestBrief: View {
    let row: RequestRow
    let hasPrices: Bool
    @State private var over = false

    var body: some View {
        HStack(spacing: 7) {
            Text(Format.clock(row.time)).foregroundStyle(.secondary).frame(width: 50, alignment: .leading)
            ClientMark(client: row.client, size: 12)
            Text(ModelName.shown(row.model)).fontWeight(.medium).frame(width: 92, alignment: .leading)
            Text(row.projectName).truncationMode(.middle).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(Format.text(row.tokens.total)).fontWeight(.semibold).frame(minWidth: 56, alignment: .trailing).layoutPriority(1)
            if hasPrices { Text(row.cost.map(Format.fine) ?? "无价格").foregroundStyle(.secondary).frame(minWidth: 50, alignment: .trailing).layoutPriority(1) }
        }
        .font(.caption)
        .monospacedDigit()
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(Color.primary.opacity(over ? 0.055 : 0), in: .rect(cornerRadius: 6))
        .contentShape(Rectangle())
        .onHover { over = $0 }
        .accessibilityElement(children: .combine)
    }
}
