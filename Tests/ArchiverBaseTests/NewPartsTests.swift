import AppKit
@testable import ArchiverBase
@testable import ArchiverKit
import Foundation
import Testing

@MainActor @Suite final class NewPartsTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    init() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: root) }

    // MARK: The restore test

    @Test func aRestoreTestIsJudgedFairly() {
        #expect(Rehearsal.judge(items: 10, expected: 10, lost: 0, missing: 0).problem == nil)
        #expect(Rehearsal.judge(items: 10, expected: 10, lost: 2, missing: 2).problem == nil, "missing already when it was backed up")
        #expect(Rehearsal.judge(items: 9, expected: 10, lost: 0, missing: 0).problem != nil)
        #expect(Rehearsal.judge(items: 10, expected: 10, lost: 3, missing: 2).problem == "1 file did not come back.")
    }

    @Test func aRestoreTestComesOnceAMonth() {
        let now = Date(), day = 86_400.0
        func due(_ last: RehearsalRecord?, _ backup: Date?) -> Bool { RehearsalRecord.isDue(last, lastBackup: backup, now: now) }
        #expect(!due(nil, nil), "nothing to test")
        #expect(due(nil, now))
        #expect(!due(.init(at: now - 29 * day, problem: nil), now) && due(.init(at: now - 31 * day, problem: nil), now))
        #expect(!due(.init(at: now - 2 * day, problem: "x"), now - 3 * day), "nothing has changed since it failed")
        #expect(due(.init(at: now - 2 * day, problem: "x"), now - day))
    }

    // MARK: Keys and small things next to a backup

    private func ring(_ name: String) throws -> KeyRing {
        let at = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: at, withIntermediateDirectories: true)
        return KeyRing(vault: FileVault(url: at.appendingPathComponent("vault")), folder: at.appendingPathComponent("support"), defaults: UserDefaults(suiteName: "archiver.test.\(UUID().uuidString)")!)
    }

    @Test func theBackupsOwnKeyFileIsWhatCounts() async throws {
        let r = try ring("a"), drive = root.appendingPathComponent("drive")
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        r.add(.notes, id: "N", key: "n key")
        #expect(r.backupKey(for: "N", near: [drive]) == nil, "the key on this Mac does not help there")
        try await r.writeCopy(into: drive)
        #expect(r.backupKey(for: "N", near: [drive]) == "n key")
        #expect(try ring("b").backupKey(for: "N", near: [drive]) == nil, "another recovery key")
    }

    @Test func correctionsGoAlongAndComeBack() async throws {
        defer { KeyRing.extras = [:] }
        for plain in [false, true] {
            let r = try ring("x\(plain)"), drive = root.appendingPathComponent("drive\(plain)")
            try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
            _ = r.setPlain(plain)
            r.add(.messages, id: "M", key: "m key")
            var back: Data?
            KeyRing.extras = ["insights": (save: { Data("Maya is Maya".utf8) }, restore: { back = $0 })]
            try await r.writeCopy(into: drive)
            let raw = try String(decoding: Data(contentsOf: drive.appendingPathComponent("Archiver Extras.json")), as: UTF8.self)
            #expect(raw.contains(Data("Maya is Maya".utf8).base64EncodedString()) == plain, "readable only without full encryption")
            try ring("new\(plain)").restoreExtras(from: [drive], typed: r.recoveryKey ?? "")
            #expect(back == Data("Maya is Maya".utf8))
            back = nil
            if !plain { try ring("other").restoreExtras(from: [drive], typed: RecoveryKey().text); #expect(back == nil, "not with another key") }
        }
    }

    // MARK: Words in files

    @Test func wordsAreFoundWithTheTextAroundThem() {
        let words = ["a": "Receipt\nWalnut board 1200 x 250, paid in cash at the Lakeside lumber yard on a rainy Tuesday", "b": "", "c": "Café menu"]
        #expect(WordsIndex.search("walnut", in: words).keys.sorted() == ["a"])
        #expect(WordsIndex.search("cafe", in: words)["c"] == "Café menu")
        #expect(WordsIndex.search("walnut tuesday", in: words)["a"]?.contains("Receipt Walnut board") == true)
        #expect(WordsIndex.search("walnut friday", in: words).isEmpty && WordsIndex.search(" ", in: words).isEmpty)
    }

    @Test func theIndexIsSealedAndCanBeErased() throws {
        let file = root.appendingPathComponent("Words"), vault = SealedVault(name: "words", demo: root)
        let i = WordsIndex(vault: vault, file: file)
        i.add("the door code", for: "s1"); i.add("", for: "s2"); i.save()
        #expect(try !Data(contentsOf: file).contains(Data("door".utf8)))
        let again = WordsIndex(vault: vault, file: file)
        #expect(again.has("s1") && again.has("s2") && !again.has("s3") && again.search("door").count == 1)
        again.forget()
        #expect(again.search("door").count == 1, "read again when needed")
        again.erase()
        #expect(!FileManager.default.fileExists(atPath: file.path) && again.count == 0)
    }

    @Test func aPictureIsRead() throws {
        let image = NSImage(size: NSSize(width: 900, height: 300), flipped: false) { r in
            NSColor.white.setFill(); r.fill()
            ("Walnut board 4471" as NSString).draw(at: NSPoint(x: 40, y: 110), withAttributes: [.font: NSFont.systemFont(ofSize: 80), .foregroundColor: NSColor.black])
            return true
        }
        let data = try #require(image.tiffRepresentation), text = try #require(PictureWords.read(data))
        #expect(text.contains("Walnut") && text.contains("4471"))
        #expect(PictureWords.read(Data("not a picture".utf8)) == nil)
    }
}
