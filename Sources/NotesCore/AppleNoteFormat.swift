import Foundation

// Apple does not document this format. The field numbers, and how a table is put together, were
// learned from apple_cloud_notes_parser (MIT, Three Planets Software). See THIRD-PARTY.md.

/// The text of a note and how it is styled, as Apple stores them.
struct AppleNoteText: Equatable {
    struct Run: Equatable {
        /// In UTF-16 units, as NSString counts.
        var length: Int
        /// 0 title, 1 heading, 2 subheading, 4 monospaced, 100 bullets, 101 dashes, 102 numbers, 103 checklist
        var style = -1, indent = 0, isQuote = false, isDone = false
        var isBold = false, isItalic = false, isUnderlined = false, isStruck = false
        var script = 0, emphasis = 0
        var link: String?, attachment: String?, attachmentType: String?
    }
    var text: String
    var runs: [Run]

    /// From the gzip data of a note.
    init?(packed: Data) {
        guard let plain = Gzip.unpack(packed), let note = Proto(plain)?.message(2)?.message(3) else { return nil }
        self.init(note)
    }

    /// Also the text in one table cell.
    init?(_ note: Proto) {
        guard let parts = note.messages(5) else { return nil }
        // An empty note has no text field. A note with styled letters but no text is damaged.
        text = note.string(2) ?? ""
        runs = parts.map { p in
            var r = Run(length: max(0, p.int(1) ?? 0))
            if let style = p.message(2) {
                r.style = style.int(1) ?? -1
                r.indent = min(max(style.int(4) ?? 0, 0), 20)
                r.isDone = style.message(5)?.int(2) == 1
                r.isQuote = (style.int(8) ?? 0) > 0
            }
            let weight = p.int(5) ?? 0
            (r.isBold, r.isItalic) = (weight & 1 != 0, weight & 2 != 0)
            (r.isUnderlined, r.isStruck) = ((p.int(6) ?? 0) != 0, (p.int(7) ?? 0) != 0)
            (r.script, r.emphasis) = (p.int(8) ?? 0, p.int(14) ?? 0)
            r.link = p.string(9)
            if let a = p.message(12) { (r.attachment, r.attachmentType) = (a.string(1), a.string(2)) }
            return r
        }
        if text.isEmpty, runs.contains(where: { $0.length > 0 }) { return nil }
    }
}

/// Notes keeps tables and scan pages as a graph of numbered objects that point at each other.
struct AppleObjectGraph {
    private let objects: [Proto], keys: [String], ids: [ArraySlice<UInt8>]

    init?(packed: Data) {
        guard let plain = Gzip.unpack(packed), let root = Proto(plain)?.message(2)?.message(3), let objects = root.messages(3) else { return nil }
        self.objects = objects
        keys = root.all(4).map { String(decoding: $0, as: UTF8.self) }
        ids = root.all(6)
    }

    private func object(_ pointer: Proto?) -> Proto? {
        guard let i = pointer?.int(6), objects.indices.contains(i) else { return nil }
        return objects[i]
    }

    /// The pairs of a dictionary object: what the key and the value point at.
    private func pairs(_ dictionary: Proto?) -> [(Proto, Proto)] {
        (dictionary?.messages(1) ?? []).compactMap { e in
            guard let k = object(e.message(1)), let v = object(e.message(2)) else { return nil }
            return (k, v)
        }
    }

    /// The number of the ID an object stands for.
    private func id(of o: Proto) -> Int? { o.message(13)?.messages(3)?.first?.message(2)?.int(2) }

    // MARK: Tables

    /// Rows of cells. Nil if this is not a table this app understands.
    func table() -> [[String]]? {
        // The one map that has rows and columns. Its type is "com.apple.notes.ICTable", when Apple names it.
        guard let parts = objects.lazy.compactMap({ $0.message(13) }).map(namedParts).first(where: { $0["crRows"] != nil && $0["crColumns"] != nil }) else { return nil }
        guard let rows = order(parts["crRows"]), let columns = order(parts["crColumns"]), let cells = parts["cellColumns"],
              rows.count * columns.count <= 1_000_000 else { return nil }
        var out = [[String]](repeating: [String](repeating: "", count: columns.count), count: rows.count)
        for (columnKey, columnCells) in pairs(cells.message(6)) {
            // Cells of a deleted row or column stay in the data. They have no place in the table.
            guard let c = id(of: columnKey).flatMap({ columns.places[$0] }) else { continue }
            for (rowKey, cell) in pairs(columnCells.message(6)) {
                guard let r = id(of: rowKey).flatMap({ rows.places[$0] }) else { continue }
                guard let note = cell.message(10), let text = AppleNoteText(note) else { return nil }
                out[r][c] = text.text
            }
        }
        if isRightToLeft { for r in out.indices { out[r].reverse() } }
        return out
    }

    private func namedParts(_ map: Proto) -> [String: Proto] {
        var parts: [String: Proto] = [:]
        for e in map.messages(3) ?? [] { if let k = e.int(1), keys.indices.contains(k), let o = object(e.message(2)) { parts[keys[k]] = o } }
        return parts
    }

    /// Where each row or column ID belongs.
    private func order(_ o: Proto?) -> (count: Int, places: [Int: Int])? {
        guard let ordering = o?.message(16)?.message(1), let array = ordering.message(1), let entries = array.messages(2) else { return nil }
        let numbers = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        var places: [Int: Int] = [:]
        for (place, e) in entries.enumerated() { if let id = e.bytes(2), let n = numbers[id] { places[n] = place } }
        // Cells use a second ID for the same row.
        for (k, v) in pairs(ordering.message(2)) { if let from = id(of: k), let to = id(of: v), let place = places[from] { places[to] = place } }
        return (entries.count, places)
    }

    private var isRightToLeft: Bool {
        objects.contains { $0.message(13)?.messages(3)?.contains { $0.message(2)?.string(4) == "CRTableColumnDirectionRightToLeft" } == true }
    }

    // MARK: Scans

    /// The attachment IDs of the pages, in the order they are shown.
    func pages() -> [String]? {
        guard let list = objects.compactMap({ $0.message(5) }).first, let entries = list.messages(1) else { return nil }
        return entries.compactMap { e -> (String, Int64)? in
            guard let name = object(e.message(2))?.message(13)?.messages(3)?.first?.message(2)?.string(4) else { return nil }
            let place = object(e.message(4)?.message(2))?.message(9)?.message(1)?.number(2) ?? 0
            return (name, Int64(bitPattern: place))
        }.sorted { $0.1 < $1.1 }.map(\.0)
    }
}
