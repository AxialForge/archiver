# Archiver

<img src="docs/images/icon.png" width="96" align="right" alt="Archiver icon">

Archiver keeps **permanent copies of what your Mac's apps let go of**: messages, calls, voicemails, contacts, notes and your calendar. One app, one home screen, one lock. Everything stays on your Mac.

![The home screen](docs/images/home.jpg)

> **This is a beta.** Keep a backup of each archive before you delete anything from Apple's apps.

## Download
Get the `.dmg` from the [latest release](https://github.com/AxialForge/archiver/releases/latest), open it, and drag **Archiver** to **Applications**. It is signed and notarized by Apple. See what it does on [the website](https://axialforge.github.io/archiver/).

**Only want one part?** Each is also an app of its own: [Message Archiver](https://github.com/AxialForge/message-archiver), [Voicemail Archiver](https://github.com/AxialForge/voicemail-archiver), [Contacts Archiver](https://github.com/AxialForge/contacts-archiver) and [Notes Archiver](https://github.com/AxialForge/notes-archiver).

## The applets
| | Keeps |
| --- | --- |
| **Messages** | iMessage, SMS and RCS chats with photos and files, deleted and edited messages it saw in time, and who joined or left a group |
| **Calls** | Phone and FaceTime calls, long after macOS forgets them |
| **Voicemail** | Every recording from the Mac's Phone app, with transcripts, also after it is deleted there |
| **Contacts** | Every card with its earlier versions, and the ones that were deleted |
| **Notes** | Apple Notes with the history of each note, and Voice Memos |
| **Calendar** | Events and reminders, with earlier versions and deleted ones |

Set up only the ones you want. Each is a separate encrypted archive, so one can never damage another.

**Insights** connects them: one timeline per person across texts, calls and voicemails, and how contact changes over the years. All of it is worked out on your Mac and kept in memory only.

![Trends](docs/images/trends.jpg)

## What it does
- **Archives by itself** from the menu bar, after sleep and at login. Checks only add.
- **Sorts service numbers** in Messages: codes, bills, deliveries, reminders and offers, with names instead of digits.
- **Finds it again:** one search across everything, also words in pictures, scans and recordings. Play, compare earlier versions, export.
- **Tells you whether everything is safe:** archived, backed up, and recoverable.
- **One backup of everything,** in the places you choose. It checks the backup, repairs it, tries out a restore every month, and brings it all back on a new Mac.
- **Three security levels:** none, app lock with Touch ID, or full encryption with one recovery key.

## Coming from the separate apps?
Archiver does what the four separate apps do, and more, in one. It continues your archives **without converting them**. See [moving over](docs/Guide.md#moving-over-from-the-separate-apps).

## Requirements
- macOS 14.4 or later, on Apple silicon or Intel. Voicemail needs a macOS whose Phone app has voicemail (26 or later).
- **Full Disk Access** for messages, voicemail and notes. macOS has no smaller permission for them. Contacts and Calendar only need the permission of the same name (Calendar also asks for Reminders).

## Privacy
No account, no analytics, no ads. The app makes no network connections of its own, unless you turn on the daily look for new versions. [What it reads and stores](docs/Privacy.md).

## Build it yourself
```bash
./test.sh               # made-up data only, never your own
./build-app.sh          # makes build/Archiver.app
```
Needs Xcode 26 or later. Nothing is downloaded: there are no package dependencies. [How it works inside](docs/Architecture.md).

To look around with made-up data:
```bash
./make-demo.sh /tmp/archiver-demo
TEST=1 ./build-app.sh
"build/test/Archiver Test.app/Contents/MacOS/Archiver" --demo /tmp/archiver-demo
```

## License
[MIT](LICENSE) © 2026 AxialForge. Includes [SQLCipher](Sources/CSQLCipher/LICENSE.md). [Credits](THIRD-PARTY.md).

Archiver is not made by, or connected to, Apple. Messages, iMessage, FaceTime, iCloud and Touch ID are trademarks of Apple Inc.
