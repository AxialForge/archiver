import Foundation

/// Writes events and reminders as an iCalendar file (RFC 5545), which Calendar and nearly every other calendar app can read.
///
/// People who were invited are named in the notes, not as live invitations: a calendar that takes in such a file could otherwise send them mail.
public enum ICS {
    public static func file(_ items: [Archive.Item], name: String? = nil, now: Date = Date()) -> Data {
        var zones: [String: Date] = [:], body: [String] = [], uids = Set<String>(), series: [String: (uid: String, content: ItemContent)] = [:]
        func unique(_ wanted: String) -> String {
            let id = (1...).lazy.map { $0 == 1 ? wanted : "\(wanted)-\($0)" }.first { !uids.contains($0) }!
            uids.insert(id)
            return id
        }
        // Not the original identifier, so that opening the file never replaces an event that is still in Calendar.
        func uid(_ i: Archive.Item) -> String { unique(escape("archiver-\(i.uidBase)")) }
        for i in items where !i.content.isDetached {
            let id = uid(i)
            if i.content.isRepeating { series[i.uidBase] = (id, i.content) }
            body += lines(i.content, uid: id, now: now, &zones)
        }
        for i in items where i.content.isDetached {
            // Without its series, a changed date is an event of its own.
            if let s = series[i.uidBase] { body += lines(i.content, uid: s.uid, series: s.content, now: now, &zones) } else { body += lines(i.content, uid: uid(i), now: now, &zones) }
        }
        var all = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//AxialForge//Archiver//EN", "CALSCALE:GREGORIAN"]
        if let name { all.append("X-WR-CALNAME:\(escape(name))") }
        for (id, first) in zones.sorted(by: { $0.key < $1.key }) { if let z = TimeZone(identifier: id) { all += zone(z, from: first, to: now) } }
        return Data((all + body + ["END:VCALENDAR"]).map(fold).joined(separator: "\r\n").appending("\r\n").utf8)
    }

    // MARK: One item

    private static func lines(_ c: ItemContent, uid: String, series: ItemContent? = nil, now: Date, _ zones: inout [String: Date]) -> [String] {
        let isEvent = c.kind == .event
        var out = [isEvent ? "BEGIN:VEVENT" : "BEGIN:VTODO", "UID:\(uid)", "DTSTAMP:\(stamp(now))", "SUMMARY:\(escape(c.title))"]
        func add(_ name: String, _ text: String?, zone: String?) { if let m = Moment(text) { out.append(time(name, m, zone, &zones)) } }
        if let made = c.created { out.append("CREATED:\(stamp(Date(timeIntervalSince1970: Double(made) / 1000)))") }
        let zone = c[.timeZone]
        if isEvent {
            add("DTSTART", c[.start], zone: zone)
            if let end = Moment(c[.end]) {
                // For whole days the file wants the day after the last one.
                if end.isDay { add("DTEND", Moment.day(end.date(in: Moment.utc).addingTimeInterval(86_400), in: Moment.utc), zone: nil) } else if end.text != c[.start] { add("DTEND", end.text, zone: zone) }
            }
            if let s = series { add("RECURRENCE-ID", c[.original], zone: s[.timeZone]) }
        } else {
            // What repeats needs a first date.
            add("DTSTART", c[.start] ?? (c.isRepeating ? c[.due] : nil), zone: zone)
            add("DUE", c[.due], zone: zone)
            if c.isCompleted {
                out += ["STATUS:COMPLETED", "PERCENT-COMPLETE:100"]
                if let m = Moment(c[.completed]), !m.isDay { out.append("COMPLETED:\(stamp(m.date()))") }
            } else { out.append("STATUS:NEEDS-ACTION") }
            if let p = c[.priority], Int(p) != nil { out.append("PRIORITY:\(p)") }
        }
        if !c.isDetached { for r in (c[.repeats] ?? "").split(separator: "\n") { out.append("RRULE:\(r.filter { !$0.isNewline })") } }
        if let s = c[.status] { out.append("STATUS:\(s == "canceled" ? "CANCELLED" : "TENTATIVE")") }
        if let v = c[.location] { out.append("LOCATION:\(escape(v))") }
        if let v = c[.url], let url = URL(string: v)?.absoluteString { out.append("URL:\(url.filter { !$0.isNewline })") }
        let people = c.people.map { p in "\(p.isOrganizer ? "Organizer" : "Invited"): " + [p.name, p.email].filter { !$0.isEmpty }.joined(separator: ", ") + (p.isOrganizer ? "" : " (\(p.answerName))") }
        let notes = ([c[.notes]].compactMap { $0 } + (people.isEmpty ? [] : [people.joined(separator: "\n")])).joined(separator: "\n\n")
        if !notes.isEmpty { out.append("DESCRIPTION:\(escape(notes))") }
        for a in c.alerts {
            var trigger: String?
            if let m = Moment(a) { trigger = "TRIGGER;VALUE=DATE-TIME:\(stamp(m.date()))" } else if let s = Int(a), c.time != nil { trigger = "TRIGGER\(isEvent ? "" : ";RELATED=END"):\(s < 0 ? "-" : "")PT\(abs(s))S" }
            if let trigger { out += ["BEGIN:VALARM", "ACTION:DISPLAY", "DESCRIPTION:\(escape(c.title))", trigger, "END:VALARM"] }
        }
        return out + [isEvent ? "END:VEVENT" : "END:VTODO"]
    }

    private static func stamp(_ d: Date) -> String { Moment.exact(d).filter { $0 != "-" && $0 != ":" } }

    private static func time(_ name: String, _ m: Moment, _ zone: String?, _ zones: inout [String: Date]) -> String {
        let plain = m.text.filter { $0 != "-" && $0 != ":" }
        if m.isDay { return "\(name);VALUE=DATE:\(plain)" }
        // A repeating event in a zone with summer time has to say so, or it is an hour off for half the year.
        guard m.isExact, let zone, let z = TimeZone(identifier: zone), !["UTC", "GMT"].contains(zone) else { return "\(name):\(plain)" }
        let d = m.date()
        zones[zone] = min(d, zones[zone] ?? d)
        return "\(name);TZID=\(zone):\(Moment.anywhere(d, in: z).filter { $0 != "-" && $0 != ":" })"
    }

    /// Every change of the clock, from the first event until a few years from now.
    private static func zone(_ z: TimeZone, from first: Date, to now: Date) -> [String] {
        var out = ["BEGIN:VTIMEZONE", "TZID:\(z.identifier)"], at = first.addingTimeInterval(-400 * 86_400), before = z.secondsFromGMT(for: at)
        let last = max(now, first).addingTimeInterval(6 * 366 * 86_400)
        func offset(_ s: Int) -> String { String(format: "%@%02d%02d", s < 0 ? "-" : "+", abs(s) / 3600, abs(s) / 60 % 60) }
        func part(_ start: Date, from: Int) {
            let to = z.secondsFromGMT(for: start), kind = z.isDaylightSavingTime(for: start) ? "DAYLIGHT" : "STANDARD"
            // The clock as it was just before the change.
            let wall = Moment.anywhere(start.addingTimeInterval(Double(from)), in: Moment.utc).filter { $0 != "-" && $0 != ":" }
            out += ["BEGIN:\(kind)", "DTSTART:\(wall)", "TZOFFSETFROM:\(offset(from))", "TZOFFSETTO:\(offset(to))", "END:\(kind)"]
        }
        part(at, from: before)
        while let next = z.nextDaylightSavingTimeTransition(after: at), next < last, next > at {
            part(next, from: before)
            (at, before) = (next, z.secondsFromGMT(for: next))
        }
        return out + ["END:VTIMEZONE"]
    }

    // MARK: Text

    static func escape(_ s: String) -> String {
        var out = ""
        for c in s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").unicodeScalars {
            switch c {
            case "\\": out += "\\\\"
            case ",": out += "\\,"
            case ";": out += "\\;"
            case "\n": out += "\\n"
            // Other control characters are not allowed in these files at all.
            default: if c.value >= 32 && c.value != 127 || c == "\t" { out.unicodeScalars.append(c) }
            }
        }
        return out
    }

    /// Lines of at most 75 bytes, never cut inside a character.
    static func fold(_ line: String) -> String {
        guard line.utf8.count > 75 else { return line }
        var out = "", used = 0
        for c in line.unicodeScalars {
            let size = String(c).utf8.count
            if used + size > 75 { out += "\r\n "; used = 1 }
            out.unicodeScalars.append(c)
            used += size
        }
        return out
    }

    /// Fit to be a file name.
    static func safeName(_ s: String) -> String {
        let name = s.map { "/:\\".contains($0) || $0.isNewline || $0.unicodeScalars.contains { $0.value < 32 } ? "-" : $0 }.prefix(60)
        let trimmed = String(name).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return trimmed.isEmpty ? "No title" : trimmed
    }
    public static func fileName(_ c: ItemContent, date: String) -> String { "\(safeName(c.title)) (\(date)).ics" }
}
