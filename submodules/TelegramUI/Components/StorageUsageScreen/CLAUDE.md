# StorageUsageScreen

Patchgram (fork) behaviour. The root `CLAUDE.md` lists every feature guide.

## Storage Usage: other data on this device

Storage Usage's sizes come from each account's media index (`StorageBox`), not from the disk, so whatever the app keeps
outside it was invisible there while iOS counted it under "Documents & Data". Measured 2026-12-12 on a device: the
sticker/emoji `animation-cache` (770 MB over two accounts, cleared only with "Miscellaneous"), a never-swept `tmp`
(175 MB), logs, the databases and chat exports. Below the cache-size slider (not in a chat's own storage screen) the
screen now lists them, measured on disk and only shown: exported chats, sticker and emoji animations, demo videos,
database, temporary files, logs, other data (`PatchgramStorageOtherData.swift`). Clearing "Misc" removes the sticker
animations and the demo videos, and nothing else there is cleared from this screen; the exported-chats row opens their
list, set at launch as `patchgramStorageUsageMakeExportedChatsScreen` because that list lives in
`PatchgramSettingsUI`, which depends on `StorageUsageScreen`. The measurement counts a hard-linked file
once (MediaBox links a finished `_partial` to its complete name; a chat export links media-box files, so its media
survives clearing the cache). Hidden accounts' folders are not measured, as their cache is not.

The walk (`PatchgramDiskSizeCounter`) reads directories with `getattrlistbulk` at user-initiated priority. Asking for
each file's size on its own at the background priority took 2.4 s for 30,000 files in the animation cache's layout, against
0.03 s now (Mac, debug build, warm file cache). The last sizes are kept in `UserDefaults` per set of measured accounts
and shown at once; the measured ones then replace them. A cancelled walk stops at the next directory and stores nothing.

Demo videos (Premium's and the usage examples', `PatchgramDemoVideoCache`) are plain copies kept in each account's folder.
`patchgramClearStorageAcrossAccounts` deletes them before the cache itself, since the screen measures again as soon as
the clearing completes.

**A folder inside another measured one must be excluded from it.** An install re-signed without an app group keeps
`telegram-data` and the group's `Library` inside Application Support, so "Other Data" counted every account's media
cache and database again until both were excluded from the Application Support walk.

The rows use `StoragePeerTypeItemComponent`'s `multiline` style: the stock row draws one line of a text that it measured
as two, so a title that does not fit is cut. Multiline rows keep the stock text sizes, wrap to the next line and grow.

**The index can miss files that are on the disk**, and then neither the sizes above nor the clearing knows them: the app
adds them (`cleanupTasks`) in the foreground once in two days, at a slow pace, and stamps the time at the start, so a
pass that was cut short waits two more days. The screen therefore compares each account's `postbox/media` with its index
(`patchgramUnindexedMedia`; files are sized as the index sizes them, `asIndexed`). From 20 MB on it shows "Media Not in
the Index" and runs `reindexCacheInBackground` once per account while it is open, then loads the sizes again: the files
join their chats, or "Misc". What stays in that row afterwards is mostly the `cache` folders' files written without an
index entry; clearing "Misc" empties those folders.

"Other Data" also takes whatever else `telegram-data` and the measured accounts' folders hold, so that no large folder is
left out of the screen. Other accounts' folders are skipped there, since a hidden account must not show in a size.
