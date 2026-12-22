import ArchiverKit
import SwiftUI

struct HomeView: View {
    @Environment(ShellModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Header()
                Notices()
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 400), spacing: 16)], spacing: 16) {
                    ForEach(model.sections, id: \.kind) { ArchiveCard(section: $0) }
                }
            }
            .padding(28).frame(maxWidth: 1040, alignment: .leading).frame(maxWidth: .infinity)
        }
        .navigationTitle("Archiver").navigationSubtitle("")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { Task { await model.checkAll() } } label: {
                    if model.isChecking { ProgressView().controlSize(.small) } else { Label("Check Everything", systemImage: "arrow.clockwise") }
                }
                .disabled(model.isChecking || model.ready.isEmpty).help("Check every archive now")
                Button("Lock", systemImage: "lock") { model.lock.lockNow() }.disabled(!model.hasArchives).help("Lock all archives")
                Button("Settings", systemImage: "gearshape") { model.show(.settings) }.help("Theme, lock, start at login and updates")
            }
        }
    }
}

private struct Header: View {
    @Environment(ShellModel.self) private var model

    var body: some View {
        let ready = model.ready, waiting = model.sections.count - ready.count
        HStack(spacing: 14) {
            Image(systemName: model.needsAttention ? "exclamationmark.triangle.fill" : ready.isEmpty ? "archivebox.fill" : "checkmark.seal.fill").font(.system(size: 36))
                .foregroundStyle(model.needsAttention ? .orange : ready.isEmpty ? .secondary : .green).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title.bold()).accessibilityAddTraits(.isHeader)
                Text(ready.isEmpty ? "Each one is encrypted, stays on this Mac, and has its own recovery key. Set up the ones you want."
                     : waiting == 0 ? "All four archives are set up. New things are added by themselves." : "\(ready.count) of \(model.sections.count) archives are set up.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var title: String {
        if model.ready.isEmpty, !model.needsAttention { return "Choose what to archive" }
        if model.isChecking { return "Checking now" }
        if model.needsAttention { return "Something needs your attention" }
        return model.isPaused ? "Automatic checks are paused" : "Your archives are up to date"
    }
}

private struct Notices: View {
    @Environment(ShellModel.self) private var model
    @State private var running: [ArchiveKind] = []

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
        .task {
            while !Task.isCancelled {
                running = model.ready.map(\.kind).filter { ArchivePlace($0).isOldAppRunning }
                try? await Task.sleep(for: .seconds(5))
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

/// One archive. The whole card opens it.
private struct ArchiveCard: View {
    let section: any ArchiveSection
    @Environment(ShellModel.self) private var model
    @State private var isHovering = false

    var body: some View {
        let kind = section.kind
        Button { model.show(.archive(kind)) } label: {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: kind.symbol).font(.system(size: 20, weight: .medium)).foregroundStyle(.white)
                        .frame(width: 44, height: 44).background(kind.tint.gradient, in: .rect(cornerRadius: 11)).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(kind.title).font(.title3.bold())
                        Text(kind.summary).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                CardBody(section: section).frame(height: 48, alignment: .leading)
                Divider()
                CardFooter(section: section)
            }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(isHovering ? 0.8 : 0.5), in: .rect(cornerRadius: 14)).contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain).onHover { isHovering = $0 }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}

private struct CardBody: View {
    let section: any ArchiveSection
    var body: some View {
        switch section.state {
        case .ready:
            HStack(alignment: .top, spacing: 0) {
                ForEach(section.facts) { f in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(f.value).font(.title2.bold()).monospacedDigit()
                        Text(f.label).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        case .starting: ProgressView().controlSize(.small)
        case .setup(let found):
            Text(found ? "\(section.kind.oldName) already has an archive on this Mac. Archiver can continue it." : "Not set up yet.").foregroundStyle(.secondary)
        case .needsKey: Text("The recovery key needs a moment of your time.").foregroundStyle(.secondary)
        case .failed(let text): Text(text).foregroundStyle(.secondary).lineLimit(3)
        }
    }
}

private struct CardFooter: View {
    let section: any ArchiveSection
    var body: some View {
        HStack(spacing: 6) {
            switch section.state {
            case .setup(let found): Text(found ? "Continue it" : "Set up").fontWeight(.medium).foregroundStyle(.tint)
            case .needsKey: Text("Open").fontWeight(.medium).foregroundStyle(.tint)
            case .failed: Label("Could not be opened", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            case .starting: Text("Opening…").foregroundStyle(.secondary)
            case .ready:
                if section.isChecking { Text("Checking now…").foregroundStyle(.secondary) }
                else if let advice = section.advice { Label(advice, systemImage: section.needsAttention ? "exclamationmark.triangle.fill" : "info.circle").foregroundStyle(section.needsAttention ? .orange : .secondary) }
                else { Label(section.archivedThrough.map { "Archived through \(Self.moment($0))" } ?? "Not archived yet", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary) }
                Spacer()
                TimelineView(.periodic(from: .now, by: 15)) { Text("Next \(section.nextCheckText(now: max($0.date, Date())))").foregroundStyle(.tertiary) }
            }
        }
        .font(.callout).lineLimit(1).frame(height: 18)
    }

    static func moment(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? d.formatted(date: .omitted, time: .shortened) : d.formatted(date: .abbreviated, time: .shortened)
    }
}
