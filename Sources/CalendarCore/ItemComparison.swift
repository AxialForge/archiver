import Foundation

extension ItemContent {
    /// What counts when comparing. Nil: nothing in it.
    func key(_ t: Text) -> String? {
        guard let v = self[t].map(Self.tidy), !v.isEmpty else { return nil }
        // A whole day has no zone, and an end that is the start says nothing.
        if t == .timeZone, isAllDay { return nil }
        if t == .end, v == self[.start] { return nil }
        // High, medium and low is all that the apps show.
        return t == .priority ? display(.priority) : v
    }

    /// Two items with the same comparable text are the same to the user.
    var comparable: String {
        var lines = Set<String>([kind.rawValue])
        for t in Text.allCases { if let v = key(t) { lines.insert("\(t.rawValue)\u{2}\(v)") } }
        for p in people { if let k = p.key { lines.insert("person\u{2}\(k)\u{2}\(p.isOrganizer)\u{2}\(p.answer)") } }
        for a in alerts { lines.insert("alert\u{2}\(a)") }
        return lines.sorted().joined(separator: "\u{3}")
    }

    /// Title together with its time, or with when it was made. Two items that share one of these are very likely the same.
    var strongKeys: Set<String> {
        guard let title = key(.title)?.lowercased() else { return [] }
        let role = "\(kind.rawValue)\u{2}\(isRepeating)\u{2}\(isDetached)\u{2}\(title)\u{2}"
        return Set([time.map { role + $0.text }, created.map { role + "made \($0 / 1000)" }].compactMap { $0 })
    }

    /// Every value, folded for searching.
    var searchText: String {
        let shown = Text.allCases.compactMap { t in t == .original || t == .timeZone ? nil : display(t) }
        return (shown + people.flatMap { [$0.name, $0.email] }).filter { !$0.isEmpty }.map(Self.fold).joined(separator: "\n")
    }
    static func fold(_ s: String) -> String { tidy(s).split(whereSeparator: \.isWhitespace).joined(separator: " ").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    // MARK: Changes in words

    public struct Change: Equatable, Hashable, Sendable {
        public let title: String, old: String?, new: String?
        /// "Location changed from Room 4 to Room 7"
        public var text: String {
            func line(_ s: String) -> String { s.replacingOccurrences(of: "\n", with: ", ") }
            switch (old, new) {
            case let (o?, n?) where o == n: return "\(title) changed"
            case let (o?, n?): return "\(title) changed from \(line(o)) to \(line(n))"
            case let (nil, n?): return n.isEmpty ? "\(title) added" : "\(title) added: \(line(n))"
            case let (o?, nil): return o.isEmpty ? "\(title) removed" : "\(title) removed: \(line(o))"
            case (nil, nil): return title
            }
        }
    }

    /// What changed from `old` to this, in the order it is shown.
    public func changes(from old: ItemContent) -> [Change] {
        var out: [Change] = []
        for t in Text.allCases where key(t) != old.key(t) {
            let was = old.key(t).flatMap { _ in old.display(t) }, now = key(t).flatMap { _ in display(t) }
            switch t {
            // Start and end are one thing to the reader.
            case .start: out.append(Change(title: "Time", old: old.when, new: when))
            case .end: if key(.start) == old.key(.start) { out.append(Change(title: "Time", old: old.when, new: when)) }
            case .due: out.append(Change(title: "Due date", old: was, new: now))
            case .completed: out.append(isCompleted ? old.isCompleted ? Change(title: "Completion date", old: was, new: now) : Change(title: "Marked as completed", old: nil, new: nil) : Change(title: "Marked as not completed", old: nil, new: nil))
            // The whole text would be too long for a list. It is in the version itself.
            case .notes: out.append(Change(title: "Notes", old: was.map { _ in "" }, new: now.map { _ in "" }))
            default: out.append(Change(title: t.name, old: was, new: now))
            }
        }
        out += Self.changes(old.people, people)
        let before = Set(old.alerts), after = Set(alerts)
        out += before.subtracting(after).sorted().map { Change(title: "Alert", old: Self.alertWords($0), new: nil) }
        out += after.subtracting(before).sorted().map { Change(title: "Alert", old: nil, new: Self.alertWords($0)) }
        return out
    }

    private static func changes(_ old: [Person], _ new: [Person]) -> [Change] {
        func list(_ all: [Person]) -> [(key: String, person: Person)] {
            var seen = Set<String>()
            return all.compactMap { p in p.key.flatMap { k in let k = "\(p.isOrganizer) \(k)"; return seen.insert(k).inserted ? (k, p) : nil } }
        }
        let before = list(old), after = list(new)
        var out: [Change] = []
        for (k, p) in before where !after.contains(where: { $0.key == k }) { out.append(Change(title: p.isOrganizer ? "Organizer" : "Invitation", old: p.display, new: nil)) }
        for (k, p) in after {
            guard let was = before.first(where: { $0.key == k })?.person else { out.append(Change(title: p.isOrganizer ? "Organizer" : "Invitation", old: nil, new: p.display)); continue }
            if was.answer != p.answer { out.append(Change(title: "Answer of \(p.display)", old: was.answerName, new: p.answerName)) }
        }
        return out
    }
}

extension ItemContent.Person {
    /// The email if there is one: the name may come from the reader's own Contacts, and change with them.
    var key: String? {
        let k = email.isEmpty ? ItemContent.fold(name) : email.lowercased()
        return k.isEmpty ? nil : k
    }
}
