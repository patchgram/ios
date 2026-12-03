# Voice playback cache storage

Run on macOS:

```sh
python3 Tests/VoicePlaybackCacheStorage/run.py
```

Compiles the production Foundation/Darwin source with a standalone Swift host
harness. It uses actual temporary media files, extended attributes, hardlinks,
symlinks, and a FIFO. A child process verifies fresh-process restoration. No app
build or simulator is needed, and no production cache is accessed.

The persisted attribute is `cc.patchgram.playback.<key>` with a UTF-8 decimal
timestamp. Keys distinguish account, peer, message namespace, and message id.
Deleting the last link to the cached media file deletes its playback marks.
The tests cover exact timestamps, isolated keys/files, cache deletion and
redownload, stale session writes, partial-to-complete hardlink promotion,
clearing, corrupt attributes, invalid samples/durations, and refusal to create
or rewrite media files.
