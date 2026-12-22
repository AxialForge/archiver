import NotesTestSupport
import Foundation
import XCTest
@testable import NotesCore

final class NotesCoreTests: XCTestCase {
    private var root: URL!, fixture: Fixture!, archive: Archive!, key: MasterKey!
    private var folder: URL { root.appendingPathComponent("archive") }
    private struct Crash: Error {}

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        fixture = try Fixture(at: root.appendingPathComponent("home"))
        let file = root.appendingPathComponent("key")
        (archive, key) = try Archive.create(at: folder) { _ in FileKeyStore(file) }
    }
    override func tearDownWithError() throws {
        (archive, fixture) = (nil, nil)
        try FileManager.default.removeItem(at: root)
    }

    @discardableResult private func check(_ setup: (Importer) -> Void = { _ in }) throws -> RunSummary {
        let i = Importer(archive: archive, paths: fixture.paths)
        setup(i)
        return try i.run()
    }
    private func note(_ title: String) throws -> Archive.Note { try XCTUnwrap(archive.notes().first { $0.title == title }, title) }
    private func versions(_ title: String) throws -> [Archive.Version] { try archive.versions(of: note(title).id) }
    private func latest(_ title: String) throws -> Archive.Page { try archive.page(note(title).latestVersion) }
    private func bytes(_ n: Int, seed: Int = 7) -> Data { Data((0..<n).map { UInt8(truncatingIfNeeded: ($0 &* 31) ^ ($0 >> 8) ^ seed) }) }
    private func content(_ f: NoteFile?) throws -> Data {
        var d = Data()
        try archive.media.read(XCTUnwrap(f?.sha256)) { d.append($0) }
        return d
    }
    /// Every row that is history. If this is the same, the archive was not touched.
    private func dump() throws -> [String] {
        try ["note", "blob", "note_version", "version_attachment", "version_file", "memo", "memo_version"].flatMap { t in
            try archive.db.rows("SELECT * FROM \(t) ORDER BY 1") { r in t + (0..<r.columnCount).map { "\(r.value($0))" }.joined(separator: "|") }
        }
    }

    // MARK: Notes and versions

    func testArchivesNotesWithFolderAndDates() throws {
        try fixture.folder("Trips")
        try fixture.folder("Norway", in: "Trips")
        try fixture.note("a", [.title("Packing"), .bullet("Socks"), .task("Tickets", done: true)], in: "Norway", pinned: true)
        try fixture.note("b", [.title("Idea")])
        XCTAssertEqual(try check(), RunSummary(newNotes: 2))
        let n = try note("Packing")
        XCTAssertEqual([n.folder, n.account, n.preview], ["Trips / Norway", "iCloud", "• Socks ☑ Tickets"])
        XCTAssertEqual(n.createdAt, Int64(fixture.clock - 60 + 978_307_200) * 1000)
        XCTAssertTrue(n.isPinned)
        XCTAssertEqual(try archive.text(of: n.latestVersion), "Packing\n• Socks\n☑ Tickets")
        XCTAssertEqual(try check(), RunSummary(), "a second check adds nothing")
        XCTAssertNotNil(try archive.status().historyStart)
    }

    func testEveryEditIsAVersion() throws {
        try fixture.note("a", [.title("List"), .line("Milk"), .line("Eggs")])
        try check()
        try fixture.edit("a", [.title("List"), .line("Oat milk"), .line("Eggs")])
        XCTAssertEqual(try check().newVersions, 1)
        try fixture.edit("a", [.title("List"), .line("Oat milk")])
        try check()
        try fixture.edit("a", [.title("List"), .line("Milk"), .line("Eggs")]) // back to how it was
        try check()
        let v = try versions("List")
        XCTAssertEqual(try v.map { try archive.text(of: $0.id) }, ["List\nMilk\nEggs", "List\nOat milk", "List\nOat milk\nEggs", "List\nMilk\nEggs"])
        XCTAssertEqual(v.map(\.isFirst), [false, false, false, true])
        XCTAssertEqual(v.map { [$0.added, $0.removed, $0.edited] }, [[1, 0, 1], [0, 1, 0], [0, 0, 1], [0, 0, 0]])
    }

    func testAChangedDateAloneIsNoVersion() throws {
        try fixture.note("a", [.title("Same"), .line("Text that stays")])
        try check()
        try fixture.touch("a")
        XCTAssertEqual(try check(), RunSummary())
        let date = try note("Same").modifiedAt
        XCTAssertEqual(date, Int64(fixture.clock + 978_307_200) * 1000, "the date is still kept up to date")
        // Notes rewrites its data without a change a reader could see.
        for churn in 1...3 {
            try fixture.edit("a", [.title("Same"), .line("Text that stays")], churn: churn)
            XCTAssertEqual(try check(), RunSummary())
        }
        XCTAssertEqual(try versions("Same").count, 1)
    }

    func testMovingAndPinningIsNoVersion() throws {
        try fixture.folder("Work")
        try fixture.note("a", [.title("N")])
        try check()
        try fixture.move("a", to: "Work")
        try fixture.set("a", "ZISPINNED", .int(1))
        XCTAssertEqual(try check(), RunSummary())
        XCTAssertEqual(try note("N").folder, "Work")
        XCTAssertTrue(try note("N").isPinned)
        XCTAssertEqual(try versions("N").first?.folder, "Notes", "a version says where the note was then")
    }

    func testFormattingAloneIsAVersionWithTheSameText() throws {
        try fixture.note("a", [.title("N"), .text("word"), .line("")])
        try check()
        try fixture.edit("a", [.title("N"), .text("word", bold: true), .line("")])
        XCTAssertEqual(try check().newVersions, 1)
        XCTAssertEqual(try versions("N").map(\.hasSameText), [true, false])
    }

    func testOriginalDataOfEachVersionIsKept() throws {
        let one = AppleData.note([.title("N"), .line("one")]), two = AppleData.note([.title("N"), .line("two")])
        try fixture.note("a", [.title("N"), .line("one")])
        try check()
        try fixture.data("a", two)
        try check()
        XCTAssertEqual(try versions("N").map { try archive.body(of: $0.id) }, [two, one])
        XCTAssertTrue(try archive.db.first("SELECT raw FROM note_version") { $0.text(0) ?? "" }!!.contains("ZCREATIONDATE3"))
        // An older reader made a mistake. The next check repairs it from the original data, and adds no version.
        try archive.db.execute("UPDATE note_version SET text = 'wrong', content_key = 'old', parser = 0")
        XCTAssertEqual(try check(), RunSummary())
        XCTAssertEqual(try versions("N").map { try archive.text(of: $0.id) }, ["N\ntwo", "N\none"])
        XCTAssertEqual(try archive.searchNotes("wrong"), [])
    }

    // MARK: Deleting

    func testDeletedNotesStay() throws {
        try fixture.folder("TrashFolder")
        for id in ["a", "b", "c"] { try fixture.note(id, [.title("Note " + id), .line("text of " + id)]) }
        try check()
        try fixture.move("a", to: "TrashFolder")
        try fixture.remove("b")
        try check()
        XCTAssertEqual(try note("Note a").deleted, .trash)
        XCTAssertEqual(try note("Note b").deleted, .gone)
        XCTAssertNil(try note("Note c").deleted)
        XCTAssertEqual(try archive.text(of: note("Note b").latestVersion), "Note b\ntext of b")
        let first = try note("Note a").deletedAt
        try fixture.remove("a")
        try check { $0.now = { nowMilliseconds() + 90_000 } }
        XCTAssertEqual(try note("Note a").deleted, .gone)
        XCTAssertEqual(try note("Note a").deletedAt, first, "the day it was deleted stays")
        try fixture.note("b", [.title("Note b"), .line("text of b")]) // recovered
        XCTAssertEqual(try check(), RunSummary())
        XCTAssertNil(try note("Note b").deleted)
        XCTAssertEqual(try archive.status().deletedButKept, 1)
    }

    func testAnEmptyOrSignedOutMacDeletesNothing() throws {
        try fixture.account("WORK", "Work account")
        try fixture.note("a", [.title("Home")])
        try fixture.note("w", [.title("Office")], account: "WORK")
        try check()
        try fixture.remove("w")
        try fixture.remove("WORK")
        XCTAssertEqual(try check().notes.count, 1)
        XCTAssertNil(try note("Office").deleted, "signed out is not deleted")
        try fixture.remove("a")
        XCTAssertEqual(try check().notes.count, 1)
        XCTAssertNil(try note("Home").deleted)
    }

    func testTheDatabaseRefusesToLoseHistory() throws {
        try fixture.note("a", [.title("N")])
        try fixture.memo("m", name: "M", seconds: 1, audio: bytes(10))
        try check()
        for t in ["note", "note_version", "blob", "memo", "memo_version"] { XCTAssertThrowsError(try archive.db.execute("DELETE FROM \(t)"), t) }
        XCTAssertThrowsError(try archive.db.execute("UPDATE note_version SET body = 'x'"))
        XCTAssertThrowsError(try archive.db.execute("UPDATE blob SET data = 'x'"))
        XCTAssertThrowsError(try archive.db.execute("UPDATE memo_version SET sha256 = 'x'"))
    }

    // MARK: Attachments

    func testTablesAreTextToo() throws {
        try fixture.note("a", [.title("Costs"), .attachment("t", "com.apple.notes.table"), .line("")])
        try fixture.table("t", on: "a", [["Tent", "120"], ["Lamp", "30"]])
        try check()
        XCTAssertEqual(try archive.text(of: note("Costs").latestVersion), "Costs\nTent | 120\nLamp | 30")
        try fixture.set("t", "ZMERGEABLEDATA1", .blob(AppleData.table([["Tent", "150"], ["Lamp", "30"]])))
        XCTAssertEqual(try check().newVersions, 1, "a cell changed, the note's own text did not")
        XCTAssertEqual(try archive.searchNotes("150").count, 1)
        try fixture.set("t", "ZMERGEABLEDATA1", .blob(AppleData.table([["Tent", "150"], ["Lamp", "30"]], removedRow: ["x", "y"])))
        XCTAssertEqual(try check().newVersions, 0, "the same table, stored differently")
    }

    func testFilesPicturesAndLinks() throws {
        let photo = bytes(3_000_000), pdf = bytes(5000, seed: 3)
        try fixture.note("a", [.title("Stuff"), .attachment("p", "public.jpeg"), .line(""), .attachment("d", "com.adobe.pdf"), .line("after"), .attachment("u", "public.url"), .line(""), .text("see "), .attachment("h", "com.apple.notes.inlinetextattachment.hashtag"), .line("")])
        try fixture.file("p", "public.jpeg", on: "a", name: "photo.jpg", data: photo, found: "Waterfall sign")
        try fixture.file("d", "com.adobe.pdf", on: "a", name: "../../plan.pdf", data: nil)
        try fixture.write(pdf, "Accounts/ACCOUNT-1/Media/MEDIA-d/1_GEN/.._.._plan.pdf")
        try fixture.link("u", on: "a", "https://example.com", title: "Example")
        try fixture.tag("h", on: "a", "#cabin")
        XCTAssertEqual(try check(), RunSummary(newNotes: 1, newFiles: 2))
        XCTAssertEqual(try archive.text(of: note("Stuff").latestVersion), "Stuff\n[photo.jpg]\n[.._.._plan.pdf]\nafter\nExample https://example.com\nsee #cabin")
        let page = try latest("Stuff")
        XCTAssertEqual(try content(page.attachment("p")?.files.first), photo)
        XCTAssertEqual(try content(page.attachment("d")?.files.first), pdf)
        XCTAssertEqual(try archive.searchNotes("waterf").first?.snippet.hasPrefix("In a picture"), true)
        XCTAssertEqual(try archive.searchNotes("#cabin").count, 1)
        XCTAssertEqual(try archive.verify(), [])
    }

    func testAPlaceIsNoChangeButAnotherPictureIs() throws {
        let one = bytes(1000), two = bytes(1000, seed: 9)
        try fixture.note("a", [.title("N"), .attachment("p", "public.jpeg"), .line("")])
        try fixture.file("p", "public.jpeg", on: "a", name: "p.jpg", data: one)
        try check()
        try fixture.rewriteFile("p", name: "p.jpg", data: one, generation: "2_GEN")
        XCTAssertEqual(try check(), RunSummary(), "written again, the same picture")
        try fixture.rewriteFile("p", name: "p.jpg", data: two, generation: "3_GEN")
        XCTAssertEqual(try check(), RunSummary(newVersions: 1, newFiles: 1))
        XCTAssertEqual(try versions("N").map { try content(archive.attachments(of: $0.id).first?.files.first) }, [two, one])
        // A later edit keeps the picture, although Notes no longer has the file.
        try FileManager.default.removeItem(at: fixture.notesFolder.appendingPathComponent(fixture.mediaPlace("p", "p.jpg", "3_GEN")))
        try fixture.edit("a", [.title("N"), .attachment("p", "public.jpeg"), .line(""), .line("more")])
        XCTAssertEqual(try check(), RunSummary(newVersions: 1))
        XCTAssertEqual(try content(latest("N").attachment("p")?.files.first), two)
    }

    func testAMissingFileArrivesLater() throws {
        try fixture.note("a", [.title("N"), .attachment("p", "public.jpeg"), .line("")])
        try fixture.file("p", "public.jpeg", on: "a", name: "p.jpg", data: nil)
        XCTAssertEqual(try check().missingFiles, 1)
        XCTAssertEqual(try latest("N").attachment("p")?.files.first?.problem, "not on this Mac")
        // An edit in the meantime. The file belongs to both versions.
        try fixture.edit("a", [.title("N"), .attachment("p", "public.jpeg"), .line("x")])
        XCTAssertEqual(try check().missingFiles, 2)
        try fixture.write(bytes(500), fixture.mediaPlace("p", "p.jpg"))
        XCTAssertEqual(try check { $0.postpone = { _ in true } }.missingFiles, 2)
        XCTAssertEqual(try archive.status().postponedFiles, 2)
        XCTAssertEqual(try check(), RunSummary(newFiles: 1), "and no new version")
        for v in try versions("N") { XCTAssertEqual(try content(archive.attachments(of: v.id).first?.files.first), bytes(500)) }
    }

    func testScansAndHandwriting() throws {
        try fixture.note("a", [.title("Papers"), .attachment("s", "com.apple.notes.gallery"), .line(""), .attachment("w", "com.apple.paper"), .line("")])
        try fixture.scan("s", on: "a", pages: [("one", bytes(10, seed: 1)), ("two", bytes(10, seed: 2)), ("three", bytes(10, seed: 3))], title: "Lease")
        try fixture.drawing("w", on: "a", picture: bytes(50))
        try check()
        let page = try latest("Papers"), scan = try XCTUnwrap(page.attachment("s"))
        XCTAssertEqual(page.parts(of: scan).map(\.uuid), ["one", "two", "three"])
        XCTAssertEqual(try content(page.parts(of: scan)[1].files.first), bytes(10, seed: 2))
        let paper = try XCTUnwrap(page.attachment("w"))
        XCTAssertEqual(paper.files.map(\.role), [.preview, .original, .original])
        XCTAssertEqual(paper.files.dropFirst().map(\.name), ["Data/strokes", "info"])
        XCTAssertEqual(try archive.text(of: note("Papers").latestVersion), "Papers\n[Lease]\n[Drawing]")
        try fixture.redraw("w", picture: bytes(50), generation: "2")
        XCTAssertEqual(try check().newVersions, 0, "the same picture again")
        try fixture.redraw("w", picture: bytes(50, seed: 8), generation: "3")
        XCTAssertEqual(try check().newVersions, 1, "something was drawn")
    }

    // MARK: Locked notes

    func testLockedNotesAreListedAndNeverRead() throws {
        try fixture.note("a", [.title("Diary"), .line("open words")])
        try fixture.note("l", [.title("x")])
        try fixture.lock("l", title: "Bank")
        try check()
        XCTAssertTrue(try note("Bank").isLocked)
        XCTAssertNil(try latest("Bank").content)
        XCTAssertNil(try versions("Bank").first?.problem)
        XCTAssertEqual(try archive.searchNotes("Bank").count, 1)
        XCTAssertEqual(try archive.status().lockedNotes, 1)
        try fixture.touch("l")
        XCTAssertEqual(try check(), RunSummary())
        try fixture.lock("l", title: "Bank", secret: 2)
        XCTAssertEqual(try check().newVersions, 1, "Apple's locked data changed, so it is kept")
        // Locking a note that was open.
        try fixture.lock("a", title: "Diary")
        XCTAssertEqual(try check().newVersions, 1)
        XCTAssertEqual(try versions("Diary").map(\.isLocked), [true, false])
        XCTAssertEqual(try archive.text(of: versions("Diary")[1].id), "Diary\nopen words", "what was archived before stays")
    }

    // MARK: Trouble

    func testAnUnknownLayoutTouchesNothing() throws {
        try fixture.note("a", [.title("N")])
        try fixture.memo("m", name: "Memo", seconds: 3, audio: bytes(100))
        try check()
        let before = try dump()
        try fixture.edit("a", [.title("N"), .line("new")])
        try fixture.notes.execute("ALTER TABLE ZICNOTEDATA RENAME COLUMN ZDATA TO ZDATA9")
        XCTAssertThrowsError(try check()) { XCTAssertEqual($0 as? ArchiveError, .unsupportedSource(missing: ["ZICNOTEDATA.ZDATA"])) }
        XCTAssertEqual(try dump(), before)
        XCTAssertEqual(try archive.lastRun()?.status, "failed")
        XCTAssertTrue(try archive.status().lastProblem?.contains("ZICNOTEDATA.ZDATA") == true)
        try fixture.notes.execute("ALTER TABLE ZICNOTEDATA RENAME COLUMN ZDATA9 TO ZDATA; UPDATE Z_PRIMARYKEY SET Z_NAME = 'ICPage' WHERE Z_NAME = 'ICNote'")
        XCTAssertThrowsError(try check())
        XCTAssertEqual(try dump(), before)
        // A problem with one app does not stop the other.
        try fixture.memo("m2", name: "Second", seconds: 3, audio: bytes(100, seed: 2))
        XCTAssertThrowsError(try check())
        XCTAssertEqual(try archive.memos().count, 2)
        try fixture.notes.execute("UPDATE Z_PRIMARYKEY SET Z_NAME = 'ICNote' WHERE Z_NAME = 'ICPage'")
        try fixture.memos.execute("ALTER TABLE ZCLOUDRECORDING RENAME COLUMN ZUNIQUEID TO ZNEW")
        XCTAssertThrowsError(try check())
        XCTAssertEqual(try versions("N").count, 2)
        XCTAssertEqual(try archive.memos().map(\.deleted), [nil, nil])
    }

    func testANewTextFormatStopsTheCheckButOneOddNoteIsKept() throws {
        for i in 0..<4 { try fixture.note("n\(i)", [.title("N\(i)")]) }
        try check()
        let odd = AppleData.gzip(Array("something new".utf8))
        try fixture.data("n0", odd)
        XCTAssertEqual(try check().newVersions, 1)
        XCTAssertEqual(try versions("N0").first?.problem, NoteContent.unreadable)
        XCTAssertEqual(try archive.body(of: note("N0").latestVersion), odd)
        let before = try dump()
        for i in 1..<4 { try fixture.data("n\(i)", odd) }
        XCTAssertThrowsError(try check())
        XCTAssertEqual(try dump(), before)
    }

    func testNotesStillInICloudAreWaitedFor() throws {
        try fixture.note("a", [.title("N"), .line("x")])
        try check()
        try fixture.data("a", nil)
        try fixture.note("b", [.title("Later")])
        try fixture.data("b", nil)
        XCTAssertEqual(try check(), RunSummary(waitingNotes: 2))
        XCTAssertNil(try note("N").deleted)
        XCTAssertEqual(try versions("N").count, 1)
        XCTAssertEqual(try archive.status().waitingNotes, 2)
    }

    func testACrashHalfwayLosesAndDoublesNothing() throws {
        for i in 0..<5 {
            try fixture.note("n\(i)", [.title("N\(i)"), .attachment("p\(i)", "public.jpeg"), .line("")])
            try fixture.file("p\(i)", "public.jpeg", on: "n\(i)", name: "p.jpg", data: bytes(1000, seed: i))
            try fixture.memo("m\(i)", name: "M\(i)", seconds: 1, audio: bytes(2000, seed: i + 50))
        }
        XCTAssertThrowsError(try check { $0.checkpoint = { if $0 == "before commit" { throw Crash() } } })
        XCTAssertEqual(try archive.notes().count, 0, "all notes or none")
        for _ in 1...4 {
            XCTAssertThrowsError(try check { $0.checkpoint = { if $0 == "file saved" { throw Crash() } } })
            XCTAssertEqual(try archive.notes().count, 5)
            // As after a real crash: opened again, with leftovers.
            try Data("half".utf8).write(to: folder.appendingPathComponent("media/tmp/left"))
            archive = nil
            archive = try Archive.open(at: folder, key: key)
        }
        try check()
        XCTAssertEqual(try archive.status().missingFiles, 0)
        XCTAssertEqual(try [archive.status().versions, archive.status().memos, archive.status().files], [5, 5, 10])
        XCTAssertEqual(try archive.verify(), [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("media/tmp").path), [])
        XCTAssertEqual(try check(), RunSummary())
    }

    func testAppleFilesAreNotTouched() throws {
        try fixture.note("a", [.title("N"), .attachment("p", "public.jpeg"), .line("")])
        try fixture.file("p", "public.jpeg", on: "a", name: "p.jpg", data: bytes(1000))
        try fixture.memo("m", name: "M", seconds: 1, audio: bytes(10))
        try fixture.closeApps()
        func state() throws -> [String: Data] {
            let all = FileManager.default.enumerator(at: fixture.home, includingPropertiesForKeys: nil)!.allObjects as! [URL]
            return Dictionary(uniqueKeysWithValues: try all.filter { !$0.hasDirectoryPath }.map { ($0.path, try Data(contentsOf: $0)) })
        }
        let before = try state()
        XCTAssertFalse(before.keys.contains { $0.hasSuffix("-wal") || $0.hasSuffix("-shm") })
        XCTAssertEqual(try check().newNotes, 1)
        XCTAssertEqual(try state(), before, "no file changed, and no new one beside Apple's")
        // Not even in a folder that cannot be written to.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: fixture.notesFolder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.notesFolder.path) }
        XCTAssertEqual(try check(), RunSummary())
    }

    func testNotesCanWriteDuringACheck() throws {
        try fixture.note("a", [.title("N")])
        let source = try NotesSource(path: fixture.paths.notes)
        try source.checkLayout()
        try fixture.edit("a", [.title("N"), .line("typed just now")])
        XCTAssertEqual(try source.read().notes.count, 1)
        try check()
        XCTAssertEqual(try archive.text(of: note("N").latestVersion), "N\ntyped just now")
    }

    func testNoAccessIsSaidPlainly() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: fixture.notesFolder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.notesFolder.path) }
        XCTAssertThrowsError(try check()) { XCTAssertEqual($0 as? ArchiveError, .noAccess(fixture.paths.notes)) }
    }

    // MARK: Search

    func testSearchFindsWordsThatWereRemoved() throws {
        try fixture.note("a", [.title("Recipe"), .line("Add saffron and salt")])
        try check()
        try fixture.edit("a", [.title("Recipe"), .line("Add salt")])
        try check()
        let hit = try XCTUnwrap(archive.searchNotes("saffr").first)
        XCTAssertTrue(hit.isEarlier)
        XCTAssertFalse(try XCTUnwrap(archive.searchNotes("salt").first).isEarlier)
        for odd in ["\"", "a OR", "*", "NEAR(", "title:x", "'; DROP"] { _ = try archive.searchNotes(odd) }
    }

    // MARK: Voice memos

    func testVoiceMemos() throws {
        let sound = bytes(200_000)
        try fixture.memo("m1", name: "Song idea", seconds: 62.5, audio: sound, folder: "Music")
        try fixture.memo("m2", name: "Lecture", seconds: 10, audio: nil)
        XCTAssertEqual(try check(), RunSummary(newMemos: 2, newFiles: 1, missingFiles: 1))
        let m = try XCTUnwrap(archive.memos(matching: "song").first)
        XCTAssertEqual([m.name, m.folder, m.latest.fileName], ["Song idea", "Music", "m1.m4a"])
        XCTAssertEqual(m.latest.duration, 62.5)
        XCTAssertEqual(try archive.memos().map(\.name), ["Lecture", "Song idea"], "newest first")

        try bytes(300).write(to: fixture.recordings.appendingPathComponent("m2.m4a"))
        XCTAssertEqual(try check(), RunSummary(newFiles: 1), "it arrived from iCloud")
        try fixture.setMemo("m1", "ZENCRYPTEDTITLE", .text("Chorus"))
        XCTAssertEqual(try check().newVersions, 1)
        XCTAssertEqual(try archive.memos(matching: "song").first?.name, "Chorus", "found by its old name")
        XCTAssertEqual(try archive.memos(matching: "chorus").first?.latest.size, 200_000)

        let trimmed = bytes(90_000, seed: 1)
        try trimmed.write(to: fixture.recordings.appendingPathComponent("m1.m4a"))
        XCTAssertEqual(try check(), RunSummary(newVersions: 1, newFiles: 1))
        XCTAssertEqual(try archive.memos(matching: "song").first?.versions.map(\.size), [90_000, 200_000, 200_000], "the longer recording is still here")
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: fixture.recordings.appendingPathComponent("m1.m4a").path)
        XCTAssertEqual(try check(), RunSummary())

        try fixture.setMemo("m1", "ZEVICTIONDATE", .real(fixture.clock))
        try fixture.removeMemo("m2")
        try check()
        XCTAssertEqual(try archive.memos().map(\.deleted), [.gone, .trash])
        XCTAssertEqual(try archive.verify(), [])
    }

    func testAMacWithoutVoiceMemos() throws {
        try fixture.note("a", [.title("N")])
        try fixture.closeApps()
        try FileManager.default.removeItem(at: fixture.recordings.deletingLastPathComponent())
        XCTAssertEqual(try check(), RunSummary(newNotes: 1))
    }

    // MARK: Encryption

    func testNothingReadableOnDisk() throws {
        try fixture.note("a", [.title("Topsecret title"), .line("hidden words")])
        try fixture.memo("m", name: "Whispered name", seconds: 1, audio: Data(repeating: 65, count: 5000))
        try check()
        for case let url as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)! where !url.hasDirectoryPath {
            let data = try Data(contentsOf: url)
            for word in ["Topsecret", "hidden", "Whispered", "AAAAAAAA", "SQLite format"] { XCTAssertNil(data.range(of: Data(word.utf8)), "\(word) in \(url.lastPathComponent)") }
        }
        XCTAssertThrowsError(try Archive.open(at: folder, key: MasterKey())) { XCTAssertEqual($0 as? ArchiveError, .wrongKey) }
        XCTAssertNoThrow(try Archive.open(at: folder, key: MasterKey(recoveryKey: key.recoveryKey)))
    }

    func testOneCheckAtATime() throws {
        let lock = try archive.lock()
        XCTAssertThrowsError(try check()) { XCTAssertEqual($0 as? ArchiveError, .alreadyRunning) }
        withExtendedLifetime(lock) {}
    }
}
