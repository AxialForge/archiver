import ArchiverKit
import ContactsCore
import SwiftUI

struct SetupView: View {
    @Environment(AppModel.self) private var model
    @State private var isAllowed = false
    @State private var wasRefused = false
    /// Opened from a disk image, or run by macOS from a hidden copy because it was never moved.
    private static let mustMove = ["/Volumes/", "/AppTranslocation/"].contains { Bundle.main.bundlePath.contains($0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(model.canTakeOver ? "Continue your contacts archive" : "Set up your contacts archive").font(.system(size: 26, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text("Archiver reads Contacts and never changes it. It keeps an encrypted archive on this Mac and sends nothing anywhere.").foregroundStyle(.secondary)
            if model.canTakeOver { TakeOverNote(place: model.place) }
            if Self.mustMove {
                Label("Move Archiver to your Applications folder first, then open it from there.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Palette.warningText).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Palette.warning, in: .rect(cornerRadius: 8))
            }
            GoodToKnow()
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Access to Contacts").fontWeight(.semibold)
                    Text(wasRefused && !isAllowed ? "Turn on Archiver in System Settings, then come back here." : "macOS asks you once.").foregroundStyle(.secondary)
                }
                Spacer()
                if isAllowed { Badge("Allowed", .good) } else if wasRefused {
                    Link("Open System Settings", destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts")!).buttonStyle(.borderedProminent).controlSize(.large)
                } else {
                    Button("Allow access…") { Task { isAllowed = await AppleContacts.askPermission(); wasRefused = !isAllowed } }.buttonStyle(.borderedProminent).controlSize(.large).disabled(Self.mustMove)
                }
            }
            .padding(.vertical, 8)
            HStack {
                Button("Restore from a backup instead…") { model.startRestore() }.buttonStyle(.link).disabled(Self.mustMove)
                Spacer()
                Button(model.canTakeOver ? "Continue this archive" : "Start the archive") { Task { await model.createArchive() } }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!isAllowed || Self.mustMove || (model.canTakeOver && model.place.isOldAppRunning))
            }
        }
        .font(.system(size: 14)).frame(maxWidth: 640).padding(36)
        .task {
            // Notices a permission given in System Settings.
            while !Task.isCancelled {
                isAllowed = LaunchOptions.current.isAllowed
                if !isAllowed, !AppleContacts.isUndecided { wasRefused = true }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

private struct GoodToKnow: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("History starts at the first check. What changed before that cannot be found.", systemImage: "flag")
            Label("It starts at login and looks every 15 minutes from the menu bar.", systemImage: "clock")
            Label("Notes on cards are left out. Apple only allows reading them with a special permission.", systemImage: "note.text")
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
    }
}

struct RecoveryKeyView: View {
    let key: String
    @Environment(AppModel.self) private var model
    @State private var isSaved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Save your recovery key").font(.system(size: 26, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text("If this Mac is lost or its Keychain is erased, this key is the only way to open a copy of your archive. Write it down or put it in a password manager, not only on this Mac.").foregroundStyle(.secondary)
            Text(key).font(.system(size: 17, design: .monospaced)).textSelection(.enabled).padding(16)
                .frame(maxWidth: .infinity, alignment: .leading).background(.quaternary, in: .rect(cornerRadius: 10))
            Toggle("I have saved this key somewhere other than this Mac", isOn: $isSaved)
            HStack {
                Spacer()
                Button("Continue") { Task { await model.recoveryKeySaved() } }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!isSaved)
            }
        }
        .font(.system(size: 14)).frame(maxWidth: 620).padding(36)
    }
}

struct EnterKeyView: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Enter your recovery key").font(.system(size: 26, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text("The key for this archive is not in this Mac's Keychain.").foregroundStyle(.secondary)
            TextField("Recovery key", text: $text, axis: .vertical).lineLimit(2, reservesSpace: true).font(.system(size: 15, design: .monospaced)).textFieldStyle(.roundedBorder)
            if let problem { Text(problem).foregroundStyle(Palette.warningText) }
            HStack {
                Spacer()
                Button("Open archive") { Task { problem = await model.open(with: text) } }.buttonStyle(.borderedProminent).controlSize(.large).disabled(text.isEmpty)
            }
        }
        .font(.system(size: 14)).frame(maxWidth: 620).padding(36)
    }
}
