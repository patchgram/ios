import Foundation

/// Presentation of an engine-validated private-key backup. The complete secret,
/// rather than the current signing seed alone, is required to restore its address.
struct WalletPrivateKeyBackupContent {
    let tokens: [String]
    let signingKey: String
    let recoveryAddress: String?

    init(tokens: [String], signingKey: String, recoveryAddress: String? = nil) {
        self.tokens = tokens
        self.signingKey = signingKey
        self.recoveryAddress = recoveryAddress
    }

    var completeSecret: String {
        if let recoveryAddress, !self.recoveryWords.isEmpty {
            return ([recoveryAddress] + self.recoveryWords).joined(separator: " ")
        }
        return self.tokens.joined(separator: " ")
    }
    var isRotated: Bool { self.tokens.count > 1 }
    var isLegacyKeyPair: Bool { self.tokens.count == 2 }
    var recoveryWords: [String] { self.tokens.count == 13 ? Array(self.tokens.dropFirst()) : [] }
    var requiresOriginalAddressKey: Bool { !self.recoveryWords.isEmpty && self.recoveryAddress == nil }

    func showsSigningKeyCopy(isViewing: Bool) -> Bool {
        // During verification only offer the exact backup the next screen checks.
        return isViewing && self.isRotated
    }

    func formattedKeys(addressLabel: String, signingLabel: String) -> String {
        func lines(_ key: String) -> String {
            var lines: [String] = []
            var index = key.startIndex
            while index < key.endIndex {
                let end = key.index(index, offsetBy: 16, limitedBy: key.endIndex) ?? key.endIndex
                lines.append(String(key[index..<end]))
                index = end
            }
            return lines.joined(separator: "\n")
        }
        guard let anchor = self.tokens.first else { return "" }
        if !self.isRotated { return lines(anchor) }
        let address = addressLabel + "\n" + lines(self.recoveryAddress ?? anchor)
        // Verified exports and preflighted rotations can use the wallet address.
        // When history cannot verify recovery, retain the original address key.
        if !self.recoveryWords.isEmpty { return address }
        return address + "\n\n" + signingLabel + "\n" + lines(self.signingKey)
    }
}
