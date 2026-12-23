import ArchiverKit
import Charts
import SwiftUI

/// Simple on purpose: is it safe, find something, and how each applet is doing.
struct HomeView: View {
    @Environment(ShellModel.self) private var model
    /// Separate apps that still look after an archive this one has taken over.
    @State private var running: [ArchiveKind] = []

    var body: some View {
        VStack(spacing: 0) {
            // The field stays where it is while the page below it turns into the results. A new one would lose what is being typed.
            VStack(alignment: .leading, spacing: 20) {
                if !model.isInSearch { Header() }
                if !model.ready.isEmpty { SearchField() }
            }
            .padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 14).frame(maxWidth: 960, alignment: .leading).frame(maxWidth: .infinity)
            if model.isInSearch { SearchResults() } else { overview }
        }
        .navigationTitle(model.isInSearch ? "Search" : "Archiver").navigationSubtitle("")
        .task {
            while !Task.isCancelled {
                running = model.ready.map(\.kind).filter { ArchivePlace($0).isOldAppRunning }
                try? await Task.sleep(for: .seconds(5))
            }
        }
        // New things from a check show up without leaving the screen.
        .onChange(of: model.isChecking) { if !model.isChecking { Task { await model.loadSummaries(isNew: true) } } }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { Task { await model.checkAll() } } label: { if model.isChecking { ProgressView().controlSize(.small) } else { Label("Check Everything", systemImage: "arrow.clockwise") } }
                    .disabled(model.isChecking || model.ready.isEmpty).help("Look for new things now")
                if model.security != .none { Button("Lock", systemImage: "lock") { model.lock.lockNow() }.disabled(!model.hasArchives).help("Lock Archiver") }
                Button("Settings", systemImage: "gearshape") { model.show(.settings) }.help("Settings")
            }
        }
    }

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if !model.ready.isEmpty {
                    if let new = model.updates.found {
                        Notice(symbol: "arrow.down.circle", title: "Version \(new.version) is available", detail: "You have \(AppVersion.current). The page says what changed.") { Link("See What's New", destination: new.page).buttonStyle(.bordered) }
                    }
                    ForEach(running) { kind in
                        Notice(symbol: "exclamationmark.2", title: "\(kind.oldName) is still running", detail: "Archiver looks after this archive now. Turn off Start at login in \(kind.oldName), then quit it.") { EmptyView() }
                    }
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 14) { ForEach(model.sections, id: \.kind) { s in
                    AppletCard(section: s)
                    if let c = s as? any CallsApplet, s.state == .ready { CallsCard(applet: c) }
                } }
                if model.hasInsights { InsightsCard() }
                if !model.ready.isEmpty { FlowStrip() }
            }
            .padding(.horizontal, 28).padding(.top, 8).padding(.bottom, 28).frame(maxWidth: 960, alignment: .leading).frame(maxWidth: .infinity)
        }
    }
}

/// One line that says it all, and one button for the one thing to do.
private struct Header: View {
    @Environment(ShellModel.self) private var model

    var body: some View {
        let isNew = model.ready.isEmpty && !model.needsAttention, next = isNew ? nil : model.nextStep
        HStack(spacing: 14) {
            Image(systemName: isNew ? "archivebox.fill" : next == nil ? "checkmark.shield.fill" : "exclamationmark.shield.fill").font(.system(size: 34))
                .foregroundStyle(isNew ? .secondary : next == nil ? Color.green : .orange).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(isNew ? "Choose what to keep" : next?.title ?? (model.isReadableInCloud ? "Everything is kept and backed up" : "Everything is safe")).font(.title.bold()).accessibilityAddTraits(.isHeader)
                Text(isNew ? "Switch on an applet to begin." : next?.detail ?? (model.isReadableInCloud ? "Your cloud backup is not encrypted, as you chose." : "Kept, backed up, and up to date.")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if isNew { Button("Restore from a Backup…") { model.isRestoring = true } }
            else if let next {
                if let keep = next.keep { Button("Keep It This Way", action: keep).controlSize(.large) }
                Button(next.button, action: next.action).controlSize(.large)
            }
        }
    }
}

struct SearchField: View {
    @Environment(ShellModel.self) private var model
    @FocusState private var isFocused: Bool

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search everything", text: $model.query).textFieldStyle(.plain).font(.system(size: 16)).focused($isFocused)
            if model.isSearching { ProgressView().controlSize(.small) }
            if !model.query.isEmpty { Button("Clear", systemImage: "xmark.circle.fill") { model.clearSearch(); isFocused = true }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 14).frame(height: 44).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(isFocused ? Color.accentColor.opacity(0.6) : .clear, lineWidth: 2) }
        .onExitCommand { model.clearSearch() }
        .task { if model.wantsSearch { isFocused = true; model.wantsSearch = false } }
        .onChange(of: model.wantsSearch) { if model.wantsSearch { isFocused = true; model.wantsSearch = false } }
    }
}

private struct CallsCard: View {
    let applet: any CallsApplet
    @Environment(ShellModel.self) private var model
    var body: some View {
        CardFrame(symbol: CallsLook.symbol, tint: CallsLook.tint, title: CallsLook.title) { model.show(.calls) } status: {
            if let n = model.calls.activity?.week, n > 0 { Text("+\(n.formatted()) this week").font(.callout).foregroundStyle(.secondary) }
        } content: { ReadyContent(facts: applet.callFacts, activity: model.calls.activity, latest: model.calls.latest, tint: CallsLook.tint) }
    }
}

private struct CardFrame<Status: View, Content: View>: View {
    let symbol: String, tint: Color, title: String, open: () -> Void
    @ViewBuilder let status: Status
    @ViewBuilder let content: Content
    @State private var isHovering = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    AppletIcon(symbol: symbol, tint: tint, size: 36)
                    Text(title).font(.title3.bold())
                    Spacer()
                    status
                }
                content.frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
            }
            .padding(16).background(.quaternary.opacity(isHovering ? 0.8 : 0.5), in: .rect(cornerRadius: 14)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isHovering = $0 }.accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}

/// How much, how it has been going, and the newest one.
private struct ReadyContent: View {
    let facts: [SectionFact], activity: Activity?, latest: LatestItem?, tint: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: 16) {
                if let first = facts.first {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(first.value).font(.system(size: 30, weight: .bold)).monospacedDigit()
                        Text(([first.label] + facts.dropFirst().filter { $0.value != "0" }.map { "\($0.value) \($0.label)" }).joined(separator: ", ")).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if let a = activity, !a.isEmpty { Sparkline(activity: a, color: tint).frame(width: 110, height: 34) }
            }
            if let l = latest {
                HStack(spacing: 6) { Text(l.text).fontWeight(.medium); Text(l.detail.replacingOccurrences(of: "\n", with: " ")).foregroundStyle(.secondary) }.font(.callout).lineLimit(1)
            }
        }
    }
}

private struct AppletCard: View {
    let section: any ArchiveSection
    @Environment(ShellModel.self) private var model

    var body: some View {
        let kind = section.kind
        CardFrame(symbol: kind.symbol, tint: kind.tint, title: kind.title) { model.show(.archive(kind)) } status: { status } content: { content }
    }

    @ViewBuilder private var status: some View {
        switch section.state {
        case .ready:
            if section.isChecking { ProgressView().controlSize(.small) }
            else if section.checkTrouble != nil { Label("Needs attention", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout) }
            else if let n = model.activity[section.kind]?.week, n > 0 { Text("+\(n.formatted()) this week").font(.callout).foregroundStyle(.secondary) }
        case .setup(let found): Text(found ? "Continue" : "Turn On").fontWeight(.medium).foregroundStyle(.tint)
        case .starting: ProgressView().controlSize(.small)
        case .needsKey, .failed: Label("Needs attention", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
        }
    }

    @ViewBuilder private var content: some View {
        switch section.state {
        case .ready: ReadyContent(facts: section.facts, activity: model.activity[section.kind], latest: model.latest[section.kind], tint: section.kind.tint)
        case .setup(let found): Text(found ? "\(section.kind.oldName) already has an archive on this Mac." : section.kind.keeps.joined(separator: "\n")).font(.callout).foregroundStyle(.secondary)
        case .starting: EmptyView()
        case .needsKey: Text("Needs its recovery key.").foregroundStyle(.secondary)
        case .failed(let text): Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(4)
        }
    }
}

/// Twelve months at a glance. The numbers are in Insights.
private struct Sparkline: View {
    let activity: Activity, color: Color
    var body: some View {
        Chart(Array(activity.months.enumerated()), id: \.offset) { n, v in
            BarMark(x: .value("Month", n), y: .value("Count", v), width: .fixed(6)).foregroundStyle(color.opacity(n == 11 ? 1 : 0.5)).cornerRadius(1.5)
        }
        .chartXAxis(.hidden).chartYAxis(.hidden).chartXScale(domain: -0.5...11.5)
        .accessibilityElement().accessibilityLabel("The last twelve months").accessibilityValue(activity.months.map(String.init).joined(separator: ", "))
    }
}

private struct InsightsCard: View {
    @Environment(ShellModel.self) private var model
    @State private var isHovering = false

    var body: some View {
        Button { model.show(.insights) } label: {
            HStack(spacing: 24) {
                HStack(spacing: 12) {
                    Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 16, weight: .medium)).foregroundStyle(.white).frame(width: 36, height: 36).background(Color.indigo.gradient, in: .rect(cornerRadius: 9)).accessibilityHidden(true)
                    Text("Insights").font(.title3.bold())
                }
                Spacer(minLength: 0)
                ForEach(model.insights.highlights) { h in
                    VStack(alignment: .leading, spacing: 0) { Text(h.value).font(.headline).lineLimit(1); Text(h.label).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                }
                if model.insights.highlights.isEmpty { Text("People and trends across your applets").foregroundStyle(.secondary) }
                Image(systemName: "chevron.right").foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .padding(16).background(.quaternary.opacity(isHovering ? 0.8 : 0.5), in: .rect(cornerRadius: 14)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isHovering = $0 }.accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}

/// How it works and how it is doing, in one picture: read, backed up, locked.
private struct FlowStrip: View {
    @Environment(ShellModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            step("arrow.down.circle", "Reads your apps", model.isPaused ? "Paused" : model.archivedThrough.map { "Up to \(Words.moment($0))" } ?? "First check running", model.checkProtection) { Task { await model.checkAll() } }
            arrow
            step("externaldrive", "Backs up", model.isWorking ? "Backing up now" : model.newestBackup.map { "\($0.place), \(Words.moment($0.date))" } ?? "No backup yet", model.backupProtection) { model.show(.backups) }
            arrow
            step(model.security.symbol, "Security", model.security.title, model.keyProtection) { model.show(.settings) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var arrow: some View { Image(systemName: "arrow.right").foregroundStyle(.tertiary).accessibilityHidden(true) }
    private func step(_ symbol: String, _ title: String, _ detail: String, _ state: ShellModel.Protection, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.title3).foregroundStyle(.secondary).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) { Text(title).fontWeight(.medium); Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                Spacer(minLength: 0)
                if state == .warning { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("Needs attention") }
            }
            .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary.opacity(0.3), in: .rect(cornerRadius: 12)).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}

private struct Notice<Action: View>: View {
    let symbol: String, title: String, detail: String
    @ViewBuilder let action: Action

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.orange).frame(width: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) { Text(title).fontWeight(.medium); Text(detail).font(.callout).foregroundStyle(.secondary) }
            Spacer()
            action
        }
        .padding(12).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
    }
}

enum Words {
    static func moment(_ d: Date) -> String {
        if Calendar.current.isDateInToday(d) { return d.formatted(date: .omitted, time: .shortened) }
        if Calendar.current.isDateInYesterday(d) { return "yesterday" }
        return d.formatted(date: .abbreviated, time: .omitted)
    }
}
