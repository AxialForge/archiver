import CoreGraphics
import EventKit
import Foundation

/// Reads Calendar and Reminders through Apple's framework. It never saves or removes anything there.
/// Only the app uses it: tests must not, or macOS asks for permission.
public struct AppleCalendar: CalendarSource {
    let wanted: Set<ItemContent.Kind>
    public init(_ wanted: Set<ItemContent.Kind>) { self.wanted = wanted }

    private static func type(_ kind: ItemContent.Kind) -> EKEntityType { kind == .event ? .event : .reminder }
    /// "Add only" is not enough, and does not count.
    public static func isAllowed(_ kind: ItemContent.Kind) -> Bool { EKEventStore.authorizationStatus(for: type(kind)) == .fullAccess }
    public static func isUndecided(_ kind: ItemContent.Kind) -> Bool { EKEventStore.authorizationStatus(for: type(kind)) == .notDetermined }
    /// macOS asks once for each.
    public static func askPermission(_ kind: ItemContent.Kind) async {
        let store = EKEventStore()
        _ = kind == .event ? try? await store.requestFullAccessToEvents() : try? await store.requestFullAccessToReminders()
    }

    /// Calls `changed` whenever something changes, for as long as the returned object lives.
    public static func watch(_ changed: @escaping @Sendable () -> Void) -> AnyObject {
        final class Watch {
            let store = EKEventStore()
            var token: NSObjectProtocol?
            deinit { if let token { NotificationCenter.default.removeObserver(token) } }
        }
        let w = Watch()
        w.token = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: w.store, queue: .main) { _ in changed() }
        return w
    }

    /// Asking for each missing item one by one is slow. With more than this missing, it is a sync problem anyway.
    private static let mostLookups = 500

    public func snapshot(expected: [Snapshot.Expected]) throws -> Snapshot {
        let read = wanted.filter(Self.isAllowed)
        guard !read.isEmpty else { throw ArchiveError.noPermission }
        // A new store each time: an old one can hold on to what it once read.
        let store = EKEventStore(), before = Self.calendars(store, read)
        let now = Date(), years = Calendar(identifier: .gregorian)
        let from = years.date(from: DateComponents(year: 1990, month: 1, day: 1))!, to = years.date(byAdding: .year, value: 5, to: now)!
        var lists = before.map { kind, c in Snapshot.List(id: Self.listID(c, kind), name: c.title, account: c.source?.title ?? "", color: Self.color(c), kind: kind) }
        var items: [Snapshot.Item] = []
        if read.contains(.event) { items += Self.events(store, before.filter { $0.kind == .event }.map(\.calendar), from: from, to: to, years) }
        if read.contains(.reminder) {
            for i in lists.indices where lists[i].kind == .reminder {
                guard let c = before.first(where: { $0.kind == .reminder && Self.listID($0.calendar, .reminder) == lists[i].id }), let found = Self.reminders(store, in: c.calendar) else { lists[i].wasRead = false; continue }
                items += found
            }
        }

        // What was expected and not found may only have moved out of the dates that were read, or been skipped while something synced.
        let listed = Set(lists.map(\.id)), seen = Set(items.flatMap { i in i.ids.map { i.list + "\u{1}" + $0 } })
        let gone = expected.filter { e in read.contains(e.kind) && listed.contains(e.list) && !e.ids.contains { seen.contains(e.list + "\u{1}" + $0) } }
        if gone.count <= Self.mostLookups {
            for e in gone {
                for item in store.calendarItems(withExternalIdentifier: e.lookup) {
                    guard let found = Self.item(item), found.content.kind == e.kind, found.content[.original] == e.original, listed.contains(found.list),
                          !found.ids.contains(where: { seen.contains(found.list + "\u{1}" + $0) }) else { continue }
                    items.append(found)
                }
            }
        }

        // Permission or an account can go away halfway through. Half a reading must never count.
        guard read.allSatisfy(Self.isAllowed) else { throw ArchiveError.noPermission }
        guard Set(Self.calendars(EKEventStore(), read).map { Self.listID($0.calendar, $0.kind) }) == listed else { throw ArchiveError.calendarBusy }
        return Snapshot(lists: lists, items: items, read: read, denied: wanted.subtracting(read), from: Int64(from.timeIntervalSince1970 * 1000), to: Int64(to.timeIntervalSince1970 * 1000))
    }

    /// Without Birthdays: Calendar makes that one from Contacts, and writes the age anew every year.
    private static func calendars(_ store: EKEventStore, _ read: Set<ItemContent.Kind>) -> [(kind: ItemContent.Kind, calendar: EKCalendar)] {
        read.flatMap { kind in store.calendars(for: type(kind)).filter { $0.type != .birthday }.map { (kind, $0) } }
    }
    /// A few old calendars hold both events and reminders. Here they are two.
    private static func listID(_ c: EKCalendar, _ kind: ItemContent.Kind) -> String { (kind == .reminder ? "reminders:" : "") + c.calendarIdentifier }

    private static func color(_ c: EKCalendar) -> String? {
        guard let rgb = c.cgColor?.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components, rgb.count >= 3 else { return nil }
        return "#" + rgb.prefix(3).map { String(format: "%02X", Int((min(max($0, 0), 1) * 255).rounded())) }.joined()
    }

    // MARK: Events

    /// Apple's framework looks at four years at most and silently leaves out the rest, so this goes year by year.
    /// It hands out every date of a repeating event. Only the first one is kept, and those that were changed on their own.
    private static func events(_ store: EKEventStore, _ calendars: [EKCalendar], from: Date, to: Date, _ years: Calendar) -> [Snapshot.Item] {
        guard !calendars.isEmpty else { return [] }
        var series: [String: EKEvent] = [:], single: [String: EKEvent] = [:], start = from
        func earlier(_ a: EKEvent, _ b: EKEvent?) -> Bool { b.map { a.startDate < $0.startDate } ?? true }
        while start < to {
            let end = min(years.date(byAdding: .year, value: 1, to: start)!, to)
            store.enumerateEvents(matching: store.predicateForEvents(withStart: start, end: end, calendars: calendars)) { e, _ in
                guard e.startDate != nil, let calendar = e.calendar?.calendarIdentifier else { return }
                let key = "\(calendar)\u{1}\(names(e)[0])"
                if e.hasRecurrenceRules, !e.isDetached { if earlier(e, series[key]) { series[key] = e } }
                // An event that goes on over New Year comes twice. Two with one name but different times are two.
                else { single["\(key)\u{1}\(e.startDate.timeIntervalSince1970)"] = e }
            }
            start = end
        }
        var out: [Snapshot.Item] = [], used = Set<String>()
        for e in single.values.sorted(by: { $0.startDate < $1.startDate }) {
            guard var item = item(e) else { continue }
            if !used.insert("\(item.list)\u{1}\(item.ids[0])").inserted, let time = item.content[.start] { item.ids = item.ids.map { "\($0)/\(time)" } }
            out.append(item)
        }
        for e in series.values {
            // The first date may itself have been changed or taken out. The series still says when it began.
            let first = e.eventIdentifier.flatMap { store.event(withIdentifier: $0) }
            let isIt = first.map { !$0.isDetached && $0.hasRecurrenceRules && $0.startDate != nil && names($0)[0] == names(e)[0] && $0.startDate <= e.startDate } ?? false
            if let item = item(isIt ? first! : e) { out.append(item) }
        }
        return out
    }

    /// The identifier from the server lasts longest, but there is none before the first sync. The Mac's own one changes when everything syncs anew.
    private static func names(_ i: EKCalendarItem) -> [String] {
        var ids = [i.calendarItemExternalIdentifier, i.calendarItemIdentifier].compactMap { $0 }.filter { !$0.isEmpty }
        if let e = i as? EKEvent, e.isDetached, let original = original(e) {
            // Some calendars add the date themselves.
            ids = ids.map { id in (id.range(of: "/RID=").map { String(id[..<$0.lowerBound]) } ?? id) + "/" + original }
        }
        var seen = Set<String>()
        ids = ids.filter { seen.insert($0).inserted }
        return ids.isEmpty ? ["none"] : ids
    }
    private static func original(_ e: EKEvent) -> String? { e.occurrenceDate.map { moment($0, e) } }

    private static func moment(_ d: Date, _ e: EKEvent) -> String { e.isAllDay ? Moment.day(d) : e.timeZone == nil ? Moment.anywhere(d) : Moment.exact(d) }

    private static func item(_ i: EKCalendarItem) -> Snapshot.Item? {
        guard let calendar = i.calendar, let content = (i as? EKEvent).map(content) ?? (i as? EKReminder).map(content) else { return nil }
        return Snapshot.Item(ids: names(i), lookup: i.calendarItemExternalIdentifier ?? i.calendarItemIdentifier, list: listID(calendar, content.kind), content: content)
    }

    private static func shared(_ i: EKCalendarItem, _ kind: ItemContent.Kind, isAllDay: Bool) -> ItemContent {
        var c = ItemContent(kind, texts: [.title: i.title ?? "", .location: i.location ?? "", .url: i.url?.absoluteString ?? "", .notes: i.notes ?? ""],
                            created: i.creationDate.map { Int64($0.timeIntervalSince1970 * 1000) })
        c.alerts = (i.alarms ?? []).compactMap { a in
            if let place = a.structuredLocation?.title, a.proximity != .none { return (a.proximity == .enter ? "arrive:" : "leave:") + place }
            return a.absoluteDate.map(Moment.exact) ?? "\(Int(a.relativeOffset))"
        }.sorted()
        c[.repeats] = (i.recurrenceRules ?? []).map { rule($0, isAllDay: isAllDay) }.sorted().joined(separator: "\n")
        return c
    }

    private static func content(_ e: EKEvent) -> ItemContent {
        var c = shared(e, .event, isAllDay: e.isAllDay)
        c[.start] = moment(e.startDate, e)
        if let end = e.endDate {
            // A whole day ends a second before midnight, or at midnight. Both mean the day before.
            c[.end] = e.isAllDay ? Moment.day(max(e.startDate, end.addingTimeInterval(-1))) : moment(end, e)
        }
        if !e.isAllDay { c[.timeZone] = e.timeZone?.identifier }
        if e.isDetached { c[.original] = original(e); c[.repeats] = nil }
        c[.status] = e.status == .tentative ? "tentative" : e.status == .canceled ? "canceled" : nil
        c.people = (e.organizer.map { [person($0, isOrganizer: true)] } ?? []) + (e.attendees ?? []).map { person($0, isOrganizer: false) }
        return c
    }

    private static func content(_ r: EKReminder) -> ItemContent {
        func date(_ p: DateComponents?) -> String? {
            guard var p, p.year != nil, p.month != nil, p.day != nil else { return nil }
            let zone = p.timeZone, isDay = p.hour == nil
            p.calendar = nil
            guard let d = Moment.calendar(zone ?? .current).date(from: p) else { return nil }
            return isDay ? Moment.day(d, in: zone ?? .current) : zone == nil ? Moment.anywhere(d) : Moment.exact(d)
        }
        let due = date(r.dueDateComponents)
        var c = shared(r, .reminder, isAllDay: due?.count == 10)
        c[.due] = due
        // Reminders sets the start to the due date by itself. Only another one is worth keeping.
        let start = date(r.startDateComponents)
        if start != due { c[.start] = start }
        if due != nil, r.dueDateComponents?.hour != nil { c[.timeZone] = r.dueDateComponents?.timeZone?.identifier }
        c[.completed] = r.isCompleted ? r.completionDate.map(Moment.exact) ?? "yes" : nil
        c[.priority] = r.priority == 0 ? nil : "\(r.priority)"
        return c
    }

    private static func person(_ p: EKParticipant, isOrganizer: Bool) -> ItemContent.Person {
        let link = p.url.absoluteString, email = link.lowercased().hasPrefix("mailto:") ? String(link.dropFirst(7)).removingPercentEncoding ?? "" : ""
        let answer = switch p.participantStatus { case .accepted: "accepted"; case .declined: "declined"; case .tentative: "tentative"; case .delegated: "delegated"; default: "" }
        return .init(name: p.name == email ? "" : p.name ?? "", email: email, answer: isOrganizer ? "" : answer, isOrganizer: isOrganizer)
    }

    private static func rule(_ r: EKRecurrenceRule, isAllDay: Bool) -> String {
        func numbers(_ n: [NSNumber]?) -> [Int] { (n ?? []).map(\.intValue) }
        let end = r.recurrenceEnd, frequency = switch r.frequency { case .daily: "DAILY"; case .weekly: "WEEKLY"; case .monthly: "MONTHLY"; default: "YEARLY" }
        return Repeats.text(frequency: frequency, interval: r.interval, weekStart: r.firstDayOfTheWeek, days: (r.daysOfTheWeek ?? []).map { ($0.dayOfTheWeek.rawValue, $0.weekNumber) },
                            monthDays: numbers(r.daysOfTheMonth), yearDays: numbers(r.daysOfTheYear), weeks: numbers(r.weeksOfTheYear), months: numbers(r.monthsOfTheYear), positions: numbers(r.setPositions),
                            count: end.flatMap { $0.occurrenceCount > 0 ? $0.occurrenceCount : nil }, until: end?.endDate.map { isAllDay ? Moment.day($0) : Moment.exact($0) })
    }

    // MARK: Reminders

    /// Nil if this list could not be read.
    private static func reminders(_ store: EKEventStore, in list: EKCalendar) -> [Snapshot.Item]? {
        final class Box: @unchecked Sendable { let lock = NSLock(); var items: [Snapshot.Item]? }
        let box = Box(), done = DispatchSemaphore(value: 0)
        let request = store.fetchReminders(matching: store.predicateForReminders(in: [list])) { found in
            let items = found?.compactMap(item)
            box.lock.withLock { box.items = items }
            done.signal()
        }
        // A list that does not answer counts as not read. It must not hold up the check for ever.
        guard done.wait(timeout: .now() + 60) == .success else { store.cancelFetchRequest(request); return nil }
        return box.lock.withLock { box.items }
    }
}
