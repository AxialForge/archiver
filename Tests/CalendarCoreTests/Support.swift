@testable import CalendarCore
import Foundation

/// A made-up calendar. Tests never ask Apple's framework, which would bring up macOS's question.
final class FakeCalendar: CalendarSource {
    var lists: [Snapshot.List] = [.init(id: "home", name: "Home", account: "iCloud", kind: .event), .init(id: "todo", name: "To Do", account: "iCloud", kind: .reminder)]
    var items: [Snapshot.Item] = []
    var read: Set<ItemContent.Kind> = [.event, .reminder], denied: Set<ItemContent.Kind> = []
    var from = Int64.min, to = Int64.max
    var error: Error?
    /// What the archive asked for last.
    var expected: [Snapshot.Expected] = []

    func snapshot(expected: [Snapshot.Expected]) throws -> Snapshot {
        if let error { throw error }
        self.expected = expected
        return Snapshot(lists: lists, items: items, read: read, denied: denied, from: from, to: to)
    }
    func add(_ id: String, _ c: ItemContent, in list: String? = nil) { items.append(.init(ids: [id], list: list ?? (c.kind == .event ? "home" : "todo"), content: c)) }
    func edit(_ id: String, _ change: (inout ItemContent) -> Void) { change(&items[items.firstIndex { $0.ids[0] == id }!].content) }
    func remove(_ id: String) { items.removeAll { $0.ids[0] == id } }
}

/// An archive in a temporary folder and a clock that moves one hour per check.
final class Lab {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CalendarArchiverTests-" + UUID().uuidString)
    let calendar = FakeCalendar()
    let archive: Archive
    let key: MasterKey
    var clock: Int64 = 1_772_000_000_000
    /// With `n` events and `n` reminders already checked once.
    init(_ n: Int = 0) throws {
        let file = folder.appendingPathComponent("test.key"), home = folder.appendingPathComponent("archive")
        (archive, key) = try Archive.create(at: home) { _ in
            try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            return FileKeyStore(file)
        }
        for i in 0..<n {
            calendar.add("e\(i)", event("Event\(i)", "2026-03-\(String(format: "%02d", i % 28 + 1))T09:00:00Z"))
            calendar.add("r\(i)", reminder("Reminder\(i)"))
        }
        if n > 0 { try check() }
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    @discardableResult func check(crash: Bool = false) throws -> CheckSummary {
        clock += 3_600_000
        let c = Checker(archive: archive, source: calendar), time = clock
        c.now = { time }
        if crash { c.checkpoint = { throw Crash() } }
        return try c.run()
    }
    struct Crash: Error {}

    func item(_ title: String) throws -> Archive.Item? { try archive.items().first { $0.title == title } }
    func timeline(_ title: String) throws -> [Archive.TimelineEntry] { try item(title).flatMap { try archive.detail(of: $0.id) }?.timeline ?? [] }
    func lines(_ title: String) throws -> [String] { try timeline(title).flatMap(\.lines) }
    func count(_ table: String) throws -> Int64 { try archive.db.integer("SELECT COUNT(*) FROM \(table)") }
    func deleted() throws -> [String] { try archive.items().filter { $0.state == .deleted }.map(\.title) }
}

func event(_ title: String, _ start: String = "2026-03-05T19:00:00Z", _ more: [ItemContent.Text: String] = [:]) -> ItemContent {
    ItemContent(.event, texts: more.merging([.title: title, .start: start]) { a, _ in a })
}
func reminder(_ title: String, _ more: [ItemContent.Text: String] = [:]) -> ItemContent { ItemContent(.reminder, texts: more.merging([.title: title]) { a, _ in a }) }
