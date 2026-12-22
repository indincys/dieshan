import Foundation

enum Format {
    static let zh = Locale(identifier: "zh_CN")

    /// Chinese units: 1.28 亿, 3,245 万, 9,120.
    static func parts(_ n: Int64) -> (value: String, unit: String) {
        func f(_ x: Double, _ digits: Int) -> String { x.formatted(.number.precision(.fractionLength(digits)).locale(zh)) }
        let x = Double(n)
        // Thresholds sit just under the unit so rounding never shows "10000 万".
        if x >= 99_995_000 {
            let y = x / 1e8
            return (f(y, y < 10 ? 2 : y < 1000 ? 1 : 0), "亿")
        }
        if x >= 9_999.5 {
            let w = x / 1e4
            return (f(w, w < 99.95 ? 1 : 0), "万")
        }
        return (n.formatted(.number.locale(zh)), "")
    }

    static func text(_ n: Int64) -> String {
        let p = parts(n)
        return p.unit.isEmpty ? p.value : p.value + " " + p.unit
    }

    static func compact(_ n: Int64) -> String {
        let p = parts(n)
        return p.value + p.unit
    }

    static func money(_ x: Double) -> String {
        if x > 0, x < 0.01 { return "<$0.01" }
        return "$" + x.formatted(.number.precision(.fractionLength(x < 100 ? 2 : 0)).locale(zh))
    }

    /// A unit price: up to four decimals, without trailing zeros.
    static func rate(_ x: Double) -> String { "$" + x.formatted(.number.precision(.fractionLength(0...4)).locale(zh)) }

    static func percent(_ x: Double?) -> String {
        guard let x else { return "—" }
        if x > 0, x < 0.01 { return "<1%" }
        // Never round something short of everything up to 100%.
        return x >= 1 ? "100%" : (min(0.999, x)).formatted(.percent.precision(.fractionLength(1)).locale(zh))
    }

    static func share(_ part: Int64, _ whole: Int64) -> String { percent(whole > 0 ? Double(part) / Double(whole) : nil) }

    static func duration(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) 分" }
        if minutes >= 6000 { return "\((minutes / 60).formatted(.number.locale(zh))) 小时" }
        return minutes % 60 == 0 ? "\(minutes / 60) 小时" : "\(minutes / 60) 时 \(minutes % 60) 分"
    }

    static func day(_ d: Date) -> String { d.formatted(.dateTime.month().day().locale(zh)) }
    static func dayAndWeekday(_ d: Date) -> String { d.formatted(.dateTime.month().day().weekday().locale(zh)) }

    static func range(_ a: Date, _ b: Date) -> String {
        if a == b { return dayAndWeekday(a) }
        let n = Calendar.current.dateComponents([.day], from: a, to: b).day! + 1
        return "\(day(a))–\(day(b))，\(n) 天"
    }
}
