import ArchiverKit
import ContactsCore
import Observation
import SwiftUI

@MainActor @Observable
final class ExportModel: Identifiable {
    enum Phase: Equatable { case choosing, running(done: Int, total: Int), finished(VCardExporter.Result), failed(String) }

    private(set) var phase = Phase.choosing
    var choice: VCardExporter.Choice
    @ObservationIgnored private let options: LaunchOptions
    @ObservationIgnored private let archive: URL
    @ObservationIgnored private let stop = StopFlag()

    init(options: LaunchOptions, archive: URL, who: VCardExporter.Choice.Who) { (self.options, self.archive, choice) = (options, archive, .init(who: who)) }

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
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Exporting contacts")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        do {
            phase = .finished(try await Task.detached(priority: .userInitiated) { [weak self] in
                let e = VCardExporter(archive: try Archive.open(at: archive, keyStore: options.keyStore), choice)
                e.isCancelled = { stop.isSet }
                e.progress = { done, total in
                    if done % 20 == 0 { Task { @MainActor in if self?.isRunning == true { self?.phase = .running(done: done, total: total) } } }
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
            Text("Export contacts").font(.title2.bold())
            switch export.phase {
            case .choosing: ExportChoices(export: export)
            case .running(let done, let total):
                ProgressView(value: Double(done), total: Double(max(total, 1))) { Text(total == 0 ? "Exporting…" : "\(done.formatted()) of \(Format.count(total, "contact", "contacts"))") }
                HStack { Spacer(); Button("Cancel", action: export.cancel) }
            case .finished(let r):
                Text("\(Format.count(r.contacts, "contact", "contacts")) exported to “\(r.url.lastPathComponent)”.").fixedSize(horizontal: false, vertical: true)
                if r.lostPhotos > 0 { Text("\(Format.count(r.lostPhotos, "photo was", "photos were")) damaged and left out.").foregroundStyle(Palette.warningText) }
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
        let deleted = model.deletedCount, all = model.library.people.count
        let count = switch export.choice.who { case .current: all - deleted; case .deleted: deleted; case .everyone: all }
        VStack(alignment: .leading, spacing: 14) {
            Picker("Who", selection: $export.choice.who) {
                Text("Contacts (\((all - deleted).formatted()))").tag(VCardExporter.Choice.Who.current)
                Text("Deleted contacts (\(deleted.formatted()))").tag(VCardExporter.Choice.Who.deleted)
                Text("Everyone (\(all.formatted()))").tag(VCardExporter.Choice.Who.everyone)
            }
            Picker("As", selection: $export.choice.isOneFile) {
                Text("One vCard file").tag(true)
                Text("A folder with a file for each contact").tag(false)
            }
            Toggle("Include photos", isOn: $export.choice.withPhotos)
            VStack(alignment: .leading, spacing: 6) {
                Text("Each contact is exported as its card is now, or as it was before it was deleted. Someone in two accounts becomes one card. Older versions and notes are not included.")
                Label("The files are not encrypted. Opening one offers to add its contacts to Contacts.", systemImage: "lock.open")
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
