import Foundation

/// Makes one restore point. Safe to stop at any time: media already copied is not copied again.
public final class BackupRunner {
    public struct Result: Equatable, Sendable {
        public let set: URL, snapshot: BackupSet.Snapshot, copiedFiles: Int, copiedBytes: Int64
    }

    private let archive: Archive, parent: URL, style: BackupSet.Style
    /// Bytes copied and bytes to copy.
    public var progress: (Int64, Int64) -> Void = { _, _ in }
    public var isCancelled: () -> Bool = { false }
    /// After a check found damage: reads what is already there, and copies anew what is bad. Slow, like a check.
    public var repairs = false
    /// This Mac, to tell its restore points from another one's.
    public var mac: String?
    var now = Date()
    var packSize: Int64 = 500_000_000
    var calendar = Calendar.current
    /// This many small packs are joined into one.
    static let manyPacks = 8
    /// How long the small ones stay, so that a cloud drive has the joined pack before it loses them.
    static let packsStay: TimeInterval = 86_400
    var isLocal: (URL) -> Bool = BackupSet.isLocal, isUploaded: (URL) -> Bool = BackupSet.isUploaded

    /// `style` is for a new backup. One that exists keeps the style it has.
    public init(archive: Archive, into parent: URL, style: BackupSet.Style) { (self.archive, self.parent, self.style) = (archive, parent, style) }

    public func run() throws -> Result {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: parent.path, isDirectory: &isFolder), isFolder.boolValue else { throw ArchiveError.unreachable(parent.path) }
        let inside = parent.resolvingSymlinksInPath().path + "/", own = archive.folder.resolvingSymlinksInPath().path + "/"
        guard !inside.hasPrefix(own) else { throw ArchiveError.cannotWrite(parent.path) }

        // The snapshot is made and checked on this Mac. SQLite is not safe on network drives.
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("MessageArchiver-backup-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: work) }
        let local = work.appendingPathComponent("archive.db")
        try archive.db.backUp(to: local.path, key: archive.databaseKey)
        let snapshot = try Database(path: local.path, mode: .readOnly, key: archive.databaseKey)
        guard try snapshot.isSound() else { throw ArchiveError.damagedCopy("archive.db") }

        let set = try BackupSet.prepare(in: parent, archive: archive, style: style)
        clearLeftovers(set)

        // Media first, so that a snapshot never refers to a file the backup lacks.
        let shas = try snapshot.rows("SELECT DISTINCT sha256 FROM attachment_file ORDER BY sha256") { $0.text(0) ?? "" }
        let badPacks = repairs ? try set.packs().filter { p in try set.isBad { try Files.hash(p.url, isCancelled: isCancelled) == p.pack.sha256 } }.map(\.url) : []
        let present = set.style == .packs ? Set(set.packs().filter { !badPacks.contains($0.url) }.flatMap { $0.pack.entries.map(\.name) }) : []
        let bad = repairs && set.style == .files ? try damaged(in: set, of: shas) : []
        let inBadPacks = Set(set.packs().filter { badPacks.contains($0.url) }.flatMap { $0.pack.entries.map(\.name) })
        var todo: [(url: URL, size: Int64)] = [], missing = 0
        for sha in shas {
            let url = archive.media.url(for: sha), name = url.lastPathComponent, there = Files.size(set.file(named: name))
            guard let size = Files.size(url) else {
                // Gone from the archive. Fine if the backup still has it.
                if !(present.contains(name) || there != nil && !bad.contains(name)) { missing += 1 }
                continue
            }
            if set.style == .packs ? present.contains(name) : there == size && !bad.contains(name) { continue }
            // Before anything in the backup is replaced, the archive's own copy has to prove itself. It may be the damaged one.
            if there != nil || inBadPacks.contains(name), (try? archive.media.read(sha) { _ in }) == nil {
                let isFine = set.style == .files && (try? archive.media.reading(at: set.mediaFolder).read(sha) { _ in }) != nil
                if !isFine { missing += 1 }
                continue
            }
            todo.append((url, size))
        }
        let total = todo.reduce(0) { $0 + $1.size } + (Files.size(local) ?? 0)
        try checkSpace(for: total)

        var done: Int64 = 0
        progress(0, total)
        func step(_ bytes: Int64) { done += bytes; progress(min(done, total), total) }
        if set.style == .files {
            for file in todo {
                _ = try Files.copy(file.url, to: set.file(named: file.url.lastPathComponent), isCancelled: isCancelled)
                step(file.size)
            }
        } else { try writePacks(todo, to: set, step) }

        let stamp = ISO8601DateFormatter()
        stamp.formatOptions = [.withFullDate, .withTime]
        var name = stamp.string(from: now).replacingOccurrences(of: ":", with: ""), n = 1
        while FileManager.default.fileExists(atPath: set.snapshotsFolder.appendingPathComponent(name + ".db").path) { n += 1; name = String(name.prefix(17)) + "-\(n)" }
        let sha = try Files.copy(local, to: set.snapshotsFolder.appendingPathComponent(name + ".db"), isCancelled: isCancelled)
        let made = BackupSet.Snapshot(
            name: name, createdAt: Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down)), messages: Int(try snapshot.integer("SELECT COUNT(*) FROM message")),
            calls: Int(try snapshot.integer("SELECT COUNT(*) FROM call")), mediaFiles: shas.count - missing, missingMedia: missing,
            size: Files.size(local) ?? 0, sha256: sha, mac: mac)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        // Written last. From here on the restore point counts.
        do { try encoder.encode(made).write(to: set.snapshotsFolder.appendingPathComponent(name + ".json"), options: .atomic) } catch { throw ArchiveError.cannotWrite(set.folder.path) }
        if repairs { try setAside(set, packs: badPacks) }
        progress(total, total)
        set.prune(calendar: calendar, mac: mac)
        // The restore point is complete. Tidying up can wait for the next backup if anything is in the way.
        if set.style == .packs { try? tidyPacks(set) }
        return Result(set: set.folder, snapshot: made, copiedFiles: todo.count, copiedBytes: todo.reduce(0) { $0 + $1.size })
    }

    private func writePacks(_ files: [(url: URL, size: Int64)], to set: BackupSet, _ step: (Int64) -> Void) throws {
        var rest = files.map { (name: $0.url.lastPathComponent, url: $0.url, offset: Int64(0), size: $0.size) }[...]
        while !rest.isEmpty { rest = try writePack(rest, to: set, limit: packSize, combinedAt: nil, step) }
    }

    /// Writes one pack and returns what did not fit. One file always fits.
    private func writePack(_ parts: ArraySlice<(name: String, url: URL, offset: Int64, size: Int64)>, to set: BackupSet, limit: Int64, combinedAt: Int64?,
                           _ step: (Int64) -> Void) throws -> ArraySlice<(name: String, url: URL, offset: Int64, size: Int64)> {
        var rest = parts
        let file = set.packsFolder.appendingPathComponent("pack-" + UUID().uuidString.lowercased() + ".pack"), writer = try Files.Writer(file)
        var entries: [BackupSet.Pack.Entry] = []
        do {
            while let part = rest.first, entries.isEmpty || writer.size + part.size <= limit {
                let start = writer.size
                try Files.read(part.url, from: part.offset, length: part.size) { if isCancelled() { throw Cancelled() }; try writer.write($0) }
                guard writer.size - start == part.size else { throw ArchiveError.cannotRead(part.url.path) }
                entries.append(.init(name: part.name, offset: start, size: part.size))
                rest = rest.dropFirst()
                step(part.size)
            }
            let size = writer.size, sha = try writer.finish(isCancelled: isCancelled)
            do {
                try JSONEncoder().encode(BackupSet.Pack(sha256: sha, size: size, entries: entries, combinedAt: combinedAt)).write(to: BackupSet.list(of: file), options: .atomic)
            } catch { throw ArchiveError.cannotWrite(set.packsFolder.path) }
        } catch { writer.abandon(); throw error }
        return rest
    }

    /// Every backup adds a pack, often a tiny one. Joins them, so a cloud drive does not end up with hundreds.
    /// Nothing is lost if this stops halfway: small packs go only after the joined one is complete and had time to upload.
    private func tidyPacks(_ set: BackupSet) throws {
        let all = set.packs().map { (url: $0.url, pack: $0.pack, names: Set($0.pack.entries.map(\.name))) }
        let due = Int64(now.timeIntervalSince1970 - Self.packsStay)
        var replaced = Set<URL>()
        for small in all {
            guard let joined = all.first(where: { j in
                j.url != small.url && j.pack.combinedAt != nil && small.names.isSubset(of: j.names)
                    && (j.names.count > small.names.count || small.pack.combinedAt == nil)
            }), let combinedAt = joined.pack.combinedAt else { continue }
            replaced.insert(small.url)
            guard combinedAt <= due, isUploaded(joined.url), isUploaded(BackupSet.list(of: joined.url)) else { continue }
            // One that iCloud moved off this Mac was uploaded whole. Reading it would download it again.
            if isLocal(joined.url), try Files.hash(joined.url, isCancelled: isCancelled) != joined.pack.sha256 { continue }
            // The list first: a pack without it does not count.
            do { try FileManager.default.removeItem(at: BackupSet.list(of: small.url)) } catch { continue }
            try? FileManager.default.removeItem(at: small.url)
        }

        let small = all.filter { !replaced.contains($0.url) && $0.pack.size < packSize / 2 && isLocal($0.url) }.sorted { $0.pack.size < $1.pack.size }
        guard small.count >= Self.manyPacks else { return }
        var chosen: [(url: URL, pack: BackupSet.Pack)] = [], size: Int64 = 0
        for p in small where size + p.pack.size <= packSize {
            // A damaged one stays as it is, for Verify to report.
            guard try Files.hash(p.url, isCancelled: isCancelled) == p.pack.sha256 else { continue }
            chosen.append((p.url, p.pack))
            size += p.pack.size
        }
        guard chosen.count > 1 else { return }
        try checkSpace(for: size)
        var parts: [(name: String, url: URL, offset: Int64, size: Int64)] = [], seen = Set<String>()
        for p in chosen { for e in p.pack.entries where seen.insert(e.name).inserted { parts.append((e.name, p.url, e.offset, e.size)) } }
        _ = try writePack(parts[...], to: set, limit: .max, combinedAt: Int64(now.timeIntervalSince1970)) { _ in }
    }

    /// Media files that are there but do not read back as what they should be.
    private func damaged(in set: BackupSet, of shas: [String]) throws -> Set<String> {
        let store = archive.media.reading(at: set.mediaFolder)
        return Set(try shas.compactMap { sha in
            if isCancelled() { throw Cancelled() }
            let name = store.url(for: sha).lastPathComponent
            guard Files.size(set.file(named: name)) != nil else { return nil }
            return try set.isBad { try store.read(sha) { _ in }; return true } ? name : nil
        })
    }

    /// Only once the new restore point is complete. Renamed, not deleted: a restore may still get something out of them.
    private func setAside(_ set: BackupSet, packs: [URL]) throws {
        let snapshots = try set.snapshots().filter { s in try set.isBad { try Files.hash(set.database(of: s), isCancelled: isCancelled) == s.sha256 } }.map(set.database(of:))
        // A pack with something that is nowhere else stays: a restore can still read the rest of it.
        let good = Set(set.packs().filter { !packs.contains($0.url) }.flatMap { $0.pack.entries.map(\.name) })
        let replaced = set.packs().filter { packs.contains($0.url) && $0.pack.entries.allSatisfy { good.contains($0.name) } }.map(\.url)
        for url in snapshots + replaced {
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
        let listed = Set(set.names(in: set.packsFolder, ending: ".json").map { $0.dropLast(5) })
        for pack in set.names(in: set.packsFolder, ending: ".pack") where pack.hasPrefix("pack-") && !listed.contains(pack.dropLast(5)) && isOld(set.packsFolder.appendingPathComponent(pack)) {
            try? FileManager.default.removeItem(at: set.packsFolder.appendingPathComponent(pack))
        }
    }

    private func checkSpace(for bytes: Int64) throws {
        #if canImport(Darwin)
        // Network drives may report nothing. Then the copy itself will tell.
        guard let free = (try? parent.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity, free > 0 else { return }
        if Int64(free) < bytes + 50_000_000 { throw ArchiveError.noSpace(needed: bytes) }
        #endif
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

    func isSound() throws -> Bool {
        try rows("PRAGMA cipher_integrity_check") { $0.text(0) }.isEmpty && rows("PRAGMA integrity_check") { $0.text(0) } == ["ok"]
    }
}
