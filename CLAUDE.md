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
(`Sources/State/`, `TelegramCore/SyncCore/`, `submodules/TelegramCore/Tests/StateSync/`, `third-party/lean-runtime/`); no CI job does. The suites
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

Host tests (`cc_test`, `swift_test`) bypass Make.py: `./build-input/bazel-9.2.0-darwin-arm64 test <label>
--test_output=all`. Every test target, what each one pins, and what app code can do in a test process:
[`docs/app-unit-tests.md`](docs/app-unit-tests.md). A new target is added to that list. `PresentationStrings` cannot be
built in a test process, so keep a decision under test strings-free.

### Trial build of the open repository on GitHub

`.github/workflows/build.yml` (run by hand, in `patchgram/ios` only) builds the open-source tree without secrets and
keeps the `.ipa` as an artifact of the run for 3 days; it never makes a release. `build-system/open-source/` holds what
it needs: `submodules.json` pins the third-party repositories that `fetch-submodules.py` downloads (the open repository
uses SHA-256 objects and cannot have git submodules), and `prepare-unsigned-build.py` writes a placeholder configuration
and a throwaway signature. **Moving a submodule here moves its commit in `submodules.json` in the same change**;
wallet-engine's sources are committed to the open repository instead.

### Releases of the open repository on GitHub

`.github/workflows/release.yml` (run by hand on `main` of `patchgram/ios`, with a build number) builds the `.ipa` there,
attests it, tags the commit `<version>-<N>` and leaves a **draft** release for a person to publish. The API id and hash
and the `"patchgram"` object come from the secret `RELEASE_CONFIGURATION` of the environment `release`, which needs a
reviewer's approval on every run; the bundle id is always `cc.patchgram`. The logs are public, so **no secret value may be
a compiler argument**: `--verbose_failures` prints the command line of whatever fails (`submodules/BuildConfig/BUILD`
writes the API id and hash into a generated header for that reason). `prepare-unsigned-build.py --secret-configuration`
masks every single value, for the compiler errors that quote a generated source line. The release is what the open
source builds: a private function is not in it. `attestation-check.yml` tests attestations alone, in a minute.

### Verification runs: minutes, and no release build for compiler crashes

A change is verified with the debug build and the tests, not with a local `release_sim_arm64`, `-Osize`/WMO or
`release_arm64` build whose only purpose is to catch a release-only compiler crash (such as the SimplifyCFG one
below): CI's release build catches those, and a local one costs 15-25 minutes. Build release locally when the change
is itself release-only: the framework export lists (a new extension, app library or framework; `Telegram/CLAUDE.md`),
per-module `-O` code or anything measured at release optimization (size, timing), or a signed build for a device.
Gates are sized to finish in minutes (seed counts of hundreds, not thousands; a 20-run loop only for an ordering
change), and anything that needs no iOS runs natively on the Mac.

### Simulator

Installing over a running simulator's app (copy the whole `.app` out of the `.ipa`, never from the stale
`Telegram_archive-root/`) and driving its UI: [`docs/ui-testing.md`](docs/ui-testing.md).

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
- Tests: "Running tests" above and [`docs/app-unit-tests.md`](docs/app-unit-tests.md)

## RichTextEditor editor & the `ChatInputContent` composer

A from-scratch WYSIWYG rich-text editor (`submodules/TelegramUI/Components/RichTextEditor`) is the native chat-composer backend — by default a **dual-field switch** (the composer uses the legacy input and latches to the native editor only when content becomes legacy-non-representable); the `forceNewTextInput` experimental flag (Debug Settings ▸ "Force Text Field v2") forces always-native. (This inverted the earlier default+`forceLegacyTextInput`-opt-out scheme.) `ChatInputContent` (a TelegramCore-native value model) replaced `NSAttributedString` as the composer currency. The app-side integration — the model and its load-bearing invariants, composer ↔ editor wiring, the formatting-menu / custom-emoji-mention-date / code-block / inline-media round-trips, rich-message send / edit / pending-display, the long-press-Send send-options preview, **media pre-upload** (attached media uploads immediately and is promoted to cloud media, surviving the editor closing and reopening), and draft persistence (local, cross-device media sync, re-login restore) — lives in [`docs/richtext-composer.md`](docs/richtext-composer.md). Editor internals (the TextKit seam, layout) are the editor's own `submodules/TelegramUI/Components/RichTextEditor/CLAUDE.md` — including the **code-block language field + syntax highlighting** (2026-08-25): a code block's language is authored in an always-visible editable line (a second leaf region on the box, so `activeStack` must resolve a box by its PRIMARY region or edits land in the wrong layout), and libprisma highlights code in both editor hosts through a host-provided seam, since the package cannot depend on the highlighter. The renderer half, and the three silent pre-existing defects that had to be fixed before any highlighting was visible, are in [`docs/instantpage-richtext.md`](docs/instantpage-richtext.md). Also **InstantPage V2 layout parity** (2026-08-14): the editor lays text out pixel-identically to the V2 renderer via the host-supplied `RichTextRenderMetrics` contract, and BOTH surfaces (composer + article editor) use the chat-message metrics, so what you type reads like the message sent. Message **rendering** is [`docs/instantpage-richtext.md`](docs/instantpage-richtext.md).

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
The two lists name current links only: a renamed link or an alias that still opens stays in the routes and goes into
`UNLISTED` in the test below, never into the lists.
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
never a device-local override) and the backend + bot admin side are described in `docs/patchgram-badges.md`, which is
kept out of git and may be absent; start from `PatchgramVerification.swift` then. The per-side cap
(`PatchgramVerification.maximumItemsPerSide`) must stay in sync with the backend's own per-side cap.

## Patchgram feature guides

Read the guide before changing the feature; one beside its module also loads once a file there is read. The rules
written here hold everywhere. `C/` is `submodules/TelegramUI/Components/`.

| Feature | Guide |
|---|---|
| Shot (message as image) | `C/Chat/MessageShotScreen/CLAUDE.md` |
| Sticker downloads | `C/PatchgramStickerExport/CLAUDE.md` |
| Formatting toolbar | `C/Chat/ChatFormattingToolbar/CLAUDE.md` |
| Link downloader, file rename | `submodules/PatchgramChatFeatures/CLAUDE.md` |
| Storage Usage's other data | `C/StorageUsageScreen/CLAUDE.md` |
| Usage examples | `C/PatchgramUsageExampleScreen/CLAUDE.md` |
| Diagnostic logs (request and screen timings, the archive) | [`docs/patchgram-diagnostic-logs.md`](docs/patchgram-diagnostic-logs.md) |
| Gift manager | `C/PeerInfo/PeerInfoVisualMediaPaneNode/CLAUDE.md` |
| Read actions, multipanel, edit text when forwarding | `submodules/TelegramUI/Sources/Chat/CLAUDE.md` |
| Show touches, unlimited pinned chats, restriction reasons, hide my story view, device name, tab icons | `submodules/PatchgramPreferences/CLAUDE.md` |
| Send without via @bot | `submodules/TelegramCore/Sources/TelegramEngine/Messages/CLAUDE.md` |
| Video send modes | `C/MediaEditor/CLAUDE.md` |
| Now Playing in re-signed installs | `submodules/TelegramUI/Sources/CLAUDE.md` |
| App icons | `Telegram/CLAUDE.md` |
| New Design: profile design preview | `submodules/PatchgramSettingsUI/CLAUDE.md` |
| Old Design: share and schedule sheets | `submodules/PatchgramLegacyShareController/CLAUDE.md` |
| Old Design: what outlives the switch | `C/MinimizedContainer/CLAUDE.md` |
| Old Design: Premium "What's included" | `submodules/PremiumUI/CLAUDE.md` |

- **A new read request** (chat, thread, topic, mentions) goes through `shouldSuppressMessageReadReceipts`, or ghost
  mode leaks the read. Only a read the user asked for explicitly (`patchgramSendReadReceipt`) skips it.
- **A path that stores the server's pinned list** goes through `PatchgramLocalPinnedChats` `merging`, or it unpins the
  local pins; one that stores a story `max_read_id` goes through `_internal_mergedStoryMaxReadId`.
- **A view that outlives the Old Design switch** reads the design on every layout, never once in `init`, and gives a
  `ComponentView` the same component type in both designs.
- **A settings value is never stored as a `[String: …]` dictionary**: `AdaptedPostboxDecoder` traps on it.

## Patchgram settings profiles

Patchgram → Settings → Profiles saves the Patchgram switches as a named snapshot, swaps whole
configurations in one tap, and shares one as a `tg://pgprofile?code=…` link through the backend. The
field registry that defines what a profile *is* (`PatchgramSettingsProfile.fields`), which switches
may never travel between installs, the two-sided validation, the device-signed publish flow and the
three screens are described in `docs/patchgram-settings-profiles.md`, which is kept out of git and may be absent;
start from `submodules/PatchgramPreferences/Sources/PatchgramSettingsProfile.swift` then.
The registry must stay in sync with the backend's list of accepted profile fields.

## Patchgram Chat Links

A chat of one signed-in account can be shown in another account's list. Pinning it there and adding
it to the other account's folders is stored on this device (`PatchgramChatLinksState.pins` /
`folderEntries`), since the server can only name the account's own peers; a linked pin is placed
by anchoring it above one of the account's own pinned chats. Model, ordering, reorder and cleanup on
unlink / logout / folder deletion: [`docs/patchgram-chat-links.md`](docs/patchgram-chat-links.md).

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
  and model chip, and a bot's widget page follow them. **The client asks for layer 236; 240 is a switch** (Patchgram ▸
  Settings ▸ "Experimental Layer 240", `PatchgramApiLayer`, kept in the app's `UserDefaults`): one schema, 240's, reads and writes both
  ("Layer 236 and the experimental 240" there).
- **Chat history list, send animation, a non-contact's unaccepted chat**: `submodules/TelegramUI/Sources/CLAUDE.md`;
  the CoreList backend: `submodules/TelegramUI/Components/CoreList/CLAUDE.md`,
  [`docs/chat/corelist-chat-history-backend.md`](docs/chat/corelist-chat-history-backend.md).
- **News tab** (its CoreList feeds and header, Compact / Expanded posts):
  `submodules/TelegramUI/Components/News/CLAUDE.md`.
- **Opening chats, history fills** (holes, poll gate, forum topics and skeletons, News feed opens, non-member read
  state): `submodules/TelegramCore/Sources/State/CLAUDE.md`; a post's comments:
  `submodules/TelegramCore/Sources/TelegramEngine/Messages/CLAUDE.md`.
- **Account state sync** (`AccountStateManager`, `Sources/State/Sync/`: updates, getDifference, the
  `differenceTooLong` reset, history fills confirming stored messages; `submodules/TelegramCore/Tests/StateSync`): the same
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
  blank squares and PiP geometry measured off the official 13.5.2 beta; on layer 236 one asks for an update):
  [`docs/dual-round-videos.md`](docs/dual-round-videos.md).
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

## Postbox → TelegramEngine refactor (in progress)

A gradual migration is underway to eliminate direct `import Postbox` from consumer submodules in favor of `TelegramEngine`.

**Historical record:** Wave-by-wave outcomes, the running tally of Postbox-free modules, the full wave-selection guidance, and the `TelegramEngine.Resources` facade inventory (also authoritatively defined in `submodules/TelegramCore/Sources/TelegramEngine/Resources/TelegramEngineResources.swift`) live in [`docs/superpowers/postbox-refactor-log.md`](docs/superpowers/postbox-refactor-log.md). Read that file when you need wave-specific context, a full worked example of a pattern, or the history of a particular module's migration.

See the log for per-wave detail.

### Rules that apply to every wave

1. `TelegramCore` does **not** `@_exported import Postbox`. Once a consumer drops `import Postbox`, every remaining Postbox-type reference must use an engine-typealiased equivalent.
2. **Never typealias `Postbox`, `Account`, or `MediaBox`.** These umbrella types rename without encapsulating. Narrow utility typealiases (`MemoryBuffer`, `PostboxDecoder`, `PostboxEncoder`, `AdaptedPostboxDecoder`, `MediaResource`, …) remain allowed and expected.
3. No new engine wrapper **structs** unless the wave's spec explicitly allows — only typealiases and thin forwarding methods.
4. **Discovery first:** before adding any new engine wrapper/typealias, grep `submodules/TelegramCore/Sources/TelegramEngine/` for existing equivalents. Record the search result in the commit message.
5. **Abandonment protocol:** if a module can only be refactored by violating rule 2 or by editing a module outside the current wave's list, mark the task Abandoned with a recorded reason. Do NOT substitute a new module mid-wave.
6. Full project build per module; run the module's tests if it has them.
7. **TelegramCore never imports UIKit/Display.** `TelegramCore` is shared with the Telegram-Mac codebase; its Bazel `deps` and source files must not reference UIKit, Display, or any Apple-UI framework. UIKit-needing helpers (image scaling, rendering, etc.) stay in consumer-side submodules.
8. **Never substitute Postbox protocols (`Media`, `Peer`, `Message`) with `Any` / `AnyObject`** in code that previously used them. Type erasure throws away the domain semantics that the next reader expects. Use the matching engine wrapper (`EngineMedia`, `EnginePeer`, `EngineMessage`) — extending it as needed (e.g. add a missing case-init or convenience). If neither typealias nor wrapper covers the use site, restore the original Postbox import + type for now and flag the case for a future facade. Existing `Any`/`AnyObject` parameters predating the refactor are not in scope for this rule.

The engine typealias cheat sheet and the `MediaResource` → `EngineMediaResource` migration pattern:
[`docs/superpowers/postbox-refactor-log.md`](docs/superpowers/postbox-refactor-log.md). Read them before a wave.

## tgcalls Testbench

This repo includes a tgcalls testbench (CLI tool, Go/Pion SFU, Docker build) layered on top of the iOS source. All testbench code, build instructions, and architecture docs live inside the tgcalls submodule:

- `submodules/TgVoipWebrtc/tgcalls/CLAUDE.md` — top-level testbench overview, build/run commands
- `submodules/TgVoipWebrtc/tgcalls/tools/cli/CLAUDE.md` — CLI test tool architecture
- `submodules/TgVoipWebrtc/tgcalls/tools/go_sfu/CLAUDE.md` — Go SFU internals
- `submodules/TgVoipWebrtc/CLAUDE.md` — tgcalls library internals + macOS/Linux build patches
- `submodules/TgVoipWebrtc/tgcalls/tgcalls/v2wasm/CLAUDE.md` — pump-boundary call core: `InstanceV2ReferenceImpl`'s control logic behind a C ABI (since Phase 2.5 a PeerConnection-projection contract: SDP munge point, transceiver/parameter/ICE-restart commands, rich stats, and since Phase 2.6 core-owned signaling framing, N named data channels, and audio/ICE config knobs), runnable natively or as a WASM module in the vendored WAMR interpreter. **Ships as call versions `18.0.0` (native core) and `19.0.0` (the same source as wasm embedded in the binary)** so a server-side A/B can measure the substrate alone; the client advertises both and the server reconciles. `customParameters.wasm_core_path` and the filesystem module loader are compiled out of the app (`TGCALLS_ALLOW_EXTERNAL_WASM_CORE`, CLI target only) — never add that define to the `TgVoipWebrtc` objc_library. A second module `variant-core-abi1.wasm` demonstrates behavior changes (fmtp munge, adaptive bitrate cap, periodic ICE restart) shipped as wasm only, CLI-loaded. Design/validation records in `docs/superpowers/specs/2026-07-*-tgcalls-wasm-*`

Build the test binary from this directory with:

`./build-input/bazel-9.2.0-darwin-arm64 build //submodules/TgVoipWebrtc/tgcalls/tools/cli:tgcalls_cli`
