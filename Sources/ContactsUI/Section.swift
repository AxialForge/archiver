import ArchiverKit
import ContactsCore
import SwiftUI

public enum ContactsArchive {
    /// The one thing the app sees of this module.
    @MainActor public static func makeSection() -> any ArchiveSection { AppModel() }
}

extension AppModel: ArchiveSection {
    var kind: ArchiveKind { .contacts }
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
        return [.init(s.people, "contact", "contacts"), .init(s.earlierVersions, "change", "changes"), .init(s.photos, "photo", "photos")]
    }
    var archivedThrough: Date? { status?.lastGoodCheck.map(Date.init(ms:)) }
    var isPaused: Bool {
        get { settings.isPaused }
        set { settings.isPaused = newValue }
    }
    var advice: String? { problem ?? backup.advice ?? (status?.missing).flatMap { $0 > 0 ? Format.count($0, "contact missing", "contacts missing") : nil } }
    func checkIfDue(trigger: String) async { await checkIfDue() }

    func appeared() async { await windowOpened() }
    func disappeared() { windowClosed() }
    func removeOpenedFiles() {  }

    var isBusy: Bool { latestExport?.isRunning == true || backup.isRunning || latestRestore?.isRunning == true }
    func cancelWork() {
        latestExport?.cancel()
        backup.cancel()
        latestRestore?.cancel()
    }

    var screens: AnyView { AnyView(RootView().environment(self)) }
    var menuItems: AnyView { AnyView(ArchiveMenu().environment(self)) }
}

private struct ArchiveMenu: View {
    @Environment(AppModel.self) private var model
    var body: some View { Button("Export Contacts…") { model.startExport() }.keyboardShortcut("e").disabled(!model.canExport) }
}
