# How it works inside

```
ArchiverApp                 home screen, menu bar, window, lock screen, app settings
 ├─ MessagesUI  VoicemailUI  ContactsUI  NotesUI       the screens of each archive
 │      └─ ArchiverKit      ArchiveSection, ArchiveLock, ArchivePlace, reminders, theme
 └─ MessagesCore VoicemailCore ContactsCore NotesCore  read, encrypt, search, export, back up
        └─ ArchiverBase     schedule and lock rules, SQLite start
               └─ CSQLCipher
```

**`ArchiveSection`** is all the app knows of an archive. A fifth one means a Core, a UI, a case in `ArchiveKind`, and a line in `ShellModel`.

**The engines stay apart on purpose.** They look alike, since they come from one app, but each has its own database format, and real archives depend on them. Move something to `ArchiverBase` only if it is the same in all four and does not touch what is on disk.

## Insights
Not an archive. Each section hands out an `InsightFeed`: who, when and which way, never the text of a message. `InsightsCore` matches the addresses to people and counts, with no screens and no database, so all of it can be tested. `People.init` is where matches are decided. Its order matters, and its rule is that unknown is better than wrong.

## Search and summaries
`find` and `activity` in `ArchiveSection`. `find` returns `FoundItem`s, and the applet gets its own back in `reveal`. The search field stays one view on Home while results replace the page below it. A second field would lose what is being typed.

## Calls
`CallsApplet` gives calls their own card, screens and search results. The data stays in the archive of Messages: splitting it would mean converting real archives, and chats show their calls too. Switching between the two screens must not close the section (`ShellModel.owner`).

## Restore test
`BackupModel.rehearse` restores the newest point into a temporary folder. The key has to come from the file next to the backup (`KeyRing.backupKey`), as on a new Mac. Stopped, unplugged or no room is no result. A good one also counts as a check of the whole restore point.

## Words in files
`WordsIndex` maps a file's SHA-256 to its words, in a sealed file outside the archives. It can always be made again, so it is not backed up and needs no archive format. `WordsModel` reads one file at a time, pictures first.

## Service numbers
`ServiceSorter` works out who an automatic sender is and what for, from its latest texts, each time the lists are read. Only the owner's corrections are stored (`ServiceFixes`, a sealed file outside the archive), so its rules can change freely. Names are claims made by the sender: show the number with them, and never name spam.

## Never change
- An existing `schema` step. Add a new one.
- The `…-archiver/v1/…` text in `MasterKey.derive`, or the recovery key format. `OneProcessTests` holds the values of the separate apps.
- The backup folder names, such as `Message Archiver Backup`.

## The one recovery key
`KeyFile` (format) and `KeyRing` (state). The archives are not involved: each still has its own random key, and the file only holds those, sealed with the recovery key. That is why taking over an old archive changes nothing in it, and why its old key goes on working.
- The file is never replaced while the Keychain lacks its key. `startOver` moves it aside.
- The name has the start of its ID, so two Macs can share a drive.
- Entries are never removed. An old backup may need them.

**Security levels.** The archives are always encrypted, at every level. Without full encryption the key file holds the same keys openly (`format` 2, `plain`). So changing the level rewrites one small file, not gigabytes, and one file name means a switch replaces the old one. `SecurityLevel.set` asks the owner on the way down. An open file also mends a Keychain that lost a key.

## Storage
`ArchivePlace.storage` is where an archive belongs. `settle` brings one from elsewhere with a single rename, before anything has it open, and never replaces anything or crosses disks. The test build has its own support folder and refuses to start without `--demo`, since it shares the Keychain.

## Backups
Everything in a place is in one folder, `BackupLayout.name`. Sets that lie directly in the place are from before, and move in at the next backup. Restoring looks in both.

`BackupPlaces` is the shared list. Each engine keeps its own folder, history and restore points there, and `follow` keeps its list in step. `BackupTurn` lets one run at a time. Copies are read back when they are written; `verify` reads everything; `repairs` copies anew what `verify` found, and only then sets the bad files aside.

Two Macs can share a backup after a restore. `Snapshot.mac` says who made a restore point, and each thins out only its own.

Nothing in a backup is replaced before the archive's own copy has been read, since that may be the damaged one. A drive that is gone (`unreachable`) is never treated as damage, and must stop a restore.

A damaged database looks exactly like a wrong key. Compare the checksum before blaming the key.

## One process
- SQLCipher is started once, by `SQLiteStart`. Four engines starting it on their own could fail.
- Each archive has its own settings file, because all use the same setting names.
- Notification IDs start with the kind of archive.
- One lock for everything. One archive's recovery key never opens the window, because the others are behind it too.

## Continuing an old archive
`ArchivePlace` reads the old app's preferences to find its folder. Nothing opens until the user clicks. `KeychainKeyStore` first looks for its own item, then for the old app's, and keeps a copy. The old item and settings are never changed.
