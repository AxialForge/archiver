import NotesCore
import SwiftUI
import UniformTypeIdentifiers

/// A version of a note, drawn much as Notes would.
struct PageView: View {
    let page: Archive.Page, content: NoteContent

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 5) {
                ForEach(Array(content.blocks.enumerated()), id: \.offset) { _, block in
                    switch block {
                    case .paragraph(let p): ParagraphView(paragraph: p)
                    case .table(let rows): TableBlock(rows: rows)
                    case .attachment(let id): if let a = page.attachment(id) { AttachmentBlock(page: page, attachment: a) } else { MissingBlock(name: "Attachment", reason: "Notes lists it here, but has nothing stored for it on this Mac.") }
                    }
                }
            }
            .frame(maxWidth: 720, alignment: .leading).padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay { if content.blocks.isEmpty, content.problem == nil { ContentUnavailableView("This version is empty", systemImage: "note") } }
    }
}

private struct ParagraphView: View {
    let paragraph: NoteContent.Paragraph

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            if let mark { mark.frame(minWidth: 18, alignment: .trailing) }
            Text(text).font(font).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, CGFloat(paragraph.indent) * 22)
        .padding(.leading, paragraph.isQuote ? 12 : 0)
        .overlay(alignment: .leading) { if paragraph.isQuote { Rectangle().fill(.tertiary).frame(width: 3) } }
        .padding(.top, isHeading ? 8 : 0)
        .accessibilityAddTraits(isHeading ? .isHeader : [])
    }

    private var isHeading: Bool { [.title, .heading, .subheading].contains(paragraph.style) }

    private var mark: AnyView? {
        switch paragraph.style {
        case .bullet: AnyView(Text("•"))
        case .dash: AnyView(Text("–"))
        case .number(let n): AnyView(Text("\(n).").monospacedDigit())
        case .task(let isDone): AnyView(Image(systemName: isDone ? "checkmark.circle.fill" : "circle").foregroundStyle(isDone ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)).accessibilityLabel(isDone ? "Done" : "To do"))
        default: nil
        }
    }

    private var font: Font {
        switch paragraph.style {
        case .title: .title.bold()
        case .heading: .title2.bold()
        case .subheading: .title3.bold()
        case .code: .body.monospaced()
        default: .system(size: 14)
        }
    }

    private var text: AttributedString {
        var out = AttributedString(paragraph.spans.isEmpty ? " " : "")
        for s in paragraph.spans {
            var a = AttributedString(s.text), intent = InlinePresentationIntent()
            if s.isBold { intent.insert(.stronglyEmphasized) }
            if s.isItalic { intent.insert(.emphasized) }
            if !intent.isEmpty { a.inlinePresentationIntent = intent }
            if s.isUnderlined { a.underlineStyle = .single }
            if s.isStruck { a.strikethroughStyle = .single }
            if s.isHighlighted { a.backgroundColor = .yellow.opacity(0.3) }
            if s.script != 0 { a.baselineOffset = s.script > 0 ? 5 : -3 }
            // A link in a shared note can come from anyone. Only ordinary ones can be clicked.
            if let link = s.link, let url = URL(string: link), ["http", "https", "mailto", "tel"].contains(url.scheme?.lowercased() ?? "") { a.link = url }
            out += a
        }
        return out
    }
}

private struct TableBlock: View {
    let rows: [[String]]

    var body: some View {
        ScrollView(.horizontal) {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Text(cell).font(.system(size: 14)).textSelection(.enabled).frame(minWidth: 70, maxWidth: 260, maxHeight: .infinity, alignment: .topLeading).padding(7).border(Color(nsColor: .separatorColor), width: 0.5)
                        }
                    }
                }
            }
            .border(Color(nsColor: .separatorColor))
        }
        .padding(.vertical, 6)
    }
}

private struct AttachmentBlock: View {
    let page: Archive.Page, attachment: NoteAttachment
    @Environment(AppModel.self) private var model

    var body: some View {
        switch attachment.kind {
        case .link:
            VStack(alignment: .leading, spacing: 2) {
                Text(attachment.name.isEmpty ? "Link" : attachment.name).fontWeight(.semibold)
                Text(attachment.url ?? "").foregroundStyle(.secondary).textSelection(.enabled)
            }
            .padding(12).background(Palette.card, in: .rect(cornerRadius: 10))
        case .scan:
            let parts = page.parts(of: attachment)
            VStack(alignment: .leading, spacing: 6) {
                Label(attachment.name, systemImage: "doc.viewfinder").fontWeight(.medium)
                ScrollView(.horizontal) { HStack(spacing: 10) { ForEach(parts) { FileBlock(attachment: $0, height: 260) } } }
            }
            .padding(.vertical, 6)
        default: FileBlock(attachment: attachment, height: 340).padding(.vertical, 6)
        }
    }
}

private struct FileBlock: View {
    let attachment: NoteAttachment, height: CGFloat
    @Environment(AppModel.self) private var model
    @State private var picture: CGImage?
    @State private var isDone = false

    var body: some View {
        let file = attachment.files.first { $0.role != .original }
        if let file, file.sha256 != nil {
            Button { Task { await model.open([file], named: name(file)) } } label: {
                if let picture { Image(decorative: picture, scale: 2).resizable().scaledToFit().frame(maxHeight: height).clipShape(.rect(cornerRadius: 8)) }
                else if !isDone, isPicture(file) { RoundedRectangle(cornerRadius: 8).fill(Palette.card).frame(width: height, height: height * 0.7) }
                else {
                    Label { VStack(alignment: .leading) { Text(name(file)).fontWeight(.medium).lineLimit(1); Text(file.size.formatted(.byteCount(style: .file))).foregroundStyle(.secondary) } } icon: { Image(systemName: "doc") }
                        .padding(12).background(Palette.card, in: .rect(cornerRadius: 10))
                }
            }
            .buttonStyle(.plain).help("Open \(name(file))").accessibilityLabel("Open \(name(file))")
            .task(id: file.sha256) {
                if isPicture(file) { picture = await model.media?.picture(file) }
                isDone = true
            }
        } else {
            MissingBlock(name: attachment.name, reason: file == nil ? "This app does not know this kind of attachment yet. Its original data is kept."
                : file?.problem == "waiting for power" ? "A large file. It is copied when this Mac is on power." : "Not on this Mac, probably still in iCloud. Open the note in Notes to download it. Every check tries again.")
        }
    }

    private func isPicture(_ f: NoteFile) -> Bool {
        if f.role == .preview { return true }
        let type = UTType(attachment.uti) ?? UTType(filenameExtension: (f.name as NSString).pathExtension)
        return type.map { $0.conforms(to: .image) || $0.conforms(to: .pdf) } ?? false
    }

    /// With the ending the file has in Notes, so that the right app opens it.
    private func name(_ f: NoteFile) -> String {
        let ending = (f.place as NSString).pathExtension
        return ending.isEmpty || f.name.lowercased().hasSuffix("." + ending.lowercased()) ? f.name : f.name + "." + ending
    }
}

private struct MissingBlock: View {
    let name: String, reason: LocalizedStringKey
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).fontWeight(.semibold)
            Text(reason)
        }
        .font(.callout).foregroundStyle(Palette.warningText).padding(12).background(Palette.warning.opacity(0.5), in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.warningText.opacity(0.6), style: .init(dash: [4, 3])) }.padding(.vertical, 6)
    }
}
