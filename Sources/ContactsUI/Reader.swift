import ArchiverBase
import CoreGraphics
import ContactsCore
import Foundation
import ImageIO

/// Everything the lists show, read in one go so the parts agree with each other.
struct Library: Equatable, Sendable {
    var people: [Archive.Person] = []
    var recent: [Archive.Recent] = []
    var runs: [Archive.Run] = []
    var lastChange: [Int64: Int64] = [:]
}

/// Database reads, off the main thread. An `Archive` belongs to one thread at a time; the actor sees to that.
actor ArchiveReader {
    private nonisolated(unsafe) let archive: Archive // only `id`, a constant, is read from outside
    private var photos: [String: CGImage] = [:]
    init(_ archive: Archive) { self.archive = archive }
    nonisolated var archiveID: String { archive.id }

    func activity(since: Int64) throws -> [Int64] { try archive.activity(since: since) }
    func insightFeed() throws -> InsightFeed { try archive.insightFeed() }
    func library() throws -> Library {
        Library(people: try archive.people(), recent: try archive.recent(), runs: try archive.runs(limit: 8), lastChange: try archive.lastChanges())
    }
    func status() throws -> (Archive.Status, Archive.Run?) { (try archive.status(), try archive.lastRun()) }
    func detail(of person: Int64) throws -> Archive.Detail? { try archive.detail(of: person) }
    func search(_ text: String) throws -> [Archive.Hit] { try archive.search(text) }
    func confirmMissing() throws { try Checker.confirmMissingAsDeleted(in: archive) }
    func photoData(_ sha: String) throws -> Data { try archive.media.data(sha) }

    /// Kept in memory only, never written out.
    func photo(_ sha: String) -> CGImage? {
        if let hit = photos[sha] { return hit }
        guard !Task.isCancelled, let data = try? archive.media.data(sha), let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 256] as CFDictionary)
        else { return nil }
        if photos.count > 500 { photos = [:] }
        photos[sha] = image
        return image
    }
    func forgetPhotos() { photos = [:] }
}
