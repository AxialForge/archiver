import ArchiverKit
import CalendarCore
import Observation
import SwiftUI

@MainActor @Observable
final class ExportModel: Identifiable {
    enum Phase: Equatable { case choosing, running(done: Int, total: Int), finished(ICSExporter.Result), failed(String) }

    private(set) var phase = Phase.choosing
    var choice: ICSExporter.Choice
    @ObservationIgnored private let options: LaunchOptions
    @ObservationIgnored private let archive: URL
    @ObservationIgnored private let stop = StopFlag()

    init(options: LaunchOptions, archive: URL, what: ICSExporter.Choice.What) { (self.options, self.archive, choice) = (options, archive, .init(what: what)) }

    var isRunning: Bool { if case .running = phase { true } else { false } }

    func run() async {
        guard !isRunning else { return }
        var place = options.exportFolder
        if place == nil {
            let panel = NSOpenPanel()
            (panel.canChooseDirectories, panel.canChooseFiles, panel.canCreateDirectories) = (true, false, true)
            (panel.message, panel.prompt) = ("Choose where to put the export.", "Export Here")
            guard await panel.begin() == .OK else { return }
            place = panel.url
        }
        guard let place else { return }
        phase = .running(done: 0, total: 0)
        stop.clear()
        let options = options, archive = archive, choice = choice, stop = stop
        let date = Date().formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Exporting the calendar")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        do {
            phase = .finished(try await Task.detached(priority: .userInitiated) { [weak self] in
                let e = ICSExporter(archive: try Archive.open(at: archive, keyStore: options.keyStore), choice)
                e.isCancelled = { stop.isSet }
                e.progress = { done, total in
                    Task { @MainActor in if self?.isRunning == true { self?.phase = .running(done: done, total: total) } }
                }
                return try e.run(into: place, date: date)
            }.value)
        } catch is Cancelled { phase = .choosing } catch { phase = .failed(BackupModel.words(error)) }
    }

    func cancel() { stop.set() }
    func startOver() { phase = .choosing }
}

struct ExportView: View {
    let export: ExportModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Export events and reminders").font(.title2.bold())
            switch export.phase {
            case .choosing: ExportChoices(export: export)
            case .running(let done, let total):
                ProgressView(value: Double(done), total: Double(max(total, 1))) { Text(total == 0 ? "Exporting…" : "\(done.formatted()) of \(Format.count(total, "calendar", "calendars"))") }
                HStack { Spacer(); Button("Cancel", action: export.cancel) }
            case .finished(let r):
                Text("\(Format.count(r.events, "event", "events")) and \(Format.count(r.reminders, "reminder", "reminders")) exported to “\(r.url.lastPathComponent)”.").fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([r.url]) }
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            case .failed(let text):
                Text(text).foregroundStyle(Palette.warningText).textSelection(.enabled)
                HStack { Spacer(); Button("Close") { dismiss() }; Button("Try Again", action: export.startOver).buttonStyle(.borderedProminent) }
            }
        }
        .padding(20).frame(width: 480).interactiveDismissDisabled(export.isRunning)
    }
}

private struct ExportChoices: View {
    @Bindable var export: ExportModel
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let deleted = model.deletedCount, all = model.library.items.count
        let count = switch export.choice.what { case .current: all - deleted; case .deleted: deleted; case .everything: all }
        VStack(alignment: .leading, spacing: 14) {
            Picker("What", selection: $export.choice.what) {
                Text("Events and reminders (\((all - deleted).formatted()))").tag(ICSExporter.Choice.What.current)
                Text("Deleted ones (\(deleted.formatted()))").tag(ICSExporter.Choice.What.deleted)
                Text("Everything (\(all.formatted()))").tag(ICSExporter.Choice.What.everything)
            }
            Picker("As", selection: $export.choice.isOneFile) {
                Text("One iCalendar file").tag(true)
                Text("A folder with a file for each calendar").tag(false)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Everything is exported as it is now, or as it was before it was deleted. Older versions are not included. Invited people are named in the notes, so that nobody gets an invitation. Single dates that were taken out of a repeating event are back in it. Apple’s Reminders may not open the reminders in the file, but other apps do.")
                Label("The files are not encrypted. Opening one offers to add its events to Calendar.", systemImage: "lock.open")
            }
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Export…") { Task { await export.run() } }.keyboardShortcut(.defaultAction).disabled(count == 0)
            }
        }
    }
}
