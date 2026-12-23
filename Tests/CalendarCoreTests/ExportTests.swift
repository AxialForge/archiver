@testable import CalendarCore
import Foundation
import Testing

@Suite struct ExportTests {
    let lab: Lab, out: URL
    init() throws {
        lab = try Lab(12)
        out = lab.folder.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    }
    /// The lines as they were before folding.
    private func lines(_ data: Data) -> [String] { String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n ", with: "").components(separatedBy: "\r\n") }
    private func lines(of title: String) throws -> [String] { lines(ICS.file([try #require(try lab.item(title))])) }
    private func export(_ c: ICSExporter.Choice, _ setup: (ICSExporter) -> Void = { _ in }) throws -> ICSExporter.Result {
        let e = ICSExporter(archive: lab.archive, c)
        setup(e)
        return try e.run(into: out, date: "2026-03-05")
    }

    @Test func textIsEscapedAndLongLinesAreFolded() throws {
        let notes = "One, two; three\\four\r\nnext" + String(repeating: " Zoë 🎂", count: 40)
        lab.calendar.add("a", event("A, B; C\nEND:VEVENT", "2026-03-05T19:00:00Z", [.notes: notes]))
        try lab.check()
        let data = ICS.file([try #require(try lab.archive.items().first { $0.title.hasPrefix("A, B") })]), text = String(decoding: data, as: UTF8.self)
        #expect(String(data: data, encoding: .utf8) != nil)
        #expect(!text.replacingOccurrences(of: "\r\n", with: "").contains { $0 == "\n" || $0 == "\r" || $0 == "\r\n" })
        #expect(text.components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 75 })
        let all = lines(data)
        #expect(all.contains("SUMMARY:A\\, B\\; C\\nEND:VEVENT"))
        #expect(all.contains { $0.hasPrefix("DESCRIPTION:One\\, two\\; three\\\\four\\nnext Zoë 🎂") })
        #expect(all.filter { $0 == "END:VEVENT" }.count == 1 && all.first == "BEGIN:VCALENDAR" && all.suffix(2) == ["END:VCALENDAR", ""])
    }

    @Test func wholeDaysEndOnTheDayAfter() throws {
        lab.calendar.add("a", event("Trip", "2026-02-27", [.end: "2026-02-28"]))
        try lab.check()
        let all = try lines(of: "Trip")
        #expect(all.contains("DTSTART;VALUE=DATE:20260227") && all.contains("DTEND;VALUE=DATE:20260301"))
    }

    @Test func aSeriesKeepsItsZoneAndItsChangedDates() throws {
        lab.calendar.add("s", event("Team", "2026-03-02T15:00:00Z", [.repeats: "FREQ=WEEKLY;BYDAY=MO", .timeZone: "America/New_York", .end: "2026-03-02T16:00:00Z"]))
        lab.calendar.add("s/2026-03-09T14:00:00Z", event("Moved", "2026-03-09T19:00:00Z", [.original: "2026-03-09T14:00:00Z", .timeZone: "America/New_York"]))
        try lab.check()
        let items = try lab.archive.items().filter { ["Team", "Moved"].contains($0.title) }, all = lines(ICS.file(items))
        for l in ["TZID:America/New_York", "DTSTART;TZID=America/New_York:20260302T100000", "RRULE:FREQ=WEEKLY;BYDAY=MO", "RECURRENCE-ID;TZID=America/New_York:20260309T100000", "DTSTART;TZID=America/New_York:20260309T150000",
                  "DTSTART:20260308T020000", "TZOFFSETFROM:-0500", "TZOFFSETTO:-0400"] { #expect(all.contains(l), "\(l)") }
        #expect(Set(all.filter { $0.hasPrefix("UID:") }).count == 1)
        // Alone, it is an event of its own.
        #expect(try !lines(of: "Moved").contains { $0.hasPrefix("RECURRENCE-ID") })
    }

    @Test func remindersAndPeople() throws {
        lab.calendar.add("t", ItemContent(.reminder, texts: [.title: "Tax", .due: "2026-04-15", .priority: "1", .completed: "2026-04-01T08:00:00Z"], alerts: ["-900"]))
        lab.calendar.add("p", ItemContent(.event, texts: [.title: "Party", .start: "2026-03-05T19:00:00Z", .status: "canceled"], people: [.init(name: "Anna", email: "anna@example.com", isOrganizer: true), .init(name: "Ben", email: "ben@example.com", answer: "declined")], alerts: ["-900"]))
        try lab.check()
        let tax = try lines(of: "Tax"), party = try lines(of: "Party")
        for l in ["BEGIN:VTODO", "DUE;VALUE=DATE:20260415", "STATUS:COMPLETED", "COMPLETED:20260401T080000Z", "PRIORITY:1", "TRIGGER;RELATED=END:-PT900S"] { #expect(tax.contains(l), "\(l)") }
        for l in ["STATUS:CANCELLED", "TRIGGER:-PT900S", "DESCRIPTION:Organizer: Anna\\, anna@example.com\\nInvited: Ben\\, ben@example.com (declined)"] { #expect(party.contains(l), "\(l)") }
        #expect(!party.contains { $0.hasPrefix("ATTENDEE") || $0.hasPrefix("ORGANIZER") }, "opening the file must not invite anyone")
    }

    @Test func everythingOrOnlyWhatWasDeleted() throws {
        lab.calendar.lists.append(.init(id: "x", name: "home", account: "Work", kind: .event))
        lab.calendar.add("x1", event("../Eve"), in: "x")
        lab.calendar.remove("e3")
        try lab.check()
        let now = try export(.init())
        #expect(now.url.lastPathComponent == "Calendar 2026-03-05.ics" && now.events == 12 && now.reminders == 12)
        #expect(try lines(Data(contentsOf: now.url)).filter { $0.hasPrefix("UID:") }.count == 24)
        #expect(try export(.init()).url.lastPathComponent == "Calendar 2026-03-05 2.ics", "nothing is replaced")
        #expect(try export(.init(what: .deleted)).events == 1 && export(.init(what: .everything)).events == 13)
        let each = try export(.init(isOneFile: false)).url
        #expect(try FileManager.default.contentsOfDirectory(atPath: each.path).sorted() == ["Home.ics", "To Do.ics", "home 2.ics"])
        #expect(ICS.fileName(event("a/b:c\n"), date: "2026-03-05") == "a-b-c (2026-03-05).ics")
    }

    @Test func stoppingLeavesNothing() throws {
        #expect(throws: Cancelled.self) { try export(.init()) { $0.isCancelled = { true } } }
        var asked = 0
        #expect(throws: Cancelled.self) { try export(.init(isOneFile: false)) { $0.isCancelled = { asked += 1; return asked > 1 } } }
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path).isEmpty)
    }
}
