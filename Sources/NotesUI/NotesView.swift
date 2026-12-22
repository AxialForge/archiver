import NotesCore
import SwiftUI

struct NotesView: View {
    @Environment(AppModel.self) private var model
    @State private var showsHistory = true

    var body: some View {
        @Bindable var model = model
        HSplitView {
            NoteList().frame(minWidth: 240, idealWidth: 290, maxWidth: 420, maxHeight: .infinity)
            Group {
                if let note = model.note, let item = model.library.notes.first(where: { $0.id == note.id }) { NoteDetail(note: note, item: item).id(note.id) } else {
                    ContentUnavailableView("No note selected", systemImage: "note.text", description: Text("Choose a note to see it and its history."))
                }
            }
            .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity).layoutPriority(1)
        }
        .inspector(isPresented: $showsHistory) {
            Group { if let note = model.note { Timeline(note: note) } else { Text("History").foregroundStyle(.secondary) } }.inspectorColumnWidth(min: 220, ideal: 250, max: 340)
        }
        .toolbar {
            ToolbarItem {
                Picker("Show", selection: $model.scope) { ForEach(AppModel.Scope.allCases) { Text($0.rawValue).tag($0) } }.help("Which notes to list")
            }
            ToolbarItem { Button("History", systemImage: "clock.arrow.circlepath") { showsHistory.toggle() }.help(showsHistory ? "Hide the history" : "Show the history") }
        }
        .searchable(text: $model.query, prompt: "Search every version")
        .task(id: model.query) { await model.search() }
        .navigationTitle(title).navigationSubtitle(Format.count(model.shownNotes.count, "note", "notes"))
    }

    private var title: String { if case .folder(_, let name)? = model.folder { name } else { "Notes" } }
}

private struct NoteList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let shown = model.shownNotes
        List(selection: $model.selection) { ForEach(shown) { NoteRow(hit: $0).tag($0.note.id) } }
            .overlay {
                if shown.isEmpty {
                    if model.hits != nil { ContentUnavailableView.search(text: model.query) } else { ContentUnavailableView("No notes here", systemImage: "note.text") }
                }
            }
    }
}

struct NoteRow: View {
    let hit: Archive.NoteHit

    var body: some View {
        let n = hit.note
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if n.isPinned, n.deleted == nil { Image(systemName: "pin.fill").font(.caption).foregroundStyle(.orange).accessibilityLabel("Pinned") }
                if n.isLocked { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Locked") }
                Text(n.title).fontWeight(.semibold).lineLimit(1)
                Spacer(minLength: 4)
                Text(n.modifiedAt.map(Format.brief) ?? "").font(.callout).foregroundStyle(.secondary)
            }
            if !hit.snippet.isEmpty { Text(Self.marked(hit.snippet)).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
            else if n.isLocked { Text("Locked by Notes").font(.callout).foregroundStyle(.secondary) }
            else { Text(n.preview.isEmpty ? n.hasAttachments ? "Attachments" : "No more text" : n.preview).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
            if n.deleted != nil || n.versions > 1 || hit.isEarlier {
                HStack(spacing: 5) {
                    if let d = n.deleted { Badge(d == .trash ? "Recently Deleted" : "Deleted", .warning) }
                    if hit.isEarlier { Badge("In an earlier version", .plain) } else if n.versions > 1 { Badge("\(n.versions) versions", .plain) }
                }
            }
        }
        .padding(.vertical, 4).accessibilityElement(children: .combine)
    }

    /// The found words come between two marks.
    static func marked(_ s: String) -> AttributedString {
        var out = AttributedString()
        for (n, part) in s.replacingOccurrences(of: "\n", with: " ").split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\u{E000}" || $0 == "\u{E001}" }).enumerated() {
            var a = AttributedString(String(part))
            if n % 2 == 1 { a.inlinePresentationIntent = .stronglyEmphasized; a.foregroundColor = .primary }
            out += a
        }
        return out
    }
}

// MARK: One note

private struct NoteDetail: View {
    @Bindable var note: NoteModel
    let item: Archive.Note

    var body: some View {
        let shown = note.version(note.shown)
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(place).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    Text(dates).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if note.versions.count > 1 {
                    Picker("View", selection: $note.mode) {
                        Text("Note").tag(NoteModel.Mode.note)
                        Text("Changes").tag(NoteModel.Mode.changes)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            Divider()
            VStack(spacing: 0) {
                if let d = item.deleted {
                    Banner(d == .trash ? "This note is in Recently Deleted in Notes. The archive keeps it." : "This note is no longer in Notes. The archive keeps it.", "trash", detail: item.deletedAt.map { "First noticed \(Format.moment($0))." })
                }
                if note.mode == .note, let shown, shown.id != note.versions.first?.id { Banner("An earlier version, as it was at the check on \(Format.moment(shown.seenAt)).", "clock.arrow.circlepath") }
                if let p = shown?.problem { Banner(LocalizedStringKey(p), "exclamationmark.triangle") }
                if let p = note.problem { Banner(LocalizedStringKey(p), "exclamationmark.triangle") }
            }
            if note.mode == .changes { ChangesView(note: note) } else if let page = note.page {
                if let content = page.content { PageView(page: page, content: content).id(page.version) } else { LockedNote(hasOpenVersions: note.versions.contains { !$0.isLocked }) }
            } else { Spacer() }
        }
    }

    private var place: String { [item.account, item.folder].filter { !$0.isEmpty }.joined(separator: " / ") }
    private var dates: String {
        [item.createdAt.map { "Created \(Format.moment($0))" }, (note.version(note.shown)?.modifiedAt).map { "changed \(Format.moment($0))" }].compactMap { $0 }.joined(separator: ", ")
    }
}

private struct LockedNote: View {
    let hasOpenVersions: Bool
    var body: some View {
        ContentUnavailableView {
            Label("Locked in Notes", systemImage: "lock")
        } description: {
            Text("Apple encrypts locked notes, so this app cannot show what is in them. It never asks for that password. Open the note in Notes to read it.")
            if hasOpenVersions { Text("Versions from before it was locked are still in the history, and can be read here.") }
        }
        .frame(maxHeight: .infinity)
    }
}

struct Banner: View {
    let text: LocalizedStringKey, symbol: String, detail: String?
    init(_ text: LocalizedStringKey, _ symbol: String, detail: String? = nil) { (self.text, self.symbol, self.detail) = (text, symbol, detail) }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).accessibilityHidden(true)
            Text(text) + Text(detail.map { " " + $0 } ?? "")
            Spacer(minLength: 0)
        }
        .font(.callout).foregroundStyle(Palette.warningText).padding(.horizontal, 20).padding(.vertical, 7).background(Palette.warning)
    }
}

// MARK: The history

private struct Timeline: View {
    @Bindable var note: NoteModel
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("History").font(.headline).padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
                ForEach(note.versions) { v in
                    Button { note.shown = v.id } label: {
                        TimelineRow(version: v, isNewest: v.id == note.versions.first?.id, isShown: v.id == note.shown, isBase: note.mode == .changes && v.id == note.base)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { if v.id != note.shown { Button("Compare with the Version on Screen") { note.base = v.id; note.mode = .changes } } }
                }
                Text("The history of a note starts with the first check that saw it\(model.status?.historyStart.map { ". The first check was on \(Format.longDate($0))" } ?? ""). Earlier edits cannot be brought back. Edits made between two checks are saved as one.")
                    .font(.caption).foregroundStyle(.secondary).padding(14)
            }
        }
    }
}

private struct TimelineRow: View {
    let version: Archive.Version, isNewest: Bool, isShown: Bool, isBase: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 0) {
                Rectangle().fill(isNewest ? .clear : Color(nsColor: .separatorColor)).frame(width: 2, height: 8)
                Circle().fill(isShown ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(nsColor: .tertiaryLabelColor))).frame(width: 10, height: 10)
                Rectangle().fill(version.isFirst ? .clear : Color(nsColor: .separatorColor)).frame(width: 2).frame(maxHeight: .infinity)
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(Format.moment(version.seenAt)).fontWeight(isShown ? .semibold : .regular)
                Text(summary).font(.callout).foregroundStyle(.secondary)
                if isBase { Text("Compared with this one").font(.caption).foregroundStyle(.tint) }
            }
            .padding(.top, 3).padding(.bottom, 12)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).background(isShown ? AnyShapeStyle(.tint.opacity(0.12)) : AnyShapeStyle(.clear)).contentShape(.rect)
        .accessibilityElement(children: .combine).accessibilityAddTraits(isShown ? .isSelected : [])
    }

    private var summary: String {
        if version.isFirst { return "As found at the first check" }
        if version.isLocked { return "Locked in Notes" }
        if version.hasSameText { return "Formatting, picture or drawing changed" }
        // "3 lines changed, 1 added"
        let parts = [(version.edited, "changed"), (version.added, "added"), (version.removed, "removed")].filter { $0.0 > 0 }
        guard let first = parts.first else { return "Changed" }
        return ([Format.count(first.0, "line", "lines") + " " + first.1] + parts.dropFirst().map { "\($0.0.formatted()) \($0.1)" }).joined(separator: ", ")
    }
}

// MARK: Comparing

private struct ChangesView: View {
    @Bindable var note: NoteModel

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VersionPicker(label: "From", note: note, choice: Binding { note.pair?.old ?? note.base } set: { pick(old: $0, new: note.pair?.new) })
                    VersionPicker(label: "to", note: note, choice: Binding { note.pair?.new ?? note.shown } set: { pick(old: note.pair?.old, new: $0) })
                }
                HStack(spacing: 12) {
                    Label("Added", systemImage: "plus").padding(.horizontal, 6).background(Palette.added, in: .rect(cornerRadius: 4))
                    Label("Removed", systemImage: "minus").padding(.horizontal, 6).background(Palette.removed, in: .rect(cornerRadius: 4))
                }
                .font(.caption).labelStyle(.titleAndIcon)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 8)
            Divider()
            if note.pair.map({ note.version($0.old)?.isLocked == true || note.version($0.new)?.isLocked == true }) == true {
                ContentUnavailableView("One of these versions is locked", systemImage: "lock", description: Text("Only text that was not locked can be compared.")).frame(maxHeight: .infinity)
            } else if note.pair == nil {
                ContentUnavailableView("Nothing earlier to compare with", systemImage: "clock", description: Text("This is the first version in the archive.")).frame(maxHeight: .infinity)
            } else if let changes = note.changes {
                if !changes.contains(where: \.isChanged) {
                    ContentUnavailableView("The text is the same", systemImage: "equal", description: Text("Only the formatting, a picture or a drawing changed.")).frame(maxHeight: .infinity)
                } else {
                    ScrollView { LazyVStack(alignment: .leading, spacing: 0) { ForEach(changes) { ChangeLine(line: $0) } }.padding(.vertical, 12) }
                }
            } else { Spacer() }
        }
    }

    /// The later of the two stays the one on screen.
    private func pick(old: Int64?, new: Int64?) {
        guard let old, let new else { return }
        note.shown = max(old, new)
        note.base = min(old, new)
    }
}

private struct VersionPicker: View {
    let label: LocalizedStringKey, note: NoteModel
    @Binding var choice: Int64?
    var body: some View {
        Picker(label, selection: $choice) {
            // The oldest is version 1.
            ForEach(Array(note.versions.enumerated()), id: \.element.id) { n, v in Text("\(note.versions.count - n): \(Format.moment(v.seenAt))").tag(Optional(v.id)) }
        }
        .fixedSize()
    }
}

private struct ChangeLine: View {
    let line: TextDiff.Line

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            // Not by color alone.
            Text(line.change == .added ? "+" : line.change == .removed ? "−" : line.change == nil ? "±" : " ").monospaced().foregroundStyle(.secondary).frame(width: 14)
            Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16).padding(.vertical, 3)
        .background(line.change == .added ? Palette.added : line.change == .removed ? Palette.removed : .clear)
        .accessibilityElement(children: .ignore).accessibilityLabel(spoken)
    }

    private var text: AttributedString {
        var out = AttributedString()
        for p in line.pieces {
            var a = AttributedString(p.text.isEmpty ? " " : p.text)
            if p.change == .removed { a.strikethroughStyle = .single }
            if line.change == nil, p.change != .same { a.backgroundColor = p.change == .added ? .green.opacity(0.3) : .red.opacity(0.25) }
            out += a
        }
        return out
    }
    private var spoken: String {
        switch line.change {
        case .same: line.pieces.map(\.text).joined()
        case .added: "Added: " + line.pieces.map(\.text).joined()
        case .removed: "Removed: " + line.pieces.map(\.text).joined()
        case nil: "Changed: " + line.pieces.map { $0.change == .same ? $0.text : $0.change == .added ? " added \($0.text) " : " removed \($0.text) " }.joined()
        }
    }
}
