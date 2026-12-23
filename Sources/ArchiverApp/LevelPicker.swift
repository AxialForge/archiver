import ArchiverKit
import SwiftUI

/// The three levels as cards: in the welcome and in Settings.
struct LevelPicker: View {
    let choose: (SecurityLevel) async -> Void
    @Environment(ShellModel.self) private var model
    @State private var isChanging = false
    /// Waiting for the owner to say that they mean it.
    @State private var lower: SecurityLevel?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(SecurityLevel.allCases) { level in
                LevelCard(level: level, isChosen: model.security == level) {
                    guard !isChanging, model.security != level else { return }
                    if model.security == .full, model.keys.hasKeys { lower = level } else { change(to: level) }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .confirmationDialog("Turn off full encryption?", isPresented: Binding(get: { lower != nil }, set: { if !$0 { lower = nil } }), presenting: lower) { level in
            Button("Change to \(level.title)", role: .destructive) { change(to: level) }
        } message: { _ in
            Text("Anyone who gets the files on this Mac, or a backup, can then read your archives without a key." + (model.places.places.isEmpty ? "" : " This includes the backup on \(model.places.places.map(\.name).formatted(.list(type: .and)))."))
        }
    }

    private func change(to level: SecurityLevel) {
        isChanging = true
        Task { await choose(level); isChanging = false }
    }
}

private struct LevelCard: View {
    let level: SecurityLevel, isChosen: Bool, action: () -> Void
    @Environment(ShellModel.self) private var model

    var body: some View {
        // Without a password on this Mac account there is nothing to ask for.
        let isPossible = level == .none || model.lock.isAvailable
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: level.symbol).font(.title2).foregroundStyle(isChosen ? Color.accentColor : .secondary).frame(height: 28)
                    Spacer()
                    Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").foregroundStyle(isChosen ? Color.accentColor : .secondary)
                }
                Text(level.title).font(.headline)
                Text(level.summary).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
                ForEach(level.points, id: \.self) { p in
                    Text(p).font(.callout).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                }
                if !isPossible { Text("This Mac account has no password.").font(.callout).foregroundStyle(.orange) }
                Spacer(minLength: 0)
            }
            .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.quaternary.opacity(isChosen ? 0.8 : 0.4), in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(isChosen ? Color.accentColor : .clear, lineWidth: 2) }.contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(!isPossible).accessibilityElement(children: .combine).accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }
}
