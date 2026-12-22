import ArchiverKit
import ContactsCore
import Foundation

/// Where this archive finds things. In a demo all of it is inside the demo folder.
struct LaunchOptions: Sendable {
    static let current = LaunchOptions()
    let place = ArchivePlace(.contacts)
    var defaults: UserDefaults { place.defaults }
    var archiveFolder: URL { place.folder }
    func remember(folder: URL) { place.remember(folder) }
    var demo: URL? { place.demo }
    var exportFolder: URL? { StartOptions.current.exportFolder.map { URL(fileURLWithPath: $0) } }
    func key(_ name: String) -> String { name }

    func source() throws -> ContactsSource {
        if let demo { return try DemoContacts(file: demo.appendingPathComponent("contacts.json")) }
        return AppleContacts()
    }

    var isAllowed: Bool { demo != nil || AppleContacts.isAllowed }

    func keyStore(_ id: String) -> KeyStore {
        if let demo = place.demo { return FileKeyStore(demo.appendingPathComponent("demo.key")) }
        return KeychainKeyStore(archiveID: id)
    }
}
