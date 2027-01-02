# Two-camera round videos (layer 240) — WIP

Telegram 13.5.2 (beta, no source published as of 2026-12-21) records round videos with both cameras and in several
shapes. This client only **shows** them so far; recording is not done. Everything below was read off the official
client's binary (Swift metadata and IDA) and off real videos it sent, not off source.

## What arrives

`documentAttributeVideo.display_metadata` (`videoMessageDisplayMetadata`): a list of events, each with a `pts` and
one of `trackMap`, `layout`, `shape`, `pipMove`, `pipCorner`. TelegramCore keeps it as its own file attribute,
`TelegramMediaFileAttribute.VideoDisplayMetadata` (`TelegramMediaVideoDisplayMetadata`), so the `Video` case, matched
in some 130 places, keeps its shape. The official client puts it inside `Video`.

Measured, none of it in the schema:

- **Bit-only flags** (from the official client's Api builders): `videoMessageTrackEvent` `instant` is bit 0;
  `videoMessageTrackEventDataLayout` `swapped` bit 0, `pip` bit 1; `videoMessageTrackEventDataPipCorner` `left` bit 0,
  `bottom` bit 1.
- **`pts` counts 1/600 s ticks** in the beta recordings. For example, the second camera turns on at 1255
  (2.092 s) and the first swap starts at 4761 (7.935 s). Keep commands with the same timestamp in wire order.
- **A decoded frame is an atlas** (848×848 in the videos seen): the large camera in a big square, the other in a
  small one beside it, each surrounded by a band of its own edge pixels (48 px around the large one); the rest is
  white. **`trackMap` rectangles are in tenths of a pixel** of that frame. A few hundred milliseconds after the cameras
  change places (`layout.swapped`), an instant `trackMap` swaps the squares so the large camera gets the big one.
- **A camera's square can be blank (white)** during warm-up or a restart.
- **PiP geometry** (official `DualRoundVideoModel`): diameter 0.362 of the bubble, center 0.319 of the bubble off the
  center along both axes. `pipMove` gives the center in tenths of an atlas pixel. In the 480 px slot at (48, 48),
  (4411, 1349) lands at (0.819, 0.181), the upper right corner. The last point (4385, 2379) lands at
  (0.814, 0.396) and shares its timestamp with the command to return to the corner.

**On layer 236 (the default; 240 is Patchgram's experimental switch) the metadata never arrives**, so a video the
server sends then plays as a plain round video of the atlas, unless the server answers with unsupported media. A stored
one that carries metadata and would draw its own shape (`chatRoundVideoDisplaysOwnShape`) shows the
unsupported bubble instead while the switch is off (`ChatMessageBubbleItemNode`); chat list stills and link previews
still draw it.

**While the switch is off the unsupported bubble offers the layer, not an update** (`ChatMessageUnsupportedBubbleContentNode`):
its button opens `pg://settings/experimental-layer-240`. `messageMediaUnsupported` says nothing about the message, so
such a bubble only suggests trying the layer; one with the metadata is named a new round video. On layer 240 the bubble
asks for an update, whose button opens the latest release on GitHub (`PatchgramConst.Links.updates`). Switching the layer on
asks again for the last 100 unsupported messages seen (`AccountViewTracker.refetchUnsupportedMediaOnNewLayer`): without
it each would wait ten hours since it was last asked for. The request waits a second, until the networks are on the new
layer. An open chat lays its rows out again at the switch (`ChatMessageItemAssociatedData.isExperimentalLayerEnabled`),
for the videos that already carry the metadata.

## How it is drawn

The model, the shapes and the still are in `PhotoResources` (`DualRoundVideoTimeline.swift`,
`DualRoundVideoStill.swift`). `TelegramUniversalVideoContent`: `ChatBubbleDualRoundVideoDecoration` replaces `ChatBubbleInstantVideoDecoration` for
a round video whose metadata has a second camera or a shape other than a circle (`chatRoundVideoDecoration` in
`ChatMessageInteractiveInstantVideoNode`).

- The large picture is the content node itself, moved so the large camera's square fills the bubble and masked to
  the shape. The picture-in-picture is a `PortalView` of the same content node, so the video is decoded once.
- `DualRoundVideoMotion` samples the reveal, drag, return to a corner and camera swap at playback time.
  Consecutive drag samples interpolate linearly. A corner command starts at the last point of the drag.
  The swap approximates the beta's arc over 340 ms. The two masks become separate circles before changing
  roles on the matching `trackMap` (158–175 ms in the reference, with a 170 ms fallback). The incoming
  circle then expands into the current shape. Moving the masks leaves the atlas crop and player size alone.
- Shapes are radius profiles (`DualRoundVideoShapePath`, 512 points from the top, clockwise), so any shape morphs into
  any other point by point. The contours are the official `DualRoundVideoShapeProfile`'s, built the same way: the
  parametric heart around its center of mass, drawn halfway to a circle and blurred; a hexagon with rounded corners; a
  superellipse of power 3.5; each scaled to the circle's area, at most 1.06 of the bubble wide and 1.15 tall. So a heart
  or a hexagon reaches a little past the bubble's square, over the frame's band of edge pixels. A still picture cannot,
  so stills and link previews scale the shape to fit (`fittingScale`).
- The playback ring is the plain round video's `InstantVideoRadialStatusNode` given the shape (`setOutline`), as in the
  official client, so its look, seeking by dragging and the paused dimming are the same for every shape. Measured there:
  the node lies 1.5 pt inside the video; white at 0.6; a 4 pt line whose middle is 6 pt inside the node, both moving in
  while paused (`lineMetrics`); the shape moved inwards along its normals, in 720 steps, its profile blurred first where
  it bends tighter than the inset (`InstantVideoRadialStatusLine`); progress goes by angle, not by length.
- Not as there: the official ring is a bitmap redrawn by a POP animation, 60 Hz at most. Here the line is a shape layer
  moved by a display link at the display's full rate while the video plays (Low Power Mode caps it), and the node is
  larger than the ring (`drawingOutset`; the official node by a tenth of the side), so the paused dimming covers a
  heart's sides past the square.
- The picture-in-picture lives in `overlayNode`, which the bubble keeps above its other nodes with the video node's
  geometry, so it covers the ring where the official client cuts the ring out.
- The video's square is as large as a plain round video's, as in the official client, which also lets a heart reach 3% of
  the width past each side. Above and below, the message makes room for every shape the video takes
  (`chatRoundVideoShapeOutsets`, the official formula), and the video moves down by the room above it.
- The bubble behind the video is masked to a circle (`ChatMessageInstantVideoBubbleContentNode`, the bubble's background
  and its wallpaper gradient); for these videos the circle is left out (`chatRoundVideoDisplaysOwnShape`), and only a
  caption's rows and an expanded transcription keep the bubble.
- `DualRoundVideoFrameScan` reads the downloaded file once (AVAssetReader) and records per frame whether each square
  is blank; the picture-in-picture is shown only while its square holds a picture. A video still streaming follows
  the events alone.

- The mute icon of a muted preview keeps 8 pt to the shape's outline (`DualRoundVideoShapePath.badgeCenterY`); the
  official client leaves it 8 pt above the square's bottom, half a point from a squircle's edge.

**Small previews** (the chat list, replies, the pinned message, the panels above the text field, service messages, the
shared files list, statistics) show the still: `chatMessageVideoThumbnail` always, `mediaGridMessageVideo` with
`dualRoundVideoStill: true`, since the bubble's own preview needs the whole frame.

**Link previews** (`ChatMessageInteractiveMediaNode`): a round video there is laid out as a square whatever its frame's
size, or a circle's corner radius on a wide atlas makes an eye. A two-camera one plays through the same decoration,
its `overlayNode` (the picture-in-picture) inside the video node. The still picture under it,
and the only one when autoplay is off, is `DualRoundVideoStill`: the large camera alone, cut out of the atlas in the
first shape. It is masked out while the video plays, since the shape may change.

## Not done

Recording and sending, sticker flip, glass disc, in-video
reactions; the other places a round video shows up (overlay player, gallery).
