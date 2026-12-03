import Foundation

enum WalletContext {
    struct PreparedBackupDisable: Equatable, Sendable {}
    enum FatalStorageError: Equatable, Sendable { case corrupted }
    enum SynchronizationError: Error { case network, timeout, http, unavailable, invalidData, engine }
    // WALLET_ERROR
}
struct WalletGetNftsError: Error {}
enum PasscodeError: Error { case cancelled, staleAuthorization, generic }
enum WalletClientError: Error {
    case KeyRotationUnavailable(String)
    case Other
    case EmulationRejected(String, Int32?, Int32?)
    case InsufficientBalance(String, String)
    case InsufficientBalanceForFees(String, String, String)
}
enum WalletSendTransferError: Error { case keyMismatch }
struct TonConnectFailure: Error { let message: String }
struct TonApiRequestError: Error {}
enum TelegramCore {
    enum WalletOperationError: Error {
        case generic, network, preflightNetwork, requestPassword, invalidPassword, twoStepAuthMissing
        case passwordTooFresh(Int32), sessionTooFresh(Int32)
        case backupDisabled, backupNotAvailable, replacementInvalid, publicKeyInvalid, proofInvalid, proofExpired
        case rotationNotFound, tokenInvalid, tokenExpired, clientKeyInvalid, partUnavailable, invalidBackupData
    }
}
func sanitizedWalletEngineDiagnostic(_ value: String) -> String { "redacted" }
func patchgramLocalized(_ key: String) -> String { key }
func walletAuthorizationErrorMessage(_ error: WalletContext.WalletError, strings: PresentationStrings) -> (title: String, text: String)? { nil }
struct PresentationStrings {
    // PRESENTATION_STRINGS
    struct Formatted { let string: String }
    func Wallet_Backup_RequiredBalanceText(_ value: String) -> Formatted { Formatted(string: "required:" + value) }
}
// ERROR_MAPPING
struct Screen {
    var rotatingPrivateKey: Bool
    func disableBackupFeeText(_ value: Int64) -> String { String(value) }
    // ERROR_PRESENTATION
}

var failures = 0
var checks = 0
func check(_ result: Bool, _ name: String) {
    checks += 1
    if !result { failures += 1; print("FAIL: " + name) }
}
let fixtures: [(String, String)] = [
    ("the wallet's key-change history cannot recover its anchor", "keyRotationHistoryInvalid"),
    ("the recovered anchor does not match the protected wallet", "keyRotationHistoryInvalid"),
    ("the wallet's complete key-change history could not be verified", "keyRotationHistoryUnavailable"),
    ("the protected signing key is not the wallet's current key", "recoveryPhraseOutdated"),
    ("the current wallet signing key could not be verified", "network"),
    ("some future preparation failure", "keyRotationPreparationFailed")
]
for (diagnostic, expected) in fixtures {
    check(String(describing: walletError(WalletClientError.KeyRotationUnavailable(diagnostic))) == expected, "typed preparation reason: " + expected)
}
check(walletKeyRotationPreviewError(WalletClientError.EmulationRejected("redacted", 0, 37)) == .insufficientBalanceForRotationFees, "rotation action 37 reports insufficient fees without invented amount")
for code: Int32 in [13, -14, 40] {
    check(walletKeyRotationPreviewError(WalletClientError.EmulationRejected("redacted", code, nil)) == nil, "compute failure is not guessed to be insufficient balance")
}
check(walletKeyRotationPreviewError(WalletClientError.EmulationRejected("redacted", 0, 40)) == nil, "ambiguous action 40 remains generic")
let screen = Screen(rotatingPrivateKey: true)
let strings = PresentationStrings()
let broken = walletError(WalletClientError.KeyRotationUnavailable(fixtures[0].0))
check(screen.disableBackupErrorMessage(broken, strings: strings).text == "Wallet_PrivateKey_HistoryInvalidText", "broken recovery history has its own message")
let offline = walletError(WalletClientError.KeyRotationUnavailable(fixtures[2].0))
check(screen.disableBackupErrorMessage(offline, strings: strings).text == "Wallet_PrivateKey_HistoryUnavailableText", "provider failure remains retryable and distinct from broken history")
check(screen.disableBackupErrorMessage(.insufficientBalanceForRotationFees, strings: strings).text == "Wallet_PrivateKey_InsufficientRotationFundsText", "insufficient rotation fee with no estimate has honest distinct explanation")
let unknown = walletError(WalletClientError.KeyRotationUnavailable("unknown"))
check(screen.disableBackupErrorMessage(unknown, strings: strings).text == "Wallet_PrivateKey_PreparationErrorText", "preparation failure does not claim backup was disabled")
check(screen.disableBackupErrorMessage(.engine("redacted"), strings: strings).text == "Wallet_PrivateKey_ChangeErrorText", "unknown rotation error does not use backup-disable error")
check(screen.disableBackupErrorMessage(.network, strings: strings, preparing: true).text == "Wallet_PrivateKey_PreparationErrorText", "preparation network error is not described as a failed backup change")
check(screen.disableBackupErrorMessage(.network, strings: strings).text == "Wallet_PrivateKey_ChangeErrorText", "post-submission network error never claims no transaction was sent")
check(screen.disableBackupErrorMessage(.recoveryPhraseOutdated, strings: strings).text == "Wallet_PrivateKey_ChangedText", "outdated private key does not request an unrelated 24-word phrase")
let funds = walletError(WalletClientError.InsufficientBalanceForFees("0", "100", "25"))
check(funds == .insufficientBalance(required: 125), "real insufficient balance preserves amount plus fee")
check(screen.disableBackupErrorMessage(funds, strings: strings).text == "required:125", "balance failure keeps required balance message")
check(Screen(rotatingPrivateKey: false).disableBackupErrorMessage(nil, strings: strings).text == "Wallet_Backup_DisableErrorText", "actual backup disable keeps its own message")
print("\(checks - failures)/\(checks) wallet rotation error checks passed")
if failures > 0 { exit(1) }
