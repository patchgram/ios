# Upgrading the vendored FFmpeg

FFmpeg (currently 9.1: lavc/lavf 63, lavu 61, swr 7) is built from source by the `libffmpeg_build` genrule in
`submodules/ffmpeg/BUILD`. Dropping in a new `Sources/FFMpeg/ffmpeg-<ver>/` tree needs exactly two edits, both in that
file, plus carrying the local patch below forward:

1. **`FFMPEG_VERSION`** — the only place the version is pinned. `build-ffmpeg-bazel.sh` takes it as `$5` and derives
   `$SOURCE_DIR/ffmpeg-$FF_VERSION`.
2. **Prune `ffmpeg_header_paths`** of headers the new release removed (as FFmpeg 8 removed `libavcodec/avfft.h`).
   That list doubles as the genrule's declared `outs`, each `cp`'d twice (to `Public/` and
   `Public/third_party/ffmpeg/`), so a header that no longer exists **hard-fails the build**.

The genrule copies the whole `Sources/FFMpeg/` directory, so remove the outgoing `ffmpeg-<ver>/` tree rather than
leaving it beside the new one. Take the release tarball from ffmpeg.org (it carries `VERSION`, which the git tag does
not) and diff it against the GitHub tag `n<ver>` as an integrity check when `gpg` is not at hand.

## Local patches

The tree is the release tarball plus one hardening line, which a new tree must keep (diff the outgoing tree against
its own release tarball to find anything added since):

- `libavformat/mov.c`, `ff_mov_read_stsd`: `sc->stsd_count = 0;` before the extradata arrays are allocated, so a count
  left from an earlier `stsd` can never index past the new, smaller arrays.

8.1.2 also carried a fix to `libavcodec/aac/aacdec_usac.c` (`nb_elems` stored only after the whole USAC config
parsed); 9.1 has the same fix upstream, so it was dropped.

When surveying for breakage:

- **App consumers are guarded lower-bound only** (`#if LIBAVFORMAT_VERSION_MAJOR >= 59`, and its `< 59` complement),
  so removed APIs sit in dead branches and majors can climb freely. That is why `avcodec_close`, `swr_alloc_set_opts`
  and `av_get_default_channel_layout` still appear in `FFMpegBinding/Sources/*.m` and in the old engine's decoders'
  test-only copy (`submodules/TgVoipWebrtc/BroadcastMedia/Tests/EngineReference/`) although FFmpeg 8 removed them.
- **Don't validate configure component names by grepping `configure`** — it derives them at runtime from
  `libavformat/allformats.c` and `libavcodec/{allcodecs,parsers,bitstream_filters}.c` / `hwaccels.h`
  (`extern const FFOutputFormat ff_<name>_muxer;`). Always control-diff the result against the outgoing version,
  because several names in the flags (`libopus` demuxer/parser, `mp3` parser) have always been inert and otherwise
  read as a fresh regression.
- **Configure matches only `extern const` declarations.** The `libvpx_vp9` encoder was `extern FFCodec` up to 8.1.2,
  so it was never built and `FFMpegVideoWriter` (the media editor's video sticker export) found no VP9 encoder; 9.1
  declares it `const`, which builds it for the first time.

**The AArch64 assembler is plain clang** (`AS="$CC"` in `build-ffmpeg-bazel.sh`); `gas-preprocessor.pl` stays only
for 32-bit ARM. It rewrites GNU syntax into the old Apple syntax, which clang rejects for some forms: FFmpeg 9.1's new
`libavcodec/aarch64/hevcpred_neon.S` failed with `dup.16b v6, v1.b[10]: invalid operand`.

The `pkg-config` shim in `Sources/FFMpeg/` strips version qualifiers and always answers `--exists`, so
`require_pkg_config "dav1d >= 1.0.0"` cannot fail on version — only the wrapper's compile against the vendored headers
can. Verification is the full `Make.py build` (there is no isolated smoke build); afterwards confirm
`bazel-bin/submodules/ffmpeg/Public/libavutil/ffversion.h` reports the new version rather than trusting a cache hit. A
header dropped from the list lingers under `bazel-bin/.../Public/` (bazel does not delete undeclared outputs), so check
its mtime before believing it is live.
