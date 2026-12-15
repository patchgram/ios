import Foundation
import CryptoKit
import Darwin

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fatalError(message) }
}
expect(PatchgramPremiumLeaseClock.deadline(requestStartedAt: 100, issuedAt: 1000, expiresAt: 1120, now: 219) == 220, "119 seconds remains valid")
expect(PatchgramPremiumLeaseClock.deadline(requestStartedAt: 100, issuedAt: 1000, expiresAt: 1120, now: 220) == nil, "120 seconds expires")
expect(PatchgramPremiumLeaseClock.deadline(requestStartedAt: 100, issuedAt: 1000, expiresAt: 9999, now: 219) == 220, "server cannot exceed 120 seconds")
expect(PatchgramPremiumLeaseClock.deadline(requestStartedAt: 100, issuedAt: 1000, expiresAt: 1005, now: 106) == nil, "short subscription expiry")
expect(PatchgramPremiumLeaseClock.deadline(requestStartedAt: 100, issuedAt: 1000, expiresAt: 1120, now: 500) == nil, "sleep counts")
expect(PatchgramPremiumLeaseClock.deadline(requestStartedAt: 100, issuedAt: 1000, expiresAt: 1120, now: 99) == nil, "monotonic rollback fails closed")
expect(PatchgramPremiumLeaseClock.deadline(requestStartedAt: .nan, issuedAt: 1000, expiresAt: 1120, now: 101) == nil, "NaN rejected")
print("Lease boundary tests passed")
PatchgramRuntime.alwaysOffline = true
PatchgramRuntime.saveDeletedMessages = true
PatchgramRuntime.saveEditHistory = true
PatchgramRuntime.hideBlockedMessages = true
PatchgramRuntime.clearPremiumAccess(leasePending: true)
expect(!PatchgramRuntime.alwaysOffline, "pending never authorizes always offline")
expect(!PatchgramRuntime.saveDeletedMessages, "pending never authorizes saving deleted messages")
expect(!PatchgramRuntime.saveEditHistory, "pending never authorizes edit history")
expect(!PatchgramRuntime.hideBlockedMessages, "pending never authorizes hiding blocked messages")
print("Pending gates passed")

let signingKey = Curve25519.Signing.PrivateKey()
let testRoot = signingKey.publicKey.rawRepresentation
let fixturePath = PatchgramConst.Premium.sessionPathPrefix + "session-1/refresh"
func base64URL(_ data: Data) -> String { data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
func fixture(requestId: String = "request-1", path: String = fixturePath, claimsOverrides: [String: Any] = [:], payloadOverrides: [String: Any] = [:], key: Curve25519.Signing.PrivateKey = signingKey) -> Data {
    var claims: [String: Any] = ["iss": "patchgram", "sub": "42", "deviceSessionId": "session-1", "iat": 1000, "exp": 1120]
    claims.merge(claimsOverrides, uniquingKeysWith: { _, new in new })
    let token = "e30." + base64URL(try! JSONSerialization.data(withJSONObject: claims)) + ".signature"
    var body: [String: Any] = ["token": token, "premium": ["active": true, "expiresAt": "2099-01-01T00:00:00Z"]]
    body.merge(payloadOverrides, uniquingKeysWith: { _, new in new })
    let payload = String(data: try! JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]), encoding: .utf8)!
    let message = ["PATCHGRAM_PREMIUM_RESPONSE_V1", "POST", path, requestId, payload].joined(separator: "\n")
    let signature = try! key.signature(for: Data(message.utf8))
    return try! JSONSerialization.data(withJSONObject: ["requestId": requestId, "payload": payload, "signature": signature.base64EncodedString()])
}
func verify(_ data: Data, requestId: String = "request-1", path: String = fixturePath, sessionId: String? = "session-1", start: Double = 100, now: Double = 101, root: Data = testRoot) -> PatchgramPremiumLease? {
    PatchgramPremiumLease.verified(responseData: data, requestId: requestId, method: "POST", path: path, sessionId: sessionId, requestStartedAt: start, now: now, bootIdentity: "boot-A", rootPublicKey: root)
}
let response = fixture()
let lease = verify(response)!
expect(lease.deadline == 220, "network time cannot add to deadline")
expect(lease.isValid(now: 219, bootIdentity: "boot-A", rootPublicKey: testRoot), "valid signed lease at 119 seconds")
expect(!lease.isValid(now: 220, bootIdentity: "boot-A", rootPublicKey: testRoot), "expired signed lease at 120 seconds")
expect(!lease.isValid(now: 100, bootIdentity: "boot-B", rootPublicKey: testRoot), "reboot invalidates saved monotonic anchor")
expect(!lease.isValid(now: 99, bootIdentity: "boot-A", rootPublicKey: testRoot), "monotonic rollback rejected")
expect(verify(response, now: 220) == nil, "delayed response never revives expired access")
expect(verify(response, requestId: "other-request") == nil, "signed request binding")
expect(verify(response, path: PatchgramConst.Premium.sessionPathPrefix + "other/refresh") == nil, "signed path binding")
expect(verify(response, sessionId: "other-session") == nil, "signed device session binding")
expect(verify(response, root: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation) == nil, "wrong root rejected")
expect(verify(fixture(claimsOverrides: ["iat": true])) == nil, "boolean iat rejected")
expect(verify(fixture(claimsOverrides: ["exp": "1120"])) == nil, "string expiry rejected")
expect(verify(fixture(claimsOverrides: ["iat": 1120])) == nil, "zero-duration claims rejected")
expect(verify(fixture(claimsOverrides: ["iss": "other"])) == nil, "wrong issuer rejected")
expect(verify(fixture(claimsOverrides: ["sub": "not-a-number"])) == nil, "invalid account rejected")
expect(verify(fixture(payloadOverrides: ["premium": ["active": false]])) == nil, "inactive signed status rejected")
expect(verify(fixture(claimsOverrides: ["exp": 9999]))?.deadline == 220, "signed excessive TTL locally capped")
let shortLease = verify(fixture(claimsOverrides: ["exp": 1010]))!
expect(shortLease.deadline == 110, "short server lease preserved")
var alteredWrapper = try! JSONSerialization.jsonObject(with: response) as! [String: Any]
alteredWrapper["payload"] = (alteredWrapper["payload"] as! String) + " "
expect(verify(try! JSONSerialization.data(withJSONObject: alteredWrapper)) == nil, "unsigned payload mutation rejected")
alteredWrapper = try! JSONSerialization.jsonObject(with: response) as! [String: Any]
alteredWrapper["signature"] = Data(repeating: 0, count: 64).base64EncodedString()
expect(verify(try! JSONSerialization.data(withJSONObject: alteredWrapper)) == nil, "invalid signature rejected")
let pollPath = PatchgramConst.Premium.challengePathPrefix + "challenge-1/poll"
let pollResponse = fixture(path: pollPath, payloadOverrides: ["status": "bound", "challengeId": "challenge-1"])
expect(verify(pollResponse, path: pollPath, sessionId: nil) != nil, "bound activation poll can infer signed session")
expect(verify(fixture(path: pollPath, payloadOverrides: ["status": "pending", "challengeId": "challenge-1"]), path: pollPath) == nil, "pending poll cannot authorize")
expect(verify(fixture(path: pollPath, payloadOverrides: ["status": "bound", "challengeId": "other"]), path: pollPath) == nil, "cross-challenge poll rejected")
let arbitraryPath = PatchgramConst.Premium.sessionPathPrefix + "session-1/attest/repair"
expect(verify(fixture(path: arbitraryPath), path: arbitraryPath) == nil, "repair and other routes never grant")
print("Signed response adversarial tests passed")

let directory = FileManager.default.temporaryDirectory.appendingPathComponent("patchgram-lease-" + UUID().uuidString)
try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: directory) }
let authKey = Data(repeating: 7, count: 32)
let appStore = PatchgramPremiumLeaseStore(rootPath: directory.path, authenticationKey: authKey, appGroupIdentifier: "pgtests", rootPublicKey: testRoot)
let extensionStore = PatchgramPremiumLeaseStore(rootPath: directory.path, authenticationKey: authKey, appGroupIdentifier: "pgtests", rootPublicKey: testRoot)
expect(extensionStore.load(now: 101, bootIdentity: "boot-A") == nil, "no cache is unauthorized")
expect(appStore.beginSession(now: 90, bootIdentity: "boot-A"), "main bootstraps a fresh kernel epoch")
defer { appStore.endSession() }
expect(appStore.save(lease, now: 101, bootIdentity: "boot-A"), "save original signed evidence")
expect(extensionStore.load(now: 219, bootIdentity: "boot-A")?.deadline == 220, "extension reads fixed deadline")
expect(extensionStore.load(now: 219.999, bootIdentity: "boot-A")?.deadline == 220, "repeated read cannot extend lease")
expect(extensionStore.load(now: 220, bootIdentity: "boot-A") == nil, "extension exact expiration")
expect(extensionStore.load(now: 101, bootIdentity: "boot-B") == nil, "extension reboot rejection")
let wrongKeyStore = PatchgramPremiumLeaseStore(rootPath: directory.path, authenticationKey: Data(repeating: 8, count: 32), appGroupIdentifier: "pgtests", rootPublicKey: testRoot)
expect(wrongKeyStore.load(now: 101, bootIdentity: "boot-A") == nil, "wrong shared DB key rejected")
let wrongRootStore = PatchgramPremiumLeaseStore(rootPath: directory.path, authenticationKey: authKey, appGroupIdentifier: "pgtests", rootPublicKey: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation)
expect(wrongRootStore.load(now: 101, bootIdentity: "boot-A") == nil, "shared MAC cannot substitute for server evidence")
expect(!appStore.save(lease, now: 102, bootIdentity: "boot-A"), "same response never renews")
let later = verify(fixture(requestId: "request-2"), requestId: "request-2", start: 105, now: 106)!
expect(appStore.save(later, now: 106, bootIdentity: "boot-A"), "newer response replaces lease")
expect(!appStore.save(lease, now: 107, bootIdentity: "boot-A"), "earlier response cannot replace newer grant")
expect(extensionStore.load(now: 107, bootIdentity: "boot-A")?.requestId == "request-2", "existing extension observes new evidence")
expect(appStore.revoke(now: 108, bootIdentity: "boot-A"), "logout/deactivation revokes shared evidence")
expect(extensionStore.load(now: 109, bootIdentity: "boot-A") == nil, "live extension holding old lease observes revocation")
expect(!appStore.save(later, now: 110, bootIdentity: "boot-A"), "in-flight response predating revoke cannot resurrect access")
let fresh = verify(fixture(requestId: "request-3"), requestId: "request-3", start: 111, now: 112)!
expect(appStore.save(fresh, now: 112, bootIdentity: "boot-A"), "fresh confirmation after revoke allowed")
let file = directory.appendingPathComponent("patchgram-premium-lease-v1.json")
let originalStore = try! Data(contentsOf: file)
var sealed = try! JSONSerialization.jsonObject(with: originalStore) as! [String: Any]
var state = try! JSONSerialization.jsonObject(with: Data(base64Encoded: sealed["payload"] as! String)!) as! [String: Any]
var modifiedLease = state["lease"] as! [String: Any]
modifiedLease["deadline"] = 999999
modifiedLease["requestStartedAt"] = 999990
state["lease"] = modifiedLease
sealed["payload"] = try! JSONSerialization.data(withJSONObject: state).base64EncodedString()
try! JSONSerialization.data(withJSONObject: sealed).write(to: file, options: .atomic)
expect(extensionStore.load(now: 113, bootIdentity: "boot-A") == nil, "deadline/anchor tampering fails integrity")
try! Data("corrupt".utf8).write(to: file, options: .atomic)
expect(extensionStore.load(now: 113, bootIdentity: "boot-A") == nil, "corrupt cache rejected")
try! originalStore.write(to: file, options: .atomic)
try! FileManager.default.removeItem(at: file)
expect(extensionStore.load(now: 113, bootIdentity: "boot-A") == nil, "removed cache revokes live extension")
// Calendar dates are deliberately absent from authorization inputs. Changing them cannot
// lengthen the same continuous-time anchor, including after a simulated overnight sleep.
let beforeClockRollback = fresh.isValid(now: 230.999, bootIdentity: "boot-A", rootPublicKey: testRoot)
let afterClockRollback = fresh.isValid(now: 231, bootIdentity: "boot-A", rootPublicKey: testRoot)
expect(beforeClockRollback && !afterClockRollback, "calendar rollback cannot affect continuous deadline")
expect(!fresh.isValid(now: 86_511, bootIdentity: "boot-A", rootPublicKey: testRoot), "overnight suspension expires")
expect(PatchgramPremiumLeaseClock.bootIdentity?.isEmpty == false, "real boot session identity available")
expect(PatchgramPremiumLeaseClock.now.isFinite && PatchgramPremiumLeaseClock.now > 0, "real continuous clock valid")
for feature in [PatchgramRuntime.PremiumFeature.extended, .accounts, .calls, .export, .ads, .protectedContent] {
    expect(!PatchgramRuntime.hasPremiumFeature(feature), "every feature fails closed without verified evidence")
}
print("Shared lease integrity, revocation, ordering, boot and clock tests passed")

// A live extension may be suspended while holding the writer lock. Readers must remain
// responsive and writers must fail closed immediately rather than wait for that process.
try! originalStore.write(to: file, options: .atomic)
let lockDescriptor = open(directory.appendingPathComponent("patchgram-premium-lease-v1.lock").path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
expect(lockDescriptor >= 0 && flock(lockDescriptor, LOCK_EX | LOCK_NB) == 0, "hold process writer lock")
let lockTestStart = PatchgramPremiumLeaseClock.now
expect(extensionStore.load(now: 113, bootIdentity: "boot-A") != nil, "reader ignores held writer lock")
expect(appStore.revoke(now: 114, bootIdentity: "boot-A"), "revocation bypasses held writer lock")
expect(extensionStore.load(now: 115, bootIdentity: "boot-A") == nil, "independent tombstone rejects old snapshot")
try! originalStore.write(to: file, options: .atomic)
expect(extensionStore.load(now: 115, bootIdentity: "boot-A") == nil, "writer rename after revocation cannot resurrect access")
expect(PatchgramPremiumLeaseClock.now - lockTestStart < 1, "no cross-process lock stall")
flock(lockDescriptor, LOCK_UN)
close(lockDescriptor)
let benchmarkLease = verify(fixture(requestId: "benchmark"), requestId: "benchmark", start: 116, now: 117)!
expect(appStore.save(benchmarkLease, now: 117, bootIdentity: "boot-A"), "new request after tombstone accepted")
let benchmarkStart = PatchgramPremiumLeaseClock.now
for _ in 0..<1000 {
    expect(extensionStore.load(now: 117, bootIdentity: "boot-A") != nil, "unchanged verified snapshot stays valid")
}
let benchmarkElapsed = PatchgramPremiumLeaseClock.now - benchmarkStart
expect(benchmarkElapsed < 2, "1000 cached reads stay below generous two-second regression bound")
print("1000 authenticated cached gate reads: \(String(format: "%.3f", benchmarkElapsed))s; held-lock test passed")
expect(PatchgramPremiumLeaseClock.deadline(requestStartedAt: 100, issuedAt: 1000, expiresAt: .infinity, now: 101) == nil, "infinite expiry rejected")
expect(PatchgramPremiumLeaseClock.deadline(requestStartedAt: 100, issuedAt: 1000, expiresAt: 1120, now: .nan) == nil, "NaN current clock rejected")
expect(PatchgramPremiumLeaseClock.deadline(requestStartedAt: -1, issuedAt: 1000, expiresAt: 1120, now: 101) == nil, "negative request anchor rejected")
let sameResponseWithLaterAnchor = verify(fixture(requestId: "benchmark"), requestId: "benchmark", start: 118, now: 119)!
expect(!appStore.save(sameResponseWithLaterAnchor, now: 119, bootIdentity: "boot-A"), "same signed request cannot be reanchored")
var alteredLeaseFields = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(fresh)) as! [String: Any]
alteredLeaseFields["deadline"] = 9000
let alteredLease = try! JSONDecoder().decode(PatchgramPremiumLease.self, from: JSONSerialization.data(withJSONObject: alteredLeaseFields))
expect(!alteredLease.isValid(now: 112, bootIdentity: "boot-A", rootPublicKey: testRoot), "fixed deadline must equal signed lifetime-derived bound")
let revocationFile = directory.appendingPathComponent("patchgram-premium-revocation-v1.json")
try! Data("corrupt revocation".utf8).write(to: revocationFile, options: .atomic)
expect(extensionStore.load(now: 119, bootIdentity: "boot-A") == nil, "corrupt revocation evidence fails closed")
print("Nonfinite and replay-anchor regression tests passed")

expect(PatchgramPremiumLeaseClock.bootIdentity(readBootTime: { (1234, 5678) }) == "boottime:1234:5678", "supported boottime works without unavailable boot-session UUID")
expect(PatchgramPremiumLeaseClock.bootIdentity(readBootTime: { nil }) == nil, "unavailable boot-time read fails closed")
expect(PatchgramPremiumLeaseClock.bootIdentity(readBootTime: { (1234, 1_000_000) }) == nil, "malformed boot time rejected")
expect(PatchgramPremiumBootMarker.create(appGroupIdentifier: String(repeating: "x", count: 19)) == nil, "never truncate an unsupported app-group namespace")
let markerDirectory = directory.appendingPathComponent("marker-tests")
try! FileManager.default.createDirectory(at: markerDirectory, withIntermediateDirectories: true)
let markerApp = PatchgramPremiumLeaseStore(rootPath: markerDirectory.path, authenticationKey: authKey, appGroupIdentifier: "pgtests", rootPublicKey: testRoot)
let markerExtension = PatchgramPremiumLeaseStore(rootPath: markerDirectory.path, authenticationKey: authKey, appGroupIdentifier: "pgtests", rootPublicKey: testRoot)
expect(markerApp.beginSession(now: 90, bootIdentity: "boot-A"), "new process creates new boot marker after revocation")
defer { markerApp.endSession() }
expect(markerApp.save(lease, now: 101, bootIdentity: "boot-A"), "kernel-marker lease saved")
expect(markerExtension.load(now: 101, bootIdentity: "boot-A") != nil, "extension opens existing kernel marker")
let markerFile = markerDirectory.appendingPathComponent("patchgram-premium-lease-v1.json")
let markerSnapshot = try! Data(contentsOf: markerFile)
let markerSeal = try! JSONSerialization.jsonObject(with: markerSnapshot) as! [String: Any]
let markerState = try! JSONSerialization.jsonObject(with: Data(base64Encoded: markerSeal["payload"] as! String)!) as! [String: Any]
let markerName = markerState["bootMarkerName"] as! String
expect(markerName.utf8.count <= 30, "kernel marker respects Darwin name limit")
PatchgramPremiumBootMarker.remove(markerName)
expect(markerExtension.load(now: 101, bootIdentity: "boot-A") == nil, "reboot kernel-marker loss denies cached reads even with identical boottime")
expect(markerExtension.load(now: 101, bootIdentity: "boot-A") == nil, "reader never recreates a missing stored marker")
expect(!PatchgramPremiumBootMarker.exists(markerName, appGroupIdentifier: "pgtests"), "read-only check leaves missing name absent")
expect(markerApp.beginSession(now: 102, bootIdentity: "boot-A"), "cold restart makes a distinct kernel marker")
expect(!PatchgramPremiumBootMarker.exists(markerName, appGroupIdentifier: "pgtests"), "cold restart never reuses persisted marker name")
try! markerSnapshot.write(to: markerFile, options: .atomic)
expect(markerExtension.load(now: 103, bootIdentity: "boot-A") == nil, "pre-restart snapshot cannot revive after new bootstrap")

let localDirectory = directory.appendingPathComponent("local-fallback")
try! FileManager.default.createDirectory(at: localDirectory, withIntermediateDirectories: true)
let longNamespace = String(repeating: "long-app-group", count: 4)
let localApp = PatchgramPremiumLeaseStore(rootPath: localDirectory.path, authenticationKey: authKey, appGroupIdentifier: longNamespace, rootPublicKey: testRoot)
let localExtension = PatchgramPremiumLeaseStore(rootPath: localDirectory.path, authenticationKey: authKey, appGroupIdentifier: longNamespace, rootPublicKey: testRoot)
expect(localApp.beginSession(now: 90, bootIdentity: "boot-A"), "unsupported sharing namespace still bootstraps local validation")
expect(localApp.save(lease, now: 101, bootIdentity: "boot-A"), "fresh verified process-local grant survives sharing unavailability")
expect(localApp.load(now: 219, bootIdentity: "boot-A")?.deadline == 220, "local fallback uses original fixed deadline")
expect(localApp.load(now: 220, bootIdentity: "boot-A") == nil, "local fallback expires at the same deadline")
expect(localExtension.load(now: 101, bootIdentity: "boot-A") == nil, "extensions never authorize from process-local fallback")
let restartedLocalApp = PatchgramPremiumLeaseStore(rootPath: localDirectory.path, authenticationKey: authKey, appGroupIdentifier: longNamespace, rootPublicKey: testRoot)
expect(restartedLocalApp.load(now: 101, bootIdentity: "boot-A") == nil, "new process cannot revive local fallback with matching boottime")
print("Supported boot-time, kernel epoch, reboot collision and process-local fallback tests passed")
let afterCalendarChange = PatchgramPremiumLease.verified(responseData: fixture(requestId: "after-calendar-change"), requestId: "after-calendar-change", method: "POST", path: fixturePath, sessionId: "session-1", requestStartedAt: 104, now: 105, bootIdentity: "boot-B", rootPublicKey: testRoot)!
expect(markerApp.save(afterCalendarChange, now: 105, bootIdentity: "boot-B"), "fresh server confirmation after calendar adjustment uses new boot-time identity")
let newCalendarExtension = PatchgramPremiumLeaseStore(rootPath: markerDirectory.path, authenticationKey: authKey, appGroupIdentifier: "pgtests", rootPublicKey: testRoot)
expect(newCalendarExtension.load(now: 106, bootIdentity: "boot-B")?.requestId == "after-calendar-change", "new extension sees renewed lease after calendar adjustment without main restart")
print("Calendar adjustment followed by fresh shared confirmation passed")

// PatchgramRuntime.premiumRevocationIsPersisted: the manager stops repeating an idle clear only when this holds, so it
// must be false whenever anything could still be on disk.
do {
    let recordDirectory = directory.appendingPathComponent("revocation-record")
    try! FileManager.default.createDirectory(at: recordDirectory, withIntermediateDirectories: true)
    PatchgramPremiumRevocationRecord.noteLease(revoked: false)
    PatchgramPremiumRevocationRecord.noteOfflineGrant(removed: false)
    let store = PatchgramPremiumLeaseStore(rootPath: recordDirectory.path, authenticationKey: authKey, appGroupIdentifier: "pgtests", rootPublicKey: testRoot)
    defer { store.endSession() }
    let grant = PatchgramPremiumOfflineGrant.verified(responseData: response, requestId: "request-1", method: "POST", path: fixturePath, sessionId: "session-1", rootPublicKey: testRoot)!
    func fullRevoke(_ now: Double) { store.removeOfflineGrant(); store.revoke(now: now, bootIdentity: "boot-A") }

    expect(!PatchgramRuntime.premiumRevocationIsPersisted, "unknown until this process revokes")
    expect(store.beginSession(now: 90, bootIdentity: "boot-A"), "session begins")
    expect(!PatchgramRuntime.premiumRevocationIsPersisted, "a cold launch keeps the saved subscription, so it is not a full revocation")
    fullRevoke(91)
    expect(PatchgramRuntime.premiumRevocationIsPersisted, "confirmed full revocation")
    expect(store.save(lease, now: 101, bootIdentity: "boot-A"), "lease saved")
    expect(!PatchgramRuntime.premiumRevocationIsPersisted, "a saved lease reopens the question")
    store.revoke(now: 102, bootIdentity: "boot-A")
    expect(PatchgramRuntime.premiumRevocationIsPersisted, "lease revoked again")
    expect(store.saveOfflineGrant(grant, wallNow: 1001), "subscription saved")
    expect(!PatchgramRuntime.premiumRevocationIsPersisted, "a saved subscription reopens it too")
    store.revoke(now: 103, bootIdentity: "boot-A")
    expect(!PatchgramRuntime.premiumRevocationIsPersisted, "revoking the lease alone does not remove the subscription")
    fullRevoke(104)
    expect(PatchgramRuntime.premiumRevocationIsPersisted && store.loadOfflineGrant() == nil, "both gone")

    expect(store.saveOfflineGrant(grant, wallNow: 1002), "subscription saved again")
    try! FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: recordDirectory.path)
    fullRevoke(105)
    expect(!PatchgramRuntime.premiumRevocationIsPersisted && store.loadOfflineGrant() != nil, "a revocation that could not be written is not recorded")
    try! FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: recordDirectory.path)
    fullRevoke(106)
    expect(PatchgramRuntime.premiumRevocationIsPersisted && store.loadOfflineGrant() == nil, "and the retry is")
    expect(!store.save(lease, now: 107, bootIdentity: "boot-A"), "revoked response rejected")
    expect(!PatchgramRuntime.premiumRevocationIsPersisted, "even a refused save counts as unknown")
    fullRevoke(108)
    let clearStart = PatchgramPremiumLeaseClock.now
    for index in 0 ..< 100 { fullRevoke(109 + Double(index)) }
    print("Revocation record tests passed; one redundant revocation costs \(String(format: "%.2f", (PatchgramPremiumLeaseClock.now - clearStart) * 10)) ms of file work on this Mac")
}
