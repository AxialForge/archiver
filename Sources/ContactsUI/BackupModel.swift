import ArchiverKit
import ContactsCore
import Foundation
import Observation
import UserNotifications

final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
    func clear() { lock.withLock { value = false } }
}

/// One place backups go to.
struct BackupDestination: Codable, Identifiable, Equatable {
    enum Schedule: String, Codable, CaseIterable, Identifiable {
        case daily, weekly, manual
        var id: Self { self }
        var name: String {
            switch self {
            case .daily: "Every day"
            case .weekly: "Every week"
            case .manual: "Only when I ask"
            }
        }
        var interval: TimeInterval? {
            switch self {
            case .daily: 86_400
            case .weekly: 7 * 86_400
            case .manual: nil
            }
        }
    }

    var id = UUID()
    var name: String
    var path: String
    /// Finds the folder again after a drive or share gets another name.
    var bookmark: Data?
    var schedule = Schedule.daily
    var addedAt = Date()
    var lastSuccess: Date?
    var lastTry: Date?
    var problem: String?
    /// Optional, because places saved by older versions do not have it.
    var hasWarned: Bool?
    /// When the whole backup was last read back without a problem.
    var verifiedAt: Date?

    /// Never brings up a password question or connects a share by itself.
    var url: URL {
        var isStale = false
        if let bookmark, let found = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &isStale) { return found }
        return URL(fileURLWithPath: path)
    }
    var isReachable: Bool { FileManager.default.fileExists(atPath: url.path) }
    var isCloud: Bool { path.contains("/Library/Mobile Documents") || path.contains("/Library/CloudStorage") }

    func isDue(_ now: Date) -> Bool {
        CheckSchedule(interval: schedule.interval).isDue(after: lastTry.map { .init(startedAt: $0, succeeded: problem == nil) }, now: now)
    }
    /// Three days past the time it should have run.
    func isLate(_ now: Date) -> Bool {
        guard let interval = schedule.interval else { return false }
        return now.timeIntervalSince(lastSuccess ?? addedAt.addingTimeInterval(-interval)) > interval + 3 * 86_400
    }
}

@MainActor @Observable
final class BackupModel {
    enum Work: Equatable { case backup, verify }
    struct Running: Equatable { let id: UUID, work: Work; var done: Double, isStopping = false }
    /// Read from the destination, off the main thread.
    struct Contents: Equatable, Sendable { var snapshots: [BackupSet.Snapshot] = [], size: Int64 = 0, waitingForUpload = 0, isReachable = false, folder: URL? }

    private(set) var destinations: [BackupDestination] { didSet { options.defaults.set(try? JSONEncoder().encode(destinations), forKey: options.key("backupDestinations")) } }
    private(set) var running: Running?
    private(set) var contents: [UUID: Contents] = [:]
    private(set) var verified: [UUID: [String]] = [:]
    private(set) var problem: String?

    @ObservationIgnored private let options: LaunchOptions
    @ObservationIgnored private let stop = StopFlag()

    init(options: LaunchOptions) {
        self.options = options
        destinations = options.defaults.data(forKey: options.key("backupDestinations")).flatMap { try? JSONDecoder().decode([BackupDestination].self, from: $0) } ?? []
    }

    var isRunning: Bool { running != nil }
    var needsAttention: Bool { destinations.contains { $0.isLate(Date()) || $0.problem != nil } }
    /// For the sidebar. Nil if all is well.
    var advice: String? {
        if destinations.isEmpty { return "Your archive has no backup" }
        if let late = destinations.first(where: { $0.isLate(Date()) }) {
            return late.lastSuccess.map { "No backup to \(late.name) since \(Format.date($0))" } ?? "\(late.name) has no backup yet"
        }
        return destinations.first { $0.problem != nil }.map { "The last backup to \($0.name) failed" }
    }

    static var iCloudDrive: URL? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: Destinations

    func add(_ url: URL, archive: URL) async {
        problem = nil
        let path = url.resolvingSymlinksInPath().path
        guard !(path + "/").hasPrefix(archive.resolvingSymlinksInPath().path + "/") else { return problem = "That folder is inside the archive. Choose another place." }
        guard !destinations.contains(where: { $0.url.resolvingSymlinksInPath().path == path }) else { return problem = "That place is already in the list." }
        let values = try? url.resourceValues(forKeys: [.volumeNameKey, .volumeIsRootFileSystemKey])
        var d = BackupDestination(name: url.lastPathComponent, path: url.path, bookmark: try? url.bookmarkData())
        if url.path == Self.iCloudDrive?.path { d.name = "iCloud Drive" } else if !d.isCloud, values?.volumeIsRootFileSystem != true, let volume = values?.volumeName { d.name = volume }
        destinations.append(d)
        // Right away, so a place that does not work is noticed while the user is looking.
        await backUp(d.id, folder: archive)
    }

    /// Forgets the place. The backups in it stay.
    func remove(_ id: UUID) {
        guard running?.id != id else { return }
        destinations.removeAll { $0.id == id }
        contents[id] = nil
    }

    func set(_ schedule: BackupDestination.Schedule, for id: UUID) { change(id) { ($0.schedule, $0.hasWarned) = (schedule, nil) } }

    private func change(_ id: UUID, _ body: (inout BackupDestination) -> Void) {
        guard let i = destinations.firstIndex(where: { $0.id == id }) else { return }
        var d = destinations[i]
        body(&d)
        destinations[i] = d
    }

    /// On the Mac's own disk a backup does not help if the disk fails. iCloud copies it elsewhere.
    func isSameDisk(_ d: BackupDestination, as archive: URL) -> Bool {
        guard !d.isCloud else { return false }
        func disk(_ u: URL) -> NSObject? { (try? u.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject }
        return disk(d.url).map { $0.isEqual(disk(archive)) } ?? false
    }

    // MARK: Running

    /// Called by the same timer as the checks. Quietly waits for drives that are not there.
    func runIfDue(folder: URL) async {
        let now = Date()
        guard running == nil, let next = destinations.first(where: { $0.isDue(now) && $0.isReachable }) else { return }
        await backUp(next.id, folder: folder)
    }

    func backUp(_ id: UUID, folder: URL) async {
        guard running == nil, let d = destinations.first(where: { $0.id == id }) else { return }
        problem = nil
        running = Running(id: id, work: .backup, done: 0)
        stop.clear()
        let options = options, url = d.url, stop = stop, started = Date()
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Backing up the archive")
        defer { ProcessInfo.processInfo.endActivity(activity); running = nil }
        do {
            _ = try await Task.detached(priority: .utility) { [weak self] in
                let runner = BackupRunner(archive: try Archive.open(at: folder, keyStore: options.keyStore), into: url)
                runner.isCancelled = { stop.isSet }
                runner.progress = { done, total in Task { @MainActor in self?.report(Double(done) / Double(max(total, 1))) } }
                return try runner.run()
            }.value
            change(id) { ($0.lastTry, $0.lastSuccess, $0.problem, $0.hasWarned) = (started, started, nil, nil) }
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.warning(id)])
            verified[id] = nil
        } catch is Cancelled {} catch { change(id) { ($0.lastTry, $0.problem) = (started, Self.words(error)) } }
        await read(id)
    }

    func verify(_ id: UUID) async {
        guard running == nil, let d = destinations.first(where: { $0.id == id }) else { return }
        problem = nil
        running = Running(id: id, work: .verify, done: 0)
        stop.clear()
        defer { running = nil }
        let options = options, url = contents[id]?.folder ?? d.url, stop = stop, started = Date()
        do {
            verified[id] = try await Task.detached(priority: .utility) { [weak self] in
                let set = try BackupSet(at: url)
                guard let key = try options.keyStore(set.archiveID).load() else { throw ArchiveError.keyMissing }
                let r = try Restorer(set, key: key)
                r.isCancelled = { stop.isSet }
                r.progress = { done, total in Task { @MainActor in self?.report(Double(done) / Double(max(total, 1))) } }
                return try r.verify()
            }.value
            change(id) { $0.verifiedAt = self.verified[id]?.isEmpty == true ? started : nil }
        } catch is Cancelled {} catch { verified[id] = [Self.words(error)]; change(id) { $0.verifiedAt = nil } }
    }

    /// Errors of this app explain themselves. Others are from macOS.
    nonisolated static func words(_ e: Error) -> String { e is ArchiveError || e is DatabaseError ? "\(e)" : e.localizedDescription }

    private func report(_ done: Double) { running?.done = done }

    func cancel() {
        guard running != nil else { return }
        running?.isStopping = true
        stop.set()
    }

    // MARK: Warning

    private static func warning(_ id: UUID) -> String { ArchiveKind.contacts.notificationID("backup-late-\(id)") }

    /// Once per delay, not on every tick.
    func warnIfLate() {
        let now = Date()
        for d in destinations where d.isLate(now) && d.hasWarned != true {
            change(d.id) { $0.hasWarned = true }
            let content = UNMutableNotificationContent()
            content.title = "Contacts: no recent backup to \(d.name)"
            content.body = d.isReachable ? d.problem ?? "Open Archiver and back up now." : "It has not been reachable. Connect it, and the backup runs by itself."
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.warning(d.id), content: content, trigger: nil))
        }
    }

    // MARK: Looking

    func readAll(archiveID: String?) async {
        self.archiveID = archiveID
        for d in destinations { await read(d.id) }
    }
    @ObservationIgnored private var archiveID: String?

    private func read(_ id: UUID) async {
        guard let d = destinations.first(where: { $0.id == id }) else { return }
        let url = d.url, isCloud = d.isCloud, mine = archiveID
        contents[id] = await Task.detached(priority: .utility) {
            var c = Contents()
            c.isReachable = FileManager.default.fileExists(atPath: url.path)
            // Another archive may have its backup in the same place.
            guard let set = BackupSet.all(in: url).first(where: { mine == nil || $0.archiveID == mine }) else { return c }
            (c.snapshots, c.size, c.folder) = (set.snapshots(), set.size(), set.folder)
            if isCloud { c.waitingForUpload = Self.waitingForUpload(in: set.folder) }
            return c
        }.value
    }

    private nonisolated static func waitingForUpload(in folder: URL) -> Int {
        let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.ubiquitousItemIsUploadedKey])?.allObjects as? [URL] ?? []
        return all.count { !$0.hasDirectoryPath && (try? $0.resourceValues(forKeys: [.ubiquitousItemIsUploadedKey]))?.ubiquitousItemIsUploaded == false }
    }
}
