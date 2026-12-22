import CryptoKit
import Foundation

extension CardContent.Entry {
    /// What counts when comparing. Nil: nothing in it.
    var valueKey: String? {
        let key: String
        switch kind {
        case .phone: key = CardText.phoneKey(value)
        case .email: key = CardText.clean(value).lowercased()
        case .url:
            let u = CardText.clean(value)
            key = u.hasSuffix("/") ? String(u.dropLast()) : u
        case .date: key = CardText.dateKey(value)
        case .relation: key = CardText.clean(value)
        case .address, .social, .chat:
            // Contacts fills in the country's code by itself, and social links from the user name.
            let left = Part.allCases.filter { $0 != .isoCountry && !($0 == .link && parts[.user] != nil) }
                .compactMap { p in parts[p].map(CardText.clean).flatMap { $0.isEmpty ? nil : "\(p.rawValue)=\(p == .service ? $0.lowercased() : $0)" } }
            guard left.contains(where: { !$0.hasPrefix("service=") }) else { return nil }
            key = left.joined(separator: "\u{1}")
        }
        return key.isEmpty ? nil : key
    }
    var labelKey: String { labelName.lowercased() }
}

extension CardContent {
    /// Two cards with the same comparable text are the same to the user. The photo is compared separately.
    var comparable: String {
        var lines = Set<String>()
        if isCompany { lines.insert("company") }
        for t in Text.allCases { if let v = key(t) { lines.insert("\(t.rawValue)\u{2}\(v)") } }
        for e in entries { if let v = e.valueKey { lines.insert("\(e.kind.rawValue)\u{2}\(e.labelKey)\u{2}\(v)") } }
        return lines.sorted().joined(separator: "\u{3}")
    }

    func key(_ t: Text) -> String? {
        guard let v = texts[t].map({ t == .birthday ? CardText.dateKey($0) : CardText.clean($0) }), !v.isEmpty else { return nil }
        return v
    }

    /// Name together with each number and email. Two cards that share one of these are very likely the same person's.
    var strongKeys: Set<String> {
        let name = [Text.given, .family, .organization].map { key($0)?.lowercased() ?? "" }.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return [] }
        return Set(entries.filter { $0.kind == .phone || $0.kind == .email }.compactMap { e in e.valueKey.map { "\(name)\u{2}\($0)" } })
    }

    /// Every value, folded for searching, and the digits of every number.
    var searchText: String {
        var lines = Text.allCases.compactMap(display)
        lines.append(displayName)
        for e in entries {
            lines.append(e.display.replacingOccurrences(of: "\n", with: " "))
            if e.kind == .phone { lines.append(CardText.phoneKey(e.value).filter(\.isNumber)) }
        }
        return lines.map(Self.fold).joined(separator: "\n")
    }
    static func fold(_ s: String) -> String { CardText.clean(s).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    /// The first card, with whatever only the others have.
    static func combined(_ cards: [CardContent]) -> CardContent? {
        guard var out = cards.first else { return nil }
        var seen = Set<String>()
        out.entries = cards.flatMap(\.entries).filter { e in e.valueKey.map { seen.insert("\(e.kind.rawValue)\u{2}\($0)").inserted } ?? false }
        for c in cards.dropFirst() {
            // A name goes together: half of one and half of another would be nobody's.
            let hasName = [Text.given, .family].contains { out.key($0) != nil }
            for t in Text.allCases where out.key(t) == nil && !(hasName && t.isPartOfName) { out.texts[t] = c.texts[t] }
            out.photo = out.photo ?? c.photo
        }
        return out
    }

    // MARK: Changes in words

    public struct Change: Equatable, Hashable, Sendable {
        public let title: String, old: String?, new: String?
        /// "Mobile number changed from (216) 555-0142 to (216) 555-0199"
        public var text: String {
            func line(_ s: String) -> String { s.replacingOccurrences(of: "\n", with: ", ") }
            switch (old, new) {
            case let (o?, n?) where o == n: return "\(title) changed" // in a part that is not shown
            case let (o?, n?): return "\(title) changed from \(line(o)) to \(line(n))"
            case let (nil, n?): return n.isEmpty ? "\(title) added" : "\(title) added: \(line(n))"
            case let (o?, nil): return o.isEmpty ? "\(title) removed" : "\(title) removed: \(line(o))"
            case (nil, nil): return "\(title) changed"
            }
        }
    }

    /// What changed from `old` to this card, in the order of the card.
    public func changes(from old: CardContent) -> [Change] {
        var out: [Change] = []
        if isCompany != old.isCompany { out.append(Change(title: "Card type", old: old.isCompany ? "company" : "person", new: isCompany ? "company" : "person")) }
        for t in Text.allCases where key(t) != old.key(t) { out.append(Change(title: t.name, old: old.key(t).flatMap { _ in old.display(t) }, new: key(t).flatMap { _ in display(t) })) }
        for kind in Entry.Kind.allCases { out += Self.changes(kind, old.entries, entries) }
        if photoNotLoaded != true, old.photoNotLoaded != true, photo != old.photo {
            out.append(Change(title: "Photo", old: old.photo == nil || photo != nil ? nil : "", new: photo == nil || old.photo != nil ? nil : ""))
        }
        return out
    }

    private static func changes(_ kind: Entry.Kind, _ old: [Entry], _ new: [Entry]) -> [Change] {
        struct Key: Hashable { let label: String, value: String }
        func list(_ entries: [Entry]) -> [(key: Key, entry: Entry)] {
            var seen = Set<Key>()
            return entries.compactMap { e in
                guard e.kind == kind, let v = e.valueKey else { return nil }
                let k = Key(label: e.labelKey, value: v)
                return seen.insert(k).inserted ? (k, e) : nil
            }
        }
        let before = list(old), after = list(new)
        let beforeKeys = Set(before.map(\.key)), afterKeys = Set(after.map(\.key))
        var gone = before.filter { !afterKeys.contains($0.key) }, came = after.filter { !beforeKeys.contains($0.key) }
        var out: [Change] = []
        // The same value under another label.
        for c in came {
            guard let g = gone.firstIndex(where: { $0.key.value == c.key.value }) else { continue }
            let value = c.entry.display.replacingOccurrences(of: "\n", with: ", ")
            out.append(Change(title: "Label of \(value)", old: gone[g].entry.labelName.isEmpty ? "none" : gone[g].entry.labelName, new: c.entry.labelName.isEmpty ? "none" : c.entry.labelName))
            gone.remove(at: g)
            came.removeAll { $0.key == c.key }
        }
        // One out and one in under the same label is a change. With more it would be a guess which became which.
        for label in Set(gone.map(\.key.label)).sorted() {
            let g = gone.filter { $0.key.label == label }, c = came.filter { $0.key.label == label }
            guard g.count == 1, c.count == 1 else { continue }
            out.append(Change(title: c[0].entry.title, old: g[0].entry.display, new: c[0].entry.display))
            gone.removeAll { $0.key == g[0].key }
            came.removeAll { $0.key == c[0].key }
        }
        out += gone.map { Change(title: $0.entry.title, old: $0.entry.display, new: nil) }
        out += came.map { Change(title: $0.entry.title, old: nil, new: $0.entry.display) }
        return out
    }
}

private extension CardContent.Text {
    var isPartOfName: Bool { [.prefix, .given, .middle, .family, .suffix, .phoneticGiven, .phoneticMiddle, .phoneticFamily].contains(self) }
}
