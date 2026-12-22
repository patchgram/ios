# PatchgramStickerExport

Patchgram (fork) behaviour. The root `CLAUDE.md` lists every feature guide.

## Patchgram sticker downloads

Opt-in (Appearance → Stickers & Emojis & Keyboard → Download Stickers, `PatchgramSettings.stickerDownloads`,
off by default, mirrored to `PatchgramRuntime.stickerDownloads`; not a profile field, because the backend
refuses unknown profile keys). When on, a sticker, a custom emoji, a message's custom emoji or a whole pack
can be saved as files: "Download" in the message menu (`PatchgramContextMenuAction.downloadSticker`), in
the sticker/emoji long-press menus of the chat panel and the pack sheet, "Download Pack" in the pack
sheet's ••• menu, and a swipe option on pack rows in Settings → Stickers. Everything lives in
`submodules/TelegramUI/Components/PatchgramStickerExport`: "Download" pushes a glass format submenu
into the menu it sits in (original `.tgs`/`.webm`/`.webp`, first-frame PNG, animated GIF; the last
choice is checked), a background job manager (fetch through the media box, convert on one serial
queue, ZIP with `manifest.json`, a small preview of every sticker for the app's own screens), a progress
toast with Cancel, and Sticker Downloads (`pg://appearance/stickers-emojis-keyboard/sticker-downloads`):
running exports with a bar and Cancel, failed ones with Retry (this run of the app only), finished ones
opening a page with a preview grid, Share, Save to Files, Save to Photos, Show in Pack and Delete.
Files are named `<document id>.<ext>`; a pack's ZIP is named after its short name.

Non-obvious:

- **No SVG.** tlottie only rasterizes; it exposes no evaluated vector paths, so "SVG" could only be
  a PNG inside an `<image>` tag.
- **WebM frames are decoded with `unpremultiplyAlpha: false`.** `decodeYUVAPlanesToRGBA` then leaves
  premultiplied BGRA (the device's transparent bitmap layout) in a buffer labelled `32ARGB`; with
  `true` it divides already-straight alpha a second time.
- **The progress toast disables its own timeout** (`UndoOverlayController.setTimeoutDisabled`, a
  fork hook): a `.progress` toast otherwise disappears after five seconds whatever the work is doing.
  Its state object holds its job subscription strongly, because the final nil (job gone) is what
  dismisses it and the job's completion — its other owner — may already be released by then.
