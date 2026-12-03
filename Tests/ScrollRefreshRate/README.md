# Scroll refresh-rate regression

Run `python3 Tests/ScrollRefreshRate/run.py` on macOS. No app build is performed.

The runner compiles the production SharedDisplayLinkDriver against small UIKit scheduling stubs. It checks active/paused/invalidated requests, competing lists, foreground/background transitions, 60/120 Hz capabilities, and restoration of adaptive timing. Source integration checks cover the ListView drag/deceleration/exit hooks.

Before the change, the drag-start check fails: the high-rate request was acquired only after releasing the finger. The existing shared `.max` request also permits a 30 Hz minimum. Lists now opt into a maximum-rate hint while moving; other clients retain their existing timing.

These tests verify requested cadence and lifecycle, not rendered FPS. Physical ProMotion validation is still required: rapidly reverse scrolling with the finger down, release into deceleration, stop, and leave the chat. Check both chat history and chat list. iOS retains authority over actual refresh rate, including Low Power Mode, thermal conditions and accessibility limits. Increasing requested cadence cannot fix rendering work that exceeds the frame budget.

## CoreList chat history

Telegram 13.0 selects CoreList for ordinary rotated chat history. The embedded PhysicsScrollEngine already pins its keyframe flight and sampling link, but stops that link at drag begin. The adapter now holds a separate maximum-rate request for the finger-driven interval. It releases the request on drag end/cancellation, hierarchy exit and destruction. The no-op callback does not drive physics or duplicate row rendering.

The host harness also compiles the actual adapter's tracking property and hierarchy-exit body. Its regression failed on build 72's code (dragging retained the adaptive range) and now checks acquisition, release, hand-off to an independently running flight, exit, and reacquisition. These are scheduling-policy checks, not a physical iPhone FPS measurement.
