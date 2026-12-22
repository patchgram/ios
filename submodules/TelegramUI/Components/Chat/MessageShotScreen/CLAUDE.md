# MessageShotScreen

Patchgram (fork) behaviour. The root `CLAUDE.md` lists every feature guide.

## Patchgram "Shot" (message as image)

Selected messages — or a single message from its context menu — can be rendered to a shareable
image. `submodules/TelegramUI/Components/Chat/MessageShotScreen` holds both halves: a glass sheet
(theme picker, "Show background", "Show date", Copy / Save to Photos / Send to chat) and
`MessageShotRenderNode`, which lays the messages out with the same
`sharedContext.makeChatMessagePreviewItem` items the theme and rank previews use and snapshots
itself. The chat wires it through two `ChatPanelInterfaceInteraction` fields assigned after
construction, so the fork does not touch every call site: `patchgramShotSelectedMessages` opens the
sheet and `patchgramSendImageToChat` posts the result as a photo (through the controller's own
`sendMessages`, so silent posting, send-as and scheduling apply). Surfaces that leave them nil —
peer info shared media — hide the panel button and the primary button automatically. The whole
feature is behind `PatchgramSettings.shot`, switched on its own page (Patchgram → Messages →
Shot, `patchgramShotSettingsController`, on by default).

What a shot shows is `PatchgramSettings.shotSettings` (`PatchgramShotSettings`): theme, message
size, background, golden frame, own messages as incoming, and names, userpics, replies,
forwards, link previews, spoilers, inline buttons, reactions, channel comments, views, time. The message size
is the width of the picture, not its density (the export is always as sharp as its pixel budget
allows): a picture cropped to a short bubble is later shown as wide as any other picture, which
blows the text up, so "as in chat" keeps the chat's whole width, "small" lays the messages out 1.5x
wider, and only "large" crops to the bubbles. It is stored as `messageSize` and travels as the
older `shotScale` profile key. The sheet always lists it first; `quickAccess` picks the switches
under it (its own page, "In the Shot sheet", so the Shot page does not list every option twice), and the sheet edits the same stored
values (it reads `PatchgramShotSettings.current`, which `SharedAccountContext` keeps in step, so it
opens with them in place). Every option is its own settings-profile key (`shot*`), mirrored in the
backend's `PROFILE_FIELDS`. A preview item draws none of a message's extras — views, reactions,
inline buttons, the comments button — so an option that wants one sets a `patchgramShotShows*`
flag on the shot's private theme copy, which lifts that `isPreview` rule in the bubble; an option
that does not want it also strips it from the message (`messageForShot`), because some places draw
it whatever the rule. Spoilers off strips the message's own text spoilers and media spoiler from the
shot's copy (the "Hide in Shot" ranges are added after, so they stay) and sets
`patchgramShotRevealsSpoilers`, which draws bought paid media as itself instead of the preview's covered
thumbnail; a message whose paid media is not bought is left as it is. With "Disable spoilers" on in Messages
the shot already shows those spoilers uncovered; rich messages keep theirs. Names hide through `patchgramShotHidesAuthorNames` (the header carries the
avatar too); userpics are simply not added by the render node, and its crop closes the gap. Views
sit in the status corner and so show only with the time. Share goes through `makeShareScreen`
(upstream 13.5's `ShareScreen`, or the 12.0 sheet under Old Design, below).

The ticks are the chat's: a preview item is not handed the chat's read state, so both entry points pass the ids
the chat draws unread (`unreadMessageIds`: the selection panel from the history view's entries, the message menu from
the pressed item) and every other message is drawn read.

A shot leaves the app it was taken in, so it renders more than the chat does:
`PresentationTheme.patchgramForceMessageAuthorInfo` puts the sender's avatar and name on every
incoming bubble, including the two the chat deliberately leaves bare — a one-to-one conversation
(no group peer to key them off) and a channel post signed by the channel. It is read in
`ChatMessageItemImpl` (the avatar header) and `ChatMessageBubbleItemNode` (the in-bubble name),
which each decide it separately. "Send to chat" falls back to the share picker wherever the account
cannot post — a channel it does not run, a group it is restricted in — via `canSendMessagesToChat`.

Five invariants, none of them compiler-visible:

- **The preview items are built with `backgroundNode: nil`.** A bubble handed a wallpaper node
  draws its backdrop through a `PortalView`, and portal views are invisible to `drawHierarchy` and
  `CALayer.render(in:)` — they export as holes. The wallpaper is drawn as a plain sibling behind
  the bubbles instead. The wallpaper value is still passed to the items so the bubbles keep their
  wallpaper-aware styling whether or not the background is drawn.
- **"Show date" rides on the theme.** `PresentationTheme.patchgramHideMessageStatus` is read in
  exactly one place — `ChatMessageDateAndStatusNode.asyncLayout`, which returns a zero size — so
  every content node collapses the timestamp corner without knowing about the feature. Set it (and
  `forceSync`, so text is on screen before the snapshot) only on a private copy of the theme, never
  on the app-wide instance. A spy marker survives the hiding: that a message was deleted or edited
  is the point of the shot, so the corner is kept and everything but the marker emptied out of it.
  So do the reactions a short message carries inline in that corner (rather than in a row of their
  own) when "Reactions" is on: hiding the time used to hide them too.
- **The render node's horizontal crop relies on the double rotation cancelling out.** The chat list
  is bottom-up: each item node is self-rotated 180° and the container rotates 180° again, so a
  bubble's `contentFrame()` inside its item node is already its x-position in the exported image.
- **A shot sent as a photo must be encoded progressively, and `UIImage.jpegData` cannot do that.**
  `PhotoResources` reads a photo as a byte *prefix*, `0 ..< n`, where `n` comes from the server's
  progressive scan table; and for the sender those offsets index into the local file itself, which
  `applyMediaResourceChanges` hard-links onto the cloud resource after upload. A prefix of a
  progressive JPEG is a whole frame at lower refinement — a prefix of a baseline one is the top rows
  with grey below, in the sender's bubble only, while every other client shows it whole. So the shot
  goes through `compressImageToProgressiveJPEG`. It exists because `compressImageToJPEG` discards
  the `quality:` it is handed whenever its mozjpeg path succeeds, which is always, leaving quality 72
  with 4:2:0 chroma: right for photographs, and for text on flat coloured bubbles a halving of the
  colour resolution in both directions plus ringing around every glyph. The app-wide encoder is left
  alone — only the shot's photo and share paths ask for 88 / 4:4:4. The send-as-*file* paths are
  documents, never read through a scan table, and keep plain `jpegData`.
- **"Send to chat" writes the JPEG to a file and points a `LocalFileReferenceMediaResource` at it.**
  `MediaBox.storeResourceData` defaults to an asynchronous write that is not finished when the
  just-enqueued message first draws itself: the bubble decodes a half-written file and keeps the
  truncated result — a photo cut off halfway with grey below — while the upload, running later off
  the completed file, sends the whole image, so every other client shows it correctly. The declared
  `PixelDimensions` must equal the bytes for the same reason, hence the scale-1 bitmap.
