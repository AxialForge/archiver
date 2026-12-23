import ArchiverBase
import Foundation

/// How much stands between other people and the archives. The same three steps as in Kept.
public enum SecurityLevel: String, CaseIterable, Identifiable, Sendable {
    case none, appLock, full
    public var id: Self { self }

    public var title: String {
        switch self {
        case .none: "None"
        case .appLock: "App lock"
        case .full: "Full encryption"
        }
    }
    public var symbol: String {
        switch self {
        case .none: "lock.open"
        case .appLock: "lock"
        case .full: "lock.shield"
        }
    }
    public var summary: String {
        switch self {
        case .none: "Archiver opens right away. Good for a Mac only you use."
        case .appLock: "Touch ID or your Mac password opens Archiver."
        case .full: "App lock, and everything Archiver stores and backs up is sealed."
        }
    }
    /// What it does and does not do, in plain words.
    public var points: [String] {
        switch self {
        case .none: ["Nothing to remember", "Anyone at this Mac can open Archiver", "Anyone who gets the files or a backup can read them"]
        case .appLock: ["Nothing to remember", "Locks when you step away", "Anyone who gets the files or a backup can still read them"]
        case .full: ["Locks when you step away", "The files and backups are useless to anyone else", "You save one recovery key. Nobody can replace it for you"]
        }
    }

    @MainActor public static var current: SecurityLevel { !KeyRing.shared.isPlain ? .full : ArchiveLock.shared.rule == .never ? .none : .appLock }

    /// Full encryption comes with the lock. The first version let people turn that off by itself.
    @MainActor public static func tidy() {
        if current == .full, ArchiveLock.shared.rule == .never, ArchiveLock.shared.isAvailable, KeyRing.shared.hasKeys { _ = ArchiveLock.shared.set(.fiveMinutes) }
    }

    /// Going down asks the owner. Returns false if nothing was changed.
    @MainActor public static func set(_ new: SecurityLevel) async -> Bool {
        let old = current, lock = ArchiveLock.shared, order = allCases
        guard new != old else { return true }
        if order.firstIndex(of: new)! < order.firstIndex(of: old)!, KeyRing.shared.hasKeys, lock.isAvailable { guard await lock.confirm("lower the protection of your archives") else { return false } }
        let rule = lock.rule
        guard lock.set(new == .none ? .never : rule == .never ? .fiveMinutes : rule) else { return false }
        guard KeyRing.shared.setPlain(new != .full) else { _ = lock.set(rule); return false }
        return true
    }
}
