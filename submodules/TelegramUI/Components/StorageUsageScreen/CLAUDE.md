# StorageUsageScreen

Patchgram (fork) behaviour. The root `CLAUDE.md` lists every feature guide.

## Storage Usage: other data on this device

Storage Usage's sizes come from each account's media index (`StorageBox`), not from the disk, so whatever the app keeps
outside it was invisible there while iOS counted it under "Documents & Data". Measured 2026-12-12 on a device: the
sticker/emoji `animation-cache` (770 MB over two accounts, cleared only with "Miscellaneous"), a never-swept `tmp`
(175 MB), logs, the databases and chat exports. Below the cache-size slider (not in a chat's own storage screen) the
screen now lists them, measured on disk and only shown: exported chats, sticker and emoji animations, database,
temporary files, logs, other app data (`PatchgramStorageOtherData.swift`). Nothing there is cleared from this screen;
the exported-chats row opens their list, set at launch as `patchgramStorageUsageMakeExportedChatsScreen` because that
list lives in `PatchgramSettingsUI`, which depends on `StorageUsageScreen`. The measurement counts a hard-linked file
once (MediaBox links a finished `_partial` to its complete name; a chat export links media-box files, so its media
survives clearing the cache). Hidden accounts' folders are not measured, as their cache is not.

The walk (`PatchgramDiskSizeCounter`) reads directories with `getattrlistbulk` at user-initiated priority. Asking for
each file's size on its own at the background priority took 2.4 s for 30,000 files in the animation cache's layout, against
0.03 s now (Mac, debug build, warm file cache). The last sizes are kept in `UserDefaults` per set of measured accounts
and shown at once; the measured ones then replace them. A cancelled walk stops at the next directory and stores nothing.

Demo videos (Premium's and the usage examples', `PatchgramDemoVideoCache`) are plain copies kept in each account's folder.
`patchgramClearStorageAcrossAccounts` deletes them before the cache itself, since the screen measures again as soon as
the clearing completes.
