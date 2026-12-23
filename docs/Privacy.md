# Privacy

Archiver has no account, no analytics and no ads. The authors never see your data.

**Network:** the app makes no connections of its own, with one exception that is off until you turn it on. **Look for new versions** asks GitHub once a day for the latest version number. GitHub sees your internet address and that the request comes from this app. Nothing about you, your Mac or your archives is sent.

## What it reads
Only for the archives you set up, and always without changing anything.

| Archive | Reads |
| --- | --- |
| Messages | The Messages database and attachments, the call log, and Contacts, if you allow it, for names |
| Voicemail | The Phone app's voicemail store, and Contacts, if you allow it, for names |
| Contacts | Your contacts, through Apple's Contacts permission |
| Notes | The Notes database and its files, and Voice Memos |
| Calendar | Your events and reminders, through Apple's Calendar and Reminders permissions |

**Full Disk Access** lets an app read far more than this. macOS has no smaller permission that covers these. The source code is public so anyone can check what is read.

## What it stores
- **A separate archive for each applet** (Calls are in the one of Messages), in Archiver's own folder on this Mac. Databases are encrypted with SQLCipher (AES-256), files with AES-256-GCM. Each has its own key.
- **The keys**, in your login Keychain: one for each archive, and your recovery key.
- **A key file**, on this Mac and next to every backup. It holds the archives' keys, encrypted (AES-256-GCM) with your recovery key. How many archives there are can be guessed from its size, nothing more. **Only with full encryption.** With the levels *None* and *App lock* the keys are in this file openly, so whoever has the files, or a backup, can read everything.
- **The words found in pictures and recordings**, in encrypted files on this Mac whose key is in your Keychain. They are not in the backup, and turning the search off in **Settings** deletes them. macOS reads the words on this Mac, and nothing is sent anywhere.
- **Settings**, in the app's preferences. They hold nothing from the archives.
- **Backups**, where you put them, encrypted with the same keys. File names, sizes, dates and some counts can be seen without the key.

## Insights
Insights works out who you are in touch with, and how often. It does that on this Mac, keeps the result in memory only, and drops it when the app locks or its window closes. It keeps no message text. To leave out spam it uses the same sorting as Messages, which looks at a chat's recent texts, and nothing of that is kept either. The one thing it saves is your corrections to who is who, in a small encrypted file whose key is in your Keychain. A copy goes along with your backup, next to the key file. Your corrections to service numbers are kept the same way.

## What is not encrypted
- **Exports.** Anyone who can open the folder can read them.
- **Files you open** in another app are decrypted to a private temporary folder. It is emptied when the app locks, when you close the window and when you quit.
- **Apple's own data.** Turn on FileVault to protect it.

## What the lock does
Touch ID or your Mac password guards the window for all archives together, and locking clears what was loaded. Exports ask again, because they are not encrypted, unless your security level is *None*. It does not protect against software that runs as you with full access to this Mac.
