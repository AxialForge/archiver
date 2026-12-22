import SwiftUI

/// What the home screen, the menu bar and the app's lifecycle need from an archive. Each archive's UI module
/// hands out one of these and keeps everything else to itself.
@MainActor
public protocol ArchiveSection: AnyObject {
    var kind: ArchiveKind { get }
    var state: SectionState { get }
    /// The few numbers its card on the home screen shows.
    var facts: [SectionFact] { get }
    var archivedThrough: Date? { get }
    var isChecking: Bool { get }
    var isPaused: Bool { get set }
    var needsAttention: Bool { get }
    /// One line on what needs attention, or nil.
    var advice: String? { get }
    var lastCheckText: String { get }
    func nextCheckText(now: Date) -> String

    /// Safe to call from anywhere, any number of times.
    func start() async
    func check(trigger: String) async
    /// Asked at launch, on wake and by a timer.
    func checkIfDue(trigger: String) async
    func remindTomorrow() async

    /// Its screens are now in an unlocked window. Only then may it read private content.
    func appeared() async
    func disappeared()
    /// Deletes the decrypted copies made for opening a file in another app.
    func removeOpenedFiles()

    /// A backup, restore or export is running. Quitting then would leave half of it behind.
    var isBusy: Bool { get }
    func cancelWork()

    var screens: AnyView { get }
    /// What the Archive menu offers while its screens are open.
    var menuItems: AnyView { get }
}

public enum SectionState: Equatable {
    case starting
    /// No archive yet. `found` is true if its separate app left one to take over.
    case setup(found: Bool)
    /// A new archive's key is on screen, or an old one has to be typed in.
    case needsKey
    case failed(String)
    case ready
}

public struct SectionFact: Identifiable, Equatable {
    public let value: String, label: String
    public var id: String { label }
    public init(_ value: some BinaryInteger & Sendable, _ one: String, _ many: String) { (self.value, label) = (Int(value).formatted(), value == 1 ? one : many) }
}

/// In place of an archive that could not be opened.
public struct FailedView: View {
    let text: String, retry: () async -> Void
    public init(text: String, retry: @escaping () async -> Void) { (self.text, self.retry) = (text, retry) }
    public var body: some View {
        ContentUnavailableView {
            Label("The archive could not be opened", systemImage: "exclamationmark.triangle")
        } description: { Text(text) } actions: { Button("Try Again") { Task { await retry() } } }
    }
}

/// In setup, when the separate app already has an archive.
public struct TakeOverNote: View {
    let place: ArchivePlace
    @State private var isRunning = false
    public init(place: ArchivePlace) { self.place = place }
    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("You already have an archive from \(place.kind.oldName)", systemImage: "archivebox").fontWeight(.semibold)
            Text("Archiver can go on with it where it is. Nothing is copied or converted, and the schedule and backup places come along. macOS asks once for your Mac password, to share the key: choose Always Allow.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if isRunning { Text("Quit \(place.kind.oldName) first, and turn off its Start at login. Two apps should not look after one archive.").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10)).padding(.vertical, 10)
        .task { while !Task.isCancelled { isRunning = place.isOldAppRunning; try? await Task.sleep(for: .seconds(2)) } }
    }
}
