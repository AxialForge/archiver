import ArchiverBase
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
    /// Why the last check failed, or nil.
    var checkTrouble: String? { get }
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

    // Backups. The places are shared, the backups are each archive's own.
    var archiveURL: URL { get }
    func followPlaces()
    func backupStatus(_ place: UUID) -> BackupStatus?
    func backUp(_ place: UUID) async
    func verifyBackup(_ place: UUID) async
    func readBackups() async
    /// Only the backup or its check. An export or a restore goes on.
    func cancelBackup()
    /// When the newest backup of this kind of archive in a folder was made. For a new Mac.
    func newestBackup(in place: URL) async -> Date?
    /// Restores it and goes on with it. Only while this archive is not set up.
    func restoreNewest(from place: URL, key: String) async -> RestoreOutcome

    /// The newest few things, for the home screen. Only asked while unlocked.
    func latest() async -> [LatestItem]

    // Insights. Only asked while unlocked.
    /// Who and when, without any content.
    func insightFeed() async -> InsightFeed?
    /// Notes with this name in them.
    func notes(mentioning name: String) async -> [LatestItem]
    /// Shows one thing from it on the archive's own screens.
    func reveal(_ kind: InsightFeed.Kind?, _ ref: Int64)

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

extension ArchiveSection {
    public func notes(mentioning name: String) async -> [LatestItem] { [] }
}

public enum RestoreOutcome: Equatable, Sendable {
    /// `lost` files were missing from the backup or damaged. Everything else is back.
    case restored(from: Date, lost: Int)
    case failed(String)
}

/// A line under "Lately" on the home screen.
public struct LatestItem: Identifiable, Equatable, Sendable {
    public let id: String, kind: ArchiveKind, symbol: String, text: String, detail: String, date: Date
    public init(id: String, kind: ArchiveKind, symbol: String, text: String, detail: String, date: Date) {
        (self.id, self.kind, self.symbol, self.text, self.detail, self.date) = ("\(kind.rawValue) \(id)", kind, symbol, text, detail, date)
    }
}

/// In an archive's Backup screen, instead of its own list of places.
public struct PlacesNote: View {
    let isEmpty: Bool
    public init(isEmpty: Bool) { self.isEmpty = isEmpty }
    public var body: some View {
        if isEmpty {
            ContentUnavailableView {
                Label("No backup yet", systemImage: "externaldrive.badge.plus")
            } description: { Text("Choose a drive, a network share or iCloud Drive once, and all your archives are backed up there, encrypted.") } actions: {
                Button("Choose a Place…") { AppRoutes.openBackups() }.buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity)
        } else {
            LabeledContent {
                Button("All Backups…") { AppRoutes.openBackups() }
            } label: {
                Text("Places and schedules")
                Text("Shared by all archives.")
            }
        }
    }
}

/// The new archive's first screen. Only the very first archive brings a key to write down.
public struct SaveKeyView: View {
    let key: String, done: () async -> Void
    @State private var isSaved = false
    public init(key: String, done: @escaping () async -> Void) { (self.key, self.done) = (key, done) }

    public var body: some View {
        let isForAll = key == KeyRing.shared.recoveryKey
        VStack(alignment: .leading, spacing: 16) {
            Text("Save your recovery key").font(.system(size: 26, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text(isForAll ? "This one key opens all your archives and their backups. If this Mac is lost or its Keychain is erased, it is the only way in. Write it down or put it in a password manager, not only on this Mac."
                 : "This key opens only this archive, because Archiver's own recovery key is not available right now. Write it down or put it in a password manager, not only on this Mac.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(key).font(.system(size: 17, design: .monospaced)).textSelection(.enabled).lineLimit(nil).fixedSize(horizontal: false, vertical: true).padding(16)
                .frame(maxWidth: .infinity, alignment: .leading).background(.quaternary, in: .rect(cornerRadius: 10))
            Toggle("I have saved this key somewhere other than this Mac", isOn: $isSaved)
            HStack {
                Spacer()
                Button("Continue") {
                    if isForAll { KeyRing.shared.markSaved() }
                    Task { await done() }
                }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(!isSaved)
            }
        }
        .font(.system(size: 14)).frame(maxWidth: 620).padding(36)
    }
}

/// Where a recovery key is typed. Always two lines high, so all of it can be checked.
public struct KeyField: View {
    @Binding var text: String
    public init(text: Binding<String>) { _text = text }
    public var body: some View {
        TextField("Recovery key", text: $text, axis: .vertical).lineLimit(2, reservesSpace: true)
            .font(.system(size: 13, design: .monospaced)).textFieldStyle(.plain).autocorrectionDisabled()
            .padding(8).frame(maxWidth: .infinity, minHeight: 50, alignment: .topLeading)
            .background(.background.secondary, in: .rect(cornerRadius: 6)).overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.separator) }
    }
}
