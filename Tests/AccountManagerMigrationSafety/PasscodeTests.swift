import Foundation
import LocalAuthentication
final class MemoryStore: PasscodeStorage {
    var data: [String: Data] = [:]
    func read(_ account: String, context: LAContext?) throws -> Data? { data[account] }
    func write(_ data: Data, account: String, biometric: Bool) throws { self.data[account] = data }
    func remove(_ account: String) throws { data.removeValue(forKey: account) }
}
func require(_ condition: @autoclosure () throws -> Bool, _ message: String) rethrows {
    if try !condition() { fatalError(message) }
}
func expect(_ error: PasscodeError, _ body: () throws -> Void) {
    do { try body(); fatalError("expected \(error)") }
    catch let actual as PasscodeError { require(actual == error, "expected \(error), got \(actual)") }
    catch { fatalError("unexpected \(error)") }
}
let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: temp) }
let store = MemoryStore()
var now: TimeInterval = 1000
var boot: Int64 = 100
let credentials = PasscodeCredentialStore(storage: store, iterations: { 600_000 }, clock: { (boot, now) })
credentials.configureLock(directory: temp.path)
let decomposed = "cafe\u{301}"
let normalized = "caf\u{e9}"
let originalBytes = Data(decomposed.utf8)
require(originalBytes != Data(normalized.utf8), "fixture must distinguish NFC bytes")
try credentials.importLegacyAttempts(count: 5, bootTimestamp: 100, uptime: 970)
var called = false
expect(.invalidCode) {
    try credentials.migrateLegacyDigest(enteredCode: "wrong", kind: .alphanumeric, verify: { called = true; return Data($0.utf8) == originalBytes })
}
require(called, "five existing failures permit one attempt")
try require(credentials.cooldownRemaining() == 60, "sixth combined failure must lock")
called = false
expect(.cooldown(60)) {
    try credentials.migrateLegacyDigest(enteredCode: decomposed, kind: .alphanumeric, verify: { called = true; return Data($0.utf8) == originalBytes })
}
require(!called, "blocked input cannot invoke the digest verifier")
now += 61
try credentials.migrateLegacyDigest(enteredCode: decomposed, kind: .alphanumeric, verify: { Data($0.utf8) == originalBytes })
let session = try credentials.verify(normalized, scope: .appUnlock)
session.invalidate()
try credentials.importLegacyAttempts(count: 5, bootTimestamp: 100, uptime: 970)
try require(credentials.cooldownRemaining() == 0, "successful auth must not reimport old attempts")
try require(store.read("attempts", context: nil) == nil, "reimport marker survives successful verify")
print("PASS: exact legacy Unicode, normalized new credential, combined sixth attempt, blocked verifier, idempotent import")
let second = MemoryStore()
let other = PasscodeCredentialStore(storage: second, iterations: { 600_000 }, clock: { (boot, now) })
try other.importLegacyAttempts(count: 6, bootTimestamp: 100, uptime: Int32(now) - 25)
try require(other.cooldownRemaining() == 35, "existing cooldown retains remaining interval")
now += 5
try other.importLegacyAttempts(count: 6, bootTimestamp: 100, uptime: Int32(now) - 30)
try require(other.cooldownRemaining() == 30, "same snapshot cannot renew cooldown")
boot = 101
try require(other.cooldownRemaining() == 60, "reboot keeps legacy lock effective")
now += 10
try other.importLegacyAttempts(count: 6, bootTimestamp: 100, uptime: Int32(now) - 40)
try require(other.cooldownRemaining() == 50, "old-boot repeated snapshot cannot renew lock")
print("PASS: remaining cooldown, retry idempotence, reboot and stale snapshot behavior")
