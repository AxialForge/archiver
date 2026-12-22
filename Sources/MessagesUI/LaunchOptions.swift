import ArchiverKit
import MessagesCore
import Foundation

/// Where this archive finds things. In a demo all of it is inside the demo folder.
struct LaunchOptions: Sendable {
    static let current = LaunchOptions()
    let place = ArchivePlace(.messages)
    var defaults: UserDefaults { place.defaults }
    var archiveFolder: URL { place.folder }
    func remember(folder: URL) { place.remember(folder) }
    var exportFolder: String? { StartOptions.current.exportFolder }
    var home: String? { place.demo?.appendingPathComponent("home").path }
    var sources: SourcePaths { home.map { SourcePaths(home: $0) } ?? SourcePaths() }

    func keyStore(_ id: String) -> KeyStore {
        if let demo = place.demo { return FileKeyStore(demo.appendingPathComponent("demo.key")) }
        return KeychainKeyStore(archiveID: id)
    }
}
