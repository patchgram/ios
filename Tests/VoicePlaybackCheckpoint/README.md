# Remembered voice and round-video playback

Run the host-only regression checks from the repository root:

```sh
python3 Tests/VoicePlaybackCheckpoint/run.py
python3 Tests/VoicePlaybackCheckpoint/round_video.py
python3 Tests/VoicePlaybackCheckpoint/playlist.py
python3 Tests/VoicePlaybackCacheStorage/run.py
python3 Tests/PatchgramSettings/run.py
```

These commands compile small macOS test executables, not the iOS app.

- `run.py` compiles the production checkpoint reducer: pause/close, playback rate,
  buffering, repeated seeks with an unchanged seek ID, completion and late silent
  preview callbacks after stopping.
- `round_video.py` extracts the production scheduled start branch, overlay forwarding
  method and chunk-player seek implementation. Platform views/decoders are stubbed;
  it verifies that a saved timestamp reaches the player instead of being reset by
  the default `.start` command.
- `playlist.py` extracts the production snapshot pipeline and compiles actual
  SwiftSignalKit. A background read is deliberately queued for main-thread delivery
  before another playlist item is selected. The cancelled result must not replace
  the newer selection. `--baseline` reproduces the former delivery placement and
  is expected to fail.
- The separate storage suite uses real files/xattrs and tests media deletion,
  partial-to-complete hardlinks, replacement identity, account/message isolation
  and process restart. Settings tests cover the default-off toggle and persistence.

After an explicitly requested app build, verify on iPhone:

1. Enable **Settings > Patchgram > Messages > Round Videos & Voice Messages >
   Remember playback position**.
2. Play and pause a voice message and a round video; close playback, leave the chat
   and restart the app. Both should retain their progress and resume from it.
3. Seek repeatedly during buffering; close playback and verify the latest position.
4. Finish playback; starting the same message again should begin at zero.
5. Remove one of the files using storage management. Only that file's progress
   should reset; after re-download it should still start at zero.
6. Disable the toggle. Existing playback behavior should return, without saved
   progress being shown. View-once/short-lived secret messages must never persist
   a position, and music playback must remain unchanged.

Host checks do not verify iOS compilation, waveform/ring rendering, background
lifecycle delivery, or actual audio/video decoding. Those require an app build and
runtime verification.
