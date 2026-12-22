import Contacts
@testable import ContactsCore
import Foundation
import Testing

/// Files are read back with Apple's own vCard reader, which does not touch anyone's Contacts.
@Suite struct ExportTests {
    let lab: Lab, out: URL
    init() throws {
        lab = try Lab()
        out = lab.folder.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        lab.contacts.accounts.append(.init(id: "google", name: "Google"))
        lab.contacts.add("a1", card("Anna", "Winter", phone: "(216) 555-0142"), group: "anna")
        lab.contacts.add("a2", CardContent(texts: [.given: "A.", .jobTitle: "Baker"], entries: [.init(.phone, mobile, "+12165550142"), .init(.email, work, "anna@example.com")]), in: "google", group: "anna")
        lab.contacts.photos["a2"] = picture(0.3, size: 80)
        for i in 0..<12 { lab.contacts.add("c\(i)", card(i < 2 ? "Same" : i == 2 ? "same" : "P\(i)", "Name", phone: "21655510\(10 + i)")) }
        lab.contacts.add("slash", card("../Eve/..", "x\ny"))
        try lab.check()
        lab.contacts.remove("c5")
        try lab.check()
    }

    private func export(_ c: VCardExporter.Choice, _ setup: (VCardExporter) -> Void = { _ in }) throws -> VCardExporter.Result {
        let e = VCardExporter(archive: lab.archive, c)
        setup(e)
        return try e.run(into: out, date: "2026-03-05")
    }
    private func read(_ url: URL) throws -> [CNContact] { try CNContactVCardSerialization.contacts(with: Data(contentsOf: url)) }
    private var names: [String] { get throws { try FileManager.default.contentsOfDirectory(atPath: out.path).sorted() } }

    @Test func oneFileHasEveryoneOnce() throws {
        let r = try export(.init())
        #expect(r.url.lastPathComponent == "Contacts 2026-03-05.vcf" && r.contacts == 13 && r.lostPhotos == 0)
        let back = try read(r.url)
        #expect(back.count == 13)
        #expect(!back.contains { $0.givenName == "P5" }, "deleted ones only if asked")
        // Two accounts, one person.
        let anna = try #require(back.first { $0.familyName == "Winter" })
        #expect(anna.givenName == "Anna" && anna.jobTitle == "Baker" && anna.phoneNumbers.count == 1)
        #expect(anna.emailAddresses.map { $0.value as String } == ["anna@example.com"])
        #expect(anna.imageData == picture(0.3, size: 80))
    }

    @Test func deletedAndEveryone() throws {
        let r = try export(.init(who: .deleted))
        #expect(r.url.lastPathComponent == "Deleted Contacts 2026-03-05.vcf")
        #expect(try read(r.url).map(\.givenName) == ["P5"])
        #expect(try read(export(.init(who: .everyone)).url).count == 14)
    }

    @Test func aFolderHasOneFileEach() throws {
        let r = try export(.init(isOneFile: false, withPhotos: false)), files = try FileManager.default.contentsOfDirectory(at: r.url, includingPropertiesForKeys: nil)
        #expect(files.count == 13)
        #expect(files.filter { $0.lastPathComponent.lowercased().hasPrefix("same name") }.count == 3)
        for f in files {
            let c = try read(f)
            #expect(c.count == 1 && c[0].imageData == nil)
        }
        #expect(try names == ["Contacts 2026-03-05"], "a name cannot lead out of the folder")
    }

    @Test func nothingIsReplaced() throws {
        let a = try export(.init()), before = try Data(contentsOf: a.url)
        let b = try export(.init(who: .everyone))
        #expect(b.url.lastPathComponent == "Contacts 2026-03-05 2.vcf")
        #expect(try Data(contentsOf: a.url) == before)
    }

    @Test(arguments: [true, false]) func stoppingLeavesNothing(isOneFile: Bool) throws {
        var asked = 0
        #expect(throws: Cancelled.self) { try export(.init(isOneFile: isOneFile)) { $0.isCancelled = { asked += 1; return asked > 4 } } }
        #expect(try names == [])
    }

    @Test func aDamagedPhotoCostsOnlyThePhoto() throws {
        let sha = try #require(try lab.person("Anna Winter")?.photo ?? lab.archive.db.photos().first)
        try Data("broken".utf8).write(to: lab.archive.media.url(for: sha))
        let r = try export(.init())
        #expect(r.lostPhotos == 1)
        #expect(try read(r.url).count == 13)
    }
}
