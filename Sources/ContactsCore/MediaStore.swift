import CryptoKit
import Foundation

/// Encrypted, content-addressed file storage.
///
/// File layout: 8-byte magic, 32-byte salt, then AES-256-GCM chunks of up to
/// 1 MiB plaintext plus a 16-byte tag. The nonce is the chunk number and a
/// last-chunk flag, so reordering, cutting and tampering are all detected.
/// File names are a keyed hash, so they do not reveal what a file is.
public struct MediaStore {
    static let magic = Data("CNTARC01".utf8)
    static let chunk = 1 << 20
    static let headerSize = 40

    let root: URL
    let contentKey: SymmetricKey
    let nameKey: SymmetricKey

    init(root: URL, key: MasterKey) throws {
        self.root = root
        contentKey = key.derive("media")
        nameKey = key.derive("media-name")
        do {
            try FileManager.default.createDirectory(at: root.appendingPathComponent("tmp"), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { throw ArchiveError.cannotWrite(root.path) }
    }

    /// Only for reading. Makes no folders.
    init(checking root: URL, key: MasterKey) throws {
        self.root = root
        contentKey = key.derive("media")
        nameKey = key.derive("media-name")
    }

    public struct Stored: Equatable, Sendable {
        public let sha256: String
        public let size: Int64
    }

    public func url(for sha256: String) -> URL {
        let name = hex(HMAC<SHA256>.authenticationCode(for: Data(sha256.utf8), using: nameKey))
        return root.appendingPathComponent(String(name.prefix(2))).appendingPathComponent(name)
    }

    private func fileKey(_ salt: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: contentKey, salt: salt, info: Data("file".utf8), outputByteCount: 32)
    }

    private func nonce(_ index: UInt64, last: Bool) throws -> AES.GCM.Nonce {
        var d = Data(count: 12)
        for i in 0..<8 { d[i] = UInt8(truncatingIfNeeded: index >> UInt64(56 - 8 * i)) }
        d[11] = last ? 1 : 0
        return try AES.GCM.Nonce(data: d)
    }

    public func contains(_ sha256: String) -> Bool { FileManager.default.fileExists(atPath: url(for: sha256).path) }

    /// Never writes the plain data to disk. Storing the same data again does nothing.
    func store(_ data: Data) throws -> Stored {
        let stored = Stored(sha256: hex(SHA256.hash(data: data)), size: Int64(data.count))
        guard !contains(stored.sha256) else { return stored }
        let temp = root.appendingPathComponent("tmp").appendingPathComponent(UUID().uuidString), destination = url(for: stored.sha256)
        guard FileManager.default.createFile(atPath: temp.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let output = try? FileHandle(forWritingTo: temp) else { throw ArchiveError.cannotWrite(temp.path) }
        defer { try? output.close(); try? FileManager.default.removeItem(at: temp) }

        let salt = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }, key = fileKey(salt)
        let parts = max(1, (data.count + Self.chunk - 1) / Self.chunk)
        do {
            try output.write(contentsOf: Self.magic + salt)
            for n in 0..<parts {
                let part = data.dropFirst(n * Self.chunk).prefix(Self.chunk)
                let box = try AES.GCM.seal(part, using: key, nonce: nonce(UInt64(n), last: n == parts - 1))
                try output.write(contentsOf: box.ciphertext + box.tag)
            }
            try output.synchronize()
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { throw ArchiveError.cannotWrite(temp.path) }
        guard rename(temp.path, destination.path) == 0 else { throw ArchiveError.cannotWrite(destination.path) }
        return stored
    }

    public func data(_ sha256: String) throws -> Data {
        var out = Data()
        try read(sha256) { out.append($0) }
        return out
    }

    /// Decrypts in chunks and checks every byte against the checksum.
    public func read(_ sha256: String, _ consume: (Data) throws -> Void) throws {
        let url = url(for: sha256), damaged = ArchiveError.damagedMedia(url.lastPathComponent)
        guard let input = try? FileHandle(forReadingFrom: url), let size = try? input.seekToEnd() else { throw damaged }
        defer { try? input.close() }
        try input.seek(toOffset: 0)
        guard let header = try input.read(upToCount: Self.headerSize), header.count == Self.headerSize,
              header.prefix(8) == Self.magic else { throw damaged }
        let key = fileKey(Data(header.suffix(32)))
        var left = Int64(size) - Int64(Self.headerSize), index: UInt64 = 0, hash = SHA256()
        guard left >= 16 else { throw damaged }
        while left > 0 {
            let want = Int(min(left, Int64(Self.chunk + 16)))
            guard want >= 16, let part = try input.read(upToCount: want), part.count == want else { throw damaged }
            left -= Int64(want)
            guard let box = try? AES.GCM.SealedBox(nonce: nonce(index, last: left == 0), ciphertext: part.dropLast(16), tag: part.suffix(16)),
                  let plain = try? AES.GCM.open(box, using: key) else { throw damaged }
            hash.update(data: plain)
            try consume(plain)
            index += 1
        }
        guard hex(hash.finalize()) == sha256 else { throw damaged }
    }

    func removeLeftovers() {
        let tmp = root.appendingPathComponent("tmp")
        for name in (try? FileManager.default.contentsOfDirectory(atPath: tmp.path)) ?? [] {
            try? FileManager.default.removeItem(at: tmp.appendingPathComponent(name))
        }
    }
}
