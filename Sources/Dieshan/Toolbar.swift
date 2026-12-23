import SwiftUI
import UsageCore

/// What the window shows and over which days: on a plate of its own along the top, beside the window's buttons.
struct Toolbar: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 14) {
            Pills(label: "看什么", options: Page.allCases.map { ($0, $0.rawValue) },
                  choice: Binding(get: { model.page }, set: { if let p = $0 { withAnimation(.easeOut(duration: 0.18)) { model.page = p } } }), strong: true)
                // Beside the window's own buttons.
                .padding(.leading, 84)
            Theme.hairline.frame(width: 1, height: 22)
            Pills(label: "时间范围", options: Preset.allCases.map { ($0, $0.rawValue) },
                  choice: Binding(get: { model.preset }, set: { if let p = $0 { model.choose(p) } }), strong: true)
            Text(Format.range(model.covered.from, model.covered.to)).font(.callout.weight(.medium)).monospacedDigit().foregroundStyle(.secondary)
            if let p = model.project {
                Button { model.project = nil } label: {
                    HStack(spacing: 5) {
                        Text("项目：" + (model.everyProject.projects.first { $0.id == p }?.name ?? "")).truncationMode(.middle)
                        Image(systemName: "xmark").font(.caption2.weight(.bold))
                    }
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 11)
                    .frame(height: 26)
                    .background(Theme.gold.opacity(0.18), in: .capsule)
                    .contentShape(Capsule())
                }
                .buttonStyle(Press())
                .help("取消筛选")
            }
            Spacer(minLength: 0)
            if model.hasPrices {
                Text("数字按").font(.callout).foregroundStyle(.secondary)
                Pills(label: "按什么看", options: Measure.allCases.map { ($0, $0.rawValue) },
                      choice: Binding(get: { model.measure }, set: { if let m = $0 { model.measure = m } }), strong: true)
                    .padding(.leading, -6)
            }
        }
        .lineLimit(1)
        .padding(.trailing, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.card)
        .overlay(alignment: .bottom) { Theme.hairline.frame(height: 1) }
    }
}

/// Who used how much, and the switch between them. Everyone stays in view while one is picked.
struct Distribution: View {
    @Bindable var model: AppModel
    @State private var hovered: Int?
    @Environment(\.lively) private var lively

    private struct Part: Identifiable {
        let id: Int
        let name: String
        let value: Double
        let shown: String
        let help: String
        let color: Color
        var client: Client?
    }

    private var kinds: Bool { model.byKind && model.measure == .tokens }

    private var parts: [Part] {
        if kinds {
            let t = model.report.amount.tokens
            return TokenKind.allCases.enumerated().map { i, k in Part(id: 100 + i, name: k.rawValue, value: Double(k.value(t)), shown: Format.text(k.value(t)), help: k.help, color: k.sky) }
        }
        return model.shares.filter { $0.value.tokens > 0 }.map { c, s in
            Part(id: c.rawValue, name: c.name, value: model.measure == .cost ? s.cost : Double(s.tokens), shown: model.measure == .cost ? Format.money(s.cost) : Format.text(s.tokens),
                 help: "\(c.name)：\(Format.text(s.tokens)) Token" + (model.hasPrices ? "，按 API 价 \(Format.money(s.cost))" : ""), color: c.color, client: c)
        }
        .sorted { ($0.value, $1.id) > ($1.value, $0.id) }
    }

    var body: some View {
        let all = parts, sum = all.reduce(0) { $0 + $1.value }
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("用量分布").font(Theme.title(13))
                    if model.measure == .tokens {
                        Pills(label: "怎样分", options: [(false, "客户端"), (true, "类型")], choice: Binding(get: { model.byKind }, set: { model.byKind = $0 ?? false }), small: true, strong: true)
                    } else {
                        Text("按 API 价").font(.callout).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 122, alignment: .leading)
                if !kinds {
                    Button { model.client = nil } label: { cell("全部", all.count.formatted(), "个客户端", nil, Theme.accent, on: model.client == nil, dim: false).frame(width: 104) }
                        .buttonStyle(Press())
                        .help("看全部客户端")
                }
                ForEach(all) { p in
                    let on = p.client != nil && model.client == p.client, face = cell(p.name, p.shown, Format.percent(sum > 0 ? p.value / sum : 0), p.client, p.color, on: on, dim: model.client != nil && !on && !kinds, dot: kinds)
                    if let c = p.client {
                        Button { model.client = on ? nil : c } label: { face }
                            .buttonStyle(Press())
                            .help(p.help + (on ? "\n再点一下看全部" : "\n点一下只看它"))
                            .accessibilityAddTraits(on ? .isSelected : [])
                            .onHover { hover(p.id, $0) }
                    } else {
                        face.help(p.help).onHover { hover(p.id, $0) }
                    }
                }
            }
            .frame(height: 42)
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(all) { p in
                        Rectangle().fill(p.color).frame(width: max(2, (g.size.width - CGFloat(all.count) * 2) * (sum > 0 ? p.value / sum : 0)))
                            .opacity(hovered.map { $0 == p.id } ?? (kinds || model.client == nil || model.client == p.client) ? 1 : 0.25)
                    }
                }
            }
            .frame(height: 8)
            .clipShape(Capsule())
            .animation(lively ? .spring(response: 0.5, dampingFraction: 0.85) : nil, value: all.map(\.value))
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func hover(_ id: Int, _ on: Bool) { withAnimation(.easeOut(duration: 0.15)) { if on { hovered = id } else if hovered == id { hovered = nil } } }

    private func cell(_ name: String, _ value: String, _ share: String, _ client: Client?, _ color: Color, on: Bool, dim: Bool, dot: Bool = false) -> some View {
        HStack(spacing: 8) {
            if let client { ClientMark(client: client, size: 20) }
            if dot { Circle().fill(color).frame(width: 10, height: 10) }
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.callout.weight(.medium)).foregroundStyle(on ? .primary : .secondary)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(value).font(Theme.numeral(15, .bold))
                    Text(share).font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(on ? color.opacity(0.16) : Color.primary.opacity(dot ? 0 : 0.045), in: .rect(cornerRadius: 9, style: .continuous))
        .overlay { if on { RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(color, lineWidth: 1.6) } }
        .opacity(dim ? 0.5 : 1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
