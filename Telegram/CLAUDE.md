# Telegram/ — agent notes

The app target, its extensions and the frameworks they link are declared in `Telegram/BUILD`.

## Framework export lists (computed by the build)

`TelegramUIFramework`, `TelegramCoreFramework` and `WidgetRuntimeFramework` export only the symbols their clients use,
which drops their unused public code along with the symbol tables (~5 MB of the `.ipa`).
- **`TelegramUIFramework`:** clients are the app binary and the Share, Notification Content, Broadcast Upload and
  Notification Service extensions.
- **`TelegramCoreFramework`:** clients are TelegramUI, the app binary and all six extensions.
- **`WidgetRuntimeFramework`** (the message widget runtime, under `TelegramUIFramework`): the client is TelegramUI. The
  runtime extension links it too, but its entry point targets iOS 26 and cannot be a client (clients compile for the
  app's iOS 15), so the two Swift modules it calls are exported whole by pattern
  (`WidgetRuntimeExtensionExportedSymbols.txt`). The extension links no other Telegram framework: their data would load
  into its ~35 MB process.

**Release builds only** (`select` on `:debug`): debug builds export everything, so a client symbol missing from a list
shows up only as a *release* link error. The list is computed, never checked in: `framework_exported_symbols`
(`Telegram/framework_exported_symbols.bzl`) intersects the undefined symbols of the clients' compiled archives with the
symbols the framework's own archives define, and passes the result through `ios_framework`'s `exported_symbols_lists`.
Each archive is scanned by its own cached action, so an edit rescans only the archives it changed. There is no cycle:
clients *compile* against module interfaces, so the order is client compile → list → framework link → client link.

- **A new client of any of them** (an extension, or a library of the app binary) must be added to that rule's
  `clients`. A missing one fails that client's link with undefined symbols; it never fails at runtime.
- **A new framework under any of them** (a new entry in its `frameworks`, as `WidgetRuntimeFramework` is under
  `TelegramUIFramework`) must have its `deps` added to that rule's `provided_by_frameworks`. Otherwise its symbols are
  listed as exports the framework doesn't define, and `ld` rejects that.
- **Nothing may look up the app's own symbols by name at runtime** (`dlsym`); there is none today. `NSClassFromString`
  and Swift type and conformance lookup use runtime metadata, not exports.
- Count a binary's imports with `xcrun dyld_info -imports`; `nm -u` shows nothing for these chained-fixup binaries.

## Embedded watch app (`Telegram/WatchApp`)

A standalone watchOS Telegram client, developed in the separate `~/build/tgwatch` repo, is vendored at
`Telegram/WatchApp/` and can be embedded into the **device** IPA under `Telegram.app/Watch/`. `xcodebuild` builds it
(not Bazel); the Bazel build codesigns it.

**Build it:** add `--embedWatchApp` to a Make.py **device** build (`--configuration=debug_arm64` or `release_arm64`)
with `--watchApiId`, `--watchApiHash`, `--watchSigningIdentity`, `--watchProvisioningProfile`. Off by default (it adds a
~4-min xcodebuild step); simulator builds never embed.

**`Telegram/WatchApp/` is a synced snapshot — do not hand-edit it.** Edit the `tgwatch` repo, re-sync with
`tgwatch/tools/export-sources.sh /abs/path/to/telegram-ios/Telegram/WatchApp`, and commit the result. The committed
`tgwatch.xcodeproj` is generated and kept by a `!tgwatch.xcodeproj` negation in `Telegram/WatchApp/.gitignore` (the root
`.gitignore` ignores `*.xcodeproj`); `.build`/`.swiftpm`/`xcuserdata` are excluded.

**How it's wired:** `//Telegram:TelegramWatchApp` (rule in `Telegram/prebuilt_watchos.bzl`) runs **two actions**:
- `PrebuiltWatchosCompile` (`Telegram/prebuilt_watchos_compile.sh`) runs xcodebuild on a writable temp copy of the
  snapshot, baking the api credentials and the watch bundle id (as `PRODUCT_BUNDLE_IDENTIFIER`, from which the
  Info.plist derives `WKCompanionAppBundleIdentifier` via `$(PRODUCT_BUNDLE_IDENTIFIER:base)`) but leaving placeholder
  versions, and emits an unsigned `.app`.
- `PrebuiltWatchosPatchSign` (`Telegram/prebuilt_watchos_patch.sh`) rewrites the two per-build Info.plist version keys
  (`CFBundleShortVersionString`, `CFBundleVersion`) and codesigns the `.app` and the nested `TDLibFramework.framework`
  (identity and the watchkitapp profile from `--define`s).

The result feeds the `Telegram` `ios_application`'s `watch_application` slot (gated by the `//Telegram:embedWatchApp`
flag). The rule's `bundle_id` is `"{telegram_bundle_id}.watchkitapp"` in `Telegram/BUILD`.

**Keep the version out of the compile action; that is the split's whole value.** `--define=buildNumber` changes on
every CI pipeline, so a version baked by xcodebuild would rerun the ~4-min compile every build. Check with `aquery`
that the `PrebuiltWatchosCompile` ActionKey stays identical across `--define=buildNumber` and
`--define=watchSigningIdentity` changes. The api id/hash and bundle id stay baked (stable per host configuration, and
xcodebuild must own the bundle id); none of them reach the compiled binary, only the Info.plist (`$(...)` substitution,
read at runtime by `Bundle.main.object(forInfoDictionaryKey:)` in `Secrets.swift`), so deferring the version cannot
change the compiled output. The nested `TDLibFramework` keeps the placeholder `0.0`/`0` version; only the watch app's own
Info.plist is version-verified against the host.

**Do not add `"local": "1"` to the compile action's `execution_requirements`.** It makes the action uncacheable (no
`--disk_cache`/`--remote_cache` hit; `--execution_log_json_file` shows `cacheable=false`), and buys nothing:
`no-remote-exec` + `no-sandbox` already pin execution local and unsandboxed. The patch+sign action *does* keep `local` +
`no-remote`, deliberately: its provisioning-profile path is machine-specific and the profile's contents are not an
action input, so a shared cache would serve wrongly signed bundles.

**Non-obvious invariants** (also in the `.bzl` comments): `AppleBundleInfo`'s public init is banned — use the internal
`new_applebundleinfo`; `watch_application` requires BOTH `AppleBundleInfo` (with a non-None `infoplist` File) AND
`WatchosApplicationBundleInfo`; the embedded watch app's `CFBundleShortVersionString`/`CFBundleVersion` must exactly
equal the host's (from `versions.json['app']` + `--define=buildNumber`); the host does NOT re-sign the embedded watch
app, so the worker must sign it; the watch bundle id `ph.telegra.Telegraph.watchkitapp` must track the host
`telegram_bundle_id`.

**Self-destructing media is phone-only on the watch.** View-once and timer media (`Message.selfDestructType`, or a
photo / video / round video's `isSecret`) renders as a "can only be opened on your phone" placeholder in the chat, the
chat list and reply headers, with no visual, caption, thumbnail or download (`isPhoneOnlyContent` in
`Messages/MessageFormatters.swift`). The watch never opens message content (`openMessageContent`), which is what starts
the self-destruct, so anything it showed could be viewed again and again (bugs.telegram.org/c/65890). Host tests:
`./build-input/bazel-9.2.0-darwin-arm64 test //Tests/WatchAppModel:WatchAppModelTests`, which compile the snapshot's
message-model files (filegroups in `Telegram/WatchApp/BUILD`) against TDShim's generated models on macOS; the snapshot
carries no test target of its own. A file those filegroups name that a sync moves or renames makes that test fail to
compile (the globs allow empty matches, so the package and the `--embedWatchApp` build still load): update the
filegroups with the sync, and run the test after every sync (no CI job does).

**Status:** verified only with **development** signing on `debug_arm64`. Open before App Store shipping: secure timestamp
(drop `codesign --timestamp=none`), distribution profile (`get-task-allow=false`), `release_arm64` +
`altool --validate-app`, and a committed `Package.resolved` for hermetic remote-SwiftPM resolution.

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
