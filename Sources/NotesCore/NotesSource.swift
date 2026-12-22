import CryptoKit
import Foundation

/// One note as Notes has it now.
struct SourceNote {
    let uuid: String, accountID: String, account: String, folder: String
    let title: String, createdAt, modifiedAt: Int64?
    let isPinned: Bool, isLocked: Bool, isInTrash: Bool, isPurged: Bool
    /// Nil: listed by iCloud, but not downloaded to this Mac yet.
    let body: Data?
    let attachments: [NoteAttachment]
    /// Words Notes found in pictures and handwriting.
    let foundText: String
    let raw: String
    /// The same as long as nothing that could matter has changed. Saves reading the note again.
    let stamp: String
}

/// Reads the Notes database. Opens it read-only and never writes.
///
/// The layout is undocumented. `checkLayout` stops a check before it touches the archive if something essential is gone.
/// The column names were checked against the empty database model that macOS 27 itself ships (see `LayoutTests`).
final class NotesSource {
    private let source: SourceDatabase
    private var db: Database { source.db }
    private var kinds: [String: Int64] = [:]

    static let required = [
        "Z_PRIMARYKEY": ["Z_ENT", "Z_NAME"],
        "ZICNOTEDATA": ["ZNOTE", "ZDATA"],
        "ZICCLOUDSYNCINGOBJECT": ["Z_PK", "Z_ENT", "ZIDENTIFIER", "ZTITLE1", "ZTITLE2", "ZMODIFICATIONDATE1", "ZFOLDER", "ZPARENT", "ZNAME", "ZNOTE", "ZMEDIA",
                                  "ZFILENAME", "ZTYPEUTI", "ZMARKEDFORDELETION", "ZISPASSWORDPROTECTED", "ZMERGEABLEDATA1", "ZPARENTATTACHMENT"],
    ]
    static let requiredKinds = ["ICNote", "ICFolder", "ICAccount", "ICAttachment", "ICMedia"]

    init(path: String) throws { source = try SourceDatabase(path: path) }

    func checkLayout() throws {
        try source.require(Self.required)
        kinds = try source.entities()
        let missing = Self.requiredKinds.filter { kinds[$0] == nil }
        guard missing.isEmpty else { throw ArchiveError.unsupportedSource(missing: missing) }
    }

    private func each(_ kind: String, _ body: (SourceRow) throws -> Void) throws {
        guard let number = kinds[kind] else { return }
        try db.each("SELECT * FROM ZICCLOUDSYNCINGOBJECT WHERE Z_ENT = ? ORDER BY Z_PK", [.int(number)]) { try body(SourceRow($0)) }
    }

    struct Contents {
        var notes: [SourceNote] = []
        /// The accounts this Mac has now.
        var accounts = Set<String>()
    }

    func read() throws -> Contents {
        var out = Contents(), accounts: [Int64: (id: String, name: String)] = [:]
        try each("ICAccount") { r in
            guard let pk = r.int("Z_PK") else { return }
            accounts[pk] = (r.text("ZIDENTIFIER") ?? "", r.text("ZNAME") ?? "Notes")
        }
        struct Folder { let name: String, parent: Int64?, isTrash: Bool }
        var folders: [Int64: Folder] = [:]
        try each("ICFolder") { r in
            guard let pk = r.int("Z_PK") else { return }
            folders[pk] = Folder(name: r.text("ZTITLE2") ?? "", parent: r.int("ZPARENT"), isTrash: r.int("ZFOLDERTYPE") == 1 || r.text("ZIDENTIFIER")?.hasPrefix("TrashFolder") == true)
        }
        func path(_ pk: Int64?) -> String {
            var names: [String] = [], next = pk
            // The limit also ends a loop, should the data ever have one.
            while let id = next, let f = folders[id], names.count < 50 { if !f.name.isEmpty { names.insert(f.name, at: 0) }; next = f.parent }
            return names.joined(separator: " / ")
        }

        var media: [Int64: SourceRow] = [:]
        try each("ICMedia") { if let pk = $0.int("Z_PK") { media[pk] = $0 } }
        // Attachments point at their parent by row number.
        var rows: [Int64: SourceRow] = [:]
        try each("ICAttachment") { if let pk = $0.int("Z_PK"), !$0.isTrue("ZMARKEDFORDELETION") { rows[pk] = $0 } }
        var byNote: [Int64: [SourceRow]] = [:]
        for (_, r) in rows.sorted(by: { $0.key < $1.key }) {
            var note = r.int("ZNOTE"), parent = r.int("ZPARENTATTACHMENT"), steps = 0
            while note == nil, let p = parent.flatMap({ rows[$0] }), steps < 20 { (note, parent, steps) = (p.int("ZNOTE"), p.int("ZPARENTATTACHMENT"), steps + 1) }
            if let note { byNote[note, default: []].append(r) }
        }
        try each("ICInlineAttachment") { r in if let n = r.familyInt("ZNOTE"), !r.isTrue("ZMARKEDFORDELETION") { byNote[n, default: []].append(r) } }

        let body = try db.prepare("SELECT ZDATA FROM ZICNOTEDATA WHERE ZNOTE = ? AND ZDATA IS NOT NULL ORDER BY Z_PK LIMIT 1")
        var used = Set<String>()
        try each("ICNote") { r in
            guard let pk = r.int("Z_PK"), let id = r.text("ZIDENTIFIER") else { return }
            try body.bind([.int(pk)])
            let data = try body.step() ? body.blob(0) : nil
            body.reset()
            let account = r.familyInt("ZACCOUNT").flatMap { accounts[$0] } ?? ("", "Notes"), isLocked = r.isTrue("ZISPASSWORDPROTECTED")
            // A locked note's attachments are locked as well.
            let attachments = isLocked ? [] : (byNote[pk] ?? []).compactMap { a in
                attachment(a, media: a.int("ZMEDIA").flatMap { media[$0] }, parent: a.familyInt("ZPARENTATTACHMENT").flatMap { rows[$0]?.text("ZIDENTIFIER") }, account: account.id)
            }
            let found = (byNote[pk] ?? []).filter { _ in !isLocked }.flatMap { a in ["ZOCRSUMMARY", "ZHANDWRITINGSUMMARY", "ZADDITIONALINDEXABLETEXT"].compactMap { a.text($0) } }.joined(separator: "\n")
            let title = r.text("ZTITLE1") ?? ""
            let folder = r.int("ZFOLDER")
            // Normally unique. If two accounts hold the same shared note, both are kept.
            let uuid = used.insert(id).inserted ? id : account.id + "/" + id
            used.insert(uuid)
            out.notes.append(SourceNote(
                uuid: uuid, accountID: account.id, account: account.name, folder: path(folder), title: title,
                createdAt: r.familyDate("ZCREATIONDATE"), modifiedAt: r.familyDate("ZMODIFICATIONDATE"), isPinned: r.isTrue("ZISPINNED"), isLocked: isLocked,
                isInTrash: folder.flatMap { folders[$0]?.isTrash } ?? false, isPurged: r.isTrue("ZMARKEDFORDELETION"),
                body: data, attachments: attachments, foundText: found, raw: r.json(),
                stamp: Self.stamp(data, isLocked ? title : "", isLocked, attachments, isLocked ? [] : (byNote[pk] ?? []).compactMap(Self.paperDate))))
        }
        out.accounts = Set(accounts.values.map(\.id))
        try source.finish()
        return out
    }

    // MARK: Attachments

    private func attachment(_ r: SourceRow, media: SourceRow?, parent: String?, account: String) -> NoteAttachment? {
        guard let id = r.text("ZIDENTIFIER") else { return nil }
        let uti = r.familyText("ZTYPEUTI") ?? "", kind = NoteAttachment.kind(uti), base = "Accounts/\(Self.part(account))/"
        var files: [NoteFile] = []
        func add(_ role: NoteFile.Role, _ name: String, _ places: [String?]) {
            files.append(NoteFile(id: 0, role: role, name: name, sha256: nil, size: 0, problem: nil, places: places.compactMap { $0 }))
        }
        let own = Self.part(id)
        if let media, let mediaID = media.text("ZIDENTIFIER") {
            let name = Self.part(media.text("ZFILENAME") ?? mediaID), folder = "Media/\(Self.part(mediaID))/", generation = media.familyText("ZGENERATION").map { Self.part($0) + "/" }
            add(.media, name, [generation.map { base + folder + $0 + name }, base + folder + name, generation.map { folder + $0 + name }, folder + name])
        } else if kind == .drawing {
            let g = r.text("ZFALLBACKIMAGEGENERATION").map(Self.part), types = ["jpg", "jpeg", "png", "heic"]
            add(.preview, "Drawing", types.flatMap { t in [g.map { "\(base)FallbackImages/\(own)/\($0)/FallbackImage.\(t)" }] } + types.map { "\(base)FallbackImages/\(own).\($0)" })
        } else if uti.hasPrefix("com.apple.paper.doc") {
            add(.preview, "Scan.pdf", [r.text("ZFALLBACKPDFGENERATION").map { "\(base)FallbackPDFs/\(own)/\(Self.part($0))/FallbackPDF.pdf" }, "\(base)FallbackPDFs/\(own).pdf"])
        }
        if uti.hasPrefix("com.apple.paper") {
            add(.original, "Handwriting", [r.text("ZPAPERBUNDLEGENERATION").map { "\(base)Paper/Bundles/\(own)/\(Self.part($0))" }, "\(base)Paper/Bundles/\(own).bundle"])
        }
        let label: String = switch kind {
        case .table: "Table"
        case .drawing: "Drawing"
        case .scan: "Scan"
        case .link: r.text("ZTITLE") ?? ""
        case .inline: ""
        case .file: files.first?.name ?? r.text("ZTITLE") ?? "Attachment"
        }
        return NoteAttachment(uuid: id, parent: parent, uti: uti, name: r.text("ZUSERTITLE") ?? label, url: r.text("ZURLSTRING"),
                              altText: kind == .inline ? r.text("ZALTTEXT") ?? "" : nil, data: r.familyBlob("ZMERGEABLEDATA"), files: files,
                              raw: r.json(without: Set(r.values.keys.filter { $0.hasPrefix("ZMERGEABLEDATA") && $0.dropFirst(14).allSatisfy(\.isNumber) })))
    }

    /// Names in a shared note come from other people, so they must not lead out of the Notes folder.
    private static func part(_ s: String) -> String {
        let name = s.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "\0", with: "_")
        return name == ".." || name == "." || name.isEmpty ? "_" : name
    }

    /// Handwriting is edited in files beside the database, so only its date tells that it may have changed.
    private static func paperDate(_ r: SourceRow) -> String? {
        guard r.familyText("ZTYPEUTI")?.hasPrefix("com.apple.paper") == true else { return nil }
        return "\(r.text("ZIDENTIFIER") ?? "") \(r.familyDate("ZMODIFICATIONDATE") ?? 0)"
    }

    private static func stamp(_ body: Data?, _ title: String, _ isLocked: Bool, _ attachments: [NoteAttachment], _ paperDates: [String]) -> String {
        var h = SHA256()
        func add(_ d: Data?) { h.update(data: Data("\(d?.count ?? -1):".utf8)); if let d { h.update(data: d) } }
        add(body); add(Data(title.utf8)); add(Data([isLocked ? 1 : 0]))
        for a in attachments {
            for s in [a.uuid, a.parent, a.uti, a.name, a.url, a.altText] + a.files.map(\.places.first) { add(s.map { Data($0.utf8) }) }
            add(a.data)
        }
        for d in paperDates { add(Data(d.utf8)) }
        return hex(h.finalize())
    }
}
