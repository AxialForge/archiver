import ArchiverBase
import Foundation

/// What the user corrected. Addresses are kept as keys (see `AddressKey`).
public struct Corrections: Codable, Equatable, Sendable {
    /// Addresses that belong to nobody else, whatever the cards say.
    public var apart: Set<String> = []
    /// Pairs of addresses that are one person.
    public var joined: [[String]] = []
    public init() {}

    public mutating func setApart(_ address: String) {
        let key = AddressKey.of(address)
        joined.removeAll { $0.contains(key) }
        apart.insert(key)
    }

    /// Every address with every other one, so that taking one of them out later does not undo the rest.
    public mutating func join(_ a: [String], with b: [String]) {
        for x in a.map(AddressKey.of) { for y in b.map(AddressKey.of) where x != y && !joined.contains([x, y]) && !joined.contains([y, x]) { joined.append([x, y]) } }
    }

    public mutating func undo(for addresses: [String]) {
        let keys = Set(addresses.map(AddressKey.of))
        apart.subtract(keys)
        joined.removeAll { !keys.isDisjoint(with: $0) }
    }

    public func concerns(_ addresses: [String]) -> Bool {
        let keys = Set(addresses.map(AddressKey.of))
        return !apart.isDisjoint(with: keys) || joined.contains { !keys.isDisjoint(with: $0) }
    }
}

public struct Person: Identifiable, Equatable, Sendable {
    /// Stays the same as long as the match does: "contact 12", "card X", "address 2165550142".
    public let id: String
    public let name: String
    public let isContact: Bool, isCompany: Bool
    /// More than one contact has this number, such as a home phone. Nobody gets it alone.
    public let isShared: Bool
    /// As they were written, one for each key.
    public var addresses: [String]
    public let contact: Int64?
}

/// Decides who an address belongs to. Wrong is worse than unknown: whenever two people are possible, neither gets it.
public struct People: Sendable {
    public private(set) var all: [Person] = []
    private var byKey: [String: Int] = [:]
    public func index(of address: String) -> Int? { byKey[AddressKey.of(address)] }

    /// In this order: the user's corrections, a card that has the address now, the Mac's Contacts, a card that had it
    /// before, a conversation the user merged. Numbers are handed out again, so whoever has one now comes first.
    public init(_ feeds: [InsightFeed], corrections: Corrections = Corrections(), format: (String) -> String = { $0 }) {
        struct Draft { var name: String, isContact: Bool, isCompany: Bool, isShared = false, contact: Int64?, addresses: [String] = [] }
        var written: [String: String] = [:], order: [String] = []
        for a in feeds.flatMap(\.addresses) {
            let k = AddressKey.of(a)
            if written[k] == nil { written[k] = a; order.append(k) }
        }
        let contacts = feeds.flatMap(\.contacts), byID = Dictionary(contacts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var now: [String: Set<Int64>] = [:], before: [String: Set<Int64>] = [:]
        for c in contacts {
            for a in c.current { now[AddressKey.of(a), default: []].insert(c.id) }
            for a in c.earlier { before[AddressKey.of(a), default: []].insert(c.id) }
        }
        var names: [String: InsightFeed.MacName] = [:]
        for f in feeds { for (a, n) in f.names { names[AddressKey.of(a)] = n } }

        var drafts: [String: Draft] = [:]
        func contact(_ id: Int64) -> (String, Draft) { ("contact \(id)", Draft(name: byID[id]!.name, isContact: true, isCompany: byID[id]!.isCompany, contact: id)) }
        func own(_ key: String) -> (String, Draft) { ("address \(key)", Draft(name: format(written[key] ?? key), isContact: false, isCompany: false, contact: nil)) }
        func shared(_ owners: Set<Int64>, _ key: String) -> (String, Draft) {
            let list = owners.compactMap { byID[$0]?.name }.sorted()
            // Two cards for one name are one person who was entered twice.
            if Set(list).count == 1 { return contact(owners.min()!) }
            return ("shared \(key)", Draft(name: list.prefix(3).joined(separator: " or "), isContact: true, isCompany: false, isShared: true, contact: nil))
        }
        func fromCards(_ key: String) -> (String, Draft)? {
            if let owners = now[key] { return owners.count == 1 ? contact(owners.first!) : shared(owners, key) }
            if let n = names[key], n.owners.count > 1 {
                return ("shared \(key)", Draft(name: n.owners.sorted().prefix(3).joined(separator: " or "), isContact: true, isCompany: false, isShared: true, contact: nil))
            }
            if let n = names[key] { return ("card \(n.card)", Draft(name: n.name, isContact: true, isCompany: n.isCompany, contact: nil)) }
            if let owners = before[key], owners.count == 1 { return contact(owners.first!) }
            return nil
        }

        var owner: [String: String] = [:]
        func give(_ key: String, _ to: (String, Draft)) { owner[key] = to.0; if drafts[to.0] == nil { drafts[to.0] = to.1 } }
        for key in order { give(key, corrections.apart.contains(key) ? own(key) : fromCards(key) ?? own(key)) }

        // A merged conversation says that its nameless addresses belong to the one name in it.
        for group in feeds.flatMap(\.merged) {
            let keys = group.map(AddressKey.of).filter { owner[$0] != nil && !corrections.apart.contains($0) }
            let known = Set(keys.compactMap { owner[$0] }.filter { drafts[$0]!.isContact && !drafts[$0]!.isShared })
            guard keys.count > 1, known.count < 2, let to = known.first ?? keys.first.flatMap({ owner[$0] }) else { continue }
            for k in keys where !drafts[owner[k]!]!.isContact { owner[k] = to }
        }
        // The user's word comes last, so that it wins.
        for pair in corrections.joined where pair.count == 2 {
            guard let a = owner[pair[0]], let b = owner[pair[1]], a != b else { continue }
            // The one with a name keeps it.
            let (from, to) = drafts[a]!.isContact && !drafts[b]!.isContact ? (b, a) : (a, b)
            for (k, o) in owner where o == from { owner[k] = to }
        }

        var place: [String: Int] = [:]
        for key in order {
            let id = owner[key]!, d = drafts[id]!
            if place[id] == nil {
                place[id] = all.count
                all.append(Person(id: id, name: d.name, isContact: d.isContact, isCompany: d.isCompany, isShared: d.isShared, addresses: [], contact: d.contact))
            }
            all[place[id]!].addresses.append(written[key]!)
            byKey[key] = place[id]!
        }
    }
}
