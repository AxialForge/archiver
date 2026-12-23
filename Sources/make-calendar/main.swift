import CalendarCore
import Foundation

// make-calendar <folder>          Makes a made-up calendar and an archive with some months of history.
// make-calendar <folder> <step>   Changes the calendar, to try a check: edit, missing, back, empty, noaccount, denied
typealias Content = ItemContent
let args = CommandLine.arguments
guard args.count > 1 else { print("make-calendar <folder> [edit | missing | back | empty | noaccount | denied]"); exit(1) }
let folder = URL(fileURLWithPath: args[1]), file = folder.appendingPathComponent("calendar.json"), full = folder.appendingPathComponent("calendar-full.json")

func save(_ d: DemoCalendar, _ url: URL = file) throws { try JSONEncoder().encode(d).write(to: url) }

if args.count > 2 {
    var d = try DemoCalendar(file: args[2] == "back" ? full : file)
    switch args[2] {
    case "edit":
        d.snapshot.items[d.snapshot.items.firstIndex { $0.ids[0] == "dentist" }!].content[.location] = "14 Harbor Street"
        d.snapshot.items.removeAll { $0.ids[0] == "past3" }
    case "missing": d.snapshot.items.removeAll { $0.ids[0].hasPrefix("past") }
    case "empty": d.snapshot.items = []
    case "noaccount":
        d.snapshot.lists.removeAll { $0.id == "work" }
        d.snapshot.items.removeAll { $0.list == "work" }
    case "denied": d.snapshot.denied = [.reminder]
    case "back": break
    default: print("Unknown step"); exit(1)
    }
    try save(d)
    exit(0)
}

guard !FileManager.default.fileExists(atPath: folder.path) else { print("\(folder.path) already exists"); exit(1) }
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

let day = 86_400.0, zone = TimeZone.current, today = Calendar.current.startOfDay(for: Date())
func at(_ days: Double, _ hour: Double) -> String { Moment.exact(Calendar.current.date(byAdding: .day, value: Int(days), to: today)!.addingTimeInterval(hour * 3600)) }
func date(_ days: Int) -> String { Moment.day(Calendar.current.date(byAdding: .day, value: days, to: today)!) }

var book = DemoCalendar(Snapshot(lists: [
    .init(id: "home", name: "Home", account: "iCloud", color: "#1BADF8", kind: .event), .init(id: "work", name: "Bakery", account: "Work", color: "#FF9500", kind: .event),
    .init(id: "todo", name: "Reminders", account: "iCloud", color: "#34C759", kind: .reminder), .init(id: "shop", name: "Shopping", account: "iCloud", color: "#AF52DE", kind: .reminder),
], items: []))
func add(_ id: String, in list: String, _ c: Content) {
    var c = c
    c.created = Int64((Date().timeIntervalSince1970 - 200 * day) * 1000) + Int64(book.snapshot.items.count) * 60_000
    book.snapshot.items.append(.init(ids: [id], list: list, content: c))
}
func event(_ title: String, _ start: String, _ end: String, _ more: [Content.Text: String] = [:], people: [Content.Person] = [], alerts: [String] = []) -> Content {
    Content(.event, texts: more.merging([.title: title, .start: start, .end: end, .timeZone: start.count > 10 ? zone.identifier : ""]) { a, _ in a }, people: people, alerts: alerts)
}
func edit(_ id: String, _ body: (inout Content) -> Void) { body(&book.snapshot.items[book.snapshot.items.firstIndex { $0.ids[0] == id }!].content) }

for (n, title) in ["Lunch with Ben", "Haircut", "Parents' evening", "Car service", "Dinner at Maya's", "Book club", "Swimming", "Concert", "Coffee with Leo", "Museum", "Bike repair", "Garden day"].enumerated() {
    add("past\(n)", in: "home", event(title, at(Double(-8 * n - 5), 12 + Double(n % 6)), at(Double(-8 * n - 5), 13 + Double(n % 6)), n % 3 == 0 ? [.location: "\(n + 1) Orchard Lane, Springfield"] : [:]))
}
add("dentist", in: "home", event("Dentist", at(12, 9), at(12, 9.5), [.location: "8 Harbor Street, Lakeview", .notes: "Call (216) 555-0142 if late."], alerts: ["-3600"]))
add("trip", in: "home", event("Weekend at the lake", date(20), date(22), [.notes: "Bring the blue umbrella."]))
let anna = Content.Person(name: "Anna Winter", email: "anna@example.com", isOrganizer: true)
add("team", in: "work", event("Team meeting", at(-118, 10), at(-118, 10.5), [.repeats: "FREQ=WEEKLY;BYDAY=MO", .location: "Room 4", .url: "https://meet.example.com/bakery"], people: [
    anna, .init(name: "Ben Archer", email: "ben@example.com", answer: "accepted"), .init(name: "Maya Torres", email: "maya@example.com")], alerts: ["-900"]))
add("tasting", in: "work", event("Cake tasting", at(6, 15), at(6, 16), [.status: "tentative"], people: [anna, .init(name: "Tom Frost", email: "tom@example.com")]))
add("inventory", in: "work", event("Count the flour", at(3, 8), at(3, 9)))
add("mom", in: "home", event("Mia's birthday", date(-60), date(-60), [.repeats: "FREQ=YEARLY"]))

add("milk", in: "shop", Content(.reminder, texts: [.title: "Milk"]))
add("bread", in: "shop", Content(.reminder, texts: [.title: "Rye flour, 2 bags"]))
add("tax", in: "todo", Content(.reminder, texts: [.title: "Send tax papers", .due: date(15), .priority: "1"], alerts: ["-86400"]))
add("plants", in: "todo", Content(.reminder, texts: [.title: "Water the plants", .due: at(1, 18), .timeZone: zone.identifier, .repeats: "FREQ=DAILY;INTERVAL=3"]))
add("call", in: "todo", Content(.reminder, texts: [.title: "Call the plumber", .due: date(-40), .notes: "(216) 555-0133"]))

let made = try Archive.create(at: folder.appendingPathComponent("archive")) { _ in FileKeyStore(folder.appendingPathComponent("demo.key")) }
func check(daysAgo: Double) throws {
    let checker = Checker(archive: made.archive, source: book)
    checker.now = { Int64((Date().timeIntervalSince1970 - daysAgo * day) * 1000) }
    try checker.run(trigger: "demo")
}
try check(daysAgo: 110)
edit("team") { $0[.location] = "Room 7"; $0.people[2].answer = "accepted" }
edit("milk") { $0[.completed] = at(-80, 17) }
try check(daysAgo: 80)
edit("dentist") { ($0[.start], $0[.end]) = (at(12, 14), at(12, 14.5)) }
// One Monday of the team meeting moved to the afternoon.
let monday = (0..<7).map { Double($0) - 30 }.first { Calendar.current.component(.weekday, from: today.addingTimeInterval($0 * day + 43_200)) == 2 }!
add("team/\(at(monday, 10))", in: "work", event("Team meeting", at(monday, 15), at(monday, 16), [.original: at(monday, 10), .location: "Room 7"], people: [anna]))
edit("call") { $0[.completed] = at(-41, 11) }
try check(daysAgo: 40)
book.snapshot.items.removeAll { $0.ids[0] == "tasting" }
edit("trip") { $0[.end] = date(23); $0[.notes] = "Bring the blue umbrella and the maps." }
try check(daysAgo: 18)
add("party", in: "home", event("Party at Leo's", at(9, 19), at(9, 23), [.location: "3 Meadow Road, Springfield"]))
book.snapshot.items.removeAll { $0.ids[0] == "bread" }
add("eggs", in: "shop", Content(.reminder, texts: [.title: "Eggs"]))
try check(daysAgo: 3)
try save(book); try save(book, full)
print("Made \(folder.path)")
