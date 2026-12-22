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
- **`pts` is milliseconds.**
- **A decoded frame is an atlas** (848×848 in the videos seen): the large camera in a big square, the other in a
  small one beside it, each surrounded by a band of its own edge pixels (48 px around the large one); the rest is
  white. **`trackMap` rectangles are in tenths of a pixel** of that frame. A few hundred milliseconds after the cameras
  change places (`layout.swapped`), an instant `trackMap` swaps the squares so the large camera gets the big one.
- **A camera's square is blank (white)** while that camera warms up (about a second after `pip` turns on) and briefly
  when it restarts.
- **PiP geometry** (official `DualRoundVideoModel`): diameter 0.362 of the bubble, center 0.319 of the bubble off the
  center along both axes. `pipMove` has not been seen in a real video; its units are a guess (ten-thousandths of the
  bubble).

## How it is drawn

`TelegramUniversalVideoContent`: `ChatBubbleDualRoundVideoDecoration` replaces `ChatBubbleInstantVideoDecoration` for
a round video whose metadata has a second camera or a shape other than a circle (`chatRoundVideoDecoration` in
`ChatMessageInteractiveInstantVideoNode`).

- The large picture is the content node itself, moved so the large camera's square fills the bubble and masked to
  the shape. The picture-in-picture is a `PortalView` of the same content node, so the video is decoded once.
- Shapes are radius profiles (`DualRoundVideoShapePath`, 180 points from the top, clockwise), like the official
  `DualRoundVideoShapeProfile`, so any shape morphs into any other point by point. The contours are ours.
- The decoration draws its own progress along the shape; the bubble hides its round ring for such videos (no seek by
  dragging yet). The picture-in-picture and the progress live in `overlayNode`, which the bubble keeps above its
  other nodes with the video node's geometry.
- `DualRoundVideoFrameScan` reads the downloaded file once (AVAssetReader) and records per frame whether each square
  is blank; the picture-in-picture is shown only while its square holds a picture. A video still streaming follows
  the events alone.

**Link previews** (`ChatMessageInteractiveMediaNode`): a round video there is laid out as a square whatever its frame's
size, or a circle's corner radius on a wide atlas makes an eye. A two-camera one plays through the same decoration,
without the progress line, its `overlayNode` (the picture-in-picture) inside the video node. The still picture under it,
and the only one when autoplay is off, is `DualRoundVideoStill`: the large camera alone, cut out of the atlas in the
first shape. It is masked out while the video plays, since the shape may change. A reply's thumbnail
(`ChatMessageReplyInfoNode`) is the same still.

## Not done

Recording and sending; the official swap path (an arc with the circles parting), sticker flip, glass disc, in-video
reactions; the other places a round video shows up (overlay player, chat list thumbnail, gallery).
