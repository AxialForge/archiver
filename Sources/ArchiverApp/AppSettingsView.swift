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
            Section { StartAtLoginRow() } header: { Text("Archiving") } footer: {
                note("How often each archive checks, where it is backed up and its recovery key are in that archive's own settings.")
            }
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

    var body: some View {
        @Bindable var lock = model.lock
        Section {
            Toggle(isOn: $lock.isRequired) {
                Text(lock.hasTouchID ? "Require Touch ID to open" : "Require your password to open")
                Text(lock.isAvailable ? "Your Mac password always works too." : "This Mac account has no password, so the archives cannot be locked.")
            }
            .disabled(!lock.isAvailable)
            if lock.rule != .never {
                Picker(selection: $lock.chosenRule) {
                    Text("1 minute").tag(LockRule.oneMinute)
                    Text("5 minutes").tag(LockRule.fiveMinutes)
                    Text("Only when the window closes").tag(LockRule.closingWindow)
                } label: {
                    Text("Lock when not used for")
                    Text("It also locks when the Mac sleeps or its screen locks.")
                }
            }
        } header: { Text("Lock") } footer: { note("One lock for all archives. Checks keep running while it is locked.") }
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
