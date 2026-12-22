import Foundation

/// Everything a viewer reads.
extension Archive {
    /// Why something is only in the archive.
    public enum Deleted: String, Sendable {
        /// In Recently Deleted.
        case trash
        /// No longer in the app at all.
        case gone
    }

    // MARK: Notes

    public struct Note: Equatable, Sendable, Identifiable {
        public let id: Int64, title: String, account: String, folder: String
        public let createdAt, modifiedAt: Int64?
        public let isPinned, isLocked: Bool
        public let deleted: Deleted?, deletedAt: Int64?
        public let versions: Int, latestVersion: Int64
        /// The start of the text after the title.
        public let preview: String
        public let hasAttachments: Bool
    }

    private static let noteColumns = """
        n.id, v.title, n.account, n.folder, n.created_at, n.modified_at, n.is_pinned, n.is_locked, n.deleted_kind, n.deleted_at,
        (SELECT COUNT(*) FROM note_version c WHERE c.note_id = n.id), v.id, substr(v.text, 1, 400),
        EXISTS (SELECT 1 FROM version_attachment a WHERE a.version_id = v.id AND a.alt_text IS NULL)
        """

    private static func note(_ r: Statement) -> Note {
        let title = r.text(1) ?? ""
        var lines = (r.text(12) ?? "").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let first = lines.first, first.hasPrefix(title) || title.hasPrefix(first) { lines.removeFirst() }
        return Note(id: r.int(0), title: title.isEmpty ? "New Note" : title, account: r.text(2) ?? "", folder: r.text(3) ?? "", createdAt: r.optionalInt(4), modifiedAt: r.optionalInt(5),
                    isPinned: r.int(6) == 1, isLocked: r.int(7) == 1, deleted: r.text(8).flatMap(Deleted.init), deletedAt: r.optionalInt(9), versions: Int(r.int(10)),
                    latestVersion: r.int(11), preview: String(lines.joined(separator: " ").prefix(160)), hasAttachments: r.int(13) == 1)
    }

    /// Every note, last changed first.
    public func notes() throws -> [Note] {
        try db.rows("SELECT \(Self.noteColumns) FROM note n JOIN note_version v ON v.id = n.latest_version ORDER BY n.modified_at DESC, n.id DESC", [], Self.note)
    }

    public struct NoteHit: Equatable, Sendable, Identifiable {
        public let note: Note
        /// The newest version that matches. Not the latest one if the words were removed since.
        public let version: Int64
        /// With the found words between U+E000 and U+E001.
        public let snippet: String
        public init(note: Note, version: Int64, snippet: String) { (self.note, self.version, self.snippet) = (note, version, snippet) }
        public var id: Int64 { note.id }
        public var isEarlier: Bool { version != note.latestVersion }
    }

    /// Looks in every version of every note, and in the words Notes found in pictures.
    public func searchNotes(_ text: String, limit: Int = 500) throws -> [NoteHit] {
        guard let words = Self.matchWords(text) else { return [] }
        var hits: [Int64: (version: Int64?, snippet: String)] = [:]
        try db.each("SELECT v.note_id, v.id, snippet(note_fts, 1, char(57344), char(57345), '…', 12) FROM note_fts JOIN note_version v ON v.id = note_fts.rowid WHERE note_fts MATCH ? ORDER BY v.id DESC", [.text(words)]) {
            if hits[$0.int(0)] == nil { hits[$0.int(0)] = ($0.int(1), $0.text(2) ?? "") }
        }
        try db.each("SELECT rowid, snippet(found_fts, 0, char(57344), char(57345), '…', 12) FROM found_fts WHERE found_fts MATCH ?", [.text(words)]) {
            if hits[$0.int(0)] == nil { hits[$0.int(0)] = (nil, "In a picture: " + ($0.text(1) ?? "")) }
        }
        return Array(try notes().lazy.compactMap { n in hits[n.id].map { NoteHit(note: n, version: $0.version ?? n.latestVersion, snippet: $0.snippet) } }.prefix(limit))
    }

    static func matchWords(_ text: String) -> String? {
        let words = text.split(whereSeparator: \.isWhitespace).map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        return words.isEmpty ? nil : words.joined(separator: " ") + "*"
    }

    // MARK: Versions

    public struct Version: Equatable, Sendable, Identifiable {
        public let id: Int64, seenAt: Int64, modifiedAt: Int64?, title: String, folder: String, isLocked: Bool, problem: String?
        /// True for the first one, which is how the note was at the first check, not how it began.
        public let isFirst: Bool
        /// The text is the same as before: only looks, pictures or files changed.
        public let hasSameText: Bool
        /// Lines, compared with the version before.
        public let added, removed, edited: Int
    }

    /// Newest first.
    public func versions(of note: Int64) throws -> [Version] {
        var out: [Version] = [], before: (text: String, isLocked: Bool)?
        try db.each("SELECT id, seen_at, modified_at, title, folder, is_locked, problem, text FROM note_version WHERE note_id = ? ORDER BY id", [.int(note)]) {
            let text = $0.text(7) ?? "", isLocked = $0.int(5) == 1
            var added = 0, removed = 0, edited = 0
            if let before, !before.isLocked, !isLocked, before.text != text { (added, removed, edited) = TextDiff.lineCounts(before.text, text) }
            out.append(Version(id: $0.int(0), seenAt: $0.int(1), modifiedAt: $0.optionalInt(2), title: $0.text(3) ?? "", folder: $0.text(4) ?? "", isLocked: isLocked,
                               problem: $0.text(6), isFirst: before == nil, hasSameText: before?.text == text && before?.isLocked == isLocked, added: added, removed: removed, edited: edited))
            before = (text, isLocked)
        }
        return out.reversed()
    }

    public func text(of version: Int64) throws -> String { try db.first("SELECT text FROM note_version WHERE id = ?", [.int(version)]) { $0.text(0) ?? "" } ?? "" }

    func body(of version: Int64) throws -> Data? { try db.first("SELECT b.data FROM note_version v JOIN blob b ON b.sha256 = v.body WHERE v.id = ?", [.int(version)]) { $0.blob(0) } ?? nil }

    public func attachments(of version: Int64) throws -> [NoteAttachment] {
        var files: [Int64: [NoteFile]] = [:]
        try db.each("SELECT f.id, f.attachment_id, f.role, f.name, f.path, f.sha256, f.size, f.last_problem, f.places FROM version_file f JOIN version_attachment a ON a.id = f.attachment_id WHERE a.version_id = ? ORDER BY f.id", [.int(version)]) {
            let path = $0.text(4) ?? ""
            files[$0.int(1), default: []].append(NoteFile(id: $0.int(0), role: .init(rawValue: $0.text(2) ?? "") ?? .media, name: path.isEmpty ? $0.text(3) ?? "" : path, sha256: $0.text(5),
                                                         size: $0.int(6), problem: $0.text(7), places: ($0.text(8) ?? "").components(separatedBy: "\n")))
        }
        return try db.rows("SELECT a.id, a.uuid, a.parent, a.uti, a.name, a.url, a.alt_text, b.data, a.raw FROM version_attachment a LEFT JOIN blob b ON b.sha256 = a.data WHERE a.version_id = ? ORDER BY a.position", [.int(version)]) {
            NoteAttachment(uuid: $0.text(1) ?? "", parent: $0.text(2), uti: $0.text(3) ?? "", name: $0.text(4) ?? "", url: $0.text(5), altText: $0.text(6), data: $0.blob(7), files: files[$0.int(0)] ?? [], raw: $0.text(8) ?? "")
        }
    }

    public struct Page: Equatable, Sendable {
        public let version: Int64, content: NoteContent?, attachments: [NoteAttachment]
        public func attachment(_ uuid: String) -> NoteAttachment? { attachments.first { $0.uuid == uuid } }
        /// The pages of a scan, in order. Anything else is just itself.
        public func parts(of a: NoteAttachment) -> [NoteAttachment] {
            let children = attachments.filter { $0.parent == a.uuid }
            guard !children.isEmpty else { return [a] }
            return NoteContent.pages(of: a, children: children.map(\.uuid)).compactMap(attachment)
        }
    }

    /// What one version shows. No content for a locked note.
    public func page(_ version: Int64) throws -> Page {
        let attachments = try attachments(of: version), isLocked = try db.integer("SELECT is_locked FROM note_version WHERE id = ?", .int(version)) == 1
        return Page(version: version, content: isLocked ? nil : try body(of: version).map { NoteContent(body: $0, attachments: attachments) }, attachments: attachments)
    }

    // MARK: Voice memos

    public struct Memo: Equatable, Sendable, Identifiable {
        public let id: Int64, folder: String, recordedAt: Int64, deleted: Deleted?, deletedAt: Int64?, versions: [MemoVersion]
        public var latest: MemoVersion { versions[0] }
        public var name: String { latest.name }
    }
    public struct MemoVersion: Equatable, Sendable, Identifiable {
        public let id: Int64, seenAt: Int64, name: String, duration: Double, fileName: String, sha256: String?, size: Int64, problem: String?
    }

    /// Newest recording first. `text` looks in every name a recording has had.
    public func memos(matching text: String = "") throws -> [Memo] {
        var versions: [Int64: [MemoVersion]] = [:]
        try db.each("SELECT memo_id, id, seen_at, name, duration, file_name, sha256, size, last_problem FROM memo_version ORDER BY id DESC") {
            versions[$0.int(0), default: []].append(MemoVersion(id: $0.int(1), seenAt: $0.int(2), name: $0.text(3) ?? "", duration: $0.double(4), fileName: $0.text(5) ?? "", sha256: $0.text(6), size: $0.int(7), problem: $0.text(8)))
        }
        let words = text.split(whereSeparator: \.isWhitespace)
        return try db.rows("SELECT id, folder, recorded_at, deleted_kind, deleted_at FROM memo WHERE latest_version IS NOT NULL ORDER BY recorded_at DESC, id DESC") {
            Memo(id: $0.int(0), folder: $0.text(1) ?? "", recordedAt: $0.int(2), deleted: $0.text(3).flatMap(Deleted.init), deletedAt: $0.optionalInt(4), versions: versions[$0.int(0)] ?? [])
        }.filter { m in !m.versions.isEmpty && (words.isEmpty || m.versions.contains { v in words.allSatisfy { v.name.localizedStandardContains($0) } }) }
    }

    // MARK: Status

    /// Everything in the media store that something in the archive needs.
    static let mediaFiles = "SELECT sha256, size FROM version_file WHERE sha256 IS NOT NULL UNION SELECT sha256, size FROM memo_version WHERE sha256 IS NOT NULL"
    /// Apple's own handwriting data is a bonus: without it, the drawing's picture is still there.
    static let missingFiles = """
        SELECT (SELECT COUNT(*) FROM version_file WHERE sha256 IS NULL AND role <> 'original') + (SELECT COUNT(*) FROM memo_version v JOIN memo m ON m.latest_version = v.id WHERE v.sha256 IS NULL)
        """

    public struct Status: Equatable, Sendable {
        public let notes, versions, memos, lockedNotes, deletedButKept, files, fileBytes, missingFiles, postponedFiles, waitingNotes: Int64
        /// Start of the last good check.
        public let archivedThrough: Int64?
        /// Start of the first good check. Nothing older than this can be shown as a change.
        public let historyStart: Int64?
        public let lastProblem: String?
    }

    public func status() throws -> Status {
        let last = try db.first("SELECT status, note FROM run WHERE status <> 'running' ORDER BY id DESC LIMIT 1") { ($0.text(0), $0.text(1)) }
        let postponed = SQLValue.text(Importer.postponed)
        return Status(
            notes: try db.integer("SELECT COUNT(*) FROM note"), versions: try db.integer("SELECT COUNT(*) FROM note_version"), memos: try db.integer("SELECT COUNT(*) FROM memo"),
            lockedNotes: try db.integer("SELECT COUNT(*) FROM note WHERE is_locked = 1"),
            deletedButKept: try db.integer("SELECT (SELECT COUNT(*) FROM note WHERE deleted_at IS NOT NULL) + (SELECT COUNT(*) FROM memo WHERE deleted_at IS NOT NULL)"),
            files: try db.integer("SELECT COUNT(*) FROM (\(Self.mediaFiles))"), fileBytes: try db.integer("SELECT COALESCE(SUM(size), 0) FROM (\(Self.mediaFiles))"),
            missingFiles: try db.integer(Self.missingFiles),
            postponedFiles: try db.integer("SELECT (SELECT COUNT(*) FROM version_file WHERE sha256 IS NULL AND role <> 'original' AND last_problem = ?1) + (SELECT COUNT(*) FROM memo_version WHERE sha256 IS NULL AND last_problem = ?1)", postponed),
            waitingNotes: try db.integer("SELECT COALESCE((SELECT waiting_notes FROM run WHERE status = 'ok' ORDER BY id DESC LIMIT 1), 0)"),
            archivedThrough: try db.first("SELECT started_at FROM run WHERE status = 'ok' ORDER BY id DESC LIMIT 1") { $0.int(0) },
            historyStart: try db.first("SELECT seen_at FROM note_version ORDER BY id LIMIT 1") { $0.int(0) },
            lastProblem: last?.0 == "ok" ? nil : last?.1 ?? last?.0)
    }

    public struct Run: Equatable, Sendable, Identifiable {
        public let id: Int64, trigger: String, startedAt: Int64, status: String, newNotes, newVersions, newMemos, newFiles: Int, note: String?
        public var attempt: CheckSchedule.Attempt { .init(startedAt: Date(timeIntervalSince1970: Double(startedAt) / 1000), succeeded: status == "ok") }
    }
    public func runs(limit: Int = 50) throws -> [Run] {
        try db.rows("SELECT id, trigger, started_at, status, new_notes, new_versions, new_memos, new_files, note FROM run ORDER BY id DESC LIMIT \(limit)") {
            Run(id: $0.int(0), trigger: $0.text(1) ?? "", startedAt: $0.int(2), status: $0.text(3) ?? "", newNotes: Int($0.int(4)), newVersions: Int($0.int(5)), newMemos: Int($0.int(6)), newFiles: Int($0.int(7)), note: $0.text(8))
        }
    }
    public func lastRun() throws -> Run? { try runs(limit: 1).first }

    /// Reads the whole archive. An empty list means all is well.
    public func verify() throws -> [String] {
        var problems = try db.rows("PRAGMA cipher_integrity_check") { $0.text(0) ?? "" }
        problems += try db.rows("PRAGMA integrity_check") { $0.text(0) ?? "" }.filter { $0 != "ok" }
        for (name, data) in try db.rows("SELECT sha256, data FROM blob", [], { ($0.text(0) ?? "", $0.blob(1) ?? Data()) }) where sha(data) != name { problems.append("Stored note data \(name.prefix(8)) is damaged.") }
        for sha in try db.rows("SELECT DISTINCT sha256 FROM (\(Self.mediaFiles))", [], { $0.text(0) ?? "" }) {
            do { try media.read(sha) { _ in } } catch { problems.append("\(error)") }
        }
        return problems
    }

    public static func safeName(_ name: String, limit: Int = 80) -> String {
        let cleaned = String(String.UnicodeScalarView(name.unicodeScalars.map { s in
            let isBad = "/\\:".unicodeScalars.contains(s) || s.value < 32 || s.value == 127 || (0x2028...0x202E).contains(s.value) || (0x2066...0x2069).contains(s.value)
            return isBad ? "_" : s
        }))
        // Keep the end: it has the extension.
        let trimmed = String(cleaned.suffix(limit)).trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "file" : trimmed.hasPrefix(".") ? "_" + trimmed : trimmed
    }
}
