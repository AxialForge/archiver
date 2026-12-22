import ArchiverKit
import ContactsCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            switch model.phase {
            case .starting: ProgressView()
            case .setup: SetupView()
            case .recovery(let key): RecoveryKeyView(key: key)
            case .needsKey: EnterKeyView()
            case .failed(let text): FailedView(text: text) { await model.retry() }
            // The content is taken away, not covered.
            case .ready: if !model.lock.isLocked { MainView() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Also reachable from setup, on a new Mac.
        .sheet(item: Bindable(model).restore) { RestoreView(restore: $0) }
    }
}

