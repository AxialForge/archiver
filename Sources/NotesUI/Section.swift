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
    var advice: String? { checkProblem ?? backup.advice ?? waitingFiles }

    func appeared() async { await windowOpened() }
    func disappeared() { windowClosed() }
    func removeOpenedFiles() { OpenedFiles.removeAll() }

    var isBusy: Bool { backup.isRunning || latestRestore?.isRunning == true }
    func cancelWork() {
        
        backup.cancel()
        latestRestore?.cancel()
    }

    var screens: AnyView { AnyView(RootView().environment(self)) }
    var menuItems: AnyView { AnyView(ArchiveMenu().environment(self)) }
}

private struct ArchiveMenu: View {
    @Environment(AppModel.self) private var model
    var body: some View { Button("All Notes") { model.show(scope: .all) }.disabled(model.phase != .ready || model.lock.isLocked) }
}
