import ArchiverKit
import MessagesCore
import SwiftUI

public enum MessagesArchive {
    /// The one thing the app sees of this module.
    @MainActor public static func makeSection() -> any ArchiveSection { AppModel() }
}

extension AppModel: ArchiveSection {
    var kind: ArchiveKind { .messages }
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
        return [.init(s.messages, "message", "messages"), .init(s.mediaFiles, "media file", "media files"), .init(s.calls, "call", "calls")]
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
    var body: some View {
        let isOpen = model.phase == .ready && !model.lock.isLocked && model.export == nil
        Button("Export Conversation…") { model.exportOpenChat() }.keyboardShortcut("e").disabled(!isOpen || model.chat == nil || model.section != .conversations)
        Button("Export Everything…") { model.exportEverything() }.disabled(!isOpen)
        Divider()
        ConversationCommands()
    }
}

/// What the right-click menu offers, for the chats that are selected.
private struct ConversationCommands: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let chosen = model.section == .conversations ? model.selectedConversations : []
        if chosen.isEmpty { Text("Select a conversation first") } else {
            LabelMenu(senders: chosen.flatMap(\.addresses), current: chosen.map { $0.isLabelChosen ? $0.label?.id : nil })
            SpamButtons(senders: chosen.flatMap(\.addresses), categories: Set(chosen.map(\.category)), hasMark: chosen.contains { $0.mark != nil })
            if chosen.count > 1, !chosen.contains(where: \.isGroup) { Button("Merge…") { model.mergeRequest = chosen } }
        }
    }
}
