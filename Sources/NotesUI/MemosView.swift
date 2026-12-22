import NotesCore
import SwiftUI

struct MemosView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var open: Set<Int64> = []

    var body: some View {
        let words = query.split(whereSeparator: \.isWhitespace)
        let shown = model.library.memos.filter { m in words.isEmpty || m.versions.contains { v in words.allSatisfy { v.name.localizedStandardContains($0) } } }
        List {
            ForEach(shown) { memo in
                MemoRow(memo: memo, version: memo.latest, isEarlier: false, isOpen: memo.versions.count > 1 ? Binding { open.contains(memo.id) } set: { if $0 { open.insert(memo.id) } else { open.remove(memo.id) } } : nil)
                if open.contains(memo.id) { ForEach(memo.versions.dropFirst()) { MemoRow(memo: memo, version: $0, isEarlier: true, isOpen: nil) } }
            }
        }
        .overlay {
            if shown.isEmpty {
                if query.isEmpty { ContentUnavailableView("No recordings yet", systemImage: "waveform", description: Text("Recordings from Voice Memos on this Mac appear here after a check.")) } else { ContentUnavailableView.search(text: query) }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if model.voice.current != nil { PlayerBar() } }
        .searchable(text: $query, prompt: "Search names")
        .onDisappear { model.voice.stop() } // the controls are only here
        .navigationTitle("Voice Memos").navigationSubtitle(Format.count(shown.count, "recording", "recordings"))
    }
}

private struct MemoRow: View {
    let memo: Archive.Memo, version: Archive.MemoVersion, isEarlier: Bool, isOpen: Binding<Bool>?
    @Environment(AppModel.self) private var model

    var body: some View {
        let voice = model.voice, isPlaying = voice.isCurrent(version) && voice.isPlaying
        HStack(spacing: 12) {
            Button { Task { await voice.toggle(version, model.media) } } label: {
                Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 26)).foregroundStyle(version.sha256 == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.tint))
            }
            .buttonStyle(.plain).disabled(version.sha256 == nil).accessibilityLabel(isPlaying ? "Pause \(version.name)" : "Play \(version.name)")
            VStack(alignment: .leading, spacing: 2) {
                Text(version.name).fontWeight(isEarlier ? .regular : .semibold)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            if !isEarlier, let d = memo.deleted { Badge(d == .trash ? "Recently Deleted" : "Deleted", .warning) }
            if version.sha256 == nil { Badge(version.problem == "waiting for power" ? "Waiting for power" : "Not on this Mac yet", .warning).help("Open Voice Memos to download it from iCloud. Every check tries again.") }
            Spacer()
            if let isOpen {
                Button(isOpen.wrappedValue ? "Hide earlier versions" : Format.count(memo.versions.count - 1, "earlier version", "earlier versions")) { isOpen.wrappedValue.toggle() }.buttonStyle(.link)
            }
            Text(Duration.seconds(version.duration.rounded()).formatted(.time(pattern: version.duration >= 3600 ? .hourMinuteSecond : .minuteSecond))).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.vertical, 4).padding(.leading, isEarlier ? 38 : 0)
        .contextMenu { if let sha = version.sha256 { Button("Open in Another App") { Task { await open(sha) } } } }
    }

    private var detail: String {
        if isEarlier { return "As found on \(Format.moment(version.seenAt))" }
        return [Format.moment(memo.recordedAt), memo.folder].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func open(_ sha: String) async {
        let ending = (version.fileName as NSString).pathExtension
        await model.openRecording(sha, named: version.name + (ending.isEmpty ? "" : "." + ending))
    }
}

private struct PlayerBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let voice = model.voice
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                if let current = voice.current {
                    Button { Task { await voice.toggle(current, model.media) } } label: { Image(systemName: voice.isPlaying ? "pause.fill" : "play.fill").font(.title3).frame(width: 22) }
                        .buttonStyle(.plain).disabled(voice.isUnplayable || voice.isLoading).accessibilityLabel(voice.isPlaying ? "Pause" : "Play")
                    Text(current.name).fontWeight(.medium).lineLimit(1).frame(maxWidth: 220, alignment: .leading)
                }
                if voice.isUnplayable { Text("This recording cannot be played here. Right-click it to open it in another app.").foregroundStyle(Palette.warningText); Spacer() }
                else if voice.isLoading { ProgressView().controlSize(.small); Spacer() }
                else {
                    TimelineView(.animation(minimumInterval: 0.1, paused: !voice.isPlaying)) { _ in
                        HStack(spacing: 8) {
                            Text(time(voice.position)).monospacedDigit().foregroundStyle(.secondary)
                            Slider(value: Binding { voice.position } set: { voice.position = $0 }, in: 0...max(voice.length, 0.1)).accessibilityLabel("Position")
                            Text(time(voice.length)).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
                Button("Stop", systemImage: "xmark") { voice.stop() }.labelStyle(.iconOnly).buttonStyle(.plain).help("Close the player")
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .background(.bar)
    }

    private func time(_ s: Double) -> String { Duration.seconds(s.rounded(.down)).formatted(.time(pattern: s >= 3600 ? .hourMinuteSecond : .minuteSecond)) }
}
