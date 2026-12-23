import ArchiverBase
import ArchiverKit
import AppKit
import NotesCore
import Foundation
import Observation

@MainActor @Observable
final class AppModel {
    enum Phase: Equatable { case starting, setup, recovery(String), needsKey, failed(String), ready }
    enum Section: String, CaseIterable, Identifiable {
        case home = "Overview", notes = "Notes", memos = "Voice Memos", settings = "Settings"
        var id: Self { self }
        var symbol: String {
            switch self {
            case .home: "house"
            case .notes: "note.text"
            case .memos: "waveform"
            case .settings: "gearshape"
            }
        }
    }
    /// Which notes the list shows.
    enum Scope: String, CaseIterable, Identifiable {
        case all = "All", current = "In Notes now", deleted = "Deleted", changed = "With earlier versions", locked = "Locked"
        var id: Self { self }
        func includes(_ n: Archive.Note) -> Bool {
            switch self {
            case .all: true
            case .current: n.deleted == nil
            case .deleted: n.deleted != nil
            case .changed: n.versions > 1
            case .locked: n.isLocked
            }
        }
    }
    /// What the sidebar can select. A folder is the note list, filtered.
    enum SidebarItem: Hashable { case section(Section), folder(account: String, String) }

    private(set) var phase = Phase.starting
    var section = Section.home
    private(set) var library = Library()
    var scope = Scope.all
    private(set) var folder: SidebarItem?
    var sidebar: SidebarItem? {
        get { section == .notes ? folder ?? .section(.notes) : .section(section) }
        set {
            switch newValue {
            case .section(let s): (section, folder) = (s, nil)
            case .folder: (section, folder) = (.notes, newValue)
            case nil: break
            }
        }
    }
    var selection: Int64? { didSet { if selection != oldValue { selectionChanged() } } }
    private(set) var note: NoteModel?
    private(set) var hits: [Archive.NoteHit]?
    private(set) var status: Archive.Status?
    private(set) var lastRun: Archive.Run?
    private(set) var isChecking = false
    private(set) var checkProblem: String?
    private(set) var settings = AppSettings(defaults: LaunchOptions.current.defaults)
    let lock = ArchiveLock.shared
    let place = LaunchOptions.current.place
    var openProblem: String?
    var query = ""
    let voice = VoicePlayer()
    private(set) var archiveFolder = LaunchOptions.current.archiveFolder

    private(set) var backup = BackupModel(options: LaunchOptions.current)
    var restore: RestoreModel? { didSet { if let restore { latestRestore = restore } } }
    /// Kept apart from the sheet: when the app quits, macOS closes the sheet before asking whether it may.
    @ObservationIgnored private(set) var latestRestore: RestoreModel?

    @ObservationIgnored private(set) var reader: ArchiveReader?
    @ObservationIgnored private(set) var media: MediaReader?
    @ObservationIgnored private let options = LaunchOptions.current
    @ObservationIgnored private var starting: Task<Void, Never>?
    @ObservationIgnored private var isWindowOpen = false
    /// The note to return to after unlocking.
    @ObservationIgnored private var lastNote: Int64?
    /// Covers checks that failed before the archive could note them.
    private var lastAttempt: CheckSchedule.Attempt?

    init() { lock.whenLocked { [weak self] in self?.forgetContent() } }

    // MARK: Opening and setting up

    /// Safe to call from anywhere, any number of times.
    func start() async {
        if starting == nil {
            settle()
            starting = Task {
                if place.isRemembered, Archive.exists(at: archiveFolder) { await open() }
                else if place.isRemembered { phase = .failed("There is no archive in \(archiveFolder.path). If it is on another drive, attach that drive. Archiver keeps trying.") }
                else { phase = .setup }
            }
        }
        await starting?.value
    }

    /// The archive belongs in Archiver's own folder.
    private func settle() {
        place.settle()
        if place.isRemembered { archiveFolder = place.folder }
    }

    @ObservationIgnored private var isHeld = false
    /// The separate app's archive is where this one would go.
    var canTakeOver: Bool { !place.isRemembered && Archive.exists(at: archiveFolder) }

    func retry() async {
        isHeld = false
        if Archive.exists(at: archiveFolder) { await open() }
    }

    /// If the keys lie openly, a Keychain without this one is no reason to ask. False if there was nothing to mend.
    private func mendKey() -> Bool {
        let info = (try? Data(contentsOf: archiveFolder.appendingPathComponent("archive.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        guard let id = info?["id"] as? String, let own = KeyRing.shared.plainKey(for: id), let key = try? MasterKey(recoveryKey: own) else { return false }
        return (try? options.keyStore(id).save(key)) != nil
    }

    private func open() async {
        do {
            // Two connections, so decrypting pictures never holds up the message list.
            let folder = archiveFolder, options = options
            (reader, media) = try await Task.detached {
                (ArchiveReader(try Archive.open(at: folder, keyStore: options.keyStore)), MediaReader(try Archive.open(at: folder, keyStore: options.keyStore)))
            }.value
            phase = .ready
            enrollKey()
            followPlaces()
            await refreshStatus()
            if isWindowOpen { await windowOpened() }
        } catch ArchiveError.keyMissing { if mendKey() { await open() } else { phase = .needsKey } } catch ArchiveError.keychain(let code) {
            isHeld = true // asking again every half minute would be a flood of password questions
            phase = .failed("macOS did not hand over the key to this archive (\(code)). Try again, and choose Always Allow when macOS asks.")
        } catch { phase = .failed("\(error)") }
    }

    /// Notes are only read while there is an unlocked window to show them in.
    func windowOpened() async {
        isWindowOpen = true
        guard phase == .ready else { return }
        guard !lock.isLocked else { return }
        await refresh()
        if let lastNote { selection = lastNote }
        lastNote = nil
    }

    /// Locking drops what was read, so nothing private is left behind the lock screen.
    private func forgetContent() {
        voice.stop()
        lastNote = selection
        (selection, note, library, hits, query, openProblem, folder) = (nil, nil, Library(), nil, "", nil, nil)
        if restore?.isUnderWay != true { restore = nil } // one that has finished still has to be decided on
        OpenedFiles.removeAll()
        if let media { Task { await media.forgetThumbnails() } }
    }

    func windowClosed() {
        voice.stop()
        isWindowOpen = false
    }

    /// The one recovery key opens this archive too.
    private func enrollKey() {
        guard let id = reader?.archiveID, let key = try? options.keyStore(id).load()?.recoveryKey else { return }
        backup.archiveID = id
        KeyRing.shared.add(.notes, id: id, key: key)
    }

    func followPlaces() { if phase == .ready { backup.follow(BackupPlaces.shared.places) } }

    private func takeOver() {
        if canTakeOver { place.copyOldSettings(); (settings, backup) = (AppSettings(defaults: LaunchOptions.current.defaults), BackupModel(options: options)); BackupPlaces.shared.adopt(backup.places) }
        options.remember(folder: archiveFolder)
        LoginItem.set(true)
    }

    /// Nil if the owner did not confirm.
    func recoveryKey() async -> String? {
        guard let id = reader?.archiveID, await lock.confirm("show the recovery key") else { return nil }
        return try? options.keyStore(id).load()?.recoveryKey
    }

    /// Makes a new archive, or opens the one already in the chosen folder.
    /// The first one can take long. Nobody has to wait for it.
    private func firstCheck() { Task { await check() } }

    func setUp() async -> String? {
        guard phase == .setup else { return nil }
        guard isAllowed else { return "Archiver may not read this yet." }
        await createArchive()
        if case .failed(let text) = phase { return text }
        return nil
    }
    var isAllowed: Bool { canReadSources() }
    func allow() async { NSWorkspace.shared.open(MacAccess.fullDiskSettings) }
    func startEarlierRestore() { if phase == .ready { startRestore() } }

    func createArchive() async {
        if Archive.exists(at: archiveFolder) {
            takeOver()
            await open()
            return firstCheck()
        }
        do {
            let made = try Archive.create(at: archiveFolder, keyStore: options.keyStore)
            options.remember(folder: archiveFolder)
            KeyRing.shared.add(.notes, id: made.archive.id, key: made.key.recoveryKey)
            // Only the first archive has something to write down.
            let isKnown = KeyRing.shared.state == .open
            if isKnown, KeyRing.shared.isPlain || KeyRing.shared.savedAt != nil { return await recoveryKeySaved() }
            phase = .recovery(isKnown ? KeyRing.shared.recoveryKey ?? made.key.recoveryKey : made.key.recoveryKey)
        } catch { phase = .failed("\(error)") }
    }

    func recoveryKeySaved() async {
        await open()
        guard phase == .ready else { return }
        // On by default, as the setup screen says. The Settings screen turns it off.
        LoginItem.set(true)
        firstCheck()
    }

    func unlock(with recoveryKey: String) async -> String? {
        do {
            let info = (try? Data(contentsOf: archiveFolder.appendingPathComponent("archive.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let own = KeyRing.shared.archiveKey(for: info?["id"] as? String ?? "", typed: recoveryKey, near: BackupPlaces.shared.places.map(\.url))
            let key = try MasterKey(recoveryKey: own)
            try options.keyStore(Archive.open(at: archiveFolder, key: key).id).save(key)
        } catch { return "\(error)" }
        await open()
        return nil
    }

    /// Whether macOS lets this app read Notes (Full Disk Access). Asked without touching Notes itself:
    /// trying that without the permission makes macOS show a question, every time.
    func canReadSources() -> Bool {
        if (options.place.demo == nil), let isAllowed = FullDiskAccess.isOn { return isAllowed }
        guard let file = try? FileHandle(forReadingFrom: URL(fileURLWithPath: options.sources.notes)) else { return false }
        defer { try? file.close() }
        return (try? file.read(upToCount: 1)) != nil
    }

    // MARK: For the home screen

    func latest() async -> [LatestItem] {
        guard !lock.isLocked, let library = try? await reader?.library() else { return [] }
        return library.notes.sorted { ($0.deletedAt ?? $0.modifiedAt ?? 0) > ($1.deletedAt ?? $1.modifiedAt ?? 0) }.prefix(3).map {
            LatestItem(id: "\($0.id)", kind: .notes, symbol: "note.text", text: $0.title, detail: $0.deleted != nil ? "Deleted in Notes, kept here" : $0.isLocked ? "Locked by Notes" : $0.preview, date: Date(ms: $0.deletedAt ?? $0.modifiedAt ?? 0))
        }
    }

    // MARK: For the search and the summary

    func activity() async -> Activity? {
        guard phase == .ready, let times = try? await reader?.activity(since: Activity.since()) else { return nil }
        return Activity(times)
    }

    func find(_ text: String, limit: Int) async -> [FoundItem] {
        guard phase == .ready, !lock.isLocked, let hits = try? await reader?.search(text), let memos = try? await reader?.memos(matching: text), !lock.isLocked else { return [] }
        let plain: (String) -> String = { $0.filter { $0 != "\u{E000}" && $0 != "\u{E001}" } } // the marks around what matched
        return hits.prefix(limit).map { h in FoundItem(.notes, "\(h.note.id)", symbol: "note.text", title: h.note.title, detail: plain(h.snippet.isEmpty ? h.note.preview : h.snippet), date: Date(ms: h.note.modifiedAt ?? 0), ref: h.note.id) }
            + memos.prefix(max(2, limit / 2)).map { m in FoundItem(.notes, "memo \(m.id)", symbol: "waveform", title: m.name, detail: "Voice memo, \(Format.length(m.latest.duration))", date: Date(ms: m.recordedAt), ref: m.id, token: "memo") }
    }

    func reveal(_ item: FoundItem) { if item.token == "memo" { section = .memos } else { reveal(item.kind, item.ref) } }

    // MARK: For Insights

    /// Notes belong to no one, so they take no part in the counts.
    func insightFeed() async -> InsightFeed? { nil }
    func notes(mentioning name: String) async -> [LatestItem] {
        guard phase == .ready, !lock.isLocked, let hits = try? await reader?.notes(mentioning: name) else { return [] }
        return hits.map { h in LatestItem(id: "\(h.note.id)", kind: .notes, symbol: "note.text", text: h.note.title, detail: h.note.preview, date: Date(ms: h.note.modifiedAt ?? h.note.createdAt ?? 0)) }
    }
    func reveal(_ kind: InsightFeed.Kind?, _ ref: Int64) { show(note: ref) }

    // MARK: Restoring

    /// One without a sheet of its own. Quitting has to wait for it too.
    func track(_ r: RestoreModel) { latestRestore = r }

    func startRestore(from set: URL? = nil) {
        restore = RestoreModel(options: options, near: archiveFolder, source: set)
    }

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
        lastNote = nil
        (reader, media, status, lastRun, lastAttempt) = (nil, nil, nil, nil, nil)
        archiveFolder = restored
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
        guard !lock.isLocked else { return await refreshStatus() }
        do {
            let fresh = try await reader.library()
            // It may have locked while reading.
            if !lock.isLocked, fresh != library { library = fresh }
        } catch { checkProblem = "\(error)" }
        await refreshStatus()
        await note?.refresh()
        if hits != nil { await search() }
    }

    private func refreshStatus() async {
        guard let reader, let (status, run) = try? await reader.status() else { return }
        self.status = status
        lastRun = run
    }

    struct FolderGroup: Equatable { let account: String, folders: [String] }
    /// Every folder that has notes, also when only the archive still has them.
    var folders: [FolderGroup] {
        Dictionary(grouping: library.notes, by: \.account).map { account, notes in
            // "Trips / Norway" also needs a line for Trips, even if no note is in Trips itself.
            let all = Set(notes.map(\.folder)).filter { !$0.isEmpty }.reduce(into: Set<[String]>()) { out, f in
                let parts = f.components(separatedBy: " / ")
                for n in 1...parts.count { out.insert(Array(parts.prefix(n))) }
            }
            // Part by part, so that a folder is always right above what is in it.
            let sorted = all.sorted { a, b in
                for (x, y) in zip(a, b) where x != y { return x.localizedStandardCompare(y) == .orderedAscending }
                return a.count < b.count
            }
            return FolderGroup(account: account, folders: sorted.map { $0.joined(separator: " / ") })
        }
        .sorted { $0.account < $1.account }
    }

    /// What the list shows: pinned notes first, then the last changed.
    var shownNotes: [Archive.NoteHit] {
        func isWanted(_ n: Archive.Note) -> Bool {
            guard scope.includes(n) else { return false }
            if case .folder(let account, let name)? = folder { return n.account == account && (n.folder == name || n.folder.hasPrefix(name + " / ")) }
            return true
        }
        if let hits { return hits.filter { isWanted($0.note) } }
        let all = library.notes.filter(isWanted)
        return (all.filter { $0.isPinned && $0.deleted == nil } + all.filter { !$0.isPinned || $0.deleted != nil }).map { .init(note: $0, version: $0.latestVersion, snippet: "") }
    }

    func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let reader, !text.isEmpty else { hits = nil; return }
        // Wait for a pause in typing.
        guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { return }
        let found = (try? await reader.search(text)) ?? []
        if !Task.isCancelled, !lock.isLocked { hits = found }
    }

    private func selectionChanged() {
        guard let selection, !lock.isLocked, let reader else { note = nil; return }
        guard note?.id != selection else { return }
        let model = NoteModel(id: selection, reader: reader)
        note = model
        // A search can lead to words that only an earlier version has.
        let version = hits?.first { $0.id == selection }.flatMap { $0.isEarlier ? $0.version : nil }
        Task { await model.open(at: version) }
    }

    /// From another screen: shows the note, whatever filter is on.
    func show(note id: Int64) {
        (query, hits, scope, folder, section, selection) = ("", nil, .all, nil, .notes, id)
    }

    /// From Home.
    func show(scope new: Scope) { (query, hits, folder, section, scope) = ("", nil, nil, .notes, new) }

    func openRecording(_ sha256: String, named name: String) async {
        guard !lock.isLocked, let media else { return }
        do {
            let out = try await media.export([(sha256, name)])
            if lock.isLocked { OpenedFiles.removeAll() } else { OpenedFiles.show(out) }
        } catch { openProblem = "\(error)" }
    }

    func open(_ files: [NoteFile], named name: String? = nil) async {
        guard !lock.isLocked, let media, !files.isEmpty else { return }
        do {
            let out = try await media.export(files.compactMap { f in f.sha256.map { ($0, name ?? f.name) } })
            if lock.isLocked { OpenedFiles.removeAll() } else { OpenedFiles.show(out) }
        } catch { openProblem = "\(error)" }
    }

    // MARK: Checking

    /// The latest try, whether or not the archive could write it down.
    private var latest: CheckSchedule.Attempt? {
        [lastRun?.attempt, lastAttempt].compactMap { $0 }.max { $0.startedAt < $1.startedAt }
    }

    /// Called at launch, on wake and by the timer.
    func checkIfDue(trigger: String) async {
        // A drive that was missing may be back.
        if case .failed = phase, !isHeld, Archive.exists(at: archiveFolder) { await open() }
        guard phase == .ready, !isChecking else { return }
        let now = Date()
        // Files that waited for power should not wait for the next check too.
        let canCopyWaiting = (status?.postponedFiles ?? 0) > 0 && !postponesLargeFiles && !settings.isPaused && settings.interval != .never
            && (latest?.succeeded ?? true)
        if canCopyWaiting || settings.schedule.isDue(after: latest, now: now) { await check(trigger: trigger) }
        // After the check, so a backup has the latest.
        backup.runIfDue(folder: archiveFolder)
    }

    private var postponesLargeFiles: Bool { !settings.copiesLargeMediaOnBattery && Power.isOnBattery }

    func check(trigger: String = "manual") async {
        guard !isChecking, phase == .ready else { return }
        isChecking = true
        defer { isChecking = false }
        let folder = archiveFolder, options = options, startedAt = Date()
        let copiesLarge = settings.copiesLargeMediaOnBattery
        // Keeps macOS from slowing the check down while no window is open. The Mac may still sleep.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Archiving notes")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        var hasNews = false
        // Without the permission, macOS would ask the user about it at every check.
        guard !(options.place.demo == nil) || FullDiskAccess.isOn != false else {
            lastAttempt = .init(startedAt: startedAt, succeeded: false)
            checkProblem = "\(ArchiveError.noAccess("Notes"))"
            return
        }
        do {
            let summary = try await Task.detached(priority: .utility) {
                let importer = Importer(archive: try Archive.open(at: folder, keyStore: options.keyStore), paths: options.sources)
                // Asked for each file, so unplugging halfway through is noticed.
                importer.postpone = { size in !copiesLarge && size > Power.largeFile && Power.isOnBattery }
                return try importer.run(trigger: trigger)
            }.value
            lastAttempt = .init(startedAt: startedAt, succeeded: true)
            hasNews = summary.newNotes + summary.newVersions + summary.newMemos + summary.newFiles > 0
            checkProblem = nil
        } catch ArchiveError.alreadyRunning {
            // Another copy, such as the command line tool, is doing it.
            lastAttempt = .init(startedAt: startedAt, succeeded: false)
        } catch {
            lastAttempt = .init(startedAt: startedAt, succeeded: false)
            checkProblem = "\(error)"
        }
        await refreshStatus()
        if lastAttempt?.succeeded == true { await bookReminder() }
        if isWindowOpen, hasNews || trigger == "manual" {
            await refresh()
        }
    }

    // MARK: The reminder

    private var lastGoodCheck: Date? { status?.archivedThrough.map(Date.init(ms:)) }

    func bookReminder() async {
        guard settings.reminderDays > 0, let lastGoodCheck else { return reminder.cancel() }
        // macOS asks only once. Do it while the user is looking, not from the background.
        if isWindowOpen, (options.place.demo == nil) { await reminder.askPermission() }
        await reminder.book(lastCheck: lastGoodCheck, days: settings.reminderDays)
    }

    func remindTomorrow() async {
        if let lastGoodCheck { await reminder.remindTomorrow(lastCheck: lastGoodCheck) }
    }

    // MARK: Words for the sidebar and the menu bar

    var needsAttention: Bool {
        if checkProblem != nil || phase == .ready && backup.needsAttention { return true }
        switch phase {
        case .failed, .needsKey: return true
        default: return false
        }
    }

    func nextCheckText(now: Date) -> String {
        let now = max(now, Date()) // a view can ask with a time from before the last check
        if isChecking { return "running now" }
        if settings.isPaused { return "paused" }
        guard let next = settings.schedule.next(after: latest, now: now) else { return "when you ask" }
        let minutes = Int((next.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 0 { return "in a moment" }
        return minutes < 60 ? "in \(minutes) min" : "in \(Int((Double(minutes) / 60).rounded())) hr"
    }

    var lastCheckText: String {
        guard let lastRun else { return "None yet" }
        switch lastRun.status {
        case "ok":
            let parts = [(lastRun.newNotes, "new note", "new notes"), (lastRun.newVersions, "change", "changes"), (lastRun.newMemos, "new recording", "new recordings")]
                .filter { $0.0 > 0 }.map { Format.count($0.0, $0.1, $0.2) }
            return parts.isEmpty ? "Nothing new" : parts.joined(separator: ", ")
        case "running": return isChecking ? "Running" : "Interrupted"
        default: return lastRun.status.capitalized
        }
    }

    /// "2 files not on this Mac, 1 waiting for power", or nil if every file is archived.
    var waitingFiles: String? {
        guard let status, status.missingFiles > 0 else { return nil }
        let away = status.missingFiles - status.postponedFiles
        return [away > 0 ? "\(away) \(away == 1 ? "file" : "files") not on this Mac" : nil,
                status.postponedFiles > 0 ? "\(status.postponedFiles) \(status.postponedFiles == 1 ? "file" : "files") waiting for power" : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }
}
