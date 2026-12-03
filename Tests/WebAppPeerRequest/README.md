# Mini-app requested-user selection lifecycle

Run `python3 Tests/WebAppPeerRequest/run.py` on macOS with Xcode.

The runner compiles the production Foundation-only request lifecycle. Tests
cover positive selection limits, empty/over-limit selections, duplicate submits,
server-confirmed success and failure, escaped request IDs, cancellation after
navigation removal, and pending/covered/submitted picker controls. Events carry
the original `req_id` and are emitted once.

These tests do not instantiate AccountContext, call Telegram, render the native
picker, or exercise real gestures. Full app compilation and a device check of
BotFather > Bot Settings > Allowed users are separate integration checks.
