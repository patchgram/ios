# TelegramUI/Sources/Chat

Patchgram (fork) behaviour. The root `CLAUDE.md` lists every feature guide.

## Patchgram read actions

Messages → Read Actions (`PatchgramReadActionsSettings`, mirrored as `.current` by `SharedAccountContext`),
after the Telegram Desktop fork Tele: "Mark as Read up to Here" in the message menu (by default only where
`PatchgramRuntime.readReceiptsHidden`), and in the chat list "Read and Send Receipt", "Read Mentions", "Read
Reactions", and "Read All" on the All Chats tab and the Chats tab item. Whether the message-menu item sits at the top
level (the default) or in the Patchgram submenu is a Context Menu setting like every other action
(`PatchgramContextMenuAction.markReadUpToHere`), not a Read Actions one.

- **A submenu pushed from a menu whose top is off screen opens at the row that pushed it**
  (`ContextControllerExtractedPresentationNode.pushItems`, `rowAnchoredPushedItemId`). Every other push keeps the top
  of the menu it replaces; on a long message menu scrolled to its lower rows that top was above the screen, and the
  Patchgram submenu opened there, half cut off.
- **An explicit read sends the receipt even under "Disable read messages".** That suppression drops the push in
  `pushPeerReadState`, and the local mark is usually past the message already, so moving the local state pushes
  nothing. `TelegramEngine.Messages.patchgramSendReadReceipt` therefore asks the server directly
  (`readHistory` / `channels.readHistory` / `readDiscussion` / `readSavedHistory` / `readEncryptedHistory`); callers
  move the local state themselves. `confirmReceipt` asks first; off by default.
- Read Mentions / Read Reactions and Read All follow the suppression like the stock reads (local only under it).
- **Mentions and reactions read under the suppression stay read here though the server goes on listing them**
  (TelegramCore's `PatchgramLocalNotifications.swift`; tests: `PatchgramLocalNotificationReadsTests`). Each read is recorded
  per chat or thread (`clearedThrough` for a "Clear", `messages` for one seen) and applied to every message stored again;
  the server's counts are not taken while a record exists, but validated against its unread list
  (`ManagedPatchgramLocalNotifications.swift`, read-only requests). **Only a chat's list, or a real forum topic's, proves
  that nothing is unread**: in an ordinary group every message has a thread too (thread 1, or its reply thread), and the
  server lists nothing for it. Validating such a thread dropped the record, and the old mention came back with the next
  answer. An edit never brings a read mention back (the server also dates reactions and button changes as hidden edits);
  only one that adds the mention after a clear counts.
- **Thread reads are held back too.** Reading a forum topic, a post's comments or a channel's direct-messages thread
  moves the thread's local read state, but `readDiscussion` / `readSavedHistory` go out only when
  `shouldSuppressMessageReadReceipts` allows, keyed on the chat that holds the thread (the discussion group for
  comments): upstream 13.5's queued thread reads (`PendingThreadReads.swift`, which replaced
  `pushThreadReadReceipt`) and the Lean sync core's read executors (`State/Core/SyncCoreReadStateExecutors.swift`,
  `MessageCounterExecutors.swift`) for the chat-list and topic-list reads, and `ReplyThreadHistoryContextImpl.applyMaxReadIndex`, which then also skips its `getDiscussionMessage`
  revalidation (the server is behind by design; adopting its state makes the thread unread again). Stock code sent
  them unconditionally, so ghost mode used to leak these reads. A new thread-read request must go through the same
  gate. The chat-list receipt item still skips forums: its whole-chat receipt reads the chat's history, not topics.

## Patchgram multipanel

Appearance → Chats & Channels → Multipanel (`PatchgramSettings.multipanel`, `PatchgramMultipanelSettings`,
mirrored as `.current`; not a profile field; `pg://appearance/chats-channels/multipanel`): a row of quick-action icons
under a chat's title, off by default, then switched per kind of chat (private, groups, channels, bots, topics;
channels on once the panel is), each with its own buttons. **Its per-kind settings are stored as a list
(`chatTypeList`), never a `[String: …]` dictionary**: `AdaptedPostboxDecoder` has no `allKeys`, so decoding a
dictionary traps (not throws) and crashed the app at launch. Logic in `TelegramUI/Sources/Chat/PatchgramMultipanel.swift`, the bar in
`PatchgramMultipanelPanelNode.swift`.

- **It is a header panel, not an overlay.** `ChatControllerNode` appends it first to the header-panel stack (after
  top topic tabs), so the stack draws its background (a glass capsule, or in Old Design the navigation bar's own
  background stretched over it) and the history's top inset follows it. The node draws only the icons.
- A button shows only where its action is available (`patchgramMultipanelItems`): Call in private chats,
  Recent Actions for channel admins, Pinned Messages when there are any. No bar in previews, subject lists
  (pinned, scheduled), comment threads or channel direct messages; a chat opened at a message keeps it.
- **Hiding on scroll reads `contentPositionChanged`**, the offset from the newest edge, which the bar's own inset
  does not move. Moving back through history hides it; reversing or 0.6 s without movement shows it. Changes in
  the 0.45 s after it toggles are ignored: at the oldest message the inset change itself moves the list.

## Patchgram edit text when forwarding

Messages → "Edit Text When Forwarding" (`PatchgramSettings.editTextWhenForwarding`, on by default, mirrored to
`PatchgramRuntime`; not a profile field). The forward options menu (long press on the forward panel) offers "Edit
Text" for any forward that holds an editable message (`TelegramUI/Sources/Chat/PatchgramForwardTextEditing.swift`:
text, a rich message, or one photo/video/file/voice with its caption; not stickers, round videos, polls, paid media or
anything to/from a secret chat). With several messages that have text it opens a submenu to pick one; with none, the
first captionable one gets a caption. The text (entities, custom emoji, or a rich message's structure) goes into the
composer and the message is recorded in `ChatInterfaceForwardOptionsState.patchgramEditedMessageId` (persisted as
`bgEt`). `sendCurrentMessage` then sends the composer's text as a new message carrying the original media by reference
(plus its invert-media and spoiler attributes) in that message's place; the other messages are forwarded without their
sender in id order around it, and the rest of its album is re-sent as copies sharing one grouping key, so an album
stays whole.

- **Read the edit through `patchgramEditsText(forwardMessageIds:)`, never the raw field**: it counts only while the
  edited message is still among the forwarded ones.
- The send is synchronous, so the plan (`PatchgramForwardTextEditPlan`: the edited content, the album copies, the
  forward it was made for) is kept in `ChatControllerNode.patchgramForwardTextEditSource`, seeded by the menu and
  reloaded on a state update when the chat reopens with a saved edit or the forward's ids change. Until it matches the
  current forward, Send shakes instead of forwarding.
- Change Recipient drops the edit (`forwardMessages(messages:)` strips the id): the text lives in this chat's composer.
- "Show Sender's Name" and "Restore Original Text" end the edit and clear the composer.
