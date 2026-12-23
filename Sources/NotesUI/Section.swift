import ArchiverKit
import NotesCore
import SwiftUI

public enum NotesArchive {
    /// The one thing the app sees of this module.
    @MainActor public static func makeSection() -> any ArchiveSection { AppModel() }
}

extension AppModel: ArchiveSection {
    var kind: ArchiveKind { .notes }
    var state: SectionState {
        switch phase {
        case .starting: .starting
        case .setup: .setup(found: canTakeOver)
        case .recovery, .needsKey: .needsKey
        case .failed(let text): .failed(text)
        case .ready: .ready
        }
    }
    var facts: [SectionFact] {
        guard let s = status else { return [] }
        return [.init(s.notes, "note", "notes"), .init(s.versions, "version", "versions"), .init(s.memos, "voice memo", "voice memos")]
    }
    var archivedThrough: Date? { status?.archivedThrough.map(Date.init(ms:)) }
    var isPaused: Bool {
        get { settings.isPaused }
        set { settings.isPaused = newValue }
    }
    var checkTrouble: String? { checkProblem }
    var advice: String? { checkProblem ?? backup.advice ?? waitingFiles }

    func appeared() async { await windowOpened() }
    func disappeared() { windowClosed() }
    func removeOpenedFiles() { OpenedFiles.removeAll() }

    var isBusy: Bool { backup.isRunning || latestRestore?.isRunning == true }
    func cancelWork() {
        
        backup.cancel()
        latestRestore?.cancel()
    }

    var archiveURL: URL { archiveFolder }
    func backupStatus(_ place: UUID) -> BackupStatus? { phase == .ready ? backup.status(place) : nil }
    func backUp(_ place: UUID) async { 
        guard phase == .ready else { return }
        await backup.backUp(place, folder: archiveFolder)
        if backup.needsReread(place) { await backup.verify(place) }
    }
    func verifyBackup(_ place: UUID) async { if phase == .ready { await backup.verify(place) } }
    func rehearse(_ place: UUID) async -> Rehearsal? { phase == .ready ? await backup.rehearse(place) : nil }
    func cancelBackup() { backup.cancel() }
    func readBackups() async { if phase == .ready { await backup.readAll() } }

    /// Newest first. A drive can hold backups of several Macs.
    private nonisolated static func backups(in place: URL) -> [(set: BackupSet, date: Date)] {
        BackupLayout.folders(in: place).flatMap(BackupSet.all).compactMap { s in s.snapshots().first.map { (s, $0.createdAt) } }.sorted { $0.date > $1.date }
    }
    func newestBackup(in place: URL) async -> Date? { await Task.detached { Self.backups(in: place).first?.date }.value }

    func restoreNewest(from place: URL, key: String) async -> RestoreOutcome {
        guard phase == .setup else { return .failed("There is already an archive on this Mac.") }
        let all = await Task.detached { Self.backups(in: place) }.value
        guard !all.isEmpty else { return .failed("There is no backup of it here.") }
        // A drive can hold backups of several Macs. The newest that this key opens is the one.
        var opened: (set: BackupSet, point: BackupSet.Snapshot)?
        for (set, _) in all where opened == nil {
            let own = KeyRing.shared.archiveKey(for: set.archiveID, typed: key, near: [place, set.folder.deletingLastPathComponent(), set.folder])
            guard let mine = try? MasterKey(recoveryKey: own) else { return .failed("\(ArchiveError.badRecoveryKey)") }
            opened = await Task.detached { set.newestWhole().flatMap { point in (try? Restorer(set, key: mine)).map { _ in (set, point) } } }.value
        }
        guard let opened else { return .failed("That key does not open this backup, or no restore point in it is whole.") }
        let r = RestoreModel(options: LaunchOptions.current, near: archiveFolder, source: opened.set.folder)
        (r.typedKey, r.chosen) = (key, opened.point.name)
        track(r)
        await r.run()
        guard case .finished(let result) = r.phase else {
            if case .failed(let text) = r.phase { return .failed(text) }
            return .failed(r.problem ?? "It was stopped.")
        }
        // The restored copy is whole. Say where it is, rather than leave it unmentioned.
        if let problem = await use(result.folder, typedKey: r.usedKey) { return .failed("\(problem) The restored copy is in \(result.folder.path).") }
        return .restored(from: opened.point.createdAt, lost: result.lostMedia)
    }

    var screens: AnyView { AnyView(RootView().environment(self)) }
    var menuItems: AnyView { AnyView(ArchiveMenu().environment(self)) }
}

private struct ArchiveMenu: View {
    @Environment(AppModel.self) private var model
    var body: some View { Button("All Notes") { model.show(scope: .all) }.disabled(model.phase != .ready || model.lock.isLocked) }
}
