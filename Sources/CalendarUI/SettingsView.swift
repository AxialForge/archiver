import ArchiverKit
import AppKit
import CalendarCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            SecuritySection()
            Section("Archiving") {
                Picker(selection: $settings.interval) { ForEach(AppSettings.Interval.allCases) { Text($0.name).tag($0) } } label: {
                    Text("Check for changes")
                    Text("Also soon after Calendar or Reminders changes. Overdue checks run at login and after sleep.")
                }
                ReminderRow()
            }
            Section {
                ReadRow(kind: .event, isOn: $settings.readsEvents)
                ReadRow(kind: .reminder, isOn: $settings.readsReminders)
            } header: { Text("What to read") } footer: { Text("Switching one off keeps what is already archived. Birthdays are left out: they come from Contacts.").formFooter() }
            Section("Archive") {
                LabeledContent("Location") { Text(model.folder.path).textSelection(.enabled) }
                LabeledContent {
                    Button("Export…", action: model.startExport).disabled(!model.canExport)
                } label: {
                    Text("Export events and reminders")
                    Text("iCalendar files that other calendar apps can read. Not encrypted.")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings").navigationSubtitle("")
        .onChange(of: settings.interval) { Task { await model.checkIfDue() } }
    }
}

private struct ReadRow: View {
    let kind: ItemContent.Kind
    @Binding var isOn: Bool
    @Environment(AppModel.self) private var model
    @State private var isAllowed = true

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(kind == .event ? "Calendar events" : "Reminders")
            if isOn, !isAllowed {
                Text("macOS does not allow it right now.").foregroundStyle(Palette.warningText)
                Button("Allow…") { Task { await model.allow(kind); isAllowed = model.isAllowed(kind) } }
            }
        }
        // Reading nothing at all is what Pause is for.
        .disabled(isOn && model.settings.reads.count == 1)
        .task(id: isOn) { while !Task.isCancelled { isAllowed = model.isAllowed(kind); try? await Task.sleep(for: .seconds(2)) } }
        .onChange(of: isOn) { if isOn { Task { await model.check() } } }
    }
}

private struct SecuritySection: View {
    var body: some View {
        Section { if SecurityLevel.current == .full { RecoveryKeyRow() } } header: { Text("Security") } footer: { KeyFootnote() }
    }
}

/// Something loaded for a sheet. Passing it as the `item` hands the content its value. With `isPresented` it can come up blank.
private struct Shown: Identifiable { let id = UUID(), key: String }

private struct RecoveryKeyRow: View {
    @Environment(AppModel.self) private var model
    @State private var shown: Shown?

    var body: some View {
        LabeledContent {
            Button("Show…") { Task { shown = await model.recoveryKey().map { Shown(key: $0) } } }.disabled(model.phase != .ready)
        } label: {
            Text("This archive's own key")
            Text("Opens only this archive.")
        }
        .sheet(item: $shown) { shown in
            VStack(alignment: .leading, spacing: 14) {
                Text("Recovery key").font(.headline)
                Text(shown.key).font(.system(size: 15, design: .monospaced)).textSelection(.enabled).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                Text("Anyone who has it can open a copy of your archive.").foregroundStyle(.secondary)
                HStack { Spacer(); Button("Done") { self.shown = nil }.keyboardShortcut(.defaultAction) }
            }
            .padding(20).frame(width: 460)
        }
        .onChange(of: model.lock.isLocked) { if model.lock.isLocked { shown = nil } }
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
        .task(id: model.status?.lastGoodCheck) { await read() }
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
