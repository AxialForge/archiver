import Compression
import Foundation

/// Writes note data the way Notes stores it, from made-up text.
public enum AppleData {
    // MARK: Protobuf and gzip

    static func varint(_ v: UInt64) -> [UInt8] {
        var v = v, out: [UInt8] = []
        repeat { out.append(UInt8(v & 127) | (v > 127 ? 128 : 0)); v >>= 7 } while v > 0
        return out
    }
    static func field(_ n: Int, _ v: Int) -> [UInt8] { varint(UInt64(n) << 3) + varint(UInt64(bitPattern: Int64(v))) }
    static func field(_ n: Int, _ b: [UInt8]) -> [UInt8] { varint(UInt64(n) << 3 | 2) + varint(UInt64(b.count)) + b }
    static func field(_ n: Int, _ s: String) -> [UInt8] { field(n, Array(s.utf8)) }

    public static func gzip(_ d: [UInt8]) -> Data {
        var out = [UInt8](repeating: 0, count: d.count + 1000), crc = ~UInt32(0)
        let n = compression_encode_buffer(&out, out.count, d, d.count, nil, COMPRESSION_ZLIB)
        for b in d { crc ^= UInt32(b); for _ in 0..<8 { crc = crc & 1 == 1 ? 0xEDB8_8320 ^ crc >> 1 : crc >> 1 } }
        func little(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: v >> ($0 * 8)) } }
        var packed: [UInt8] = [0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 0x13]
        packed += out[..<n]
        packed += little(~crc)
        packed += little(UInt32(d.count))
        return Data(packed)
    }
    private static func wrap(_ inner: [UInt8]) -> Data { 
        let version: [UInt8] = field(1, 0) + field(2, 0) + field(3, inner)
        return gzip(field(1, 0) + field(2, version))
    }

    // MARK: Notes

    public struct Piece {
        var text: String, style = -1, indent = 0, isDone = false, weight = 0, link: String? = nil, attachment: (id: String, uti: String)? = nil
        public static func title(_ s: String) -> Piece { Piece(text: s + "\n", style: 0) }
        public static func heading(_ s: String) -> Piece { Piece(text: s + "\n", style: 1) }
        public static func line(_ s: String) -> Piece { Piece(text: s + "\n") }
        public static func bullet(_ s: String, indent: Int = 0) -> Piece { Piece(text: s + "\n", style: 100, indent: indent) }
        public static func number(_ s: String, indent: Int = 0) -> Piece { Piece(text: s + "\n", style: 102, indent: indent) }
        public static func task(_ s: String, done: Bool = false) -> Piece { Piece(text: s + "\n", style: 103, isDone: done) }
        /// Without a line break.
        public static func text(_ s: String, bold: Bool = false, link: String? = nil) -> Piece { Piece(text: s, weight: bold ? 1 : 0, link: link) }
        public static func attachment(_ id: String, _ uti: String) -> Piece { Piece(text: "\u{FFFC}", attachment: (id, uti)) }
    }

    /// `churn` changes Apple's bookkeeping in the data, and nothing a reader can see.
    public static func note(_ pieces: [Piece], churn: Int = 0) -> Data {
        let text = pieces.map(\.text).joined()
        let clock: [UInt8] = field(1, 1) + field(2, churn)
        let edit: [UInt8] = field(1, clock) + field(2, text.utf16.count)
        var note: [UInt8] = field(2, text) + field(3, edit)
        for p in pieces {
            var style: [UInt8] = []
            if p.style >= 0 || p.indent > 0 {
                style = field(1, p.style) + (p.indent > 0 ? field(4, p.indent) : [])
                let id = [UInt8](repeating: UInt8(churn & 255), count: 16)
                if p.style == 103 {
                    let task: [UInt8] = field(1, id) + field(2, p.isDone ? 1 : 0)
                    style += field(5, task)
                }
                style += field(9, id)
            }
            // Apple may cut the same text into more runs than needed.
            let length = p.text.utf16.count, cuts = churn % 2 == 1 && length > 3 ? [2, length - 2] : [length]
            for n in cuts {
                // One step at a time: older compilers give up on one long sum.
                var run: [UInt8] = field(1, n)
                if !style.isEmpty { run += field(2, style) }
                if p.weight > 0 { run += field(5, p.weight) }
                if let link = p.link { run += field(9, link) }
                if let a = p.attachment {
                    let info: [UInt8] = field(1, a.id) + field(2, a.uti)
                    run += field(12, info)
                }
                note += field(5, run)
            }
        }
        return wrap(note)
    }

    // MARK: Tables and scans

    private static func pointer(_ i: Int) -> [UInt8] { field(6, i) }
    private static func pair(_ k: Int, _ v: Int) -> [UInt8] {
        let both: [UInt8] = field(1, pointer(k)) + field(2, pointer(v))
        return field(1, both)
    }

    public static func table(_ rows: [[String]], rightToLeft: Bool = false, removedRow: [String]? = nil) -> Data {
        let columns = rows.first?.count ?? 0
        var objects: [[UInt8]] = [[]], ids: [[UInt8]] = []
        func add(_ o: [UInt8]) -> Int { objects.append(o); return objects.count - 1 }
        func newID() -> Int { ids.append([UInt8](repeating: 0, count: 14) + [UInt8(ids.count >> 8), UInt8(ids.count & 255)]); return ids.count - 1 }
        // An object that stands for an ID.
        func holder(_ id: Int) -> Int {
            let entry: [UInt8] = field(1, 0) + field(2, field(2, id))
            let map: [UInt8] = field(1, 2) + field(3, entry)
            return add(field(13, map))
        }
        // Every row and column has two IDs: one for its place, one its cells use.
        func axis(_ n: Int) -> (object: Int, cells: [Int]) {
            let places = (0..<n).map { _ in newID() }, cells = (0..<n).map { _ in newID() }
            var order: [UInt8] = field(1, field(2, String(repeating: "\u{FFFC}", count: n)))
            for (place, id) in places.enumerated() {
                let entry: [UInt8] = field(1, place) + field(2, ids[id])
                order += field(2, entry)
            }
            let array: [UInt8] = field(1, order)
            var links: [UInt8] = []
            for (place, cell) in zip(places, cells) { links += pair(holder(place), holder(cell)) }
            let contents: [UInt8] = field(2, links)
            let set: [UInt8] = field(1, array + contents) + field(2, [UInt8]())
            return (add(field(16, set)), cells)
        }
        func cell(_ s: String) -> Int {
            var note: [UInt8] = []
            if !s.isEmpty { note += field(2, s); note += field(5, field(1, s.utf16.count)) }
            return add(field(10, note))
        }
        let r = axis(rows.count), c = axis(columns), gone = removedRow == nil ? nil : newID()
        var dictionary: [UInt8] = []
        for x in 0..<columns {
            let source = rightToLeft ? columns - 1 - x : x
            var cells: [UInt8] = []
            for y in rows.indices { cells += pair(holder(r.cells[y]), cell(rows[y][source])) }
            if let gone, let removedRow { cells += pair(holder(gone), cell(removedRow[x])) }
            dictionary += pair(holder(c.cells[x]), add(field(6, cells)))
        }
        let cellColumns = add(field(6, dictionary))
        let way: [UInt8] = field(1, 1) + field(2, field(4, "CRTableColumnDirection" + (rightToLeft ? "RightToLeft" : "LeftToRight")))
        let wayMap: [UInt8] = field(1, 1) + field(3, way)
        let direction = add(field(13, wayMap))
        var root: [UInt8] = field(1, 0)
        for (key, object) in [(0, direction), (2, r.object), (3, c.object), (4, cellColumns)] {
            let entry: [UInt8] = field(1, key) + field(2, pointer(object))
            root += field(3, entry)
        }
        objects[0] = field(13, root)
        var out: [UInt8] = []
        for o in objects { out += field(3, o) }
        for k in ["crTableColumnDirection", "self", "crRows", "crColumns", "cellColumns"] { out += field(4, k) }
        for t in ["com.apple.notes.ICTable", "com.apple.CRDT.NSString", "com.apple.CRDT.NSUUID"] { out += field(5, t) }
        for id in ids { out += field(6, id) }
        return wrap(out)
    }

    public static func scan(pages: [String]) -> Data {
        // Stored last page first. The number says where a page belongs.
        var list: [UInt8] = [], objects: [[UInt8]] = []
        for (n, page) in pages.enumerated().reversed() {
            let name = field(2, pointer(objects.count + 1)), place = field(4, field(2, pointer(objects.count + 2)))
            list += field(1, name + place)
            let entry: [UInt8] = field(1, 0) + field(2, field(4, page))
            let map: [UInt8] = field(1, 1) + field(3, entry)
            let number: [UInt8] = field(1, 0) + field(2, n * 1000)
            objects.append(field(13, map))
            objects.append(field(9, field(1, number)))
        }
        var out: [UInt8] = field(3, field(5, list))
        for o in objects { out += field(3, o) }
        out += field(4, "self")
        for t in ["com.apple.CRDT.NSNumber", "com.apple.CRDT.NSString"] { out += field(5, t) }
        return wrap(out)
    }
}
