import NotesCore
import Foundation
import Observation

struct Library: Equatable, Sendable {
    var notes: [Archive.Note] = [], memos: [Archive.Memo] = [], runs: [Archive.Run] = []
}

/// Reads the archive off the main thread.
actor ArchiveReader {
    private let archive: Archive
    nonisolated let archiveID: String

    init(_ archive: Archive) { (self.archive, archiveID) = (archive, archive.id) }

    func savedFiles() throws -> [(sha256: String, size: Int64, name: String, isMemo: Bool)] { try archive.savedFiles() }
    func places(ofFile sha: String) throws -> (notes: [Int64], memos: [Int64]) { try archive.places(ofFile: sha) }
    func activity(since: Int64) throws -> [Int64] { try archive.activity(since: since) }
    func memos(matching text: String) throws -> [Archive.Memo] { try archive.memos(matching: text) }
    func notes(mentioning name: String) throws -> [Archive.NoteHit] { try archive.notes(mentioning: name) }
    func library() throws -> Library { Library(notes: try archive.notes(), memos: try archive.memos(), runs: try archive.runs(limit: 8)) }
    func status() throws -> (Archive.Status, Archive.Run?) { (try archive.status(), try archive.lastRun()) }
    func search(_ text: String) throws -> [Archive.NoteHit] { try archive.searchNotes(text) }
    func versions(of note: Int64) throws -> [Archive.Version] { try archive.versions(of: note) }
    func page(_ version: Int64) throws -> Archive.Page { try archive.page(version) }
    func compare(_ old: Int64, _ new: Int64) throws -> [TextDiff.Line] { TextDiff.compare(try archive.text(of: old), try archive.text(of: new)) }
}

/// One open note: its history, the version on screen, and what is compared with what.
@MainActor @Observable
final class NoteModel: Identifiable {
    enum Mode: Hashable { case note, changes }

    let id: Int64
    private(set) var versions: [Archive.Version] = []
    private(set) var page: Archive.Page?
    private(set) var changes: [TextDiff.Line]?
    private(set) var problem: String?
    /// The version on screen. Nil until the history is read.
    var shown: Int64? { didSet { if shown != oldValue { base = shown.flatMap(before); load() } } }
    /// The version `shown` is compared with.
    var base: Int64? { didSet { if base != oldValue { load() } } }
    var mode = Mode.note { didSet { if mode != oldValue { load() } } }
    @ObservationIgnored private let reader: ArchiveReader
    @ObservationIgnored private var loading: Task<Void, Never>?

    init(id: Int64, reader: ArchiveReader) { (self.id, self.reader) = (id, reader) }

    func open(at version: Int64?) async {
        await read()
        shown = version ?? versions.first?.id
    }

    /// After a check. Stays with the newest version if that was on screen.
    func refresh() async {
        let newest = versions.first?.id
        await read()
        if shown == newest || shown == nil { shown = versions.first?.id }
    }

    private func read() async {
        do { versions = try await reader.versions(of: id) } catch { problem = "\(error)" }
    }

    func version(_ id: Int64?) -> Archive.Version? { versions.first { $0.id == id } }
    private func before(_ id: Int64) -> Int64? { versions.firstIndex { $0.id == id }.flatMap { $0 + 1 < versions.count ? versions[$0 + 1].id : nil } }

    /// Two versions, the older one first, whichever way the user picked them.
    var pair: (old: Int64, new: Int64)? {
        guard let shown, let base, shown != base else { return nil }
        return (min(shown, base), max(shown, base))
    }

    private func load() {
        loading?.cancel()
        guard let shown else { page = nil; changes = nil; return }
        let mode = mode, pair = pair
        loading = Task {
            do {
                if mode == .note {
                    let new = try await reader.page(shown)
                    if !Task.isCancelled { page = new }
                } else {
                    let new = if let pair { try await reader.compare(pair.old, pair.new) } else { [TextDiff.Line]() }
                    if !Task.isCancelled { changes = new }
                }
                if !Task.isCancelled { problem = nil }
            } catch { if !Task.isCancelled { problem = "\(error)" } }
        }
    }
}
