
import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit


public struct TelegramPeerPhoto {
    public let image: TelegramMediaImage
    public let reference: TelegramMediaImageReference?
    public let date: Int32
    public let index: Int
    public let totalCount: Int
    public let messageId: MessageId?
    public init(image: TelegramMediaImage, reference: TelegramMediaImageReference?, date: Int32, index: Int, totalCount: Int, messageId: MessageId?) {
        self.image = image
        self.reference = reference
        self.date = date
        self.index = index
        self.totalCount = totalCount
        self.messageId = messageId
    }
}

// Patchgram: the server answers photos.getUserPhotos with at most 100 photos per call, and a
// single call used to be all this made — so a profile with more history stopped dead at 100 in
// the avatar gallery. Pages are walked instead, at 100 a page, up to this many photos: eight
// requests at the worst, a bound chosen so a profile with thousands of avatars cannot spend the
// account's flood budget on one gallery open.
private let maximumFetchedUserPhotos: Int = 800

private func fetchUserPhotosPage(network: Network, inputUser: Api.InputUser, offset: Int32, accumulated: [TelegramPeerPhoto]) -> Signal<[TelegramPeerPhoto], NoError> {
    return network.request(Api.functions.photos.getUserPhotos(userId: inputUser, offset: offset, maxId: 0, limit: 100))
    |> map {Optional($0)}
    |> `catch` { _ -> Signal<Api.photos.Photos?, NoError> in
        return .single(nil)
    }
    |> mapToSignal { result -> Signal<[TelegramPeerPhoto], NoError> in
        guard let result = result else {
            // A failed page keeps what the pages before it already produced — an early network
            // hiccup should degrade to a shorter gallery, not an empty one.
            return .single(accumulated)
        }
        let totalCount: Int
        let photos: [Api.Photo]
        let isComplete: Bool
        switch result {
            case let .photos(photosData):
                let (photosValue, _) = (photosData.photos, photosData.users)
                photos = photosValue
                totalCount = Int(offset) + photos.count
                // `photos` (not a slice) is the server saying this is everything there is.
                isComplete = true
            case let .photosSlice(photosSliceData):
                let (count, photosValue, _) = (photosSliceData.count, photosSliceData.photos, photosSliceData.users)
                photos = photosValue
                totalCount = Int(count)
                isComplete = false
        }

        var images = accumulated
        for i in 0 ..< photos.count {
            if let image = telegramMediaImageFromApiPhoto(photos[i]), let reference = image.reference {
                var date: Int32 = 0
                switch photos[i] {
                    case let .photo(photoData):
                        let apiDate = photoData.date
                        date = apiDate
                    case .photoEmpty:
                        break
                }
                images.append(TelegramPeerPhoto(image: image, reference: reference, date: date, index: Int(offset) + i, totalCount: totalCount, messageId: nil))
            }
        }

        let nextOffset = Int(offset) + photos.count
        if isComplete || photos.isEmpty || nextOffset >= totalCount || nextOffset >= maximumFetchedUserPhotos {
            return .single(images)
        }
        return fetchUserPhotosPage(network: network, inputUser: inputUser, offset: Int32(nextOffset), accumulated: images)
    }
}

func _internal_requestPeerPhotos(accountPeerId: PeerId, postbox: Postbox, network: Network, peerId: PeerId) -> Signal<[TelegramPeerPhoto], NoError> {
    return postbox.transaction{ transaction -> Peer? in
        return transaction.getPeer(peerId)
    }
    |> mapToSignal { peer -> Signal<[TelegramPeerPhoto], NoError> in
        if let peer = peer as? TelegramUser, let inputUser = apiInputUser(peer) {
            return fetchUserPhotosPage(network: network, inputUser: inputUser, offset: 0, accumulated: [])
        } else if let peer = peer, let inputPeer = apiInputPeer(peer) {
            return network.request(Api.functions.messages.search(flags: 0, peer: inputPeer, q: "", fromId: nil, savedPeerId: nil, savedReaction: nil, topMsgId: nil, filter: .inputMessagesFilterChatPhotos, minDate: 0, maxDate: 0, offsetId: 0, addOffset: 0, limit: 1000, maxId: 0, minId: 0, hash: 0))
            |> map(Optional.init)
            |> `catch` { _ -> Signal<Api.messages.Messages?, NoError> in
                return .single(nil)
            }
            |> mapToSignal { result -> Signal<[TelegramPeerPhoto], NoError> in
                if let result = result {
                    let messages: [Api.Message]
                    let chats: [Api.Chat]
                    let users: [Api.User]
                    switch result {
                        case let .channelMessages(channelMessagesData):
                            let (apiMessages, apiChats, apiUsers) = (channelMessagesData.messages, channelMessagesData.chats, channelMessagesData.users)
                            messages = apiMessages
                            chats = apiChats
                            users = apiUsers
                        case let .messages(messagesData):
                            let (apiMessages, apiChats, apiUsers) = (messagesData.messages, messagesData.chats, messagesData.users)
                            messages = apiMessages
                            chats = apiChats
                            users = apiUsers
                        case let .messagesSlice(messagesSliceData):
                            let (apiMessages, apiChats, apiUsers) = (messagesSliceData.messages, messagesSliceData.chats, messagesSliceData.users)
                            messages = apiMessages
                            chats = apiChats
                            users = apiUsers
                        case .messagesNotModified:
                            messages = []
                            chats = []
                            users = []
                    }
                    
                    return postbox.transaction { transaction -> [Message] in
                        var peers: [PeerId: Peer] = [:]
                        
                        for user in users {
                            if let user = TelegramUser.merge(transaction.getPeer(user.peerId) as? TelegramUser, rhs: user) {
                                peers[user.id] = user
                            }
                        }
                        
                        for chat in chats {
                            if let groupOrChannel = parseTelegramGroupOrChannel(chat: chat) {
                                peers[groupOrChannel.id] = groupOrChannel
                            }
                        }
                        
                        var renderedMessages: [Message] = []
                        for message in messages {
                            if let message = StoreMessage(apiMessage: message, accountPeerId: accountPeerId, peerIsForum: peer.isForumOrMonoForum), let renderedMessage = locallyRenderedMessage(message: message, peers: peers) {
                                renderedMessages.append(renderedMessage)
                            }
                        }
                        
                        return renderedMessages
                    } |> map { messages -> [TelegramPeerPhoto] in
                        var photos: [TelegramPeerPhoto] = []
                        var index:Int = 0
                        for message in messages {
                            if let media = message.media.first as? TelegramMediaAction {
                                switch media.action {
                                    case let .photoUpdated(image):
                                        if let image = image {
                                            photos.append(TelegramPeerPhoto(image: image, reference: image.reference, date: message.timestamp, index: index, totalCount: messages.count, messageId: message.id))
                                        }
                                    default:
                                        break
                                }
                            }
                            index += 1
                        }
                        return photos
                    }
                    
                } else {
                    return .single([])
                }
            }
        } else {
            return .single([])
        }
    }
}

// Full-profile photos retain Api.Photo.date, unlike the cached TelegramMediaImage.
func _internal_requestCurrentPeerPhotos(postbox: Postbox, network: Network, peerId: PeerId) -> Signal<[TelegramPeerPhoto], NoError> {
    return postbox.transaction { $0.getPeer(peerId) }
    |> mapToSignal { peer -> Signal<[TelegramPeerPhoto], NoError> in
        guard let peer else { return .single([]) }
        let photos: Signal<[Api.Photo], NoError>
        if let user = peer as? TelegramUser, let inputUser = apiInputUser(user) {
            photos = network.request(Api.functions.users.getFullUser(id: inputUser))
            |> map { result -> [Api.Photo] in
                switch result {
                case let .userFull(result):
                    switch result.fullUser {
                    case let .userFull(user):
                        return [user.personalPhoto, user.profilePhoto, user.fallbackPhoto].compactMap { $0 }
                    }
                }
            }
            |> `catch` { _ in .single([]) }
        } else {
            let fullChat: Signal<Api.messages.ChatFull, MTRpcError>
            if let channel = apiInputChannel(peer) {
                fullChat = network.request(Api.functions.channels.getFullChannel(channel: channel))
            } else if peer is TelegramGroup {
                fullChat = network.request(Api.functions.messages.getFullChat(chatId: peerId.id._internalGetInt64Value()))
            } else {
                return .single([])
            }
            photos = fullChat
            |> map { result -> [Api.Photo] in
                switch result {
                case let .chatFull(result):
                    switch result.fullChat {
                    case let .channelFull(chat): return [chat.chatPhoto]
                    case let .chatFull(chat): return [chat.chatPhoto].compactMap { $0 }
                    case let .communityFull(chat): return [chat.chatPhoto]
                    }
                }
            }
            |> `catch` { _ in .single([]) }
        }
        return photos |> map { photos in
            return photos.compactMap { photo -> TelegramPeerPhoto? in
                guard case let .photo(data) = photo, data.date > 0, let image = telegramMediaImageFromApiPhoto(photo) else { return nil }
                return TelegramPeerPhoto(image: image, reference: image.reference, date: data.date, index: 0, totalCount: 0, messageId: nil)
            }
        }
    }
}
