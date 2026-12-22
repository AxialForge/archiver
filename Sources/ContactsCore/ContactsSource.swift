import Foundation

/// Hands over everything in Contacts at one moment. The app uses `AppleContacts`, tests use made-up cards.
public protocol ContactsSource {
    /// Throws unless the reading is complete. `photo` stores a photo and returns its SHA-256.
    func snapshot(photo: (Data) throws -> String) throws -> Snapshot
}

public struct Snapshot: Codable, Sendable {
    /// One place contacts are kept, such as iCloud, Google or this Mac.
    public struct Account: Codable, Equatable, Sendable {
        public var id: String, name: String
        public init(id: String, name: String) { (self.id, self.name) = (id, name) }
    }
    /// One card in one account. A person in two accounts has two cards.
    public struct Card: Codable, Sendable {
        public var id: String, account: String?
        /// Cards that Contacts shows as one person share this.
        public var group: String
        /// With `photo` or `photoNotLoaded` set.
        public var content: CardContent
        public init(id: String, account: String?, group: String? = nil, content: CardContent) {
            (self.id, self.account, self.group, self.content) = (id, account, group ?? id, content)
        }
    }
    public var accounts: [Account], cards: [Card]
    public init(accounts: [Account], cards: [Card]) { (self.accounts, self.cards) = (accounts, cards) }
}

/// Made-up contacts in a file, for trying the app without anyone's real ones.
public struct DemoContacts: ContactsSource, Codable {
    public var snapshot: Snapshot
    /// Photos by card.
    public var photos: [String: Data]
    public init(_ snapshot: Snapshot, photos: [String: Data] = [:]) { (self.snapshot, self.photos) = (snapshot, photos) }
    public init(file: URL) throws { self = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file)) }

    public func snapshot(photo: (Data) throws -> String) throws -> Snapshot {
        var out = snapshot
        for i in out.cards.indices { if let p = photos[out.cards[i].id] { out.cards[i].content.photo = try photo(p) } }
        return out
    }
}
