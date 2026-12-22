import NotesCore
import Foundation

/// Builds a made-up home folder with a Notes and a Voice Memos database, laid out like Apple's on macOS 27.
/// Use it instead of real data, always.
public final class Fixture {
    public let home: URL
    public private(set) var notes: Database!, memos: Database!
    public var paths: SourcePaths { SourcePaths(home: home.path) }
    public var notesFolder: URL { home.appendingPathComponent("Library/Group Containers/group.com.apple.notes") }
    public var recordings: URL { home.appendingPathComponent("Library/Group Containers/group.com.apple.VoiceMemos.shared/Recordings") }
    /// Seconds since 2001. Every change moves it on.
    public var clock = 820_000_000.0
    /// Core Data numbers its kinds of objects. These are the numbers of macOS 27.
    static let kinds = ["ICAttachment": 5, "ICInlineAttachment": 9, "ICMedia": 11, "ICNote": 12, "ICAccount": 14, "ICFolder": 15]
    public static let accountID = "ACCOUNT-1"

    public init(at home: URL) throws {
        self.home = home
        for f in [notesFolder, recordings] { try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true) }
        try open()
        try notes.execute("""
            PRAGMA journal_mode = WAL;
            CREATE TABLE Z_PRIMARYKEY (Z_ENT INTEGER PRIMARY KEY, Z_NAME VARCHAR, Z_SUPER INTEGER, Z_MAX INTEGER);
            CREATE TABLE ZICNOTEDATA (Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER, ZNOTE INTEGER, ZCRYPTOINITIALIZATIONVECTOR BLOB, ZCRYPTOTAG BLOB, ZDATA BLOB);
            CREATE TABLE ZICCLOUDSYNCINGOBJECT (
              Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER, ZCRYPTOITERATIONCOUNT INTEGER, ZHASMISSINGKEYCHAINITEM INTEGER, ZISPASSWORDPROTECTED INTEGER,
              ZISRECOVERINGFROMTRASH INTEGER, ZISSHAREDIRTY INTEGER, ZMARKEDFORDELETION INTEGER, ZMINIMUMSUPPORTEDNOTESVERSION INTEGER, ZNEEDSINITIALFETCHFROMCLOUD
              INTEGER, ZNEEDSTOBEFETCHEDFROMCLOUD INTEGER, ZNEEDSTOFETCHUSERSPECIFICRECORDASSETS INTEGER, ZNEEDSTOSAVEUSERSPECIFICRECORD INTEGER,
              ZNEEDSTOUPDATEUSERSPECIFICRECORDREFERENCEACTIONS INTEGER, ZCLOUDSTATE INTEGER, ZINVITATION INTEGER, ZLOCKEDNOTESMODE INTEGER, ZSUPPORTSV1NEO INTEGER,
              ZACCOUNT INTEGER, ZCHECKEDFORLOCATION INTEGER, ZDIDRUNPAPERFORMDETECTION INTEGER, ZFILESIZE INTEGER, ZHANDWRITINGSUMMARYVERSION INTEGER,
              ZHASMARKUPDATA INTEGER, ZHASPAPERFORM INTEGER, ZIMAGECLASSIFICATIONSUMMARYVERSION INTEGER, ZIMAGEFILTERTYPE INTEGER, ZNEEDSINITIALRELATIONSHIPSETUP
              INTEGER, ZNEEDSTRANSCRIPTION INTEGER, ZOCRSUMMARYVERSION INTEGER, ZORIENTATION INTEGER, ZSECTION INTEGER, ZURLEXPIRED INTEGER, ZACCOUNT1 INTEGER,
              ZLOCATION INTEGER, ZMEDIA INTEGER, ZNOTE INTEGER, ZNOTEUSINGTITLEFORNOTETITLE INTEGER, ZPARENTATTACHMENT INTEGER, ZAPPEARANCETYPE INTEGER,
              ZSCALEWHENDRAWING INTEGER, ZVERSION INTEGER, ZVERSIONOUTOFDATE INTEGER, ZATTACHMENT INTEGER, ZSTATE INTEGER, ZACCOUNT2 INTEGER, ZACCOUNT3 INTEGER,
              ZMENTIONNOTIFICATIONATTEMPTCOUNT INTEGER, ZMENTIONNOTIFICATIONSTATE INTEGER, ZACCOUNT4 INTEGER, ZNOTE1 INTEGER, ZPARENTATTACHMENT1 INTEGER, ZTYPE
              INTEGER, ZACCOUNT5 INTEGER, ZACCOUNT6 INTEGER, ZATTACHMENT1 INTEGER, ZATTACHMENTVIEWTYPE INTEGER, ZHASCHECKLIST INTEGER, ZHASCHECKLISTINPROGRESS
              INTEGER, ZHASEMPHASIS INTEGER, ZHASSYSTEMTEXTATTACHMENTS INTEGER, ZISPINNED INTEGER, ZISSYSTEMPAPER INTEGER, ZLEGACYNOTEWASPLAINTEXT INTEGER,
              ZNOTEHASCHANGES INTEGER, ZPAPERSTYLETYPE INTEGER, ZPREFERREDBACKGROUNDTYPE INTEGER, ZACCOUNT7 INTEGER, ZFOLDER INTEGER, ZNOTEDATA INTEGER,
              ZTITLESOURCEATTACHMENT INTEGER, ZDATEHEADERSTYPE INTEGER, ZSORTORDER INTEGER, ZOWNER INTEGER, ZACCOUNTTYPE INTEGER, ZDIDCHOOSETOMIGRATE INTEGER,
              ZDIDFINISHMIGRATION INTEGER, ZDIDMIGRATEONMAC INTEGER, ZSERVERSIDEUPDATETASKFAILURECOUNT INTEGER, ZSTOREDATASEPARATELY INTEGER, ZACCOUNTDATA INTEGER,
              ZCUSTOMNOTESORTTYPEVALUE INTEGER, ZFOLDERTYPE INTEGER, ZIMPORTEDFROMLEGACY INTEGER, ZACCOUNT8 INTEGER, ZPARENT INTEGER, ZCREATIONDATE TIMESTAMP,
              ZCROPPINGQUADBOTTOMLEFTX FLOAT, ZCROPPINGQUADBOTTOMLEFTY FLOAT, ZCROPPINGQUADBOTTOMRIGHTX FLOAT, ZCROPPINGQUADBOTTOMRIGHTY FLOAT,
              ZCROPPINGQUADTOPLEFTX FLOAT, ZCROPPINGQUADTOPLEFTY FLOAT, ZCROPPINGQUADTOPRIGHTX FLOAT, ZCROPPINGQUADTOPRIGHTY FLOAT, ZDURATION FLOAT,
              ZMODIFICATIONDATE TIMESTAMP, ZORIGINX FLOAT, ZORIGINY FLOAT, ZPREVIEWUPDATEDATE TIMESTAMP, ZSIZEHEIGHT FLOAT, ZSIZEWIDTH FLOAT, ZHEIGHT FLOAT,
              ZMODIFIEDDATE TIMESTAMP, ZSCALE FLOAT, ZWIDTH FLOAT, ZSTATEMODIFICATIONDATE TIMESTAMP, ZCREATIONDATE1 TIMESTAMP, ZCREATIONDATE2 TIMESTAMP,
              ZMODIFICATIONDATEATIMPORT TIMESTAMP, ZCREATIONDATE3 TIMESTAMP, ZFOLDERMODIFICATIONDATE TIMESTAMP, ZLASTACTIVITYRECENTUPDATESVIEWEDDATE TIMESTAMP,
              ZLASTACTIVITYSUMMARYVIEWEDDATE TIMESTAMP, ZLASTATTRIBUTIONSVIEWEDDATE TIMESTAMP, ZLASTNOTIFIEDDATE TIMESTAMP, ZLASTOPENEDDATE TIMESTAMP,
              ZLASTVIEWEDMODIFICATIONDATE TIMESTAMP, ZLEGACYMODIFICATIONDATEATIMPORT TIMESTAMP, ZMODIFICATIONDATE1 TIMESTAMP, ZLASTSYNCDATE TIMESTAMP,
              ZCUSTOMNOTESORTTYPEMODIFICATIONDATE TIMESTAMP, ZDATEFORLASTTITLEMODIFICATION TIMESTAMP, ZPARENTMODIFICATIONDATE TIMESTAMP, ZIDENTIFIER VARCHAR,
              ZORIGINALCLOUDIDENTIFIER VARCHAR, ZPASSWORDHINT VARCHAR, ZZONEOWNERNAME VARCHAR, ZADDITIONALINDEXABLETEXT VARCHAR, ZFALLBACKIMAGEGENERATION VARCHAR,
              ZFALLBACKPDFGENERATION VARCHAR, ZFALLBACKSUBTITLEIOS VARCHAR, ZFALLBACKSUBTITLEMAC VARCHAR, ZFALLBACKTITLE VARCHAR, ZHANDWRITINGSUMMARY VARCHAR,
              ZIMAGECLASSIFICATIONSUMMARY VARCHAR, ZOCRSUMMARY VARCHAR, ZPAPERBUNDLEGENERATION VARCHAR, ZREMOTEFILEURLSTRING VARCHAR, ZSUMMARY VARCHAR, ZTITLE
              VARCHAR, ZTYPEUTI VARCHAR, ZURLSTRING VARCHAR, ZUSERTITLE VARCHAR, ZGENERATION VARCHAR, ZDEVICEIDENTIFIER VARCHAR, ZDISPLAYTEXT VARCHAR,
              ZSTANDARDIZEDCONTENT VARCHAR, ZALTTEXT VARCHAR, ZTOKENCONTENTIDENTIFIER VARCHAR, ZTYPEUTI1 VARCHAR, ZCONTENTHASHATIMPORT VARCHAR, ZFILENAME VARCHAR,
              ZGENERATION1 VARCHAR, ZHOSTAPPLICATIONIDENTIFIER VARCHAR, ZLEGACYCONTENTHASHATIMPORT VARCHAR, ZLEGACYIMPORTDEVICEIDENTIFIER VARCHAR,
              ZLEGACYMANAGEDOBJECTIDURIREPRESENTATION VARCHAR, ZSELECTEDINKCOLORSTRING VARCHAR, ZSELECTEDINKIDENTIFIER VARCHAR, ZSNIPPET VARCHAR,
              ZTHUMBNAILATTACHMENTIDENTIFIER VARCHAR, ZTITLE1 VARCHAR, ZWIDGETSNIPPET VARCHAR, ZACCOUNTNAMEFORACCOUNTLISTSORTING VARCHAR, ZNESTEDTITLEFORSORTING
              VARCHAR, ZNAME VARCHAR, ZSERVERSIDEUPDATETASKLASTATTEMPTEDBUILD VARCHAR, ZSERVERSIDEUPDATETASKLASTATTEMPTEDVERSION VARCHAR,
              ZSERVERSIDEUPDATETASKLASTCOMPLETEDBUILD VARCHAR, ZSERVERSIDEUPDATETASKLASTCOMPLETEDVERSION VARCHAR, ZUSERRECORDNAME VARCHAR, ZSMARTFOLDERQUERYJSON
              VARCHAR, ZTITLE2 VARCHAR, ZATTRIBUTEDSNIPPET BLOB, ZATTRIBUTEDTITLE BLOB, ZREPLICAIDTOBUNDLEIDENTIFIER BLOB, ZACTIVITYEVENTSDATA BLOB,
              ZASSETCRYPTOINITIALIZATIONVECTOR BLOB, ZASSETCRYPTOTAG BLOB, ZCRYPTOINITIALIZATIONVECTOR BLOB, ZCRYPTOSALT BLOB, ZCRYPTOTAG BLOB, ZCRYPTOWRAPPEDKEY
              BLOB, ZENCRYPTEDVALUESJSON BLOB, ZREPLICAIDTONOTESVERSIONDATA BLOB, ZSERVERRECORDDATA BLOB, ZSERVERSHAREDATA BLOB, ZUNAPPLIEDENCRYPTEDRECORDDATA BLOB,
              ZUSERSPECIFICSERVERRECORDDATA BLOB, ZCRYPTOPASSPHRASEVERIFIER BLOB, ZMERGEABLEDATA BLOB, ZFALLBACKIMAGECRYPTOINITIALIZATIONVECTOR BLOB,
              ZFALLBACKIMAGECRYPTOTAG BLOB, ZFALLBACKPDFCRYPTOINITIALIZATIONVECTOR BLOB, ZFALLBACKPDFCRYPTOTAG BLOB, ZLINKPRESENTATIONARCHIVEDMETADATA BLOB,
              ZMARKUPMODELDATA BLOB, ZMERGEABLEDATA1 BLOB, ZMERGEABLEPREFERREDVIEWSIZE BLOB, ZMETADATADATA BLOB, ZSYNAPSEDATA BLOB, ZTEMPORARYTRANSCRIPTDATA BLOB,
              ZCRYPTOMETADATAINITIALIZATIONVECTOR BLOB, ZCRYPTOMETADATATAG BLOB, ZENCRYPTEDMETADATA BLOB, ZMETADATA BLOB, ZLASTNOTIFIEDTIMESTAMPDATA BLOB,
              ZLASTVIEWEDTIMESTAMPDATA BLOB, ZOUTLINESTATEDATA BLOB, ZREPLICAIDTOUSERIDDICTDATA BLOB, ZCRYPTOVERIFIER BLOB, ZSERVERSIDEUPDATETASKCONTINUATIONTOKEN
              BLOB, ZMERGEABLEDATA2 BLOB);
            """)
        for (name, n) in Self.kinds { try notes.run("INSERT INTO Z_PRIMARYKEY VALUES (?, ?, 3, 0)", .int(Int64(n)), .text(name)) }
        try memos.execute("""
            PRAGMA journal_mode = WAL;
            CREATE TABLE ZCLOUDRECORDING (Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER, ZAUDIOFUTUREFLAGS INTEGER, ZFLAGS INTEGER, ZSHAREDFLAGS INTEGER, ZSILENCEREMOVERENABLED
              INTEGER, ZSKIPSILENCEENABLED INTEGER, ZSTUDIOMIXENABLED INTEGER, ZFOLDER INTEGER, ZDATE TIMESTAMP, ZDURATION FLOAT, ZEVICTIONDATE TIMESTAMP,
              ZLOCALDURATION FLOAT, ZMTLAYERMIX FLOAT, ZPLAYBACKPOSITION FLOAT, ZPLAYBACKRATE FLOAT, ZPLAYBACKSPEED FLOAT, ZSTUDIOMIXLEVEL FLOAT, ZCUSTOMLABEL
              VARCHAR, ZCUSTOMLABELFORSORTING VARCHAR, ZENCRYPTEDTITLE VARCHAR, ZPATH VARCHAR, ZUNIQUEID VARCHAR, ZAUDIOFUTUREUUIDS BLOB, ZAUDIODIGEST BLOB,
              ZAUDIOFUTURE BLOB, ZMTAUDIOFUTURE BLOB, ZVERSIONEDAUDIOFUTURE BLOB);
            CREATE TABLE ZFOLDER (Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER, ZCOUNTOFRECORDINGS INTEGER, ZRANK INTEGER, ZENCRYPTEDNAME VARCHAR, ZUUID VARCHAR);
            """)
        try account(Self.accountID, "iCloud")
        try folder("Notes")
    }

    /// Opens a made-up home that is there already.
    public init(existing home: URL) throws {
        self.home = home
        try open()
    }

    private func open() throws {
        notes = try Database(path: notesFolder.appendingPathComponent("NoteStore.sqlite").path)
        memos = try Database(path: recordings.appendingPathComponent("CloudRecordings.db").path)
    }

    /// As when Notes and Voice Memos have quit: no journal files beside the databases.
    public func closeApps() throws {
        for db in [notes!, memos!] { try db.execute("PRAGMA wal_checkpoint(TRUNCATE); PRAGMA journal_mode = DELETE; PRAGMA journal_mode = WAL;") }
        (notes, memos) = (nil, nil)
    }
    public func openApps() throws { try open() }

    // MARK: Notes

    @discardableResult private func insert(_ kind: String, _ values: [String: SQLValue]) throws -> Int64 {
        let names = values.keys.sorted()
        try notes.prepare("INSERT INTO ZICCLOUDSYNCINGOBJECT (Z_ENT, ZMARKEDFORDELETION, \(names.joined(separator: ", "))) VALUES (\(Self.kinds[kind]!), 0\(names.map { _ in ", ?" }.joined()))").run(names.map { values[$0]! })
        return notes.lastInsertID
    }
    private func pk(_ id: String) throws -> SQLValue { .int(try notes.integer("SELECT Z_PK FROM ZICCLOUDSYNCINGOBJECT WHERE ZIDENTIFIER = ?", .text(id))) }
    public func set(_ id: String, _ column: String, _ value: SQLValue) throws { try notes.run("UPDATE ZICCLOUDSYNCINGOBJECT SET \(column) = ? WHERE ZIDENTIFIER = ?", value, .text(id)) }
    private func tick() -> SQLValue { clock += 60; return .real(clock) }

    public func account(_ id: String, _ name: String) throws { try insert("ICAccount", ["ZIDENTIFIER": .text(id), "ZNAME": .text(name)]) }

    /// The name is the ID too. "TrashFolder" is Recently Deleted.
    public func folder(_ name: String, in parent: String? = nil) throws {
        try insert("ICFolder", ["ZIDENTIFIER": .text(name), "ZTITLE2": .text(name == "TrashFolder" ? "Recently Deleted" : name), "ZFOLDERTYPE": .int(name == "TrashFolder" ? 1 : 0),
                                "ZPARENT": try parent.map { try pk($0) } ?? .null, "ZACCOUNT8": try pk(Self.accountID)])
    }

    public func note(_ id: String, _ pieces: [AppleData.Piece], in folder: String = "Notes", account: String = accountID, pinned: Bool = false) throws {
        let time = tick()
        let n = try insert("ICNote", ["ZIDENTIFIER": .text(id), "ZTITLE1": .text(title(pieces)), "ZFOLDER": try pk(folder), "ZACCOUNT7": try pk(account), "ZCREATIONDATE3": time, "ZMODIFICATIONDATE1": time,
                                      "ZISPINNED": .int(pinned ? 1 : 0), "ZISPASSWORDPROTECTED": .int(0)])
        try notes.run("INSERT INTO ZICNOTEDATA (Z_ENT, ZNOTE, ZDATA) VALUES (19, ?, ?)", .int(n), .blob(AppleData.note(pieces)))
    }
    private func title(_ pieces: [AppleData.Piece]) -> String { pieces.first.map { $0.text.trimmingCharacters(in: .newlines) } ?? "" }

    public func edit(_ id: String, _ pieces: [AppleData.Piece], churn: Int = 0) throws {
        try data(id, AppleData.note(pieces, churn: churn))
        try set(id, "ZTITLE1", .text(title(pieces)))
        try touch(id)
    }
    public func data(_ id: String, _ d: Data?) throws { try notes.run("UPDATE ZICNOTEDATA SET ZDATA = ? WHERE ZNOTE = ?", d.map { .blob($0) } ?? .null, try pk(id)) }
    /// Only the date changes.
    public func touch(_ id: String) throws { try set(id, "ZMODIFICATIONDATE1", tick()) }
    public func move(_ id: String, to folder: String) throws { try set(id, "ZFOLDER", pk(folder)) }
    public func remove(_ id: String) throws {
        try notes.run("DELETE FROM ZICNOTEDATA WHERE ZNOTE = ?", pk(id))
        try notes.run("DELETE FROM ZICCLOUDSYNCINGOBJECT WHERE ZIDENTIFIER = ?", .text(id))
    }
    /// A locked note holds data only Apple's password opens.
    public func lock(_ id: String, title: String, secret: Int = 1) throws {
        try data(id, Data((0..<200).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ secret &* 91) }))
        for (c, v) in ["ZISPASSWORDPROTECTED": SQLValue.int(1), "ZTITLE1": .text(title), "ZCRYPTOITERATIONCOUNT": .int(20_000)] { try set(id, c, v) }
    }

    // MARK: Attachments

    private func attach(_ id: String, _ uti: String, to note: String, _ more: [String: SQLValue] = [:]) throws {
        let time = tick()
        try insert("ICAttachment", ["ZIDENTIFIER": .text(id), "ZTYPEUTI": .text(uti), "ZNOTE": try pk(note), "ZACCOUNT1": try pk(Self.accountID), "ZCREATIONDATE": time, "ZMODIFICATIONDATE": time].merging(more) { $1 })
    }
    public func write(_ data: Data, _ place: String) throws {
        let url = notesFolder.appendingPathComponent(place)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }
    private var base: String { "Accounts/\(Self.accountID)/" }

    /// `data` nil: the file is still in iCloud.
    public func file(_ id: String, _ uti: String, on note: String, name: String, data: Data?, generation: String = "1_GEN", parent: String? = nil, found: String? = nil) throws {
        let media = try insert("ICMedia", ["ZIDENTIFIER": .text("MEDIA-" + id), "ZFILENAME": .text(name), "ZGENERATION1": .text(generation), "ZACCOUNT6": try pk(Self.accountID)])
        try attach(id, uti, to: note, ["ZMEDIA": .int(media), "ZPARENTATTACHMENT": try parent.map { try pk($0) } ?? .null, "ZOCRSUMMARY": found.map { .text($0) } ?? .null])
        if let data { try write(data, mediaPlace(id, name, generation)) }
    }
    public func mediaPlace(_ id: String, _ name: String, _ generation: String = "1_GEN") -> String { "\(base)Media/MEDIA-\(id)/\(generation)/\(name)" }
    /// Notes writes a file to a new place each time.
    public func rewriteFile(_ id: String, name: String, data: Data, generation: String) throws {
        try? FileManager.default.removeItem(at: notesFolder.appendingPathComponent("\(base)Media/MEDIA-\(id)"))
        try set("MEDIA-" + id, "ZGENERATION1", .text(generation))
        try write(data, mediaPlace(id, name, generation))
    }
    public func table(_ id: String, on note: String, _ rows: [[String]]) throws { try attach(id, "com.apple.notes.table", to: note, ["ZMERGEABLEDATA1": .blob(AppleData.table(rows))]) }
    public func link(_ id: String, on note: String, _ url: String, title: String) throws { try attach(id, "public.url", to: note, ["ZURLSTRING": .text(url), "ZTITLE": .text(title)]) }
    public func scan(_ id: String, on note: String, pages: [(id: String, data: Data)], title: String? = nil) throws {
        try attach(id, "com.apple.notes.gallery", to: note, ["ZMERGEABLEDATA1": .blob(AppleData.scan(pages: pages.map(\.id))), "ZUSERTITLE": title.map { .text($0) } ?? .null])
        for p in pages.reversed() { try file(p.id, "public.jpeg", on: note, name: p.id + ".jpg", data: p.data, parent: id) }
    }
    /// Handwriting as newer macOS versions keep it: a picture, and Apple's own data in a folder.
    public func drawing(_ id: String, on note: String, picture: Data, generation: String = "1_DRAW") throws {
        try attach(id, "com.apple.paper", to: note, ["ZFALLBACKIMAGEGENERATION": .text(generation)])
        try write(picture, "\(base)FallbackImages/\(id)/\(generation)/FallbackImage.png")
        try write(Data("strokes".utf8), "\(base)Paper/Bundles/\(id).bundle/Data/strokes")
        try write(Data("info".utf8), "\(base)Paper/Bundles/\(id).bundle/info")
    }
    public func redraw(_ id: String, picture: Data, generation: String) throws {
        try set(id, "ZFALLBACKIMAGEGENERATION", .text(generation))
        try write(picture, "\(base)FallbackImages/\(id)/\(generation)/FallbackImage.png")
    }
    public func tag(_ id: String, on note: String, _ text: String) throws {
        try insert("ICInlineAttachment", ["ZIDENTIFIER": .text(id), "ZTYPEUTI1": .text("com.apple.notes.inlinetextattachment.hashtag"), "ZALTTEXT": .text(text), "ZNOTE1": try pk(note)])
    }

    // MARK: Voice memos

    public func memo(_ id: String, name: String, seconds: Double, audio: Data?, folder: String? = nil) throws {
        clock += 60
        var number = SQLValue.null
        if let folder {
            try memos.run("INSERT INTO ZFOLDER (ZENCRYPTEDNAME, ZUUID) SELECT ?1, ?1 WHERE NOT EXISTS (SELECT 1 FROM ZFOLDER WHERE ZUUID = ?1)", .text(folder))
            number = .int(try memos.integer("SELECT Z_PK FROM ZFOLDER WHERE ZUUID = ?", .text(folder)))
        }
        try memos.run("INSERT INTO ZCLOUDRECORDING (Z_ENT, ZUNIQUEID, ZENCRYPTEDTITLE, ZCUSTOMLABEL, ZDATE, ZDURATION, ZPATH, ZFOLDER) VALUES (1,?,?,'2026-12-20T10:00:00Z',?,?,?,?)",
                      .text(id), .text(name), .real(clock), .real(seconds), .text(id + ".m4a"), number)
        if let audio { try audio.write(to: recordings.appendingPathComponent(id + ".m4a")) }
    }
    public func setMemo(_ id: String, _ column: String, _ value: SQLValue) throws { try memos.run("UPDATE ZCLOUDRECORDING SET \(column) = ? WHERE ZUNIQUEID = ?", value, .text(id)) }
    public func removeMemo(_ id: String) throws { try memos.run("DELETE FROM ZCLOUDRECORDING WHERE ZUNIQUEID = ?", .text(id)) }
}
