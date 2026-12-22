# Archiver

<img src="docs/images/icon.png" width="96" align="right" alt="Archiver icon">

Archiver keeps **permanent, encrypted copies of what your Mac's apps let go of**: messages, voicemails, contacts and notes. One app, one home screen, one lock. Everything stays on your Mac.

![The home screen](docs/images/home.jpg)

> **This is a beta.** Keep a backup of each archive before you delete anything from Apple's apps.

## The four archives
| | Keeps |
| --- | --- |
| **Messages** | iMessage, SMS and RCS chats with photos and files, deleted and edited messages it saw in time, and the call log |
| **Voicemail** | Every recording from the Mac's Phone app, with transcripts, also after it is deleted there |
| **Contacts** | Every card with its earlier versions, and the ones that were deleted |
| **Notes** | Apple Notes with the history of each note, and Voice Memos |

Set up only the ones you want. Each is a separate encrypted archive, so one can never damage another.

**Insights** connects them: one timeline per person across texts, calls and voicemails, and how contact changes over the years. All of it is worked out on your Mac and kept in memory only.

![Trends](docs/images/trends.jpg)

## What it does
- **Archives by itself** from the menu bar, after sleep and at login. Checks only add.
- **Shows it all** in one window: search, play, compare earlier versions, export.
- **Tells you whether everything is safe:** archived, backed up, and recoverable.
- **Backs up** all of it, encrypted, to the places you choose, checks the backups, and repairs them.
- **One recovery key** and one backup bring everything back on a new Mac.
- **Locks** everything behind Touch ID or your Mac password, while checks keep running.

## Coming from the separate apps?
Archiver replaces Message Archiver, Voicemail Archiver, Contacts Archiver and Notes Archiver. It continues your archives **where they are, without converting them**. See [moving over](docs/Guide.md#moving-over-from-the-separate-apps).

## Requirements
- macOS 14.4 or later, on Apple silicon or Intel. Voicemail needs a macOS whose Phone app has voicemail (26 or later).
- **Full Disk Access** for messages, voicemail and notes. macOS has no smaller permission for them. Contacts only needs access to Contacts.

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
