import Foundation

extension Archive {
    /// Notes with exactly this name in them, newest first. Searching finds the words anywhere, so each hit is read again.
    public func notes(mentioning name: String, limit: Int = 20) throws -> [NoteHit] {
        let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: name) + "(?![\\p{L}\\p{N}])"
        return Array(try searchNotes(name).lazy.filter { hit in
            let text = try? self.db.first("SELECT title || char(10) || text FROM note_version WHERE id = ?", [.int(hit.version)]) { $0.text(0) ?? "" }
            return text?.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }.prefix(limit))
    }

    /// When things happened, for the summary on the home screen.
    public func activity(since: Int64) throws -> [Int64] { try db.rows("SELECT COALESCE(modified_at, seen_at) FROM note_version WHERE COALESCE(modified_at, seen_at) >= ? UNION ALL SELECT recorded_at FROM memo WHERE recorded_at >= ?", [.int(since), .int(since)]) { $0.int(0) } }
}
