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
    }

    public static let appID = Bundle.main.bundleIdentifier ?? "io.github.axialforge.archiver"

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
    private let oldDomain: String
    private let demoTakesOver: Bool

    /// `oldDomain` is where the separate app keeps its settings. Only tests give another one.
    public init(_ kind: ArchiveKind, options: StartOptions = .current, oldDomain: String? = nil, defaults: UserDefaults? = nil) {
        self.kind = kind
        self.oldDomain = oldDomain ?? kind.oldBundleID
        demoTakesOver = options.demoTakesOver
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
        return (oldSettings[Self.key] as? String).map { URL(fileURLWithPath: $0) } ?? kind.usualFolder
    }

    public func remember(_ folder: URL) { if demo == nil { defaults.set(folder.path, forKey: Self.key) } }

    // MARK: Taking over from the separate app

    private var oldSettings: [String: Any] { demo == nil ? UserDefaults.standard.persistentDomain(forName: oldDomain) ?? [:] : [:] }

    /// The schedule, backup places and so on. What the app as a whole decides now is left out.
    static let carriedOver = ["checkInterval", "checksPaused", "largeMediaOnBattery", "reminderDays", "bubbleColor", "callColumns", "callFieldColumns",
                              "writesTranscripts", "arrangement", "backupDestinations"]
    public func copyOldSettings() {
        for (key, value) in oldSettings where Self.carriedOver.contains(key) && defaults.object(forKey: key) == nil { defaults.set(value, forKey: key) }
    }

    /// Two apps would both check and back up the same archive.
    @MainActor public var isOldAppRunning: Bool { demo == nil && !NSRunningApplication.runningApplications(withBundleIdentifier: kind.oldBundleID).isEmpty }
}
