import ArchiverBase
import Foundation
@testable import InsightsCore
import Testing

@Suite struct InsightsTests {
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; return c }
    private let now = Date(timeIntervalSince1970: 1_797_000_000) // December 11, 2026
    private func ago(_ days: Double) -> Int64 { Int64((now.timeIntervalSince1970 - days * 86_400) * 1000) }

    private func feed(_ body: (inout InsightFeed) -> Void) -> InsightFeed { var f = InsightFeed(); body(&f); return f }
    private func add(_ f: inout InsightFeed, _ who: String?, _ kind: InsightFeed.Kind = .message, days: Double, out: Bool = false, answered: Bool = true, group: Bool = false, length: Float = 0) {
        let n = f.number(of: who)
        f.touches.append(.init(kind: kind, isOutgoing: out, isAnswered: answered, isGroup: group, who: n, at: ago(days), length: length, ref: Int64(f.touches.count)))
    }
    private func insights(_ f: [InsightFeed], _ c: Corrections = .init()) -> Insights { Insights(f, corrections: c, now: now, calendar: calendar) }
    private func contact(_ id: Int64, _ name: String, _ now: [String], before: [String] = [], company: Bool = false) -> InsightFeed.Contact { .init(id: id, name: name, isCompany: company, current: now, earlier: before) }

    // MARK: Who is who

    @Test func oneCardJoinsAllItsAddressesAcrossArchives() {
        let messages = feed { add(&$0, "+12165550142", days: 1); add(&$0, "anna@example.com", days: 2) }
        let voicemail = feed { add(&$0, "(216) 555-0142", .voicemail, days: 3) }
        let cards = feed { $0.contacts = [contact(1, "Anna", ["216-555-0142", "Anna@Example.com"])] }
        let p = People([messages, voicemail, cards])
        #expect(p.all.count == 1 && p.all[0].name == "Anna" && p.all[0].addresses.count == 2)
    }

    @Test func anOldNumberStillCounts() {
        let p = People([feed { add(&$0, "+12165550100", days: 400); add(&$0, "+12165550142", days: 1) }, feed { $0.contacts = [contact(1, "Anna", ["2165550142"], before: ["2165550100"])] }])
        #expect(p.all.map(\.name) == ["Anna"])
    }

    @Test func whoeverHasTheNumberNowComesFirst() {
        let m = feed { add(&$0, "+12165550100", days: 1) }
        let twoCards = feed { $0.contacts = [contact(1, "Anna", [], before: ["2165550100"]), contact(2, "Ben", ["2165550100"])] }
        #expect(People([m, twoCards]).all.map(\.name) == ["Ben"])
        // Also if only the Mac's Contacts know it.
        let mac = feed { add(&$0, "+12165550100", days: 1); $0.names = ["+12165550100": .init(name: "Maya", card: "X", isCompany: false)] }
        #expect(People([mac, feed { $0.contacts = [contact(1, "Anna", [], before: ["2165550100"])] }]).all.map(\.name) == ["Maya"])
    }

    @Test func aSharedNumberIsNobodysAlone() {
        let p = People([feed { add(&$0, "2165550100", days: 1); add(&$0, "2165550101", days: 1) },
                        feed { $0.contacts = [contact(1, "Mom", ["2165550100", "2165550101"]), contact(2, "Dad", ["2165550100"])] }])
        #expect(p.all.map(\.name) == ["Dad or Mom", "Mom"])
        #expect(p.all[0].isShared && p.all[0].contact == nil)
        // The same person entered twice is not two people.
        let twice = People([feed { add(&$0, "2165550100", days: 1) }, feed { $0.contacts = [contact(1, "Mom", ["2165550100"]), contact(2, "Mom", ["2165550100"])] }])
        #expect(twice.all.map(\.isShared) == [false])
    }

    @Test func twoPeopleWithOneNameStayTwo() {
        let p = People([feed { add(&$0, "2165550100", days: 1); add(&$0, "2165550101", days: 1) }, feed { $0.contacts = [contact(1, "Sam", ["2165550100"]), contact(2, "Sam", ["2165550101"])] }])
        #expect(p.all.count == 2)
    }

    @Test func aMergedConversationNamesTheNameless() {
        let m = feed { add(&$0, "a@example.com", days: 1); add(&$0, "2165550100", days: 1); $0.merged = [["a@example.com", "2165550100"]] }
        let c = feed { $0.contacts = [contact(1, "Anna", ["2165550100"])] }
        #expect(People([m, c]).all.map(\.name) == ["Anna"])
        // Two names in one conversation: do not guess.
        let two = feed { $0.contacts = [contact(1, "Anna", ["2165550100"]), contact(2, "Ben", ["a@example.com"])] }
        #expect(People([m, two]).all.count == 2)
    }

    @Test func correctionsWin() {
        let m = feed { add(&$0, "2165550100", days: 1); add(&$0, "2165550101", days: 1); add(&$0, "x@example.com", days: 1) }
        let c = feed { $0.contacts = [contact(1, "Anna", ["2165550100", "2165550101"])] }
        var fix = Corrections()
        fix.apart = ["2165550101"]
        #expect(Set(People([m, c], corrections: fix).all.map(\.id)) == ["contact 1", "address 2165550101", "address x@example.com"])
        fix.joined = [["x@example.com", "2165550100"]]
        let p = People([m, c], corrections: fix)
        #expect(p.index(of: "x@example.com") == p.index(of: "2165550100"))
        #expect(p.all[p.index(of: "x@example.com")!].name == "Anna")
    }

    @Test func aHomePhoneIsSharedAlsoIfOnlyTheMacKnows() {
        let f = feed { add(&$0, "2165550100", days: 1); $0.names = ["2165550100": .init(name: "Dad", card: "D", isCompany: false, owners: ["Mom", "Dad"])] }
        #expect(People([f]).all.map(\.name) == ["Dad or Mom"])
        #expect(People([f]).all[0].isShared)
    }

    @Test func takingOneAddressOutKeepsTheOtherCorrection() {
        let m = feed { for a in ["2165550100", "2165550101", "x@example.com"] { add(&$0, a, days: 1) } }
        let c = feed { $0.contacts = [contact(1, "Anna", ["2165550100", "2165550101"])] }
        var fix = Corrections()
        fix.join(["x@example.com"], with: ["2165550100", "2165550101"])
        fix.setApart("2165550100")
        let p = People([m, c], corrections: fix)
        #expect(p.index(of: "x@example.com") == p.index(of: "2165550101"))
        #expect(p.index(of: "2165550100") != p.index(of: "2165550101"))
        fix.undo(for: ["x@example.com"])
        #expect(!fix.concerns(["x@example.com"]) && fix.concerns(["2165550100"]))
    }

    // MARK: Counting

    @Test func oneJunkVoicemailDoesNotHideAPerson() {
        let v = feed { f in let n = f.number(of: "2165550100"); f.touches = [.init(kind: .voicemail, isOutgoing: false, isSpam: true, who: n, at: ago(1), ref: 1), .init(kind: .voicemail, isOutgoing: false, who: n, at: ago(2), ref: 2)] }
        let i = insights([v, feed { add(&$0, "2165550100", days: 1) }])
        #expect(i.touches(since: nil).count == 2)
        #expect(i.touches(since: nil, spam: true).count == 1)
    }

    @Test func callsNobodyPickedUpDoNotShortenTheAverage() {
        let i = insights([feed { add(&$0, "a", .call, days: 1, length: 300); add(&$0, "a", .call, days: 1, out: true, answered: false) }]), t = Insights.totals(i.touches)
        #expect(t.answered == 1 && t.missed == 0 && t.callSeconds == 300)
    }

    @Test func spamAndGroupsDoNotDistort() {
        let i = insights([feed {
            add(&$0, "2165550100", days: 1); add(&$0, "2165550100", days: 1, out: true)
            add(&$0, "chat1", days: 1, group: true)
            add(&$0, "+13125550100", .call, days: 2, answered: false); $0.spam = ["3125550100"]
            add(&$0, nil, .call, days: 3, answered: false)
        }])
        let list = i.touches(since: nil), t = Insights.totals(list)
        #expect("\(t.received) \(t.sent) \(t.calls) \(t.missed)" == "2 1 1 1", "a group message counts, a spam call does not")
        #expect(i.ranked(list).map(\.totals.messages) == [2], "a group is not a person, and neither is no caller ID")
        #expect(i.touches(since: nil, spam: true).count == 1)
        #expect(i.touches(since: now.addingTimeInterval(-1.5 * 86_400)).count == 3)
    }

    @Test func emptyMonthsAreShownAndTimeBeforeTheDataIsNot() {
        let i = insights([feed { add(&$0, "a", days: 100); add(&$0, "a", days: 1); add(&$0, "a", .call, days: 1) }])
        let list = i.touches(since: nil), m = i.buckets(list, .message, by: .month, since: nil)
        #expect(m.map(\.count) == [1, 0, 0, 1], "September to December")
        #expect(i.buckets(list, .call, by: .month, since: nil).count == 1)
        #expect(i.buckets(list, .voicemail, by: .month, since: nil).isEmpty)
        #expect(m.map(\.count).reduce(0, +) == 2)
    }

    @Test func hoursAreLocal() {
        // December 11, 2026, 3:20 PM in UTC is 10:20 AM in New York, a Friday.
        var f = InsightFeed()
        let who = f.number(of: "a")
        f.touches = [.init(kind: .message, isOutgoing: false, who: who, at: 1_797_002_400_000, ref: 1)]
        let h = insights([f]).hours(insights([f]).touches), c = calendar.dateComponents([.weekday, .hour], from: Date(timeIntervalSince1970: 1_797_002_400))
        let sum = h.map { $0.reduce(0, +) }.reduce(0, +)
        #expect(h[c.weekday! - 1][c.hour!] == 1)
        #expect(sum == 1)
    }

    @Test func aDaysMessagesAreOneLine() {
        let i = insights([feed { f in
            let who = f.number(of: "2165550100")
            for n in 0..<5 { f.touches.append(.init(kind: .message, isOutgoing: n == 0, who: who, at: ago(1) + Int64(n) * 60_000, ref: 9)) }
            f.touches.append(.init(kind: .call, isOutgoing: true, who: who, at: ago(2), length: 60, ref: 3))
        }, feed { $0.contacts = [contact(4, "Anna", ["2165550100"])]; $0.changes = [.init(contact: 4, at: ago(3), text: "New number"), .init(contact: 5, at: ago(3), text: "Someone else")] }])
        #expect(i.timeline(of: i.people.all[0]).map(\.line) == [.messages(received: 4, sent: 1), .call(outgoing: true, answered: true, seconds: 60), .change("New number")])
    }

    // MARK: Noticing

    @Test func lostTouchNeedsBothSidesAndTime() {
        func reasons(_ last: Double, bothWays: Bool = true) -> Int {
            let f = feed { f in for n in 0..<24 { add(&f, "2165550100", days: last + Double(n), out: bothWays && n % 2 == 0) } }
            return insights([f, feed { $0.contacts = [contact(1, "Anna", ["2165550100"])] }]).noticed().count
        }
        #expect(reasons(200) == 1)
        #expect(reasons(100) == 0, "not that long ago")
        #expect(reasons(200, bothWays: false) == 0, "a newsletter")
    }

    @Test func moreThanUsualNeedsAUsual() {
        func found(_ history: Double) -> Bool {
            let f = feed { f in
                add(&f, "someone", days: history)
                for n in 0..<15 { add(&f, "2165550100", days: Double(n), out: true) }
            }
            return insights([f]).noticed().contains { if case .more = $0.reason { true } else { false } }
        }
        #expect(found(300))
        #expect(!found(60), "a new archive knows no usual month")
    }

    @Test func aShortCallLogMakesNoFalseAlarm() {
        // Texts for a year, calls for two months, and 15 calls in each of them.
        let i = insights([feed { f in
            for n in 0..<12 { add(&f, "2165550100", days: Double(n) * 30 + 5) }
            for n in 0..<30 { add(&f, "2165550100", .call, days: Double(n) * 2 + 0.5, out: true) }
        }])
        #expect(i.noticed().isEmpty)
    }

    @Test func voicemailAloneCannotTellWhatWasReturned() {
        let v = feed { add(&$0, "2165550100", .voicemail, days: 2) }
        #expect(insights([v]).noticed().isEmpty)
        #expect(insights([v, feed { add(&$0, "someone", days: 50) }]).noticed().count == 1)
    }

    @Test func anAnswerOfAnyKindCloses() {
        func open(_ then: (inout InsightFeed) -> Void) -> Int { insights([feed { add(&$0, "2165550100", .call, days: 5, answered: false); then(&$0) }]).noticed().count }
        #expect(open { _ in } == 1)
        #expect(open { add(&$0, "2165550100", days: 4, out: true) } == 0, "a text back")
        #expect(open { add(&$0, "2165550100", .call, days: 4, out: true) } == 0)
        #expect(open { add(&$0, "2165550100", days: 4) } == 1, "they wrote again, but nobody answered")
        #expect(open { add(&$0, "2165550100", days: 6, out: true) } == 1, "written before the call")
        #expect(insights([feed { add(&$0, "2165550100", .call, days: 40, answered: false) }]).noticed().isEmpty, "long ago")
    }

    @Test func aLongHistoryIsQuick() {
        let f = feed { f in
            let who = (0..<300).map { f.number(of: "216555\(1000 + $0)") }
            for n in 0..<300_000 { f.touches.append(.init(kind: .message, isOutgoing: n % 2 == 0, who: who[n % 300], at: ago(Double(n) / 100), ref: Int64(n % 300))) }
        }
        let start = Date(), i = insights([f]), list = i.touches(since: nil)
        _ = (i.buckets(list, .message, by: .month, since: nil), i.ranked(list), i.hours(list), i.noticed())
        #expect(Date().timeIntervalSince(start) < 20)
        print("300,000 messages: \(Date().timeIntervalSince(start)) s")
    }

    @Test func correctionsAreSealed() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), key = RecoveryKey()
        defer { try? FileManager.default.removeItem(at: url) }
        var c = Corrections(); c.apart = ["2165550100"]
        try SealedFile.write(c, to: url, key: key)
        #expect(SealedFile.read(Corrections.self, from: url, key: key) == c)
        #expect(SealedFile.read(Corrections.self, from: url, key: RecoveryKey()) == nil)
        #expect(try Data(contentsOf: url).range(of: Data("2165550100".utf8)) == nil)
    }
}
