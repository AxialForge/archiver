import AppKit
import ArchiverKit
import SwiftUI

/// One backup of everything, in one or more places.
struct BackupsView: View {
    @Environment(ShellModel.self) private var model
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let problem { Text(problem).foregroundStyle(.orange) }
                if model.places.places.isEmpty {
                    ContentUnavailableView {
                        Label("No backup yet", systemImage: "externaldrive.badge.plus")
                    } description: {
                        Text("Choose a place once. Everything Archiver keeps goes there by itself, in one folder.")
                    } actions: { AddPlaceMenu(problem: $problem, asButtons: true) }
                    .frame(maxWidth: .infinity, minHeight: 300)
                }
                ForEach(model.places.places) { PlaceCard(place: $0) }
                if !model.places.places.isEmpty {
                    if model.isOnlyOnThisMac { Hint(symbol: "exclamationmark.triangle", text: "This backup is on the same Mac as the archives. Add a drive or iCloud Drive, so it survives if the Mac does not.", isWarning: true) }
                    else if model.places.places.count == 1 { Hint(symbol: "lightbulb", text: "A second place, such as iCloud Drive next to a drive at home, means no single accident can take both.", isWarning: false) }
                    EarlierCard()
                    Text(model.security == .full ? "Sealed with your recovery key. " : "Not encrypted, because your security level is \(model.security.title.lowercased()). ")
                        .foregroundStyle(.secondary) + Text("Keeps 7 daily, 4 weekly and 12 monthly restore points. New files are read back as they are copied, and a drive is read completely once a week. For iCloud Drive that happens when you click Check, because it downloads everything.").foregroundStyle(.secondary)
                }
            }
            .padding(28).frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity)
        }
        .navigationTitle("Backup").navigationSubtitle("")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if !model.missing.isEmpty { Button("Restore…", systemImage: "clock.arrow.circlepath") { model.isRestoring = true }.help("Bring back applets that are not on this Mac") }
                AddPlaceMenu(problem: $problem)
            }
        }
        .task { for s in model.ready { await s.readBackups() } }
    }
}

private struct Hint: View {
    let symbol: String, text: String, isWarning: Bool
    var body: some View { Label(text, systemImage: symbol).foregroundStyle(isWarning ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)).fixedSize(horizontal: false, vertical: true) }
}

struct AddPlaceMenu: View {
    @Binding var problem: String?
    /// Where there is room and nothing else to look at.
    var asButtons = false
    @Environment(ShellModel.self) private var model

    var body: some View {
        if asButtons {
            HStack(spacing: 12) {
                Button("Choose a Drive or Folder…", systemImage: "externaldrive", action: choose)
                if let cloud = BackupPlaces.iCloudDrive { Button("Use iCloud Drive", systemImage: "icloud") { add(cloud) } }
            }
            .controlSize(.extraLarge)
        } else {
            Menu("Add a Place", systemImage: "plus") {
                Button("Drive, Network Share or Folder…", action: choose)
                if let cloud = BackupPlaces.iCloudDrive { Button("iCloud Drive") { add(cloud) } }
            }
            .help("Add a place for the backup")
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.canCreateDirectories, panel.prompt) = (true, false, true, "Back Up Here")
        if let folder = StartOptions.current.exportFolder { panel.directoryURL = URL(fileURLWithPath: folder) }
        if panel.runModal() == .OK, let url = panel.url { add(url) }
    }

    private func add(_ url: URL) {
        // Someone who picks an earlier backup's own folder means the place it is in.
        let url = url.lastPathComponent == BackupLayout.name ? url.deletingLastPathComponent() : url
        switch model.places.add(url, archives: model.archiveFolders) {
        case .failure(let refusal): problem = refusal.text
        case .success(let place):
            problem = nil
            // Right away, so a place that does not work is noticed while the user is looking.
            Task { await model.backUp(place.id) }
        }
    }
}

struct PlaceCard: View {
    let place: BackupPlace
    @Environment(ShellModel.self) private var model
    @State private var isRemoving = false
    @State private var showsParts = false

    var body: some View {
        let isHere = place.isReachable, s = model.status(of: place)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: place.isCloud ? "icloud.fill" : place.isOnThisMac ? "internaldrive.fill" : "externaldrive.fill").font(.system(size: 26)).foregroundStyle(.secondary).frame(width: 40).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.name).font(.title3.bold())
                    Text(headline(s, isHere)).foregroundStyle(s.trouble == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                Spacer()
                if s.progress == nil, s.last != nil, s.trouble == nil { Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.green).accessibilityLabel("Good") }
            }
            if let p = s.progress { ProgressView(value: min(p, 1)) }
            HStack {
                if s.progress != nil { Button("Stop") { model.cancelBackups() } } else {
                    Button("Back Up Now") { Task { await model.backUp(place.id) } }.buttonStyle(.borderedProminent).disabled(!isHere || model.ready.isEmpty || model.round != nil)
                    Button("Test Restore") { Task { await model.rehearse(place.id) } }.disabled(!isHere || s.last == nil || model.round != nil).help("Brings everything back into a temporary folder, compares it, and deletes that again. Happens by itself once a month")
                    Button("Check") { Task { await model.verify(place.id) } }.disabled(!isHere || s.last == nil || model.round != nil).help("Reads the whole backup, to prove it can be restored")
                }
                Picker("Schedule", selection: Binding(get: { place.schedule }, set: { model.places.set($0, for: place.id) })) { ForEach(BackupPlace.Schedule.allCases) { Text($0.name).tag($0) } }.labelsHidden().fixedSize()
                Spacer()
                Menu {
                    Button("Show in Finder") { NSWorkspace.shared.open(FileManager.default.fileExists(atPath: BackupLayout.home(in: place.url).path) ? BackupLayout.home(in: place.url) : place.url) }.disabled(!isHere)
                    Button(showsParts ? "Hide Details" : "Show Details") { showsParts.toggle() }
                    Divider()
                    Button("Remove…", role: .destructive) { isRemoving = true }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("More")
            }
            if let test = model.rehearsals[place.id], model.rehearsing != place.id {
                Label(test.problem.map { "The restore test \(Words.moment(test.at)) failed. \($0)" } ?? "Restore tested \(Words.moment(test.at)): everything came back", systemImage: test.problem == nil ? "checkmark.shield" : "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(test.problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange)).fixedSize(horizontal: false, vertical: true)
            }
            if showsParts || s.trouble != nil {
                Divider()
                ForEach(model.ready, id: \.kind) { a in if let b = a.backupStatus(place.id) { Part(kind: a.kind, status: b) } }
                Text(place.url.path).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .padding(18).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 14))
        .confirmationDialog("Stop backing up to \(place.name)?", isPresented: $isRemoving) {
            Button("Stop Backing Up", role: .destructive) { model.places.remove(place.id) }
        } message: { Text("The backup that is already there is not deleted.") }
    }

    private func headline(_ s: ShellModel.PlaceStatus, _ isHere: Bool) -> String {
        if model.rehearsing == place.id { return "Trying out a restore…" }
        if s.progress != nil { return s.isVerifying ? "Checking the backup…" : "Backing up everything…" }
        if let trouble = s.trouble { return trouble }
        var parts: [String] = []
        if let last = s.last { parts.append("Everything backed up \(Words.moment(last))") }
        else if model.ready.isEmpty { parts.append("Waiting for your first applet") }
        else { parts.append(MacPower.isOnBattery ? "Waiting for this Mac to be on power, or click Back Up Now" : "Not everything is backed up here yet") }
        if s.size > 0 { parts.append(s.size.formatted(.byteCount(style: .file))) }
        if s.uploading > 0 { parts.append("\(s.uploading) files still uploading") }
        if !isHere { parts.append("not connected") }
        return parts.joined(separator: ", ")
    }
}

private struct Part: View {
    let kind: ArchiveKind, status: BackupStatus
    var body: some View {
        HStack(spacing: 10) {
            AppletIcon(kind: kind, size: 24)
            Text(kind.title)
            Spacer()
            Text(status.problem != nil ? "Needs attention" : status.lastSuccess.map { "Backed up \(Words.moment($0))" + (status.verifiedAt.map { ", checked \(Words.moment($0))" } ?? "") } ?? "Not yet").foregroundStyle(status.problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
        }
        .font(.callout)
    }
}

/// Going back is for one applet at a time: an old state of all of them is hardly ever wanted.
private struct EarlierCard: View {
    @Environment(ShellModel.self) private var model
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "clock.arrow.circlepath").font(.title2).foregroundStyle(.secondary).frame(width: 40).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Go back to an earlier day").fontWeight(.semibold)
                Text("Brings back one applet as it was. The current one is kept.").foregroundStyle(.secondary)
            }
            Spacer()
            ForEach(model.ready, id: \.kind) { s in
                Button { model.goBack(s.kind) } label: { AppletIcon(kind: s.kind, size: 30) }.buttonStyle(.plain).help("Go back in \(s.kind.title)").accessibilityLabel("Go back in \(s.kind.title)")
            }
        }
        .padding(18).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 14))
    }
}
