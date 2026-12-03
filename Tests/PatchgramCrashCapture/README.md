# Local crash capture validation

Run `python3 Tests/PatchgramCrashCapture/run.py` on macOS. This compiles the actual
native collector and deliberately crashes isolated child processes, including a
background-thread bad access. It checks signal/exception evidence, thread data,
image UUIDs, offsets, report completion and `atos` symbolication. Clean exit must
not produce fatal evidence. It does not launch or crash the user's app.

The full device build remains the integration check. Host tests do not establish
capture reliability for iOS jetsam, watchdog, corrupted stacks, or concurrent crashes.
