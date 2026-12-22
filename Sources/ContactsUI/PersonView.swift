import ContactsCore
import SwiftUI

/// The timeline on the left, the card as it was at the chosen point on the right.
struct PersonView: View {
    let detail: Archive.Detail
    @Environment(AppModel.self) private var model

    var body: some View {
        let entry = detail.timeline.first { $0.id == model.chosenEntry } ?? detail.timeline.first
        VStack(spacing: 0) {
            PersonHeader(person: detail.person)
            Divider()
            HStack(spacing: 0) {
                TimelineList(entries: detail.timeline, chosen: entry?.id) { model.chosenEntry = $0 }.frame(width: 250)
                Divider()
                if let entry { CardAtPoint(entry: entry, isNewest: entry.id == detail.timeline.first?.id, state: detail.person.state).id(entry.id).frame(maxWidth: .infinity) }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct PersonHeader: View {
    let person: Archive.Person

    var body: some View {
        HStack(spacing: 14) {
            Avatar(name: person.name, isCompany: person.isCompany, photo: person.photo, size: 52)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(person.name).font(.title2.bold()).textSelection(.enabled).accessibilityAddTraits(.isHeader)
                    StateBadge(state: person.state)
                }
                Text(note).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 24).padding(.vertical, 16)
    }

    private var note: String {
        switch person.state {
        case .present: person.accounts.isEmpty ? "In Contacts" : "In \(person.accounts.joined(separator: " and "))"
        case .deleted: "Deletion noticed \(Format.moment(person.since))"
        case .missing: "Not in Contacts since \(Format.moment(person.since)). Perhaps a sync problem."
        case .away: "The account \(person.accounts.joined(separator: " and ")) is not on this Mac since \(Format.date(person.since))"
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

private struct CardAtPoint: View {
    let entry: Archive.TimelineEntry, isNewest: Bool, state: Archive.State

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.headline)
                ForEach(entry.cards) { CardView(card: $0, at: entry.at, showsAccount: entry.cards.count > 1) }
                Text("Notes on cards are not archived. Apple allows that only with a special permission.").font(.callout).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16).padding(.vertical, 20).frame(maxWidth: 560, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var title: String {
        if entry.kind == .deleted, isNewest, state == .deleted { return "The card before it was deleted" }
        return isNewest ? "The card now" : "The card on \(Format.date(entry.at))"
    }
}

private struct CardView: View {
    let card: Archive.AccountCard, at: Int64, showsAccount: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        let c = card.content
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Avatar(name: c.displayName, isCompany: c.isCompany, photo: c.photo)
                Text(showsAccount && !card.account.isEmpty ? card.account : c.displayName).fontWeight(.semibold).lineLimit(2)
                Spacer()
                Button("Save a Copy…", systemImage: "square.and.arrow.down") { Task { await model.saveVCard(c, at: at) } }.fixedSize()
                    .help("Saves this version of the card as a vCard file. Contacts is not changed.")
            }
            Divider()
            ForEach(CardContent.Text.allCases, id: \.self) { t in if let v = c.display(t) { ValueRow(title: t.name, value: v) } }
            ForEach(c.entries, id: \.self) { e in if !e.display.isEmpty { ValueRow(title: e.title, value: e.display) } }
        }
        .padding(14).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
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
