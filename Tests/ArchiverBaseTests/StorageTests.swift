@testable import ArchiverBase
@testable import ArchiverKit
import Foundation
import Testing

@MainActor @Suite final class StorageTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let suite = "archiver.test.\(UUID().uuidString)"
    init() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: root); UserDefaults.standard.removePersistentDomain(forName: suite) }

    private func place() -> ArchivePlace {
        ArchivePlace(.messages, options: StartOptions(arguments: ["app"]), oldDomain: "archiver.test.none", defaults: UserDefaults(suiteName: suite)!, storageRoot: root.appendingPathComponent("Storage"), usual: root.appendingPathComponent("Usual"))
    }
    private func make(_ name: String, _ content: String = "old") throws -> URL {
        let u = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: u.appendingPathComponent("archive.json")); try Data(content.utf8).write(to: u.appendingPathComponent("archive.db"))
        return u
    }
    private func text(_ u: URL) throws -> String { try String(contentsOf: u.appendingPathComponent("archive.db"), encoding: .utf8) }

    @Test func anArchiveFromElsewhereMovesInWhole() throws {
        let p = place(), old = try make("Message Archive")
        p.remember(old)
        p.settle()
        #expect(p.folder.path == p.storage.path)
        #expect(try text(p.storage) == "old")
        #expect(!FileManager.default.fileExists(atPath: old.path))
        p.settle()
        #expect(try text(p.storage) == "old", "twice is fine")
    }

    @Test func stoppedAfterTheRenameItIsFoundAgain() throws {
        let p = place(), old = try make("Message Archive")
        p.remember(old)
        try FileManager.default.createDirectory(at: p.storage.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: old, to: p.storage) // and then the power went out
        p.settle()
        #expect(p.folder.path == p.storage.path)
    }

    @Test func nothingIsEverReplaced() throws {
        let p = place(), old = try make("Message Archive", "mine"), there = try make("Storage/Messages", "another")
        p.remember(old)
        p.settle()
        #expect(p.folder.path == old.path)
        #expect(try text(old) == "mine" && text(there) == "another")
    }

    @Test func aMissingDriveIsNotANewArchive() {
        let p = place(), away = URL(fileURLWithPath: "/Volumes/Not Here/Message Archive")
        p.remember(away)
        p.settle()
        #expect(p.isRemembered && p.folder.path == away.path)
    }

    @Test func aNewArchiveGoesIntoStorage() { #expect(!place().isRemembered && place().folder == place().storage) }

    // MARK: Open keys

    private func ring(_ name: String) throws -> KeyRing {
        let at = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: at, withIntermediateDirectories: true)
        return KeyRing(vault: FileVault(url: at.appendingPathComponent("vault")), folder: at.appendingPathComponent("support"), defaults: UserDefaults(suiteName: suite + name)!)
    }

    @Test func levelsChangeWithoutTouchingTheArchives() async throws {
        let r = try ring("a"), file = root.appendingPathComponent("a/support/Archiver Keys.json"), drive = root.appendingPathComponent("drive")
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        #expect(r.setPlain(true))
        r.add(.messages, id: "M", key: "m key")
        #expect(r.recoveryKey == nil, "nothing to write down")
        #expect(try String(contentsOf: file, encoding: .utf8).contains("m key"))
        #expect(try ring("a").plainKey(for: "M") == "m key", "after a restart too")
        try await r.writeCopy(into: drive)
        #expect(KeyRing.isOpen([drive]))
        #expect(try ring("new").archiveKey(for: "M", typed: "", near: [drive]) == "m key")

        #expect(r.setPlain(false))
        #expect(r.plainKey(for: "M") == nil && r.savedAt == nil)
        #expect(try !String(contentsOf: file, encoding: .utf8).contains("m key"))
        try await r.writeCopy(into: drive)
        #expect(!KeyRing.isOpen([drive]), "the open copy is replaced, not joined")
        let key = try #require(r.recoveryKey)
        #expect(try ring("newer").archiveKey(for: "M", typed: key, near: [drive]) == "m key")
        #expect(try ring("a").state == .open)
    }

    @Test func openKeysNeedNoKeychain() throws {
        let r = try ring("a")
        _ = r.setPlain(true)
        r.add(.notes, id: "N", key: "n key")
        try? FileManager.default.removeItem(at: root.appendingPathComponent("a/vault"))
        let again = try ring("a")
        #expect(again.state == .open && again.isPlain && again.plainKey(for: "N") == "n key")
    }

    @Test func aSealedFileIsNotOpenedWithoutItsKey() throws {
        let r = try ring("a")
        r.add(.messages, id: "M", key: "m key")
        try FileManager.default.removeItem(at: root.appendingPathComponent("a/vault"))
        let again = try ring("a")
        #expect(!again.setPlain(true))
        #expect(again.state == .needsKey && !again.isPlain)
    }

    // MARK: One backup folder

    @Test func everythingIsInOneFolder() throws {
        let drive = root.appendingPathComponent("drive"), old = drive.appendingPathComponent("Notes Archiver Backup")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        #expect(BackupLayout.folders(in: drive) == [drive])
        let home = try BackupLayout.prepare(in: drive)
        BackupLayout.bringIn(old, to: home)
        #expect(FileManager.default.fileExists(atPath: home.appendingPathComponent("Notes Archiver Backup").path) && !FileManager.default.fileExists(atPath: old.path))
        #expect(BackupLayout.folders(in: drive).map(\.lastPathComponent) == ["Archiver Backup", "drive"])
        #expect(BackupLayout.folders(in: home).map(\.lastPathComponent) == ["Archiver Backup"], "choosing the folder itself works too")
    }
}
