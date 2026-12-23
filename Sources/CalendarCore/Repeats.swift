import Foundation

/// How something repeats, as the text that calendar files use: "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE".
public enum Repeats {
    static let days = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]
    private static let dayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    /// Always in the same order, so that the same rule is the same text. `weekStart` is 1 for Sunday, 0 for not set.
    public static func text(frequency: String, interval: Int, weekStart: Int = 0, days: [(day: Int, week: Int)] = [], monthDays: [Int] = [], yearDays: [Int] = [], weeks: [Int] = [], months: [Int] = [],
                            positions: [Int] = [], count: Int? = nil, until: String? = nil) -> String {
        var parts = ["FREQ=\(frequency)"]
        if interval > 1 { parts.append("INTERVAL=\(interval)") }
        func list(_ name: String, _ n: [Int]) { if !n.isEmpty { parts.append("\(name)=" + n.sorted().map(String.init).joined(separator: ",")) } }
        list("BYMONTH", months); list("BYWEEKNO", weeks); list("BYYEARDAY", yearDays); list("BYMONTHDAY", monthDays)
        let named = days.filter { (1...7).contains($0.day) }.sorted { ($0.week, $0.day) < ($1.week, $1.day) }
        if !named.isEmpty { parts.append("BYDAY=" + named.map { ($0.week == 0 ? "" : "\($0.week)") + Self.days[$0.day - 1] }.joined(separator: ",")) }
        list("BYSETPOS", positions)
        if let count { parts.append("COUNT=\(count)") } else if let until { parts.append("UNTIL=" + until.filter { $0 != "-" && $0 != ":" }) }
        if (1...7).contains(weekStart), interval > 1, frequency == "WEEKLY" { parts.append("WKST=\(Self.days[weekStart - 1])") }
        return parts.joined(separator: ";")
    }

    static func parts(_ rule: String) -> [String: String] {
        Dictionary(rule.split(separator: ";").compactMap { p in p.firstIndex(of: "=").map { (String(p[..<$0]), String(p[p.index(after: $0)...])) } }, uniquingKeysWith: { a, _ in a })
    }

    /// "Every 2 weeks on Monday and Wednesday". Whatever it has no words for stays as it is written.
    public static func words(_ rules: String) -> String { rules.split(separator: "\n").map { one(String($0)) }.joined(separator: ", and ") }

    private static func one(_ rule: String) -> String {
        let p = parts(rule), n = Int(p["INTERVAL"] ?? "1") ?? 1
        guard let unit = ["DAILY": "day", "WEEKLY": "week", "MONTHLY": "month", "YEARLY": "year"][p["FREQ"] ?? ""],
              Set(p.keys).isSubset(of: ["FREQ", "INTERVAL", "BYDAY", "BYMONTHDAY", "BYMONTH", "COUNT", "UNTIL", "WKST"]) else { return rule }
        var out = n == 1 ? "Every \(unit)" : "Every \(n) \(unit)s", on: [String] = []
        for d in (p["BYDAY"] ?? "").split(separator: ",") {
            guard let i = days.firstIndex(of: String(d.suffix(2))) else { return rule }
            let week = d.dropLast(2)
            guard week.isEmpty || Int(week) != nil else { return rule }
            on.append(week.isEmpty ? dayNames[i] : "the \(ordinal(Int(week)!)) \(dayNames[i])")
        }
        for d in (p["BYMONTHDAY"] ?? "").split(separator: ",") {
            guard let d = Int(d) else { return rule }
            on.append(d == -1 ? "the last day" : d < 0 ? "the \(ordinal(d)) day" : "the \(ordinal(d))")
        }
        if !on.isEmpty { out += " on \(list(on))" }
        let months = (p["BYMONTH"] ?? "").split(separator: ",").compactMap { Int($0) }.filter { (1...12).contains($0) }
        if !months.isEmpty { out += " in \(list(months.map { Moment.months[$0 - 1] }))" }
        if let c = p["COUNT"] { out += c == "1" ? ", once" : ", \(c) times" }
        if let u = p["UNTIL"], u.count >= 8 {
            let c = Array(u), day = "\(String(c[0..<4]))-\(String(c[4..<6]))-\(String(c[6..<8]))", time = c.count >= 15 ? "T\(String(c[9..<11])):\(String(c[11..<13])):\(String(c[13..<15]))" + (c.count > 15 ? "Z" : "") : ""
            if let end = Moment(day + time), let shown = Moment(Moment.day(end.date())) { out += ", until \(shown.words)" }
        }
        return out
    }

    private static func ordinal(_ n: Int) -> String {
        if n < 0 { return n == -1 ? "last" : "\(ordinal(-n)) to last" }
        if (11...13).contains(n % 100) { return "\(n)th" }
        return "\(n)" + ([1: "st", 2: "nd", 3: "rd"][n % 10] ?? "th")
    }
    static func list(_ s: [String]) -> String { s.count < 2 ? s.first ?? "" : s.dropLast().joined(separator: ", ") + " and " + s.last! }
}
