import AppKit
import ArchiverKit
import SwiftUI

/// Every place, and how each archive's backup there is doing.
struct BackupsView: View {
    @Environment(ShellModel.self) private var model
    @State private var problem: String?

    var body: some View {
        Form {
            if let problem { Text(problem).foregroundStyle(.orange) }
            if model.places.places.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label("No backups yet", systemImage: "externaldrive.badge.plus")
                    } description: {
                        Text("Choose a place once, and every archive is backed up there by itself. All of it is encrypted, and your recovery key opens it.")
                    } actions: { AddMenu(problem: $problem).menuStyle(.button).buttonStyle(.borderedProminent).fixedSize() }
                    .frame(maxWidth: .infinity)
                }
            } else if model.places.places.count == 1 || model.isOnlyOnThisMac {
                Section {
                    Label(model.isOnlyOnThisMac ? "Your backups are on this Mac, together with the archives. Add a drive or iCloud Drive, so they survive if the Mac does not."
                          : "Add a second place, such as iCloud Drive next to a drive at home. Then no single accident can take both.", systemImage: model.isOnlyOnThisMac ? "exclamationmark.triangle" : "lightbulb")
                        .foregroundStyle(model.isOnlyOnThisMac ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                }
            }
            ForEach(model.places.places) { PlaceSection(place: $0) }
            if !model.places.places.isEmpty {
                Section {} footer: {
                    Text("Each archive keeps 7 daily, 4 weekly and 12 monthly restore points. Every new file is read back right after it is copied, and once a week a whole drive is read again. Cloud drives are only read again when you click Verify, because that downloads everything. To go back to an earlier restore point, open the archive and choose Backup.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .formStyle(.grouped).frame(maxWidth: 820).frame(maxWidth: .infinity)
        .navigationTitle("Backups").navigationSubtitle(model.newestBackup.map { "Last one \($0.date.formatted(.relative(presentation: .named)))" } ?? "")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Restore…", systemImage: "clock.arrow.circlepath") { model.isRestoring = true }.help("Bring archives back from a backup")
                AddMenu(problem: $problem)
            }
        }
        .task { for s in model.ready { await s.readBackups() } }
    }
}

private struct AddMenu: View {
    @Binding var problem: String?
    @Environment(ShellModel.self) private var model

    var body: some View {
        Menu("Add a Place", systemImage: "plus") {
            Button("Drive, Network Share or Folder…") {
                let panel = NSOpenPanel()
                (panel.canChooseDirectories, panel.canChooseFiles, panel.canCreateDirectories, panel.prompt) = (true, false, true, "Back Up Here")
                if let folder = StartOptions.current.exportFolder { panel.directoryURL = URL(fileURLWithPath: folder) }
                if panel.runModal() == .OK, let url = panel.url { add(url) }
            }
            if let cloud = BackupPlaces.iCloudDrive { Button("iCloud Drive") { add(cloud) } }
        }
        .help("Add a place for backups")
    }

    private func add(_ url: URL) {
        switch model.places.add(url, archives: model.archiveFolders) {
        case .failure(let refusal): problem = refusal.text
        case .success(let place):
            problem = nil
            // Right away, so a place that does not work is noticed while the user is looking.
            Task { await model.backUp(place.id) }
        }
    }
}

private struct PlaceSection: View {
    let place: BackupPlace
    @Environment(ShellModel.self) private var model
    @State private var isRemoving = false

    var body: some View {
        let isHere = place.isReachable, isWorking = model.isWorking(place.id)
        Section {
            ForEach(model.ready, id: \.kind) { s in if let status = s.backupStatus(place.id) { StatusRow(kind: s.kind, status: status) } }
            Picker("Schedule", selection: Binding(get: { place.schedule }, set: { model.places.set($0, for: place.id) })) { ForEach(BackupPlace.Schedule.allCases) { Text($0.name).tag($0) } }
            LabeledContent("Location") { Text(place.url.path).textSelection(.enabled).lineLimit(1).truncationMode(.middle) }
            HStack {
                if isWorking { Button("Stop") { model.cancelBackups() } } else {
                    Button("Back Up Now") { Task { await model.backUp(place.id) } }.buttonStyle(.borderedProminent).disabled(!isHere || model.ready.isEmpty)
                    Button("Verify") { Task { await model.verify(place.id) } }.disabled(!isHere || model.ready.isEmpty).help("Reads every backup here completely, to prove it can be restored")
                }
                Spacer()
                Button("Show in Finder") { NSWorkspace.shared.open(place.url) }.disabled(!isHere)
                Button("Remove…", role: .destructive) { isRemoving = true }.disabled(isWorking)
            }
        } header: {
            HStack(spacing: 6) {
                Image(systemName: place.isCloud ? "icloud" : place.isOnThisMac ? "internaldrive" : "externaldrive").accessibilityHidden(true)
                Text(place.name)
                if !isHere { Text("Not connected").font(.caption).foregroundStyle(.secondary) }
            }
        }
        .confirmationDialog("Stop backing up to \(place.name)?", isPresented: $isRemoving) {
            Button("Stop Backing Up", role: .destructive) { model.places.remove(place.id) }
        } message: { Text("The backups already there are not deleted.") }
    }
}

private struct StatusRow: View {
    let kind: ArchiveKind, status: BackupStatus

    var body: some View {
        LabeledContent {
            if let progress = status.progress {
                ProgressView(value: min(progress, 1)).frame(width: 160)
            } else {
                Image(systemName: symbol.0).foregroundStyle(symbol.1).accessibilityLabel(symbol.2)
            }
        } label: {
            Label { Text(kind.title) } icon: { Image(systemName: kind.symbol).foregroundStyle(kind.tint) }
            Text(detail).textSelection(.enabled)
        }
    }

    private var symbol: (String, Color, String) {
        if status.problem != nil || status.isLate { return ("exclamationmark.triangle.fill", .orange, "Needs attention") }
        return status.lastSuccess == nil ? ("clock", .secondary, "Waiting") : ("checkmark.circle.fill", .green, "Backed up")
    }

    private var detail: String {
        if status.progress != nil { return status.isVerifying ? "Reading everything back…" : "Backing up…" }
        if let problem = status.problem { return problem }
        guard let last = status.lastSuccess else { return MacPower.isOnBattery ? "Waiting for this Mac to be on power, or click Back Up Now" : "Not backed up here yet" }
        var parts = ["Backed up \(last.formatted(date: .abbreviated, time: .shortened))"]
        if let v = status.verifiedAt { parts.append("read back \(v.formatted(date: .abbreviated, time: .omitted))") }
        if status.size > 0 { parts.append(status.size.formatted(.byteCount(style: .file))) }
        if status.waitingForUpload > 0 { parts.append("\(status.waitingForUpload) files still uploading") }
        return parts.joined(separator: ", ")
    }
}
