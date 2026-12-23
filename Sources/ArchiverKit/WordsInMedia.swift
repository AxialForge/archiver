import ArchiverBase
import Foundation
import ImageIO
import Vision

/// A picture or recording whose words can be searched for.
public struct ReadableMedia: Equatable, Sendable {
    /// Says what the file is, wherever it is used. The same picture in two chats is read once.
    public let sha256: String, size: Int64, isSound: Bool
    public init(sha256: String, size: Int64, isSound: Bool) { (self.sha256, self.size, self.isSound) = (sha256, size, isSound) }
}

/// An applet with pictures or recordings.
@MainActor
public protocol MediaSource: ArchiveSection {
    func readableMedia() async -> [ReadableMedia]
    func mediaData(_ item: ReadableMedia) async -> Data?
    /// Where these files are, newest first, with the words around the match.
    func places(of found: [String: String], limit: Int) async -> [FoundItem]
}

/// The words found in one applet's files. Can be made again at any time, so it is not part of the backup.
/// It holds content, so it is sealed on disk, and dropped from memory when the app locks.
@MainActor
public final class WordsIndex {
    struct Saved: Codable { var format = 1, words: [String: String] = [:] }
    private var saved: Saved?
    private var unsaved = 0
    private let vault: SealedVault, file: URL

    public init(_ kind: ArchiveKind) {
        let demo = StartOptions.current.demo
        vault = SealedVault(name: "words", demo: demo)
        file = (demo ?? StartOptions.support).appendingPathComponent("Words in \(kind.title).sealed")
    }
    init(vault: SealedVault, file: URL) { (self.vault, self.file) = (vault, file) }

    private func load() -> Saved {
        if let saved { return saved }
        // One that cannot be read is simply made again.
        let found = (try? vault.load()).flatMap { $0 }.flatMap { SealedFile.read(Saved.self, from: file, key: $0) } ?? Saved()
        saved = found
        return found
    }
    public var count: Int { load().words.count }
    public func has(_ sha: String) -> Bool { load().words[sha] != nil }

    /// Empty text means: read, and nothing in it.
    public func add(_ text: String, for sha: String) {
        _ = load()
        saved?.words[sha] = String(text.prefix(20_000))
        unsaved += 1
        if unsaved >= 25 { save() }
    }
    public func save() {
        guard unsaved > 0, let saved, let key = try? vault.loadOrMake() else { return }
        if (try? SealedFile.write(saved, to: file, key: key)) != nil { unsaved = 0 }
    }
    public func forget() { save(); if unsaved == 0 { saved = nil } }
    /// When the owner turns this off.
    public func erase() { (saved, unsaved) = (nil, 0); try? FileManager.default.removeItem(at: file) }

    /// Files with all the words, each with the text around the first of them.
    public func search(_ text: String) -> [String: String] { Self.search(text, in: load().words) }

    nonisolated static func search(_ text: String, in words: [String: String]) -> [String: String] {
        let wanted = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !wanted.isEmpty, text.count > 1 else { return [:] }
        return words.compactMapValues { t in
            guard !t.isEmpty, wanted.allSatisfy({ t.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }),
                  let first = t.range(of: wanted[0], options: [.caseInsensitive, .diacriticInsensitive]) else { return nil }
            let from = t.index(first.lowerBound, offsetBy: -40, limitedBy: t.startIndex) ?? t.startIndex, to = t.index(first.upperBound, offsetBy: 120, limitedBy: t.endIndex) ?? t.endIndex
            return (from > t.startIndex ? "…" : "") + t[from..<to].replacingOccurrences(of: "\n", with: " ") + (to < t.endIndex ? "…" : "")
        }
    }
}

/// Reads the words in a picture on this Mac, with the text recognition that is part of macOS.
public enum PictureWords {
    /// Nil if it is not a picture this Mac can open.
    public static func read(_ data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                          kCGImageSourceThumbnailMaxPixelSize: 2600] as CFDictionary), image.width > 40, image.height > 20 else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return nil }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first }.filter { $0.confidence > 0.3 }.map(\.string).joined(separator: "\n")
    }
}
