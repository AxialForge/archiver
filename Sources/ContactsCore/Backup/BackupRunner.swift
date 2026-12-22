import Foundation

/// Makes one restore point. Safe to stop at any time: photos already copied are not copied again.
public final class BackupRunner {
    public struct Result: Equatable, Sendable {
        public let set: URL, snapshot: BackupSet.Snapshot, copiedFiles: Int, copiedBytes: Int64
    }

    private let archive: Archive, parent: URL
    /// Bytes copied and bytes to copy.
    public var progress: (Int64, Int64) -> Void = { _, _ in }
    public var isCancelled: () -> Bool = { false }
    /// After a check found damage: reads what is already there, and copies anew what is bad. Slow, like a check.
    public var repairs = false
    /// This Mac, to tell its restore points from another one's.
    public var mac: String?
    var now = Date()
    var calendar = Calendar.current

    public init(archive: Archive, into parent: URL) { (self.archive, self.parent) = (archive, parent) }

    public func run() throws -> Result {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: parent.path, isDirectory: &isFolder), isFolder.boolValue else { throw ArchiveError.unreachable(parent.path) }
        let inside = parent.resolvingSymlinksInPath().path + "/", own = archive.folder.resolvingSymlinksInPath().path + "/"
        guard !inside.hasPrefix(own) else { throw ArchiveError.cannotWrite(parent.path) }

        // The snapshot is made and checked on this Mac. SQLite is not safe on network drives.
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("ContactsArchiver-backup-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: work) }
        let local = work.appendingPathComponent("archive.db")
        try archive.db.backUp(to: local.path, key: archive.databaseKey)
        let snapshot = try Database(path: local.path, mode: .readOnly, key: archive.databaseKey)
        guard try snapshot.isSound() else { throw ArchiveError.damagedCopy("archive.db") }

        let set = try BackupSet.prepare(in: parent, archive: archive)
        clearLeftovers(set)

        // Photos first, so that a snapshot never refers to a file the backup lacks.
        let shas = try snapshot.photos()
        var todo: [(url: URL, size: Int64)] = [], missing = 0
        for sha in shas {
            let url = archive.media.url(for: sha), there = Files.size(set.file(named: url.lastPathComponent))
            guard let size = Files.size(url) else {
                // Gone from the archive. Fine if the backup still has it.
                if there == nil { missing += 1 }
                continue
            }
            if there == size { continue }
            // Before anything in the backup is replaced, the archive's own copy has to prove itself. It may be the damaged one.
            if there != nil, (try? archive.media.read(sha) { _ in }) == nil { continue }
            todo.append((url, size))
        }
        let total = todo.reduce(0) { $0 + $1.size } + (Files.size(local) ?? 0)
        try checkSpace(for: total)

        var done: Int64 = 0
        progress(0, total)
        func step(_ bytes: Int64) { done += bytes; progress(min(done, total), total) }
        for file in todo {
            _ = try Files.copy(file.url, to: set.file(named: file.url.lastPathComponent), isCancelled: isCancelled)
            step(file.size)
        }

        let stamp = ISO8601DateFormatter()
        stamp.formatOptions = [.withFullDate, .withTime]
        var name = stamp.string(from: now).replacingOccurrences(of: ":", with: ""), n = 1
        while FileManager.default.fileExists(atPath: set.snapshotsFolder.appendingPathComponent(name + ".db").path) { n += 1; name = String(name.prefix(17)) + "-\(n)" }
        let sha = try Files.copy(local, to: set.snapshotsFolder.appendingPathComponent(name + ".db"), isCancelled: isCancelled)
        let made = BackupSet.Snapshot(
            name: name, createdAt: Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down)), contacts: try snapshot.contacts(),
            photos: shas.count - missing, missingPhotos: missing,
            size: Files.size(local) ?? 0, sha256: sha, mac: mac)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        // Written last. From here on the restore point counts.
        do { try encoder.encode(made).write(to: set.snapshotsFolder.appendingPathComponent(name + ".json"), options: .atomic) } catch { throw ArchiveError.cannotWrite(set.folder.path) }
        if repairs { try setAside(set) }
        progress(total, total)
        set.prune(calendar: calendar, mac: mac)
        return Result(set: set.folder, snapshot: made, copiedFiles: todo.count, copiedBytes: todo.reduce(0) { $0 + $1.size })
    }

    /// Only once the new restore point is complete. Renamed, not deleted: a restore may still get something out of them.
    private func setAside(_ set: BackupSet) throws {
        let snapshots = try set.snapshots().filter { s in try set.isBad { try Files.hash(set.database(of: s), isCancelled: isCancelled) == s.sha256 } }.map(set.database(of:))
        for url in snapshots {
            // The list first: without it, the file no longer counts.
            for file in [url.deletingPathExtension().appendingPathExtension("json"), url] {
                let aside = file.appendingPathExtension("damaged")
                try? FileManager.default.removeItem(at: aside) // an earlier one of ours
                try? FileManager.default.moveItem(at: file, to: aside)
            }
        }
    }

    /// Half-written files of an interrupted backup. Only names this code makes.
    private func clearLeftovers(_ set: BackupSet) {
        guard let all = FileManager.default.enumerator(at: set.folder, includingPropertiesForKeys: nil) else { return }
        let isShared = set.snapshots().contains { $0.mac != nil && $0.mac != mac }
        /// Another Mac may be writing it at this moment.
        func isOld(_ url: URL) -> Bool { !isShared || (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate.map { Date().timeIntervalSince($0) > 86_400 } ?? false }
        for case let url as URL in all where url.lastPathComponent.hasSuffix(BackupSet.partial) && isOld(url) { try? FileManager.default.removeItem(at: url) }
    }

    private func checkSpace(for bytes: Int64) throws {
        // Network drives may report nothing. Then the copy itself will tell.
        guard let free = (try? parent.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity, free > 0 else { return }
        if Int64(free) < bytes + 50_000_000 { throw ArchiveError.noSpace(needed: bytes) }
    }
}

extension BackupSet {
    func file(named name: String) -> URL { mediaFolder.appendingPathComponent(String(name.prefix(2))).appendingPathComponent(name) }
}

extension Database {
    /// SQLite's own backup: consistent, also while a check is writing.
    func backUp(to path: String, key: Data) throws {
        let target = try Database(path: path, key: key)
        try copyPages(to: target)
        // One plain file, that opens without its -wal companion.
        _ = try target.rows("PRAGMA journal_mode = DELETE") { $0.text(0) }
    }

    /// Checksums of every photo that some version of a card has.
    func photos() throws -> [String] {
        try rows("SELECT DISTINCT json_extract(content, '$.photo') AS photo FROM version WHERE photo IS NOT NULL ORDER BY photo") { $0.text(0) ?? "" }
    }
    func contacts() throws -> Int { Int(try integer("SELECT COUNT(DISTINCT person_id) FROM card")) }

    func isSound() throws -> Bool {
        try rows("PRAGMA cipher_integrity_check") { $0.text(0) }.isEmpty && rows("PRAGMA integrity_check") { $0.text(0) } == ["ok"]
    }
}
