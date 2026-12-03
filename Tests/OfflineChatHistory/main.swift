import Foundation

struct HistoryView {
    let entries: [Int]
}

enum UpdateType {
    case Generic(type: Int)
}

enum GateResult {
    case Loading(initialData: Int, type: UpdateType)
    case continueWithCachedHistory([Int])
}

// This boundary is reached after Postbox emits the history view. A blocked
// users.getFullUser request leaves isPossibleIntroLoaded false indefinitely.
func receiveCachedHistory(_ view: HistoryView, isPossibleIntroLoaded: Bool) -> GateResult {
    let combinedInitialData = 0
    let updateType = 0
    // PRODUCTION_BUSINESS_INTRO_GATE
    return .continueWithCachedHistory(view.entries)
}

var failures = 0
func check(_ name: String, entries: [Int], introLoaded: Bool, shouldWait: Bool) {
    let result = receiveCachedHistory(HistoryView(entries: entries), isPossibleIntroLoaded: introLoaded)
    let passed: Bool
    switch result {
    case .Loading:
        passed = shouldWait
    case let .continueWithCachedHistory(actual):
        passed = !shouldWait && actual == entries
    }
    if !passed {
        print("FAIL: \(name)")
        failures += 1
    }
}

check("cached history is available before any profile response", entries: [10, 11, 12], introLoaded: false, shouldWait: false)
check("one cached message is sufficient", entries: [10], introLoaded: false, shouldWait: false)
check("cached updates remain visible while profile request stays blocked", entries: [10, 11, 12, 13], introLoaded: false, shouldWait: false)
check("profile recovery preserves cached history", entries: [10, 11, 12, 13], introLoaded: true, shouldWait: false)
check("empty chat still awaits its business intro", entries: [], introLoaded: false, shouldWait: true)
check("empty chat is released once intro is known", entries: [], introLoaded: true, shouldWait: false)

if failures != 0 {
    exit(1)
}
print("PASS: 6 offline cached-history gate cases")
