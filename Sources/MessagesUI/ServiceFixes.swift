import ArchiverBase
import ArchiverKit
import MessagesCore
import SwiftUI

/// What the owner said about a service number. It wins over what the texts say.
struct ServiceFix: Codable, Equatable, Sendable {
    var name: String?, kind: String?
    var isEmpty: Bool { name == nil && kind == nil }
}

/// The corrections, in a small sealed file of their own. The archive's format has no place for them, and changing it for
/// this would lock out older versions. A copy goes along with every backup.
@MainActor
final class ServiceFixes {
    private(set) var all: [String: ServiceFix] = [:]
    /// False if there is a file that could not be read. Writing would replace it.
    private var isKnown = false
    private let vault: SealedVault, file: URL

    init() {
        let demo = StartOptions.current.demo
        vault = SealedVault(name: "services", demo: demo)
        file = (demo ?? StartOptions.support).appendingPathComponent("Service Numbers.sealed")
        KeyRing.extras["services"] = (save: { [vault, file] in
            guard let key = try? vault.load(), let saved = SealedFile.read([String: ServiceFix].self, from: file, key: key) else { return nil }
            return try? JSONEncoder().encode(saved)
        }, restore: { [vault, file, weak self] data in
            guard !FileManager.default.fileExists(atPath: file.path), let saved = try? JSONDecoder().decode([String: ServiceFix].self, from: data), let key = try? vault.loadOrMake() else { return }
            try? SealedFile.write(saved, to: file, key: key)
            self?.forget()
        })
    }

    func load() -> [String: ServiceFix] {
        guard !isKnown else { return all }
        guard FileManager.default.fileExists(atPath: file.path) else { isKnown = true; return all }
        if let key = try? vault.load(), let saved = SealedFile.read([String: ServiceFix].self, from: file, key: key) { (all, isKnown) = (saved, true) }
        return all
    }
    func forget() { (all, isKnown) = ([:], false) }

    /// Returns what went wrong.
    func set(_ fix: ServiceFix, for addresses: [String]) -> String? {
        _ = load()
        guard isKnown else { return "Your earlier corrections could not be read, so new ones cannot be saved right now." }
        var new = all
        for a in addresses { new[Archive.senderKey(a)] = fix.isEmpty ? nil : fix }
        do { try SealedFile.write(new, to: file, key: vault.loadOrMake()) } catch { return "The correction could not be saved." }
        all = new
        return nil
    }
}

extension AppModel {
    func fix(_ item: ConversationItem) -> ServiceFix { item.addresses.lazy.compactMap { self.names.services[Archive.senderKey($0)] }.first ?? ServiceFix() }

    func setFix(_ items: [ConversationItem], _ change: (inout ServiceFix) -> Void) async {
        for item in items {
            var f = fix(item)
            change(&f)
            if let problem = serviceFixes.set(f, for: item.addresses) { actionProblem = problem; return }
        }
        await servicesChanged()
    }
}

/// In the right-click menu and under the tag button, for service numbers.
struct ServiceMenu: View {
    let items: [ConversationItem]
    @Environment(AppModel.self) private var model

    var body: some View {
        let chosen = items.map { model.fix($0) }
        Menu("Service Number") {
            ForEach(ServiceKind.allCases) { k in
                Toggle(k.title, isOn: Binding(get: { items.allSatisfy { $0.service == k } }, set: { _ in Task { await model.setFix(items) { $0.kind = k.rawValue } } }))
            }
            Divider()
            if items.count == 1 { Button("Rename…") { model.renaming = items[0] } }
            Button("Undo My Corrections") { Task { await model.setFix(items) { $0 = ServiceFix() } } }.disabled(chosen.allSatisfy(\.isEmpty))
        }
    }
}

struct RenameService: View {
    let item: ConversationItem
    @State private var name = ""
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Name for \(item.number ?? item.addresses.first.map(Format.phone) ?? item.name)").font(.title2.bold())
            TextField("Name, for example My Bank", text: $name).textFieldStyle(.roundedBorder).onSubmit(save)
            Text("Only Archiver uses it. Leave it empty to go back to the name in the texts.").foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 400)
        .onAppear { name = model.fix(item).name ?? (item.number == nil ? "" : item.name) }
    }
    private func save() {
        let new = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        Task { await model.setFix([item]) { $0.name = new.isEmpty ? nil : new }; dismiss() }
    }
}
