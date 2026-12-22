import Foundation

/// Something in a note besides its text, as one version of the note had it.
public struct NoteAttachment: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable { case inline, table, link, scan, drawing, file }
    public let uuid: String, parent: String?, uti: String
    /// A file name, or the title the user gave it.
    public let name: String
    public let url: String?
    /// The words of a tag or mention.
    public let altText: String?
    /// What Notes itself stores for tables, scans and drawings, as it was.
    let data: Data?
    public var files: [NoteFile]
    let raw: String
    public var id: String { uuid }

    public var kind: Kind { Self.kind(uti, isInline: altText != nil) }

    static func kind(_ uti: String, isInline: Bool = false) -> Kind {
        if isInline || uti.hasPrefix("com.apple.notes.inlinetextattachment") { return .inline }
        switch uti {
        case "com.apple.notes.table": return .table
        case "public.url": return .link
        case "com.apple.notes.gallery", "com.apple.paper.doc.scan", "com.apple.paper.doc.pdf": return .scan
        case "com.apple.drawing", "com.apple.drawing.2", "com.apple.paper": return .drawing
        default: return .file
        }
    }
}

/// A file that belongs to an attachment.
public struct NoteFile: Equatable, Sendable, Identifiable {
    public enum Role: String, Sendable {
        /// The picture, document or recording itself.
        case media
        /// A picture or PDF of a drawing or scan, made by Notes.
        case preview
        /// Apple's own data for handwriting. Kept, but only Notes can read it.
        case original
    }
    public let id: Int64, role: Role, name: String
    /// Nil: not archived yet.
    public let sha256: String?
    public let size: Int64
    public let problem: String?
    /// Where it may be, relative to the Notes folder. The first is the one that identifies it.
    let places: [String]
    public var place: String { places.first ?? "" }
}

/// What a version of a note shows. Always built from Apple's own stored data, so a better reader also improves old versions.
public struct NoteContent: Equatable, Sendable {
    /// Raise this when the same data would be read differently. Older versions are then read again.
    static let parser: Int64 = 1

    public struct Span: Equatable, Sendable {
        public var text: String, isBold = false, isItalic = false, isUnderlined = false, isStruck = false, isHighlighted = false, script = 0
        public var link: String?
        fileprivate func looksLike(_ o: Span) -> Bool { var a = self; a.text = o.text; return a == o }
    }
    public struct Paragraph: Equatable, Sendable {
        public enum Style: Equatable, Sendable { case title, heading, subheading, body, code, bullet, dash, number(Int), task(isDone: Bool) }
        public var style: Style, indent: Int, isQuote: Bool, spans: [Span]
        public var text: String { spans.map(\.text).joined() }
    }
    public enum Block: Equatable, Sendable { case paragraph(Paragraph), table([[String]]), attachment(String) }

    public let blocks: [Block]
    /// Everything readable, for search and for comparing.
    public let text: String
    /// Set if this app could not read the data. The data is kept all the same.
    public let problem: String?
    /// The same for two versions that show the same thing, whatever else Apple changed in the data.
    let key: String

    static let unreadable = "This version could not be read. Its original data is kept."

    init(body: Data, attachments: [NoteAttachment]) {
        guard let source = AppleNoteText(packed: body) else {
            (blocks, text, problem, key) = ([], "", Self.unreadable, "raw:" + sha(Gzip.unpack(body) ?? body))
            return
        }
        let known = Dictionary(attachments.map { ($0.uuid, $0) }, uniquingKeysWith: { a, _ in a })
        var blocks: [Block] = [], numbers: [Int: Int] = [:], states: [String] = [], hasDamagedTable = false
        // One line of the note, up to its line break.
        var line: [Block] = [], hasStarted = false

        func style(_ r: AppleNoteText.Run) -> Paragraph.Style {
            // A numbered list counts on over deeper levels, and starts again after anything else.
            numbers = numbers.filter { $0.key < r.indent || r.style == 102 && $0.key == r.indent }
            switch r.style {
            case 0: return .title
            case 1: return .heading
            case 2: return .subheading
            case 4: return .code
            case 100: return .bullet
            case 101: return .dash
            case 102:
                numbers[r.indent, default: 0] += 1
                return .number(numbers[r.indent]!)
            case 103: return .task(isDone: r.isDone)
            default: return .body
            }
        }
        var lineStyle = Paragraph.Style.body
        func start(_ r: AppleNoteText.Run) { if !hasStarted { hasStarted = true; lineStyle = style(r) } }
        func add(_ text: String, _ r: AppleNoteText.Run) {
            guard !text.isEmpty else { return }
            start(r)
            let span = Span(text: text, isBold: r.isBold, isItalic: r.isItalic, isUnderlined: r.isUnderlined, isStruck: r.isStruck, isHighlighted: r.emphasis > 0, script: r.script, link: r.link)
            guard case .paragraph(var p)? = line.last else {
                line.append(.paragraph(Paragraph(style: lineStyle, indent: r.indent, isQuote: r.isQuote, spans: [span])))
                return
            }
            // Apple cuts text into runs for its own reasons. Join what looks the same.
            if p.spans[p.spans.count - 1].looksLike(span) { p.spans[p.spans.count - 1].text += text } else { p.spans.append(span) }
            line[line.count - 1] = .paragraph(p)
        }
        func finish(_ r: AppleNoteText.Run) {
            start(r)
            func isText(_ b: Block) -> Bool { if case .paragraph = b { true } else { false } }
            func isBlank(_ b: Block) -> Bool { if case .paragraph(let p) = b { p.text.allSatisfy(\.isWhitespace) } else { false } }
            if line.isEmpty { blocks.append(.paragraph(Paragraph(style: lineStyle, indent: r.indent, isQuote: r.isQuote, spans: []))) }
            else { blocks += line.contains { !isText($0) } ? line.filter { !isBlank($0) } : line }
            (line, hasStarted) = ([], false)
        }

        let all = source.text as NSString
        var at = 0, last = AppleNoteText.Run(length: 0)
        // Text after the last run has no style, but it is still text.
        for var run in source.runs + [AppleNoteText.Run(length: all.length)] where at < all.length {
            let length = min(run.length, all.length - at), piece = all.substring(with: NSRange(location: at, length: length))
            at += length
            last = run
            if let id = run.attachment {
                let a = known[id], kind = a?.kind ?? NoteAttachment.kind(run.attachmentType ?? "")
                (run.attachment, run.attachmentType) = (nil, nil)
                if kind == .inline {
                    add(a?.altText ?? "", run)
                    if a == nil { states.append("lost " + id) }
                } else if kind == .table, let data = a?.data, let cells = AppleObjectGraph(packed: data)?.table() {
                    start(run)
                    line.append(.table(cells))
                } else {
                    if kind == .table, a?.data != nil { hasDamagedTable = true }
                    start(run)
                    line.append(.attachment(id))
                    states.append(Self.state(of: a, id: id, all: attachments))
                }
                continue
            }
            for (n, part) in piece.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if n > 0 { finish(run) }
                add(part.replacingOccurrences(of: "\u{FFFC}", with: ""), run)
            }
        }
        if !line.isEmpty { finish(last) }

        self.blocks = blocks
        text = Self.plain(blocks, known)
        problem = hasDamagedTable ? "A table in this version could not be read. Its original data is kept." : nil
        key = sha(Data((Self.describe(blocks) + states.joined(separator: "\n")).utf8))
    }

    // MARK: What counts as a change

    /// What makes one state of an attachment differ from another. Files are compared by the importer, by what is in them.
    private static func state(of a: NoteAttachment?, id: String, all: [NoteAttachment]) -> String {
        guard let a else { return "lost " + id }
        switch a.kind {
        case .link: return "\(id) \(a.url ?? "")"
        case .scan where a.uti == "com.apple.notes.gallery":
            // The pages, not Apple's bookkeeping about them.
            let children = all.filter { $0.parent == id }.map(\.uuid)
            return ([id] + (pages(of: a, children: children))).joined(separator: " ")
        default: return "\(id) \(a.data.map { sha(Gzip.unpack($0) ?? $0) } ?? "")"
        }
    }

    static func pages(of scan: NoteAttachment, children: [String]) -> [String] {
        let listed = (scan.data.flatMap { AppleObjectGraph(packed: $0)?.pages() } ?? []).filter(children.contains)
        return listed + children.filter { !listed.contains($0) }
    }

    /// Says everything a reader can see, in one fixed way. Lengths come first, so two notes cannot look alike by accident.
    private static func describe(_ blocks: [Block]) -> String {
        func t(_ s: String) -> String { "\(s.utf8.count):\(s)" }
        return blocks.map { b in
            switch b {
            case .paragraph(let p):
                return "P\(p.style) \(p.indent) \(p.isQuote) " + p.spans.map {
                    "\($0.isBold) \($0.isItalic) \($0.isUnderlined) \($0.isStruck) \($0.isHighlighted) \($0.script) \(t($0.link ?? "")) \(t($0.text))"
                }.joined(separator: " ")
            case .table(let rows): return "T\(rows.count) " + rows.map { $0.map(t).joined(separator: " ") }.joined(separator: "\n")
            case .attachment(let id): return "A" + id
            }
        }.joined(separator: "\n") + "\n"
    }

    // MARK: Plain text

    private static func plain(_ blocks: [Block], _ known: [String: NoteAttachment]) -> String {
        blocks.map { b in
            switch b {
            case .paragraph(let p):
                let mark = switch p.style {
                case .bullet: "• "
                case .dash: "– "
                case .number(let n): "\(n). "
                case .task(let isDone): isDone ? "☑ " : "☐ "
                default: ""
                }
                return String(repeating: "    ", count: p.indent) + mark + p.text.replacingOccurrences(of: "\u{2028}", with: "\n")
            // A row stays on one line, so that comparing shows which row changed.
            case .table(let rows): return rows.map { $0.map { $0.replacingOccurrences(of: "\n", with: " ") }.joined(separator: " | ") }.joined(separator: "\n")
            case .attachment(let id):
                guard let a = known[id] else { return "[missing attachment]" }
                if a.kind == .link { return [a.name, a.url ?? ""].filter { !$0.isEmpty }.joined(separator: " ") }
                return "[\(a.name)]"
            }
        }.joined(separator: "\n")
    }

    /// The first line that says something, as Notes picks a title.
    static func title(of text: String) -> String {
        String((text.split(separator: "\n").first { !$0.allSatisfy(\.isWhitespace) } ?? "").trimmingCharacters(in: .whitespaces).prefix(200))
    }
}
