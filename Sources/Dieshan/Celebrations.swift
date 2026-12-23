import AppKit
import SwiftUI
import UsageCore

/// Marks a milestone on screen without getting in the way of whatever is being worked on: a hundred million is a card
/// under the menu bar, a billion fills the sky with lanterns for a few seconds and lets every click through.
@MainActor
final class Celebrations {
    static let shared = Celebrations()
    private var window: NSWindow?
    private var ending: Task<Void, Never>?

    func show(_ m: Milestone, model: AppModel) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        // A small occasion does not cut a great one short.
        if let window, window.ignoresMouseEvents, m.rank == 1 { return }
        close()
        let words = Words(m, model)
        if m.rank == 1 {
            let size = NSSize(width: 360, height: 156), area = screen.visibleFrame
            let card = LanternCard(words: words, sky: Sky(Date())) { [weak self] in
                self?.close()
                WindowKeeper.shared.showStats(model)
            } dismiss: { [weak self] in self?.close() }
            open(card, NSRect(x: area.maxX - size.width - 8, y: area.maxY - size.height - 4, width: size.width, height: size.height), through: false, seconds: 8)
        } else {
            open(LanternSky(words: words, rank: m.rank), screen.frame, through: true, seconds: m.rank == 3 ? 13.5 : 10)
        }
    }

    private func open(_ view: some View, _ frame: NSRect, through: Bool, seconds: Double) {
        let w = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.level = .statusBar
        w.ignoresMouseEvents = through
        w.hidesOnDeactivate = false
        // Follows along between desktops, but stays out of full-screen films and presentations.
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        w.contentView = host
        w.setFrame(frame, display: false)
        w.orderFrontRegardless()
        window = w
        ending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.close() }
        }
    }

    private func close() {
        ending?.cancel()
        window?.close()
        window = nil
    }

    /// What there is to say, all of it counted.
    struct Words {
        var lead: String
        var value: String
        var unit: String
        var detail: String
        /// Where the figure rolls up from: the milestone before this one.
        var from: Int?
        var to: Int?

        func value(at k: Double) -> String {
            guard let from, let to, k < 1 else { return value }
            return (from + Int(Double(to - from) * (1 - pow(1 - max(0, k), 3)))).formatted(.number.locale(Format.zh))
        }

        @MainActor init(_ m: Milestone, _ model: AppModel) {
            let t = model.today, j = model.journey
            switch m {
            case .day(let n):
                lead = n % 10 == 0 ? "今天一天，破" : "今天破了"
                (value, unit) = ("\(n)", "亿")
                (from, to) = (n - 1, n)
                var facts = ["推进 \(Format.duration(t.activeMinutes))", "\(t.projects.count) 个项目"]
                if t.streak > 1 { facts.append("连续 \(t.streak) 天") }
                detail = facts.joined(separator: " · ")
            case .record(let best):
                lead = "单日新纪录"
                (value, unit) = Format.parts(t.amount.tokens.total)
                detail = "超过了之前的 \(Format.text(best))"
            case .lifetime(let n):
                lead = "累计破"
                (value, unit) = ((n * 10).formatted(.number.locale(Format.zh)), "亿")
                let step = n % 10 == 0 ? 10 : 1
                (from, to) = ((n - step) * 10, n * 10)
                let here = j.summits.first { $0.id == n }?.day, before = j.summits.first { $0.id == n - step }?.day
                if let here, let before {
                    let days = Calendar.current.dateComponents([.day], from: before, to: here).day!
                    detail = "这 \(step * 10) 亿用了 " + (days > 0 ? "\(days) 天" : "不到一天") + "，一共点亮 \(j.lanterns.formatted()) 盏灯"
                } else {
                    detail = "一共点亮 \(j.lanterns.formatted()) 盏灯"
                }
            }
        }
    }
}

/// A hundred million: a lantern rises across a small night, the figure turns over and sparks fly.
struct LanternCard: View {
    let words: Celebrations.Words
    let sky: Sky
    /// For pictures: a fixed moment instead of the running clock.
    var moment: Double?
    let open: () -> Void
    let dismiss: () -> Void
    @State private var start = Date()
    @State private var shown = false
    @State private var turned = false
    @State private var over = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let set = moment != nil || still
        Button(action: open) {
            ZStack(alignment: .leading) {
                LinearGradient(gradient: sky.gradient, startPoint: .top, endPoint: .bottom)
                TimelineView(.animation(minimumInterval: 1 / 60, paused: set)) { time in
                    Play(pictured: moment != nil) { stage, size in rise(stage, size, moment ?? (still ? 9 : time.date.timeIntervalSince(start))) }
                }
                if !set { Sheen(every: 3.2, strength: 0.16).allowsHitTesting(false) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(words.lead).font(.callout.weight(.medium))
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Rolling(text: words.value(at: turned || set ? 1 : 0), font: Theme.numeral(52, .bold))
                            .scaleEffect(turned || set ? 1 : 0.86, anchor: .leading)
                        Text(words.unit).font(Theme.title(22))
                    }
                    .shadow(color: Lantern.flame.opacity(turned ? 0.75 : 0), radius: 14)
                    Text(words.detail).font(.caption).opacity(0.92)
                }
                .lineLimit(1)
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                .padding(.leading, 20)
            }
            .overlay(alignment: .topTrailing) {
                if over {
                    Button(action: dismiss) { Image(systemName: "xmark").font(.caption.weight(.bold)) }.buttonStyle(SkyButton()).padding(8).accessibilityLabel("关闭")
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [Color(red: 1, green: 0.88, blue: 0.6).opacity(0.95), .white.opacity(0.15), Lantern.flame.opacity(0.8)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.2)
            }
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(Press())
        .shadow(color: Lantern.flame.opacity(turned ? 0.4 : 0), radius: 11)
        .shadow(color: .black.opacity(0.28), radius: 9, y: 4)
        .padding(12)
        .offset(y: shown || set ? 0 : -150)
        .rotation3DEffect(.degrees(shown || set ? 0 : 38), axis: (1, 0, 0), anchor: .top, perspective: 0.5)
        .opacity(shown || moment != nil ? 1 : 0)
        .onHover { over = $0 }
        .onAppear {
            start = Date()
            withAnimation(still ? .easeOut : .spring(response: 0.55, dampingFraction: 0.68)) { shown = true }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.5).delay(1.45)) { turned = true }
        }
        .task {
            try? await Task.sleep(for: .seconds(7.4))
            withAnimation(.easeIn(duration: 0.4)) { shown = false }
        }
        .help("打开统计")
    }

    private func rise(_ stage: Stage, _ size: CGSize, _ t: Double) {
        let k = min(1, max(0, (t - 0.25) / 1.5)), e = 1 - pow(1 - k, 3)
        let at = CGPoint(x: size.width * 0.8 + sin(t * 1.1) * 3, y: size.height * (1.35 - 0.86 * e) + sin(t * 1.6) * 3), s = t - 1.5
        if s > 0 { stage.rays(at, 170, t * 0.16, 0.2 * min(1, s * 2)) }
        for i in 0..<12 {
            let k = (t * (0.1 + scatter(i, 31) * 0.05) + scatter(i, 32)).truncatingRemainder(dividingBy: 1)
            stage.lantern(CGPoint(x: size.width * (0.46 + scatter(i, 33) * 0.54) + sin(t + Double(i)) * 4, y: size.height * (1.1 - k * 1.2)),
                          6 + scatter(i, 34) * 7, 0.75 * min(1, t))
        }
        stage.embers(size, t, 26, min(1, t))
        stage.ring(at, 120, s / 0.8)
        // Sparks as it comes to rest, and once more after.
        for (w, from) in [0.0, 1.3].enumerated() {
            let q = (s - from) / 1.7
            guard q > 0, q < 1 else { continue }
            for i in 0..<44 {
                let a = scatter(i, 35 + w) * 2 * .pi, far = (30 + scatter(i, 36 + w) * 78) * (1 - pow(1 - q, 3))
                let p = CGPoint(x: at.x + cos(a) * far, y: at.y + sin(a) * far + q * q * 34), r = (1 + scatter(i, 37) * 1.6) * (1 - q * 0.6)
                stage.dot(p, r, RGB(1, 0.72 + scatter(i, 38) * 0.26, 0.45 + scatter(i, 39) * 0.4), 1 - q)
            }
        }
        stage.glow(at, 118, RGB(1, 0.72, 0.3), max(0, 1 - abs(t - 1.7)) * 0.55)
        stage.lantern(at, 62, tilt: sin(t * 1.3) * 0.06)
    }
}

/// A billion: the whole screen fills with lanterns while the figure rolls up and lands. Ten billion adds fireworks.
struct LanternSky: View {
    let words: Celebrations.Words
    let rank: Int
    /// For pictures: a fixed moment instead of the running clock.
    var moment: Double?
    @State private var start = Date()
    @Environment(\.accessibilityReduceMotion) private var still

    private var length: Double { rank == 3 ? 13 : 9.6 }
    /// When the figure lands.
    private let hit = 1.95

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: moment != nil)) { time in
            let t = moment ?? time.date.timeIntervalSince(start)
            let shade = min(1, t / 0.9) * min(1, max(0, (length - t) / 1.3)), since = t - hit
            ZStack {
                LinearGradient(gradient: Sky(hour: 22).gradient, startPoint: .top, endPoint: .bottom).opacity(0.8 * shade)
                if !still {
                    Play(pictured: moment != nil) { stage, size in
                        let center = CGPoint(x: size.width / 2, y: size.height / 2)
                        stars(stage, size, t, shade)
                        meteors(stage, size, t, shade)
                        if since > 0 { stage.rays(center, size.width * 0.5, t * 0.09, (rank == 3 ? 0.2 : 0.15) * shade * min(1, since * 1.5)) }
                        if rank == 3 { fireworks(stage, size, t, shade) }
                        lanterns(stage, size, t, shade)
                        stage.embers(size, t, rank == 3 ? 150 : 90, shade)
                        // The landing: a flash, and rings running outward.
                        if since > 0, since < 0.7 {
                            stage.glow(center, size.height * 0.62, RGB(1, 0.93, 0.74), 0.6 * pow(1 - since / 0.7, 2))
                        }
                        for i in 0..<(rank == 3 ? 3 : 2) { stage.ring(center, size.width * 0.46, (since - Double(i) * 0.2) / 1.5) }
                        burst(stage, center, size, since, shade)
                    }
                }
                figure(t, since, shade)
            }
        }
        .ignoresSafeArea()
        .onAppear { start = Date() }
    }

    private func figure(_ t: Double, _ since: Double, _ shade: Double) -> some View {
        let k = still ? 1 : min(1, max(0, (t - 0.55) / 0.7)), e = 1 + 2.2 * pow(k - 1, 3) + 1.2 * pow(k - 1, 2)
        // It swells as it lands and rings out like something struck.
        let swell = still || since < 0 ? 0 : exp(-since * 4.2) * cos(since * 17) * 0.17
        return VStack(spacing: 6) {
            Text(words.lead).font(Theme.title(34))
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(words.value(at: still ? 1 : (t - 0.55) / (hit - 0.55))).font(Theme.numeral(rank == 3 ? 190 : 150, .bold)).tracking(-4)
                Text(words.unit).font(Theme.title(rank == 3 ? 78 : 62))
            }
            .foregroundStyle(LinearGradient(colors: [Color(red: 1, green: 0.96, blue: 0.82), Color(red: 1, green: 0.74, blue: 0.34)], startPoint: .top, endPoint: .bottom))
            .shadow(color: Lantern.flame.opacity(since > 0 ? 0.55 + 0.4 * exp(-since * 2) : 0), radius: 26)
            .scaleEffect(1 + swell)
            Text(words.detail).font(.title2.weight(.medium)).opacity(still ? 1 : min(1, max(0, since * 2.5))).offset(y: still ? 0 : 14 * (1 - min(1, max(0, since * 2.5))))
        }
        .foregroundStyle(.white)
        .shadow(color: Color(red: 0.1, green: 0.05, blue: 0.25).opacity(0.8), radius: 14)
        .scaleEffect(0.75 + 0.25 * e)
        .opacity(k * shade)
    }

    private func stars(_ stage: Stage, _ size: CGSize, _ t: Double, _ shade: Double) {
        for i in 0..<150 {
            let r = 0.6 + scatter(i, 102) * 1.1, a = (0.35 + 0.65 * abs(sin(t * (0.5 + scatter(i, 103)) + Double(i)))) * shade * 0.8
            stage.dot(CGPoint(x: scatter(i, 100) * size.width + r, y: scatter(i, 101) * size.height * 0.85 + r), r, RGB(1, 1, 1), a)
        }
    }

    private func meteors(_ stage: Stage, _ size: CGSize, _ t: Double, _ shade: Double) {
        for i in 0..<(rank == 3 ? 14 : 8) {
            let k = (t - 0.8 - Double(i) * 0.7 - scatter(i, 110) * 0.4) / 0.95
            guard k > 0, k < 1 else { continue }
            let from = CGPoint(x: size.width * (0.2 + scatter(i, 111) * 0.85), y: size.height * scatter(i, 112) * 0.3), run = size.width * (0.24 + scatter(i, 113) * 0.16)
            func at(_ q: Double) -> CGPoint { CGPoint(x: from.x - run * q, y: from.y + run * 0.45 * q) }
            stage.line(at(max(0, k - 0.4)), at(k), 2.4, RGB(1, 1, 1), sin(k * .pi) * shade, fading: true)
        }
    }

    private func lanterns(_ stage: Stage, _ size: CGSize, _ t: Double, _ shade: Double) {
        let n = rank == 3 ? 130 : 80
        // The far ones first.
        for i in 0..<n {
            let near = pow(Double(i) / Double(n), 1.7), tall = 12 + near * 74
            let speed = size.height * (0.1 + near * 0.13), wait = scatter(i, 41) * length * 0.55 - 1.2
            let y = size.height + tall - (t - wait) * speed
            guard t > wait, y > -tall * 2 else { continue }
            let x = scatter(i, 42) * size.width + sin(t * (0.4 + scatter(i, 43) * 0.4) + Double(i)) * (8 + near * 22)
            // Kept faint where the words are.
            let middle = hypot((x - size.width / 2) / (size.width * 0.27), (y - size.height / 2) / (size.height * 0.27))
            stage.lantern(CGPoint(x: x, y: y), tall, tilt: sin(t * 0.8 + Double(i)) * 0.08,
                          shade * (0.5 + near * 0.5) * (0.92 + 0.08 * sin(t * 4 + Double(i))) * min(1, max(0.05, (middle - 0.55) * 2.2)))
        }
    }

    /// Gold thrown out from the figure as it lands.
    private func burst(_ stage: Stage, _ c: CGPoint, _ size: CGSize, _ s: Double, _ shade: Double) {
        let k = s / 2.4
        guard k > 0, k < 1 else { return }
        for i in 0..<(rank == 3 ? 220 : 130) {
            let a = scatter(i, 120) * 2 * .pi, far = size.height * (0.2 + scatter(i, 121) * 0.62) * (1 - pow(1 - k, 3)), r = (1.2 + scatter(i, 122) * 2.8) * (1 - k * 0.7)
            let p = CGPoint(x: c.x + cos(a) * far * 1.5, y: c.y + sin(a) * far * 0.8 + k * k * size.height * 0.16), glint = 0.6 + 0.4 * sin(s * 22 + Double(i))
            stage.dot(p, r, RGB(1, 0.7 + scatter(i, 123) * 0.28, 0.35 + scatter(i, 124) * 0.5), pow(1 - k, 1.2) * glint * shade)
        }
    }

    private func fireworks(_ stage: Stage, _ size: CGSize, _ t: Double, _ shade: Double) {
        let inks = [RGB(1, 0.8, 0.4), RGB(1, 0.52, 0.42), RGB(0.62, 0.78, 1), RGB(0.55, 0.95, 0.8), RGB(0.95, 0.62, 1)]
        for b in 0..<18 {
            let s = t - 1.5 - Double(b) * 0.52, climb = 0.75, life = b % 4 == 0 ? 3.2 : 2.4
            let c = CGPoint(x: size.width * (0.07 + scatter(b, 51) * 0.86), y: size.height * (0.09 + scatter(b, 52) * 0.3))
            if s > -climb, s <= 0 {
                // The rocket on its way up.
                let k = 1 + s / climb, y = size.height + (c.y - size.height) * (1 - pow(1 - k, 2))
                stage.line(CGPoint(x: c.x, y: y + 60 * (1 - k) + 14), CGPoint(x: c.x, y: y), 2.5, RGB(1, 0.9, 0.65), shade, fading: true)
            }
            guard s > 0, s < life else { continue }
            // Every fourth is a golden willow, wide and slow to fall.
            let willow = b % 4 == 0, k = s / life, reach = size.height * (willow ? 0.27 : 0.14 + scatter(b, 53) * 0.1), spread = 1 - pow(1 - k, 3.2), fall = k * k * reach * (willow ? 1 : 0.4)
            if k < 0.16 { stage.glow(c, reach * 0.8, RGB(1, 1, 1), 0.5 * (1 - k / 0.16) * shade) }
            for i in 0..<(willow ? 84 : 72) {
                let a = Double(i) / (willow ? 84 : 72) * 2 * .pi + scatter(b, 55), far = reach * (0.45 + 0.55 * scatter(i + b * 90, 54))
                func at(_ q: Double, _ drop: Double) -> CGPoint { CGPoint(x: c.x + cos(a) * far * q, y: c.y + sin(a) * far * q + drop) }
                let glint = k > 0.55 ? 0.45 + 0.55 * abs(sin(s * 30 + Double(i) * 2.7)) : 1
                stage.line(at(max(0, spread - (willow ? 0.3 : 0.15)), fall * (willow ? 0.6 : 0.85)), at(spread, fall), willow ? 1.7 : 2.1,
                           willow ? inks[0] : inks[(b + i % 2) % inks.count], shade * pow(1 - k, 1.2) * glint)
            }
        }
    }
}
