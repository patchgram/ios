import Foundation
import SwiftSignalKit
import Postbox
internal import TelegramApi
import MtProtoKit

// Patchgram: fetch the current account's own user id over the network via
// `users.getUsers([inputUserSelf])`. Authentication comes entirely from the keychain auth key
// (not the local `peerId`), so this works even on an account restored with a placeholder peerId —
// which is exactly how a Telethon `.session` (dc_id + auth_key, but NO user_id) is imported: create
// a placeholder-peerId account, resolve the real user id here, then rebuild with the correct id.
//
// Returns the raw CloudUser id (e.g. 123456789), or nil on any RPC failure (dead session, etc.).
public func patchgramFetchSelfUserId(account: Account) -> Signal<Int64?, NoError> {
    return account.network.request(Api.functions.users.getUsers(id: [.inputUserSelf]))
    |> map { users -> Int64? in
        for user in users {
            let id = user.peerId.id._internalGetInt64Value()
            if id != 0 {
                return id
            }
        }
        return nil
    }
    |> `catch` { _ -> Signal<Int64?, NoError> in
        return .single(nil)
    }
}
