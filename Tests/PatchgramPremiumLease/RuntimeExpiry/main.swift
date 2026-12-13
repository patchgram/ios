import Foundation
import CryptoKit
import SwiftSignalKit

func expect(_ value: @autoclosure () -> Bool, _ message: String) { guard value() else { fatalError(message) } }
let root = Curve25519.Signing.PrivateKey()
let boot = PatchgramPremiumLeaseClock.bootIdentity!
let currentTime = Atomic<Double>(value: 101)
let directory = FileManager.default.temporaryDirectory.appendingPathComponent("patchgram-runtime-expiry-" + UUID().uuidString)
try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: directory) }
let store = PatchgramPremiumLeaseStore(rootPath: directory.path, authenticationKey: Data(repeating: 4, count: 32), appGroupIdentifier: "pgtests", rootPublicKey: root.publicKey.rawRepresentation)
func lease(id: String, start: Double, now: Double) -> PatchgramPremiumLease {
    let claims: [String: Any] = ["iss": "patchgram", "sub": "42", "deviceSessionId": "session", "iat": 1000, "exp": 1120]
    let encoded = try! JSONSerialization.data(withJSONObject: claims).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    let payload = String(data: try! JSONSerialization.data(withJSONObject: ["premium": ["active": true], "token": "e30.\(encoded).sig"]), encoding: .utf8)!
    let path = PatchgramConst.Premium.sessionPathPrefix + "session/refresh"
    let canonical = ["PATCHGRAM_PREMIUM_RESPONSE_V1", "POST", path, id, payload].joined(separator: "\n")
    let response = try! JSONSerialization.data(withJSONObject: ["requestId": id, "payload": payload, "signature": root.signature(for: Data(canonical.utf8)).base64EncodedString()])
    return PatchgramPremiumLease.verified(responseData: response, requestId: id, method: "POST", path: path, sessionId: "session", requestStartedAt: start, now: now, bootIdentity: boot, rootPublicKey: root.publicKey.rawRepresentation)!
}
expect(store.beginSession(now: 90, bootIdentity: boot), "runtime store cold bootstrap")
defer { store.endSession() }
expect(store.save(lease(id: "initial", start: 100, now: 101), now: 101, bootIdentity: boot), "initial signed fixture accepted")
PatchgramRuntime.configurePremiumLeaseStore(store: store, allowCachedLease: true, clock: { currentTime.with { $0 } })
PatchgramRuntime.alwaysOffline = true
PatchgramRuntime.saveDeletedMessages = true
expect(PatchgramRuntime.alwaysOffline, "actual runtime starts with verified preference")
let initialOfflineReady = DispatchSemaphore(value: 0)
let initialRetentionReady = DispatchSemaphore(value: 0)
let initialOfflineObserver = PatchgramRuntime.alwaysOfflineSignal.start(next: { active in if active { initialOfflineReady.signal() } })
let initialRetentionObserver = PatchgramRuntime.saveDeletedMessagesSignal.start(next: { active in if active { initialRetentionReady.signal() } })
expect(initialOfflineReady.wait(timeout: .now() + 2) == .success, "presence initially effective")
expect(initialRetentionReady.wait(timeout: .now() + 2) == .success, "retention initially effective")
initialOfflineObserver.dispose()
initialRetentionObserver.dispose()
let offlineEnded = DispatchSemaphore(value: 0)
let retentionEnded = DispatchSemaphore(value: 0)
let offlineObserver = PatchgramRuntime.alwaysOfflineSignal.start(next: { active in if !active { offlineEnded.signal() } })
let retentionObserver = PatchgramRuntime.saveDeletedMessagesSignal.start(next: { active in if !active { retentionEnded.signal() } })
DispatchQueue.global(qos: .userInitiated).async {
    let _ = currentTime.swap(220)
    // Do not call a gate or revalidate: the real recurring runtime timer must notice
    // the controlled continuous-clock deadline and notify existing consumers itself.
}
// This is the process main thread. Neither UI dispatch nor a run loop is serviced while
// waiting; signals must reach existing background consumers independently of main.
expect(offlineEnded.wait(timeout: .now() + 2) == .success, "presence clears at deadline while main queue is blocked")
expect(retentionEnded.wait(timeout: .now() + 2) == .success, "retention clears at deadline while main queue is blocked")
offlineObserver.dispose()
retentionObserver.dispose()
let _ = currentTime.swap(221)
expect(store.save(lease(id: "renewal", start: 219, now: 221), now: 221, bootIdentity: boot), "renewal started before natural expiry may arrive after expiry")
PatchgramRuntime.revalidatePremiumLease()
expect(PatchgramRuntime.currentPremiumLeaseDeadline == 339, "actual runtime accepts renewal on its original anchor")
expect(PatchgramRuntime.alwaysOffline && PatchgramRuntime.saveDeletedMessages, "stored preferences survive natural expiry")
let accessReady = DispatchSemaphore(value: 0)
let accessObserver = PatchgramRuntime.premiumAccessSignal.start(next: { active in if active { accessReady.signal() } })
expect(accessReady.wait(timeout: .now() + 2) == .success, "renewal access notification ready")
accessObserver.dispose()
let scope = PatchgramPremiumOperationScope()
let fetchDisposed = DispatchSemaphore(value: 0)
let delivered = Atomic<Int>(value: 0)
let upstream = Signal<Int, NoError> { subscriber in
    subscriber.putNext(1)
    return ActionDisposable { fetchDisposed.signal() }
}
scope.add(upstream.start(next: { _ in let _ = delivered.modify { $0 + 1 } }))
expect(delivered.with { $0 } == 1 && !scope.isCancelled, "streaming upstream starts within verified scope")
DispatchQueue.global(qos: .userInitiated).async {
    let _ = currentTime.swap(339)
    PatchgramRuntime.revalidatePremiumLease()
}
expect(fetchDisposed.wait(timeout: .now() + 2) == .success, "upstream fetch is disposed at expiry while main is blocked")
expect(scope.isCancelled, "operation cancellation is sticky")
let lateDisposed = DispatchSemaphore(value: 0)
scope.add(ActionDisposable { lateDisposed.signal() })
expect(lateDisposed.wait(timeout: .now() + 1) == .success, "registration racing expiry is immediately disposed")
let _ = currentTime.swap(341)
expect(store.save(lease(id: "later-session", start: 340, now: 341), now: 341, bootIdentity: boot), "later grant accepted")
PatchgramRuntime.revalidatePremiumLease()
expect(PatchgramRuntime.premiumActive && scope.isCancelled, "renewal cannot revive cancelled export or allow its commit")
let _ = currentTime.swap(350)
PatchgramRuntime.clearPremiumAccess()
expect(!store.save(lease(id: "revoked-request", start: 345, now: 351), now: 351, bootIdentity: boot), "explicit clear rejects pre-revocation response")
expect(!PatchgramRuntime.premiumActive, "explicit clear remains closed")
print("Actual runtime blocked-main presence/retention/export and natural-expiry-versus-revoke tests passed")
