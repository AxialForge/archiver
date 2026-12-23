import ArchiverBase
import Foundation
import SwiftUI

extension ArchiveKind {
    /// What it keeps, said the same way everywhere: in the welcome, in setup and in the guide.
    public var keeps: [String] {
        switch self {
        case .messages: ["Every text and iMessage, with photos and files", "Messages you delete, unsend or edit after it has seen them", "Your call log"]
        case .voicemail: ["Every recording in the Phone app", "Transcripts, also for voicemails that came without one", "Voicemails you or your carrier delete later"]
        case .contacts: ["Every card, with its photo", "Each earlier number, address and name", "People you delete"]
        case .notes: ["Every note, with its earlier versions", "Pictures, scans and drawings", "Voice Memos"]
        case .calendar: ["Every event and reminder", "Each earlier time, place and title", "What you or others delete"]
        }
    }
    /// Which of Apple's apps it reads.
    public var source: String {
        switch self {
        case .messages: "Messages"
        case .voicemail: "Phone"
        case .contacts: "Contacts"
        case .notes: "Notes and Voice Memos"
        case .calendar: "Calendar and Reminders"
        }
    }
    /// What should be right in Apple's app before the first check.
    public var tip: String {
        switch self {
        case .messages: "Turn on Messages in iCloud on your iPhone and this Mac, so the full history is here."
        case .voicemail: "Your voicemails have to show up in the Mac's Phone app. If not, turn on Phone & FaceTime in iCloud on your iPhone."
        case .contacts: "History starts at the first check. What changed before that cannot be found."
        case .notes: "Open Notes and Voice Memos once, so that everything from iCloud is on this Mac."
        case .calendar: "History starts at the first check. Open Calendar once before it, so that every account is on this Mac."
        }
    }
    public var needsFullDiskAccess: Bool { self != .contacts && self != .calendar }
}

public enum MacAccess {
    /// Opens and closes a file that only programs with Full Disk Access may open. Nothing is read from it.
    public static var hasFullDisk: Bool {
        if StartOptions.current.demo != nil { return true }
        let file = Darwin.open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        if file >= 0 { close(file); return true }
        return errno != EPERM && errno != EACCES // a missing file proves nothing
    }
    public static let fullDiskSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
    public static let contactsSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts")!
    /// Opened from the disk image, or run by macOS from a hidden copy because it was never moved.
    public static let mustMove = ["/Volumes/", "/AppTranslocation/"].contains { Bundle.main.bundlePath.contains($0) }
}

/// A year of something, by month, and how much of it is from the last seven days.
public struct Activity: Equatable, Sendable {
    /// Twelve, oldest first. The last one is this month.
    public let months: [Int]
    public let week: Int
    public var isEmpty: Bool { months.allSatisfy { $0 == 0 } }

    /// The start of the oldest month, in Unix milliseconds. Nothing older is needed.
    public static func since(_ now: Date = Date(), _ c: Calendar = .current) -> Int64 {
        let first = c.date(byAdding: .month, value: -11, to: now).flatMap { c.dateInterval(of: .month, for: $0)?.start } ?? now
        return Int64(first.timeIntervalSince1970 * 1000)
    }

    public init(_ times: [Int64], now: Date = Date(), calendar c: Calendar = .current) {
        let starts = (0..<12).reversed().compactMap { c.date(byAdding: .month, value: -$0, to: now).flatMap { c.dateInterval(of: .month, for: $0)?.start } }.map { Int64($0.timeIntervalSince1970 * 1000) }
        let end = Int64(now.timeIntervalSince1970 * 1000), weekStart = end - 7 * 86_400_000
        var months = Array(repeating: 0, count: 12), week = 0
        for t in times where t <= end {
            if t > weekStart { week += 1 }
            if let i = starts.lastIndex(where: { $0 <= t }) { months[i] += 1 }
        }
        (self.months, self.week) = (months, week)
    }
}

/// One thing the search found, in any applet.
public struct FoundItem: Identifiable, Equatable, Sendable {
    public let id: String, applet: ArchiveKind, symbol: String, title: String, detail: String, date: Date?
    /// Finds it again in its applet.
    public let kind: InsightFeed.Kind?, ref: Int64, token: String?
    public init(_ applet: ArchiveKind, _ id: String, symbol: String, title: String, detail: String, date: Date?, kind: InsightFeed.Kind? = nil, ref: Int64, token: String? = nil) {
        (self.id, self.applet, self.symbol, self.title, self.detail, self.date, self.kind, self.ref, self.token) = ("\(applet.rawValue) \(id)", applet, symbol, title, detail, date, kind, ref, token)
    }
}

/// How an applet is switched on. One page, the same for all.
public struct AppletSetup: View {
    let kind: ArchiveKind, place: ArchivePlace, canTakeOver: Bool, isAllowed: () -> Bool, allow: () async -> Void, start: () async -> Void, restore: () -> Void
    @State private var allowed = false
    @State private var isStarting = false

    public init(kind: ArchiveKind, place: ArchivePlace, canTakeOver: Bool, isAllowed: @escaping () -> Bool, allow: @escaping () async -> Void, start: @escaping () async -> Void, restore: @escaping () -> Void) {
        (self.kind, self.place, self.canTakeOver, self.isAllowed, self.allow, self.start, self.restore) = (kind, place, canTakeOver, isAllowed, allow, start, restore)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                AppletIcon(kind: kind, size: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title).font(.system(size: 26, weight: .bold)).accessibilityAddTraits(.isHeader)
                    Text("Reads \(kind.source) and never changes it.").foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                ForEach(kind.keeps, id: \.self) { Label($0, systemImage: "checkmark").labelStyle(PointStyle(color: kind.tint)) }
                Divider().padding(.vertical, 2)
                Label(kind.tip, systemImage: "lightbulb").labelStyle(PointStyle(color: .secondary)).foregroundStyle(.secondary)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
            if canTakeOver { TakeOverNote(place: place) }
            if MacAccess.mustMove {
                Label("Move Archiver to your Applications folder first, then open it from there.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            AccessRow(kind: kind, allowed: allowed, allow: { Task { await allow(); allowed = isAllowed() } })
            HStack {
                Button("Restore from a backup…", action: restore).buttonStyle(.link).disabled(MacAccess.mustMove)
                Spacer()
                Button(canTakeOver ? "Continue This Archive" : "Turn On \(kind.title)") {
                    isStarting = true
                    Task { await start(); isStarting = false }
                }
                .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                .disabled(!allowed || isStarting || MacAccess.mustMove || canTakeOver && place.isOldAppRunning)
            }
        }
        .font(.system(size: 14)).frame(maxWidth: 560).padding(36)
        .task {
            // Notices the permission as soon as macOS grants it.
            while !Task.isCancelled { allowed = isAllowed(); try? await Task.sleep(for: .seconds(2)) }
        }
    }
}

public struct AccessRow: View {
    let kind: ArchiveKind?, allowed: Bool, allow: () -> Void
    /// `kind` nil: Full Disk Access for several applets together.
    public init(kind: ArchiveKind?, allowed: Bool, allow: @escaping () -> Void) { (self.kind, self.allowed, self.allow) = (kind, allowed, allow) }
    public var body: some View {
        let isDisk = kind?.needsFullDiskAccess ?? true
        HStack(spacing: 14) {
            Image(systemName: allowed ? "checkmark.circle.fill" : isDisk ? "externaldrive.badge.person.crop" : kind == .calendar ? "calendar" : "person.crop.circle").font(.title2).foregroundStyle(allowed ? .green : .secondary).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(isDisk ? "Full Disk Access" : "Access to \(kind?.source ?? "")").fontWeight(.semibold)
                Text(allowed ? "Allowed." : isDisk ? "macOS keeps messages, voicemail and notes behind this one switch. Turn on Archiver in the list. If macOS asks, let it quit and reopen Archiver: it continues here." : kind == .calendar ? "macOS asks you twice, once for each." : "macOS asks you once.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if !allowed { Button(isDisk ? "Open System Settings" : "Allow…", action: allow).controlSize(.large) }
        }
        .padding(14).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12)).accessibilityElement(children: .contain)
    }
}

public struct AppletIcon: View {
    let symbol: String, tint: Color, size: CGFloat
    public init(kind: ArchiveKind, size: CGFloat) { self.init(symbol: kind.symbol, tint: kind.tint, size: size) }
    public init(symbol: String, tint: Color, size: CGFloat) { (self.symbol, self.tint, self.size) = (symbol, tint, size) }
    public var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.44, weight: .medium)).foregroundStyle(.white)
            .frame(width: size, height: size).background(tint.gradient, in: .rect(cornerRadius: size * 0.24)).accessibilityHidden(true)
    }
}

public struct PointStyle: LabelStyle {
    let color: Color
    public init(color: Color) { self.color = color }
    public func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            configuration.icon.font(.callout.weight(.bold)).foregroundStyle(color).frame(width: 18)
            configuration.title.fixedSize(horizontal: false, vertical: true)
        }
    }
}
