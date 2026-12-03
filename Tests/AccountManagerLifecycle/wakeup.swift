do {
    let f = WakeupFixture()
    currentTask(f, id: 1)
    f.checkTasks()
    flushMain()
    check(!f.accountManager.storage.enabled, "AccountManager closes with zero active accounts")
    check(f.ended.isEmpty, "last background task remains held until AccountManager drains")
    f.accountManager.storage.drain()
    flushMain()
    check(f.ended == [1], "zero-account barrier releases last task once")
}
do {
    let f = WakeupFixture()
    let account = Account(id: 7)
    f.accountsAndTasks = [(account, true, AccountTasks())]
    currentTask(f, id: 2)
    f.checkTasks()
    f.accountManager.storage.drain()
    flushMain()
    check(f.ended.isEmpty, "AccountManager alone cannot release task while Postbox is still draining")
    account.postbox.drain()
    flushMain()
    check(f.ended == [2], "both storage barriers precede task release")
}
do {
    let f = WakeupFixture()
    f.backgroundProcessingTaskId = "submitted-but-not-launched"
    f.checkTasks()
    check(!f.accountManager.storage.enabled, "submitted BG request is not an execution grant")
    f.backgroundProcessingTaskLaunched = true
    f.checkTasks()
    check(f.accountManager.storage.enabled, "launched BG processing task allows storage")
}
do {
    let f = WakeupFixture()
    var completed = 0
    f.replaceCurrentExtensionWithExternalTime(completion: { completed += 1 }, timeout: 30.0)
    check(f.accountManager.storage.enabled, "cold external wakeup permits metadata work during validation without account tasks")
    check(completed == 0, "validation retains the actual external completion")
    f.currentExternalCompletionValidationTimer?.invalidate()
    f.currentExternalCompletionValidationTimer = nil
    f.checkTasks()
    flushMain()
    check(!f.accountManager.storage.enabled, "finished external wakeup closes account metadata")
    check(completed == 0, "external completion waits for metadata barrier")
    f.accountManager.storage.drain()
    flushMain()
    check(completed == 1, "external completion follows metadata drain")
}
do {
    let f = WakeupFixture()
    let account = Account(id: 1)
    var tasks = AccountTasks(); tasks.isEmpty = false
    f.accountsAndTasks = [(account, true, tasks)]
    f.grantsTime = false
    f.allowBackgroundTimeExtension(timeout: 2.0)
    f.checkTasks()
    check(!f.accountManager.storage.enabled, "denied background grant and allowance window cannot enable storage")
}
do {
    let f = WakeupFixture()
    f.inForeground = true
    f.checkTasks()
    check(f.accountManager.storage.enabled, "foreground enables account metadata")
    f.inForeground = false; f.hasActiveAudioSession = true
    f.checkTasks()
    check(f.accountManager.storage.enabled, "active audio retains existing execution rights")
    f.hasActiveAudioSession = false
    let account = Account(id: 1)
    var tasks = AccountTasks(); tasks.backgroundLocation = true; tasks.isEmpty = false
    f.accountsAndTasks = [(account, true, tasks)]
    f.checkTasks()
    check(f.accountManager.storage.enabled, "active background location retains execution rights")
}

do {
    let f = WakeupFixture()
    let account = Account(id: 1)
    var tasks = AccountTasks(); tasks.isEmpty = false
    f.accountsAndTasks = [(account, true, tasks)]
    f.remainingTime = 5.0
    f.allowBackgroundTimeExtension(timeout: 2.0)
    flushMain()
    check(f.nextId == 101, "early deadline never renews a zero-budget task in the same allowance window")
    check(!f.accountManager.storage.enabled, "early deadline closes metadata despite pending work")
    check(f.ended.isEmpty, "early timer retains assertion until storage drains")
    f.allowBackgroundTimeExtensionDeadline = nil
    f.accountManager.storage.drain(); account.postbox.drain(); flushMain()
    check(f.ended == [101], "early deadline releases exactly one assertion after drain")
}
do {
    let f = WakeupFixture()
    let account = Account(id: 1)
    var tasks = AccountTasks(); tasks.isEmpty = false
    f.accountsAndTasks = [(account, true, tasks)]
    f.allowBackgroundTimeExtension(timeout: 2.0)
    f.checkTasks(); f.checkTasks()
    check(f.nextId == 101, "repeated checks within one second do not replace a live assertion")
    let firstId = f.nextId
    let started = CFAbsoluteTimeGetCurrent()
    f.expirations[firstId]?()
    check(CFAbsoluteTimeGetCurrent() - started < 0.8, "OS expiration is bounded when storage cannot drain")
    check(f.ended == [firstId], "OS expiration completes before returning")
    check(!f.accountManager.storage.enabled, "OS expiration disables new account locks")
    f.accountManager.storage.drain(); account.postbox.drain(); flushMain()
    check(f.ended == [firstId], "late drain cannot double-end an expired assertion")
    f.inForeground = true
    f.checkTasks()
    f.expirations[firstId]?()
    check(f.accountManager.storage.enabled, "stale expiration does not revoke a current foreground grant")
}
do {
    let f = WakeupFixture()
    let account = Account(id: 1)
    var tasks = AccountTasks(); tasks.isEmpty = false
    f.accountsAndTasks = [(account, true, tasks)]
    f.allowBackgroundTimeExtension(timeout: 2.0)
    let unlocked = Atomic<Int>(value: 0)
    let unlock: (StorageGate) -> Void = { storage in
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) {
            _ = unlocked.modify { $0 + 1 }
            storage.drain()
        }
    }
    f.accountManager.storage.onDisable = unlock
    account.postbox.onDisable = unlock
    f.remainingTime = 0.0
    f.expirations[f.nextId]?()
    check(unlocked.with { $0 } == 2, "short storage cleanup finishes before OS expiry returns even with a zero time estimate")
    check(f.ended == [101], "OS expiry ends once after the raw off-main barriers")
    flushMain()
}
do {
    let f = WakeupFixture()
    var first = 0, second = 0
    f.replaceCurrentExtensionWithExternalTime(completion: { first += 1 }, timeout: 30)
    f.replaceCurrentExtensionWithExternalTime(completion: { second += 1 }, timeout: 30)
    check(first == 1 && second == 0, "replacement releases only the old external completion")
    check(f.accountManager.storage.enabled, "replacement keeps metadata admitted under the new external grant")
}
do {
    let f = WakeupFixture()
    f.remainingTime = 5.0
    f.allowBackgroundTimeExtension(timeout: 2.0, extendNow: true)
    flushMain()
    check(f.nextId == 102, "explicit extension and wakeup each acquire only one assertion")
    check(!f.accountManager.storage.enabled, "explicit and wakeup early deadlines close account storage")
    check(!f.ended.contains(102), "the last assertion survives the explicit early timer until metadata drains")
    f.accountManager.storage.drain(); flushMain()
    check(f.ended.sorted() == [101, 102], "explicit and wakeup assertions each finish once")
    f.expirations[101]?(); f.expirations[102]?()
    check(f.ended.sorted() == [101, 102], "late explicit and wakeup expiry cannot double-end completed assertions")
}

for systemExpiry in [false, true] {
    let f = WakeupFixture()
    let account = Account(id: 1)
    var tasks = AccountTasks(); tasks.isEmpty = false
    f.accountsAndTasks = [(account, true, tasks)]
    f.remainingTime = systemExpiry ? 30.0 : 5.0
    f.allowBackgroundTimeExtension(timeout: 2.0)
    if systemExpiry { f.expirations[f.nextId]?() } else { flushMain() }
    f.accountManager.storage.drain(); account.postbox.drain(); flushMain()
    check(!f.accountManager.storage.enabled, "previous execution window is closed before a new reply event")
    let previousGrants = f.grantNames.count
    f.remainingTime = 30.0
    f.allowBackgroundTimeExtension(timeout: 2.0, extendNow: true)
    check(f.grantNames.count > previousGrants && f.grantNames[previousGrants] == "explicit-extension", "new quick-reply event requests a fresh grant after proactive or OS expiry")
    check(f.accountManager.storage.enabled && account.postbox.enabled, "new granted reply event admits both account metadata and message storage")
}
do {
    let f = WakeupFixture()
    let account = Account(id: 1)
    var tasks = AccountTasks(); tasks.isEmpty = false
    f.accountsAndTasks = [(account, true, tasks)]
    f.remainingTime = 5.0
    f.allowBackgroundTimeExtension(timeout: 2.0)
    flushMain()
    f.accountManager.storage.drain(); account.postbox.drain(); flushMain()
    f.grantsTime = false
    f.remainingTime = 30.0
    f.allowBackgroundTimeExtension(timeout: 2.0, extendNow: true)
    check(!f.accountManager.storage.enabled && !account.postbox.enabled, "a new reply event without a grant cannot reopen either storage gate")
}
do {
    let f = WakeupFixture()
    let account = Account(id: 1)
    var tasks = AccountTasks(); tasks.isEmpty = false
    f.accountsAndTasks = [(account, true, tasks)]
    f.remainingTime = 5.0
    f.allowBackgroundTimeExtension(timeout: 2.0)
    flushMain()
    f.accountManager.storage.drain(); account.postbox.drain(); flushMain()
    f.remainingTime = 30.0
    let previousGrants = f.grantNames.count
    f.allowBackgroundTimeExtension(timeout: 2.0)
    check(f.grantNames.count == previousGrants + 1, "new fetch or PushKit event rechecks pending work after the previous window expired")
    check(f.accountManager.storage.enabled && account.postbox.enabled, "new event can admit pending work with extendNow false after a successful grant")
}
do {
    let f = WakeupFixture()
    f.remainingTime = 0.0
    f.timeAfterGrant = 30.0
    f.allowBackgroundTimeExtension(timeout: 2.0, extendNow: true)
    flushMain()
    check(f.activeExplicitExtensionTask != nil, "explicit timer uses the refreshed post-grant time estimate")
    check(f.accountManager.storage.enabled, "stale pre-grant zero estimate cannot immediately end a newly granted reply task")
}
for expiredId in [101, 102] {
    let f = WakeupFixture()
    let account = Account(id: 1)
    var tasks = AccountTasks(); tasks.isEmpty = false
    f.accountsAndTasks = [(account, true, tasks)]
    f.allowBackgroundTimeExtension(timeout: 2.0, extendNow: true)
    f.expirations[expiredId]?()
    f.grantsTime = false
    f.allowBackgroundTimeExtension(timeout: 2.0, extendNow: true)
    check(!f.accountManager.storage.enabled, "new denied event cannot reuse an assertion from the expired window")
    check(f.ended == [expiredId], "denied fresh event retains the retired sibling until storage drains")
    f.accountManager.storage.drain(); account.postbox.drain(); flushMain()
    check(f.ended.sorted() == [101, 102], "retired sibling finishes exactly once after the denied-event barrier")
}
for expiredId in [101, 102] {
    let f = WakeupFixture()
    let account = Account(id: 1)
    var tasks = AccountTasks(); tasks.isEmpty = false
    f.accountsAndTasks = [(account, true, tasks)]
    f.allowBackgroundTimeExtension(timeout: 2.0, extendNow: true)
    f.expirations[expiredId]?()
    // Deliberately leave the old storage barriers pending until after the new grant.
    f.allowBackgroundTimeExtension(timeout: 2.0, extendNow: true)
    check(f.grantNames.count == 4 && f.grantNames[2] == "explicit-extension", "new granted event replaces either expired sibling order with fresh assertions")
    check(f.ended.sorted() == [101, 102], "a valid fresh grant lets both retired assertions complete before returning")
    f.expirations[101]?(); f.expirations[102]?()
    f.checkTasks()
    check(f.accountManager.storage.enabled && account.postbox.enabled, "late retired expiry cannot revoke the newly granted execution window")
    f.accountManager.storage.drain(); account.postbox.drain(); flushMain()
    check(f.ended.sorted() == [101, 102], "late old barriers do not double-end or end a fresh assertion")
}
for useExternalGrant in [false, true] {
    let f = WakeupFixture()
    let account = Account(id: 1)
    var tasks = AccountTasks(); tasks.isEmpty = false
    f.accountsAndTasks = [(account, true, tasks)]
    f.allowBackgroundTimeExtension(timeout: 2.0, extendNow: true)
    f.expirations[102]?()
    f.grantsTime = false
    f.allowBackgroundTimeExtension(timeout: 2.0, extendNow: true)
    // The old sibling's asynchronous drain is still pending at this next real event.
    f.grantsTime = true
    if useExternalGrant {
        f.replaceCurrentExtensionWithExternalTime(completion: {}, timeout: 30.0)
    } else {
        f.allowBackgroundTimeExtension(timeout: 2.0, extendNow: true)
    }
    f.expirations[101]?()
    if useExternalGrant {
        f.currentExternalCompletion?.1.invalidate()
        f.currentExternalCompletion = nil
        f.currentExternalCompletionValidationTimer?.invalidate()
        f.currentExternalCompletionValidationTimer = nil
    }
    f.checkTasks()
    check(f.accountManager.storage.enabled && account.postbox.enabled, "late retired expiry after denied then granted events cannot revoke the current window")
}
do {
    let f = WakeupFixture()
    let account = Account(id: 1)
    var tasks = AccountTasks(); tasks.isEmpty = false
    f.accountsAndTasks = [(account, true, tasks)]
    f.allowBackgroundTimeExtension(timeout: 2.0, extendNow: true)
    f.expirations[102]?()
    f.grantsTime = false
    f.replaceCurrentExtensionWithExternalTime(completion: {}, timeout: 30.0)
    check(f.accountManager.storage.enabled, "new external completion grants metadata work despite expired UIKit siblings")
    f.currentExternalCompletion?.1.invalidate()
    f.currentExternalCompletion = nil
    f.currentExternalCompletionValidationTimer?.invalidate()
    f.currentExternalCompletionValidationTimer = nil
    f.checkTasks()
    check(!f.accountManager.storage.enabled && !account.postbox.enabled, "after external completion ends an expired sibling cannot keep storage enabled")
}

do {
    let f = WakeupFixture()
    let account = Account(id: 1)
    var tasks = AccountTasks(); tasks.isEmpty = false
    f.accountsAndTasks = [(account, true, tasks)]
    f.remainingTime = 5.0
    f.allowBackgroundTimeExtension(timeout: 2.0)
    flushMain()
    f.accountManager.storage.drain(); account.postbox.drain(); flushMain()
    f.remainingTime = 30.0
    f.grantsTime = false
    f.allowBackgroundTimeExtension(timeout: 2.0)
    check(!f.accountManager.storage.enabled && !account.postbox.enabled, "first denied fetch event keeps both storage gates closed")
    let previousGrants = f.grantNames.count
    f.grantsTime = true
    // A second real PushKit/fetch event can arrive before either pending tasks or the
    // allowance deadline changes. It still needs its own immediate admission check.
    f.allowBackgroundTimeExtension(timeout: 2.0)
    check(f.grantNames.count == previousGrants + 1, "repeated allow(false) after denial retries a fresh grant with unchanged pending tasks")
    check(f.accountManager.storage.enabled && account.postbox.enabled, "successful second allow(false) admits both storage gates without a task-change signal")
}

if !wakeupFailures.isEmpty { print("\(wakeupFailures.count) wakeup failures"); exit(1) }
print("PASS: production wakeup transitions, external bootstrap and aggregate storage barriers")
