import ArchiverBase
import Foundation

/// Everything the screens show, counted once. Pure: the same feeds and the same day give the same answer.
public struct Insights: Sendable {
    public typealias Kind = InsightFeed.Kind

    /// One message, call or voicemail, with its person looked up.
    public struct Touch: Sendable {
        public let kind: Kind, isOutgoing, isAnswered, isGroup, isSpam: Bool, person: Int32, at: Int64, length: Float, ref: Int64
        public var date: Date { Date(timeIntervalSince1970: Double(at) / 1000) }
        public var isMissed: Bool { kind == .call && !isAnswered && !isOutgoing }
    }
    public struct Totals: Equatable, Sendable {
        public var received = 0, sent = 0, calls = 0, answered = 0, missed = 0, voicemails = 0, callSeconds = 0.0
        public init() {}
        public var messages: Int { received + sent }
        public var contacts: Int { messages + calls + voicemails }
        mutating func add(_ t: Touch) {
            switch t.kind {
            case .message: if t.isOutgoing { sent += 1 } else { received += 1 }
            case .call: calls += 1; callSeconds += Double(t.length); if t.isAnswered { answered += 1 }; if t.isMissed { missed += 1 }
            case .voicemail: voicemails += 1
            }
        }
    }
    public struct Ranked: Identifiable, Sendable { public let person: Person, totals: Totals, last: Date; public var id: String { person.id } }

    public let people: People
    /// Oldest first.
    public let touches: [Touch]
    public let changes: [InsightFeed.CardChange]
    public let words: [Int64: String]
    public let calendar: Calendar
    public let now: Date
    /// The first one of each kind. Before that there is nothing to know, which is not the same as nothing happened.
    public let begins: [Kind: Date]

    public init(_ feeds: [InsightFeed], corrections: Corrections = Corrections(), now: Date = Date(), calendar: Calendar = .current, format: (String) -> String = { $0 }) {
        let people = People(feeds, corrections: corrections, format: format)
        let spam = Set(feeds.flatMap(\.spam).map(AddressKey.of))
        var all: [Touch] = [], begins: [Kind: Date] = [:]
        for f in feeds {
            let owner = f.addresses.map { Int32(people.index(of: $0) ?? -1) }, junk = f.addresses.map { spam.contains(AddressKey.of($0)) }
            for t in f.touches where t.at > 0 {
                let i = Int(t.who)
                all.append(Touch(kind: t.kind, isOutgoing: t.isOutgoing, isAnswered: t.isAnswered, isGroup: t.isGroup, isSpam: t.isSpam || i >= 0 && junk[i],
                                 person: i >= 0 && !t.isGroup ? owner[i] : -1, at: t.at, length: t.length, ref: t.ref))
            }
        }
        all.sort { $0.at < $1.at }
        for t in all where begins[t.kind] == nil { begins[t.kind] = t.date }
        (self.people, touches, self.calendar, self.now, self.begins) = (people, all, calendar, now, begins)
        changes = feeds.flatMap(\.changes).sorted { $0.at > $1.at }
        words = feeds.reduce(into: [:]) { $0.merge($1.words) { a, _ in a } }
    }

    // MARK: Trends

    /// Without spam, unless asked for.
    public func touches(since: Date?, spam: Bool = false) -> [Touch] {
        let from = since.map { Int64($0.timeIntervalSince1970 * 1000) } ?? .min
        return touches.filter { $0.at >= from && $0.isSpam == spam }
    }

    public static func totals(_ list: [Touch]) -> Totals { list.reduce(into: Totals()) { $0.add($1) } }

    public struct Bucket: Identifiable, Equatable, Sendable { public let kind: Kind, start: Date, count: Int; public var id: String { "\(kind.rawValue) \(start.timeIntervalSince1970)" } }

    /// Counts for each week, month or year, with zeros in between, from where that kind begins.
    public func buckets(_ list: [Touch], _ kind: Kind, by unit: Calendar.Component, since: Date?) -> [Bucket] {
        guard let first = begins[kind], let start = calendar.dateInterval(of: unit, for: max(first, since ?? .distantPast))?.start else { return [] }
        var counts: [Date: Int] = [:], day: (Range<Int64>, Date)?
        for t in list where t.kind == kind {
            // Finding a date's week or month is slow, and neighbors mostly share it.
            if day?.0.contains(t.at) != true, let i = calendar.dateInterval(of: unit, for: t.date) {
                day = (Int64(i.start.timeIntervalSince1970 * 1000)..<Int64(i.end.timeIntervalSince1970 * 1000), i.start)
            }
            counts[day!.1, default: 0] += 1
        }
        var out: [Bucket] = [], at = start
        while at <= now, out.count < 1000 {
            out.append(Bucket(kind: kind, start: at, count: counts[at] ?? 0))
            guard let next = calendar.date(byAdding: unit, value: 1, to: at) else { break }
            at = next
        }
        return out
    }

    /// Direct contact only: in a group, a message is not for one person.
    public func ranked(_ list: [Touch]) -> [Ranked] {
        var totals: [Int32: (Totals, Int64)] = [:]
        for t in list where t.person >= 0 {
            var e = totals[t.person] ?? (Totals(), 0)
            e.0.add(t); e.1 = max(e.1, t.at)
            totals[t.person] = e
        }
        return totals.map { Ranked(person: people.all[Int($0.key)], totals: $0.value.0, last: Date(timeIntervalSince1970: Double($0.value.1) / 1000)) }
            .sorted { ($0.totals.contacts, $1.person.name) > ($1.totals.contacts, $0.person.name) }
    }

    /// [weekday, 0 is Sunday][hour], for messages and calls.
    public func hours(_ list: [Touch]) -> [[Int]] {
        var out = Array(repeating: Array(repeating: 0, count: 24), count: 7)
        for t in list where t.kind != .voicemail {
            let c = calendar.dateComponents([.weekday, .hour], from: t.date)
            out[(c.weekday ?? 1) - 1][c.hour ?? 0] += 1
        }
        return out
    }

    /// Unwanted calls and texts by US or Canadian area code, most first.
    public func spamAreaCodes(_ list: [Touch], feeds addresses: (Touch) -> String?) -> [(code: String, count: Int)] {
        var counts: [String: Int] = [:]
        for t in list where t.isSpam {
            guard let a = addresses(t), !a.contains("@"), !a.contains(where: \.isLetter) else { continue }
            let d = a.filter(\.isNumber)
            guard d.count == 10 && !a.hasPrefix("+") || d.count == 11 && d.hasPrefix("1") else { continue }
            counts[String(d.suffix(10).prefix(3)), default: 0] += 1
        }
        return counts.map { ($0.key, $0.value) }.sorted { ($0.count, $1.code) > ($1.count, $0.code) }
    }

    // MARK: One person

    public enum Line: Equatable, Sendable {
        case messages(received: Int, sent: Int)
        case call(outgoing: Bool, answered: Bool, seconds: Double)
        case voicemail(words: String?)
        case change(String)
    }
    public struct Entry: Identifiable, Equatable, Sendable {
        public let id: String, date: Date, line: Line
        /// Where to look: a kind and the number in its archive. Nil for contact changes.
        public let kind: Kind?, ref: Int64
    }

    public func touches(of person: Person) -> [Touch] {
        guard let i = people.all.firstIndex(where: { $0.id == person.id }) else { return [] }
        return touches.filter { $0.person == Int32(i) }
    }

    /// All kinds together, from the first one with this person until now.
    public func months(of person: Person) -> [Bucket] {
        let mine = touches(of: person)
        guard let first = mine.first, var at = calendar.dateInterval(of: .month, for: first.date)?.start else { return [] }
        let counts = Dictionary(grouping: mine) { calendar.dateInterval(of: .month, for: $0.date)?.start ?? $0.date }.mapValues(\.count)
        var out: [Bucket] = []
        while at <= now, let next = calendar.date(byAdding: .month, value: 1, to: at) { out.append(Bucket(kind: .message, start: at, count: counts[at] ?? 0)); at = next }
        return out
    }

    /// Newest first. A day's messages in one conversation are one line.
    public func timeline(of person: Person) -> [Entry] {
        var out: [Entry] = [], days: [String: (date: Date, received: Int, sent: Int, ref: Int64)] = [:]
        for t in touches(of: person) {
            switch t.kind {
            case .message:
                let key = "\(calendar.startOfDay(for: t.date).timeIntervalSince1970) \(t.ref)"
                var d = days[key] ?? (t.date, 0, 0, t.ref)
                d.date = t.date
                if t.isOutgoing { d.sent += 1 } else { d.received += 1 }
                days[key] = d
            case .call: out.append(Entry(id: "call \(t.ref)", date: t.date, line: .call(outgoing: t.isOutgoing, answered: t.isAnswered, seconds: Double(t.length)), kind: .call, ref: t.ref))
            case .voicemail: out.append(Entry(id: "voicemail \(t.ref)", date: t.date, line: .voicemail(words: words[t.ref]), kind: .voicemail, ref: t.ref))
            }
        }
        for (key, d) in days { out.append(Entry(id: "messages \(key)", date: d.date, line: .messages(received: d.received, sent: d.sent), kind: .message, ref: d.ref)) }
        if let c = person.contact {
            for (n, x) in changes.enumerated() where x.contact == c {
                out.append(Entry(id: "change \(n)", date: Date(timeIntervalSince1970: Double(x.at) / 1000), line: .change(x.text), kind: nil, ref: c))
            }
        }
        return out.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    // MARK: Worth noticing

    public struct Noticed: Identifiable, Equatable, Sendable {
        public enum Reason: Equatable, Sendable {
            /// Used to be in touch often, both ways, and then not for half a year.
            case lostTouch(before: Int)
            /// This month against the usual month.
            case more(now: Int, usual: Double)
            /// A missed call or voicemail that was never answered in any way.
            case unreturned(Kind)
        }
        public let person: Person, reason: Reason, date: Date
        public var id: String { "\(person.id) \(reason)" }
    }

    private static let day = 86_400.0
    /// The rules, in one place, so that the screen can say them.
    public static let often = 20, quietDays = 180.0, unreturnedDays = 30.0

    public func noticed() -> [Noticed] {
        var by: [Int32: [Touch]] = [:]
        for t in touches where t.person >= 0 && !t.isSpam { by[t.person, default: []].append(t) }
        var lost: [Noticed] = [], more: [Noticed] = [], open: [Noticed] = []
        for (i, list) in by {
            let person = people.all[Int(i)], last = list.last!
            if person.isContact, !person.isCompany, !person.isShared, list.count >= Self.often, now.timeIntervalSince(last.date) > Self.quietDays * Self.day,
               list.contains(where: \.isOutgoing), list.contains(where: { !$0.isOutgoing }), Set(list.map { calendar.startOfDay(for: $0.date) }).count >= 5 {
                lost.append(Noticed(person: person, reason: .lostTouch(before: list.count), date: last.date))
            }
            // The usual month is the year before this one. It takes three months of data to call anything usual.
            let month = now.addingTimeInterval(-30 * Self.day), year = now.addingTimeInterval(-395 * Self.day)
            // Each kind by itself: a call log of two months says nothing about calls before that.
            var recent = 0, usual = 0.0
            for (kind, start) in begins {
                let known = min(12, month.timeIntervalSince(max(start, year)) / (30 * Self.day))
                guard known >= 3 else { continue }
                recent += list.count { $0.kind == kind && $0.date >= month }
                usual += Double(list.count { $0.kind == kind && $0.date >= year && $0.date < month }) / known
            }
            if recent >= 10, Double(recent) >= 3 * max(usual, 1) { more.append(Noticed(person: person, reason: .more(now: recent, usual: usual), date: last.date)) }
            if let missed = list.last(where: { $0.isMissed || $0.kind == .voicemail }), now.timeIntervalSince(missed.date) < Self.unreturnedDays * Self.day,
               // Without calls or messages from that time, an answer would not be known.
               [begins[.call], begins[.message]].contains(where: { $0.map { $0 <= missed.date } ?? false }),
               !list.contains(where: { $0.at > missed.at && ($0.isOutgoing || $0.kind == .call && $0.isAnswered) }) {
                open.append(Noticed(person: person, reason: .unreturned(missed.kind), date: missed.date))
            }
        }
        func count(_ n: Noticed) -> Int { if case .lostTouch(let b) = n.reason { b } else if case .more(let now, _) = n.reason { now } else { 0 } }
        return open.sorted { $0.date > $1.date } + more.sorted { count($0) > count($1) } + lost.sorted { count($0) > count($1) }
    }
}
