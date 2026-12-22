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

## Never change
- An existing `schema` step. Add a new one.
- The `…-archiver/v1/…` text in `MasterKey.derive`, or the recovery key format. `OneProcessTests` holds the values of the separate apps.
- The backup folder names, such as `Message Archiver Backup`.

## One process
- SQLCipher is started once, by `SQLiteStart`. Four engines starting it on their own could fail.
- Each archive has its own settings file, because all use the same setting names.
- Notification IDs start with the kind of archive.
- One lock for everything. One archive's recovery key never opens the window, because the others are behind it too.

## Continuing an old archive
`ArchivePlace` reads the old app's preferences to find its folder. Nothing opens until the user clicks. `KeychainKeyStore` first looks for its own item, then for the old app's, and keeps a copy. The old item and settings are never changed.
