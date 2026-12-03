import Foundation
import CryptoKit

// Patchgram: the account manager's atomic state is a JSON file listing every account record, and
// each record carries an AccountBackupData attribute — the master datacenter auth key, the extra
// datacenter keys and the notification key. `Data` encodes to base64 in JSON, so the file was a
// readable, portable copy of every session on the device: drop it into another client and it signs
// in, no password and no code.
//
// It is now sealed at rest with a key derived from the device-specific encryption parameters, which
// since the database-key change live in the Secure Enclave. The sealed file is worth nothing off
// this device, and the derivation is domain-separated so the file never carries the database key
// itself.
enum AccountManagerAtomicStateProtection {
    private static let magic = Data("PGAS1".utf8)

    /// Derives the file key. Separated from the database key by a fixed label so that a leak of one
    /// never doubles as the other.
    static func key(deviceKey: Data, deviceSalt: Data) -> SymmetricKey {
        var input = Data("patchgram.atomicState.v1".utf8)
        input.append(deviceKey)
        input.append(deviceSalt)
        return SymmetricKey(data: SHA256.hash(data: input))
    }

    static func seal(_ data: Data, key: SymmetricKey) -> Data? {
        guard let sealed = try? AES.GCM.seal(data, using: key).combined else {
            return nil
        }
        var result = self.magic
        result.append(sealed)
        return result
    }

    static func open(_ data: Data, key: SymmetricKey) -> Data? {
        guard data.count > self.magic.count, data.prefix(self.magic.count) == self.magic else {
            return nil
        }
        let body = data.suffix(from: data.startIndex + self.magic.count)
        guard let box = try? AES.GCM.SealedBox(combined: body) else {
            return nil
        }
        return try? AES.GCM.open(box, using: key)
    }
}

/// The material the atomic state is sealed with, as handed in by whoever opens the account manager.
/// A missing key cannot open encrypted state or commit changes. Callers must wait for key access
/// instead of creating a second, plaintext version of the account list.
public struct AccountManagerAtomicStateKey {
    public let deviceKey: Data
    public let deviceSalt: Data

    public init(deviceKey: Data, deviceSalt: Data) {
        self.deviceKey = deviceKey
        self.deviceSalt = deviceSalt
    }

    var symmetricKey: SymmetricKey {
        return AccountManagerAtomicStateProtection.key(deviceKey: self.deviceKey, deviceSalt: self.deviceSalt)
    }
}
