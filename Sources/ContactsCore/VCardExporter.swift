import Foundation

/// Writes many cards as vCard files that Contacts and nearly every other address book can read. They are not encrypted.
public final class VCardExporter {
    public struct Choice: Equatable, Sendable {
        public enum Who: String, CaseIterable, Sendable { case current, deleted, everyone }
        public var who = Who.current
        /// One file with everyone in it, or a folder with a file for each.
        public var isOneFile = true
        public var withPhotos = true
        public init(who: Who = .current, isOneFile: Bool = true, withPhotos: Bool = true) { (self.who, self.isOneFile, self.withPhotos) = (who, isOneFile, withPhotos) }
    }

    public struct Result: Equatable, Sendable {
        /// The file, or the folder.
        public let url: URL, contacts: Int
        /// Photos that are damaged or gone from the archive.
        public let lostPhotos: Int
    }

    private let archive: Archive, choice: Choice
    public var progress: (Int, Int) -> Void = { _, _ in }
    public var isCancelled: () -> Bool = { false }

    public init(archive: Archive, _ choice: Choice) { (self.archive, self.choice) = (archive, choice) }

    /// Makes a new file or folder in `parent`. Never replaces anything. Stopping leaves nothing behind.
    public func run(into parent: URL, date: String) throws -> Result {
        let cards = try archive.exportCards(choice.who)
        let base = (choice.who == .deleted ? "Deleted Contacts " : "Contacts ") + date, ending = choice.isOneFile ? ".vcf" : ""
        guard let final = (1...999).lazy.map({ parent.appendingPathComponent(($0 == 1 ? base : "\(base) \($0)") + ending) }).first(where: { !FileManager.default.fileExists(atPath: $0.path) })
        else { throw ArchiveError.cannotWrite(parent.path) }
        let work = parent.appendingPathComponent("\(base) (unfinished \(UUID().uuidString.prefix(8)))" + ending)
        var lost = 0
        do {
            if choice.isOneFile { lost = try writeOne(cards, to: work) } else { lost = try writeEach(cards, into: work) }
            do { try FileManager.default.moveItem(at: work, to: final) } catch { throw ArchiveError.cannotWrite(final.path) }
        } catch {
            try? FileManager.default.removeItem(at: work) // made here
            throw error
        }
        return Result(url: final, contacts: cards.count, lostPhotos: lost)
    }

    private func each(_ cards: [CardContent], _ body: (CardContent, Data) throws -> Void) throws -> Int {
        var lost = 0
        for (n, card) in cards.enumerated() {
            if isCancelled() { throw Cancelled() }
            try autoreleasepool {
                var photo: Data?
                if choice.withPhotos, let sha = card.photo {
                    // One bad photo must not cost the rest.
                    do { photo = try archive.media.data(sha) } catch { lost += 1 }
                }
                try body(card, VCard.file(card, photo: photo))
            }
            progress(n + 1, cards.count)
        }
        return lost
    }

    private func writeOne(_ cards: [CardContent], to file: URL) throws -> Int {
        guard FileManager.default.createFile(atPath: file.path, contents: nil), let out = try? FileHandle(forWritingTo: file) else { throw ArchiveError.cannotWrite(file.path) }
        defer { try? out.close() }
        return try each(cards) { _, data in do { try out.write(contentsOf: data) } catch { throw ArchiveError.cannotWrite(file.path) } }
    }

    private func writeEach(_ cards: [CardContent], into folder: URL) throws -> Int {
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false) } catch { throw ArchiveError.cannotWrite(folder.path) }
        var used = Set<String>()
        return try each(cards) { card, data in
            // Two people with one name, also if only capitals differ: the Mac's disk does not tell those apart.
            let name = VCard.safeName(card)
            let free = (1...).lazy.map { $0 == 1 ? name : "\(name) \($0)" }.first { used.insert(CardContent.fold($0)).inserted }!
            do { try data.write(to: folder.appendingPathComponent(free + ".vcf")) } catch { throw ArchiveError.cannotWrite(folder.path) }
        }
    }
}
