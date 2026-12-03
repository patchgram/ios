Run the production search index against small entry fixtures without building the iOS app:

```sh
swiftc submodules/PatchgramSettingsUI/Sources/PatchgramSettingsSearchIndex.swift Tests/PatchgramSettingsSearch/main.swift -o /tmp/patchgram-settings-search-checks
/tmp/patchgram-settings-search-checks
```

Checks cover English and Russian section titles, direct row matches, stable result order,
header order independence, absent paid rows, removed headers, changed entries, presentation
invalidation, and reuse of cached text for both searchable and non-searchable entries.
