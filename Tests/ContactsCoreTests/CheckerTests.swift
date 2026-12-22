@testable import ContactsCore
import Foundation
import Testing

@Suite struct TimelineTests {
    @Test func changesAppearInPlainWordsWithTheCardAsItWas() throws {
        let lab = try Lab()
        lab.contacts.add("a", card("Anna", "Example", phone: "(216) 555-0142"))
        #expect(try lab.check().added == 1)
        lab.contacts.edit("a") { $0.entries[0].value = "(216) 555-0199"; $0.texts[.jobTitle] = "Baker" }
        #expect(try lab.check().changed == 1)

        let t = try lab.timeline("Anna Example")
        #expect(t.count == 2)
        #expect(t[0].lines == ["Job title added: Baker", "Mobile number changed from (216) 555-0142 to (216) 555-0199"])
        #expect(t[1].lines == ["In Contacts at the first check. History starts here."])
        #expect(t[0].cards[0].content.entries[0].value == "(216) 555-0199")
        #expect(t[1].cards[0].content.entries[0].value == "(216) 555-0142")
        #expect(t[1].cards[0].content[.jobTitle] == nil)
        #expect(try lab.archive.status().historyStart == t[1].at)
    }

    @Test func contactsAfterTheFirstCheckAreNew() throws {
        let lab = try Lab()
        lab.contacts.add("a", card("Anna"))
        try lab.check()
        lab.contacts.add("b", card("Ben"))
        try lab.check()
        #expect(try lab.lines("Ben") == ["New contact"])
        #expect(try lab.archive.recent().map(\.name) == ["Ben"])
        lab.contacts.edit("a") { $0.texts[.family] = "New" }
        try lab.check()
        let anna = try #require(try lab.person("Anna New")), ben = try #require(try lab.person("Ben"))
        #expect(try lab.archive.lastChanges() == [anna.id: lab.clock, ben.id: lab.clock - 3_600_000])
    }

    @Test func anEmptyFirstCheckDoesNotStartHistory() throws {
        let lab = try Lab()
        try lab.check()
        #expect(try lab.archive.status().historyStart == nil)
        lab.contacts.add("a", card("Anna"))
        try lab.check()
        #expect(try lab.lines("Anna") == ["In Contacts at the first check. History starts here."])
    }

    @Test func wordsForLabelsListsAndRemovals() {
        var old = card("Anna", phone: "2165550142"), new = old
        new.entries[0].label = work
        #expect(new.changes(from: old).map(\.text) == ["Label of 2165550142 changed from mobile to work"])
        new = old; new.entries = []
        #expect(new.changes(from: old).map(\.text) == ["Mobile number removed: 2165550142"])
        // Two out and two in: saying which became which would be a guess.
        old.entries = [.init(.phone, mobile, "2165550101"), .init(.phone, mobile, "2165550102")]
        new.entries = [.init(.phone, mobile, "2165550103"), .init(.phone, mobile, "2165550104")]
        #expect(new.changes(from: old).map(\.text) == ["Mobile number removed: 2165550101", "Mobile number removed: 2165550102", "Mobile number added: 2165550103", "Mobile number added: 2165550104"])
        old = CardContent(texts: [.birthday: "--03-05"]); new = CardContent(texts: [.birthday: "1980-03-05"])
        #expect(new.changes(from: old).map(\.text) == ["Birthday changed from Mar 5 to Mar 5, 1980"])
    }
}

@Suite struct NoiseTests {
    @Test func orderAndFormattingMakeNoNewVersion() throws {
        let lab = try Lab()
        var c = card("Zoë", "Example", phone: "(216) 555-0142", email: "Zoe@example.com")
        c.entries += [.init(.phone, work, "+44 20 7946 0018"), .init(.address, home, parts: [.street: "1 Main St\nApt 2", .city: "Springfield"]), .init(.url, "", "https://example.com/")]
        c.texts[.birthday] = "1604-03-05"
        lab.contacts.add("a", c)
        try lab.check()
        lab.contacts.edit("a") {
            $0.texts = [.given: "Zoe\u{308}", .family: " Example ", .birthday: "--03-05", .nickname: "  "]
            $0.entries = [.init(.url, "", "https://example.com"), .init(.address, "home", parts: [.street: "1 Main St Apt 2", .city: "Springfield", .isoCountry: "us"]),
                          .init(.email, home, "zoe@example.com"), .init(.phone, work, "+442079460018"),
                          .init(.phone, mobile, "\u{202A}+1\u{00A0}216\u{2011}555\u{2011}0142\u{202C}"), .init(.phone, mobile, "216.555.0142"), .init(.phone, home, "")]
        }
        let s = try lab.check()
        #expect(s.changed == 0 && s.added == 0 && s.deleted == 0)
        #expect(try lab.count("version") == 1)
    }

    @Test func realChangesAreNotTakenForNoise() {
        #expect(CardText.phoneKey("216 555 0142") != CardText.phoneKey("216 555 0143"))
        #expect(CardText.phoneKey("216 555 0142 ext. 5") == CardText.phoneKey("216-555-0142,5"))
        #expect(CardText.phoneKey("216 555 0142 ext. 5") != CardText.phoneKey("216 555 0142"))
        #expect(CardText.phoneKey("+44 20 7946 0018") != CardText.phoneKey("+49 20 7946 0018"))
        #expect(card("anna").comparable != card("Anna").comparable)
        var company = card("Anna"); company.isCompany = true
        #expect(company.comparable != card("Anna").comparable)
    }

    @Test func checkingAgainAddsNothing() throws {
        let lab = try Lab()
        for n in 0..<50 { lab.contacts.add("\(n)", card("Person \(n)", phone: "21655501\(n)")) }
        try lab.check()
        lab.contacts.cards.shuffle()
        #expect(try lab.check() == CheckSummary(cards: 50))
        #expect(try lab.count("event") == 50)
    }
}

@Suite struct DeletionTests {
    private func lab(_ n: Int) throws -> Lab {
        let lab = try Lab()
        for i in 0..<n { lab.contacts.add("\(i)", card("Person\(i)", "Example", phone: "216555\(1000 + i)")) }
        try lab.check()
        return lab
    }

    @Test func aDeletedContactStaysWithItsDate() throws {
        let lab = try lab(20)
        lab.contacts.remove("3")
        #expect(try lab.check().deleted == 1)
        let p = try #require(try lab.person("Person3 Example"))
        #expect(p.state == .deleted && p.since == lab.clock)
        let t = try lab.timeline("Person3 Example")
        #expect(t[0].lines == ["Deleted from Contacts"] && t[0].cards[0].content.entries[0].value == "2165551003")
        try lab.check()
        #expect(try lab.person("Person3 Example")?.since == p.since)
        #expect(try lab.archive.people().count == 20)
    }

    @Test func aContactThatReturnsContinuesItsHistory() throws {
        let lab = try lab(20), old = lab.contacts.cards[3]
        lab.contacts.remove("3")
        try lab.check()
        lab.contacts.add("new-id", old.content)
        #expect(try lab.check().returned == 1)
        #expect(try lab.archive.people().count == 20)
        #expect(try lab.lines("Person3 Example") == ["Back in Contacts", "Deleted from Contacts", "In Contacts at the first check. History starts here."])
    }

    @Test func missingPermissionChangesNothing() throws {
        let lab = try lab(5)
        lab.contacts.error = ArchiveError.noPermission
        #expect(throws: ArchiveError.noPermission) { try lab.check() }
        #expect(try lab.archive.people().allSatisfy { $0.state == .present })
        #expect(try lab.archive.lastRun()?.status == "failed")
        lab.contacts.error = nil
        #expect(try lab.check() == CheckSummary(cards: 5))
    }

    @Test(arguments: [true, false]) func anEmptyResultChangesNothing(accountsToo: Bool) throws {
        let lab = try lab(5), cards = lab.contacts.cards, accounts = lab.contacts.accounts, good = lab.clock
        lab.contacts.cards = []
        if accountsToo { lab.contacts.accounts = [] }
        let s = try lab.check()
        #expect(s.deleted == 0 && s.notes.count == 1)
        #expect(try lab.archive.people().allSatisfy { $0.state == .present })
        #expect(try lab.archive.status().lastGoodCheck == good)
        (lab.contacts.cards, lab.contacts.accounts) = (cards, accounts)
        #expect(try lab.check() == CheckSummary(cards: 5))
        #expect(try lab.count("event") == 5)
    }

    @Test func manyGoneAtOnceWaitForTheUser() throws {
        let lab = try lab(40), all = lab.contacts.cards
        lab.contacts.cards = Array(all.prefix(15))
        let s = try lab.check(), noticed = lab.clock
        #expect(s.deleted == 0 && s.newlyMissing == 25)
        #expect(try lab.archive.status().missing == 25)
        // The sync goes on. The last few must not turn into deletions either.
        lab.contacts.cards = Array(all.prefix(38))
        #expect(try lab.check().deleted == 0)
        #expect(try lab.archive.status().missing == 2)
        #expect(try lab.count("event") == 40)
        // The user says these two are really gone.
        try Checker.confirmMissingAsDeleted(in: lab.archive)
        let p = try #require(try lab.person("Person39 Example"))
        #expect(p.state == .deleted)
        #expect(try lab.timeline("Person39 Example")[0].at == noticed)
    }

    @Test func missingContactsThatReturnLeaveNoTrace() throws {
        let lab = try lab(40), all = lab.contacts.cards
        lab.contacts.cards = Array(all.prefix(3))
        try lab.check()
        lab.contacts.cards = all
        #expect(try lab.check() == CheckSummary(cards: 40))
        #expect(try lab.count("event") == 40)
        #expect(try lab.archive.status().missing == 0)
    }

    @Test func aCrashLeavesTheArchiveAsItWas() throws {
        let lab = try lab(5)
        lab.contacts.edit("1") { $0.texts[.given] = "Changed" }
        #expect(throws: Lab.Crash.self) { try lab.check(crash: true) }
        #expect(try lab.count("version") == 5)
        #expect(try lab.check().changed == 1)
    }

    @Test func historyCannotBeDeletedOrChanged() throws {
        let lab = try lab(2)
        for sql in ["DELETE FROM card", "DELETE FROM version", "DELETE FROM event", "UPDATE version SET content = ''", "UPDATE event SET at = 0"] {
            #expect(throws: DatabaseError.self) { try lab.archive.db.execute(sql) }
        }
    }
}

@Suite struct AccountTests {
    /// 30 contacts in iCloud, 30 in Google.
    private func lab() throws -> Lab {
        let lab = try Lab()
        lab.contacts.accounts.append(.init(id: "google-1", name: "Google"))
        for i in 0..<30 {
            lab.contacts.add("i\(i)", card("Cloud\(i)", phone: "216555\(1000 + i)"))
            lab.contacts.add("g\(i)", card("Goo\(i)", phone: "216555\(2000 + i)"), in: "google-1")
        }
        try lab.check()
        return lab
    }

    @Test func removingAndAddingAnAccountKeepsEveryHistory() throws {
        let lab = try lab(), google = lab.contacts.cards.filter { $0.account == "google-1" }
        lab.contacts.cards.removeAll { $0.account == "google-1" }
        lab.contacts.accounts.removeLast()
        let s = try lab.check()
        #expect(s.deleted == 0 && s.newlyMissing == 0)
        #expect(try lab.person("Goo4")?.state == .away)

        // Back with new identifiers for the account and every card, arriving in two parts, one edited in the meantime.
        lab.contacts.accounts.append(.init(id: "google-2", name: "Google"))
        var again = google.enumerated().map { n, c in Snapshot.Card(id: "new\(n)", account: "google-2", content: c.content) }
        again[4].content.texts[.jobTitle] = "Baker"
        lab.contacts.cards += again.prefix(10)
        let part = try lab.check()
        #expect(part.added == 0 && part.deleted == 0 && part.changed == 1)
        lab.contacts.cards += again.dropFirst(10)
        let rest = try lab.check()
        #expect(rest.added == 0 && rest.deleted == 0 && rest.changed == 0)

        #expect(try lab.archive.people().count == 60)
        #expect(try lab.archive.people().allSatisfy { $0.state == .present })
        #expect(try lab.lines("Goo5").count == 1)
        #expect(try lab.lines("Goo4") == ["Job title added: Baker", "In Contacts at the first check. History starts here."])
    }

    @Test func newIdentifiersInOneStepChangeNothing() throws {
        let lab = try lab()
        for i in lab.contacts.cards.indices { lab.contacts.cards[i].id = "x\(i)"; lab.contacts.cards[i].group = "x\(i)" }
        lab.contacts.accounts = [.init(id: "icloud-b", name: "iCloud"), .init(id: "google-b", name: "Google")]
        for i in lab.contacts.cards.indices { lab.contacts.cards[i].account = lab.contacts.cards[i].account == "icloud" ? "icloud-b" : "google-b" }
        #expect(try lab.check() == CheckSummary(cards: 60))
        #expect(try lab.count("event") == 60 && lab.count("version") == 60)
    }

    @Test func anEarlierIdentifierIsRecognized() throws {
        let lab = try lab()
        lab.contacts.cards[0].id = "other"
        try lab.check()
        lab.contacts.cards[0].id = "i0"
        lab.contacts.cards[0].content = card("Entirely", "Different")
        let s = try lab.check()
        #expect(s.added == 0 && s.deleted == 0 && s.changed == 1)
    }

    @Test func anAccountThatIsStillSyncingIsNotDeleted() throws {
        let lab = try lab()
        lab.contacts.cards.removeAll { $0.account == "google-1" }
        let s = try lab.check()
        #expect(s.deleted == 0 && s.newlyMissing == 30)
    }

    @Test func twoIdenticalCardsStayTwo() throws {
        let lab = try lab()
        lab.contacts.add("d1", card("Twin", phone: "2165553000"))
        lab.contacts.add("d2", card("Twin", phone: "2165553000"))
        #expect(try lab.check().added == 2)
        #expect(try lab.check() == CheckSummary(cards: 62))
        lab.contacts.remove("d1")
        #expect(try lab.check().deleted == 1)
        #expect(try lab.archive.people().filter { $0.name == "Twin" }.map(\.state).filter { $0 == .deleted }.count == 1)
    }

    /// Father and son with one name and one home number: when it is not clear who is who, nobody's history is given to another.
    @Test func doubtMakesANewCard() throws {
        let lab = try lab()
        lab.contacts.add("f", card("Bob", "Same", phone: "2165554000", email: "father@example.com"))
        lab.contacts.add("s", card("Bob", "Same", phone: "2165554000", email: "son@example.com"))
        try lab.check()
        lab.contacts.remove("f"); lab.contacts.remove("s")
        lab.contacts.add("n", card("Bob", "Same", phone: "2165554000"))
        let s = try lab.check()
        #expect(s.added == 1 && s.deleted == 2)
    }

    @Test func movingToAnotherAccountIsAMoveNotADeletion() throws {
        let lab = try lab()
        let c = lab.contacts.cards.first { $0.id == "g1" }!
        lab.contacts.remove("g1")
        lab.contacts.add("moved", c.content)
        let s = try lab.check()
        #expect(s.added == 0 && s.deleted == 0)
        #expect(try lab.lines("Goo1").first == "Moved from Google to iCloud")
    }
}

@Suite struct LinkedCardTests {
    private func lab() throws -> Lab {
        let lab = try Lab()
        lab.contacts.accounts.append(.init(id: "google", name: "Google"))
        for i in 0..<20 { lab.contacts.add("i\(i)", card("Other\(i)")); lab.contacts.add("g\(i)", card("More\(i)"), in: "google") }
        lab.contacts.add("a1", card("Anna", phone: "2165550142"), group: "anna")
        lab.contacts.add("a2", card("Anna", phone: "+1 (216) 555-0142", email: "anna@example.com"), in: "google", group: "anna")
        try lab.check()
        return lab
    }

    @Test func linkedCardsAreOnePerson() throws {
        let lab = try lab()
        #expect(try lab.archive.people().filter { $0.name == "Anna" }.count == 1)
        #expect(try lab.person("Anna")?.accounts == ["iCloud", "Google"])
        #expect(try lab.timeline("Anna").count == 1)
        #expect(try lab.timeline("Anna")[0].cards.map(\.account) == ["iCloud", "Google"])

        // An edit that reaches both copies is one line.
        for id in ["a1", "a2"] { lab.contacts.edit(id) { $0.entries[0].value = "2165550199" } }
        try lab.check()
        #expect(try lab.timeline("Anna")[0].lines == ["Mobile number changed from 2165550142 to 2165550199 (iCloud and Google)"])
    }

    @Test func deletingOneCopyDoesNotDeleteThePerson() throws {
        let lab = try lab()
        lab.contacts.remove("a1")
        try lab.check()
        #expect(try lab.person("Anna")?.state == .present)
        #expect(try lab.timeline("Anna")[0].lines == ["This copy was deleted (iCloud)"])
        #expect(try lab.timeline("Anna")[0].cards.map(\.account) == ["Google"])
        lab.contacts.remove("a2")
        try lab.check()
        #expect(try lab.person("Anna")?.state == .deleted)
        #expect(try lab.timeline("Anna")[0].lines == ["Deleted from Contacts (Google)"])
    }

    @Test func linkingAndUnlinkingMakesNoVersions() throws {
        let lab = try lab(), people = try lab.archive.people().count
        let i = lab.contacts.cards.firstIndex { $0.id == "a1" }!
        lab.contacts.cards[i].group = "a1"
        #expect(try lab.check() == CheckSummary(cards: 42))
        #expect(try lab.archive.people().count == people + 1)
        #expect(try lab.archive.people().filter { $0.name == "Anna" }.allSatisfy { $0.state == .present })
        lab.contacts.cards[i].group = "anna"
        try lab.check()
        #expect(try lab.archive.people().count == people)
        #expect(try lab.count("version") == 42)
    }
}

@Suite struct PhotoTests {
    private func files(_ lab: Lab) -> Int {
        let e = FileManager.default.enumerator(at: lab.archive.folder.appendingPathComponent("media"), includingPropertiesForKeys: [.isRegularFileKey])!
        return e.compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }.count
    }

    @Test func aPhotoIsStoredOnceAndEncrypted() throws {
        let lab = try Lab(), photo = picture(0.2)
        for id in ["a", "b"] { lab.contacts.add(id, card(id)); lab.contacts.photos[id] = photo }
        try lab.check(); try lab.check()
        #expect(files(lab) == 1)
        let sha = try #require(try lab.person("a")?.photo)
        #expect(try lab.archive.media.data(sha) == photo)
        #expect(try Data(contentsOf: lab.archive.media.url(for: sha)).range(of: photo.prefix(64)) == nil)
    }

    @Test func aNewPhotoIsAChangeAndTheOldOneStays() throws {
        let lab = try Lab()
        lab.contacts.add("a", card("Anna")); lab.contacts.photos["a"] = picture(0.2)
        try lab.check()
        lab.contacts.photos["a"] = picture(0.8)
        try lab.check()
        let t = try lab.timeline("Anna")
        #expect(t[0].lines == ["Photo changed"])
        #expect(try lab.archive.media.data(#require(t[1].cards[0].content.photo)) == picture(0.2))
        lab.contacts.photos["a"] = nil
        try lab.check()
        #expect(try lab.lines("Anna")[0] == "Photo removed")
    }

    @Test func theSamePhotoSavedAgainIsNotAChange() throws {
        let lab = try Lab()
        lab.contacts.add("a", card("Anna")); lab.contacts.photos["a"] = picture(0.2)
        try lab.check()
        lab.contacts.photos["a"] = picture(0.2, size: 300, type: .jpeg, quality: 0.6)
        #expect(try lab.check().changed == 0)
        #expect(try lab.check().changed == 0)
        #expect(try lab.count("version") == 1)
    }

    @Test func aPhotoThatIsStillLoadingIsNotAChange() throws {
        let lab = try Lab()
        lab.contacts.add("a", card("Anna")); lab.contacts.edit("a") { $0.photoNotLoaded = true }
        lab.contacts.add("b", card("Ben")); lab.contacts.photos["b"] = picture(0.5)
        try lab.check()
        lab.contacts.edit("a") { $0.photoNotLoaded = nil }; lab.contacts.photos["a"] = picture(0.2)
        lab.contacts.edit("b") { $0.photoNotLoaded = true }; lab.contacts.photos["b"] = nil
        #expect(try lab.check().changed == 0)
        let t = try lab.timeline("Anna")
        #expect(t.count == 1 && t[0].cards[0].content.photo != nil)
        #expect(try lab.person("Ben")?.photo != nil)
    }

    @Test func largePhotosSurviveTheRoundTrip() throws {
        let lab = try Lab()
        for size in [0, 1, MediaStore.chunk - 1, MediaStore.chunk, MediaStore.chunk + 1, 3 * MediaStore.chunk] {
            let data = Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 31) })
            #expect(try lab.archive.media.data(lab.archive.media.store(data).sha256) == data)
        }
    }
}

@Suite struct SearchTests {
    @Test func anOldNumberFindsThePerson() throws {
        let lab = try Lab()
        lab.contacts.add("a", card("Zoë", "Example", phone: "(216) 555-0142"))
        lab.contacts.add("b", card("Ben", "Other", phone: "(216) 555-0777"))
        try lab.check()
        lab.contacts.edit("a") { $0.entries[0].value = "+44 20 7946 0018"; $0.texts[.family] = "Newname" }
        try lab.check()
        for q in ["(216) 555-0142", "2165550142", "+1 216-555-0142", "555-0142"] {
            let hits = try lab.archive.search(q)
            #expect(hits.map(\.person.name) == ["Zoë Newname"], "\(q)")
            #expect(hits.first?.oldValue == "(216) 555-0142")
        }
        #expect(try lab.archive.search("020 7946 0018").first?.oldValue == nil)
        #expect(try lab.archive.search("020 7946 0018").count == 1)
        #expect(try lab.archive.search("zoe new").map(\.person.name) == ["Zoë Newname"])
        #expect(try lab.archive.search("example").first?.oldValue == "Example")
        #expect(try lab.archive.search("100% nobody").isEmpty)
    }

    @Test func deletedContactsAreFound() throws {
        let lab = try Lab()
        for i in 0..<10 { lab.contacts.add("\(i)", card("P\(i)", phone: "216555100\(i)")) }
        try lab.check()
        lab.contacts.remove("3")
        try lab.check()
        #expect(try lab.archive.search("2165551003").first?.person.state == .deleted)
    }
}

@Suite struct KeyTests {
    @Test func theArchiveOpensOnlyWithItsKey() throws {
        let lab = try Lab()
        lab.contacts.add("a", card("Secretname", phone: "2165550142"))
        try lab.check()
        try lab.archive.db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        let raw = try Data(contentsOf: lab.archive.folder.appendingPathComponent("archive.db"))
        #expect(raw.range(of: Data("Secretname".utf8)) == nil && !raw.starts(with: Data("SQLite".utf8)))
        #expect(throws: ArchiveError.wrongKey) { try Archive.open(at: lab.archive.folder, key: MasterKey()) }
        let typed = try MasterKey(recoveryKey: lab.key.recoveryKey.lowercased())
        #expect(try Archive.open(at: lab.archive.folder, key: typed).people().count == 1)
        #expect(throws: ArchiveError.badRecoveryKey) { try MasterKey(recoveryKey: "nonsense") }
    }

    @Test func onlyOneCheckAtATime() throws {
        let lab = try Lab(), lock = try lab.archive.lock()
        #expect(throws: ArchiveError.alreadyRunning) { try lab.check() }
        withExtendedLifetime(lock) {}
    }
}
