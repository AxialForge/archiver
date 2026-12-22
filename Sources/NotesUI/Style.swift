import ArchiverKit
import AppKit
import SwiftUI

/// System colors, so the app follows light, dark, contrast and accent settings by itself.
enum Palette {
    static let warningText = Color(nsColor: NSColor(name: nil) {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: 1, green: 0.8, blue: 0.45, alpha: 1) : NSColor(srgbRed: 0.55, green: 0.3, blue: 0, alpha: 1)
    })
    static let warning = Color.orange.opacity(0.15)
    static let card = Color(nsColor: .quaternarySystemFill)
    static let added = Color.green.opacity(0.18), removed = Color.red.opacity(0.15)
}

extension Date { init(ms: Int64) { self.init(timeIntervalSince1970: Double(ms) / 1000) } }

enum Format {
    static func time(_ ms: Int64) -> String { Date(ms: ms).formatted(date: .omitted, time: .shortened) }
    static func shortDate(_ ms: Int64) -> String { Date(ms: ms).formatted(.dateTime.month(.abbreviated).day()) }
    static func longDate(_ ms: Int64) -> String { Date(ms: ms).formatted(date: .long, time: .omitted) }

    static func day(_ ms: Int64) -> String {
        let d = Date(ms: ms)
        if ms <= 0 { return "Unknown date" }
        if Calendar.current.isDateInToday(d) { return "Today" }
        if Calendar.current.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(date: .complete, time: .omitted)
    }

    /// "9:32 PM" today, "Fri" this week, then a date.
    static func brief(_ ms: Int64) -> String {
        guard ms > 0 else { return "" }
        let d = Date(ms: ms), age = Date().timeIntervalSince(d)
        if Calendar.current.isDateInToday(d) { return time(ms) }
        if age > 0, age < 6 * 86_400 { return d.formatted(.dateTime.weekday(.abbreviated)) }
        return d.formatted(date: .numeric, time: .omitted)
    }

    static func moment(_ ms: Int64) -> String {
        let d = Date(ms: ms)
        if Calendar.current.isDateInToday(d) { return "Today, \(time(ms))" }
        if Calendar.current.isDateInYesterday(d) { return "Yesterday, \(time(ms))" }
        return d.formatted(date: .abbreviated, time: .shortened)
    }

    static func length(_ seconds: Double) -> String {
        guard seconds > 0 else { return "" }
        return Duration.seconds(seconds.rounded()).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
    }

    static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n.formatted()) \(n == 1 ? one : many)" }
}

extension View {
    /// Notes under a form section. macOS would put them on the right.
    func formFooter() -> some View { foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading) }
}

struct Badge: View {
    enum Kind { case good, warning, plain }
    let text: String, kind: Kind
    init(text: String, isGood: Bool) { self.init(text, isGood ? .good : .warning) }
    init(_ text: String, _ kind: Kind) { (self.text, self.kind) = (text, kind) }

    var body: some View {
        Text(text).font(.caption.weight(.medium)).padding(.horizontal, 7).padding(.vertical, 2)
            .foregroundStyle(kind == .good ? AnyShapeStyle(.green) : kind == .warning ? AnyShapeStyle(Palette.warningText) : AnyShapeStyle(.secondary))
            .background(kind == .good ? AnyShapeStyle(.green.opacity(0.15)) : kind == .warning ? AnyShapeStyle(Palette.warning) : AnyShapeStyle(.quaternary), in: .capsule)
    }
}
