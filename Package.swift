// swift-tools-version:5.9
import PackageDescription

/// Each archive has an engine (Core) and its screens (UI). They never import one another.
/// The app only knows the `ArchiveSection` that each UI hands it.
let archives = ["Messages", "Voicemail", "Contacts", "Notes", "Calendar"]

let package = Package(
    name: "Archiver",
    platforms: [.macOS("14.4")],
    targets: [
        .target(
            name: "CSQLCipher",
            exclude: ["LICENSE.md"],
            cSettings: [
                .define("SQLITE_HAS_CODEC"),
                .define("SQLITE_TEMP_STORE", to: "2"),
                .define("SQLITE_THREADSAFE", to: "1"),
                .define("SQLITE_ENABLE_FTS5"),
                .define("SQLITE_OMIT_LOAD_EXTENSION"),
                .define("SQLITE_EXTRA_INIT", to: "sqlcipher_extra_init"),
                .define("SQLITE_EXTRA_SHUTDOWN", to: "sqlcipher_extra_shutdown"),
                .define("HAVE_USLEEP", to: "1"),
                .define("HAVE_STDINT_H", to: "1"),
                .define("NDEBUG"),
                .define("SQLCIPHER_CRYPTO_CC"),
            ],
            linkerSettings: [.linkedFramework("Security"), .linkedFramework("Foundation")]
        ),
        // Rules and small tools that all engines share. No screens.
        .target(name: "ArchiverBase", dependencies: ["CSQLCipher"]),
        // What all screens share: the lock, the theme, reminders, settings.
        .target(name: "ArchiverKit", dependencies: ["ArchiverBase"]),
        .executableTarget(name: "ArchiverApp", dependencies: ["ArchiverKit"] + archives.map { .init(stringLiteral: $0 + "UI") } + ["InsightsUI", "VoicemailCore"]),
        // Not an archive: it connects what the archives hand it, and stores nothing of theirs.
        .target(name: "InsightsCore", dependencies: ["ArchiverBase"]),
        .target(name: "InsightsUI", dependencies: ["InsightsCore", "ArchiverKit"]),
        .testTarget(name: "InsightsCoreTests", dependencies: ["InsightsCore"]),

        // Made-up data for tests and for trying the app. No real data belongs in this repo.
        .target(name: "MessagesTestSupport", dependencies: ["MessagesCore"]),
        .target(name: "NotesTestSupport", dependencies: ["NotesCore"]),
        .target(name: "MadeUpVoicemail", dependencies: ["VoicemailCore"]),
        .executableTarget(name: "make-messages", dependencies: ["MessagesTestSupport"]),
        .executableTarget(name: "make-notes", dependencies: ["NotesTestSupport"]),
        .executableTarget(name: "make-voicemail", dependencies: ["MadeUpVoicemail"]),
        .executableTarget(name: "make-contacts", dependencies: ["ContactsCore"]),
        .executableTarget(name: "make-calendar", dependencies: ["CalendarCore"]),

        .testTarget(name: "ArchiverBaseTests", dependencies: ["ArchiverBase", "ArchiverKit", "MessagesCore", "VoicemailCore", "ContactsCore", "NotesCore", "CalendarCore"]),
        .testTarget(name: "MessagesCoreTests", dependencies: ["MessagesCore", "MessagesTestSupport"]),
        .testTarget(name: "NotesCoreTests", dependencies: ["NotesCore", "NotesTestSupport"], resources: [.copy("Apple")]),
        .testTarget(name: "VoicemailCoreTests", dependencies: ["VoicemailCore", "MadeUpVoicemail"]),
        .testTarget(name: "ContactsCoreTests", dependencies: ["ContactsCore"]),
        .testTarget(name: "CalendarCoreTests", dependencies: ["CalendarCore"]),
    ] + archives.flatMap { name -> [Target] in [
        .target(name: name + "Core", dependencies: ["ArchiverBase", "CSQLCipher"]),
        .target(name: name + "UI", dependencies: [.init(stringLiteral: name + "Core"), "ArchiverKit"]),
    ] }
)
