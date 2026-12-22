import ArchiverKit
import NotesCore
import SwiftUI

struct HomeView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HomeSummary()
                HomeNumbers()
                HomeAttention()
                HomeRecent()
                HomeChecks()
            }
            .padding(24).frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity)
        }
        .navigationTitle("Notes").navigationSubtitle("")
    }
}

private struct HomeSummary: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: model.needsAttention ? "exclamationmark.triangle.fill" : "checkmark.seal.fill").font(.system(size: 36))
                .foregroundStyle(model.needsAttention ? .orange : .green).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.status?.archivedThrough.map { "Archived through \(Format.moment($0))" } ?? "Not archived yet").font(.title2.bold())
                if let problem = model.checkProblem { Text(problem).foregroundStyle(Palette.warningText).textSelection(.enabled) } else {
                    NextCheckText(prefix: "Next check ").foregroundStyle(.secondary)
                }
                if let start = model.status?.historyStart {
                    Text("History starts on \(Format.longDate(start)). Edits made before that cannot be brought back.").foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct HomeNumbers: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let s = model.status {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                Tile(value: s.notes.formatted(), label: s.lockedNotes > 0 ? "notes, \(s.lockedNotes.formatted()) of them locked" : "notes", symbol: "note.text") { model.sidebar = .section(.notes) }
                Tile(value: s.versions.formatted(), label: "versions of them", symbol: "clock.arrow.circlepath") { model.show(scope: .changed) }
                Tile(value: s.memos.formatted(), label: "voice memos", symbol: "waveform") { model.section = .memos }
                Tile(value: s.files.formatted(), label: "pictures, files and recordings, \(s.fileBytes.formatted(.byteCount(style: .file)))", symbol: "photo.on.rectangle")
                Tile(value: s.deletedButKept.formatted(), label: "deleted, kept here", symbol: "tray.full") { model.show(scope: .deleted) }
            }
        }
    }
}

private struct Tile: View {
    let value: String, label: String, symbol: String
    var action: (() -> Void)?

    var body: some View {
        if let action { Button(action: action) { content }.buttonStyle(.plain) } else { content }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.tint).frame(height: 22).accessibilityHidden(true)
            Text(value).font(.title.bold()).monospacedDigit()
            Text(label).font(.callout).foregroundStyle(.secondary).lineLimit(2...4).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10)).contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

private struct HomeAttention: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let note = model.lastRun?.status == "ok" ? model.lastRun?.note : nil
        if let status = model.status, model.backup.advice != nil || status.missingFiles > 0 || status.waitingNotes > 0 || note != nil {
            VStack(alignment: .leading, spacing: 8) {
                Text("Worth a look").font(.headline)
                if let advice = model.backup.advice {
                    Notice(title: advice, symbol: "externaldrive.badge.exclamationmark",
                           detail: "A backup is encrypted, and only needs your recovery key to be restored.", button: "Open Backup") { model.section = .backup }
                }
                if status.waitingNotes > 0 {
                    Notice(title: Format.count(Int(status.waitingNotes), "note is", "notes are") + " still in iCloud", symbol: "icloud.and.arrow.down", detail: "Open Notes and let it finish syncing. Every check tries again.")
                }
                if status.missingFiles > 0 {
                    Notice(title: model.waitingFiles.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "", symbol: "icloud.and.arrow.down",
                           detail: "Open these notes or recordings in Apple's app to download them. Every check tries again.")
                }
                if let note { Notice(title: "About the last check", symbol: "info.circle", detail: LocalizedStringKey(note)) }
            }
        }
    }
}

private struct Notice: View {
    let title: String, symbol: String, detail: LocalizedStringKey
    var button: LocalizedStringKey?
    var action: () -> Void = {}

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.orange).frame(width: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if let button { Button(button, action: action) }
        }
        .padding(12).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
    }
}

private struct HomeRecent: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let recent = model.library.notes.prefix(5)
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Last changed").font(.headline)
                VStack(spacing: 0) {
                    ForEach(recent) { n in
                        Button { model.show(note: n.id) } label: {
                            NoteRow(hit: .init(note: n, version: n.latestVersion, snippet: "")).padding(.horizontal, 12).padding(.vertical, 3).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        if n.id != recent.last?.id { Divider().padding(.leading, 12) }
                    }
                }
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
            }
        }
    }
}

private struct HomeChecks: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let runs = model.library.runs.prefix(8)
        if !runs.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Recent checks").font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                    GridRow { Text("Time"); Text("Started by"); Text("New notes"); Text("Changes"); Text("Recordings"); Text("Result") }.font(.callout).foregroundStyle(.secondary)
                    ForEach(runs) { r in
                        GridRow {
                            Text(Format.moment(r.startedAt)).fontWeight(.medium)
                            Text(r.startedBy)
                            Text(r.newNotes.formatted()).monospacedDigit()
                            Text(r.newVersions.formatted()).monospacedDigit()
                            Text(r.newMemos.formatted()).monospacedDigit()
                            Badge(r.status == "ok" ? "Complete" : r.status == "running" ? "Running" : r.status.capitalized, r.status == "ok" ? .good : .warning).help(r.note ?? "")
                        }
                    }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
            }
        }
    }
}

private extension Archive.Run {
    var startedBy: String {
        switch trigger {
        case "manual", "app": "You"
        case "timer": "Schedule"
        case "wake": "Woke from sleep"
        case "launch": "App opened"
        case "reminder": "Reminder"
        case "settings", "resume": "Settings change"
        default: trigger.capitalized
        }
    }
}
