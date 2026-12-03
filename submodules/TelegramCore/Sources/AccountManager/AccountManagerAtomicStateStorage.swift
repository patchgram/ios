import Darwin
import Foundation

// Only .missing permits first-run initialization. An unreadable or unauthenticated file is never
// evidence that the user has no accounts.
enum AccountManagerAtomicStateStorageError: Error {
    case missing
    case keyUnavailable
    case authenticationFailed
    case verificationFailed
    case orphanedAccounts
}

private func readAtomicStateFile(_ path: String) throws -> Data? {
    do {
        return try Data(contentsOf: URL(fileURLWithPath: path))
    } catch let error as NSError {
        if error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            return nil
        }
        throw error
    }
}

func loadAtomicStateData(atomicStatePath: String, atomicStateKey: AccountManagerAtomicStateKey?) throws -> Data {
    if let sealed = try readAtomicStateFile(atomicStatePath + ".enc") {
        guard let atomicStateKey = atomicStateKey else {
            throw AccountManagerAtomicStateStorageError.keyUnavailable
        }
        guard let data = AccountManagerAtomicStateProtection.open(sealed, key: atomicStateKey.symmetricKey) else {
            throw AccountManagerAtomicStateStorageError.authenticationFailed
        }
        return data
    }
    // Migration from Telegram / older Patchgram only. Never fall back after an encrypted read fails.
    if let data = try readAtomicStateFile(atomicStatePath) {
        return data
    }
    throw AccountManagerAtomicStateStorageError.missing
}

func storeAtomicStateData(_ data: Data, atomicStatePath: String, atomicStateKey: AccountManagerAtomicStateKey?) throws {
    guard let atomicStateKey = atomicStateKey else {
        throw AccountManagerAtomicStateStorageError.keyUnavailable
    }
    guard let sealed = AccountManagerAtomicStateProtection.seal(data, key: atomicStateKey.symmetricKey),
          AccountManagerAtomicStateProtection.open(sealed, key: atomicStateKey.symmetricKey) == data else {
        throw AccountManagerAtomicStateStorageError.verificationFailed
    }
    let url = URL(fileURLWithPath: atomicStatePath + ".enc")
    var options: Data.WritingOptions = [.atomic]
    #if os(iOS)
    options.insert(.completeFileProtectionUntilFirstUserAuthentication)
    #endif
    try sealed.write(to: url, options: options)
    guard AccountManagerAtomicStateProtection.open(try Data(contentsOf: url), key: atomicStateKey.symmetricKey) == data else {
        throw AccountManagerAtomicStateStorageError.verificationFailed
    }
    // The encrypted file is the sole commit point. A failed write must never be reported as a
    // successful plaintext write beside an older encrypted snapshot.
    do {
        try FileManager.default.removeItem(atPath: atomicStatePath)
    } catch let error as NSError {
        if error.domain != NSCocoaErrorDomain || error.code != NSFileNoSuchFileError {
            throw error
        }
    }
}

func atomicStateHasAccountDirectories(basePath: String) throws -> Bool {
    let root = URL(fileURLWithPath: basePath).deletingLastPathComponent()
    return try FileManager.default.contentsOfDirectory(atPath: root.path).contains(where: { $0.hasPrefix("account-") })
}

// Serialize the entire read/modify/write operation, including plaintext migration, across the app
// and its extensions. Atomic rename alone cannot prevent a stale process overwriting a new account.
final class AccountManagerAtomicStateLock {
    private let descriptor: Int32

    init(basePath: String) throws {
        self.descriptor = Darwin.open(basePath + "/atomic-state.lock", O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        if self.descriptor == -1 {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }

    deinit {
        Darwin.close(self.descriptor)
    }

    func lock() throws {
        while flock(self.descriptor, LOCK_EX) != 0 {
            if errno != EINTR {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
        }
    }

    func unlock() {
        flock(self.descriptor, LOCK_UN)
    }
}
