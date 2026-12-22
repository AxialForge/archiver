import Foundation

/// Opens one of Apple's databases for reading. Nothing here writes to Apple's folders.
struct SourceDatabase {
    let db: Database
    private let path: String, mark: Mark?

    private struct Mark: Equatable { let size, modified: Double, hasJournal: Bool }

    init(path: String) throws {
        self.path = path
        let folder = (path as NSString).deletingLastPathComponent
        // Without Full Disk Access, macOS may refuse the folder or hide the file.
        if FileManager.default.fileExists(atPath: folder), (try? FileManager.default.contentsOfDirectory(atPath: folder)) == nil { throw ArchiveError.noAccess(path) }
        guard FileManager.default.fileExists(atPath: path) else { throw ArchiveError.sourceNotFound(path) }
        do {
            // While the owning app is closed there is no journal, and SQLite would make one next to Apple's file.
            // `immutable` avoids that. `finish` then makes sure that nothing changed in the meantime.
            let isAtRest = !Self.mark(path).hasJournal
            mark = isAtRest ? Self.mark(path) : nil
            db = try Database(path: path, mode: isAtRest ? .immutable : .readOnly)
            // One read transaction: a consistent view that does not block the owning app.
            try db.execute("BEGIN")
            _ = try db.integer("SELECT COUNT(*) FROM sqlite_master")
        } catch let e as DatabaseError where [3, 14, 23].contains(e.code & 0xFF) { // PERM, CANTOPEN, AUTH
            throw ArchiveError.noAccess(path)
        }
    }

    private static func mark(_ path: String) -> Mark {
        let a = try? FileManager.default.attributesOfItem(atPath: path)
        return Mark(size: (a?[.size] as? NSNumber)?.doubleValue ?? 0, modified: (a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0,
                    hasJournal: FileManager.default.fileExists(atPath: path + "-wal") || FileManager.default.fileExists(atPath: path + "-journal"))
    }

    /// Call after reading and before using what was read.
    func finish() throws { if let mark, Self.mark(path) != mark { throw ArchiveError.sourceBusy } }

    /// `optional` parts are not listed here. Only what a check cannot do without.
    func require(_ parts: [String: [String]]) throws {
        var missing: [String] = []
        for (table, columns) in parts.sorted(by: { $0.key < $1.key }) {
            let found = try db.columns(of: table)
            missing += found.isEmpty ? [table] : columns.filter { !found.contains($0) }.map { "\(table).\($0)" }
        }
        guard missing.isEmpty else { throw ArchiveError.unsupportedSource(missing: missing) }
    }

    /// Core Data numbers its kinds of objects differently in every version.
    func entities() throws -> [String: Int64] {
        Dictionary(try db.rows("SELECT Z_NAME, Z_ENT FROM Z_PRIMARYKEY") { ($0.text(0) ?? "", $0.int(1)) }, uniquingKeysWith: { a, _ in a })
    }
}

/// One row, with every column.
struct SourceRow {
    let values: [String: SQLValue]

    init(_ s: Statement) {
        var v: [String: SQLValue] = [:]
        for i in 0..<s.columnCount { let x = s.value(i); if x != .null { v[s.columnName(i)] = x } }
        values = v
    }

    func int(_ c: String) -> Int64? {
        switch values[c] { case .int(let x)?: return x; case .real(let x)? where x.isFinite && abs(x) < 9e18: return Int64(x); default: return nil }
    }
    func double(_ c: String) -> Double? {
        switch values[c] { case .int(let x)?: return Double(x); case .real(let x)? where x.isFinite: return x; default: return nil }
    }
    func text(_ c: String) -> String? { if case .text(let t)? = values[c], !t.isEmpty { t } else { nil } }
    func blob(_ c: String) -> Data? { if case .blob(let d)? = values[c], !d.isEmpty { d } else { nil } }
    func isTrue(_ c: String) -> Bool { (int(c) ?? 0) != 0 }

    /// All kinds of objects share one table, so Core Data numbers columns with the same name: ZACCOUNT, ZACCOUNT1, ZACCOUNT2.
    /// The numbers change between macOS versions, but one kind of object only ever fills one of them.
    private func family(_ base: String) -> [String] {
        values.keys.filter { $0.hasPrefix(base) && $0.dropFirst(base.count).allSatisfy(\.isNumber) }.sorted()
    }
    func familyInt(_ base: String) -> Int64? { family(base).lazy.compactMap(int).first }
    func familyText(_ base: String) -> String? { family(base).lazy.compactMap(text).first }
    func familyBlob(_ base: String) -> Data? { family(base).lazy.compactMap(blob).first }
    /// Core Data counts seconds from 2001. Nil for no date.
    func familyDate(_ base: String) -> Int64? { family(base).lazy.compactMap(double).first.flatMap(Self.milliseconds) }
    func date(_ c: String) -> Int64? { double(c).flatMap(Self.milliseconds) }
    private static func milliseconds(_ d: Double) -> Int64? { abs(d) < 1e11 ? Int64((d + 978_307_200) * 1000) : nil }

    /// Every original field, so a parsing mistake can be repaired later without the source. `without` is kept elsewhere.
    func json(without: Set<String> = []) -> String {
        var object: [String: Any] = [:]
        for (k, v) in values where !without.contains(k) {
            switch v {
            case .null: continue
            case .int(let x): object[k] = x
            case .real(let x): if x.isFinite { object[k] = x }
            case .text(let s): object[k] = s
            case .blob(let d): object[k] = ["base64": d.base64EncodedString()]
            }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}
