import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore
import AccountContext
import MtProtoKit
import sqlcipher
import UniformTypeIdentifiers

// Patchgram: import a Telegram account from a Pyrogram/Telethon `.session` file.
//
// A .session file is a plain (unencrypted) SQLite database with a single-row `sessions`
// table carrying the raw MTProto material: `dc_id`, `auth_key` (256 bytes), and — for
// Pyrogram — `user_id`. Telethon sessions omit `user_id`.
//
// On-device we reuse Telegram-iOS's own account-restore path: build an `AccountBackupData`
// from (dcId, authKey, userId) and create an account record carrying it. The framework's
// `accountWithId(... backupData:)` then writes the datacenter auth-info keychain entry and
// the `AuthorizedAccountState`, exactly as the production "restore from another device"
// feature does. The conversion logic mirrors the reverse-engineered layout from
// github.com/madrik1337/convertorsessions (tgsessionconv/telegram_ios.py).

public enum PatchgramSessionType {
    case pyrogram   // `sessions` table has a `user_id` column
    case telethon   // `sessions` table has `takeout_id`, no `user_id` (user id fetched over network)

    public var displayName: String {
        switch self {
        case .pyrogram:
            return "Pyrogram"
        case .telethon:
            return "Telethon"
        }
    }
}

public struct PatchgramImportedSession {
    public let dcId: Int32
    public let authKey: Data
    public let userId: Int64?
    public let testMode: Bool
    public let type: PatchgramSessionType
}

public enum PatchgramSessionImportError: Error {
    case notASession        // not a .session extension
    case notSqlite          // not a valid SQLite database
    case noSessionsTable    // no `sessions` table (not a Pyrogram/Telethon session)
    case notAuthorized      // no / empty auth_key
    case badAuthKey         // auth_key not 256 bytes
    case badDatacenter      // dc_id out of range
    case noUserId           // Telethon session without a user_id (unsupported)
}

// MARK: - Document types

// Type identifiers for the Files picker, so everything that is not a `.session` file is greyed
// out there instead of being offered and then rejected.
//
// `.session` has no system-wide type, so the app declares one for it in its Info.plist
// (`UTImportedTypeDeclarations` → `org.patchgram.session`, in `Telegram/BUILD`) — imported rather
// than exported, because the extension belongs to Pyrogram/Telethon, not to us. Once that
// declaration is installed `UTType(filenameExtension:)` resolves to it; without it the system
// still derives a dynamic `dyn.…` type from the same extension and the files themselves carry
// exactly that. Both are passed, so a build whose plist lost the declaration greys out foreign
// files rather than all of them.
public let patchgramSessionTypeIdentifier = "org.patchgram.session"

public func patchgramSessionDocumentTypes() -> [String] {
    var result: [String] = [patchgramSessionTypeIdentifier]
    if let inferred = UTType(filenameExtension: "session")?.identifier, !result.contains(inferred) {
        result.append(inferred)
    }
    return result
}

// MARK: - Parsing

public func patchgramParseSessionFile(path: String) throws -> PatchgramImportedSession {
    var handle: OpaquePointer?
    let openResult = sqlite3_open_v2(path, &handle, SQLITE_OPEN_READONLY, nil)
    guard openResult == SQLITE_OK, let db = handle else {
        if handle != nil {
            sqlite3_close(handle)
        }
        throw PatchgramSessionImportError.notSqlite
    }
    defer {
        sqlite3_close(db)
    }

    var statement: OpaquePointer?
    let prepareResult = sqlite3_prepare_v2(db, "SELECT * FROM sessions LIMIT 1", -1, &statement, nil)
    guard prepareResult == SQLITE_OK, let stmt = statement else {
        throw PatchgramSessionImportError.noSessionsTable
    }
    defer {
        sqlite3_finalize(stmt)
    }

    guard sqlite3_step(stmt) == SQLITE_ROW else {
        throw PatchgramSessionImportError.notAuthorized
    }

    var dcId: Int32?
    var authKey: Data?
    var userId: Int64?
    var testMode = false
    var hasUserIdColumn = false
    var hasTakeoutColumn = false

    let columnCount = sqlite3_column_count(stmt)
    for index in 0 ..< columnCount {
        guard let namePtr = sqlite3_column_name(stmt, index) else {
            continue
        }
        let name = String(cString: namePtr)
        switch name {
        case "dc_id":
            dcId = sqlite3_column_int(stmt, index)
        case "auth_key":
            if sqlite3_column_type(stmt, index) == SQLITE_BLOB, let blob = sqlite3_column_blob(stmt, index) {
                let length = Int(sqlite3_column_bytes(stmt, index))
                authKey = Data(bytes: blob, count: length)
            }
        case "user_id":
            hasUserIdColumn = true
            if sqlite3_column_type(stmt, index) != SQLITE_NULL {
                let value = sqlite3_column_int64(stmt, index)
                if value != 0 {
                    userId = value
                }
            }
        case "takeout_id":
            hasTakeoutColumn = true
        case "test_mode":
            testMode = sqlite3_column_int(stmt, index) != 0
        default:
            break
        }
    }

    guard let resolvedDc = dcId else {
        throw PatchgramSessionImportError.noSessionsTable
    }
    guard let resolvedKey = authKey, !resolvedKey.isEmpty else {
        throw PatchgramSessionImportError.notAuthorized
    }
    guard resolvedKey.count == 256 else {
        throw PatchgramSessionImportError.badAuthKey
    }
    guard (1 ... 5).contains(resolvedDc) || resolvedDc == 203 else {
        throw PatchgramSessionImportError.badDatacenter
    }

    // Pyrogram sessions carry a `user_id`; Telethon sessions have a `takeout_id` column and no
    // `user_id` (the user id is fetched over the network during validation).
    let type: PatchgramSessionType = (hasUserIdColumn && !hasTakeoutColumn) ? .pyrogram : .telethon

    return PatchgramImportedSession(dcId: resolvedDc, authKey: resolvedKey, userId: userId, testMode: testMode, type: type)
}

// MARK: - AccountBackupData construction

// authKeyId = last 8 bytes of SHA1(authKey) read as a little-endian int64
// (MTDatacenterAuthMessageService.m). MTProto stamps this into every message envelope, so it
// must be exact.
private func patchgramAuthKeyId(_ authKey: Data) -> Int64 {
    let digest = [UInt8](MTSha1(authKey))
    var value: Int64 = 0
    let start = digest.count - 8
    for index in 0 ..< 8 {
        value |= Int64(digest[start + index]) << (8 * index)
    }
    return value
}

public func patchgramBackupData(for session: PatchgramImportedSession, userId: Int64) -> AccountBackupData {
    let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(userId))
    return AccountBackupData(
        masterDatacenterId: session.dcId,
        peerId: peerId.toInt64(),
        masterDatacenterKey: session.authKey,
        masterDatacenterKeyId: patchgramAuthKeyId(session.authKey),
        notificationEncryptionKeyId: nil,
        notificationEncryptionKey: nil,
        additionalDatacenterKeys: [:]
    )
}

// MARK: - Account creation + validation

public enum PatchgramSessionImportResult {
    case success(id: AccountRecordId, context: AccountContext, peer: EnginePeer)
    // `id` is the record to clean up on failure, or nil when no record was created (e.g. a
    // Telethon getMe that never resolved a user id).
    case failure(id: AccountRecordId?)
}

// Creates a new (authorized) account record from the imported session, then waits for the app
// to bring the account online and load its own user. On success the account's context + self
// peer are returned so the caller can preview it; on failure/timeout the record id is returned
// so the caller can remove it.
//
// Contact synchronization is always off for an account added this way. This path restores an
// account from `AccountBackupData` instead of going through `initializedAppSettingsAfterLogin`,
// so the imported account has no `PreferencesKeys.contactsSettings` entry at all and would fall
// back to `ContactsSettings.defaultSettings` (synchronizeContacts: true) — i.e. the device address
// book would be uploaded to a foreign account the moment it becomes primary. "Off" is written
// explicitly instead, and there is no switch for it: the account behind a .session file is
// usually not the owner of this device's address book. Its owner can still turn it on in Data
// and Storage like for any account.
public func patchgramImportAndValidateSession(context: AccountContext, session: PatchgramImportedSession, userId: Int64) -> Signal<PatchgramSessionImportResult, NoError> {
    let sharedContext = context.sharedContext
    let backupData = patchgramBackupData(for: session, userId: userId)
    let testMode = session.testMode
    let targetPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(userId))

    return sharedContext.activeAccountContexts
    |> take(1)
    |> mapToSignal { _, accounts, _ -> Signal<PatchgramSessionImportResult, NoError> in
        // If this account (same user + environment) is already in the client, do NOT create a
        // second record. SharedAccountContext de-duplicates by (peerId, testEnv) and deletes one of
        // the two records out from under us; the follow-up removal then corrupts account state
        // (settings stop opening). Reuse the existing account instead.
        // Note: contact synchronization is deliberately NOT changed here — the account is already in the
        // client, so its contact-synchronization setting is whatever its owner chose in Data and
        // Storage, and re-importing the same .session must not silently flip it.
        if let existing = accounts.first(where: { $0.1.account.peerId == targetPeerId && $0.1.account.testingEnvironment == testMode }) {
            let existingContext = existing.1
            let existingId = existing.0
            return existingContext.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: targetPeerId))
            |> map { peer -> PatchgramSessionImportResult? in
                if let peer = peer, case .user = peer {
                    return .success(id: existingId, context: existingContext, peer: peer)
                }
                return nil
            }
            |> mapToSignal { result -> Signal<PatchgramSessionImportResult, NoError> in
                if let result = result {
                    return .single(result)
                }
                return .complete()
            }
            |> take(1)
            |> timeout(10.0, queue: Queue.mainQueue(), alternate: .single(.failure(id: nil)))
        }

        return sharedContext.accountManager.transaction { transaction -> AccountRecordId in
        let nextSortOrder = (transaction.getRecords().map({ record -> Int32 in
            for attribute in record.attributes {
                if case let .sortOrder(sortOrder) = attribute {
                    return sortOrder.order
                }
            }
            return 0
        }).max() ?? 0) + 1
        return transaction.createRecord([
            .environment(AccountEnvironmentAttribute(environment: testMode ? .test : .production)),
            .sortOrder(AccountSortOrderAttribute(order: nextSortOrder)),
            .backupData(AccountBackupDataAttribute(data: backupData))
        ])
    }
    |> mapToSignal { newId -> Signal<PatchgramSessionImportResult, NoError> in
        let ready = sharedContext.activeAccountContexts
        |> map { _, accounts, _ -> AccountContext? in
            return accounts.first(where: { $0.0 == newId })?.1
        }
        |> distinctUntilChanged(isEqual: { $0?.account.id == $1?.account.id })
        |> mapToSignal { accountContext -> Signal<PatchgramSessionImportResult?, NoError> in
            guard let accountContext = accountContext else {
                return .single(nil)
            }
            return Signal<PatchgramSessionImportResult?, NoError> { subscriber in
                let disposable = DisposableSet()
                // A non-primary account keeps its network disconnected (SharedWakeupManager sets
                // `shouldBeServiceTaskMaster = .never` unless it has tasks), so a bare request would
                // hang. Mark the account "in use" to force `.always` → the connection comes up and
                // the state manager runs its initial sync.
                let inUseDisposable = MetaDisposable()
                disposable.add(inUseDisposable)
                Queue.mainQueue().async {
                    inUseDisposable.set(sharedContext.setAccountUserInterfaceInUse(newId))
                }
                // Pin the contact-synchronization preference before anything can read it. A
                // non-primary account never feeds `Account.importableContacts` (only
                // `AuthorizedApplicationContext` does, for the primary account), so writing it
                // here — a plain postbox transaction, no network needed — lands well before the
                // account can become primary and start pushing contacts.
                disposable.add(accountContext.engine.contacts.updateIsContactSynchronizationEnabled(isContactSynchronizationEnabled: false).start())
                // Additionally kick an explicit fetch of the account's own user
                // (`users.getFullUser(inputUserSelf)`) so the self peer lands as soon as the
                // connection authorizes, rather than waiting for the full difference sync.
                disposable.add(accountContext.engine.peers.fetchAndUpdateCachedPeerData(peerId: accountContext.account.peerId).start())
                disposable.add((accountContext.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: accountContext.account.peerId))
                |> map { peer -> PatchgramSessionImportResult? in
                    if let peer = peer, case .user = peer {
                        return .success(id: newId, context: accountContext, peer: peer)
                    }
                    return nil
                }).start(next: { value in
                    subscriber.putNext(value)
                }))
                return disposable
            }
        }
        |> mapToSignal { result -> Signal<PatchgramSessionImportResult, NoError> in
            if let result = result {
                return .single(result)
            }
            return .complete()
        }
        |> take(1)
        |> timeout(45.0, queue: Queue.mainQueue(), alternate: .single(.failure(id: newId)))

        return ready
    }
    }
}

// MARK: - Telethon user-id resolution

// Observes `activeAccountContexts` for a freshly created record and yields its context once the
// app has restored it. Marks the account "in use" for the lifetime of the subscription so the
// (non-primary) account's network stays connected.
private func patchgramObserveAccountContext(sharedContext: SharedAccountContext, id: AccountRecordId) -> Signal<AccountContext, NoError> {
    return sharedContext.activeAccountContexts
    |> map { _, accounts, _ -> AccountContext? in
        return accounts.first(where: { $0.0 == id })?.1
    }
    |> distinctUntilChanged(isEqual: { $0?.account.id == $1?.account.id })
    |> mapToSignal { accountContext -> Signal<AccountContext, NoError> in
        if let accountContext = accountContext {
            return .single(accountContext)
        }
        return .complete()
    }
    |> take(1)
}

private func patchgramCreateSessionRecord(sharedContext: SharedAccountContext, backupData: AccountBackupData, testMode: Bool) -> Signal<AccountRecordId, NoError> {
    return sharedContext.accountManager.transaction { transaction -> AccountRecordId in
        let nextSortOrder = (transaction.getRecords().map({ record -> Int32 in
            for attribute in record.attributes {
                if case let .sortOrder(sortOrder) = attribute {
                    return sortOrder.order
                }
            }
            return 0
        }).max() ?? 0) + 1
        return transaction.createRecord([
            .environment(AccountEnvironmentAttribute(environment: testMode ? .test : .production)),
            .sortOrder(AccountSortOrderAttribute(order: nextSortOrder)),
            .backupData(AccountBackupDataAttribute(data: backupData))
        ])
    }
}

// Resolves the account's user id for the given session. Pyrogram sessions carry it directly.
// Telethon sessions don't, so we restore the auth key under a per-session placeholder peerId,
// ask the server who we are (getMe), then drop the placeholder record. Returns nil for a dead
// session (getMe failed) — no record is left behind in that case.
public func patchgramResolveUserId(context: AccountContext, session: PatchgramImportedSession) -> Signal<Int64?, NoError> {
    if let userId = session.userId {
        return .single(userId)
    }

    let sharedContext = context.sharedContext
    // A unique, non-zero, 56-bit placeholder id derived from the auth key id, so concurrent
    // Telethon imports don't collide in the account de-duplication in SharedAccountContext.
    let placeholderUserId = Int64(bitPattern: (UInt64(bitPattern: patchgramAuthKeyId(session.authKey)) & 0x00FF_FFFF_FFFF_FFFF) | 0x01)
    let backupData = patchgramBackupData(for: session, userId: placeholderUserId)

    return patchgramCreateSessionRecord(sharedContext: sharedContext, backupData: backupData, testMode: session.testMode)
    |> mapToSignal { placeholderId -> Signal<Int64?, NoError> in
        let resolved = patchgramObserveAccountContext(sharedContext: sharedContext, id: placeholderId)
        |> mapToSignal { accountContext -> Signal<Int64?, NoError> in
            return Signal<Int64?, NoError> { subscriber in
                let disposable = DisposableSet()
                let inUseDisposable = MetaDisposable()
                disposable.add(inUseDisposable)
                Queue.mainQueue().async {
                    inUseDisposable.set(sharedContext.setAccountUserInterfaceInUse(placeholderId))
                }
                disposable.add(patchgramFetchSelfUserId(account: accountContext.account).start(next: { userId in
                    subscriber.putNext(userId)
                    subscriber.putCompletion()
                }))
                return disposable
            }
        }
        |> timeout(30.0, queue: Queue.mainQueue(), alternate: .single(nil))

        return resolved
        |> mapToSignal { userId -> Signal<Int64?, NoError> in
            // Always drop the placeholder record, whatever the outcome.
            return logoutFromAccount(id: placeholderId, accountManager: sharedContext.accountManager, alreadyLoggedOutRemotely: true)
            |> map { _ -> Int64? in userId }
        }
    }
}

// Unified entry point: resolves the user id (Pyrogram directly, Telethon via network getMe) and
// then creates + validates the real account record.
public func patchgramImportAndValidateAnySession(context: AccountContext, session: PatchgramImportedSession) -> Signal<PatchgramSessionImportResult, NoError> {
    return patchgramResolveUserId(context: context, session: session)
    |> mapToSignal { userId -> Signal<PatchgramSessionImportResult, NoError> in
        guard let userId = userId else {
            return .single(.failure(id: nil))
        }
        return patchgramImportAndValidateSession(context: context, session: session, userId: userId)
    }
}

// Removes an imported account locally (does NOT log it out on the server, so the source
// .session keeps working elsewhere). Used when validation fails or the user cancels.
public func patchgramRemoveImportedAccount(context: AccountContext, id: AccountRecordId) -> Signal<Void, NoError> {
    return logoutFromAccount(id: id, accountManager: context.sharedContext.accountManager, alreadyLoggedOutRemotely: true)
}
