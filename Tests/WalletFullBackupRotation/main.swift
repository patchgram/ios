import Foundation

// MODEL
struct WalletInfo { let address = "same-wallet"; let publicKey = "old-signer" }
enum WalletError: Error, Equatable {
    case engine(String), previewFailed, insufficientBalance(required: Int64), historyInvalid, signingBlocked
}
struct RecoveryPhrase { let phrase: String }
struct PreparedKeyRotation {
    var replacementRecoveryPhrase = RecoveryPhrase(phrase: "original-anchor new-signing-words")
    var newPublicKey = Data(repeating: 7, count: 32)
    var validUntil: UInt64 = 1300
    var signedBoc = "signed-rotation"
    var seqno: UInt32 = 2
}
struct PrepareKeyRotationRequest { enum Kind { case external }; let validUntil: UInt64; let messageKind: Kind }
struct Emulation { var isIncomplete = false; var walletFeesNanograms = "100" }
struct SendPreview { var messageBocBase64 = "signed-rotation"; var validUntil: UInt64 = 1300; var emulation = Emulation() }
struct Balance { var currentValue: Int64? = 1000 }
struct State { var balance = Balance() }
func currentWalletTimestamp() -> Int32 { 1000 }
func walletSecretIsRotated(words: [String]) -> Bool { words == ["original-anchor", "new-signing-words"] }
func walletMnemonicSigningPublicKey(words: [String]) throws -> Data { Data(repeating: 7, count: 32) }
final class Client {
    var routes: [String] = []
    var strictFails = false
    var prepared = PreparedKeyRotation()
    func prepareKeyRotation(request: PrepareKeyRotationRequest) async throws -> PreparedKeyRotation {
        routes.append("strict")
        if strictFails { throw WalletError.historyInvalid }
        return prepared
    }
    func prepareKeyRotationWithFullBackup(request: PrepareKeyRotationRequest) async throws -> PreparedKeyRotation {
        routes.append("full")
        return prepared
    }
}
final class Runtime {
    let client = Client()
    var guardCalls: [String] = []
    var blocked = false
    var preview = SendPreview()
    func withFfi<T>(_ action: () async throws -> T) async rethrows -> T { try await action() }
    func ensureApiTransferAllowsSigning() async throws {
        guardCalls.append("transfer")
        if blocked { throw WalletError.signingBlocked }
    }
    func ensureKeyRotationAllowsSigning() async throws { guardCalls.append("rotation") }
    func requireClient() throws -> Client { client }
    func previewKeyRotation(operationId: String, signedBoc: String, seqno: UInt32, validUntil: UInt64) async throws -> SendPreview { preview }
    // RUNTIME
}
final class Operations {
    let runtime = Runtime()
    var currentState = State()
    // MATERIAL
}
@main struct Checks {
    static var count = 0
    static func check(_ value: Bool, _ label: String) {
        count += 1
        if !value { fatalError(label) }
    }
    static func main() async throws {
        let runtime = Runtime()
        _ = try await runtime.prepareKeyRotation(validUntil: 1300)
        check(runtime.client.routes == ["strict"], "default route stays strict")
        runtime.client.strictFails = true
        do {
            _ = try await runtime.prepareKeyRotation(validUntil: 1300)
            fatalError("strict rejection swallowed")
        } catch { check(error as? WalletError == .historyInvalid, "history rejection preserved without automatic fallback") }
        check(runtime.client.routes == ["strict", "strict"], "failure never invokes full mode")
        _ = try await runtime.prepareKeyRotation(validUntil: 1300, fullBackup: true)
        check(runtime.client.routes.last == "full", "explicit full mode uses new engine method")
        check(runtime.guardCalls == Array(repeating: ["transfer", "rotation"], count: 3).flatMap { $0 }, "both modes retain signing guards")
        runtime.blocked = true
        do {
            _ = try await runtime.prepareKeyRotation(validUntil: 1300, fullBackup: true)
            fatalError("signing guard bypassed")
        } catch { check(error as? WalletError == .signingBlocked, "full mode cannot bypass signing guard") }
        check(runtime.client.routes.count == 3, "blocked operation never reaches engine")
        let operations = Operations()
        let ordinary = try await operations.prepareBackupDisableMaterial(id: "one", info: WalletInfo(), fullBackup: false)
        check(!ordinary.requiresFullBackup, "strict candidate permits portable backup")
        let full = try await operations.prepareBackupDisableMaterial(id: "two", info: WalletInfo(), fullBackup: true)
        check(full.requiresFullBackup && full.words == ["original-anchor", "new-signing-words"], "full candidate retains anchor and signing material")
        check(full.walletAddress == "same-wallet" && full.networkFeeNanograms == 100, "same address and estimated fee retained")
        operations.currentState.balance.currentValue = 99
        do {
            _ = try await operations.prepareBackupDisableMaterial(id: "three", info: WalletInfo(), fullBackup: true)
            fatalError("underfunded preview accepted")
        } catch { check(error as? WalletError == .insufficientBalance(required: 100), "full mode retains fee gate") }
        operations.currentState.balance.currentValue = 1000
        operations.runtime.preview.messageBocBase64 = "different"
        do {
            _ = try await operations.prepareBackupDisableMaterial(id: "four", info: WalletInfo(), fullBackup: true)
            fatalError("unbound preview accepted")
        } catch { check(error as? WalletError == .previewFailed, "full mode retains BOC identity guard") }
        let noRotation = PreparedBackupDisable(id: "five", walletAddress: "same-wallet", walletPublicKey: "old-signer", words: ["backup"])
        check(!noRotation.requiresFullBackup && !noRotation.updateSecretPhrase, "ordinary backup disable defaults unaffected")
        print("\(count) full-backup routing/material checks passed")
    }
}
