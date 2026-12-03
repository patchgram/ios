import Foundation
import CryptoKit

// Controlled FFI boundary: recognize encoded Ed25519 fixture seeds/pairs;
// derive actual Ed25519 public keys with CryptoKit. Mnemonics intentionally
// recognize only our fixed fixtures; this does not duplicate Rust BIP-39 logic.
enum WalletContext {
    enum WalletError: Error { case invalidMnemonic }
}
enum FixtureScheme { case rotation }
let halfA = Array(repeating: "abandon", count: 12)
let halfB = Array(repeating: "ability", count: 12)
let halfC = Array(repeating: "able", count: 12)
func tokens(_ words: [String]) -> [String] {
    words.flatMap { $0.split(whereSeparator: { $0.isWhitespace }).map(String.init) }
}
func seed(_ token: String) -> Data? {
    let digits = token.lowercased().hasPrefix("0x") ? String(token.dropFirst(2)) : token
    var decoded: Data?
    if (digits.count == 64 || digits.count == 128), digits.allSatisfy({ $0.isHexDigit }) {
        var bytes = Data()
        var i = digits.startIndex
        while i < digits.endIndex {
            let end = digits.index(i, offsetBy: 2)
            guard let byte = UInt8(digits[i..<end], radix: 16) else { return nil }
            bytes.append(byte)
            i = end
        }
        decoded = bytes
    } else {
        var base64 = token.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        decoded = Data(base64Encoded: base64)
    }
    guard let bytes = decoded, bytes.count == 32 || bytes.count == 64 else { return nil }
    let rawSeed = Data(bytes.prefix(32))
    if bytes.count == 64 {
        guard let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: rawSeed),
              key.publicKey.rawRepresentation == Data(bytes.suffix(32)) else { return nil }
    }
    return rawSeed
}
func detectMnemonicSchemes(words: [String]) -> [FixtureScheme] {
    let words = tokens(words)
    let valid = words == halfA || words == halfB || words == halfC || words == halfA + halfB
    return valid ? [.rotation] : []
}
var privateKeyDetectionInputs: [[String]] = []
func detectPrivateKey(words: [String]) -> Bool {
    privateKeyDetectionInputs.append(words)
    let words = tokens(words)
    guard let first = words.first, seed(first) != nil else { return false }
    return words.count == 1 || (words.count == 2 && seed(words[1]) != nil) || (words.count == 13 && !detectMnemonicSchemes(words: Array(words.dropFirst())).isEmpty)
}
func privateKeyPublicKey(phrase: String) throws -> Data {
    let words = tokens([phrase])
    guard detectPrivateKey(words: words), let raw = seed(words[0]) else { throw WalletContext.WalletError.invalidMnemonic }
    return try Curve25519.Signing.PrivateKey(rawRepresentation: raw).publicKey.rawRepresentation
}
func rotationMnemonicPublicKey(phrase: String) throws -> Data {
    let words = tokens([phrase])
    guard !detectMnemonicSchemes(words: words).isEmpty else { throw WalletContext.WalletError.invalidMnemonic }
    // Distinct fixture keys expose accidentally using anchor vs signing halves.
    let byte: UInt8 = words.prefix(12).elementsEqual(halfA) ? 0x11 : (words.prefix(12).elementsEqual(halfB) ? 0x22 : 0x33)
    return Data(repeating: byte, count: 32)
}

// This fixture does not exercise address imports; their real parsing boundary is
// covered by WalletAddressRecovery and the Rust engine address tests.
func parseTonAddress(value: String) throws -> String {
    throw WalletContext.WalletError.invalidMnemonic
}

// PRODUCTION_HELPERS

var failures: [String] = []
var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    checks += 1
    if !condition() { failures.append(label) }
}
func padded(_ text: String) -> Data {
    var bytes = Data(text.utf8)
    bytes.append(Data(repeating: 0x20, count: 215 - bytes.count))
    return bytes
}
let raw = Data((0..<32).map(UInt8.init))
let hex = raw.map { String(format: "%02x", $0) }.joined()
let base64 = raw.base64EncodedString()
let anchor = try privateKeyPublicKey(phrase: hex)
let rotated = [base64] + halfB
check(normalizedEngineMnemonic([base64]) == [base64], "preserve base64 case")
check(normalizedEngineMnemonic([" \(base64)\n"]) == [base64], "trim key without case changes")
check(normalizedEngineMnemonic([base64 + " " + halfB.map { $0.uppercased() }.joined(separator: " ")]) == rotated, "flatten one-element rotated secret and lowercase only words")
check(normalizedEngineMnemonic(halfA.map { $0.uppercased() }) == halfA, "normalize 12-word mnemonic")
check(normalizedEngineMnemonic((halfA + halfB).map { " \($0.uppercased()) " }) == halfA + halfB, "normalize 24-word mnemonic")
for secret in [[hex], [base64], [base64.replacingOccurrences(of: "=", with: "")], [hex] + halfB, [base64 + " " + halfB.joined(separator: " ")]] {
    check(WalletPhraseCodec.encode(words: secret) == nil, "reject private secret backup encode \(secret.count) tokens")
    check(WalletPhraseCodec.decode(padded(secret.joined(separator: " "))) == nil, "reject private secret backup decode \(secret.count) tokens")
}
privateKeyDetectionInputs.removeAll()
_ = WalletPhraseCodec.encode(words: [base64])
check(privateKeyDetectionInputs.first == [base64], "backup encode detects private key before lowercasing")
privateKeyDetectionInputs.removeAll()
let rawBackup = padded(base64)
_ = WalletPhraseCodec.decode(rawBackup)
check(privateKeyDetectionInputs.first == [String(data: rawBackup, encoding: .utf8)!], "backup decode detects original private key before lowercasing")
let mnemonicBackup = WalletPhraseCodec.encode(words: halfA)
check(mnemonicBackup != nil && mnemonicBackup!.count == 215, "mnemonic backup keeps padded length")
check(mnemonicBackup.flatMap(WalletPhraseCodec.decode) == halfA, "mnemonic backup round trip")
check((try? walletMnemonicSigningPublicKey(words: [base64])) == anchor, "unrotated private signing uses anchor")
check((try? walletMnemonicSigningPublicKey(words: rotated)) == Data(repeating: 0x22, count: 32), "rotated private signing uses suffix words")
check((try? walletMnemonicSigningPublicKey(words: halfA + halfB)) == Data(repeating: 0x22, count: 32), "24-word mnemonic signing regression")
// NEW_HELPER_FIXTURES_BEGIN
check(walletSecretIsValid(words: [hex]), "private key validates")
check(walletSecretIsRotated(words: [hex] + halfB), "private key plus 12 is rotated")
check(!walletSecretIsRotated(words: [hex]), "unrotated key is not rotated")
check(walletSecretIsRotated(words: halfA + halfB), "24-word mnemonic is rotated")
check(walletSecretsMatch([hex], [base64]), "canonical hex matches base64 retry")
check(walletSecretsMatch(["0x" + hex.uppercased()], [base64]), "prefixed uppercase hex matches base64")
check(walletSecretsMatch([hex] + halfB, [base64 + " " + halfB.joined(separator: " ")]), "rotated canonical secret matches single-string retry")
check(!walletSecretsMatch([hex] + halfB, [base64] + halfC), "different signing words do not match")
check(!walletSecretsMatch([hex], [base64] + halfB), "same anchor with changed signing key does not match")
check((try? walletSecretAnchorPublicKey(words: rotated)) == anchor, "rotated secret keeps private anchor")
let currentSeed = Data(repeating: 42, count: 32)
let currentHex = currentSeed.map { String(format: "%02x", $0) }.joined()
let currentPublicKey = try privateKeyPublicKey(phrase: currentHex)
check(walletSecretIsRotated(words: [hex, currentHex]), "two raw keys are rotated")
check((try? walletMnemonicSigningPublicKey(words: [hex, currentHex])) == currentPublicKey, "two-key import signs with current key")
check((try? walletSecretAnchorPublicKey(words: [hex, currentHex])) == anchor, "two-key import preserves anchor")
check(walletSecretsMatch([hex, currentHex], [base64, currentSeed.base64EncodedString()]), "two-key encodings match")
check(!walletSecretsMatch([hex, currentHex], [currentHex, hex]), "swapping keys changes identity")
// NEW_HELPER_FIXTURES_END
for failure in failures { print("FAIL: \(failure)") }
print("\(checks - failures.count)/\(checks) Swift private-key boundary checks passed")
if !failures.isEmpty { exit(1) }
