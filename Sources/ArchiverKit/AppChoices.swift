import AppKit
import Observation
import ServiceManagement
import SwiftUI

public enum AppVersion {
    public static let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
}

public enum Theme: String, CaseIterable, Identifiable {
    case system, light, dark
    public var id: Self { self }
    public var name: LocalizedStringKey {
        switch self {
        case .system: "Match macOS"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
    @MainActor public func apply() {
        NSApp.appearance = switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// The choices that are not about one archive.
@MainActor @Observable
public final class AppChoices {
    public static let shared = AppChoices()
    @ObservationIgnored private let defaults = StartOptions.current.defaults("app")
    public var theme: Theme { didSet { defaults.set(theme.rawValue, forKey: "theme"); theme.apply() } }
    init() { theme = defaults.string(forKey: "theme").flatMap(Theme.init) ?? .system }
}

@MainActor public enum LoginItem {
    /// The demo never starts at login.
    public static var isReal: Bool { StartOptions.current.demo == nil }
    public static var isOn: Bool { isReal && SMAppService.mainApp.status == .enabled }

    /// Returns what went wrong, if anything.
    @discardableResult public static func set(_ on: Bool) -> String? {
        guard isReal else { return nil }
        do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() } catch { return error.localizedDescription }
        return SMAppService.mainApp.status == .requiresApproval ? "Allow Archiver in System Settings > General > Login Items." : nil
    }
}
