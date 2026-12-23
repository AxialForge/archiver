import SwiftUI

/// Calls have their own card, screens and search results, but no archive of their own: they are read, checked and backed
/// up together with Messages. Splitting the archive would mean converting real ones, and chats show their calls too.
@MainActor
public protocol CallsApplet: ArchiveSection {
    var callFacts: [SectionFact] { get }
    func callActivity() async -> Activity?
    func latestCall() async -> LatestItem?
    func findCalls(_ text: String, limit: Int) async -> [FoundItem]
    func revealCall(_ ref: Int64)
    var callScreens: AnyView { get }
}

public enum CallsLook {
    public static let title = "Calls", symbol = "phone.fill", tint = Color.teal
}

/// Jumps between applets that a screen of one of them offers. The app fills these in.
@MainActor public enum AppRoutes {
    public static var openBackups: () -> Void = {}
    public static var openCalls: () -> Void = {}
    public static var openMessages: () -> Void = {}
    public static var openSettings: () -> Void = {}
}

/// Names of people who are no longer in Contacts, by number or email. Only the Contacts applet still knows them.
/// They are for showing a name. They do not make anyone a known sender.
@MainActor public enum PastNames {
    public static var load: () async -> [String: String] = { [:] }
}

/// Under the security part of each applet's settings. At the lower levels there is no key to keep.
public struct KeyFootnote: View {
    public init() {}
    public var body: some View {
        Text(SecurityLevel.current == .full
             ? "Archiver's recovery key opens this archive too, so you only need to keep that one. Security for all applets is in Archiver's settings."
             : "Your security level needs no key. Security for all applets is in Archiver's settings.")
            .foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
    }
}
