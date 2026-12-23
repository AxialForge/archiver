import Foundation
import IOKit.ps
import Observation

/// One place that all archives back up to. Each archive has its own folder there and notes how its own backup went.
public struct BackupPlace: Codable, Identifiable, Equatable, Sendable {
    public enum Schedule: String, Codable, CaseIterable, Identifiable, Sendable {
        case daily, weekly, manual
        public var id: Self { self }
        public var name: String {
            switch self {
            case .daily: "Every day"
            case .weekly: "Every week"
            case .manual: "Only when I ask"
            }
        }
    }
    public var id = UUID()
    public var name: String
    public var path: String
    /// Finds the folder again after a drive or share gets another name.
    public var bookmark: Data?
    public var schedule: Schedule

    public init(id: UUID = UUID(), name: String, path: String, bookmark: Data?, schedule: Schedule) {
        (self.id, self.name, self.path, self.bookmark, self.schedule) = (id, name, path, bookmark, schedule)
    }

    /// Never brings up a password question or connects a share by itself.
    public var url: URL {
        var isStale = false
        if let bookmark, let found = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &isStale) { return found }
        return URL(fileURLWithPath: path)
    }
    public var isReachable: Bool { FileManager.default.fileExists(atPath: url.path) }
    public var isCloud: Bool { path.contains("/Library/Mobile Documents") || path.contains("/Library/CloudStorage") }

    /// On the Mac's own disk a backup does not help if the disk fails. A cloud drive copies it elsewhere.
    public var isOnThisMac: Bool { !isCloud && (try? url.resourceValues(forKeys: [.volumeIsRootFileSystemKey]))?.volumeIsRootFileSystem == true || !isCloud && url.path.hasPrefix(NSHomeDirectory() + "/") }
}

@MainActor @Observable
public final class BackupPlaces {
    public static let shared = BackupPlaces(defaults: StartOptions.current.defaults("app"))
    public private(set) var places: [BackupPlace] {
        didSet {
            defaults.set(try? JSONEncoder().encode(places), forKey: "backupPlaces")
            if places != oldValue { changed() }
        }
    }
    /// The app tells every archive.
    @ObservationIgnored public var changed: () -> Void = {}
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        places = defaults.data(forKey: "backupPlaces").flatMap { try? JSONDecoder().decode([BackupPlace].self, from: $0) } ?? []
    }

    public static var iCloudDrive: URL? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        return StartOptions.current.demo == nil && FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func path(_ url: URL) -> String { url.resolvingSymlinksInPath().path }

    /// Returns what is wrong with the place, or the place.
    public func add(_ url: URL, archives: [URL]) -> Result<BackupPlace, Refusal> {
        let new = path(url)
        if archives.contains(where: { (new + "/").hasPrefix(path($0) + "/") }) { return .failure(.init(text: "That folder is inside an archive. Choose another place.")) }
        if places.contains(where: { path($0.url) == new }) { return .failure(.init(text: "That place is already in the list.")) }
        var place = BackupPlace(name: url.lastPathComponent, path: url.path, bookmark: try? url.bookmarkData(), schedule: .daily)
        let values = try? url.resourceValues(forKeys: [.volumeNameKey, .volumeIsRootFileSystemKey])
        if url.path == Self.iCloudDrive?.path { place.name = "iCloud Drive" } else if !place.isCloud, values?.volumeIsRootFileSystem != true, let volume = values?.volumeName { place.name = volume }
        if place.isCloud { place.schedule = .weekly }
        places.append(place)
        return .success(place)
    }
    public struct Refusal: Error { public let text: String }

    /// The places an archive had in its separate app now serve all archives.
    public func adopt(_ old: [BackupPlace]) {
        for p in old where !places.contains(where: { path($0.url) == path(p.url) }) { places.append(p) }
    }

    /// Forgets the place. The backups in it stay.
    public func remove(_ id: UUID) { places.removeAll { $0.id == id } }
    public func set(_ schedule: BackupPlace.Schedule, for id: UUID) { if let i = places.firstIndex(where: { $0.id == id }) { places[i].schedule = schedule } }
}

/// Everything Archiver backs up to a place is in one folder there: "Archiver Backup".
public enum BackupLayout {
    public static let name = "Archiver Backup"
    public static func home(in place: URL) -> URL { place.appendingPathComponent(name) }

    /// Where backups may be, given what someone chose: the place, or the folder itself. The first versions had no folder of their own.
    public static func folders(in chosen: URL) -> [URL] { [home(in: chosen), chosen].filter { FileManager.default.fileExists(atPath: $0.path) } }

    public static func prepare(in place: URL) throws -> URL {
        let home = home(in: place)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let note = home.appendingPathComponent("Read Me.txt")
        if !FileManager.default.fileExists(atPath: note.path) {
            try? Data("""
                This is the backup of Archiver: messages, voicemail, contacts, notes and calendar.

                Keep the whole folder together. To bring everything back, install Archiver on a Mac,
                choose "Restore from a backup" and pick this folder.

                https://github.com/AxialForge/archiver

                """.utf8).write(to: note)
        }
        return home
    }

    /// A backup from before the folder existed moves into it. One rename, and never over another.
    public static func bringIn(_ old: URL, to home: URL) {
        let new = home.appendingPathComponent(old.lastPathComponent)
        if !FileManager.default.fileExists(atPath: new.path) { try? FileManager.default.moveItem(at: old, to: new) }
    }
}

/// Tells this Mac's restore points from another one's. Not a serial number, and it means nothing elsewhere.
@MainActor public enum MacID {
    public nonisolated static let current: String = {
        let d = StartOptions.current.defaults("app")
        if let id = d.string(forKey: "macID") { return id }
        let new = UUID().uuidString
        d.set(new, forKey: "macID")
        return new
    }()
}

/// One backup at a time, so that five archives do not fight over one drive.
@MainActor
public final class BackupTurn {
    public static let shared = BackupTurn()
    private var isTaken = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    public func take() async {
        if !isTaken { isTaken = true; return }
        await withCheckedContinuation { waiting.append($0) }
    }
    public func pass() { if waiting.isEmpty { isTaken = false } else { waiting.removeFirst().resume() } }
}

/// How one archive's backup in one place is doing.
public struct BackupStatus: Equatable, Sendable {
    public var lastSuccess: Date?, verifiedAt: Date?, problem: String?, isLate: Bool
    /// From 0 to 1 while something runs.
    public var progress: Double?, isVerifying: Bool
    public var size: Int64, waitingForUpload: Int
    public init(lastSuccess: Date?, verifiedAt: Date?, problem: String?, isLate: Bool, progress: Double?, isVerifying: Bool, size: Int64, waitingForUpload: Int) {
        (self.lastSuccess, self.verifiedAt, self.problem, self.isLate, self.progress, self.isVerifying, self.size, self.waitingForUpload) = (lastSuccess, verifiedAt, problem, isLate, progress, isVerifying, size, waitingForUpload)
    }
}

/// Opens one of the app's own screens from inside an archive.


public enum MacPower {
    /// The demo does everything right away, so that it can be tried anywhere.
    public static var isOnBattery: Bool { StartOptions.current.demo == nil && isUnplugged }
    private static var isUnplugged: Bool { IOPSGetProvidingPowerSourceType(IOPSCopyPowerSourcesInfo()?.takeRetainedValue())?.takeUnretainedValue() as String? == kIOPMBatteryPowerKey }
}
