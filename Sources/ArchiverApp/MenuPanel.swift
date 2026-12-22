import ArchiverKit
import SwiftUI

/// What the menu bar item opens.
struct MenuPanel: View {
    let open: () -> Void
    @Environment(ShellModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(model.sections, id: \.kind) { MenuRow(section: $0) }
            Divider()
            if !model.ready.isEmpty {
                HStack(spacing: 8) {
                    Button(model.isChecking ? "Checking…" : "Check now") { Task { await model.checkAll() } }
                        .buttonStyle(.borderedProminent).controlSize(.large).disabled(model.isChecking)
                    Button(model.isPaused ? "Resume" : "Pause") { model.setPaused(!model.isPaused) }.controlSize(.large)
                        .help("Pausing stops automatic checks. The reminders still appear if none has run for a while.")
                }
            }
            HStack {
                Button("Open Archiver") {
                    dismiss()
                    open()
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.help("Stops automatic checks until you open the app again")
            }
            .buttonStyle(.link)
        }
        .font(.system(size: 13)).padding(18).frame(width: 330)
    }
}

private struct MenuRow: View {
    let section: any ArchiveSection

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: section.kind.symbol).foregroundStyle(section.kind.tint).frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(section.kind.title).fontWeight(.semibold)
                Text(detail).foregroundStyle(section.needsAttention ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)).lineLimit(2)
            }
            Spacer(minLength: 0)
            if section.isChecking { ProgressView().controlSize(.small) }
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        switch section.state {
        case .starting: "Opening…"
        case .setup: "Not set up"
        case .needsKey: "Needs its recovery key"
        case .failed: "Could not be opened"
        case .ready:
            if section.needsAttention, let advice = section.advice { advice }
            else { section.archivedThrough.map { "Archived through \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Not archived yet" }
        }
    }
}
