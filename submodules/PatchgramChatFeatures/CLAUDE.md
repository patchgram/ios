# PatchgramChatFeatures

Patchgram (fork) behaviour. The root `CLAUDE.md` lists every feature guide.

## Patchgram downloader

Misc → Downloader (`pg://misc/downloader`, `PatchgramMiscPage.downloader`) holds every link-download switch: TikTok
and X, "Download from other sites" (`linkDownloadOtherSites`, off by default) and the quality options
(`linkDownloadVideoQuality`, `linkDownloadMode`, `linkDownloadAudioFormat`, sent to Cobalt as `videoQuality`,
`downloadMode`, `audioFormat`). None is a profile field.

- **The site list is the Cobalt instance's** (`GET <downloader origin>/` → `cobalt.services`; the origin and key are in
  `PatchgramMediaDownloadConfiguration`): `patchgramLinkDownloadSites` maps each to the hosts its links use. A site
  Cobalt drops comes back as an error and the link stays unsent, so keep the two in step. Which sites work is decided
  by the instance's API key (`allowedServices`). The app asks for `audioBitrate` 320, used only when the sound is
  converted. A failed "other site" sends the link as written; other sites always tunnel (`alwaysProxy`), since a
  direct link may be signed for the server's address.
- **Auto quality** (`linkDownloadVideoQuality` -1, the default) keeps a single video under 200 MB: the size is read
  from the first bytes (`Content-Length`, or Cobalt's `Estimated-Content-Length` for muxed tunnels), and a bigger one is
  cancelled and asked for again a step lower (`max`, 1080, 720, 480, 360); the last step is kept whatever its size.
- A tunnelled file's kind comes from its extension (`patchgramDownloadedItemKind`): an audio-only download is a
  `.mp3`/`.opus`/…, not a video.
- Other sites have their own "Rich message with buttons" and "Source link" (`linkDownloadRichMessage`,
  `linkDownloadSourceLink`); `PatchgramLinkDownloadService.sendsRichMessage` / `showsSourceLink` pick TikTok's or
  theirs. A sound on its own (SoundCloud, "Audio only") is a rich message too.
- A TikTok photo post (pictures plus its sound) goes out as one rich message: a slideshow, the sound as an audio
  block, then the description and buttons; past 20 pictures it falls back to albums.

## Patchgram file rename

"Rename File" in the message menu (`PatchgramContextMenuAction.renameFile`, after Edit) changes a document's
`TelegramMediaFileAttribute.FileName`, the name recipients see. Nothing asks on its own: the menu is the one place,
for any send path. It is offered for a message whose only media is a document (not a sticker, voice, round message,
GIF or video), never in secret chats. Everything is in `PatchgramChatFeatures/Sources/PatchgramFileRename.swift`.

- **Still sending or failed** (a `Local` message): the message is enqueued again with the renamed document on the
  same local resource (text, entities, reply, topic, silent, send-as, spoiler kept), then the old one is deleted, which
  cancels its upload. If it reached the server while the prompt was open, nothing is resent (it would post a copy).
- **Sent and editable**: the server cannot change a sent document's attributes and an `inputMediaDocument` edit keeps
  them, so the data is copied to a new `LocalFileMediaResource` and the message is edited through
  `pendingUpdateMessageManager`, which uploads it again (caption and entities kept). It needs the data on the device;
  otherwise it asks to download first. The thumbnail is copied only if it is local too: the uploader cannot fetch a
  cloud thumbnail through a standalone reference.
