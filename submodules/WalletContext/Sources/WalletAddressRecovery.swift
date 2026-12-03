import Foundation
import WalletEngineFFI

@available(macOS 10.15, *)
public extension WalletContext {
    /// Portable backup for a rotated WalletTg account. The words are the current
    /// signing half; the address identifies the original account during recovery.
    struct AddressRecoveryPhrase: Equatable, Sendable {
        public let address: String
        public let words: [String]

        public var completeSecret: String {
            self.address + " " + self.words.joined(separator: " ")
        }
    }
}

/// Only the external address + 12-word form. This never treats a raw key as an address.
@available(macOS 10.15, *)
func walletAddressRecoveryPhrase(words: [String]) -> WalletContext.AddressRecoveryPhrase? {
    let tokens = normalizedEngineMnemonic(words)
    guard tokens.count == 13,
          let info = try? parseTonAddress(value: tokens[0]), info.workchain == 0 else { return nil }
    if case let .userFriendly(_, testnet) = info.format, testnet { return nil }
    let signingWords = Array(tokens.dropFirst())
    guard detectMnemonicSchemes(words: signingWords).contains(.rotation),
          let address = try? convertTonAddress(value: info.raw, format: .userFriendly(bounceable: false, testnet: false)) else { return nil }
    return WalletContext.AddressRecoveryPhrase(address: address, words: signingWords)
}

@available(macOS 10.15, *)
func walletImportSecretIsValid(words: [String]) -> Bool {
    walletAddressRecoveryPhrase(words: words) != nil || walletSecretIsValid(words: normalizedEngineMnemonic(words))
}

/// Builds a candidate portable representation. Omitting the anchor is safe only
/// after verifiedWalletRecoveryExport succeeds, or during a new rotation whose
/// engine preflight already verified recovery history.
@available(macOS 10.15, *)
func walletAddressRecoveryCandidate(words: [String]) -> WalletContext.AddressRecoveryPhrase? {
    if let external = walletAddressRecoveryPhrase(words: words) { return external }
    let tokens = normalizedEngineMnemonic(words)
    guard tokens.count == 13, detectPrivateKey(words: tokens),
          let address = try? privateKeyAddress(phrase: tokens.joined(separator: " "), network: .mainnet) else { return nil }
    return WalletContext.AddressRecoveryPhrase(address: address, words: Array(tokens.dropFirst()))
}

@available(macOS 10.15, *)
func walletImportSecretsMatch(_ lhs: [String], _ rhs: [String]) -> Bool {
    if let left = walletAddressRecoveryCandidate(words: lhs), let right = walletAddressRecoveryCandidate(words: rhs) {
        return walletEngineAddressesEqual(left.address, right.address) && left.words == right.words
    }
    return walletSecretsMatch(lhs, rhs)
}

/// Verification of a full backup must not accept a shorter address-only form:
/// its anchor may be impossible to recover from the wallet's older history.
@available(macOS 10.15, *)
func walletRecoveryBackupMatches(input: [String], expected: [String]) -> Bool {
    if detectPrivateKey(words: normalizedEngineMnemonic(expected)) {
        return walletSecretsMatch(input, expected)
    }
    return walletImportSecretsMatch(input, expected)
}

/// The recovery service returns a canonical secret, but cannot choose a different
/// wallet or an obsolete signing key. These checks run before any key is staged.
@available(macOS 10.15, *)
func recoverWalletAddressWords(
    recovery: WalletContext.AddressRecoveryPhrase,
    accountState: () async throws -> WalletContext.WalletAccountState,
    publicKey: () async throws -> Data,
    recover: ([String]) async throws -> [String]
) async throws -> [String] {
    let expectedSigningKey = try rotationMnemonicPublicKey(phrase: recovery.words.joined(separator: " "))
    guard expectedSigningKey.count == 32 else { throw WalletContext.WalletError.invalidMnemonic }
    func verifyCurrentKey() async throws {
        try Task.checkCancellation()
        guard case .active = try await accountState() else { throw WalletContext.WalletError.unavailable }
        let key = try await publicKey()
        guard key.count == 32 else { throw WalletContext.WalletError.network }
        guard key == expectedSigningKey else { throw WalletContext.WalletError.recoveryPhraseOutdated }
    }
    try await verifyCurrentKey()
    let recovered = normalizedEngineMnemonic(try await recover(recovery.words))
    try Task.checkCancellation()
    guard recovered.count == 13, detectPrivateKey(words: recovered),
          let address = try? privateKeyAddress(phrase: recovered.joined(separator: " "), network: .mainnet),
          walletEngineAddressesEqual(address, recovery.address),
          try walletMnemonicSigningPublicKey(words: recovered) == expectedSigningKey else {
        throw WalletContext.WalletError.walletKeyMismatch
    }
    // Re-read after indexer lookup: a newer rotation may have landed in between.
    try await verifyCurrentKey()
    try Task.checkCancellation()
    return recovered
}

/// Never discard the only usable anchor from a legacy backup when history is
/// missing, stale, or malformed. The UI receives external words only after proof
/// that the same complete secret can be reconstructed from them.
@available(macOS 10.15, *)
func verifiedWalletRecoveryExport(
    words: [String],
    recover: (WalletContext.AddressRecoveryPhrase) async throws -> [String]
) async throws -> [String] {
    let canonical = normalizedEngineMnemonic(words)
    guard canonical.count == 13, detectPrivateKey(words: canonical),
          let candidate = walletAddressRecoveryCandidate(words: canonical) else { return canonical }
    do {
        try Task.checkCancellation()
        let recovered = try await recover(candidate)
        try Task.checkCancellation()
        guard walletSecretsMatch(canonical, recovered) else { return canonical }
        return [candidate.address] + candidate.words
    } catch is CancellationError {
        throw CancellationError()
    } catch {
        try Task.checkCancellation()
        return canonical
    }
}
