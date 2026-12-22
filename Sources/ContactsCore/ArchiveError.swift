import Foundation

public enum ArchiveError: Error, CustomStringConvertible, Equatable {
    case noPermission
    case contactsBusy
    case notFound(String)
    case wrongKey
    case keyMissing
    case badRecoveryKey
    case keychain(Int32)
    case alreadyRunning
    case archiveExists(String)
    case newerArchive(Int64)
    case cannotWrite(String)
    case damagedMedia(String)
    case notABackup(String)
    case unreachable(String)
    case cannotRead(String)
    case damagedCopy(String)
    case noSpace(needed: Int64)

    public var description: String {
        switch self {
        case .noPermission: "Archiver may not read your contacts. Turn it on in System Settings > Privacy & Security > Contacts. Nothing in the archive was changed."
        case .contactsBusy: "Contacts changed while it was being read. The next check tries again."
        case .notFound(let p): "Not found: \(p)."
        case .wrongKey: "The key does not open this archive."
        case .keyMissing: "This archive's key was not found. Enter the recovery key."
        case .badRecoveryKey: "That recovery key is not valid. Check it for typing mistakes."
        case .keychain(let s): "Keychain error \(s)."
        case .alreadyRunning: "Another check is already writing to this archive."
        case .archiveExists(let p): "There is already an archive in \(p)."
        case .newerArchive(let v): "This archive was made by a newer version of the app (format \(v))."
        case .cannotWrite(let p): "Cannot write to \(p). The disk may be full or read-only, or macOS does not allow this app to use that place."
        case .damagedMedia(let n): "Stored photo \(n) is damaged or missing."
        case .notABackup(let p): "There is no Contacts Archiver backup in \(p)."
        case .unreachable(let p): "\(p) cannot be reached right now."
        case .cannotRead(let p): "Cannot read \(p). If macOS asked whether Archiver may use that place, allow it in System Settings > Privacy & Security > Files & Folders."
        case .damagedCopy(let n): "\(n) did not copy correctly. Try again. If it keeps happening, check that drive."
        case .noSpace(let n): "There is not enough free space. About \(n / 1_000_000 + 1) MB is needed."
        }
    }
}
