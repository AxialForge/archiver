import CalendarCore
import SwiftUI

/// The timeline on the left, the item as it was at the chosen point on the right.
struct ItemView: View {
    let detail: Archive.Detail
    @Environment(AppModel.self) private var model

    var body: some View {
        let entry = detail.timeline.first { $0.id == model.chosenEntry } ?? detail.timeline.first
        VStack(spacing: 0) {
            ItemHeader(item: detail.item)
            Divider()
            HStack(spacing: 0) {
                TimelineList(entries: detail.timeline, chosen: entry?.id) { model.chosenEntry = $0 }.frame(width: 250)
                Divider()
                if let entry { ItemAtPoint(item: detail.item, entry: entry, isNewest: entry.id == detail.timeline.first?.id).id(entry.id).frame(maxWidth: .infinity) }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct ItemHeader: View {
    let item: Archive.Item

    var body: some View {
        HStack(spacing: 14) {
            ItemIcon(content: item.content, color: item.color, size: 52)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(item.title).font(.title2.bold()).textSelection(.enabled).lineLimit(3).accessibilityAddTraits(.isHeader)
                    StateBadge(state: item.state)
                }
                Text(note).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 24).padding(.vertical, 16)
    }

    private var note: String {
        let list = item.account.isEmpty || item.account == item.list ? item.list : "\(item.list) (\(item.account))"
        return switch item.state {
        case .present: "In \(list)"
        case .deleted: "Was in \(list). Deletion noticed \(Format.moment(item.since))"
        case .missing: "Not in \(item.kind.app) since \(Format.moment(item.since)). Perhaps a sync problem."
        case .away: "\(list) is not on this Mac since \(Format.date(item.since))"
        }
    }
}

private struct TimelineList: View {
    let entries: [Archive.TimelineEntry], chosen: Int64?
    let choose: (Int64) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                Text("Timeline").font(.headline).padding(.horizontal, 10).padding(.bottom, 4)
                ForEach(entries) { TimelineRow(entry: $0, isChosen: $0.id == chosen, choose: choose) }
                Text("Changes made before the first check, or undone between two checks, cannot be known.")
                    .font(.callout).foregroundStyle(.secondary).padding(10)
            }
            .padding(.horizontal, 14).padding(.vertical, 20)
        }
    }
}

private struct TimelineRow: View {
    let entry: Archive.TimelineEntry, isChosen: Bool
    let choose: (Int64) -> Void

    var body: some View {
        Button { choose(entry.id) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: symbol).foregroundStyle(entry.kind == .deleted ? AnyShapeStyle(.orange) : AnyShapeStyle(.tint)).frame(width: 18).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(entry.lines, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
                    Text(Format.moment(entry.at)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(10).contentShape(.rect)
            .background(isChosen ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 10))
        }
        .buttonStyle(.plain).accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var symbol: String {
        switch entry.kind {
        case .first: "flag"
        case .added: "plus"
        case .changed: "pencil"
        case .deleted: "trash"
        case .returned: "arrow.uturn.backward"
        case .moved: "arrow.right"
        }
    }
}

private struct ItemAtPoint: View {
    let item: Archive.Item, entry: Archive.TimelineEntry, isNewest: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        let c = entry.content
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    Button("Save a Copy…", systemImage: "square.and.arrow.down") { Task { await model.saveICS(item, c, at: entry.at) } }.fixedSize()
                        .help("Saves this version as an iCalendar file. \(item.kind.app) is not changed.")
                }
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(ItemContent.Text.allCases, id: \.self) { t in if let v = value(t, c) { ValueRow(title: t.name, value: v) } }
                    ForEach(c.people, id: \.self) { p in ValueRow(title: p.isOrganizer ? "Organizer" : "Invited", value: [p.name, p.email].filter { !$0.isEmpty }.joined(separator: "\n") + (p.isOrganizer ? "" : "\n(\(p.answerName))")) }
                    ForEach(c.alerts, id: \.self) { ValueRow(title: "Alert", value: ItemContent.alertWords($0)) }
                }
                .padding(14).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
                if c.isRepeating {
                    Text("A repeating event is kept once, with its rule. A date that was changed on its own is kept separately. A single date that was taken out cannot be seen.").font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 20).frame(maxWidth: 560, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func value(_ t: ItemContent.Text, _ c: ItemContent) -> String? {
        // Only worth a line if it is another one than here.
        if t == .timeZone, c.isAllDay || c[t] == TimeZone.current.identifier { return nil }
        if t == .end, c[.end] == c[.start] { return nil }
        return c.display(t)
    }

    private var title: String {
        if entry.kind == .deleted, isNewest, item.state == .deleted { return "Before it was deleted" }
        return isNewest ? "Now" : "On \(Format.date(entry.at))"
    }
}

private struct ValueRow: View {
    let title: String, value: String
    @Environment(AppModel.self) private var model
    @State private var isCopied = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(.secondary).frame(width: 100, alignment: .leading)
            Text(value).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            Button("Copy \(title.lowercased())", systemImage: isCopied ? "checkmark" : "doc.on.doc") {
                model.copy(value)
                isCopied = true
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless).help(isCopied ? "Copied" : "Copy")
            .task(id: isCopied) { if isCopied { try? await Task.sleep(for: .seconds(1.5)); isCopied = false } }
        }
    }
}
