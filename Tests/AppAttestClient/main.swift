import Foundation
import DeviceCheck
import CryptoKit
import TelegramCore
var failures = 0
func check(_ value: @autoclosure () -> Bool, _ message: String) { if !value() { failures += 1; print("FAIL: \(message)") } else { print("PASS: \(message)") } }
let suite = "PatchgramAppAttestTests.\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }
let service = DCAppAttestService.shared
if CommandLine.arguments.contains("--timeouts") {
    let timeoutApp = PatchgramAppAttest(defaults: defaults)
    service.deferKeyGeneration = true
    var completions = 0
    var timedOut = false
    timeoutApp.attest(requestId: "stalled-generation", devicePublicKey: "device") { result in
        completions += 1
        if case .failure(.transient) = result { timedOut = true }
    }
    RunLoop.main.run(until: Date().addingTimeInterval(30.2))
    check(timedOut && completions == 1, "Missing Apple generateKey callback times out after bounded preparation window")
    service.keyCalls.removeFirst()("late-key", nil)
    check(service.attestCalls.isEmpty && completions == 1, "Late key generation after timeout cannot attest or complete twice")
    service.deferKeyGeneration = false
    timeoutApp.attest(requestId: "stalled-generation", devicePublicKey: "device") { _ in }
    check(service.attestCalls.count == 1, "Preparation can retry after missing Apple callback timeout")
    service.attestCalls.removeFirst().2(Data([0]), nil)
    timeoutApp.discardActivation(challengeId: "stalled-generation")
}
var app = PatchgramAppAttest(defaults: defaults)
defaults.set("original", forKey: "patchgram.premium.appattest.keyId")
app.adoptLegacyKey(sessionId: "session")
app.attest(requestId: "activation", devicePublicKey: "device") { _ in }
service.attestCalls.removeFirst().2(Data([1]), nil)
check(app.keyId == "original", "Preparing activation does not replace the bound key")
app.assertion(identity: .session("session"), proofMessage: "request") { _ in }
service.assertionCalls.removeFirst().2(nil, NSError(domain: DCErrorDomain, code: 0))
check(app.keyId == "original" && !app.needsRepair(sessionId: "session"), "Transient Apple failure preserves active key")
app.assertion(identity: .session("session"), proofMessage: "old request") { _ in }
let oldCallback = service.assertionCalls.removeFirst().2
app.bindActivation(requestId: "activation", challengeId: "bound")
check(app.promoteActivation(challengeId: "other", sessionId: "new") == false, "Unrelated acknowledgment cannot promote pending key")
check(app.promoteActivation(challengeId: "bound", sessionId: "new"), "Matching acknowledgment promotes pending key")
let newKey = app.keyId
// Simulate termination after the key is promoted but before the manager saves its new session.
app = PatchgramAppAttest(defaults: defaults)
app.assertion(identity: .activation("bound"), proofMessage: "resumed poll") { _ in }
check(service.assertionCalls.count == 1, "Interrupted activation retains its staged assertion key after relaunch")
if !service.assertionCalls.isEmpty { service.assertionCalls.removeFirst().2(Data([1]), nil) }
check(app.promoteActivation(challengeId: "bound", sessionId: "new"), "Resumed bound acknowledgment can promote the same activation again")
app.discardActivation(challengeId: "bound")
oldCallback(nil, NSError(domain: DCErrorDomain, code: 3))
check(app.keyId == newKey && !app.needsRepair(sessionId: "new"), "Old callback cannot erase a newer key")
app.assertion(identity: .session("new"), proofMessage: "invalid") { _ in }
service.assertionCalls.removeFirst().2(nil, NSError(domain: DCErrorDomain, code: 3))
check(app.needsRepair(sessionId: "new") && app.keyId == newKey, "Definitive invalid key requests repair without deleting identity")
let expiry = Date().addingTimeInterval(300)
app.attestRepair(sessionId: "new", challengeId: "repair", challenge: "nonce", expiresAt: expiry, devicePublicKey: "device") { _ in }
let firstAttestation = service.attestCalls.removeFirst()
firstAttestation.2(nil, NSError(domain: DCErrorDomain, code: 4))
app = PatchgramAppAttest(defaults: defaults)
check(app.pendingRepair(sessionId: "new")?.challenge == "nonce", "Transient repair inputs survive relaunch")
let generatedBeforeRetry = service.generatedKeys
app.attestRepair(sessionId: "new", challengeId: "repair", challenge: "nonce", expiresAt: expiry, devicePublicKey: "device") { _ in }
let secondAttestation = service.attestCalls.removeFirst()
check(firstAttestation.0 == secondAttestation.0 && firstAttestation.1 == secondAttestation.1 && service.generatedKeys == generatedBeforeRetry, "Apple serverUnavailable retries identical key and hash")
secondAttestation.2(Data([2]), nil)
let preparedKey = app.pendingRepair(sessionId: "new")!.keyId!
check(app.keyId == newKey, "Completed repair attestation remains staged before server acknowledgment")
app = PatchgramAppAttest(defaults: defaults)
var recovered = false
app.attestRepair(sessionId: "new", challengeId: "repair", challenge: "nonce", expiresAt: expiry, devicePublicKey: "device") { result in
    if case let .success(value) = result { recovered = value.keyId == preparedKey && value.attestation == Data([2]).base64EncodedString() }
}
check(recovered && service.attestCalls.isEmpty, "Lost repair acknowledgment reuses persisted Apple result")
check(!app.promoteRepair(sessionId: "new", challengeId: "wrong", keyId: preparedKey), "Wrong challenge acknowledgment cannot promote")
check(!app.promoteRepair(sessionId: "new", challengeId: "repair", keyId: "wrong"), "Wrong key acknowledgment cannot promote")
check(!app.promoteRepair(sessionId: "other", challengeId: "repair", keyId: preparedKey), "Wrong session acknowledgment cannot promote")
check(app.promoteRepair(sessionId: "new", challengeId: "repair", keyId: preparedKey), "Verified matching repair can atomically promote")
check(app.keyId == preparedKey && app.pendingRepair(sessionId: "new") == nil && !app.needsRepair(sessionId: "new"), "Promotion clears only matching pending identity")
var wrongSessionFailed = false
app.assertion(identity: .session("other"), proofMessage: "proof") { result in if case .failure(.invalidKey) = result { wrongSessionFailed = true } }
check(wrongSessionFailed && service.assertionCalls.isEmpty, "Cannot sign a different session using active key")
app.attest(requestId: "prewarm", devicePublicKey: "device") { _ in }
service.attestCalls.removeFirst().2(Data([3]), nil)
app.bindActivation(requestId: "prewarm", challengeId: "prewarm-challenge")
app.assertion(identity: .activation("prewarm-challenge"), proofMessage: "poll") { _ in }
let pendingAssertion = service.assertionCalls.removeFirst()
check(pendingAssertion.0 != app.keyId, "Bound activation poll uses its staged key")
pendingAssertion.2(Data([4]), nil)
app.discardActivation(challengeId: "prewarm-challenge")
check(app.keyId == preparedKey, "Abandoned prewarming preserves active identity")
let expectedRepair = "PATCHGRAM_APP_ATTEST_REPAIR_V1\nsession\nchallenge\nnonce\ndevice"
check(PatchgramAppAttest.repairClientData(sessionId: "session", challengeId: "challenge", challenge: "nonce", devicePublicKey: "device") == Data(expectedRepair.utf8), "Repair binding matches wire contract")
var scheduled: [() -> Void] = []
let requests = PatchgramPremiumRequestQueue(scheduleTimeout: { _, action in scheduled.append(action) })
var started: [String] = []
var firstTicket: PatchgramPremiumRequestQueue.Ticket?
var secondTicket: PatchgramPremiumRequestQueue.Ticket?
var timeoutCount = 0
requests.enqueue(timeout: 20, onTimeout: { timeoutCount += 1 }) { ticket in started.append("first"); firstTicket = ticket }
requests.enqueue(timeout: 20, onTimeout: { timeoutCount += 1 }) { ticket in started.append("second"); secondTicket = ticket }
check(started == ["first"], "Assertion and send stay serialized until network completion")
var completionCount = 0
firstTicket!.complete { completionCount += 1 }
check(started == ["first", "second"] && completionCount == 1, "Completion releases next request")
firstTicket!.complete { completionCount += 1 }
scheduled[0]()
check(completionCount == 1 && timeoutCount == 0, "Duplicate completion and old watchdog are ignored")
var cancelled = false
secondTicket!.onCancel = { cancelled = true }
scheduled[1]()
check(timeoutCount == 1 && cancelled && !secondTicket!.isActive, "Watchdog cancels stalled request and releases queue")
secondTicket!.complete { completionCount += 1 }
check(completionCount == 1, "Late response after timeout cannot complete or grant")
requests.enqueue(timeout: 20, onTimeout: {}) { ticket in started.append("third"); ticket.complete {} }
check(started == ["first", "second", "third"], "Queue remains usable after timeout")


func drain() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
final class Fixture {
    let suite = "PatchgramPremiumManagerTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    let attest: PatchgramAppAttest
    var timers: [() -> Void] = []
    var manager: PatchgramPremiumManager!
    let signingKey = P256.Signing.PrivateKey()
    init(boundKey: Bool = true, boundSession: Bool = true) {
        defaults = UserDefaults(suiteName: suite)!
        installManifest(defaults)
        if boundKey { defaults.set("bound-key", forKey: "patchgram.premium.appattest.keyId") }
        if boundSession {
            let state = PatchgramPremiumState(active: true, entitled: true, planId: "year", expiresAt: Date().addingTimeInterval(3600), leaseExpiresAt: Date().addingTimeInterval(600), sourceTelegramId: 123, sessionId: "session", activationURL: nil, deviceKeyVersion: 1)
            defaults.set(try! JSONEncoder().encode(state), forKey: "patchgram.premium.state")
        }
        attest = PatchgramAppAttest(defaults: defaults)
        let queue = PatchgramPremiumRequestQueue(scheduleTimeout: { [weak self] _, action in self?.timers.append(action) })
        let key = self.signingKey
        manager = PatchgramPremiumManager(defaults: defaults, appAttest: attest, requestQueue: queue, deviceSigningKeyProvider: { _ in .legacy(key) })
        PatchgramRuntime.testRootPublicKey = testRoot.publicKey.rawRepresentation
    }
    deinit { defaults.removePersistentDomain(forName: suite) }
    func beginRefresh() -> PatchgramEndpointSession.Task {
        manager.refreshNow()
        service.assertionCalls.removeFirst().2(Data([8]), nil)
        return PatchgramEndpointSession.shared.tasks.removeFirst()
    }
}
let network = PatchgramEndpointSession.shared
service.assertionCalls.removeAll()
service.attestCalls.removeAll()
do {
    let f = Fixture()
    check(!f.manager.currentState.active && PatchgramRuntime.currentPremiumLeaseDeadline == nil, "Cold manager never restores cached authorization")
    let requestStart = PatchgramPremiumLeaseClock.now
    f.manager.refreshNow(); f.manager.refreshNow(); f.manager.refreshNow()
    check(service.assertionCalls.count == 1, "Simultaneous refresh triggers coalesce")
    service.assertionCalls.removeFirst().2(Data([1]), nil)
    let task = network.tasks.removeFirst()
    check(decryptPayload(task)["sessionId"] as? String == "session", "Refresh sends session inside authenticated encrypted payload")
    check(decryptPayload(task)["attestRecovery"] as? Bool == true, "Refresh authenticates recovery capability when upgrading a legacy session")
    task.respond(grant()); drain()
    check(f.manager.currentState.active, "Valid signed refresh activates matching session")
    check(PatchgramRuntime.currentPremiumLeaseDeadline! <= requestStart + 120.01, "Verified refresh deadline is anchored before signing and network completion")
    let deadline = PatchgramRuntime.currentPremiumLeaseDeadline
    let unsigned = f.beginRefresh()
    unsigned.respond(["error": "bad", "code": "PREMIUM_SESSION_INACTIVE"], status: 401, signed: false); drain()
    check(f.manager.currentState.sessionId == "session" && f.manager.currentState.active && f.attest.keyId == "bound-key", "Unsigned HTTP 401 cannot erase binding or active key")
    check(PatchgramRuntime.currentPremiumLeaseDeadline == deadline, "Failed renewal never extends runtime deadline")
    check(network.tasks.isEmpty && service.attestCalls.isEmpty && !f.attest.needsRepair(sessionId: "session"), "Unsigned rejection cannot trigger key repair")
    let invalid = f.beginRefresh()
    invalid.respond(["error": "invalid", "code": "APP_ATTEST_INVALID"], status: 401); drain()
    check(!f.manager.currentState.active && f.manager.currentState.sessionId == "session" && f.manager.currentState.entitled == true, "Signed invalid assertion suspends access and preserves subscription metadata")
    check(network.tasks.first?.request.url?.path.hasSuffix("/attest/challenge") == true, "Apple-valid server-mismatched key enters authenticated repair on signed invalid")
    if !network.tasks.isEmpty { network.tasks.removeFirst().completion(nil, nil, URLError(.timedOut)); drain() }
}
do {
    let f = Fixture()
    let first = f.beginRefresh()
    first.respond(["error": "stale", "code": "APP_ATTEST_COUNTER_STALE"], status: 409); drain()
    check(service.assertionCalls.count == 1, "Signed stale counter retries using a fresh assertion")
    service.assertionCalls.removeFirst().2(Data([2]), nil)
    let retry = network.tasks.removeFirst()
    check(envelope(first)["requestId"] as? String != envelope(retry)["requestId"] as? String, "Counter retry creates a fresh request nonce and envelope")
    retry.respond(["error": "stale", "code": "APP_ATTEST_COUNTER_STALE"], status: 409); drain()
    check(service.assertionCalls.isEmpty && network.tasks.isEmpty && f.manager.currentState.sessionId == "session", "Counter retry is bounded to one without destroying session")
}
do {
    let f = Fixture()
    f.manager.refreshNow()
    let oldAppleCallback = service.assertionCalls.removeFirst().2
    f.timers[0]()
    f.manager.refreshNow()
    check(service.assertionCalls.count == 1, "Missing Apple callback releases refresh after watchdog")
    oldAppleCallback(Data([1]), nil)
    check(network.tasks.isEmpty, "Late Apple success after timeout cannot dispatch an envelope")
    service.assertionCalls.removeFirst().2(Data([2]), nil)
    let timedOutTask = network.tasks.removeFirst()
    f.timers[1]()
    check(timedOutTask.cancelled, "Network timeout cancels underlying URLSession task")
    timedOutTask.respond(grant()); drain()
    check(!f.manager.currentState.active && PatchgramRuntime.currentPremiumLeaseDeadline == nil, "Late network success after timeout cannot restore access")
}
do {
    let f = Fixture()
    f.manager.updateOwnBadges(action: .list) { _ in }
    f.manager.refreshNow()
    check(service.assertionCalls.count == 1, "Badge request and refresh serialize assertion creation")
    service.assertionCalls.removeFirst().2(Data([1]), nil)
    let badge = network.tasks.removeFirst()
    check(service.assertionCalls.isEmpty, "Next assertion waits for earlier network completion")
    badge.respond(["telegramId": "123", "items": []]); drain()
    check(service.assertionCalls.count == 1, "Network completion permits next assertion")
    service.assertionCalls.removeFirst().2(Data([2]), nil)
    network.tasks.removeFirst().respond(grant()); drain()
}
do {
    let f = Fixture()
    let obsolete = f.beginRefresh()
    f.manager.deactivateThisDevice()
    obsolete.respond(grant()); drain()
    check(!f.manager.currentState.active && f.manager.currentState.sessionId == nil, "Deactivation rejects old-generation success")
    if !service.assertionCalls.isEmpty { service.assertionCalls.removeFirst().2(Data([3]), nil) }
    if !network.tasks.isEmpty { network.tasks.removeFirst().respond([:]); drain() }
}
do {
    let f = Fixture(boundKey: false)
    f.manager.refreshNow(); f.manager.refreshNow()
    check(network.tasks.count == 1 && service.assertionCalls.isEmpty, "Missing local key coalesces device-proof-only repair challenge")
    let challenge = network.tasks.removeFirst()
    check(challenge.request.url!.path.hasSuffix("/attest/challenge") && envelope(challenge)["assertion"] == nil, "Repair challenge uses existing device proof without App Attest assertion")
    challenge.respond(["challengeId": "repair-1", "challenge": "nonce", "expiresAt": ISO8601DateFormatter().string(from: Date().addingTimeInterval(300))]); drain()
    check(service.attestCalls.count == 1, "Verified challenge prepares fresh Apple attestation")
    service.attestCalls.removeFirst().2(Data([9]), nil)
    let repair = network.tasks.removeFirst()
    let payload = decryptPayload(repair)
    let stagedKey = payload["attestKeyId"] as! String
    check(repair.request.url!.path.hasSuffix("/attest/repair") && envelope(repair)["assertion"] == nil && payload["challengeId"] as? String == "repair-1", "Repair sends matching challenge and staged key using device proof")
    check(f.attest.keyId == nil && !f.manager.currentState.active, "Pending repair does not grant or install active key")
    repair.respond(["repaired": true, "attestKeyId": stagedKey]); drain()
    check(f.attest.keyId == stagedKey && service.assertionCalls.count == 1 && !f.manager.currentState.active, "Verified repair acknowledgment promotes then requests a separate lease")
    service.assertionCalls.removeFirst().2(Data([10]), nil)
    network.tasks.removeFirst().respond(grant()); drain()
    check(f.manager.currentState.active && f.manager.currentState.sessionId == "session", "Recovery obtains fresh lease without reactivation or metadata loss")
}
do {
    let f = Fixture(boundKey: false)
    f.attest.attestRepair(sessionId: "session", challengeId: "old-repair", challenge: "old-nonce", expiresAt: Date().addingTimeInterval(-1), devicePublicKey: "device") { _ in }
    service.attestCalls.removeFirst().2(Data([11]), nil)
    let stagedKey = f.attest.pendingRepair(sessionId: "session")!.keyId!
    f.manager.refreshNow()
    let first = network.tasks.removeFirst()
    check(first.request.url!.path.hasSuffix("/attest/repair") && service.attestCalls.isEmpty, "Completed repair retries original material even after challenge expiry")
    f.timers[0]()
    f.manager.refreshNow()
    let retry = network.tasks.removeFirst()
    check(decryptPayload(first)["attestation"] as? String == decryptPayload(retry)["attestation"] as? String && envelope(first)["requestId"] as? String != envelope(retry)["requestId"] as? String, "Ambiguous repair retry keeps attestation but renews device proof nonce")
    first.respond(["repaired": true, "attestKeyId": stagedKey]); drain()
    check(f.attest.keyId == nil, "Timed-out repair acknowledgment cannot promote key")
    retry.respond(["repaired": true, "attestKeyId": "swapped-key"]); drain()
    check(f.attest.keyId == nil && f.attest.pendingRepair(sessionId: "session") != nil, "Wrong-key signed acknowledgment preserves pending retry material")
    f.manager.refreshNow()
    network.tasks.removeFirst().respond(["error": "expired", "code": "APP_ATTEST_REPAIR_CONFLICT"], status: 409); drain()
    check(f.attest.pendingRepair(sessionId: "session") == nil && f.manager.currentState.sessionId == "session", "Authenticated repair conflict retires obsolete challenge without deleting session")
}


do {
    let f = Fixture(boundSession: false)
    f.manager.beginActivation { _ in }
    let first = service.attestCalls.removeFirst()
    first.2(nil, NSError(domain: DCErrorDomain, code: 4))
    f.manager.beginActivation { _ in }
    let retry = service.attestCalls.removeFirst()
    check(first.0 == retry.0 && first.1 == retry.1, "Activation retries Apple serverUnavailable with identical persisted key and hash")
    retry.2(nil, NSError(domain: DCErrorDomain, code: 4))
}
do {
    let f = Fixture()
    let delayed = f.beginRefresh()
    let tinyGrant = grant(duration: 0.001)
    drain()
    delayed.respond(tinyGrant); drain()
    check(!f.manager.currentState.active && f.manager.currentState.sessionId == "session", "Response delayed beyond signed lease duration cannot revive access")
}


do {
    let f = Fixture()
    f.manager.prewarmActivation(); drain()
    f.manager.beginActivation { _ in }
    check(service.attestCalls.count == 1, "Activation tap joins in-flight prewarming without racing key creation")
    service.attestCalls.removeFirst().2(Data([12]), nil)
    let enrollment = network.tasks.removeFirst()
    let challengeId = envelope(enrollment)["requestId"] as! String
    let stagedKey = decryptPayload(enrollment)["attestKeyId"] as! String
    check(decryptPayload(enrollment)["attestRecovery"] as? Bool == true, "Enrollment authenticates support for strict recovery and short leases")
    enrollment.respond(["challengeId": challengeId, "activationUrl": "https://t.me/test?start=activate", "expiresAt": ISO8601DateFormatter().string(from: Date().addingTimeInterval(300)), "status": "pending"]); drain()
    check(f.attest.keyId == "bound-key" && service.assertionCalls.count == 1, "Verified prewarmed enrollment keeps bound key until bound poll acknowledgment")
    let pendingAssertion = service.assertionCalls.removeFirst()
    check(pendingAssertion.0 == stagedKey, "Initial activation poll signs with the staged enrollment key")
    pendingAssertion.2(Data([13]), nil)
    let poll = network.tasks.removeFirst()
    var payload = grant(session: "new-session")
    payload["challengeId"] = challengeId; payload["activationUrl"] = "https://t.me/test?start=activate"; payload["expiresAt"] = ISO8601DateFormatter().string(from: Date().addingTimeInterval(300)); payload["status"] = "bound"
    poll.respond(payload); drain()
    check(f.attest.keyId == stagedKey && f.manager.currentState.sessionId == "new-session" && f.manager.currentState.active, "Bound poll atomically switches active key and verified lease to new session")
    check(f.manager.currentState.activationURL == nil, "Saved bound session no longer resumes a completed activation")
}
do {
    let f = Fixture(boundKey: false, boundSession: false)
    var opened = false
    f.manager.beginActivation { url in opened = url != nil }
    service.attestCalls.removeFirst().2(Data([14]), nil)
    let enrollment = network.tasks.removeFirst()
    let challengeId = envelope(enrollment)["requestId"] as! String
    f.timers[0]()
    check(service.assertionCalls.count == 1, "Lost enrollment acknowledgment polls its known challenge using staged key")
    service.assertionCalls.removeFirst().2(Data([15]), nil)
    let recoveryPoll = network.tasks.removeFirst()
    check(decryptPayload(recoveryPoll)["challengeId"] as? String == challengeId, "Enrollment recovery polls the original enrollment challenge")
    recoveryPoll.respond(["challengeId": challengeId, "activationUrl": "https://t.me/test?start=activate", "expiresAt": ISO8601DateFormatter().string(from: Date().addingTimeInterval(300)), "status": "pending"]); drain()
    check(opened && f.attest.keyId == nil, "Recovered pending challenge opens activation without prematurely installing key")
    service.assertionCalls.removeFirst().2(Data([16]), nil)
    let pendingPoll = network.tasks.removeFirst()
    f.manager.deactivateThisDevice()
    var payload = grant(session: "obsolete")
    payload["challengeId"] = challengeId; payload["activationUrl"] = "https://t.me/test?start=activate"; payload["expiresAt"] = ISO8601DateFormatter().string(from: Date().addingTimeInterval(300)); payload["status"] = "bound"
    pendingPoll.respond(payload); drain()
    check(!f.manager.currentState.active && f.attest.keyId == nil, "Activation callback after deactivation cannot promote staged identity")
}


do {
    let f = Fixture(boundKey: false, boundSession: false)
    f.manager.beginActivation { _ in }
    service.attestCalls.removeFirst().2(Data([17]), nil)
    let enrollment = network.tasks.removeFirst()
    let challengeId = envelope(enrollment)["requestId"] as! String
    enrollment.respond(["challengeId": challengeId, "activationUrl": "https://t.me/test?start=activate", "expiresAt": ISO8601DateFormatter().string(from: Date().addingTimeInterval(300)), "status": "pending"]); drain()
    service.assertionCalls.removeAll()
    let restartedAttest = PatchgramAppAttest(defaults: f.defaults)
    let key = f.signingKey
    let restarted = PatchgramPremiumManager(defaults: f.defaults, appAttest: restartedAttest, deviceSigningKeyProvider: { _ in .legacy(key) })
    restarted.start()
    check(service.assertionCalls.count == 1 && restarted.currentState.activationURL != nil, "Relaunch resumes staged activation poll without authorizing cached state")
    if !service.assertionCalls.isEmpty {
        service.assertionCalls.removeFirst().2(Data([18]), nil)
        let poll = network.tasks.removeFirst()
        check(decryptPayload(poll)["challengeId"] as? String == challengeId, "Resumed activation polls its persisted challenge")
        restarted.deactivateThisDevice()
        poll.respond([:]); drain()
    }
}


do {
    let f = Fixture()
    f.manager.prewarmActivation(); drain()
    service.attestCalls.removeFirst().2(Data([19]), nil)
    let enrollment = network.tasks.removeFirst()
    let challengeId = envelope(enrollment)["requestId"] as! String
    enrollment.respond(["challengeId": challengeId, "activationUrl": "https://t.me/test?start=activate", "expiresAt": ISO8601DateFormatter().string(from: Date().addingTimeInterval(300)), "status": "pending"]); drain()
    let oldRefresh = f.beginRefresh()
    f.manager.beginActivation { _ in }
    oldRefresh.respond(["error": "replaced", "code": "PREMIUM_SESSION_INACTIVE"], status: 403); drain()
    check(f.manager.currentState.activationURL != nil && service.assertionCalls.count == 1, "Old-session inactive response preserves pending replacement activation")
    if !service.assertionCalls.isEmpty {
        service.assertionCalls.removeFirst().2(Data([20]), nil)
        let poll = network.tasks.removeFirst()
        var payload = grant(session: "replacement")
        payload["challengeId"] = challengeId; payload["activationUrl"] = "https://t.me/test?start=activate"; payload["expiresAt"] = ISO8601DateFormatter().string(from: Date().addingTimeInterval(300)); payload["status"] = "bound"
        poll.respond(payload); drain()
        check(f.manager.currentState.sessionId == "replacement" && f.manager.currentState.active, "Replacement activation completes after old-session revocation")
    }
}


do {
    let f = Fixture(boundKey: true)
    let refresh = f.beginRefresh()
    refresh.respond(["error": "missing binding", "code": "APP_ATTEST_REPAIR_REQUIRED"], status: 428); drain()
    network.tasks.removeFirst().respond(["challengeId": "valid-key-repair", "challenge": "nonce", "expiresAt": ISO8601DateFormatter().string(from: Date().addingTimeInterval(300))]); drain()
    service.attestCalls.removeFirst().2(Data([21]), nil)
    let submitted = network.tasks.removeFirst()
    let pendingPayload = decryptPayload(submitted)
    f.timers.last!()
    f.manager.refreshNow()
    check(service.assertionCalls.isEmpty && network.tasks.first?.request.url?.path.hasSuffix("/attest/repair") == true, "Lost repair acknowledgment retries pending repair before locally valid old key")
    if let retry = network.tasks.first {
        network.tasks.removeFirst()
        check(decryptPayload(retry)["attestation"] as? String == pendingPayload["attestation"] as? String, "Apple-valid old-key repair retry retains exact completed material")
        retry.respond(["repaired": true, "attestKeyId": pendingPayload["attestKeyId"]!]); drain()
        service.assertionCalls.removeFirst().2(Data([22]), nil)
        let renewed = network.tasks.removeFirst()
        renewed.respond(["error": "still invalid", "code": "APP_ATTEST_INVALID"], status: 401); drain()
        check(network.tasks.isEmpty && service.attestCalls.isEmpty, "Repeated invalid after repair cannot start an unbounded key replacement loop")
        f.manager.refreshNow(); f.manager.refreshNow()
        check(network.tasks.isEmpty && service.assertionCalls.isEmpty, "Repair cooldown coalesces repeated refresh triggers without old-key assertions")
    } else { service.assertionCalls.removeAll() }
}


do {
    let backoffSuite = "PatchgramRepairBackoffTests.\(UUID().uuidString)"
    let backoffDefaults = UserDefaults(suiteName: backoffSuite)!
    defer { backoffDefaults.removePersistentDomain(forName: backoffSuite) }
    var guarded = PatchgramAppAttest(defaults: backoffDefaults)
    check(guarded.claimFreshRepair(sessionId: "session", now: 100, bootIdentity: "boot"), "First authenticated fresh repair is immediate")
    check(!guarded.claimFreshRepair(sessionId: "session", now: 129.999, bootIdentity: "boot"), "Fresh key creation is blocked inside first 30-second cooldown")
    check(guarded.claimFreshRepair(sessionId: "session", now: 130, bootIdentity: "boot"), "First cooldown permits exactly its next eligible retry")
    guarded = PatchgramAppAttest(defaults: backoffDefaults)
    check(!guarded.claimFreshRepair(sessionId: "session", now: 189.999, bootIdentity: "boot"), "Exponential retry cooldown persists across process restart")
    check(guarded.claimFreshRepair(sessionId: "session", now: 190, bootIdentity: "boot"), "Second cooldown doubles to 60 seconds")
    guarded.acknowledgeVerifiedLease(sessionId: "other")
    check(!guarded.claimFreshRepair(sessionId: "session", now: 191, bootIdentity: "boot"), "Different-session confirmation cannot reset repair backoff")
    guarded.acknowledgeVerifiedLease(sessionId: "session")
    check(guarded.claimFreshRepair(sessionId: "session", now: 191, bootIdentity: "boot"), "Separate verified lease resets failure streak")
    check(guarded.claimFreshRepair(sessionId: "session", now: 5, bootIdentity: "reboot"), "Boot change safely restarts monotonic recovery backoff")
}
do {
    let f = Fixture(boundKey: true)
    f.attest.attestRepair(sessionId: "session", challengeId: "expired-committed", challenge: "nonce", expiresAt: Date().addingTimeInterval(-1), devicePublicKey: "device") { _ in }
    service.attestCalls.removeFirst().2(Data([23]), nil)
    let staged = f.attest.pendingRepair(sessionId: "session")!
    let restartedAttest = PatchgramAppAttest(defaults: f.defaults)
    check(!restartedAttest.needsRepair(sessionId: "session"), "Regression fixture preserves locally valid old key across restart")
    let key = f.signingKey
    let restarted = PatchgramPremiumManager(defaults: f.defaults, appAttest: restartedAttest, deviceSigningKeyProvider: { _ in .legacy(key) })
    restarted.refreshNow()
    check(service.assertionCalls.isEmpty && network.tasks.first?.request.url?.path.hasSuffix("/attest/repair") == true, "Relaunch prioritizes expired completed repair over locally valid old key")
    if !network.tasks.isEmpty {
        let repair = network.tasks.removeFirst()
        check(decryptPayload(repair)["attestation"] as? String == staged.attestation, "Relaunch resubmits identical committed repair attestation")
        repair.respond(["repaired": true, "attestKeyId": staged.keyId!]); drain()
        check(!restarted.currentState.active, "Recovered repair acknowledgment alone grants no paid access")
        service.assertionCalls.removeFirst().2(Data([24]), nil)
        network.tasks.removeFirst().respond(grant()); drain()
        check(restarted.currentState.active, "Fresh post-repair assertion and signed response restores access")
    }
}
do {
    let f = Fixture()
    let initial = f.beginRefresh()
    initial.respond(grant(duration: 0.08)); drain()
    check(f.manager.currentState.active, "Short initial grant enables the natural-expiry renewal regression")
    let revocations = PatchgramRuntime.revocationCount
    let renewal = f.beginRefresh()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    f.manager.revalidateAndRefresh()
    check(!f.manager.currentState.active && PatchgramRuntime.currentPremiumLeaseDeadline == nil, "Natural expiry closes paid access while newer renewal remains pending")
    check(PatchgramRuntime.revocationCount == revocations, "Natural expiry does not emit an explicit revocation watermark")
    renewal.respond(grant()); drain()
    check(f.manager.currentState.active, "Still-fresh pre-expiry renewal can authorize after old grant naturally expires")
    f.manager.deactivateThisDevice()
    check(PatchgramRuntime.revocationCount > revocations, "Explicit deactivation still emits runtime revocation")
    if !service.assertionCalls.isEmpty { service.assertionCalls.removeFirst().2(Data([25]), nil) }
    if !network.tasks.isEmpty { network.tasks.removeFirst().respond([:]); drain() }
}


do {
    let f = Fixture(boundKey: true)
    f.beginRefresh().respond(["error": "wrong legacy key", "code": "APP_ATTEST_INVALID"], status: 401); drain()
    network.tasks.removeFirst().respond(["challengeId": "invalid-key-repair", "challenge": "nonce", "expiresAt": ISO8601DateFormatter().string(from: Date().addingTimeInterval(300))]); drain()
    service.attestCalls.removeFirst().2(Data([26]), nil)
    let repair = network.tasks.removeFirst()
    let stagedKey = decryptPayload(repair)["attestKeyId"] as! String
    repair.respond(["repaired": true, "attestKeyId": stagedKey]); drain()
    check(!f.manager.currentState.active && f.attest.keyId == stagedKey, "Signed legacy-key mismatch repairs identity without granting from repair acknowledgment")
    service.assertionCalls.removeFirst().2(Data([27]), nil)
    network.tasks.removeFirst().respond(grant()); drain()
    check(f.manager.currentState.active && !f.attest.needsRepair(sessionId: "session"), "Legacy server-mismatched key recovers through separate fresh verified grant")
}
do {
    let f = Fixture(boundKey: true)
    f.beginRefresh().respond(["error": "wrong key", "code": "APP_ATTEST_INVALID"], status: 401); drain()
    network.tasks.removeFirst().respond(["challengeId": "conflicting-repair", "challenge": "nonce", "expiresAt": ISO8601DateFormatter().string(from: Date().addingTimeInterval(300))]); drain()
    service.attestCalls.removeFirst().2(Data([28]), nil)
    network.tasks.removeFirst().respond(["error": "conflict", "code": "APP_ATTEST_REPAIR_CONFLICT"], status: 409); drain()
    let generatedBefore = service.generatedKeys
    f.manager.refreshNow(); f.manager.refreshNow(); f.manager.refreshNow()
    check(f.attest.pendingRepair(sessionId: "session") == nil && network.tasks.isEmpty && service.assertionCalls.isEmpty && service.generatedKeys == generatedBefore, "Repair conflict cannot bypass fresh-key cooldown through repeated refreshes")
    check(!f.manager.currentState.active && f.manager.currentState.sessionId == "session", "Conflicting repair preserves session metadata while access remains denied")
}
// The 30-second check on a device without a session. `clear()` used to rewrite the stored state and the revocation on
// every tick; it runs once per launch and then only while there is something to revoke.
func freeFixture() -> Fixture {
    PatchgramRuntime.currentPremiumLeaseDeadline = nil
    PatchgramRuntime.premiumOfflineGrantSessionId = nil
    PatchgramRuntime.premiumDeviceSessionPresent = false
    PatchgramRuntime.revocationReachesDisk = true
    network.tasks.removeAll(); service.assertionCalls.removeAll(); service.attestCalls.removeAll()
    return Fixture(boundKey: false, boundSession: false)
}
do {
    let f = freeFixture()
    // The manager's own init clears the runtime once; the first check is the launch's full clear.
    let start = PatchgramRuntime.revocationCount
    f.manager.refreshNow()
    check(PatchgramRuntime.revocationCount == start + 1, "First check without a session clears")
    for _ in 0 ..< 20 { f.manager.refreshNow() }
    check(PatchgramRuntime.revocationCount == start + 1, "Later idle checks do not clear again")
    f.defaults.set(Data([1]), forKey: "patchgram.premium.state")
    f.manager.refreshNow()
    check(f.defaults.data(forKey: "patchgram.premium.state") == Data([1]), "Idle checks write nothing to the defaults")

    PatchgramRuntime.currentPremiumLeaseDeadline = PatchgramPremiumLeaseClock.now + 60
    f.manager.refreshNow()
    check(PatchgramRuntime.currentPremiumLeaseDeadline == nil && PatchgramRuntime.revocationCount == start + 2, "Access that appears without a session is revoked")
    f.manager.refreshNow()
    check(PatchgramRuntime.revocationCount == start + 2, "And then left alone again")

    PatchgramRuntime.premiumDeviceSessionPresent = true
    f.manager.refreshNow()
    check(PatchgramRuntime.revocationCount == start + 3, "A session mark without a session is cleared")
    PatchgramRuntime.premiumDeviceSessionPresent = false

    PatchgramRuntime.revocationReachesDisk = false
    PatchgramRuntime.currentPremiumLeaseDeadline = PatchgramPremiumLeaseClock.now + 60
    f.manager.refreshNow(); f.manager.refreshNow()
    check(PatchgramRuntime.revocationCount == start + 5, "A revocation that did not reach the disk is retried on every check")
    PatchgramRuntime.revocationReachesDisk = true
    f.manager.refreshNow(); f.manager.refreshNow()
    check(PatchgramRuntime.revocationCount == start + 6, "Retries stop once it did")
}
do {
    // A new process clears again, whatever the last one did.
    let f = freeFixture()
    f.manager.refreshNow(); f.manager.refreshNow()
    let start = PatchgramRuntime.revocationCount
    let key = f.signingKey
    let restarted = PatchgramPremiumManager(defaults: f.defaults, appAttest: PatchgramAppAttest(defaults: f.defaults), deviceSigningKeyProvider: { _ in .legacy(key) })
    let afterInit = PatchgramRuntime.revocationCount
    restarted.refreshNow(); restarted.refreshNow()
    check(afterInit == start + 1 && PatchgramRuntime.revocationCount == afterInit + 1, "Each launch clears once")
}
do {
    // An activation in flight is never cut off, and what it leaves behind is cleared.
    let f = freeFixture()
    f.manager.refreshNow()
    let start = PatchgramRuntime.revocationCount
    f.manager.beginActivation { _ in }
    f.manager.refreshNow()
    check(PatchgramRuntime.revocationCount == start, "Minting a challenge postpones the clear")
    service.attestCalls.removeFirst().2(Data([40]), nil)
    let enrollment = network.tasks.removeFirst()
    let challengeId = envelope(enrollment)["requestId"] as! String
    enrollment.respond(["challengeId": challengeId, "activationUrl": "https://t.me/test?start=activate", "expiresAt": ISO8601DateFormatter().string(from: Date().addingTimeInterval(300)), "status": "pending"]); drain()
    let pending = PatchgramRuntime.revocationCount
    f.manager.refreshNow()
    check(PatchgramRuntime.revocationCount == pending && f.manager.currentState.activationURL != nil, "A pending activation survives the check")
    check(service.assertionCalls.count == 1, "Pending activation polls its challenge")
    service.assertionCalls.removeFirst().2(Data([41]), nil)
    network.tasks.removeFirst().respond(["challengeId": challengeId, "activationUrl": "https://t.me/test?start=activate", "expiresAt": ISO8601DateFormatter().string(from: Date().addingTimeInterval(300)), "status": "expired"]); drain()
    check(f.manager.currentState.activationURL == nil && f.manager.currentState != .inactive, "Expired activation leaves its key version behind")
    f.manager.refreshNow()
    check(f.manager.currentState == .inactive, "The next check clears what an abandoned activation left")
    let cleared = PatchgramRuntime.revocationCount
    f.manager.refreshNow()
    check(PatchgramRuntime.revocationCount == cleared, "And later checks are idle")
}
do {
    // A challenge prepared by the Premium screen is dropped by the next check, as before.
    let f = freeFixture()
    f.manager.refreshNow()
    f.manager.prewarmActivation(); drain()
    service.attestCalls.removeFirst().2(Data([42]), nil)
    let enrollment = network.tasks.removeFirst()
    enrollment.respond(["challengeId": envelope(enrollment)["requestId"] as! String, "activationUrl": "https://t.me/test?start=activate", "expiresAt": ISO8601DateFormatter().string(from: Date().addingTimeInterval(300)), "status": "pending"]); drain()
    let start = PatchgramRuntime.revocationCount
    f.manager.refreshNow(); f.manager.refreshNow()
    check(PatchgramRuntime.revocationCount == start + 1, "A prepared challenge is cleared once")
}
do {
    // Deactivation and a signed rejection go through `clear()` itself, never through the idle check.
    let f = Fixture()
    f.beginRefresh().respond(grant()); drain()
    check(f.manager.currentState.active, "Fixture is active")
    let start = PatchgramRuntime.revocationCount
    f.beginRefresh().respond(["error": "gone", "code": PatchgramConst.Premium.sessionInactiveCode], status: 401); drain()
    check(f.manager.currentState == .inactive && PatchgramRuntime.currentPremiumLeaseDeadline == nil && PatchgramRuntime.revocationCount > start, "Signed rejection revokes at once")
    let rejected = PatchgramRuntime.revocationCount
    f.manager.refreshNow()
    check(PatchgramRuntime.revocationCount == rejected, "Nothing is left for the idle check after it")
}
do {
    // Every combination: the clear is redundant only when all seven hold.
    var redundant = 0
    for bits in 0 ..< 128 {
        let flag = { (index: Int) -> Bool in bits & (1 << index) != 0 }
        let value = PatchgramPremiumIdleCheck(clearedThisLaunch: flag(0), stateIsInactive: flag(1), hasPendingActivation: !flag(2), hasRequestInFlight: !flag(3), deviceSessionPresent: !flag(4), runtimeGrantsAccess: !flag(5), revocationIsPersisted: flag(6)).clearIsRedundant
        if value { redundant += 1 }
        if value != (bits == 127) { failures += 1; print("FAIL: combination \(bits)") }
    }
    check(redundant == 1, "Only one of the 128 combinations skips the clear")
}
exit(failures == 0 ? 0 : 1)
