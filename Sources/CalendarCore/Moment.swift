import Foundation

/// A point in time the way a calendar means it. Kept as text, so that travelling to another time zone changes nothing:
/// "2026-03-05" is a whole day, "2026-03-05T19:00:00" is that time wherever you are, and with a Z it is one exact moment.
public struct Moment: Equatable, Sendable {
    public let text: String
    private let year: Int, month: Int, day: Int, seconds: Int

    public init?(_ text: String?) {
        guard let text, text.utf8.allSatisfy({ $0 < 128 }) else { return nil }
        let halves = text.split(separator: "T", omittingEmptySubsequences: false), d = halves[0].split(separator: "-").compactMap { Int($0) }
        guard halves.count < 3, halves[0].count == 10, d.count == 3, (1...12).contains(d[1]), (1...31).contains(d[2]) else { return nil }
        var seconds = 0
        if halves.count == 2 {
            let time = halves[1].hasSuffix("Z") ? halves[1].dropLast() : halves[1], t = time.split(separator: ":").compactMap { Int($0) }
            guard time.count == 8, t.count == 3, (0...23).contains(t[0]), (0...59).contains(t[1]), (0...59).contains(t[2]) else { return nil }
            seconds = t[0] * 3600 + t[1] * 60 + t[2]
        }
        (self.text, year, month, day, self.seconds) = (text, d[0], d[1], d[2], seconds)
    }

    public var isDay: Bool { text.count == 10 }
    public var isExact: Bool { text.hasSuffix("Z") }

    static func calendar(_ zone: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }
    static let utc = TimeZone(identifier: "UTC")!

    /// `zone` counts only for whole days and for times without a zone of their own.
    public func date(in zone: TimeZone = .current) -> Date {
        let parts = DateComponents(year: year, month: month, day: day, hour: seconds / 3600, minute: seconds / 60 % 60, second: seconds % 60)
        return Self.calendar(isExact ? Self.utc : zone).date(from: parts) ?? .distantPast
    }
    /// Unix milliseconds.
    public func milliseconds(in zone: TimeZone = .current) -> Int64 { Int64(date(in: zone).timeIntervalSince1970 * 1000) }

    public static func day(_ d: Date, in zone: TimeZone = .current) -> String {
        let p = calendar(zone).dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", p.year!, p.month!, p.day!)
    }
    /// The time on the wall, without saying where.
    public static func anywhere(_ d: Date, in zone: TimeZone = .current) -> String {
        let p = calendar(zone).dateComponents([.hour, .minute, .second], from: d)
        return day(d, in: zone) + String(format: "T%02d:%02d:%02d", p.hour!, p.minute!, p.second!)
    }
    public static func exact(_ d: Date) -> String { anywhere(d, in: utc) + "Z" }

    // MARK: Words

    public var words: String { isDay ? dayWords : "\(Self.dayWords(date())), \(timeWords)" }
    private var dayWords: String { Self.dayWords(date()) }
    private var timeWords: String { date().formatted(date: .omitted, time: .shortened) }
    private static func dayWords(_ d: Date) -> String {
        let p = calendar(.current).dateComponents([.year, .month, .day], from: d)
        return "\(months[p.month! - 1].prefix(3)) \(p.day!), \(p.year!)"
    }
    static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]

    /// "Mar 5, 2026, 9:00 AM to 10:00 AM"
    public static func words(from start: Moment, to end: Moment?) -> String {
        guard let end, end.text != start.text else { return start.words }
        if !start.isDay, !end.isDay, start.dayWords == end.dayWords { return "\(start.words) to \(end.timeWords)" }
        return "\(start.words) to \(end.words)"
    }
}
