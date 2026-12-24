# PatchgramUsageExampleScreen

Patchgram (fork) behaviour. The root `CLAUDE.md` lists every feature guide.

## Patchgram usage examples

A setting's "Show example usage" icon opens `PatchgramUsageExampleScreen`
(`submodules/TelegramUI/Components/PatchgramUsageExampleScreen`): the example post's video in an iPhone 18 Pro Max
mockup (`PhoneDemoComponent`'s `.iPhone18ProMax`), with the
feature's name and description. The description is the client's own (`patchgramUsageExampleContent` in
`PatchgramSettingsController.swift`, translated in `PatchgramLocalizable.xcstrings`); only the video comes from the
post (`PatchgramUsageExamples`, served by the backend), so a video can change without a build. A new example needs a
`PatchgramUsageExamples.Link` and an entry in `patchgramUsageExampleContent`, which also picks the part of the phone the
sheet shows (`PhoneArea`: the top, or the bottom for features used from the message field and its panels: calculation
suggestions, whispers, sticker captions). A post's video must be cut for
the part it fills (aspect 119:177, 952x1416, 60 fps, stored upright): `docs/patchgram-usage-example-videos.md`. The video plays through `PhoneDemoComponent` with `videoRendering: .decodedAtDisplaySize`:

- **The posts are full-resolution screen recordings** (the first was HEVC 1284x2778, 60 fps, with no server
  qualities), and the app's player decodes at the file's size: it held 13 frames of 5.6 MB and FFmpeg's per-picture
  tables, about 95 MB, plus an 18 MB placeholder thumbnail drawn at `hintDimensions / 2` x screen scale. The sheet's
  mode reads the file with `AVAssetReader`, has VideoToolbox decode straight to the pixel size the phone shows it
  (aspect kept, never above the file's size) and presents the frames on an `AVSampleBufferDisplayLayer` timebase at
  the file's frame rate; measured, the process then keeps one 2 MB frame. The decoder runs in the system's media
  service, so Allocations shows one short IOSurface mapping per frame: that is not a leak.
- Premium "What's Included" plays its demos the same way: every page of `PremiumLimitsListScreen` and of Old
  Design's `PatchgramLegacyPremiumLimitsListScreen` passes `.decodedAtDisplaySize`, so a page added to either must
  pass it too (measured on an iPhone 13 Pro Max, opening it and paging through five pages: the live memory those
  steps added fell from about 134 MB to about 50 MB, among it two 17.67 MiB buffers and twelve 1.19 MB decoded
  frames that are gone). The other `PhoneDemoComponent`s (`PremiumDemoScreen`, `GiftDemoScreen`) keep `.standard`.
- The reader needs a plain file, and the media cache may be encrypted, so the video is copied to
  `<account>/patchgram-demo-videos/<file id>.mp4` (`PatchgramDemoVideoCache`) and stays there: the next opening plays it
  without a fetch or a copy. Storage Usage clears the folder with "Misc". Every export calls `prepareDirectory` first,
  which removes a killed export's leftover before any export of this process can run.
- Delivering `take(1)`'s value and completion onto a concurrent queue (`deliverOn(Queue.concurrentDefaultQueue())`)
  lets the completion overtake the value, which is then dropped; the file export therefore runs inside its own
  signal.
- **A stopped session must stop the layer's media request before it returns** (`PhoneDemoScaledVideoSession.invalidate`).
  Its caller drops the session at once; a request left running keeps calling its block while the layer can take
  frames, the block (holding the session weakly) enqueues nothing, and a thread spins at 100% for as long as the layer
  lives. Paging through What's Included left four of them (400% CPU, thermal state Serious); stopped synchronously, the
  idle window costs about 30% of a core in a debug build (looped video and the SceneKit decoration).
