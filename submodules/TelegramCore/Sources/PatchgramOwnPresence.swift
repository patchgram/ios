import Foundation
import SwiftSignalKit
import Postbox
internal import TelegramApi

// Patchgram "My Profile": the account's own status exactly as the server reports it.
//
// Postbox never stores the account's own presence (`updatePeerPresences` and
// `updatePeerPresencesClean` drop it on purpose, so local surfaces never show the account as
// "last seen" to itself), which leaves nothing to read. This asks the server directly with
// `users.getUsers([inputUserSelf])` and repeats every `interval` seconds while subscribed, so the
// profile shows "online" while the server says so and "last seen at 13:20" when it does — which is
// what other people see, including under Always Offline.
public func patchgramOwnServerPresence(account: Account, interval: Double = 30.0) -> Signal<TelegramUserPresence?, NoError> {
    let request: Signal<TelegramUserPresence?, NoError> = account.network.request(Api.functions.users.getUsers(id: [.inputUserSelf]))
    |> map { users -> TelegramUserPresence? in
        for user in users {
            if user.peerId == account.peerId, let presence = TelegramUserPresence(apiUser: user) {
                return presence
            }
        }
        return nil
    }
    |> `catch` { _ -> Signal<TelegramUserPresence?, NoError> in
        return .single(nil)
    }
    let poll = (request |> then(.complete() |> suspendAwareDelay(interval, queue: Queue.concurrentDefaultQueue()))) |> restart
    // A failed poll answers nil; keep the last real answer instead of dropping back to nothing.
    return poll
    |> filter { $0 != nil }
    |> distinctUntilChanged(isEqual: { lhs, rhs in
        guard let lhs, let rhs else {
            return lhs == nil && rhs == nil
        }
        return lhs.isEqual(to: rhs)
    })
}
