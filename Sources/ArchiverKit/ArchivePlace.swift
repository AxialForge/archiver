import AppKit
import Foundation

/// How the app was started. `--demo <folder>` runs it on made-up data from `make-demo.sh`. It then never touches
/// real data, the Keychain, or the real settings.
public struct StartOptions: Sendable {
    public let demo: URL?
    /// Starts with only the menu bar item, as at login.
    public let startsInBackground: Bool
    /// Where the demo exports to.
    public let exportFolder: String?
    /// A file the demo reads instead of asking GitHub.
    public let releaseInfo: String?
    /// The demo treats its archives as ones the separate apps made, to try taking them over.
    public let demoTakesOver: Bool

    public static let current = StartOptions(arguments: CommandLine.arguments)

    public init(arguments: [String]) {
        func value(_ name: String) -> String? {
            guard let i = arguments.firstIndex(of: name), i + 1 < arguments.count else { return nil }
            return arguments[i + 1]
        }
        startsInBackground = arguments.contains("--background")
        demo = value("--demo").map { URL(fileURLWithPath: $0) }
        exportFolder = demo == nil ? nil : value("--export-to")
        releaseInfo = demo == nil ? nil : value("--release-info")
        demoTakesOver = demo != nil && arguments.contains("--take-over")
        // A mistyped demo must not quietly open the real archives.
        if arguments.contains("--demo"), demo == nil { fatalError("--demo needs a folder") }
        // The test build shares the Keychain with the real app, so it only ever opens made-up data.
        if demo == nil, Bundle.main.bundleIdentifier?.hasSuffix(".archiver.test") == true { fatalError("The test build needs --demo") }
    }

    public static let appID = Bundle.main.bundleIdentifier ?? "io.github.axialforge.archiver"

    /// Everything Archiver keeps on this Mac. The test build has one of its own, so it can never meet the real archives.
    public static let support = URL.applicationSupportDirectory.appendingPathComponent(Bundle.main.bundleIdentifier == "io.github.axialforge.archiver" ? "Archiver" : "Archiver Test")

    /// The settings of one part of the app. The parts use the same names, so each has a file of its own.
    public func defaults(_ part: String) -> UserDefaults {
        let suite = "\(Self.appID).\(demo == nil ? "" : "demo.")\(part)", d = UserDefaults(suiteName: suite)!
        // Another demo folder starts afresh.
        if let demo, d.string(forKey: "demoFolder") != demo.path {
            d.removePersistentDomain(forName: suite)
            d.set(demo.path, forKey: "demoFolder")
        }
        return d
    }
}

/// Where one archive is, and what its separate app left behind.
public struct ArchivePlace: Sendable {
    public let kind: ArchiveKind
    /// This archive's part of the demo folder.
    public let demo: URL?
    /// Loaded once, because opening a demo's settings may clear them.
    public nonisolated(unsafe) let defaults: UserDefaults
    private static let key = "archiveFolder"
    private let oldDomain: String?
    private let demoTakesOver: Bool
    /// Archiver's own folder. Every applet's archive is in here.
    public let storage: URL
    /// Where the separate app put its archive, unless its settings say otherwise.
    private let usual: URL?

    /// `oldDomain` is where the separate app keeps its settings. Only tests give that and what follows it.
    public init(_ kind: ArchiveKind, options: StartOptions = .current, oldDomain: String? = nil, defaults: UserDefaults? = nil, storageRoot: URL = ArchivePlace.storageRoot, usual: URL? = nil) {
        self.kind = kind
        self.oldDomain = oldDomain ?? kind.oldBundleID
        demoTakesOver = options.demoTakesOver
        storage = storageRoot.appendingPathComponent(kind.title)
        self.usual = usual ?? kind.usualFolder
        demo = options.demo?.appendingPathComponent(kind.rawValue)
        // An empty demo is a new Mac. Without its folder, a restore would look for another place, outside the demo.
        if let demo { try? FileManager.default.createDirectory(at: demo, withIntermediateDirectories: true) }
        self.defaults = defaults ?? options.defaults(kind.rawValue)
    }

    /// True once this app has made or taken over an archive. If its folder is gone, the drive is probably not attached.
    public var isRemembered: Bool {
        if demo != nil { return !demoTakesOver && FileManager.default.fileExists(atPath: folder.appendingPathComponent("archive.json").path) }
        return defaults.string(forKey: Self.key) != nil
    }

    public var folder: URL {
        if let demo { return demo.appendingPathComponent("archive") }
        if let path = defaults.string(forKey: Self.key) { return URL(fileURLWithPath: path) }
        // The separate app's archive is offered in setup. It is never opened without a click.
        let old = (oldSettings[Self.key] as? String).map { URL(fileURLWithPath: $0) } ?? usual
        guard let old, !Self.isArchive(storage), Self.isArchive(old) else { return storage }
        return old
    }

    public static let storageRoot = StartOptions.support.appendingPathComponent("Storage")
    private static func isArchive(_ u: URL) -> Bool { FileManager.default.fileExists(atPath: u.appendingPathComponent("archive.json").path) }

    /// Brings an archive that was made elsewhere into Archiver's own folder. Call it before anything opens the archive.
    /// It is one rename on the same disk, so it is either in the old place or in the new one, whole. Nothing is ever replaced.
    /// An archive on another disk stays there: copying it is not something to do unasked.
    public func settle() {
        guard demo == nil, let path = defaults.string(forKey: Self.key) else { return }
        let old = URL(fileURLWithPath: path)
        if old.standardizedFileURL == storage.standardizedFileURL { return }
        guard Self.isArchive(old) else {
            // Stopped between the rename and noting it.
            if Self.isArchive(storage) { remember(storage) }
            return
        }
        func disk(_ u: URL) -> NSObject? { (try? u.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject }
        let parent = storage.deletingLastPathComponent(), files = FileManager.default
        guard !files.fileExists(atPath: storage.path) else { return }
        try? files.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let a = disk(old), a.isEqual(disk(parent)), (try? files.moveItem(at: old, to: storage)) != nil else { return }
        remember(storage)
    }

    public func remember(_ folder: URL) { if demo == nil { defaults.set(folder.path, forKey: Self.key) } }

    // MARK: Taking over from the separate app

    private var oldSettings: [String: Any] { demo == nil ? oldDomain.flatMap(UserDefaults.standard.persistentDomain(forName:)) ?? [:] : [:] }

    /// The schedule, backup places and so on. What the app as a whole decides now is left out.
    static let carriedOver = ["checkInterval", "checksPaused", "largeMediaOnBattery", "reminderDays", "bubbleColor", "callColumns", "callFieldColumns",
                              "writesTranscripts", "arrangement", "backupDestinations"]
    public func copyOldSettings() {
        for (key, value) in oldSettings where Self.carriedOver.contains(key) && defaults.object(forKey: key) == nil { defaults.set(value, forKey: key) }
    }

    /// Two apps would both check and back up the same archive.
    @MainActor public var isOldAppRunning: Bool { demo == nil && kind.oldBundleID.map { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty } ?? false }
}
