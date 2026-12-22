import Foundation

/// Reads the Voice Memos database. Opens it read-only and never writes.
final class VoiceMemosSource {
    struct Memo {
        let uuid: String, name: String, folder: String, recordedAt: Int64, duration: Double
        /// The audio file, relative to the Recordings folder. Nil if none is listed.
        let path: String?
        let isInTrash: Bool, raw: String
    }

    static let required = ["ZCLOUDRECORDING": ["ZUNIQUEID", "ZDATE", "ZDURATION", "ZPATH"]]

    static func read(path: String) throws -> [Memo] {
        let source = try SourceDatabase(path: path), db = source.db
        try source.require(required)
        guard try !db.columns(of: "ZCLOUDRECORDING").isDisjoint(with: ["ZENCRYPTEDTITLE", "ZCUSTOMLABEL"]) else {
            throw ArchiveError.unsupportedSource(missing: ["ZCLOUDRECORDING.ZENCRYPTEDTITLE"])
        }
        var folders: [Int64: String] = [:]
        if try db.columns(of: "ZFOLDER").isSuperset(of: ["Z_PK", "ZENCRYPTEDNAME"]) {
            try db.each("SELECT Z_PK, ZENCRYPTEDNAME FROM ZFOLDER") { folders[$0.int(0)] = $0.text(1) }
        }
        let out = try db.rows("SELECT * FROM ZCLOUDRECORDING ORDER BY ZDATE, Z_PK") { s -> Memo? in
            let r = SourceRow(s)
            guard let id = r.text("ZUNIQUEID") ?? r.text("ZPATH") else { return nil }
            // The older label holds a date in computer form while a recording has no name.
            let label = r.text("ZCUSTOMLABEL").flatMap { ISO8601DateFormatter().date(from: $0) == nil ? $0 : nil }
            let file = r.text("ZPATH").map { ($0 as NSString).lastPathComponent }
            return Memo(uuid: id, name: r.text("ZENCRYPTEDTITLE") ?? label ?? "New Recording", folder: r.int("ZFOLDER").flatMap { folders[$0] } ?? "",
                        recordedAt: r.date("ZDATE") ?? 0, duration: r.double("ZDURATION") ?? 0, path: file, isInTrash: r.values["ZEVICTIONDATE"] != nil, raw: r.json())
        }.compactMap { $0 }
        try source.finish()
        return out
    }
}
