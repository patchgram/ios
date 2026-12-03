# Appearance mapping regression checks

Run from the repository root:

```sh
python3 Tests/PatchgramProfileAppearance/run.py
```

The runner compiles the actual `PatchgramProfileAppearance.swift` DTO and
`PatchgramProfileAppearanceMapping.swift` with `swiftc`, then exercises constructed
native settings through capture, JSON transport, application, and change detection.
The only production-source transformation removes `import TelegramCore` from the
temporary mapping copy; the repository sources are never modified.

Covered scenarios include default palette/background resets, unrelated recipient
settings, repeated imports, omitted local photos/themes, many historical overrides,
cloud-theme embedded wallpapers, colored-theme gradient keys, local accent changes,
solar schedule preservation, and appearance payloads predating reset arrays.

`NativeTypes.swift` substitutes unavailable UIKit/Postbox/TelegramCore dependencies.
Its field types, enum cases/ranges, relevant constructors, theme-index calculation,
and native accent-equality behavior were checked against:

- `submodules/TelegramUIPreferences/Sources/PresentationThemeSettings.swift`
- `submodules/TelegramCore/Sources/SyncCore/SyncCore_TelegramWallpaper.swift`
- `submodules/TelegramCore/Sources/SyncCore/SyncCore_TelegramTheme.swift`

Resource payloads are represented by stable test strings. UIKit theme resource
models, network resolution, resource downloads, account transactions, and UI signal
lifetimes are outside this runner. The full iOS build remains necessary to verify
module integration. The existing SettingsProfiles harness covers real payload
filtering/sanitization and the local-snapshot publication boundary.

The crash regression also checks that local snapshots use the native Postbox codec
boundary and a versioned marker, with unversioned JSON falling back to the portable
section. The runner compiles the actual Postbox encoder/decoder and a theme
boundary fixture containing real RawObjectData, reproducing the exact boundary
from the crash.
