import SwiftUI
import UsageCore

/// The menu bar panel: today as a landscape, how far the next hundred million is, and what the work went into.
struct TodayPanel: View {
    @Bindable var model: AppModel
    @State private var gained: Int64 = 0
    @Environment(\.lively) private var lively
    /// The smaller project whose conversations are showing.
    @State private var opened: String?

    var body: some View {
        let t = model.today
        VStack(alignment: .leading, spacing: 0) {
            TodayScene(model: model, gained: $gained)
            VStack(alignment: .leading, spacing: 13) {
                goals.enters(0)
                figures.enters(1)
                if !t.projects.isEmpty {
                    findings.enters(2)
                    projects.enters(3)
                    models.enters(4)
                }
                if let q = model.quota, q.windows.contains(where: { $0.resets > Date() }) { QuotaLine(quota: q).enters(5) }
                if !model.recent.isEmpty { requests.enters(6) }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 14)
        }
        .frame(width: TodayScene.size.width)
        // The menu bar's glass takes on whatever is behind it, which is too little contrast for this much small text.
        .background(Theme.page)
        .onAppear {
            model.panelOpen = true
            model.recompute()
        }
        .onDisappear { model.panelOpen = false }
    }

    // MARK: What is next

    /// The day's next hundred million, and the next round totals of everything so far.
    private var goals: some View {
        let today = model.today.amount.tokens.total, all = model.journey.total, day = Milestone.lantern, small = Milestone.summit, big = Milestone.summit * 10
        return HStack(alignment: .top, spacing: 16) {
            goal("第 \(today / day + 1) 盏灯", today, day, "当天每用满 1 亿 Token，天上就升起一盏灯")
            goal("累计 \(((all / small + 1) * 10).formatted()) 亿", all, small, "到下一个 10 亿")
            goal("累计 \(((all / big + 1) * 100).formatted()) 亿", all, big, "到下一个 100 亿")
        }
    }

    private func goal(_ name: String, _ total: Int64, _ step: Int64, _ help: String) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 4) {
                Text(name).fontWeight(.semibold)
                Spacer(minLength: 2)
                Text("差 " + Format.text(step - total % step)).foregroundStyle(.secondary)
            }
            .font(.caption)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            GlowBar(part: Double(total % step) / Double(step), height: 6)
        }
        .frame(maxWidth: .infinity)
        .animation(.snappy, value: total)
        .help(help)
        .accessibilityElement(children: .combine)
    }

    // MARK: Figures

    private var figures: some View {
        let t = model.today, a = t.amount
        return Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 8) {
            GridRow {
                figure("缓存命中", Format.text(a.tokens.cacheRead), "从缓存里重复读取的 Token")
                figure("命中率", Format.percent(a.tokens.hitRate), "发给模型的内容里，从缓存读取的占比")
                figure("缓存省下", model.hasPrices ? Format.money(a.saved) : "—", "同样的内容全部按新输入计价，会多花这么多")
                figure("输出", Format.text(a.tokens.output), "模型写出的内容，含思考")
            }
            GridRow {
                figure("请求", a.requests.formatted(), "向模型发出并得到回应的次数")
                figure("会话", t.sessions.formatted(), "今天有过请求的对话，子代理算在发起它的对话里，自动任务每跑一次算一个")
                figure("活跃", Format.duration(t.activeMinutes), "有请求发生的 5 分钟时段加起来")
                figure("子代理", Format.share(t.subagent, a.tokens.total), "子代理承担的用量")
            }
        }
    }

    private func figure(_ name: String, _ value: String, _ help: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value).font(Theme.numeral(15)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .help(help)
        .animation(.snappy, value: value)
        .accessibilityElement(children: .combine)
    }

    // MARK: Findings

    private var findings: some View {
        let f = model.todayFindings
        return Grid(horizontalSpacing: 14, verticalSpacing: 9) {
            GridRow {
                if let b = f.before, b > 0 {
                    let change = Double(f.total - b) / Double(b)
                    finding(change >= 0 ? "arrow.up.right" : "arrow.down.right", (change >= 0 ? "+" : "−") + Format.change(abs(change)), "比昨天此刻", "昨天这时 " + Format.text(b), "只和昨天到同一时刻为止的用量比")
                } else {
                    finding("arrow.up.right", "—", "比昨天此刻", "昨天这时没有用量", "")
                }
                if let s = f.large.first {
                    finding("bubble.left.and.text.bubble.right", Format.text(s.total), "最大的会话", s.title ?? "没有标题", (s.title ?? "没有标题") + "\n\(s.client.name)，\(s.project)" + (model.hasPrices ? "，按 API 价 \(Format.money(s.cost))" : ""))
                } else {
                    finding("bubble.left.and.text.bubble.right", "—", "最大的会话", "还没有会话", "")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .surface(12)
    }

    private func finding(_ icon: String, _ value: String, _ name: String, _ detail: String, _ help: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.gold).frame(width: 25, height: 25).background(Theme.gold.opacity(0.14), in: .circle)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(value).font(Theme.numeral(14, .bold)).truncationMode(.middle)
                    Text(name).font(.caption).foregroundStyle(.secondary).layoutPriority(1)
                }
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .help(help)
        .accessibilityElement(children: .combine)
    }

    // MARK: Requests

    private var requests: some View {
        VStack(alignment: .leading, spacing: 2) {
            Heading(text: "最近请求", count: model.today.amount.requests) {
                Button { openLog() } label: { Text("请求日志 \(Image(systemName: "chevron.right"))") }.buttonStyle(.plain)
            }
            VStack(spacing: 0) {
                ForEach(model.recent.prefix(3)) { r in
                    Button { openLog() } label: { RequestBrief(row: r, hasPrices: model.hasPrices) }
                        .buttonStyle(Press())
                        .frame(height: 20)
                        .help("\(r.title ?? "没有标题")\n输出 \(Format.text(r.tokens.output))，新输入 \(Format.text(r.tokens.input))，缓存命中 \(Format.text(r.tokens.cacheRead))，命中率 \(Format.percent(r.tokens.hitRate))" + (r.took.map { "\n耗时 " + (r.guess ? "≈" : "") + Format.seconds($0) } ?? ""))
                        .transition(.asymmetric(insertion: .offset(y: -12).combined(with: .opacity), removal: .opacity))
                }
            }
            .animation(lively ? .spring(response: 0.4, dampingFraction: 0.85) : nil, value: model.recent.first?.id)
        }
    }

    private func openLog() {
        model.project = nil
        model.client = nil
        model.choose(.today)
        model.openLog()
        WindowKeeper.shared.showStats(model)
    }

    // MARK: Projects

    private static var height: CGFloat { NSScreen.main?.visibleFrame.height ?? 900 }
    /// On a laptop's own screen everything has to be a line shorter.
    private static var tight: Bool { height < 940 }
    private static func lines(_ card: Int) -> Int { tight ? (card < 2 ? 2 : 1) : 3 }

    /// How many lines of conversations and further projects the screen has room for.
    private var room: Int {
        let height = Self.height
        return min(9, max(3, Int((height - 775) / 20)))
    }

    private var projects: some View {
        let all = model.today.projects, top = all.first?.total ?? 1, large = Array(all.prefix(3))
        let small = max(0, min(5, room - large.enumerated().reduce(0) { $0 + min(Self.lines($1.offset), $1.element.top.count) })), more = Array(all.dropFirst(3).prefix(small)), rest = all.dropFirst(3 + more.count)
        return VStack(alignment: .leading, spacing: 5) {
            Heading(text: "今天推进的项目", count: all.count) { remainder(rest) }
            ForEach(Array(large.enumerated()), id: \.element.id) { i, p in
                ProjectCard(row: p, share: CGFloat(p.total) / CGFloat(max(1, top)), lifetime: model.stats?.projectTotals[p.id], hasPrices: model.hasPrices, lines: Self.lines(i)) { visit(p.id) }
            }
            VStack(spacing: 0) {
                ForEach(more) { p in
                    Button { model.hold(); withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { opened = opened == p.id ? nil : p.id } } label: {
                        HStack(spacing: 7) {
                            Fold(open: opened == p.id)
                            ClientMark(client: main(p), size: 13)
                            Text(p.name).font(.callout.weight(.medium)).truncationMode(.middle)
                            Text(p.activeMinutes > 0 ? Format.duration(p.activeMinutes) : "").font(.caption).foregroundStyle(.secondary).layoutPriority(1)
                            Spacer(minLength: 4)
                            Pair(total: p.total, cost: model.hasPrices ? p.cost : nil).font(.callout)
                        }
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: 21)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(Press())
                    .help(p.detail)
                    if opened == p.id {
                        VStack(spacing: 0) {
                            ForEach(p.top.prefix(4)) { SessionLine(use: $0, whole: Double(max(1, p.total)), hasPrices: model.hasPrices) }
                            Button("在统计窗口里看") { visit(p.id) }.buttonStyle(.link).font(.caption).frame(height: PartLine.height)
                        }
                        .padding(.leading, 18)
                        .transition(.opacity)
                    }
                }
            }
        }
        .animation(lively ? .spring(response: 0.5, dampingFraction: 0.82) : nil, value: all.map(\.id))
    }

    private func main(_ r: Row) -> Client { r.clients.max { ($0.value, $1.key.rawValue) < ($1.value, $0.key.rawValue) }?.key ?? .claude }

    /// What the rows that did not fit add up to.
    @ViewBuilder private func remainder(_ rest: ArraySlice<Row>) -> some View {
        if !rest.isEmpty {
            Text("其他 \(rest.count) 个共 " + Format.text(rest.reduce(0) { $0 + $1.total }) + (model.hasPrices ? " · " + Format.money(rest.reduce(0) { $0 + $1.cost }) : ""))
                .monospacedDigit().help(rest.prefix(30).map { "\($0.name) \(Format.text($0.total))" }.joined(separator: "\n"))
        }
    }

    // MARK: Models

    private var models: some View {
        let all = model.today.models, shown = Array(all.prefix(Self.tight ? 4 : 6)), total = max(1, all.reduce(0) { $0 + $1.total })
        return VStack(alignment: .leading, spacing: 7) {
            Heading(text: "模型", count: all.count) { remainder(all.dropFirst(shown.count)) }
            GeometryReader { g in
                let room = g.size.width - CGFloat(shown.count) * 2
                HStack(spacing: 2) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, m in
                        Rectangle().fill(tint(shown, i)).frame(width: max(1, room * CGFloat(m.total) / CGFloat(total)))
                            .help("\(m.name)，占 \(Format.share(m.total, total))")
                    }
                    Rectangle().fill(Theme.track)
                }
                .overlay { if lively { Sheen(every: 5, strength: 0.35).allowsHitTesting(false) } }
                .clipShape(Capsule())
            }
            .frame(height: 10)
            .accessibilityHidden(true)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible())], spacing: 4) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, m in
                    HStack(spacing: 6) {
                        ModelMark(id: m.id, client: main(m), size: 12)
                        Text(ModelName.shown(m.id, among: shown)).truncationMode(.middle)
                        Spacer(minLength: 2)
                        Text(Format.text(m.total)).fontWeight(.semibold).layoutPriority(1)
                        if model.hasPrices { Text(m.price == nil ? "无价格" : Format.money(m.cost)).foregroundStyle(.secondary).layoutPriority(1).frame(minWidth: 36, alignment: .trailing) }
                    }
                    .font(.caption)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(height: 16)
                    .help("\(m.name)\n占 \(Format.share(m.total, total))，\(m.requests.formatted()) 次请求，缓存命中 \(Format.percent(m.amount.tokens.hitRate))")
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// Colour means the client; a client's models are lighter one after another.
    private func tint(_ rows: [Row], _ i: Int) -> Color {
        let c = main(rows[i]), before = rows[..<i].filter { main($0) == c }.count
        return c.color.opacity([1, 0.62, 0.38, 0.24][min(3, before)])
    }

    private func visit(_ project: String) {
        model.choose(.today)
        model.client = nil
        model.project = project
        WindowKeeper.shared.showStats(model)
    }
}

/// A project washed as far as its share of the day's largest, with its conversations under it.
private struct ProjectCard: View {
    let row: Row
    let share: CGFloat
    let lifetime: Int64?
    let hasPrices: Bool
    let lines: Int
    let visit: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: visit) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(row.name).font(.body.weight(.semibold)).truncationMode(.middle)
                    Text(effort).font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Pair(total: row.total, cost: hasPrices ? row.cost : nil).font(.callout.weight(.semibold))
                }
                .padding(.horizontal, 10)
                .frame(height: 29)
                .background(alignment: .leading) { wash }
                VStack(spacing: 3) {
                    ForEach(row.top.prefix(lines)) { s in
                        HStack(spacing: 7) {
                            ClientMark(client: s.client, size: 12)
                            Text(s.title ?? s.start.formatted(date: .omitted, time: .shortened) + " 开始的会话")
                            Spacer(minLength: 8)
                            Pair(total: s.total, cost: hasPrices ? s.cost : nil).foregroundStyle(.secondary)
                        }
                        .help((s.title ?? "没有标题") + "\n" + s.client.name)
                    }
                }
                .font(.caption)
                .padding(.horizontal, 10)
                .padding(.vertical, row.top.isEmpty ? 0 : 6)
            }
            .lineLimit(1)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .surface(10)
        }
        .buttonStyle(Press())
        .onHover { over = $0 }
        .help(row.detail)
        .accessibilityHint("在统计窗口里打开这个项目")
    }

    private var effort: String {
        [row.activeMinutes > 0 ? Format.duration(row.activeMinutes) : "", lifetime.map { "累计 " + Format.text($0) } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var wash: some View {
        GeometryReader { g in
            let shown = Client.stack.filter { (row.clients[$0] ?? 0) > 0 }
            HStack(spacing: 0) {
                ForEach(shown) { c in
                    c.color.opacity(over ? 0.3 : 0.2).frame(width: g.size.width * share * CGFloat(row.clients[c]!) / CGFloat(max(1, row.total)))
                }
            }
        }
        .animation(.easeOut(duration: 0.15), value: over)
    }
}

/// Tokens and cost in the two columns every list in the panel shares.
private struct Pair: View {
    let total: Int64
    let cost: Double?

    var body: some View {
        HStack(spacing: 0) {
            Text(Format.text(total)).frame(width: 70, alignment: .trailing)
            if let cost { Text(Format.money(cost)).frame(width: 58, alignment: .trailing) }
        }
        .monospacedDigit()
        .fixedSize()
    }
}

/// Today from midnight to midnight.
struct TodayScene: View {
    @Bindable var model: AppModel
    @Binding var gained: Int64
    @State private var live = false
    @State private var hovered: Int?
    @State private var lantern: Int?
    /// The lanterns lit since the panel was last open, and how long each waits before it climbs.
    @State private var launched: [Int: Double] = [:]
    @State private var grown = false
    @State private var burst: Burst?
    @State private var fading: Task<Void, Never>?
    @State private var lean = CGSize.zero
    @Environment(\.accessibilityReduceMotion) private var still
    static let size = CGSize(width: 460, height: 216)
    private static let water: CGFloat = 22, height: CGFloat = 72

    var body: some View {
        let t = model.today
        TimelineView(.periodic(from: .now, by: 60)) { time in
            let sky = Sky(time.date)
            ZStack(alignment: .topLeading) {
                // Until late morning the sun or moon is on the side where the text stands, and stays under it.
                Backdrop(sky: sky, water: Self.water, moves: moves, live: live, lean: lean, climb: 0.34 * min(1, max(0, (sky.hour - 9) / 3)))
                lanterns(sky).offset(x: lean.width * -6, y: lean.height * -4)
                Ridges(terrain: grown ? terrain(t) : Terrain(v: [Double](repeating: 0, count: Client.stack.count * Terrain.samples)),
                       colors: Client.stack.map(\.color), height: Self.height, water: Self.water, sky: sky, focus: hovered.map { Double($0) / 96...Double($0 + 1) / 96 })
                hours
                VStack(alignment: .leading, spacing: 0) {
                    header(time.date)
                    hero.padding(.top, 5)
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                if moves { BurstField(last: burst) }
                caption.padding(.horizontal, 18).frame(maxHeight: .infinity, alignment: .bottom).offset(y: -Self.water - Self.height - 8)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if case .active(let p) = phase {
                withAnimation(.spring(response: 0.7, dampingFraction: 0.85)) { lean = CGSize(width: p.x / Self.size.width * 2 - 1, height: p.y / Self.size.height * 2 - 1) }
                let over = targets.enumerated().first { hypot($0.element.x - p.x, $0.element.y - p.y) < 18 }?.offset
                if over != lantern, over != nil { Touch.tick() }
                lantern = over
                hovered = lantern == nil && p.y > Self.size.height - Self.water - Self.height ? min(95, max(0, Int(p.x / Self.size.width * 96))) : nil
            } else {
                (hovered, lantern) = (nil, nil)
                withAnimation(.spring(response: 1, dampingFraction: 0.8)) { lean = .zero }
            }
        }
        .onTapGesture { p in
            // A lit lantern throws sparks; the open sky lets one go that counts for nothing.
            Touch.tap()
            burst = Burst(id: (burst?.id ?? 0) + 1, at: lantern.map { targets[$0] } ?? p, kind: lantern == nil ? .lantern : .sparks)
        }
        .background(OnScreen { seen, open in
            live = seen
            if seen { arrive() } else if !still, !open { grown = false }
        })
        .onAppear { if !model.celebrates || still { grown = true } }
        .onChange(of: t.amount.tokens.total) { if live { arrive() } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("今日用量")
    }

    /// The ridge rises, and lanterns lit since last time set off one after another.
    private func arrive() {
        withAnimation(still ? nil : .spring(response: 1.1, dampingFraction: 0.78)) { grown = true }
        let news = model.lookAtToday()
        if news.gained > 0 {
            // More can come in while the panel is open: it adds to what is showing.
            withAnimation(.spring) { gained += news.gained }
            fading?.cancel()
            fading = Task {
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled { withAnimation(.easeOut) { gained = 0 } }
            }
        }
        let count = model.today.lanterns.count
        guard news.lanterns > 0, !still else { return }
        for (i, n) in (max(0, count - news.lanterns)..<count).enumerated() {
            launched[n] = 0.5 + Double(i) * 0.35
            Task {
                try? await Task.sleep(for: .seconds(2.6 + Double(i) * 0.35))
                if targets.indices.contains(n) { burst = Burst(id: (burst?.id ?? 0) + 1, at: targets[n], kind: .sparks) }
            }
        }
    }

    // MARK: Text on the sky

    private func header(_ now: Date) -> some View {
        HStack(spacing: 8) {
            Text(Format.dayAndWeekday(now)).font(.headline)
            status
            Spacer(minLength: 0)
            if model.today.streak > 1 {
                Label("\(model.today.streak) 天", systemImage: "flame.fill").labelStyle(Tight()).font(.callout.weight(.semibold))
                    .help("已经连续 \(model.today.streak) 天有用量，最长 \(model.today.longestStreak) 天")
            }
            Button("统计") { WindowKeeper.shared.showStats(model) }.buttonStyle(SkyButton()).help("打开统计窗口")
            settings
        }
        .foregroundStyle(.white)
    }

    private struct Tight: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 3) {
                configuration.icon.foregroundStyle(Lantern.flame)
                configuration.title
            }
        }
    }

    private var settings: some View {
        Menu {
            Picker("菜单栏显示", selection: $model.metric) {
                ForEach(MenuBarMetric.allCases) { Text($0.rawValue).tag($0) }
            }
            Picker("破亿庆祝", selection: $model.festivity) {
                ForEach(Festivity.allCases) { Text($0.rawValue).tag($0) }
            }
            Menu("预览庆祝") {
                Button("当天破 1 亿") { Celebrations.shared.show(.day(max(1, model.today.lanterns.count)), model: model) }
                Button("累计破 10 亿") { Celebrations.shared.show(.lifetime(max(1, model.journey.summits.last { $0.id % 10 != 0 }?.id ?? 1)), model: model) }
                Button("累计破 100 亿") { Celebrations.shared.show(.lifetime(max(10, model.journey.summits.last { $0.id % 10 == 0 }?.id ?? 10)), model: model) }
            }
            Divider()
            Toggle("登录时启动", isOn: Binding(get: { model.launchesAtLogin }, set: { model.setLaunchAtLogin($0) }))
            Toggle("联网更新模型价格", isOn: $model.pricesOnline)
            Divider()
            Button("重新扫描") { model.rescan() }
            Button("退出叠山") { NSApplication.shared.terminate(nil) }
        } label: {
            Image(systemName: "gearshape.fill")
        }
        .menuStyle(.button)
        .buttonStyle(SkyButton())
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("设置")
    }

    private var status: some View {
        Group {
            if let e = model.startError {
                Text(e).help(e)
            } else if let p = model.indexing {
                Text("读取中 \(Int(p * 100))%")
            } else if model.failures > 0 {
                Text("\(model.failures) 个文件暂时读不到")
            } else if let u = model.updated {
                Text(u.formatted(date: .omitted, time: .shortened) + " 更新")
            }
        }
        .font(.caption)
        .foregroundStyle(.white.opacity(0.8))
        .monospacedDigit()
        .lineLimit(1)
    }

    private var hero: some View {
        let t = model.today, n = Format.parts(t.amount.tokens.total)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Rolling(text: n.value, font: Theme.numeral(54, .bold), tracking: -1.5)
                Text(n.unit.isEmpty ? "Token" : n.unit).font(Theme.title(n.unit.isEmpty ? 18 : 22))
                if gained > 0 {
                    Text("+" + Format.text(gained)).font(Theme.numeral(14)).padding(.horizontal, 8).padding(.vertical, 3)
                        .foregroundStyle(Color(red: 0.35, green: 0.14, blue: 0.02))
                        .background(Lantern.flame, in: .capsule)
                        .help("上次打开面板以后新增的用量")
                        .transition(.scale(scale: 0.6).combined(with: .opacity).combined(with: .offset(y: 14)))
                }
            }
            .animation(.snappy, value: t.amount.tokens.total)
            HStack(spacing: 6) {
                if model.hasPrices {
                    Text(Format.money(t.amount.cost)).font(Theme.numeral(15))
                        .help("假如按 API 公开价付费要花多少，不是你的实际花费")
                }
                Text(message).font(.callout).foregroundStyle(.white.opacity(0.92))
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.22), radius: 5, y: 1)
        .lineLimit(1)
    }

    /// What the pointer is on: a quarter of an hour, or a lantern.
    @ViewBuilder private var caption: some View {
        let t = model.today
        if let l = lantern, t.lanterns.indices.contains(l) {
            tip { Text("第 \(l + 1) 亿，\(t.lanterns[l].formatted(date: .omitted, time: .shortened)) 点亮") }
        } else if let h = hovered {
            tip {
                Text(String(format: "%02d:%02d–%02d:%02d", h / 4, h % 4 * 15, (h + 1) / 4, (h + 1) % 4 * 15)).fontWeight(.semibold)
                if t.slots[h].isEmpty { Text("没有用量") }
                ForEach(Client.stack.filter { (t.slots[h][$0] ?? 0) > 0 }) { c in
                    HStack(spacing: 4) {
                        ClientMark(client: c, size: 12, onSky: true)
                        Text("\(c.name) \(Format.compact(t.slots[h][c]!))")
                    }
                }
            }
        }
    }

    private func tip(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 9, content: content)
            .font(.caption).monospacedDigit().lineLimit(1).foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color(red: 0.05, green: 0.07, blue: 0.2).opacity(0.86), in: .capsule)
            .frame(maxWidth: .infinity)
    }

    private var hours: some View {
        ForEach([0, 6, 12, 18, 24], id: \.self) { h in
            Text("\(h)").font(.caption2.weight(.medium)).foregroundStyle(.white.opacity(0.85))
                .position(x: min(Self.size.width - 14, max(12, Self.size.width * CGFloat(h) / 24)), y: Self.size.height - 10)
        }
        .accessibilityHidden(true)
    }

    // MARK: Data

    private func terrain(_ t: Today) -> Terrain {
        Terrain(t.slots.map { s in Client.stack.map { Double(s[$0] ?? 0) } }, layers: Client.stack.count)
    }

    /// Resting places: the open sky right of the figure, filling from the front.
    private var targets: [CGPoint] {
        let spots: [(CGFloat, CGFloat)] = [(368, 72), (302, 84), (424, 92), (338, 110), (388, 122), (276, 118), (436, 60), (322, 58), (358, 138), (246, 132), (430, 134), (298, 142)]
        return model.today.lanterns.indices.map { i in
            if i < spots.count { return CGPoint(x: spots[i].0, y: spots[i].1) }
            return CGPoint(x: 220 + scatter(i, 20) * 226, y: 58 + scatter(i, 21) * 84)
        }
    }

    private func lanterns(_ sky: Sky) -> some View {
        // They set off from the ridge at the present hour; that hour is fixed once they are under way.
        let start = CGPoint(x: Self.size.width * sky.hour.rounded() / 24, y: Self.size.height - Self.water - 20)
        let all = targets.enumerated().map { i, p in
            Afloat(id: i, place: p, size: max(12, 27 - CGFloat(i) * 2), from: launched[i] == nil ? nil : start, wait: launched[i] ?? 0)
        }
        return Group {
            if moves {
                LanternField(lanterns: all, raised: lantern, live: live)
            } else {
                Sketch { ctx, _ in for a in all.reversed() { Lantern.draw(ctx, at: a.place, size: a.size) } }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("今天点亮了 \(all.count) 盏灯，每盏 1 亿 Token")
    }

    private var moves: Bool { !still && model.celebrates }

    private var message: String {
        let t = model.today, now = t.amount.tokens.total
        if now == 0 { return model.indexing == nil ? "今天还没开始" : "正在读取历史会话" }
        if let best = t.previousBest {
            if now > best.total { return "单日新纪录，超过 \(Format.day(best.day))的 \(Format.text(best.total))" }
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
        HStack(spacing: 16) {
            HStack(spacing: 5) {
                ClientMark(client: .codex, size: 13)
                Text("Codex 额度").fontWeight(.semibold)
            }
            ForEach(quota.windows, id: \.minutes) { w in
                let long = w.minutes >= 1440, over = w.resets <= Date()
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text(long ? "\(w.minutes / 1440) 天" : "\(w.minutes / 60) 小时")
                        Spacer(minLength: 0)
                        Text(over ? "已重置" : "\(Int(w.usedPercent.rounded()))%，" + (long ? Format.day(w.resets) : w.resets.formatted(date: .omitted, time: .shortened)) + "重置")
                    }
                    .foregroundStyle(.secondary)
                    Capsule().fill(Theme.track).frame(height: 4).overlay {
                        GeometryReader { g in Capsule().fill(Client.codex.color).frame(width: over ? 0 : g.size.width * min(1, w.usedPercent / 100)) }
                    }
                }
            }
        }
        .font(.caption)
        .monospacedDigit()
        .lineLimit(1)
        .help("截至 \(quota.seen.formatted(date: .abbreviated, time: .shortened)) 的最近一次 Codex 请求")
        .accessibilityElement(children: .combine)
    }
}
