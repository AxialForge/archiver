import ArchiverKit
import MessagesCore
import UniformTypeIdentifiers

extension AppModel: MediaSource {
    func readableMedia() async -> [ReadableMedia] {
        guard phase == .ready, let files = try? await reader?.savedFiles() else { return [] }
        return files.compactMap { f in
            guard let type = f.mime.flatMap({ UTType(mimeType: $0) }) ?? UTType(filenameExtension: (f.name as NSString).pathExtension) else { return nil }
            let isSound = type.conforms(to: .audio)
            guard isSound || type.conforms(to: .image) || type.conforms(to: .pdf), f.size < (isSound ? 50_000_000 : 60_000_000) else { return nil }
            return ReadableMedia(sha256: f.sha256, size: f.size, isSound: isSound)
        }
    }
    func mediaData(_ item: ReadableMedia) async -> Data? { await media?.whole(item.sha256, size: item.size) }

    func places(of found: [String: String], limit: Int) async -> [FoundItem] {
        await needNames()
        var out: [FoundItem] = []
        let chats = await searchable()
        for (sha, words) in found {
            guard !lock.isLocked, let places = try? await reader?.messages(withFile: sha) else { return [] }
            for p in places where chats[p.conversation].map({ $0.category != .spam }) ?? false {
                out.append(FoundItem(.messages, "file \(p.guid)", symbol: "text.viewfinder", title: chats[p.conversation]?.name ?? "Conversation", detail: "In a file: \(words)", date: Date(ms: p.sentAt), kind: .message, ref: p.conversation, token: p.guid))
            }
        }
        return Array(out.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }.prefix(limit))
    }
}
