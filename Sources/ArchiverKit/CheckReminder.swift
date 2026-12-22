import Foundation
import UserNotifications

/// One notification for each archive, always booked ahead. Each good check moves it forward, so it
/// appears when checks have stopped, even if this app is not running.
public struct CheckReminder: Sendable {
    public static let run = "run", snooze = "snooze"
    private static let category = "no-check"
    let kind: ArchiveKind
    public init(_ kind: ArchiveKind) { self.kind = kind }

    /// Made-up data gets its own reminder.
    private var id: String { kind.notificationID(StartOptions.current.demo == nil ? "no-check" : "no-check-demo") }
    private var center: UNUserNotificationCenter { .current() }

    /// Once, for all archives. Every call replaces the categories that were there.
    public static func register() {
        UNUserNotificationCenter.current().setNotificationCategories([UNNotificationCategory(identifier: category, actions: [
            UNNotificationAction(identifier: run, title: "Run now"),
            UNNotificationAction(identifier: snooze, title: "Remind me tomorrow"),
        ], intentIdentifiers: [])])
    }

    public func askPermission() async { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }
    public func isDenied() async -> Bool { await center.notificationSettings().authorizationStatus == .denied }

    /// The day the booked reminder will appear.
    public func booked() async -> Date? {
        let request = await center.pendingNotificationRequests().first { $0.identifier == id }
        return (request?.content.userInfo["fires"] as? Double).map(Date.init(timeIntervalSince1970:))
    }

    /// Replaces the booked reminder and clears one that is showing.
    public func book(lastCheck: Date, days: Int, now: Date = Date()) async {
        await book(at: max(lastCheck.addingTimeInterval(Double(days) * 86_400), now.addingTimeInterval(60)), lastCheck: lastCheck)
    }

    public func remindTomorrow(lastCheck: Date) async { await book(at: Date().addingTimeInterval(86_400), lastCheck: lastCheck) }

    private func book(at date: Date, lastCheck: Date) async {
        cancel()
        let days = max(1, Int((date.timeIntervalSince(lastCheck) / 86_400).rounded()))
        let content = UNMutableNotificationContent()
        content.title = "\(kind.title): " + (days == 1 ? "no check in a day" : "no check in \(days) days")
        content.body = kind.reminderText(lastCheck)
        content.sound = .default
        content.categoryIdentifier = Self.category
        content.userInfo = ["fires": date.timeIntervalSince1970]
        // A date, not a countdown, so time spent asleep counts.
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
    }

    public func cancel() {
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }
}
