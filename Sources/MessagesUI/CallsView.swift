import MessagesCore
import SwiftUI

struct CallsView: View {
    enum Kind: String, CaseIterable, Identifiable {
        case all, missed, phone, facetime
        var id: Self { self }
        var title: String {
            switch self {
            case .all: "All Calls"
            case .missed: "Missed"
            case .phone: "Phone"
            case .facetime: "FaceTime"
            }
        }
        var symbol: String {
            switch self {
            case .all: "list.bullet"
            case .missed: "phone.arrow.down.left"
            case .phone: "phone"
            case .facetime: "video"
            }
        }
        func includes(_ c: CallItem) -> Bool {
            switch self {
            case .all: true
            case .missed: c.isMissed
            case .phone: c.isPhone
            case .facetime: c.type.hasPrefix("FaceTime")
            }
        }
    }
    let kind: Kind
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var selection: Set<CallItem.ID> = []
    @State private var order: [CallOrder] = [CallOrder(field: .when, order: .reverse)]

    var body: some View {
        let shown = rows
        ScrollViewReader { scroll in
            CallTable(rows: shown, selection: $selection, order: $order)
                .task(id: model.revealedCall) {
                    guard let call = model.revealedCall else { return }
                    (query, selection) = ("", [call])
                    model.revealedCall = nil
                    try? await Task.sleep(for: .milliseconds(100)) // the table first has to have its rows
                    scroll.scrollTo(call, anchor: UnitPoint(x: 0, y: 0.5))
                }
        }
            .overlay { if shown.isEmpty { ContentUnavailableView("No calls to show", systemImage: "phone", description: Text(model.library.calls.isEmpty ? "The log grows with every check." : "Try another filter.")) } }
            .searchable(text: $query, prompt: "Name, number or place")
            .navigationTitle(kind.title)
            .navigationSubtitle(shown.count == model.library.calls.count ? Format.count(shown.count, "call", "calls") : "\(shown.count.formatted()) of \(Format.count(model.library.calls.count, "call", "calls"))")
            .toolbar { CallToolbar() }
    }

    private var rows: [CallItem] {
        let words = query.trimmingCharacters(in: .whitespaces)
        return model.library.calls.filter { c in
            model.callScope.includes(c.category) && model.callLabelFilter.includes(c.label) && kind.includes(c) && (words.isEmpty || c.matches(words))
        }.sorted(using: order)
    }
}

/// Sorts by any column, including Apple's own fields. Empty values go last either way.
struct CallOrder: SortComparator, Hashable {
    enum Field: Hashable { case name, number, type, direction, when, length, result, sender, label, apple(String) }
    var field: Field
    var order: SortOrder = .forward

    func compare(_ a: CallItem, _ b: CallItem) -> ComparisonResult {
        switch field {
        case .when: directed(a.startedAt, b.startedAt)
        case .length: directed(a.duration, b.duration)
        case .name: directed(a.name, b.name)
        case .number: directed(a.address, b.address)
        case .type: directed(a.type, b.type)
        case .direction: directed(a.direction, b.direction)
        case .result: directed(a.result, b.result)
        case .sender: directed(a.category.rawValue, b.category.rawValue)
        case .label: directed(a.label?.name ?? "", b.label?.name ?? "")
        case .apple(let f): directed(a.fields[f] ?? "", b.fields[f] ?? "")
        }
    }

    private func directed(_ r: ComparisonResult) -> ComparisonResult {
        order == .forward ? r : r == .orderedAscending ? .orderedDescending : r == .orderedDescending ? .orderedAscending : .orderedSame
    }
    private func directed<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult { directed(a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame) }
    private func directed(_ a: String, _ b: String) -> ComparisonResult {
        if a.isEmpty != b.isEmpty { return a.isEmpty ? .orderedDescending : .orderedAscending }
        return directed(a.localizedStandardCompare(b))
    }
}

private struct CallTable: View {
    let rows: [CallItem]
    @Binding var selection: Set<CallItem.ID>
    @Binding var order: [CallOrder]
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        Table(rows, selection: $selection, sortOrder: $order, columnCustomization: $settings.callColumns) {
            TableColumn("Contact", sortUsing: CallOrder(field: .name)) { c in
                HStack(spacing: 6) {
                    Text(c.name).fontWeight(.medium)
                    if c.category == .spam { Badge("Spam", .warning) }
                }
            }
            .width(min: 110, ideal: 140).customizationID("name").disabledCustomizationBehavior(.visibility)
            TableColumn("Phone number", sortUsing: CallOrder(field: .number)) { Text($0.number).monospacedDigit() }
                .width(min: 100, ideal: 125).customizationID("number")
            TableColumn("Type", sortUsing: CallOrder(field: .type)) { Text($0.type) }
                .width(min: 70, ideal: 102).customizationID("type")
            TableColumn("Direction", sortUsing: CallOrder(field: .direction)) { c in
                Label(c.direction, systemImage: c.direction == "Outgoing" ? "arrow.up.right" : "arrow.down.left")
            }
            .width(min: 70, ideal: 84).customizationID("direction")
            TableColumn("When", sortUsing: CallOrder(field: .when)) { Text(Format.moment($0.startedAt)) }
                .width(min: 110, ideal: 166).customizationID("when")
            TableColumn("Length", sortUsing: CallOrder(field: .length)) { Text(Format.length($0.duration)).monospacedDigit() }
                .width(min: 55, ideal: 86).customizationID("length")
            TableColumn("Result", sortUsing: CallOrder(field: .result)) { c in
                Text(c.result).foregroundStyle(c.isMissed ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
            }
            .width(min: 60, ideal: 70).customizationID("result")
            TableColumn("Category", sortUsing: CallOrder(field: .label)) { c in
                if let l = c.label { HStack(spacing: 5) { LabelDot(label: l); Text(l.name) } }
            }
            .width(min: 60, ideal: 84).customizationID("label")
            TableColumn("Sender", sortUsing: CallOrder(field: .sender)) { Text($0.category.rawValue.capitalized) }
                .width(min: 60, ideal: 90).customizationID("sender").defaultVisibility(.hidden)
            TableColumnForEach(settings.callFieldColumns, id: \.self) { f in
                TableColumn(CallField.title(of: f), sortUsing: CallOrder(field: .apple(f))) { (c: CallItem) in Text(CallField.text(c.fields[f], of: f)) }
                    .width(min: 60, ideal: 120).customizationID("apple." + f)
            }
        }
        .contextMenu(forSelectionType: CallItem.ID.self) { ids in CallMenu(calls: rows.filter { ids.contains($0.id) }) } primaryAction: { ids in
            if let c = rows.first(where: { ids.contains($0.id) }), let id = model.conversation(with: c.address) { model.show(conversation: id) }
        }
    }
}

private struct CallMenu: View {
    let calls: [CallItem]
    @Environment(AppModel.self) private var model

    var body: some View {
        let addresses = Set(calls.map(\.address).filter { !$0.isEmpty }).sorted()
        if !addresses.isEmpty {
            if addresses.count == 1, let id = model.conversation(with: addresses[0]) {
                Button("Show Conversation") { model.show(conversation: id) }
            }
            Button(addresses.count == 1 ? "Copy Number" : "Copy Numbers") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(addresses.joined(separator: "\n"), forType: .string)
            }
            Divider()
            SpamButtons(senders: addresses, categories: Set(calls.map(\.category)), hasMark: calls.contains { $0.mark != nil })
            LabelMenu(senders: addresses, current: calls.map { $0.isLabelChosen ? $0.label?.id : nil })
        }
    }
}

/// Used wherever a sender can be marked. The mark covers texts and calls.
struct SpamButtons: View {
    let senders: [String], categories: Set<SenderCategory>, hasMark: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        if categories != [.spam] { Button("Mark as Spam") { Task { await model.mark(senders, spam: true) } } }
        if categories.contains(.spam) || categories.contains(.unknown) { Button("Not Spam") { Task { await model.mark(senders, spam: false) } } }
        if hasMark { Button("Clear My Choice") { Task { await model.mark(senders, spam: nil) } } }
    }
}

private struct CallToolbar: ToolbarContent {
    @Environment(AppModel.self) private var model

    var body: some ToolbarContent {
        @Bindable var model = model
        ToolbarItemGroup {
            ScopePicker(scope: $model.callScope, count: { s in model.library.calls.count { s.includes($0.category) && model.callLabelFilter.includes($0.label) } })
            LabelPicker(filter: $model.callLabelFilter)
            ColumnMenu()
        }
    }
}

struct ScopePicker: View {
    @Binding var scope: AppModel.Scope
    let count: (AppModel.Scope) -> Int

    var body: some View {
        Picker("Senders", selection: $scope) {
            ForEach(AppModel.Scope.allCases) { Text("\($0.rawValue) (\(count($0).formatted()))").tag($0) }
        }
        .pickerStyle(.menu).accessibilityLabel("Senders").help("Unknown: not in Contacts, and you never wrote to or called them")
    }
}

/// Built-in columns, then every field that at least one call has, with how many calls have it.
private struct ColumnMenu: View {
    @Environment(AppModel.self) private var model
    @State private var isOpen = false
    private static let builtIn = [("number", "Phone number"), ("type", "Type"), ("direction", "Direction"), ("when", "When"), ("length", "Length"), ("result", "Result"), ("label", "Category"), ("sender", "Sender")]

    var body: some View {
        Button("Columns", systemImage: "slider.horizontal.3") { isOpen = true }.help("Choose columns")
            .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                @Bindable var settings = model.settings
                let fields = model.library.callFields.filter(\.isUseful), all = model.library.calls.count
                Form {
                    Section("Columns") { ForEach(Self.builtIn, id: \.0) { id, name in Toggle(name, isOn: $settings.callColumns[isShown: id]) } }
                    Section {
                        ForEach(fields) { f in
                            Toggle(isOn: $settings.callFieldColumns[contains: f.name]) {
                                Text(f.title)
                                Text("\(f.name), in \(f.count.formatted()) of \(all.formatted()) calls")
                            }
                        }
                        if fields.isEmpty { Text("No calls yet.").foregroundStyle(.secondary) }
                    } header: { Text("More from Apple's call history") } footer: {
                        Text("These are all the fields found in your calls. Apple does not document them, so some meanings are unknown.").foregroundStyle(.secondary)
                    }
                    Button("Reset Columns") {
                        settings.callColumns = .init()
                        settings.callFieldColumns = []
                    }
                }
                .formStyle(.grouped).frame(width: 360, height: 480)
            }
    }
}

private extension TableColumnCustomization<CallItem> {
    subscript(isShown id: String) -> Bool {
        get { self[visibility: id] == .automatic ? id != "sender" : self[visibility: id] == .visible }
        set { self[visibility: id] = newValue ? .visible : .hidden }
    }
}

private extension [String] {
    subscript(contains value: String) -> Bool {
        get { contains(value) }
        set { if newValue { if !contains(value) { append(value) } } else { removeAll { $0 == value } } }
    }
}
