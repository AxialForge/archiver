import ArchiverKit
import ContactsCore
import Observation
import SwiftUI

/// Restoring into a new folder, then switching to it if the user wants. The current archive is never touched.
@MainActor @Observable
final class RestoreModel: Identifiable {
    enum Phase: Equatable { case choosing, running(done: Int, total: Int), finished(Restorer.Result), failed(String) }

    private(set) var phase = Phase.choosing
    private(set) var set: BackupSet?
    private(set) var snapshots: [BackupSet.Snapshot] = []
    var chosen: String?
    var typedKey = ""
    private(set) var needsKey = false
    /// Its keys lie openly next to it.
    private(set) var isOpen = false
    private(set) var problem: String?

    @ObservationIgnored private let options: LaunchOptions
    @ObservationIgnored private let archive: URL
    @ObservationIgnored private let stop = StopFlag()
    /// Set if the user typed the recovery key.
    @ObservationIgnored private(set) var usedKey: MasterKey?

    init(options: LaunchOptions, near archive: URL, source: URL?) {
        self.options = options
        self.archive = archive
        if let source { look(in: source) }
    }

    var isRunning: Bool { if case .running = phase { true } else { false } }

    var isUnderWay: Bool {
        switch phase {
        case .running, .finished: true
        default: false
        }
    }

    func look(in url: URL) {
        problem = nil
        do {
            let found = try BackupLayout.folders(in: url).lazy.compactMap { try? BackupSet(at: $0) }.first ?? BackupSet(at: url)
            (set, snapshots) = (found, found.snapshots())
            chosen = snapshots.first?.name
            isOpen = KeyRing.isOpen([found.folder.deletingLastPathComponent(), found.folder])
            needsKey = (try? options.keyStore(found.archiveID).load()) == nil
            if snapshots.isEmpty { problem = "This backup has no complete restore point." }
        } catch { (set, snapshots, problem) = (nil, [], BackupModel.words(error)) }
    }

    var canStart: Bool { chosen != nil && (!needsKey || isOpen || !typedKey.isEmpty) }

    func run() async {
        guard let set, let snapshot = snapshots.first(where: { $0.name == chosen }) else { return }
        let key: MasterKey
        do {
            if needsKey {
                // The drive, the backup's own folder, or wherever the backup was moved with its key file.
                key = try MasterKey(recoveryKey: KeyRing.shared.archiveKey(for: set.archiveID, typed: typedKey, near: [set.folder.deletingLastPathComponent(), set.folder]))
                usedKey = key
            } else if let saved = try options.keyStore(set.archiveID).load() { key = saved } else { throw ArchiveError.keyMissing }
        } catch { problem = BackupModel.words(error); return }
        problem = nil
        phase = .running(done: 0, total: snapshot.photos)
        stop.clear()
        // Next to the current archive, or in its usual place if there is none yet.
        let parent = StartOptions.current.demo == nil ? ArchivePlace.storageRoot : archive.deletingLastPathComponent()
        // On a new Mac there is none yet.
        try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let usual = parent.appendingPathComponent("Contacts Archive")
        let base = "Restored Contacts Archive " + snapshot.createdAt.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        let folder = !FileManager.default.fileExists(atPath: usual.path) && !Archive.exists(at: archive) ? usual : (1...999).lazy.map { n in parent.appendingPathComponent(n == 1 ? base : "\(base) \(n)") }.first { !FileManager.default.fileExists(atPath: $0.path) }!
        let stop = stop
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Restoring the archive")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        do {
            phase = .finished(try await Task.detached(priority: .userInitiated) { [weak self] in
                let r = try Restorer(set, key: key)
                r.isCancelled = { stop.isSet }
                r.progress = { done, total in Task { @MainActor in if self?.isRunning == true { self?.phase = .running(done: done, total: total) } } }
                return try r.restore(snapshot, to: folder)
            }.value)
        } catch is Cancelled { phase = .choosing } catch ArchiveError.wrongKey {
            (phase, problem) = (.choosing, "That key does not open this backup.")
        } catch { phase = .failed(BackupModel.words(error)) }
    }

    func cancel() { stop.set() }
    func startOver() { phase = .choosing }
}

struct RestoreView: View {
    let restore: RestoreModel
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var switchProblem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Restore from a backup").font(.title2.bold())
            switch restore.phase {
            case .choosing: RestoreChoices(restore: restore)
            case .running(let done, let total):
                ProgressView(value: Double(done), total: Double(max(total, done, 1))) { Text(total == 0 ? "Restoring…" : "\(done.formatted()) of \(total.formatted()) photos") }
                HStack { Spacer(); Button("Cancel", action: restore.cancel) }
            case .finished(let r):
                Text("\(Format.count(r.contacts, "contact", "contacts")) restored, with their history.")
                if r.lostPhotos > 0 { Text("\(Format.count(r.lostPhotos, "photo was", "photos were")) damaged or missing in the backup.").foregroundStyle(Palette.warningText) }
                Text(model.phase == .setup ? "It is ready to use on this Mac." : "Your current archive has not changed. If you switch, checks continue in the restored one, and the current one stays on this Mac.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let switchProblem { Text(switchProblem).foregroundStyle(Palette.warningText) }
                HStack {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([r.folder]) }
                    Spacer()
                    Button("Not Now") { dismiss() }
                    Button(model.phase == .setup ? "Use This Archive" : "Use Restored Archive") {
                        Task {
                            switchProblem = await model.use(r.folder, typedKey: restore.usedKey)
                            if switchProblem == nil { dismiss() }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
            case .failed(let text):
                Text(text).foregroundStyle(Palette.warningText).textSelection(.enabled)
                HStack { Spacer(); Button("Close") { dismiss() }; Button("Try Again", action: restore.startOver).buttonStyle(.borderedProminent) }
            }
        }
        .padding(20).frame(width: 520).interactiveDismissDisabled(restore.isRunning)
    }
}

private struct RestoreChoices: View {
    @Bindable var restore: RestoreModel
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LabeledContent("Backup") {
                Text(restore.set?.folder.path ?? "None chosen").foregroundStyle(restore.set == nil ? .secondary : .primary).lineLimit(1).truncationMode(.middle)
                Button("Choose…") { choose("Choose the backup, or the drive that holds it.", restore.look(in:)) }
            }
            if !restore.snapshots.isEmpty {
                Picker("Restore point", selection: $restore.chosen) {
                    ForEach(restore.snapshots) { s in
                        Text("\(s.createdAt.formatted(date: .abbreviated, time: .shortened)), \(Format.count(s.contacts, "contact", "contacts"))").tag(Optional(s.name))
                    }
                }
            }
            Text("Restoring makes a new copy of the archive. Contacts itself and your current archive are not changed.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if restore.needsKey, !restore.isOpen {
                KeyField(text: $restore.typedKey)
                Text("This Mac does not have the key for this backup. Type your recovery key: the one for everything, or this archive's own.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let problem = restore.problem { Text(problem).foregroundStyle(Palette.warningText) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Restore") { Task { await restore.run() } }.keyboardShortcut(.defaultAction).disabled(!restore.canStart)
            }
        }
        .onAppear {
            // The first known backup is the likely one.
            if restore.set == nil, restore.problem == nil, let d = model.backup.destinations.first(where: \.isReachable), d.lastSuccess != nil { restore.look(in: d.url) }
        }
    }

    private func choose(_ message: String, _ use: (URL) -> Void) {
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.canCreateDirectories, panel.message) = (true, false, true, message)
        if panel.runModal() == .OK, let url = panel.url { use(url) }
    }
}
