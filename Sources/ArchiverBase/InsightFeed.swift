import CryptoKit
import Foundation

/// What an archive tells Insights: who, when and which way. Never the text of a message. It is made for
/// one look and kept in memory only.
public struct InsightFeed: Sendable {
    /// Someone on a contact card.
    public struct Contact: Equatable, Sendable {
        public let id: Int64, name: String, isCompany: Bool
        /// Numbers and emails on the card now, and ones that were on it before.
        public let current: [String], earlier: [String]
        public init(id: Int64, name: String, isCompany: Bool, current: [String], earlier: [String]) {
            (self.id, self.name, self.isCompany, self.current, self.earlier) = (id, name, isCompany, current, earlier)
        }
    }
    public enum Kind: Int, CaseIterable, Sendable { case message, call, voicemail }
    /// One message, call or voicemail.
    public struct Touch: Equatable, Sendable {
        public let kind: Kind, isOutgoing: Bool, isAnswered: Bool, isGroup: Bool
        /// This one is spam, whatever its sender is otherwise.
        public let isSpam: Bool
        /// Where its address is in `addresses`. -1: no caller ID.
        public let who: Int32
        /// Unix milliseconds.
        public let at: Int64
        /// Seconds.
        public let length: Float
        /// Finds it again in its archive: a conversation, a call or a voicemail.
        public let ref: Int64
        public init(kind: Kind, isOutgoing: Bool, isAnswered: Bool = true, isGroup: Bool = false, isSpam: Bool = false, who: Int32, at: Int64, length: Float = 0, ref: Int64) {
            (self.kind, self.isOutgoing, self.isAnswered, self.isGroup, self.isSpam, self.who, self.at, self.length, self.ref) = (kind, isOutgoing, isAnswered, isGroup, isSpam, who, at, length, ref)
        }
    }
    public struct MacName: Equatable, Sendable {
        /// `card` tells two people with one name apart. `owners` has more than one name if several cards have the address.
        public let name: String, card: String, isCompany: Bool, owners: Set<String>
        public init(name: String, card: String, isCompany: Bool, owners: Set<String> = []) { (self.name, self.card, self.isCompany, self.owners) = (name, card, isCompany, owners) }
    }
    /// A change on a contact card.
    public struct CardChange: Equatable, Sendable {
        public let contact: Int64, at: Int64, text: String
        public init(contact: Int64, at: Int64, text: String) { (self.contact, self.at, self.text) = (contact, at, text) }
    }

    public var contacts: [Contact] = []
    public var changes: [CardChange] = []
    public var addresses: [String] = []
    public var touches: [Touch] = []
    /// Names from the Mac's Contacts, by address.
    public var names: [String: MacName] = [:]
    /// Addresses the user merged into one conversation.
    public var merged: [[String]] = []
    /// Addresses that are spam, by the user's mark or the archive's own sorting.
    public var spam: Set<String> = []
    /// The words of a voicemail, by its `ref`.
    public var words: [Int64: String] = [:]

    public init() {}

    private var index: [String: Int32] = [:]
    /// The number that stands for an address in `touches`.
    public mutating func number(of address: String?) -> Int32 {
        guard let address, !address.isEmpty else { return -1 }
        if let known = index[address] { return known }
        let new = Int32(addresses.count)
        addresses.append(address)
        index[address] = new
        return new
    }
}

/// One key for the many ways an address is written. Numbers compare by their last 10 digits.
/// Short codes, names such as "AMAZON" and emails stay whole. The engines use the same rule.
public enum AddressKey {
    public static func of(_ address: String) -> String {
        guard !address.contains(where: \.isLetter), !address.contains("@") else { return address.lowercased() }
        let digits = address.filter(\.isNumber)
        return digits.isEmpty ? address : String(digits.suffix(10))
    }
}

/// A small encrypted file for something private that belongs to no archive.
public enum SealedFile {
    private static func derived(_ key: RecoveryKey) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: key.bytes), info: Data("archiver/v1/sealed-file".utf8), outputByteCount: 32)
    }
    public static func seal(_ value: some Encodable, key: RecoveryKey) throws -> Data { try AES.GCM.seal(JSONEncoder().encode(value), using: derived(key)).combined! }
    public static func open<T: Decodable>(_ type: T.Type, _ data: Data, key: RecoveryKey) -> T? {
        guard let box = try? AES.GCM.SealedBox(combined: data), let plain = try? AES.GCM.open(box, using: derived(key)) else { return nil }
        return try? JSONDecoder().decode(type, from: plain)
    }
    public static func write(_ value: some Encodable, to url: URL, key: RecoveryKey) throws {
        try seal(value, key: key).write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    /// Nil if there is none, or the key is another one.
    public static func read<T: Decodable>(_ type: T.Type, from url: URL, key: RecoveryKey) -> T? {
        (try? Data(contentsOf: url)).flatMap { open(type, $0, key: key) }
    }
}
