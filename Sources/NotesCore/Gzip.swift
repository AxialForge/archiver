import Compression
import CryptoKit
import Foundation

/// Unpacks the gzip data Notes stores its text in. Damage is reported, never guessed around.
enum Gzip {
    /// Far above any real note. Stops a small damaged or hostile blob from filling the memory.
    static let limit = 256 << 20

    static func isGzip(_ d: Data) -> Bool { d.count > 18 && d.starts(with: [0x1F, 0x8B, 8]) }

    /// Nil if this is not whole, valid gzip data.
    static func unpack(_ data: Data) -> Data? {
        let b = [UInt8](data)
        guard isGzip(data) else { return nil }
        let flags = b[3]
        var i = 10
        if flags & 4 != 0 { i += 2 + Int(b[10]) + Int(b[11]) << 8 }
        for bit in [UInt8(8), 16] where flags & bit != 0 { // a name, a comment
            while i < b.count, b[i] != 0 { i += 1 }
            i += 1
        }
        if flags & 2 != 0 { i += 2 }
        guard i + 8 < b.count else { return nil }
        let tail = b.suffix(8).map(Int.init), size = tail[4] | tail[5] << 8 | tail[6] << 16 | tail[7] << 24
        guard size <= limit else { return nil }
        guard size > 0 else { return Data() }
        // One byte more than promised, so that data which is too long is noticed.
        var out = [UInt8](repeating: 0, count: size + 1)
        let n = b[i..<(b.count - 8)].withUnsafeBufferPointer { compression_decode_buffer(&out, size + 1, $0.baseAddress!, $0.count, nil, COMPRESSION_ZLIB) }
        guard n == size else { return nil }
        out.removeLast()
        guard crc32(out) == UInt32(tail[0] | tail[1] << 8 | tail[2] << 16 | tail[3] << 24) else { return nil }
        return Data(out)
    }

    private static let table: [UInt32] = (0..<256).map { n in (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ c >> 1 : c >> 1 } }
    static func crc32(_ bytes: [UInt8]) -> UInt32 { ~bytes.reduce(~UInt32(0)) { table[Int(($0 ^ UInt32($1)) & 255)] ^ $0 >> 8 } }
}

/// Reads protobuf without a schema. Every length is checked, so damaged data gives nil and not a crash.
struct Proto {
    enum Value { case number(UInt64), bytes(ArraySlice<UInt8>) }
    private(set) var fields: [(number: Int, value: Value)] = []

    init?(_ data: Data) { self.init([UInt8](data)[...]) }

    init?(_ b: ArraySlice<UInt8>) {
        var i = b.startIndex
        func varint() -> UInt64? {
            var v: UInt64 = 0, shift: UInt64 = 0
            while i < b.endIndex, shift < 64 {
                let x = b[i]
                i += 1
                v |= UInt64(x & 127) << shift
                if x < 128 { return v }
                shift += 7
            }
            return nil
        }
        func take(_ n: Int) -> ArraySlice<UInt8>? {
            guard n >= 0, n <= b.endIndex - i else { return nil }
            defer { i += n }
            return b[i..<(i + n)]
        }
        while i < b.endIndex {
            guard let tag = varint(), tag >> 3 > 0, tag >> 3 < 1 << 29 else { return nil }
            let number = Int(tag >> 3)
            switch tag & 7 {
            case 0: guard let v = varint() else { return nil }; fields.append((number, .number(v)))
            case 1: guard let d = take(8) else { return nil }; fields.append((number, .number(d.reversed().reduce(0) { $0 << 8 | UInt64($1) })))
            case 2:
                guard let n = varint(), n <= UInt64(b.count), let d = take(Int(n)) else { return nil }
                fields.append((number, .bytes(d)))
            case 5: guard let d = take(4) else { return nil }; fields.append((number, .number(d.reversed().reduce(0) { $0 << 8 | UInt64($1) })))
            default: return nil
            }
        }
    }

    func number(_ n: Int) -> UInt64? {
        for f in fields where f.number == n { if case .number(let v) = f.value { return v } }
        return nil
    }
    /// Signed 32-bit, as Apple writes its small numbers.
    func int(_ n: Int) -> Int? { number(n).map { Int(Int32(truncatingIfNeeded: $0)) } }
    func bytes(_ n: Int) -> ArraySlice<UInt8>? { all(n).first }
    func all(_ n: Int) -> [ArraySlice<UInt8>] {
        fields.compactMap { if $0.number == n, case .bytes(let d) = $0.value { d } else { nil } }
    }
    func string(_ n: Int) -> String? { bytes(n).map { String(decoding: $0, as: UTF8.self) } }
    func message(_ n: Int) -> Proto? { bytes(n).flatMap { Proto($0) } }
    func messages(_ n: Int) -> [Proto]? {
        var out: [Proto] = []
        for d in all(n) { guard let p = Proto(d) else { return nil }; out.append(p) }
        return out
    }
}

func sha(_ d: Data) -> String { hex(SHA256.hash(data: d)) }
