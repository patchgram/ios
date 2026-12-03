# Sticker snapshot safety regression

Run from the repository root on a Mac with Xcode and an installed iOS 17+
simulator runtime:

```sh
python3 Tests/StickerSnapshotSafety/run.py
```

The runner creates a disposable iPhone simulator, boots it, and removes it in
`finally`, including after test failures or an interrupt. It only launches a
temporary command-line harness with `simctl spawn`; it does not install,
uninstall, overwrite, or launch the user's app. Temporary build files are removed.

To use an existing **booted** simulator instead:

```sh
python3 Tests/StickerSnapshotSafety/run.py --simulator YOUR_SIMULATOR_UDID
```

An explicitly supplied simulator is never booted, shut down, or deleted by the
runner. As with any process cleanup, forcibly killing the runner with SIGKILL
or shutting down the host can prevent cleanup of a disposable simulator.

The harness extracts `makeContentSnapshot()` from the production animated and
static sticker nodes on every run. Only the method's `override public` declaration
is adapted to a fixture class. Its body runs unchanged against real UIKit views,
Core Graphics image contexts, and layer rendering. The surrounding node holders
are minimal fixtures; this does not exercise complete message layout or deletion.

Each implementation has ten checks:

- Zero width (`0 × 125`), zero height, and empty bounds return `nil`.
- Negative, NaN, and infinite dimensions return `nil`. A test-only bounds getter
  supplies these values without assigning invalid geometry to UIView or CALayer.
- Valid `64 × 125` content retains its `(19, 23)` crop frame and red pixels.
- Every case leaves the graphics context stack balanced.

Before the fix, both production methods threw `NSInternalInconsistencyException`
on `0 × 125` bounds at screen scale 3, matching the supplied crash report. The
valid control catches a fix that simply disables all snapshots, changes their
dimensions, or loses the content crop. These checks supplement the full app
build; they do not replace it or validate other snapshot implementations.
