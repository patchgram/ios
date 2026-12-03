# Presence refresh boundary regression

Run `python3 Tests/PeerPresenceStatusManager/run.py` from the repository root.
The harness compiles the production timeout helper verbatim with a minimal
presence data model. It checks the inclusive online boundary, future expiry,
finite maximum expiry, and unchanged expired/static presence behavior.
It does not replace an iOS app build or measure device frame times.

## Diagnostic evidence

The supplied 2026-10-09 19:56:23 CPU profile was symbolicated with the exact
release-63 TelegramUI dSYM (UUID `62E45A73-D2E2-3EDD-B3AB-0C544B51E964`).
Of 69 main-thread samples, 51 passed through the presence timer callback into
`ChatListItemNode`: 33 in layout and 16 in apply, including timer rescheduling.
The layout reads verification badges and constructs attributed strings again.

The callback in `ChatListItem.swift` performs a complete layout/apply, whose
apply closure calls `PeerPresenceStatusManager.reset` again. The old timeout
helper returned zero when `statusTimestamp == Int32(now)`. The same status
remains online during that second (`relativeUserPresenceStatus` and
`stringAndActivityForUserPresence` both use `>=`). Immediate timer callbacks
could therefore repeatedly lay out the row until the integer clock advanced.
The regression failed against the original helper with zero at equality and
an early refresh at future expiry. Refreshing one second after the expiry
timestamp preserves the inclusive display rule and avoids the loop.

The profile averaged 12.9% of one CPU core overall and 6.8% on the main thread
over ten seconds, with nominal thermal state and low power mode off. It is a
CPU-only sample, not a frame or blocked-thread trace. The supplied application
logs ended at 19:54:57, before this profile, and contain no active-chat marker
for the profile interval. This confirms a costly presence-refresh path but
does not establish it as the cause of the reported lag inside a particular
chat. A profile captured while reproducing that chat's lag is still needed
for that attribution.
