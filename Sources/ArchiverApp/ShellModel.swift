import ArchiverKit
import ContactsUI
import MessagesUI
import NotesUI
import Observation
import SwiftUI
import VoicemailUI

/// The four archives, and which one the window shows.
@MainActor @Observable
final class ShellModel {
    enum Screen: Hashable { case home, archive(ArchiveKind), settings }

    @ObservationIgnored let sections: [any ArchiveSection] = [MessagesArchive.makeSection(), VoicemailArchive.makeSection(), ContactsArchive.makeSection(), NotesArchive.makeSection()]
    let lock = ArchiveLock.shared
    let updates = UpdateModel()
    private(set) var screen = Screen.home
    private(set) var hasStarted = false
    @ObservationIgnored private var isWindowOpen = false
    @ObservationIgnored private var starting: Task<Void, Never>?

    func section(_ kind: ArchiveKind) -> any ArchiveSection { sections.first { $0.kind == kind }! }
    var current: (any ArchiveSection)? { if case .archive(let kind) = screen { section(kind) } else { nil } }

    // MARK: Starting

    /// Safe to call from anywhere, any number of times.
    func start() async {
        if starting == nil {
            starting = Task {
                await forEach { await $0.start() }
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
        if lock.isLocked { await unlock() } else { await current?.appeared() }
    }

    func windowClosed() {
        isWindowOpen = false
        sections.forEach { $0.disappeared(); $0.removeOpenedFiles() }
        lock.cancel()
        lock.handle(.windowClosed)
    }

    func unlock(passwordOnly: Bool = false) async {
        if await lock.unlock(passwordOnly: passwordOnly) { await current?.appeared() }
    }

    func show(_ new: Screen) {
        guard new != screen else { return }
        current?.disappeared()
        screen = new
        if isWindowOpen, let current { Task { await current.appeared() } }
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

    // MARK: Quitting

    var isBusy: Bool { sections.contains { $0.isBusy } }
    func cancelWork() { sections.filter { $0.isBusy }.forEach { $0.cancelWork() } }
}
