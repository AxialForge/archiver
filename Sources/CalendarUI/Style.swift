import AppKit
import CalendarCore
import SwiftUI

/// System colors, so the app follows light, dark, contrast and accent settings by itself.
enum Palette {
    static let warningText = Color(nsColor: NSColor(name: nil) {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: 1, green: 0.8, blue: 0.45, alpha: 1) : NSColor(srgbRed: 0.55, green: 0.3, blue: 0, alpha: 1)
    })
    static let warning = Color.orange.opacity(0.15)
}

extension Date { init(ms: Int64) { self.init(timeIntervalSince1970: Double(ms) / 1000) } }

enum Format {
    static func date(_ d: Date) -> String { date(Int64(d.timeIntervalSince1970 * 1000)) }
    static func moment(_ d: Date) -> String { moment(Int64(d.timeIntervalSince1970 * 1000)) }
    /// "9:32 PM" today, "Fri" this week, then a date.
    static func brief(_ ms: Int64) -> String {
        let d = Date(ms: ms), age = Date().timeIntervalSince(d)
        if Calendar.current.isDateInToday(d) { return d.formatted(date: .omitted, time: .shortened) }
        if age > 0, age < 6 * 86_400 { return d.formatted(.dateTime.weekday(.abbreviated)) }
        return d.formatted(date: .numeric, time: .omitted)
    }
    static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n.formatted()) \(n == 1 ? one : many)" }

    /// "Mar 3" this year, with the year otherwise.
    static func date(_ ms: Int64) -> String {
        let d = Date(ms: ms), isThisYear = Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year)
        return d.formatted(isThisYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
    }
    static func moment(_ ms: Int64) -> String {
        let d = Date(ms: ms), time = d.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(d) { return "Today, \(time)" }
        if Calendar.current.isDateInYesterday(d) { return "Yesterday, \(time)" }
        return "\(date(ms)), \(time)"
    }
}

extension View {
    /// Notes under a form section. macOS would put them on the right.
    func formFooter() -> some View { foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading) }
}

struct Badge: View {
    enum Kind { case good, warning, plain }
    let text: String, kind: Kind
    init(_ text: String, _ kind: Kind) { (self.text, self.kind) = (text, kind) }

    var body: some View {
        Text(text).font(.caption.weight(.medium)).lineLimit(1).fixedSize().padding(.horizontal, 7).padding(.vertical, 2)
            .foregroundStyle(kind == .good ? AnyShapeStyle(.green) : kind == .warning ? AnyShapeStyle(Palette.warningText) : AnyShapeStyle(.secondary))
            .background(kind == .good ? AnyShapeStyle(.green.opacity(0.15)) : kind == .warning ? AnyShapeStyle(Palette.warning) : AnyShapeStyle(.quaternary), in: .capsule)
    }
}

/// A round picture in the calendar's own color.
struct ItemIcon: View {
    let content: ItemContent, color: String?
    var size: CGFloat = 34

    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.42, weight: .medium)).foregroundStyle(.white)
            .frame(width: size, height: size).background((color.flatMap(Color.init(hex:)) ?? .gray).gradient, in: .circle).accessibilityHidden(true)
    }
    private var symbol: String {
        if content.kind == .reminder { return content.isCompleted ? "checkmark" : "circle" }
        return content.isRepeating ? "repeat" : content.isDetached ? "pencil" : "calendar"
    }
}

extension Color {
    /// "#1BADF8"
    init?(hex: String) {
        guard hex.count == 7, hex.hasPrefix("#"), let n = Int(hex.dropFirst(), radix: 16) else { return nil }
        self.init(.sRGB, red: Double(n >> 16) / 255, green: Double(n >> 8 & 255) / 255, blue: Double(n & 255) / 255)
    }
}
