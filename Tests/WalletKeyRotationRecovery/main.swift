import Foundation

// Persistence/network boundaries are inert data; the selector is production code.
struct WalletEngineDescriptorRecord {
    var schemaVersion = 2
    var network = "mainnet"
    var recordId = "record"
    var address = "wallet"
    var publicKey = Data(repeating: 1, count: 32)
    var signingPublicKey: Data? = Data(repeating: 2, count: 32)
    var secretRef: String? = "protected"
}
struct WalletEngineKeyRotationRecord {
    enum Phase { case candidateStored, submissionStarted, chainApplied, backupDisabled, previousRestored }
    var recordId = "record"
    var walletAddress = "wallet"
    var walletPublicKey = Data(repeating: 1, count: 32)
    var activeSecretRef = "protected"
    var previousPublicKey = Data(repeating: 2, count: 32)
    var newPublicKey = Data(repeating: 3, count: 32)
    var phase = Phase.chainApplied
}
func walletEngineAddressesEqual(_ lhs: String, _ rhs: String) -> Bool { lhs == rhs }
// PRODUCTION_SELECTOR

var failures: [String] = []
var checks = 0
func check(_ value: @autoclosure () -> Bool, _ label: String) {
    checks += 1
    if !value() { failures.append(label) }
}
let old = Data(repeating: 2, count: 32)
let new = Data(repeating: 3, count: 32)
var descriptor = WalletEngineDescriptorRecord()
var journal = WalletEngineKeyRotationRecord()
func accepted(_ descriptor: WalletEngineDescriptorRecord, _ journal: WalletEngineKeyRotationRecord?) -> [Data] {
    walletActivationSigningKeys(stored: descriptor, rotation: journal, serverAddress: "wallet", serverPublicKey: old)
}
check(accepted(descriptor, nil) == [old], "ordinary activation")
descriptor.signingPublicKey = new
check(accepted(descriptor, nil).isEmpty, "different key without journal is not accepted")
check(accepted(descriptor, journal).contains(new), "resume after chain confirmation before server registration")
journal.phase = .submissionStarted
check(accepted(descriptor, journal).contains(new), "crash before journal phase persisted")
descriptor.signingPublicKey = old
check(accepted(descriptor, journal).contains(new), "crash after secret promoted before descriptor persisted")
check(accepted(descriptor, journal).contains(old), "unconfirmed submission retains previous key")
descriptor.signingPublicKey = new
for mutation in 0..<5 {
    var invalid = journal
    switch mutation {
    case 0: invalid.recordId = "other"
    case 1: invalid.walletAddress = "other"
    case 2: invalid.walletPublicKey = Data(repeating: 7, count: 32)
    case 3: invalid.activeSecretRef = "other"
    default: invalid.previousPublicKey = Data(repeating: 7, count: 32)
    }
    check(accepted(descriptor, invalid).isEmpty, "reject mismatched journal field \(mutation)")
}
journal.phase = .candidateStored
check(accepted(descriptor, journal).isEmpty, "unsubmitted candidate cannot authorize new key")
descriptor.signingPublicKey = Data(repeating: 8, count: 32)
journal.phase = .chainApplied
check(accepted(descriptor, journal).isEmpty, "unrelated third key rejected")
descriptor.signingPublicKey = new
descriptor.network = "testnet"
check(accepted(descriptor, journal).isEmpty, "network mismatch rejected")
for failure in failures { print("FAIL: \(failure)") }
print("\(checks - failures.count)/\(checks) rotation recovery checks passed")
if !failures.isEmpty { exit(1) }
