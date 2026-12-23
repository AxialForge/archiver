import AppKit
import ArchiverKit
import Observation
import SwiftUI

/// For a new Mac: one place, one key, and every archive that is not set up here comes back.
@MainActor @Observable
final class RestoreAllModel {
    struct Found: Identifiable { let kind: ArchiveKind; var date: Date; var state = State.waiting; var id: ArchiveKind { kind } }
    enum State: Equatable { case waiting, running, done(lost: Int), failed(String); var isDone: Bool { if case .done = self { true } else { false } } }

    private(set) var place: URL?
    private(set) var found: [Found] = []
    private(set) var isRunning = false
    /// Quitting: the one that runs is cancelled, and no other is begun.
    @ObservationIgnored var isStopped = false
    var lost: Int { found.reduce(0) { if case .done(let n) = $1.state { $0 + n } else { $0 } } }
    private(set) var hasLooked = false
    var key = ""
    var isFinished: Bool { !found.isEmpty && found.allSatisfy { $0.state.isDone } }
    /// Its keys lie openly next to it.
    private(set) var isOpen = false
    var canStart: Bool { !isRunning && (isOpen || !key.isEmpty) && found.contains { !$0.state.isDone } }

    @ObservationIgnored private unowned let shell: ShellModel
    init(shell: ShellModel) { self.shell = shell }
    var nothingMissing: Bool { shell.missing.isEmpty && found.isEmpty }

    func look(in url: URL) async {
        (place, found, hasLooked) = (url, [], false)
        for s in shell.missing { if let date = await s.newestBackup(in: url) { found.append(Found(kind: s.kind, date: date)) } }
        isOpen = KeyRing.isOpen(BackupLayout.folders(in: url))
        hasLooked = true
    }

    func run() async {
        guard let place, canStart else { return }
        // The field is emptied when the app locks. The restore goes on.
        let key = key
        isRunning = true
        defer { isRunning = false }
        isStopped = false
        for i in found.indices where !found[i].state.isDone && !isStopped {
            found[i].state = .running
            switch await shell.section(found[i].kind).restoreNewest(from: place, key: key) {
            case .restored(let date, let lost): (found[i].date, found[i].state) = (date, .done(lost: lost))
            case .failed(let text): found[i].state = .failed(text)
            }
        }
        if isFinished {
            KeyRing.shared.restoreExtras(from: BackupLayout.folders(in: place), typed: key)
            self.key = ""
        }
    }
}

struct RestoreAllView: View {
    @Bindable var restore: RestoreAllModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Restore from a backup").font(.title2.bold())
            if restore.nothingMissing {
                Text("Every applet is already set up on this Mac. To go back to an earlier day, use the Backup screen.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
            } else { steps }
        }
        // Tests cannot click through the folder chooser.
        .task { if let folder = StartOptions.current.exportFolder, restore.place == nil { await restore.look(in: URL(fileURLWithPath: folder)) } }
        .padding(24).frame(width: 540).interactiveDismissDisabled(restore.isRunning)
    }

    @ViewBuilder private var steps: some View {
        Text("Brings back every archive that is not set up on this Mac, with all its history. The backup is not changed.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        LabeledContent("Backup") {
            Text(restore.place?.path ?? "None chosen").foregroundStyle(restore.place == nil ? .secondary : .primary).lineLimit(1).truncationMode(.middle)
            Button("Choose…", action: choose).disabled(restore.isRunning)
        }
        if restore.hasLooked, restore.found.isEmpty { Text("There is no backup of a missing archive in that folder. Choose the drive or folder that holds the backups.").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        if !restore.found.isEmpty {
            VStack(spacing: 0) {
                ForEach(restore.found) { f in
                    HStack(spacing: 10) {
                        Image(systemName: f.kind.symbol).foregroundStyle(f.kind.tint).frame(width: 24).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(f.kind.title).fontWeight(.medium)
                            if case .failed(let text) = f.state { Text(text).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                            else if case .done(let lost) = f.state, lost > 0 { Text("From \(f.date.formatted(date: .abbreviated, time: .shortened)). \(lost.formatted()) \(lost == 1 ? "file was" : "files were") missing from the backup or damaged.").font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                            else { Text("From \(f.date.formatted(date: .abbreviated, time: .shortened))").font(.callout).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        switch f.state {
                        case .running: ProgressView().controlSize(.small)
                        case .done(let lost): Image(systemName: lost == 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(lost == 0 ? .green : .orange).accessibilityLabel(lost == 0 ? "Restored" : "Restored, with files missing")
                        default: EmptyView()
                        }
                    }
                    .padding(10)
                    if f.id != restore.found.last?.id { Divider() }
                }
            }
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
            if !restore.isFinished, restore.isOpen { Text("This backup is not encrypted, so it needs no recovery key.").foregroundStyle(.secondary) }
            if !restore.isFinished, !restore.isOpen {
                KeyField(text: $restore.key).disabled(restore.isRunning)
            }
        }
        if restore.isFinished { Text((restore.lost == 0 ? "Everything is back." : "The archives are back, but not every file. Keep the backup, and try another one if you have it.") + " macOS will ask for Full Disk Access again on a new Mac, so that checks can go on.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        HStack {
            Spacer()
            if restore.isFinished { Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) } else {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(restore.isRunning)
                Button(restore.isRunning ? "Restoring…" : "Restore") { Task { await restore.run() } }.buttonStyle(.borderedProminent).disabled(!restore.canStart)
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.message) = (true, false, "Choose the drive or folder that holds the backups.")
        if let folder = StartOptions.current.exportFolder { panel.directoryURL = URL(fileURLWithPath: folder) }
        if panel.runModal() == .OK, let url = panel.url { Task { await restore.look(in: url) } }
    }
}
