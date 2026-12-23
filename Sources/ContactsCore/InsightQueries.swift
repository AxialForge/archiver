import ArchiverBase

extension Archive {
    /// Every number and email a person has had, with the ones that are on the card now kept apart.
    public func insightFeed() throws -> InsightFeed {
        var f = InsightFeed(), now: [Int64: Set<String>] = [:], ever: [Int64: Set<String>] = [:]
        try db.each("""
            SELECT c.person_id, v.content, c.state = 'deleted', v.id = (SELECT MAX(id) FROM version WHERE card_id = c.id) FROM version v JOIN card c ON c.id = v.card_id
            """) { r in
            let content = try Archive.decode(r.text(1)), addresses = content.entries.filter { $0.kind == .phone || $0.kind == .email }.map(\.value).filter { !$0.isEmpty }
            ever[r.int(0), default: []].formUnion(addresses)
            // A deleted contact has no claim on a number that someone else has now.
            if r.int(3) == 1, r.int(2) == 0 { now[r.int(0), default: []].formUnion(addresses) }
        }
        for p in try people() {
            let mine = now[p.id] ?? []
            f.contacts.append(.init(id: p.id, name: p.name, isCompany: p.isCompany, current: mine.sorted(), earlier: (ever[p.id] ?? []).subtracting(mine).sorted()))
        }
        f.changes = try recent(limit: 2000).map { .init(contact: $0.person, at: $0.at, text: $0.lines.isEmpty ? "Changed" : $0.lines.joined(separator: ". ")) }
        return f
    }

    /// When things happened, for the summary on the home screen.
    public func activity(since: Int64) throws -> [Int64] { try db.rows("SELECT at FROM event WHERE at >= ? AND kind NOT IN ('first', 'completed')", [.int(since)]) { $0.int(0) } }
}
