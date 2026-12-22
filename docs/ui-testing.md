# UI Testing

## Running Tests

```bash
xcodebuild test \
  -project Telegram/Telegram.xcodeproj \
  -scheme iOSAppUITestSuite \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.1'
```

Pick any available simulator. List them with `xcrun simctl list devices available iPhone`.

## Test Environment

Tests launch the app with the `--ui-test` argument. When the app detects this flag:

- It uses an isolated data directory (`telegram-ui-tests-data/` inside the app group container), completely separate from production data.
- That directory is wiped on every launch, so each test run starts with a clean slate.
- The app connects to Telegram **test servers** (not production). Test server accounts are independent of production accounts.

This means every test begins with the app in its first-launch state: no accounts, no data, showing the welcome/auth screen.

## Writing Tests

Test files live in `Telegram/Tests/Sources/`. The test target is `iOSAppUITestSuite`.

Tests use Apple's XCUITest framework. Each test class extends `XCTestCase` and interacts with the app through `XCUIApplication`.

### Template

```swift
import XCTest

class MyFeatureTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments.append("--ui-test")
    }

    override func tearDownWithError() throws {
        app = nil
    }

    func testSomething() throws {
        app.launch()

        // Find elements
        let button = app.buttons["Start Messaging"]

        // Wait for elements to appear
        XCTAssert(button.waitForExistence(timeout: 5.0))

        // Interact
        button.tap()

        // Assert
        XCTAssert(app.textFields["Phone Number"].waitForExistence(timeout: 3.0))
    }
}
```

### Key Patterns

**Always pass `--ui-test`** in `launchArguments`. Without it, the app uses production servers and the real database.

**Wait for elements** rather than assuming they exist immediately. Use `element.waitForExistence(timeout:)` before interacting.

**Find elements** by accessibility identifier, label, or type:
```swift
app.buttons["Continue"]           // by label
app.textFields["Phone Number"]    // by placeholder/label
app.staticTexts["Welcome"]        // static text
app.navigationBars["Settings"]    // navigation bar
```

**The tree holds only what is on screen.** The app's own accessibility collector culls hidden, alpha-0, zero-size
and clipped/off-screen nodes, so an element that is not visible cannot be queried; a list (`ListView`) exposes only
one loaded row beyond each edge, so scroll before looking further down. Button components (`Button`,
`PlainButtonComponent`, `ButtonComponent`) are single elements: query the button by its identifier or
label, not an identifier set on a view inside it. What each screen exposes: `docs/accessibility/voiceover-inventory.md`.

**Relaunch between tests** if needed. Each `app.launch()` call with `--ui-test` wipes the database, so every test method that calls `launch()` gets a fresh app state.

**Type text** into fields:
```swift
let field = app.textFields["Phone Number"]
field.tap()
field.typeText("9996621234")
```

### Adding a New Test File

1. Create a new `.swift` file in `Telegram/Tests/Sources/`.
2. The file is automatically picked up by the `iOSAppUITestSuite` target via the Bazel build — no manual target membership changes needed.
3. Run with the same `xcodebuild test` command.

## Telegram Test Servers

The test environment uses 3 separate Telegram datacenters, completely independent from production.

### OS Environment

Test logins are guarded behind a specialized OS environment. The simulator or device must be configured for the test environment before test accounts can authenticate.

### Test Phone Numbers

Test phone numbers follow the format `99966XYYYY`:
- `X` is the DC number (1, 2, or 3)
- `YYYY` are random digits

The country code for test numbers is `999`, and the remaining digits are `66XYYYY`.

Examples: `+999 66 2 1234`, `+999 66 1 0000`, `+999 66 3 0001`.

### Verification Codes

Test accounts do not receive real SMS. The confirmation code is **the DC number repeated 5 times**:
- DC 1 (`+999 661 YYYY`) -> code `11111`
- DC 2 (`+999 662 YYYY`) -> code `22222`
- DC 3 (`+999 663 YYYY`) -> code `33333`

### Flood Limits

Test numbers are still subject to flood limits. If a number gets rate-limited, pick a different `YYYY` suffix.

### Deleting Test Accounts

Tests that exercise the sign-up flow create an account on the test servers. Re-running the same test with the same phone number will skip sign-up because the account already exists. To get a fresh sign-up screen, delete the account before running the test.

The app supports a `--delete-test-account <phone>` launch argument. When combined with `--ui-test`, the app logs into the test account, deletes it, and exits — no UI is shown. The verification code is derived automatically from the phone number (DC digit repeated 5 times).

In UI tests, use this by launching a separate app instance:

```swift
private func deleteTestAccount(phone: String) {
    let cleanupApp = XCUIApplication()
    cleanupApp.launchArguments += ["--ui-test", "--delete-test-account", phone]
    cleanupApp.launch()
    let terminated = cleanupApp.wait(for: .notRunning, timeout: 30)
    XCTAssert(terminated, "test account cleanup did not complete in 30s")
}
```

Call `deleteTestAccount(phone:)` at the start of any test that needs a clean sign-up flow. The phone number format is `99966XYYYY` (no `+` prefix needed).

### Security

Do not store any important or private information in test accounts. Anyone can use the simplified authorization mechanism to access them.

## Updating the running simulator after a rebuild (whole-`.app` copy)

`simctl install` will NOT replace an already-installed app when the build number is unchanged (installd keeps a hard-link cache), so a rebuilt binary silently doesn't take effect. **Preferred fix: copy the whole freshly-built `.app` over the installed bundle in place.** This is more robust than swapping only the `Frameworks/TelegramUIFramework` binary (no risk of app↔framework version skew), and it preserves the account/login because the **data container is a separate path** (`.../data/Containers/Data/Application/<uuid>/`, keyed by bundle id) — only the **bundle** container is replaced, and the install-DB entry stays valid since the path + bundle id are unchanged.

```sh
K3=SIMULATOR-UDID   # from `xcrun simctl list devices`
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

## Driving the simulator UI: use the Xcode MCP server

If XcodeBuildMCP is configured (`npx -y xcodebuildmcp@latest mcp`), its tools appear as `mcp__XcodeBuildMCP__*` and are the way to **interact with** a running simulator — screenshots, `describe_ui` accessibility dumps, taps/swipes/typing, log capture. Reach for it whenever a change needs verification that a build alone can't give: flipping a Debug Settings flag, opening a chat, scrolling a list, checking that something rendered.

Do **not** fall back to `cliclick` / `osascript` / `screencapture -R` for this. Those need macOS Accessibility and Screen Recording privileges that the terminal running Claude Code does not have (`cliclick` reports "Accessibility privileges not enabled"; `screencapture -R` fails with "could not create image from rect"), and with several K-sims booted at once there is no way to identify the right Simulator window anyway. `xcrun simctl io <udid> screenshot` **does** work without extra privileges and is fine for a passive look, but it cannot drive anything.

If the `mcp__XcodeBuildMCP__*` tools are absent from a session's tool list (it has happened — the server is configured but its tools weren't exposed), say so and hand the interactive checks to the user rather than attempting the privilege-blocked fallbacks.

**Simulators get slow with time and need periodic restarts.** After hours of use (installs, test runs, recordings) a
simulator's input path slows down: on 2026-11-16 every axe event on K2 took about a second, so a scripted 60 Hz drag
arrived as one move per second and a "fling" as a slow drag, while nothing on screen looked wrong. Restart it
(`xcrun simctl shutdown <udid>; xcrun simctl boot <udid>`, after checking that nobody is using it) before gesture or
timing checks and whenever a single `axe touch` takes more than a fraction of a second (`time axe touch …`), and read a
gesture check's recorded frames, not only where the content came to rest.
