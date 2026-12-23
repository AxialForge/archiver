import ArchiverKit
import SwiftUI

/// What one search found in every applet, grouped by where. Under the field on Home.
struct SearchResults: View {
    @Environment(ShellModel.self) private var model
    @State private var only: ArchiveKind?

    var body: some View {
        let groups = ArchiveKind.allCases.compactMap { k in model.found[k].flatMap { $0.isEmpty ? nil : (k, $0) } }, shown = groups.filter { only == nil || $0.0 == only }
        VStack(spacing: 0) {
            if !groups.isEmpty {
                HStack(spacing: 8) {
                    chip("All", nil, groups.reduce(0) { $0 + $1.1.count })
                    ForEach(groups, id: \.0) { chip($0.0.title, $0.0, $0.1.count) }
                }
                .padding(.horizontal, 28).padding(.bottom, 16).frame(maxWidth: 960, alignment: .leading).frame(maxWidth: .infinity)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(shown, id: \.0) { kind, items in Group_(kind: kind, items: only == nil ? Array(items.prefix(5)) : items, total: items.count) { only = kind } }
                }
                .padding(.horizontal, 28).padding(.bottom, 28).frame(maxWidth: 960).frame(maxWidth: .infinity)
            }
            .overlay {
                if groups.isEmpty, !model.isSearching { ContentUnavailableView.search(text: model.searched) }
            }
        }
        .onChange(of: model.searched) { if let o = only, model.found[o]?.isEmpty ?? true { only = nil } }
    }

    private func chip(_ title: String, _ kind: ArchiveKind?, _ n: Int) -> some View {
        Button("\(title) \(n)") { only = kind }.buttonStyle(.plain).font(.callout.weight(.medium)).padding(.horizontal, 12).padding(.vertical, 5)
            .foregroundStyle(only == kind ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)).background(only == kind ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary), in: .capsule).accessibilityAddTraits(only == kind ? .isSelected : [])
    }
}

private struct Group_: View {
    let kind: ArchiveKind, items: [FoundItem], total: Int, more: () -> Void
    @Environment(ShellModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                AppletIcon(kind: kind, size: 22)
                Text(kind.title).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if total > items.count { Button("Show \(total)", action: more).buttonStyle(.link) }
            }
            VStack(spacing: 0) {
                ForEach(items) { item in
                    Button { Task { await model.open(item) } } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Image(systemName: item.symbol).foregroundStyle(kind.tint).frame(width: 22).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title).fontWeight(.semibold).lineLimit(1)
                                Text(Self.marked(item.detail.replacingOccurrences(of: "\n", with: " "), model.searched)).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer(minLength: 8)
                            if let d = item.date { Text(Words.moment(d)).font(.callout).foregroundStyle(.secondary).fixedSize() }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 9).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
                    if item.id != items.last?.id { Divider().padding(.leading, 48) }
                }
            }
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
        }
    }

    /// Shows a long text from around the first match, with the matches in bold.
    static func marked(_ text: String, _ query: String) -> AttributedString {
        let words = query.split(separator: " ").map(String.init)
        var shown = text
        if let first = words.compactMap({ text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) }).min(by: { $0.lowerBound < $1.lowerBound }), text.distance(from: text.startIndex, to: first.lowerBound) > 60 {
            shown = "…" + text[text.index(first.lowerBound, offsetBy: -30)...]
        }
        var out = AttributedString(shown)
        for w in words { var from = out.startIndex; while let r = out[from...].range(of: w, options: [.caseInsensitive, .diacriticInsensitive]) { out[r].font = .body.bold(); out[r].foregroundColor = .primary; from = r.upperBound } }
        return out
    }
}
