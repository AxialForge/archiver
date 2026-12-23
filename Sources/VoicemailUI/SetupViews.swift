import AppKit
import ArchiverKit
import SwiftUI
import VoicemailCore

struct SetupView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        AppletSetup(kind: model.kind, place: model.place, canTakeOver: model.canTakeOver, isAllowed: { model.isAllowed }, allow: { await model.allow() },
                    start: { await model.createArchive() }, restore: { model.startRestore() })
    }
}

struct RecoveryKeyView: View {
    let key: String
    @Environment(AppModel.self) private var model
    var body: some View { SaveKeyView(key: key) { await model.recoveryKeySaved() } }
}

struct EnterKeyView: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Enter your recovery key").font(.system(size: 26, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text("The key for \(model.folder.path) is not in this Mac's Keychain.").foregroundStyle(.secondary)
            KeyField(text: $text)
            if let problem { Text(problem).foregroundStyle(Palette.warningText) }
            HStack {
                Spacer()
                Button("Open archive") { Task { problem = await model.unlock(with: text) } }.buttonStyle(.borderedProminent).controlSize(.large).disabled(text.isEmpty)
            }
        }
        .font(.system(size: 14)).frame(maxWidth: 620).padding(36)
    }
}
