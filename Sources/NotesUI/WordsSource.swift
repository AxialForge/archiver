import ArchiverKit
import NotesCore
import UniformTypeIdentifiers

extension AppModel: MediaSource {
    func readableMedia() async -> [ReadableMedia] {
        guard phase == .ready, let files = try? await reader?.savedFiles() else { return [] }
        return files.compactMap { f in
            let type = UTType(filenameExtension: (f.name as NSString).pathExtension), isSound = f.isMemo || type?.conforms(to: .audio) == true
            // Notes often gives pictures no useful name, so one without a type is tried.
            guard isSound || type == nil || type?.conforms(to: .image) == true || type?.conforms(to: .pdf) == true, f.size < (isSound ? 200_000_000 : 60_000_000) else { return nil }
            return ReadableMedia(sha256: f.sha256, size: f.size, isSound: isSound)
        }
    }
    func mediaData(_ item: ReadableMedia) async -> Data? { await media?.whole(item.sha256, size: item.size) }

    func places(of found: [String: String], limit: Int) async -> [FoundItem] {
        guard phase == .ready, !lock.isLocked, let library = try? await reader?.library() else { return [] }
        let notes = Dictionary(library.notes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), memos = Dictionary(library.memos.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [FoundItem] = []
        for (sha, words) in found {
            guard !lock.isLocked, let p = try? await reader?.places(ofFile: sha) else { return [] }
            for id in p.notes { if let n = notes[id] { out.append(FoundItem(.notes, "file \(id)", symbol: "text.viewfinder", title: n.title, detail: "In a picture: \(words)", date: n.modifiedAt.map(Date.init(ms:)), ref: id)) } }
            for id in p.memos { if let m = memos[id] { out.append(FoundItem(.notes, "said \(id)", symbol: "waveform", title: m.name, detail: "Said: \(words)", date: Date(ms: m.recordedAt), ref: id, token: "memo")) } }
        }
        var seen = Set<String>()
        return Array(out.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }.filter { seen.insert($0.id).inserted }.prefix(limit))
    }
}
