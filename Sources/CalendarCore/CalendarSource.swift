import Foundation

/// Hands over every event and reminder at one moment. The app uses `AppleCalendar`, tests use made-up ones.
public protocol CalendarSource {
    /// `expected` is what the archive believes is still there. Whatever of it the normal reading does not find has to be looked up one by one.
    /// Throws if nothing could be read, or if it changed halfway.
    func snapshot(expected: [Snapshot.Expected]) throws -> Snapshot
}

public struct Snapshot: Codable, Sendable {
    /// One calendar, or one list in Reminders.
    public struct List: Codable, Equatable, Sendable {
        public var id: String, name: String, account: String
        /// "#1BADF8"
        public var color: String?
        public var kind: ItemContent.Kind
        /// False if this one could not be read this time. Then nothing is known about what is in it.
        public var wasRead: Bool
        public init(id: String, name: String, account: String, color: String? = nil, kind: ItemContent.Kind, wasRead: Bool = true) {
            (self.id, self.name, self.account, self.color, self.kind, self.wasRead) = (id, name, account, color, kind, wasRead)
        }
    }
    public struct Item: Codable, Sendable {
        /// Every name this item goes by, the most lasting one first. A sync can change one of them.
        public var ids: [String]
        /// What to ask for it by.
        public var lookup: String
        public var list: String
        public var content: ItemContent
        public init(ids: [String], lookup: String? = nil, list: String, content: ItemContent) { (self.ids, self.lookup, self.list, self.content) = (ids, lookup ?? ids[0], list, content) }
    }
    public struct Expected: Equatable, Sendable {
        public let ids: [String], lookup: String, list: String, kind: ItemContent.Kind, original: String?
    }

    public var lists: [List], items: [Item]
    /// What was read. Leaving one out means that nothing is known about it.
    public var read: Set<ItemContent.Kind>
    /// What macOS did not allow to be read, though it was wanted.
    public var denied: Set<ItemContent.Kind>
    /// Events outside of this were not looked for. Unix milliseconds.
    public var from: Int64, to: Int64

    public init(lists: [List], items: [Item], read: Set<ItemContent.Kind> = [.event, .reminder], denied: Set<ItemContent.Kind> = [], from: Int64 = .min, to: Int64 = .max) {
        (self.lists, self.items, self.read, self.denied, self.from, self.to) = (lists, items, read, denied, from, to)
    }
}

/// Made-up events and reminders in a file, for trying the app without anyone's real ones.
public struct DemoCalendar: CalendarSource, Codable {
    public var snapshot: Snapshot
    public init(_ snapshot: Snapshot) { self.snapshot = snapshot }
    public init(file: URL) throws { self = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file)) }
    public func snapshot(expected: [Snapshot.Expected]) throws -> Snapshot { snapshot }
}
