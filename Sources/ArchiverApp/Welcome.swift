import AppKit
import ArchiverKit
import Observation
import SwiftUI

/// The first start: what Archiver is, how safe it should be, what it should keep and where the backup goes.
/// Where it was is remembered, because macOS may quit the app in the middle to give it Full Disk Access.
@MainActor @Observable
final class WelcomeModel {
    enum Step: String { case hello, tour, security, key, applets, backup, done }
    private(set) var step: Step { didSet { defaults.set(step.rawValue, forKey: "welcomeStep") } }
    /// Shown over everything until it was finished once. Also when someone asks for the tour again.
    private(set) var isOpen: Bool
    private(set) var isTourOnly = false
    var page = 0
    /// What to switch on.
    var chosen: Set<ArchiveKind> { didSet { defaults.set(chosen.map(\.rawValue), forKey: "welcomeChosen") } }
    @ObservationIgnored private let defaults = StartOptions.current.defaults("app")

    init() {
        isOpen = !defaults.bool(forKey: "welcomeDone")
        step = defaults.string(forKey: "welcomeStep").flatMap { Step(rawValue: $0) } ?? .hello
        chosen = (defaults.stringArray(forKey: "welcomeChosen")).map { Set($0.compactMap { ArchiveKind(rawValue: $0) }) } ?? Set(ArchiveKind.allCases)
    }

    func go(_ new: Step) { step = new }
    func finish() {
        if !isTourOnly { defaults.set(true, forKey: "welcomeDone") }
        (isOpen, isTourOnly, page) = (false, false, 0)
    }
    func showTour() { (isTourOnly, page, isOpen, step) = (true, 0, true, .tour) }
}

struct WelcomeView: View {
    @Environment(ShellModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let w = model.welcome
        VStack(spacing: 0) {
            switch w.step {
            case .hello: Hello()
            case .tour: Tour()
            case .security: SecurityStep()
            case .key: KeyStep()
            case .applets: AppletsStep()
            case .backup: BackupStep()
            case .done: DoneStep()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: w.step)
        .navigationTitle(w.isTourOnly ? "How Archiver Works" : "Welcome").navigationSubtitle("")
    }
}

/// The applets as people see them. Calls is one of its own here, although it shares the archive of Messages.
private struct Face: Identifiable {
    let title: String, symbol: String, tint: Color, list: String
    var id: String { title }
    func icon(_ size: CGFloat) -> AppletIcon { AppletIcon(symbol: symbol, tint: tint, size: size) }

    static let all: [Face] = ArchiveKind.allCases.flatMap { k -> [Face] in
        let list = switch k { case .messages: "Conversations"; case .voicemail: "Voicemails"; case .contacts: "People"; case .notes: "Notes"; case .calendar: "Events" }
        let own = Face(title: k.title, symbol: k.symbol, tint: k.tint, list: list)
        return k == .messages ? [own, Face(title: CallsLook.title, symbol: CallsLook.symbol, tint: CallsLook.tint, list: "All Calls")] : [own]
    }
}

// MARK: Hello

private struct Hello: View {
    @Environment(ShellModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 128, height: 128).accessibilityHidden(true)
            Text("Archiver").font(.system(size: 40, weight: .bold)).padding(.top, 8).accessibilityAddTraits(.isHeader)
            Text("Keeps what your Mac's apps let go of.").font(.title3).foregroundStyle(.secondary).padding(.top, 4)
            HStack(spacing: 14) { ForEach(Face.all) { f in VStack(spacing: 8) { f.icon(52); Text(f.title).font(.callout) }.frame(width: 92) } }.padding(.top, 34)
            Spacer()
            Button("Get Started") { model.welcome.go(.tour) }.buttonStyle(.borderedProminent).controlSize(.extraLarge).keyboardShortcut(.defaultAction)
            HStack(spacing: 20) {
                Button("Skip the introduction") { model.welcome.go(.security) }
                if !model.missing.isEmpty { Button("I have a backup") { model.isRestoring = true } }
            }
            .buttonStyle(.link).padding(.top, 14)
            Text("No account. No ads. No tracking. Everything stays on this Mac.").font(.callout).foregroundStyle(.secondary).padding(.top, 26).padding(.bottom, 28)
        }
        .onChange(of: model.restore?.isFinished) { _, finished in if finished == true { model.welcome.go(.security) } }
    }
}

// MARK: The showcase

private struct TourPage: Identifiable { let id: Int, title: String, text: String, points: [String] }

private struct Tour: View {
    @Environment(ShellModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let pages = [
        TourPage(id: 0, title: "Deleted there, kept here", text: "Apple's apps show you what is there now. Archiver remembers what was.",
                 points: ["Messages, calls, voicemails, contacts, notes and calendar", "Also after you, or someone else, deleted or changed them", "Apple's apps are only read, never changed"]),
        TourPage(id: 1, title: "How it works", text: "You switch it on once. After that it runs from the menu bar.",
                 points: ["It looks for anything new every 15 minutes", "New things are added. Nothing is ever taken out", "One backup of everything, wherever you choose"]),
        TourPage(id: 2, title: "Six applets, one layout", text: "Each one starts with an overview, then its lists, then its settings. Know one and you know them all.",
                 points: ["Use one, or all six", "Switch another on whenever you like", "Home shows how each one is doing"]),
        TourPage(id: 3, title: "Find anything, anywhere", text: "One search looks through all of it. Insights puts everything about a person in one timeline.",
                 points: ["Old phone numbers and earlier versions too", "Who you are in touch with, and how that changes", "Worked out on this Mac, and nowhere else"]),
    ]

    var body: some View {
        let w = model.welcome, page = Self.pages[min(w.page, Self.pages.count - 1)], isLast = w.page >= Self.pages.count - 1
        VStack(spacing: 0) {
            HStack(spacing: 48) {
                VStack(alignment: .leading, spacing: 18) {
                    Text(page.title).font(.system(size: 32, weight: .bold)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    Text(page.text).font(.title3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 12) { ForEach(page.points, id: \.self) { Label($0, systemImage: "checkmark").labelStyle(PointStyle(color: .accentColor)) } }.font(.system(size: 14)).padding(.top, 4)
                }
                .frame(width: 360, alignment: .leading)
                Scene(page: page.id).frame(width: 440, height: 360).background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 22)).accessibilityHidden(true)
            }
            .id(page.id).transition(.opacity).frame(maxHeight: .infinity).padding(.horizontal, 40)
            HStack(spacing: 8) {
                ForEach(Self.pages) { p in Capsule().fill(p.id == page.id ? Color.accentColor : .secondary.opacity(0.3)).frame(width: p.id == page.id ? 22 : 8, height: 8) }
            }
            .accessibilityElement().accessibilityLabel("Page \(page.id + 1) of \(Self.pages.count)")
            Footer(back: { if w.page > 0 { turn(-1) } else if w.isTourOnly { w.finish() } else { w.go(.hello) } }, backTitle: w.page == 0 && w.isTourOnly ? "Close" : "Back",
                   skip: isLast || w.isTourOnly ? nil : { w.go(.security) }, next: { if !isLast { turn(1) } else if w.isTourOnly { w.finish() } else { w.go(.security) } }, nextTitle: isLast && w.isTourOnly ? "Done" : "Next")
        }
    }

    private func turn(_ by: Int) { if reduceMotion { model.welcome.page += by } else { withAnimation(.easeInOut(duration: 0.3)) { model.welcome.page += by } } }
}

private struct Footer: View {
    var back: (() -> Void)?, backTitle = "Back", skip: (() -> Void)?
    let next: () -> Void
    var nextTitle = "Next", canGo = true
    var body: some View {
        HStack {
            if let back { Button(backTitle, action: back).controlSize(.large) }
            Spacer()
            if let skip { Button("Skip", action: skip).buttonStyle(.link).padding(.trailing, 8) }
            Button(nextTitle, action: next).buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction).disabled(!canGo)
        }
        .padding(.horizontal, 40).padding(.vertical, 26)
    }
}

/// A small picture for each page, drawn here with made-up people.
private struct Scene: View {
    let page: Int
    @State private var isOn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch page {
            case 0: deleted
            case 1: flow
            case 2: applets
            default: search
            }
        }
        .padding(28)
        .task { if reduceMotion { isOn = true } else { try? await Task.sleep(for: .milliseconds(450)); withAnimation(.spring(duration: 0.8)) { isOn = true } } }
    }

    private func bubble(_ text: String, mine: Bool, faded: Bool = false) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(mine ? .white : .primary).padding(.horizontal, 12).padding(.vertical, 8)
            .background(mine ? AnyShapeStyle(Color.blue) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 14)).opacity(faded ? 0.12 : 1).frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }
    private func pane(_ title: String, _ symbol: String, _ color: Color, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(color)
            content()
            Spacer(minLength: 0)
        }
        .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(.background, in: .rect(cornerRadius: 14)).shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }

    private var deleted: some View {
        HStack(spacing: 16) {
            pane("Messages", "bubble.left.fill", .green) { bubble("The door code is 4471", mine: false, faded: isOn); bubble("Thanks!", mine: true) }
            pane("Archiver", "archivebox.fill", .orange) {
                bubble("The door code is 4471", mine: false)
                Label("Deleted, kept here", systemImage: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(.green).opacity(isOn ? 1 : 0)
                bubble("Thanks!", mine: true)
            }
        }
        .frame(height: 210)
    }

    private var flow: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) { ForEach(Face.all) { $0.icon(40) } }
            Text("Apple's apps").font(.callout).foregroundStyle(.secondary)
            arrow("Reads", 0)
            HStack(spacing: 12) { Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 58, height: 58); VStack(alignment: .leading) { Text("Archiver").font(.headline); Text("on this Mac").font(.callout).foregroundStyle(.secondary) } }
            arrow("Backs up", 0.35)
            HStack(spacing: 18) { Image(systemName: "externaldrive.fill"); Image(systemName: "icloud.fill") }.font(.system(size: 32)).foregroundStyle(.secondary)
            Text("Your drive or iCloud Drive").font(.callout).foregroundStyle(.secondary)
        }
    }
    private func arrow(_ text: String, _ delay: Double) -> some View {
        HStack(spacing: 6) { Image(systemName: "arrow.down").font(.headline); Text(text).font(.callout.weight(.medium)) }.foregroundStyle(Color.accentColor)
            .opacity(isOn ? 1 : 0).offset(y: isOn ? 0 : -8).animation(reduceMotion ? nil : .easeOut(duration: 0.5).delay(delay), value: isOn)
    }

    private var applets: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
            ForEach(Array(Face.all.enumerated()), id: \.element.id) { n, f in
                VStack(alignment: .leading, spacing: 8) {
                    f.icon(34)
                    Text(f.title).font(.headline)
                    ForEach(["Overview", f.list, "Settings"], id: \.self) { Text($0).font(.system(size: 12)).foregroundStyle(.secondary) }
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(.background, in: .rect(cornerRadius: 14)).shadow(color: .black.opacity(0.1), radius: 6, y: 2)
                .opacity(isOn ? 1 : 0).scaleEffect(isOn ? 1 : 0.92).animation(reduceMotion ? nil : .spring(duration: 0.5).delay(Double(n) * 0.1), value: isOn)
            }
        }
    }

    private var search: some View {
        VStack(spacing: 14) {
            HStack { Image(systemName: "magnifyingglass").foregroundStyle(.secondary); Text("Maya"); Spacer() }.padding(11).background(.background, in: .rect(cornerRadius: 10)).shadow(color: .black.opacity(0.1), radius: 5, y: 2)
            VStack(spacing: 0) {
                hit(.messages, "Moving the dinner to 7:30", 0); Divider()
                hit(.voicemail, "I found your blue umbrella", 1); Divider()
                hit(.contacts, "Used to have (216) 555-0142", 2); Divider()
                hit(.notes, "Gift ideas for Maya", 3)
            }
            .padding(.horizontal, 12).background(.background, in: .rect(cornerRadius: 14)).shadow(color: .black.opacity(0.1), radius: 6, y: 2)
        }
    }
    private func hit(_ k: ArchiveKind, _ text: String, _ n: Int) -> some View {
        HStack(spacing: 12) { AppletIcon(kind: k, size: 28); VStack(alignment: .leading, spacing: 1) { Text("Maya Torres").font(.system(size: 13, weight: .semibold)); Text(text).font(.system(size: 12)).foregroundStyle(.secondary) }; Spacer() }
            .padding(.vertical, 9).opacity(isOn ? 1 : 0).offset(x: isOn ? 0 : 14).animation(reduceMotion ? nil : .easeOut(duration: 0.4).delay(Double(n) * 0.12), value: isOn)
    }
}

// MARK: Setting up

private struct StepPage<Content: View>: View {
    let title: String, text: String
    var width: CGFloat = 820
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.system(size: 30, weight: .bold)).accessibilityAddTraits(.isHeader)
                    Text(text).font(.title3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                content
            }
            .frame(maxWidth: width, alignment: .leading).padding(.horizontal, 40).padding(.top, 44).frame(maxWidth: .infinity)
        }
    }
}

private struct SecurityStep: View {
    @Environment(ShellModel.self) private var model
    @State private var problem: String?
    var body: some View {
        StepPage(title: "How safe should it be?", text: "This holds for all applets and their backup. You can change it at any time in Settings.") {
            LevelPicker { new in problem = await model.setSecurity(new) ? nil : "The security level was not changed." }
            if let problem { Text(problem).foregroundStyle(.orange) }
        }
        Footer(back: { model.welcome.go(.hello) }, next: {
            if model.security == .full { model.keys.prepare() }
            model.welcome.go(model.security == .full && model.keys.savedAt == nil ? .key : .applets)
        })
    }
}

private struct KeyStep: View {
    @Environment(ShellModel.self) private var model
    @State private var isSaved = false
    @State private var isShown = false
    var body: some View {
        StepPage(title: "Save your recovery key", text: "It opens your archives and your backup if this Mac is lost. Nobody can replace it for you, so keep it somewhere other than this Mac.", width: 620) {
            // Before the first archive there is nothing it could open yet, so there is nobody to ask.
            if isShown || !model.keys.hasKeys, let key = model.keys.recoveryKey {
                Text(key).font(.system(size: 18, design: .monospaced)).textSelection(.enabled).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                    .padding(18).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 12))
                Label("Write it down, or put it in a password manager. Not in Notes, and not on the drive with the backup.", systemImage: "pencil.and.list.clipboard").foregroundStyle(.secondary)
                Toggle("I have saved this key somewhere other than this Mac", isOn: $isSaved)
            } else if case .failed(let text) = model.keys.state { Text(text).foregroundStyle(.orange) }
            else { Button("Show My Recovery Key") { Task { await show() } }.controlSize(.large) }
        }
        Footer(back: { model.welcome.go(.security) }, next: { model.keys.markSaved(); model.welcome.go(.applets) }, canGo: isSaved)
    }
    private func show() async { isShown = await model.lock.confirm("show your recovery key") }
}

private struct AppletsStep: View {
    @Environment(ShellModel.self) private var model
    @State private var hasDisk = false
    @State private var hasContacts = false
    @State private var hasCalendar = false
    @State private var problems: [ArchiveKind: String] = [:]
    @State private var isStarting = false

    var body: some View {
        @Bindable var w = model.welcome
        let off = model.missing.map(\.kind), wanted = off.filter { w.chosen.contains($0) }
        let needsDisk = wanted.contains(where: \.needsFullDiskAccess), needsContacts = wanted.contains(.contacts), needsCalendar = wanted.contains(.calendar)
        StepPage(title: "What should it keep?", text: "Pick what you want. The rest can be switched on later from Home.") {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), alignment: .top)], spacing: 12) {
                ForEach(ArchiveKind.allCases) { k in
                    let isOn = !off.contains(k)
                    AppletChoice(kind: k, isOn: isOn, isChosen: isOn || w.chosen.contains(k), problem: problems[k] ?? model.trouble(k)) { if w.chosen.contains(k) { w.chosen.remove(k) } else { w.chosen.insert(k) } }.disabled(isOn || isStarting)
                }
            }
            if MacAccess.mustMove { Label("Move Archiver to your Applications folder first, then open it from there.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            if needsDisk { AccessRow(kind: nil, allowed: hasDisk) { NSWorkspace.shared.open(MacAccess.fullDiskSettings) } }
            if needsContacts { AccessRow(kind: .contacts, allowed: hasContacts) { model.askForContacts() } }
            if needsCalendar { AccessRow(kind: .calendar, allowed: hasCalendar) { Task { await model.section(.calendar).allow() } } }
        }
        .task {
            // Notices the permissions as soon as macOS grants them.
            while !Task.isCancelled {
                (hasDisk, hasContacts, hasCalendar) = (MacAccess.hasFullDisk, model.section(.contacts).isAllowed, model.section(.calendar).isAllowed)
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
        Footer(back: { model.welcome.go(.security) }, skip: isStarting || wanted.isEmpty ? nil : { model.welcome.go(.backup) }, next: { Task { await start(wanted) } },
               nextTitle: isStarting ? "Starting…" : wanted.isEmpty ? "Next" : "Turn On", canGo: !isStarting && !MacAccess.mustMove && (!needsDisk || hasDisk) && (!needsContacts || hasContacts) && (!needsCalendar || hasCalendar))
    }

    private func start(_ kinds: [ArchiveKind]) async {
        isStarting = true
        problems = [:]
        for k in kinds { problems[k] = await model.section(k).setUp() }
        isStarting = false
        if problems.isEmpty { model.welcome.go(.backup) }
    }
}

private struct AppletChoice: View {
    let kind: ArchiveKind, isOn: Bool, isChosen: Bool, problem: String?, toggle: () -> Void
    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .top, spacing: 14) {
                AppletIcon(kind: kind, size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text(kind == .messages ? "Messages and Calls" : kind.title).font(.headline)
                    ForEach(kind.keeps, id: \.self) { Text($0).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                    if let problem { Text(problem).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 0)
                if problem != nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("Needs attention") } else if isOn { Text("On").font(.callout.weight(.medium)).foregroundStyle(.green) } else { Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(isChosen ? Color.accentColor : .secondary) }
            }
            .padding(14).frame(maxWidth: .infinity, minHeight: 116, alignment: .topLeading).background(.quaternary.opacity(isChosen ? 0.7 : 0.35), in: .rect(cornerRadius: 12)).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }
}

private struct BackupStep: View {
    @Environment(ShellModel.self) private var model
    @State private var problem: String?
    var body: some View {
        let places = model.places.places
        StepPage(title: "One backup for everything", text: "Choose a drive or iCloud Drive. All applets go into one folder there, by themselves. A drive is brought up to date every day, iCloud Drive every week.", width: 700) {
            if let problem { Text(problem).foregroundStyle(.orange) }
            ForEach(places) { PlaceCard(place: $0) }
            if places.isEmpty { AddPlaceMenu(problem: $problem, asButtons: true) } else { AddPlaceMenu(problem: $problem).fixedSize() }
            if places.isEmpty { Text("Without a backup, everything Archiver keeps is only on this Mac.").foregroundStyle(.secondary) }
        }
        Footer(back: { model.welcome.go(.applets) }, next: { model.welcome.go(.done) }, nextTitle: places.isEmpty ? "Later" : "Next")
    }
}

private struct DoneStep: View {
    @Environment(ShellModel.self) private var model
    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "checkmark.circle.fill").font(.system(size: 64)).foregroundStyle(.green).accessibilityHidden(true)
            Text("Ready").font(.system(size: 34, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text(model.isChecking ? "The first check is running. It can take a while, and you do not have to wait for it." : "Archiver looks for new things by itself from now on.").font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
            VStack(alignment: .leading, spacing: 12) {
                Label("Closing the window does not stop it. Look for the box in the menu bar.", systemImage: "menubar.rectangle")
                Label("Home tells you if anything needs you.", systemImage: "house")
                Label("See this introduction again from the Help menu.", systemImage: "questionmark.circle")
            }
            .labelStyle(PointStyle(color: .secondary)).font(.system(size: 14)).padding(18).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12)).padding(.top, 8)
            Spacer()
            Button("Open Archiver") { model.finishWelcome() }.buttonStyle(.borderedProminent).controlSize(.extraLarge).keyboardShortcut(.defaultAction).padding(.bottom, 44)
        }
        .frame(maxWidth: 560)
    }
}
