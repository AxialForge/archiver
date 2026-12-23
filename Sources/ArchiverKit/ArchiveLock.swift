import ArchiverBase
import Foundation
import LocalAuthentication
import Observation
import Security

/// Locks the window, for all archives together. The archive files have their own protection: encryption, with the keys in the Keychain.
@MainActor @Observable
public final class ArchiveLock {
    public static let shared = ArchiveLock()

    public private(set) var isLocked: Bool
    public private(set) var rule: LockRule
    public private(set) var isAsking = false
    /// False if the account has no password: then there is nothing to ask for.
    public private(set) var isAvailable = true

    @ObservationIgnored private var onLock: [() -> Void] = []
    @ObservationIgnored private var context: LAContext?
    @ObservationIgnored private var lastUse = ProcessInfo.processInfo.systemUptime
    @ObservationIgnored private var watch: Task<Void, Never>?

    init() {
        let rule = LockSetting.load()
        self.rule = rule
        isLocked = rule.locks(on: .launched)
        isAvailable = Self.hasPassword
        if !isAvailable { isLocked = false }
        watchIdleTime()
    }

    /// Every archive drops what it has read when this happens.
    public func whenLocked(_ action: @escaping () -> Void) { onLock.append(action) }

    public var hasTouchID: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) }

    private static var hasPassword: Bool {
        var problem: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &problem) || problem?.code != LAError.passcodeNotSet.rawValue
    }

    // MARK: Locking

    public func handle(_ event: LockRule.Event) { if rule.locks(on: event) { lockNow() } }

    public func lockNow() {
        cancel()
        isAvailable = Self.hasPassword
        guard !isLocked, isAvailable else { return }
        isLocked = true
        watch?.cancel()
        onLock.forEach { $0() }
    }

    /// The user did something in the window.
    public func noteUse() { lastUse = ProcessInfo.processInfo.systemUptime }

    /// Uptime, not the clock, so changing the time does not keep it open. Uptime stops during sleep, but sleep locks.
    private func watchIdleTime() {
        watch?.cancel()
        guard !isLocked, let limit = rule.idleLimit else { return }
        watch = Task { [weak self] in
            while !Task.isCancelled {
                guard let left = self.map({ limit - (ProcessInfo.processInfo.systemUptime - $0.lastUse) }) else { return }
                if left <= 0 { self?.lockNow(); return }
                try? await Task.sleep(for: .seconds(left + 0.1))
            }
        }
    }

    // MARK: Unlocking

    public func unlock(passwordOnly: Bool = false) async -> Bool {
        guard isLocked, await confirm("open your archives", passwordOnly: passwordOnly) else { return false }
        openWithoutAsking()
        return true
    }

    /// Only for a Mac without any archive yet. One archive's recovery key must not open the others.
    public func openWithoutAsking() {
        isLocked = false
        noteUse()
        watchIdleTime()
    }

    /// Takes away a question that is on screen.
    public func cancel() { context?.invalidate() }

    /// Asks for Touch ID or the Mac password. macOS shows "Archiver is trying to <reason>".
    public func confirm(_ reason: String, passwordOnly: Bool = false) async -> Bool {
        guard !isAsking else { return false }
        if StartOptions.current.demo != nil { return true }
        let context = LAContext()
        self.context = context
        isAsking = true
        defer { isAsking = false; self.context = nil }
        do {
            if passwordOnly, let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .devicePasscode, nil) {
                return try await context.evaluateAccessControl(access, operation: .useItem, localizedReason: reason)
            }
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch { return false }
    }

    /// An export is not encrypted, so it needs the owner, also while the window is open.
    public func confirmExport() async -> Bool { !isAvailable || rule == .never ? true : await confirm("make an unencrypted copy") }

    // MARK: The setting

    /// Without asking. For `SecurityLevel`, which asks by itself. Returns false if it could not be saved.
    func set(_ new: LockRule) -> Bool {
        guard new != rule else { return true }
        guard LockSetting.save(new) else { return false }
        rule = new
        noteUse()
        watchIdleTime()
        return true
    }

    /// For the picker in Settings. A looser choice takes effect once the owner confirms it.
    public var chosenRule: LockRule {
        get { rule }
        set {
            guard newValue != rule else { return }
            Task {
                if newValue.isLooser(than: rule) { guard await confirm("change when the archives lock") else { return } }
                guard LockSetting.save(newValue) else { return }
                rule = newValue
                noteUse()
                watchIdleTime()
            }
        }
    }
}

/// Kept in the Keychain, where other programs cannot quietly change it, unlike a preference.
/// Deleting it only brings back the default, which locks.
private enum LockSetting {
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                               kSecAttrService as String: "archiver.lock", kSecAttrAccount as String: "rule"]
    private static let demoKey = "lockRule"
    /// The demo never touches the Keychain. Real archives always use the real setting.
    private static var demo: UserDefaults? { StartOptions.current.demo == nil ? nil : StartOptions.current.defaults("app") }

    static func load() -> LockRule {
        if let demo { return LockRule(stored: demo.string(forKey: demoKey)) }
        var q = query, item: CFTypeRef?
        q[kSecReturnData as String] = true
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return LockRule(stored: nil) }
        return LockRule(stored: String(data: data, encoding: .utf8))
    }

    static func save(_ rule: LockRule) -> Bool {
        if let demo { demo.set(rule.rawValue, forKey: demoKey); return true }
        let value = [kSecValueData as String: Data(rule.rawValue.utf8)]
        let status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        return SecItemAdd(query.merging(value) { $1 }.merging([kSecAttrLabel as String: "Archiver lock setting"]) { $1 } as CFDictionary, nil) == errSecSuccess
    }
}
