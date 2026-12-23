import ArchiverKit
import VoicemailCore
import Foundation
import Observation
import UserNotifications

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
    var style: BackupSet.Style
    var schedule: Schedule
    var addedAt = Date()
    var lastSuccess: Date?
    var lastTry: Date?
    var problem: String?
    var hasWarned = false
    /// When the whole backup was last read back without a problem.
    var verifiedAt: Date?
    /// What the last full read found, and when it was. Optional, because older versions did not save them.
    var damage: String?
    var lastVerifyTry: Date?
    /// The last repair did not help, so another one at once would not either.
    var isBeyondRepair: Bool?
    /// Start of the newest backup that was there when it was read back. Anything archived later is not proven.
    var verifiedThrough: Date?

    /// Never brings up a password question or connects a share by itself.
    var url: URL {
        var isStale = false
        if let bookmark, let found = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &isStale) { return found }
        return URL(fileURLWithPath: path)
    }
    var isReachable: Bool { FileManager.default.fileExists(atPath: url.path) }

    func isDue(_ now: Date) -> Bool {
        // A repair does not wait for the next day.
        if damage != nil, isBeyondRepair != true, schedule != .manual, (lastTry ?? .distantPast) < (lastVerifyTry ?? .distantPast) { return true }
        let last = lastTry.map { CheckSchedule.Attempt(startedAt: $0, succeeded: problem == nil) }
        return CheckSchedule(interval: schedule.interval).isDue(after: last, now: now)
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

    private(set) var destinations: [BackupDestination] { didSet { save() } }
    private(set) var running: Running?
    private(set) var contents: [UUID: Contents] = [:]
    private(set) var verified: [UUID: [String]] = [:]
    private(set) var problem: String?

    @ObservationIgnored private let options: LaunchOptions
    @ObservationIgnored private let stop = StopFlag()
    /// Another Mac may have its backup in the same place.
    @ObservationIgnored var archiveID: String?

    init(options: LaunchOptions) {
        self.options = options
        destinations = options.defaults.data(forKey: "backupDestinations").flatMap { try? JSONDecoder().decode([BackupDestination].self, from: $0) } ?? []
    }

    private func save() { options.defaults.set(try? JSONEncoder().encode(destinations), forKey: "backupDestinations") }

    var isRunning: Bool { running != nil }
    var needsAttention: Bool { destinations.contains { $0.isLate(Date()) || $0.problem != nil || $0.damage != nil } }
    /// For Home. Nil if all is well.
    var advice: String? {
        if destinations.isEmpty { return "Your archive has no backup" }
        if let late = destinations.first(where: { $0.isLate(Date()) }) {
            return late.lastSuccess.map { "No backup to \(late.name) since \(Format.shortDate(Int64($0.timeIntervalSince1970 * 1000)))" } ?? "\(late.name) has no backup yet"
        }
        if let bad = destinations.first(where: { $0.damage != nil }) { return "The backup on \(bad.name) is damaged" }
        return destinations.first { $0.problem != nil }.map { "The last backup to \($0.name) had a problem" }
    }

    // MARK: Destinations

    /// Takes over the shared places, and keeps what is known about backups already made there.
    func follow(_ places: [BackupPlace]) {
        let old = destinations
        let new = places.map { p in
            func path(_ u: URL) -> String { u.resolvingSymlinksInPath().path }
            var d = old.first { $0.id == p.id } ?? old.first { path($0.url) == path(p.url) } ?? BackupDestination(id: p.id, name: p.name, path: p.path, bookmark: p.bookmark, style: p.isCloud ? .packs : .files, schedule: .daily)
            (d.id, d.name, d.path, d.bookmark, d.schedule) = (p.id, p.name, p.path, p.bookmark, .init(rawValue: p.schedule.rawValue) ?? .daily)
            return d
        }
        if new != old { destinations = new }
    }

    /// What the separate app was set to.
    var places: [BackupPlace] {
        destinations.map { BackupPlace(id: $0.id, name: $0.name, path: $0.path, bookmark: $0.bookmark, schedule: .init(rawValue: $0.schedule.rawValue) ?? .daily) }
    }

    func status(_ id: UUID) -> BackupStatus? {
        guard let d = destinations.first(where: { $0.id == id }) else { return nil }
        let mine = running?.id == id ? running : nil
        return BackupStatus(lastSuccess: d.lastSuccess, verifiedAt: d.verifiedAt, problem: d.problem ?? d.damage.map { "Damaged: \($0) " + (d.isBeyondRepair == true ? "It could not be repaired from this Mac's archive." : "The next backup repairs it.") }, isLate: d.isLate(Date()), progress: mine?.done, isVerifying: mine?.work == .verify,
                            size: contents[id]?.size ?? 0, waitingForUpload: contents[id]?.waitingForUpload ?? 0)
    }

    private func change(_ id: UUID, _ body: (inout BackupDestination) -> Void) {
        guard let i = destinations.firstIndex(where: { $0.id == id }) else { return }
        var d = destinations[i]
        body(&d)
        destinations[i] = d
    }

    /// On the Mac's own disk a backup does not help if the disk fails.
    func isSameDisk(_ d: BackupDestination, as archive: URL) -> Bool {
        guard d.style == .files else { return false }
        func disk(_ u: URL) -> NSObject? { (try? u.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject }
        return disk(d.url).map { $0.isEqual(disk(archive)) } ?? false
    }

    // MARK: Running

    /// Called by the same timer as the checks. Quietly waits for drives that are not there.
    func runIfDue(folder: URL) {
        let now = Date()
        warnIfLate(now)
        guard running == nil, !Power.isOnBattery else { return }
        if let next = destinations.first(where: { $0.isDue(now) && $0.isReachable }) { Task { await backUpAndVerify(next.id, folder: folder) } }
        else if let next = destinations.first(where: { isVerifyDue($0, now) && $0.isReachable }) { Task { await verify(next.id) } }
    }

    /// Voicemails are small, so every backup is read back right away.
    func backUpAndVerify(_ id: UUID, folder: URL) async {
        await backUp(id, folder: folder)
        guard !stop.isSet, let d = destinations.first(where: { $0.id == id }), d.problem == nil, d.lastSuccess != nil else { return }
        await verify(id)
    }

    /// For the question whether a voicemail can be deleted.
    func places(archive: URL) -> [SafetyReport.Backup] {
        destinations.map { d in
            SafetyReport.Backup(name: d.name, verifiedThrough: d.verifiedThrough, verifiedAt: d.verifiedAt, isOnSameDisk: isSameDisk(d, as: archive),
                                isUploaded: d.style == .files || contents[d.id].map { $0.waitingForUpload == 0 } == true)
        }
    }

    func backUp(_ id: UUID, folder: URL) async {
        guard running == nil, let d = destinations.first(where: { $0.id == id }) else { return }
        problem = nil
        running = Running(id: id, work: .backup, done: 0)
        stop.clear()
        let options = options, url = d.url, style = d.style, stop = stop, started = Date(), repairs = d.damage != nil && d.isBeyondRepair != true, mine = archiveID
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Backing up the archive")
        await BackupTurn.shared.take()
        defer { BackupTurn.shared.pass(); ProcessInfo.processInfo.endActivity(activity); running = nil }
        do {
            _ = try await Task.detached(priority: .utility) { [weak self] in
                // Only if the place itself is there: a missing drive must not become a folder on this Mac.
                guard FileManager.default.fileExists(atPath: url.path) else { throw ArchiveError.unreachable(url.path) }
                let home = try BackupLayout.prepare(in: url)
                if !BackupSet.all(in: home).contains(where: { $0.archiveID == mine }), let old = BackupSet.all(in: url).first(where: { $0.archiveID == mine }) { BackupLayout.bringIn(old.folder, to: home) }
                let runner = BackupRunner(archive: try Archive.open(at: folder, keyStore: options.keyStore), into: home, style: style)
                runner.isCancelled = { stop.isSet }
                runner.repairs = repairs
                runner.mac = MacID.current
                runner.progress = { done, total in Task { @MainActor in self?.report(Double(done) / Double(max(total, 1))) } }
                return try runner.run()
            }.value
            change(id) { ($0.lastTry, $0.lastSuccess, $0.problem, $0.hasWarned) = (started, started, nil, false) }
            do { try await KeyRing.shared.writeCopy(into: BackupLayout.home(in: url), with: mine) } catch {
                change(id) { $0.problem = "The backup is complete, but the key file could not be written next to it. Until it is, only this archive's own key opens the backup." }
            }
            verified[id] = nil
            center.removeDeliveredNotifications(withIdentifiers: [Self.warning])
        } catch is Cancelled {} catch { change(id) { ($0.lastTry, $0.problem) = (started, "\(error)") } }
        await read(id)
    }

    /// A practice restore. The key comes from the file next to the backup, as it would on a new Mac.
    func rehearse(_ id: UUID) async -> Rehearsal? {
        guard running == nil, let d = destinations.first(where: { $0.id == id }), d.isReachable, let mine = archiveID else { return nil }
        running = Running(id: id, work: .verify, done: 0)
        stop.clear()
        await BackupTurn.shared.take()
        defer { BackupTurn.shared.pass(); running = nil }
        let url = d.url, stop = stop, own = KeyRing.shared.backupKey(for: mine, near: BackupLayout.folders(in: url))
        let started = Date(), result = await Task.detached(priority: .utility) { [weak self] () -> Rehearsal? in
            let folder = Rehearsal.folder()
            defer { try? FileManager.default.removeItem(at: folder) }
            do {
                guard let set = BackupLayout.folders(in: url).flatMap(BackupSet.all).first(where: { $0.archiveID == mine }), let point = set.snapshots().first else { return nil }
                guard let own, let key = try? MasterKey(recoveryKey: own) else { return Rehearsal(items: 0, problem: "The key file next to the backup does not open it.") }
                guard Rehearsal.hasRoom(for: set.size()) else { return nil }
                let r = try Restorer(set, key: key)
                r.isCancelled = { stop.isSet }
                r.progress = { done, total in Task { @MainActor in self?.report(Double(done) / Double(max(total, 1))) } }
                let result = try r.restore(point, to: folder)
                return .judge(items: result.voicemails, expected: point.voicemails, lost: result.lostMedia, missing: point.missingMedia)
            } catch is Cancelled { return nil } catch {
                // Unplugged halfway says nothing about the backup.
                return FileManager.default.fileExists(atPath: url.path) ? Rehearsal(items: 0, problem: "\(error)") : nil
            }
        }.value
        // Every file of the newest restore point was read and opened. No check says more than that.
        if let result, result.problem == nil { change(id) { $0.verifiedAt = started } }
        return result
    }

    func verify(_ id: UUID) async {
        guard running == nil, let d = destinations.first(where: { $0.id == id }) else { return }
        problem = nil
        running = Running(id: id, work: .verify, done: 0)
        stop.clear()
        await BackupTurn.shared.take()
        defer { BackupTurn.shared.pass(); running = nil }
        let options = options, url = d.url, stop = stop, started = Date(), mine = archiveID
        do {
            verified[id] = try await Task.detached(priority: .utility) { [weak self] in
                guard let set = BackupLayout.folders(in: url).flatMap(BackupSet.all).first(where: { mine == nil || $0.archiveID == mine }) else { throw ArchiveError.notABackup(url.path) }
                guard let key = try options.keyStore(set.archiveID).load() else { throw ArchiveError.keyMissing }
                let r = try Restorer(set, key: key)
                r.isCancelled = { stop.isSet }
                r.progress = { done, total in Task { @MainActor in self?.report(Double(done) / Double(max(total, 1))) } }
                return try r.verify()
            }.value
            let isWhole = verified[id]?.isEmpty == true
            change(id) { ($0.verifiedAt, $0.verifiedThrough) = isWhole ? (started, d.lastSuccess) : (nil, nil) }
            change(id) { if $0.problem?.hasPrefix("The check did not finish") == true { $0.problem = nil } }
            noteVerified(id, started)
        } catch is Cancelled {} catch {
            // The check itself did not work. That says nothing about the backup.
            change(id) { ($0.lastVerifyTry, $0.problem) = (started, "The check did not finish: \(error)") }
        }
    }

    /// Repaired since damage was found, but not yet proven whole.
    func needsReread(_ id: UUID) -> Bool {
        guard let d = destinations.first(where: { $0.id == id }), d.damage != nil, d.isBeyondRepair != true, let last = d.lastSuccess else { return false }
        return last > (d.lastVerifyTry ?? .distantPast)
    }

    private func noteVerified(_ id: UUID, _ started: Date) {
        // Unplugged halfway is not damaged. It is read again when it is back.
        guard destinations.first(where: { $0.id == id })?.isReachable == true else { return verified[id] = nil }
        let found = verified[id].flatMap { $0.isEmpty ? nil : $0.joined(separator: " ") }
        change(id) { d in
            let wasRepaired = d.damage != nil && (d.lastSuccess ?? .distantPast) > (d.lastVerifyTry ?? .distantPast)
            if found == nil { d.isBeyondRepair = nil } else if wasRepaired { d.isBeyondRepair = true } else if found != d.damage { d.isBeyondRepair = nil }
            (d.lastVerifyTry, d.damage) = (started, found)
        }
    }

    /// New files are read back as they are copied. Once a week the old ones are read again too, because drives age.
    /// Not from a cloud drive: that would download everything.
    private func isVerifyDue(_ d: BackupDestination, _ now: Date) -> Bool {
        if needsReread(d.id) { return true }
        guard d.lastSuccess != nil, d.style == .files else { return false }
        return now.timeIntervalSince(max(d.verifiedAt ?? .distantPast, d.lastVerifyTry ?? .distantPast)) > 7 * 86_400
    }

    private func report(_ done: Double) { running?.done = done }

    func cancel() {
        guard running != nil else { return }
        running?.isStopping = true
        stop.set()
    }

    // MARK: Looking

    func readAll() async { for d in destinations { await read(d.id) } }

    private func read(_ id: UUID) async {
        guard let d = destinations.first(where: { $0.id == id }) else { return }
        let url = d.url, isCloud = d.style == .packs, mine = archiveID
        contents[id] = await Task.detached(priority: .utility) {
            var c = Contents()
            c.isReachable = FileManager.default.fileExists(atPath: url.path)
            guard let set = BackupLayout.folders(in: url).flatMap(BackupSet.all).first(where: { mine == nil || $0.archiveID == mine }) else { return c }
            (c.snapshots, c.size, c.folder) = (set.snapshots(), set.size(), set.folder)
            if isCloud { c.waitingForUpload = Self.waitingForUpload(in: set.folder) }
            return c
        }.value
    }

    private nonisolated static func waitingForUpload(in folder: URL) -> Int {
        let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.ubiquitousItemIsUploadedKey])?.allObjects as? [URL] ?? []
        return all.count { !$0.hasDirectoryPath && (try? $0.resourceValues(forKeys: [.ubiquitousItemIsUploadedKey]))?.ubiquitousItemIsUploaded == false }
    }

    // MARK: Warning

    private static let warning = ArchiveKind.voicemail.notificationID("backup-late")
    private var center: UNUserNotificationCenter { .current() }

    /// Once per delay, not on every tick.
    private func warnIfLate(_ now: Date) {
        for d in destinations where d.isLate(now) && !d.hasWarned {
            change(d.id) { $0.hasWarned = true }
            let content = UNMutableNotificationContent()
            content.title = "Voicemail: no recent backup to \(d.name)"
            content.body = d.isReachable ? d.problem ?? "Connect this Mac to power to let it run." : "It has not been reachable. Connect it, and the backup runs by itself."
            center.add(UNNotificationRequest(identifier: Self.warning, content: content, trigger: nil))
        }
    }
}

/// Tells work on another thread to stop.
final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
    func clear() { lock.withLock { value = false } }
}
