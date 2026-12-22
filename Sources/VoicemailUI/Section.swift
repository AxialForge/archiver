import ArchiverKit
import VoicemailCore
import SwiftUI

public enum VoicemailArchive {
    /// The one thing the app sees of this module.
    @MainActor public static func makeSection() -> any ArchiveSection { AppModel() }
}

extension AppModel: ArchiveSection {
    var kind: ArchiveKind { .voicemail }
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
        return [.init(s.voicemails, "voicemail", "voicemails"), .init(s.withTranscript, "transcript", "transcripts"), .init(s.goneButKept, "kept after deletion", "kept after deletion")]
    }
    var archivedThrough: Date? { status?.archivedThrough.map(Date.init(ms:)) }
    var isPaused: Bool {
        get { settings.isPaused }
        set { settings.isPaused = newValue }
    }
    var advice: String? { checkProblem ?? backup.advice ?? missingText }

    func appeared() async { await windowOpened() }
    func disappeared() { windowClosed() }
    func removeOpenedFiles() {  }

    var isBusy: Bool { isExporting || backup.isRunning || latestRestore?.isRunning == true }
    func cancelWork() {
        cancelExport()
        backup.cancel()
        latestRestore?.cancel()
    }

    var screens: AnyView { AnyView(RootView().environment(self)) }
    var menuItems: AnyView { AnyView(ArchiveMenu().environment(self)) }
}

private struct ArchiveMenu: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let isOpen = model.phase == .ready && !model.lock.isLocked
        Button(model.player.isPlaying ? "Pause" : "Play") { model.player.toggle() }.keyboardShortcut("p").disabled(!isOpen || model.player.length == 0)
        Button("Save a Copy…") { if let v = model.selected { model.saveCopy(of: v) } }.keyboardShortcut("s").disabled(!isOpen || model.selected?.recording == nil)
        Button("Export Everything…") { model.export(model.voicemails, title: "Voicemails") }.keyboardShortcut("e").disabled(!isOpen || model.isExporting || model.voicemails.isEmpty)
    }
}
