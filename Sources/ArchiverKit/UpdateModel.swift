import ArchiverBase
import Foundation
import Observation

/// Looks for a new version once a day, only if the user turned it on. It sends nothing but the request itself.
@MainActor @Observable
public final class UpdateModel {
    public var isOn: Bool {
        didSet {
            defaults.set(isOn, forKey: "looksForVersions")
            if isOn { Task { await look() } } else { (found, problem) = (nil, nil); defaults.removeObject(forKey: "foundVersion") }
        }
    }
    public private(set) var found: NewVersion?
    public private(set) var lastLook: Date?
    public private(set) var problem: String?
    public private(set) var isLooking = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let options = StartOptions.current

    public init() {
        defaults = StartOptions.current.defaults("app")
        isOn = defaults.bool(forKey: "looksForVersions")
        lastLook = defaults.object(forKey: "lastVersionLook") as? Date
        // It may have been installed since.
        if isOn, let saved = defaults.data(forKey: "foundVersion") { found = NewVersion.read(saved, current: AppVersion.current) }
    }

    public func lookIfDue() {
        guard isOn, !isLooking, lastLook.map({ $0 > Date() || Date().timeIntervalSince($0) > 86_400 }) ?? true else { return }
        Task { await look() }
    }

    private func look() async {
        guard isOn, !isLooking else { return }
        isLooking = true
        defer { isLooking = false }
        lastLook = Date()
        defaults.set(lastLook, forKey: "lastVersionLook")
        do {
            let data: Data
            if options.demo == nil {
                // Ephemeral: no cookies, no cache, nothing kept between requests.
                var request = URLRequest(url: NewVersion.source, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
                request.setValue("Archiver", forHTTPHeaderField: "User-Agent")
                let (body, response) = try await URLSession(configuration: .ephemeral).data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { problem = "GitHub did not answer as expected. The app tries again tomorrow."; return }
                data = body
            } else {
                // A test on made-up data never goes online.
                guard let file = options.releaseInfo else { return }
                data = try Data(contentsOf: URL(fileURLWithPath: file))
            }
            guard isOn else { return }
            problem = nil
            found = NewVersion.read(data, current: AppVersion.current)
            if found != nil { defaults.set(data, forKey: "foundVersion") } else { defaults.removeObject(forKey: "foundVersion") }
        } catch { problem = "Could not reach GitHub. The app tries again tomorrow." }
    }
}
