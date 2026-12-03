import Foundation
import MtProtoKit

// The app passcode used to be stored as the passcode itself — `PostboxAccessChallengeData` carried
// the literal string and entry compared against it. Anything that could read the account-manager
// database therefore read the passcode in the clear, and that database is decryptable from a
// container dump: its key sits next to it in the container as a plain file. People also tend to
// reuse the device passcode here, so the value is worth more than access to this app.
//
// The stored value is now a digest record instead. Verifying still works offline, but recovering the
// passcode from the record means brute-forcing it through the same iteration count.
//
// The case (`numericalPassword` / `plaintextPassword`) is deliberately left alone — the whole app
// switches on it to decide whether a passcode is set and which keyboard to show, and none of that
// needs the secret.
public enum PatchgramPasscodeDigest {
    private static let prefix = "pgpc1"
    private static let rounds: Int32 = 250_000
    private static let saltLength = 32

    // `pgpc1$rounds$salt$digest$length`. The length is kept because the entry screen sizes its dot
    // field from it (four digits or six) — that is not secret, and without it every numeric passcode
    // would render as a four-digit prompt.
    public static func makeRecord(_ passcode: String) -> String? {
        guard let passcodeData = passcode.data(using: .utf8), !passcodeData.isEmpty else {
            return nil
        }
        var salt = Data(count: self.saltLength)
        let generated = salt.withUnsafeMutableBytes { buffer -> Int32 in
            guard let baseAddress = buffer.baseAddress else {
                return -1
            }
            return SecRandomCopyBytes(kSecRandomDefault, self.saltLength, baseAddress)
        }
        guard generated == errSecSuccess, let digest = MTPBKDF2(passcodeData, salt, self.rounds) else {
            return nil
        }
        return [
            self.prefix,
            String(self.rounds),
            salt.base64EncodedString(),
            digest.base64EncodedString(),
            String(passcode.count)
        ].joined(separator: "$")
    }

    public static func isRecord(_ value: String) -> Bool {
        return value.hasPrefix(self.prefix + "$")
    }

    /// Verifies against a stored value, which may still be a pre-migration plaintext passcode.
    /// Falling back to a literal comparison is what keeps an existing passcode working across the
    /// update; the value is rewritten as a record by `PatchgramPasscodeDigest.migrate`, which needs
    /// no user input because the plaintext is right there.
    public static func verify(_ passcode: String, storedValue: String) -> Bool {
        guard self.isRecord(storedValue) else {
            return passcode == storedValue
        }
        let components = storedValue.components(separatedBy: "$")
        guard components.count == 5,
              let rounds = Int32(components[1]), rounds > 0,
              let salt = Data(base64Encoded: components[2]),
              let expected = Data(base64Encoded: components[3]),
              let passcodeData = passcode.data(using: .utf8),
              let digest = MTPBKDF2(passcodeData, salt, rounds) else {
            return false
        }
        return self.constantTimeEquals(digest, expected)
    }

    /// Digit count of the stored passcode, for sizing the entry field. Nil when the value predates
    /// the record format, in which case the caller still has the plaintext to measure.
    public static func passcodeLength(storedValue: String) -> Int? {
        guard self.isRecord(storedValue) else {
            return nil
        }
        let components = storedValue.components(separatedBy: "$")
        guard components.count == 5, let length = Int(components[4]) else {
            return nil
        }
        return length
    }

    /// Converts a stored passcode to a record, or returns nil when there is nothing to convert.
    public static func migrated(_ data: PostboxAccessChallengeData) -> PostboxAccessChallengeData? {
        switch data {
        case .none, .secured:
            return nil
        case let .numericalPassword(value):
            guard !self.isRecord(value), let record = self.makeRecord(value) else {
                return nil
            }
            return .numericalPassword(value: record)
        case let .plaintextPassword(value):
            guard !self.isRecord(value), let record = self.makeRecord(value) else {
                return nil
            }
            return .plaintextPassword(value: record)
        }
    }

    private static func constantTimeEquals(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else {
            return false
        }
        var difference: UInt8 = 0
        for index in 0 ..< lhs.count {
            difference |= lhs[index] ^ rhs[index]
        }
        return difference == 0
    }
}
