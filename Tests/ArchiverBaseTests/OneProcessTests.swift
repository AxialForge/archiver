import ArchiverKit
import Foundation
import Testing
@testable import CalendarCore
@testable import ContactsCore
@testable import MessagesCore
@testable import NotesCore
@testable import VoicemailCore

/// The first four engines were apps of their own. These hold what must stay true now that they share a process,
/// and what must never change because archives made by those apps depend on it.
@Suite struct OneProcessTests {
    private let bytes = Data(0..<32)
    private func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }

    /// The values come from the separate apps' own code.
    @Test func keysAreThoseOfTheSeparateApps() throws {
        #expect(try hex(MessagesCore.MasterKey(bytes: bytes).databaseKey) == "d735d07dbb515955e1f0569eb1c7d19eccec380b8dc26dd618ca6066c526250a")
        #expect(try hex(VoicemailCore.MasterKey(bytes: bytes).databaseKey) == "310f39a1806b89a326db599a935b08fe2a2e95d10def470cfdbafa8cf10a2edc")
        #expect(try hex(ContactsCore.MasterKey(bytes: bytes).databaseKey) == "45748e8aeef2251b63390ae40c0dacd7e09e8526011784cb55423b3d98f6505b")
        #expect(try hex(NotesCore.MasterKey(bytes: bytes).databaseKey) == "4a2b42d018908193f9cc056c5ed909bca41ed61e42e75e796b0fa447d6591903")
        #expect(try hex(CalendarCore.MasterKey(bytes: bytes).databaseKey) == "0ea9a0c495699951db25913c008ec6e63c9bdcee02593304f8b37177f7dc8efa")
        #expect(try CalendarCore.MasterKey(bytes: bytes).recoveryKey == MessagesCore.MasterKey(bytes: bytes).recoveryKey)
        #expect(try MessagesCore.MasterKey(bytes: bytes).recoveryKey == "AAAS-EA2E-AWDA-QCAK-BJFS-2DJQ-B6JB-CESV-CSLT-NF22-DEPB-YHA7-D2RY-GDQP")
    }

    @Test func keychainItemsNeverMix() {
        let new = [MessagesCore.KeychainKeyStore.service, VoicemailCore.KeychainKeyStore.service, ContactsCore.KeychainKeyStore.service, NotesCore.KeychainKeyStore.service, CalendarCore.KeychainKeyStore.service]
        let old = [MessagesCore.KeychainKeyStore.oldService, VoicemailCore.KeychainKeyStore.oldService, ContactsCore.KeychainKeyStore.oldService, NotesCore.KeychainKeyStore.oldService]
        #expect(Set(new + old).count == 9)
        #expect(old == ["message-archiver.archive-key", "voicemail-archiver.archive-key", "contacts-archiver.archive-key", "notes-archiver.archive-key"])
    }

    /// All of them open their first encrypted database together, as they do when the app starts.
    @Test func allEnginesCanStartAtOnce() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for n in 0..<4 {
                let at = root.appendingPathComponent("\(n)"), key = { (name: String) in root.appendingPathComponent("\(name)\(n).key") }
                group.addTask { _ = try MessagesCore.Archive.create(at: at.appendingPathComponent("m")) { _ in MessagesCore.FileKeyStore(key("m")) } }
                group.addTask { _ = try VoicemailCore.Archive.create(at: at.appendingPathComponent("v")) { _ in VoicemailCore.FileKeyStore(key("v")) } }
                group.addTask { _ = try ContactsCore.Archive.create(at: at.appendingPathComponent("c")) { _ in ContactsCore.FileKeyStore(key("c")) } }
                group.addTask { _ = try NotesCore.Archive.create(at: at.appendingPathComponent("n")) { _ in NotesCore.FileKeyStore(key("n")) } }
                group.addTask { _ = try CalendarCore.Archive.create(at: at.appendingPathComponent("k")) { _ in CalendarCore.FileKeyStore(key("k")) } }
            }
            try await group.waitForAll()
        }
    }

    /// Raw values are in settings, key files and folder names. New kinds go last.
    @Test func kindsKeepTheirNamesAndOrder() { #expect(ArchiveKind.allCases.map(\.rawValue) == ["messages", "voicemail", "contacts", "notes", "calendar"]) }

    /// Calendar never was an app of its own, so there is never anything to take over.
    @MainActor @Test func calendarHasNoOldApp() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), suite = "archiver.test.\(UUID().uuidString)", mine = try #require(UserDefaults(suiteName: suite))
        defer { mine.removePersistentDomain(forName: suite) }
        let place = ArchivePlace(.calendar, options: StartOptions(arguments: ["app"]), defaults: mine, storageRoot: root)
        place.copyOldSettings()
        #expect(!place.isRemembered && !place.isOldAppRunning && place.folder.path == place.storage.path)
        #expect(!ArchiveKind.calendar.needsFullDiskAccess)
    }

    @Test func notificationsFindTheirArchive() {
        for kind in ArchiveKind.allCases { #expect(ArchiveKind(notificationID: kind.notificationID("backup-late")) == kind) }
        #expect(ArchiveKind(notificationID: "something else") == nil)
    }

    @Test func aDemoStaysInItsFolder() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let options = StartOptions(arguments: ["app", "--demo", root.path])
        for kind in ArchiveKind.allCases {
            let place = ArchivePlace(kind, options: options)
            #expect(place.folder.path == "\(root.path)/\(kind.rawValue)/archive")
            place.remember(URL(fileURLWithPath: "/elsewhere"))
            #expect(place.folder.path == "\(root.path)/\(kind.rawValue)/archive")
        }
    }

    /// Uses made-up settings files, never those of the real apps.
    @Test func oldArchivesAreOfferedAndKeepTheirSettings() throws {
        let old = "archiver.test.\(UUID().uuidString)", new = "archiver.test.\(UUID().uuidString)", mine = try #require(UserDefaults(suiteName: new))
        let made = FileManager.default.temporaryDirectory.appendingPathComponent(old), there = made.appendingPathComponent("archive")
        try FileManager.default.createDirectory(at: there, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: there.appendingPathComponent("archive.json"))
        defer { try? FileManager.default.removeItem(at: made); UserDefaults.standard.removePersistentDomain(forName: old); mine.removePersistentDomain(forName: new) }
        UserDefaults.standard.setPersistentDomain(["archiveFolder": there.path, "checkInterval": 300, "backupDestinations": Data([1, 2]), "reminderDays": 7, "looksForVersions": true, "theme": "dark"], forName: old)
        mine.set(1, forKey: "reminderDays")
        let place = ArchivePlace(.messages, options: StartOptions(arguments: ["app"]), oldDomain: old, defaults: mine, storageRoot: made.appendingPathComponent("Storage"))
        #expect(place.folder.path == there.path)
        #expect(!place.isRemembered, "found, but not opened without a click")
        place.copyOldSettings()
        place.remember(place.folder)
        #expect(place.isRemembered)
        #expect(mine.integer(forKey: "checkInterval") == 300)
        #expect(mine.data(forKey: "backupDestinations") == Data([1, 2]))
        #expect(mine.integer(forKey: "reminderDays") == 1, "a choice made here wins")
        #expect(mine.object(forKey: "looksForVersions") == nil, "going online is asked again")
        #expect(UserDefaults.standard.persistentDomain(forName: old)?.count == 6, "the old app's settings stay as they were")
    }
}
