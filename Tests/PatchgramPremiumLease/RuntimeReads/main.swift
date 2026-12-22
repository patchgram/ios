import Foundation
import CryptoKit
import SwiftSignalKit

func expect(_ value: @autoclosure () -> Bool, _ message: String) {
    guard value() else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

let signingKey = Curve25519.Signing.PrivateKey()
let boot = PatchgramPremiumLeaseClock.bootIdentity!
let clock = Atomic<Double>(value: 101)
let mainReads = Atomic<Int>(value: 0)
let pauseNextRead = Atomic<Bool>(value: false)
let readStarted = DispatchSemaphore(value: 0)
let resumeRead = DispatchSemaphore(value: 0)
let directory = FileManager.default.temporaryDirectory.appendingPathComponent("patchgram-runtime-reads-" + UUID().uuidString)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: directory) }
let store = PatchgramPremiumLeaseStore(rootPath: directory.path, authenticationKey: Data(repeating: 4, count: 32), appGroupIdentifier: "pgreads", rootPublicKey: signingKey.publicKey.rawRepresentation, readData: { url in
    if Thread.isMainThread { let _ = mainReads.modify { $0 + 1 } }
    if pauseNextRead.swap(false) {
        readStarted.signal()
        resumeRead.wait()
    }
    return try Data(contentsOf: url)
})
func lease(id: String, start: Double, now: Double) -> PatchgramPremiumLease {
    let claims: [String: Any] = ["iss": "patchgram", "sub": "42", "deviceSessionId": "session", "iat": 1000, "exp": 1120]
    let encoded = try! JSONSerialization.data(withJSONObject: claims).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    let payload = String(data: try! JSONSerialization.data(withJSONObject: ["premium": ["active": true], "token": "e30.\(encoded).sig"]), encoding: .utf8)!
    let path = PatchgramConst.Premium.sessionPathPrefix + "session/refresh"
    let canonical = ["PATCHGRAM_PREMIUM_RESPONSE_V1", "POST", path, id, payload].joined(separator: "\n")
    let response = try! JSONSerialization.data(withJSONObject: ["requestId": id, "payload": payload, "signature": signingKey.signature(for: Data(canonical.utf8)).base64EncodedString()])
    return PatchgramPremiumLease.verified(responseData: response, requestId: id, method: "POST", path: path, sessionId: "session", requestStartedAt: start, now: now, bootIdentity: boot, rootPublicKey: signingKey.publicKey.rawRepresentation)!
}
expect(store.beginSession(now: 90, bootIdentity: boot), "cold bootstrap")
defer { store.endSession() }
expect(store.save(lease(id: "initial", start: 100, now: 101), now: 101, bootIdentity: boot), "signed fixture")
PatchgramRuntime.configurePremiumLeaseStore(store: store, allowCachedLease: true, clock: { clock.with { $0 } }, authenticationKey: Data(repeating: 4, count: 32))
let _ = mainReads.swap(0)
let started = ProcessInfo.processInfo.systemUptime
for _ in 0..<5000 {
    expect(PatchgramRuntime.hasPremiumFeature(.extended), "valid UI flag")
    expect(PatchgramRuntime.currentPremiumLeaseDeadline == 220, "fixed deadline")
}
let elapsed = ProcessInfo.processInfo.systemUptime - started
let access = PatchgramRuntime.premiumAccessSignal.start()
let deadline = PatchgramRuntime.premiumLeaseDeadlineSignal.start()
access.dispose()
deadline.dispose()
expect(mainReads.with { $0 } == 0, "UI flag/deadline/signal reads must not read lease files (saw \(mainReads.with { $0 }))")
print("10,000 UI gate/deadline reads: \(elapsed) seconds, zero file reads")

// Hold real storage validation in a background read. UI gates must keep working, including
// exact expiry, without waiting for that read or for the main run loop to process a timer.
let _ = pauseNextRead.swap(true)
let validationEnded = DispatchSemaphore(value: 0)
DispatchQueue.global().async {
    PatchgramRuntime.revalidatePremiumLease()
    validationEnded.signal()
}
expect(readStarted.wait(timeout: .now() + 2) == .success, "background storage read started")
DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { resumeRead.signal() }
let blockedReadStarted = ProcessInfo.processInfo.systemUptime
expect(PatchgramRuntime.premiumActive, "verified access during slow storage read")
let _ = clock.swap(220)
expect(!PatchgramRuntime.premiumActive && PatchgramRuntime.currentPremiumLeaseDeadline == nil, "exact expiry during slow storage read")
expect(ProcessInfo.processInfo.systemUptime - blockedReadStarted < 0.2, "UI gates must not wait for storage validation's lock")
expect(validationEnded.wait(timeout: .now() + 2) == .success, "background validation completes")
expect(!PatchgramRuntime.premiumActive, "a read started before expiry cannot restore expired access")

let _ = clock.swap(221)
expect(store.save(lease(id: "renewal", start: 219, now: 221), now: 221, bootIdentity: boot), "fresh evidence after natural expiry")
PatchgramRuntime.revalidatePremiumLease()
expect(PatchgramRuntime.premiumActive, "explicit validation accepts a renewal")
let accessReady = DispatchSemaphore(value: 0)
let readyObserver = PatchgramRuntime.premiumAccessSignal.start(next: { if $0 { accessReady.signal() } })
expect(accessReady.wait(timeout: .now() + 2) == .success, "renewal notification delivered")
readyObserver.dispose()
let ended = DispatchSemaphore(value: 0)
let observer = PatchgramRuntime.premiumAccessSignal.start(next: { if !$0 { ended.signal() } })
expect(store.revoke(now: 222, bootIdentity: boot), "external revocation")
let _ = clock.swap(223)
expect(ended.wait(timeout: .now() + 2) == .success, "background poll publishes revocation with main blocked")
expect(!PatchgramRuntime.premiumActive, "revoked snapshot no longer authorizes UI or operations")
observer.dispose()
print("Slow-storage isolation, exact expiry, renewal and external revocation passed")

// The app mirrors these preferences on every settings emission. Reassigning the same
// values must not rebuild the global theme and invalidate unrelated settings rows.
RunLoop.main.run(until: Date().addingTimeInterval(0.1))
let refreshes = Atomic<Int>(value: 0)
let refreshObserver = PatchgramRuntime.interfaceRefreshVersion.start(next: { _ in
    let _ = refreshes.modify { $0 + 1 }
})
let initialRefreshes = refreshes.with { $0 }
for _ in 0..<20 {
    PatchgramRuntime.alwaysOffline = false
    PatchgramRuntime.saveDeletedMessages = false
}
RunLoop.main.run(until: Date().addingTimeInterval(0.1))
expect(refreshes.with { $0 } == initialRefreshes, "unchanged settings must not trigger global theme refreshes")
refreshObserver.dispose()
print("Repeated settings assignments do not refresh the global theme")

// Renewing the same capabilities must update native deadlines without replacing the theme.
let _ = clock.swap(225)
expect(store.save(lease(id: "ui-initial", start: 224, now: 225), now: 225, bootIdentity: boot), "UI initial grant")
PatchgramRuntime.revalidatePremiumLease()
RunLoop.main.run(until: Date().addingTimeInterval(0.1))
let renewalRefreshes = Atomic<Int>(value: 0)
let renewalObserver = PatchgramRuntime.interfaceRefreshVersion.start(next: { _ in
    let _ = renewalRefreshes.modify { $0 + 1 }
})
let renewalBaseline = renewalRefreshes.with { $0 }
for i in 0..<10 {
    let now = 227.0 + Double(i)
    let _ = clock.swap(now)
    expect(store.save(lease(id: "ui-renewal-\(i)", start: now - 1, now: now), now: now, bootIdentity: boot), "UI renewal saved")
    PatchgramRuntime.revalidatePremiumLease()
    RunLoop.main.run(until: Date().addingTimeInterval(0.02))
}
RunLoop.main.run(until: Date().addingTimeInterval(0.1))
expect(PatchgramRuntime.currentPremiumLeaseDeadline == 355, "renewals still advance the verified deadline")
expect(renewalRefreshes.with { $0 } == renewalBaseline, "active-to-active renewals must not rebuild the global theme")
PatchgramRuntime.clearPremiumAccess()
RunLoop.main.run(until: Date().addingTimeInterval(0.1))
expect(renewalRefreshes.with { $0 } == renewalBaseline + 1, "revocation must refresh gated UI")
for _ in 0..<5 { PatchgramRuntime.clearPremiumAccess() }
RunLoop.main.run(until: Date().addingTimeInterval(0.1))
expect(renewalRefreshes.with { $0 } == renewalBaseline + 1, "repeated revocation must not rebuild unchanged UI")
renewalObserver.dispose()
print("Lease renewal updates deadlines without rebuilding unchanged UI; revocation refreshes once")

// Unconfigured Appearance and the message menu must share one default order.
let available: [MessageReaction.Reaction] = [.stars] + (1...10).map { .builtin("reaction-\($0)") }
PatchgramRuntime.suggestReactions = []
expect(PatchgramRuntime.effectiveSuggestedReactionValues(available: available) == Array(available.dropFirst().prefix(7)), "unconfigured suggested reactions match preview defaults and exclude paid reactions")
PatchgramRuntime.suggestReactions = ["custom:123", "reaction-8"]
expect(PatchgramRuntime.effectiveSuggestedReactionValues(available: available) == [.custom(123), .builtin("reaction-8")], "stored custom reactions retain their explicit order")
PatchgramRuntime.suggestReactions = []
expect(PatchgramRuntime.effectiveSuggestedReactionValues(available: []) == [], "unloaded available reactions remain empty")
print("Suggested reaction defaults, paid exclusion and custom order passed")

// The settings mirror writes these on the main queue while sync, uploads and the recorder read them on their own
// queues. Unguarded, a reader could retain storage the writer was releasing.
let raceEnd = Date().addingTimeInterval(1.0)
let readers = DispatchGroup()
for _ in 0 ..< 4 {
    DispatchQueue.global().async(group: readers) {
        while Date() < raceEnd {
            for _ in 0 ..< 200 {
                let _ = PatchgramRuntime.disableReadMessagesExceptions.contains(7)
                let _ = PatchgramRuntime.disableWritingStatusExceptions.contains(7)
                let _ = PatchgramRuntime.suggestReactions.first
                let _ = PatchgramRuntime.voiceOriginTargetId.count
                let _ = PatchgramRuntime.roundVideoOriginTargetId.count
            }
        }
    }
}
var raceStep: Int64 = 0
while Date() < raceEnd {
    raceStep += 1
    PatchgramRuntime.disableReadMessagesExceptions = Set(raceStep ..< raceStep + 8)
    PatchgramRuntime.disableWritingStatusExceptions = Set(raceStep ..< raceStep + 8)
    PatchgramRuntime.suggestReactions = ["custom:\(raceStep)", "a reaction stored on the heap"]
    PatchgramRuntime.voiceOriginTargetId = "a voice origin on the heap \(raceStep)"
    PatchgramRuntime.roundVideoOriginTargetId = "a round video origin on the heap \(raceStep)"
}
readers.wait()
PatchgramRuntime.disableReadMessagesExceptions = [1, 2]
expect(PatchgramRuntime.disableReadMessagesExceptions == [1, 2], "the last write is read back")
print("Mirrored collections survive concurrent readers")
