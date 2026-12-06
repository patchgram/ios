# Usage example videos

A setting's "Show example usage" opens a sheet with a phone mockup that plays the video of a post in the tips channel
(`PatchgramUsageExamples`). The sheet shows only part of the phone, and the video fills exactly that part. This file
says how to make a video that fits without being stretched, blurred, or cut off. The code is
`PatchgramUsageExampleScreen` and `PhoneDemoComponent` (`videoRendering: .decodedAtDisplaySize`).

## The two views

The phone mockup is 262x539 pt with a 238x515 pt screen. Its screen has the same proportions as a Face ID iPhone's:
238:515 is 0.4621, and 1284x2778 is 0.4622. The sheet shows a 238x354 pt box of that screen, which is the upper or the
lower 68.7 % (354/515) of the screen's height:

| View | Used by | What the box shows |
|---|---|---|
| **Top** | Chat Links | The screen from its top edge down: status bar, Dynamic Island, the navigation bar, the upper part of a list or chat. |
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

- **Rounded screen corners:** a radius of about 47 pt (about 190 px). In the top view these are the two top corners of
  the box, and in the bottom view the two bottom ones.
- **Dynamic Island** (top view only): x 324-628, y 20-112 px. The real status bar is around it, so a recording keeps
  it in the right place by itself.
- Keep the action itself (the field being typed in, the menu, the result) at least 200 px away from those corners.
  In the bottom view the keyboard takes about half of the box, so keep what happens above it in the upper half.

## Recording and cutting

1. Record the screen on a Face ID iPhone (any of them: their screens are 19.5:9, and the mockup's is too). An iPhone
   SE or an iPad has a different shape. Use the app in its normal state: light or dark theme, no debug overlays, Show
   Touches off unless taps need showing.
2. Cut it with ffmpeg (`brew install ffmpeg`). The crop takes the upper or lower 354/515 of the recording at its full width, then scales it
   to 952x1416:

   Top view:

   ```bash
   ffmpeg -i recording.mov -an -vf "crop=iw:trunc(ih*354/515/2)*2:0:0,scale=952:1416:flags=lanczos,fps=60,format=yuv420p" -c:v libx264 -profile:v high -preset slow -crf 18 -movflags +faststart example-top.mp4
   ```

   Bottom view:

   ```bash
   ffmpeg -i recording.mov -an -vf "crop=iw:trunc(ih*354/515/2)*2:0:ih-oh,scale=952:1416:flags=lanczos,fps=60,format=yuv420p" -c:v libx264 -profile:v high -preset slow -crf 18 -movflags +faststart example-bottom.mp4
   ```

   Add `-ss <start> -to <end>` before `-i` to trim. If the file comes out over 8 MB, raise `-crf` to 20-22. For HEVC
   use `-c:v libx265 -tag:v hvc1 -crf 22` instead of the libx264 options.
3. Check it:

   ```bash
   ffprobe -v error -select_streams v:0 -show_entries stream=codec_name,codec_tag_string,width,height,pix_fmt,avg_frame_rate:stream_side_data=rotation -of default=nw=1 example-bottom.mp4
   ```

   It should report `width=952`, `height=1416`, `pix_fmt=yuv420p`, `avg_frame_rate=60/1`, and no `rotation`. There
   should be no audio stream (`ffprobe -show_streams` lists only one stream).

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
