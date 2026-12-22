import Foundation

public struct CheckSummary: Equatable, Sendable {
    /// Cards, not people: someone in two accounts counts twice.
    public var cards = 0, added = 0, changed = 0, deleted = 0, returned = 0
    /// Cards that are gone in a way that looks like a sync problem. Nothing is marked as deleted until the user says so.
    public var newlyMissing = 0
    public var notes: [String] = []
}

/// Compares everything in Contacts with the archive and writes down what is different. Safe to run at any time and to kill at any point.
public final class Checker {
    enum State: String { case present, missing, away, deleted }

    let archive: Archive
    let source: ContactsSource
    private var db: Database { archive.db }
    /// Tests and the demo set their own clock.
    public var now: () -> Int64 = nowMilliseconds
    /// Tests throw from here to imitate a crash.
    var checkpoint: () throws -> Void = {}

    public init(archive: Archive, source: ContactsSource) { (self.archive, self.source) = (archive, source) }

    @discardableResult
    public func run(trigger: String = "manual") throws -> CheckSummary {
        let lock = try archive.lock()
        defer { withExtendedLifetime(lock) {} }
        archive.media.removeLeftovers()
        try db.run("UPDATE run SET status = 'interrupted' WHERE status = 'running'")
        try db.run("INSERT INTO run (trigger, started_at, status) VALUES (?, ?, 'running')", .text(trigger), .int(now()))
        let run = db.lastInsertID
        var summary = CheckSummary()
        func record(_ status: String) throws {
            try db.run("UPDATE run SET status = ?, finished_at = ?, cards = ?, added = ?, changed = ?, deleted = ?, returned = ?, note = ? WHERE id = ?",
                       .text(status), .int(now()), .int(Int64(summary.cards)), .int(Int64(summary.added)), .int(Int64(summary.changed)),
                       .int(Int64(summary.deleted)), .int(Int64(summary.returned)), summary.notes.isEmpty ? .null : .text(summary.notes.joined(separator: "\n")), .int(run))
        }
        do {
            // Photos are on disk before the rows that name them, so a crash here only repeats work.
            let snapshot = try source.snapshot { try self.archive.media.store($0).sha256 }
            let known = try loadCards()
            // An empty answer is a sync that has not started or a permission problem far more often than an empty address book.
            if snapshot.cards.isEmpty, known.contains(where: { $0.state != .deleted }) {
                summary.notes.append("Contacts returned no contacts at all. It may still be syncing, so nothing was changed or marked as deleted.")
                try record("empty")
                return summary
            }
            try db.transaction {
                var done = summary
                try compare(snapshot, with: known, &done)
                try checkpoint()
                summary = done
                try record("ok")
            }
            return summary
        } catch {
            summary = CheckSummary(notes: ["\(error)"])
            try? record("failed")
            throw error
        }
    }

    /// The user looked and says the missing contacts were really deleted. They are dated when that was first noticed.
    public static func confirmMissingAsDeleted(in archive: Archive, people: Set<Int64>? = nil) throws {
        let lock = try archive.lock()
        defer { withExtendedLifetime(lock) {} }
        let db = archive.db
        try db.transaction {
            for (card, person, since) in try db.rows("SELECT id, person_id, state_since FROM card WHERE state = 'missing'", [], { ($0.int(0), $0.int(1), $0.int(2)) })
            where people?.contains(person) ?? true {
                try db.run("UPDATE card SET state = 'deleted' WHERE id = ?", .int(card))
                try db.run("INSERT INTO event (card_id, at, kind) VALUES (?, ?, 'deleted')", .int(card), .int(since))
            }
        }
    }

    // MARK: Comparing

    struct Known {
        let id: Int64, sourceID: String, account: String?, accountName: String?, person: Int64, home: Int64
        let state: State, since: Int64, content: CardContent, comparable: String
    }

    private func loadCards() throws -> [Known] {
        try db.rows("""
            SELECT c.id, c.source_id, a.source_id, a.name, c.person_id, c.home_person_id, c.state, c.state_since, v.content
            FROM card c LEFT JOIN account a ON a.id = c.account_id
            JOIN version v ON v.id = (SELECT MAX(id) FROM version WHERE card_id = c.id) ORDER BY c.id
            """) { r in
            let content = try Archive.decode(r.text(8))
            return Known(id: r.int(0), sourceID: r.text(1) ?? "", account: r.text(2), accountName: r.text(3), person: r.int(4), home: r.int(5),
                         state: State(rawValue: r.text(6) ?? "") ?? .present, since: r.int(7), content: content, comparable: content.comparable)
        }
    }

    private func compare(_ snapshot: Snapshot, with known: [Known], _ summary: inout CheckSummary) throws {
        let at = now(), isFirst = known.isEmpty
        var ids = Set<String>()
        let incoming = snapshot.cards.filter { ids.insert($0.id).inserted }
        summary.cards = incoming.count

        var accountRow: [String: Int64] = [:], accountName: [String: String] = [:]
        for a in snapshot.accounts {
            try db.run("INSERT INTO account (source_id, name) VALUES (?1, ?2) ON CONFLICT(source_id) DO UPDATE SET name = ?2 WHERE name <> ?2", .text(a.id), .text(a.name))
            accountRow[a.id] = try db.integer("SELECT id FROM account WHERE source_id = ?", .text(a.id))
            accountName[a.id] = a.name
        }

        let matches = try match(incoming, to: known, accountName: accountName)
        let used = Set(matches.values.map(\.id))

        // Cards that Contacts still has.
        var groups: [String: [Int64]] = [:], person: [Int64: Int64] = Dictionary(uniqueKeysWithValues: known.map { ($0.id, $0.person) })
        var home: [Int64: Int64] = Dictionary(uniqueKeysWithValues: known.map { ($0.id, $0.home) })
        for (n, card) in incoming.enumerated() {
            let id: Int64
            if let old = matches[n] {
                id = old.id
                try update(old, card, at: at, accountRow: accountRow, accountName: accountName, &summary)
            } else {
                try db.run("INSERT INTO person DEFAULT VALUES")
                let p = db.lastInsertID
                try db.run("INSERT INTO card (source_id, account_id, person_id, home_person_id, state_since) VALUES (?, ?, ?, ?, ?)",
                           .text(card.id), .optional(card.account.flatMap { accountRow[$0] }), .int(p), .int(p), .int(at))
                id = db.lastInsertID
                (person[id], home[id]) = (p, p)
                try event(id, isFirst ? "first" : "added", at, version: try addVersion(of: id, card.content, at: at))
                summary.added += 1
            }
            try db.run("INSERT INTO card_source (source_id, card_id) VALUES (?1, ?2) ON CONFLICT(source_id) DO UPDATE SET card_id = ?2 WHERE card_id <> ?2", .text(card.id), .int(id))
            groups[card.group, default: []].append(id)
        }

        try markGone(known.filter { !used.contains($0.id) && $0.state != .deleted }, of: known, incoming, listed: Set(snapshot.accounts.map(\.id)), at: at, accountName: accountName, &summary)
        try group(Array(groups.values), person: person, home: home)
    }

    /// Which archived card each incoming card is. The key is its place in `incoming`.
    private func match(_ incoming: [Snapshot.Card], to known: [Known], accountName: [String: String]) throws -> [Int: Known] {
        var out: [Int: Known] = [:], free = Dictionary(uniqueKeysWithValues: known.map { ($0.id, $0) })
        func take(_ n: Int, _ k: Known) { out[n] = k; free[k.id] = nil }

        // 1. The identifier it has now, then one it had before.
        let current = Dictionary(known.map { ($0.sourceID, $0) }, uniquingKeysWith: { a, b in b.state == .present ? b : a })
        for (n, c) in incoming.enumerated() { if let k = current[c.id], free[k.id] != nil { take(n, k) } }
        var earlier: [String: Int64] = [:]
        try db.each("SELECT source_id, card_id FROM card_source") { earlier[$0.text(0) ?? ""] = $0.int(1) }
        for (n, c) in incoming.enumerated() where out[n] == nil { if let id = earlier[c.id], let k = free[id] { take(n, k) } }

        // 2. An unknown identifier with the content of a card that is gone: an account was added again, or the card was moved.
        // The ones that went missing last are the most likely.
        let rank: [State: Int] = [.present: 0, .missing: 1, .away: 2, .deleted: 3]
        func better(_ a: Known, _ b: Known) -> Bool { (rank[a.state]!, -a.since, a.id) < (rank[b.state]!, -b.since, b.id) }
        let keys = incoming.indices.reduce(into: [Int: String]()) { if out[$1] == nil { $0[$1] = incoming[$1].content.comparable } }
        var byContent = Dictionary(grouping: free.values.sorted(by: better), by: \.comparable)
        for sameAccount in [true, false] {
            for n in keys.keys.sorted() where out[n] == nil {
                let account = incoming[n].account
                guard let i = byContent[keys[n]!]?.firstIndex(where: { !sameAccount || $0.account == account || $0.accountName == account.flatMap { accountName[$0] } }) else { continue }
                take(n, byContent[keys[n]!]!.remove(at: i))
            }
        }

        // 3. The same, but also edited in between: same name and a shared number or email. Only if there is no doubt which one.
        var holders: [String: Set<Int64>] = [:], wanted: [Int64: Set<Int>] = [:], choice: [Int: Known] = [:]
        for k in free.values { for key in k.content.strongKeys { holders[key, default: []].insert(k.id) } }
        for n in keys.keys where out[n] == nil {
            let candidates = Set(incoming[n].content.strongKeys.flatMap { holders[$0] ?? [] }).compactMap { free[$0] }
            guard let best = candidates.map({ rank[$0.state]! }).min() else { continue }
            let top = candidates.filter { rank[$0.state] == best }
            for k in top { wanted[k.id, default: []].insert(n) }
            if top.count == 1 { choice[n] = top[0] }
        }
        for (n, k) in choice where wanted[k.id]?.count == 1 { take(n, k) }
        return out
    }

    private func update(_ old: Known, _ card: Snapshot.Card, at: Int64, accountRow: [String: Int64], accountName: [String: String], _ summary: inout CheckSummary) throws {
        if old.state == .deleted {
            try event(old.id, "returned", at)
            summary.returned += 1
        }
        if old.state != .present { try db.run("UPDATE card SET state = 'present', state_since = ? WHERE id = ?", .int(at), .int(old.id)) }
        if old.sourceID != card.id { try db.run("UPDATE card SET source_id = ? WHERE id = ?", .text(card.id), .int(old.id)) }
        if let account = card.account, account != old.account, let row = accountRow[account] {
            try db.run("UPDATE card SET account_id = ? WHERE id = ?", .int(row), .int(old.id))
            // The same account added again keeps its name. That is not worth a line in the timeline.
            if let from = old.accountName, let to = accountName[account], from != to { try event(old.id, "moved", at, detail: "\(from)\n\(to)") }
        }

        var content = card.content
        let isPhotoNew = try settlePhoto(&content, old.content)
        let isChanged = content.comparable != old.comparable
        guard isChanged || isPhotoNew || content.photoNotLoaded != old.content.photoNotLoaded else { return }
        let version = try addVersion(of: old.id, content, at: at)
        let isCompletion = !isChanged && !isPhotoNew
        try event(old.id, isCompletion ? "completed" : "changed", at, version: version)
        if !isCompletion { summary.changed += 1 }
    }

    /// Keeps the archived photo unless there is really another one. True if there is.
    private func settlePhoto(_ new: inout CardContent, _ old: CardContent) throws -> Bool {
        if new.photoNotLoaded == true {
            // Nothing is known about the photo in this check, so what was known stays.
            (new.photo, new.photoNotLoaded) = (old.photo, old.photoNotLoaded)
            return false
        }
        // It could not be loaded before, so this is not a change either.
        if old.photoNotLoaded == true { return false }
        guard new.photo != old.photo else { return false }
        guard let a = new.photo, let b = old.photo else { return true }
        var same = try db.integer("SELECT COUNT(*) FROM same_photo WHERE photo = ? AND original = ?", .text(a), .text(b)) > 0
        if !same, let x = try? archive.media.data(a), let y = try? archive.media.data(b), PhotoComparison.looksSame(x, y) {
            try db.run("INSERT INTO same_photo (photo, original) VALUES (?, ?)", .text(a), .text(b))
            same = true
        }
        if same { new.photo = b }
        return !same
    }

    /// Cards that Contacts no longer has. A few are deletions. A whole account, or a large part of one, is more likely a sync.
    private func markGone(_ gone: [Known], of known: [Known], _ incoming: [Snapshot.Card], listed: Set<String>, at: Int64, accountName: [String: String], _ summary: inout CheckSummary) throws {
        let expected = Dictionary(grouping: known.filter { $0.state != .deleted }, by: \.account).mapValues(\.count)
        let found = Dictionary(grouping: incoming, by: \.account).mapValues(\.count)
        for (account, cards) in Dictionary(grouping: gone, by: \.account) {
            func set(_ card: Known, _ state: State) throws {
                guard card.state != state else { return }
                try db.run("UPDATE card SET state = ?, state_since = ? WHERE id = ?", .text(state.rawValue), .int(at), .int(card.id))
            }
            if let account, !listed.contains(account) {
                for c in cards { try set(c, .away) }
                if cards.contains(where: { $0.state != .away }) { summary.notes.append("The account \(cards[0].accountName ?? "") is no longer on this Mac. Its \(cards.count) contacts are kept, and not marked as deleted.") }
                continue
            }
            let all = expected[account] ?? 0
            let looksLikeSync = found[account] == nil || cards.count >= max(10, all / 5) || (cards.count >= 3 && cards.count * 2 > all)
            for c in cards {
                // Once in doubt, only its return or the user settles it.
                if looksLikeSync || c.state != .present {
                    if c.state != .missing { summary.newlyMissing += 1 }
                    try set(c, .missing)
                } else {
                    try set(c, .deleted)
                    try event(c.id, "deleted", at)
                    summary.deleted += 1
                }
            }
        }
        if summary.newlyMissing > 0 { summary.notes.append("\(summary.newlyMissing) contacts are missing at once. That can be a sync problem, so they are not marked as deleted until you confirm it.") }
    }

    /// Cards linked in Contacts become one person here. Unlinking gives each its own person back.
    private func group(_ groups: [[Int64]], person: [Int64: Int64], home: [Int64: Int64]) throws {
        var taken = Set<Int64>()
        for cards in groups.map({ $0.sorted() }).sorted(by: { $0[0] < $1[0] }) {
            var target = cards.compactMap { person[$0] }.first { !taken.contains($0) } ?? cards.compactMap { home[$0] }.first { !taken.contains($0) }
            if target == nil {
                try db.run("INSERT INTO person DEFAULT VALUES")
                target = db.lastInsertID
            }
            taken.insert(target!)
            for c in cards where person[c] != target { try db.run("UPDATE card SET person_id = ? WHERE id = ?", .int(target!), .int(c)) }
        }
    }

    // MARK: Writing

    private func addVersion(of card: Int64, _ content: CardContent, at: Int64) throws -> Int64 {
        try db.run("INSERT INTO version (card_id, seen_at, content, search) VALUES (?, ?, ?, ?)", .int(card), .int(at), .text(try Archive.encode(content)), .text(content.searchText))
        return db.lastInsertID
    }

    private func event(_ card: Int64, _ kind: String, _ at: Int64, version: Int64? = nil, detail: String? = nil) throws {
        try db.run("INSERT INTO event (card_id, at, kind, version_id, detail) VALUES (?, ?, ?, ?, ?)", .int(card), .int(at), .text(kind), .optional(version), .optional(detail))
    }
}

extension Archive {
    static func encode(_ c: CardContent) throws -> String {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try e.encode(c), as: UTF8.self)
    }
    static func decode(_ s: String?) throws -> CardContent { try JSONDecoder().decode(CardContent.self, from: Data((s ?? "").utf8)) }
}
