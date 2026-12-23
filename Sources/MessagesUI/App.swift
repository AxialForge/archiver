import ArchiverKit
import MessagesCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            switch model.phase {
            case .starting: ProgressView()
            case .setup: SetupView()
            case .recovery(let key): RecoveryKeyView(key: key)
            case .needsKey: EnterKeyView()
            case .failed(let text): FailedView(text: text) { await model.retry() }
            // The content is taken away, not covered.
            case .ready: if !model.lock.isLocked { MainView() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Also reachable from setup, on a new Mac.
        .sheet(item: Bindable(model).restore) { RestoreView(restore: $0) }
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView().navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 280)
        } detail: {
            switch model.section {
            case .home: HomeView()
            case .conversations: ConversationsView()
            case .media: GalleryView()
            case .large: LargeFilesView()
            case .merge: MergeView()
            case .settings: SettingsView()
            }
        }
        .toolbar {
            // On every screen, so the window's top keeps one height.
            ToolbarItemGroup(placement: .primaryAction) {
                Button { Task { await model.check() } } label: {
                    if model.isChecking { ProgressView().controlSize(.small) } else { Label("Check Now", systemImage: "arrow.clockwise") }
                }
                .disabled(model.isChecking).help(model.isChecking ? "Checking for new messages" : "Check for new messages now")
            }
        }
        .sheet(item: $model.mergeRequest.loaded) { MergeConfirm(items: $0.value) }
        .alert("That did not work", isPresented: $model.actionProblem.isPresent) {} message: { Text(model.actionProblem ?? "") }
        .sheet(item: $model.labelEdit) { LabelEditor(edit: $0) }
        .sheet(item: $model.renaming) { RenameService(item: $0) }
        .sheet(item: $model.export) { ExportView(export: $0) }
        .alert("The file could not be opened", isPresented: $model.openProblem.isPresent) {} message: { Text(model.openProblem ?? "") }
    }
}

/// Something loaded for a sheet or popover. Passing it as the `item` hands the content
/// its value. With `isPresented` the content can be built from the old, empty one.
struct Loaded<Value>: Identifiable {
    let id = UUID()
    let value: Value
}

struct MergeItems: Identifiable {
    let value: [ConversationItem]
    var id: [Int64] { value.map(\.id) }
}

extension [ConversationItem]? {
    var loaded: MergeItems? {
        get { map(MergeItems.init) }
        set { self = newValue?.value }
    }
}

extension Optional {
    var isPresent: Bool {
        get { self != nil }
        set { if !newValue { self = nil } }
    }
}

struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.sidebar) {
            ForEach(AppModel.Section.allCases) { s in
                Label(s.rawValue, systemImage: s.symbol).fontWeight(.regular).badge(s == .merge ? model.library.suggestions.count : 0).tag(AppModel.SidebarItem.section(s))
            }
            ServiceSidebarSection()
            LabelSidebarSection()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { CheckStatusView() }
    }
}

struct CheckStatusView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Divider().padding(.bottom, 6)
            Text("Archived through").fontWeight(.semibold)
            Text(model.status?.archivedThrough.map(Format.moment) ?? "Never checked")
            NextCheckText(prefix: "Next check ").foregroundStyle(.secondary)
            if model.checkProblem != nil { Text("The last check failed. See Overview.").foregroundStyle(Palette.warningText) }
            else if let waiting = model.waitingFiles { Text(waiting).foregroundStyle(Palette.warningText) }
        }
        .font(.callout).padding(.horizontal, 16).padding(.bottom, 14).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "in 12 min", kept current.
struct NextCheckText: View {
    let prefix: String
    @Environment(AppModel.self) private var model

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let text = model.nextCheckText(now: context.date)
            Text(prefix.isEmpty ? text.prefix(1).uppercased() + text.dropFirst() : prefix + text)
        }
    }
}
