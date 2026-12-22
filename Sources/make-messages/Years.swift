import Foundation
import MessagesCore
import MessagesTestSupport

/// Two years of made-up contact, always the same. The numbers are those of `make-contacts`.
func addYears(at folder: URL) throws {
    let f = try Fixture(adding: folder), day = 86_400.0, now = Date()
    var seed: UInt64 = 42
    func roll(_ n: Int) -> Int { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Int(seed >> 33) % n }
    var chats: [String: String] = [:], n = 0
    func text(_ who: String, _ at: Date, out: Bool) throws {
        if chats[who] == nil { chats[who] = try f.chat(who) }
        n += 1
        f.jump(to: at)
        try f.message("Y\(n)", in: chats[who]!, from: out ? nil : who, text: ["See you there", "On my way", "Sounds good", "Call you later?", "Thanks!"][roll(5)])
    }
    func call(_ who: String, _ at: Date, _ seconds: Double, out: Bool = false) throws { n += 1; f.jump(to: at); try f.call("Y\(n)", who, type: 1, seconds: seconds, outgoing: out) }
    /// `perWeek` conversations of a few messages, mostly in the evening.
    func friend(_ who: String, from: Double, to: Double, perWeek: Double, calls: Bool = true) throws {
        for d in stride(from: from, to: to, by: -1) where Double(roll(700)) < perWeek * 100 {
            let start = Calendar.current.startOfDay(for: now.addingTimeInterval(-d * day)).addingTimeInterval(Double([8, 12, 17, 18, 19, 20, 20, 21][roll(8)] * 3600 + roll(3000)))
            for i in 0..<(2 + roll(7)) { try text(who, start.addingTimeInterval(Double(i * 90)), out: roll(2) == 0) }
            // Apple's call log does not go back as far as the messages.
            if calls, d < 300, roll(3) == 0 { try call(who, start.addingTimeInterval(1800), roll(5) == 0 ? 0 : Double(60 + roll(1500)), out: roll(2) == 0) }
        }
    }
    try f.db.execute("BEGIN")
    try friend("+12165550120", from: 760, to: 110, perWeek: 3)
    try friend("anna@example.com", from: 300, to: 1, perWeek: 3, calls: false)
    try friend("+12165550156", from: 110, to: 1, perWeek: 1)        // on the cards of two people
    try friend("+12165550101", from: 700, to: 1, perWeek: 2)
    try friend("+12165550102", from: 740, to: 260, perWeek: 2.5)    // lost touch
    try friend("+12165550103", from: 600, to: 40, perWeek: 0.2, calls: false)
    try friend("+12165550103", from: 25, to: 1, perWeek: 6)         // suddenly more
    try friend("dev.dune3@example.com", from: 500, to: 5, perWeek: 0.8, calls: false)
    try friend("+12165550105", from: 400, to: 2, perWeek: 1)
    try call("+12165550109", now.addingTimeInterval(-3 * day), 0)   // never returned
    for i in 0..<40 {
        try call("+1\(["216", "216", "312", "470"][roll(4)])555\(String(format: "%04d", 700 + i))", now.addingTimeInterval(-Double(roll(290)) * day), 0)
        try f.set("ZJUNKCONFIDENCE", .int(2), onCall: "Y\(n)")
    }
    try f.db.execute("COMMIT")
    print("\(n) more messages and calls over two years")
}
