# Usage example videos

A setting's "Show example usage" opens a sheet with a phone mockup that plays the video of a post in the tips channel
(`PatchgramUsageExamples`). The sheet shows only part of the phone, and the video fills exactly that part. This file
says how to make a video that fits without being stretched, blurred, or cut off. The code is
`PatchgramUsageExampleScreen` and `PhoneDemoComponent` (`videoRendering: .decodedAtDisplaySize`).

## The two views

The phone is a photo mockup of the iPhone 18 Pro Max in Silver (`PhoneDemoComponent`, `.iPhone18ProMax`; the asset is
`PremiumUI/Resources/PhoneDemoMockupIPhone18ProMaxSilver.png`), 265x541 pt with a 238x517 pt screen. Of the iPhone 18
mockups its screen is the closest to a Face ID recording's proportions: 238:517 is 0.4603, 1284x2778 is 0.4622 (the
Pro's is 0.4600). The sheet shows a 238x354 pt box of that screen, always its full width, which is the upper or the
lower 354 pt (68.5 %) of the screen's height. The box is what the videos were cut for, so a video made for the earlier
drawn frame (a 238x515 pt screen, the same box) fits the mockup as it is:

| View | Used by | What the box shows |
|---|---|---|
| **Top** | Chat Links | The screen from its top edge down: status bar, the navigation bar, the upper part of a list or chat. |
| **Bottom** | Calculation suggestions, Whisper messages, Add Caption for Sticker | The screen up from its bottom edge: the lower part of a chat, the message field, the keyboard or sticker panel, the home indicator. |

The view of each example is set in `patchgramUsageExampleContent` (`PatchgramSettingsController.swift`). A new example
whose feature lives in the message field, the keyboard, or a panel under it should use the bottom view.

The video is stretched to the box whatever its own shape (as the Premium demos are), so a video of any other aspect
ratio looks squashed. Below the box (top view) or above it (bottom view) the phone is hidden by the sheet, so nothing
outside the box is ever seen.

## File requirements

| | Requirement | Why |
|---|---|---|
| Resolution | **952x1416** (4x the 238x354 pt box). Aspect ratio exactly **119:177** (0.6723). | The largest display is a 13" iPad sheet, about 840x1250 px. The video is decoded straight to the size it is shown at and never enlarged, so a smaller file looks soft there. A larger file only costs download time. |
| Frame rate | **60 fps, constant**. | The player shows frames at their own timestamps. iPhone screen recordings are variable frame rate (a frame only when the screen changes), so convert them to constant 60. Do not send 120: it doubles the decoding for no visible gain. |
| Codec | H.264 (High profile) or HEVC (Main, tagged `hvc1`, not `hev1`), 8-bit 4:2:0 (`yuv420p`), SDR (BT.709). | AVFoundation decodes it in hardware. It does not read `hev1`, and HDR or 10-bit video comes out with the wrong colours. |
| Orientation | Stored upright: the pixels are portrait, with no rotation metadata. | The player reads the frames as stored and ignores a rotation flag, so a rotated file plays sideways. |
| Audio | None (`-an`). | The sheet is muted. |
| Length and size | 6-20 s, at most 8 MB. | The whole file is downloaded before the first frame shows, with a shimmer until then. |
| Loop | The first and the last frame show the same screen. No fade to black, no title cards. | It loops with no pause: the frame after the last is the first. |

## What to keep clear

These parts of the box are covered by the mockup. Pixel values are in the 952x1416 frame.

- **Rounded screen corners:** a continuous curve that leaves the straight edges about 36 pt (about 142 px) from the
  corner. In the top view these are the two top corners of the box, and in the bottom view the two bottom ones.
- **Dynamic Island** (top view only): paint out x 324-628, y 20-112 px. The mockup's own island is smaller and sits
  inside that box (x 375-576, y 31-108 px), so paint the recording's island out and keep the clock and the status
  icons beside it: left in, the recorded island shows as a larger pill around the mockup's. Fill each
  column of the island's box with a blend from the pixel just above it to the pixel just below it, which keeps the
  status bar's background whether it is flat or blurred behind a menu.
- Keep the action itself (the field being typed in, the menu, the result) at least 200 px away from those corners.
  In the bottom view the keyboard takes about half of the box, so keep what happens above it in the upper half.

## Recording and cutting

1. Record the screen on a Face ID iPhone (any of them: their screens are 19.5:9, and the mockup's is too). An iPhone
   SE or an iPad has a different shape. Use the app in its normal state: light or dark theme, no debug overlays, Show
   Touches off unless taps need showing.
2. Cut it with ffmpeg (`brew install ffmpeg`). The crop takes the upper or lower 177/119 of the recording's width (the box's shape) at its full width, then scales it
   to 952x1416:

   Top view:

   ```bash
   ffmpeg -i recording.mov -an -vf "crop=iw:trunc(iw*177/119/2)*2:0:0,scale=952:1416:flags=lanczos,fps=60,format=yuv420p" -c:v libx264 -profile:v high -preset slow -crf 18 -movflags +faststart example-top.mp4
   ```

   Bottom view:

   ```bash
   ffmpeg -i recording.mov -an -vf "crop=iw:trunc(iw*177/119/2)*2:0:ih-oh,scale=952:1416:flags=lanczos,fps=60,format=yuv420p" -c:v libx264 -profile:v high -preset slow -crf 18 -movflags +faststart example-bottom.mp4
   ```

   Add `-ss <start> -to <end>` before `-i` to trim. If the file comes out over 8 MB, raise `-crf` to 20-22. For HEVC
   use `-c:v libx265 -tag:v hvc1 -crf 22` instead of the libx264 options.
3. Check it:

   ```bash
   ffprobe -v error -select_streams v:0 -show_entries stream=codec_name,codec_tag_string,width,height,pix_fmt,avg_frame_rate:stream_side_data=rotation -of default=nw=1 example-bottom.mp4
   ```

   It should report `width=952`, `height=1416`, `pix_fmt=yuv420p`, `avg_frame_rate=60/1`, and no `rotation`. There
   should be no audio stream (`ffprobe -show_streams` lists only one stream).

## Making a take look right

What the published videos (December 2026) do, and what a new one should keep:

- **Every tap is a press.** Hold the finger down for about 0.3 s before lifting, so the app shows its own press
  feedback: the message field's glass swells, menu rows, list rows and stickers in the panel highlight. A
  tap with no time between down and up (synthesized input sends one) skips all of it and the screen reacts as if
  nothing touched it. A long press is held as long as the app needs (a sticker's menu: about 1.8 s). One exception
  in the app itself: an inline bot's result rows highlight only under Old Design
  (`VerticalListContextResultsChatInputPanelItem.setHighlighted`), so there the touch indicator is the only cue.
- **Show where the finger is.** Touch indicators (showtime's tap ring, or Show Touches) mark every tap at the moment
  of contact; on a long press the ring stays while the finger does.
- **Typed text has no keyboard and no caret.** The keyboard covers the bottom view and pulls attention from the
  feature; type into the field without it. Characters come at a steady pace (12-14 per second) and each fades in
  over about 0.3 s instead of popping up.
- **Pace.** Slow enough to follow every step, no idle stretches: cut out pauses while the screen does not change (a
  cut there is invisible) rather than speeding the action up. Leave the result on screen for 2-3 s; it is the point
  of the video.
- **Mark the result** when it is one row among many: Chat Links draws a rounded system-blue frame with a light tint
  around the moved chat, fading in after the switch and out before the row goes.
- **Follow the action.** When a menu or the account switcher opens outside the box, pan the crop smoothly to it and
  back (smoothstep, about 0.5 s each way), only after a long press has been released, so its touch indicator stays
  in view.
- **Loop without a seam.** Start inside the chat, not from the chat list. End by removing what the take added, so
  the last frame shows the first frame's screen: delete the sent messages (the reply too: Select, Delete, Delete for
  me) or remove the link, but never show the menus that do it. Cut from a frame just before the long-press to the
  first frame after the deletion menu has faded, when the rows start to collapse. The Undo toast is above the bottom
  view's box. When the app removes a row with no animation (Remove Link), animate its collapse in the cut instead.
- **Keep the background still.** The animated wallpaper moves on every send and an animated sticker in the chat
  plays when the chat opens, so the first and the last frame would differ. Before recording, in Settings -> Power
  Saving turn off Interface Effects and Sticker Animations, and open the chat a second before the take starts.

## Posting

- Post it in the tips channel as a video, not as a file or a round video. A silent video may be posted as a GIF: that
  works too.
- The sheet plays the file exactly as it was uploaded, not one of the server's lower qualities. The mobile apps may
  re-encode a video when sending it, which changes its size and frame rate. Telegram Desktop sends the file as it is.
  Whichever app you post from, download the video back from the post and run the `ffprobe` check on it.
- The post's text is not shown in the sheet: the name and the description are the client's own, translated in
  `PatchgramLocalizable.xcstrings`. The post link is set per example by the backend (`PatchgramUsageExamples`), so a
  new video goes live without a build. Post the new video as a new post and point the link at it: editing the media
  of the old post does not reach clients that already keep that message.
