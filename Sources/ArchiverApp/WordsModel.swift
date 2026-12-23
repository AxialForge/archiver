import ArchiverKit
import Foundation
import Observation
import VoicemailCore

/// Reads pictures and recordings in the background, so that a search finds the words in them.
/// One file at a time, only on power, and with the lowest priority. The first round can take hours.
@MainActor @Observable
final class WordsModel {
    var isOn: Bool {
        didSet {
            defaults.set(isOn, forKey: "readsMedia")
            // Off means that nothing of it stays behind.
            if !isOn { stopped = true; indexes.values.forEach { $0.erase() }; progress = nil; lastLook = nil }
        }
    }
    private(set) var isRunning = false
    /// How many files are read, of all there are.
    private(set) var progress: (done: Int, of: Int)?
    /// Recordings are left out if macOS has no speech model for this language.
    private(set) var hearsRecordings: Bool?

    @ObservationIgnored private var indexes: [ArchiveKind: WordsIndex] = [:]
    @ObservationIgnored private var stopped = false
    @ObservationIgnored private var lastLook: Date?
    @ObservationIgnored private let defaults = StartOptions.current.defaults("app")

    init() { isOn = defaults.object(forKey: "readsMedia") as? Bool ?? true }

    private func index(_ kind: ArchiveKind) -> WordsIndex {
        if let i = indexes[kind] { return i }
        let new = WordsIndex(kind)
        indexes[kind] = new
        return new
    }

    func find(_ text: String, in source: any MediaSource, limit: Int) async -> [FoundItem] {
        guard isOn else { return [] }
        let found = index(source.kind).search(text)
        return found.isEmpty ? [] : await source.places(of: found, limit: limit)
    }

    /// Locking drops what was read. Reading goes on, as checks do.
    func forget() { if !isRunning { indexes.values.forEach { $0.forget() } } }
    func stop() { stopped = true; indexes.values.forEach { $0.save() } }

    /// Asked by the same timer as the checks. New files wait for up to half an hour.
    func runIfDue(_ sources: [any MediaSource], isLocked: @escaping () -> Bool) {
        guard isOn, !isRunning, !MacPower.isOnBattery, lastLook.map({ Date().timeIntervalSince($0) > 1800 }) ?? true, !sources.isEmpty else { return }
        (isRunning, stopped, lastLook) = (true, false, Date())
        Task {
            await run(sources)
            isRunning = false
            if isLocked() { forget() }
        }
    }

    private func run(_ sources: [any MediaSource]) async {
        let hears = await OnDeviceSpeech.state() == .ready
        hearsRecordings = hears
        var todo: [(any MediaSource, ReadableMedia)] = [], all = 0
        for s in sources {
            let items = await s.readableMedia().filter { hears || !$0.isSound }, i = index(s.kind)
            all += items.count
            todo += items.filter { !i.has($0.sha256) }.map { (s, $0) }
        }
        progress = (all - todo.count, all)
        // A picture takes a moment. A recording without a word in it can keep the speech model waiting for a minute.
        todo = todo.filter { !$0.1.isSound } + todo.filter(\.1.isSound)
        var savedAt = Date()
        for (source, item) in todo {
            guard !stopped, isOn, !MacPower.isOnBattery, source.state == .ready else { break }
            // The pictures are done. What they gave is kept before the slow part.
            if item.isSound { sources.forEach { index($0.kind).save() } }
            // A file that cannot be fetched now is tried again in the next round.
            guard let data = await source.mediaData(item) else { continue }
            let text: String? = if item.isSound { await Self.hear(data) } else { await Task.detached(priority: .background) { PictureWords.read(data) }.value }
            guard !stopped, isOn else { break }
            index(source.kind).add(text ?? "", for: item.sha256)
            progress = progress.map { ($0.done + 1, $0.of) }
            if Date().timeIntervalSince(savedAt) > 15 { sources.forEach { index($0.kind).save() }; savedAt = Date() }
            try? await Task.sleep(for: .milliseconds(100)) // leaves the Mac some air
        }
        if isOn { sources.forEach { index($0.kind).save() } }
    }

    private static func hear(_ data: Data) async -> String? {
        await Task.detached(priority: .background) { (try? await OnDeviceSpeech.listen(data))?.parts.map(\.text).joined(separator: " ") }.value
    }
}
