import AppKit
import ArchiverBase
import ArchiverKit
import SwiftUI

/// What holds for the whole app. Schedules, backups and recovery keys belong to each archive.
struct AppSettingsView: View {
    @Environment(ShellModel.self) private var model

    var body: some View {
        @Bindable var choices = AppChoices.shared
        Form {
            Section("Appearance") { Picker("Theme", selection: $choices.theme) { ForEach(Theme.allCases) { Text($0.name).tag($0) } } }
            LockSection()
            if model.security == .full { KeySection() }
            Section { StartAtLoginRow() } header: { Text("Archiving") } footer: {
                note("How often each archive checks is in that applet's own settings.")
            }
            WordsSection()
            UpdateSection()
        }
        .formStyle(.grouped).frame(maxWidth: 760).frame(maxWidth: .infinity)
        .navigationTitle("Settings").navigationSubtitle("")
    }
}

/// Notes under a form section. macOS would put them on the right.
private func note(_ text: LocalizedStringKey) -> some View {
    Text(text).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
}

private struct LockSection: View {
    @Environment(ShellModel.self) private var model
    @State private var problem: String?

    var body: some View {
        @Bindable var lock = model.lock
        Section {
            LevelPicker { new in
                problem = nil
                if await model.setSecurity(new) { if new == .full, model.keys.savedAt == nil { model.keySheet = .show } } else { problem = "The security level was not changed." }
            }
            .padding(.vertical, 4)
            if let problem { Text(problem).foregroundStyle(.orange) }
            if model.security != .none {
                Picker(selection: $lock.chosenRule) {
                    Text("1 minute").tag(LockRule.oneMinute)
                    Text("5 minutes").tag(LockRule.fiveMinutes)
                    Text("Only when the window closes").tag(LockRule.closingWindow)
                } label: {
                    Text("Lock when not used for")
                    Text("It also locks when the Mac sleeps or its screen locks. Checks keep running, and exports ask too.")
                }
            }
        } header: { Text("Security") } footer: { note("One level for all applets and their backup. You can change it at any time. After a change to full encryption, a drive that is not connected follows at its next backup. Copies made before that stay readable.") }
    }
}

private struct KeySection: View {
    @Environment(ShellModel.self) private var model

    var body: some View {
        let keys = model.keys
        Section {
            switch keys.state {
            case .empty: Text("You get one with your first archive.").foregroundStyle(.secondary)
            case .needsKey:
                LabeledContent { Button("Enter Key…") { model.keySheet = .unlock } } label: { Text("Not on this Mac"); Text("The Keychain no longer has it.") }
            case .failed(let text): Text(text).foregroundStyle(.orange)
            case .open:
                LabeledContent {
                    Button("Show…") { model.keySheet = .show }
                } label: {
                    Text("Your recovery key")
                    Text(keys.savedAt.map { "You saved it on \($0.formatted(date: .abbreviated, time: .omitted))." } ?? "You have not saved it yet.")
                }
                if keys.savedAt != nil {
                    LabeledContent { Button("Test…") { model.keySheet = .test } } label: {
                        Text("Do you still have it?")
                        Text(keys.testedAt.map { "Last tested on \($0.formatted(date: .abbreviated, time: .omitted))." } ?? "Type it in once to be sure.")
                    }
                }
            }
        } header: { Text("Recovery key") } footer: { note("One key for all archives and their backups. Anyone who has it and one of your backups can read everything, so keep the two apart.") }
    }
}

private struct StartAtLoginRow: View {
    @State private var isOn = false
    @State private var problem: String?

    var body: some View {
        // macOS keeps this setting. It can also be changed in System Settings, so read it, never assume it.
        Toggle(isOn: $isOn) {
            Text("Start at login")
            Text(problem ?? "Keeps the menu bar item running.")
        }
        .disabled(!LoginItem.isReal)
        .onAppear { isOn = LoginItem.isOn }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in isOn = LoginItem.isOn }
        .onChange(of: isOn) { _, on in
            guard on != LoginItem.isOn else { return }
            problem = LoginItem.set(on)
            isOn = LoginItem.isOn
        }
    }
}

private struct WordsSection: View {
    @Environment(ShellModel.self) private var model
    var body: some View {
        @Bindable var words = model.words
        Section {
            Toggle(isOn: $words.isOn) {
                Text("Search inside pictures and recordings")
                Text(detail)
            }
        } header: { Text("Search") } footer: {
            note("macOS reads the words on this Mac. Nothing is sent anywhere. What it finds is kept in an encrypted file here, not in the backup, and turning this off deletes that file. Videos are not included.")
        }
    }
    private var detail: String {
        let w = model.words
        guard w.isOn else { return "Finds text in photos and scans, and what is said in audio messages and voice memos." }
        guard let p = w.progress else { return "Starts when this Mac is on power. The first round can take hours." }
        let sound = w.hearsRecordings == false ? " Recordings are left out, because macOS has no speech model for your language yet." : ""
        return (p.done >= p.of ? "Everything is read: \(p.of.formatted()) files." : "\(p.done.formatted()) of \(p.of.formatted()) files read." + (w.isRunning ? "" : " Goes on when this Mac is on power.")) + sound
    }
}

private struct UpdateSection: View {
    @Environment(ShellModel.self) private var model

    var body: some View {
        @Bindable var updates = model.updates
        Section {
            Toggle(isOn: $updates.isOn) {
                Text("Look for new versions")
                Text("Asks GitHub once a day. This is the only time the app goes online by itself.")
            }
            if updates.isOn {
                LabeledContent("This is version \(AppVersion.current)") {
                    if let new = updates.found { Link("Version \(new.version) is available", destination: new.page) }
                    else if let problem = updates.problem { Text(problem) } else if updates.isLooking { ProgressView().controlSize(.small) } else { Text("No newer version found") }
                }
            }
        } header: { Text("Updates") } footer: {
            note("GitHub sees your internet address, as with any website. Nothing about you or your archives is sent. Nothing is downloaded or installed by itself.")
        }
    }
}
