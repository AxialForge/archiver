import ArchiverKit
import SwiftUI

/// Answers one question first: is everything safe? Then the archives, then what is new.
struct HomeView: View {
    @Environment(ShellModel.self) private var model
    /// Separate apps that still look after an archive this one has taken over.
    @State private var running: [ArchiveKind] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Header()
                if !model.ready.isEmpty { ProtectionTiles() }
                if model.updates.found != nil || !running.isEmpty { Notices(running: running) }
                ArchiveList()
                if model.ready.contains(where: { $0.kind == .messages || $0.kind == .voicemail }) { InsightsRow() }
                if !model.latest.isEmpty { Lately() }
            }
            .padding(28).frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity)
        }
        .navigationTitle("Archiver").navigationSubtitle("")
        .task {
            while !Task.isCancelled {
                running = model.ready.map(\.kind).filter { ArchivePlace($0).isOldAppRunning }
                try? await Task.sleep(for: .seconds(5))
            }
        }
        // New things from a check show up without leaving the screen.
        .onChange(of: model.isChecking) { if !model.isChecking { Task { await model.loadLatest() } } }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { Task { await model.checkAll() } } label: {
                    if model.isChecking { ProgressView().controlSize(.small) } else { Label("Check Everything", systemImage: "arrow.clockwise") }
                }
                .disabled(model.isChecking || model.ready.isEmpty).help("Check every archive now")
                Button("Lock", systemImage: "lock") { model.lock.lockNow() }.disabled(!model.hasArchives).help("Lock all archives")
                Button("Settings", systemImage: "gearshape") { model.show(.settings) }.help("Theme, lock, recovery key and updates")
            }
        }
    }
}

private struct Header: View {
    @Environment(ShellModel.self) private var model

    var body: some View {
        let isNew = model.ready.isEmpty && !model.needsAttention
        HStack(spacing: 14) {
            Image(systemName: isNew ? "archivebox.fill" : model.isProtected ? "checkmark.shield.fill" : "exclamationmark.shield.fill").font(.system(size: 38))
                .foregroundStyle(isNew ? .secondary : model.isProtected ? Color.green : .orange).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(isNew ? "Choose what to archive" : model.isProtected ? "Everything is safe" : "Not everything is safe yet").font(.title.bold()).accessibilityAddTraits(.isHeader)
                Text(isNew ? "Everything is encrypted and stays on this Mac." : model.isProtected ? "Archived, backed up, and you can get back in." : missing).foregroundStyle(.secondary)
            }
            Spacer()
            if isNew { Button("Restore from a Backup…") { model.isRestoring = true } }
        }
    }

    private var missing: String {
        var parts: [String] = []
        if model.checkProtection == .warning { parts.append("a check needs attention") }
        if model.backupProtection == .warning { parts.append(model.places.places.isEmpty ? "there is no backup" : model.isOnlyOnThisMac ? "the only backup is on this Mac" : "not every archive has a good backup") }
        if model.keyProtection == .warning { parts.append(model.keys.savedAt == nil ? "your recovery key is not saved" : "your recovery key needs a look") }
        let text = parts.formatted(.list(type: .and))
        return text.prefix(1).uppercased() + text.dropFirst() + "."
    }
}

// MARK: Archived, backed up, recoverable

private struct ProtectionTiles: View {
    @Environment(ShellModel.self) private var model

    var body: some View {
        Grid(horizontalSpacing: 12) {
            GridRow {
                ProtectionTile(title: "Archived", symbol: "archivebox", state: model.checkProtection,
                               value: model.isPaused ? "Checks are paused" : model.archivedThrough.map { "Up to \(Words.moment($0))" } ?? "First check pending", detail: checkDetail, help: "Check everything now") { Task { await model.checkAll() } }
                ProtectionTile(title: "Backed up", symbol: "externaldrive", state: model.backupProtection,
                               value: model.places.places.isEmpty ? "No backup yet" : model.backedUp == model.ready.count ? "All archives" : "\(model.backedUp) of \(model.ready.count) archives",
                               detail: model.isWorking ? "Backing up now…" : model.newestBackup.map { "\($0.place), \(Words.moment($0.date))" } ?? "Choose a place", help: "Open backups") { model.show(.backups) }
                ProtectionTile(title: "Recoverable", symbol: "key", state: model.keyProtection, value: keyWords.0, detail: keyWords.1, help: "Your recovery key") {
                    model.keySheet = model.keys.state == .needsKey ? .unlock : model.keys.savedAt == nil ? .show : .test
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var checkDetail: String {
        if model.isChecking { return "Checking now…" }
        if let bad = model.ready.first(where: { $0.checkTrouble != nil }) { return "\(bad.kind.title) could not be checked" }
        return "Checks run by themselves"
    }

    private var keyWords: (String, String) {
        let keys = model.keys
        switch keys.state {
        case .needsKey: return ("Key needed", "Type it in once")
        case .failed(let text): return ("Key file problem", text)
        case .empty: return ("No key yet", "")
        case .open:
            guard let saved = keys.savedAt else { return ("Key not saved", "Save it now") }
            if keys.isTestDue() { return ("Still have your key?", "Test it, it takes a minute") }
            return keys.testedAt.map { ("Key tested", $0.formatted(date: .abbreviated, time: .omitted)) } ?? ("Key saved", "On \(saved.formatted(date: .abbreviated, time: .omitted))")
        }
    }
}

private struct ProtectionTile: View {
    let title: String, symbol: String, state: ShellModel.Protection, value: String, detail: String, help: String, action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: symbol).foregroundStyle(.secondary)
                    Text(title).foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: state == .good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(state == .good ? .green : .orange)
                        .accessibilityLabel(state == .good ? "Good" : "Needs attention")
                }
                Text(value).font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.8)
                Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.quaternary.opacity(isHovering ? 0.8 : 0.5), in: .rect(cornerRadius: 12)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isHovering = $0 }.help(help).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}

// MARK: The archives

private struct ArchiveList: View {
    @Environment(ShellModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.ready.isEmpty { Text("Archives").font(.headline).accessibilityAddTraits(.isHeader) }
            VStack(spacing: 0) {
                ForEach(model.sections, id: \.kind) { s in
                    ArchiveRow(section: s)
                    if s.kind != model.sections.last?.kind { Divider().padding(.leading, 66) }
                }
            }
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
        }
    }
}

private struct ArchiveRow: View {
    let section: any ArchiveSection
    @Environment(ShellModel.self) private var model
    @State private var isHovering = false

    var body: some View {
        let kind = section.kind
        Button { model.show(.archive(kind)) } label: {
            HStack(spacing: 14) {
                Image(systemName: kind.symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(.white)
                    .frame(width: 38, height: 38).background(kind.tint.gradient, in: .rect(cornerRadius: 9)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(kind.title).font(.title3.weight(.semibold))
                    Text(detail).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 12)
                status
                Image(systemName: "chevron.right").foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .padding(.horizontal, 14).padding(.vertical, 11).background(isHovering ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(.clear)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isHovering = $0 }.accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }

    private var detail: String {
        switch section.state {
        case .ready: section.facts.map { "\($0.value) \($0.label)" }.joined(separator: ", ")
        case .setup(let found): found ? "\(section.kind.oldName) already has an archive on this Mac" : section.kind.summary
        case .starting: "Opening…"
        case .needsKey: "Needs its recovery key"
        case .failed(let text): text
        }
    }

    @ViewBuilder private var status: some View {
        switch section.state {
        case .setup(let found): Text(found ? "Continue It" : "Set Up").fontWeight(.medium).foregroundStyle(.tint)
        case .starting: ProgressView().controlSize(.small)
        case .needsKey, .failed: Label("Needs attention", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .ready:
            if section.isChecking { Text("Checking…").foregroundStyle(.secondary) }
            else if section.checkTrouble != nil { Label("Check failed", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            else if model.backupProtection(section) == .good { Label("Backed up", systemImage: "checkmark.shield").foregroundStyle(.green) }
            else { Label(model.backupTrouble(section) ?? "", systemImage: "exclamationmark.shield").foregroundStyle(.orange) }
        }
    }
}

private struct InsightsRow: View {
    @Environment(ShellModel.self) private var model
    @State private var isHovering = false

    var body: some View {
        Button { model.show(.insights) } label: {
            HStack(spacing: 14) {
                Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 17, weight: .medium)).foregroundStyle(.white)
                    .frame(width: 38, height: 38).background(Color.indigo.gradient, in: .rect(cornerRadius: 9)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Insights").font(.title3.weight(.semibold))
                    Text("People and trends across your archives").foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .padding(.horizontal, 14).padding(.vertical, 11).background(.quaternary.opacity(isHovering ? 0.8 : 0.5), in: .rect(cornerRadius: 12)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isHovering = $0 }.accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}

// MARK: Lately

private struct Lately: View {
    @Environment(ShellModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Lately").font(.headline).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(model.latest) { item in
                    Button { model.show(.archive(item.kind)) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.symbol).foregroundStyle(item.kind.tint).frame(width: 24).accessibilityLabel(item.kind.title)
                            Text(item.text).fontWeight(.medium).lineLimit(1).layoutPriority(1)
                            Text(item.detail.replacingOccurrences(of: "\n", with: " ")).foregroundStyle(.secondary).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(Words.moment(item.date)).foregroundStyle(.tertiary).monospacedDigit().lineLimit(1).fixedSize()
                        }
                        .padding(.horizontal, 14).padding(.vertical, 9).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    if item.id != model.latest.last?.id { Divider().padding(.leading, 50) }
                }
            }
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
        }
    }
}

private struct Notices: View {
    let running: [ArchiveKind]
    @Environment(ShellModel.self) private var model

    var body: some View {
        VStack(spacing: 8) {
            if let new = model.updates.found {
                Notice(symbol: "arrow.down.circle", title: "Version \(new.version) is available", detail: "You have \(AppVersion.current). The page says what changed.") {
                    Link("See What's New", destination: new.page).buttonStyle(.bordered)
                }
            }
            ForEach(running) { kind in
                Notice(symbol: "exclamationmark.2", title: "\(kind.oldName) is still running", detail: "Archiver looks after this archive now. Turn off Start at login in \(kind.oldName), then quit it.") { EmptyView() }
            }
        }
    }
}

private struct Notice<Action: View>: View {
    let symbol: String, title: String, detail: String
    @ViewBuilder let action: Action

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.orange).frame(width: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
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
