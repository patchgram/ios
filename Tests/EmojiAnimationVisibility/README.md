# Emoji animation visibility regression

Run `python3 Tests/EmojiAnimationVisibility/run.py` on macOS with Xcode installed.

The runner extracts the actual production frame-delivery loop, target-state
callback, initial-target update, text visibility observer, and reconciliation
method. Host fixtures replace rendering/cache/account dependencies; CGRect
geometry uses CoreGraphics. These checks do not decode animations or simulate
the complete chat UI. The app must also be built through Make.py.

Covered behavior:

- A shared animation with 1,000 registered copies updates only the 12 playing
  copies, including the pixel-buffer and blur paths.
- Reactivation catches up to the current frame without counting another loop.
  Adding a static target still delivers an already cached current frame.
  The actual first-frame loader and explicit frame seeking are unchanged, but
  are not executed by this host harness.
- Reused text layers update playback when layout or energy settings change;
  vertical segment offsets and spoiler visibility are respected.
- Reconciliation of 4,096 emoji keeps the key-comparison count below 100,000,
  rather than the previous approximately 8.4 million comparisons. This is a
  work-count regression, not a wall-clock performance claim.
- Leaving the viewport stops playback; removed emoji layers are released.

The submitted device journals contain no CPU sample of the reported stall and
redact chat IDs in the app log. These tests reproduce concrete excess work in
the emoji path; they do not establish that it is the only cause of lag in chat
3008369750. A before/after device profile remains necessary if lag persists.
