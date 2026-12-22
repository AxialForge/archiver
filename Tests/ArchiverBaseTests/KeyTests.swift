@testable import ArchiverBase
@testable import ArchiverKit
import Foundation
@testable import MessagesCore
import Testing

@MainActor @Suite final class KeyTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let suite = "archiver.test.\(UUID().uuidString)"
    init() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: root); UserDefaults.standard.removePersistentDomain(forName: suite) }

    /// A Mac of its own: its Keychain, its support folder.
    private func mac(_ name: String) throws -> KeyRing {
        let at = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: at, withIntermediateDirectories: true)
        return KeyRing(vault: FileVault(url: at.appendingPathComponent("vault")), folder: at.appendingPathComponent("support"), defaults: UserDefaults(suiteName: suite + name)!)
    }
    private func drive() throws -> URL {
        let d = root.appendingPathComponent("drive")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    @Test func theTextFormIsThatOfTheArchives() throws {
        let k = RecoveryKey(bytes: Data(0..<32))
        #expect(try k.text == MessagesCore.MasterKey(bytes: Data(0..<32)).recoveryKey)
        #expect(RecoveryKey(k.text.lowercased().replacingOccurrences(of: "-", with: " ")) == k)
        #expect(RecoveryKey("B" + k.text.dropFirst()) == nil, "a typing mistake")
    }

    @Test func onlyTheRightKeyOpensAndChangesShow() throws {
        let key = RecoveryKey(), file = try KeyFile(["a": .init(archive: "notes", key: "SECRET")], sealedWith: key)
        #expect(file.open(with: key)?["a"]?.key == "SECRET")
        #expect(file.open(with: RecoveryKey()) == nil)
        let text = String(decoding: try JSONEncoder().encode(file), as: UTF8.self)
        #expect(!text.contains("SECRET") && !text.contains("notes"))
        let renamed = try JSONDecoder().decode(KeyFile.self, from: Data(text.replacingOccurrences(of: file.id, with: UUID().uuidString).utf8))
        #expect(renamed.open(with: key) == nil)
    }

    @Test func aNewMacNeedsOnlyTheDriveAndTheKey() async throws {
        let old = try mac("old"), drive = try drive()
        old.add(.messages, id: "M", key: "messages key")
        old.add(.notes, id: "N", key: "notes key")
        try await old.writeCopy(into: drive)
        let key = try #require(old.recoveryKey), new = try mac("new")
        #expect(new.archiveKey(for: "M", typed: key, near: [drive]) == "messages key")
        #expect(new.recoveryKey == key, "the new Mac goes on with the same key")
        #expect(new.archiveKey(for: "N", typed: key) == "notes key", "and now knows the others")
        #expect(new.testedAt != nil)
        #expect(new.archiveKey(for: "M", typed: RecoveryKey().text, near: [drive]) != "messages key")
    }

    @Test func anArchivesOwnKeyStillWorks() throws {
        let own = RecoveryKey().text
        #expect(try mac("a").archiveKey(for: "M", typed: own, near: [try drive()]) == own)
    }

    @Test func twoMacsShareADrive() async throws {
        let a = try mac("a"), b = try mac("b"), drive = try drive()
        a.add(.messages, id: "A", key: "a key"); b.add(.messages, id: "B", key: "b key")
        try await a.writeCopy(into: drive); try await b.writeCopy(into: drive)
        #expect(KeyFile.all(in: drive).count == 2)
        #expect(a.recoveryKey != b.recoveryKey)
        #expect(try mac("c").archiveKey(for: "B", typed: b.recoveryKey!, near: [drive]) == "b key")
    }

    /// The new Mac and the old one both go on, with one key and one drive.
    @Test func aRestoredMacDoesNotOverwriteTheOldOnesFile() async throws {
        let old = try mac("old"), drive = try drive()
        old.add(.messages, id: "M", key: "m key")
        try await old.writeCopy(into: drive)
        let key = try #require(old.recoveryKey), new = try mac("new")
        _ = new.archiveKey(for: "M", typed: key, near: [drive])
        new.add(.notes, id: "N", key: "n key"); old.add(.contacts, id: "C", key: "c key")
        try await new.writeCopy(into: drive); try await old.writeCopy(into: drive)
        #expect(KeyFile.all(in: drive).count == 2)
        for (id, own) in [("M", "m key"), ("N", "n key"), ("C", "c key")] { #expect(try mac("third \(id)").archiveKey(for: id, typed: key, near: [drive]) == own) }
    }

    @Test func anOldKeyThatTurnsUpAgainStillWorks() throws {
        let ring = try mac("a"), at = root.appendingPathComponent("a")
        ring.add(.messages, id: "M", key: "m key")
        let old = try #require(ring.recoveryKey)
        try FileManager.default.removeItem(at: at.appendingPathComponent("vault"))
        let again = try mac("a")
        again.startOver()
        #expect(again.archiveKey(for: "M", typed: old) == "m key")
    }

    @Test func aNewKeyIsNotSavedYetWhateverThePreferencesSay() throws {
        let ring = try mac("a"), at = root.appendingPathComponent("a")
        ring.add(.messages, id: "M", key: "m key")
        ring.markSaved()
        try FileManager.default.removeItem(at: at)
        let again = try mac("a")
        again.add(.messages, id: "M", key: "m key")
        #expect(again.state == .open && again.savedAt == nil)
    }

    @Test func aBackupWithoutItsKeyIsNotCalledComplete() async throws {
        let ring = try mac("a"), drive = try drive()
        ring.add(.messages, id: "M", key: "m key")
        await #expect(throws: KeyRing.NoKeyFile.self) { try await ring.writeCopy(into: drive, with: "N") }
    }

    @Test func anErasedKeychainNeverReplacesTheFile() throws {
        let ring = try mac("a")
        ring.add(.messages, id: "M", key: "m key")
        let key = try #require(ring.recoveryKey), at = root.appendingPathComponent("a")
        try FileManager.default.removeItem(at: at.appendingPathComponent("vault"))
        let before = try Data(contentsOf: at.appendingPathComponent("support/Archiver Keys.json")), again = try mac("a")
        #expect(again.state == .needsKey)
        again.add(.notes, id: "N", key: "n key")
        #expect(try Data(contentsOf: at.appendingPathComponent("support/Archiver Keys.json")) == before)
        #expect(!again.unlock(RecoveryKey().text))
        #expect(again.unlock(key))
        #expect(again.archiveKey(for: "N", typed: key) == "n key", "what came in while waiting is not lost")
        #expect(again.archiveKey(for: "M", typed: key) == "m key")
    }

    @Test func startingOverKeepsTheOldFile() throws {
        let ring = try mac("a"), at = root.appendingPathComponent("a")
        ring.add(.messages, id: "M", key: "m key")
        let old = ring.recoveryKey
        try FileManager.default.removeItem(at: at.appendingPathComponent("vault"))
        let again = try mac("a")
        again.add(.messages, id: "M", key: "m key")
        again.startOver()
        #expect(again.state == .open && again.recoveryKey != old && again.savedAt == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: at.appendingPathComponent("support").path).count == 2)
    }

    @Test func aDamagedFileIsNotReplaced() throws {
        let support = root.appendingPathComponent("a/support")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try Data("nonsense".utf8).write(to: support.appendingPathComponent("Archiver Keys.json"))
        let ring = try mac("a")
        ring.add(.messages, id: "M", key: "m key")
        #expect(try Data(contentsOf: support.appendingPathComponent("Archiver Keys.json")) == Data("nonsense".utf8))
        guard case .failed = ring.state else { Issue.record("should say so"); return }
    }
}
