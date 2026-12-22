import ArchiverKit
import SwiftUI

struct KeySheet: View {
    enum Purpose: String, Identifiable { case show, test, unlock; var id: Self { self } }
    let purpose: Purpose
    @Environment(ShellModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var shown: String?
    @State private var typed = ""
    @State private var isWrong = false
    @State private var isRight = false
    @State private var isStartingOver = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch purpose {
            case .show: show
            case .test: test
            case .unlock: unlock
            }
        }
        .padding(24).frame(width: 520)
    }

    @ViewBuilder private var show: some View {
        Text("Your recovery key").font(.title2.bold())
        if let shown {
            Text("It opens all your archives and their backups. Write it down or put it in a password manager, not only on this Mac, and not on the drive with the backups.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(shown).font(.system(size: 16, design: .monospaced)).textSelection(.enabled).lineLimit(nil).fixedSize(horizontal: false, vertical: true).padding(14)
                .frame(maxWidth: .infinity, alignment: .leading).background(.quaternary, in: .rect(cornerRadius: 10))
            HStack {
                Spacer()
                if model.keys.savedAt == nil {
                    Button("Later") { dismiss() }
                    Button("I Have Saved It") { model.keys.markSaved(); dismiss() }.buttonStyle(.borderedProminent)
                } else { Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
            }
        } else {
            Text("Confirm that it is you.").foregroundStyle(.secondary)
            HStack { Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction) }
                .task { if await model.lock.confirm("show your recovery key") { shown = model.keys.recoveryKey } else { dismiss() } }
        }
    }

    @ViewBuilder private var test: some View {
        Text("Do you still have your key?").font(.title2.bold())
        if isRight {
            Label("That is the right key. You can get back in, whatever happens to this Mac.", systemImage: "checkmark.seal.fill").foregroundStyle(.green).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        } else {
            Text("Get it from where you saved it and type or paste it here.").foregroundStyle(.secondary)
            field
            if isWrong { Text("That is not your recovery key. If you cannot find the right one, show it again and save it somewhere better.").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if isWrong { Button("Show My Key…") { dismiss(); Task { model.keySheet = .show } } }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Test") { isRight = model.keys.test(typed); isWrong = !isRight }.buttonStyle(.borderedProminent).disabled(typed.isEmpty)
            }
        }
    }

    @ViewBuilder private var unlock: some View {
        Text("Enter your recovery key").font(.title2.bold())
        Text("This Mac's Keychain no longer has it. Your archives still work, but new backups cannot be tied to your key until it is back.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        field
        if isWrong { Text("That is not the right key.").foregroundStyle(.orange) }
        HStack {
            if model.canMakeNewKey { Button("I Lost It…") { isStartingOver = true } }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Continue") { if model.keys.unlock(typed) { dismiss() } else { isWrong = true } }.buttonStyle(.borderedProminent).disabled(typed.isEmpty)
        }
        .confirmationDialog("Make a new recovery key?", isPresented: $isStartingOver) {
            Button("Make a New Key") {
                model.keys.startOver()
                dismiss()
                Task { model.keySheet = .show }
            }
        } message: { Text("It opens your archives and every backup made from now on. Older backups still need the old key.") }
    }

    private var field: some View {
        KeyField(text: $typed)
            .onChange(of: typed) { isWrong = false }
    }
}
