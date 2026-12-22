import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// One archive folder: `archive.db` (encrypted), `media/` (encrypted), `archive.json` (its ID, not secret).
public final class Archive {
    public let folder: URL
    public let id: String
    public let db: Database
    public let media: MediaStore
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
        else { throw ArchiveError.sourceNotFound(folder.path) }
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
        media = try MediaStore(root: folder.appendingPathComponent("media"), key: key)
        try db.execute("PRAGMA journal_mode = WAL; PRAGMA synchronous = FULL; PRAGMA foreign_keys = ON")
        let version = try db.integer("PRAGMA user_version")
        guard version <= Self.schemaVersion else { throw ArchiveError.newerArchive(version) }
        if version < 1 { try db.transaction { try db.execute(Self.schema1 + "PRAGMA user_version = 1;") } }
        // Later formats: add `if version < 2 { ... }`. Never edit an older step: real archives use them.
    }

    /// One writer at a time, across processes. Released when dropped, or when the process dies.
    func lock() throws -> AnyObject {
        final class Lock { let fd: Int32; init(_ fd: Int32) { self.fd = fd }; deinit { close(fd) } }
        let fd = openForLock(folder.appendingPathComponent(".lock").path)
        guard fd >= 0 else { throw ArchiveError.cannotWrite(folder.path) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); throw ArchiveError.alreadyRunning }
        return Lock(fd)
    }

    static let schema1 = """
    CREATE TABLE run (
      id INTEGER PRIMARY KEY, trigger TEXT NOT NULL, started_at INTEGER NOT NULL, finished_at INTEGER, status TEXT NOT NULL,
      new_notes INTEGER NOT NULL DEFAULT 0, new_versions INTEGER NOT NULL DEFAULT 0, new_memos INTEGER NOT NULL DEFAULT 0,
      new_files INTEGER NOT NULL DEFAULT 0, missing_files INTEGER NOT NULL DEFAULT 0, waiting_notes INTEGER NOT NULL DEFAULT 0, note TEXT);

    -- All times are Unix milliseconds. A note row says where the note is now. What was in it is in its versions.
    CREATE TABLE note (
      id INTEGER PRIMARY KEY, uuid TEXT NOT NULL UNIQUE, account_id TEXT NOT NULL, account TEXT NOT NULL, folder TEXT NOT NULL,
      created_at INTEGER, modified_at INTEGER, is_pinned INTEGER NOT NULL, is_locked INTEGER NOT NULL,
      -- 'trash' is Recently Deleted. 'gone' is no longer in Notes at all.
      deleted_at INTEGER, deleted_kind TEXT,
      stamp TEXT NOT NULL, latest_version INTEGER, first_run INTEGER NOT NULL REFERENCES run(id));

    -- Apple's own data, each piece once.
    CREATE TABLE blob (sha256 TEXT PRIMARY KEY, data BLOB NOT NULL) WITHOUT ROWID;

    CREATE TABLE note_version (
      id INTEGER PRIMARY KEY, note_id INTEGER NOT NULL REFERENCES note(id), run_id INTEGER NOT NULL REFERENCES run(id),
      seen_at INTEGER NOT NULL, modified_at INTEGER, folder TEXT NOT NULL, is_locked INTEGER NOT NULL,
      title TEXT NOT NULL, text TEXT NOT NULL, content_key TEXT NOT NULL, parser INTEGER NOT NULL, problem TEXT,
      body TEXT NOT NULL REFERENCES blob(sha256), raw TEXT NOT NULL);
    CREATE INDEX note_version_of ON note_version(note_id, id);
    CREATE TABLE version_attachment (
      id INTEGER PRIMARY KEY, version_id INTEGER NOT NULL REFERENCES note_version(id), position INTEGER NOT NULL,
      uuid TEXT NOT NULL, parent TEXT, uti TEXT NOT NULL, name TEXT NOT NULL, url TEXT, alt_text TEXT,
      data TEXT REFERENCES blob(sha256), raw TEXT NOT NULL);
    CREATE INDEX version_attachment_of ON version_attachment(version_id);
    -- `path` is empty for a plain file. A folder gets one row per file inside.
    CREATE TABLE version_file (
      id INTEGER PRIMARY KEY, attachment_id INTEGER NOT NULL REFERENCES version_attachment(id), role TEXT NOT NULL,
      name TEXT NOT NULL, places TEXT NOT NULL, path TEXT NOT NULL DEFAULT '',
      sha256 TEXT, size INTEGER NOT NULL DEFAULT 0, saved_at INTEGER, last_problem TEXT);
    CREATE INDEX version_file_of ON version_file(attachment_id);
    CREATE INDEX version_file_missing ON version_file(id) WHERE sha256 IS NULL;
    CREATE INDEX version_file_hash ON version_file(sha256);

    CREATE TABLE memo (
      id INTEGER PRIMARY KEY, uuid TEXT NOT NULL UNIQUE, folder TEXT NOT NULL, recorded_at INTEGER NOT NULL,
      deleted_at INTEGER, deleted_kind TEXT, latest_version INTEGER, first_run INTEGER NOT NULL REFERENCES run(id));
    CREATE TABLE memo_version (
      id INTEGER PRIMARY KEY, memo_id INTEGER NOT NULL REFERENCES memo(id), run_id INTEGER NOT NULL REFERENCES run(id),
      seen_at INTEGER NOT NULL, name TEXT NOT NULL, duration REAL NOT NULL, file_name TEXT NOT NULL,
      source_size INTEGER, source_modified REAL, sha256 TEXT, size INTEGER NOT NULL DEFAULT 0, last_problem TEXT, raw TEXT NOT NULL);
    CREATE INDEX memo_version_of ON memo_version(memo_id, id);
    CREATE INDEX memo_version_hash ON memo_version(sha256);

    CREATE VIRTUAL TABLE note_fts USING fts5(title, text, content='note_version', content_rowid='id', tokenize='unicode61 remove_diacritics 2');
    CREATE TRIGGER note_fts_insert AFTER INSERT ON note_version BEGIN
      INSERT INTO note_fts(rowid, title, text) VALUES (new.id, new.title, new.text); END;
    CREATE TRIGGER note_fts_update AFTER UPDATE OF title, text ON note_version BEGIN
      INSERT INTO note_fts(note_fts, rowid, title, text) VALUES ('delete', old.id, old.title, old.text);
      INSERT INTO note_fts(rowid, title, text) VALUES (new.id, new.title, new.text); END;
    -- Words Notes found in the pictures and handwriting of a note.
    CREATE TABLE found_text (note_id INTEGER PRIMARY KEY REFERENCES note(id), text TEXT NOT NULL);
    CREATE VIRTUAL TABLE found_fts USING fts5(text, content='found_text', content_rowid='note_id', tokenize='unicode61 remove_diacritics 2');
    CREATE TRIGGER found_fts_insert AFTER INSERT ON found_text BEGIN INSERT INTO found_fts(rowid, text) VALUES (new.note_id, new.text); END;
    CREATE TRIGGER found_fts_update AFTER UPDATE OF text ON found_text BEGIN
      INSERT INTO found_fts(found_fts, rowid, text) VALUES ('delete', old.note_id, old.text);
      INSERT INTO found_fts(rowid, text) VALUES (new.note_id, new.text); END;

    -- The archive never loses history, even if app code has a bug.
    CREATE TRIGGER note_keep BEFORE DELETE ON note BEGIN SELECT RAISE(ABORT, 'archived notes cannot be deleted'); END;
    CREATE TRIGGER note_version_keep BEFORE DELETE ON note_version BEGIN SELECT RAISE(ABORT, 'archived versions cannot be deleted'); END;
    CREATE TRIGGER version_attachment_keep BEFORE DELETE ON version_attachment BEGIN SELECT RAISE(ABORT, 'archived attachments cannot be deleted'); END;
    CREATE TRIGGER version_file_keep BEFORE DELETE ON version_file BEGIN SELECT RAISE(ABORT, 'archived files cannot be deleted'); END;
    CREATE TRIGGER blob_keep BEFORE DELETE ON blob BEGIN SELECT RAISE(ABORT, 'archived data cannot be deleted'); END;
    CREATE TRIGGER memo_keep BEFORE DELETE ON memo BEGIN SELECT RAISE(ABORT, 'archived recordings cannot be deleted'); END;
    CREATE TRIGGER memo_version_keep BEFORE DELETE ON memo_version BEGIN SELECT RAISE(ABORT, 'archived recordings cannot be deleted'); END;
    CREATE TRIGGER blob_fixed BEFORE UPDATE ON blob BEGIN SELECT RAISE(ABORT, 'archived data cannot be changed'); END;
    CREATE TRIGGER version_fixed BEFORE UPDATE OF note_id, body, raw, seen_at, is_locked ON note_version BEGIN SELECT RAISE(ABORT, 'archived versions cannot be changed'); END;
    CREATE TRIGGER file_fixed BEFORE UPDATE OF sha256 ON version_file WHEN old.sha256 IS NOT NULL AND new.sha256 IS NOT old.sha256 BEGIN SELECT RAISE(ABORT, 'archived files cannot be changed'); END;
    CREATE TRIGGER memo_fixed BEFORE UPDATE OF sha256 ON memo_version WHEN old.sha256 IS NOT NULL AND new.sha256 IS NOT old.sha256 BEGIN SELECT RAISE(ABORT, 'archived recordings cannot be changed'); END;

    """
}

private func openForLock(_ path: String) -> Int32 { open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600) }

func nowMilliseconds() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
