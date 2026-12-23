import CryptoKit
import Foundation

/// 32 random bytes and their readable form: base32 with a 3-byte checksum, in groups of 4. The archives' own
/// recovery keys look the same, so whoever has either kind types it in the same field.
public struct RecoveryKey: Equatable, Sendable {
    let bytes: Data
    private static let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789") // no I, O, 0 or 1

    public init() { bytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }
    init(bytes: Data) { self.bytes = bytes }

    public var text: String {
        var out: [Character] = [], buffer = 0, bits = 0
        // 35 bytes are exactly 56 characters, so nothing is left over.
        for byte in bytes + Data(SHA256.hash(data: bytes)).prefix(3) {
            buffer = (buffer << 8 | Int(byte)) & 0xFFFF
            bits += 8
            while bits >= 5 { bits -= 5; out.append(Self.alphabet[buffer >> bits & 31]) }
        }
        return stride(from: 0, to: out.count, by: 4).map { String(out[$0..<($0 + 4)]) }.joined(separator: "-")
    }

    /// Nil if there is a typing mistake in it.
    public init?(_ text: String) {
        let letters = text.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        guard letters.count == 56 else { return nil }
        var data = Data(), buffer = 0, bits = 0
        for c in letters {
            guard let v = Self.alphabet.firstIndex(of: c) else { return nil }
            buffer = (buffer << 5 | v) & 0xFFFF
            bits += 5
            if bits >= 8 { bits -= 8; data.append(UInt8(buffer >> bits & 255)) }
        }
        let key = Data(data.prefix(32))
        guard Data(SHA256.hash(data: key)).prefix(3) == Data(data.suffix(3)) else { return nil }
        bytes = key
    }
}

/// The keys of all archives in one file, sealed with the one recovery key. A copy lies next to every backup.
/// The archives themselves know nothing of it: each still opens with its own key.
///
/// Without full encryption the same keys are in it openly. The archives stay as they are, but whoever has the files can
/// open them. That makes changing between the levels quick, whatever the size.
public struct KeyFile: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        /// "messages", "voicemail" and so on.
        public let archive: String
        /// The archive's own recovery key, as text.
        public let key: String
        public init(archive: String, key: String) { (self.archive, self.key) = (archive, key) }
    }
    /// By archive ID.
    public typealias Keys = [String: Entry]

    let format: Int
    public let id: String
    let sealed: Data?
    /// Only without full encryption.
    public let plain: Keys?
    public var isPlain: Bool { plain != nil }

    public init(_ keys: Keys, id: String = UUID().uuidString, sealedWith key: RecoveryKey) throws {
        (format, self.id, plain) = (1, id, nil)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        sealed = try AES.GCM.seal(encoder.encode(keys), using: Self.derived(key), authenticating: Self.label(1, id)).combined!
    }

    /// Readable by anyone.
    public init(plain keys: Keys, id: String = UUID().uuidString) { (format, self.id, sealed, plain) = (2, id, nil, keys) }

    /// Nil if the key is another one, or the file was changed.
    public func open(with key: RecoveryKey) -> Keys? {
        guard format == 1, let sealed, let box = try? AES.GCM.SealedBox(combined: sealed),
              let data = try? AES.GCM.open(box, using: Self.derived(key), authenticating: Self.label(format, id)) else { return nil }
        return try? JSONDecoder().decode(Keys.self, from: data)
    }

    private static func derived(_ key: RecoveryKey) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: key.bytes), info: Data("archiver/v1/key-file".utf8), outputByteCount: 32)
    }
    private static func label(_ format: Int, _ id: String) -> Data { Data("archiver key file \(format) \(id)".utf8) }

    // MARK: On disk

    /// Two Macs can use one drive, so the name says whose file it is.
    public var fileName: String { "Archiver Keys \(id.prefix(8)).json" }

    public static func read(_ url: URL) -> KeyFile? { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(KeyFile.self, from: $0) } }

    public static func all(in folder: URL, named name: String = "Archiver Keys") -> [KeyFile] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix(name) && $0.hasSuffix(".json") }.sorted()
            .compactMap { read(folder.appendingPathComponent($0)) }
    }

    /// Written whole or not at all, then read back.
    public func write(to url: URL) throws {
        if Self.read(url) == self { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try encoder.encode(self).write(to: url, options: .atomic)
        guard Self.read(url) == self else { throw CocoaError(.fileWriteUnknown) }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
