# Patchgram Chat Links

Appearance → Chats & Channels → Chat Links (`pg://appearance/chats-channels/chat-links`) shows a chat
of one signed-in account (the *source*) in another account's chat list (the *destination*). The row
is drawn from the source account's own database (`patchgramLinkedChatItems`) and opens there;
`SharedWakeupManager` keeps the source connected while the app is in the foreground.

## Pins and folders are device-local

A linked chat belongs to another account's Postbox, so the destination's server-side state cannot
name it: `messages.toggleDialogPin` and a folder's `include_peers`/`pinned_peers` only take the
account's own peers. Pinning a linked chat and adding it to a folder are therefore stored next to the
links, in `PatchgramChatLinksState` (shared data key `patchgramChatLinks`, one record for all
accounts), and never leave the device:

- `pins`: one `PatchgramChatLinkPin` per (link, list). The list is `filterId` — `0` for All Chats,
  otherwise the destination's folder id.
- `folderEntries`: one `PatchgramChatLinkFolderEntry` per (link, folder). A folder tab shows exactly
  the linked chats added to it; folder categories and exclusions do not apply to them.

Old records (links only) decode with empty pins and entries.

## Placing a pin among native pins

A linked pin cannot get a native `pinningIndex` of its own, so it is **anchored**: `anchorPeerId` is
the destination's own pinned chat it sits directly above. `patchgramPlaceLinkedChats` gives it that
chat's pinning index and a message index no real message reaches (`Int32.max - 1 - position in
pins`), so it sorts just above its anchor, and several linked pins on one anchor keep their stored
order. With no anchor, or an anchor that is no longer pinned in that list, it goes below every pinned
row (archive and promo rows included). Pinning puts a chat on top, as Telegram does: the anchor is the
list's topmost native pin and the pin is inserted first.

The pin limit is the native one for that list, counting native and linked pins together:
`maxPinnedChatCount` in All Chats, `maxFolderChatsCount` in a folder, with the same limit screen.
With Unlimited Pinned Chats on (the default) there is no limit: past it a native pin is kept on the
device too (`PatchgramLocalPinnedChats`).

Edit mode shows only the pinned linked rows, with a reorder handle and no selection checkbox (a
selection would hand the source's peer id to the destination's bulk actions). Once a list has linked
pins, a drag goes through `patchgramReorderPinnedEntries`: it recomputes every linked pin's anchor
from the order on screen (the next native pin below it), and for a dragged native row sends only that
row's move to the server, relative to the native pin now above it, so server pins the view does not
show are kept.

## Removal

- Remove Link (`PatchgramChatLinksState.removeLink`) drops the link's pins and folder entries.
  `update(accountManager:_:)`, the links-only path, drops any pin or entry whose link is gone.
- Taking a chat out of a folder also unpins it there, as natively.
- A logged-out account (record gone or marked `.loggedOut`) loses every link it is either end of,
  with their pins and entries: `SharedWakeupManager` runs `removeLoggedOutAccounts` whenever the set
  of signed-in records changes, reading the records in the same account-manager transaction.
- A deleted folder: `patchgramChatLinksFolderCleanup`, run by the root chat list, drops its pins
  and entries, but only from a *synchronized* folder list, so a list that has not loaded never reads
  as "no folders".

## Where it shows

- Row swipe: a linked row offers only Pin / Unpin (its own swipe actions would act on the other
  account).
- Long press: Add to Folder (folders it is not in) or, inside a folder tab, Remove from Folder;
  Mark as Read/Unread; Pin / Unpin; Remove Link.
- Folder editor (existing folders only; a new folder has no id until saved): a Linked Chats section
  with a switch per linked chat. The switches apply immediately, outside the editor's Save/Cancel,
  because the membership is not part of the server folder.
- Folder tab unread counters do not count linked chats.
