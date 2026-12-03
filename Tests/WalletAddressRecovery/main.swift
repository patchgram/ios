import Foundation

public enum WalletContext {
    public enum WalletError: Error, Equatable {
        case invalidMnemonic, unavailable, network, recoveryPhraseOutdated, walletKeyMismatch
    }
    public enum WalletAccountState { case active, undeployed, unavailable }
}
enum Scheme { case rotation }
enum Network { case mainnet }
enum AddressFormat { case raw, userFriendly(bounceable: Bool, testnet: Bool) }
struct AddressInfo { let raw: String; let workchain: Int32; let format: AddressFormat }
let friendly = "UQFixtureCaseSensitiveAddress"
let bounceable = "EQFixtureCaseSensitiveAddress"
let rawAddress = "0:" + String(repeating: "a", count: 64)
let otherFriendly = "UQOtherFixtureAddress"
let otherRaw = "0:" + String(repeating: "b", count: 64)
let testnetFriendly = "kQFixtureTestnetAddress"
let anchor = String(repeating: "01", count: 32)
let otherAnchor = String(repeating: "02", count: 32)
let oldSigner = String(repeating: "03", count: 32)
let half = Array(repeating: "abandon", count: 11) + ["about"]
let otherHalf = Array(repeating: "zoo", count: 11) + ["wrong"]
func detectMnemonicSchemes(words: [String]) -> [Scheme] {
    return words == half || words == otherHalf || words == half + otherHalf ? [.rotation] : []
}
func detectPrivateKey(words: [String]) -> Bool {
    guard let first = words.first, [anchor, otherAnchor, oldSigner].contains(first) else { return false }
    return words.count == 1 || (words.count == 2 && [anchor, otherAnchor, oldSigner].contains(words[1]))
        || (words.count == 13 && !detectMnemonicSchemes(words: Array(words.dropFirst())).isEmpty)
}
func parseTonAddress(value: String) throws -> AddressInfo {
    if [friendly, bounceable, rawAddress, rawAddress.uppercased()].contains(value) {
        return AddressInfo(raw: rawAddress, workchain: 0, format: value.contains(":") ? .raw : .userFriendly(bounceable: value == bounceable, testnet: false))
    }
    if value == testnetFriendly { return AddressInfo(raw: rawAddress, workchain: 0, format: .userFriendly(bounceable: false, testnet: true)) }
    if value == otherFriendly || value == otherRaw { return AddressInfo(raw: otherRaw, workchain: 0, format: .raw) }
    if value == "-1:masterchain" { return AddressInfo(raw: value, workchain: -1, format: .raw) }
    throw WalletContext.WalletError.invalidMnemonic
}
func convertTonAddress(value: String, format: AddressFormat) throws -> String {
    let parsed = try parseTonAddress(value: value)
    if case .raw = format { return parsed.raw }
    return parsed.raw == rawAddress ? friendly : otherFriendly
}
func privateKeyAddress(phrase: String, network: Network) throws -> String {
    let words = phrase.split(separator: " ").map(String.init)
    guard detectPrivateKey(words: words) else { throw WalletContext.WalletError.invalidMnemonic }
    return words[0] == anchor ? friendly : otherFriendly
}
func privateKeyPublicKey(phrase: String) throws -> Data {
    let words = phrase.split(separator: " ").map(String.init)
    guard detectPrivateKey(words: words) else { throw WalletContext.WalletError.invalidMnemonic }
    return Data(repeating: words[0] == anchor ? 1 : 2, count: 32)
}
func rotationMnemonicPublicKey(phrase: String) throws -> Data {
    let words = phrase.split(separator: " ").map(String.init)
    guard !detectMnemonicSchemes(words: words).isEmpty else { throw WalletContext.WalletError.invalidMnemonic }
    return Data(repeating: words == half ? 7 : 8, count: 32)
}

@main struct Checks {
    static var count = 0
    static func check(_ value: @autoclosure () -> Bool, _ message: String) {
        count += 1
        guard value() else { fatalError(message) }
    }
    static func main() async throws {
        let canonical = [anchor] + half
        let backup = walletAddressRecoveryCandidate(words: canonical)!
        check(backup.address == friendly && backup.words == half, "portable candidate contains address and signing words")
        check(!backup.completeSecret.contains(anchor), "portable candidate omits anchor pending verification")
        check(walletAddressRecoveryPhrase(words: [backup.completeSecret]) == backup, "export reimports")
        check(walletAddressRecoveryPhrase(words: half + [friendly]) == backup, "words-first accepted")
        check(walletAddressRecoveryPhrase(words: [bounceable] + half) == backup, "bounceable canonicalized")
        check(walletAddressRecoveryPhrase(words: [rawAddress.uppercased()] + half) == backup, "raw address canonicalized")
        check(normalizedEngineMnemonic(half.map { $0.uppercased() } + [friendly]) == [friendly] + half, "normalization preserves trailing address case")
        for invalid in [[friendly.lowercased()] + half, [testnetFriendly] + half, ["-1:masterchain"] + half, [friendly] + Array(half.dropLast()), [friendly] + half + ["extra"], [friendly] + Array(repeating: "invalid", count: 12)] {
            check(walletAddressRecoveryPhrase(words: invalid) == nil, "invalid address/word backup rejected")
        }
        check(walletAddressRecoveryCandidate(words: [anchor, oldSigner]) == nil, "old raw pair needs rotation, not fake words")
        check(walletAddressRecoveryCandidate(words: [anchor]) == nil, "raw seed has no reversible words")
        check(walletImportSecretIsValid(words: [anchor, oldSigner]), "raw pair still importable")
        check(walletImportSecretIsValid(words: canonical), "legacy anchor+words still importable")
        check(walletImportSecretsMatch(canonical, [backup.completeSecret]), "verification compares external and canonical forms")
        check(!walletImportSecretsMatch(canonical, [friendly] + otherHalf), "wrong signing words rejected")
        check(!walletImportSecretsMatch(canonical, [otherFriendly] + half), "wrong address rejected")
        check(walletRecoveryBackupMatches(input: canonical, expected: canonical), "complete backup verifies")
        check(!walletRecoveryBackupMatches(input: [backup.completeSecret], expected: canonical), "full-backup verification requires anchor, not address substitute")
        check(walletRecoveryBackupMatches(input: canonical, expected: [backup.completeSecret]), "portable backup accepts equivalent complete backup")
        check(!walletRecoveryBackupMatches(input: [otherAnchor] + half, expected: canonical), "wrong anchor rejected for full backup")
        var events: [String] = []
        let recovered = try await recoverWalletAddressWords(recovery: backup, accountState: {
            events.append("state"); return .active
        }, publicKey: {
            events.append("key"); return Data(repeating: 7, count: 32)
        }, recover: { words in
            events.append("history"); check(words == half, "only signing words passed to recovery engine")
            return canonical
        })
        check(recovered == canonical, "canonical secret restored")
        check(events == ["state", "key", "history", "state", "key"], "fresh key checked before and after recovery")
        var recoveredCalled = false
        do {
            _ = try await recoverWalletAddressWords(recovery: backup, accountState: { .active }, publicKey: { Data(repeating: 8, count: 32) }, recover: { _ in
                recoveredCalled = true; return canonical
            })
            fatalError("stale words accepted")
        } catch WalletContext.WalletError.recoveryPhraseOutdated {
            check(!recoveredCalled, "obsolete words rejected before history or staging")
        }
        for wrongSecret in [[otherAnchor] + half, [anchor] + otherHalf, [anchor, oldSigner]] {
            do {
                _ = try await recoverWalletAddressWords(recovery: backup, accountState: { .active }, publicKey: { Data(repeating: 7, count: 32) }, recover: { _ in wrongSecret })
                fatalError("wrong recovered identity accepted")
            } catch WalletContext.WalletError.walletKeyMismatch { check(true, "recovered identity checked") }
        }
        var reads = 0
        do {
            _ = try await recoverWalletAddressWords(recovery: backup, accountState: { .active }, publicKey: {
                reads += 1; return Data(repeating: reads == 1 ? 7 : 8, count: 32)
            }, recover: { _ in canonical })
            fatalError("concurrent rotation accepted")
        } catch WalletContext.WalletError.recoveryPhraseOutdated { check(reads == 2, "rotation during recovery detected") }
        do {
            _ = try await recoverWalletAddressWords(recovery: backup, accountState: { .undeployed }, publicKey: { fatalError("undeployed getter") }, recover: { _ in fatalError("undeployed history") })
            fatalError("undeployed rotation accepted")
        } catch WalletContext.WalletError.unavailable { check(true, "undeployed address rejected") }
        do {
            _ = try await recoverWalletAddressWords(recovery: backup, accountState: { .active }, publicKey: { Data() }, recover: { _ in fatalError("malformed getter history") })
            fatalError("malformed getter accepted")
        } catch WalletContext.WalletError.network { check(true, "malformed getter fails closed") }
        do {
            _ = try await recoverWalletAddressWords(recovery: backup, accountState: { .active }, publicKey: { Data(repeating: 7, count: 32) }, recover: { _ in throw WalletContext.WalletError.network })
            fatalError("failed history replaced a wallet")
        } catch WalletContext.WalletError.network { check(true, "history failure propagates without fallback wallet") }
        let verifiedExport = try await verifiedWalletRecoveryExport(words: canonical, recover: { _ in canonical })
        check(verifiedExport == [friendly] + half, "verified history permits portable export")
        let missingHistoryExport = try await verifiedWalletRecoveryExport(words: canonical, recover: { _ in throw WalletContext.WalletError.network })
        check(missingHistoryExport == canonical, "missing history keeps complete anchor backup")
        let corruptHistoryExport = try await verifiedWalletRecoveryExport(words: canonical, recover: { _ in [otherAnchor] + half })
        check(corruptHistoryExport == canonical, "wrong recovered anchor keeps full backup")
        let staleExport = try await verifiedWalletRecoveryExport(words: canonical, recover: { _ in throw WalletContext.WalletError.recoveryPhraseOutdated })
        check(staleExport == canonical, "stale signing words keep full backup")
        let rawExport = try await verifiedWalletRecoveryExport(words: [anchor, oldSigner], recover: { _ in fatalError("raw pair cannot become words without rotation") })
        check(rawExport == [anchor, oldSigner], "old raw pair export remains intact")
        do {
            _ = try await verifiedWalletRecoveryExport(words: canonical, recover: { _ in throw CancellationError() })
            fatalError("cancelled export disclosed fallback backup")
        } catch is CancellationError { check(true, "export cancellation propagates") }
        print("\(count) address/word import, export and recovery checks passed")
    }
}
