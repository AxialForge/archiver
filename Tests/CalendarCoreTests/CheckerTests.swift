@testable import CalendarCore
import Foundation
import Testing

@Suite struct TimelineTests {
    @Test func theFirstCheckStartsHistory() throws {
        let lab = try Lab()
        lab.calendar.add("a", event("Dentist"))
        lab.calendar.add("b", reminder("Milk"))
        let s = try lab.check()
        #expect(s.items == 2 && s.added == 2 && s.notes.isEmpty)
        #expect(try lab.lines("Dentist") == ["In Calendar at the first check. History starts here."])
        #expect(try lab.lines("Milk") == ["In Reminders at the first check. History starts here."])
        #expect(try lab.archive.recent().isEmpty)
        let status = try lab.archive.status()
        #expect(status.events == 1 && status.reminders == 1 && status.historyStart == lab.clock && status.lastGoodCheck == lab.clock)
    }

    @Test func aChangeMakesAVersionAndTheOldOneStays() throws {
        let lab = try Lab()
        lab.calendar.add("a", event("Dentist", "2026-03-05T19:00:00Z", [.location: "Room 4"]))
        try lab.check()
        lab.calendar.edit("a") { $0[.location] = "Room 7"; $0[.notes] = "Bring the card"; $0.alerts = ["-900"]; $0.people = [.init(name: "Anna", email: "anna@example.com")] }
        #expect(try lab.check().changed == 1)
        lab.calendar.edit("a") { $0.people[0].answer = "accepted" }
        try lab.check()
        let t = try lab.timeline("Dentist")
        #expect(t[0].lines == ["Answer of Anna changed from no answer to accepted"])
        #expect(t[1].lines == ["Location changed from Room 4 to Room 7", "Notes added", "Invitation added: Anna", "Alert added: 15 minutes before"])
        #expect(t[2].content[.location] == "Room 4" && t[1].content[.location] == "Room 7")
        #expect(try lab.count("version") == 3)
    }

    @Test func startAndEndAreOneChange() throws {
        let old = event("A", "2026-03-05T19:00:00Z", [.end: "2026-03-05T20:00:00Z"])
        #expect(event("A", "2026-03-06T19:00:00Z", [.end: "2026-03-06T20:00:00Z"]).changes(from: old).map(\.title) == ["Time"])
        #expect(event("A", "2026-03-05T19:00:00Z", [.end: "2026-03-05T21:00:00Z"]).changes(from: old).map(\.title) == ["Time"])
    }

    @Test func completingAReminder() throws {
        let lab = try Lab()
        lab.calendar.add("a", reminder("Milk"))
        try lab.check()
        lab.calendar.edit("a") { $0[.completed] = "2026-03-05T19:00:00Z" }
        try lab.check()
        lab.calendar.edit("a") { $0[.completed] = nil }
        try lab.check()
        #expect(try lab.lines("Milk").prefix(2) == ["Marked as not completed", "Marked as completed"])
    }

    @Test func anUnchangedCheckMakesNothing() throws {
        let lab = try Lab(20)
        lab.calendar.items.shuffle()
        #expect(try lab.check() == CheckSummary(items: 40))
        #expect(try lab.count("version") == 40 && lab.count("event") == 40)
    }

    @Test func noiseIsNotAChange() throws {
        let lab = try Lab()
        lab.calendar.add("a", ItemContent(.event, texts: [.title: "Zoë", .start: "2026-03-05", .end: "2026-03-05", .notes: "a\r\nb "], people: [.init(name: "Anna", email: "anna@example.com"), .init(name: "Ben", email: "ben@example.com")], alerts: ["-900", "0"]))
        try lab.check()
        // A name from the reader's own Contacts, another order, and a zone that means nothing for a whole day.
        lab.calendar.edit("a") {
            $0 = ItemContent(.event, texts: [.title: " Zoe\u{308}", .start: "2026-03-05", .notes: "a\nb", .timeZone: "Europe/Paris"], people: [.init(name: "", email: "Ben@example.com"), .init(name: "Anna Winter", email: "anna@example.com")], alerts: ["0", "-900"], created: 5)
        }
        #expect(try lab.check().changed == 0)
        #expect(try lab.count("version") == 1)
    }

    @Test func aNewCalendarIsNotAHundredNews() throws {
        let lab = try Lab(3)
        lab.calendar.lists.append(.init(id: "new", name: "Club", account: "Work", kind: .event))
        lab.calendar.add("n1", event("Match"), in: "new")
        try lab.check()
        #expect(try lab.archive.recent().isEmpty)
        lab.calendar.add("n2", event("Training"), in: "new")
        try lab.check()
        #expect(try lab.archive.recent().map(\.title) == ["Training"])
        #expect(try lab.lines("Training") == ["New event"])
    }

    @Test func aCrashLeavesTheArchiveAsItWas() throws {
        let lab = try Lab(5)
        lab.calendar.edit("e1") { $0[.title] = "Changed" }
        #expect(throws: Lab.Crash.self) { try lab.check(crash: true) }
        #expect(try lab.count("version") == 10)
        #expect(try lab.check().changed == 1)
    }

    @Test func historyCannotBeDeletedOrChanged() throws {
        let lab = try Lab(2)
        for sql in ["DELETE FROM item", "DELETE FROM version", "DELETE FROM event", "UPDATE version SET content = ''", "UPDATE event SET at = 0"] {
            #expect(throws: DatabaseError.self) { try lab.archive.db.execute(sql) }
        }
    }
}

@Suite struct DeletionTests {
    @Test func aDeletedItemStaysWithItsDate() throws {
        let lab = try Lab(20)
        lab.calendar.remove("e3"); lab.calendar.remove("r4")
        #expect(try lab.check().deleted == 2)
        #expect(try Set(lab.deleted()) == ["Event3", "Reminder4"])
        #expect(try lab.item("Event3")?.since == lab.clock)
        #expect(try lab.lines("Event3")[0] == "Deleted from Calendar" && lab.lines("Reminder4")[0] == "Deleted from Reminders")
        let since = lab.clock
        try lab.check()
        #expect(try lab.item("Event3")?.since == since && lab.archive.items().count == 40)
    }

    @Test func whatReturnsContinuesItsHistory() throws {
        let lab = try Lab(20), old = lab.calendar.items.filter { ["e3", "e4"].contains($0.ids[0]) }
        lab.calendar.remove("e3"); lab.calendar.remove("e4")
        try lab.check()
        lab.calendar.items.append(old[0])
        lab.calendar.add("another", old[1].content)
        #expect(try lab.check().returned == 2)
        for title in ["Event3", "Event4"] { #expect(try lab.lines(title) == ["Back in Calendar", "Deleted from Calendar", "In Calendar at the first check. History starts here."]) }
        #expect(try lab.archive.items().count == 40)
    }

    @Test func buyingMilkAgainIsANewReminder() throws {
        let lab = try Lab(20)
        var milk = reminder("Milk"); milk.created = 1_000_000
        lab.calendar.add("m1", milk)
        try lab.check()
        lab.calendar.remove("m1")
        try lab.check()
        milk.created = 9_000_000
        lab.calendar.add("m2", milk)
        let s = try lab.check()
        #expect(s.returned == 0 && s.added == 1)
    }

    @Test func lostAccessChangesNothing() throws {
        let lab = try Lab(5), good = lab.clock
        lab.calendar.error = ArchiveError.noPermission
        #expect(throws: ArchiveError.noPermission) { try lab.check() }
        #expect(try lab.archive.items().allSatisfy { $0.state == .present })
        #expect(try lab.archive.lastRun()?.status == "failed")
        #expect(try lab.archive.status().lastGoodCheck == good)
    }

    @Test func lostAccessToOneOfTheTwoLeavesItAloneAndSaysSo() throws {
        let lab = try Lab(20), good = lab.clock
        lab.calendar.denied = [.reminder]
        lab.calendar.items.removeAll { $0.content.kind == .reminder }
        lab.calendar.remove("e1")
        let s = try lab.check()
        #expect(s.isPartial && s.deleted == 1 && s.newlyMissing == 0 && s.notes.count == 1)
        #expect(try lab.deleted() == ["Event1"])
        #expect(try lab.archive.items().filter { $0.kind == .reminder }.allSatisfy { $0.state == .present })
        #expect(try lab.archive.lastRun()?.status == "partial" && lab.archive.status().lastGoodCheck == good)
    }

    @Test func switchingOneOffIsNoProblem() throws {
        let lab = try Lab(5)
        lab.calendar.read = [.event]
        lab.calendar.items.removeAll { $0.content.kind == .reminder }
        lab.calendar.lists.removeLast()
        #expect(try lab.check() == CheckSummary(items: 5))
        #expect(try lab.archive.items().allSatisfy { $0.state == .present })
    }

    @Test(arguments: [true, false]) func anEmptyResultIsNoDeletion(listsToo: Bool) throws {
        let lab = try Lab(5), items = lab.calendar.items, lists = lab.calendar.lists, good = lab.clock
        lab.calendar.items = []
        if listsToo { lab.calendar.lists = [] }
        for _ in 0..<2 {
            let s = try lab.check()
            #expect(s.deleted == 0 && s.isPartial)
        }
        #expect(try lab.deleted().isEmpty && lab.archive.lastRun()?.status == "empty" && lab.archive.status().lastGoodCheck == good)
        (lab.calendar.items, lab.calendar.lists) = (items, lists)
        #expect(try lab.check() == CheckSummary(items: 10))
        #expect(try lab.count("event") == 10)
    }

    /// Clearing the last reminder is real life. The user can say so, and then it is settled.
    @Test func theLastOnesCanBeConfirmed() throws {
        let lab = try Lab(2)
        lab.calendar.items.removeAll { $0.content.kind == .reminder }
        try lab.check()
        let noticed = lab.clock
        #expect(try lab.archive.status().missing == 2)
        try Checker.confirmMissingAsDeleted(in: lab.archive)
        #expect(try lab.item("Reminder0")?.state == .deleted && lab.timeline("Reminder0")[0].at == noticed)
        #expect(try lab.check() == CheckSummary(items: 2))
        #expect(try lab.archive.lastRun()?.status == "ok")
    }

    @Test func aCalendarThatIsOffIsKeptAndComesBack() throws {
        let lab = try Lab(20), work = (0..<20).map { Snapshot.Item(ids: ["w\($0)"], list: "work", content: event("Work\($0)")) }, list = Snapshot.List(id: "work", name: "Work", account: "Office", kind: .event)
        lab.calendar.lists.append(list); lab.calendar.items += work
        try lab.check()
        lab.calendar.lists.removeLast(); lab.calendar.items.removeLast(20)
        let s = try lab.check()
        #expect(s.deleted == 0 && s.newlyMissing == 0 && !s.isPartial)
        #expect(try lab.item("Work4")?.state == .away)
        #expect(!lab.calendar.expected.isEmpty)
        // Added again, with new identifiers for everything.
        lab.calendar.lists.append(.init(id: "work2", name: "Work", account: "Office", kind: .event))
        for (n, w) in work.enumerated() { lab.calendar.add("x\(n)", w.content, in: "work2") }
        #expect(try lab.check() == CheckSummary(items: 60))
        #expect(!lab.calendar.expected.contains { $0.list == "work" }, "what is off is not looked up")
        #expect(try lab.lines("Work4").count == 1 && lab.item("Work4")?.state == .present)
    }

    @Test func aCalendarThatCannotBeReadIsNotJudged() throws {
        let lab = try Lab(20)
        lab.calendar.lists[1].wasRead = false
        lab.calendar.items.removeAll { $0.content.kind == .reminder && $0.ids[0] != "r1" }
        let s = try lab.check()
        #expect(s.deleted == 0 && s.newlyMissing == 0 && s.isPartial)
        #expect(try lab.archive.items().allSatisfy { $0.state == .present })
    }

    @Test func manyGoneAtOnceWaitForTheUser() throws {
        let lab = try Lab(40), all = lab.calendar.items
        lab.calendar.items.removeAll { $0.content.kind == .event && Int($0.ids[0].dropFirst())! >= 15 }
        let s = try lab.check()
        #expect(s.deleted == 0 && s.newlyMissing == 25)
        // The sync goes on. The last few must not turn into deletions either.
        lab.calendar.items = all.filter { $0.ids[0] != "e39" }
        #expect(try lab.check().deleted == 0)
        #expect(try lab.archive.status().missing == 1)
        lab.calendar.items = all
        try lab.check()
        #expect(try lab.archive.status().missing == 0 && lab.count("event") == 80)
    }

    @Test func aFewFromEachOfManyCalendarsIsManyToo() throws {
        let lab = try Lab()
        lab.calendar.lists = (0..<10).map { .init(id: "l\($0)", name: "L\($0)", account: "iCloud", kind: .event) }
        for n in 0..<100 { lab.calendar.add("\(n)", event("E\(n)"), in: "l\(n % 10)") }
        try lab.check()
        lab.calendar.items.removeFirst(20)
        let s = try lab.check()
        #expect(s.deleted == 0 && s.newlyMissing == 20)
    }

    @Test func whatIsOutsideTheDatesReadIsNotDeleted() throws {
        let lab = try Lab(20)
        lab.calendar.to = Moment("2026-03-10")!.milliseconds()
        lab.calendar.remove("e15"); lab.calendar.remove("e2")
        let s = try lab.check()
        #expect(s.deleted == 1 && s.newlyMissing == 1)
        #expect(try lab.deleted() == ["Event2"])
    }

    @Test func theSourceIsAskedForEverythingThatShouldBeThere() throws {
        let lab = try Lab(5)
        try lab.check()
        #expect(lab.calendar.expected.count == 10)
    }
}

@Suite struct RepeatingTests {
    private func lab() throws -> Lab {
        let lab = try Lab(20)
        lab.calendar.add("s", event("Team", "2026-03-02T10:00:00Z", [.repeats: "FREQ=WEEKLY;BYDAY=MO"]))
        lab.calendar.add("s/2026-03-09T10:00:00Z", event("Team", "2026-03-09T15:00:00Z", [.original: "2026-03-09T10:00:00Z"]))
        try lab.check()
        return lab
    }

    @Test func aSeriesIsOneItemAndAChangedDateAnother() throws {
        let lab = try lab(), team = try lab.archive.items().filter { $0.title == "Team" }
        #expect(team.count == 2 && team.count { $0.content.isRepeating } == 1 && team.count { $0.content.isDetached } == 1)
        lab.calendar.add("s/2026-03-16T10:00:00Z", event("Team, long", "2026-03-16T10:00:00Z", [.original: "2026-03-16T10:00:00Z"]))
        let s = try lab.check()
        #expect(s.added == 1 && s.changed == 0)
        #expect(try lab.lines("Team, long") == ["This date was changed on its own"])
        lab.calendar.edit("s") { $0[.repeats] = "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO" }
        #expect(try lab.check().changed == 1)
        #expect(try lab.archive.recent().first?.lines == ["Repeats changed from Every week on Monday to Every 2 weeks on Monday"])
    }

    @Test func aSeriesAndItsChangedDatesCountAsOne() throws {
        let lab = try lab()
        for n in 10..<28 { lab.calendar.add("s/2026-04-\(n)", event("Team \(n)", "2026-04-\(n)", [.original: "2026-04-\(n)"])) }
        try lab.check()
        lab.calendar.items.removeAll { $0.ids[0].hasPrefix("s") }
        let s = try lab.check()
        #expect(s.deleted == 20 && s.newlyMissing == 0)
    }

    @Test func wordsForRules() {
        #expect(Repeats.words("FREQ=DAILY") == "Every day")
        #expect(Repeats.words("FREQ=MONTHLY;BYDAY=-1FR;COUNT=5") == "Every month on the last Friday, 5 times")
        #expect(Repeats.words("FREQ=YEARLY;BYMONTH=3;BYMONTHDAY=22") == "Every year on the 22nd in March")
        #expect(Repeats.words("FREQ=WEEKLY;BYDAY=MO,WE;UNTIL=20261231") == "Every week on Monday and Wednesday, until Dec 31, 2026")
        #expect(Repeats.words("FREQ=MONTHLY;BYSETPOS=2") == "FREQ=MONTHLY;BYSETPOS=2")
        #expect(Repeats.text(frequency: "WEEKLY", interval: 2, weekStart: 2, days: [(4, 0), (2, 0)], until: "2026-12-31T09:00:00Z") == "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE;UNTIL=20261231T090000Z;WKST=MO")
    }
}

@Suite struct IdentifierTests {
    @Test func aNewIdentifierAfterASyncChangesNothing() throws {
        let lab = try Lab()
        for n in 0..<20 { lab.calendar.items.append(.init(ids: ["local\(n)"], list: "home", content: event("E\(n)"))) }
        try lab.check()
        // The server gave it one, and the text was edited in the same moment.
        for i in lab.calendar.items.indices { lab.calendar.items[i].ids = ["server\(i)", "local\(i)"]; lab.calendar.items[i].content[.title] = "New\(i)" }
        let first = try lab.check()
        #expect(first.changed == 20 && first.added == 0 && first.deleted == 0)
        // Everything synced anew: the Mac's own identifiers are others now.
        for i in lab.calendar.items.indices { lab.calendar.items[i].ids = ["server\(i)", "other\(i)"]; lab.calendar.items[i].content[.title] = "Newer\(i)" }
        let second = try lab.check()
        #expect(second.changed == 20 && second.added == 0 && second.deleted == 0)
        // Both are others: only the content is left to go by.
        for i in lab.calendar.items.indices { lab.calendar.items[i].ids = ["third\(i)"] }
        #expect(try lab.check() == CheckSummary(items: 20))
        // And an earlier one is still known.
        lab.calendar.items[4].ids = ["server4"]; lab.calendar.items[4].content = event("Entirely different", "2027-01-01")
        let last = try lab.check()
        #expect(last.changed == 1 && last.added == 0 && last.deleted == 0)
    }

    @Test func oneInvitationInTwoCalendarsIsTwo() throws {
        let lab = try Lab(20)
        lab.calendar.lists.append(.init(id: "work", name: "Work", account: "Office", kind: .event))
        lab.calendar.add("same", event("Party"), in: "home"); lab.calendar.add("same", event("Party"), in: "work")
        try lab.check()
        #expect(try lab.check() == CheckSummary(items: 42))
        lab.calendar.items.removeAll { $0.ids[0] == "same" && $0.list == "home" }
        #expect(try lab.check().deleted == 1)
        #expect(try lab.archive.items().filter { $0.title == "Party" && $0.state == .present }.map(\.list) == ["Work"])
    }

    @Test func movingToAnotherCalendarIsAMove() throws {
        let lab = try Lab(20)
        lab.calendar.lists.append(.init(id: "work", name: "Work", account: "iCloud", kind: .event))
        lab.calendar.items[lab.calendar.items.firstIndex { $0.ids[0] == "e1" }!].list = "work"
        let s = try lab.check()
        #expect(s.added == 0 && s.deleted == 0)
        #expect(try lab.lines("Event1").first == "Moved from Home to Work")
    }

    /// Two alike, one of them edited and both renamed: nobody's history is given to another.
    @Test func doubtMakesANewItem() throws {
        let lab = try Lab(20)
        lab.calendar.add("a", event("Call", "2026-03-05T19:00:00Z", [.notes: "Anna"])); lab.calendar.add("b", event("Call", "2026-03-05T19:00:00Z", [.notes: "Ben"]))
        try lab.check()
        lab.calendar.remove("a"); lab.calendar.remove("b")
        lab.calendar.add("n", event("Call", "2026-03-05T19:00:00Z", [.notes: "Carl"]))
        let s = try lab.check()
        #expect(s.added == 1 && s.deleted == 2)
    }
}

@Suite struct SearchTests {
    @Test func currentOldAndDeletedValuesAreFound() throws {
        let lab = try Lab(20)
        lab.calendar.add("a", ItemContent(.event, texts: [.title: "Dinner at Zoë's", .start: "2026-03-05T19:00:00Z", .location: "Harbor Street"], people: [.init(name: "Ben Archer", email: "ben@example.com")]))
        try lab.check()
        lab.calendar.edit("a") { $0[.location] = "Orchard Lane" }
        lab.calendar.remove("e3")
        try lab.check()
        #expect(try lab.archive.search("zoe dinner").map(\.item.title) == ["Dinner at Zoë's"])
        #expect(try lab.archive.search("BEN@example").count == 1)
        #expect(try lab.archive.search("orchard").first?.oldValue == nil)
        #expect(try lab.archive.search("harbor").first?.oldValue == "Harbor Street")
        #expect(try lab.archive.search("event3").first?.item.state == .deleted)
        #expect(try lab.archive.search("harbor orchard").isEmpty, "never in one version")
        #expect(try lab.archive.search("100% nobody").isEmpty && lab.archive.search("  ").isEmpty)
    }
}

@Suite struct MomentTests {
    @Test func whatIsReadAndWhatIsNot() {
        for bad in ["", "2026-3-5", "2026-13-01", "2026-03-05T9:00", "2026-03-05T25:00:00", "yes", "-900"] { #expect(Moment(bad) == nil, "\(bad)") }
        let paris = TimeZone(identifier: "Europe/Paris")!, ny = TimeZone(identifier: "America/New_York")!
        let d = Moment("2026-07-05T19:00:00Z")!.date()
        #expect(Moment.exact(d) == "2026-07-05T19:00:00Z" && Moment.anywhere(d, in: paris) == "2026-07-05T21:00:00" && Moment.day(d, in: ny) == "2026-07-05")
        #expect(Moment("2026-07-05")!.date(in: paris) != Moment("2026-07-05")!.date(in: ny))
        #expect(Moment("2026-07-05T19:00:00Z")!.date(in: paris) == Moment("2026-07-05T19:00:00Z")!.date(in: ny))
    }
}

@Suite struct KeyTests {
    @Test func theArchiveOpensOnlyWithItsKey() throws {
        let lab = try Lab()
        lab.calendar.add("a", event("Secrettitle"))
        try lab.check()
        try lab.archive.db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        let raw = try Data(contentsOf: lab.archive.folder.appendingPathComponent("archive.db"))
        #expect(raw.range(of: Data("Secrettitle".utf8)) == nil && !raw.starts(with: Data("SQLite".utf8)))
        #expect(throws: ArchiveError.wrongKey) { try Archive.open(at: lab.archive.folder, key: MasterKey()) }
        #expect(try Archive.open(at: lab.archive.folder, key: MasterKey(recoveryKey: lab.key.recoveryKey.lowercased())).items().count == 1)
        #expect(throws: ArchiveError.badRecoveryKey) { try MasterKey(recoveryKey: "nonsense") }
    }

    @Test func onlyOneCheckAtATime() throws {
        let lab = try Lab(), lock = try lab.archive.lock()
        #expect(throws: ArchiveError.alreadyRunning) { try lab.check() }
        withExtendedLifetime(lock) {}
    }
}
