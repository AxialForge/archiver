import Foundation

/// A practice run of a restore: everything is brought back into a temporary folder with only what lies in the backup
/// and the recovery key, compared with what the restore point says, and thrown away again.
public struct Rehearsal: Equatable, Sendable {
    /// Nil if it worked.
    public let problem: String?
    /// How many messages, notes and so on came back.
    public let items: Int
    public init(items: Int, problem: String? = nil) { (self.items, self.problem) = (items, problem) }

    /// What counts as a good result. Files that were already missing when the backup was made are not its fault.
    public static func judge(items: Int, expected: Int, lost: Int, missing: Int) -> Rehearsal {
        if items != expected { return Rehearsal(items: items, problem: "Only \(items.formatted()) of \(expected.formatted()) came back.") }
        if lost > missing { return Rehearsal(items: items, problem: "\((lost - missing).formatted()) \(lost - missing == 1 ? "file" : "files") did not come back.") }
        return Rehearsal(items: items)
    }

    public static func folder() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("Archiver-restore-test-" + UUID().uuidString) }
    /// One that a crash or a power cut left behind.
    public static func removeLeftovers() {
        let temp = FileManager.default.temporaryDirectory
        for name in (try? FileManager.default.contentsOfDirectory(atPath: temp.path)) ?? [] where name.hasPrefix("Archiver-restore-test-") { try? FileManager.default.removeItem(at: temp.appendingPathComponent(name)) }
    }
    /// It needs as much room as the archive itself for a moment.
    public static func hasRoom(for bytes: Int64) -> Bool {
        let free = (try? FileManager.default.temporaryDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
        return free > bytes + bytes / 5 + 1_000_000_000
    }
}

/// When a place was last tested, and how it went.
public struct RehearsalRecord: Codable, Equatable, Sendable {
    public let at: Date, problem: String?
    public init(at: Date, problem: String?) { (self.at, self.problem) = (at, problem) }

    /// Once a month. One that failed is tried again the next day, since the next backup may have repaired it.
    public static func isDue(_ last: RehearsalRecord?, lastBackup: Date?, now: Date = Date()) -> Bool {
        guard let lastBackup else { return false }
        guard let last else { return true }
        return last.problem == nil ? now.timeIntervalSince(last.at) > 30 * 86_400 : now.timeIntervalSince(last.at) > 86_400 && lastBackup > last.at
    }
}
