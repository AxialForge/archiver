import Foundation

/// What is on one contact card. Values are kept as Contacts gave them. Comparing is in
/// `CardComparison.swift`, which ignores order and formatting.
public struct CardContent: Codable, Equatable, Sendable {
    public enum Text: String, Codable, CodingKeyRepresentable, CaseIterable, Sendable {
        case prefix, given, middle, family, previousFamily, suffix, nickname
        case phoneticGiven, phoneticMiddle, phoneticFamily
        case organization, phoneticOrganization, department, jobTitle
        /// "1980-03-05", or "--03-05" without a year.
        case birthday
        /// A birthday in another calendar, such as "chinese 37-05-12".
        case otherBirthday

        public var name: String {
            switch self {
            case .prefix: "Title before the name"
            case .given: "First name"
            case .middle: "Middle name"
            case .family: "Last name"
            case .previousFamily: "Previous last name"
            case .suffix: "Suffix"
            case .nickname: "Nickname"
            case .phoneticGiven: "Phonetic first name"
            case .phoneticMiddle: "Phonetic middle name"
            case .phoneticFamily: "Phonetic last name"
            case .organization: "Company"
            case .phoneticOrganization: "Phonetic company name"
            case .department: "Department"
            case .jobTitle: "Job title"
            case .birthday: "Birthday"
            case .otherBirthday: "Birthday (other calendar)"
            }
        }
    }

    public struct Entry: Codable, Equatable, Hashable, Sendable {
        public enum Kind: String, Codable, CaseIterable, Sendable { case phone, email, address, url, date, relation, social, chat }
        /// Parts of an address, social profile or chat name.
        public enum Part: String, Codable, CodingKeyRepresentable, CaseIterable, Sendable {
            case street, subLocality, city, subAdministrativeArea, state, postalCode, country, isoCountry
            case service, user, link, userID
        }
        public var kind: Kind
        /// As Contacts stores it, for example "_$!<Mobile>!$_".
        public var label: String
        /// For kinds without parts.
        public var value: String
        public var parts: [Part: String]

        public init(_ kind: Kind, _ label: String = "", _ value: String = "", parts: [Part: String] = [:]) {
            (self.kind, self.label, self.value, self.parts) = (kind, label, value, parts.filter { !$0.value.isEmpty })
        }

        public var labelName: String { CardText.label(label) }

        /// One line to read or copy. An address has several lines.
        public var display: String {
            switch kind {
            case .phone, .email, .url, .relation: return CardText.tidy(value)
            case .date: return CardText.date(value)
            case .address:
                let city = [parts[.city], [parts[.state], parts[.postalCode]].compactMap { $0 }.joined(separator: " ")].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
                return [parts[.street], parts[.subLocality], city, parts[.subAdministrativeArea], parts[.country]].compactMap { $0 }.map(CardText.tidy).filter { !$0.isEmpty }.joined(separator: "\n")
            case .social, .chat: return CardText.tidy(parts[.user] ?? parts[.link] ?? parts[.userID] ?? "")
            }
        }

        /// "Mobile number", "Work email".
        public var title: String {
            let l = labelName
            func with(_ noun: String, alone: String? = nil) -> String { CardText.capitalized(l.isEmpty ? alone ?? noun : "\(l) \(noun)") }
            switch kind {
            case .phone: return with("number", alone: "phone number")
            case .email: return with("email")
            case .address: return with("address")
            case .url: return l == "home page" ? "Home page" : with("website")
            case .date: return l == "anniversary" ? "Anniversary" : with("date")
            case .relation: return l.isEmpty ? "Related name" : CardText.capitalized(l)
            case .social: return "\(parts[.service] ?? "Social") profile"
            case .chat: return "\(parts[.service] ?? "Chat") name"
            }
        }
    }

    public var isCompany = false
    public var texts: [Text: String] = [:]
    public var entries: [Entry] = []
    /// SHA-256 of the photo.
    public var photo: String?
    /// Contacts said there is a photo but did not hand it over, usually because it was still syncing.
    public var photoNotLoaded: Bool?

    public init(isCompany: Bool = false, texts: [Text: String] = [:], entries: [Entry] = [], photo: String? = nil) {
        (self.isCompany, self.texts, self.entries, self.photo) = (isCompany, texts.filter { !$0.value.isEmpty }, entries, photo)
    }

    public subscript(_ t: Text) -> String? { texts[t] }

    public var displayName: String {
        let person = [texts[.prefix], texts[.given], texts[.middle], texts[.family], texts[.suffix]].compactMap { $0.map(CardText.tidy) }.filter { !$0.isEmpty }.joined(separator: " ")
        let company = texts[.organization].map(CardText.tidy) ?? ""
        for name in (isCompany ? [company, person] : [person, company]) + [texts[.nickname] ?? "", entries.first { $0.kind == .email }?.display ?? "", entries.first { $0.kind == .phone }?.display ?? ""] where !name.isEmpty { return name }
        return "No name"
    }

    /// Last name first, for sorting like Contacts does.
    public var sortName: String {
        let person = [texts[.family], texts[.given], texts[.middle]].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        return isCompany || person.isEmpty ? displayName : person
    }

    /// Text fields that have something to show besides the name.
    public func display(_ t: Text) -> String? {
        guard let v = texts[t], !v.isEmpty else { return nil }
        return t == .birthday ? CardText.date(v) : CardText.tidy(v)
    }
}

public enum CardText {
    /// Invisible marks for text direction, often pasted along with phone numbers, and zero-width spaces.
    private static let invisible = Set("\u{200B}\u{200E}\u{200F}\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}\u{FEFF}".unicodeScalars)

    static func tidy(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for c in s.unicodeScalars where !invisible.contains(c) { out.append(c) }
        return String(out).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// One composed form, no invisible marks, single spaces.
    static func clean(_ s: String) -> String {
        tidy(s).split(whereSeparator: \.isWhitespace).joined(separator: " ").precomposedStringWithCanonicalMapping
    }

    static func capitalized(_ s: String) -> String { s.hasPrefix("iPhone") ? s : s.prefix(1).uppercased() + s.dropFirst() }

    /// "_$!<Mobile>!$_" is "mobile". A label the user made up stays as it is.
    static func label(_ raw: String) -> String {
        guard raw.hasPrefix("_$!<"), raw.hasSuffix(">!$_") else { return clean(raw) }
        let name = String(raw.dropFirst(4).dropLast(4))
        switch name {
        case "HomeFAX": return "home fax"
        case "WorkFAX": return "work fax"
        case "OtherFAX": return "other fax"
        case "HomePage": return "home page"
        default: return name.lowercased()
        }
    }

    /// Two ways of writing one number give the same key. The country code 1 is optional, as people in the US and Canada write it.
    public static func phoneKey(_ s: String) -> String {
        var t = tidy(s).lowercased()
        for word in ["extension", "ext.", "ext", ";", ","] { t = t.replacingOccurrences(of: word, with: "x") }
        t = String(String.UnicodeScalarView(t.unicodeScalars.filter {
            !CharacterSet.whitespacesAndNewlines.contains($0) && $0.properties.generalCategory != .dashPunctuation && !"()./\u{2011}".unicodeScalars.contains($0)
        }))
        let main = t.prefix { $0 != "x" }, rest = t.dropFirst(main.count)
        for start in ["+1", "1"] where main.hasPrefix(start) && main.count == start.count + 10 && main.dropFirst(start.count).allSatisfy(\.isNumber) {
            return String(main.dropFirst(start.count) + rest)
        }
        return t
    }

    /// Some services store "no year" as the year 1604.
    static func dateKey(_ s: String) -> String { s.hasPrefix("1604-") ? "--" + s.dropFirst(5) : s }

    public static func date(_ s: String) -> String {
        let key = dateKey(s), parts = key.replacingOccurrences(of: "--", with: "0-").split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]) else { return s }
        let month = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][parts[1] - 1]
        return parts[0] == 0 ? "\(month) \(parts[2])" : "\(month) \(parts[2]), \(parts[0])"
    }
}
