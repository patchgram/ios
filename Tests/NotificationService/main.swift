var failures: [String] = []
var assertions = 0
func check(_ ok: @autoclosure () -> Bool, _ message: String) {
    assertions += 1
    if !ok() { failures.append(message); print("FAIL: \(message)") }
}
func request(_ id: String, _ body: String) -> UNNotificationRequest {
    let content = UNMutableNotificationContent()
    content.body = body
    return UNNotificationRequest(identifier: id, content: content, trigger: nil)
}

// The original owner retains the previous request's decrypted content indefinitely.
do {
    let service = NotificationService()
    var first: [String] = []
    var second: [String] = []
    service.didReceive(request("one", "first encrypted preview")) { first.append($0.body) }
    let old = NotificationServiceHandler.handlers.last!
    var decrypted = NotificationContent(isLockedMessage: nil)
    decrypted.body = "first decrypted message"
    old.update(decrypted)
    old.complete()
    Queue.flush()
    service.didReceive(request("two", "second original preview")) { second.append($0.body) }
    service.serviceExtensionTimeWillExpire()
    check(first == ["first decrypted message"], "first request renders once")
    check(second == ["second original preview"], "expiry on a reused extension must preserve the second original")
}

// A callback retained by old asynchronous work must never complete the next request.
do {
    let service = NotificationService()
    var first: [String] = []
    var second: [String] = []
    service.didReceive(request("old", "old original")) { first.append($0.body) }
    let old = NotificationServiceHandler.handlers.last!
    service.serviceExtensionTimeWillExpire()
    service.didReceive(request("new", "new original")) { second.append($0.body) }
    let current = NotificationServiceHandler.handlers.last!
    var late = NotificationContent(isLockedMessage: nil)
    late.body = "late stale preview"
    old.update(late)
    old.complete()
    Queue.flush()
    check(second.isEmpty, "late completion must not consume the new handler")
    current.complete()
    Queue.flush()
    check(first == ["old original"], "expiry completes the old request only once")
    check(second == ["new original"], "new request keeps its own original after stale update")
}

// Empty or media-only content is not evidence that an encrypted push is a service event.
do {
    let unknown = NotificationContent(isLockedMessage: nil).generate()
    check(unknown.userInfo[PatchgramRuntime.hiddenNotificationUserInfoKey] == nil, "unclassified empty content must not be marked for deletion")
}

// Failure keeps the original object and all notification routing metadata unless locked.
do {
    let original = UNMutableNotificationContent()
    original.title = "Secret sender"
    original.subtitle = "Secret chat"
    original.body = "Secret message"
    original.userInfo = ["accountId": "42", "msg_id": "99"]
    original.badge = 3
    original.threadIdentifier = "thread"
    let unlocked = patchgramNotificationFallback(original, lockedMessage: nil)
    check(unlocked === original, "unlocked failure must preserve complete original content")
    let locked = patchgramNotificationFallback(original, lockedMessage: "Locked preview")
    check(locked.title.isEmpty && locked.subtitle.isEmpty && locked.body == "Locked preview", "locked fallback must not leak sender/chat/message")
    check(locked.attachments.isEmpty, "locked fallback must not expose media")
    check(locked.userInfo["accountId"] as? String == "42" && locked.badge == 3, "locked fallback preserves account routing and badge")
}

do {
    let suppressed = NotificationContent.suppressed.generate()
    check(suppressed.userInfo[PatchgramRuntime.hiddenNotificationUserInfoKey] as? Bool == true, "confirmed suppression is marked for cleanup")
    check(!suppressed.body.isEmpty && suppressed.sound == nil, "suppressed content has no alert sound and does not trigger empty-content fallback")
    var message = NotificationContent(isLockedMessage: nil)
    message.body = "A real message"
    check(message.generate().body == "A real message", "real messages remain visible")
    message.body = ""
    message.title = "Photo"
    check(message.generate().userInfo[PatchgramRuntime.hiddenNotificationUserInfoKey] == nil, "a blank caption must not classify media as a service event")
}

// Unprocessed failures preserve the original preview, including failure to initialize the handler.
do {
    let service = NotificationService()
    var values: [String] = []
    service.didReceive(request("failed", "original on key/decryption failure")) { values.append($0.body) }
    let handler = NotificationServiceHandler.handlers.last!
    handler.update(NotificationContent(isLockedMessage: nil))
    handler.complete()
    Queue.flush()
    check(values == ["original on key/decryption failure"], "empty processing failure retains original preview")
    NotificationServiceHandler.declineInitialization = true
    testLockedMessage = "Locked preview"
    service.didReceive(request("locked", "private original")) { values.append($0.body) }
    Queue.flush()
    service.serviceExtensionTimeWillExpire()
    check(values == ["original on key/decryption failure", "Locked preview"], "declined initialization uses lock-safe fallback exactly once")
    NotificationServiceHandler.declineInitialization = false
    testLockedMessage = nil
}

do {
    var content = NotificationContent(isLockedMessage: "Locked preview")
    content.title = "Secret sender"
    content.subtitle = "Secret chat"
    content.body = "Secret content"
    let rendered = content.generate()
    check(rendered.title.isEmpty && rendered.subtitle.isEmpty && rendered.body == "Locked preview", "processed locked content also removes private sender and text")
}

// Exercise actual atomic ownership under completion/expiry races.
do {
    let lock = NSLock()
    var values: [String] = []
    let request = PatchgramNotificationRequest(initial: "fallback") { value in
        lock.lock(); values.append(value); lock.unlock()
    }
    request.update { "processed" }
    DispatchQueue.concurrentPerform(iterations: 100) { _ in request.complete() }
    request.update { "late" }
    request.complete()
    check(values == ["processed"], "100 concurrent completion/expiry attempts deliver exactly once")
}

// The next pass must catch the current service card after it becomes delivered, without polling forever.
do {
    var delivered: [(identifier: String, isHidden: Bool)] = [("real photo", false), ("earlier service", true)]
    var scheduled: [() -> Void] = []
    var fetches = 0
    let cleanup = PatchgramNotificationCleanup(fetch: { completion in
        fetches += 1
        completion(delivered)
    }, remove: { identifiers in
        delivered.removeAll { identifiers.contains($0.identifier) }
    }, schedule: { _, body in scheduled.append(body) })
    cleanup.requestCleanup()
    delivered.append(("current service", true))
    var limit = 10
    while !scheduled.isEmpty && limit > 0 { limit -= 1; scheduled.removeFirst()() }
    check(delivered.map { $0.identifier } == ["real photo"], "bounded cleanup catches a newly delivered final service card and preserves media")
    check(scheduled.isEmpty && fetches <= 3, "cleanup stops after a finite burst")
    check(!PatchgramNotificationCleanup.isHidden(["patchgram.hiddenNotification": false]), "false marker is not authorization to delete")
    check(!PatchgramNotificationCleanup.isHidden(["patchgram.hiddenNotification": "unknown"]), "unknown marker is not authorization to delete")
}

// A push received while an older snapshot is in flight must force a fresh snapshot.
do {
    var callback: (([(identifier: String, isHidden: Bool)]) -> Void)?
    var fetches = 0
    var scheduled: [() -> Void] = []
    let cleanup = PatchgramNotificationCleanup(fetch: { completion in
        fetches += 1; callback = completion
    }, remove: { _ in }, schedule: { _, body in scheduled.append(body) })
    cleanup.requestCleanup()
    let earlier = callback!
    cleanup.requestCleanup()
    check(fetches == 1, "overlapping cleanup requests coalesce while snapshot is in flight")
    earlier([])
    check(fetches == 2, "last event during an in-flight snapshot gets a fresh pass")
    callback?([])
    var limit = 10
    while !scheduled.isEmpty && limit > 0 {
        limit -= 1; scheduled.removeFirst()(); callback?([])
    }
    check(scheduled.isEmpty && limit > 0, "overlapping cleanup eventually drains")
}

// A read/duplicate suppression can be followed by body reconstruction in the polling pipeline.
// It must return before UIKit/Intents can attach private attributed text to the placeholder.
do {
    var content = NotificationContent.suppressed
    content.title = "Reconstructed sender"
    content.body = "Reconstructed private emoji text"
    content.resolvedEmojiFiles = [1: "/test/emoji"]
    content.badge = 7
    content.userInfo = ["accountId": "42", "peerId": "99"]
    let before = testEnrichmentCalls
    let rendered = content.generate()
    check(testEnrichmentCalls == before, "suppression must return before enrichment runs")
    check(rendered.value(forKey: "attributedBody") == nil, "suppression must never retain reconstructed attributed text")
    check(rendered.badge == 7 && rendered.userInfo["accountId"] as? String == "42", "early suppression preserves badge and routing metadata")
    check(PatchgramNotificationCleanup.isHidden(rendered.userInfo), "early suppression retains the cleanup marker")

    var real = NotificationContent(isLockedMessage: nil)
    real.body = "Visible emoji text"
    real.resolvedEmojiFiles = [1: "/test/emoji"]
    let beforeReal = testEnrichmentCalls
    let visible = real.generate()
    check(testEnrichmentCalls == beforeReal + 1 && (visible.value(forKey: "attributedBody") as? NSAttributedString)?.string == "Visible emoji text", "real messages still reach attributed enrichment")
}

if !failures.isEmpty { exit(1) }
print("NotificationService: \(assertions) assertions passed")
