import ArchiverBase
import Foundation
import Observation
import Security

/// The one recovery key, and the file with every archive's own key that it opens.
@MainActor @Observable
public final class KeyRing {
    public static let shared = KeyRing(vault: StartOptions.current.demo.map { FileVault(url: $0.appendingPathComponent("recovery.key")) } ?? KeychainVault(),
                                       folder: StartOptions.current.demo ?? StartOptions.support,
                                       defaults: StartOptions.current.defaults("app"))

    public enum State: Equatable {
        /// No archive yet.
        case empty
        case open
        /// The file is here, but the Keychain no longer has the key for it.
        case needsKey
        case failed(String)
    }
    public private(set) var state = State.empty
    /// The keys lie openly in the file: no recovery key is needed, and none protects anything.
    public private(set) var isPlain = false { didSet { defaults.set(isPlain, forKey: "keysAreOpen") } }
    /// When the owner said they saved it, and when they last proved it by typing it in.
    public private(set) var savedAt: Date? { didSet { defaults.set(savedAt, forKey: "recoveryKeySavedAt") } }
    public private(set) var testedAt: Date? { didSet { defaults.set(testedAt, forKey: "recoveryKeyTestedAt") } }

    @ObservationIgnored private var key: RecoveryKey?
    @ObservationIgnored private var keys: KeyFile.Keys = [:]
    @ObservationIgnored private var file: KeyFile?
    @ObservationIgnored private let vault: KeyVault
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let defaults: UserDefaults
    private var local: URL { folder.appendingPathComponent("Archiver Keys.json") }

    init(vault: KeyVault, folder: URL, defaults: UserDefaults) {
        (self.vault, self.folder, self.defaults) = (vault, folder, defaults)
        savedAt = defaults.object(forKey: "recoveryKeySavedAt") as? Date
        testedAt = defaults.object(forKey: "recoveryKeyTestedAt") as? Date
        isPlain = defaults.bool(forKey: "keysAreOpen")
        load()
    }

    public func load() {
        do {
            let found = KeyFile.read(local)
            guard found != nil || !FileManager.default.fileExists(atPath: local.path) else { state = .failed("The key file in \(folder.path) is damaged."); return }
            if let found, let open = found.plain {
                (file, state, isPlain) = (found, .open, true)
                keys.merge(open) { new, _ in new }
                key = try? vault.load() // from before, if there was one
                return
            }
            if found != nil { isPlain = false }
            guard let saved = try vault.load() else { state = found == nil ? .empty : .needsKey; return }
            guard let found else { key = saved; state = .open; return } // the archives add themselves again
            guard let opened = found.open(with: saved) else { state = .needsKey; return }
            (key, file, state) = (saved, found, .open)
            keys.merge(opened) { new, _ in new }
        } catch { state = .failed("macOS did not hand over the recovery key.") }
    }

    /// The text to show. Ask the owner first.
    public var recoveryKey: String? { key?.text }

    /// Every archive hands in its key whenever it opens. Nothing is ever taken out: a backup may still need it.
    public func add(_ kind: ArchiveKind, id: String, key archiveKey: String) {
        let entry = KeyFile.Entry(archive: kind.rawValue, key: archiveKey)
        guard keys[id] != entry || file == nil else { return }
        keys[id] = entry
        save()
    }

    private func save() {
        // Without the old key, a new file would replace one that the owner's saved key still opens.
        if case .failed = state { return }
        guard state != .needsKey else { return }
        do {
            if isPlain {
                let made = KeyFile(plain: keys, id: file?.id ?? UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try made.write(to: local)
                (file, state) = (made, .open)
                return
            }
            if key == nil {
                let new = RecoveryKey()
                try vault.save(new)
                key = new
                // Nobody has seen this one yet, whatever was noted about another.
                (savedAt, testedAt) = (nil, nil)
            }
            let made = try KeyFile(keys, id: file?.id ?? UUID().uuidString, sealedWith: key!)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try made.write(to: local)
            (file, state) = (made, .open)
        } catch { state = .failed("The key file could not be written to \(folder.path).") }
    }

    // MARK: Open or sealed

    /// Returns false if it could not be done, and then nothing has changed. Ask the owner before opening the keys.
    public func setPlain(_ on: Bool) -> Bool {
        guard on != isPlain else { return true }
        // Before the first archive there is only the choice to note.
        if state == .empty, keys.isEmpty { isPlain = on; return true }
        guard state == .open else { return false }
        let before = isPlain
        isPlain = on
        save()
        guard state == .open, file?.isPlain == on else { isPlain = before; load(); return false }
        return true
    }

    /// Some archive or backup depends on them.
    public var hasKeys: Bool { !keys.isEmpty }

    /// Makes the recovery key before there is an archive, so that it can be saved first.
    public func prepare() { if !isPlain, key == nil, state == .empty { save() } }

    /// An archive's own key, if it lies openly. Mends a Keychain that has lost it.
    public func plainKey(for id: String) -> String? { isPlain ? keys[id]?.key : nil }

    /// Whether a backup in one of these folders opens without a recovery key.
    public static func isOpen(_ folders: [URL]) -> Bool { folders.contains { KeyFile.all(in: $0).contains(where: \.isPlain) } }

    // MARK: The owner's copy

    public func markSaved() { savedAt = Date() }

    /// Proves that the owner still has it.
    public func test(_ typed: String) -> Bool {
        guard let key, RecoveryKey(typed) == key else { return false }
        (testedAt, savedAt) = (Date(), savedAt ?? Date())
        return true
    }

    /// Half a year without typing it in is long enough to have lost it.
    public func isTestDue(_ now: Date = Date()) -> Bool { !isPlain && state == .open && savedAt != nil && now.timeIntervalSince(testedAt ?? savedAt!) > 182 * 86_400 }

    /// After the Keychain was erased. Returns false if it is not the right key.
    public func unlock(_ typed: String) -> Bool {
        guard let typedKey = RecoveryKey(typed), let found = KeyFile.read(local), let opened = found.open(with: typedKey) else { return false }
        return adopt(typedKey, found, opened)
    }

    private func adopt(_ new: RecoveryKey, _ found: KeyFile, _ opened: KeyFile.Keys) -> Bool {
        // On a new Mac the file gets an ID of its own. With the old one, two Macs would overwrite each other's file on a shared drive.
        let isOwn = KeyFile.read(local)?.id == found.id
        do { try vault.save(new) } catch { state = .failed("The recovery key could not be saved in the Keychain."); return false }
        (key, file, state) = (new, isOwn ? found : nil, .open)
        (savedAt, testedAt) = (Date(), Date())
        keys.merge(opened) { mine, _ in mine }
        save()
        return true
    }

    /// The owner no longer has the old key. The archives are open on this Mac, so they can get a new one.
    /// The old file is kept: older backups may still need it.
    public func startOver() {
        guard state == .needsKey else { return }
        // If it cannot be moved, it must not be replaced.
        do { try FileManager.default.moveItem(at: local, to: folder.appendingPathComponent("Old Archiver Keys \(Int(Date().timeIntervalSince1970)).json")) } catch {
            return state = .failed("The old key file in \(folder.path) could not be put aside.")
        }
        (file, key, savedAt, testedAt, state) = (nil, nil, nil, nil, .empty)
        save()
    }

    // MARK: Backups

    /// Next to a backup, so that the backup and the recovery key are all it takes.
    /// Throws if it does not have the key of `archive`, whose backup it is for.
    /// The key of one archive as the files next to a backup give it, with the recovery key if they are sealed. Changes nothing.
    public func backupKey(for id: String, near: [URL]) -> String? {
        for found in near.flatMap({ KeyFile.all(in: $0) }) { if let entry = (found.plain ?? key.flatMap(found.open))?[id] { return entry.key } }
        return nil
    }

    // MARK: Small things that go along

    /// What else belongs in a backup but is in no archive, such as corrections. Each part of the app hands in its own.
    public static var extras: [String: (save: () -> Data?, restore: (Data) -> Void)] = [:]
    private static let extrasName = "Archiver Extras.json"
    private struct Extras: Codable { var format = 1, sealed: Data?, plain: [String: Data]? }

    private func writeExtras(into place: URL) {
        let all = Self.extras.compactMapValues { $0.save() }
        guard !all.isEmpty else { return }
        let out = isPlain ? Extras(plain: all) : Extras(sealed: key.flatMap { try? SealedFile.seal(all, key: $0) })
        guard out.plain != nil || out.sealed != nil, let data = try? JSONEncoder().encode(out) else { return }
        try? data.write(to: place.appendingPathComponent(Self.extrasName), options: .atomic)
    }
    /// After a restore on a new Mac. Parts that already have something of their own ignore it.
    public func restoreExtras(from places: [URL], typed: String) {
        for place in places {
            guard let data = try? Data(contentsOf: place.appendingPathComponent(Self.extrasName)), let found = try? JSONDecoder().decode(Extras.self, from: data) else { continue }
            guard let all = found.plain ?? found.sealed.flatMap({ box in (RecoveryKey(typed) ?? key).flatMap { SealedFile.open([String: Data].self, box, key: $0) } }) else { continue }
            for (name, value) in all { Self.extras[name]?.restore(value) }
            return
        }
    }

    public func writeCopy(into place: URL, with archive: String? = nil) async throws {
        guard let file, state == .open, archive.map({ keys[$0] != nil }) ?? true else { throw NoKeyFile() }
        try await Task.detached { try file.write(to: place.appendingPathComponent(file.fileName)) }.value
        writeExtras(into: place)
    }
    public struct NoKeyFile: Error {}

    /// What the owner typed is either an archive's own key or the one for everything. Returns the archive's own.
    /// `near` are folders where a key file may be, such as the drive with the backup.
    public func archiveKey(for id: String, typed: String, near: [URL] = []) -> String {
        for found in near.flatMap({ KeyFile.all(in: $0) }) { if let entry = found.plain?[id] { return entry.key } }
        guard let typedKey = RecoveryKey(typed) else { return typed }
        // Ones that were put aside count too: the key they need may have turned up again.
        for found in [KeyFile.read(local)].compactMap({ $0 }) + near.flatMap({ KeyFile.all(in: $0) }) + KeyFile.all(in: folder, named: "Old Archiver Keys") {
            guard let opened = found.open(with: typedKey), let entry = opened[id] else { continue }
            // A new Mac: from now on this is its key too.
            if state == .empty || (state == .needsKey && found.id == KeyFile.read(local)?.id) { _ = adopt(typedKey, found, opened) }
            return entry.key
        }
        return typed
    }
}

/// Where the one key is kept on this Mac.
protocol KeyVault {
    func load() throws -> RecoveryKey?
    func save(_ key: RecoveryKey) throws
}

struct FileVault: KeyVault {
    let url: URL
    func load() throws -> RecoveryKey? { (try? String(contentsOf: url, encoding: .utf8)).flatMap { RecoveryKey($0) } }
    func save(_ key: RecoveryKey) throws { try Data((key.text + "\n").utf8).write(to: url) }
}

struct KeychainVault: KeyVault {
    struct Refused: Error { let status: OSStatus }
    var service = "archiver.recovery-key", label = "Archiver recovery key"
    private var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "main"] }

    func load() throws -> RecoveryKey? {
        var q = query, item: CFTypeRef?
        q[kSecReturnData as String] = true
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data, let key = RecoveryKey(String(decoding: data, as: UTF8.self)) else { throw Refused(status: status) }
        return key
    }

    func save(_ key: RecoveryKey) throws {
        let value = [kSecValueData as String: Data(key.text.utf8)]
        var status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(query.merging(value) { $1 }.merging([kSecAttrLabel as String: label]) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw Refused(status: status) }
    }
}

/// The key of a small private file, such as the corrections in Insights. It is on this Mac only.
@MainActor public struct SealedVault {
    private let vault: KeyVault
    public init(name: String, demo: URL?) {
        vault = demo.map { FileVault(url: $0.appendingPathComponent("\(name).key")) } ?? KeychainVault(service: "archiver.\(name)-key", label: "Archiver \(name) key")
    }
    /// Throws if the Keychain refused, which is not the same as having none.
    public func load() throws -> RecoveryKey? { try vault.load() }
    public func loadOrMake() throws -> RecoveryKey {
        if let key = try vault.load() { return key }
        let new = RecoveryKey()
        try vault.save(new)
        return new
    }
}
