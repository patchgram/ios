import Foundation
import CryptoKit
import Security

// Call recordings are the most sensitive thing this app writes to disk: the audio of both sides of a
// conversation, in the clear, sitting in a directory that used to be part of every device backup.
//
// They are now encrypted at rest with AES-256-GCM under a key that lives in the keychain, not in the
// container, so a container dump yields ciphertext. What this does not do is hide a recording while
// it is being used: playing, sharing or sending one materialises a plaintext copy in a cache
// directory (see PatchgramCallRecordingStore.decryptedURL), because AVPlayer and the share sheet
// take a file URL. That copy is purged on launch and when the recordings screen closes.
//
// Encryption is framed rather than whole-file on purpose. A WAV recording of an hour-long call runs
// to a few hundred megabytes, and sealing it in one piece would mean holding the plaintext and the
// ciphertext in memory at once.
public enum PatchgramCallRecordingCrypto {
    private static let magic = Data("PGCR1".utf8)
    private static let chunkSize = 1 * 1024 * 1024
    private static let keychainService = "cc.patchgram.callRecordings"
    private static let keychainAccount = "key-v1"

    public static func isEncrypted(url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return false
        }
        defer { try? handle.close() }
        let header = (try? handle.read(upToCount: self.magic.count)) ?? Data()
        return header == self.magic
    }

    // MARK: - Whole-value helpers, for the small JSON sidecar

    public static func seal(_ data: Data) -> Data? {
        guard let key = self.key(), let sealed = try? AES.GCM.seal(data, using: key).combined else {
            return nil
        }
        var result = self.magic
        result.append(sealed)
        return result
    }

    public static func open(_ data: Data) -> Data? {
        guard data.count > self.magic.count, data.prefix(self.magic.count) == self.magic, let key = self.key() else {
            return nil
        }
        let body = data.suffix(from: data.startIndex + self.magic.count)
        guard let box = try? AES.GCM.SealedBox(combined: body) else {
            return nil
        }
        return try? AES.GCM.open(box, using: key)
    }

    // MARK: - Streaming file helpers

    @discardableResult
    public static func encryptFile(at sourceURL: URL, to destinationURL: URL) -> Bool {
        guard let key = self.key() else {
            return false
        }
        guard let input = try? FileHandle(forReadingFrom: sourceURL) else {
            return false
        }
        defer { try? input.close() }
        try? FileManager.default.removeItem(at: destinationURL)
        guard FileManager.default.createFile(atPath: destinationURL.path, contents: nil, attributes: [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
        ]), let output = try? FileHandle(forWritingTo: destinationURL) else {
            return false
        }
        defer { try? output.close() }

        do {
            try output.write(contentsOf: self.magic)
            while true {
                let chunk = try input.read(upToCount: self.chunkSize) ?? Data()
                if chunk.isEmpty {
                    break
                }
                guard let sealed = try AES.GCM.seal(chunk, using: key).combined else {
                    return false
                }
                var length = UInt32(sealed.count).bigEndian
                try withUnsafeBytes(of: &length) { try output.write(contentsOf: Data($0)) }
                try output.write(contentsOf: sealed)
            }
        } catch {
            try? FileManager.default.removeItem(at: destinationURL)
            return false
        }
        return true
    }

    @discardableResult
    public static func decryptFile(at sourceURL: URL, to destinationURL: URL) -> Bool {
        guard let key = self.key() else {
            return false
        }
        guard let input = try? FileHandle(forReadingFrom: sourceURL) else {
            return false
        }
        defer { try? input.close() }
        guard let header = try? input.read(upToCount: self.magic.count), header == self.magic else {
            return false
        }
        try? FileManager.default.removeItem(at: destinationURL)
        guard FileManager.default.createFile(atPath: destinationURL.path, contents: nil, attributes: [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
        ]), let output = try? FileHandle(forWritingTo: destinationURL) else {
            return false
        }
        defer { try? output.close() }

        do {
            while true {
                guard let lengthData = try input.read(upToCount: 4), !lengthData.isEmpty else {
                    break
                }
                guard lengthData.count == 4 else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let length = lengthData.withUnsafeBytes { $0.load(as: UInt32.self).bigEndian }
                // A corrupt or hostile length must not turn into an allocation the size of the file.
                guard length > 0, length <= UInt32(self.chunkSize + 1024) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                guard let sealedData = try input.read(upToCount: Int(length)), sealedData.count == Int(length) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let box = try AES.GCM.SealedBox(combined: sealedData)
                let plaintext = try AES.GCM.open(box, using: key)
                try output.write(contentsOf: plaintext)
            }
        } catch {
            try? FileManager.default.removeItem(at: destinationURL)
            return false
        }
        return true
    }

    // MARK: - Key

    // Kept out of the container deliberately, and pinned to this device: after-first-unlock rather
    // than when-unlocked because a recording can be finalised while the screen is locked, at the end
    // of a call taken with the phone against an ear.
    private static func key() -> SymmetricKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: self.keychainService,
            kSecAttrAccount as String: self.keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data, data.count == 32 {
            return SymmetricKey(data: data)
        }

        var keyData = Data(count: 32)
        let generated = keyData.withUnsafeMutableBytes { buffer -> Int32 in
            guard let baseAddress = buffer.baseAddress else {
                return -1
            }
            return SecRandomCopyBytes(kSecRandomDefault, 32, baseAddress)
        }
        guard generated == errSecSuccess else {
            return nil
        }
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: self.keychainService,
            kSecAttrAccount as String: self.keychainAccount,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecAttrSynchronizable as String: false,
            kSecValueData as String: keyData
        ]
        guard SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess else {
            return nil
        }
        return SymmetricKey(data: keyData)
    }
}
