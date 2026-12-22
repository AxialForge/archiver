import AppKit
import NotesCore
import ImageIO
import UniformTypeIdentifiers

/// Decrypts media. Thumbnails stay in memory. Only a file the user opens is written out.
actor MediaReader {
    private let archive: Archive
    private let cache = NSCache<NSString, CGImage>()
    private static let largestImage: Int64 = 150_000_000

    init(_ archive: Archive) {
        self.archive = archive
        cache.totalCostLimit = 200_000_000
    }

    func forgetThumbnails() { cache.removeAllObjects() }

    private func whole(_ sha256: String, size: Int64) -> Data? {
        var data = Data()
        data.reserveCapacity(Int(size))
        return (try? archive.media.read(sha256) { data.append($0) }) == nil ? nil : data
    }

    func picture(_ f: NoteFile, pixels: Int = 1400) -> CGImage? {
        guard let sha = f.sha256, f.size <= Self.largestImage, !Task.isCancelled else { return nil }
        if let hit = cache.object(forKey: sha as NSString) { return hit }
        guard let data = whole(sha, size: f.size), let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: pixels] as CFDictionary
        // A PDF shows its first page.
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        cache.setObject(image, forKey: sha as NSString, cost: image.bytesPerRow * image.height)
        return image
    }

    /// A whole recording, for playing from memory. An hour of Voice Memos is about 30 MB.
    func audio(_ sha256: String, size: Int64) -> Data? { size <= 1_000_000_000 ? whole(sha256, size: size) : nil }

    /// Writes decrypted copies to a private temporary folder and returns them.
    func export(_ files: [(sha256: String, name: String)]) throws -> [URL] {
        let folder = OpenedFiles.folder.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return try files.enumerated().map { n, f in
            // Names in shared notes come from other people, so they must not lead out of the folder.
            let url = folder.appendingPathComponent((files.count > 1 ? "\(n + 1)-" : "") + Archive.safeName((f.name as NSString).lastPathComponent))
            try archive.media.export(f.sha256, to: url)
            try OpenedFiles.markAsReceived(url)
            return url
        }
    }
}

/// Decrypted copies of files the user opened. Emptied at launch and at quit.
enum OpenedFiles {
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NotesArchiver-opened")
    static func removeAll() { try? FileManager.default.removeItem(at: folder) }

    /// Same mark a download gets, so macOS checks the file before anything can run.
    static func markAsReceived(_ file: URL) throws {
        var url = file, values = URLResourceValues()
        values.quarantineProperties = [kLSQuarantineAgentNameKey as String: "Archiver", kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherAttachment as String]
        try url.setResourceValues(values)
    }

    /// Plain documents open directly. Anything that could run code is only shown in Finder.
    @MainActor static func show(_ urls: [URL]) {
        let safe: [UTType] = [.image, .audiovisualContent, .audio, .pdf, .plainText, .vCard], unsafe: [UTType] = [.sourceCode, .script, .executable]
        if urls.count == 1, let type = UTType(filenameExtension: urls[0].pathExtension),
           safe.contains(where: type.conforms(to:)), !unsafe.contains(where: type.conforms(to:)) {
            NSWorkspace.shared.open(urls[0])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }
}

enum FullDiskAccess {
    /// Nil if it cannot be told. macOS keeps its own list of permissions behind this same permission.
    static var isOn: Bool? {
        let fd = open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        if fd >= 0 { close(fd); return true }
        return errno == EPERM || errno == EACCES ? false : nil
    }
}
