@testable import CalendarCore
import Foundation
import Testing

@Suite struct BackupTests {
    let lab: Lab, drive: URL
    init() throws {
        lab = try Lab()
        drive = lab.folder.appendingPathComponent("drive")
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        for i in 0..<6 { lab.calendar.add("\(i)", event("Secrettitle\(i)")) }
        try lab.check()
        lab.calendar.edit("1") { $0[.location] = "Secretplace" }
        lab.calendar.remove("2")
        try lab.check()
    }

    @discardableResult private func backUp(at date: Date = Date(), _ setup: (BackupRunner) -> Void = { _ in }) throws -> BackupRunner.Result {
        let r = BackupRunner(archive: lab.archive, into: drive)
        r.now = date
        setup(r)
        return try r.run()
    }
    private var set: BackupSet { get throws { try BackupSet(at: drive) } }
    private func files(_ part: String) -> [URL] {
        (FileManager.default.enumerator(at: drive, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []).filter { $0.path.contains(part) && !$0.hasDirectoryPath }
    }
    private func flip(_ url: URL, at n: Int) throws {
        var bytes = try Data(contentsOf: url)
        bytes[n] ^= 1
        try bytes.write(to: url)
    }
    private var leftovers: [String] { get throws { try FileManager.default.contentsOfDirectory(atPath: lab.folder.path).filter { $0.hasPrefix("new") } } }

    /// The Mac is gone: only the drive and the written-down recovery key are left.
    @Test func restoreWithOnlyTheRecoveryKey() throws {
        #expect(try backUp().set.lastPathComponent == "Calendar Archiver Backup")
        let key = try MasterKey(recoveryKey: lab.key.recoveryKey), before = try lab.archive.items().compactMap { try lab.archive.detail(of: $0.id) }, new = lab.folder.appendingPathComponent("new")
        #expect(try Restorer(set, key: key).restore(#require(try set.snapshots().first), to: new).items == 6)
        let back = try Archive.open(at: new, key: key)
        #expect(back.id == lab.archive.id)
        #expect(try back.items().compactMap { try back.detail(of: $0.id) } == before, "every version and date is the same")
        // It goes on where it left off, and protects its history too.
        #expect(try Checker(archive: back, source: lab.calendar).run() == CheckSummary(items: 5))
        #expect(throws: DatabaseError.self) { try back.db.execute("DELETE FROM version") }
    }

    @Test func nothingIsReadableInTheBackup() throws {
        try backUp()
        #expect(files("/").count == 4)
        for url in files("/") {
            let bytes = try Data(contentsOf: url)
            for word in ["Secret", "SQLite format"] { #expect(bytes.range(of: Data(word.utf8)) == nil, "\(word) in \(url.lastPathComponent)") }
        }
    }

    @Test func aDamagedNewestRestorePointIsRefusedAndTheOlderOneWorks() throws {
        try backUp(at: Date() - 3 * 86_400)
        try backUp()
        let all = try set.snapshots(), new = lab.folder.appendingPathComponent("new")
        #expect(all.count == 2)
        try flip(set.database(of: all[0]), at: 5000)
        #expect(try set.newestWhole() == all[1])
        let restorer = try Restorer(set, key: lab.key)
        #expect(throws: ArchiveError.self) { try restorer.restore(all[0], to: new) }
        #expect(try leftovers.isEmpty)
        #expect(try restorer.verify().count == 1)
        #expect(try restorer.restore(all[1], to: new).items == 6)
    }

    @Test func aRepairSetsTheDamagedOneAside() throws {
        try backUp(at: Date() - 3 * 86_400)
        try flip(#require(files("/snapshots/").first { $0.pathExtension == "db" }), at: 100)
        try backUp { $0.repairs = true }
        #expect(try Restorer(set, key: lab.key).verify() == [])
        #expect(files(".damaged").count == 2, "set aside, not deleted")
    }

    @Test func anUnpluggedDriveIsNoSuccess() throws {
        let gone = lab.folder.appendingPathComponent("unplugged")
        #expect(throws: ArchiveError.unreachable(gone.path)) { try BackupRunner(archive: lab.archive, into: gone).run() }
        #expect(!FileManager.default.fileExists(atPath: gone.path), "and no folder in its place")
        try backUp()
        // Gone in the middle of a restore, and of a check.
        let set = try set, point = set.snapshots()[0], r = try Restorer(set, key: lab.key), new = lab.folder.appendingPathComponent("new")
        try FileManager.default.moveItem(at: drive, to: gone)
        #expect(throws: ArchiveError.self) { try r.restore(point, to: new) }
        #expect(try leftovers.isEmpty)
        #expect(try r.verify() == ["There is no complete restore point."])
    }

    @Test func aDriveThatGoesWhileItIsCheckedIsNotDamage() throws {
        try backUp(at: Date() - 3 * 86_400)
        try backUp()
        let set = try set, r = try Restorer(set, key: lab.key), drive = drive
        r.progress = { done, _ in if done == 1 { try? FileManager.default.moveItem(at: drive, to: drive.appendingPathExtension("away")) } }
        #expect(throws: ArchiveError.unreachable(set.folder.path)) { try r.verify() }
    }

    @Test func stoppingLeavesNoFalseRestorePoint() throws {
        #expect(throws: Cancelled.self) { try backUp { $0.isCancelled = { true } } }
        #expect(try set.snapshots().isEmpty && files(BackupSet.partial).isEmpty)
        try Data(count: 50).write(to: set.snapshotsFolder.appendingPathComponent("x.db" + BackupSet.partial)) // what a killed app leaves
        try backUp()
        #expect(files(BackupSet.partial).isEmpty)
        #expect(try Restorer(set, key: lab.key).verify() == [])
    }

    @Test func wrongKeysAndPlacesAreRefused() throws {
        try backUp()
        #expect(throws: ArchiveError.wrongKey) { try Restorer(set, key: MasterKey()) }
        #expect(throws: ArchiveError.archiveExists(lab.archive.folder.path)) { try Restorer(set, key: lab.key).restore(set.snapshots()[0], to: lab.archive.folder) }
        #expect(throws: ArchiveError.self) { try BackupSet(at: lab.archive.folder) }
        #expect(throws: ArchiveError.self, "a backup inside the archive is no backup") { try BackupRunner(archive: lab.archive, into: lab.archive.folder).run() }
    }

    @Test func twoArchivesCanShareADrive() throws {
        try backUp()
        let other = try Lab()
        _ = try BackupRunner(archive: other.archive, into: drive).run()
        #expect(Set(BackupSet.all(in: drive).map(\.archiveID)) == [lab.archive.id, other.archive.id])
    }

    @Test func onePerDayIsKept() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for n in 0..<3 { try backUp(at: start + Double(n)) }
        #expect(try set.snapshots().count == 1)
    }
}
