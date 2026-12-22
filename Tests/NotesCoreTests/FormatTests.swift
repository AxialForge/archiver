import NotesTestSupport
import CoreData
import XCTest
@testable import NotesCore

/// The files in `Apple/` were written by macOS 27's own Notes code, from made-up text. They show that the reader
/// understands Apple's data, and not only what our own test data looks like.
final class FormatTests: XCTestCase {
    private func apple(_ name: String) throws -> Data { try Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "Apple/" + name, withExtension: "bin"))) }

    func testReadsANoteWrittenByApple() throws {
        let id = "11111111-2222-3333-4444-555555555555"
        let table = NoteAttachment(uuid: id, parent: nil, uti: "com.apple.notes.table", name: "Table", url: nil, altText: nil, data: try apple("table"), files: [], raw: "")
        let c = NoteContent(body: try apple("note"), attachments: [table])
        XCTAssertNil(c.problem)
        XCTAssertEqual(c.text, """
            Made-up trip
            • Pack the 🎒 bag
                1. Buy apples
            ☐ Call the hotel
            ☑ Done thing
            A table:
            Item | Price
            Lamp é | \n\
            Tent | 120
            Last line é
            """.replacingOccurrences(of: "\\\n", with: ""))
        XCTAssertEqual(c.blocks.count, 8)
        XCTAssertEqual(c.blocks[6], .table([["Item", "Price"], ["Lamp é", ""], ["Tent", "120"]]))
        // The same table before its last row was removed and another one moved.
        XCTAssertEqual(AppleObjectGraph(packed: try apple("table-before"))?.table(), [["Item", "Price"], ["Tent", "120"], ["Lamp é", ""], ["Removed", ""]])
        guard case .paragraph(let last) = c.blocks[7] else { return XCTFail() }
        XCTAssertEqual(last.spans.map(\.text), ["Last ", "line é"])
        XCTAssertTrue(last.spans[0].isItalic && last.spans[0].isUnderlined && last.spans[0].isStruck && !last.spans[0].isBold)
        XCTAssertTrue(last.spans[1].isBold)
        XCTAssertEqual(last.spans[1].link, "https://example.com/x")
    }

    func testReadsScanPagesInOrder() throws {
        XCTAssertEqual(AppleObjectGraph(packed: try apple("gallery"))?.pages(), ["PAGE-B", "PAGE-A", "PAGE-C"], "in the order they were added")
        XCTAssertEqual(AppleObjectGraph(packed: AppleData.scan(pages: ["x", "y", "z"]))?.pages(), ["x", "y", "z"])
    }

    func testTables() {
        let rows = [["a", "b", "c"], ["1", "", "3"]]
        XCTAssertEqual(AppleObjectGraph(packed: AppleData.table(rows))?.table(), rows)
        XCTAssertEqual(AppleObjectGraph(packed: AppleData.table(rows, rightToLeft: true))?.table(), rows)
        XCTAssertEqual(AppleObjectGraph(packed: AppleData.table(rows, removedRow: ["old", "old", "old"]))?.table(), rows, "a deleted row does not come back")
        XCTAssertNil(AppleObjectGraph(packed: AppleData.scan(pages: ["x"]))?.table())
    }

    /// Cut, flipped and random data must never crash the app or run forever.
    func testDamagedDataDoesNotCrash() throws {
        var random = SystemRandomNumberGenerator()
        for name in ["note", "table", "table-before", "gallery"] {
            let good = try apple(name), plain = try XCTUnwrap(Gzip.unpack(good))
            for cut in stride(from: 0, to: good.count, by: 7) { XCTAssertNil(Gzip.unpack(good.prefix(cut))) }
            for _ in 0..<1500 {
                var bad = [UInt8](plain)
                for _ in 0..<Int.random(in: 1...6, using: &random) { bad[Int.random(in: 0..<bad.count, using: &random)] = .random(in: 0...255, using: &random) }
                let packed = AppleData.gzip(bad)
                _ = NoteContent(body: packed, attachments: [])
                _ = AppleObjectGraph(packed: packed)?.table()
                _ = AppleObjectGraph(packed: packed)?.pages()
            }
        }
        var wrong = try apple("note")
        wrong[60] ^= 4
        XCTAssertNil(Gzip.unpack(wrong), "the checksum finds one flipped bit")
    }

    func testEmptyNoteIsNotAProblem() {
        let c = NoteContent(body: AppleData.note([]), attachments: [])
        XCTAssertNil(c.problem)
        XCTAssertEqual([c.text, "\(c.blocks.count)"], ["", "0"])
    }

    func testWhatCountsAsAChange() {
        func key(_ p: [AppleData.Piece], _ churn: Int = 0) -> String { NoteContent(body: AppleData.note(p, churn: churn), attachments: []).key }
        let note: [AppleData.Piece] = [.title("Shopping"), .task("Milk"), .text("Call "), .text("Ann", bold: true), .line("")]
        XCTAssertEqual(key(note), key(note, 1), "other bookkeeping and other runs, the same note")
        XCTAssertEqual(key(note), key(note, 2))
        XCTAssertNotEqual(key(note), key([.title("Shopping"), .task("Milk", done: true), .text("Call "), .text("Ann", bold: true), .line("")]), "ticked off")
        XCTAssertNotEqual(key(note), key([.title("Shopping"), .task("Milk"), .text("Call "), .text("Ann"), .line("")]), "no longer bold")
    }

    /// Asks macOS itself: builds an empty database from the model Notes ships with, and checks that this app would accept it.
    func testLayoutOfThisMacOS() throws {
        let models = [("/System/Library/PrivateFrameworks/NotesShared.framework/Versions/A/Resources/NoteData.mom", true),
                      ("/System/iOSSupport/System/Library/PrivateFrameworks/VoiceMemos.framework/Versions/A/Resources/VoiceMemos.momd", false)]
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (path, isNotes) in models {
            guard let model = NSManagedObjectModel(contentsOf: URL(fileURLWithPath: path))?.copy() as? NSManagedObjectModel else { throw XCTSkip("This macOS has no model at \(path)") }
            for e in model.entities { e.managedObjectClassName = "NSManagedObject" }
            let file = folder.appendingPathComponent(isNotes ? "notes" : "memos"), c = NSPersistentStoreCoordinator(managedObjectModel: model)
            let store = try c.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: file, options: [NSSQLitePragmasOption: ["journal_mode": "DELETE"]])
            try c.remove(store)
            if isNotes {
                let s = try NotesSource(path: file.path)
                try s.checkLayout()
                XCTAssertEqual(try s.read().notes.count, 0)
            } else { XCTAssertEqual(try VoiceMemosSource.read(path: file.path).count, 0) }
        }
    }

    func testComparing() {
        let lines = TextDiff.compare("Trip\nBuy oranges and tea\nOld line\nEnd", "Trip\nBuy apples and tea\nEnd\nNew")
        XCTAssertEqual(lines.map(\.change), [.same, nil, .removed, .same, .added])
        XCTAssertEqual(lines[1].pieces, [.init(text: "Buy ", change: .same), .init(text: "oranges", change: .removed), .init(text: "apples", change: .added), .init(text: " and tea", change: .same)])
        XCTAssertEqual(TextDiff.compare("", "a").map(\.change), [.added])
        XCTAssertEqual(TextDiff.compare("a", "").map(\.change), [.removed])
        XCTAssertEqual(TextDiff.compare("", ""), [])
        // Whatever happens, both texts can be put back together.
        for _ in 0..<300 {
            func random() -> String { (0..<Int.random(in: 0...12)).map { _ in ["a b c", "a b d", "", "x", "long line of words", "long line of other words"].randomElement()! }.joined(separator: "\n") }
            let a = random(), b = random(), d = TextDiff.compare(a, b)
            func side(_ skip: TextDiff.Change) -> String { d.filter { $0.change != skip }.map { $0.pieces.filter { $0.change != skip }.map(\.text).joined() }.joined(separator: "\n") }
            XCTAssertEqual(side(.added), a)
            XCTAssertEqual(side(.removed), b)
        }
        let huge = (0..<20_000).map { "line \($0)" }.joined(separator: "\n"), other = (0..<20_000).map { "other \($0)" }.joined(separator: "\n"), start = Date()
        XCTAssertGreaterThanOrEqual(TextDiff.compare(huge, other).count, 20_000)
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
    }
}
