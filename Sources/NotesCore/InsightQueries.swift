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

    /// Pictures, scans and recordings, with what tells their type.
    public func savedFiles() throws -> [(sha256: String, size: Int64, name: String, isMemo: Bool)] {
        try db.rows("""
            SELECT sha256, size, CASE WHEN path = '' THEN name ELSE path END, 0 FROM version_file WHERE sha256 IS NOT NULL AND role <> 'original' GROUP BY sha256
            UNION SELECT sha256, size, file_name, 1 FROM memo_version WHERE sha256 IS NOT NULL GROUP BY sha256
            """) { ($0.text(0) ?? "", $0.int(1), $0.text(2) ?? "", $0.int(3) == 1) }
    }
    /// The notes and recordings a file is in, once each.
    public func places(ofFile sha256: String) throws -> (notes: [Int64], memos: [Int64]) {
        (try db.rows("SELECT DISTINCT v.note_id FROM version_file f JOIN version_attachment a ON a.id = f.attachment_id JOIN note_version v ON v.id = a.version_id WHERE f.sha256 = ?", [.text(sha256)]) { $0.int(0) },
         try db.rows("SELECT DISTINCT memo_id FROM memo_version WHERE sha256 = ?", [.text(sha256)]) { $0.int(0) })
    }
}
