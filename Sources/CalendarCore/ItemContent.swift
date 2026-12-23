import Foundation

/// What an event or a reminder says. Comparing is in `ItemComparison.swift`.
public struct ItemContent: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case event, reminder }

    public enum Text: String, Codable, CodingKeyRepresentable, CaseIterable, Sendable {
        case title
        /// These are read with `Moment`. For whole days, `end` is the last day itself.
        case start, end, due
        /// For one changed date of a repeating event: the date it had in the series.
        case original
        case timeZone
        /// As in `Repeats`, one rule per line.
        case repeats
        /// A date, or "yes" if Reminders does not say when.
        case completed
        /// 1 to 9. 1 is the highest.
        case priority
        /// "tentative" or "canceled". Nothing for the usual ones.
        case status
        case location, url, notes

        public var name: String {
            switch self {
            case .title: "Title"
            case .start: "Starts"
            case .end: "Ends"
            case .due: "Due"
            case .original: "Usual date"
            case .timeZone: "Time zone"
            case .repeats: "Repeats"
            case .completed: "Completed"
            case .priority: "Priority"
            case .status: "Status"
            case .location: "Location"
            case .url: "Link"
            case .notes: "Notes"
            }
        }
    }

    /// Someone who is invited, or who sent the invitation.
    public struct Person: Codable, Equatable, Hashable, Sendable {
        public var name: String, email: String
        /// "accepted", "declined", "tentative", "delegated", or nothing while there is no answer.
        public var answer: String
        public var isOrganizer: Bool
        public init(name: String = "", email: String = "", answer: String = "", isOrganizer: Bool = false) { (self.name, self.email, self.answer, self.isOrganizer) = (name, email, answer, isOrganizer) }

        public var display: String { name.isEmpty ? email : name }
        public var answerName: String {
            switch answer {
            case "accepted": "accepted"
            case "declined": "declined"
            case "tentative": "maybe"
            case "delegated": "sent someone else"
            default: "no answer"
            }
        }
    }

    public var kind: Kind
    public var texts: [Text: String]
    public var people: [Person]
    /// "-900" is 15 minutes before, a date is a fixed time, "arrive:Office" and "leave:Office" depend on the place.
    public var alerts: [String]
    /// When it was made, in Unix milliseconds. It helps to tell two alike apart, and is not part of what is compared.
    public var created: Int64?

    public init(_ kind: Kind, texts: [Text: String] = [:], people: [Person] = [], alerts: [String] = [], created: Int64? = nil) {
        (self.kind, self.texts, self.people, self.alerts, self.created) = (kind, texts.filter { !$0.value.isEmpty }, people, alerts, created)
    }

    public subscript(_ t: Text) -> String? {
        get { texts[t] }
        set { texts[t] = newValue?.isEmpty == true ? nil : newValue }
    }

    public var title: String { self[.title].map(Self.tidy).flatMap { $0.isEmpty ? nil : $0 } ?? "No title" }
    /// The day an event begins, or a reminder is due.
    public var time: Moment? { Moment(kind == .event ? self[.start] : self[.due] ?? self[.start]) }
    public var isAllDay: Bool { time?.isDay ?? false }
    public var isRepeating: Bool { self[.repeats] != nil }
    /// One date of a repeating event that was changed on its own.
    public var isDetached: Bool { self[.original] != nil }
    public var isCompleted: Bool { self[.completed] != nil }

    /// "Mar 5, 2026, 9:00 AM to 10:00 AM"
    public var when: String? { time.map { Moment.words(from: $0, to: Moment(self[.end])) } }

    public func display(_ t: Text) -> String? {
        guard let v = self[t] else { return nil }
        switch t {
        case .start, .end, .due, .original: return Moment(v)?.words ?? v
        case .completed: return v == "yes" ? "Yes" : Moment(v)?.words ?? v
        case .repeats: return Repeats.words(v)
        case .timeZone: return v.replacingOccurrences(of: "_", with: " ")
        case .priority: return Int(v).map { $0 < 5 ? "High" : $0 == 5 ? "Medium" : "Low" } ?? v
        case .status: return v.prefix(1).uppercased() + v.dropFirst()
        case .title, .location, .url, .notes: return Self.tidy(v)
        }
    }

    public static func alertWords(_ a: String) -> String {
        for (start, word) in [("arrive:", "When arriving at "), ("leave:", "When leaving ")] where a.hasPrefix(start) { return word + a.dropFirst(start.count) }
        if let m = Moment(a) { return m.words }
        guard let s = Int(a) else { return a }
        if s == 0 { return "At the time" }
        let n = abs(s), (count, unit) = n % 604_800 == 0 ? (n / 604_800, "week") : n % 86_400 == 0 ? (n / 86_400, "day") : n % 3600 == 0 ? (n / 3600, "hour") : ((n + 30) / 60, "minute")
        return "\(count) \(unit)\(count == 1 ? "" : "s") \(s < 0 ? "before" : "after")"
    }

    static func tidy(_ s: String) -> String {
        s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
    }
}
