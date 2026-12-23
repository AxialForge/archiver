import ArchiverKit
import MessagesCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section("Appearance") {
                Picker("Sent bubble color", selection: $settings.bubbleColor) { ForEach(BubbleColor.allCases) { Text($0.name).tag($0) } }
            }
            Section {
                Toggle(isOn: $settings.putsServicesAside) {
                    Text("Keep service numbers out of Conversations")
                    Text("They are then only under Service Numbers and in searches. Nothing is deleted.")
                }
            } header: { Text("Sorting") }
            SecuritySection()
            Section("Archiving") {
                Picker(selection: $settings.interval) { ForEach(AppSettings.Interval.allCases) { Text($0.name).tag($0) } } label: {
                    Text("Check for new messages")
                    Text("Overdue checks run at login and after sleep.")
                }
                Toggle(isOn: $settings.copiesLargeMediaOnBattery) {
                    Text("Copy large media on battery")
                    Text("When off, files over 50 MB wait for power.")
                }
                ReminderRow()
            }
            Section("Archive") {
                LabeledContent("Location") { Text(model.folder.path).textSelection(.enabled) }
                LabeledContent {
                    Button("Export…", action: model.exportEverything)
                } label: {
                    Text("Export everything")
                    Text("Every chat and the call log, readable without this app. Not encrypted.")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings").navigationSubtitle("")
        .onChange(of: settings.interval) { Task { await model.checkIfDue(trigger: "settings") } }
    }
}

private struct SecuritySection: View {
    var body: some View {
        Section { RecoveryKeyRow() } header: { Text("Security") } footer: {
            Text("Archiver's recovery key opens this archive too, so you only need to keep that one. The lock and the theme are in Archiver's settings, on the home screen.").formFooter()
        }
    }
}

private struct RecoveryKeyRow: View {
    @Environment(AppModel.self) private var model
    @State private var key: Loaded<String>?

    var body: some View {
        LabeledContent {
            Button("Show…") { Task { key = await model.recoveryKey().map { Loaded(value: $0) } } }
        } label: {
            Text("This archive's own key")
            Text("Opens only this archive.")
        }
        .sheet(item: $key) { shown in
            VStack(alignment: .leading, spacing: 14) {
                Text("Recovery key").font(.headline)
                Text(shown.value).font(.system(size: 15, design: .monospaced)).textSelection(.enabled).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                Text("Write it down or put it in a password manager. Anyone who has it can open a copy of your archive.").foregroundStyle(.secondary)
                HStack { Spacer(); Button("Done") { key = nil }.keyboardShortcut(.defaultAction) }
            }
            .padding(20).frame(width: 460)
        }
    }
}

private struct ReminderRow: View {
    @Environment(AppModel.self) private var model
    @State private var booked: Date?
    @State private var isDenied = false

    var body: some View {
        @Bindable var settings = model.settings
        Picker(selection: $settings.reminderDays) {
            Text("1 day").tag(1)
            Text("3 days").tag(3)
            Text("7 days").tag(7)
            Text("Never").tag(0)
        } label: {
            Text("Remind me when no check has run for")
            Text(detail)
        }
        // Only a change books it again: just looking must not undo "Remind me tomorrow".
        .onChange(of: settings.reminderDays) {
            Task {
                await model.bookReminder()
                await read()
            }
        }
        .task(id: model.status?.archivedThrough) { await read() }
    }

    private func read() async {
        isDenied = await reminder.isDenied()
        booked = await reminder.booked()
    }

    private var detail: String {
        if isDenied { return "Notifications are off for Archiver. Turn them on in System Settings > Notifications." }
        if model.settings.reminderDays > 0, let booked { return "Set for \(booked.formatted(date: .abbreviated, time: .shortened)). Every check moves it forward." }
        return "Works with or without a schedule. The reminder has a Run now button."
    }
}
