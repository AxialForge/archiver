import Foundation

/// Everything the app reads.
extension Archive {
    public enum State: String, Sendable, Equatable { case present, missing, away, deleted }

    /// One row in a list, with its newest version.
    public struct Item: Identifiable, Equatable, Sendable {
        public let id: Int64, content: ItemContent
        /// The calendar, or the list in Reminders.
        public let list: String, account: String, color: String?
        public let state: State
        /// Since when it is in this state.
        public let since: Int64
        /// The title and time, ready for a list.
        public let title: String, when: String?, time: Int64?
        /// Shared by a series and its changed dates.
        let uidBase: String
        public var kind: ItemContent.Kind { content.kind }
        /// The same item as it was in another version.
        public func with(_ c: ItemContent) -> Item {
            Item(id: id, content: c, list: list, account: account, color: color, state: state, since: since, title: c.title, when: c.when, time: c.time?.milliseconds(), uidBase: uidBase)
        }
    }

    public struct TimelineEntry: Identifiable, Equatable, Sendable {
        public enum Kind: String, Sendable { case first, added, changed, deleted, returned, moved }
        public let id: Int64, at: Int64, kind: Kind
        /// Plain words, one per change.
        public let lines: [String]
        /// The item as it was then.
        public let content: ItemContent
    }

    public struct Detail: Equatable, Sendable {
        public let item: Item
        /// Newest first.
        public let timeline: [TimelineEntry]
    }

    public struct Recent: Identifiable, Equatable, Sendable {
        public let id: Int64, item: Int64, title: String, itemKind: ItemContent.Kind, at: Int64, kind: TimelineEntry.Kind, lines: [String]
    }

    public struct Hit: Identifiable, Equatable, Sendable {
        public let item: Item
        /// The old value that matched, if no current one does.
        public let oldValue: String?
        public var id: Int64 { item.id }
        public init(item: Item, oldValue: String?) { (self.item, self.oldValue) = (item, oldValue) }
    }

    public struct Status: Equatable, Sendable {
        /// The first time anything was read. Nothing before it can be known.
        public let historyStart: Int64?
        /// Only checks that read everything count.
        public let lastGoodCheck: Int64?
        public let lastNote: String?
        public let missing: Int
        public let changes: Int
        /// Without deleted ones.
        public let events: Int, reminders: Int, deleted: Int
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
        func count(_ what: String) throws -> Int { Int(try db.integer("SELECT COUNT(*) FROM \(what)")) }
        return Status(historyStart: try db.first("SELECT MIN(at) FROM event") { $0.optionalInt(0) } ?? nil,
                      lastGoodCheck: try db.first("SELECT MAX(started_at) FROM run WHERE status = 'ok'") { $0.optionalInt(0) } ?? nil,
                      lastNote: try lastRun()?.note, missing: try count("item WHERE state = 'missing'"), changes: try count("event WHERE kind = 'changed'"),
                      events: try count("item WHERE kind = 'event' AND state <> 'deleted'"), reminders: try count("item WHERE kind = 'reminder' AND state <> 'deleted'"),
                      deleted: try count("item WHERE state = 'deleted'"))
    }

    /// When things happened, for the summary on the home screen.
    public func activity(since: Int64) throws -> [Int64] { try db.rows("SELECT at FROM event WHERE at >= ? AND kind <> 'first'", [.int(since)]) { $0.int(0) } }

    // MARK: Lists

    /// In the order they happen. What has no date comes last, by title.
    public func items() throws -> [Item] {
        try rows().sorted { a, b in
            if a.time != b.time { return a.time ?? .max < b.time ?? .max }
            let c = a.title.localizedStandardCompare(b.title)
            return c == .orderedSame ? a.id < b.id : c == .orderedAscending
        }
    }

    private func rows(id: Int64? = nil) throws -> [Item] {
        try db.rows("""
            SELECT i.id, COALESCE(l.name, ''), COALESCE(l.account, ''), l.color, i.state, i.state_since, v.content, (SELECT source_id FROM item_source WHERE item_id = i.id AND is_current = 1 ORDER BY rank LIMIT 1), i.list_id
            FROM item i LEFT JOIN list l ON l.id = i.list_id JOIN version v ON v.id = (SELECT MAX(id) FROM version WHERE item_id = i.id) \(id == nil ? "" : "WHERE i.id = ?")
            """, id.map { [.int($0)] } ?? []) { r in
            let c = try Archive.decode(r.text(6))
            return Item(id: r.int(0), content: c, list: r.text(1) ?? "", account: r.text(2) ?? "", color: r.text(3), state: State(rawValue: r.text(4) ?? "") ?? .present, since: r.int(5),
                        title: c.title, when: c.when, time: c.time?.milliseconds(), uidBase: "\(r.int(8))-" + ItemContent.seriesID(r.text(7) ?? "", original: c[.original]))
        }
    }

    // MARK: One item

    public func detail(of id: Int64) throws -> Detail? {
        guard let item = try rows(id: id).first else { return nil }
        let versions = try db.rows("SELECT id, content FROM version WHERE item_id = ? ORDER BY id", [.int(id)]) { ($0.int(0), try Archive.decode($0.text(1))) }
        var timeline: [TimelineEntry] = [], shown = versions[0].1
        try db.each("SELECT id, at, kind, version_id, detail FROM event WHERE item_id = ? ORDER BY at, id", [.int(id)]) { r in
            guard let kind = TimelineEntry.Kind(rawValue: r.text(2) ?? "") else { return }
            let before = shown
            if let v = r.optionalInt(3), let c = versions.first(where: { $0.0 == v })?.1 { shown = c }
            timeline.append(TimelineEntry(id: r.int(0), at: r.int(1), kind: kind, lines: Self.words(kind, from: before, to: shown, detail: r.text(4)), content: shown))
        }
        return Detail(item: item, timeline: timeline.reversed())
    }

    private static func words(_ kind: TimelineEntry.Kind, from old: ItemContent, to new: ItemContent, detail: String?) -> [String] {
        let app = new.kind.app
        switch kind {
        case .first: return ["In \(app) at the first check. History starts here."]
        case .added: return [new.isDetached ? "This date was changed on its own" : "New \(new.kind.rawValue)"]
        case .deleted: return [new.isDetached ? "No longer a changed date in \(app)" : "Deleted from \(app)"]
        case .returned: return ["Back in \(app)"]
        case .moved:
            let names = (detail ?? "").split(separator: "\n")
            return [names.count == 2 ? "Moved from \(names[0]) to \(names[1])" : "Moved to another calendar"]
        case .changed:
            let lines = new.changes(from: old).map(\.text)
            return lines.isEmpty ? ["Changed"] : lines
        }
    }

    /// What happened since the first check, newest first.
    public func recent(limit: Int = 200) throws -> [Recent] {
        let events = try db.rows("SELECT id, item_id FROM event WHERE kind <> 'first' ORDER BY at DESC, id DESC LIMIT ?", [.int(Int64(limit))]) { ($0.int(0), $0.int(1)) }
        var details: [Int64: Detail] = [:]
        return try events.compactMap { id, item in
            if details[item] == nil { details[item] = try detail(of: item) }
            guard let d = details[item], let e = d.timeline.first(where: { $0.id == id }) else { return nil }
            return Recent(id: id, item: item, title: d.item.title, itemKind: d.item.kind, at: e.at, kind: e.kind, lines: e.lines)
        }
    }

    // MARK: Search

    /// Looks through current and old values. Every word must be in the same version of an item.
    public func search(_ text: String) throws -> [Hit] {
        let words = ItemContent.fold(text).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        var found: [Int64: (isLatest: Bool, version: Int64)] = [:]
        try db.each("""
            SELECT v.item_id, v.id = (SELECT MAX(id) FROM version WHERE item_id = v.item_id), v.id FROM version v
            WHERE \(words.map { _ in "instr(v.search, ?) > 0" }.joined(separator: " AND ")) ORDER BY v.id DESC
            """, words.map { .text($0) }) { r in if found[r.int(0)] == nil { found[r.int(0)] = (r.int(1) == 1, r.int(2)) } }
        // The newest first: that is what one mostly looks for.
        return try items().reversed().compactMap { item in
            guard let f = found[item.id] else { return nil }
            if f.isLatest { return Hit(item: item, oldValue: nil) }
            let content = try Archive.decode(try db.first("SELECT content FROM version WHERE id = ?", [.int(f.version)]) { $0.text(0) } ?? nil)
            return Hit(item: item, oldValue: content.value(matching: words, notIn: item.content) ?? content.title)
        }
    }
}

extension ItemContent {
    /// The identifier of the series, given that of one of its changed dates.
    static func seriesID(_ id: String, original: String?) -> String { original.map { "/" + $0 }.flatMap { id.hasSuffix($0) ? String(id.dropLast($0.count)) : nil } ?? id }

    /// The value that a search found and that is no longer there, for showing next to the title.
    func value(matching words: [String], notIn now: ItemContent) -> String? {
        let old = Text.allCases.filter { $0 != .original && $0 != .timeZone && key($0) != now.key($0) }.compactMap(display) + people.filter { !now.people.contains($0) }.map(\.display)
        return old.first { v in words.contains { Self.fold(v).contains($0) } }.map { String($0.replacingOccurrences(of: "\n", with: " ").prefix(80)) }
    }
}
