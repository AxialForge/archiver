import ArchiverBase

extension Archive {
    /// Who, when and which way, for every message and call. No text. Reactions and group notices are not messages.
    public func insightFeed() throws -> InsightFeed {
        var f = InsightFeed(), conversations: [Int64: [String]] = [:], chats: [String: (who: Int32, conversation: Int64, isGroup: Bool)] = [:]
        try db.each("SELECT chat_key, conversation_id, is_group FROM address ORDER BY rowid") {
            let key = $0.text(0) ?? "", isGroup = $0.int(2) == 1
            chats[key] = (f.number(of: key), $0.int(1), isGroup)
            if !isGroup { conversations[$0.int(1), default: []].append(key) }
        }
        f.merged = conversations.values.filter { $0.count > 1 }.sorted { $0[0] < $1[0] }
        try db.each("SELECT chat_key, sent_at, is_from_me FROM message WHERE sent_at > 0 AND item_type = 0 AND react_type NOT BETWEEN 2000 AND 3999") {
            guard let c = chats[$0.text(0) ?? ""] else { return }
            f.touches.append(.init(kind: .message, isOutgoing: $0.int(2) == 1, isGroup: c.isGroup, who: c.who, at: $0.int(1), ref: c.conversation))
        }
        for c in try calls(limit: .max) {
            f.touches.append(.init(kind: .call, isOutgoing: c.outgoing, isAnswered: c.answered, who: f.number(of: c.address), at: c.startedAt, length: Float(c.duration), ref: c.id))
        }
        return f
    }

    public func callTimes(since: Int64) throws -> [Int64] { try db.rows("SELECT started_at FROM call WHERE started_at >= ?", [.int(since)]) { $0.int(0) } }

    /// When things happened, for the summary on the home screen.
    public func activity(since: Int64) throws -> [Int64] { try db.rows("SELECT sent_at FROM message WHERE sent_at >= ? AND item_type = 0 AND react_type NOT BETWEEN 2000 AND 3999", [.int(since)]) { $0.int(0) } }

    /// Every saved file with what tells its type.
    public func savedFiles() throws -> [(sha256: String, size: Int64, name: String, mime: String?)] {
        try db.rows("""
            SELECT f.sha256, f.size, CASE WHEN f.path = '' THEN t.name ELSE f.path END, t.mime FROM attachment_file f JOIN attachment t ON t.id = f.attachment_id
            WHERE t.name NOT LIKE '%.pluginPayloadAttachment' GROUP BY f.sha256
            """) { ($0.text(0) ?? "", $0.int(1), $0.text(2) ?? "", $0.text(3)) }
    }
    /// The messages a file came with.
    public func messages(withFile sha256: String) throws -> [(guid: String, conversation: Int64, sentAt: Int64)] {
        try db.rows("""
            SELECT DISTINCT m.guid, a.conversation_id, m.sent_at FROM attachment_file f JOIN attachment t ON t.id = f.attachment_id JOIN message m ON m.guid = t.message_guid JOIN address a USING (chat_key)
            WHERE f.sha256 = ? ORDER BY m.sent_at DESC
            """, [.text(sha256)]) { ($0.text(0) ?? "", $0.int(1), $0.int(2)) }
    }
}
