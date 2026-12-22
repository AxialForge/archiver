import Foundation

/// Turns a restore point into a new archive folder. Never writes to an existing one.
public final class Restorer {
    private let set: BackupSet, key: MasterKey
    public var progress: (Int, Int) -> Void = { _, _ in }
    public var isCancelled: () -> Bool = { false }

    /// Throws `wrongKey` right away if the key does not belong to this backup.
    public init(_ set: BackupSet, key: MasterKey) throws {
        (self.set, self.key) = (set, key)
        // A damaged newest one must not stand in the way of the older ones.
        for s in set.snapshots() where try Files.hash(set.database(of: s)) == s.sha256 {
            _ = try open(set.database(of: s))
            break
        }
    }

    private func open(_ url: URL) throws -> Database {
        // A copy on this Mac: SQLite should not work on a network drive. It is encrypted, like the original.
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("ContactsArchiver-restore-" + UUID().uuidString + ".db")
        defer { try? FileManager.default.removeItem(at: work) }
        _ = try Files.copy(url, to: work, isCancelled: isCancelled)
        let db = try Database(path: work.path, mode: .readOnly, key: key.databaseKey)
        do { _ = try db.integer("SELECT COUNT(*) FROM sqlite_master") } catch let e as DatabaseError where e.code == 26 { throw ArchiveError.wrongKey }
        return db
    }

    public struct Result: Equatable, Sendable {
        public let folder: URL, contacts: Int
        /// Photos that were missing from the backup or damaged. The rest is fine.
        public let lostPhotos: Int
    }

    /// `folder` must not exist yet. Every restored photo is decrypted once to prove it is whole.
    public func restore(_ s: BackupSet.Snapshot, to folder: URL) throws -> Result {
        guard !FileManager.default.fileExists(atPath: folder.path) else { throw ArchiveError.archiveExists(folder.path) }
        let work = folder.deletingLastPathComponent().appendingPathComponent(folder.lastPathComponent + " (unfinished \(UUID().uuidString.prefix(8)))")
        do { try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) } catch { throw ArchiveError.cannotWrite(work.path) }
        do {
            let target = work.appendingPathComponent("archive.db")
            guard try Files.copy(set.database(of: s), to: target, isCancelled: isCancelled) == s.sha256 else { throw ArchiveError.damagedCopy("Restore point \(s.name)") }
            _ = try Files.copy(set.folder.appendingPathComponent("archive.json"), to: work.appendingPathComponent("archive.json"))
            let contacts: Int, lost: Int
            do {
                let archive = try Archive.open(at: work, key: key)
                guard try archive.db.isSound() else { throw ArchiveError.damagedCopy("Restore point \(s.name)") }
                contacts = try archive.db.contacts()
                lost = try restorePhotos(to: archive)
                try archive.db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
            }
            do { try FileManager.default.moveItem(at: work, to: folder) } catch { throw ArchiveError.cannotWrite(folder.path) }
            return Result(folder: folder, contacts: contacts, lostPhotos: lost)
        } catch {
            try? FileManager.default.removeItem(at: work) // made above, by us
            throw error
        }
    }

    private func restorePhotos(to archive: Archive) throws -> Int {
        let wanted = try archive.db.photos()
        var lost = 0
        for (n, sha) in wanted.enumerated() {
            if isCancelled() { throw Cancelled() }
            let target = archive.media.url(for: sha)
            do {
                _ = try Files.copy(set.file(named: target.lastPathComponent), to: target, isCancelled: isCancelled)
                try archive.media.read(sha) { _ in }
            } catch let e as ArchiveError {
                // One bad file must not cost the rest. A full disk must stop it.
                if case .cannotWrite = e { throw e }
                // So must a drive that is no longer there. Everything after this would count as lost.
                guard set.isReachable else { throw ArchiveError.unreachable(set.folder.path) }
                try? FileManager.default.removeItem(at: target)
                lost += 1
            }
            progress(n + 1, wanted.count)
        }
        return lost
    }

    /// Reads the whole backup and names what is wrong. A damaged photo is set aside, so the next backup copies it again.
    public func verify() throws -> [String] {
        var problems: [String] = []
        let all = set.snapshots()
        if all.isEmpty { problems.append("There is no complete restore point.") }
        var wanted = Set<String>()
        let store = try MediaStore(checking: set.mediaFolder, key: key)
        for s in all {
            if isCancelled() { throw Cancelled() }
            guard try !set.isBad({ try Files.hash(set.database(of: s), isCancelled: isCancelled) == s.sha256 }) else { problems.append("Restore point \(s.name) is damaged."); continue }
            wanted.formUnion(try open(set.database(of: s)).photos())
        }
        var lost = 0
        for (n, sha) in wanted.sorted().enumerated() {
            if isCancelled() { throw Cancelled() }
            if try set.isBad({ try store.read(sha) { _ in }; return true }) {
                lost += 1
                let file = store.url(for: sha), aside = file.appendingPathExtension("damaged")
                // The one that was set aside before may be all there is. It only makes way for another.
                if FileManager.default.fileExists(atPath: file.path) {
                    try? FileManager.default.removeItem(at: aside)
                    try? FileManager.default.moveItem(at: file, to: aside)
                }
            }
            progress(n + 1, wanted.count)
        }
        if lost > 0 { problems.append("\(lost) \(lost == 1 ? "photo is" : "photos are") missing or damaged. Back up again to copy \(lost == 1 ? "it" : "them") anew.") }
        return problems
    }
}
