enum WalletImportScreenMode: Equatable {
    case importPrivateKey, importWallet, enterRecoveryPhrase, enableBackup
    case verify([String], Bool, Bool)
}
struct WalletInfo { let isPrivateKey: Bool }
enum WalletPhase { case wallet(WalletInfo), empty }
struct WalletState { let phase: WalletPhase }
struct WalletContextFixture {
    let stateValue: WalletState
    func isWalletImportSecretValid(secret: String) -> Bool { secret == "valid-private-backup" || secret == "address-and-twelve-words" }
    func requiresRecoveryPhraseRotation(words: [String]) -> Bool { words == ["anchor-key", "signing-key"] }
}
struct ImportComponent {
    let mode: WalletImportScreenMode
    let walletContext: WalletContextFixture
    var verificationDisplayNumbers: [Int] { [1] }
}
final class ImportFlow {
    var component: ImportComponent?
    var fieldCount = 0
    var isPrivateKeySelected = false
    init(mode: WalletImportScreenMode, privateWallet: Bool) {
        self.component = ImportComponent(mode: mode, walletContext: WalletContextFixture(stateValue: WalletState(phase: .wallet(WalletInfo(isPrivateKey: privateWallet)))))
    }
    // PRIVATE_MODE_PROPERTY
    // SECRET_SELECTION_PROPERTY
    // CURRENT_SECRET_PROPERTY
    func setupWordInputFields(displayNumbers: [Int], preserving: [String]) { fieldCount = displayNumbers.count }
    func configure() {
        let component = self.component!
        // FIELD_CONFIGURATION
    }
}
let keyRecovery = ImportFlow(mode: .enterRecoveryPhrase, privateWallet: true)
keyRecovery.configure()
check(keyRecovery.isPrivateKeyMode && keyRecovery.fieldCount == 1, "restoring a known private-key wallet uses one secure backup field")
let wordRecovery = ImportFlow(mode: .enterRecoveryPhrase, privateWallet: false)
wordRecovery.configure()
check(!wordRecovery.isPrivateKeyMode && wordRecovery.fieldCount == 12, "mnemonic recovery keeps its word fields")
let keyVerification = ImportFlow(mode: .verify(["valid-private-backup"], true, false), privateWallet: true)
keyVerification.configure()
check(keyVerification.isPrivateKeyMode && keyVerification.fieldCount == 1, "private-key confirmation uses one complete-backup field")

let addressWordsVerification = ImportFlow(mode: .verify(["address-and-twelve-words"], true, false), privateWallet: true)
addressWordsVerification.configure()
check(addressWordsVerification.isPrivateKeyMode && addressWordsVerification.fieldCount == 1, "address and twelve words are verified together in a secure pasteable field")

struct PreparedRotationFixture {
    var requiresFullBackup = false
    let words: [String]
    let updateSecretPhrase: Bool
}
struct RotationPresentationFixture {
    let rotatingPrivateKey: Bool
    var disableBackupFullBackup = false
    let component: ImportComponent? = ImportComponent(mode: .importPrivateKey, walletContext: WalletContextFixture(stateValue: WalletState(phase: .empty)))
    let preparedBackupDisable: PreparedRotationFixture?
    // LEGACY_ROTATION_PROPERTY
    // FULL_ROTATION_PROPERTY
    // ROTATION_TITLE_PROPERTY
}
let pendingKeys = PreparedRotationFixture(words: ["anchor-key", "signing-key"], updateSecretPhrase: true)
check(RotationPresentationFixture(rotatingPrivateKey: true, preparedBackupDisable: pendingKeys).isLegacyPrivateKeyRotation, "resuming a pending key pair uses legacy confirmation and completion text")
check(!RotationPresentationFixture(rotatingPrivateKey: true, preparedBackupDisable: PreparedRotationFixture(words: ["anchor-key"] + Array(repeating: "word", count: 12), updateSecretPhrase: true)).isLegacyPrivateKeyRotation, "a new twelve-word rotation keeps address-and-words confirmation")
check(!RotationPresentationFixture(rotatingPrivateKey: true, preparedBackupDisable: nil).isLegacyPrivateKeyRotation, "unprepared rotation does not assume a legacy candidate")
check(!RotationPresentationFixture(rotatingPrivateKey: false, preparedBackupDisable: pendingKeys).isLegacyPrivateKeyRotation, "ordinary backup changes retain their own presentation")

enum RotationPhaseFixture { case prepared, pending, confirmed }
struct RotationPhaseStateFixture { let phase: RotationPhaseFixture }
struct RotationPreviewCandidateFixture {
    var requiresFullBackup = false
    let words: [String]
    let rotation: RotationPhaseStateFixture?
}
struct AddressRecoveryFixture { let completeSecret: String }
struct PreviewWalletContextFixture {
    func addressRecoveryPhrase(words: [String], preparedRotation: Bool = false) -> AddressRecoveryFixture? {
        guard preparedRotation, words.count == 13 else { return nil }
        return AddressRecoveryFixture(completeSecret: (["wallet-address"] + Array(words.dropFirst())).joined(separator: " "))
    }
}
struct PreviewComponentFixture { let walletContext = PreviewWalletContextFixture() }
func previewWords(prepared: RotationPreviewCandidateFixture) -> [String] {
    let component = PreviewComponentFixture()
    // PREPARED_DISPLAY_WORDS
}
let canonicalPreviewWords = ["original-anchor"] + Array(repeating: "signing-word", count: 12)
let freshPreview = RotationPreviewCandidateFixture(words: canonicalPreviewWords, rotation: RotationPhaseStateFixture(phase: .prepared))
check(previewWords(prepared: freshPreview) == [(["wallet-address"] + Array(canonicalPreviewWords.dropFirst())).joined(separator: " ")], "only a freshly prepared rotation converts its UI preview to address and words")
check(freshPreview.words == canonicalPreviewWords, "preview conversion leaves canonical transaction candidate unchanged")
for phase: RotationPhaseFixture in [.pending, .confirmed] {
    check(previewWords(prepared: RotationPreviewCandidateFixture(words: canonicalPreviewWords, rotation: RotationPhaseStateFixture(phase: phase))) == canonicalPreviewWords, "resumed rotation retains the full original anchor and words")
}
check(previewWords(prepared: RotationPreviewCandidateFixture(words: canonicalPreviewWords, rotation: nil)) == canonicalPreviewWords, "backup without a fresh rotation retains canonical recovery data")
check(previewWords(prepared: RotationPreviewCandidateFixture(words: ["anchor-key", "signing-key"], rotation: RotationPhaseStateFixture(phase: .prepared))) == ["anchor-key", "signing-key"], "a raw key pair is never converted into words")

let fullPreview = RotationPreviewCandidateFixture(requiresFullBackup: true, words: canonicalPreviewWords, rotation: RotationPhaseStateFixture(phase: .prepared))
check(previewWords(prepared: fullPreview) == canonicalPreviewWords, "an explicitly prepared full-backup rotation must never substitute the wallet address for its original key")

func patchgramLocalized(_ key: String) -> String { key }
let resumedFull = PreparedRotationFixture(requiresFullBackup: true, words: canonicalPreviewWords, updateSecretPhrase: true)
check(RotationPresentationFixture(rotatingPrivateKey: true, preparedBackupDisable: resumedFull).isFullBackupPrivateKeyRotation, "resumed full-backup candidate determines recovery presentation without selecting another key")
check(RotationPresentationFixture(rotatingPrivateKey: true, preparedBackupDisable: resumedFull).privateKeyRotationTitle == "Wallet_PrivateKey_RotateFullBackup", "resumed anchor-and-words candidate has full-backup instructions")
let resumedRaw = PreparedRotationFixture(requiresFullBackup: true, words: ["anchor-key", "signing-key"], updateSecretPhrase: true)
check(RotationPresentationFixture(rotatingPrivateKey: true, preparedBackupDisable: resumedRaw).privateKeyRotationTitle == "Wallet_PrivateKey_LegacyPendingRotate", "old pending raw key pairs retain their distinct confirmation instead of claiming twelve words")

enum PreparationErrorFixture: Equatable {
    case keyRotationHistoryInvalid, keyRotationHistoryUnavailable, keyRotationPreparationFailed, network, authorizationCancelled, insufficientBalanceForRotationFees
    case insufficientBalance(required: Int64)
}
final class ProgressFixture { func set(_ value: Bool) {} }
final class FullBackupChoiceFixture {
    var rotatingPrivateKey = true
    var disableBackupFullBackup = false
    var preparedBackupDisable: PreparedRotationFixture?
    var isPreparingBackupDisable = false
    var disableBackupPreparationError: PreparationErrorFixture?
    var prepareRequests: [(fullBackup: Bool, openWordsWhenReady: Bool)] = []
    var disableBackupPreparationGeneration: UInt64 = 1
    var disableBackupPreparationController: String? = "preparation"
    var disableBackupPreparationProgress: ProgressFixture? = ProgressFixture()
    var contentUpdates = 0
    func endWalletFlow() {}
    func updateDisableBackupPreparationContent() { self.contentUpdates += 1 }
    func failPreparation(_ error: PreparationErrorFixture) {
        // PREPARATION_ERROR_ACTION
    }
    func dismissBackupWordsFlow() {
        self.disableBackupFullBackup = false
        self.preparedBackupDisable = nil
        self.rotatingPrivateKey = false
    }
    func restartMode(restarting: Bool) {
        let rotatePrivateKey = self.rotatingPrivateKey
        // RESTART_MODE
        _ = updateSecretPhrase
    }
    // FULL_ROTATION_PROPERTY
    // FALLBACK_PROPERTY
    func prepareDisableBackup(openWordsWhenReady: Bool) {
        self.prepareRequests.append((self.disableBackupFullBackup, openWordsWhenReady))
    }
    func chooseFullBackup() {
        // FALLBACK_ACTION
    }
}
let explicitChoice = FullBackupChoiceFixture()
explicitChoice.disableBackupPreparationError = .keyRotationHistoryInvalid
check(explicitChoice.canOfferFullBackupRotation, "invalid history offers an explicit full-backup choice")
check(explicitChoice.prepareRequests.isEmpty && !explicitChoice.disableBackupFullBackup, "detecting invalid history does not silently select or prepare a full-backup rotation")
explicitChoice.chooseFullBackup()
check(explicitChoice.prepareRequests.count == 1 && explicitChoice.prepareRequests[0].fullBackup && !explicitChoice.prepareRequests[0].openWordsWhenReady, "explicit fallback prepares full mode and leaves fee and backup review visible")
check(!explicitChoice.canOfferFullBackupRotation, "full mode cannot offer another fallback")
for error: PreparationErrorFixture? in [nil, .insufficientBalance(required: 1234567), .insufficientBalanceForRotationFees, .keyRotationHistoryUnavailable, .keyRotationPreparationFailed, .network] {
    let choice = FullBackupChoiceFixture()
    choice.disableBackupPreparationError = error
    check(!choice.canOfferFullBackupRotation, "only invalid history qualifies for fallback, never a fee shortage or transport failure")
    choice.chooseFullBackup()
    check(choice.prepareRequests.isEmpty && !choice.disableBackupFullBackup, "stale fallback action cannot bypass the current error")
}
for state in ["busy", "ordinary-backup", "resumed-full"] {
    let choice = FullBackupChoiceFixture()
    choice.disableBackupPreparationError = .keyRotationHistoryInvalid
    if state == "busy" { choice.isPreparingBackupDisable = true }
    if state == "ordinary-backup" { choice.rotatingPrivateKey = false }
    if state == "resumed-full" { choice.preparedBackupDisable = resumedFull }
    check(!choice.canOfferFullBackupRotation, "fallback is restricted to idle new private-key rotation")
    choice.chooseFullBackup()
    check(choice.prepareRequests.isEmpty, "ineligible flows do not prepare another key")
}

for error: PreparationErrorFixture in [.network, .insufficientBalance(required: 987654), .insufficientBalanceForRotationFees, .authorizationCancelled] {
    let retry = FullBackupChoiceFixture()
    retry.disableBackupFullBackup = true
    retry.isPreparingBackupDisable = true
    retry.failPreparation(error)
    check(retry.disableBackupFullBackup && !retry.isPreparingBackupDisable, "failed first preparation preserves full mode for an explicit retry")
    check(retry.contentUpdates == 1 && retry.prepareRequests.isEmpty, "preparation failure updates the alert without automatically preparing or submitting")
}
let expiry = FullBackupChoiceFixture()
expiry.disableBackupFullBackup = true
expiry.restartMode(restarting: true)
check(expiry.disableBackupFullBackup && expiry.rotatingPrivateKey, "expiry preserves the selected mode across flow teardown")
let resumedExpiry = FullBackupChoiceFixture()
resumedExpiry.preparedBackupDisable = resumedFull
resumedExpiry.restartMode(restarting: true)
check(resumedExpiry.disableBackupFullBackup && resumedExpiry.rotatingPrivateKey, "expired resumed candidate retains its full-backup requirement")
expiry.restartMode(restarting: false)
check(!expiry.disableBackupFullBackup, "starting a separate flow clears the previous full-backup choice")
