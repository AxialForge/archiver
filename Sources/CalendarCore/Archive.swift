import Darwin
import Foundation

/// One archive folder: `archive.db` (encrypted) and `archive.json` (its ID, not secret).
public final class Archive {
    public let folder: URL
    public let id: String
    public let db: Database
    let databaseKey: Data

    static let schemaVersion: Int64 = 1
    private static let info = "archive.json"

    /// Creates an archive and saves its key. Show `key.recoveryKey` to the user once.
    public static func create(at folder: URL, keyStore: (String) -> KeyStore) throws -> (archive: Archive, key: MasterKey) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch { throw ArchiveError.cannotWrite(folder.path) }
        guard !exists(at: folder), !FileManager.default.fileExists(atPath: folder.appendingPathComponent("archive.db").path)
        else { throw ArchiveError.archiveExists(folder.path) }
        let id = UUID().uuidString, key = MasterKey()
        try keyStore(id).save(key)
        // The ID is written before the database, so an interrupted setup can still be opened.
        do {
            try JSONSerialization.data(withJSONObject: ["id": id, "format": 1], options: [.sortedKeys])
                .write(to: folder.appendingPathComponent(info), options: .atomic)
        } catch { throw ArchiveError.cannotWrite(folder.path) }
        return (try Archive(folder: folder, id: id, key: key), key)
    }

    public static func exists(at folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(info).path)
    }

    public static func open(at folder: URL, keyStore: (String) -> KeyStore) throws -> Archive {
        let id = try archiveID(at: folder)
        guard let key = try keyStore(id).load() else { throw ArchiveError.keyMissing }
        return try Archive(folder: folder, id: id, key: key)
    }

    public static func open(at folder: URL, key: MasterKey) throws -> Archive {
        try Archive(folder: folder, id: archiveID(at: folder), key: key)
    }

    private static func archiveID(at folder: URL) throws -> String {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(info)),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let id = object["id"] as? String
        else { throw ArchiveError.notFound(folder.path) }
        return id
    }

    private init(folder: URL, id: String, key: MasterKey) throws {
        self.folder = folder
        self.id = id
        let path = folder.appendingPathComponent("archive.db").path
        databaseKey = key.databaseKey
        db = try Database(path: path, key: databaseKey)
        do { _ = try db.integer("SELECT COUNT(*) FROM sqlite_master") } catch let e as DatabaseError where e.code == 26 { // NOTADB
            throw ArchiveError.wrongKey
        }
        chmod(path, 0o600)
        try db.execute("PRAGMA journal_mode = WAL; PRAGMA synchronous = FULL; PRAGMA foreign_keys = ON")
        let version = try db.integer("PRAGMA user_version")
        guard version <= Self.schemaVersion else { throw ArchiveError.newerArchive(version) }
        if version < 1 { try db.transaction { try db.execute(Self.schema1 + "PRAGMA user_version = 1;") } }
        // Later formats: add `if version < 2 { ... }`. Never edit an older step once someone has a real archive.
    }

    /// One writer at a time, across processes. Released when dropped, or when the process dies.
    func lock() throws -> AnyObject {
        final class Lock { let fd: Int32; init(_ fd: Int32) { self.fd = fd }; deinit { close(fd) } }
        let fd = openForLock(folder.appendingPathComponent(".lock").path)
        guard fd >= 0 else { throw ArchiveError.cannotWrite(folder.path) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); throw ArchiveError.alreadyRunning }
        return Lock(fd)
    }

    // An item is an event, a whole series, one changed date of a series, or a reminder. It has versions, which never change.
    // The words of the timeline are not stored: they come from comparing versions.
    static let schema1 = """
    -- All times are Unix milliseconds.
    CREATE TABLE run (
      id INTEGER PRIMARY KEY, trigger TEXT NOT NULL, started_at INTEGER NOT NULL, finished_at INTEGER, status TEXT NOT NULL,
      items INTEGER NOT NULL DEFAULT 0, added INTEGER NOT NULL DEFAULT 0, changed INTEGER NOT NULL DEFAULT 0,
      deleted INTEGER NOT NULL DEFAULT 0, returned INTEGER NOT NULL DEFAULT 0, note TEXT);
    -- A calendar, or a list in Reminders.
    CREATE TABLE list (id INTEGER PRIMARY KEY, source_id TEXT NOT NULL UNIQUE, kind TEXT NOT NULL, name TEXT NOT NULL, account TEXT NOT NULL, color TEXT);
    -- state: present; missing (gone in a way that looks like a sync problem, the user decides);
    -- away (its calendar is not on this Mac); deleted. lookup: what to ask Calendar for.
    CREATE TABLE item (
      id INTEGER PRIMARY KEY, kind TEXT NOT NULL, list_id INTEGER REFERENCES list(id), lookup TEXT NOT NULL,
      state TEXT NOT NULL DEFAULT 'present', state_since INTEGER NOT NULL);
    -- Every identifier an item has had. They change when a sync starts over. rank 0 is the most lasting one,
    -- and is_current is 0 for those it no longer has.
    CREATE TABLE item_source (
      source_id TEXT NOT NULL, item_id INTEGER NOT NULL REFERENCES item(id), rank INTEGER NOT NULL, is_current INTEGER NOT NULL,
      PRIMARY KEY (source_id, item_id));
    CREATE INDEX item_source_item ON item_source(item_id);
    CREATE TABLE version (
      id INTEGER PRIMARY KEY, item_id INTEGER NOT NULL REFERENCES item(id), seen_at INTEGER NOT NULL,
      content TEXT NOT NULL, search TEXT NOT NULL);
    CREATE INDEX version_item ON version(item_id);
    -- kind: first (already there when its calendar was first read), added, changed, deleted, returned, moved.
    CREATE TABLE event (
      id INTEGER PRIMARY KEY, item_id INTEGER NOT NULL REFERENCES item(id), at INTEGER NOT NULL,
      kind TEXT NOT NULL, version_id INTEGER REFERENCES version(id), detail TEXT);
    CREATE INDEX event_item ON event(item_id);

    -- The archive never loses history, even if app code has a bug.
    CREATE TRIGGER item_keep BEFORE DELETE ON item BEGIN SELECT RAISE(ABORT, 'archived items cannot be deleted'); END;
    CREATE TRIGGER version_keep BEFORE DELETE ON version BEGIN SELECT RAISE(ABORT, 'archived versions cannot be deleted'); END;
    CREATE TRIGGER version_fixed BEFORE UPDATE ON version BEGIN SELECT RAISE(ABORT, 'archived versions cannot be changed'); END;
    CREATE TRIGGER event_keep BEFORE DELETE ON event BEGIN SELECT RAISE(ABORT, 'history cannot be deleted'); END;
    CREATE TRIGGER event_fixed BEFORE UPDATE ON event BEGIN SELECT RAISE(ABORT, 'history cannot be changed'); END;

    """
}

private func openForLock(_ path: String) -> Int32 { open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600) }

func nowMilliseconds() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
