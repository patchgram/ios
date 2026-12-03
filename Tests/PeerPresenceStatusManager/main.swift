
var failures = 0
var checks = 0
func check(_ actual: Double, _ expected: Double, _ label: String) {
    checks += 1
    if actual != expected {
        failures += 1
        print("FAIL: \(label): expected \(expected), got \(actual)")
    }
}

let now: Int32 = 2_000_000_000
func delay(_ status: EnginePeer.Presence.Status, lastActivity: Int32 = 0, isOnline: Bool? = nil, timestamp: Int32 = now) -> Double {
    return suggestedUserPresenceStringRefreshTimeout(
        EnginePeer.Presence(status: status, lastActivity: lastActivity),
        relativeTo: timestamp,
        isOnline: isOnline
    )
}

// Online status is inclusive of its expiry second. A callback that resets the
// timer during that second must yield instead of continuously rebuilding rows.
check(delay(.present(now)), 1, "inclusive online boundary yields")
check(delay(.present(now), isOnline: true), 1, "online row reset at boundary yields")
check(delay(.present(now + 10)), 11, "future expiry refreshes after the last online second")
check(delay(.present(Int32.max), timestamp: 0), 2_147_483_648, "maximum expiry remains finite without overflow")

// Preserve refresh behavior once presence has actually expired.
check(delay(.present(now - 1)), 30, "just expired presence")
check(delay(.present(now - 1), isOnline: true), 1, "stale online state refreshes promptly")
check(delay(.present(now - 31)), 32, "existing last-seen refresh cadence")
check(delay(.present(now - 3600)), .infinity, "old presence does not schedule")
check(delay(.recently, lastActivity: now - 30), 1, "recent activity inclusive boundary")
check(delay(.recently, lastActivity: now - 31), .infinity, "expired recent activity does not schedule")
for status: EnginePeer.Presence.Status in [.longTimeAgo, .lastWeek, .lastMonth] {
    check(delay(status), .infinity, "static presence does not schedule")
}

if failures != 0 {
    exit(1)
}
print("PeerPresenceStatusManager: \(checks) checks passed")
