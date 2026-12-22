import Foundation

/// Writes a card as a vCard 3.0 file, which Contacts and nearly every other address book can read.
public enum VCard {
    public static func file(_ c: CardContent, photo: Data? = nil) -> Data {
        var lines = ["BEGIN:VCARD", "VERSION:3.0", "PRODID:-//AxialForge//Archiver//EN"], item = 0
        func esc(_ s: String?) -> String {
            (s ?? "").replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\n", with: "\\n")
                .replacingOccurrences(of: ",", with: "\\,").replacingOccurrences(of: ";", with: "\\;")
        }
        func add(_ name: String, _ t: CardContent.Text) { if let v = c[t] { lines.append("\(name):\(esc(v))") } }
        func labeled(_ body: String, _ label: String, extra: String? = nil) {
            item += 1
            lines.append("item\(item).\(body)")
            if !label.isEmpty { lines.append("item\(item).X-ABLabel:\(esc(label))") }
            if let extra { lines.append("item\(item).\(extra)") }
        }
        /// Inside a parameter, where a quote or line break would end it early.
        func param(_ s: String) -> String { "\"" + s.filter { $0 != "\"" && !$0.isNewline } + "\"" }

        lines.append("N:" + [CardContent.Text.family, .given, .middle, .prefix, .suffix].map { esc(c[$0]) }.joined(separator: ";"))
        lines.append("FN:\(esc(c.displayName))")
        add("NICKNAME", .nickname)
        add("X-MAIDENNAME", .previousFamily)
        add("X-PHONETIC-FIRST-NAME", .phoneticGiven)
        add("X-PHONETIC-MIDDLE-NAME", .phoneticMiddle)
        add("X-PHONETIC-LAST-NAME", .phoneticFamily)
        if c[.organization] != nil || c[.department] != nil { lines.append("ORG:\(esc(c[.organization]));\(esc(c[.department]))") }
        add("X-PHONETIC-ORG", .phoneticOrganization)
        add("TITLE", .jobTitle)
        if c.isCompany { lines.append("X-ABShowAs:COMPANY") }
        /// Apple writes a birthday without a year as 1604 with a mark.
        func date(_ s: String) -> (String, String)? {
            guard s.hasPrefix("--") || s.count == 10 else { return nil }
            return s.hasPrefix("--") ? (";X-APPLE-OMIT-YEAR=1604", "1604-" + s.dropFirst(2)) : ("", s)
        }
        if let (mark, day) = c[.birthday].flatMap(date) { lines.append("BDAY\(mark);VALUE=date:\(day)") }
        if let other = c[.otherBirthday] { lines.append("X-CONTACTS-ARCHIVER-BIRTHDAY:\(esc(other))") }

        for e in c.entries {
            switch e.kind {
            case .phone: labeled("TEL:\(esc(e.value))", e.label)
            case .email: labeled("EMAIL;type=INTERNET:\(esc(e.value))", e.label)
            case .url: labeled("URL:\(esc(e.value))", e.label)
            case .relation: labeled("X-ABRELATEDNAMES:\(esc(e.value))", e.label)
            case .date: if let (mark, day) = date(e.value) { labeled("X-ABDATE\(mark);VALUE=date:\(day)", e.label) }
            case .address:
                let p = e.parts, street = [p[.street], p[.subLocality]].compactMap { $0 }.joined(separator: "\n")
                labeled("ADR:;;" + [street, p[.city], p[.state], p[.postalCode], p[.country]].map(esc).joined(separator: ";"), e.label, extra: p[.isoCountry].map { "X-ABADR:\(esc($0))" })
            case .social:
                let p = e.parts
                labeled("X-SOCIALPROFILE;type=\(param((p[.service] ?? "other").lowercased()))" + (p[.user].map { ";x-user=\(param($0))" } ?? "") + ":\(esc(p[.link] ?? p[.user].map { "x-apple:\($0)" }))", e.label)
            case .chat: labeled("IMPP;X-SERVICE-TYPE=\(param(e.parts[.service] ?? "Other")):\(esc("x-apple:" + (e.parts[.user] ?? "")))", e.label)
            }
        }
        if let photo { lines.append("PHOTO;ENCODING=b;TYPE=\(type(of: photo)):\(photo.base64EncodedString())") }
        lines.append("END:VCARD")
        return Data(lines.map(fold).joined(separator: "\r\n").appending("\r\n").utf8)
    }

    private static func type(of photo: Data) -> String {
        photo.starts(with: [0x89, 0x50]) ? "PNG" : photo.starts(with: [0x47, 0x49]) ? "GIF" : photo.dropFirst(4).starts(with: Data("ftyp".utf8)) ? "HEIC" : "JPEG"
    }

    /// Lines of at most 75 bytes, never cut inside a character.
    private static func fold(_ line: String) -> String {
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

    /// The name, fit to be a file name.
    static func safeName(_ c: CardContent) -> String {
        let name = c.displayName.map { "/:\\".contains($0) || $0.isNewline || $0.unicodeScalars.contains { $0.value < 32 } ? "-" : $0 }.prefix(60)
        let trimmed = String(name).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return trimmed.isEmpty ? "No name" : trimmed
    }

    public static func fileName(_ c: CardContent, date: String) -> String { "\(safeName(c)) (\(date)).vcf" }
}
