import ArchiverKit
import ArchiverBase
import ContactsUI
import InsightsUI
import MessagesUI
import NotesUI
import Observation
import SwiftUI
import VoicemailUI

/// The four archives, and which one the window shows.
@MainActor @Observable
final class ShellModel {
    enum Screen: Hashable { case home, archive(ArchiveKind), insights, backups, settings }

    @ObservationIgnored let sections: [any ArchiveSection] = [MessagesArchive.makeSection(), VoicemailArchive.makeSection(), ContactsArchive.makeSection(), NotesArchive.makeSection()]
    let lock = ArchiveLock.shared
    let updates = UpdateModel()
    let keys = KeyRing.shared
    let places = BackupPlaces.shared
    let insights = InsightsModel()
    /// The newest thing in each applet, and its last twelve months.
    private(set) var latest: [ArchiveKind: LatestItem] = [:]
    private(set) var activity: [ArchiveKind: Activity] = [:]
    let welcome = WelcomeModel()
    /// What the key sheet is for, while it is open.
    var keySheet: KeySheet.Purpose?
    var isRestoring = false {
        didSet {
            guard isRestoring != oldValue else { return }
            // One that is running goes on, and is shown again. The typed key is never kept for later.
            if !isRestoring { restore?.key = "" } else if restore?.isRunning != true { restore = RestoreAllModel(shell: self) }
        }
    }
    private(set) var restore: RestoreAllModel?
    private(set) var screen = Screen.home
    private(set) var hasStarted = false
    @ObservationIgnored private var isWindowOpen = false
    @ObservationIgnored private var starting: Task<Void, Never>?

    init() {
        places.changed = { [weak self] in self?.sections.forEach { $0.followPlaces() } }
        insights.feeds = { [weak self] in
            var out: [InsightFeed] = [], missing: [ArchiveKind] = []
            // Notes take no part in the counts.
            for s in self?.sections ?? [] where s.kind != .notes {
                if case .setup = s.state { continue }
                if let f = await s.insightFeed() { out.append(f) } else { missing.append(s.kind) }
            }
            return (out, missing)
        }
        insights.notes = { [weak self] name in
            guard let self, let notes = self.ready.first(where: { $0.kind == .notes }) else { return [] }
            return await notes.notes(mentioning: name)
        }
        insights.open = { [weak self] archive, kind, ref in Task { await self?.open(archive, kind, ref) } }
        AppRoutes.openBackups = { [weak self] in self?.show(.backups) }
        lock.whenLocked { [weak self] in
            self?.latest = [:]
            self?.activity = [:]
            self?.clearSearch()
            self?.insights.forget()
            self?.keySheet = nil
            self?.isRestoring = false
        }
    }

    func section(_ kind: ArchiveKind) -> any ArchiveSection { sections.first { $0.kind == kind }! }
    var current: (any ArchiveSection)? { if case .archive(let kind) = screen { section(kind) } else { nil } }

    // MARK: Starting

    /// Safe to call from anywhere, any number of times.
    func start() async {
        if starting == nil {
            starting = Task {
                await forEach { await $0.start() }
                SecurityLevel.tidy()
                // With nothing archived yet there is nothing to guard, and setup should not begin with a password.
                if !hasArchives { lock.openWithoutAsking() }
                hasStarted = true
            }
        }
        await starting?.value
    }

    var hasArchives: Bool { sections.contains { if case .setup = $0.state { false } else { true } } }

    /// All at once, so that one long first check does not hold up the others.
    private func forEach(_ body: @escaping @MainActor (any ArchiveSection) async -> Void) async {
        let tasks = sections.map { s in Task { await body(s) } }
        for t in tasks { await t.value }
    }

    // MARK: The window

    func windowOpened() async {
        isWindowOpen = true
        await start()
        if lock.isLocked { await unlock() } else { await appeared() }
    }

    func windowClosed() {
        isWindowOpen = false
        sections.forEach { $0.disappeared(); $0.removeOpenedFiles() }
        insights.forget()
        lock.cancel()
        lock.handle(.windowClosed)
    }

    func unlock(passwordOnly: Bool = false) async {
        if await lock.unlock(passwordOnly: passwordOnly) { await appeared() }
    }

    func show(_ new: Screen) {
        guard new != screen else { return }
        current?.disappeared()
        screen = new
        if isWindowOpen { Task { await appeared() } }
    }

    /// Shows one thing on its archive's own screens.
    private func open(_ archive: ArchiveKind, _ kind: InsightFeed.Kind?, _ ref: Int64) async {
        guard section(archive).state == .ready, !lock.isLocked else { return }
        current?.disappeared()
        screen = .archive(archive)
        await appeared()
        section(archive).reveal(kind, ref)
    }

    private func appeared() async {
        if restore?.isRunning == true { isRestoring = true }
        if screen == .insights { return await insights.load() }
        if let current { return await current.appeared() }
        for s in ready { await s.readBackups() }
        if screen == .home { await loadSummaries() }
    }

    func loadSummaries() async {
        guard !lock.isLocked, isWindowOpen else { return }
        for s in ready {
            let counts = await s.activity(), newest = await s.latest().max { $0.date < $1.date }
            // It may have locked while reading.
            guard !lock.isLocked else { return }
            (activity[s.kind], latest[s.kind]) = (counts, newest)
        }
        if hasInsights { await insights.load() }
    }
    var hasInsights: Bool { ready.contains { $0.kind == .messages || $0.kind == .voicemail } }

    // MARK: Search

    var query = "" { didSet { if query != oldValue { search() } } }
    private(set) var found: [ArchiveKind: [FoundItem]] = [:]
    private(set) var isSearching = false
    /// What `found` belongs to.
    private(set) var searched = ""
    @ObservationIgnored private var searching: Task<Void, Never>?

    private func search() {
        searching?.cancel()
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > 1 else { (found, isSearching, searched) = ([:], false, ""); return }
        isSearching = true
        searching = Task {
            // Wait for a pause in typing.
            guard (try? await Task.sleep(for: .milliseconds(250))) != nil else { return }
            var fresh: [ArchiveKind: [FoundItem]] = [:]
            for s in ready {
                fresh[s.kind] = await s.find(text, limit: 25)
                if Task.isCancelled || lock.isLocked { return }
            }
            (found, isSearching, searched) = (fresh, false, text)
        }
    }
    /// Home shows results instead of the overview.
    var isInSearch: Bool { query.trimmingCharacters(in: .whitespacesAndNewlines).count > 1 && !ready.isEmpty }
    func clearSearch() {
        searching?.cancel()
        query = ""
        (found, isSearching, searched) = ([:], false, "")
    }
    func open(_ item: FoundItem) async {
        guard section(item.applet).state == .ready, !lock.isLocked else { return }
        screen = .archive(item.applet)
        await appeared()
        section(item.applet).reveal(item)
    }

    /// Set to put the cursor into the search field.
    var wantsSearch = false
    func startSearch() {
        guard !lock.isLocked, !ready.isEmpty, !welcome.isOpen else { return }
        show(.home)
        wantsSearch = true
    }

    // MARK: The welcome

    func finishWelcome() {
        welcome.finish()
        screen = .home
        Task { await appeared() }
    }
    func askForContacts() { Task { _ = await section(.contacts).allow() } }

    // MARK: The one thing to do

    struct NextStep { let title: String, detail: String, button: String, action: () -> Void }
    /// The most important thing that is not right. Nil if everything is safe.
    var nextStep: NextStep? {
        if let bad = sections.first(where: { switch $0.state { case .failed, .needsKey: true; default: false } }) {
            return NextStep(title: "\(bad.kind.title) needs you", detail: "It could not be opened.", button: "Open") { [weak self] in self?.show(.archive(bad.kind)) }
        }
        if keyProtection == .warning {
            switch keys.state {
            case .needsKey: return NextStep(title: "Enter your recovery key", detail: "This Mac's Keychain no longer has it.", button: "Enter Key…") { [weak self] in self?.keySheet = .unlock }
            case .failed(let text): return NextStep(title: "The key file has a problem", detail: text, button: "Settings") { [weak self] in self?.show(.settings) }
            default:
                if keys.savedAt == nil { return NextStep(title: "Save your recovery key", detail: "Without it, nobody can open your archives if this Mac is lost.", button: "Show Key…") { [weak self] in self?.keySheet = .show } }
                return NextStep(title: "Do you still have your recovery key?", detail: "It has been half a year. Testing it takes a minute.", button: "Test…") { [weak self] in self?.keySheet = .test }
            }
        }
        if let bad = ready.first(where: { $0.checkTrouble != nil }) {
            return NextStep(title: "\(bad.kind.title) could not be checked", detail: bad.checkTrouble ?? "", button: "Try Again") { [weak self] in Task { await self?.section(bad.kind).check(trigger: "manual") } }
        }
        if backupProtection == .warning, !isWorking {
            if places.places.isEmpty { return NextStep(title: "Choose a place for your backup", detail: "Everything Archiver keeps is only on this Mac.", button: "Choose…") { [weak self] in self?.show(.backups) } }
            if isOnlyOnThisMac { return NextStep(title: "Your backup is on this Mac too", detail: "Add a drive or iCloud Drive, so it survives if the Mac does not.", button: "Add a Place…") { [weak self] in self?.show(.backups) } }
            let trouble = ready.compactMap { s in backupTrouble(s).map { "\(s.kind.title): \($0.lowercased())" } }.first ?? ""
            return NextStep(title: "The backup is not complete", detail: trouble, button: "Open Backup") { [weak self] in self?.show(.backups) }
        }
        return nil
    }

    // MARK: Security

    var security: SecurityLevel { !keys.isPlain ? .full : lock.rule == .never ? .none : .appLock }

    func setSecurity(_ new: SecurityLevel) async -> Bool {
        guard await SecurityLevel.set(new) else { return false }
        // Backups that can be reached follow at once. The others do at their next backup.
        if keys.hasKeys { for p in places.places { let home = BackupLayout.home(in: p.url); if FileManager.default.fileExists(atPath: home.path) { try? await keys.writeCopy(into: home) } } }
        return true
    }

    // MARK: Checking

    var ready: [any ArchiveSection] { sections.filter { $0.state == .ready } }
    var isChecking: Bool { sections.contains { $0.isChecking } }
    var needsAttention: Bool { sections.contains { $0.needsAttention } }
    var isPaused: Bool { !ready.isEmpty && ready.allSatisfy { $0.isPaused } }

    func checkAll() async { await forEach { if $0.state == .ready { await $0.check(trigger: "manual") } } }
    func checkIfDue(trigger: String) async {
        updates.lookIfDue()
        await forEach { await $0.checkIfDue(trigger: trigger) }
    }
    func setPaused(_ on: Bool) {
        ready.forEach { $0.isPaused = on }
        if !on { Task { await checkIfDue(trigger: "resume") } }
    }

    // MARK: Protection, in the three questions of the home screen

    enum Protection: Equatable { case none, good, warning }

    /// The start of the oldest last good check: everything on this Mac by then is archived.
    var archivedThrough: Date? { ready.contains { $0.archivedThrough == nil } ? nil : ready.compactMap(\.archivedThrough).min() }
    var checkProtection: Protection { ready.isEmpty ? .none : ready.contains { $0.checkTrouble != nil || $0.archivedThrough == nil && !$0.isChecking } ? .warning : .good }

    /// What is wrong with an archive's backups, in two or three words. Nil if one of them is recent, whole and not on this Mac.
    func backupTrouble(_ s: any ArchiveSection, now: Date = Date()) -> String? {
        var best = "Not backed up"
        for p in places.places {
            guard let b = s.backupStatus(p.id), let last = b.lastSuccess, b.problem == nil else { continue }
            // Without a schedule nothing is ever late, but a backup from long ago is not a good one.
            if b.isLate || now.timeIntervalSince(last) > 35 * 86_400 { best = "Backup is old" }
            else if p.isOnThisMac { best = "Only on this Mac" }
            else if b.waitingForUpload > 0 { best = "Still uploading" }
            else { return nil }
        }
        return best
    }

    func backupProtection(_ s: any ArchiveSection) -> Protection {
        guard s.state == .ready else { return .none }
        return backupTrouble(s) == nil ? .good : .warning
    }
    var backedUp: Int { ready.count { backupProtection($0) == .good } }
    var backupProtection: Protection { ready.isEmpty ? .none : backedUp == ready.count ? .good : .warning }
    var isOnlyOnThisMac: Bool { !places.places.isEmpty && places.places.allSatisfy(\.isOnThisMac) }
    var newestBackup: (date: Date, place: String)? {
        places.places.flatMap { p in ready.compactMap { $0.backupStatus(p.id)?.lastSuccess.map { ($0, p.name) } } }.max { $0.0 < $1.0 }
    }

    var keyProtection: Protection {
        switch keys.state {
        case .empty: .none
        case .needsKey, .failed: .warning
        case .open: !keys.isPlain && (keys.savedAt == nil || keys.isTestDue()) ? .warning : .good
        }
    }
    var isProtected: Bool { ![checkProtection, backupProtection, keyProtection].contains(.warning) }

    // MARK: Backups

    /// The sheet belongs to the applet, whose screens have to be up for it.
    func goBack(_ kind: ArchiveKind) {
        show(.archive(kind))
        section(kind).startEarlierRestore()
    }

    var archiveFolders: [URL] { ready.map(\.archiveURL) }
    @ObservationIgnored private var stopping = false
    /// How far a backup that was started here is: which applet of how many.
    private(set) var round: (place: UUID, done: Int, of: Int)?
    func backUp(_ place: UUID) async { await each(place) { await $0.backUp(place) } }
    func verify(_ place: UUID) async { await each(place) { await $0.verifyBackup(place) } }
    private func each(_ place: UUID, _ body: (any ArchiveSection) async -> Void) async {
        guard round == nil else { return }
        stopping = false
        let all = ready
        defer { round = nil }
        for (n, s) in all.enumerated() where !stopping { round = (place, n, all.count); await body(s) }
    }

    /// The one backup in a place, as a whole.
    struct PlaceStatus { var last: Date?, isComplete = false, progress: Double?, isVerifying = false, trouble: String?, size: Int64 = 0, uploading = 0, verified: Date? }
    func status(of place: BackupPlace) -> PlaceStatus {
        let all = ready.compactMap { s in s.backupStatus(place.id).map { (s, $0) } }
        var out = PlaceStatus()
        guard !all.isEmpty else { return out }
        out.isComplete = all.allSatisfy { $0.1.lastSuccess != nil }
        // As old as its oldest part.
        out.last = out.isComplete ? all.compactMap { $0.1.lastSuccess }.min() : nil
        out.verified = all.contains { $0.1.verifiedAt == nil } ? nil : all.compactMap { $0.1.verifiedAt }.min()
        out.trouble = all.first { $0.1.problem != nil }.map { "\($0.0.kind.title): \($0.1.problem!)" }
        out.size = all.reduce(0) { $0 + $1.1.size }
        out.uploading = all.reduce(0) { $0 + $1.1.waitingForUpload }
        if let running = all.first(where: { $0.1.progress != nil }) {
            out.isVerifying = running.1.isVerifying
            let part = min(running.1.progress ?? 0, 1)
            out.progress = round.map { $0.place == place.id ? (Double($0.done) + part) / Double($0.of) : part } ?? part
        } else if round?.place == place.id { out.progress = Double(round!.done) / Double(round!.of) }
        return out
    }
    func isWorking(_ place: UUID) -> Bool { ready.contains { $0.backupStatus(place)?.progress != nil } }
    /// Stops what runs and what waits for its turn.
    func cancelBackups() { stopping = true; sections.forEach { $0.cancelBackup() } }
    /// Why an applet that was set up does not open.
    func trouble(_ kind: ArchiveKind) -> String? {
        switch section(kind).state {
        case .failed(let text): text
        case .needsKey: "Needs its recovery key."
        default: nil
        }
    }
    var isWorking: Bool { places.places.contains { isWorking($0.id) } }
    var missing: [any ArchiveSection] { sections.filter { if case .setup = $0.state { true } else { false } } }

    // MARK: Quitting

    var isBusy: Bool { restore?.isRunning == true || sections.contains { $0.isBusy } }
    func cancelWork() {
        // No other backup or restore begins after the one that is cancelled.
        stopping = true
        restore?.isStopped = true
        sections.filter { $0.isBusy }.forEach { $0.cancelWork() }
    }

    /// A new recovery key only helps if it can hold every archive's own key, so all of them have to be open.
    var canMakeNewKey: Bool { sections.allSatisfy { if case .setup = $0.state { true } else { $0.state == .ready } } && !ready.isEmpty }
}
