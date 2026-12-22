@testable import ContactsCore
import Foundation
import Testing

@Suite struct BackupTests {
    let lab: Lab, drive: URL
    init() throws {
        lab = try Lab()
        drive = lab.folder.appendingPathComponent("drive")
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        for i in 0..<6 {
            lab.contacts.add("\(i)", card("Secretname\(i)", phone: "216555010\(i)"))
            lab.contacts.photos["\(i)"] = picture(CGFloat(i) / 6)
        }
        try lab.check()
        lab.contacts.edit("1") { $0.entries[0].value = "2165550199" }
        lab.contacts.remove("2")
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

    @Test func aDriveThatDisappearsStopsTheRestore() throws {
        try backUp()
        let set = try set, r = try Restorer(set, key: lab.key), drive = drive, target = lab.folder.appendingPathComponent("half")
        r.progress = { done, _ in if done == 1 { try? FileManager.default.moveItem(at: drive, to: drive.appendingPathExtension("away")) } }
        #expect(throws: ArchiveError.unreachable(set.folder.path)) { try r.restore(#require(set.snapshots().first), to: target) }
        #expect(!FileManager.default.fileExists(atPath: target.path))
    }

    @Test func aDamagedArchiveNeverReplacesAGoodBackup() throws {
        try backUp(at: Date() - 60)
        let mine = lab.archive.media.url(for: try #require(try lab.archive.db.photos().first))
        try Data(contentsOf: mine).prefix(500).write(to: mine)
        #expect(try backUp().copiedFiles == 0)
        #expect(try Restorer(set, key: lab.key).verify() == [])
    }

    /// The archive has lost the photo too. Checking twice must not throw away what was set aside.
    @Test func whatWasSetAsideStaysIfThereIsNothingBetter() throws {
        try backUp()
        let photo = try #require(files("/media/").first)
        try flip(photo, at: 100)
        _ = try Restorer(set, key: lab.key).verify()
        _ = try Restorer(set, key: lab.key).verify()
        #expect(files(photo.lastPathComponent + ".damaged").count == 1)
    }

    @Test func aRepairReplacesWhatIsDamaged() throws {
        try backUp(at: Date() - 3 * 86_400)
        try flip(#require(files("/media/").first), at: 100)
        try flip(#require(files("/snapshots/").first { $0.pathExtension == "db" }), at: 100)
        try backUp()
        #expect(try !Restorer(set, key: lab.key).verify().isEmpty)
        try backUp(at: Date() + 60) { $0.repairs = true }
        #expect(try Restorer(set, key: lab.key).verify() == [])
        #expect(!files(".damaged").isEmpty, "set aside, not deleted")
        let r = try Restorer(set, key: lab.key).restore(#require(try set.snapshots().first), to: lab.folder.appendingPathComponent("repaired"))
        #expect(r.contacts == 6 && r.lostPhotos == 0)
    }

    /// The Mac is gone: only the drive and the written-down recovery key are left.
    @Test func restoreWithOnlyTheRecoveryKey() throws {
        try backUp()
        let written = lab.key.recoveryKey, before = try lab.archive.people().map(\.id).compactMap { try lab.archive.detail(of: $0) }
        let new = lab.folder.appendingPathComponent("new")
        let r = try Restorer(set, key: MasterKey(recoveryKey: written)).restore(#require(try set.snapshots().first), to: new)
        #expect(r.contacts == 6 && r.lostPhotos == 0)
        let back = try Archive.open(at: new, key: MasterKey(recoveryKey: written))
        #expect(back.id == lab.archive.id)
        #expect(try back.people().map(\.id).compactMap { try back.detail(of: $0) } == before, "every version and date is the same")
        #expect(try back.search("2165550101").first?.oldValue == "2165550101")
        for (n, p) in try back.people().enumerated() { #expect(try back.media.data(#require(p.photo)) == picture(CGFloat(n) / 6)) }
        // It goes on where it left off.
        let s = try Checker(archive: back, source: lab.contacts).run()
        #expect(s == CheckSummary(cards: 5))
        // The restored copy protects its history too.
        #expect(throws: DatabaseError.self) { try back.db.execute("DELETE FROM version") }
    }

    @Test func onlyNewPhotosAreCopied() throws {
        #expect(try backUp().copiedFiles == 6)
        #expect(try backUp().copiedFiles == 0)
        #expect(try set.snapshots().count == 1, "one per day is kept")
        lab.contacts.photos["0"] = picture(0.95, size: 300)
        try lab.check()
        #expect(try backUp().copiedFiles == 1)
    }

    @Test func nothingIsReadableInTheBackup() throws {
        try backUp()
        #expect(files("/").count > 8)
        for url in files("/") {
            let bytes = try Data(contentsOf: url)
            for word in ["Secretname", "2165550", "SQLite format", "PNG"] { #expect(bytes.range(of: Data(word.utf8)) == nil, "\(word) in \(url.lastPathComponent)") }
        }
    }

    @Test func stoppingLeavesNoFalseRestorePoint() throws {
        var asked = 0
        #expect(throws: Cancelled.self) { try backUp { $0.isCancelled = { asked += 1; return asked > 5 } } }
        #expect(try set.snapshots().isEmpty)
        #expect(files(BackupSet.partial).isEmpty)
        try Data(count: 50).write(to: set.snapshotsFolder.appendingPathComponent("x.db" + BackupSet.partial)) // what a killed app leaves
        #expect(try backUp().copiedFiles < 6)
        #expect(files(BackupSet.partial).isEmpty)
        #expect(try Restorer(set, key: lab.key).verify() == [])
    }

    @Test func aDamagedPhotoIsFoundAndReplaced() throws {
        try backUp()
        try flip(#require(files("/media/").first), at: 100)
        let r = try Restorer(set, key: lab.key).restore(set.snapshots()[0], to: lab.folder.appendingPathComponent("r"))
        #expect(r.contacts == 6 && r.lostPhotos == 1)
        #expect(try Restorer(set, key: lab.key).verify().count == 1)
        #expect(try backUp().copiedFiles == 1)
        #expect(try Restorer(set, key: lab.key).verify() == [])
    }

    @Test func aDamagedRestorePointIsRefusedAndOlderOnesStillWork() throws {
        try backUp(at: Date().addingTimeInterval(-3 * 86_400))
        try backUp()
        let all = try set.snapshots()
        #expect(all.count == 2)
        try flip(set.database(of: all[0]), at: 5000)
        let restorer = try Restorer(set, key: lab.key), to = lab.folder.appendingPathComponent("never")
        #expect(throws: ArchiveError.self) { try restorer.restore(all[0], to: to) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: lab.folder.path).filter { $0.hasPrefix("never") } == [])
        #expect(try restorer.verify().count == 1)
        #expect(try restorer.restore(all[1], to: to).contacts == 6)
    }

    @Test func stoppingARestoreLeavesNothing() throws {
        try backUp()
        let r = try Restorer(set, key: lab.key)
        var asked = 0
        r.isCancelled = { asked += 1; return asked > 6 }
        #expect(throws: Cancelled.self) { try r.restore(set.snapshots()[0], to: lab.folder.appendingPathComponent("r")) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: lab.folder.path).filter { $0.hasPrefix("r") } == [])
    }

    @Test func wrongKeysAndPlacesAreRefused() throws {
        try backUp()
        #expect(throws: ArchiveError.wrongKey) { try Restorer(set, key: MasterKey()) }
        #expect(throws: ArchiveError.archiveExists(lab.archive.folder.path)) { try Restorer(set, key: lab.key).restore(set.snapshots()[0], to: lab.archive.folder) }
        #expect(throws: ArchiveError.self) { try BackupSet(at: lab.archive.folder) }
        let gone = lab.folder.appendingPathComponent("unplugged")
        #expect(throws: ArchiveError.unreachable(gone.path)) { try BackupRunner(archive: lab.archive, into: gone).run() }
        #expect(throws: ArchiveError.self, "a backup inside the archive is no backup") { try BackupRunner(archive: lab.archive, into: lab.archive.folder).run() }
    }

    @Test func twoArchivesCanShareADrive() throws {
        try backUp()
        let other = try Lab()
        _ = try BackupRunner(archive: other.archive, into: drive).run()
        #expect(Set(BackupSet.all(in: drive).map(\.archiveID)) == [lab.archive.id, other.archive.id])
        #expect(try backUp().set.lastPathComponent == "Contacts Archiver Backup")
    }

    @Test func oldRestorePointsAreThinnedOut() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func snap(_ day: Int) -> BackupSet.Snapshot { .init(name: "\(day)", createdAt: start - Double(day) * 86_400, contacts: 0, photos: 0, missingPhotos: 0, size: 0, sha256: "") }
        let kept = BackupSet.kept((0..<500).map(snap), calendar: calendar)
        #expect(Set((0..<7).map(String.init)).isSubset(of: kept) && (18...23).contains(kept.count))
        #expect(BackupSet.kept([snap(400)], calendar: calendar) == ["400"], "an old one is kept if it is all there is")
        for day in stride(from: 30, through: 0, by: -1) { try backUp(at: start - Double(day) * 86_400) { $0.calendar = calendar } }
        #expect(try set.snapshots().count < 13 && set.snapshots().first?.createdAt == start)
        #expect(try Restorer(set, key: lab.key).verify() == [])
    }

    @Test func aBackupDuringACheckHasOnlyFinishedWork() throws {
        let writer = try Archive.open(at: lab.archive.folder, key: lab.key)
        try writer.db.execute("BEGIN IMMEDIATE; INSERT INTO person DEFAULT VALUES")
        let before = try lab.count("person")
        try backUp()
        try writer.db.execute("COMMIT")
        let new = lab.folder.appendingPathComponent("n")
        _ = try Restorer(set, key: lab.key).restore(set.snapshots()[0], to: new)
        #expect(try Archive.open(at: new, key: lab.key).db.integer("SELECT COUNT(*) FROM person") == before)
    }
}
