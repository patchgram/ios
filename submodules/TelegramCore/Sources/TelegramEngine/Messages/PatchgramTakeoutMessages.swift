import Foundation
import MtProtoKit
import Postbox
import SwiftSignalKit
internal import TelegramApi

/// Carries successful pages so a caller can continue with ordinary search without losing results.
public enum PatchgramTakeoutMessagesError {
    case unavailable(collectedMessageIds: [EngineMessage.Id])
}

// Generic TL wrappers are not emitted by TelegramApi's generator. Keep the inner response parser.
private func patchgramTakeoutRequest<T>(_ request: (FunctionDescription, Buffer, DeserializeFunctionResponse<T>), id: Int64, range: Api.MessageRange? = nil) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<T>) {
    let buffer = Buffer()
    buffer.appendInt32(Int32(bitPattern: 0xaca9fd2e)) // invokeWithTakeout
    buffer.appendInt64(id)
    if let range {
        buffer.appendInt32(Int32(bitPattern: 0x365275f2)) // invokeWithMessagesRange
        range.serialize(buffer, true)
    }
    // Buffer.appendBuffer does not advance its size in this TelegramApi version.
    if let data = request.1.data {
        buffer.appendBytes(data, length: UInt(request.1.size))
    }
    return (request.0, buffer, request.2)
}

func _internal_patchgramTakeoutSelfMessageIds(account: Account, peerId: PeerId) -> Signal<[EngineMessage.Id], PatchgramTakeoutMessagesError> {
    return account.postbox.transaction { transaction -> [(PeerId, Api.InputPeer)] in
        guard let peer = transaction.getPeer(peerId), let inputPeer = apiInputPeer(peer) else {
            return []
        }
        var peers: [(PeerId, Api.InputPeer)] = [(peerId, inputPeer)]
        // Ordinary search also includes a supergroup's original basic-group history.
        if let cachedData = transaction.getPeerCachedData(peerId: peerId) as? CachedChannelData,
           let migrationReference = cachedData.migrationReference,
           let previousPeer = transaction.getPeer(migrationReference.maxMessageId.peerId),
           let previousInputPeer = apiInputPeer(previousPeer) {
            peers.append((previousPeer.id, previousInputPeer))
        }
        return peers
    }
    |> castError(PatchgramTakeoutMessagesError.self)
    |> mapToSignal { peers -> Signal<[EngineMessage.Id], PatchgramTakeoutMessagesError> in
        guard !peers.isEmpty else {
            return .fail(.unavailable(collectedMessageIds: []))
        }
        let queue = Queue(name: "Patchgram.TakeoutSelfMessages")
        return Signal { subscriber in
            let requestDisposable = MetaDisposable()
            let authorizationDisposable = MetaDisposable()
            var cancelled = false
            var takeoutId: Int64?
            var collectedIds: [EngineMessage.Id] = []
            var seenIds = Set<EngineMessage.Id>()

            func request<T>(_ data: (FunctionDescription, Buffer, DeserializeFunctionResponse<T>)) -> Signal<T, MTRpcError> {
                // FLOOD_WAIT / TAKEOUT_INIT_DELAY and server errors reach fallback immediately.
                // The timeout bounds transport stalls that have not produced an RPC error.
                return account.network.request(data, automaticFloodWait: false, failOnServerErrors: true)
                |> timeout(30.0, queue: queue, alternate: .fail(MTRpcError(errorCode: 500, errorDescription: "TAKEOUT_TIMEOUT")))
                |> deliverOn(queue)
            }

            func finish(success: Bool) {
                guard let id = takeoutId else {
                    return
                }
                takeoutId = nil
                // Cleanup outlives cancellation of the collection signal, but is itself bounded.
                let _ = (account.network.request(patchgramTakeoutRequest(Api.functions.account.finishTakeoutSession(flags: success ? 1 : 0), id: id), automaticFloodWait: false, failOnServerErrors: true)
                |> timeout(10.0, queue: queue, alternate: .complete())).startStandalone()
            }

            func fail() {
                finish(success: false)
                if !cancelled {
                    subscriber.putError(.unavailable(collectedMessageIds: collectedIds))
                }
            }

            func page(id: Int64, ranges: [Api.MessageRange], peerIndex: Int, rangeIndex: Int, offsetId: Int32) {
                guard !cancelled else {
                    return
                }
                if peerIndex == peers.count {
                    finish(success: true)
                    subscriber.putNext(collectedIds)
                    subscriber.putCompletion()
                    return
                }
                if rangeIndex == ranges.count {
                    page(id: id, ranges: ranges, peerIndex: peerIndex + 1, rangeIndex: 0, offsetId: 0)
                    return
                }
                let (currentPeerId, inputPeer) = peers[peerIndex]
                let search = Api.functions.messages.search(flags: 1 << 0, peer: inputPeer, q: "", fromId: .inputPeerSelf, savedPeerId: nil, savedReaction: nil, topMsgId: nil, filter: .inputMessagesFilterEmpty, minDate: 0, maxDate: 0, offsetId: offsetId, addOffset: 0, limit: 100, maxId: 0, minId: 0, hash: 0)
                requestDisposable.set(request(patchgramTakeoutRequest(search, id: id, range: ranges[rangeIndex])).startStandalone(next: { result in
                    guard !cancelled else {
                        return
                    }
                    let messages: [Api.Message]
                    switch result {
                    case let .messages(data):
                        messages = data.messages
                    case let .messagesSlice(data):
                        messages = data.messages
                    case let .channelMessages(data):
                        messages = data.messages
                    case .messagesNotModified:
                        // hash=0 cannot legitimately return a cached result.
                        fail()
                        return
                    }
                    if messages.isEmpty {
                        page(id: id, ranges: ranges, peerIndex: peerIndex, rangeIndex: rangeIndex + 1, offsetId: 0)
                        return
                    }
                    for message in messages {
                        let authorId: PeerId?
                        switch message {
                        case let .message(data):
                            authorId = data.fromId?.peerId
                        case let .messageService(data):
                            authorId = data.fromId?.peerId
                        case .messageEmpty:
                            continue
                        }
                        // Never broaden the deletion set beyond this account and selected chat.
                        if authorId == account.peerId, let messageId = message.id(), messageId.peerId == currentPeerId, messageId.namespace == Namespaces.Message.Cloud, seenIds.insert(messageId).inserted {
                            collectedIds.append(messageId)
                        }
                    }
                    guard let nextOffset = messages.map({ $0.rawId }).filter({ $0 > 0 }).min(), offsetId == 0 || nextOffset < offsetId else {
                        // A repeating page is incomplete, so retain it and use ordinary search.
                        fail()
                        return
                    }
                    page(id: id, ranges: ranges, peerIndex: peerIndex, rangeIndex: rangeIndex, offsetId: nextOffset)
                }, error: { _ in
                    fail()
                }))
            }

            func beginTakeout() {
                guard !cancelled else {
                    return
                }
                var flags: Int32 = 0
                for (id, _) in peers {
                    if id.namespace == Namespaces.Peer.CloudGroup {
                        flags |= (1 << 2) | (1 << 3)
                    } else if id.namespace == Namespaces.Peer.CloudChannel {
                        flags |= 1 << 3
                    }
                }
                // Let an in-flight initialization return even after cancellation so its newly
                // allocated session can be closed. The request timeout bounds this lifetime.
                let _ = request(Api.functions.account.initTakeoutSession(flags: flags, fileMaxSize: nil)).startStandalone(next: { result in
                    switch result {
                    case let .takeout(data):
                        takeoutId = data.id
                    }
                    guard !cancelled, let id = takeoutId else {
                        finish(success: false)
                        return
                    }
                    requestDisposable.set(request(patchgramTakeoutRequest(Api.functions.messages.getSplitRanges(), id: id)).startStandalone(next: { ranges in
                        guard !ranges.isEmpty else {
                            fail()
                            return
                        }
                        page(id: id, ranges: ranges, peerIndex: 0, rangeIndex: 0, offsetId: 0)
                    }, error: { _ in
                        fail()
                    }))
                }, error: { _ in
                    fail()
                })
            }
            queue.async {
                guard !cancelled else {
                    return
                }
                // Creating a takeout session can trigger Telegram's export notification.
                // Check the server's current authorization before making that request; never
                // use the date this account was added locally or another device's session.
                authorizationDisposable.set(request(Api.functions.account.getAuthorizations()).startStandalone(next: { result in
                    guard !cancelled else {
                        return
                    }
                    let currentCreationDate: Int32?
                    switch result {
                    case let .authorizations(data):
                        currentCreationDate = data.authorizations.compactMap { authorization -> Int32? in
                            switch authorization {
                            case let .authorization(data):
                                return (data.flags & (1 << 0)) != 0 ? data.dateCreated : nil
                            }
                        }.first
                    }
                    guard let currentCreationDate, currentCreationDate > 0,
                          account.network.context.globalTime() - Double(currentCreationDate) >= 24.0 * 60.0 * 60.0 else {
                        fail()
                        return
                    }
                    beginTakeout()
                }, error: { _ in
                    // Unknown session age is not permission to initialize an export.
                    fail()
                }))
            }
            return ActionDisposable {
                queue.async {
                    cancelled = true
                    authorizationDisposable.dispose()
                    requestDisposable.dispose()
                    finish(success: false)
                }
            }
        }
    }
}
