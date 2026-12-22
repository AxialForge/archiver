import AppKit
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

/// The photo, or initials.
struct Avatar: View {
    let name: String, isCompany: Bool, photo: String?
    var size: CGFloat = 34
    @Environment(AppModel.self) private var model
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Circle().fill(Color.gray.gradient)
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() } else if !isCompany, let initials {
                Text(initials).font(.system(size: size * 0.4, weight: .medium, design: .rounded))
            } else { Image(systemName: isCompany ? "building.2.fill" : "person.fill").font(.system(size: size * 0.42)) }
        }
        .foregroundStyle(.white).frame(width: size, height: size).clipShape(.circle).accessibilityHidden(true)
        .task(id: photo) { image = if let photo { await model.photo(photo) } else { nil } }
    }

    private var initials: String? {
        guard !name.contains("@") else { return nil }
        let words = name.split(separator: " ").compactMap(\.first).filter(\.isLetter)
        return words.isEmpty ? nil : String((words.count > 2 ? [words[0], words[words.count - 1]] : words)).uppercased()
    }
}
