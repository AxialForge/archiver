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
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("CalendarArchiver-restore-" + UUID().uuidString + ".db")
        defer { try? FileManager.default.removeItem(at: work) }
        _ = try Files.copy(url, to: work, isCancelled: isCancelled)
        let db = try Database(path: work.path, mode: .readOnly, key: key.databaseKey)
        do { _ = try db.integer("SELECT COUNT(*) FROM sqlite_master") } catch let e as DatabaseError where e.code == 26 { throw ArchiveError.wrongKey }
        return db
    }

    public struct Result: Equatable, Sendable {
        public let folder: URL, items: Int
    }

    /// `folder` must not exist yet. It is there only once everything in it has proved to be whole.
    public func restore(_ s: BackupSet.Snapshot, to folder: URL) throws -> Result {
        guard !FileManager.default.fileExists(atPath: folder.path) else { throw ArchiveError.archiveExists(folder.path) }
        let work = folder.deletingLastPathComponent().appendingPathComponent(folder.lastPathComponent + " (unfinished \(UUID().uuidString.prefix(8)))")
        do { try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) } catch { throw ArchiveError.cannotWrite(work.path) }
        do {
            let target = work.appendingPathComponent("archive.db")
            progress(0, 1)
            guard try Files.copy(set.database(of: s), to: target, isCancelled: isCancelled) == s.sha256 else { throw ArchiveError.damagedCopy("Restore point \(s.name)") }
            _ = try Files.copy(set.folder.appendingPathComponent("archive.json"), to: work.appendingPathComponent("archive.json"))
            let items: Int
            do {
                let archive = try Archive.open(at: work, key: key)
                guard try archive.db.isSound() else { throw ArchiveError.damagedCopy("Restore point \(s.name)") }
                items = try archive.db.items()
                try archive.db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
            }
            do { try FileManager.default.moveItem(at: work, to: folder) } catch { throw ArchiveError.cannotWrite(folder.path) }
            return Result(folder: folder, items: items)
        } catch {
            try? FileManager.default.removeItem(at: work) // made above, by us
            throw error
        }
    }

    /// Reads the whole backup and names what is wrong.
    public func verify() throws -> [String] {
        var problems: [String] = []
        let all = set.snapshots()
        if all.isEmpty { problems.append("There is no complete restore point.") }
        for (n, s) in all.enumerated() {
            if isCancelled() { throw Cancelled() }
            if try set.isBad({ try Files.hash(set.database(of: s), isCancelled: isCancelled) == s.sha256 }) { problems.append("Restore point \(s.name) is damaged.") } else { _ = try open(set.database(of: s)) }
            progress(n + 1, all.count)
        }
        return problems
    }
}
