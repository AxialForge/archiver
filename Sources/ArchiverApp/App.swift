import AppKit
import ArchiverKit
import SwiftUI
import UserNotifications

@main
struct ArchiverApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    private static let site = "https://github.com/AxialForge/archiver"

    var body: some Scene {
        MenuBarExtra { MenuPanel(open: delegate.openWindow).environment(delegate.model) } label: { MenuBarLabel(model: delegate.model) }
            .menuBarExtraStyle(.window)
            .commands {
                CommandGroup(replacing: .newItem) {
                    Button("Open Archiver", action: delegate.openWindow).keyboardShortcut("0", modifiers: [.command, .shift])
                    CheckCommands(model: delegate.model)
                }
                CommandGroup(replacing: .appSettings) { Button("Settings…") { delegate.show(.settings) }.keyboardShortcut(",") }
                CommandGroup(replacing: .help) {
                    // These open the browser. The app itself goes online only if looking for new versions is turned on.
                    Button("How Archiver Works") { delegate.showTour() }
                    Link("Archiver Guide", destination: URL(string: Self.site + "/blob/main/docs/Guide.md")!)
                    Link("Look for a New Version", destination: URL(string: Self.site + "/releases/latest")!)
                    Button("Licenses") { if let file = Bundle.main.url(forResource: "Licenses", withExtension: "txt") { NSWorkspace.shared.open(file) } }
                }
                CommandGroup(before: .sidebar) {
                    Button("Search Everything") { delegate.search() }.keyboardShortcut("f", modifiers: [.command, .shift])
                    Button("Home") { delegate.show(.home) }.keyboardShortcut("0")
                    ForEach(Array(ArchiveKind.allCases.enumerated()), id: \.element) { n, kind in
                        Button(kind.title) { delegate.show(.archive(kind)) }.keyboardShortcut(KeyEquivalent(kind == .calendar ? "8" : Character("\(n + 1)")))
                    }
                    Button("Calls") { delegate.show(.calls) }.keyboardShortcut("7")
                    Button("Insights") { delegate.show(.insights) }.keyboardShortcut("6")
                    Button("Backup") { delegate.show(.backups) }.keyboardShortcut("5")
                    Divider()
                }
                CommandMenu("Archive") { SectionCommands(model: delegate.model) }
            }
    }
}

private struct MenuBarLabel: View {
    let model: ShellModel
    var body: some View {
        Image(systemName: model.needsAttention ? "exclamationmark.triangle" : model.isPaused ? "pause.circle" : "archivebox")
            .accessibilityLabel(model.needsAttention ? "Archiver, needs attention" : model.isPaused ? "Archiver, paused" : "Archiver")
    }
}

private struct CheckCommands: View {
    let model: ShellModel
    var body: some View {
        if let s = model.current {
            Button("Check \(s.kind.title) Now") { Task { await s.check(trigger: "manual") } }.keyboardShortcut("r").disabled(s.isChecking || s.state != .ready)
            Button("Check Everything Now") { Task { await model.checkAll() } }.keyboardShortcut("r", modifiers: [.command, .shift]).disabled(model.ready.isEmpty)
        } else {
            Button("Check Everything Now") { Task { await model.checkAll() } }.keyboardShortcut("r").disabled(model.ready.isEmpty)
        }
        Button("Lock") { model.lock.lockNow() }.keyboardShortcut("l").disabled(model.lock.isLocked || !model.hasArchives)
    }
}

private struct SectionCommands: View {
    let model: ShellModel
    var body: some View { if let s = model.current { s.menuItems } else { Text("Open an archive first") } }
}

/// Keeps the app running in the menu bar. The window is made here, not by SwiftUI,
/// so that starting at login does not open it.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, @preconcurrency UNUserNotificationCenterDelegate {
    let model = ShellModel()
    private var window: NSWindow?
    private var timer: Timer?

    func show(_ screen: ShellModel.Screen) {
        if !model.lock.isLocked { model.show(screen) }
        openWindow()
    }

    func showTour() {
        if !model.lock.isLocked, !model.welcome.isOpen { model.welcome.showTour() }
        openWindow()
    }
    func search() {
        openWindow()
        model.startSearch()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppChoices.shared.theme.apply()
        model.sections.forEach { $0.removeOpenedFiles() }
        UNUserNotificationCenter.current().delegate = self
        CheckReminder.register()

        // The same question at launch, on wake and on a timer: is a check overdue?
        let workspace = NSWorkspace.shared.notificationCenter, leaving = #selector(didLeaveMac)
        workspace.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] { workspace.addObserver(self, selector: leaving, name: name, object: nil) }
        DistributedNotificationCenter.default().addObserver(self, selector: leaving, name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel, .mouseMoved]) { [model] event in
            model.lock.noteUse()
            return event
        }
        let timer = Timer(timeInterval: 30, repeats: true) { [model] _ in Task { @MainActor in await model.checkIfDue(trigger: "timer") } }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        Rehearsal.removeLeftovers()

        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        let isQuiet = atLogin || StartOptions.current.startsInBackground
        if !isQuiet { openWindow() }
        Task {
            await model.start()
            // Without an archive there is nothing to do in the background.
            if isQuiet, !model.hasArchives || model.welcome.isOpen { openWindow() }
            await model.checkIfDue(trigger: "launch")
        }
    }

    @objc private func didLeaveMac() { model.lock.handle(.leftMac) }
    @objc private func didWake() { Task { await model.checkIfDue(trigger: "wake") } }

    /// Quitting in the middle would leave an unencrypted, half-written folder behind.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.isBusy else { return .terminateNow }
        model.cancelWork()
        Task {
            while model.isBusy { try? await Task.sleep(for: .milliseconds(50)) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) { model.words.stop(); model.sections.forEach { $0.removeOpenedFiles() } }

    // MARK: The window

    func openWindow() {
        let window = window ?? makeWindow()
        self.window = window
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        Task { await model.windowOpened() }
    }

    private func makeWindow() -> NSWindow {
        let host = NSHostingController(rootView: ShellView().environment(model).frame(minWidth: 1020, minHeight: 600))
        host.sceneBridgingOptions = [.toolbars, .title]
        host.sizingOptions = [.minSize]
        let window = NSWindow(contentViewController: host)
        window.title = "Archiver"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.isRestorable = false // macOS would save a picture of what is in the archives
        window.acceptsMouseMovedEvents = true // moving over the window counts as using it
        window.delegate = self
        window.setContentSize(NSSize(width: 1200, height: 820))
        window.center()
        window.setFrameAutosaveName("main")
        return window
    }

    /// Closing the window leaves only the menu bar item. Checks go on.
    func windowWillClose(_ notification: Notification) {
        model.windowClosed()
        NSApp.setActivationPolicy(.accessory)
    }

    /// By default an open sheet refuses to let the app quit, which also blocks a restart.
    func windowWillBeginSheet(_ notification: Notification) { Task { window?.attachedSheet?.preventsApplicationTerminationWhenModal = false } }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openWindow()
        return false
    }

    // MARK: Notifications

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await model.start()
        guard let kind = ArchiveKind(notificationID: response.notification.request.identifier) else { return openWindow() }
        switch response.actionIdentifier {
        case CheckReminder.run: await model.section(kind).check(trigger: "reminder")
        case CheckReminder.snooze: await model.section(kind).remindTomorrow()
        case UNNotificationDefaultActionIdentifier: show(.archive(kind))
        default: break
        }
    }
}
