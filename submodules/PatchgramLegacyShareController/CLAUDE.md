# PatchgramLegacyShareController

Patchgram (fork) behaviour. The root `CLAUDE.md` lists every feature guide.

## Old Design: share sheet and schedule sheet

Upstream 13.5 deleted the old `ShareController` for `ShareScreen`. Under Old Design `makeShareScreen` returns Telegram
12.0's sheet instead, ported into `submodules/PatchgramLegacyShareController` as `PatchgramLegacyShareController`
(the fork's own additions kept: the NFT purchase-date price, Repost to Story following `showRepostToStory`, the
collectible username's capture protection, `externalShareStarted`). It reuses `ShareController`'s loading nodes and
`ShareControllerAppEnvironment`, and its account context has no `engine`, so its files are listed in
`Postbox/AllowedImporters.txt` and `AllowedPostboxAccess.txt`. A `ShareControllerParams` field added later must be
passed to both sheets there. The share extension keeps `ShareScreen`.

`ChatScheduleTimeScreen` keeps one layout (calendar, Time, Repeat) in both designs; Old Design swaps its chrome for
12.0's (`usesOldDesign`): a text Cancel and a plain mute icon on the title's line, flat buttons, and Time and Repeat
popups drawn as the 12.0 context menu (blurred `contextMenu.backgroundColor` plate with the shadow image, a 0.42 s
spring in from the source edge and a 0.2 s scale out, edge-to-edge rows). The Time popup picks hours, minutes and
seconds in both designs (`UIPickerView`: `UIDatePicker` has no seconds wheel), and `DatePickerNode` keeps the seconds
when another day is picked. The keyboard button left of Time (both designs) turns the time's bubble into a field
of 24-hour digits (`patchgramMaskedTypedTime`: a colon after every second digit, a digit no time up to 23:59:59
continues with is refused). A whole hour on is applied as it is typed, on the day shown when typing began, with the
picker's next-day rule, and the sheet rises above the keyboard meanwhile.
