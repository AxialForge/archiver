import MessagesTestSupport
import XCTest
@testable import MessagesCore

final class LargeFileTests: XCTestCase {
    func testBiggestFirstAndJudgedOneByOne() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let f = try Fixture(at: root.appendingPathComponent("home")), key = root.appendingPathComponent("key"), chat = try f.chat("+12165550142")
        for (id, size) in [("a", 3000), ("b", 9000), ("c", 100)] {
            try f.message(id, in: chat, from: "+12165550142", text: "\u{FFFC}")
            try f.attachment("P" + id, on: id, name: id + ".jpg", mime: "image/jpeg", data: Data(repeating: UInt8(size % 251), count: size))
        }
        let archive = try Archive.create(at: root.appendingPathComponent("archive")) { _ in FileKeyStore(key) }.archive
        try Importer(archive: archive, paths: f.paths).run()

        let large = try archive.largeFiles(from: 1000)
        XCTAssertEqual(large.map(\.item.attachment.name), ["b.jpg", "a.jpg"])
        XCTAssertEqual(large.map(\.size), [9000, 3000])
        func isSafe(_ x: Archive.LargeFile, _ b: [SafetyReport.Backup]) -> Bool { SafetyReport.evaluate(x.facts, backups: b).isSafe }
        XCTAssertFalse(isSafe(large[0], []), "no backup")
        let later = Date().addingTimeInterval(1), good = SafetyReport.Backup(name: "Drive", startedAt: later, verifiedAt: later, isOnSameDisk: false)
        XCTAssertTrue(SafetyReport.evaluate(large[0].facts, backups: [good], now: later.addingTimeInterval(1)).isSafe)
        try FileManager.default.removeItem(at: archive.media.url(for: large[0].item.attachment.files[0].sha256))
        XCTAssertEqual(try archive.largeFiles(from: 1000)[0].facts.lostFiles, 1)

        XCTAssertEqual(try archive.savedFiles().count, 3)
        XCTAssertEqual(try archive.messages(withFile: large[1].item.attachment.files[0].sha256).map(\.guid), ["a"])
    }
}
