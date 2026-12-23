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

    /// When things happened, for the summary on the home screen.
    public func activity(since: Int64) throws -> [Int64] { try db.rows("SELECT sent_at FROM message WHERE sent_at >= ? AND item_type = 0 AND react_type NOT BETWEEN 2000 AND 3999", [.int(since)]) { $0.int(0) } }
}
