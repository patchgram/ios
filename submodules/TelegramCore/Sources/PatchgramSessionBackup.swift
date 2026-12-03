import Foundation
import Postbox
import SwiftSignalKit
import Security

// Patchgram: account sessions backed up to the keychain, after Swiftgram's session backup.
//
// What is saved is the account *record* — the attributes the account manager keeps for an account,
// including `.backupData`, which carries the master datacenter auth key. That attribute exists for
// the extensions, but it is also exactly what `accountWithId` needs to rebuild an authorized
// account whose postbox has never existed on this device: restoring is therefore nothing more than
// re-creating the record and letting the ordinary account machinery notice it.
//
// The items are written as synchronizable keychain entries, which is the point of the exercise:
// they survive the app being deleted, and — when the user has iCloud Keychain on — follow them to
// a new phone, where the login screen can offer them back before any account exists to ask.

public struct PatchgramSessionBackup: Codable {
    public var name: String?
    public var date: Date
    public let accountRecord: AccountRecord<TelegramAccountManagerTypes.Attribute>

    public init(name: String?, date: Date = Date(), accountRecord: AccountRecord<TelegramAccountManagerTypes.Attribute>) {
        self.name = name
        self.date = date
        self.accountRecord = accountRecord
    }

    /// The full `PeerId` representation, which is what `.backupData` stores and what records are
    /// deduplicated by.
    public var internalPeerId: Int64 {
        for attribute in self.accountRecord.attributes {
            if case let .backupData(backupData) = attribute, let peerId = backupData.data?.peerId {
                return peerId
            }
        }
        return 0
    }

    /// The bare user id, which is what a person recognises.
    public var userId: Int64 {
        return PeerId(self.internalPeerId).id._internalGetInt64Value()
    }

    public var isTestingEnvironment: Bool {
        for attribute in self.accountRecord.attributes {
            if case let .environment(environment) = attribute, case .test = environment.environment {
                return true
            }
        }
        return false
    }
}

public enum PatchgramSessionBackupKeychainError: Error {
    case unknown(OSStatus)
}

/// The keychain half. Deliberately free of everything but Security: it must be callable from the
/// login screen, when no account, context or postbox exists yet.
public final class PatchgramSessionBackupKeychain {
    public static let shared = PatchgramSessionBackupKeychain()

    // A fixed service name rather than one derived from the bundle id: the backup must still be
    // found by a build whose bundle id differs — a TestFlight and an App Store install are the
    // same person and the same phone.
    private let service = "org.patchgram.sessionsbackup"

    private init() {
    }

    private func baseQuery(id: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: self.service,
            // Both the synchronizable items this build writes and any local-only ones an earlier
            // build may have left behind.
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
        ]
        if let id {
            query[kSecAttrAccount as String] = id
        }
        return query
    }

    public func saveSession(id: String, _ session: Data) throws {
        var addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: self.service,
            kSecAttrAccount as String: id,
            kSecValueData as String: session,
            // Synchronizable is what makes this a backup rather than a cache: the item survives the
            // app and, with iCloud Keychain on, the phone. AfterFirstUnlock, because restore is
            // offered on the login screen, which can be reached very early.
            kSecAttrSynchronizable as String: true,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let updateStatus = SecItemUpdate(
                self.baseQuery(id: id) as CFDictionary,
                [kSecValueData as String: session] as CFDictionary
            )
            if updateStatus != errSecSuccess {
                throw PatchgramSessionBackupKeychainError.unknown(updateStatus)
            }
        } else if status != errSecSuccess {
            throw PatchgramSessionBackupKeychainError.unknown(status)
        }
        // An earlier local-only copy of the same id would otherwise shadow the synchronizable one
        // in `SecItemCopyMatching`.
        addQuery[kSecAttrSynchronizable as String] = false
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: self.service,
            kSecAttrAccount as String: id,
            kSecAttrSynchronizable as String: false
        ] as CFDictionary)
    }

    public func allSessions() throws -> [Data] {
        var query = self.baseQuery(id: nil)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return []
        }
        guard status == errSecSuccess, let items = result as? [Data] else {
            throw PatchgramSessionBackupKeychainError.unknown(status)
        }
        return items
    }

    public func deleteSession(for id: String) throws {
        let status = SecItemDelete(self.baseQuery(id: id) as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw PatchgramSessionBackupKeychainError.unknown(status)
        }
    }

    public func deleteAllSessions() throws {
        let status = SecItemDelete(self.baseQuery(id: nil) as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw PatchgramSessionBackupKeychainError.unknown(status)
        }
    }
}

/// Every backup currently in the keychain, newest first. An entry that fails to decode — written by
/// a newer build, or damaged — is skipped rather than allowed to fail the rest.
public func patchgramBackedUpSessions() -> [PatchgramSessionBackup] {
    guard let items = try? PatchgramSessionBackupKeychain.shared.allSessions() else {
        return []
    }
    var sessions: [PatchgramSessionBackup] = []
    for item in items {
        if let backup = try? JSONDecoder().decode(PatchgramSessionBackup.self, from: item) {
            sessions.append(backup)
        }
    }
    return sessions.sorted(by: { $0.date > $1.date })
}

/// Cheap presence check for the login screen: is there anything worth offering?
public func patchgramHasSessionBackups() -> Bool {
    return !patchgramBackedUpSessions().isEmpty
}

/// Write every logged-in account into the keychain. `names` lets the caller attach what it knows —
/// a username or display name per peer id — purely so the list is readable later.
///
/// Returns how many were saved.
public func patchgramBackupSessions(accountManager: AccountManager<TelegramAccountManagerTypes>, names: [Int64: String]) -> Signal<Int, NoError> {
    return accountManager.accountRecords()
    |> take(1)
    |> map { view -> Int in
        var saved = 0
        for record in view.records {
            var isLoggedOut = false
            var peerId: Int64 = 0
            for attribute in record.attributes {
                if case .loggedOut = attribute {
                    isLoggedOut = true
                } else if case let .backupData(backupData) = attribute {
                    peerId = backupData.data?.peerId ?? 0
                }
            }
            // A record without backup data cannot be restored, so saving it would only produce a
            // list entry that never works.
            guard !isLoggedOut, peerId != 0 else {
                continue
            }
            let backup = PatchgramSessionBackup(name: names[peerId], accountRecord: record)
            if let data = try? JSONEncoder().encode(backup) {
                do {
                    try PatchgramSessionBackupKeychain.shared.saveSession(id: "\(peerId)", data)
                    saved += 1
                } catch {
                }
            }
        }
        return saved
    }
}

/// Back up a single account by record id — the shape "log out, but keep the session".
///
/// Returns whether a restorable backup was actually written: a record without `.backupData` has
/// nothing a restore could use, and the caller must not remove the account locally on the strength
/// of a backup that does not exist.
public func patchgramBackupSession(accountManager: AccountManager<TelegramAccountManagerTypes>, accountId: AccountRecordId, name: String?) -> Signal<Bool, NoError> {
    return accountManager.accountRecords()
    |> take(1)
    |> map { view -> Bool in
        guard let record = view.records.first(where: { $0.id == accountId }) else {
            return false
        }
        var isLoggedOut = false
        var peerId: Int64 = 0
        for attribute in record.attributes {
            if case .loggedOut = attribute {
                isLoggedOut = true
            } else if case let .backupData(backupData) = attribute {
                peerId = backupData.data?.peerId ?? 0
            }
        }
        guard !isLoggedOut, peerId != 0 else {
            return false
        }
        let backup = PatchgramSessionBackup(name: name, accountRecord: record)
        guard let data = try? JSONEncoder().encode(backup) else {
            return false
        }
        do {
            try PatchgramSessionBackupKeychain.shared.saveSession(id: "\(peerId)", data)
            return true
        } catch {
            return false
        }
    }
}

/// Re-create the account records for every backed-up session not already present. Restored records
/// go to the end of the account order; the account machinery notices the new records on its own,
/// and when anything was imported the in-progress auth record is dropped, which is what dismisses
/// the login screen (mirroring `switchToAuthorizedAccount`).
///
/// Returns how many were imported.
public func patchgramRestoreSessions(accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<Int, NoError> {
    let backups = patchgramBackedUpSessions()
    if backups.isEmpty {
        return .single(0)
    }
    return accountManager.transaction { transaction -> Int in
        // A record marked loggedOut is an account on its way out, not one that is present: it is
        // hidden from every account list and only waits for the server-side revoke to go through
        // before being deleted. It must not count as "already restored" — and, worse, that pending
        // revoke targets the very auth key the backup carries, so restoring the peer deletes the
        // record instead, which also cancels the in-flight revoke request.
        var existingPeerIds = Set<Int64>()
        var loggedOutRecordIdsByPeerId: [Int64: [AccountRecordId]] = [:]
        for record in transaction.getRecords() {
            var peerId: Int64 = 0
            var isLoggedOut = false
            for attribute in record.attributes {
                if case let .backupData(backupData) = attribute, let value = backupData.data?.peerId {
                    peerId = value
                } else if case .loggedOut = attribute {
                    isLoggedOut = true
                }
            }
            guard peerId != 0 else {
                continue
            }
            if isLoggedOut {
                loggedOutRecordIdsByPeerId[peerId, default: []].append(record.id)
            } else {
                existingPeerIds.insert(peerId)
            }
        }
        var nextSortOrder = (transaction.getRecords().map { record -> Int32 in
            for attribute in record.attributes {
                if case let .sortOrder(sortOrder) = attribute {
                    return sortOrder.order
                }
            }
            return 0
        }.max() ?? 0) + 1
        var imported = 0
        var firstImportedId: AccountRecordId?
        for backup in backups {
            let peerId = backup.internalPeerId
            guard peerId != 0, !existingPeerIds.contains(peerId) else {
                continue
            }
            for recordId in loggedOutRecordIdsByPeerId[peerId] ?? [] {
                transaction.updateRecord(recordId, { _ in
                    return nil
                })
            }
            // The saved sort order belonged to the device the backup was made on; this device
            // assigns its own.
            var attributes = backup.accountRecord.attributes.filter { attribute in
                if case .sortOrder = attribute {
                    return false
                }
                return true
            }
            attributes.append(.sortOrder(AccountSortOrderAttribute(order: nextSortOrder)))
            nextSortOrder += 1
            let recordId = transaction.createRecord(attributes)
            if firstImportedId == nil {
                firstImportedId = recordId
            }
            existingPeerIds.insert(peerId)
            imported += 1
        }
        // Mirror what completing a login does (`switchToAuthorizedAccount`): point the manager at
        // a restored record when it has no usable current account, and drop the in-progress auth
        // record. The latter is not cosmetic — the app dismisses the login screen when the auth
        // record disappears, so without `removeAuth()` a restore performed there leaves the login
        // UI covering the freshly restored account forever. A current record that is itself marked
        // loggedOut counts as unusable: it is invisible and about to be deleted.
        if imported > 0 {
            var currentIsUsable = false
            if let current = transaction.getCurrent() {
                currentIsUsable = !current.1.contains(where: { attribute in
                    if case .loggedOut = attribute {
                        return true
                    }
                    return false
                })
            }
            if !currentIsUsable, let firstImportedId {
                transaction.setCurrentId(firstImportedId)
            }
            transaction.removeAuth()
        }
        return imported
    }
}
