import ContactsCore
import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView().navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 280)
        } detail: {
            switch model.section {
            case .home: HomeView()
            case .contacts, .deleted: PeopleView()
            case .recent: RecentView()
            case .backup: BackupView()
            case .settings: SettingsView()
            }
        }
        .toolbar {
            // On every screen, so the window's top keeps one height.
            ToolbarItemGroup(placement: .primaryAction) {
                Button { Task { await model.check() } } label: {
                    if model.isChecking { ProgressView().controlSize(.small) } else { Label("Check Now", systemImage: "arrow.clockwise") }
                }
                .disabled(model.isChecking).help(model.isChecking ? "Checking for changes" : "Check for changes in Contacts now")
            }
        }
        .sheet(item: $model.export) { ExportView(export: $0) }
        .alert("That did not work", isPresented: $model.actionProblem.isPresent) {} message: { Text(model.actionProblem ?? "") }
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
        List(selection: Binding { model.section } set: { if let s = $0 { model.section = s } }) {
            SidebarRow(section: .home).tag(AppModel.Section.home)
            Section("Contacts") {
                SidebarRow(section: .contacts, count: model.library.people.count - model.deletedCount).tag(AppModel.Section.contacts)
                SidebarRow(section: .deleted, count: model.deletedCount).tag(AppModel.Section.deleted)
                SidebarRow(section: .recent).tag(AppModel.Section.recent)
            }
            .collapsible(false)
            Section("Archive") {
                SidebarRow(section: .backup).tag(AppModel.Section.backup)
                SidebarRow(section: .settings).tag(AppModel.Section.settings)
            }
            .collapsible(false)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { CheckStatusView() }
    }
}

private struct SidebarRow: View {
    let section: AppModel.Section
    var count = 0
    var body: some View { Label(section.rawValue, systemImage: section.symbol).badge(count) }
}

/// Short lines only: long text here pushes the window's content out of view.
private struct CheckStatusView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Divider().padding(.bottom, 6)
            if model.isDemo { Text("Made-up contacts").foregroundStyle(Palette.warningText) }
            Text("Archived through").fontWeight(.semibold)
            Text(model.status?.lastGoodCheck.map(Format.moment) ?? "Never checked")
            NextCheckText(prefix: "Next check ").foregroundStyle(.secondary)
            if model.problem != nil { Text("The last check failed. See Overview.").foregroundStyle(Palette.warningText) }
            else if let n = model.status?.missing, n > 0 { Text(Format.count(n, "contact missing", "contacts missing")).foregroundStyle(Palette.warningText) }
        }
        .lineLimit(2).font(.callout).padding(.horizontal, 16).padding(.bottom, 14).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "in 12 min", kept current.
struct NextCheckText: View {
    let prefix: String
    @Environment(AppModel.self) private var model

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let text = model.nextCheckText(now: max(context.date, Date())) // a check may be newer than the last tick
            Text(prefix.isEmpty ? text.prefix(1).uppercased() + text.dropFirst() : prefix + text)
        }
    }
}
