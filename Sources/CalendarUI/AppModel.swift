import ArchiverBase
import ArchiverKit
import AppKit
import CalendarCore
import Observation
import UniformTypeIdentifiers

@MainActor @Observable
final class AppModel {
    enum Phase: Equatable { case starting, setup, recovery(String), needsKey, failed(String), ready }
    enum Section: String, CaseIterable, Identifiable {
        case home = "Overview", events = "Events", reminders = "Reminders", deleted = "Deleted", recent = "Recent Changes", settings = "Settings"
        var id: Self { self }
        var symbol: String {
            switch self {
            case .home: "house"
            case .events: "calendar"
            case .reminders: "checklist"
            case .deleted: "trash"
            case .recent: "clock.arrow.circlepath"
            case .settings: "gearshape"
            }
        }
    }

    private(set) var phase = Phase.starting
    var section = Section.home
    private(set) var library = Library()
    private(set) var status: Archive.Status?
    private(set) var lastRun: Archive.Run?
    private(set) var settings = AppSettings(options: LaunchOptions.current)
    private(set) var isChecking = false
    private(set) var problem: String?
    var actionProblem: String?
    var query = ""
    private(set) var hits: [Archive.Hit]?
    var selection: Int64? { didSet { if selection != oldValue { chosenEntry = nil; Task { await loadDetail() } } } }
    private(set) var detail: Archive.Detail?
    /// The point in the timeline to show. Nil: the newest.
    var chosenEntry: Int64?
    let lock = ArchiveLock.shared
    let place = LaunchOptions.current.place
    private(set) var backup = BackupModel(options: LaunchOptions.current)
    var restore: RestoreModel? { didSet { if let restore { latestRestore = restore } } }
    /// Kept apart from the sheet: when the app quits, macOS closes the sheet before asking whether it may.
    @ObservationIgnored private(set) var latestRestore: RestoreModel?
    var export: ExportModel? { didSet { if let export { latestExport = export } } }
    @ObservationIgnored private(set) var latestExport: ExportModel?

    @ObservationIgnored private let options = LaunchOptions.current
    @ObservationIgnored private(set) var reader: ArchiveReader?
    private var lastAttempt: CheckSchedule.Attempt?
    @ObservationIgnored private var isWindowOpen = false
    @ObservationIgnored private var starting: Task<Void, Never>?
    @ObservationIgnored private var changeWait: Task<Void, Never>?
    private(set) var folder = LaunchOptions.current.archiveFolder
    var archiveID: String? { reader?.archiveID }
    var isDemo: Bool { options.demo != nil }

    init() { lock.whenLocked { [weak self] in self?.forgetContent() } }

    /// Tells when something changes in Calendar or Reminders.
    @ObservationIgnored private var watch: AnyObject?
    private func startWatching() {
        guard !isDemo, watch == nil, isAllowed else { return }
        watch = AppleCalendar.watch { [weak self] in Task { @MainActor in self?.calendarChanged() } }
    }

    func count(_ kind: ItemContent.Kind) -> Int { library.items.count { $0.kind == kind && $0.state != .deleted } }
    var deletedCount: Int { library.items.count { $0.state == .deleted } }
    var missing: [Archive.Item] { library.items.filter { $0.state == .missing } }

    // MARK: Opening and setting up

    /// Safe to call from anywhere, any number of times.
    func start() async {
        if starting == nil {
            settle()
            starting = Task { await openOrSetUp() }
        }
        await starting?.value
    }

    private func openOrSetUp() async {
        if place.isRemembered, Archive.exists(at: folder) { await open() }
        else if place.isRemembered { phase = .failed("There is no archive in \(folder.path). If it is on another drive, attach that drive, then try again.") }
        else { phase = .setup }
    }

    /// The archive is only read into memory while there is an unlocked window to show them in.
    func windowOpened() async {
        isWindowOpen = true
        if phase == .ready { await refresh() }
    }

    func windowClosed() {
        isWindowOpen = false
        if !lock.isLocked { forgetContent() }
    }

    /// The archive belongs in Archiver's own folder.
    private func settle() {
        place.settle()
        if place.isRemembered { folder = place.folder }
    }

    @ObservationIgnored private var isHeld = false
    /// There never was a separate app for this.
    let canTakeOver = false

    func retry() async {
        isHeld = false
        if Archive.exists(at: folder) { await open() }
    }

    /// If the keys lie openly, a Keychain without this one is no reason to ask. False if there was nothing to mend.
    private func mendKey() -> Bool {
        let info = (try? Data(contentsOf: folder.appendingPathComponent("archive.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        guard let id = info?["id"] as? String, let own = KeyRing.shared.plainKey(for: id), let key = try? MasterKey(recoveryKey: own) else { return false }
        return (try? options.keyStore(id).save(key)) != nil
    }

    private func open() async {
        let folder = folder, options = options
        do {
            reader = ArchiveReader(try await Task.detached { try Archive.open(at: folder, keyStore: options.keyStore) }.value)
            phase = .ready
            startWatching()
            enrollKey()
            followPlaces()
            await refresh()
        } catch ArchiveError.keyMissing { if mendKey() { await open() } else { phase = .needsKey } } catch ArchiveError.keychain(let code) {
            isHeld = true // asking again every half minute would be a flood of password questions
            phase = .failed("macOS did not hand over the key to this archive (\(code)). Try again, and choose Always Allow when macOS asks.")
        } catch { phase = .failed("\(error)") }
    }

    /// The first one can take long. Nobody has to wait for it.
    private func firstCheck() { Task { await check() } }

    func setUp() async -> String? {
        guard phase == .setup else { return nil }
        guard isAllowed else { return "Archiver may not read this yet." }
        await createArchive()
        if case .failed(let text) = phase { return text }
        return nil
    }
    var isAllowed: Bool { options.isAllowed }
    func isAllowed(_ kind: ItemContent.Kind) -> Bool { options.isAllowed(kind) }
    /// macOS asks for each of the two.
    func allow() async {
        let open = ItemContent.Kind.allCases.filter(AppleCalendar.isUndecided)
        for kind in open { await AppleCalendar.askPermission(kind) }
        if open.isEmpty { await allow(ItemContent.Kind.allCases.first { !AppleCalendar.isAllowed($0) } ?? .event) }
    }
    func allow(_ kind: ItemContent.Kind) async {
        if AppleCalendar.isUndecided(kind) { return await AppleCalendar.askPermission(kind) }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + (kind == .event ? "Calendars" : "Reminders")) { NSWorkspace.shared.open(url) }
    }
    func startEarlierRestore() { if phase == .ready { startRestore() } }

    func createArchive() async {
        if Archive.exists(at: folder) {
            takeOver()
            await open()
            return firstCheck()
        }
        guard isAllowed else { return }
        // What was refused while setting up is not wanted. Settings switches it on later.
        (settings.readsEvents, settings.readsReminders) = (isAllowed(.event), isAllowed(.reminder))
        do {
            let made = try Archive.create(at: folder, keyStore: options.keyStore)
            options.remember(folder: folder)
            KeyRing.shared.add(.calendar, id: made.archive.id, key: made.key.recoveryKey)
            // Only the first archive has something to write down.
            let isKnown = KeyRing.shared.state == .open
            if isKnown, KeyRing.shared.isPlain || KeyRing.shared.savedAt != nil { return await recoveryKeySaved() }
            phase = .recovery(isKnown ? KeyRing.shared.recoveryKey ?? made.key.recoveryKey : made.key.recoveryKey)
        } catch { phase = .failed("\(error)") }
    }

    func recoveryKeySaved() async {
        await open()
        // On by default, as the setup screen says. Settings turns it off.
        LoginItem.set(true)
        firstCheck()
    }

    func open(with recoveryKey: String) async -> String? {
        do {
            let info = (try? Data(contentsOf: folder.appendingPathComponent("archive.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let own = KeyRing.shared.archiveKey(for: info?["id"] as? String ?? "", typed: recoveryKey, near: BackupPlaces.shared.places.map(\.url))
            let key = try MasterKey(recoveryKey: own)
            try options.keyStore(Archive.open(at: folder, key: key).id).save(key)
        } catch { return "\(error)" }
        await open()
        return nil
    }

    /// The one recovery key opens this archive too.
    private func enrollKey() {
        guard let id = reader?.archiveID, let key = try? options.keyStore(id).load()?.recoveryKey else { return }
        backup.archiveID = id
        KeyRing.shared.add(.calendar, id: id, key: key)
    }

    func followPlaces() { if phase == .ready { backup.follow(BackupPlaces.shared.places) } }

    private func takeOver() {
        options.remember(folder: folder)
        LoginItem.set(true)
    }

    /// Nil if the owner did not confirm.
    func recoveryKey() async -> String? {
        guard let id = reader?.archiveID, await lock.confirm("show the recovery key") else { return nil }
        return try? options.keyStore(id).load()?.recoveryKey
    }

    /// Locking drops what was read, so nothing private is left behind the lock screen.
    private func forgetContent() {
        (library, hits, query, detail, selection, actionProblem) = (Library(), nil, "", nil, nil, nil)
        // One that is running, or has just finished, is shown again after unlocking.
        if export?.phase == .choosing { export = nil }
        if restore?.isUnderWay != true { restore = nil } // one that has finished still has to be decided on
    }

    var canExport: Bool { phase == .ready && !lock.isLocked && !library.items.isEmpty && export == nil && latestExport?.isRunning != true }

    func startExport() {
        guard canExport else { return }
        Task {
            guard await lock.confirmExport(), canExport else { return }
            export = ExportModel(options: options, archive: folder, what: section == .deleted ? .deleted : .current)
        }
    }

    // MARK: For the home screen

    func latest() async -> [LatestItem] {
        guard !lock.isLocked, let recent = try? await reader?.recent(limit: 3) else { return [] }
        return recent.map {
            LatestItem(id: "\($0.id)", kind: .calendar, symbol: $0.itemKind.symbol, text: $0.title, detail: $0.lines.first ?? "Changed", date: Date(ms: $0.at))
        }
    }

    // MARK: For the search and the summary

    func activity() async -> Activity? {
        guard phase == .ready, let times = try? await reader?.activity(since: Activity.since()) else { return nil }
        return Activity(times)
    }

    func find(_ text: String, limit: Int) async -> [FoundItem] {
        guard phase == .ready, !lock.isLocked, let hits = try? await reader?.search(text), !lock.isLocked else { return [] }
        return hits.prefix(limit).map { h in
            FoundItem(.calendar, "\(h.item.id)", symbol: h.item.kind.symbol, title: h.item.title,
                      detail: h.oldValue.map { "Used to say \($0)" } ?? (h.item.state == .deleted ? "Deleted from \(h.item.kind.app), kept here" : h.item.list), date: h.item.time.map(Date.init(ms:)), ref: h.item.id)
        }
    }

    func reveal(_ item: FoundItem) { reveal(item.kind, item.ref) }

    // MARK: For Insights

    /// Events take no part in the counts.
    func insightFeed() async -> InsightFeed? { InsightFeed() }
    func reveal(_ kind: InsightFeed.Kind?, _ ref: Int64) { show(ref) }

    // MARK: Restoring

    /// One without a sheet of its own. Quitting has to wait for it too.
    func track(_ r: RestoreModel) { latestRestore = r }

    func startRestore(from set: URL? = nil) { restore = RestoreModel(options: options, near: folder, source: set) }

    /// Makes a restored archive the one this app uses. The old one stays where it is.
    func use(_ restored: URL, typedKey: MasterKey?) async -> String? {
        guard !isChecking, !backup.isRunning else { return "Wait until the check or backup that is running has finished." }
        do {
            // On a new Mac the key is not in the Keychain yet.
            if let typedKey {
                let id = try Archive.open(at: restored, key: typedKey).id
                if try options.keyStore(id).load() == nil { try options.keyStore(id).save(typedKey) }
            }
        } catch { return "\(error)" }
        if phase == .setup { LoginItem.set(true) } // as setting up a new archive does
        forgetContent()
        (reader, status, lastRun, lastAttempt, problem) = (nil, nil, nil, nil, nil)
        folder = restored
        options.remember(folder: restored)
        phase = .starting
        await open()
        switch phase {
        case .ready: return nil
        case .failed(let text): return text
        default: return "The restored archive could not be opened."
        }
    }

    // MARK: Reading

    func refresh() async {
        guard let reader else { return }
        if !lock.isLocked, isWindowOpen {
            do {
                let fresh = try await reader.library()
                // It may have locked or closed while reading.
                if !lock.isLocked, isWindowOpen { library = fresh }
            } catch { problem = "\(error)" }
            if hits != nil { await search() }
            await loadDetail()
        }
        if let (status, run) = try? await reader.status() { (self.status, lastRun) = (status, run) }
    }

    private func loadDetail() async {
        guard !lock.isLocked, let reader, let id = selection else { return detail = nil }
        let fresh = try? await reader.detail(of: id)
        if !lock.isLocked, selection == id { detail = fresh }
    }

    func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let reader, !text.isEmpty else { return hits = nil }
        guard (try? await Task.sleep(for: .milliseconds(150))) != nil else { return }
        let found = (try? await reader.search(text)) ?? []
        if !Task.isCancelled, !lock.isLocked { hits = found }
    }

    /// From another screen: shows the item, at one point in the timeline if given.
    func show(_ item: Int64, at entry: Int64? = nil) {
        query = ""
        hits = nil
        let found = library.items.first { $0.id == item }
        section = found?.state == .deleted ? .deleted : found?.kind == .reminder ? .reminders : .events
        selection = item
        chosenEntry = entry
    }

    // MARK: Checking

    /// macOS sends this in bursts while calendars sync.
    private func calendarChanged() {
        guard !settings.isPaused, settings.interval != .never else { return }
        changeWait?.cancel()
        changeWait = Task {
            guard (try? await Task.sleep(for: .seconds(5))) != nil else { return }
            if !settings.isPaused { await check(trigger: "change") }
        }
    }

    /// At launch, on wake and by the timer.
    func checkIfDue() async {
        if settings.schedule.isDue(after: lastAttempt, now: Date()) { await check(trigger: "timer") }
        // After the check, so a backup has the latest.
        guard phase == .ready, !isChecking else { return }
        backup.warnIfLate()
        await backup.runIfDue(folder: folder)
    }

    func check(trigger: String = "manual") async {
        guard !isChecking, phase == .ready else { return }
        isChecking = true
        defer { isChecking = false }
        // After restoring on a new Mac, setup never got to ask.
        if !isDemo { for kind in settings.reads where AppleCalendar.isUndecided(kind) { await AppleCalendar.askPermission(kind) }; startWatching() }
        let folder = folder, options = options, reads = settings.reads, startedAt = Date()
        do {
            let summary = try await Task.detached(priority: .utility) {
                try Checker(archive: try Archive.open(at: folder, keyStore: options.keyStore), source: try options.source(reads)).run(trigger: trigger)
            }.value
            // Half of it is not good enough to say that all is well.
            (problem, lastAttempt) = (summary.isPartial ? summary.notes.first : nil, .init(startedAt: startedAt, succeeded: !summary.isPartial))
        } catch {
            lastAttempt = .init(startedAt: startedAt, succeeded: false)
            if error as? ArchiveError != .alreadyRunning { problem = "\(error)" }
        }
        await refresh()
        if lastAttempt?.succeeded == true { await bookReminder() }
    }

    // MARK: The reminder

    private var lastGoodCheck: Date? { status?.lastGoodCheck.map(Date.init(ms:)) }

    func bookReminder() async {
        guard settings.reminderDays > 0, let lastGoodCheck else { return reminder.cancel() }
        // macOS asks only once. Do it while the user is looking, not from the background.
        if isWindowOpen, !isDemo { await reminder.askPermission() }
        await reminder.book(lastCheck: lastGoodCheck, days: settings.reminderDays)
    }

    func remindTomorrow() async {
        if let lastGoodCheck { await reminder.remindTomorrow(lastCheck: lastGoodCheck) }
    }

    // MARK: Words for the menu bar

    var needsAttention: Bool {
        if problem != nil || phase == .ready && backup.needsAttention || (status?.missing ?? 0) > 0 { return true }
        switch phase {
        case .failed, .needsKey: return true
        default: return false
        }
    }

    func nextCheckText(now: Date) -> String {
        if isChecking { return "running now" }
        if settings.isPaused { return "paused" }
        guard let next = settings.schedule.next(after: lastAttempt, now: now) else { return "when you ask" }
        let minutes = Int((next.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 0 { return "in a moment" }
        return minutes < 60 ? "in \(minutes) min" : "in \(Int((Double(minutes) / 60).rounded())) hr"
    }

    var lastCheckText: String {
        guard let run = lastRun else { return "None yet" }
        switch run.status {
        case "ok":
            let parts = [(run.added, "new"), (run.changed, "changed"), (run.deleted, "deleted"), (run.returned, "back")].filter { $0.0 > 0 }.map { "\($0.0.formatted()) \($0.1)" }
            return parts.isEmpty ? "Nothing new" : parts.joined(separator: ", ")
        case "partial": return "Not everything could be read"
        case "empty": return "Nothing found"
        case "running": return isChecking ? "Running" : "Interrupted"
        default: return run.status.capitalized
        }
    }

    func confirmMissing() async {
        guard !lock.isLocked, let reader else { return }
        do { try await reader.confirmMissing() } catch { actionProblem = "\(error)" }
        await refresh()
    }

    // MARK: Taking something out

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func saveICS(_ item: Archive.Item, _ content: ItemContent, at time: Int64) async {
        guard await lock.confirmExport(), !lock.isLocked else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "ics") ?? .calendarEvent]
        panel.nameFieldStringValue = ICS.fileName(content, date: Date(ms: time).formatted(.iso8601.year().month().day()))
        panel.message = "The file is not encrypted. Opening it lets you add this to a calendar again."
        guard await panel.begin() == .OK, let url = panel.url else { return }
        do { try ICS.file([item.with(content)]).write(to: url, options: .atomic) } catch { actionProblem = error.localizedDescription }
    }
}

extension ItemContent.Kind {
    var symbol: String { self == .event ? "calendar" : "checklist" }
}
