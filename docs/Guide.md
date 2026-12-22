# Guide

## Setting up
1. Drag **Archiver** to **Applications** and open it from there.
2. On the home screen, open an archive and follow its steps. For messages, voicemail and notes, turn on Archiver in **System Settings > Privacy & Security > Full Disk Access**, then reopen it. Once covers all three.
3. **Save your recovery key somewhere other than this Mac.** You get one key, with your first archive, and it opens everything. Nobody can recover it for you.
4. Click **Backed up** on the home screen and choose a place for backups.

## Moving over from the separate apps
Archiver finds the archives of Message, Voicemail, Contacts and Notes Archiver and offers to continue them. Do them one at a time:

1. In the old app, make a backup, turn off **Start at login**, and quit it.
2. In Archiver, open that archive and click **Continue this archive**.
3. macOS asks for your Mac password, so that Archiver may read the key the old app saved. Choose **Always Allow**. Archiver then keeps its own copy.

The archive stays in its folder and is not converted. The schedule, reminders and backup places come along. Existing backups go on being used. From then on, Archiver's one recovery key opens this archive too. Its old key keeps working, also for backups made before.

Keep the old app until you have seen your archive in the new one. Do not run both on the same archive: nothing breaks, because only one can write at a time, but both would check and back up.

## Is everything safe?
The top of the home screen answers that with three checks. Click one to do something about it.

- **Archived:** when everything on this Mac was last saved.
- **Backed up:** whether every archive has a whole backup from the last five weeks somewhere other than this Mac. One in iCloud Drive counts once it is uploaded.
- **Recoverable:** whether you saved your recovery key. Every six months it asks you to type it in, to prove you still have it.

## Backups
Choose a place once, and every archive is backed up there, also ones you add later. Two places are better than one, for example a drive at home and iCloud Drive.

- Backups run by themselves, daily or weekly, when the place can be reached and the Mac is on power.
- Every new file is read back right after it is copied. Once a week a whole drive is read again, because drives age. Cloud drives are only read again when you click **Verify**, because that downloads everything.
- If a file in a backup turns out to be damaged, the next backup replaces it from the archive, if the archive's own copy is good.
- Each archive keeps 7 daily, 4 weekly and 12 monthly restore points.
- Next to the backups is a small file called *Archiver Keys*. It holds each archive's own key, sealed with your recovery key. **Keep it with the backups** if you move them.

## Insights
Insights (⌘6) connects your archives. It needs Messages or Voicemail, and gets better with Contacts and Notes.

- **Trends:** messages, calls and voicemail over time, who you are in touch with most, and when. Spam is left out and shown at the end. Group chats count in the totals, but not for a person.
- **People:** everything with one person in one timeline, across all their numbers and emails. Click a line to see it in its archive. Notes with their full name in them are listed too.
- **Worth Noticing:** calls you have not returned, people you suddenly hear from more, and people you lost touch with. Each list says what its rule is.

**Mind where the data begins.** Your archives go back to different dates, which are at the bottom left. The gray part of a chart is before that: nothing is known about it.

**If a match is wrong,** choose **Not This Person** next to a number, or **Same Person As…**. That only changes Insights. A number that several contacts have, such as a home phone, is kept apart from all of them. A number that changed owners counts for whoever has it now, also for the time before.

## A new Mac
1. Install Archiver, connect the drive, and click **Restore from a Backup** on the home screen.
2. Choose the drive and type your recovery key. Everything comes back, with all its history. If files were missing from the backup, it says how many.
3. If you go on using the old Mac too, both can back up to the same drive. Each keeps its own restore points.

To go back to an earlier state of one archive, open it, choose **Backup**, and restore from the list. The current one is not changed.

## The recovery key
It is in **Settings**, behind Touch ID. Keep it apart from the backups: whoever has both can read everything. If this Mac's Keychain is ever erased, Archiver asks for it. If you lost it but your archives still open, you can make a new one there. Older backups still need the old key.

## Getting around
- **Home** (⌘0) shows all four. ⌘1 to ⌘4 open Messages, Voicemail, Contacts and Notes, ⌘5 opens Backups and ⌘6 opens Insights. The grid button at the top goes back.
- ⌘R checks what is open, ⇧⌘R checks everything, ⌘L locks.
- **Settings** (⌘,) has what holds for the whole app: theme, lock, recovery key, start at login, new versions. Each archive has its own settings for its schedule and reminder.
- Closing the window leaves the menu bar item, and checks go on. Quitting stops them.

## Before you delete anything
Archiver cannot put things back into Apple's apps. Before you delete something there, look it up in the archive, check that nothing is listed as *not on this Mac*, and make a backup and use **Verify**.
