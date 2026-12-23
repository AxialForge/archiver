import ArchiverKit
import MessagesCore
import SwiftUI

/// The biggest photos, videos and files, and whether each could be deleted from Messages without losing it.
struct LargeFilesView: View {
    @Environment(AppModel.self) private var model
    @State private var files: [Archive.LargeFile] = []
    @State private var isDone = false
    @State private var onlySafe = false

    var body: some View {
        let judged = files.map { ($0, model.safety(of: $0)) }, safe = judged.filter(\.1.isSafe), shown = onlySafe ? safe : judged
        let names = Dictionary(model.conversations.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !files.isEmpty {
                    HStack(spacing: 14) {
                        Image(systemName: safe.isEmpty ? "shield.lefthalf.filled" : "checkmark.shield.fill").font(.system(size: 32)).foregroundStyle(safe.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.green)).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(safe.isEmpty ? "Nothing here is safe to delete yet" : "\(size(safe.map(\.0))) can be deleted from Messages").font(.title2.bold())
                            Text(safe.count == files.count ? "All of these are kept here and in a checked backup." : why(judged.first { !$0.1.isSafe }?.1)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        if safe.count < files.count, needsBackup(judged) { Button("Open Backup") { AppRoutes.openBackups() } }
                    }
                    VStack(spacing: 0) {
                        ForEach(shown, id: \.0.id) { file, report in
                            Row(file: file, chat: names[file.item.conversation] ?? "", report: report)
                            if file.id != shown.last?.0.id { Divider().padding(.leading, 84) }
                        }
                    }
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
                    Text("Archiver never deletes anything in Messages. To free up space, use Show in Chat to find the file, then delete it in Messages yourself. That also deletes it on your iPhone and other devices.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(24).frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity)
        }
        .overlay { if isDone, files.isEmpty { ContentUnavailableView("No large files", systemImage: "externaldrive", description: Text("Photos, videos and files over 5 MB appear here.")) } }
        .navigationTitle("Large Files").navigationSubtitle(files.isEmpty ? "" : "\(Format.count(files.count, "file", "files")), \(size(files))")
        .toolbar { Toggle("Only Safe Ones", systemImage: "checkmark.shield", isOn: $onlySafe).help("Show only what is safe to delete from Messages") }
        .task(id: model.status?.mediaFiles) { files = await model.largeFiles(); isDone = true }
    }

    private func size(_ f: [Archive.LargeFile]) -> String { f.reduce(0) { $0 + $1.size }.formatted(.byteCount(style: .file)) }
    private func why(_ r: SafetyReport?) -> String { r?.checks.first { !$0.passed }?.detail ?? "" }
    private func needsBackup(_ all: [(Archive.LargeFile, SafetyReport)]) -> Bool { all.contains { $0.1.checks.contains { $0.kind == .backup && !$0.passed } } }
}

private struct Row: View {
    let file: Archive.LargeFile, chat: String, report: SafetyReport
    @Environment(AppModel.self) private var model

    var body: some View {
        let a = file.item.attachment
        HStack(spacing: 14) {
            ZStack {
                Palette.received
                if MediaReader.kind(of: a)?.conforms(to: .image) == true { Thumbnail(attachment: a) } else { Image(systemName: a.symbol).foregroundStyle(.secondary) }
            }
            .frame(width: 58, height: 44).clipShape(.rect(cornerRadius: 6)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(a.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text("\(chat), \(Format.shortDate(file.item.sentAt))").font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(file.size.formatted(.byteCount(style: .file))).monospacedDigit()
            Image(systemName: report.isSafe ? "checkmark.shield.fill" : "shield.lefthalf.filled").foregroundStyle(report.isSafe ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                .help(report.isSafe ? "Safe to delete from Messages" : report.checks.first { !$0.passed }?.detail ?? "").accessibilityLabel(report.isSafe ? "Safe to delete from Messages" : "Not yet safe to delete")
            Button("Show in Chat") { model.show(conversation: file.item.conversation, at: a.messageGUID) }.controlSize(.small)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

extension AppModel {
    func largeFiles() async -> [Archive.LargeFile] {
        guard !lock.isLocked else { return [] }
        return (try? await reader?.largeFiles()) ?? []
    }
    func safety(of file: Archive.LargeFile) -> SafetyReport {
        var facts = file.facts
        facts.archivedThrough = status?.archivedThrough
        facts.lastCheckWasGood = lastRun?.status == "ok" && checkProblem == nil
        return .evaluate(facts, backups: backup.places(archive: folder))
    }
}
