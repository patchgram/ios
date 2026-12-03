import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

// Patchgram "Embed": the server's own answer about something, serialized exactly as it arrived, to
// be read in the schema viewer. The parsed models the app carries keep only what it draws — every
// flag it has no use for is dropped on the way in — so these go back to the wire and ask again.

/// The `Api.Message`, boxed, and the layer it is to be read against.
func _internal_patchgramMessageEmbedData(account: Account, id: MessageId) -> Signal<(layer: Int, data: Data)?, NoError> {
    return patchgramMessage(account: account, id: id)
    |> map { message -> (layer: Int, data: Data)? in
        guard let message else {
            return nil
        }
        return patchgramEmbedData([{ message.serialize($0, true) }])
    }
}

/// The server's copy of one message, as it arrived.
private func patchgramMessage(account: Account, id: MessageId) -> Signal<Api.Message?, NoError> {
    let result = account.postbox.transaction { transaction -> Signal<Api.messages.Messages?, NoError> in
        let inputMessage = Api.InputMessage.inputMessageID(.init(id: id.id))
        if id.peerId.namespace == Namespaces.Peer.CloudUser || id.peerId.namespace == Namespaces.Peer.CloudGroup {
            return account.network.request(Api.functions.messages.getMessages(id: [inputMessage]))
            |> map(Optional.init)
            |> `catch` { _ -> Signal<Api.messages.Messages?, NoError> in
                return .single(nil)
            }
        } else if id.peerId.namespace == Namespaces.Peer.CloudChannel, let peer = transaction.getPeer(id.peerId), let inputChannel = apiInputChannel(peer) {
            return account.network.request(Api.functions.channels.getMessages(channel: inputChannel, id: [inputMessage]))
            |> map(Optional.init)
            |> `catch` { _ -> Signal<Api.messages.Messages?, NoError> in
                return .single(nil)
            }
        } else {
            return .single(nil)
        }
    }
    |> switchToLatest

    return result
    |> map { result -> Api.Message? in
        guard let result else {
            return nil
        }

        let messages: [Api.Message]
        switch result {
        case let .channelMessages(data):
            messages = data.messages
        case let .messages(data):
            messages = data.messages
        case .messagesNotModified:
            messages = []
        case let .messagesSlice(data):
            messages = data.messages
        }

        return messages.first(where: { $0.rawId == id.id })
    }
}

/// Everything the server will say about one gift, in one payload.
///
/// No single response holds a whole gift. `payments.getSavedStarGift` is the only one that carries
/// the account's own relationship to it — saved, pinned, hidden name, refunded, collections, and the
/// dates from which it may be transferred, resold or exported. `payments.getUniqueStarGift` answers
/// for a unique gift whoever holds it, with its attributes, owner and number.
/// `payments.getUniqueStarGiftValueInfo` is the only source of what it is worth: value and currency,
/// floor and average price, how many are listed, and what the last sale went for. So all three are
/// asked and whichever answer is sent along.
///
/// Several objects travel as a TL vector: the viewer decodes a payload beginning with the vector
/// magic as `vector<Object>`, resolving each item's constructor on its own. A single object is sent
/// bare, as before.
///
/// A limited gift is not held by anyone in the same way and has no slug at all, so it is asked for
/// by id: `payments.getStarGifts` for the catalogue entry — how many remain, how many were minted,
/// the per-user limit, the release date, the upgrade variants — and, when it is auctioned,
/// `payments.getStarGiftAuctionState` for the round it is in, the bid levels and this account's own
/// standing in it. The catalogue entry is skipped when a saved gift already answered, since that
/// answer carries the same `starGift` inside it.
///
/// The service message that delivered the gift goes in whenever there is one, not only when nothing
/// else answered. It is the only place the note written with the gift survives — and the only answer
/// at all for a gift this account sent to somebody else, which `payments.getSavedStarGift` will not
/// speak about because it is not this account's to save.
func _internal_patchgramStarGiftEmbedData(account: Account, reference: StarGiftReference?, slug: String?, giftId: Int64?, isAuction: Bool, messageId: MessageId?) -> Signal<(layer: Int, data: Data)?, NoError> {
    let saved: Signal<Api.payments.SavedStarGifts?, NoError>
    if let reference {
        saved = account.postbox.transaction { transaction -> Api.InputSavedStarGift? in
            return reference.apiStarGiftReference(transaction: transaction)
        }
        |> mapToSignal { input -> Signal<Api.payments.SavedStarGifts?, NoError> in
            guard let input else {
                return .single(nil)
            }
            return account.network.request(Api.functions.payments.getSavedStarGift(stargift: [input]))
            |> map(Optional.init)
            |> `catch` { _ -> Signal<Api.payments.SavedStarGifts?, NoError> in
                return .single(nil)
            }
        }
    } else {
        saved = .single(nil)
    }

    let unique: Signal<Api.payments.UniqueStarGift?, NoError>
    let value: Signal<Api.payments.UniqueStarGiftValueInfo?, NoError>
    if let slug {
        unique = account.network.request(Api.functions.payments.getUniqueStarGift(slug: slug))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.payments.UniqueStarGift?, NoError> in
            return .single(nil)
        }
        value = account.network.request(Api.functions.payments.getUniqueStarGiftValueInfo(slug: slug))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.payments.UniqueStarGiftValueInfo?, NoError> in
            return .single(nil)
        }
    } else {
        unique = .single(nil)
        value = .single(nil)
    }

    let catalogue: Signal<Api.StarGift?, NoError>
    if let giftId {
        catalogue = account.network.request(Api.functions.payments.getStarGifts(hash: 0))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.payments.StarGifts?, NoError> in
            return .single(nil)
        }
        |> map { result -> Api.StarGift? in
            guard let result, case let .starGifts(data) = result else {
                return nil
            }
            return data.gifts.first(where: { gift in
                if case let .starGift(giftData) = gift {
                    return giftData.id == giftId
                }
                return false
            })
        }
    } else {
        catalogue = .single(nil)
    }

    let auction: Signal<Api.payments.StarGiftAuctionState?, NoError>
    if let giftId, isAuction {
        // Version 0 asks for the whole state rather than the change since a version this caller
        // never had.
        auction = account.network.request(Api.functions.payments.getStarGiftAuctionState(auction: .inputStarGiftAuction(.init(giftId: giftId)), version: 0))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.payments.StarGiftAuctionState?, NoError> in
            return .single(nil)
        }
    } else {
        auction = .single(nil)
    }

    let message: Signal<Api.Message?, NoError>
    if let messageId {
        message = patchgramMessage(account: account, id: messageId)
    } else {
        message = .single(nil)
    }

    // What this gift turns into when upgraded: the sample models, backdrops and symbols with their
    // rarity. It is the only detail a gift nobody owns yet has beyond its catalogue line, and it is
    // also the largest — see the budget below.
    let upgradePreview: Signal<Api.payments.StarGiftUpgradePreview?, NoError>
    if let giftId {
        upgradePreview = account.network.request(Api.functions.payments.getStarGiftUpgradePreview(giftId: giftId))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.payments.StarGiftUpgradePreview?, NoError> in
            return .single(nil)
        }
    } else {
        upgradePreview = .single(nil)
    }

    return combineLatest(
        combineLatest(saved, unique, value),
        combineLatest(catalogue, auction, message),
        upgradePreview
    )
    |> map { first, second, upgradePreview -> (layer: Int, data: Data)? in
        let (saved, unique, value) = first
        let (catalogue, auction, message) = second
        var parts: [(Buffer) -> Void] = []

        // An empty list is an answer about nothing: leave it out rather than send a gift-shaped
        // envelope with no gift in it.
        var hasSavedGift = false
        if let saved, case let .savedStarGifts(data) = saved, !data.gifts.isEmpty {
            hasSavedGift = true
            let sanitized = Api.payments.SavedStarGifts.savedStarGifts(.init(flags: data.flags, count: data.count, chatNotificationsEnabled: data.chatNotificationsEnabled, gifts: data.gifts, nextOffset: data.nextOffset, chats: data.chats, users: patchgramRemovePhoneNumbers(data.users)))
            parts.append { sanitized.serialize($0, true) }
        }
        if let unique, case let .uniqueStarGift(data) = unique {
            let sanitized = Api.payments.UniqueStarGift.uniqueStarGift(.init(gift: data.gift, chats: data.chats, users: patchgramRemovePhoneNumbers(data.users)))
            parts.append { sanitized.serialize($0, true) }
        }
        if let value {
            parts.append { value.serialize($0, true) }
        }
        if let catalogue, !hasSavedGift {
            parts.append { catalogue.serialize($0, true) }
        }
        if let auction, case let .starGiftAuctionState(data) = auction {
            let sanitized = Api.payments.StarGiftAuctionState.starGiftAuctionState(.init(gift: data.gift, state: data.state, userState: data.userState, timeout: data.timeout, users: patchgramRemovePhoneNumbers(data.users), chats: data.chats))
            parts.append { sanitized.serialize($0, true) }
        }
        if let message {
            parts.append { message.serialize($0, true) }
        }

        // The whole payload rides in a URL, so the one part that can run to tens of kilobytes — a
        // sample attribute carries a whole document apiece — goes in only while there is room for
        // it. Everything above is small and always travels.
        if let upgradePreview {
            var withPreview = parts
            withPreview.append { upgradePreview.serialize($0, true) }
            if let result = patchgramEmbedData(withPreview), result.data.count <= patchgramEmbedSizeBudget {
                return result
            }
        }

        return patchgramEmbedData(parts)
    }
}

/// How much serialized TL an embed link will carry. Chosen well below what a URL survives being
/// passed between apps, since the base64 of it is a third longer again.
private let patchgramEmbedSizeBudget = 48 * 1024

/// Nobody's phone number is part of what a gift or a message is, and an embed link is a thing people
/// paste. The number goes, and its flag bit with it, so the payload stays a `user` the viewer can
/// read rather than one that promises a field it no longer carries.
///
/// Upstream payloads are immutable and may share their storage. Rebuild only users containing a
/// phone, leaving the source response and every unrelated field intact.
private func patchgramRemovePhoneNumbers(_ users: [Api.User]) -> [Api.User] {
    return users.map { user in
        guard case let .user(data) = user, data.phone != nil || data.flags & (1 << 4) != 0 else {
            return user
        }
        return .user(.init(
                flags: data.flags & ~(1 << 4),
                flags2: data.flags2,
                id: data.id,
                accessHash: data.accessHash,
                firstName: data.firstName,
                lastName: data.lastName,
                username: data.username,
                phone: nil,
                photo: data.photo,
                status: data.status,
                botInfoVersion: data.botInfoVersion,
                restrictionReason: data.restrictionReason,
                botInlinePlaceholder: data.botInlinePlaceholder,
                langCode: data.langCode,
                emojiStatus: data.emojiStatus,
                usernames: data.usernames,
                storiesMaxId: data.storiesMaxId,
                color: data.color,
                profileColor: data.profileColor,
                botActiveUsers: data.botActiveUsers,
                botVerificationIcon: data.botVerificationIcon,
                sendPaidMessagesStars: data.sendPaidMessagesStars,
                linkedCommunityId: data.linkedCommunityId
        ))
    }
}

/// The boxed bytes of one Api value — or of several, as a TL vector — and the layer they are to be
/// read against. `serialize` is taken as a closure because the generated Api types declare it as a
/// member rather than through a protocol, so there is nothing to write a generic constraint against.
private func patchgramEmbedData(_ parts: [(Buffer) -> Void]) -> (layer: Int, data: Data)? {
    guard !parts.isEmpty else {
        return nil
    }
    let buffer = Buffer()
    if parts.count > 1 {
        buffer.appendInt32(0x1cb5c415)
        buffer.appendInt32(Int32(parts.count))
    }
    for part in parts {
        part(buffer)
    }
    return (Int(Serialization().currentLayer()), buffer.makeData())
}
