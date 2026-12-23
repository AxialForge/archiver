import Foundation

/// Writes everything as iCalendar files. They are not encrypted.
public final class ICSExporter {
    public struct Choice: Equatable, Sendable {
        public enum What: String, CaseIterable, Sendable { case current, deleted, everything }
        public var what = What.current
        /// One file, or a folder with one for each calendar.
        public var isOneFile = true
        public init(what: What = .current, isOneFile: Bool = true) { (self.what, self.isOneFile) = (what, isOneFile) }
    }

    public struct Result: Equatable, Sendable {
        /// The file, or the folder.
        public let url: URL, events: Int, reminders: Int
    }

    private let archive: Archive, choice: Choice
    public var progress: (Int, Int) -> Void = { _, _ in }
    public var isCancelled: () -> Bool = { false }

    public init(archive: Archive, _ choice: Choice) { (self.archive, self.choice) = (archive, choice) }

    /// Makes a new file or folder in `parent`. Never replaces anything. Stopping leaves nothing behind.
    public func run(into parent: URL, date: String) throws -> Result {
        let items = try archive.items().filter { choice.what == .everything || ($0.state == .deleted) == (choice.what == .deleted) }
        let base = (choice.what == .deleted ? "Deleted from Calendar " : "Calendar ") + date, ending = choice.isOneFile ? ".ics" : ""
        guard let final = (1...999).lazy.map({ parent.appendingPathComponent(($0 == 1 ? base : "\(base) \($0)") + ending) }).first(where: { !FileManager.default.fileExists(atPath: $0.path) })
        else { throw ArchiveError.cannotWrite(parent.path) }
        let work = parent.appendingPathComponent("\(base) (unfinished \(UUID().uuidString.prefix(8)))" + ending)
        do {
            if choice.isOneFile { try write(items, to: work) } else {
                do { try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false) } catch { throw ArchiveError.cannotWrite(work.path) }
                var used = Set<String>()
                let lists = Dictionary(grouping: items) { [$0.list, $0.account, $0.kind.rawValue] }.sorted { $0.key.joined(separator: "\n") < $1.key.joined(separator: "\n") }
                for (n, (key, items)) in lists.enumerated() {
                    // Two calendars with one name, also if only capitals differ: the Mac's disk does not tell those apart.
                    let name = ICS.safeName(key[0].isEmpty ? "Calendar" : key[0]), free = (1...).lazy.map { $0 == 1 ? name : "\(name) \($0)" }.first { used.insert(ItemContent.fold($0)).inserted }!
                    try write(items, name: key[0], to: work.appendingPathComponent(free + ".ics"))
                    progress(n + 1, lists.count)
                }
            }
            if isCancelled() { throw Cancelled() }
            do { try FileManager.default.moveItem(at: work, to: final) } catch { throw ArchiveError.cannotWrite(final.path) }
        } catch {
            try? FileManager.default.removeItem(at: work) // made here
            throw error
        }
        return Result(url: final, events: items.count { $0.kind == .event }, reminders: items.count { $0.kind == .reminder })
    }

    private func write(_ items: [Archive.Item], name: String? = nil, to file: URL) throws {
        if isCancelled() { throw Cancelled() }
        do { try ICS.file(items, name: name).write(to: file) } catch { throw ArchiveError.cannotWrite(file.path) }
    }
}
