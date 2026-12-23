import Foundation

/// What a service number is mostly used for.
public enum ServiceKind: String, CaseIterable, Sendable, Identifiable {
    case codes, money, deliveries, appointments, offers, other
    public var id: Self { self }
}

/// Who a short code or toll-free number says it is, and what for. Worked out from its own texts whenever the lists are
/// read, and not stored. There is no list of numbers in here: they change hands, and several companies can share one.
public struct ServiceSender: Equatable, Sendable {
    public let kind: ServiceKind
    /// What it calls itself, most frequent first. Several if the number is shared. This is a claim, not a proof:
    /// always show the number with it.
    public let names: [String]
    public init(kind: ServiceKind, names: [String]) { (self.kind, self.names) = (kind, names) }

    public var title: String? {
        guard !names.isEmpty else { return nil }
        return names.prefix(2).joined(separator: ", ") + (names.count > 2 ? " +\(names.count - 2)" : "")
    }

    /// `texts` are the latest ones, newest first.
    public static func of(texts: [String], signal: SenderSignal) -> ServiceSender {
        ServiceSender(kind: signal == .security ? .codes : kind(texts), names: names(texts))
    }

    // MARK: What for

    private static func regex(_ p: String, _ o: NSRegularExpression.Options = []) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: o) }
    /// The first that matches counts. Offers come before money, because "$10 off" is not a bill.
    private static let kinds: [(ServiceKind, NSRegularExpression)] = [
        (.offers, regex(#"\d\s?%\s?off\b|\$\s?\d+\s?off\b|\b(sale|coupon|promo(tion)?|discount|clearance|free shipping|shop now|limited time|exclusive offer|flash deal)\b"#, .caseInsensitive)),
        (.deliveries, regex(#"\b(package|parcel|deliver(y|ed|ies|ing)?|shipped|shipment|shipping|tracking|courier|driver)\b|\border\b.{0,30}\b(ready|on its way|arriv\w*|picked up)\b|\bready for pick-?\s?up\b"#, .caseInsensitive)),
        (.appointments, regex(#"\b(appointment|appt|reservation|booking|check-?in|prescription|refill|your visit|scheduled (for|on)|flight|boarding)\b"#, .caseInsensitive)),
        (.money, regex(#"\$\s?\d|\b(bill|payment|balance|transaction|charge[ds]?|deposit(ed)?|statement|invoice|purchase|debit|credit card|transfer|refund|autopay|withdrawal|account ending)\b"#, .caseInsensitive)),
    ]
    private static func matches(_ r: NSRegularExpression, _ t: String) -> Bool { r.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil }

    static func kind(_ texts: [String]) -> ServiceKind {
        var counts: [ServiceKind: Int] = [:]
        for t in texts { if let k = SenderSignal.isCode(t) ? .codes : kinds.first(where: { matches($0.1, t) })?.0 { counts[k, default: 0] += 1 } }
        // The earlier one in the list wins a tie, so the result does not jump about.
        return ServiceKind.allCases.filter { counts[$0] != nil }.max { (counts[$0]!, -ServiceKind.allCases.firstIndex(of: $0)!) < (counts[$1]!, -ServiceKind.allCases.firstIndex(of: $1)!) } ?? .other
    }

    // MARK: Who

    private static let word = #"[A-Z0-9](?:[\p{L}\p{N}&'’+]|\.(?=[\p{L}\p{N}]))*(?:-[\p{L}\p{N}]+)*"#
    private static var name: String { "(\(word)(?:\\s(?:\(word)|&|of|and|the)){0,3})" }
    /// Tried in this order. The first that gives a name counts, once for each text.
    private static let claims: [NSRegularExpression] = [
        regex(#"^\s*[\[<(]\s*"# + name + #"\s*[\]>)]"#),                                                               // [Example] Your code…
        regex(#"(?i:\byour)\s+"# + name + #"\s+(?i:(?:[\w-]+\s){0,3}(?:code|passcode|password|otp|pin)\b)"#),          // Your Example verification code
        regex(#"^\s*(?:(?i:from)\s+)?"# + name + #"\s+(?i:alerts?|notification|reminder|msg|message)\b"#),             // Example Alert: …
        regex(#"^\s*(?:(?i:from)\s+)?"# + name + #"\s?(?::|\s[-–—])\s"#),                                              // Example: …
        regex(#"(?i:\byour)\s+"# + name + #"\s+(?i:account|order|bill|statement|package|appointment|card|reservation|ride|prescription|payment|delivery|membership)\b"#),
        regex(#"(?i:\b(?:code (?:for|from)|sign(?:ing)?[ -]?in to|log(?:ging)?[ -]?in to|welcome to|thanks for (?:choosing|shopping at|joining)|account (?:with|at)|order from|package from|message from|alerts? from|this is))\s+(?i:your\s+|the\s+)?"# + name),
    ]
    private static let google = regex(#"\bG-\d{6}\b"#)
    /// Words that start a sentence or name a thing, not a company.
    private static let plain = Set("""
        a account action activity alert alerts an and appointment appt attention bank bill card code confirmation customer delivery final free fyi go hey hi hello dear help hurry
        id important info important in is it last login log message msg new notice notification now of offer on one-time one time order otp package passcode password payment pin please
        reminder reply sale security sent service sign-in signin sign statement stop text thank thanks the this today to tomorrow unusual update urgent us verification verify
        warning we welcome you your 2fa sms msgs mr mrs ms dr
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    private static let greetings: Set = ["hi", "hello", "hey", "dear", "mr", "mrs", "ms", "dr", "thanks", "thank", "good"]

    private static func clean(_ raw: String) -> String? {
        var words = raw.split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,'’&+-")) }.filter { !$0.isEmpty }
        // "Hi Maya:" is about the reader.
        guard let first = words.first, !greetings.contains(first.lowercased()) else { return nil }
        while let w = words.first, plain.contains(w.lowercased()) { words.removeFirst() }
        // "Bank" may end a name, but nothing else in the list may.
        while let w = words.last, plain.contains(w.lowercased()), w.lowercased() != "bank" { words.removeLast() }
        let name = words.joined(separator: " ")
        return (2...32).contains(name.count) && name.contains(where: \.isLetter) ? name : nil
    }

    static func name(in text: String) -> String? {
        for r in claims {
            guard let m = r.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(m.range(at: 1), in: text), let found = clean(String(text[range])) else { continue }
            return found
        }
        return matches(google, text) ? "Google" : nil
    }

    static func names(_ texts: [String]) -> [String] {
        struct Vote { var count = 0, first: Int, spellings: [String: Int] = [:] }
        var votes: [String: Vote] = [:], named = 0
        for (n, t) in texts.enumerated() {
            guard let found = name(in: t) else { continue }
            named += 1
            let key = found.lowercased().filter { $0.isLetter || $0.isNumber }
            var v = votes[key] ?? Vote(first: n)
            v.count += 1
            v.spellings[found, default: 0] += 1
            votes[key] = v
        }
        // Said once among many is more likely a slip of these rules than a company.
        return votes.values.filter { $0.count * 5 >= named }.sorted { ($0.count, -$0.first) > ($1.count, -$1.first) }
            .map { v in v.spellings.max { ($0.value, $1.key) < ($1.value, $0.key) }!.key }
    }
}
