import Foundation

public struct CheckSummary: Equatable, Sendable {
    /// A repeating event counts once.
    public var items = 0, added = 0, changed = 0, deleted = 0, returned = 0
    /// Items that are gone in a way that looks like a sync problem. Nothing is marked as deleted until the user says so.
    public var newlyMissing = 0
    public var notes: [String] = []
    /// Something that should have been read could not be. The rest was archived.
    public var isPartial = false
    public init(items: Int = 0, notes: [String] = []) { (self.items, self.notes) = (items, notes) }
}

/// Compares everything in Calendar and Reminders with the archive and writes down what is different.
/// Safe to run at any time and to kill at any point.
///
/// Something counts as deleted only if all of this holds: its kind and its calendar were read, its date is within what was read,
/// asking for it by name found nothing either, and not too much else went at the same time.
public final class Checker {
    typealias Kind = ItemContent.Kind
    enum State: String { case present, missing, away, deleted }

    let archive: Archive
    let source: CalendarSource
    private var db: Database { archive.db }
    /// Tests and the demo set their own clock.
    public var now: () -> Int64 = nowMilliseconds
    /// Tests throw from here to imitate a crash.
    var checkpoint: () throws -> Void = {}

    public init(archive: Archive, source: CalendarSource) { (self.archive, self.source) = (archive, source) }

    @discardableResult
    public func run(trigger: String = "manual") throws -> CheckSummary {
        let lock = try archive.lock()
        defer { withExtendedLifetime(lock) {} }
        try db.run("UPDATE run SET status = 'interrupted' WHERE status = 'running'")
        try db.run("INSERT INTO run (trigger, started_at, status) VALUES (?, ?, 'running')", .text(trigger), .int(now()))
        let run = db.lastInsertID
        var summary = CheckSummary()
        func record(_ status: String) throws {
            try db.run("UPDATE run SET status = ?, finished_at = ?, items = ?, added = ?, changed = ?, deleted = ?, returned = ?, note = ? WHERE id = ?",
                       .text(status), .int(now()), .int(Int64(summary.items)), .int(Int64(summary.added)), .int(Int64(summary.changed)),
                       .int(Int64(summary.deleted)), .int(Int64(summary.returned)), summary.notes.isEmpty ? .null : .text(summary.notes.joined(separator: "\n")), .int(run))
        }
        do {
            let known = try loadItems()
            var snapshot = try source.snapshot(expected: known.filter { $0.state == .present || $0.state == .missing }.map(\.expected))
            for kind in Kind.allCases where snapshot.denied.contains(kind) {
                snapshot.read.remove(kind)
                summary.notes.append("Archiver may not read your \(kind.plural), so nothing about them was archived or changed.")
                summary.isPartial = true
            }
            // An empty answer is a sync that has not started or a permission problem far more often than an empty calendar.
            var isEmpty = false
            for kind in Kind.allCases where snapshot.read.contains(kind) {
                guard !snapshot.items.contains(where: { $0.content.kind == kind }), known.contains(where: { $0.content.kind == kind && $0.state != .deleted }) else { continue }
                // If the calendars themselves are there, the items become missing, and the user can say that they were really deleted.
                if !snapshot.lists.contains(where: { $0.kind == kind && $0.wasRead }) { snapshot.read.remove(kind) }
                summary.notes.append("\(kind.app) returned no \(kind.plural) at all. It may still be syncing, so none were marked as deleted.")
                (isEmpty, summary.isPartial) = (true, true)
            }
            snapshot.items.removeAll { !snapshot.read.contains($0.content.kind) }
            try db.transaction {
                var done = summary
                try compare(snapshot, with: known, &done)
                try checkpoint()
                summary = done
                try record(isEmpty ? "empty" : done.isPartial ? "partial" : "ok")
            }
            return summary
        } catch {
            summary = CheckSummary(notes: ["\(error)"])
            try? record("failed")
            throw error
        }
    }

    /// The user looked and says the missing items were really deleted. They are dated when that was first noticed.
    public static func confirmMissingAsDeleted(in archive: Archive) throws {
        let lock = try archive.lock()
        defer { withExtendedLifetime(lock) {} }
        let db = archive.db
        try db.transaction {
            for (item, since) in try db.rows("SELECT id, state_since FROM item WHERE state = 'missing'", [], { ($0.int(0), $0.int(1)) }) {
                try db.run("UPDATE item SET state = 'deleted' WHERE id = ?", .int(item))
                try db.run("INSERT INTO event (item_id, at, kind) VALUES (?, ?, 'deleted')", .int(item), .int(since))
            }
        }
    }

    // MARK: Comparing

    struct Known {
        let id: Int64, ids: [String], lookup: String, list: String?, listName: String?, account: String?
        let state: State, since: Int64, content: ItemContent, comparable: String
        var expected: Snapshot.Expected { .init(ids: ids, lookup: lookup, list: list ?? "", kind: content.kind, original: content[.original]) }
        /// A series and its changed dates come and go together, so they count as one.
        var unit: String { ItemContent.seriesID(ids.first ?? lookup, original: content[.original]) }
    }

    private func loadItems() throws -> [Known] {
        var ids: [Int64: [String]] = [:]
        try db.each("SELECT item_id, source_id FROM item_source WHERE is_current = 1 ORDER BY item_id, rank") { ids[$0.int(0), default: []].append($0.text(1) ?? "") }
        return try db.rows("""
            SELECT i.id, i.lookup, l.source_id, l.name, l.account, i.state, i.state_since, v.content
            FROM item i LEFT JOIN list l ON l.id = i.list_id JOIN version v ON v.id = (SELECT MAX(id) FROM version WHERE item_id = i.id) ORDER BY i.id
            """) { r in
            let content = try Archive.decode(r.text(7))
            return Known(id: r.int(0), ids: ids[r.int(0)] ?? [], lookup: r.text(1) ?? "", list: r.text(2), listName: r.text(3), account: r.text(4),
                         state: State(rawValue: r.text(5) ?? "") ?? .present, since: r.int(6), content: content, comparable: content.comparable)
        }
    }

    private func compare(_ snapshot: Snapshot, with known: [Known], _ summary: inout CheckSummary) throws {
        let at = now()
        var seen = Set<String>()
        let incoming = snapshot.items.filter { seen.insert($0.list + "\u{1}" + $0.ids[0]).inserted }
        summary.items = incoming.count

        // An item that was there when its calendar was first read is not news.
        let before = Set(try db.rows("SELECT source_id FROM list") { $0.text(0) ?? "" }), knownKinds = Set(known.map(\.content.kind))
        var row: [String: Int64] = [:]
        let lists = Dictionary(snapshot.lists.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for l in lists.values.sorted(by: { $0.id < $1.id }) where snapshot.read.contains(l.kind) && (l.wasRead || before.contains(l.id)) {
            try db.run("""
                INSERT INTO list (source_id, kind, name, account, color) VALUES (?1, ?2, ?3, ?4, ?5) ON CONFLICT(source_id) DO UPDATE SET name = ?3, account = ?4, color = ?5
                WHERE name <> ?3 OR account <> ?4 OR color IS NOT ?5
                """, .text(l.id), .text(l.kind.rawValue), .text(l.name), .text(l.account), .optional(l.color))
            row[l.id] = try db.integer("SELECT id FROM list WHERE source_id = ?", .text(l.id))
        }

        // What could not be read takes no part: nothing is known about it.
        let judged = known.filter { k in snapshot.read.contains(k.content.kind) && k.list.flatMap { lists[$0]?.wasRead } != false }
        for l in snapshot.lists where !l.wasRead && snapshot.read.contains(l.kind) {
            summary.notes.append("\(l.name) could not be read this time. Nothing in it was changed or marked as deleted.")
            summary.isPartial = true
        }

        let matches = try match(incoming, to: judged, lists)
        let used = Set(matches.values.map(\.id))
        for (n, item) in incoming.enumerated() {
            if let old = matches[n] { try update(old, item, at: at, row: row, lists, &summary); continue }
            try db.run("INSERT INTO item (kind, list_id, lookup, state_since) VALUES (?, ?, ?, ?)", .text(item.content.kind.rawValue), .optional(row[item.list]), .text(item.lookup), .int(at))
            let id = db.lastInsertID, isFirst = !before.contains(item.list) || !knownKinds.contains(item.content.kind)
            try setIDs(of: id, item.ids)
            try event(id, isFirst ? "first" : "added", at, version: try addVersion(of: id, item.content, at: at))
            summary.added += 1
        }
        try markGone(judged.filter { !used.contains($0.id) && $0.state != .deleted }, of: judged, incoming, snapshot, lists, at: at, &summary)
    }

    /// Which archived item each incoming one is. The key is its place in `incoming`.
    private func match(_ incoming: [Snapshot.Item], to known: [Known], _ lists: [String: Snapshot.List]) throws -> [Int: Known] {
        var out: [Int: Known] = [:], free = Dictionary(uniqueKeysWithValues: known.map { ($0.id, $0) })
        func take(_ n: Int, _ k: Known) { out[n] = k; free[k.id] = nil }
        let rank: [State: Int] = [.present: 0, .missing: 1, .away: 2, .deleted: 3]
        func better(_ a: Known, _ b: Known) -> Bool { (rank[a.state]!, -a.since, a.id) < (rank[b.state]!, -b.since, b.id) }

        // 1. An identifier it has now, then one it had before. One invitation can be in two calendars under the same identifier, so the same calendar goes first.
        var current: [String: [Known]] = [:], earlier: [String: [Known]] = [:]
        let byID = free
        for k in known { for id in k.ids { current[id, default: []].append(k) } }
        try db.each("SELECT source_id, item_id FROM item_source WHERE is_current = 0") { r in if let k = byID[r.int(1)] { earlier[r.text(0) ?? "", default: []].append(k) } }
        for table in [current, earlier] {
            for sameList in [true, false] {
                for (n, item) in incoming.enumerated() where out[n] == nil {
                    let candidates = item.ids.lazy.compactMap { id in
                        table[id]?.filter { free[$0.id] != nil && $0.content.kind == item.content.kind && (!sameList || $0.list == item.list) }.min(by: better)
                    }
                    if let k = candidates.first { take(n, k) }
                }
            }
        }

        // 2. An unknown identifier with the content of an item that is gone: an account was added again, or the item was moved.
        /// Buying milk again is not the old reminder coming back.
        func isAnother(_ item: Snapshot.Item, _ k: Known) -> Bool {
            guard k.state == .deleted, let a = item.content.created, let b = k.content.created else { return false }
            return abs(a - b) > 1000
        }
        let keys = incoming.indices.reduce(into: [Int: String]()) { if out[$1] == nil { $0[$1] = incoming[$1].content.comparable } }
        var byContent = Dictionary(grouping: free.values.sorted(by: better), by: \.comparable)
        for sameList in [true, false] {
            for n in keys.keys.sorted() where out[n] == nil {
                let item = incoming[n], list = lists[item.list]
                guard let i = byContent[keys[n]!]?.firstIndex(where: { k in
                    !isAnother(item, k) && (!sameList || k.list == item.list || k.listName == list?.name && k.account == list?.account)
                }) else { continue }
                take(n, byContent[keys[n]!]!.remove(at: i))
            }
        }

        // 3. The same, but also edited in between: same title and time, or made at the same moment. Only if there is no doubt which one.
        var holders: [String: Set<Int64>] = [:], wanted: [Int64: Set<Int>] = [:], choice: [Int: Known] = [:]
        for k in free.values { for key in k.content.strongKeys { holders[key, default: []].insert(k.id) } }
        for n in keys.keys where out[n] == nil {
            let candidates = Set(incoming[n].content.strongKeys.flatMap { holders[$0] ?? [] }).compactMap { free[$0] }.filter { !isAnother(incoming[n], $0) }
            guard let best = candidates.map({ rank[$0.state]! }).min() else { continue }
            let top = candidates.filter { rank[$0.state] == best }
            for k in top { wanted[k.id, default: []].insert(n) }
            if top.count == 1 { choice[n] = top[0] }
        }
        for (n, k) in choice where wanted[k.id]?.count == 1 { take(n, k) }
        return out
    }

    private func update(_ old: Known, _ item: Snapshot.Item, at: Int64, row: [String: Int64], _ lists: [String: Snapshot.List], _ summary: inout CheckSummary) throws {
        if old.state == .deleted {
            try event(old.id, "returned", at)
            summary.returned += 1
        }
        if old.state != .present { try db.run("UPDATE item SET state = 'present', state_since = ? WHERE id = ?", .int(at), .int(old.id)) }
        if old.lookup != item.lookup { try db.run("UPDATE item SET lookup = ? WHERE id = ?", .text(item.lookup), .int(old.id)) }
        if old.ids != item.ids { try setIDs(of: old.id, item.ids) }
        if item.list != old.list, let new = row[item.list], let to = lists[item.list] {
            try db.run("UPDATE item SET list_id = ? WHERE id = ?", .int(new), .int(old.id))
            // The same account added again keeps its names. That is not worth a line in the timeline.
            if let from = old.listName, (from, old.account ?? "") != (to.name, to.account) {
                let isSameName = from == to.name
                try event(old.id, "moved", at, detail: isSameName ? "\(from) (\(old.account ?? ""))\n\(to.name) (\(to.account))" : "\(from)\n\(to.name)")
            }
        }
        guard item.content.comparable != old.comparable else { return }
        try event(old.id, "changed", at, version: try addVersion(of: old.id, item.content, at: at))
        summary.changed += 1
    }

    /// Items that are no longer there. A few are deletions. A whole calendar, or a large part of one, is more likely a sync.
    private func markGone(_ gone: [Known], of known: [Known], _ incoming: [Snapshot.Item], _ snapshot: Snapshot, _ lists: [String: Snapshot.List], at: Int64, _ summary: inout CheckSummary) throws {
        func set(_ item: Known, _ state: State) throws {
            guard item.state != state else { return }
            try db.run("UPDATE item SET state = ?, state_since = ? WHERE id = ?", .text(state.rawValue), .int(at), .int(item.id))
        }
        func units(_ k: [Known]) -> Int { Set(k.map(\.unit)).count }
        func isTooMany(_ gone: Int, of all: Int) -> Bool { gone >= min(100, max(10, all / 5)) || (gone >= 3 && gone * 2 > all) }

        let there = known.filter { $0.state == .present || $0.state == .missing }, stillThere = Set(incoming.map(\.list))
        // A few from each of many calendars is a lot too.
        let listed = gone.filter { $0.list.map { lists[$0] != nil } ?? true }
        let doubtful = Set(Kind.allCases.filter { kind in isTooMany(units(listed.filter { $0.content.kind == kind }), of: units(there.filter { $0.content.kind == kind })) })

        for (list, items) in Dictionary(grouping: gone, by: \.list).sorted(by: { ($0.key ?? "") < ($1.key ?? "") }) {
            if let list, lists[list] == nil {
                if items.contains(where: { $0.state != .away }) { summary.notes.append("\(items[0].listName ?? "A calendar") is no longer on this Mac. What was in it is kept, and not marked as deleted.") }
                for i in items { try set(i, .away) }
                continue
            }
            let looksLikeSync = !stillThere.contains(list ?? "") || isTooMany(units(items), of: units(there.filter { $0.list == list }))
            for i in items {
                // Once in doubt, only its return or the user settles it.
                if looksLikeSync || i.state != .present || doubtful.contains(i.content.kind) || !isInRange(i.content, snapshot) {
                    if i.state != .missing { summary.newlyMissing += 1 }
                    try set(i, .missing)
                } else {
                    try set(i, .deleted)
                    try event(i.id, "deleted", at)
                    summary.deleted += 1
                }
            }
        }
        if summary.newlyMissing > 0 {
            summary.notes.append("\(summary.newlyMissing) \(summary.newlyMissing == 1 ? "item is" : "items are") missing in a way that can be a sync problem, so not marked as deleted until you confirm it.")
        }
    }

    /// Reminders are read whatever their date is. Events only between two dates.
    private func isInRange(_ c: ItemContent, _ s: Snapshot) -> Bool {
        if c.kind == .reminder { return true }
        guard let start = c.time?.milliseconds() else { return false }
        return start < s.to && (c.isRepeating || start > s.from)
    }

    // MARK: Writing

    private func setIDs(of item: Int64, _ ids: [String]) throws {
        try db.run("UPDATE item_source SET is_current = 0 WHERE item_id = ?", .int(item))
        for (n, id) in ids.enumerated() {
            try db.run("INSERT INTO item_source (source_id, item_id, rank, is_current) VALUES (?1, ?2, ?3, 1) ON CONFLICT(source_id, item_id) DO UPDATE SET rank = ?3, is_current = 1", .text(id), .int(item), .int(Int64(n)))
        }
    }

    private func addVersion(of item: Int64, _ content: ItemContent, at: Int64) throws -> Int64 {
        try db.run("INSERT INTO version (item_id, seen_at, content, search) VALUES (?, ?, ?, ?)", .int(item), .int(at), .text(try Archive.encode(content)), .text(content.searchText))
        return db.lastInsertID
    }

    private func event(_ item: Int64, _ kind: String, _ at: Int64, version: Int64? = nil, detail: String? = nil) throws {
        try db.run("INSERT INTO event (item_id, at, kind, version_id, detail) VALUES (?, ?, ?, ?, ?)", .int(item), .int(at), .text(kind), .optional(version), .optional(detail))
    }
}

extension ItemContent.Kind {
    public var plural: String { self == .event ? "events" : "reminders" }
    /// Apple's app for it.
    public var app: String { self == .event ? "Calendar" : "Reminders" }
}

extension Archive {
    static func encode(_ c: ItemContent) throws -> String {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try e.encode(c), as: UTF8.self)
    }
    static func decode(_ s: String?) throws -> ItemContent { try JSONDecoder().decode(ItemContent.self, from: Data((s ?? "").utf8)) }
}
