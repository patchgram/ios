# Recovery alert regression harness

A standalone simulator app that compiles the production recovery controller and
SceneDelegate. It uses a fake cleanup callback and never touches account data.

Compile `Harness.swift` together with:

- `submodules/PatchgramChatFeatures/Sources/PatchgramStorageResetController.swift`
- `Telegram/Telegram-iOS/Application.swift`

Use an iOS Simulator SDK and an app Info.plist with a scene configuration whose
`UISceneDelegateClassName` is `SceneDelegate`. Run the resulting app in three modes:

- Default: two cache confirmations, delayed UIKit dismissal, progress, success.
- `--failure`: the same flow ending in a recoverable error.
- `--metadata`: immediate metadata reset without cache confirmations.

Each run writes `Documents/result.txt` on success and fails a precondition otherwise.
`--screenshot` leaves the first confirmation visible for visual inspection.
The harness uses KVC only to invoke UIAlertAction callbacks for the test; this is
not included in the production app. It simulates UIKit's automatic dismissal with
an extra delay to exercise the original transition race.
