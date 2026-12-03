# Patchgram build compatibility

`rules_apple-mixed-app-icons.patch` applies to upstream rules_apple commit
485016eb5b0948cc17307064e7977a6d68e94046. It preserves support for classic
alternate app icons alongside an Icon Composer primary icon.

Telegram 13.0 references rlottie commit 53c9679069eb6b6513ccc3c892ef4f4a760658da,
which is not available from TelegramMessenger/rlottie as of 2026-10-09.
Patchgram retains the preceding published upstream revision
67f103bc8b625f2a4a9e94f1d8c7bd84c5a08d1d, including its existing geometry
validation patch and Objective-C++ safety guards, until that revision is published.
The new TLottie backend uses Telegram 13.0's exact dependency revision.

## Historical Xcode copy-output patch

The following instructions document the pre-13.0 dependency; re-check applicability
before applying to the newer rules_xcodeproj revision.

# Local Xcode integration patch

`rules_xcodeproj-copy-outputs.patch` preserves the local copy-output fix against
rules_xcodeproj commit `997f2db0`. It makes copied bundles writable with macOS
openrsync and creates the Swift module destination directories expected by Xcode 26.
The upstream submodule revision is unchanged.

After initializing the submodule, apply this patch from the repository root:

```sh
git -C build-system/bazel-rules/rules_xcodeproj apply ../../patches/rules_xcodeproj-copy-outputs.patch
```

Apply it once; a checkout that already contains the fix needs no further action.
