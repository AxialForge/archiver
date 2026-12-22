import CoreGraphics
@testable import ContactsCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Made-up contacts. Numbers are from the ranges reserved for fiction.
final class FakeContacts: ContactsSource {
    var accounts = [Snapshot.Account(id: "icloud", name: "iCloud")]
    var cards: [Snapshot.Card] = []
    var photos: [String: Data] = [:]
    var error: Error?

    func snapshot(photo: (Data) throws -> String) throws -> Snapshot {
        if let error { throw error }
        var out = cards
        for i in out.indices { if let p = photos[out[i].id] { out[i].content.photo = try photo(p) } }
        return Snapshot(accounts: accounts, cards: out)
    }

    func add(_ id: String, _ content: CardContent, in account: String = "icloud", group: String? = nil) {
        cards.append(.init(id: id, account: account, group: group, content: content))
    }
    func edit(_ id: String, _ change: (inout CardContent) -> Void) { change(&cards[cards.firstIndex { $0.id == id }!].content) }
    func remove(_ id: String) { cards.removeAll { $0.id == id } }
}

/// An archive in a temporary folder and a clock that moves one hour per check.
final class Lab {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ContactsArchiverTests-" + UUID().uuidString)
    let contacts = FakeContacts()
    let archive: Archive
    let key: MasterKey
    var clock: Int64 = 1_772_000_000_000
    init() throws {
        let file = folder.appendingPathComponent("test.key"), home = folder.appendingPathComponent("archive")
        (archive, key) = try Archive.create(at: home) { _ in
            try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            return FileKeyStore(file)
        }
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    @discardableResult func check(crash: Bool = false) throws -> CheckSummary {
        clock += 3_600_000
        let c = Checker(archive: archive, source: contacts), time = clock
        c.now = { time }
        if crash { c.checkpoint = { throw Crash() } }
        return try c.run()
    }
    struct Crash: Error {}

    func person(_ name: String) throws -> Archive.Person? { try archive.people().first { $0.name == name } }
    func timeline(_ name: String) throws -> [Archive.TimelineEntry] { try person(name).flatMap { try archive.detail(of: $0.id) }?.timeline ?? [] }
    func lines(_ name: String) throws -> [String] { try timeline(name).flatMap(\.lines) }
    func count(_ table: String) throws -> Int64 { try archive.db.integer("SELECT COUNT(*) FROM \(table)") }
}

let mobile = "_$!<Mobile>!$_", work = "_$!<Work>!$_", home = "_$!<Home>!$_"

func card(_ given: String, _ family: String = "", phone: String? = nil, email: String? = nil) -> CardContent {
    CardContent(texts: [.given: given, .family: family], entries: [phone.map { .init(.phone, mobile, $0) }, email.map { .init(.email, home, $0) }].compactMap { $0 })
}

/// A made-up picture: two colors and a shape.
func picture(_ hue: CGFloat, size: Int = 400, type: UTType = .png, quality: Double = 0.9) -> Data {
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setFillColor(CGColor(srgbRed: hue, green: 0.5, blue: 1 - hue, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: size, height: size))
    c.setFillColor(CGColor(srgbRed: 1 - hue, green: 0.9, blue: hue, alpha: 1)); c.fillEllipse(in: CGRect(x: size / 5, y: size / 4, width: size / 2, height: size / 2))
    let data = NSMutableData(), d = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, c.makeImage()!, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    CGImageDestinationFinalize(d)
    return data as Data
}
