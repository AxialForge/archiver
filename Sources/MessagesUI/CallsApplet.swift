import ArchiverKit
import MessagesCore
import SwiftUI

extension AppModel: CallsApplet {
    var callFacts: [SectionFact] { status.map { [.init($0.calls, "call", "calls")] } ?? [] }

    /// The list, also while no screen of this applet is open.
    private func readCalls() async -> [CallItem] {
        guard phase == .ready, !lock.isLocked else { return [] }
        if !library.calls.isEmpty { return library.calls }
        await needNames()
        let list = (try? await reader?.library(sort: .recent, names: names).calls) ?? []
        return lock.isLocked ? [] : list
    }

    func callActivity() async -> Activity? {
        guard phase == .ready, let times = try? await reader?.callTimes(since: Activity.since()) else { return nil }
        return Activity(times)
    }
    func latestCall() async -> LatestItem? {
        await readCalls().first { $0.category != .spam }.map { LatestItem(id: "call \($0.id)", kind: .messages, symbol: $0.symbol, text: $0.name, detail: $0.summary, date: Date(ms: $0.startedAt)) }
    }
    func findCalls(_ text: String, limit: Int) async -> [FoundItem] {
        await readCalls().filter { $0.category != .spam && $0.matches(text) }.prefix(limit).map {
            FoundItem(.messages, "call \($0.id)", symbol: $0.symbol, title: $0.name, detail: $0.summary, date: Date(ms: $0.startedAt), kind: .call, ref: $0.id)
        }
    }
    func revealCall(_ ref: Int64) {
        (callPage, callScope, callLabelFilter, revealedCall) = (.list(.all), .all, .all, ref)
        if library.calls.first(where: { $0.id == ref })?.category == .spam { callScope = .spam }
    }
    var callScreens: AnyView { AnyView(CallsRootView().environment(self)) }
}

extension CallItem {
    var symbol: String { isMissed ? "phone.arrow.down.left" : direction == "Outgoing" ? "phone.arrow.up.right" : "phone" }
    /// "Outgoing FaceTime video, 12 min"
    var summary: String { "\(isMissed ? "Missed" : direction) \(type == "Phone" ? "call" : type)" + (duration > 0 ? ", \(Format.length(duration))" : "") + (number.isEmpty || number == name ? "" : ", \(number)") }

    /// A name, a number in any spelling, or a place.
    func matches(_ text: String) -> Bool {
        let digits = text.filter(\.isNumber)
        return name.localizedStandardContains(text) || address.localizedStandardContains(text) || fields["ZLOCATION"]?.localizedStandardContains(text) == true
            || digits.count >= 3 && !text.contains(where: \.isLetter) && address.filter(\.isNumber).contains(digits)
    }
}

enum CallPage: Hashable { case overview, list(CallsView.Kind), settings }

/// Same layout as the other applets: overview, lists, settings.
private struct CallsRootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        if model.phase != .ready || model.lock.isLocked {
            ContentUnavailableView { Label("Calls come with Messages", systemImage: CallsLook.symbol) } description: { Text("Open Messages first.") } actions: { Button("Open Messages") { AppRoutes.openMessages() } }
        } else {
            NavigationSplitView {
                List(selection: Binding(get: { Optional(model.callPage) }, set: { if let p = $0 { model.callPage = p } })) {
                    Label("Overview", systemImage: "house").tag(CallPage.overview)
                    Section("Calls") {
                        ForEach(CallsView.Kind.allCases) { k in Label(k.title, systemImage: k.symbol).badge(model.library.calls.count { $0.category != .spam && k.includes($0) }).tag(CallPage.list(k)) }
                    }
                    Section("Archive") { Label("Settings", systemImage: "gearshape").tag(CallPage.settings) }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { CheckStatusView() }
                .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 280)
            } detail: {
                switch model.callPage {
                case .overview: CallsOverview()
                case .list(let k): CallsView(kind: k)
                case .settings: CallsSettings()
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { Task { await model.check() } } label: { if model.isChecking { ProgressView().controlSize(.small) } else { Label("Check Now", systemImage: "arrow.clockwise") } }
                        .disabled(model.isChecking).help("Check for new calls and messages now")
                }
            }
            .alert("That did not work", isPresented: $model.actionProblem.isPresent) {} message: { Text(model.actionProblem ?? "") }
            .sheet(item: $model.labelEdit) { LabelEditor(edit: $0) }
        }
    }
}

private struct CallsOverview: View {
    @Environment(AppModel.self) private var model
    private struct Person: Identifiable { let id: String, name: String, count: Int, seconds: Double, last: CallItem }

    var body: some View {
        let calls = model.library.calls.filter { $0.category != .spam }, month = Int64((Date().timeIntervalSince1970 - 30 * 86_400) * 1000), year = Int64((Date().timeIntervalSince1970 - 365 * 86_400) * 1000)
        let spam = model.library.calls.count - calls.count
        let recent = calls.filter { $0.startedAt > month }, people = most(calls.filter { $0.startedAt > year })
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(model.status?.archivedThrough.map { "Archived through \(Format.moment($0))" } ?? "Not archived yet").font(.title2.bold())
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    Tile(value: calls.count.formatted(), label: spam > 0 ? "calls kept, and \(spam.formatted()) spam" : "calls kept", symbol: "phone") { model.callPage = .list(.all) }
                    Tile(value: recent.count(where: \.isMissed).formatted(), label: "missed in 30 days", symbol: "phone.arrow.down.left") { model.callPage = .list(.missed) }
                    Tile(value: Format.length(recent.reduce(0) { $0 + $1.duration }), label: "on calls in 30 days", symbol: "clock")
                    Tile(value: calls.count { CallsView.Kind.facetime.includes($0) }.formatted(), label: "FaceTime calls", symbol: "video") { model.callPage = .list(.facetime) }
                }
                if !people.isEmpty {
                    part("Most time on calls this year") {
                        ForEach(people) { p in row(p.last, p.name, "\(Format.count(p.count, "call", "calls")), \(Format.length(p.seconds))", last: p.id == people.last?.id) }
                    }
                }
                if !calls.isEmpty {
                    part("Recent calls") { ForEach(calls.prefix(6)) { c in row(c, c.name, c.summary, last: c.id == calls.prefix(6).last?.id) } }
                } else { Text("The log grows with every check. macOS itself only keeps recent calls.").foregroundStyle(.secondary) }
            }
            .padding(24).frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity)
        }
        .navigationTitle("Calls").navigationSubtitle("")
    }

    private func most(_ calls: [CallItem]) -> [Person] {
        Dictionary(grouping: calls.filter { !$0.address.isEmpty }) { model.names.card(for: $0.address) ?? Archive.senderKey($0.address) }
            .map { Person(id: $0.key, name: $0.value[0].name, count: $0.value.count, seconds: $0.value.reduce(0) { $0 + $1.duration }, last: $0.value.max { $0.startedAt < $1.startedAt }!) }
            .filter { $0.seconds > 0 }.sorted { ($0.seconds, $1.id) > ($1.seconds, $0.id) }.prefix(5).map { $0 }
    }
    private func part(_ title: String, @ViewBuilder _ rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { rows() }.background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
        }
    }
    private func row(_ call: CallItem, _ name: String, _ detail: String, last: Bool) -> some View {
        VStack(spacing: 0) {
            Button { model.revealCall(call.id) } label: {
                HStack(spacing: 12) {
                    Image(systemName: call.symbol).foregroundStyle(call.isMissed ? AnyShapeStyle(.red) : AnyShapeStyle(CallsLook.tint)).frame(width: 24).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) { Text(name).fontWeight(.semibold); Text(detail).font(.callout).foregroundStyle(.secondary) }
                    Spacer()
                    Text(Format.brief(call.startedAt)).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12).padding(.vertical, 8).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
            if !last { Divider().padding(.leading, 48) }
        }
    }
}

private struct CallsSettings: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Form {
            Section("Archiving") {
                LabeledContent { Button("Open Messages Settings") { model.section = .settings; AppRoutes.openMessages() } } label: {
                    Text("Checked and backed up with Messages")
                    Text("Calls and messages are in one archive, so they share its schedule, reminder and backup.")
                }
            }
            Section("List") {
                LabeledContent { Button("Reset Columns") { model.settings.callColumns = .init(); model.settings.callFieldColumns = [] } } label: {
                    Text("Columns")
                    Text("Choose them with the slider button above the list.")
                }
            }
        }
        .formStyle(.grouped).frame(maxWidth: 760).frame(maxWidth: .infinity)
        .navigationTitle("Settings").navigationSubtitle("")
    }
}
