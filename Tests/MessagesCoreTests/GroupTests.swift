import MessagesTestSupport
import Foundation
import XCTest
@testable import MessagesCore

final class GroupTests: XCTestCase {
    private var root: URL!, fixture: Fixture!, archive: Archive!, group = ""
    private let sam = "+12165550111", priya = "priya@example.com", dad = "+12165550177"

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        fixture = try Fixture(at: root.appendingPathComponent("home"))
        let file = root.appendingPathComponent("key")
        archive = try Archive.create(at: root.appendingPathComponent("archive")) { _ in FileKeyStore(file) }.archive
        group = try fixture.chat("chat1", people: [sam, priya], group: true)
    }
    override func tearDownWithError() throws {
        (archive, fixture) = (nil, nil)
        try FileManager.default.removeItem(at: root)
    }
    private func check() throws { try Importer(archive: archive, paths: fixture.paths).run() }
    private func notice(_ guid: String) throws -> String? {
        try XCTUnwrap(archive.message(guid: guid)).notice { [self.sam: "Sam", self.priya: "Priya", self.dad: "Dad"][$0] ?? $0 }
    }

    func testSaysWhoCameAndWent() throws {
        try fixture.groupEvent("add", in: group, from: sam, type: 1, other: dad)
        try fixture.groupEvent("mine", in: group, type: 1, other: "+15555550100")
        try fixture.groupEvent("remove", in: group, from: priya, type: 1, action: 1, other: dad)
        try fixture.groupEvent("unknown", in: group, from: priya, type: 1)
        try fixture.groupEvent("leave", in: group, from: sam, type: 3)
        try fixture.groupEvent("photo", in: group, from: sam, type: 3, action: 1)
        try fixture.groupEvent("name", in: group, from: sam, type: 2, title: "Lake")
        try fixture.groupEvent("noname", in: group, type: 2)
        try fixture.groupEvent("new", in: group, from: sam, type: 99)
        try fixture.message("text", in: group, from: sam, text: "hi")
        try check()
        XCTAssertEqual(try ["add", "mine", "remove", "unknown", "leave", "photo", "name", "noname", "new", "text"].map(notice), [
            "Sam added Dad", "You added +15555550100", "Priya removed Dad", "Priya added someone", "Sam left the conversation", "Sam changed the group photo",
            "Sam named the conversation “Lake”", "You removed the conversation’s name", "Conversation changed", nil])
    }

    /// An archive from before format 4 has the row but not the person.
    func testAnOlderArchiveIsFilledIn() throws {
        try fixture.groupEvent("add", in: group, from: sam, type: 1, other: dad)
        try fixture.groupEvent("gone", in: group, from: sam, type: 1, other: priya)
        try check()
        try archive.db.execute("UPDATE message SET other_person = NULL")
        try fixture.deleteForGood("gone")
        XCTAssertEqual(try notice("add"), "Sam added someone")
        try check()
        XCTAssertEqual(try notice("add"), "Sam added Dad")
        XCTAssertEqual(try notice("gone"), "Sam added someone", "no longer on this Mac")
        XCTAssertEqual(try archive.db.integer("SELECT COUNT(*) FROM message_version"), 0)
    }

    /// A real format 3 archive: the released steps, with a row in it.
    func testFormat3IsUpgradedInPlace() throws {
        let folder = root.appendingPathComponent("old"), key = MasterKey()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"format":1,"id":"old"}"#.utf8).write(to: folder.appendingPathComponent("archive.json"))
        do {
            let db = try Database(path: folder.appendingPathComponent("archive.db").path, key: key.databaseKey)
            try db.execute(Archive.schema1 + Archive.schema2 + Archive.schema3 + """
                PRAGMA user_version = 3;
                INSERT INTO conversation (id, created_at) VALUES (1, 1);
                INSERT INTO address (chat_key, conversation_id, home_conversation_id, is_group) VALUES ('chat1', 1, 1, 1);
                INSERT INTO run (id, trigger, started_at, status) VALUES (1, 'manual', 1, 'ok');
                INSERT INTO message (guid, chat_key, sent_at, sender, is_from_me, item_type, source_rowid, fingerprint, raw, first_run)
                  VALUES ('add', 'chat1', 1, '\(sam)', 0, 1, 1, 0, '{"group_action_type":1,"item_type":1}', 1);
                """)
        }
        archive = try Archive.open(at: folder, key: key)
        XCTAssertEqual(try archive.db.integer("PRAGMA user_version"), 4)
        XCTAssertEqual(try notice("add"), "Sam removed someone")
        try fixture.groupEvent("add", in: group, from: sam, type: 1, action: 1, other: dad)
        try check()
        XCTAssertEqual(try notice("add"), "Sam removed Dad")
    }

    func testThePreviewIsWhatSomebodyWrote() throws {
        try fixture.message("text", in: group, from: sam, text: "See you there")
        try fixture.groupEvent("leave", in: group, from: sam, type: 3)
        try check()
        let c = try XCTUnwrap(archive.conversations().first)
        XCTAssertEqual(c.preview, "See you there")
        XCTAssertEqual(c.lastMessageAt, try archive.message(guid: "leave")?.sentAt)
    }

    /// Numbers appear in an export only if asked for.
    func testExportsNameThePersonWithoutTheNumber() throws {
        try fixture.groupEvent("add", in: group, from: sam, type: 1, other: dad)
        try check()
        for format in [ExportOptions.Format.webPage, .json] {
            var o = ExportOptions()
            o.format = format
            let id = try XCTUnwrap(archive.conversations().first).id
            let r = try ConversationExporter(archive: archive, conversation: id, options: o) { $0 == self.sam ? "Sam" : nil }.run(into: root)
            let text = try String(contentsOf: r.file, encoding: .utf8)
            XCTAssertTrue(text.contains("Sam added Person "), text)
            XCTAssertFalse(text.contains("5550177"))
        }
    }
}
