import Foundation
import Security
import MtProtoKit

// "Gifts — Require confirmation for gift actions": which credential the confirmation prompt asks for.
//
// The default is `.twoStep` on purpose. It is the only method that is verified by Telegram rather
// than by this device, so a stolen unlocked phone cannot approve a gift transfer, and it is
// guaranteed to exist for an account that has Two-Step Verification set up. The user can trade that
// for convenience by picking biometrics, or for independence from the account by picking a local
// passcode.
public enum PatchgramGiftGuardMethod: Int32 {
    case twoStep = 0
    case biometrics = 1
    case passcode = 2
}

// Local passcode used only to confirm protected gift actions.
//
// The passcode itself is never stored — not in the app container, not in preferences, not in the
// keychain. What is stored is a PBKDF2-SHA512 digest of it under a fresh 32-byte random salt, so a
// container dump (or a keychain dump, which is strictly harder) yields nothing that can be replayed:
// recovering the passcode from the digest means brute-forcing it through the same iteration count.
//
// The record lives in the keychain rather than in the container precisely so it is not part of an
// iTunes/Finder backup or a file-level container dump, and it is pinned to this device:
//   - `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` keeps it out of backups and off other devices,
//   - `kSecAttrSynchronizable: false` keeps it out of iCloud Keychain.
public enum PatchgramGiftGuardPasscode {
    private static let service = "cc.patchgram.giftGuard.passcode"
    private static let account = "v1"

    // 4-byte version, 4-byte big-endian round count, 32-byte salt, then the digest.
    private static let recordVersion: UInt32 = 1
    private static let saltLength = 32
    // Deliberately expensive. This runs once per confirmation on a user-initiated action, so a few
    // hundred milliseconds is invisible here while multiplying the cost of an offline guess.
    private static let rounds: Int32 = 250_000

    public static var isSet: Bool {
        return self.loadRecord() != nil
    }

    @discardableResult
    public static func set(_ passcode: String) -> Bool {
        guard let passcodeData = passcode.data(using: .utf8), !passcodeData.isEmpty else {
            return false
        }
        var salt = Data(count: self.saltLength)
        let generated = salt.withUnsafeMutableBytes { buffer -> Int32 in
            guard let baseAddress = buffer.baseAddress else {
                return errSecParam
            }
            return SecRandomCopyBytes(kSecRandomDefault, self.saltLength, baseAddress)
        }
        guard generated == errSecSuccess else {
            return false
        }
        guard let digest = MTPBKDF2(passcodeData, salt, self.rounds) else {
            return false
        }

        var record = Data()
        var version = self.recordVersion.bigEndian
        withUnsafeBytes(of: &version) { record.append(contentsOf: $0) }
        var storedRounds = UInt32(bitPattern: self.rounds).bigEndian
        withUnsafeBytes(of: &storedRounds) { record.append(contentsOf: $0) }
        record.append(salt)
        record.append(digest)

        return self.storeRecord(record)
    }

    public static func verify(_ passcode: String) -> Bool {
        guard let record = self.loadRecord(), let passcodeData = passcode.data(using: .utf8) else {
            return false
        }
        let headerLength = 4 + 4 + self.saltLength
        guard record.count > headerLength else {
            return false
        }

        let version = record.subdata(in: 0 ..< 4).withUnsafeBytes { $0.load(as: UInt32.self).bigEndian }
        guard version == self.recordVersion else {
            return false
        }
        let storedRounds = Int32(bitPattern: record.subdata(in: 4 ..< 8).withUnsafeBytes { $0.load(as: UInt32.self).bigEndian })
        guard storedRounds > 0 else {
            return false
        }
        let salt = record.subdata(in: 8 ..< headerLength)
        let expected = record.subdata(in: headerLength ..< record.count)

        guard let digest = MTPBKDF2(passcodeData, salt, storedRounds) else {
            return false
        }
        return self.constantTimeEquals(digest, expected)
    }

    public static func remove() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: self.service,
            kSecAttrAccount as String: self.account
        ]
        SecItemDelete(query as CFDictionary)
    }

    // Compares in time independent of where the first difference is, so a caller cannot learn the
    // digest byte by byte from how long a rejection takes.
    private static func constantTimeEquals(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count, !lhs.isEmpty else {
            return false
        }
        var difference: UInt8 = 0
        for index in 0 ..< lhs.count {
            difference |= lhs[lhs.startIndex + index] ^ rhs[rhs.startIndex + index]
        }
        return difference == 0
    }

    private static func storeRecord(_ record: Data) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: self.service,
            kSecAttrAccount as String: self.account
        ]
        SecItemDelete(query as CFDictionary)

        var addQuery = query
        addQuery[kSecValueData as String] = record
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        addQuery[kSecAttrSynchronizable as String] = false
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    private static func loadRecord() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: self.service,
            kSecAttrAccount as String: self.account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else {
            return nil
        }
        return result as? Data
    }
}
