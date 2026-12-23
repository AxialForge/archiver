import ArchiverKit
import CalendarCore
import Foundation

/// Where this archive finds things. In a demo all of it is inside the demo folder.
struct LaunchOptions: Sendable {
    static let current = LaunchOptions()
    let place = ArchivePlace(.calendar)
    var defaults: UserDefaults { place.defaults }
    var archiveFolder: URL { place.folder }
    func remember(folder: URL) { place.remember(folder) }
    var demo: URL? { place.demo }
    var exportFolder: URL? { StartOptions.current.exportFolder.map { URL(fileURLWithPath: $0) } }
    func key(_ name: String) -> String { name }

    func source(_ reads: Set<ItemContent.Kind>) throws -> CalendarSource {
        if let demo { return try DemoCalendar(file: demo.appendingPathComponent("calendar.json")) }
        return AppleCalendar(reads)
    }

    func isAllowed(_ kind: ItemContent.Kind) -> Bool { demo != nil || AppleCalendar.isAllowed(kind) }
    /// One of the two is enough to begin, once macOS has asked about both.
    var isAllowed: Bool { demo != nil || ItemContent.Kind.allCases.contains(where: AppleCalendar.isAllowed) && !ItemContent.Kind.allCases.contains(where: AppleCalendar.isUndecided) }

    func keyStore(_ id: String) -> KeyStore {
        if let demo = place.demo { return FileKeyStore(demo.appendingPathComponent("demo.key")) }
        return KeychainKeyStore(archiveID: id)
    }
}
