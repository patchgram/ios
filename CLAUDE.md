# CLAUDE.md

This file provides guidance to AI assistants when working with code in this repository.

## Build

If `CLAUDE.local.md` exists, its build command and verification rules replace the ones in this section.

The app is built using Bazel via the `Make.py` wrapper. There is no selective per-module build — the only supported invocation builds the full `Telegram/Telegram` target.

Signed App Store builds use the `Telegram/Patchgram` target with a distribution codesigning configuration of your own.

**Command:**

```sh
python3 build-system/Make/Make.py --overrideXcodeVersion \
 --cacheDir ~/telegram-bazel-cache \
 build \
 --configurationPath build-system/appstore-configuration.json \
 --gitCodesigningRepository git@gitlab.com:peter-iakovlev/fastlanematch.git \
 --gitCodesigningType development --gitCodesigningUseCurrent --buildNumber=1 --configuration=debug_sim_arm64
```

Add `--continueOnError` after `build` (forwards to bazel's `--keep_going`) when verifying changes that may surface errors in many files at once — it lets the full set of errors land in one pass instead of stopping at the first failing target.

This build needs `TELEGRAM_CODESIGNING_GIT_PASSWORD` in the environment (CI sets it). Without it nothing is built, and the exit code may still be 0: look for `Build completed` in the log.

**Running tests.** `Make.py test` runs Bazel tests (same config + codesigning as `build`, forced `debug_sim_arm64`), iOS
and host (macOS) tests in one bazel run that builds only tests and runs every one even after another failed. With no
option it runs every test of the workspace (`--suite all`: `//...` but what `.bazelignore` leaves out, vendored trees
with Bazel files of their own and symlinked second copies of packages; wildcards skip `manual` tests), about 80 minutes
on a warm cache, 40 of them `ComposerHarnessTests`.
`--suite sync` runs state sync's: both TelegramCore targets (old path and Lean core path), the Lean
core's proofs (which every app build checks too) and `#guard`s and the Lean runtime's tests, about 30
minutes, mostly the two TelegramCore targets side by side. **Every change to state sync or the Lean core runs it**
(`Sources/State/`, `TelegramCore/SyncCore/`, `Tests/StateSync/`, `third-party/lean-runtime/`); no CI job does. The suites
are `TEST_SUITES` in `Make.py`; a suite runs four tests at a time (`TEST_SUITE_JOBS`), since more at once timed tests
out and filled the disk, and those tagged `exclusive` (timed checks that broke beside other tests) alone after the rest.
`--target <label>` runs one test instead (or one package's, `//<package>:all`); repeated, it runs several side by
side in one bazel run, e.g.:

```sh
source ~/.zshrc 2>/dev/null; python3 build-system/Make/Make.py --overrideXcodeVersion --cacheDir ~/telegram-bazel-cache \
 test --configurationPath build-system/appstore-configuration.json \
 --gitCodesigningRepository git@gitlab.com:peter-iakovlev/fastlanematch.git \
 --gitCodesigningType development --gitCodesigningUseCurrent --target //submodules/TextFormat:TextFormatTests
```

The first app-side `ios_unit_test` is `//submodules/TextFormat:TextFormatTests` (the mention/date link codecs). An `ios_unit_test` here needs an `ios_test_runner` pinned to a real device/OS (e.g. `iPhone 17` / `26.5`) — the default runner picks an invalid device and the test process exits 15.

**A failing iOS test run must not sit in `simctl diagnose`** for up to 10 minutes after its last test:
`MODULE.bazel` patches xctestrunner so that it does not (why, and what the patch changes:
`build-system/bazel-patches/CLAUDE.md`). **If a failing run still
stalls after its `Test Suite … failed` line:** `pgrep -fl "simctl diagnose"`. A hit means the patch is not in effect;
killing that process is safe (it only collects logs) and the run returns at once with its real result. Scripts that call
xcodebuild themselves pass `-collect-test-diagnostics never`, as two arguments.

Pure C++ units have host `cc_test`s that bypass Make.py entirely (macOS build, no codesigning):
`./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TgVoipWebrtc:broadcast_audio_core_test --test_output=all`
(likewise `:mtproto_dtls_transport_test`, the AV1 ones `:svt_av1_encoder_test`, `:av1_round_trip_test`,
`:av1_videotoolbox_decoder_test`, `:av1_platform_factories_test`, `:av1_send_codec_test`, `:av1_encoder_fallback_test`, the 1:1 call's
`:video_stats_log_test`, the debug playout recording's `:call_playout_recorder_test` (`TG_CALL_PLAYOUT_WAV=1`), the iOS camera capturer's frame rotation `:camera_frame_rotation_test`, group AV1's
`:group_video_payload_types_test`, `:av1_top_stream_encoder_test`, `:av1_top_layer_factory_test`,
`:group_av1_decision_test` and
`//third-party/svt-av1:svt_av1_api_test`, and outside tgcalls `//third-party/libprisma:SyntaxHighlighterTests` and
`//third-party/webrtc:neteq_normal_test`, NetEq in our WebRTC fork, whose header gives the ASan flags it needs; Opus
DRED in group calls: `//third-party/opus:opus_dred_smoke_test`, `//third-party/webrtc:opus_dred_encoder_test`,
`:opus_dred_decoder_test`, `:neteq_dred_test`, `//submodules/TgVoipWebrtc:group_opus_dred_test` (and
`:group_opus_dred_unavailable_test`, the same against a build without DRED; libopus is built without its neural
weights, which these read from the blob `//third-party/opus:opus_dnn_weights`), and the quality report
`bazel run //third-party/webrtc:opus_dred_quality`, design `docs/superpowers/specs/2026-11-26-opus-dred-group-calls-design.md`).
`//third-party/libprisma:SyntaxHighlighterTests` (added 2026-09-25) compiles only libprisma's pure-C++ core
(not `Syntaxer.mm`, which needs UIKit) plus header-only `boost_regex`, loads the real shipped
`grammars.dat` (passed via the target's `args = ["$(location Resources/grammars.dat)"]`), and pins the
**code-block highlighter recursion bound** — highlighting a `brightscript` block whose grammar has a
token cycle used to recurse `tokenize()`/`matchGrammar()` without limit and kill the process with a
stack overflow (a remote DoS: the block is highlighted on receipt). `SyntaxHighlighter::kMaxTokenizeDepth`
(128; ~1.1 KiB of stack per level, measured) caps it and degrades gracefully to plain text at the cap.
Upstream `TelegramMessenger/libprisma` does **not** fix this (checked at HEAD 07ff1fcc, 2026-09-21):
the recursion has no bound there and the regenerated `grammars.dat` still ships the cycle, so pulling
upstream is not a substitute for the cap. The tgcalls ones follow a plain `CHECK_TRUE` + `main()` pattern, are listed
explicitly in `submodules/TgVoipWebrtc/BUILD` (group sources are not globbed), and must be added to the
`exclude:` list in `tgcalls/Package.swift` so SwiftPM does not compile their `main()`. The first run compiles
WebRTC for the host (~2.5 min); later runs take seconds. Note the binary is version-stamped and
arch-suffixed (`bazel-9.2.0-darwin-arm64` since 2026-09-14, was `bazel-8.4.2-darwin-arm64`), not the
bare `bazel-8.4.2` the tgcalls CLAUDE.md names; `versions.json` is the single pin.

Host `swift_test`s run the same way (`… bazel-9.2.0-darwin-arm64 test //submodules/MetalEngine:MetalPipelineCacheTests`; one test
via `--test_filter=MetalPipelineCacheTests/<name>`, comma lists are not supported): `MetalPipelineCacheTests` (runs
on the Mac's GPU), `//submodules/MTProtoRustEngine:MTProtoRustEngineMappingTests`,
`//submodules/UrlWhitelist:UrlWhitelistTests`, `//submodules/MosaicLayout:MosaicLayoutTests` (the album mosaic engine),
`//third-party/widget-sandbox:WidgetSandboxIntlTests`,
`//submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:ChatInputDictationEngineTests` (tinyasr + tinylid with
their real models: the dictation's language choice, coordinator and replayed clips),
`//submodules/TelegramUI/Components/StreamingTextReveal:StreamingTextRevealTests` (the streamed-message reveal pace),
`//Tests/WatchAppModel:WatchAppModelTests` (the embedded watch app's message model, `Telegram/CLAUDE.md`),
`//submodules/TelegramUI/Components/ChatList/ChatListV2Model:ChatListV2ModelTests` (chat list v2's rules),
`//submodules/TelegramUI/Components/MediaEditor/StoryCaptionsModel:StoryCaptionsModelTests` (story captions' phrasing and wrapping),
`//submodules/TelegramAudio:AudioSessionConcurrencyPolicyTests` (the concurrent audio session's policy),
`//submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode:GiftSearchIndexTests` (the gift grid's search index),
`//submodules/TelegramUI/Components/Chat/TopMessageReactions:ReactionMenuFilesTests` (a message menu's reactions never wait for the server).

`MetalPipelineCacheTests` (added 2026-10-01) compiles only
`MetalPipelineCache.swift` + `MetalBinaryArchiveSerialization.swift` and runs on the Mac's GPU, because
the simulator has no binary archives (serializing fails an assertion there). It pins an **Apple bug**: a
`MTLBinaryArchive.serialize(to:)` whose final file move fails does not throw — Metal frees the error on
the compiler's reply thread and the caller crashes retaining it (device crash on iOS 26.3, reproduced on
macOS 27). `MetalBinaryArchiveSerialization` hooks that one `NSFileManager` call to keep the error alive;
the target sets `NSZombieEnabled` so a regression fails deterministically.

`//submodules/UrlWhitelist:UrlWhitelistTests` (added 2026-10-06) is a host `swift_test` like
`MTProtoRustEngineMappingTests`, run the same way. It pins `externalUrlWithLoginPart`, the check that
makes opening a link with a login part in front of its host ask first: in
`https://telegram.org∕test∕@evil.org` the `∕` (U+2215) is not a slash, so `telegram.org∕test∕` is a user
name and the link opens evil.org. The check runs in the external-URL opener (`openExternalUrlImpl`),
which every external link leaves through, including the openers that never ask about anything (admin
log, Instant View), and its parse is the opener's own (`canonicalExternalUrl`, now in `UrlWhitelist`).
The prompts in `openUserGeneratedUrl` and `TextLinkHandling` also flag such links. Every prompt, and
the title of every long-press link menu (`displayUrlRevealingLoginPart`; Copy still copies the link as
written), shows the address without the login part, and accepting a prompt records the address
(`noteLoginPartConfirmed`) so the opener does not ask a second time. The check stays out of `parseUrl`,
whose `concealed` flag also makes the shared-links list title a link with its whole address instead of
its host.

**App-side `ios_unit_test` targets**, each run via `--target` (what each one pins, and what app code can and cannot do
in a test process: [`docs/app-unit-tests.md`](docs/app-unit-tests.md)): `//submodules/TextFormat:TextFormatTests`,
`//submodules/Postbox:PostboxTests` (add new Postbox regression tests under `submodules/Postbox/Tests/`),
`//submodules/TelegramCallsUI:TelegramCallsUITests`, `//submodules/TelegramVoip:TelegramVoipTests`,
`//submodules/TelegramAudio:TelegramAudioTests`,
`//submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode:ChatTextInputPanelNodeTests`,
`//submodules/TelegramUI/Components/Chat/ChatMessageTextBubbleContentNode:ChatMessageTextBubbleContentNodeTests`,
`//submodules/TelegramUI/Components/PeerInfo/PeerInfoPaneNode:PeerInfoPaneNodeTests`,
`//submodules/TelegramUI/Components/PeerInfo/ProfileModel:ProfileModelTests`,
`//submodules/TelegramUI/Components/PeerInfo/ProfileMotion:ProfileMotionTests`,
`//Telegram/NotificationService:NotificationServiceTests`, `//Telegram:IntentsExtensionTests`,
`//Telegram:WidgetExtensionTests`,
`//submodules/TelegramUI/Components/Chat/EditableTokenListNode:EditableTokenListNodeTests`,
`//submodules/PeerAvatarGalleryUI:PeerAvatarGalleryUITests`, `//submodules/GalleryUI:GalleryUITests`,
`//submodules/MediaPlayer:UniversalMediaPlayerTests`,
`//submodules/UndoUI:UndoUITests`, `//submodules/SearchBarNode:SearchBarNodeTests`,
`//submodules/AttachmentUI:AttachmentUITests`,
`//submodules/WebUI:WebUITests`,
`//submodules/UrlHandling:UrlHandlingTests`,
`//submodules/ListSectionHeaderNode:ListSectionHeaderNodeTests`,
`//submodules/ShareItems:ShareItemsTests`,
`//submodules/ContactsPeerItem:ContactsPeerItemTests`,
`//submodules/ContactListUI:ContactListUITests`,
`//submodules/PeerInfoUI:PeerInfoUITests`,
`//submodules/TelegramUI/Components/ChatControllerInteraction:ChatControllerInteractionTests`,
`//submodules/ReactionSelectionNode:ReactionContextGeometryTests`,
`//submodules/TelegramUI/Components/ContextControllerImpl:ContextControllerImplTests`,
`//submodules/PasswordSetupUI:PasswordSetupUITests`,
`//submodules/ItemListUI:ItemListUITests`,
`//submodules/ItemListPeerActionItem:ItemListPeerActionItemTests`,
`//submodules/LegacyMediaPickerUI:LegacyMediaPickerUITests`,
`//submodules/TelegramUI/Components/ChatTitleView:ChatTitleViewTests`,
`//submodules/TelegramUI/Components/Chat/ChatEmptyNode:ChatEmptyNodeTests`,
`//submodules/TelegramUI/Components/Chat/ChatHistoryListViewBackend:ChatHistoryListViewBackendTests`,
`//submodules/TelegramUI/Components/InteractiveTextComponent:InteractiveTextComponentTests`,
`//submodules/TelegramUI/Components/Chat/ChatSendStarsScreen:ChatSendStarsScreenTests`,
`//submodules/TelegramUI/Components/Stories/StoryContainerScreen:StoryContainerScreenTests`,
`//submodules/TelegramUI/Components/PeerAllowedReactionsScreen:PeerAllowedReactionsScreenTests`,
`//submodules/TelegramUI/Components/PeerInfo/PeerInfoRatingComponent:PeerInfoRatingComponentTests`,
`//submodules/TelegramUI/Components/LegacyMessageInputPanel:LegacyMessageInputPanelTests`,
`//submodules/TelegramUI/Components/VideoMessageCameraScreen:VideoMessageCameraScreenTests`,
`//submodules/TelegramUI/Components/EntityKeyboard:EntityKeyboardTests`,
`//submodules/TelegramUI/Components/MediaGrid:MediaGridAccessibilityTests`,
`//submodules/SparseItemGrid:SparseItemGridTests`,
`//submodules/TelegramUI/Components/DCTMultiAnimationRendererImpl:DCTMultiAnimationRendererImplTests`,
`//submodules/TelegramUI/Components/DCTAnimationCacheImpl:DCTAnimationCacheImplTests`,
`//submodules/TelegramPresentationData:TelegramPresentationDataTests`,
`//submodules/TranslateUI:TranslateUITests`,
`//submodules/TelegramUI/Components/TextProcessingScreen:TextProcessingScreenTests`,
`//submodules/TelegramUI/Components/ShareScreen:ShareScreenTests`,
`//submodules/TelegramUI/Components/Chat/ChatCompanion:ChatCompanionTests`,
`//submodules/TelegramUI/Components/GlassBackgroundComponent:GlassBackgroundComponentTests`,
`//submodules/TelegramUI/Components/Chat/ChatSideListPanel:ChatSideListPanelTests`,
`//submodules/TelegramUI/Components/PeerInfo/AccountPeerContextItem:AccountPeerContextItemTests`,
`//submodules/TelegramUI/Components/Stories/StoryFooterPanelComponent:StoryFooterPanelComponentTests`,
`//submodules/TelegramUI/Components/MediaScrubberComponent:MediaScrubberComponentTests`,
`//submodules/TelegramUI/Components/ChatList/ChatListV2ListHost:ChatListV2ListHostTests`,
`//submodules/TelegramUI/Components/MotionBake:MotionBakeTests` (a layer subtree recorded onto a flight: the chat list's and
News's headers),
`//submodules/TelegramUI/Components/ListViewItemCoreListHost:ListViewItemCoreListHostTests`,
`//submodules/TelegramUI/Components/MinimizedContainer:MinimizedContainerTests`,
`//submodules/MtProtoKit:MtProtoKitTests` (also `swift test` in `submodules/MtProtoKit` on macOS), and the targets the
subsystem guides name. `PresentationStrings` cannot be built in a test process (it asserts without the app bundle's
`PresentationStrings.data`), so keep a decision under test strings-free. The RichTextEditor SwiftPM package keeps its
own suite (`swift test` / `Scripts/iostest.sh`). Most modules still have no tests.

### Verification runs: minutes, and no release build for compiler crashes

A change is verified with the debug build and the tests, not with a local `release_sim_arm64`, `-Osize`/WMO or
`release_arm64` build whose only purpose is to catch a release-only compiler crash (such as the SimplifyCFG one
below): CI's release build catches those, and a local one costs 15-25 minutes. Build release locally when the change
is itself release-only: the framework export lists (a new extension, app library or framework; `Telegram/CLAUDE.md`),
per-module `-O` code or anything measured at release optimization (size, timing), or a signed build for a device.
Gates are sized to finish in minutes (seed counts of hundreds, not thousands; a 20-run loop only for an ordering
change), and anything that needs no iOS runs natively on the Mac.

### Updating the running simulator after a rebuild (whole-`.app` copy)

`simctl install` will NOT replace an already-installed app when the build number is unchanged (installd keeps a hard-link cache), so a rebuilt binary silently doesn't take effect. **Preferred fix: copy the whole freshly-built `.app` over the installed bundle in place.** This is more robust than swapping only the `Frameworks/TelegramUIFramework` binary (no risk of app↔framework version skew), and it preserves the account/login because the **data container is a separate path** (`.../data/Containers/Data/Application/<uuid>/`, keyed by bundle id) — only the **bundle** container is replaced, and the install-DB entry stays valid since the path + bundle id are unchanged.

```sh
K3=FA6F7462-AA97-42FE-9E57-8DA0593CE756   # iPhone 17 Pro K3 (use the dedicated K-sims, not the shared default)
BUNDLE=ph.telegra.Telegraph
# Fresh build output. Go through `bazel-bin`, which bazel repoints at
# the LAST BUILD's configuration. Do NOT `find` under `bazel-out`: it keeps one directory per
# configuration you have ever built, so `… | head -1` can hand you a stale *device* archive. That copies
# fine and then refuses to launch ("request was denied by service delegate (SBMainWorkspace)"), which
# reads like a crash rather than an arch mismatch — and `lipo -archs` does not disambiguate, since device
# and simulator arm64 slices both report plain `arm64`.
# SOURCE THE .ipa, NOT `Telegram_archive-root/`. The archive-root directory is only rewritten when
# the packaging step actually re-runs; on a cache-hit incremental build it is left behind holding a
# PREVIOUS build's binaries, and nothing about it looks stale (see the note below). The .ipa is
# rewritten every build and carries a real mtime.
STAGE=$(mktemp -d)
unzip -q -o bazel-bin/Telegram/Telegram.ipa -d "$STAGE"
SRC="$STAGE/Payload/Telegram.app"
DEST="$(xcrun simctl get_app_container "$K3" "$BUNDLE" app)"   # installed bundle path
# GUARD before the destructive rm: never rm the installed app unless SRC actually resolved,
# or a failed cp leaves the sim with NO app installed (relaunch then fails).
[ -x "$SRC/Telegram" ] || { echo "no fresh bundle at SRC=$SRC — aborting"; exit 1; }
xcrun simctl terminate "$K3" "$BUNDLE" 2>/dev/null            # terminate before replacing the running binary
rm -rf "$DEST" && cp -Rp "$SRC" "$DEST"                        # replace bundle in place; data container untouched
xcrun simctl launch "$K3" "$BUNDLE"
```

The sim ignores code signing, so the unsigned bundle runs fine.

**`Telegram_archive-root/` goes stale silently — do not install from it.** It is written by the
Make.py wrapper's post-build packaging, which only re-runs when the packaging action itself is not a
cache hit. After an incremental build (`Build completed successfully, 21 total actions`, ~30s) the
directory is simply left as it was, still holding a PREVIOUS build's binaries, while
`bazel-bin/Telegram/Telegram.ipa` *is* rewritten. Demonstrated 2026-08-20: one build produced an
archive-root framework and an .ipa framework with different md5s, the archive-root one still
containing symbols from source that had already been reverted.

There is no cheap way to eyeball the staleness, which is what makes it dangerous:
- **mtime cannot detect it.** Bazel stamps a reproducible `Jan 1 1980` on everything under
  archive-root, so the stale copy and a fresh one look identical.
- The stale bundle launches and behaves normally — it is simply *older code*. The failure mode is
  "I am debugging behaviour that is not in the source I am reading", which can burn an entire
  investigation before anyone suspects the bundle. It did exactly that once already.

So the recipe above unzips the `.ipa` instead. If you ever do copy from archive-root, verify first:
`md5 -q .../Telegram_archive-root/Payload/Telegram.app/Frameworks/TelegramUIFramework.framework/TelegramUIFramework`
against the same path unzipped out of the `.ipa`, and treat a mismatch as stale.

(The older framework-only `cp` of `TelegramUIFramework` still works and is faster, but prefer the
whole-`.app` copy to avoid version skew.)

### Driving the simulator UI: use the Xcode MCP server

**XcodeBuildMCP is configured for this project** (`~/.claude.json` → `projects["…/telegram-ios"].mcpServers.XcodeBuildMCP`, run as `npx -y xcodebuildmcp@latest mcp`). Its tools appear as `mcp__XcodeBuildMCP__*` and are the way to **interact with** a running simulator — screenshots, `describe_ui` accessibility dumps, taps/swipes/typing, log capture. Reach for it whenever a change needs verification that a build alone can't give: flipping a Debug Settings flag, opening a chat, scrolling a list, checking that something rendered.

Do **not** fall back to `cliclick` / `osascript` / `screencapture -R` for this. Those need macOS Accessibility and Screen Recording privileges that the terminal running Claude Code does not have (`cliclick` reports "Accessibility privileges not enabled"; `screencapture -R` fails with "could not create image from rect"), and with several K-sims booted at once there is no way to identify the right Simulator window anyway. `xcrun simctl io <udid> screenshot` **does** work without extra privileges and is fine for a passive look, but it cannot drive anything.

If the `mcp__XcodeBuildMCP__*` tools are absent from a session's tool list (it has happened — the server is configured but its tools weren't exposed), say so and hand the interactive checks to the user rather than attempting the privilege-blocked fallbacks.

**Simulators get slow with time and need periodic restarts.** After hours of use (installs, test runs, recordings) a
simulator's input path slows down: on 2026-11-16 every axe event on K2 took about a second, so a scripted 60 Hz drag
arrived as one move per second and a "fling" as a slow drag, while nothing on screen looked wrong. Restart it
(`xcrun simctl shutdown <udid>; xcrun simctl boot <udid>`, after checking that nobody is using it) before gesture or
timing checks and whenever a single `axe touch` takes more than a fraction of a second (`time axe touch …`), and read a
gesture check's recorded frames, not only where the content came to rest.

### Streaming a connected device's log

Telegram's log files (app and call logs) live in the app group container, which `xcrun devicectl device copy from`
cannot read (it allows only `Library`, `Documents` and `tmp`). A debug build launched with `TG_LOG_TO_CONSOLE=1` prints
the app log and the calls' WebRTC log to stdout instead, which `devicectl` streams:
`xcrun devicectl device process launch --console --terminate-existing --device <udid> -e '{"TG_LOG_TO_CONSOLE":"1"}'
ph.telegra.Telegraph > log.txt` (debug builds only: `AppDelegate`, `installConsoleCallLogSinkIfRequested`).

### Animated text

**Never animate a text view's size.** A text that changes inside an animated update gets its new bounds at once, and
only its position animates, about an anchor point at the edge it is aligned to. `VStack` and `HStack` animate their
children's bounds, so such a text must not sit in one. The technique and where ComponentFlow does it for you:
[`AGENTS.md`](AGENTS.md), "Animated text: anchor it, never animate its size".

### Upgrading the vendored FFmpeg

FFmpeg is built from source by the `libffmpeg_build` genrule in `submodules/ffmpeg/BUILD`. Dropping in
a new `Sources/FFMpeg/ffmpeg-<ver>/` tree needs exactly two edits, both in that file (7.1.1 → 8.1.2,
done 2026-08-01, and 8.1.2 → 9.1, done 2026-12-07, were each a one-line change), plus carrying the
tree's local patch forward (`submodules/ffmpeg/CLAUDE.md`, "Local patches"):

1. **`FFMPEG_VERSION`** — the only place the version is pinned. `build-ffmpeg-bazel.sh` takes it as
   `$5` and derives `$SOURCE_DIR/ffmpeg-$FF_VERSION`.
2. **Prune `ffmpeg_header_paths`** of headers the new release removed. That list doubles as the
   genrule's declared `outs`, each `cp`'d twice (to `Public/` and `Public/third_party/ffmpeg/`), so a
   header that no longer exists **hard-fails the build**. 8.x dropped `libavcodec/avfft.h`
   (deprecated lavc 60.25.100, removed in FFmpeg 8); nothing here uses the avfft API.

Two non-obvious things when surveying for breakage:

- **App consumers are guarded lower-bound only** (`#if LIBAVFORMAT_VERSION_MAJOR >= 59`, and its
  `< 59` complement), so removed APIs sit in dead branches and majors can climb freely — 9.1 is
  lavc/lavf 63, lavu 61, swr 7. That is why `avcodec_close`, `swr_alloc_set_opts` and
  `av_get_default_channel_layout` still appear in `FFMpegBinding/Sources/*.m` and
  `tgcalls/group/{AudioStreamingPart*,VideoStreamingPart}.*` despite being gone since FFmpeg 8.
- **Don't validate configure component names by grepping `configure`** — it derives them at runtime
  from `libavformat/allformats.c` and `libavcodec/{allcodecs,parsers,bitstream_filters}.c` /
  `hwaccels.h` (`extern const FFOutputFormat ff_<name>_muxer;`). Always control-diff the result
  against the outgoing version, because several names in the flags (`libopus` demuxer/parser, `mp3`
  parser) have always been inert and otherwise read as a fresh regression. Configure matches only
  `extern const` declarations: the `libvpx_vp9` encoder was `extern FFCodec` up to 8.1.2, so it was
  never built and `FFMpegVideoWriter` (video sticker export) found no VP9 encoder; 9.1 declares it
  `const`, which builds it for the first time.

The `pkg-config` shim in `Sources/FFMpeg/` strips version qualifiers and always answers `--exists`,
so `require_pkg_config "dav1d >= 1.0.0"` cannot fail on version — only the wrapper's compile against
the vendored headers can. Verification is the full `Make.py build` (there is no isolated smoke
build); afterwards confirm `bazel-bin/submodules/ffmpeg/Public/libavutil/ffversion.h` actually reports
the new version rather than trusting a cache hit. Note that a header dropped from the list lingers
under `bazel-bin/.../Public/` — bazel does not delete undeclared outputs, so check its mtime before
believing it is live. `spm-files/` and `xcode-files/` likewise keep stale copies; both are gitignored
and regenerated by `Make.py generateProject` / `spm`.

### Upgrading the vendored SQLCipher

`submodules/sqlcipher` is the SQLCipher **amalgamation** (one `Sources/sqlite3.c` plus the three
public headers), not the source tree. Upgraded 4.4.2/SQLite 3.33.0 -> 4.19.0/SQLite 3.53.4 on
2026-09-22, which picked up the upstream WAL-reset corruption fix (SQLite 3.51.3) that matters
because the app and the notification extension write and checkpoint the same WAL database.

A SQLCipher release archive does not ship the amalgamation; generate it from the tree:

```sh
./configure --with-tempstore=yes --enable-fts5 \
  CFLAGS="-DSQLITE_HAS_CODEC -DSQLITE_EXTRA_INIT=sqlcipher_extra_init -DSQLITE_EXTRA_SHUTDOWN=sqlcipher_extra_shutdown -DSQLCIPHER_CRYPTO_CC" \
  LDFLAGS="-framework Security -framework Foundation"
make sqlite3.c sqlite3.h     # also copies sqlite3ext.h and ext/session/sqlite3session.h to the root
```

(needs `/usr/bin/tclsh`; the configure flags do not bake into the amalgamation, every feature is
still selected by the `-D`s in `BUILD`). Copy `sqlite3.c` to `Sources/` and the three headers to
`PublicHeaders/sqlcipher/`. Then check `sqlite3.c` for `#define SQLITE_VERSION` and
`CIPHER_VERSION_NUMBER` rather than trusting the archive name.

Non-obvious points:

- **Since SQLCipher 4.6 `sqlcipher.c` `#error`s** unless `SQLITE_EXTRA_INIT=sqlcipher_extra_init`,
  `SQLITE_EXTRA_SHUTDOWN=sqlcipher_extra_shutdown`, `SQLITE_THREADSAFE` in {1,2} and
  `SQLITE_TEMP_STORE` in {2,3} are all defined. `BUILD` and `Package.swift` carry them; keep the two
  in sync.
- **Keep the amalgamation pristine.** The 2021 copy carried a hand edit that normalised SQLite's
  `MIN`/`MAX` macros to the `<sys/param.h>` spelling so clang's `-Wambiguous-macro` stayed quiet
  under `enable_modules`. That is now `-Wno-ambiguous-macro` in `BUILD` instead; do not re-patch.
- **Behaviour changes that touch `SqliteValueBox`:** `PRAGMA cipher_memory_security = OFF` is a
  no-op (memory security can only be turned on); `PRAGMA key` on a connection that has already
  decrypted a page is ignored with a log line, so re-keying means opening a new connection (which
  the value box already does); a keyless `PRAGMA cipher_plaintext_header_size` is still a silent
  no-op and only `cipher_default_plaintext_header_size` applies before `PRAGMA key`.
- The `-W#warnings` suppression is for `"gethostuuid() is disabled."`, which the amalgamation
  emits on iOS. A `clang -fsyntax-only` pass with the `BUILD` defines is a 1-second smoke check.

**Self-heal policy in `SqliteValueBox`** (2026-09-22, tested in
`Postbox/Tests/SqliteValueBoxRecoveryPolicyTests.swift`): the app and its extensions share one
WAL database, so deleting it to recover is only ever done by the owning read-write connection
(`removeDatabaseOnError` is folded with `!isReadOnly && !isTemporary` in `init`), always as the
whole `db_sqlite` + `-wal` + `-shm` set (`removeDatabaseFiles`), and never on a transient result.
`SQLITE_BUSY`/`LOCKED`/`IOERR`/`CANTOPEN`/… from the schema probe are not a verdict about the
file: the probe returns `.unavailable`, lock contention (`BUSY`/`LOCKED`/`PROTOCOL`) is retried
exactly once (each attempt already waits the 5 s busy timeout), and then the owner crashes
without touching files while a non-owner reports no database. The crash is deliberate: the owner's
`.error` result is mapped to a permanent `.upgrading(0.0)` by `accountWithId`, so returning nil
would hang the launch screen. Probe results (busy, disk full, I/O) never
feed a deletion fallback: those clear on relaunch or when space is freed, and deleting the account
database is not a recovery. The one valve is on a failed `sqlite3_open_v2` (`Database.open`): the
owner records the failure in `db_sqlite-open-failures` and wipes on the third consecutive one, but
only for errnos deleting could fix (EISDIR, EIO, unknown); EPERM and EACCES (data protection
before first unlock), descriptor exhaustion, out of memory and disk full never advance it, and a
successful open resets it. The same fold gates in-place reencryption
(`forceEncryptionIfNoSet`): a non-owner never rewrites the live file. Deleting `db_sqlite` alone
was the mechanism behind repeated "Corrupted DB at step, dropping": the relaunched app shared the
extension's still-mapped `-shm` with a different WAL file. `.tempkey` creation in `BuildConfig.m`
is serialized across processes with `flock` on `.tempkey.lock` for the same reason (two generators
would each key a database with material only one of them persisted).

## Code Style Guidelines
- **Naming**: PascalCase for types, camelCase for variables/methods
- **Imports**: Group and sort imports at the top of files
- **Error Handling**: Properly handle errors with appropriate redaction of sensitive data
- **Formatting**: Use standard Swift/Objective-C formatting and spacing
- **Types**: Prefer strong typing and explicit type annotations where needed
- **Documentation**: Document public APIs with comments

## Project Structure
- Core launch and application extensions code is in `Telegram/` directory
- Most code is organized into libraries in `submodules/`
- External code is located in `third-party/`
- App-side unit tests are minimal: the first `ios_unit_test` (`//submodules/TextFormat:TextFormatTests`) was added 2026-06-19 (run via `Make.py test --target` — see Build). `//submodules/Postbox:PostboxTests` (added 2026-09-18) covers `SqliteValueBox` and individual Postbox tables directly against an in-memory value box, using `@testable import Postbox`; add new Postbox regression tests under `submodules/Postbox/Tests/`. `//submodules/TelegramCallsUI:TelegramCallsUITests` (added 2026-09-18) drives `SharedCallAudioContext` through a fake `ManagedAudioSession` (the protocol is implementable from outside since `ManagedAudioSessionControl` gained a public closure initializer); creating the context builds a real tgcalls audio device, which is fine in the simulator test process. `//submodules/TelegramAudio:TelegramAudioTests` (added 2026-09-22) covers pure `ManagedAudioSessionType` helpers such as `voiceMessageRecording(beginWithTone:pauseMusicOnRecording:)`, the mapping the voice recorder uses for the Data & Storage "Pause Music While Recording" toggle, and the **holder-precedence policy of the real `ManagedAudioSessionImpl`** (it is constructible in the test process; push with `manualActivate` and never touch the control, so the process's `AVAudioSession` is left alone). The load-bearing rule pinned there: a `.voiceCall` holder is never displaced, not even temporarily, by a recording that mixes with other audio, because deactivating it makes `PresentationCall` drop its audio-session control. The recorder itself (`ManagedAudioRecorder`) needs a live `MediaManager` and real audio units, so keep session-policy decisions in testable helpers rather than in it. `//submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode:ChatTextInputPanelNodeTests` (added 2026-09-22) covers the legacy composer's Text Size metrics (`ChatTextInputFontMetrics.swift`) against a real `ChatInputTextView` measurement; linking the panel into a test bundle needed `MediaPlayer` declared on `LegacyComponents`. `//submodules/TelegramUI/Components/PeerInfo/PeerInfoPaneNode:PeerInfoPaneNodeTests` (added 2026-09-24) covers `peerInfoMessageChatDestination`, the chat that shared-media "View in Chat" opens. It is the chat the media tab *lists* — neither the peer the profile describes (a secret chat's profile describes the user, so use `data.chatPeer`) nor the chat the message is stored in (a supergroup's tab lists its pre-migration basic group's messages, which open in the supergroup). A user's profile opened from a channel's direct messages lists that channel's thread, which is opened directly: `navigateToForumThread` addresses a topic by an Int32 message id and cannot reach a monoforum thread keyed by a user id. `//Telegram/NotificationService:NotificationServiceTests` (added 2026-09-24) covers the notification service extension's naming of the recipient account when several are signed in (`NotificationRecipientAccount.swift`). On iOS 15+ the system draws a communication notification's title from the sender `INPerson`'s `displayName` and hides `content.subtitle` (measured on 18.6 and 27), so anything the title must show goes into the sender's name. `NotificationContent` is private, so keep such decisions in testable helpers. `//submodules/TelegramUI/Components/Chat/EditableTokenListNode:EditableTokenListNodeTests` (added 2026-09-24) covers `EditableTokenListPeerAlias`, the one decision a chat picker's token (e.g. Add Chats for a folder) uses for both its title and its avatar, so a Saved Messages token draws the Saved Messages icon rather than the account's photo; `PresentationStrings` cannot be built in a test process (it asserts without the app bundle's `PresentationStrings.data`), so the alias is strings-free and the title stays in `ContactMultiselectionController`. `//submodules/PeerAvatarGalleryUI:PeerAvatarGalleryUITests` (added 2026-09-25) covers `avatarGalleryUserEntries`, the one builder both user-gallery paths use: slot 0 is drawn from the peer record's current photo, but `photos.getUserPhotos` keeps its order when an older photo is made the main one again (the server swaps a copy under a **new photo id** into that photo's place), so the current photo is looked up in the list and moved to the front (a personal photo moves the contact's current public photo instead, and a current photo the list does not contain gets its own slot) rather than drawn over whatever the list starts with, which showed it twice and hid that photo. Because of the new id, `_internal_updatePeerPhotoExisting` copies the chosen photo's downloaded sizes to the returned photo's files; the returned photo's sizes and its `photo_small`/`photo_big` ("a"/"c") are byte-identical to the chosen photo's (measured in the sim media cache). The result's user list does not carry the new photo for the account itself, so the same transaction also sets `TelegramUser.photo` from the returned photo; without that the record changed only in a later transaction and every avatar downloaded the photo again. `//submodules/MediaPlayer:UniversalMediaPlayerTests` (added 2026-09-26) drives a real `ChunkMediaPlayerV2` (wait for `MediaPlayerNode.videoLayer`, which the node creates asynchronously, before constructing it) from an `.externalParts` promise. With no parts the player stays buffering, so the clock only moves on a seek; a part backed by an empty `TempBox` file lets it run, because buffering is decided from part times alone. It pins the end of playback: the player keeps a 0.1 s end tolerance for HLS chunks that do not line up with the declared duration (`ChunkMediaPlayerV2.endTolerance`; do not remove it), so a video no longer than that is at its end from position 0 and is not played — its clock never moves, even on a later `play()`. Looping one would seek to where the clock already is, and that no-op `seek` re-runs the end check synchronously until the stack overflows. The RichTextEditor SwiftPM package keeps its own suite (`swift test` / `Scripts/iostest.sh`). Most modules still have no tests.

## RichTextEditor editor & the `ChatInputContent` composer

A from-scratch WYSIWYG rich-text editor (`submodules/TelegramUI/Components/RichTextEditor`) is the native chat-composer backend — by default a **dual-field switch** (the composer uses the legacy input and latches to the native editor only when content becomes legacy-non-representable); the `forceNewTextInput` experimental flag (Debug Settings ▸ "Force Text Field v2") forces always-native. (This inverted the earlier default+`forceLegacyTextInput`-opt-out scheme.) `ChatInputContent` (a TelegramCore-native value model) replaced `NSAttributedString` as the composer currency. The app-side integration — the model and its load-bearing invariants, composer ↔ editor wiring, the formatting-menu / custom-emoji-mention-date / code-block / inline-media round-trips, rich-message send / edit / pending-display, the long-press-Send send-options preview, **media pre-upload** (attached media uploads immediately and is promoted to cloud media, surviving the editor closing and reopening), and draft persistence (local, cross-device media sync, re-login restore) — lives in [`docs/richtext-composer.md`](docs/richtext-composer.md). Editor internals (the TextKit seam, layout) are the editor's own `submodules/TelegramUI/Components/RichTextEditor/CLAUDE.md` — including the **code-block language field + syntax highlighting** (2026-08-25): a code block's language is authored in an always-visible editable line (a second leaf region on the box, so `activeStack` must resolve a box by its PRIMARY region or edits land in the wrong layout), and libprisma highlights code in both editor hosts through a host-provided seam, since the package cannot depend on the highlighter. The renderer half, and the three silent pre-existing defects that had to be fixed before any highlighting was visible, are in [`docs/instantpage-richtext.md`](docs/instantpage-richtext.md). Also **InstantPage V2 layout parity** (2026-08-14): the editor lays text out pixel-identically to the V2 renderer via the host-supplied `RichTextRenderMetrics` contract, and BOTH surfaces (composer + article editor) use the chat-message metrics, so what you type reads like the message sent. Message **rendering** is [`docs/instantpage-richtext.md`](docs/instantpage-richtext.md).

## Embedded watch app (`Telegram/WatchApp`)

A standalone watchOS Telegram client (developed in the separate `~/build/tgwatch` repo) is vendored into this repo at `Telegram/WatchApp/` and can be embedded into the **device** IPA under `Telegram.app/Watch/`. It is built by `xcodebuild` (not Bazel) and codesigned by the Bazel build.

**Build it:** add `--embedWatchApp` to a Make.py **device** build (`--configuration=debug_arm64` or `release_arm64`) together with `--watchApiId`, `--watchApiHash`, `--watchSigningIdentity`, `--watchProvisioningProfile`. Off by default (it adds a ~4-min xcodebuild step); simulator builds never embed, and the default `debug_sim_arm64` build is unaffected.

**`Telegram/WatchApp/` is a synced snapshot — do not hand-edit it.** The source of truth and dev tooling live in the `tgwatch` repo. To change the watch app, edit it there, then re-sync with `tgwatch/tools/export-sources.sh /abs/path/to/telegram-ios/Telegram/WatchApp` and commit the result. The committed `tgwatch.xcodeproj` is generated (kept via a `!tgwatch.xcodeproj` negation in `Telegram/WatchApp/.gitignore`, since the root `.gitignore` ignores `*.xcodeproj`); `.build`/`.swiftpm`/`xcuserdata` are excluded.

**How it's wired:** `//Telegram:TelegramWatchApp` (rule in `Telegram/prebuilt_watchos.bzl`) runs in **two actions**: `PrebuiltWatchosCompile` (`Telegram/prebuilt_watchos_compile.sh`) runs xcodebuild on the snapshot in a writable temp copy, baking the api credentials and the watch bundle id (as `PRODUCT_BUNDLE_IDENTIFIER`, from which the snapshot's Info.plist derives `WKCompanionAppBundleIdentifier` via `$(PRODUCT_BUNDLE_IDENTIFIER:base)`) but leaving PLACEHOLDER versions, emitting an unsigned `.app`; `PrebuiltWatchosPatchSign` (`Telegram/prebuilt_watchos_patch.sh`) then rewrites the **two** per-build Info.plist version keys (`CFBundleShortVersionString`, `CFBundleVersion`) and codesigns the `.app` + nested `TDLibFramework.framework` (identity + the watchkitapp profile from `--define`s). The result feeds the `Telegram` `ios_application`'s `watch_application` slot (gated by the `//Telegram:embedWatchApp` flag). The rule takes `bundle_id` (set to `"{telegram_bundle_id}.watchkitapp"` in `Telegram/BUILD`).

**The split exists for caching, and the split's whole value is that the version stays out of the compile action.** `--define=buildNumber` changes on every CI pipeline, so with the version baked by xcodebuild the compile key moved every build and the ~4-min xcodebuild ran every time. Deferring only the version keeps the compile action's key stable (verified with `aquery`: the `PrebuiltWatchosCompile` ActionKey is identical across `--define=buildNumber` and `--define=watchSigningIdentity` changes, while the patch key moves). The api id/hash and bundle id stay baked because they are stable per host configuration and xcodebuild must own the bundle id anyway — and none of these reach the compiled binary, they land only in the Info.plist (via `$(...)` substitution and a runtime `Bundle.main.object(forInfoDictionaryKey:)` lookup in `Secrets.swift`), so deferring the version cannot change the compiled output. Consequence to know: the nested `TDLibFramework` keeps the placeholder `0.0`/`0` version — only the watch app's own Info.plist is version-verified against the host.

**Do not add `"local": "1"` to the compile action's `execution_requirements`.** It looks harmless next to `no-remote-exec`, and it silently defeats every cache. Measured against the vendored bazel 8.4.2 with `--execution_log_json_file`: `{no-sandbox, no-remote-exec, local, requires-network}` reports `cacheable=false, remoteCacheable=false` and never takes a `--disk_cache`/`--remote_cache` hit, while the same set *without* `local` reports `cacheable=true, remoteCacheable=true, remotable=false, runner=local` — i.e. `no-remote-exec` + `no-sandbox` already pin execution local and unsandboxed, so `local` buys nothing and costs all caching. This is exactly why the original 2026-05-28 "Enable watch app cache" change (`0be58ef45a`) was inert: it flipped `no-remote` to `no-remote-exec` but left `local` in place. The patch+sign action *does* keep `local` + `no-remote`, deliberately: its provisioning-profile path is machine-specific and the profile's *contents* are not an action input, so a shared cache would serve wrongly-signed bundles rather than merely miss.

**Non-obvious invariants** (also in the `.bzl` comments): `AppleBundleInfo`'s public init is banned — use the internal `new_applebundleinfo`; `watch_application` requires BOTH `AppleBundleInfo` (with a non-None `infoplist` File) AND `WatchosApplicationBundleInfo`; the embedded watch app's `CFBundleShortVersionString`/`CFBundleVersion` must exactly equal the host's (sourced from `versions.json['app']` + `--define=buildNumber`); the host does NOT re-sign the embedded watch app, so the worker must sign it; the watch bundle id `ph.telegra.Telegraph.watchkitapp` must track the host `telegram_bundle_id`.

**Status:** verified with **development** signing on `debug_arm64` only. Open follow-ups before App Store shipping: secure timestamp (drop `codesign --timestamp=none`), distribution profile (`get-task-allow=false`), `release_arm64` + `altool --validate-app`, and committing a `Package.resolved` for hermetic remote-SwiftPM resolution.

## Patchgram module layering (build time)

Two leaf modules keep fork edits from recompiling the whole app:

- **`submodules/PatchgramPreferences`** holds `PatchgramSettings` and every type stored in it
  (moved out of TelegramUIPreferences, which some 750 modules depend on). A new settings field
  recompiles only the modules that read the settings. Only `PatchgramMenuLanguage` and
  `patchgramDefaultShowTabNames` stay in TelegramUIPreferences (`PatchgramPreferencesBase.swift`),
  because the design core reads them.
- **`submodules/PatchgramDesignCore`** holds the design flags (`PatchgramDesign`, `PatchgramTabBar`,
  `PatchgramProfileDesign`, `PatchgramLiquidGlass`), `patchgramLocalized` with the
  `PatchgramLocalizable.xcstrings` bundle, and the rank badge colours. Display, TelegramPresentationData,
  AccountContext, ItemListUI and the other foundation modules depend on it, never on `PatchgramLegacyUI`
  (Premium, Redo 3D, network), which re-exports it. A module that needs both lists `PatchgramLegacyUI`.

Read the settings through `patchgramSettingsSignal(accountManager:)`, not `sharedData(keys:)`: it decodes
the ~300-field struct once per write for the whole process and passes on only changed values. Map the fields
a subscriber reads and keep a `distinctUntilChanged` after the map.

## Patchgram backend endpoints and keys: build configuration

No backend host, key or API route is written in the source. The build configuration JSON
(`--configurationPath`) carries a `"patchgram"` object beside `api_id`/`api_hash`: the API origin and client key, the
pinned domains, the website (privacy/terms), the Cobalt downloader URL and key, the Premium root public key, the
built-in WS-proxy domains and every API route (`routes`). `Make.py` (`resolve_configuration`) renders it with
`build-system/Make/PatchgramConfiguration.py`, which validates every value, into
`build-input/configuration-repository/PatchgramBuildConfiguration.swift`, compiled as one of TelegramCore's sources
(`@build_configuration//:PatchgramBuildConfiguration.swift`); a configuration without the object stops the build.
Code reads it through `PatchgramBuildConfiguration` or the names derived from it (`PatchgramConst.API`,
`PatchgramVerificationConfiguration`, `PatchgramPremiumTrust`, `PatchgramMediaDownloadConfiguration`). A new endpoint
is a new route key in the generator, in `build-system/appstore-configuration.json`, the local
`development-configuration.json` and `template_minimal_development_configuration.json` (neutral placeholders, which
the host tests render too), never a string literal. Changing a value rebuilds TelegramCore. The embedded watch app
(`Telegram/WatchApp`) still carries its own snapshot URL and key.

## Deep links for new functions

Whenever adding a new Patchgram function, also register its navigation deep link in
`submodules/TelegramCore/Sources/PatchgramSettingsDeepLink.swift`, wire its settings destination
and row highlight, and update `PATCHGRAM-DEEP-LINKS.md` (English) and `PATCHGRAM-DEEP-LINKS.ru.md` (Russian) in the same change. Use
`pg://<section>/<function-name>` or nested section paths in lowercase kebab-case, for example
`pg://appearance/chats-channels/disable-custom-background`. Modal configuration links stop at
the parent button; Shot is `pg://messages/shot`. Links must navigate and highlight without
changing a setting. Mark Premium functions accordingly, so inactive subscribers cannot open
them. Include each new function's name, readable settings path and link in the release notes.
Run `python3 build-system/tests/test-patchgram-settings-deep-links.py` after catalog changes.
The Settings search lists every link as a result (`SettingsUI/Sources/Search/PatchgramSettingsSearchCatalog.swift`,
generated): run `tools/patchgram/generate-settings-search-catalog.py` after changing the catalog, or that test fails.
The generator also reads each function's row icon off the settings screens for the Patchgram menu search, so
changing a row's icon needs the same rerun.

## Patchgram badges

A Patchgram-verified peer carries a **set** of badges, each pinned to the left or the right of its
name, alongside (never instead of) Telegram's scam/fake tag, verified check and emoji status. The
model (`PatchgramVerification.items`), the sync decoding, the shared
`submodules/TelegramUI/Components/PatchgramBadgeStrip` renderer, the per-surface width-budgeting
invariant that keeps badges off the name, the owner-facing hide/placement controls (server-side,
never a device-local override) and the backend + bot admin side live in
[`docs/patchgram-badges.md`](docs/patchgram-badges.md). The per-side cap
(`PatchgramVerification.maximumItemsPerSide`) must stay in sync with the backend's own per-side cap.

## Patchgram "Shot" (message as image)

Selected messages — or a single message from its context menu — can be rendered to a shareable
image. `submodules/TelegramUI/Components/Chat/MessageShotScreen` holds both halves: a glass sheet
(theme picker, "Show background", "Show date", Copy / Save to Photos / Send to chat) and
`MessageShotRenderNode`, which lays the messages out with the same
`sharedContext.makeChatMessagePreviewItem` items the theme and rank previews use and snapshots
itself. The chat wires it through two `ChatPanelInterfaceInteraction` fields assigned after
construction, so the fork does not touch every call site: `patchgramShotSelectedMessages` opens the
sheet and `patchgramSendImageToChat` posts the result as a photo (through the controller's own
`sendMessages`, so silent posting, send-as and scheduling apply). Surfaces that leave them nil —
peer info shared media — hide the panel button and the primary button automatically. The whole
feature is behind `PatchgramSettings.shot`, switched on its own page (Patchgram → Messages →
Shot, `patchgramShotSettingsController`, on by default).

What a shot shows is `PatchgramSettings.shotSettings` (`PatchgramShotSettings`): theme, message
size, background, golden frame, own messages as incoming, and names, userpics, replies,
forwards, link previews, spoilers, inline buttons, reactions, channel comments, views, time. The message size
is the width of the picture, not its density (the export is always as sharp as its pixel budget
allows): a picture cropped to a short bubble is later shown as wide as any other picture, which
blows the text up, so "as in chat" keeps the chat's whole width, "small" lays the messages out 1.5x
wider, and only "large" crops to the bubbles. It is stored as `messageSize` and travels as the
older `shotScale` profile key. The sheet always lists it first; `quickAccess` picks the switches
under it (its own page, "In the Shot sheet", so the Shot page does not list every option twice), and the sheet edits the same stored
values (it reads `PatchgramShotSettings.current`, which `SharedAccountContext` keeps in step, so it
opens with them in place). Every option is its own settings-profile key (`shot*`), mirrored in the
backend's `PROFILE_FIELDS`. A preview item draws none of a message's extras — views, reactions,
inline buttons, the comments button — so an option that wants one sets a `patchgramShotShows*`
flag on the shot's private theme copy, which lifts that `isPreview` rule in the bubble; an option
that does not want it also strips it from the message (`messageForShot`), because some places draw
it whatever the rule. Spoilers off strips the message's own text spoilers and media spoiler from the
shot's copy (the "Hide in Shot" ranges are added after, so they stay) and sets
`patchgramShotRevealsSpoilers`, which draws bought paid media as itself instead of the preview's covered
thumbnail; a message whose paid media is not bought is left as it is. With "Disable spoilers" on in Messages
the shot already shows those spoilers uncovered; rich messages keep theirs. Names hide through `patchgramShotHidesAuthorNames` (the header carries the
avatar too); userpics are simply not added by the render node, and its crop closes the gap. Views
sit in the status corner and so show only with the time. Share goes through `makeShareScreen`
(upstream 13.5's `ShareScreen`, or the 12.0 sheet under Old Design, below).

The ticks are the chat's: a preview item is not handed the chat's read state, so both entry points pass the ids
the chat draws unread (`unreadMessageIds`: the selection panel from the history view's entries, the message menu from
the pressed item) and every other message is drawn read.

A shot leaves the app it was taken in, so it renders more than the chat does:
`PresentationTheme.patchgramForceMessageAuthorInfo` puts the sender's avatar and name on every
incoming bubble, including the two the chat deliberately leaves bare — a one-to-one conversation
(no group peer to key them off) and a channel post signed by the channel. It is read in
`ChatMessageItemImpl` (the avatar header) and `ChatMessageBubbleItemNode` (the in-bubble name),
which each decide it separately. "Send to chat" falls back to the share picker wherever the account
cannot post — a channel it does not run, a group it is restricted in — via `canSendMessagesToChat`.

Five invariants, none of them compiler-visible:

- **The preview items are built with `backgroundNode: nil`.** A bubble handed a wallpaper node
  draws its backdrop through a `PortalView`, and portal views are invisible to `drawHierarchy` and
  `CALayer.render(in:)` — they export as holes. The wallpaper is drawn as a plain sibling behind
  the bubbles instead. The wallpaper value is still passed to the items so the bubbles keep their
  wallpaper-aware styling whether or not the background is drawn.
- **"Show date" rides on the theme.** `PresentationTheme.patchgramHideMessageStatus` is read in
  exactly one place — `ChatMessageDateAndStatusNode.asyncLayout`, which returns a zero size — so
  every content node collapses the timestamp corner without knowing about the feature. Set it (and
  `forceSync`, so text is on screen before the snapshot) only on a private copy of the theme, never
  on the app-wide instance. A spy marker survives the hiding: that a message was deleted or edited
  is the point of the shot, so the corner is kept and everything but the marker emptied out of it.
  So do the reactions a short message carries inline in that corner (rather than in a row of their
  own) when "Reactions" is on: hiding the time used to hide them too.
- **The render node's horizontal crop relies on the double rotation cancelling out.** The chat list
  is bottom-up: each item node is self-rotated 180° and the container rotates 180° again, so a
  bubble's `contentFrame()` inside its item node is already its x-position in the exported image.
- **A shot sent as a photo must be encoded progressively, and `UIImage.jpegData` cannot do that.**
  `PhotoResources` reads a photo as a byte *prefix*, `0 ..< n`, where `n` comes from the server's
  progressive scan table; and for the sender those offsets index into the local file itself, which
  `applyMediaResourceChanges` hard-links onto the cloud resource after upload. A prefix of a
  progressive JPEG is a whole frame at lower refinement — a prefix of a baseline one is the top rows
  with grey below, in the sender's bubble only, while every other client shows it whole. So the shot
  goes through `compressImageToProgressiveJPEG`. It exists because `compressImageToJPEG` discards
  the `quality:` it is handed whenever its mozjpeg path succeeds, which is always, leaving quality 72
  with 4:2:0 chroma: right for photographs, and for text on flat coloured bubbles a halving of the
  colour resolution in both directions plus ringing around every glyph. The app-wide encoder is left
  alone — only the shot's photo and share paths ask for 88 / 4:4:4. The send-as-*file* paths are
  documents, never read through a scan table, and keep plain `jpegData`.
- **"Send to chat" writes the JPEG to a file and points a `LocalFileReferenceMediaResource` at it.**
  `MediaBox.storeResourceData` defaults to an asynchronous write that is not finished when the
  just-enqueued message first draws itself: the bubble decodes a half-written file and keeps the
  truncated result — a photo cut off halfway with grey below — while the upload, running later off
  the completed file, sends the whole image, so every other client shows it correctly. The declared
  `PixelDimensions` must equal the bytes for the same reason, hence the scale-1 bitmap.

## Patchgram sticker downloads

Opt-in (Appearance → Stickers & Emojis & Keyboard → Download Stickers, `PatchgramSettings.stickerDownloads`,
off by default, mirrored to `PatchgramRuntime.stickerDownloads`; not a profile field, because the backend
refuses unknown profile keys). When on, a sticker, a custom emoji, a message's custom emoji or a whole pack
can be saved as files: "Download" in the message menu (`PatchgramContextMenuAction.downloadSticker`), in
the sticker/emoji long-press menus of the chat panel and the pack sheet, "Download Pack" in the pack
sheet's ••• menu, and a swipe option on pack rows in Settings → Stickers. Everything lives in
`submodules/TelegramUI/Components/PatchgramStickerExport`: "Download" pushes a glass format submenu
into the menu it sits in (original `.tgs`/`.webm`/`.webp`, first-frame PNG, animated GIF; the last
choice is checked), a background job manager (fetch through the media box, convert on one serial
queue, ZIP with `manifest.json`, a small preview of every sticker for the app's own screens), a progress
toast with Cancel, and Sticker Downloads (`pg://appearance/stickers-emojis-keyboard/sticker-downloads`):
running exports with a bar and Cancel, failed ones with Retry (this run of the app only), finished ones
opening a page with a preview grid, Share, Save to Files, Save to Photos, Show in Pack and Delete.
Files are named `<document id>.<ext>`; a pack's ZIP is named after its short name.

Non-obvious:

- **No SVG.** tlottie only rasterizes; it exposes no evaluated vector paths, so "SVG" could only be
  a PNG inside an `<image>` tag.
- **WebM frames are decoded with `unpremultiplyAlpha: false`.** `decodeYUVAPlanesToRGBA` then leaves
  premultiplied BGRA (the device's transparent bitmap layout) in a buffer labelled `32ARGB`; with
  `true` it divides already-straight alpha a second time.
- **The progress toast disables its own timeout** (`UndoOverlayController.setTimeoutDisabled`, a
  fork hook): a `.progress` toast otherwise disappears after five seconds whatever the work is doing.
  Its state object holds its job subscription strongly, because the final nil (job gone) is what
  dismisses it and the job's completion — its other owner — may already be released by then.

## Patchgram formatting toolbar

Appearance → Stickers & Emojis & Keyboard → "Formatting Toolbar" (`PatchgramSettings.formattingToolbar`, off by default,
mirrored to `PatchgramRuntime`; a profile field, `formattingToolbar` in the backend's `PROFILE_FIELDS`;
`pg://appearance/stickers-emojis-keyboard/formatting-toolbar`):
Swiftgram's row of formatting buttons (`SGInputToolbar`) between a chat's input field and the keyboard. The SwiftUI row
is `TelegramUI/Components/Chat/ChatFormattingToolbar`; its place in the panel and its actions are
`ChatTextInputPanelNode/Sources/ChatTextInputPanelFormattingToolbar.swift`.

- **It is part of the panel's height** (`formattingToolbarHeight`), and the field's maximum height is measured without
  it. It shows only over the system keyboard (`inputMode` `.text`, the field focused): the expanded emoji panel is laid
  out over `minimalHeight`, which does not count the row. Only a chat's own composer sets `supportsFormattingToolbar`.
- With nothing selected a format applies to the word the caret stands right after and leaves it selected, as in
  Swiftgram. Anywhere else (an empty field, after a space) it is for the text typed next
  (`ChatFormattingToolbarTyping`), and while that text is typed the buttons keep switching what follows; moving the
  caret or sending ends it. The legacy field's typed range is stamped before it is decorated, since
  `refreshChatTextInputTypingAttributes` only carries over bold, italic and monospace; the native editor types with
  `RichTextEditorView.typingFormats`. Quote and Code wait for the first character only on an empty line of the legacy
  field.
- An action runs at once. Swiftgram's 0.3 s wait for the glass press animation is gone: a second tap within it dropped
  the first.
- The button of a format the text already has is filled with the theme's check colour
  (`updateFormattingToolbarActiveActions`; the chat pushes its state through the long `updateInputTextState(_:keep…)`,
  so both overloads refresh it). It is read from the text on every text and selection change, never kept from
  the tap, so it also follows the caret: a format lights up when it covers the whole selection (then the button removes
  it) or, without one, the word the caret stands right after. The native editor answers from its own state
  (`activeFormatActions`).
- The native editor runs its own commands (`performNativeFormatShortcut`): the input-state path would flatten its
  blocks. It has no Date button, since that editor has no dates to insert.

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

## Storage Usage: other data on this device

Storage Usage's sizes come from each account's media index (`StorageBox`), not from the disk, so whatever the app keeps
outside it was invisible there while iOS counted it under "Documents & Data". Measured 2026-12-12 on a device: the
sticker/emoji `animation-cache` (770 MB over two accounts, cleared only with "Miscellaneous"), a never-swept `tmp`
(175 MB), logs, the databases and chat exports. Below the cache-size slider (not in a chat's own storage screen) the
screen now lists them, measured on disk and only shown: exported chats, sticker and emoji animations, database,
temporary files, logs, other app data (`PatchgramStorageOtherData.swift`). Nothing there is cleared from this screen;
the exported-chats row opens their list, set at launch as `patchgramStorageUsageMakeExportedChatsScreen` because that
list lives in `PatchgramSettingsUI`, which depends on `StorageUsageScreen`. The measurement counts a hard-linked file
once (MediaBox links a finished `_partial` to its complete name; a chat export links media-box files, so its media
survives clearing the cache). Hidden accounts' folders are not measured, as their cache is not.

## Patchgram show touches

Patchgram → Settings → "Show touches" (`PatchgramSettings.showTouches`, off by default, `pg://settings/show-touches`)
draws a circle under every finger with a short fading trail, for screen recordings of bug reports. It is stored on
the device only: **not a profile field**, so it never reaches the backend. `Display/Source/PatchgramTouchIndicators.swift`
draws it; the app's `UIApplication.sendEvent` override (`Telegram-iOS/Application.swift`) hands it every event after
delivering it, so it only observes and costs one `Bool` read per event when off. Indicators are plain `CALayer`s in a
`zPosition`-topmost container of the touch's own window (layers are invisible to hit testing), which covers the
keyboard window's in-process overlays too. The system keyboard's keys are touched in another process, so they show
nothing, and an indicator in the main window stays under the keyboard.

## Old Design: share sheet and schedule sheet

Upstream 13.5 deleted the old `ShareController` for `ShareScreen`. Under Old Design `makeShareScreen` returns Telegram
12.0's sheet instead, ported into `submodules/PatchgramLegacyShareController` as `PatchgramLegacyShareController`
(the fork's own additions kept: the NFT purchase-date price, Repost to Story following `showRepostToStory`, the
collectible username's capture protection, `externalShareStarted`). It reuses `ShareController`'s loading nodes and
`ShareControllerAppEnvironment`, and its account context has no `engine`, so its files are listed in
`Postbox/AllowedImporters.txt` and `AllowedPostboxAccess.txt`. A `ShareControllerParams` field added later must be
passed to both sheets there. The share extension keeps `ShareScreen`.

`ChatScheduleTimeScreen` keeps one layout (calendar, Time, Repeat) in both designs; Old Design swaps its chrome for
12.0's (`usesOldDesign`): a text Cancel and a plain mute icon on the title's line, flat buttons, and Time and Repeat
popups drawn as the 12.0 context menu (blurred `contextMenu.backgroundColor` plate with the shadow image, a 0.42 s
spring in from the source edge and a 0.2 s scale out, edge-to-edge rows). The Time popup picks hours, minutes and
seconds in both designs (`UIPickerView`: `UIDatePicker` has no seconds wheel), and `DatePickerNode` keeps the seconds
when another day is picked. The keyboard button left of Time (both designs) turns the time's bubble into a field
of 24-hour digits (`patchgramMaskedTypedTime`: a colon after every second digit, a digit no time up to 23:59:59
continues with is refused). A whole hour on is applied as it is typed, on the day shown when typing began, with the
picker's next-day rule, and the sheet rises above the keyboard meanwhile.

## Old Design: what outlives the switch

Switching Old Design first restyles the live interface in place (the presentation data changes, every navigation
controller relays out), then rebuilds the root controller. The minimized-app container (a collapsed mini app or browser
above the tab bar) is not rebuilt: it is kept per account in `SharedApplicationContext.minimizedContainer` and the new
`TelegramRootController` adopts it, so the mini app keeps running. Its nodes are therefore laid out in both designs, and
a design value read once in `init` goes stale: read it on every layout (`MinimizedContainer.swift`,
`MinimizedHeaderNode.swift`). **A `ComponentView` there must get the same component type in both designs**:
`ComponentView` never replaces the view it made first, `Component._update` force-casts it, and build 118 crashed on the
header's close button (`BundleIconComponent` in Old Design, `Image` in glass). Other screens choose different component
types by design too (`BirthdayPickerScreen`, `StoryStealthModeSheetScreen`, …); they are safe only because they are not
alive across a switch.

## Old Design: Premium "What's included"

Upstream 13.x rewrote the Premium demo pager (`PremiumLimitsListScreen`) and its list pages (limits, stories,
Business) on `ResizableSheetComponent`. Under Old Design the pager is Telegram 12.0's, ported whole into
`submodules/PremiumUI/Sources/Legacy12/` with its types renamed (`PatchgramLegacyPremiumLimitsListScreen`,
`LegacyLimitsPageComponent`, …). Callers build it through `makePremiumLimitsListScreen(...)`, which picks the design
and returns a `PremiumLimitsListScreenController` (`action`, `disposed`); never call either class directly. Perks and
limits added after 12.0 (copy protection, AI tools, rich text, the message length limit) are added to the 12.0 pages
as 13.5 draws them, so a new perk needs adding in both places.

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
- Delivering `take(1)`'s value and completion onto a concurrent queue (`deliverOn(Queue.concurrentDefaultQueue())`)
  lets the completion overtake the value, which is then dropped; the file export therefore runs inside its own
  signal.
- **A stopped session must stop the layer's media request before it returns** (`PhoneDemoScaledVideoSession.invalidate`).
  Its caller drops the session at once; a request left running keeps calling its block while the layer can take
  frames, the block (holding the session weakly) enqueues nothing, and a thread spins at 100% for as long as the layer
  lives. Paging through What's Included left four of them (400% CPU, thermal state Serious); stopped synchronously, the
  idle window costs about 30% of a core in a debug build (looped video and the SceneKit decoration).

## Patchgram gift manager

Your own profile's Gifts tab carries **two** header icons: the bulk gift manager
(`PeerInfoHeaderNavigationButtonKey.giftManager`, own page only) beside the sort/filter button it
used to hide inside. It opens `PatchgramGiftManagerScreen` — the same grid in `GiftsListView`'s
selection mode with a glass action panel underneath: show, hide, sell, transfer, applied to the
whole selection at once. Its own header carries the same sort/filter button (shared with the
add-to-collection picker as `giftsFilterContextMenuItems` + `GiftsFilterHeaderButton`) and a
Select All / Deselect All that means *everything the grid is currently showing* — narrowing by
filter or search and selecting all is the intended way to work.

Four things worth knowing:

- **It always works on `PeerInfoGiftsPaneNode.profileGifts`, never the collection context.** The
  four actions are properties of the gift, not of the collection it is filed under. Sharing the
  pane's context is also what keeps the profile grid in step: `ProfileGiftsContext` mutates only
  its own local state, so a second context would leave the page behind it stale. Filtering is the
  one thing that does not belong to both, so the screen records the tab's filter and sorting at
  init and restores them in `deinit`.
- **"Sell" means two different things and the selection decides which.** A plain gift converts back
  to Stars (`convertStarGift`, only inside `stargifts_convert_period_max`); a unique one is listed
  on the resale market (`updateStarGiftResellPrice`). A selection holding both asks. The price
  screen is built around a single gift, so the first selected one stands in for the rest and the
  one price it returns is applied to all of them.
- **Every action goes through `patchgramConfirmProtectedGiftAction`**, so the fork's gift guard
  covers bulk operations the same way it covers single ones.
- **`ProfileGiftsContextImpl.actionDisposable` had to become a `DisposableSet`.** As a
  `MetaDisposable` it cancelled the previous request each time one was issued — invisible while
  gifts are changed one at a time, and silently dropping all but the last as soon as a caller walks
  a selection.

`GiftsListView` gained `allowsSearchWhileSelecting` for this screen (selection mode otherwise
trades the search field away), plus `displayedItems` / `replaceSelection(with:)` behind
"Select All".

## Patchgram unlimited pinned chats

Appearance → Chats & Channels → "Unlimited Pinned Chats" (`PatchgramSettings.unlimitedPinnedChats`, on by
default, mirrored to `PatchgramRuntime`): a pin past the server's limit is kept on the device instead of
showing the limit screen. Root and archive: the pin is an ordinary entry of Postbox's pinned list, and
`PatchgramLocalPinnedChats` (ordered lists 1100/1101, **not** 1003+, which
`applicationSpecificOrderedItemListCollectionId` owns) marks which entries the server does not know. Every
path that talks to or hears from the server about pins (`addSynchronizePinnedChatsOperation`'s snapshot,
`synchronizePinnedChats`, the `updatePinnedDialogs` replay, `ResetState`, `Holes`) strips them with
`serverItemIds` and stores the result through `merging`; a new path that writes the server's pinned list
without `merging` silently unpins them. Unpinning a server pin promotes the topmost local pin, so local pins
drift back to the server as room frees. Folders: a local pin is a pinned peer that is **not** in
`includePeers.peers` (`addLocalPinnedPeer`); `apiFilter` drops it and `withLocalOnlyPeers` re-grafts it. Local
pins live in the account's Postbox and are lost on logout.

## Patchgram read actions

Messages → Read Actions (`PatchgramReadActionsSettings`, mirrored as `.current` by `SharedAccountContext`),
after the Telegram Desktop fork Tele: "Mark as Read up to Here" in the message menu (by default only where
`PatchgramRuntime.readReceiptsHidden`), and in the chat list "Read and Send Receipt", "Read Mentions", "Read
Reactions", and "Read All" on the All Chats tab and the Chats tab item. Whether the message-menu item sits at the top
level (the default) or in the Patchgram submenu is a Context Menu setting like every other action
(`PatchgramContextMenuAction.markReadUpToHere`), not a Read Actions one.

- **A submenu pushed from a menu whose top is off screen opens at the row that pushed it**
  (`ContextControllerExtractedPresentationNode.pushItems`, `rowAnchoredPushedItemId`). Every other push keeps the top
  of the menu it replaces; on a long message menu scrolled to its lower rows that top was above the screen, and the
  Patchgram submenu opened there, half cut off.
- **An explicit read sends the receipt even under "Disable read messages".** That suppression drops the push in
  `pushPeerReadState`, and the local mark is usually past the message already, so moving the local state pushes
  nothing. `TelegramEngine.Messages.patchgramSendReadReceipt` therefore asks the server directly
  (`readHistory` / `channels.readHistory` / `readDiscussion` / `readSavedHistory` / `readEncryptedHistory`); callers
  move the local state themselves. `confirmReceipt` asks first; off by default.
- Read Mentions / Read Reactions and Read All follow the suppression like the stock reads (local only under it).
- **Thread reads are held back too.** Reading a forum topic, a post's comments or a channel's direct-messages thread
  moves the thread's local read state, but `readDiscussion` / `readSavedHistory` go out only when
  `shouldSuppressMessageReadReceipts` allows, keyed on the chat that holds the thread (the discussion group for
  comments): upstream 13.5's queued thread reads (`PendingThreadReads.swift`, which replaced
  `pushThreadReadReceipt`) and the Lean sync core's read executors (`State/Core/SyncCoreReadStateExecutors.swift`,
  `MessageCounterExecutors.swift`) for the chat-list and topic-list reads, and `ReplyThreadHistoryContextImpl.applyMaxReadIndex`, which then also skips its `getDiscussionMessage`
  revalidation (the server is behind by design; adopting its state makes the thread unread again). Stock code sent
  them unconditionally, so ghost mode used to leak these reads. A new thread-read request must go through the same
  gate. The chat-list receipt item still skips forums: its whole-chat receipt reads the chat's history, not topics.

## Patchgram: restriction reasons

A bot, channel, group or message is hidden only by a restriction rule for every platform (`"all"`: the server
withholds it from every client). Platform rules (`law-ios`, `porn-ios`, the platforms the app config adds through
`restriction_add_platforms`) are store policy enforced by the client alone and are ignored:
`RestrictionRule.patchgramBlocksAccess` in `TelegramCore/Sources/Utils/PeerUtils.swift` is the one gate, read by
`Peer.restrictionText` (every chat, bot and Web App check) and `RestrictedContentMessageAttribute.platformText`
(`PlatformRestrictionMatching`, every message bubble). The "sensitive" rule is not a block: it keeps `appliesTo` and
the sensitive-content flow.

## Now Playing in re-signed installs

`mediaremoted` takes the playing app's bundle id from the signature's `application-identifier` entitlement, not from
Info.plist. Installers that re-sign the IPA with a profile made for another app id (Scarlet) leave that id there, so a
tap on the player in the Dynamic Island, on the lock screen or in Control Center opened the installer, or nothing when
no installed app has that id. `MediaManager` therefore names the real bundle id
(`patchgramClaimNowPlayingForInstalledApp`, a private `MPNowPlayingInfoCenter` setter) before the first Now Playing
info of a playback, only in installs with an `embedded.mobileprovision`, so never in App Store or TestFlight ones. The
daemon's log shows the outcome as `setting effectiveBundleIdentifier to <…>`.

## Patchgram multipanel

Appearance → Chats & Channels → Multipanel (`PatchgramSettings.multipanel`, `PatchgramMultipanelSettings`,
mirrored as `.current`; not a profile field; `pg://appearance/chats-channels/multipanel`): a row of quick-action icons
under a chat's title, off by default, then switched per kind of chat (private, groups, channels, bots, topics;
channels on once the panel is), each with its own buttons. **Its per-kind settings are stored as a list
(`chatTypeList`), never a `[String: …]` dictionary**: `AdaptedPostboxDecoder` has no `allKeys`, so decoding a
dictionary traps (not throws) and crashed the app at launch. Logic in `TelegramUI/Sources/Chat/PatchgramMultipanel.swift`, the bar in
`PatchgramMultipanelPanelNode.swift`.

- **It is a header panel, not an overlay.** `ChatControllerNode` appends it first to the header-panel stack (after
  top topic tabs), so the stack draws its background (a glass capsule, or in Old Design the navigation bar's own
  background stretched over it) and the history's top inset follows it. The node draws only the icons.
- A button shows only where its action is available (`patchgramMultipanelItems`): Call in private chats,
  Recent Actions for channel admins, Pinned Messages when there are any. No bar in previews, subject lists
  (pinned, scheduled), comment threads or channel direct messages; a chat opened at a message keeps it.
- **Hiding on scroll reads `contentPositionChanged`**, the offset from the newest edge, which the bar's own inset
  does not move. Moving back through history hides it; reversing or 0.6 s without movement shows it. Changes in
  the 0.45 s after it toggles are ignored: at the oldest message the inset change itself moves the list.

## Patchgram edit text when forwarding

Messages → "Edit Text When Forwarding" (`PatchgramSettings.editTextWhenForwarding`, on by default, mirrored to
`PatchgramRuntime`; not a profile field). The forward options menu (long press on the forward panel) offers "Edit
Text" for any forward that holds an editable message (`TelegramUI/Sources/Chat/PatchgramForwardTextEditing.swift`:
text, a rich message, or one photo/video/file/voice with its caption; not stickers, round videos, polls, paid media or
anything to/from a secret chat). With several messages that have text it opens a submenu to pick one; with none, the
first captionable one gets a caption. The text (entities, custom emoji, or a rich message's structure) goes into the
composer and the message is recorded in `ChatInterfaceForwardOptionsState.patchgramEditedMessageId` (persisted as
`bgEt`). `sendCurrentMessage` then sends the composer's text as a new message carrying the original media by reference
(plus its invert-media and spoiler attributes) in that message's place; the other messages are forwarded without their
sender in id order around it, and the rest of its album is re-sent as copies sharing one grouping key, so an album
stays whole.

- **Read the edit through `patchgramEditsText(forwardMessageIds:)`, never the raw field**: it counts only while the
  edited message is still among the forwarded ones.
- The send is synchronous, so the plan (`PatchgramForwardTextEditPlan`: the edited content, the album copies, the
  forward it was made for) is kept in `ChatControllerNode.patchgramForwardTextEditSource`, seeded by the menu and
  reloaded on a state update when the chat reopens with a saved edit or the forward's ids change. Until it matches the
  current forward, Send shakes instead of forwarding.
- Change Recipient drops the edit (`forwardMessages(messages:)` strips the id): the text lives in this chat's composer.
- "Show Sender's Name" and "Restore Original Text" end the edit and clear the composer.

## Patchgram send without via @bot

Messages → Other → "Send Without via @bot" (`PatchgramSettings.sendInlineResultsWithoutVia`, off by default, mirrored
to `PatchgramRuntime`; a profile field, `sendInlineResultsWithoutVia` in the backend's `PROFILE_FIELDS`;
`pg://messages/send-without-via-bot`). The server marks a message "via
@bot" because it builds it itself from `messages.sendInlineBotResult(queryId, id)`, and its `hide_via` flag counts only
for the bots the config names (the GIF panel's). With the switch on, `_internal_outgoingMessageWithChatContextResult`
asks `patchgramPlainMessageWithChatContextResult` (`TelegramEngine/Messages/PatchgramPlainChatContextResult.swift`)
for the result's content as an ordinary message: no `OutgoingChatContextResultMessageAttribute` (the attribute that
routes a pending message to `sendInlineBotResult`), no `InlineBotMessageAttribute`.

- **Whisper messages always go through the bot.** A whisper (@sottovoxbot, `patchgramWhisperBotUsername`, whether
  reached through "w …" or typed by hand) is the bot's own message whose button the bot answers; a plain copy has no
  button and no `inline_message_id`, so the recipient could never read it. `ChatController.enqueueChatContextResult`
  recognises the bot from the panel's `contextRequestResult` peer and passes `patchgramSendsThroughBot`, which skips
  the switch. Read it before the send closure: a schedule or price prompt runs it after the panel is gone.

- Cloud media goes out by reference (a photo needs its file reference). **Postbox keeps one record per media id**, so a
  sticker, GIF or round video already stored by an earlier message would keep that copy's expired file reference
  (FILE_REFERENCE_EXPIRED, and the retry's revalidation falls back to the saved GIFs and fails):
  `patchgramRefreshStoredCloudMedia` writes the result's copy over it before the message is enqueued. Never give the
  media a local id instead: a round video with a local file id is not streamed, and its node is not rebuilt when the
  sent message arrives with the same resource, so it never plays for the sender.
- A file on the web is fetched and uploaded by the uploader through its `HttpReferenceMediaResource` /
  `WebFileReferenceMediaResource`; text, links whose URL is in the text, locations and contacts go as they are.
- Buttons are dropped (a user cannot send reply markup) and the bot cannot edit the message later (no
  `inline_message_id`). Games, invoices, widgets and anything the helper cannot rebuild return nil and go through the
  bot as before. A secret chat already sends the content itself; there only the bot's name is left out.

## Patchgram video send modes (13.2 chat editor)

Outside Old Design, 13.2's chat media editor (`ChatMediaEditorScreen`) replaced the legacy gallery, so the legacy
editor's video modes were ported to it: the sound button cycles sound, muted video, GIF, and a round-video button sits
above it. The mode is `MediaEditorValues.patchgramVideoSendMode` (`standard`, `mutedVideo`, `round`) beside
`videoIsMuted`, so it rides every path the values take (per-item store, page switches, the JSON adjustments).

- **Upstream sends every muted video as a GIF**; ask `chatMediaSendVideoIsGif`, never `videoIsMuted`, for "is it a GIF".
- `chatMediaSendVideoSendValues(_:duration:)` builds the export values: a round video is a centred square of the crop,
  `.videoMessage`, at most 60 s from the trim start, and carries only `FileName` + `Video(.instantRoundVideo)`.
- A GIF or round video disables album grouping (`isMuted` in the send options); a muted video groups like any video.
- Every `MediaEditorValues(...)` built from `self` in `MediaEditorValues.swift` must pass the mode through, or an update
  silently drops it.

## Patchgram hide my story view

Misc → Stories → "Hide my view" (`PatchgramRuntime.hideMyStoryView`, Premium) holds back `stories.readStories` and
`stories.incrementStoryViews` only. A watched story is still marked as watched on this device
(`_internal_markStoryAsSeen`), so the rings in the chat list, its header and the profile clear. The server's
`max_read_id` then stays behind this device's: a path that stores the server's value must go through
`_internal_mergedStoryMaxReadId`, or the next story list refresh makes those stories unseen again.

## Patchgram device name

The pencil beside the device's name in the current session's sheet (Settings → Devices, `RecentSessionScreen`)
changes the `device_model` this account's session reports in `initConnection`. Empty restores the device's own name
(`PatchgramDeviceName`). Per account, not a profile field. Misc → Security & Sessions → Change Device Name and
`pg://settings/device-name` open Devices with that sheet over it and the pencil pulsing
(`recentSessionsController(opensCurrentSessionDeviceName:)`, `RecentSessionScreen(highlightsDeviceNameButton:)`).

"Device Name for All Sessions" on the same page (`PatchgramSettings.globalDeviceName` / `globalDeviceNameValue`,
device-local, not a profile field; `pg://misc/security-sessions/device-name-for-all-sessions`) gives every signed-in
account, and the one being signed in to, the same name. `SharedAccountContextImpl` hands every account in
`activeAccountContexts` to `applyGlobalDeviceName` whenever the accounts or the setting change:

- **Once per revision.** `globalDeviceNameRevision` moves on every switch-on and every new value; an account records
  the revision it took (`NetworkSettings.globalDeviceNameRevision`). A session renamed by hand afterwards keeps its
  name until the shared one changes, which renames it again.
- Switching off clears the account's revision and gives the device's own name back only to accounts still showing the
  shared name.
- `Network.updateDeviceModelName` reconnects only when the name differs, so a connected account sends the name at
  once and one that is not connected with its next `initConnection`. The sign-in account stores it in the same
  postbox, so the session a sign-in creates is named from its first connection.

- **It is stored in the account's `NetworkSettings` (`deviceName`)**, not in the Patchgram settings: every process that
  connects reads it through `initializedNetwork`, and an extension reporting the default name would put it back.
- `Network.updateDeviceModelName` changes the context's `MTApiEnvironment`; both engines (`MTProto.m`,
  `RustNetworkSession.swift`) reset the connection on a changed `deviceModel`, as on a changed language, and the changed
  `apiInitializationHash` makes them send `initConnection` again.
- The current session's icon comes from the device's own name, since a typed one says nothing about the model.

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

## Patchgram settings profiles

Patchgram → Settings → Profiles saves the Patchgram switches as a named snapshot, swaps whole
configurations in one tap, and shares one as a `tg://pgprofile?code=…` link through the backend. The
field registry that defines what a profile *is* (`PatchgramSettingsProfile.fields`), which switches
may never travel between installs, the two-sided validation, the device-signed publish flow and the
three screens live in [`docs/patchgram-settings-profiles.md`](docs/patchgram-settings-profiles.md).
The registry must stay in sync with the backend's list of accepted profile fields.

## Patchgram Chat Links

A chat of one signed-in account can be shown in another account's list. Pinning it there and adding
it to the other account's folders is stored on this device (`PatchgramChatLinksState.pins` /
`folderEntries`), since the server can only name the account's own peers; a linked pin is placed
by anchoring it above one of the account's own pinned chats. Model, ordering, reorder and cleanup on
unlink / logout / folder deletion: [`docs/patchgram-chat-links.md`](docs/patchgram-chat-links.md).

## Patchgram app icons

Ten Icon Composer bundles in `Telegram/Telegram-iOS/`, listed in `composer_icon_folders`
in `Telegram/BUILD`: `Default` (the primary, set as `primary_app_icon`), `Grey`,
`Purple`, `Lagoon`, `Red`, `Yellow`, `PatchgramPremium`, `Petrol`, `Spill` and `Blueprint`. `PatchgramPremium`,
`Petrol` and `Spill` require Patchgram Premium. `Blueprint` (blueprint grid, line-drawn glyph) is listed only on TestFlight
installs (`PatchgramPurchaseManager.isTestFlightBuild`, a `sandboxReceipt`, which debug installs also
have); the App Store build is the same upload, so it still carries the bundle and an icon picked under
TestFlight stays valid. All but `Spill` are vector artwork, so `actool` bakes them
cheaply and they keep the iOS 26 layered Liquid Glass, dark and tinted treatments.

All share Default's glyph; only the materials differ (shown names in brackets, `displayName`
in `getAvailableAlternateIcons`, translated in `PatchgramLocalizable.xcstrings`):
`Grey` (Platinum: silver plate with a graphite glyph; in dark mode the plate is only dimmed,
because inverted it is the stock black icon and there is nothing left to choose), `Purple`
(Ultraviolet: violet with magenta and blue glows), `Lagoon` (turquoise to blue, white
glyph), `Red` and `Yellow` (the glyph enlarged 1.55x and cropped by the bottom-right corner,
white on red and black on yellow) and `Petrol` (oil-film contour lines
around a darkened centre). `Spill` is the exception to vector-only: a full-bleed 1024 px
petrol film (`Assets/film.png`) computed as thin-film interference over asphalt, which no
set of vector rings could fake; it costs a few MB more of `Assets.car` than Petrol's 6.6. `PatchgramPremium` is still the original pink-to-periwinkle
gradient; a gold version and a prismatic one were turned down, so a glyph painted with a
multi-stop gradient goes inside that bundle's own copy of the SVG, never into `Default`. Background art lives in a second, non-glass group that is
hidden in tinted mode (`hidden-specializations`), and a dark glyph gets a white tinted
`fill-specializations` entry, or tinted mode draws it faint. Each icon costs about 5–6 MB of
`Assets.car` even as vectors, so add one only when it earns that. The bundles were
generated by a script and render with Icon Composer's own CLI
(`Icon Composer.app/Contents/Executables/ictool <icon> --export-image … --rendition
Default|Dark|TintedLight|TintedDark|ClearDark`), which is the quickest way to check one.

The list shown in Appearance comes from `getAvailableAlternateIcons` in
`AppDelegate.swift`, and each entry names a preview imageset in
`Telegram-iOS/Icons.xcassets/<Name>AppIcon.imageset`. Those previews are rendered from
the `.icon` bundles themselves (`actool` → `cardump` → 120 px), so what the settings
list shows is what the home screen gets. Xcode ships no `cardump`; a few lines of
Objective-C against CoreUI do the same: `CUICatalog imagesWithName:` on the compiled car,
take the `UIAppearanceAny` "Icon Image" rendition (opaque 1024 px, the glass edge
highlight drawn in), then `sips -Z 120`. Adding an icon means: the `.icon` bundle,
`composer_icon_folders`, a preview imageset, and an entry in
`getAvailableAlternateIcons` — the name in all four must match, because
`setAlternateIconName` looks it up by that name.

The Settings row that opens Patchgram draws the icon currently in use
(`patchgramCurrentAppIconSettingsImage` in `PeerInfoSettingsItems.swift`) rather than a
fixed logo, clipped to the same rounded tile as the other settings icons.

An earlier set had 18 icons, 14 of them photo-backed. `actool` bakes every `.icon` into
six lossless 1024×1024 renditions (light / dark / tinted × phone / pad), which cost
7–12 MB apiece and put `Assets.car` at 140 MB, so those shipped as classic
`.appiconset`s generated by a tool under `Telegram-iOS/Tools/`. Both the icons and that
tool are gone; if photo-backed icons ever return, the flattening trick is in the history
of this file.

## Upstream subsystem guides (13.2, updated for 13.5)

Upstream Telegram-iOS 13.2 (imported 2026-11-06, see `docs/upstream/2026-11-06-telegram-13.2.md`; 13.5 imported
2026-12-01, see `docs/upstream/2026-12-01-telegram-13.5.md`) moved most
subsystem notes into a `CLAUDE.md` beside each subsystem; the sections below are upstream's, kept as-is. The
Patchgram sections above stay authoritative for fork behaviour.


A nested guide loads by itself once a file under its directory is read; read it first when planning a change to that
subsystem from elsewhere.

- **Embedded watch app** (`--embedWatchApp`): `Telegram/CLAUDE.md`. `Telegram/WatchApp/` is a synced snapshot of
  `~/build/tgwatch`: never hand-edit it.
- **InputDec engine and kernel**: this repo owns `RichTextEditor/Sources/RichTextInputDecUpstream/` and
  `RichTextInputDecObjC/` (edit them here; their own tests are in `RichTextEditor/Host/Engine/`). Guides there and in
  `Sources/RichTextEngineEditor/` (the "Input V3" editor) and `Sources/RichTextEditorUIKit/InputBackend/`.
- **TelegramApi** (generated from `swift_scheme.tl`): `submodules/TelegramApi/CLAUDE.md`. Only TelegramCore may
  `import TelegramApi`; elsewhere it would still compile. The news feed, agent, bot profile widget and page block group
  APIs sit behind `#if` conditions there ("Parking an API"): at layer 240 the news feed, the bot profile widget and page
  block groups are on, the agent parked (its schema is back, its code is not); News, an agent bot's provider rows
  and model chip, and a bot's widget page follow them.
- **Chat history list, send animation, a non-contact's unaccepted chat**: `submodules/TelegramUI/Sources/CLAUDE.md`;
  the CoreList backend: `submodules/TelegramUI/Components/CoreList/CLAUDE.md`,
  [`docs/chat/corelist-chat-history-backend.md`](docs/chat/corelist-chat-history-backend.md).
- **News tab** (its CoreList feeds and header, Compact / Expanded posts):
  `submodules/TelegramUI/Components/News/CLAUDE.md`.
- **Opening chats, history fills** (holes, poll gate, forum topics and skeletons, News feed opens, non-member read
  state): `submodules/TelegramCore/Sources/State/CLAUDE.md`; a post's comments:
  `submodules/TelegramCore/Sources/TelegramEngine/Messages/CLAUDE.md`.
- **Account state sync** (`AccountStateManager`, `Sources/State/Sync/`: updates, getDifference, the
  `differenceTooLong` reset, history fills confirming stored messages; `Tests/StateSync`): the same
  `submodules/TelegramCore/Sources/State/CLAUDE.md`, and the map [`docs/state-sync.md`](docs/state-sync.md). **The
  rule is that nothing in it gives up on an error** (logout aside; the guide names today's exceptions), and the
  notification extension never resets the account.
- **Lean sync core** (Lean 4 compiled to C and linked into TelegramCore; its proofs, bindings generator, stdlib
  shaker and vendored runtime): `submodules/TelegramCore/SyncCore/CLAUDE.md`; the design is
  [`docs/superpowers/specs/2026-10-26-lean-sync-core-design.md`](docs/superpowers/specs/2026-10-26-lean-sync-core-design.md).
  Every app build checks its proofs and its size budget; the first build downloads the pinned Lean release (562 MB).
- **Rich-text messages, InstantPage V2**: `submodules/InstantPageUI/CLAUDE.md`,
  [`docs/instantpage-richtext.md`](docs/instantpage-richtext.md).
- **Message widgets** (incl. `ChatMessageWidgetBubbleContentNode`):
  `submodules/TelegramUI/Components/MessageWidget/CLAUDE.md`,
  [`docs/message-widgets-native-runtime.md`](docs/message-widgets-native-runtime.md),
  [`Tests/WidgetHarness/CLAUDE.md`](Tests/WidgetHarness/CLAUDE.md). `build-system/Make/QuickJSImportCheck.py` (every
  `Make.py build`/`test`) confines QuickJS to the widget runtime's backend (`WidgetRuntime/Sources/Engine/QuickJS/`).
- **Audio session** (`ManagedAudioSession`: the concurrent session, the default, and the stack it replaced, which
  Debug Settings ▸ "Concurrent Audio Session [Restart App]" or the server's killswitch bring back; the shared route
  code, the restart after CallKit): `submodules/TelegramAudio/CLAUDE.md`.
- **Native HLS player** (incl. `TelegramUniversalVideoContent/Sources/HLSNative/`): `submodules/HLSPlayback/CLAUDE.md`.
- **Broadcast playback** (group-call broadcast, played by the app since it left tgcalls: the controller and its lab):
  `submodules/BroadcastPlayback/CLAUDE.md`; the app-side player's listener platform inside the group call context:
  `submodules/TelegramVoip/CLAUDE.md`.
- **Broadcast audio core** (the C++ player that replaces a call's playout with broadcast audio, and the shared call
  audio device's mixer): `submodules/TgVoipWebrtc/BroadcastAudio/CLAUDE.md`.
- **Broadcast decoders** (part headers, listener audio and video decoding for the app-side broadcast player):
  `submodules/TgVoipWebrtc/BroadcastMedia/CLAUDE.md`.
- **Broadcast runner** (the new player in the tgcalls testbench): `Tests/BroadcastRunner/CLAUDE.md`.
- **Rust MTProto engine**: `submodules/MTProtoRustEngine/CLAUDE.md`. **A false logout is the worst outcome there is**:
  read it before touching logout, permanent-key or authorization code in TelegramCore, MtProtoKit or the engine, and
  never loosen the gates it lists.
- **Network telemetry**: `submodules/TelegramCore/Sources/Network/CLAUDE.md`. **WEB proxy carrier**:
  `submodules/WebProxyTransport/CLAUDE.md`.
- **Postbox** (`SqliteValueBox` self-heal, shared-media tombstones): `submodules/Postbox/CLAUDE.md`. Upgrading
  SQLCipher / FFmpeg: `submodules/sqlcipher/CLAUDE.md`, `submodules/ffmpeg/CLAUDE.md`.
- **CI VMs, CI compiler-crash repro**: `build-system/Make/CLAUDE.md`; xctestrunner patch: `build-system/bazel-patches/`.
- **Composer harness** (`Tests/ComposerHarness`, a loginless app hosting the real chat composer, for regression
  tests): [`Tests/ComposerHarness/CLAUDE.md`](Tests/ComposerHarness/CLAUDE.md).
- **MediaGrid** (`submodules/TelegramUI/Components/MediaGrid`, the layer-based photo grid on CoreList's scroll engine,
  with its demo app): `submodules/TelegramUI/Components/MediaGrid/CLAUDE.md`.
- **Framework export lists** (`TelegramUIFramework`, `TelegramCoreFramework` and `WidgetRuntimeFramework` export only
  what their clients use, in release builds only): `Telegram/CLAUDE.md`. A new extension, app library or framework
  must be added to the rule's lists or the *release* link fails; nothing may look up the app's own symbols by name at
  runtime (`dlsym`).
- **Screen sharing in calls** (ScreenCaptureKit on iOS 27, ReplayKit before; device-only framework, weakly linked):
  `submodules/TelegramCallsUI/CLAUDE.md`. So are **group call captions**, the UI only so far (scripted text in a debug
  build launched with `TG_GROUP_CALL_CAPTIONS_SCRIPTED=1`).
- **Photo picker grid (MediaGrid v2)**: the layer grid `submodules/TelegramUI/Components/MediaGrid/CLAUDE.md` (its
  PhotoKit stack `MediaGridPhotoLibrary` is described there too); the picker seam and killswitch
  `submodules/MediaPickerUI/CLAUDE.md`.
- **Chat list v2** (`ChatListV2Screen` on CoreList, hosting the old screen's rows; the server killswitch, the Debug
  Settings opt-out and the launch latch): `submodules/TelegramUI/Components/ChatList/ChatListV2Screen/CLAUDE.md`. **The
  default since 2026-11-25**: the server's `ios_killswitch_disable_chat_list_v2` (any value) keeps the old screen for
  everybody, Debug Settings ▸ "Chat list: legacy screen [Restart App]" for one device.
- **Profile v2's page scroll** (on CoreList's engine: the pull as its drag mapping, the release rule, the tab
  hand-over): `submodules/TelegramUI/Components/PeerInfo/ProfileScreen/CLAUDE.md`. Profile v2 is off by default: Debug
  Settings ▸ "Profile v2" turns it on (a bot whose profile is its widget page always opens on it).
- **Settings v2** (the Settings tab on profile v2's page core, its flag, killswitch and launch latch, what it shares
  with profile v2): `submodules/TelegramUI/Components/PeerInfo/ProfileScreen/CLAUDE.md` ("Settings v2"). Off by
  default: Debug Settings ▸ "Settings v2 [Restart App]".
- **Profile Media tab on MediaGrid** (levels 3/5/15, sparse history holes, killswitch):
  `submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode/CLAUDE.md`.
- **Theme settings and the bubble-free mode** (what older builds read, the per-mode accessors):
  `submodules/TelegramUIPreferences/CLAUDE.md`.
- **On-device speech** (dictation and voice-message transcription, aligned with the integration guide
  `docs/superpowers/specs/2026-11-17-speech-on-device-guide.md` and being aligned with its successor of 2026-11-24,
  `docs/superpowers/specs/2026-11-24-speech-guide-v2-alignment-design.md`: tinyasr for the languages the server's packs list,
  tinylid's verdicts and routes, Settings ▸ Data and Storage ▸ Transcription; the models download from
  `messages.getTranscriptionModels` on use):
  `submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/CLAUDE.md`, the libraries' `third-party/tinyasr/` and
  `third-party/tinylid/`.
- **Chat companion** (Utyan in private chats, its behavior, renderer and asset exporter; off since 2026-11-19, its
  resources not shipped): `submodules/TelegramUI/Components/Chat/ChatCompanion/CLAUDE.md`.
- **Two-camera round videos** (layer 240, WIP: shown, not recorded; the atlas frame, tenths-of-a-pixel rectangles,
  blank squares and PiP geometry measured off the official 13.5.2 beta): [`docs/dual-round-videos.md`](docs/dual-round-videos.md).
- **Story captions** (word-timed subtitles in stories: asset-time timings, one renderer for preview and export, the
  transcription job, the DEBUG fixture): `submodules/TelegramUI/Components/MediaEditor/CLAUDE.md`.
- **Smaller ones**: links with a login part (`submodules/UrlWhitelist/`), the code-block highlighter's recursion bound
  (`third-party/libprisma/`), an Apple Metal binary-archive bug (`submodules/MetalEngine/`), wallpaper soft light
  (`submodules/GradientBackground/`), app-side tests ([`docs/app-unit-tests.md`](docs/app-unit-tests.md)), VoiceOver
  screen status and how to check a screen ([`docs/accessibility/voiceover-inventory.md`](docs/accessibility/voiceover-inventory.md)).

## The system ICU: only the SDK's headers are public

`libicucore` ships with iOS, but only the functions `$SDK/usr/include/unicode/*.h` declare (character properties, case
mapping, UTF, IDNA, regex) are public API. Any other (`unumf_*`, `udat_*`, `ucol_*`, `ubidi_*`, `uloc_*`, …) links,
since the SDK's `libicucore.tbd` exports it, and App Store review then rejects the build ("Non-public API usage"). Never
declare an ICU function by hand: locale formatting goes through Foundation, as message widgets' Intl does.
`build-system/Make/ICUImportCheck.py` fails `Make.py build` on any libicucore import of the built `.ipa` that the
SDK's headers do not declare.

## iOS 26/27 windows and touch delivery

Three measured facts that are invisible from the code
([`docs/ios27-windows-and-touches.md`](docs/ios27-windows-and-touches.md) has the evidence):

- **Never call `+[UIRemoteKeyboardWindow remoteKeyboardWindowForScreen:create:]`** — it traps
  (`brk #0`) when the binary is linked against the iOS 27 SDK, which this project is. Get the keyboard
  window via `-[UIApplication internalGetKeyboardForScene:]`, which goes through the window scene's
  `keyboardSceneDelegate`. It legitimately returns nil (keyboard never created, or keyboard UI hosted
  out of process), so nil must mean "no keyboard surface", never a missing window.
- **An app can never place a window above the keyboard.** `UIRemoteKeyboardWindow` is at level
  `1e7 + 1` and `-[UIWindow _adjustedWindowLevelFromLevel:]` clamps app windows to `1e7`. Content that
  must appear over the keyboard has to be parented *into* the keyboard window — which is what
  `NavigationController`'s `globalOverlayContainerParent` and `GlobalOverlayPresentationContext` do.
- **A layer that renders nothing receives no real touches**, although `-hitTest:` still returns it:
  `backgroundColor` unassigned (`layer.backgroundColor == nil`) and no `contents` means taps never
  arrive. Transparent `layer.contents` fixes it; a near-zero background alpha only works above an
  undocumented threshold. Watch for `NavigationBackgroundNode(color: .clear)`, whose `updateColor`
  early-return means the colour is never assigned even once.

## iPhone Duo layout (reserved corners)

`ContainerViewLayout.reservedCorners` carries iPhone Duo's corner blocks (the status corner: clock, camera), additional
to `safeInsets`. Both take the system's sizes (occlusion regions, safe area) whenever the system's report fits the
window's posture; a per-posture table names the posture and stands in with its settled sizes for the up to 0.65s after
every rotation and fold that the report is transitional (`iPhoneDuoReservedArea`). Never hardcode the island's size: read
`reservedCorners`. The rules, the layout API and how to check a screen are in
[`docs/iphone-duo-layout.md`](docs/iphone-duo-layout.md); the all-screens audit is
[`docs/superpowers/duo-screen-audit-2026-10.md`](docs/superpowers/duo-screen-audit-2026-10.md). None of this shows up
as a build error:

- **Folded portrait has a side inset** (right 84, the camera block only at the top). Code that assumes "portrait has
  no side insets" is the main hazard. `UIScreen.main` is the cover screen while unfolded (use
  `mainWindowScreenBounds`), and unfolded landscape is a regular-width phone, not an iPad.
- **Content keeps to the band; bottom buttons and panels span the strip** with `bottomEdgeSideInsets()`, keeping
  clear only of folded landscape-left's bottom block. Exceptions keep the band: small centred controls on the axis of
  band-centred content, tall sheets that scroll up to the top, panels that grow upward, draggable captions.
  **Media grids in panels and sheets span the strip** (the emoji / stickers / GIFs keyboard and its pack row, the
  attachment photo picker, a sticker pack sheet): they may scroll under the status corner, while their controls
  (search field, tab switcher, close, titles, header actions) keep to the band. No empty band beside a grid.
- **Every Duo fix must reduce to the old expression** with equal side insets and no reserved corners, which is also
  why every bug shape is invisible on other devices. Verify on the Duo simulator (deep links + lldb rotation), not by
  build and review alone: the node a fix changes may not be the one on screen.

## Swift 6.4: `[weak]` in a local closure that also captures a `var`

Swift 6.4 (Xcode 27) miscompiles this shape, at `-Onone` as well as `-O`: a closure literal stored in
a local `let`, with a `[weak x]`/`[unowned x]` capture list, that **also captures a mutable local** and
never escapes (only called directly). `MandatoryAllocBoxToStack` moves the capture box to the stack and
destroys it right after the closure is formed, before the closure is ever called. For an NSObject-derived
`x` the load then reads a dead slot (a crash in `objc_msgSend` on device; macOS 27 traps "not in the weak references
table"); for a native Swift class it silently returns nil, so `guard let x else { return }` skips the work. Closures passed straight to a
non-escaping parameter, or a declared `weak var w = x` captured instead, are compiled correctly.

Write such a closure with a strong capture (`{ [self] i in`), which cannot cycle because it never
escapes (as `processPollOptionItem` in ComposePollScreen and `processTodoItemItem` in ComposeTodoScreen do). In a
binary the fingerprint is a weak/unowned `…Init` whose stack slot gets `…Destroy`ed before the first call to a closure
specialized as `Arg[n] = Stack Promoted from Box`.

## Swift 6.4: SimplifyCFG crash in release builds only

`BorrowUtils.swift:551: Fatal error: cannot get borrow introducers for unknown guaranteed value`,
in pass `SimplifyCFG` (jump threading), crashes `swift-frontend` at `-Osize` while debug builds of the
same source compile, so it first shows up on CI. The known trigger, in `QrStudioCodePaths.init`: a nested
function called from loops, with the cross-module-inlined `QrCodeMatrix.isEye(x:y:)` (an `&&`/`||` chain reading
`self.size` of the borrowed matrix, a struct holding an array). Calling a static `QrCodeMatrix.isEye(x:y:size:)` with a
local `size` avoids it; removing other constructs of the function did not.

Replaying the crashing frontend command from a CI log, without corrupting bazel's module cache:
`build-system/Make/CLAUDE.md`.

## ProMotion: holding 120 Hz through an interaction

iOS picks the refresh rate from what it sees moving, and app-driven motion that is neither a `UIScrollView`
deceleration nor a pinned Core Animation animation runs at 60–90 Hz on a ProMotion screen: a frame-driven drag, a
pan that moves views itself, a `DisplayLinkAnimator`. Ported from Swiftgram's fix
([Swiftgram/Telegram-iOS#225](https://github.com/Swiftgram/Telegram-iOS/pull/225)), always on, with no setting:

- **`ProMotionRefreshRateLease`** (`Display`) holds the full rate for one interaction through
  `SharedDisplayLinkDriver`'s `requiresMaximumFrameRate` (no display link of its own): `begin(in:scrollView:gesture:)`
  until the scroll or gesture stops, `hold(in:for:)` for a bounded animation after it. Used by the folder swipe (both
  chat lists), swipe to reply, the context menu (press, open/close, its scroll, the source swipe) and the profile's
  scroll. CoreList's `PhysicsScrollEngine` has its own drag link instead (CoreList has no dependencies).
- **Never pin an animation that is handed back to a caller.** `CAAnimationUtils` pins only animations it adds itself,
  finite and not repeating (`pinFrameRateForFiniteAnimation`): `makeAnimation` returns animations that callers make
  repeat forever (the loading shimmers), and pinned they would keep the screen at 120 Hz while a skeleton is shown.
  Fades keep the adaptive range.
- **Low Power Mode wins.** `pinnedFrameRateRange()` is nil there, a running lease ends on the next frame, and
  `SharedDisplayLinkDriver` drops `requiresMaximumFrameRate` while it is on (it re-reads it on
  `NSProcessInfoPowerStateDidChange`).

## Per-module `-O` and pixel loops

Almost every submodule builds `-Onone` under `--configuration=debug_*`. Exactly **one** Swift module overrides it
with `copts = ["-O"]`: `submodules/GradientBackground` (`submodules/AnimatedStickerNode` has the same select, but
its `"-O"` is commented out). Nothing about a call site reveals which side of that line it is on. (C/C++ on a hot
path is `-O2` in every configuration: `third-party/quickjs-ng` and twidget's LiteHTML (`OPTIMIZE` in
`third-party/twidget/BUILD`), where `-O0` doubles a message widget's boot, and the animation cache's DCT codec
`AnimationCache/ImageDCT`, which decodes every frame of every sticker, emoji and gift the cache draws: at `-O0` the
Buy a Gift grid's idle animations kept a core busy, 110-135% CPU, and dropped frames; at `-O2` about 25%, measured
on an iPhone 13 Pro Max.)

This matters whenever per-pixel work is written in Swift. Measured over 1.41 Mpx, the wallpaper
soft-light blend runs **3.4 ms at `-O` and 1083 ms at `-Onone`** — the same source, a factor of ~300,
no build error, no symptom but a hitch. A hand-written loop that replaces a CoreGraphics call can
therefore be *much* faster in release and *much* slower in debug, which is the one direction a
release-only benchmark cannot show you.

Consequences:

- **Benchmark at the optimization level the module actually builds at.** `swiftc -O` numbers are
  meaningless for an `-Onone` module.
- `composeSoftLightOverBackground` lives in `GradientBackground` **only** because of that copt, and is
  called from `WallpaperBackgroundNode` (which is `-Onone`). Moving it "back where it belongs" for
  tidiness silently reintroduces the 1083 ms. The function comment says so; keep it.
- Swift's wide-SIMD lowering is poor at `-Onone` — `SIMD4`/`SIMD16` arithmetic there is *slower* than
  scalar (measured 1083 ms vs 448 ms for the same blend). SIMD only pays inside an `-O` module.
- Bulk `SIMD` conversions (`loadUnaligned` into `SIMD4<UInt8>`, `SIMD16<UInt8>(floatVector)`) lower
  badly even at `-O`: per-lane element access beat a 32-bit word load 3.3 ms vs 28.6 ms on the same
  kernel. Measure the load shape; do not assume the "vectorized-looking" one wins.

Reimplementing a CoreGraphics operation (CoreGraphics' soft light, `vImageScale_ARGB8888`) and the transparent
wallpaper pattern that a compose must keep: `submodules/GradientBackground/CLAUDE.md`.

## Neighbor descriptors

A `ListViewItem` does not see its neighbors. It sees `ListViewItemNeighbors` — two `AnyEquatable`
descriptors that the adjacent items published via `neighborDescriptor`, read through facet protocols
(`ItemListNeighborFacet`, `HeaderNeighborFacet`, and module-local ones); `nodeConfiguredForParams`, `updateNode`
and `ListViewItemNode.layoutForParams` take no `previousItem:`/`nextItem:`.

**A descriptor must encode everything a neighbor reads.** `ListViewImpl` relayouts a row exactly
when its `ListViewItemNeighbors` value changes (`ListViewItemNode.appliedNeighbors` vs
`ListView.neighbors(at:)`), so a fact omitted from a descriptor goes stale on screen. When adding a
neighbor-dependent behavior, add the fact to the neighbor's payload — never widen the API back to
passing items.

`neighborDescriptor` has **no default implementation**, deliberately: a conservative default would compile
everywhere and silently make such items relayout on every transaction. `AnyEquatable.noNeighborInfluence` is the one-line answer
for items whose neighbors read nothing about them.

`nil` on a side means *no neighbor*; a non-nil descriptor whose facet does not resolve means *a
neighbor that publishes nothing relevant*. Several items depend on that distinction
(`ContactsPeerItem` renders `first` and `firstWithHeader` differently).

**Header families.** "Does this neighbor take part in my header run" is a `ListViewItemHeaderFamily` tag on
`HeaderNeighborFacet`, never a concrete-type cast: consumers that group with any header-bearing neighbor ignore it,
narrow ones compare it (`ContactListActionItem` checks `.contactList` rather than importing `ContactsPeerItem`).

**Neighbor reads hide behind more than `previousItem as?`**: `is <Type>`, helper parameters named `(top:bottom:)`,
bare `== nil` presence checks. `previousItem` is also an overloaded name: `let previousItem = self.item` inside a node's
`asyncLayout` is the node's *previous item state*, nothing to do with neighbors.

Types: `Display/AnyEquatable.swift`, `Display/ListViewItemNeighbors.swift`,
`ItemListUI/ItemListNeighborFacet.swift`,
`ChatMessageItemCommon/{ChatHistoryItemNeighbors,ChatMessageMergeFingerprint}.swift`.

## View frame ownership

A view does not control its own `frame`. The parent (or a layout system) sets the frame; the view positions its own subviews against `self.bounds` in response.

This matters in two places specifically:

- **Reusable components (`UIView`/`ASDisplayNode` subclasses).** Public methods like `update(...)` / `apply(...)` rebuild internal state, mutate child frames, and read `self.bounds` to lay them out — but they do not write `self.frame`. The caller has already chosen the frame; mutating it from inside the component overrides that choice and fights the parent's next layout pass.
- **`asyncLayout`-style content nodes.** The measure pass runs off-main and returns a size; the apply step runs on main and the chat layout system positions the node. A child view that writes `self.frame` from `update()` corrupts the size the parent just measured.

Rare exceptions: top-level view-controller views integrating with the system's first-responder/inset model. If you find yourself wanting `self.frame = …` from inside a child view, refactor so the parent positions it instead.

## ChatHistoryListNode composition

`ChatHistoryListNodeImpl` (`submodules/TelegramUI/Sources/ChatHistoryListNode.swift`) **composes** rather than inherits `ListViewImpl` (`submodules/Display/Source/ListView.swift`): it is an `ASDisplayNode` wrapper holding `private let listView: ChatHistoryListViewBackend` and exposes a deliberately narrowed surface (the `ChatHistoryListNode` protocol in `AccountContext` + curated concrete forwarders) instead of the full `ListView` API. `ListViewImpl` gained a `getCustomItemDeleteAnimationDuration` closure hook so the one former `override` works via composition.

`ChatHistoryListViewBackend` (`submodules/TelegramUI/Sources/ChatHistoryListViewBackend.swift`) is a **chat-specific protocol** abstracting the list backend: it declares exactly the members `ChatHistoryListNodeImpl` touches on its list view (nothing more), toward an alternative backend. That alternative is `CoreListChatHistoryBackend` (`submodules/TelegramUI/Sources/CoreListChatHistoryBackend.swift`), built on the from-scratch UIKit virtualized list `CoreVirtualListView` in `submodules/TelegramUI/Components/CoreList/` — its own [`CLAUDE.md`](submodules/TelegramUI/Components/CoreList/CLAUDE.md) documents the engine, animation model, and (vendored, K2-testable) demo/test project. It is keyed on message `stableId` and is the **default for the rotated history** (`makeListView(rotated:useCoreListBackend:)`); the `rotated: false` lists that share the initializer keep `ListViewImpl`, the `coreListChatBackend` Debug Settings switch still forces CoreList on, and `ios_killswitch_disable_corelist_chat_backend` rolls the whole thing back from the server. Read the chosen backend off `ChatHistoryListNodeImpl.usesCoreListBackend` rather than re-deriving that policy. The backend's own architecture, the load-bearing identity-rotation invariant, and its deferred items (still open: per-item animation selectivity, `stationaryItemRange` bounds; topic-header stacking is implemented but not yet runtime-verified) live in [`docs/chat/corelist-chat-history-backend.md`](docs/chat/corelist-chat-history-backend.md). `ChatHistoryListViewBackend` is standalone by design — it does **not** refine the shared `Display` `ListView` protocol even though most members overlap (deliberate; the chat surface owns its own contract). `ListViewImpl` satisfies it via a retroactive `extension ListViewImpl: ChatHistoryListViewBackend {}` in the same file, keeping the generic `Display` module free of chat concepts. When adding a `self.listView.<member>` access, add the matching member to this protocol (its build is the check). Construction-only config (`rotated`) is set on the concrete `ListViewImpl` inside the private `makeListView(rotated:)` factory before upcast, so it need not appear on the protocol — the pattern for anything set once at construction.

These invariants are **compiler-invisible** — getting them wrong silently breaks the app's primary scroll surface:

- **The π rotation stays on the wrapper** (chat is bottom-up). The wrapper keeps `transform = π` + a `rotated` flag; the child `listView` gets only `rotated = true` (identity transform). So `historyNode.view`/`.layer` remain the rotated surface, and rotation-coupled code — hitTest coordinate conversions, the blur `drawHierarchy` flip, the dust/delete layer, `.layer` animations, and the overscroll-overlay + snapshot-slide reparenting — **stays on `self` (the wrapper)** unchanged.
- **Only genuine scroll-surface concerns route to the child:** gesture recognizers (selection pan; external taps via `addContentGestureRecognizer`) attach to `self.listView.view` to share the scroll pan's simultaneity environment, and scroll-view access goes through the backend's narrow accessors (`bounces` / `contentHeight` / `setTopContentInset(_:)`), not a raw `scroller` (the `ListViewScroller` concrete type is no longer on the backend contract).
- **`let _ = self.view` in `init` is load-bearing.** The old inherited node was view-loaded eagerly (so `self.isNodeLoaded` was always true); `enqueueHistoryViewTransition` gates the history dequeue on it. The wrapper must force-load its view in init or off-screen nodes (created during thread switches) never become ready and `reloadChatLocation`'s completion never fires.
- **Item nodes are one level deeper.** Any `.supernode` chain / hierarchy-depth assumption passing through the history node gained one level (item → child `listView` → wrapper). E.g. `ChatMessageTransitionNode` converts item rects up `supernode?.supernode?.supernode?.view` (was 2 hops) so the wrapper's rotation is applied as an intermediate transform; a missing hop reflects effect-burst overlays ~180°.
- Child geometry is driven inside `updateLayout` via `transition.updateFrame(node: self.listView, …)` — the project never relies on ASDisplayNode's automatic `layout()`.

The public surface is being narrowed incrementally (e.g. `scroller` is fully removed from the backend, replaced by `bounces`/`contentHeight`/`setTopContentInset(_:)`; the `trackingOffset`/`beganTrackingAtTopOrigin` pair → `didInteractivelyDragFromTopOrigin`, now the only spelling anywhere: the pair is private to `ListViewImpl` and gone from both the `ListView` and backend protocols). Prefer intent-named accessors over re-exposing raw `ListView` state — **a pair of raw members is a pair a backend can half-implement.** The same lesson recurred with `enableUnreadAlignment`: the chat layer re-pinned the unread separator itself, gated on `itemNode.index`, which is `public internal(set)` to `Display` and so is *always nil* for a hosted node — the behavior was dead under the CoreList backend with no build error. It is now one `maintainsUnreadItemAlignment` parameter rather than the measure-then-reapply pair it decomposes into, because the two halves straddle the pass's inset change. Its sibling `itemNodeFrame(_:)` exists for the same reason: `ListViewItemNode.frame` is list-space only on `ListViewImpl`, so every chat-layer geometry read now goes through the backend. Those two were stubbed to `0.0`/`false` in `CoreListChatHistoryBackend`, which type-checked, read as plausible state, and silently disabled the chat's keyboard-dismissal snap-back; one combined member cannot be half-stubbed. `settledContentOffsets()` is the third instance and sharpens the rule: `visibleContentOffset()`/`visibleBottomContentOffset()` were separate members, and their one consumer *compares* them, so under a backend whose model and presented geometry diverge the two reads could describe different moments of the same animation — **a pair of raw members is also a pair a backend can half-sample.** The bottom offset is now off the contract entirely (it has no per-frame consumer at all), and the combined member returns both in the settled geometry, leaving the thresholds in the chat layer. `scrollGestureHostView` is the fourth instance and extends the rule past *members* to the node itself — **`listView.view` is a view a backend can host differently.** Three call sites wanted "the view the scroll pan is attached to" and spelled it `self.listView.view`, which is only `ListViewImpl`'s answer; under CoreList the pan sits two levels lower, on the scroll engine's content host. UIKit collects a touch's recognizers from the hit view UPWARD and both backends' `gestureRecognizerShouldBegin` enumerates `pan.view.gestureRecognizers`, so an ancestor is wrong in both directions and wrong silently: `ChatControllerNode`'s previewing-mode `hitTest` fallback could not scroll at all, and the two-touch selection pan lost its deferral so a selection drag scrolled the chat instead. Note the shape of the near-miss — the accessor was ADDED by the composition refactor to fix exactly this bug one level up, then re-encoded the same assumption in its body. (Note: most config knobs like `preloadPages`/`experimentalSnapScrollToItem` are set at deferred/lifecycle points — `viewDidAppear`, post-snapshot animation completions — not at construction, so they can't be hoisted into `makeListView` without changing behavior; and `transaction(stationaryItemRange:)` is load-bearing (`.Reload`/`.HoleReload` pass `(0, Int.max)`; the send-animation-v2 insertion path passes `(maxInsertedItem+1, Int.max)`).)

## InstantPage V2 & rich-text messages

Typed markdown with structure the regular message-entity set can't represent (headings, lists, tables, formulas, nested blockquotes) is sent as a **rich message** — a `RichTextMessageAttribute` carrying an `InstantPage`, drawn by `ChatMessageRichDataBubbleContentNode` via the **InstantPage V2** renderer (with AI-streaming progressive reveal, inline custom emoji, and entity cases). The detailed architecture and non-obvious invariants — streaming reveal, V2 table/text-box layout, custom-emoji & entity round-trips, task-list checkboxes, nested blockquotes, thinking blocks, the markdown send / edit / copy / paste paths, and surfacing rich-message media through the shared-media/gallery/preview pipelines via `Message.effectiveMedia` — live in [`docs/instantpage-richtext.md`](docs/instantpage-richtext.md).

**Inline buttons & document blocks** — `textButton` (inline, inside `RichText`),
`pageBlockButtonRow`, and `pageBlockDocument`, from the TL change that reshaped
`keyboardButton`/`keyboardInlineButton` (first unifying the 16 per-behaviour constructors into two,
then splitting `keyboardInlineButton` into its own `KeyboardInlineButton` type with a matching
`keyboardInlineButtonRow` that `replyInlineMarkup.rows` carries). All three are modelled losslessly (Postbox + FlatBuffers +
both Api directions) **and rendered in V2**; V1 Instant View still skips them. The server emits all
three. `pageBlockDocument` is also produced client-side — the
**RichText article editor produces it**: attaching a file (Files tab) makes a `MediaKind.document`
block that sends as `InstantPageBlock.document`, and tapping a downloaded one in the bubble opens it
via `openMessage(…, mediaSubject: .richTextMedia(fileId))`.

The load-bearing invariants are in [`docs/instantpage-richtext.md`](docs/instantpage-richtext.md)
under "Inline buttons & document blocks". The ones that bite hardest: `textButton` follows the inline
**formula** attachment path (real run-delegate ascent/descent, top-level item) and *not* the
inline-image path; the attachment must carry its own measurements because the line-breaker cannot
re-measure; interactive V2 items route taps through a **pageView closure** (`buttonTapped`, mirroring
`checkboxTapped`) rather than `tapActionAtPoint`, and that closure carries a `Promise<Bool>` the
tapped pill subscribes to for its loading shimmer; `InstantPageTheme.withUpdatedFontStyles`
reconstructs field-by-field so omitting a colour there silently reverts it; the `InstantPageButton`
FlatBuffers tables must live in `RichText.fbs` (include cycle); `ReplyMarkupButtonAction` is reused
and therefore wider than the schema permits; two media sites fail *silently* for `.document`; and
`InstantPageAnchorPath` must NOT recurse into `.buttonRow`. On the rendering side: a pill needs
`clipsToBounds` or `cornerRadius` is drawn and then covered by the `draw(_:)` background bitmap
(it renders as a rect); an inline pill's **type icon trails the label** rather than sitting in the
corner (the pill is ~20pt tall, so a badge would be shaved by the capsule) and the pill is measured
14pt wider to hold it — unconditional width, so it moves line breaks and the editor must reserve the
identical amount; `attachment.ascent` is a *full* font ascent and must not be compared directly
against `lineAscent`, which is the *reduced* `floor(ascender + descender)` box; and a width cap must
travel as `inlineButtonMaxWidth`, forwarded through all 31 recursive
`attributedStringForRichText` calls — `boundingWidth` is nil on the paragraph path and also drives
the inline-image clamp. Deferred: markdown-edit data loss, tapping an already-downloaded document,
and `checkboxFill`/`checkboxForeground` being misnamed (they are the `.primary` button colours).

**Text Size** — a rich bubble follows Settings ▸ Appearance ▸ Text Size through ONE `contentScale`
(`baseDisplaySize / 17`) passed to `layoutInstantPageV2`, applied once to the unscaled theme's fonts
(whole-point floor) and once to `InstantPageMetrics` (pixel snap) — never to an already-scaled theme.
Code, table and quote body stay equal at every step, so `codeBlockFontSize` is a whole-point floor, not
a pixel snap. Tests pin the grid to 3x because the test process reports a 1x screen. Details in
[`docs/instantpage-richtext.md`](docs/instantpage-richtext.md) under "Text Size / content scale".

**Unsupported blocks** — every block this build cannot decode arrives as
`InstantPageBlock.unsupported`, and V2 now renders it as the shared "please update" pill from
`submodules/TelegramUI/Components/UnsupportedContentPill`, which the chat's standalone
unsupported-media bubble also draws (its constants are load-bearing for that bubble's appearance).
A run of adjacent unsupported blocks collapses to one pill, and the chat wallpaper reaches the
renderer through `InstantPageV2RenderContext.wallpaperBackgroundNode`. Details in
[`docs/instantpage-richtext.md`](docs/instantpage-richtext.md) under "Unsupported blocks".

## Rust MTProto engine on iOS

The Rust MTProto engine (`third-party/mtproto-engine`, Swift wrapper `submodules/MTProtoRustEngine`)
is linked into every iOS build and selected at runtime: Debug Settings ▸ `Rust MTProto [Restart App]`
writes `networkEngineSettings` (applies at the next launch), and the `Engine:` row under it shows what
the account actually runs — the factory still declines (extensions, WEB proxy, DC address overrides)
and the `mtproto_engine_rust_disabled` app config forces MtProtoKit. MtProtoKit stays the iOS default.
Wrapper internals, measured results and open items: `third-party/mtproto-engine/docs/swift-integration.md`.

Load-bearing, and none of it shows up as a build error:

- **No `-Clto` on the engine's Bazel targets.** Every `rust_static_library` in the app shares ONE std:
  the archives embed identical std members and ld64 pulls a member only for an undefined symbol
  (measured: one `core`/`alloc`/`std` alongside wallet-engine and tlottie). LTO internalizes std into
  the archive and duplicates it.
- **Hardware crypto is re-applied by hand** in `MODULE.bazel`: Bazel reads neither
  `.cargo/config.toml` (`--cfg aes_armv8`, now a `crate.annotation` on `aes`) nor target-specific
  Cargo features (sha2's `asm`, now in the spec). Without them crypto silently runs ~15x slower.
  `third-party/mtproto-engine/scripts/verify-ios-link.sh <unstripped binary>` checks both and the
  single std. The crates holding non-generic hot code (`aes`, `sha1`, `sha2`, `flate2`, `miniz_oxide`,
  `adler2`, `simd-adler32`, `crc32fast`, `num-bigint`, `num-integer`) also carry `-Copt-level=3`
  annotations: rules_rust otherwise builds them at opt-level 0 under `--configuration=debug_*`.
- **Repin only the engine's crates:** `CARGO_BAZEL_REPIN=1 CARGO_BAZEL_REPIN_ONLY=mtproto_engine_crates`.
  A bare `CARGO_BAZEL_REPIN=1` also re-resolves the wallet's loosely pinned crates.
- `third-party/mtproto-engine/.gitignore` ignores `/build/`, not `/build`: on a case-insensitive file
  system the bare pattern also ignores the Bazel `BUILD` file, which then exists only locally.
- A main-session `401` on the Rust engine logs out, exactly as MtProtoKit does
  (`rustEngineAuthorizationRequiredAction`). **Never gate it on `MTContext.checkIfLoggedOut`**: that
  probe's `EphemeralMain` auth action completes without contacting the server whenever the main
  session's own temporary key is stored, so it always answers "not removed" and a session terminated
  from another device would never log out.
- **On iOS the engine changes only through the Debug switch.** Live switching
  (`SwitchingNetworkEngine`: the live `mtproto_engine_rust_disabled` kill switch and the live
  WEB-proxy moves) is macOS only (`#if os(macOS)` in `initializedNetwork` and `Account`); Telegram-Mac
  uses it. On iOS no wrapper exists, `Network.switchEngine`/`disableRustEngine` have nothing to act
  on, and the network runs the engine resolved at launch directly, so with the switch off it is
  exactly a build without the factory. Even on macOS the wrapper exists only while Rust is in play.
- `Network.isUserOnline` (from `Account.shouldKeepOnlinePresence`, wired on iOS only) reaches every
  session through `NetworkEngineSession.setOnline`; the Rust engine then uses tdlib's online
  keepalive timing. macOS, where Rust is the default, stays offline-timed until that cadence is
  measured there.

## Network telemetry (`NetworkTelemetry`)

TelegramCore records every request of an account's network above the engine
(`Network/RecordingNetworkEngine.swift`), so MtProtoKit and the Rust engine are measured by the
same code: per-method counts, retries, failures and latency buckets for a server-driven A/B, and
a `NetworkFailureRecord` for every failed, abandoned, dropped, slow or stalled request with the
context to reproduce it (connection timeline, latency p50/p90, estimated requests in flight,
retries). Records persist in `<account>/network-telemetry/` and are reported through
`help.saveAppLog` (`network_telemetry_summary` / `network_telemetry_failures`) while the app config
sets `network_telemetry_enabled`; `network_telemetry_variant` labels the arm. A period ends when it
is reported and when the variant, app or system version, or layer changes, so a report can carry several
summaries, each with its own labels. Debug builds always record and never report on their own.
`mtproto-bench replay` (engine repo README) turns records back into bench runs against the test
server.

None of this shows up as a build error:

- **Recording off must cost nothing.** The wrapper is installed only when recording, so with it
  off the request path is the pre-telemetry one; every request-path change is A/B'd three ways
  (baseline, off, on) with `mtproto-bench tc --suite torture --only million-clean`. Recording on
  costs ~0.4 µs per request (~13% at the 250k req/s ceiling).
- **Keep per-request work off the engines' serial queues.** A success appends one sample under an
  `os_unfair_lock`; counting happens in batches on a utility queue. Measured: aggregating inline
  cost 33%, a shared list written by the issuing thread 13%, and any extra per-request object that
  outlives `add` and crosses threads ~10%. That is why the state lives inline in
  `NetworkEngineRequest`, the engine's own disposable is returned unchanged, abandonment is noticed
  in the request's `deinit` (engines must release a request once it is cancelled), and only one
  request in eight is watched for stalls.
- **Only active waiting counts.** The main session's pauses mark the app suspended; time spent
  suspended and server flood waits never count toward slow, stalled or abandoned, a stall is
  counted only from when the connection last came up, and requests that waited through a
  suspension or a flood wait stay out of the latency histogram. The clock is `CLOCK_UPTIME_RAW`,
  so device sleep does not count either. `dropped` (an engine returning `EmptyDisposable`) exists
  only where an engine refuses requests, today Rust and the switching wrapper, so leave it out of
  engine comparisons.
- **Anonymization is enforced by tests.** `testReportedFieldsAreAllowlisted` pins every key that
  leaves the device. Method names come from `FunctionDescription.name` only, never from
  `shortMetadata.description`: `upload.getWebFile` passes its full description, URL included, as
  short metadata, and a request's metadata keeps every argument (upload parts too), so nothing
kept for counting may hold it. Error texts must be upper-case server constants (anything else
becomes `OTHER`) and lose numbers and tokens; request sizes are rounded up to a power of two.

## WEB proxy carrier (`tg://webproxy`)

A third proxy kind beside SOCKS5 and MTProxy. MtProtoKit's obfuscated2 transform runs
unchanged; what changes is only where the transformed TCP stream goes — each MTProto
connection becomes a logical stream multiplexed over a hidden `WKWebView` that speaks
HTTPS/WSS to a `tproxy-server` relay, which converts each stream back into one TCP
connection to a stock MTProxy. The relay therefore cannot pick a destination or decrypt
anything. The wire contract is upstream and client-neutral
([`PROTOCOL.md`](https://github.com/telegramdesktop/tproxy-server/blob/master/PROTOCOL.md),
with `IOS.md`, `BASE_PATH.md` and `HARDENING.md` beside it); the client half is
`submodules/WebProxyTransport` plus the `ProxySettings`/`SettingsUI`/`UrlHandling` wiring.

The non-obvious parts:

- **The loopback address never leaves MtProtoKit.** `MTSocksProxySettings.webProxy` is the
  whole hook: `MTTcpConnection` substitutes `127.0.0.1:443` at dial time while `ip` keeps
  the **public** hostname. So proxy identity, sponsored-channel attribution, and
  `ProxyServerPreviewScreen`'s "wait until the account reports online through this address"
  check all keep working, and the loopback endpoint is never displayed or shared.
- **One process-wide carrier**, `WebProxyTransport.shared`. It runs exactly while a
  configuration is present *and* someone holds demand (`setCarrierDemand(_:wanted:)`,
  idempotent per token). Demand rides `shouldKeepConnection`, i.e. the app's existing
  foreground/background/service-task machinery — that is how IOS.md's foreground-only
  lifecycle is met without a background mode or a timer of our own. `Network.swift` also
  refuses the carrier outright when the main bundle ends in `.appex`.
- **The web view must be in a real view hierarchy** or WebKit throttles off-screen work and
  the long poll stalls with no error. The transport cannot reach the hierarchy itself —
  TelegramCore depends on it and is shared with Telegram-Mac, so nothing in the module may
  import UIKit — hence `WebProxyCarrierViewHost`, implemented by
  `TelegramUI/Sources/WebProxyCarrierWindowHost.swift` as a 1pt, noninteractive,
  `alpha = 0.01` view at the bottom of the root container. Zero alpha is *not* equivalent.
- **Base-path relays.** `.web(secret:path:)` encodes as `_t = 3` only when the path is
  non-empty; `_t = 2` stays byte-identical for existing root records. The bridge capability
  binds the path: context `…-v1\nH` at the root, `…-v2\nH\nP` under a prefix, so one
  capability authenticates nothing at another prefix. The path is **case-sensitive** and
  never folded, unlike the host. The editor has one "server" field holding the whole
  `host/base-path` address (`canonicalWebProxyAddress`), and the list row drops the port
  for a WEB entry because 443 is implied.
- **The `0x70` marked secret.** A link that carries a base path *must* encode its secret as
  unpadded base64url of `0x70 || secret`; an unmarked secret there is **rejected**, so no
  link exists that a client without base-path support would silently accept as a pathless
  proxy on an empty host. Never `0xDD` — an older parser reads that as an ordinary padded
  secret. Enforced in `parseWebProxyLinkComponents`, which every link entry point (QR,
  pasteboard, `tg://`/`t.me` handling) goes through; hand entry in the editor stays lenient
  on purpose, because the hazard is specific to a shared link.
- **The carrier's `WKWebView` is hardened on its own and must never share anything** with
  Mini Apps, payments, 3-D Secure, Instant View embeds or the location picker: its own
  configuration, nonpersistent store and user-content controller per carrier lifetime.
  `WebProxyWebViewHardening` installs **two** document-start scripts in order — the
  execution profile, then the bridge shim. The profile goes into **every frame**; the shim
  stays main-frame-only because it is the half that reaches native. That split is measured,
  not assumed (`WebProxyFrameIsolationTests`): under the profile's own CSP a page can still
  append a src-less `about:blank` iframe — `frame-src 'none'` does not stop it, the initial
  about:blank being no fetch — and with a main-frame-only profile that child's
  `navigator.geolocation`, `Worker` and `BroadcastChannel` all came back pristine. The
  shim refuses to expose
  `TelegramWebProxy` unless the profile's flag says it is in place; construction itself
  fails closed if the scripts did not install, so a carrier without the policy never
  navigates. A different operator controls the proxy document, which is why the client
  imposes an independent meta CSP rather than trusting the response's own.
- **The meta CSP creates `document.head` when the parser has not reached it yet.** WebKit
  honours a `<meta>` policy only inside `document.head`, defined as the *first* head child
  of `<html>`, so the injected head becoming that first head is load-bearing — the parser's
  own head then lands after it as a second head element.
- **Geolocation has no public refusal below iOS 27.** `WebPageProxy::requestGeolocationPermissionForFrame`
  falls through `UIDelegate` (which returns with the handler intact when the app implements
  no geolocation method) to `PageClientImpl`, which on iOS *always* consumes it — so the
  `completionHandler(false)` at the end of that function is unreachable there. It lands in
  `WKWebGeolocationPolicyDecider`, which presents a `UIAlertController` on the view's
  **full-screen presentation context**, needs no user gesture, and auto-allows an origin
  after `kGeolocationChallengeThreshold` (2) grants recorded in `GeolocationSitesV2.plist`.
  The public `requestGeolocationPermissionFor` delegate (iOS 27+) denies it; below that the
  all-frames `navigator.geolocation` shim is the block, and the private SPI is deliberately
  not used. Do not describe the shims as the boundary anywhere else — here they are it.
- Calls stay SOCKS5-only (a WEB entry is never offered), and `ProxyServersStatuses` never
  pings an inactive WEB row: it would read "checking…" forever, so the row shows
  "not tested" and only the active one follows the real account connection state.

## Postbox shared-media removal (deferred design: tombstones)

`Transaction.updateMedia(id, update: nil)` is meant to remove a media from every message that
carries it. Today it is used for one thing: the server answers a web-page update with `webPageEmpty`
(no preview exists for that URL) and `AccountStateManagementUtils` turns it into a nil media update
(replayed through `updateMessageMedia(transaction:id:media:)`). The intended end state matches a
fresh store of such a message, which yields no web-page media at all.

It works only for media **embedded** in a single message (the message is rewritten and an
`.UpdateEmbeddedMedia` operation is emitted). For a **shared record** — two or more messages carry
the same media id, which is exactly what pasting or forwarding the same link produces, since web-page
ids are stable per URL — `MessageHistoryTable.updateMedia` merely decrements the record's reference
count and stops: the record stays, every message keeps the preview, and the update is not even
reported to views because `updatedMedia[id] = nil` on a `[MediaId: Media?]` **deletes the key**
instead of storing `.some(nil)`. Each further empty update decrements again, so the record is freed
while messages still reference it (an undercount; 3.1 in the 2026-09-18 audit was the matching leak).

The root cause is that the media table knows only a *count* for a shared record, not which messages
reference it; the only reverse lookup is `enumerateMediaMessages`, a history scan.

**Decided 2026-09-18, deferred:** implement removal of a shared record as a **tombstone** — rewrite
the `Direct` record into a flagged row whose `get` returns no media, leave the reference count
untouched, and record the removal with `updatedMedia.updateValue(nil, forKey: id)` so live views drop
it (the history view's `updateMedia` already handles `.some(nil)`). Every render then omits the
media, the count stays honest so the row is deleted on the final dereference as today, and a later
real update for the same id revives it for every referencing message at once. Do **not** delete the
row immediately: the stale ids left in the messages' reference arrays would corrupt the count of the
record when the same id reappears (old messages would resolve a new message's embedded copy, and
their later removal would decrement a count they never contributed to). The fully correct
alternative is a reverse index (media id → message indices) maintained beside the reference arrays,
which also lets the per-message tag recomputation in `updateMessageMedia` run; it needs a version
bump and a rebuild from the scan, so it is the eventual replacement only if a tag turns out to
derive from the web-page media rather than the URL entity. Tests belong in
`submodules/Postbox/Tests/` on `PostboxFixture` (two messages sharing one media, then an empty update).

## Postbox → TelegramEngine refactor (in progress)

A gradual migration is underway to eliminate direct `import Postbox` from consumer submodules in favor of `TelegramEngine`.

**Historical record:** Wave-by-wave outcomes, the running tally of Postbox-free modules, the full wave-selection guidance, and the `TelegramEngine.Resources` facade inventory (also authoritatively defined in `submodules/TelegramCore/Sources/TelegramEngine/Resources/TelegramEngineResources.swift`) live in [`docs/superpowers/postbox-refactor-log.md`](docs/superpowers/postbox-refactor-log.md). Read that file when you need wave-specific context, a full worked example of a pattern, or the history of a particular module's migration.

See the log for per-wave detail; the current wave count and the list of still-open migration opportunities live in the `project_postbox_refactor_next_wave.md` memory file.

### Rules that apply to every wave

1. `TelegramCore` does **not** `@_exported import Postbox`. Once a consumer drops `import Postbox`, every remaining Postbox-type reference must use an engine-typealiased equivalent.
2. **Never typealias `Postbox`, `Account`, or `MediaBox`.** These umbrella types rename without encapsulating. Narrow utility typealiases (`MemoryBuffer`, `PostboxDecoder`, `PostboxEncoder`, `AdaptedPostboxDecoder`, `MediaResource`, …) remain allowed and expected.
3. No new engine wrapper **structs** unless the wave's spec explicitly allows — only typealiases and thin forwarding methods.
4. **Discovery first:** before adding any new engine wrapper/typealias, grep `submodules/TelegramCore/Sources/TelegramEngine/` for existing equivalents. Record the search result in the commit message.
5. **Abandonment protocol:** if a module can only be refactored by violating rule 2 or by editing a module outside the current wave's list, mark the task Abandoned with a recorded reason. Do NOT substitute a new module mid-wave.
6. Full project build per module. No unit tests exist in this project.
7. **TelegramCore never imports UIKit/Display.** `TelegramCore` is shared with the Telegram-Mac codebase; its Bazel `deps` and source files must not reference UIKit, Display, or any Apple-UI framework. UIKit-needing helpers (image scaling, rendering, etc.) stay in consumer-side submodules.
8. **Never substitute Postbox protocols (`Media`, `Peer`, `Message`) with `Any` / `AnyObject`** in code that previously used them. Type erasure throws away the domain semantics that the next reader expects. Use the matching engine wrapper (`EngineMedia`, `EnginePeer`, `EngineMessage`) — extending it as needed (e.g. add a missing case-init or convenience). If neither typealias nor wrapper covers the use site, restore the original Postbox import + type for now and flag the case for a future facade. Existing `Any`/`AnyObject` parameters predating the refactor are not in scope for this rule.

### Engine typealias cheat sheet (existing aliases)

```
PeerId              → EnginePeer.Id
MessageId           → EngineMessage.Id
MessageIndex        → EngineMessage.Index
MessageTags         → EngineMessage.Tags
MessageAttribute    → EngineMessage.Attribute
MessageFlags        → EngineMessage.Flags
MessageForwardInfo  → EngineMessage.ForwardInfo
MediaId             → EngineMedia.Id
PreferencesEntry    → EnginePreferencesEntry
TempBox             → EngineTempBox
PinnedItemId        → EngineChatList.PinnedItem.Id
MemoryBuffer        → EngineMemoryBuffer           (added 2026-04)
PostboxDecoder      → EnginePostboxDecoder         (added 2026-04)
PostboxEncoder      → EnginePostboxEncoder         (added 2026-04)
AdaptedPostboxDecoder → EngineAdaptedPostboxDecoder (added 2026-04)
ItemCollectionId    → EngineItemCollectionId       (added 2026-04-20)
FetchResourceSourceType → EngineFetchResourceSourceType (added 2026-04-20)
FetchResourceError  → EngineFetchResourceError     (added 2026-04-20)
StoryId             → EngineStoryId                (added 2026-05-02)
ChatListIndex       → EngineChatListIndex          (added 2026-05-03)
TempBoxFile         → EngineTempBoxFile            (added 2026-05-03)
ItemCollectionItemIndex → EngineItemCollectionItemIndex (added 2026-05-03)
ItemCollectionViewEntryIndex → EngineItemCollectionViewEntryIndex (added 2026-05-03)
ValueBoxEncryptionParameters → EngineValueBoxEncryptionParameters (added 2026-05-03)
MessageAndThreadId  → EngineMessageAndThreadId      (added 2026-05-03)
PeerStoryStats      → EnginePeerStoryStats          (added 2026-05-03)
MessageHistoryAnchorIndex → EngineMessageHistoryAnchorIndex (added 2026-05-03)
ChatListTotalUnreadStateCategory → EngineChatListTotalUnreadStateCategory (added 2026-05-03)
ChatListTotalUnreadStateStats → EngineChatListTotalUnreadStateStats (added 2026-05-03)
PeerSummaryCounterTags → EnginePeerSummaryCounterTags (added 2026-05-03)
ChatListTotalUnreadState → EngineChatListTotalUnreadState (added 2026-05-04)
ItemCacheEntryId    → EngineItemCacheEntryId        (added 2026-05-04)
HashFunctions       → EngineHashFunctions           (added 2026-05-04 wave 251)
CachedMediaResourceRepresentationResult → EngineCachedMediaResourceRepresentationResult (added 2026-05-04 wave 265)
MediaResourceDataFetchResult → EngineMediaResourceDataFetchResult (added 2026-05-04 wave 266)
MediaResourceDataFetchError → EngineMediaResourceDataFetchError (added 2026-05-04 wave 266)
MediaResourceStatus → EngineMediaResourceStatus     (added 2026-05-04 wave 272)
```

**Free-function thin forwarders in TelegramCore** (rule 3 allows):
- `engineFileSize(_ path:, useTotalFileAllocatedSize: Bool = false)` — forwards to Postbox's `fileSize(...)` (added 2026-05-04 wave 268)

**TelegramEngineUnauthorized.resources facade**: `UnauthorizedResources.storeResourceData(id: EngineMediaResource.Id, data:, synchronous:)` — bridges to `account.postbox.mediaBox.storeResourceData` (added 2026-05-04 wave 271)

For the `MediaResource` Postbox protocol, prefer the TelegramCore subtype `TelegramMediaResource` when the consumer's usage allows (note: `EngineMediaResource` is a wrapper **class**, not a typealias, so it is not interchangeable with the protocol).

### MediaResource → EngineMediaResource consumer migration

`EngineMediaResource` is a `final class` in `TelegramCore` wrapping a `MediaResource` value. Unlike the typealiases above it is **not** interchangeable with the protocol, but it does provide wrap/unwrap helpers:

- `EngineMediaResource(rawResource)` — wrap a raw `MediaResource`.
- `engineResource._asResource()` — unwrap to the raw `MediaResource`.
- `EngineMediaResource.ResourceData(rawResourceData)` — wrap `MediaResourceData`.
- `EngineMediaResource.Id(rawMediaResourceId)` — wrap `MediaResourceId`.

**Pattern for facade functions:** when a `TelegramEngine.<Area>` method leaks raw `MediaResource` in its public signature, **change the facade signature in place** to `EngineMediaResource` (and change any closure parameter types the same way). Bridge inside the facade body by calling the existing `_internal_*` function with `engineResource._asResource()` / wrapping raw inputs from inner closures with `EngineMediaResource(rawResource)`. Update all call sites in the same commit. The `_internal_*` function stays on raw `MediaResource` — it is the Postbox-facing layer.

Do **not** add opt-in `EngineMediaResource` overloads alongside raw-`MediaResource` overloads. Duplicate signatures fragment the public API and leave the leak in place forever.

For consumer modules, prefer `EngineMediaResource` as the type in properties, locals, generic arguments and function parameters when the usage is a pure type reference. Do **not** try to use `EngineMediaResource` where a class must conform to `TelegramMediaResource` (Postbox protocol) or override `isEqual(to: MediaResource)` — those remain `import Postbox`.

## tgcalls Testbench

This repo includes a tgcalls testbench (CLI tool, Go/Pion SFU, Docker build) layered on top of the iOS source. All testbench code, build instructions, and architecture docs live inside the tgcalls submodule:

- `submodules/TgVoipWebrtc/tgcalls/CLAUDE.md` — top-level testbench overview, build/run commands
- `submodules/TgVoipWebrtc/tgcalls/tools/cli/CLAUDE.md` — CLI test tool architecture
- `submodules/TgVoipWebrtc/tgcalls/tools/go_sfu/CLAUDE.md` — Go SFU internals
- `submodules/TgVoipWebrtc/CLAUDE.md` — tgcalls library internals + macOS/Linux build patches
- `submodules/TgVoipWebrtc/tgcalls/tgcalls/v2wasm/CLAUDE.md` — pump-boundary call core: `InstanceV2ReferenceImpl`'s control logic behind a C ABI (since Phase 2.5 a PeerConnection-projection contract: SDP munge point, transceiver/parameter/ICE-restart commands, rich stats, and since Phase 2.6 core-owned signaling framing, N named data channels, and audio/ICE config knobs), runnable natively or as a WASM module in the vendored WAMR interpreter. **Ships as call versions `18.0.0` (native core) and `19.0.0` (the same source as wasm embedded in the binary)** so a server-side A/B can measure the substrate alone; the client advertises both and the server reconciles. `customParameters.wasm_core_path` and the filesystem module loader are compiled out of the app (`TGCALLS_ALLOW_EXTERNAL_WASM_CORE`, CLI target only) — never add that define to the `TgVoipWebrtc` objc_library. A second module `variant-core-abi1.wasm` demonstrates behavior changes (fmtp munge, adaptive bitrate cap, periodic ICE restart) shipped as wasm only, CLI-loaded. Design/validation records in `docs/superpowers/specs/2026-07-*-tgcalls-wasm-*`

Build the test binary from this directory with:

`./build-input/bazel-9.2.0-darwin-arm64 build //submodules/TgVoipWebrtc/tgcalls/tools/cli:tgcalls_cli`
