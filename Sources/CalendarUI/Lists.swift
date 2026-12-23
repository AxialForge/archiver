import CalendarCore
import SwiftUI

/// The list beside the chosen item, for Events, Reminders and Deleted.
struct ItemsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let groups = groups, count = groups.reduce(0) { $0 + $1.hits.count }
        HSplitView {
            List(selection: $model.selection) {
                ForEach(groups) { g in
                    Section(g.title) { ForEach(g.hits) { ItemRow(hit: $0, showsState: model.hits != nil || model.section != .deleted).tag($0.id) } }
                }
            }
            .listStyle(.inset)
            .safeAreaInset(edge: .top, spacing: 0) { if model.section != .deleted, !model.missing.isEmpty { MissingBanner(count: model.missing.count) } }
            .overlay { if count == 0 { EmptyList() } }
            .frame(minWidth: 240, idealWidth: 290, maxWidth: 310)
            ItemPane().frame(minWidth: 540, maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar { Button("Export", systemImage: "square.and.arrow.up", action: model.startExport).disabled(!model.canExport).help("Export events and reminders as iCalendar files") }
        .searchable(text: $model.query, prompt: "Titles, places, people, old values")
        .task(id: model.query) { await model.search() }
        .navigationTitle(model.section.rawValue)
        .navigationSubtitle(model.hits == nil ? Format.count(count, "item", "items") : "\(count.formatted()) found")
    }

    private struct Group: Identifiable { let title: String, hits: [Archive.Hit]; var id: String { title } }

    private var groups: [Group] {
        // A search looks everywhere, so an old title also finds something that was deleted.
        if let hits = model.hits { return [Group(title: "Found", hits: hits)].filter { !$0.hits.isEmpty } }
        func group(_ title: String, _ items: [Archive.Item]) -> Group { Group(title: title, hits: items.map { .init(item: $0, oldValue: nil) }) }
        let all = model.library.items, now = Int64(Date().timeIntervalSince1970 * 1000), today = Int64(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 * 1000)
        let out: [Group]
        switch model.section {
        case .deleted: out = [group("Newest first", all.filter { $0.state == .deleted }.sorted { $0.since > $1.since })]
        case .reminders:
            let mine = all.filter { $0.kind == .reminder && $0.state != .deleted }
            out = [group("Open", mine.filter { !$0.content.isCompleted }), group("Completed", mine.filter(\.content.isCompleted).sorted { ($0.content[.completed] ?? "") > ($1.content[.completed] ?? "") })]
        default:
            let mine = all.filter { $0.kind == .event && $0.state != .deleted }, once = mine.filter { !$0.content.isRepeating }
            func isAhead(_ i: Archive.Item) -> Bool { (i.time ?? 0) >= (i.content.isAllDay ? today : now) }
            out = [group("Coming up", once.filter(isAhead)), group("Repeating", mine.filter(\.content.isRepeating)), group("Past", once.filter { !isAhead($0) }.reversed())]
        }
        return out.filter { !$0.hits.isEmpty }
    }
}

private struct EmptyList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.hits != nil { ContentUnavailableView.search(text: model.query) } else if model.section == .deleted {
            ContentUnavailableView("Nothing deleted", systemImage: "trash", description: Text("What you delete stays here, with the date it was noticed."))
        } else if model.section == .reminders, !model.settings.readsReminders {
            ContentUnavailableView("Reminders are off", systemImage: "checklist", description: Text("Switch them on in Settings."))
        } else if model.section == .events, !model.settings.readsEvents {
            ContentUnavailableView("Events are off", systemImage: "calendar", description: Text("Switch them on in Settings."))
        } else { ContentUnavailableView("Nothing archived yet", systemImage: "calendar", description: Text("Events and reminders appear after a check.")) }
    }
}

struct ItemPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let detail = model.detail { ItemView(detail: detail).id(detail.item.id) } else {
            ContentUnavailableView("Nothing selected", systemImage: "calendar", description: Text("Choose one to see how it changed."))
        }
    }
}

private struct ItemRow: View {
    let hit: Archive.Hit, showsState: Bool

    var body: some View {
        let i = hit.item
        HStack(spacing: 10) {
            ItemIcon(content: i.content, color: i.color)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(i.title).fontWeight(.semibold)
                    Spacer(minLength: 0)
                    if i.state == .deleted { Text(Format.brief(i.since)).font(.caption).foregroundStyle(.secondary).layoutPriority(1).help("Deletion noticed") }
                }
                HStack(spacing: 5) {
                    Text(hit.oldValue.map { "Used to say \($0)" } ?? i.content.display(.repeats) ?? i.when ?? i.list).font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if showsState { StateBadge(state: i.state) }
                }
            }
            .lineLimit(1)
        }
        .padding(.vertical, 3).accessibilityElement(children: .combine)
    }
}

struct StateBadge: View {
    let state: Archive.State
    var body: some View {
        switch state {
        case .present: EmptyView()
        case .deleted: Badge("Deleted", .plain)
        case .missing: Badge("Missing", .warning)
        case .away: Badge("Calendar off", .plain).help("The calendar this is in is not on this Mac right now.")
        }
    }
}

private struct MissingBanner: View {
    let count: Int
    @Environment(AppModel.self) private var model
    @State private var isAsking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("\(Format.count(count, "item is", "items are")) missing", systemImage: "calendar.badge.exclamationmark").fontWeight(.medium)
            Text("That can be a sync problem, so nothing is marked as deleted. If they come back, nothing happens.").foregroundStyle(.secondary)
            Button("They Were Deleted…") { isAsking = true }
        }
        .font(.callout).padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).background(Palette.warning).background(.background)
        .confirmationDialog("Mark \(Format.count(count, "item", "items")) as deleted?", isPresented: $isAsking) {
            Button("Mark as Deleted") { Task { await model.confirmMissing() } }
            Button("Keep Waiting", role: .cancel) {}
        } message: { Text("Look in Calendar and Reminders first. Everything stays in the archive either way.\n\n" + names) }
    }

    /// Both kinds are confirmed together, so say which they are.
    private var names: String { model.missing.prefix(8).map(\.title).joined(separator: ", ") + (count > 8 ? " and \((count - 8).formatted()) more" : "") }
}

struct RecentView: View {
    @Environment(AppModel.self) private var model
    @State private var chosen: Int64?

    var body: some View {
        let recent = model.library.recent
        HSplitView {
            List(selection: $chosen) { ForEach(recent) { RecentRow(recent: $0, lines: 3).padding(.vertical, 3).tag($0.id) } }
                .listStyle(.inset)
                .overlay { if recent.isEmpty { ContentUnavailableView("No changes yet", systemImage: "clock.arrow.circlepath", description: Text("History starts at the first check.")) } }
                .frame(minWidth: 240, idealWidth: 290, maxWidth: 310)
            Group {
                if chosen != nil { ItemPane() } else { ContentUnavailableView("No change selected", systemImage: "clock.arrow.circlepath", description: Text("Choose one to see it as it was.")) }
            }
            .frame(minWidth: 540, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: chosen) { if let r = recent.first(where: { $0.id == chosen }) { (model.selection, model.chosenEntry) = (r.item, r.id) } }
        .navigationTitle("Recent Changes").navigationSubtitle(Format.count(recent.count, "latest change", "latest changes"))
    }
}

struct RecentRow: View {
    let recent: Archive.Recent, lines: Int
    @Environment(AppModel.self) private var model

    var body: some View {
        let item = model.library.items.first { $0.id == recent.item }
        HStack(alignment: lines == 1 ? .center : .top, spacing: 10) {
            if let item { ItemIcon(content: item.content, color: item.color) }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(recent.title).fontWeight(.semibold).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(Format.brief(recent.at)).font(.caption).foregroundStyle(.secondary).layoutPriority(1)
                }
                if lines == 1 { Text(recent.lines.joined(separator: ". ")).font(.callout).foregroundStyle(.secondary).lineLimit(1) } else {
                    ForEach(recent.lines, id: \.self) { Text($0).font(.callout).foregroundStyle(.secondary).lineLimit(lines) }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
