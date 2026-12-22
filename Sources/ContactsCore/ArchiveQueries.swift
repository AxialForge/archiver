import Foundation

/// Everything the app reads.
extension Archive {
    public enum State: String, Sendable, Equatable { case present, missing, away, deleted }

    /// One row in a list: a person, from all accounts together.
    public struct Person: Identifiable, Equatable, Sendable {
        public let id: Int64, name: String, sortName: String, subtitle: String, isCompany: Bool, photo: String?
        public let state: State
        /// Since when it is in this state.
        public let since: Int64
        public let accounts: [String]
    }

    /// The card in one account.
    public struct AccountCard: Equatable, Sendable, Identifiable {
        public let id: Int64, account: String, content: CardContent, state: State, since: Int64
    }

    public struct TimelineEntry: Identifiable, Equatable, Sendable {
        public enum Kind: String, Sendable { case first, added, changed, deleted, returned, moved }
        /// The newest event in it.
        public let id: Int64
        public let at: Int64, kind: Kind
        /// Plain words, one per change.
        public let lines: [String]
        /// The card as it was then, once per account. Accounts with the same content are one.
        public let cards: [AccountCard]
    }

    public struct Detail: Equatable, Sendable {
        public let person: Person
        public let cards: [AccountCard]
        /// Newest first.
        public let timeline: [TimelineEntry]
    }

    public struct Recent: Identifiable, Equatable, Sendable {
        public let id: Int64, person: Int64, name: String, at: Int64, kind: TimelineEntry.Kind, lines: [String]
    }

    public struct Hit: Identifiable, Equatable, Sendable {
        public let person: Person
        /// The old value that matched, if no current one does.
        public let oldValue: String?
        public var id: Int64 { person.id }
        public init(person: Person, oldValue: String?) { (self.person, self.oldValue) = (person, oldValue) }
    }

    public struct Status: Equatable, Sendable {
        /// The first good check. Nothing before it can be known.
        public let historyStart: Int64?
        public let lastGoodCheck: Int64?
        public let lastNote: String?
        public let missing: Int
        /// Versions after the first one of each card.
        public let earlierVersions: Int
        public let photos: Int
        /// Everyone who has not been deleted.
        public let people: Int
    }

    public struct Run: Identifiable, Equatable, Sendable { public let id: Int64, trigger: String, startedAt: Int64, status: String, note: String?, added: Int, changed: Int, deleted: Int, returned: Int }

    public func lastRun() throws -> Run? { try runs(limit: 1).first }

    /// Newest first.
    public func runs(limit: Int) throws -> [Run] {
        try db.rows("SELECT id, trigger, started_at, status, note, added, changed, deleted, returned FROM run ORDER BY id DESC LIMIT ?", [.int(Int64(limit))]) {
            Run(id: $0.int(0), trigger: $0.text(1) ?? "", startedAt: $0.int(2), status: $0.text(3) ?? "", note: $0.text(4), added: Int($0.int(5)), changed: Int($0.int(6)), deleted: Int($0.int(7)), returned: Int($0.int(8)))
        }
    }

    public func status() throws -> Status {
        Status(historyStart: try db.first("SELECT MIN(at) FROM event") { $0.optionalInt(0) } ?? nil,
               lastGoodCheck: try db.first("SELECT MAX(started_at) FROM run WHERE status = 'ok'") { $0.optionalInt(0) } ?? nil,
               lastNote: try lastRun()?.note,
               missing: Int(try db.integer("SELECT COUNT(DISTINCT person_id) FROM card WHERE state = 'missing'")),
               earlierVersions: Int(try db.integer("SELECT COUNT(*) FROM event WHERE kind = 'changed'")), photos: try db.photos().count,
               people: Int(try db.integer("SELECT COUNT(DISTINCT person_id) FROM card WHERE state <> 'deleted'")))
    }

    // MARK: Lists

    private struct Row { let person: Int64, card: AccountCard }

    private func rows(person: Int64? = nil) throws -> [Row] {
        try db.rows("""
            SELECT c.person_id, c.id, COALESCE(a.name, ''), v.content, c.state, c.state_since
            FROM card c LEFT JOIN account a ON a.id = c.account_id JOIN version v ON v.id = (SELECT MAX(id) FROM version WHERE card_id = c.id)
            \(person == nil ? "" : "WHERE c.person_id = ?") ORDER BY c.id
            """, person.map { [.int($0)] } ?? []) { r in
            Row(person: r.int(0), card: AccountCard(id: r.int(1), account: r.text(2) ?? "", content: try Archive.decode(r.text(3)), state: State(rawValue: r.text(4) ?? "") ?? .present, since: r.int(5)))
        }
    }

    private static let order: [State] = [.present, .missing, .away, .deleted]

    private func person(_ id: Int64, _ cards: [AccountCard]) -> Person {
        // One copy that is still there makes the person present.
        let state = Self.order.first { s in cards.contains { $0.state == s } } ?? .deleted
        let live = cards.filter { $0.state == state }
        let best = live.first { $0.content.displayName != "No name" } ?? live[0]
        let c = best.content, name = c.displayName
        let job = [c.display(.jobTitle), c.display(.organization)].compactMap { $0 }.filter { $0 != name }.joined(separator: ", ")
        let subtitle = [job, c.entries.first { $0.kind == .phone }?.display ?? "", c.entries.first { $0.kind == .email }?.display ?? ""].first { !$0.isEmpty && $0 != name } ?? ""
        var seen = Set<String>()
        return Person(id: id, name: name, sortName: c.sortName, subtitle: subtitle, isCompany: c.isCompany, photo: live.compactMap(\.content.photo).first,
                      state: state, since: live.map(\.since).max() ?? 0, accounts: live.map(\.account).filter { !$0.isEmpty && seen.insert($0).inserted })
    }

    public func people() throws -> [Person] {
        Dictionary(grouping: try rows(), by: \.person).map { person($0.key, $0.value.map(\.card)) }
            .sorted { let c = $0.sortName.localizedStandardCompare($1.sortName); return c == .orderedSame ? $0.id < $1.id : c == .orderedAscending }
    }

    /// One card per person for exporting, sorted by name. Someone in two accounts becomes one card with everything on it, as Contacts shows them.
    func exportCards(_ which: VCardExporter.Choice.Who) throws -> [CardContent] {
        let cards = Dictionary(grouping: try rows(), by: \.person).mapValues { $0.map(\.card) }
        return try people().filter { which == .everyone || ($0.state == .deleted) == (which == .deleted) }
            .compactMap { p in cards[p.id].flatMap { CardContent.combined($0.filter { $0.state == p.state }.map(\.content)) } }
    }

    // MARK: One person

    private struct Event { let id: Int64, card: Int64, at: Int64, kind: String, version: Int64?, detail: String? }
    private struct Version { let id: Int64, card: Int64, content: CardContent }

    private func events(_ filter: String, _ values: [SQLValue]) throws -> [Event] {
        try db.rows("SELECT e.id, e.card_id, e.at, e.kind, e.version_id, e.detail FROM event e JOIN card c ON c.id = e.card_id \(filter)", values) {
            Event(id: $0.int(0), card: $0.int(1), at: $0.int(2), kind: $0.text(3) ?? "", version: $0.optionalInt(4), detail: $0.text(5))
        }
    }

    public func detail(of id: Int64) throws -> Detail? {
        let cards = try rows(person: id).map(\.card)
        guard !cards.isEmpty else { return nil }
        let events = try events("WHERE c.person_id = ? ORDER BY e.at, e.id", [.int(id)])
        let versions = Dictionary(grouping: try db.rows("SELECT v.id, v.card_id, v.content FROM version v JOIN card c ON c.id = v.card_id WHERE c.person_id = ? ORDER BY v.id", [.int(id)]) {
            Version(id: $0.int(0), card: $0.int(1), content: try Archive.decode($0.text(2)))
        }, by: \.card)
        let accounts = Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0.account) }), hasCopies = cards.count > 1

        /// The cards after everything up to `last` had happened.
        func asOf(_ last: Int) -> [AccountCard] {
            var version: [Int64: Int64] = [:], deleted: [Int64: Int64] = [:], since: [Int64: Int64] = [:]
            for e in events[...last] {
                if let v = e.version { version[e.card] = max(v, version[e.card] ?? 0) }
                if e.kind == "deleted" { deleted[e.card] = e.at } else if e.kind == "returned" || e.kind == "added" || e.kind == "first" { deleted[e.card] = nil }
                since[e.card] = e.at
            }
            // A photo that finished loading belongs to the version before it.
            for e in events[(last + 1)...] where e.kind == "completed" {
                guard let v = version[e.card], let list = versions[e.card], let i = list.firstIndex(where: { $0.id == v }), i + 1 < list.count, list[i + 1].id == e.version else { continue }
                version[e.card] = e.version
            }
            var out: [AccountCard] = []
            for c in cards {
                guard let v = version[c.id], let content = versions[c.id]?.first(where: { $0.id == v })?.content else { continue }
                let isDeleted = deleted[c.id] != nil
                if isDeleted, deleted.count < version.count { continue }
                if let twin = out.firstIndex(where: { $0.content.comparable == content.comparable && $0.content.photo == content.photo }) {
                    let names = [out[twin].account, c.account].filter { !$0.isEmpty }
                    out[twin] = AccountCard(id: out[twin].id, account: Set(names).count > 1 ? names.joined(separator: " and ") : names.first ?? "", content: content, state: out[twin].state, since: out[twin].since)
                } else {
                    out.append(AccountCard(id: c.id, account: c.account, content: content, state: isDeleted ? .deleted : .present, since: since[c.id] ?? 0))
                }
            }
            return out
        }

        var timeline: [TimelineEntry] = [], alive = Set<Int64>(), start = 0
        while start < events.count {
            // Everything one check noticed about this person is one entry per kind.
            var end = start
            while end + 1 < events.count, events[end + 1].at == events[start].at { end += 1 }
            let batch = events[start...end], wasKnown = start > 0
            let shown = asOf(end)
            for kind in TimelineEntry.Kind.allCasesInOrder {
                let some = batch.filter { $0.kind == kind.rawValue }
                guard !some.isEmpty else { continue }
                for e in some { if kind == .deleted { alive.remove(e.card) } else { alive.insert(e.card) } }
                var lines: [(text: String, accounts: [String])] = []
                // Two accounts often write one number differently.
                func plain(_ s: String) -> String { s.replacingOccurrences(of: "+1", with: "").filter { $0.isLetter || $0.isNumber } }
                for e in some {
                    for text in words(for: e, kind, wasKnown: wasKnown, othersRemain: kind == .deleted && !alive.isEmpty, versions[e.card] ?? []) {
                        let account = accounts[e.card] ?? ""
                        if let i = lines.firstIndex(where: { plain($0.text) == plain(text) }) { if !lines[i].accounts.contains(account) { lines[i].accounts.append(account) } } else { lines.append((text, [account])) }
                    }
                }
                let named = lines.map { l in
                    let a = l.accounts.filter { !$0.isEmpty }
                    return hasCopies && kind != .moved && !a.isEmpty ? "\(l.text) (\(a.joined(separator: " and ")))" : l.text
                }
                timeline.append(TimelineEntry(id: some.map(\.id).max()!, at: some.first!.at, kind: kind, lines: named, cards: shown))
            }
            start = end + 1
        }
        return Detail(person: person(id, cards), cards: cards, timeline: timeline.reversed())
    }

    private func words(for e: Event, _ kind: TimelineEntry.Kind, wasKnown: Bool, othersRemain: Bool, _ versions: [Version]) -> [String] {
        switch kind {
        case .first: return ["In Contacts at the first check. History starts here."]
        case .added: return [wasKnown ? "Another copy of this card appeared" : "New contact"]
        case .deleted: return [othersRemain ? "This copy was deleted" : "Deleted from Contacts"]
        case .returned: return ["Back in Contacts"]
        case .moved:
            let names = (e.detail ?? "").split(separator: "\n")
            return [names.count == 2 ? "Moved from \(names[0]) to \(names[1])" : "Moved to another account"]
        case .changed:
            guard let i = versions.firstIndex(where: { $0.id == e.version }), i > 0 else { return ["Changed"] }
            let lines = versions[i].content.changes(from: versions[i - 1].content).map(\.text)
            return lines.isEmpty ? ["Changed"] : lines
        }
    }

    /// When each person last changed, for those that did.
    public func lastChanges() throws -> [Int64: Int64] {
        Dictionary(uniqueKeysWithValues: try db.rows("SELECT c.person_id, MAX(e.at) FROM event e JOIN card c ON c.id = e.card_id WHERE e.kind NOT IN ('first', 'completed') GROUP BY c.person_id") { ($0.int(0), $0.int(1)) })
    }

    /// What happened since the first check, newest first.
    public func recent(limit: Int = 200) throws -> [Recent] {
        let events = try events("WHERE e.kind NOT IN ('first', 'completed') ORDER BY e.at DESC, e.id DESC LIMIT ?", [.int(Int64(limit))])
        var details: [Int64: Detail] = [:], out: [Recent] = [], seen = Set<Int64>()
        for e in events {
            let p = try db.integer("SELECT person_id FROM card WHERE id = ?", .int(e.card))
            if details[p] == nil { details[p] = try detail(of: p) }
            guard let d = details[p], let entry = d.timeline.first(where: { $0.at == e.at && $0.kind.rawValue == e.kind }), seen.insert(entry.id).inserted else { continue }
            out.append(Recent(id: entry.id, person: p, name: d.person.name, at: entry.at, kind: entry.kind, lines: entry.lines))
        }
        return out
    }

    // MARK: Search

    /// Looks through current and old values. Every word must be on the same version of a card.
    /// A number is found however it is written.
    public func search(_ text: String) throws -> [Hit] {
        let words = CardContent.fold(text).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        var ways = [words]
        if !text.contains(where: \.isLetter), !text.contains("@") {
            var digits = CardText.phoneKey(text).filter(\.isNumber)
            if digits.count >= 3 {
                ways.append([digits])
                // 06… at home is +316… abroad.
                if digits.count >= 8, digits.hasPrefix("0") { digits = String(digits.drop { $0 == "0" }); ways.append([digits]) }
            }
        }
        struct Match { let card: Int64, person: Int64, isLatest: Bool, version: Int64 }
        var matches: [Int64: [(way: [String], match: Match)]] = [:]
        for way in ways {
            let found = try db.rows("""
                SELECT v.card_id, c.person_id, v.id = (SELECT MAX(id) FROM version WHERE card_id = v.card_id), v.id FROM version v JOIN card c ON c.id = v.card_id
                WHERE \(way.map { _ in "instr(v.search, ?) > 0" }.joined(separator: " AND ")) ORDER BY v.id DESC
                """, way.map { .text($0) }) { Match(card: $0.int(0), person: $0.int(1), isLatest: $0.int(2) == 1, version: $0.int(3)) }
            for m in found { matches[m.person, default: []].append((way, m)) }
        }
        return try people().compactMap { p in
            guard let list = matches[p.id], let first = list.first(where: { !$0.match.isLatest }) ?? list.first else { return nil }
            if list.contains(where: \.match.isLatest) { return Hit(person: p, oldValue: nil) }
            let content = try Archive.decode(try db.first("SELECT content FROM version WHERE id = ?", [.int(first.match.version)]) { $0.text(0) } ?? nil)
            return Hit(person: p, oldValue: content.value(matching: first.way) ?? content.displayName)
        }
    }
}

extension Archive.TimelineEntry.Kind {
    /// Within one check.
    static let allCasesInOrder: [Self] = [.first, .added, .returned, .moved, .changed, .deleted]
}

extension CardContent {
    /// The value that a search found, for showing next to the name.
    func value(matching words: [String]) -> String? {
        for e in entries {
            let shown = e.display.replacingOccurrences(of: "\n", with: ", ")
            let all = Self.fold(shown) + "\n" + (e.kind == .phone ? CardText.phoneKey(e.value).filter(\.isNumber) : "")
            if words.contains(where: all.contains) { return shown }
        }
        return Text.allCases.compactMap(display).first { v in words.contains { Self.fold(v).contains($0) } }
    }
}
