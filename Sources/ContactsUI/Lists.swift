import ContactsCore
import SwiftUI

/// The list beside the chosen contact, for Contacts and Deleted.
struct PeopleView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let wantsDeleted = model.section == .deleted
        let people = model.library.people.filter { ($0.state == .deleted) == wantsDeleted }
        // A search looks everywhere, so an old number also finds someone who was deleted.
        let rows = model.hits ?? (wantsDeleted ? people.sorted { $0.since > $1.since } : people).map { Archive.Hit(person: $0, oldValue: nil) }
        HSplitView {
            List(selection: $model.selection) {
                ForEach(rows) { PersonRow(hit: $0, when: $0.person.state == .deleted ? $0.person.since : model.library.lastChange[$0.id], showsState: model.hits != nil || !wantsDeleted).tag($0.id) }
            }
            .listStyle(.inset)
            .safeAreaInset(edge: .top, spacing: 0) { if !wantsDeleted, !model.missing.isEmpty { MissingBanner(count: model.missing.count) } }
            .overlay { if rows.isEmpty { EmptyList(wantsDeleted: wantsDeleted) } }
            .frame(minWidth: 240, idealWidth: 290, maxWidth: 310)
            PersonPane().frame(minWidth: 540, maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar { Button("Export", systemImage: "square.and.arrow.up", action: model.startExport).disabled(!model.canExport).help("Export contacts as vCard files") }
        .searchable(text: $model.query, prompt: "Names, numbers, old values")
        .task(id: model.query) { await model.search() }
        .navigationTitle(model.section.rawValue)
        .navigationSubtitle(model.hits == nil ? Format.count(rows.count, "contact", "contacts") : "\(rows.count.formatted()) found")
    }
}

private struct EmptyList: View {
    let wantsDeleted: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.hits != nil { ContentUnavailableView.search(text: model.query) } else if wantsDeleted {
            ContentUnavailableView("Nothing deleted", systemImage: "trash", description: Text("Contacts you delete stay here, with the date it was noticed."))
        } else { ContentUnavailableView("Nothing archived yet", systemImage: "person.crop.circle", description: Text("Contacts appear after a check.")) }
    }
}

struct PersonPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let detail = model.detail { PersonView(detail: detail).id(detail.person.id) } else {
            ContentUnavailableView("No contact selected", systemImage: "person.crop.circle", description: Text("Choose one to see how its card changed."))
        }
    }
}

private struct PersonRow: View {
    let hit: Archive.Hit
    /// The last change, or the deletion.
    let when: Int64?
    let showsState: Bool

    var body: some View {
        let p = hit.person
        HStack(spacing: 10) {
            Avatar(name: p.name, isCompany: p.isCompany, photo: p.photo)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(p.name).fontWeight(.semibold)
                    Spacer(minLength: 0)
                    if let when { Text(Format.brief(when)).font(.caption).foregroundStyle(.secondary).layoutPriority(1).help(p.state == .deleted ? "Deletion noticed" : "Last change") }
                }
                HStack(spacing: 5) {
                    Text(hit.oldValue.map { "Used to have \($0)" } ?? (p.subtitle.isEmpty ? "No details" : p.subtitle)).font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if showsState { StateBadge(state: p.state) }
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
        case .away: Badge("Account off", .plain).help("The account this contact is in is not on this Mac right now.")
        }
    }
}

private struct MissingBanner: View {
    let count: Int
    @Environment(AppModel.self) private var model
    @State private var isAsking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("\(Format.count(count, "contact is", "contacts are")) missing", systemImage: "person.crop.circle.badge.questionmark").fontWeight(.medium)
            Text("Often a sync problem, so they are not marked as deleted. If they come back, nothing happens.").foregroundStyle(.secondary)
            Button("They Were Deleted…") { isAsking = true }
        }
        .font(.callout).padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).background(Palette.warning).background(.background)
        .confirmationDialog("Mark \(Format.count(count, "contact", "contacts")) as deleted?", isPresented: $isAsking) {
            Button("Mark as Deleted") { Task { await model.confirmMissing() } }
            Button("Keep Waiting", role: .cancel) {}
        } message: { Text("Look in Contacts first. Their cards and history stay in the archive either way.") }
    }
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
                if chosen != nil { PersonPane() } else { ContentUnavailableView("No change selected", systemImage: "clock.arrow.circlepath", description: Text("Choose one to see the card as it was.")) }
            }
            .frame(minWidth: 540, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: chosen) { if let r = recent.first(where: { $0.id == chosen }) { (model.selection, model.chosenEntry) = (r.person, r.id) } }
        .navigationTitle("Recent Changes").navigationSubtitle(Format.count(recent.count, "latest change", "latest changes"))
    }
}

struct RecentRow: View {
    let recent: Archive.Recent, lines: Int
    @Environment(AppModel.self) private var model

    var body: some View {
        let p = model.library.people.first { $0.id == recent.person }
        HStack(alignment: lines == 1 ? .center : .top, spacing: 10) {
            Avatar(name: recent.name, isCompany: p?.isCompany ?? false, photo: p?.photo)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(recent.name).fontWeight(.semibold).lineLimit(1)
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
