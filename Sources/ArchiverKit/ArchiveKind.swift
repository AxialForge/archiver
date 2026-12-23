import Foundation
import SwiftUI

public enum ArchiveKind: String, CaseIterable, Identifiable, Sendable {
    case messages, voicemail, contacts, notes, calendar
    public var id: Self { self }

    public var title: String {
        switch self {
        case .messages: "Messages"
        case .voicemail: "Voicemail"
        case .contacts: "Contacts"
        case .notes: "Notes"
        case .calendar: "Calendar"
        }
    }
    public var summary: String {
        switch self {
        case .messages: "Chats, photos, files and the call log"
        case .voicemail: "Recordings and their transcripts"
        case .contacts: "Every card, with its earlier versions"
        case .notes: "Notes with their history, and Voice Memos"
        case .calendar: "Events and reminders, with their earlier versions"
        }
    }
    public var symbol: String {
        switch self {
        case .messages: "bubble.left.and.bubble.right.fill"
        case .voicemail: "recordingtape"
        case .contacts: "person.crop.rectangle.stack.fill"
        case .notes: "note.text"
        case .calendar: "calendar"
        }
    }
    public var tint: Color {
        switch self {
        case .messages: .green
        case .voicemail: .blue
        case .contacts: .brown
        case .notes: .orange
        case .calendar: .red
        }
    }

    // MARK: The app of its own that this archive had before. Calendar never had one.

    public var oldName: String {
        switch self {
        case .messages: "Message Archiver"
        case .voicemail: "Voicemail Archiver"
        case .contacts: "Contacts Archiver"
        case .notes: "Notes Archiver"
        case .calendar: "Calendar Archiver"
        }
    }
    public var oldBundleID: String? {
        switch self {
        case .messages: "io.github.axialforge.message-archiver"
        case .voicemail: "io.github.axialforge.voicemail-archiver"
        case .contacts: "io.github.axialforge.contacts-archiver"
        case .notes: "io.github.axialforge.notes-archiver"
        case .calendar: nil
        }
    }
    /// The same places the separate apps use.
    var usualFolder: URL? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        return switch self {
        case .messages: home.appendingPathComponent("Message Archive")
        case .voicemail: home.appendingPathComponent("Voicemail Archive")
        case .contacts: URL.applicationSupportDirectory.appendingPathComponent("Contacts Archiver/Contacts Archive")
        case .notes: home.appendingPathComponent("Notes Archive")
        case .calendar: nil
        }
    }

    // MARK: Notifications

    var reminderText: (Date) -> String {
        let kind = self
        return { last in
            let day = last.formatted(.dateTime.month(.abbreviated).day())
            return switch kind {
            case .messages: "Messages since \(day) are not archived yet. Run a check before deleting any."
            case .voicemail: "Voicemails since \(day) are not archived yet. Run a check before deleting any."
            case .contacts: "Changes to your contacts since \(day) may not be archived. Run a check to catch up."
            case .notes: "Changes to your notes since \(day) are not archived."
            case .calendar: "Changes to your calendar and reminders since \(day) may not be archived. Run a check to catch up."
            }
        }
    }
    /// Notification IDs start with the kind, so an answer finds its archive.
    public func notificationID(_ name: String) -> String { "\(rawValue).\(name)" }
    public init?(notificationID: String) { self.init(rawValue: String(notificationID.prefix { $0 != "." })) }
}
