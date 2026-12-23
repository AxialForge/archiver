import CalendarCore
import Foundation

/// Everything the lists show, read in one go so the parts agree with each other.
struct Library: Equatable, Sendable {
    var items: [Archive.Item] = []
    var recent: [Archive.Recent] = []
    var runs: [Archive.Run] = []
}

/// Database reads, off the main thread. An `Archive` belongs to one thread at a time; the actor sees to that.
actor ArchiveReader {
    private nonisolated(unsafe) let archive: Archive // only `id`, a constant, is read from outside
    init(_ archive: Archive) { self.archive = archive }
    nonisolated var archiveID: String { archive.id }

    func activity(since: Int64) throws -> [Int64] { try archive.activity(since: since) }
    func library() throws -> Library { Library(items: try archive.items(), recent: try archive.recent(), runs: try archive.runs(limit: 8)) }
    func recent(limit: Int) throws -> [Archive.Recent] { try archive.recent(limit: limit) }
    func status() throws -> (Archive.Status, Archive.Run?) { (try archive.status(), try archive.lastRun()) }
    func detail(of item: Int64) throws -> Archive.Detail? { try archive.detail(of: item) }
    func search(_ text: String) throws -> [Archive.Hit] { try archive.search(text) }
    func confirmMissing() throws { try Checker.confirmMissingAsDeleted(in: archive) }
}
