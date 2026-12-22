import Foundation

/// Where the source data lives. Defaults are the current user's own files.
public struct SourcePaths: Sendable {
    public var notes: String, memos: String

    public init(home: String = NSHomeDirectory()) {
        notes = home + "/Library/Group Containers/group.com.apple.notes/NoteStore.sqlite"
        memos = home + "/Library/Group Containers/group.com.apple.VoiceMemos.shared/Recordings/CloudRecordings.db"
    }
    var notesFolder: URL { URL(fileURLWithPath: notes).deletingLastPathComponent() }
    var memosFolder: URL { URL(fileURLWithPath: memos).deletingLastPathComponent() }
}

public struct RunSummary: Equatable, Sendable {
    /// `newVersions` counts changed notes and recordings, not new ones.
    public var newNotes = 0, newVersions = 0, newMemos = 0, newFiles = 0, missingFiles = 0
    /// Notes iCloud lists but has not downloaded to this Mac.
    public var waitingNotes = 0
    /// Things the user should know. The check itself went well.
    public var notes: [String] = []
}

/// Copies whatever is new from the Mac into the archive. Safe to run at any time, any number of times, and safe to kill at any point.
public final class Importer {
    let archive: Archive, paths: SourcePaths
    private var db: Database { archive.db }
    /// Asked for each new file, with its size in bytes. True leaves it for a later check, for example a large file while on battery.
    public var postpone: (Int64) -> Bool = { _ in false }
    static let postponed = "waiting for power"
    /// Tests and demos set the clock.
    public var now: () -> Int64 = nowMilliseconds
    /// Tests throw from here to imitate a crash.
    var checkpoint: (String) throws -> Void = { _ in }

    public init(archive: Archive, paths: SourcePaths = SourcePaths()) { (self.archive, self.paths) = (archive, paths) }

    @discardableResult
    public func run(trigger: String = "manual") throws -> RunSummary {
        let lock = try archive.lock()
        defer { withExtendedLifetime(lock) {} }
        archive.media.removeLeftovers()
        try db.run("UPDATE run SET status = 'interrupted' WHERE status = 'running'")
        try db.run("INSERT INTO run (trigger, started_at, status) VALUES (?, ?, 'running')", .text(trigger), .int(now()))
        let run = db.lastInsertID
        var summary = RunSummary()
        func record(_ status: String) throws {
            try db.run("""
                UPDATE run SET status = ?, finished_at = ?, new_notes = ?, new_versions = ?, new_memos = ?, new_files = ?, missing_files = ?, waiting_notes = ?, note = ? WHERE id = ?
                """, .text(status), .int(now()), .int(Int64(summary.newNotes)), .int(Int64(summary.newVersions)), .int(Int64(summary.newMemos)), .int(Int64(summary.newFiles)),
                .int(Int64(summary.missingFiles)), .int(Int64(summary.waitingNotes)), summary.notes.isEmpty ? .null : .text(summary.notes.joined(separator: "\n")), .int(run))
        }
        // A problem with one source must not cost the other. It still counts as a failed check.
        var problems: [Error] = []
        do { try importNotes(run: run, &summary) } catch { problems.append(error) }
        do { try importMemos(run: run, &summary) } catch { problems.append(error) }
        if let first = problems.first {
            summary.notes += problems.map { "\($0)" }
            try? record("failed")
            throw first
        }
        try record("ok")
        return summary
    }

    // MARK: Notes

    private struct Known { let id: Int64, version: Int64, key: String, stamp: String, account: String, isLocked: Bool, deleted: String? }

    /// What this check has to do for one note.
    private enum Work { case nothing, moved([Int64: [String]]), version(title: String, NoteContent?, key: String) }

    private func importNotes(run: Int64, _ summary: inout RunSummary) throws {
        let source = try NotesSource(path: paths.notes)
        try source.checkLayout()
        let contents = try source.read()
        try readAgainWithNewParser()

        var known: [String: Known] = [:]
        try db.each("SELECT n.uuid, n.id, v.id, v.content_key, n.stamp, n.account_id, v.is_locked, n.deleted_kind FROM note n JOIN note_version v ON v.id = n.latest_version") {
            known[$0.text(0) ?? ""] = Known(id: $0.int(1), version: $0.int(2), key: $0.text(3) ?? "", stamp: $0.text(4) ?? "", account: $0.text(5) ?? "", isLocked: $0.int(6) == 1, deleted: $0.text(7))
        }

        // Everything is read and understood before the archive is touched.
        var plan: [(SourceNote, Work, keepsStamp: Bool)] = [], unreadable = 0
        for n in contents.notes {
            guard let body = n.body else {
                if !n.isPurged { summary.waitingNotes += 1 }
                continue
            }
            let old = known[n.uuid]
            if let old, old.stamp == n.stamp { plan.append((n, .nothing, false)); continue }
            let content = n.isLocked ? nil : NoteContent(body: body, attachments: n.attachments)
            if content?.problem == NoteContent.unreadable { unreadable += 1 }
            let key = content?.key ?? "locked:" + sha(body + Data(n.title.utf8))
            if let old, old.key == key, old.isLocked == n.isLocked {
                switch try compareFiles(of: old.version, with: n.attachments) {
                case .same(let moved): plan.append((n, .moved(moved), false)); continue
                case .notYetKnown: plan.append((n, .nothing, true)); continue
                case .different: break
                }
            }
            plan.append((n, .version(title: n.title.isEmpty ? NoteContent.title(of: content?.text ?? "") : n.title, content, key: key), false))
        }
        // One odd note is kept as it is. If most cannot be read, Apple has changed the format.
        if unreadable > 0 {
            let all = contents.notes.filter { !$0.isLocked && $0.body != nil }
            guard all.count(where: { AppleNoteText(packed: $0.body!) == nil }) * 2 <= all.count else { throw ArchiveError.unsupportedSource(missing: ["readable text in ZICNOTEDATA.ZDATA"]) }
        }

        // Notes, versions and deletion marks land together or not at all.
        var new = 0, changed = 0
        try db.transaction {
            for (n, work, keepsStamp) in plan {
                let id: Int64, isNew = known[n.uuid] == nil
                if let old = known[n.uuid] { id = old.id } else {
                    try db.run("INSERT INTO note (uuid, account_id, account, folder, is_pinned, is_locked, stamp, first_run) VALUES (?, '', '', '', 0, 0, '', ?)", .text(n.uuid), .int(run))
                    id = db.lastInsertID
                    new += 1
                }
                switch work {
                case .nothing: break
                case .moved(let places): for (file, p) in places { try db.run("UPDATE version_file SET places = ? WHERE id = ?", .text(p.joined(separator: "\n")), .int(file)) }
                case .version(let title, let content, let key):
                    try save(n, id: id, title: title, content, key: key, run: run)
                    if !isNew { changed += 1 }
                }
                try db.run("""
                    UPDATE note SET account_id = ?, account = ?, folder = ?, created_at = ?, modified_at = ?, is_pinned = ?, is_locked = ?, stamp = ? WHERE id = ?
                    """, .text(n.accountID), .text(n.account), .text(n.folder), .optional(n.createdAt), .optional(n.modifiedAt), .int(n.isPinned ? 1 : 0), .int(n.isLocked ? 1 : 0),
                    .text(keepsStamp ? known[n.uuid]?.stamp ?? "" : n.stamp), .int(id))
                if !n.foundText.isEmpty {
                    try db.run("INSERT INTO found_text (note_id, text) VALUES (?1, ?2) ON CONFLICT(note_id) DO UPDATE SET text = ?2 WHERE text <> ?2", .int(id), .text(n.foundText))
                }
                try mark("note", id, was: known[n.uuid]?.deleted, is: n.isPurged ? "gone" : n.isInTrash ? "trash" : nil)
            }

            // Archived, but no longer in Notes: deleted there, kept here.
            let seen = Set(contents.notes.map(\.uuid)), missing = known.filter { !seen.contains($0.key) && $0.value.deleted != "gone" }
            if seen.isEmpty, !known.isEmpty {
                summary.notes.append("Notes is empty on this Mac. It may still be syncing, so nothing was marked as deleted.")
            } else {
                // Signing out of an account takes its notes off this Mac. That is not the same as deleting them.
                let away = missing.filter { !contents.accounts.contains($0.value.account) }
                if !away.isEmpty { summary.notes.append("An account is no longer in Notes on this Mac. Its \(away.count) archived notes were not marked as deleted.") }
                for (uuid, old) in missing where away[uuid] == nil { try mark("note", old.id, was: old.deleted, is: "gone") }
            }
            try checkpoint("before commit")
        }
        (summary.newNotes, summary.newVersions) = (new, changed)
        try checkpoint("notes saved")
        try importFiles(&summary)
    }

    private func mark(_ table: String, _ id: Int64, was: String?, is kind: String?) throws {
        guard was != kind else { return }
        // The first date stays when a note goes from Recently Deleted to gone.
        try db.run("UPDATE \(table) SET deleted_kind = ?1, deleted_at = CASE WHEN ?1 IS NULL THEN NULL ELSE COALESCE(deleted_at, ?2) END WHERE id = ?3", .optional(kind), .int(now()), .int(id))
    }

    private func keep(_ data: Data) throws -> SQLValue {
        let name = SQLValue.text(sha(data))
        if try db.integer("SELECT COUNT(*) FROM blob WHERE sha256 = ?", name) == 0 { try db.run("INSERT INTO blob (sha256, data) VALUES (?, ?)", name, .blob(data)) }
        return name
    }

    private func save(_ n: SourceNote, id: Int64, title: String, _ content: NoteContent?, key: String, run: Int64) throws {
        try db.run("""
            INSERT INTO note_version (note_id, run_id, seen_at, modified_at, folder, is_locked, title, text, content_key, parser, problem, body, raw) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)
            """, .int(id), .int(run), .int(now()), .optional(n.modifiedAt), .text(n.folder), .int(n.isLocked ? 1 : 0), .text(title), .text(content?.text ?? ""), .text(key),
            .int(NoteContent.parser), .optional(content?.problem), keep(n.body!), .text(n.raw))
        let version = db.lastInsertID
        try db.run("UPDATE note SET latest_version = ? WHERE id = ?", .int(version), .int(id))
        for (position, a) in n.attachments.enumerated() {
            try db.run("INSERT INTO version_attachment (version_id, position, uuid, parent, uti, name, url, alt_text, data, raw) VALUES (?,?,?,?,?,?,?,?,?,?)",
                       .int(version), .int(Int64(position)), .text(a.uuid), .optional(a.parent), .text(a.uti), .text(a.name), .optional(a.url), .optional(a.altText),
                       a.data.map(keep) ?? .null, .text(a.raw))
            let attachment = db.lastInsertID
            for f in a.files {
                try db.run("INSERT INTO version_file (attachment_id, role, name, places) VALUES (?,?,?,?)", .int(attachment), .text(f.role.rawValue), .text(f.name), .text(f.places.joined(separator: "\n")))
            }
        }
    }

    /// After an update of this app that reads notes better: reads the stored data of every older version again.
    private func readAgainWithNewParser() throws {
        let old = try db.rows("SELECT id FROM note_version WHERE parser < ? AND is_locked = 0", [.int(NoteContent.parser)]) { $0.int(0) }
        guard !old.isEmpty else { return }
        try db.transaction {
            for id in old {
                guard let body = try archive.body(of: id) else { continue }
                let c = NoteContent(body: body, attachments: try archive.attachments(of: id))
                try db.run("UPDATE note_version SET text = ?, content_key = ?, parser = ?, problem = ? WHERE id = ?", .text(c.text), .text(c.key), .int(NoteContent.parser), .optional(c.problem), .int(id))
            }
        }
    }

    // MARK: Files

    private enum Comparison { case same(moved: [Int64: [String]]), different, notYetKnown }
    private var justStored: [String: [(path: String, file: MediaStore.Stored)]] = [:]

    /// Notes gives a file a new place whenever it writes it, also without a change. So a new place alone is no new version: the file decides.
    private func compareFiles(of version: Int64, with now: [NoteAttachment]) throws -> Comparison {
        struct Old { var ids: [Int64] = [], places: [String] = [], hashes = Set<String>() }
        var old: [String: Old] = [:]
        try db.each("SELECT a.uuid, f.role, f.id, f.places, f.sha256 FROM version_file f JOIN version_attachment a ON a.id = f.attachment_id WHERE a.version_id = ?", [.int(version)]) {
            let key = ($0.text(0) ?? "") + ($0.text(1) ?? "")
            old[key, default: Old()].ids.append($0.int(2))
            old[key]!.places = ($0.text(3) ?? "").components(separatedBy: "\n")
            if let h = $0.text(4) { old[key]!.hashes.insert(h) }
        }
        var moved: [Int64: [String]] = [:], isUnsure = false
        for a in now {
            for f in a.files {
                guard let o = old[a.uuid + f.role.rawValue] else {
                    if Self.decides(f, a) { return .different }
                    continue
                }
                let isSamePlace = o.places.first == f.places.first
                if isSamePlace, Self.isFixed(f.places[0], f.role) { continue }
                if Self.decides(f, a), !o.hashes.isEmpty {
                    do { if Set(try store(f.places, f.role).map(\.file.sha256)) != o.hashes { return .different } } catch is MediaStore.SourceUnreadable { isUnsure = true; continue }
                }
                if !isSamePlace { for id in o.ids { moved[id] = f.places } }
            }
        }
        return isUnsure ? .notYetKnown : .same(moved: moved)
    }

    /// A drawing's own strokes tell whether it changed. Its picture is only a copy, which Notes may draw again at any time.
    private static func decides(_ f: NoteFile, _ a: NoteAttachment) -> Bool { f.role == .media || f.role == .preview && a.data == nil }

    /// True if a changed file would get another place, so whatever is found there is the right one.
    private static func isFixed(_ place: String, _ role: NoteFile.Role) -> Bool {
        switch role {
        case .media: true
        case .preview: ["FallbackImage.", "FallbackPDF."].contains { (place as NSString).lastPathComponent.hasPrefix($0) }
        case .original: !place.hasSuffix(".bundle")
        }
    }

    /// Copies the files of new versions, and of older ones that were still missing.
    private func importFiles(_ summary: inout RunSummary) throws {
        struct Wanted { let id, attachment: Int64, role: NoteFile.Role, name: String, places: [String], isLatest: Bool }
        let wanted = try db.rows("""
            SELECT f.id, f.attachment_id, f.role, f.name, f.places, n.latest_version = a.version_id FROM version_file f JOIN version_attachment a ON a.id = f.attachment_id
              JOIN note_version v ON v.id = a.version_id JOIN note n ON n.id = v.note_id WHERE f.sha256 IS NULL ORDER BY f.id
            """) { Wanted(id: $0.int(0), attachment: $0.int(1), role: .init(rawValue: $0.text(2) ?? "") ?? .media, name: $0.text(3) ?? "", places: ($0.text(4) ?? "").components(separatedBy: "\n"), isLatest: $0.int(5) == 1) }
        for w in wanted {
            let isFixed = Self.isFixed(w.places[0], w.role)
            var files: [(path: String, file: MediaStore.Stored)] = [], problem: String?
            if isFixed {
                // The same file as in an earlier version. It may be gone from Notes by now.
                files = try db.rows("""
                    SELECT path, sha256, size FROM version_file WHERE sha256 IS NOT NULL AND role = ?1 AND (places = ?2 OR substr(places, 1, length(?2) + 1) = ?2 || char(10))
                      AND attachment_id = (SELECT MIN(attachment_id) FROM version_file WHERE sha256 IS NOT NULL AND role = ?1 AND (places = ?2 OR substr(places, 1, length(?2) + 1) = ?2 || char(10)))
                    """, [.text(w.role.rawValue), .text(w.places[0])]) { ($0.text(0) ?? "", .init(sha256: $0.text(1) ?? "", size: $0.int(2))) }
            } else if !w.isLatest { continue } // by now the file belongs to a later version
            let isCopy = !files.isEmpty
            if !isCopy { do { files = try store(w.isLatest ? w.places : [w.places[0]], w.role) } catch let e as MediaStore.SourceUnreadable { problem = e.reason } }
            // Each file is on disk before its row is written, so a crash here only repeats work.
            try db.transaction {
                guard let first = files.first else { return try db.run("UPDATE version_file SET last_problem = ? WHERE id = ?", .optional(problem), .int(w.id)) }
                try db.run("UPDATE version_file SET path = ?, sha256 = ?, size = ?, saved_at = ?, last_problem = NULL WHERE id = ?", .text(first.path), .text(first.file.sha256), .int(first.file.size), .int(now()), .int(w.id))
                for f in files.dropFirst() {
                    try db.run("INSERT INTO version_file (attachment_id, role, name, places, path, sha256, size, saved_at) VALUES (?,?,?,?,?,?,?,?)",
                               .int(w.attachment), .text(w.role.rawValue), .text(w.name), .text(w.places.joined(separator: "\n")), .text(f.path), .text(f.file.sha256), .int(f.file.size), .int(now()))
                }
            }
            if problem == nil, !isCopy { summary.newFiles += 1 }
            try checkpoint("file saved")
        }
        justStored = [:]
        summary.missingFiles = Int(try db.integer(Archive.missingFiles))
    }

    /// Puts whatever is at the first place that exists into the media store.
    private func store(_ places: [String], _ role: NoteFile.Role) throws -> [(path: String, file: MediaStore.Stored)] {
        if let done = justStored[places[0]] { return done }
        for place in places {
            var root = paths.notesFolder.appendingPathComponent(place), isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isFolder) else { continue }
            let hasParts = isFolder.boolValue
            var names = [""]
            if hasParts {
                root = root.resolvingSymlinksInPath()
                names = ((try? FileManager.default.subpathsOfDirectory(atPath: root.path)) ?? []).sorted()
            }
            var files: [(String, URL)] = [], size: Int64 = 0
            for name in names {
                let url = name.isEmpty ? root : root.appendingPathComponent(name), facts = try? FileManager.default.attributesOfItem(atPath: url.path)
                guard facts?[.type] as? FileAttributeType == .typeRegular else { continue }
                size += (facts?[.size] as? NSNumber)?.int64Value ?? 0
                files.append((name, url))
            }
            guard !files.isEmpty else { continue }
            if postpone(size) { throw MediaStore.SourceUnreadable(reason: Self.postponed) }
            let done = try files.map { (path: $0.0, file: try archive.media.store($0.1)) }
            justStored[places[0]] = done
            return done
        }
        throw MediaStore.SourceUnreadable(reason: "not on this Mac")
    }

    // MARK: Voice Memos

    private func importMemos(run: Int64, _ summary: inout RunSummary) throws {
        guard FileManager.default.fileExists(atPath: paths.memos) || (try? FileManager.default.contentsOfDirectory(atPath: paths.memosFolder.path)) == nil && FileManager.default.fileExists(atPath: paths.memosFolder.path) else {
            // Voice Memos was never opened on this Mac. Nothing is wrong, unless there were recordings before.
            if try db.integer("SELECT COUNT(*) FROM memo") > 0 { summary.notes.append("Voice Memos has no recordings on this Mac any more. The archived ones were not marked as deleted.") }
            return
        }
        let memos = try VoiceMemosSource.read(path: paths.memos)
        struct Known { let id, version: Int64, name: String, size: Int64?, modified: Double?, sha: String?, deleted: String? }
        var known: [String: Known] = [:]
        try db.each("SELECT m.uuid, m.id, v.id, v.name, v.source_size, v.source_modified, v.sha256, m.deleted_kind FROM memo m JOIN memo_version v ON v.id = m.latest_version") {
            known[$0.text(0) ?? ""] = Known(id: $0.int(1), version: $0.int(2), name: $0.text(3) ?? "", size: $0.optionalInt(4), modified: $0.isNull(5) ? nil : $0.double(5), sha: $0.text(6), deleted: $0.text(7))
        }
        for m in memos {
            let old = known[m.uuid], url = m.path.map { paths.memosFolder.appendingPathComponent($0) }
            let facts = url.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path) }
            let size = (facts?[.size] as? NSNumber)?.int64Value, modified = (facts?[.modificationDate] as? Date)?.timeIntervalSince1970
            var stored: MediaStore.Stored?, problem: String?
            if let old, old.sha != nil, size == nil || old.size == size && old.modified == modified {} else if let url, let size {
                do {
                    if postpone(size) { throw MediaStore.SourceUnreadable(reason: Self.postponed) }
                    stored = try archive.media.store(url)
                } catch let e as MediaStore.SourceUnreadable { problem = e.reason }
            } else { problem = "not on this Mac" }
            try checkpoint("recording stored")

            try db.transaction {
                let id: Int64
                if let old { id = old.id } else {
                    try db.run("INSERT INTO memo (uuid, folder, recorded_at, first_run) VALUES (?,?,?,?)", .text(m.uuid), .text(m.folder), .int(m.recordedAt), .int(run))
                    id = db.lastInsertID
                    summary.newMemos += 1
                }
                let hasNewAudio = old?.sha != nil && stored != nil && stored?.sha256 != old?.sha
                if old == nil || hasNewAudio || old?.name != m.name {
                    // A renamed recording keeps its sound.
                    let isRename = old?.sha != nil && !hasNewAudio
                    try db.run("""
                        INSERT INTO memo_version (memo_id, run_id, seen_at, name, duration, file_name, raw, source_size, source_modified, sha256, size, last_problem)
                        VALUES (?,?,?,?,?,?,?,?,?,?,?,?)
                        """, .int(id), .int(run), .int(now()), .text(m.name), .real(m.duration), .text(m.path ?? ""), .text(m.raw),
                        .optional(isRename && stored == nil ? old?.size : size), (isRename && stored == nil ? old?.modified : modified).map { .real($0) } ?? .null,
                        .optional(stored?.sha256 ?? (isRename ? old?.sha : nil)), .int(stored?.size ?? 0), .optional(isRename ? nil : problem))
                    let version = db.lastInsertID
                    if isRename, stored == nil, let old { try db.run("UPDATE memo_version SET size = (SELECT size FROM memo_version WHERE id = ?) WHERE id = ?", .int(old.version), .int(version)) }
                    try db.run("UPDATE memo SET latest_version = ? WHERE id = ?", .int(version), .int(id))
                    if old != nil { summary.newVersions += 1 }
                } else if let old, let stored {
                    // The file that was missing, or the same sound written again.
                    try db.run("UPDATE memo_version SET sha256 = ?, size = ?, source_size = ?, source_modified = ?, duration = ?, last_problem = NULL WHERE id = ?",
                               .text(stored.sha256), .int(stored.size), .optional(size), modified.map { .real($0) } ?? .null, .real(m.duration), .int(old.version))
                } else if let old, let problem, old.sha == nil {
                    try db.run("UPDATE memo_version SET last_problem = ? WHERE id = ?", .text(problem), .int(old.version))
                }
                if stored != nil, old?.sha == nil || hasNewAudio { summary.newFiles += 1 }
                try db.run("UPDATE memo SET folder = ?1 WHERE id = ?2 AND folder <> ?1", .text(m.folder), .int(id))
                try mark("memo", id, was: old?.deleted, is: m.isInTrash ? "trash" : nil)
            }
            try checkpoint("recording saved")
        }
        let seen = Set(memos.map(\.uuid))
        if seen.isEmpty, !known.isEmpty { summary.notes.append("Voice Memos is empty on this Mac. It may still be syncing, so nothing was marked as deleted.") } else {
            try db.transaction { for (uuid, old) in known where !seen.contains(uuid) { try mark("memo", old.id, was: old.deleted, is: "gone") } }
        }
        summary.missingFiles = Int(try db.integer(Archive.missingFiles))
    }
}
