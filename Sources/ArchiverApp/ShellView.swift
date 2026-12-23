import ArchiverKit
import InsightsUI
import SwiftUI

struct ShellView: View {
    @Environment(ShellModel.self) private var model

    var body: some View {
        @Bindable var model = model
        ZStack {
            // The content is taken away, not covered.
            if !model.hasStarted { ProgressView() } else if model.lock.isLocked { LockView() } else {
                if model.welcome.isOpen { WelcomeView() } else { switch model.screen {
                case .home: HomeView()
                case .settings: AppSettingsView().toolbar { HomeButton() }
                case .calls: if let c = model.callsApplet { c.callScreens.navigationTitle("Calls").toolbar { HomeButton() } }
                case .insights: InsightsView(model.insights).toolbar { HomeButton() }
                case .backups: BackupsView().toolbar { HomeButton() }
                case .archive(let kind): model.section(kind).screens.navigationTitle(kind.title).toolbar { HomeButton() }.id(kind)
                } }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(item: $model.keySheet) { KeySheet(purpose: $0) }
        .sheet(isPresented: $model.isRestoring) { if let r = model.restore { RestoreAllView(restore: r) } }
    }
}

private struct HomeButton: ToolbarContent {
    @Environment(ShellModel.self) private var model
    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button { model.show(.home) } label: { Label(model.isInSearch ? "Back to Search" : "Home", systemImage: model.isInSearch ? "chevron.left" : "square.grid.2x2") }.help(model.isInSearch ? "Back to what you searched for" : "Back to Home")
        }
    }
}

struct LockView: View {
    @Environment(ShellModel.self) private var model

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "lock").font(.system(size: 52)).accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("Archives locked").font(.system(size: 24, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text("Checks keep running.").font(.system(size: 14)).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                if model.lock.hasTouchID { Button("Use password") { Task { await model.unlock(passwordOnly: true) } }.controlSize(.large) }
                Button(model.lock.hasTouchID ? "Unlock with Touch ID" : "Unlock with password") { Task { await model.unlock() } }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            }
            .disabled(model.lock.isAsking)
        }
        // The title bar must not keep the name of what was open.
        .navigationTitle("Archiver").navigationSubtitle("")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
