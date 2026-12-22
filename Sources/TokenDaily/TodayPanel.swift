import SwiftUI
import UsageCore

/// The menu bar panel: today's use and cost, when it happened, and which projects, conversations and models it went to.
struct TodayPanel: View {
    @Bindable var model: AppModel

    var body: some View {
        let t = model.today
        VStack(alignment: .leading, spacing: 0) {
            header
            hero.padding(.top, 10)
            figures.padding(.top, 14)
            DayTimeline(today: t).padding(.top, 18)
            if !t.projects.isEmpty {
                projects.padding(.top, 18)
                models.padding(.top, 18)
            }
            if let q = model.quota, q.windows.contains(where: { $0.resets > Date() }) {
                Divider().padding(.top, 14)
                QuotaLine(quota: q).padding(.top, 10)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 14)
        .frame(width: 420)
        // The menu bar's glass takes on whatever is behind it, which is too little contrast for this much small text.
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { model.recompute() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(Format.dayAndWeekday(Date())).font(.headline)
            status
            Spacer(minLength: 0)
            Button("打开统计") { WindowKeeper.shared.showStats(model) }
            Menu {
                Picker("菜单栏显示", selection: $model.metric) {
                    ForEach(MenuBarMetric.allCases) { Text($0.rawValue).tag($0) }
                }
                Toggle("登录时启动", isOn: Binding(get: { model.launchesAtLogin }, set: { model.setLaunchAtLogin($0) }))
                Toggle("联网更新模型价格", isOn: $model.pricesOnline)
                Divider()
                Button("重新扫描") { model.rescan() }
                Button("退出 Token 日课") { NSApplication.shared.terminate(nil) }
            } label: {
                Image(systemName: "gearshape")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("设置")
        }
    }

    private var status: some View {
        Group {
            if let e = model.startError {
                Text(e).foregroundStyle(.red)
            } else if let p = model.indexing {
                HStack(spacing: 6) {
                    ProgressView(value: p).controlSize(.mini).frame(width: 50)
                    Text("读取中 \(Int(p * 100))%")
                }
            } else if model.failures > 0 {
                Text("\(model.failures) 个文件暂时读不到")
            } else if let u = model.updated {
                Text(u.formatted(date: .omitted, time: .shortened) + " 更新")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .lineLimit(1)
    }

    private var hero: some View {
        let t = model.today, n = Format.parts(t.amount.tokens.total)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(n.value).font(.system(size: 36, weight: .semibold)).contentTransition(.numericText())
                Text(n.unit + " Token").font(.title3.weight(.medium)).foregroundStyle(.secondary).padding(.leading, 4)
                Spacer(minLength: 8)
                if model.hasPrices {
                    Text(Format.money(t.amount.cost)).font(.system(size: 28, weight: .semibold)).contentTransition(.numericText())
                }
            }
            .lineLimit(1)
            .animation(.snappy, value: t.amount.tokens.total)
            HStack {
                Text(message)
                Spacer(minLength: 8)
                if model.hasPrices { Text("按 API 价折算").help("假如按 API 公开价付费要花多少，不是你的实际花费") }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }

    private var figures: some View {
        let t = model.today
        return HStack(alignment: .top, spacing: 0) {
            figure("输出", Format.text(t.amount.tokens.output), "模型写出的内容，含思考")
            figure("缓存命中", Format.percent(t.amount.tokens.hitRate), "发给模型的内容里，从缓存读取的占比")
            figure("活跃", Format.duration(t.activeMinutes), "有请求发生的 5 分钟时段加起来")
            figure("会话", t.sessions.formatted(), "今天有过请求的对话，子代理算在发起它的对话里，自动任务每跑一次算一个")
            figure("连续", "\(t.streak) 天", "每天都有用量的连续天数，最长 \(t.longestStreak) 天")
        }
    }

    private func figure(_ name: String, _ value: String, _ help: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .help(help)
        .accessibilityElement(children: .combine)
    }

    // MARK: Lists

    private var projects: some View {
        let all = model.today.projects, top = all.first?.total ?? 1
        return VStack(alignment: .leading, spacing: 0) {
            sectionTitle("项目")
            ForEach(all.prefix(3)) { p in
                Button { open(p.id) } label: {
                    VStack(spacing: 3) {
                        UseLine(name: p.name, clients: p.clients, share: share(p.total, top), total: p.total, cost: cost(p.amount))
                        ForEach(p.top) { s in
                            HStack(spacing: 6) {
                                Circle().fill(s.client.color).frame(width: 5, height: 5)
                                Text(s.title ?? s.start.formatted(date: .omitted, time: .shortened) + " 开始的会话").truncationMode(.tail)
                                Spacer(minLength: 8)
                                Figure2(total: s.total, cost: model.hasPrices ? Format.money(s.cost) : nil)
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.leading, 2)
                            .help((s.title ?? "没有标题") + "\n" + s.client.name)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
                .accessibilityHint("在统计窗口里打开这个项目")
            }
            rest(all.dropFirst(3), "个项目")
        }
    }

    private var models: some View {
        let all = model.today.models, top = all.first?.total ?? 1
        return VStack(alignment: .leading, spacing: 0) {
            sectionTitle("模型")
            ForEach(all.prefix(4)) { m in
                UseLine(name: m.name, clients: m.clients, share: share(m.total, top), total: m.total, cost: m.price == nil ? "无价格" : cost(m.amount))
                    .padding(.top, 5)
            }
            rest(all.dropFirst(4), "个模型")
        }
    }

    private func sectionTitle(_ s: String) -> some View {
        HStack(spacing: 0) {
            Text(s).font(.callout.weight(.semibold))
            Spacer()
            Group {
                Text("Token").frame(width: Figure2.totalWidth, alignment: .trailing)
                if model.hasPrices { Text("花费").frame(width: Figure2.costWidth, alignment: .trailing) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func rest(_ rows: ArraySlice<Row>, _ what: String) -> some View {
        if !rows.isEmpty {
            HStack(spacing: 0) {
                Text("另外 \(rows.count) \(what)")
                Spacer()
                Figure2(total: rows.reduce(0) { $0 + $1.total }, cost: model.hasPrices ? Format.money(rows.reduce(0) { $0 + $1.cost }) : nil)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.top, 7)
        }
    }

    private func share(_ n: Int64, _ top: Int64) -> CGFloat { CGFloat(n) / CGFloat(max(1, top)) }
    private func cost(_ a: Amount) -> String? { model.hasPrices ? Format.money(a.cost) : nil }

    private func open(_ project: String) {
        model.choose(.today)
        model.client = nil
        model.project = project
        WindowKeeper.shared.showStats(model)
    }

    private var message: String {
        let t = model.today, now = t.amount.tokens.total
        if now == 0 { return model.indexing == nil ? "今天还没开始" : "正在读取历史会话" }
        if let best = t.previousBest {
            if now > best.total { return "新的单日纪录，超过 \(Format.day(best.day))的 \(Format.text(best.total))" }
            if now * 10 >= best.total * 8 { return "再有 \(Format.text(best.total - now)) 就刷新单日纪录" }
        }
        if let usual = t.usualByNow, usual > 0 {
            let r = Double(now) / Double(usual)
            if r >= 2 { return "是近 7 天同一时刻的 \(r.formatted(.number.precision(.fractionLength(1)))) 倍" }
            if r >= 1.05 { return "比近 7 天同一时刻多 \(Int(((r - 1) * 100).rounded()))%" }
            if r >= 0.95 { return "和近 7 天同一时刻持平" }
            return "近 7 天到这个时刻平均 \(Format.text(usual))"
        }
        return "\(t.amount.requests.formatted()) 次请求"
    }
}

/// The two right-hand columns shared by every list in the panel.
private struct Figure2: View {
    static let totalWidth: CGFloat = 76, costWidth: CGFloat = 60
    let total: Int64
    let cost: String?

    var body: some View {
        HStack(spacing: 0) {
            Text(Format.text(total)).frame(width: Self.totalWidth, alignment: .trailing)
            if let cost { Text(cost).frame(width: Self.costWidth, alignment: .trailing) }
        }
        .monospacedDigit()
        .lineLimit(1)
    }
}

/// A name, a bar as long as its share of the largest, and its figures.
private struct UseLine: View {
    let name: String
    let clients: [Client: Int64]
    let share: CGFloat
    let total: Int64
    let cost: String?

    var body: some View {
        HStack(spacing: 10) {
            Text(name).lineLimit(1).truncationMode(.middle).frame(width: 132, alignment: .leading)
            GeometryReader { g in
                ClientMix(clients: clients).frame(width: max(3, g.size.width * share), height: 6).frame(maxHeight: .infinity)
            }
            Figure2(total: total, cost: cost)
        }
        .font(.callout)
        .frame(height: 18)
        .accessibilityElement(children: .combine)
    }
}

/// The day from midnight to midnight, a quarter of an hour per bar.
struct DayTimeline: View {
    let today: Today
    @State private var hovered: Int?
    private let height: CGFloat = 64

    var body: some View {
        let totals = today.slots.map { $0.values.reduce(0, +) }, peak = max(1, totals.max() ?? 0)
        VStack(alignment: .leading, spacing: 6) {
            caption(totals)
            GeometryReader { g in
                let slot = g.size.width / 96
                Canvas { ctx, size in
                    for i in 0..<96 where totals[i] > 0 {
                        let h = max(1.5, size.height * CGFloat(totals[i]) / CGFloat(peak))
                        var y = size.height
                        for c in Client.stack {
                            guard let n = today.slots[i][c], n > 0 else { continue }
                            let part = h * CGFloat(n) / CGFloat(totals[i])
                            y -= part
                            ctx.fill(Path(CGRect(x: CGFloat(i) * slot + 0.5, y: y, width: slot - 1, height: part)),
                                     with: .color(c.color.opacity(hovered == nil || hovered == i ? 1 : 0.35)))
                        }
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let p) = phase { hovered = min(95, max(0, Int(p.x / slot))) } else { hovered = nil }
                }
            }
            .frame(height: height)
            axis
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("今日时间线")
        .accessibilityValue(Client.stack.compactMap { c in client(c).map { "\(c.name) \(Format.text($0))" } }.joined(separator: "，"))
    }

    private func client(_ c: Client) -> Int64? {
        let n = hovered.map { today.slots[$0][c] ?? 0 } ?? today.slots.reduce(0) { $0 + ($1[c] ?? 0) }
        return n > 0 ? n : nil
    }

    /// The legend for the whole day; while pointing at a bar, that quarter of an hour.
    private func caption(_ totals: [Int64]) -> some View {
        HStack(spacing: 10) {
            if let h = hovered {
                Text(String(format: "%02d:%02d–%02d:%02d", h / 4, h % 4 * 15, (h + 1) / 4, (h + 1) % 4 * 15)).font(.callout.weight(.semibold))
                if totals[h] == 0 { Text("没有用量").foregroundStyle(.secondary) }
            } else {
                Text("时间线").font(.callout.weight(.semibold))
            }
            Spacer(minLength: 0)
            ForEach(Client.stack.filter { client($0) != nil }) { c in
                HStack(spacing: 4) {
                    Circle().fill(c.color).frame(width: 6, height: 6)
                    Text(c.name)
                    Text(Format.compact(client(c)!))
                }
                .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(height: 16)
    }

    /// The part of the day that has passed is darker.
    private var axis: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = context.date.timeIntervalSince(Calendar.current.startOfDay(for: context.date)) / 86400
            GeometryReader { g in
                Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 1)
                Rectangle().fill(Color.primary.opacity(0.5)).frame(width: g.size.width * min(1, now), height: 1)
                ForEach([0, 6, 12, 18, 24], id: \.self) { h in
                    Text("\(h)").font(.caption2).foregroundStyle(.secondary)
                        .position(x: min(g.size.width - 6, max(3, g.size.width * CGFloat(h) / 24)), y: 10)
                }
            }
        }
        .frame(height: 16)
    }
}

/// Which clients a figure came from, as a thin split bar.
struct ClientMix: View {
    let clients: [Client: Int64]

    var body: some View {
        GeometryReader { g in
            let shown = Client.stack.filter { (clients[$0] ?? 0) > 0 }
            let total = max(1, clients.values.reduce(0, +))
            let room = g.size.width - CGFloat(max(0, shown.count - 1))
            HStack(spacing: 1) {
                ForEach(shown) { c in
                    Rectangle().fill(c.color).frame(width: max(1.5, room * CGFloat(clients[c]!) / CGFloat(total)))
                }
            }
            .frame(width: g.size.width, alignment: .leading)
            .clipShape(Capsule())
        }
        .help(Client.stack.filter { (clients[$0] ?? 0) > 0 }.map { "\($0.name) \(Format.text(clients[$0]!))" }.joined(separator: "\n"))
    }
}

/// Codex reports how much of the plan is used with every reply; this is what the last one said.
struct QuotaLine: View {
    let quota: Quota

    var body: some View {
        HStack(spacing: 12) {
            Text("Codex 额度").font(.callout.weight(.semibold))
            Spacer(minLength: 0)
            ForEach(quota.windows, id: \.minutes) { w in
                let long = w.minutes >= 1440
                HStack(spacing: 4) {
                    Text(long ? "\(w.minutes / 1440) 天" : "\(w.minutes / 60) 小时")
                    Text(state(w, long)).foregroundStyle(.primary)
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .lineLimit(1)
        .help("截至 \(quota.seen.formatted(date: .abbreviated, time: .shortened)) 的最近一次 Codex 请求")
        .accessibilityElement(children: .combine)
    }

    private func state(_ w: Quota.Window, _ long: Bool) -> String {
        if w.resets <= Date() { return "已重置" }
        return "已用 \(Int(w.usedPercent.rounded()))%，" + (long ? Format.day(w.resets) : w.resets.formatted(date: .omitted, time: .shortened)) + "重置"
    }
}
