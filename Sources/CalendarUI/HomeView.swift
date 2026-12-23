import ArchiverKit
import CalendarCore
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
        .navigationTitle("Calendar").navigationSubtitle("")
    }
}

private struct HomeSummary: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: model.needsAttention ? "exclamationmark.triangle.fill" : "checkmark.seal.fill").font(.system(size: 36))
                .foregroundStyle(model.needsAttention ? .orange : .green).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.status?.lastGoodCheck.map { "Archived through \(Format.moment($0))" } ?? "Not archived yet").font(.title2.bold())
                if let problem = model.problem { Text(problem).foregroundStyle(Palette.warningText).textSelection(.enabled) } else {
                    NextCheckText(prefix: "Next check ").foregroundStyle(.secondary)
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
                Tile(value: s.events.formatted(), label: "events archived, a repeating one counts once", symbol: "calendar") { model.section = .events }
                Tile(value: s.reminders.formatted(), label: "reminders archived", symbol: "checklist") { model.section = .reminders }
                Tile(value: s.changes.formatted(), label: s.historyStart.map { "changes since \(Format.date($0))" } ?? "changes", symbol: "clock.arrow.circlepath") { model.section = .recent }
                Tile(value: s.deleted.formatted(), label: "deleted by you or others, kept here", symbol: "tray.full") { model.section = .deleted }
            }
        }
    }
}

private struct Tile: View {
    let value: String, label: String, symbol: String
    var action: (() -> Void)?

    var body: some View {
        if let action { Button(action: action) { TileContent(value: value, label: label, symbol: symbol) }.buttonStyle(.plain) } else { TileContent(value: value, label: label, symbol: symbol) }
    }
}

private struct TileContent: View {
    let value: String, label: String, symbol: String

    var body: some View {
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
        let missing = model.missing.count, note = missing == 0 ? model.status?.lastNote : nil
        if missing > 0 || note != nil || model.backup.advice != nil {
            VStack(alignment: .leading, spacing: 8) {
                Text("Worth a look").font(.headline)
                if missing > 0 {
                    Notice(title: "\(Format.count(missing, "item is", "items are")) missing from Calendar or Reminders", symbol: "calendar.badge.exclamationmark",
                           detail: "That can be a sync problem. They are kept, and not marked as deleted.", button: "Review") { model.section = model.missing[0].kind == .event ? .events : .reminders }
                }
                if let note { Notice(title: "About the last check", symbol: "exclamationmark.bubble", detail: note) }
                if let advice = model.backup.advice {
                    Notice(title: advice, symbol: "externaldrive.badge.exclamationmark",
                           detail: "One backup covers all your archives.", button: "Open Backup") { AppRoutes.openBackups() }
                }
            }
        }
    }
}

private struct Notice: View {
    let title: String, symbol: String, detail: String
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
        let recent = model.library.recent.prefix(5)
        VStack(alignment: .leading, spacing: 8) {
            Text("Recent changes").font(.headline)
            VStack(spacing: 0) {
                if recent.isEmpty { Text("None yet. History starts at the first check.").foregroundStyle(.secondary).padding(12).frame(maxWidth: .infinity, alignment: .leading) }
                ForEach(recent) { r in
                    Button { model.show(r.item, at: r.id) } label: { RecentRow(recent: r, lines: 1).padding(.horizontal, 12).padding(.vertical, 5).contentShape(.rect) }.buttonStyle(.plain)
                    if r.id != recent.last?.id { Divider().padding(.leading, 56) }
                }
            }
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
        }
    }
}

private struct HomeChecks: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let runs = model.library.runs
        if !runs.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Recent checks").font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                    GridRow { Text("Time"); Text("Started by"); Text("New"); Text("Changed"); Text("Deleted"); Text("Result") }.font(.callout).foregroundStyle(.secondary)
                    ForEach(runs) { r in
                        GridRow {
                            Text(Format.moment(r.startedAt)).fontWeight(.medium)
                            Text(r.startedBy)
                            Text(r.added.formatted()).monospacedDigit()
                            Text(r.changed.formatted()).monospacedDigit()
                            Text(r.deleted.formatted()).monospacedDigit()
                            Badge(r.result, r.status == "ok" ? .good : .warning).help(r.note ?? "")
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
        case "manual", "first": "You"
        case "timer": "Schedule"
        case "change": "Change in Calendar"
        case "reminder": "Reminder"
        case "demo": "Demo"
        default: trigger.capitalized
        }
    }
    var result: String {
        switch status {
        case "ok": "Complete"
        case "partial": "Not everything read"
        case "empty": "Nothing found"
        default: status.capitalized
        }
    }
}
