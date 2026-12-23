import ArchiverKit
import AppKit
import CalendarCore
import Foundation
import Observation
import SwiftUI

/// The user's choices. Saved as they are made.
@MainActor @Observable
final class AppSettings {
    enum Interval: Int, CaseIterable, Identifiable {
        case quarterHour = 900, fiveMinutes = 300, hour = 3600, day = 86_400, never = 0
        var id: Self { self }
        var name: String {
            switch self {
            case .quarterHour: "Every 15 minutes"
            case .fiveMinutes: "Every 5 minutes"
            case .hour: "Every hour"
            case .day: "Once a day"
            case .never: "Only when I ask"
            }
        }
    }

    var interval: Interval { didSet { options.defaults.set(interval.rawValue, forKey: options.key("checkInterval")) } }
    /// Stops automatic checks. Check Now still works.
    var isPaused: Bool { didSet { options.defaults.set(isPaused, forKey: options.key("checksPaused")) } }
    /// What to read. One that is off keeps what is archived of it.
    var readsEvents: Bool { didSet { options.defaults.set(readsEvents, forKey: options.key("readsEvents")) } }
    var readsReminders: Bool { didSet { options.defaults.set(readsReminders, forKey: options.key("readsReminders")) } }
    var reads: Set<ItemContent.Kind> { Set((readsEvents ? [.event] : []) + (readsReminders ? [.reminder] : [])) }
    /// 0 means never.
    var reminderDays: Int { didSet { options.defaults.set(reminderDays, forKey: options.key("reminderDays")) } }

    var schedule: CheckSchedule { CheckSchedule(interval: interval == .never ? nil : TimeInterval(interval.rawValue), isPaused: isPaused) }

    @ObservationIgnored private let options: LaunchOptions

    init(options: LaunchOptions) {
        self.options = options
        let d = options.defaults
        interval = (d.object(forKey: options.key("checkInterval")) as? Int).flatMap(Interval.init) ?? .quarterHour
        readsEvents = d.object(forKey: options.key("readsEvents")) as? Bool ?? true
        readsReminders = d.object(forKey: options.key("readsReminders")) as? Bool ?? true
        isPaused = d.bool(forKey: options.key("checksPaused"))
        reminderDays = d.object(forKey: options.key("reminderDays")) as? Int ?? 3
    }
}
