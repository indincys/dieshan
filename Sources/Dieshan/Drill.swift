import SwiftUI
import UsageCore

/// What a figure is made of, shown where it was clicked: which projects, which conversations, what the money went on.

/// Turns down when the row it stands in is open.
struct Fold: View {
    let open: Bool
    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(.tertiary).rotationEffect(.degrees(open ? 90 : 0))
            .frame(width: 8).accessibilityHidden(true)
    }
}

/// One part of a whole; the tint behind it reaches as far as its share.
struct PartLine: View {
    let name: String
    var detail = ""
    var ink = Theme.heat[1]
    var client: Client?
    var model: Row?
    let share: Double
    let value: String
    var cost: String?
    static let height: CGFloat = 22

    var body: some View {
        HStack(spacing: 7) {
            if let model { ModelMark(id: model.id, client: model.main, size: 12) } else if let client { ClientMark(client: client, size: 11) } else { Circle().fill(ink).frame(width: 5, height: 5) }
            Text(name).truncationMode(.middle).foregroundStyle(.primary)
            if !detail.isEmpty { Text(detail).foregroundStyle(.secondary).layoutPriority(0.5) }
            Spacer(minLength: 6)
            Text(Format.percent(share)).foregroundStyle(.secondary).layoutPriority(1)
            Text(value).fontWeight(.semibold).frame(minWidth: 52, alignment: .trailing).layoutPriority(1)
            if let cost { Text(cost).foregroundStyle(.secondary).frame(minWidth: 44, alignment: .trailing).layoutPriority(1) }
        }
        .font(.caption)
        .monospacedDigit()
        .lineLimit(1)
        .padding(.horizontal, 7)
        .frame(height: Self.height - 2)
        .background(alignment: .leading) {
            GeometryReader { g in RoundedRectangle(cornerRadius: 5).fill(ink.opacity(0.13)).frame(width: max(3, g.size.width * min(1, max(0, share)))) }
        }
        .frame(height: Self.height)
        .accessibilityElement(children: .combine)
    }
}

/// A conversation, with when it ran and its share of what it is listed under.
struct SessionLine: View {
    let use: SessionUse
    let whole: Double
    let hasPrices: Bool
    /// Lists by cost show shares of the cost.
    var byCost = false
    var project = false

    var body: some View {
        PartLine(name: use.title ?? "没有标题的会话", detail: project ? use.project : Self.when(use), ink: use.client.color, client: use.client,
                 share: whole > 0 ? (byCost ? use.cost : Double(use.total)) / whole : 0, value: Format.text(use.total), cost: hasPrices ? Format.money(use.cost) : nil)
            .help("\(use.title ?? "没有标题")\n\(use.client.name)，\(use.project)\n\(Self.when(use))，\(use.requests.formatted()) 次请求")
    }

    static func when(_ u: SessionUse) -> String {
        func t(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
        return Calendar.current.isDate(u.start, inSameDayAs: u.last) ? "\(Format.day(u.start)) \(t(u.start))" : "\(Format.day(u.start))–\(Format.day(u.last))"
    }
}

/// Looks a slice up and lists its projects and conversations.
struct SliceList: View {
    let model: AppModel
    let slice: Slice
    var projects = 4
    var sessions = 5
    var paid = false
    @State private var found: Breakdown?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let b = found {
                let whole = Double(max(1, b.amount.tokens.total))
                if paid { PaidLine(paid: b.paid, hasPrices: model.hasPrices && b.amount.unpriced < b.amount.requests) }
                if projects > 0 {
                    if sessions > 0 { caption("项目", b.projects.count, projects) }
                    ForEach(b.projects.prefix(projects)) { p in
                        PartLine(name: p.name, share: Double(p.total) / whole, value: Format.text(p.total), cost: model.hasPrices ? Format.money(p.cost) : nil)
                    }
                }
                if sessions > 0, !b.sessions.isEmpty {
                    caption("会话", b.sessionCount, sessions).padding(.top, 5)
                    ForEach(b.sessions.prefix(sessions)) { SessionLine(use: $0, whole: whole, hasPrices: model.hasPrices, project: true) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .task(id: Key(slice: slice, from: model.covered.from, to: model.covered.to, client: model.client, project: model.project, at: model.updated)) { found = await model.look(slice) }
    }

    private struct Key: Hashable {
        let slice: Slice
        let from, to: Date
        let client: Client?
        let project: String?
        let at: Date?
    }

    private func caption(_ what: String, _ count: Int, _ shown: Int) -> some View {
        Text(count > shown ? "\(what)，\(count) 个里最大的 \(shown) 个" : what).font(.caption2).foregroundStyle(.secondary).padding(.horizontal, 7).frame(height: 17)
    }
}

/// What each kind of token came to.
struct PaidLine: View {
    let paid: Paid
    let hasPrices: Bool

    /// One text, so that it shrinks as a whole where there is little room.
    private var kinds: AttributedString {
        var out = AttributedString("花在")
        out.foregroundColor = .secondary
        for (name, cost) in [("输出", paid.output), ("新输入", paid.input), ("缓存写", paid.cacheWrite), ("缓存读", paid.cacheRead)].filter({ $0.1 > 0 }).sorted(by: { $0.1 > $1.1 }) {
            var n = AttributedString("  " + name + " "), c = AttributedString(Format.money(cost))
            n.foregroundColor = .secondary
            c.inlinePresentationIntent = .stronglyEmphasized
            out += n + c
        }
        return out
    }

    var body: some View {
        HStack(spacing: 10) {
            if hasPrices {
                Text(kinds)
            } else {
                Text("这个模型查不到价格").foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .padding(.horizontal, 7)
        .frame(height: PartLine.height)
        .accessibilityElement(children: .combine)
    }
}

/// Shows a card over the page beside whatever was clicked. The system's own popover blurs itself in on the graphics
/// card, which takes 250 MB for a list of ten lines.
struct Looks: PreferenceKey {
    struct Item {
        let from: Anchor<CGRect>
        let card: AnyView
        let close: () -> Void
    }
    static let defaultValue: [Item] = []
    static func reduce(value: inout [Item], nextValue: () -> [Item]) { value += nextValue() }
}

extension View {
    func looks(_ open: Binding<Bool>, @ViewBuilder _ card: @escaping () -> some View) -> some View {
        anchorPreference(key: Looks.self, value: .bounds) { a in
            open.wrappedValue ? [.init(from: a, card: AnyView(card()), close: { withAnimation(.easeOut(duration: 0.14)) { open.wrappedValue = false } })] : []
        }
    }

    /// Where the cards of everything inside appear. A click beside one, or Escape, closes it.
    func showsLooks() -> some View {
        overlayPreferenceValue(Looks.self) { items in
            GeometryReader { g in
                if let i = items.last {
                    let r = g[i.from], below = r.maxY < g.size.height * 0.55, width: CGFloat = 430
                    let x = min(g.size.width - width - 12, max(12, r.midX - width / 2)), y = below ? r.maxY + 8 : r.minY - 8
                    ZStack(alignment: .topLeading) {
                        Color.black.opacity(0.06).contentShape(Rectangle()).onTapGesture(perform: i.close).accessibilityHidden(true)
                        Button("关闭", action: i.close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
                        i.card
                            .background(Theme.card, in: .rect(cornerRadius: 14, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.1)) }
                            .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
                            .alignmentGuide(.leading) { _ in -x }
                            .alignmentGuide(.top) { d in below ? -y : d.height - y }
                    }
                    .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                    .transition(.opacity)
                }
            }
        }
    }
}

/// The frame of whatever opens over the page.
struct Look<Content: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Theme.title(14))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 7)
            content
        }
        .padding(12)
        .frame(width: 430, alignment: .leading)
    }
}

/// Which projects gained and lost the most.
struct MoverList: View {
    let movers: [Findings.Riser]

    var body: some View {
        let most = Double(max(1, movers.map { abs($0.now - $0.before) }.max() ?? 1))
        VStack(spacing: 0) {
            ForEach(movers, id: \.name) { m in
                let change = m.now - m.before
                HStack(spacing: 7) {
                    Image(systemName: change > 0 ? "arrow.up" : "arrow.down").font(.system(size: 8, weight: .bold)).foregroundStyle(change > 0 ? Theme.gold : Theme.heat[2]).frame(width: 9)
                    Text(m.name).truncationMode(.middle)
                    Spacer(minLength: 6)
                    Text("\(Format.text(m.before)) → \(Format.text(m.now))").foregroundStyle(.secondary).layoutPriority(1)
                    Text((change > 0 ? "+" : "−") + Format.text(abs(change))).fontWeight(.semibold).frame(minWidth: 66, alignment: .trailing).layoutPriority(1)
                }
                .font(.caption)
                .monospacedDigit()
                .lineLimit(1)
                .padding(.horizontal, 7)
                .frame(height: PartLine.height - 2)
                .background(alignment: .leading) {
                    GeometryReader { g in RoundedRectangle(cornerRadius: 5).fill((change > 0 ? Theme.gold : Theme.heat[1]).opacity(0.15)).frame(width: max(3, g.size.width * Double(abs(change)) / most)) }
                }
                .frame(height: PartLine.height)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// What each of the last six months would have cost; the share is of everything on record.
struct MonthList: View {
    let days: [Date: DayTotal]

    var body: some View {
        let cal = Calendar.current, by = Dictionary(grouping: days, by: { cal.dateInterval(of: .month, for: $0.key)!.start })
        let months = by.map { (start: $0.key, tokens: $0.value.reduce(0) { $0 + $1.value.tokens }, cost: $0.value.reduce(0) { $0 + $1.value.cost }) }.sorted { $0.start > $1.start }
        let all = max(0.01, months.reduce(0) { $0 + $1.cost })
        ForEach(months.prefix(6), id: \.start) { m in
            PartLine(name: m.start.formatted(.dateTime.year().month().locale(Format.zh)), detail: cal.isDate(m.start, equalTo: Date(), toGranularity: .month) ? "到今天" : "",
                     share: m.cost / all, value: Format.text(m.tokens), cost: Format.money(m.cost))
        }
    }
}
