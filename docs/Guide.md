# Guide

## Setting up
1. Drag **Archiver** to **Applications** and open it from there. A short introduction shows how it works. You can see it again from the **Help** menu.
2. **Choose how safe it should be** (see below).
3. **Choose what to keep.** For messages, voicemail and notes, turn on Archiver in **System Settings > Privacy & Security > Full Disk Access**. If macOS reopens Archiver, setup goes on where it was.
4. **Choose a place for the backup.** One place is enough for everything.

## The three security levels
One level holds for all applets and their backup. Change it at any time in **Settings**. It takes a moment, whatever the size of your archives.

| | Opens with | If someone gets the files or a backup |
| --- | --- | --- |
| **None** | A click | They can read them |
| **App lock** | Touch ID or your Mac password | They can still read them |
| **Full encryption** | Touch ID or your Mac password | They can do nothing without your recovery key |

With full encryption you get one recovery key. **Save it somewhere other than this Mac.** Nobody can recover it for you.

Going down asks you first. After going up to full encryption, a drive that is not connected follows at its next backup. Copies somebody made before that stay readable.

## Where things are kept
Everything is in Archiver's own folder, `~/Library/Application Support/Archiver`. Deleting the app does not delete it. Archives that an earlier version kept elsewhere on the same disk are moved there when Archiver opens. One on another disk stays where it is.

## Moving over from the separate apps
Archiver finds the archives of Message, Voicemail, Contacts and Notes Archiver and offers to continue them. Do them one at a time:

1. In the old app, make a backup, turn off **Start at login**, and quit it.
2. In Archiver, open that archive and click **Continue this archive**.
3. macOS asks for your Mac password, so that Archiver may read the key the old app saved. Choose **Always Allow**. Archiver then keeps its own copy.

The archive moves into Archiver's own folder the next time Archiver opens, if it is on the same disk. It is not converted. The schedule, reminders and backup places come along. Existing backups go on being used. From then on, Archiver's one recovery key opens this archive too. Its old key keeps working, also for backups made before.

Keep the old app until you have seen your archive in the new one. Do not run both on the same archive: nothing breaks, because only one can write at a time, but both would check and back up.

## Home
The line at the top says whether everything is safe, or the one thing to do next. Below it are the applets, with how much each keeps, what is new this week, and the last twelve months. The strip at the bottom shows how it works: reads your apps, backs up, security. Click any part to open it.

## Search
Type in the field on **Home** (⇧⌘F from anywhere) to search every applet at once. Click a result to open it in its applet. The button at the top left goes back to the results. Esc clears the search.

**Pictures and recordings** are searched too: words in photos and scans, and what is said in audio messages and voice memos. macOS reads them on this Mac, one at a time and only while it is on power, so the first round can take hours. **Settings** shows how far it is and has a switch to turn it off. Videos are not included, and recordings need macOS 26 and a speech model for your language.

## Service numbers
Short numbers and toll-free numbers that send codes, bills and reminders are sorted by themselves. In **Messages** they are under **Service Numbers** in the sidebar: Codes, Money, Deliveries, Appointments, Offers and Other Services.

- **Names** come from the texts themselves, such as "Your Example verification code". The number is always shown too, because **a name in a text is a claim, not a proof**. A number that several companies share shows each of them.
- **To keep them out of Conversations,** turn that on in Messages under **Settings**. Searches still find them.
- **If one is wrong,** right-click it and choose **Service Number** to rename it or move it to another group. If it is a person, choose **Category > Personal**.
- It knows English texts best. In other languages more of them end up under Other Services.

## The backup
There is one backup for everything. Choose a place, and Archiver makes one folder there, **Archiver Backup**. Applets you switch on later are included. Two places are better than one, for example a drive at home and iCloud Drive.

- It runs by itself, daily or weekly, when the place can be reached and the Mac is on power.
- Every new file is read back right after it is copied. Once a week a whole drive is read again, because drives age. Cloud drives are only read again when you click **Check**, because that downloads everything.
- If a file in the backup turns out to be damaged, the next backup replaces it, if Archiver's own copy is good.
- It keeps 7 daily, 4 weekly and 12 monthly restore points.
- **Test Restore** brings everything back into a temporary folder with only what lies in the backup, compares it, and deletes that copy again. It also happens by itself once a month, while the Mac is on power. A cloud backup over 5 GB is only tested when you click, because it has to be downloaded.
- Your corrections in Insights and Service Numbers go along.
- **Keep the whole folder together** if you move it. The small file *Archiver Keys* in it is needed to open the rest.

To go back to an earlier day, open **Backup** and click an applet under **Go back to an earlier day**. The current one is kept.

## Calls
Calls have their own card on **Home** (⌘7). They are read, checked and backed up together with Messages, so there is nothing to set up. Click a call for the list, and double-click one there to open the chat with that person.

## Calendar and Reminders
Every event and reminder, with what it said before and the ones that were deleted (⌘8). It reads Apple's Calendar and Reminders and never changes them. History starts at the first check.

## Large files
**Messages > Large Files** lists the biggest photos, videos and files. A green shield means that a file is kept here and in a backup that was checked in the last 30 days, so you can delete it from Messages. Archiver never deletes anything there itself. Deleting it in Messages also deletes it on your iPhone.

## Insights
Insights (⌘6) connects your archives. It needs Messages or Voicemail, and gets better with Contacts and Notes.

- **Trends:** messages, calls and voicemail over time, who you are in touch with most, and when. Spam is left out and shown at the end. Group chats count in the totals, but not for a person.
- **People:** everything with one person in one timeline, across all their numbers and emails. Click a line to see it in its archive. Notes with their full name in them are listed too.
- **Worth Noticing:** calls you have not returned, people you suddenly hear from more, and people you lost touch with. Each list says what its rule is.

**Mind where the data begins.** Your archives go back to different dates, which are at the bottom left. The gray part of a chart is before that: nothing is known about it.

**If a match is wrong,** choose **Not This Person** next to a number, or **Same Person As…**. That only changes Insights. A number that several contacts have, such as a home phone, is kept apart from all of them. A number that changed owners counts for whoever has it now, also for the time before.

## A new Mac
1. Install Archiver, connect the drive, and click **I have a backup** on the first screen.
2. Choose the drive. With full encryption, type your recovery key. Everything comes back, with all its history. If files were missing from the backup, it says how many.
3. If you go on using the old Mac too, both can back up to the same drive. Each keeps its own restore points.

## The recovery key
You have one if you use full encryption. It is in **Settings**, behind Touch ID. Keep it apart from the backups: whoever has both can read everything. If this Mac's Keychain is ever erased, Archiver asks for it. If you lost it but your archives still open, you can make a new one there. Older backups still need the old key.

## Getting around
- **Home** (⌘0) shows them all. ⌘1 to ⌘4 open Messages, Voicemail, Contacts and Notes, ⌘5 opens Backup and ⌘6 opens Insights. The grid button at the top goes back.
- ⌘R checks what is open, ⇧⌘R checks everything, ⌘L locks.
- **Settings** (⌘,) has what holds for the whole app: theme, security, recovery key, start at login, new versions. Each archive has its own settings for its schedule and reminder.
- Closing the window leaves the menu bar item, and checks go on. Quitting stops them.

## Before you delete anything
Archiver cannot put things back into Apple's apps. Before you delete something there, look it up in the archive, check that nothing is listed as *not on this Mac*, and make a backup and use **Check**.
