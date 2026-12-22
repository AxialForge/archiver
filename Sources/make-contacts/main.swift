import AppKit
import ContactsCore
import Foundation

// make-demo <folder>          Makes a made-up address book and an archive with some months of history.
// make-demo <folder> <step>   Changes the address book, to try a check: edit, missing, back, empty, noaccount
typealias Card = CardContent
typealias Entry = CardContent.Entry
let args = CommandLine.arguments
guard args.count > 1 else { print("make-demo <folder> [edit | missing | back | empty | noaccount]"); exit(1) }
let folder = URL(fileURLWithPath: args[1]), file = folder.appendingPathComponent("contacts.json"), full = folder.appendingPathComponent("contacts-full.json")
let mobile = "_$!<Mobile>!$_", work = "_$!<Work>!$_", home = "_$!<Home>!$_"

func save(_ d: DemoContacts, _ url: URL = file) throws { try JSONEncoder().encode(d).write(to: url) }

// make-demo <folder> big      Makes 5,000 contacts with 4,000 changes and says how long everything takes. Use a release build.
if args.count > 2, args[2] == "big" {
    guard !FileManager.default.fileExists(atPath: folder.path) else { print("\(folder.path) already exists"); exit(1) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let made = try Archive.create(at: folder.appendingPathComponent("archive")) { _ in FileKeyStore(folder.appendingPathComponent("demo.key")) }
    var book = DemoContacts(Snapshot(accounts: [.init(id: "icloud", name: "iCloud"), .init(id: "google", name: "Google")], cards: []))
    for n in 0..<5000 {
        let c = Card(texts: [.given: "Given\(n % 700)", .family: "Family\(n)", .organization: n % 3 == 0 ? "Company \(n % 90)" : ""], entries: [
            Entry(.phone, mobile, String(format: "(216) 555-%04d", n)), Entry(.email, home, "person\(n)@example.com"),
            Entry(.address, home, parts: [.street: "\(n) Main Street", .city: "Springfield", .state: "OH", .postalCode: "45501"])])
        book.snapshot.cards.append(.init(id: "i\(n)", account: "icloud", group: "p\(n)", content: c))
        if n % 5 == 0 { book.snapshot.cards.append(.init(id: "g\(n)", account: "google", group: "p\(n)", content: c)) }
    }
    func time<T>(_ what: String, _ body: () throws -> T) rethrows -> T {
        let start = Date(), value = try body()
        print("\(what): \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        return value
    }
    let checker = { (days: Double) in
        let c = Checker(archive: made.archive, source: book)
        c.now = { Int64((Date().timeIntervalSince1970 - days * 86_400) * 1000) }
        try c.run(trigger: "demo")
    }
    try time("first check") { try checker(400) }
    for round in 0..<40 {
        for k in 0..<100 { book.snapshot.cards[(round * 137 + k * 53) % 6000].content.entries[0].value = String(format: "(330) 555-%04d", (round * 100 + k) % 10000) }
        try checker(399 - Double(round))
    }
    try save(book)
    try time("check with nothing new") { try checker(1) }
    let people = try time("list of people") { try made.archive.people() }
    try time("recent changes") { try made.archive.recent() }
    try time("status") { try made.archive.status() }
    try time("one person") { try made.archive.detail(of: people[2500].id) }
    try time("search an old number") { try made.archive.search("216 555-2500") }
    try time("search one letter") { try made.archive.search("a") }
    exit(0)
}
if args.count > 2 {
    var d = try DemoContacts(file: args[2] == "back" ? full : file)
    switch args[2] {
    case "edit":
        let i = d.snapshot.cards.firstIndex { $0.id == "anna" }!
        d.snapshot.cards[i].content.entries[0].value = "(216) 555-0177"
        d.snapshot.cards.removeAll { $0.id == "c5" }
        try save(d, full)
    case "missing": d.snapshot.cards.removeAll { $0.id.hasPrefix("c") && $0.id != "c1" }
    case "empty": d.snapshot.cards = []
    case "noaccount":
        d.snapshot.accounts.removeAll { $0.id == "google" }
        d.snapshot.cards.removeAll { $0.account == "google" }
    case "back": break
    default: print("Unknown step"); exit(1)
    }
    try save(d)
    exit(0)
}

guard !FileManager.default.fileExists(atPath: folder.path) else { print("\(folder.path) already exists"); exit(1) }
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func portrait(_ hue: CGFloat) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 400, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor(hue: hue, saturation: 0.35, brightness: 0.95, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: 400, height: 400).fill()
    NSColor(hue: hue, saturation: 0.7, brightness: 0.5, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: 125, y: 170, width: 150, height: 170)).fill()
    NSBezierPath(ovalIn: NSRect(x: 50, y: -140, width: 300, height: 290)).fill()
    return rep.representation(using: .png, properties: [:])!
}

var book = DemoContacts(Snapshot(accounts: [.init(id: "icloud", name: "iCloud"), .init(id: "google", name: "Google")], cards: []))
func add(_ id: String, _ c: Card, in account: String = "icloud", group: String? = nil) { book.snapshot.cards.append(.init(id: id, account: account, group: group, content: c)) }
func edit(_ id: String, _ body: (inout Card) -> Void) { body(&book.snapshot.cards[book.snapshot.cards.firstIndex { $0.id == id }!].content) }

let first = ["Ava", "Ben", "Clara", "Dev", "Elena", "Finn", "Grace", "Hugo", "Iris", "Jonas", "Kira", "Leo", "Mina", "Noah", "Olga", "Paul", "Quinn", "Rosa", "Sam", "Tara"]
let last = ["Archer", "Bloom", "Castle", "Dune", "Ember", "Field", "Grove", "Harbor"]
for n in 0..<60 {
    let f = first[n % 20], l = last[(n * 3 + n / 20) % 8]
    add("c\(n)", Card(texts: [.given: f, .family: l], entries: [Entry(.phone, mobile, String(format: "(216) 555-01%02d", n)), Entry(.email, home, "\(f).\(l)\(n)@example.com".lowercased())]))
}
add("anna", Card(texts: [.given: "Anna", .family: "Winter", .jobTitle: "Baker", .organization: "Example Bakery", .birthday: "1984-03-05"], entries: [
    Entry(.phone, mobile, "(216) 555-0142"), Entry(.phone, work, "(216) 555-0188"), Entry(.email, home, "anna@example.com"),
    Entry(.address, home, parts: [.street: "12 Orchard Lane", .city: "Springfield", .state: "OH", .postalCode: "45501", .country: "United States"]),
    Entry(.relation, "_$!<Mother>!$_", "Mia Winter")]), group: "anna")
add("anna-g", Card(texts: [.given: "Anna", .family: "Winter"], entries: [Entry(.phone, mobile, "+1 216 555 0142"), Entry(.email, work, "winter@bakery.example")]), in: "google", group: "anna")
add("bakery", Card(isCompany: true, texts: [.organization: "Example Bakery"], entries: [Entry(.phone, "_$!<Main>!$_", "(216) 555-0100"), Entry(.url, "_$!<HomePage>!$_", "https://bakery.example")]))
add("tom", Card(texts: [.given: "Tom", .family: "Frost"], entries: [Entry(.phone, mobile, "(216) 555-0133")]))
book.photos["anna"] = portrait(0.08); book.photos["c2"] = portrait(0.6); book.photos["c7"] = portrait(0.35)

let made = try Archive.create(at: folder.appendingPathComponent("archive")) { _ in FileKeyStore(folder.appendingPathComponent("demo.key")) }
func check(daysAgo: Double) throws {
    let checker = Checker(archive: made.archive, source: book)
    checker.now = { Int64((Date().timeIntervalSince1970 - daysAgo * 86_400) * 1000) }
    try checker.run(trigger: "demo")
}
try check(daysAgo: 120)
for id in ["anna", "anna-g"] { edit(id) { $0.entries[0].value = "(216) 555-0156" } }
try check(daysAgo: 90)
edit("anna") { $0.texts[.family] = "Summers"; $0.texts[.previousFamily] = "Winter" }
edit("anna-g") { $0.texts[.family] = "Summers" }
add("new", Card(texts: [.given: "Vera", .family: "Newcomer"], entries: [Entry(.phone, mobile, "(216) 555-0190")]))
try check(daysAgo: 45)
book.snapshot.cards.removeAll { $0.id == "tom" }
edit("anna") {
    $0.texts[.jobTitle] = "Head baker"
    $0.entries[3] = Entry(.address, home, parts: [.street: "8 Harbor Street\nFloor 3", .city: "Lakeview", .state: "OH", .postalCode: "43331", .country: "United States"])
}
try check(daysAgo: 20)
book.photos["anna"] = portrait(0.9)
book.snapshot.cards.removeAll { $0.id == "c11" }
try check(daysAgo: 3)
try save(book); try save(book, full)
print("Made \(folder.path)")
