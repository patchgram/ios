import Foundation
import UIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import AccountContext

// Copy-protected cloud messages cannot be forwarded by reference. This manager downloads their
// resources and enqueues fresh outgoing messages without a forward header.

public struct PatchgramForwardState: Equatable {
    public let total: Int
    public let completed: Int
    public let totalBytes: Int64
    public let receivedBytes: Int64
    public let isPaused: Bool

    public init(total: Int, completed: Int, totalBytes: Int64, receivedBytes: Int64, isPaused: Bool) {
        self.total = total
        self.completed = completed
        self.totalBytes = totalBytes
        self.receivedBytes = receivedBytes
        self.isPaused = isPaused
    }
}

private enum PatchgramForwardItemMedia {
    case image(TelegramMediaImage, TelegramMediaImageRepresentation)
    case file(TelegramMediaFile)
    case direct(Media)
    case text
}

private struct PatchgramForwardItem {
    let message: Message
    let media: PatchgramForwardItemMedia
    let resource: TelegramMediaResource?
    let size: Int64
    let text: String
    let attributes: [MessageAttribute]
    let inlineStickers: [MediaId: Media]
}

private struct PatchgramForwardBatch {
    var items: [PatchgramForwardItem]
    let sourceGroupingKey: Int64?
    var localGroupingKey: Int64?
    let threadId: Int64?

    var totalBytes: Int64 {
        return self.items.reduce(0) { $0 + $1.size }
    }
}

private struct PatchgramForwardInterceptionBatch {
    var sourceMessages: [Message]
    var forwardingAttributes: [MessageId: [MessageAttribute]]
    let threadId: Int64?
}

private enum PatchgramForwardDeliveryResult {
    case delivered
    case failed([MessageId])
}

private final class PatchgramForwardOperation {
    let context: AccountContext
    let peerId: PeerId
    var batches: [PatchgramForwardBatch]

    var batchIndex: Int = 0
    var itemIndex: Int = 0
    var completedItems: Int = 0
    var completedBytes: Int64 = 0
    var batchDownloadedBytes: Int64 = 0
    var currentBytes: Int64 = 0
    var preparedMessages: [EnqueueMessage] = []
    var isEnqueuing: Bool = false
    var isDownloading: Bool = false
    var isPaused: Bool = false

    let fetchDisposable = MetaDisposable()
    let statusDisposable = MetaDisposable()
    let dataDisposable = MetaDisposable()
    let enqueueDisposable = MetaDisposable()
    let deliveryDisposable = MetaDisposable()

    init(context: AccountContext, peerId: PeerId, batches: [PatchgramForwardBatch]) {
        self.context = context
        self.peerId = peerId
        self.batches = batches
    }

    var totalItems: Int {
        return self.batches.reduce(0) { $0 + $1.items.count }
    }

    var totalBytes: Int64 {
        return self.batches.reduce(0) { $0 + $1.totalBytes }
    }

    func append(batches: [PatchgramForwardBatch]) {
        self.batches.append(contentsOf: batches)
    }

    func makeState() -> PatchgramForwardState {
        let receivedBytes = self.completedBytes + self.batchDownloadedBytes + self.currentBytes
        return PatchgramForwardState(
            total: self.totalItems,
            completed: self.completedItems,
            totalBytes: self.totalBytes,
            receivedBytes: min(self.totalBytes, receivedBytes),
            isPaused: self.isPaused
        )
    }

    func disposeAll() {
        self.fetchDisposable.dispose()
        self.statusDisposable.dispose()
        self.dataDisposable.dispose()
        self.enqueueDisposable.dispose()
        self.deliveryDisposable.dispose()
    }
}

public final class PatchgramForwardManager {
    public static let shared = PatchgramForwardManager()

    private let queue = Queue.mainQueue()
    private var operations: [PeerId: PatchgramForwardOperation] = [:]
    private let statesPromise = ValuePromise<[PeerId: PatchgramForwardState]>([:], ignoreRepeated: true)

    private init() {
    }

    public func state(for peerId: PeerId) -> Signal<PatchgramForwardState?, NoError> {
        return self.statesPromise.get()
        |> map { $0[peerId] }
        |> distinctUntilChanged
    }

    public static func requiresReupload(message: Message) -> Bool {
        if isSavedDeletedChannelMessage(message) {
            return true
        }
        if message.paidContent != nil {
            return true
        }
        if patchgramMessageRawCopyProtected(message) {
            return true
        }
        if PatchgramRuntime.disableTTL && patchgramMessageHasTTLMedia(message) {
            return true
        }
        return false
    }

    public static func requiresReupload(transaction: Transaction, message: Message) -> Bool {
        if requiresReupload(message: message) {
            return true
        }
        if let peer = transaction.getPeer(message.id.peerId) {
            if let channel = peer as? TelegramChannel, channel.flags.contains(.copyProtectionEnabled) {
                return true
            }
            if let group = peer as? TelegramGroup, group.flags.contains(.copyProtectionEnabled) {
                return true
            }
        }
        if let cachedUserData = transaction.getPeerCachedData(peerId: message.id.peerId) as? CachedUserData,
           cachedUserData.flags.contains(.copyProtectionEnabled) || cachedUserData.flags.contains(.myCopyProtectionEnabled) {
            return true
        }
        return false
    }

    public static func messagesRequiringReupload(
        context: AccountContext,
        messages: [Message]
    ) -> Signal<[Message], NoError> {
        return context.account.postbox.transaction { transaction -> [Message] in
            return messages.filter { message in
                return requiresReupload(transaction: transaction, message: message)
            }
        }
    }

    public func interceptOutgoingMessages(
        context: AccountContext,
        peerId: PeerId,
        messages: [EnqueueMessage]
    ) -> Signal<[EnqueueMessage], NoError> {
        guard messages.contains(where: { message in
            if case .forward = message {
                return true
            } else {
                return false
            }
        }) else {
            return .single(messages)
        }
        return context.account.postbox.transaction { transaction -> ([EnqueueMessage], [PatchgramForwardInterceptionBatch]) in
            var remainingMessages: [EnqueueMessage] = []
            var batches: [PatchgramForwardInterceptionBatch] = []
            for message in messages {
                guard case let .forward(source, threadId, _, attributes, _) = message,
                      let sourceMessage = transaction.getMessage(source),
                      PatchgramRuntime.enableCopyProtectedContent || PatchgramForwardManager.isSavedDeletedChannelMessage(sourceMessage),
                      PatchgramForwardManager.requiresReupload(transaction: transaction, message: sourceMessage) else {
                    remainingMessages.append(message)
                    continue
                }

                if let index = batches.firstIndex(where: { $0.threadId == threadId }) {
                    batches[index].sourceMessages.append(sourceMessage)
                    batches[index].forwardingAttributes[source] = attributes
                } else {
                    batches.append(PatchgramForwardInterceptionBatch(
                        sourceMessages: [sourceMessage],
                        forwardingAttributes: [source: attributes],
                        threadId: threadId
                    ))
                }
            }
            return (remainingMessages, batches)
        }
        |> map { [weak self] remainingMessages, batches -> [EnqueueMessage] in
            guard let self else {
                return remainingMessages
            }
            for batch in batches {
                self.startForwarding(
                    context: context,
                    sourceMessages: batch.sourceMessages,
                    toPeerId: peerId,
                    threadId: batch.threadId,
                    forwardingAttributes: batch.forwardingAttributes
                )
            }
            return remainingMessages
        }
    }

    private static func isSavedDeletedChannelMessage(_ message: Message) -> Bool {
        return message.id.peerId.namespace == Namespaces.Peer.CloudChannel
            && message.attributes.contains(where: { $0 is PatchgramDeletedMessageAttribute })
    }

    private func publish() {
        assert(self.queue.isCurrent())
        var states: [PeerId: PatchgramForwardState] = [:]
        for (peerId, operation) in self.operations {
            states[peerId] = operation.makeState()
        }
        self.statesPromise.set(states)
    }

    // Attributes belong to the outgoing forward request, rather than the source message. Passing
    // them through preserves hide-caption, silent, schedule, send-as and paid-message behavior.
    public func startForwarding(
        context: AccountContext,
        sourceMessages: [Message],
        toPeerId: PeerId,
        threadId: Int64?,
        forwardingAttributes: [MessageId: [MessageAttribute]] = [:]
    ) {
        self.queue.async {
            let batches = patchgramForwardBatches(
                from: sourceMessages,
                threadId: threadId,
                forwardingAttributes: forwardingAttributes
            )
            guard !batches.isEmpty else {
                return
            }
            if let operation = self.operations[toPeerId] {
                operation.append(batches: batches)
                self.publish()
                return
            }
            let operation = PatchgramForwardOperation(context: context, peerId: toPeerId, batches: batches)
            self.operations[toPeerId] = operation
            self.publish()
            self.processNext(peerId: toPeerId)
        }
    }

    public func togglePause(peerId: PeerId) {
        self.queue.async {
            guard let operation = self.operations[peerId] else {
                return
            }
            operation.isPaused = !operation.isPaused
            // Pause holds only the SEND, never the caching. An already in-flight download is left to
            // finish so its progress is neither discarded nor re-fetched; once a batch has finished
            // downloading it parks its prepared messages and is enqueued only after the user resumes.
            // No NEW download is started while paused (see processNext). Resuming re-enters the state
            // machine, which flushes a parked batch or continues downloading where it left off.
            if !operation.isPaused {
                self.processNext(peerId: peerId)
            }
            self.publish()
        }
    }

    public func cancel(peerId: PeerId) {
        self.queue.async {
            guard let operation = self.operations[peerId] else {
                return
            }
            operation.disposeAll()
            self.operations.removeValue(forKey: peerId)
            self.publish()
        }
    }

    private func finish(peerId: PeerId) {
        if let operation = self.operations[peerId] {
            operation.disposeAll()
        }
        self.operations.removeValue(forKey: peerId)
        self.publish()
    }

    private func processNext(peerId: PeerId) {
        assert(self.queue.isCurrent())
        // Note: this is deliberately NOT gated on `isPaused`. Pausing must not freeze the whole state
        // machine — an in-flight download still needs to run its completion, and prepared text/direct
        // items can still be assembled. Pause is enforced at the two points that matter below: starting
        // a new download and enqueuing (the actual send).
        guard let operation = self.operations[peerId], !operation.isEnqueuing, !operation.isDownloading else {
            return
        }
        guard operation.batchIndex < operation.batches.count else {
            self.finish(peerId: peerId)
            return
        }

        let batch = operation.batches[operation.batchIndex]
        while operation.itemIndex < batch.items.count {
            let item = batch.items[operation.itemIndex]
            switch item.media {
            case .text:
                operation.preparedMessages.append(patchgramEnqueueMessage(item: item, media: nil, batch: batch))
                operation.itemIndex += 1
            case let .direct(media):
                operation.preparedMessages.append(patchgramEnqueueMessage(item: item, media: media, batch: batch))
                operation.itemIndex += 1
            case .image, .file:
                // Do not begin a new download while paused; wait for the user to resume.
                if operation.isPaused {
                    return
                }
                self.download(item: item, batch: batch, operation: operation)
                return
            }
        }

        // The batch has finished caching. Holding the send is the whole point of pause: park the
        // prepared messages and enqueue them only once the user resumes (togglePause re-enters here).
        guard !operation.isPaused else {
            return
        }
        self.enqueuePreparedBatch(batch, operation: operation)
    }

    private func download(item: PatchgramForwardItem, batch: PatchgramForwardBatch, operation: PatchgramForwardOperation) {
        assert(self.queue.isCurrent())
        let context = operation.context
        let peerId = operation.peerId
        operation.currentBytes = 0
        operation.isDownloading = true

        let fetchSignal: Signal<Void, NoError>
        let statusSignal: Signal<MediaResourceStatus, NoError>
        switch item.media {
        case let .image(image, representation):
            fetchSignal = messageMediaImageInteractiveFetched(
                context: context,
                message: item.message,
                image: image,
                resource: representation.resource,
                userInitiated: true,
                storeToDownloadsPeerId: nil
            )
            statusSignal = messageMediaImageStatus(context: context, messageId: item.message.id, image: image)
        case let .file(file):
            fetchSignal = messageMediaFileInteractiveFetched(
                context: context,
                message: item.message,
                file: file,
                userInitiated: true
            )
            statusSignal = messageMediaFileStatus(context: context, messageId: item.message.id, file: file)
        case .direct, .text:
            return
        }

        operation.fetchDisposable.set(fetchSignal.start())
        operation.statusDisposable.set((statusSignal
        |> deliverOn(self.queue)).start(next: { [weak self, weak operation] status in
            guard let self, let operation, self.operations[peerId] === operation else {
                return
            }
            switch status {
            case let .Fetching(_, progress), let .Paused(progress):
                operation.currentBytes = Int64(Float(item.size) * progress)
            case .Local:
                operation.currentBytes = item.size
            case .Remote:
                break
            }
            self.publish()
        }))

        guard let resource = item.resource else {
            operation.isDownloading = false
            operation.itemIndex += 1
            self.publish()
            self.processNext(peerId: peerId)
            return
        }
        operation.dataDisposable.set((context.account.postbox.mediaBox.resourceData(resource)
        |> filter { $0.complete }
        |> take(1)
        |> deliverOn(self.queue)).start(next: { [weak self, weak operation] data in
            // Deliberately NOT guarded on `!isPaused`: a download that was already in flight when the
            // user paused is allowed to finish caching (its data is captured and the prepared message
            // parked). The subsequent processNext holds the send while paused.
            guard let self, let operation, self.operations[peerId] === operation else {
                return
            }
            operation.fetchDisposable.set(nil)
            operation.statusDisposable.set(nil)
            operation.dataDisposable.set(nil)
            operation.isDownloading = false
            if let media = patchgramReuploadMedia(
                from: item,
                size: data.size,
                mediaBox: context.account.postbox.mediaBox
            ) {
                operation.preparedMessages.append(patchgramEnqueueMessage(item: item, media: media, batch: batch))
            }
            operation.batchDownloadedBytes += item.size
            operation.currentBytes = 0
            operation.itemIndex += 1
            self.publish()
            self.processNext(peerId: peerId)
        }))
    }

    private func enqueuePreparedBatch(_ batch: PatchgramForwardBatch, operation: PatchgramForwardOperation) {
        assert(self.queue.isCurrent())
        guard !operation.preparedMessages.isEmpty else {
            self.completeBatch(batch, operation: operation)
            return
        }
        operation.isEnqueuing = true
        self.enqueue(
            messages: operation.preparedMessages,
            batch: batch,
            operation: operation,
            isUngroupedRetry: false
        )
    }

    private func enqueue(
        messages: [EnqueueMessage],
        batch: PatchgramForwardBatch,
        operation: PatchgramForwardOperation,
        isUngroupedRetry: Bool
    ) {
        assert(self.queue.isCurrent())
        let peerId = operation.peerId
        operation.enqueueDisposable.set((enqueueMessages(account: operation.context.account, peerId: peerId, messages: messages)
        |> deliverOn(self.queue)).start(next: { [weak self, weak operation] enqueuedMessageIds in
            guard let self, let operation, self.operations[peerId] === operation else {
                return
            }
            let messageIds = enqueuedMessageIds.compactMap { $0 }
            guard !messageIds.isEmpty else {
                self.completeBatch(batch, operation: operation)
                return
            }
            self.monitorDelivery(
                messageIds: messageIds,
                enqueuedMessageIds: enqueuedMessageIds,
                messages: messages,
                batch: batch,
                operation: operation,
                isUngroupedRetry: isUngroupedRetry
            )
        }))
    }

    private func monitorDelivery(
        messageIds: [MessageId],
        enqueuedMessageIds: [MessageId?],
        messages: [EnqueueMessage],
        batch: PatchgramForwardBatch,
        operation: PatchgramForwardOperation,
        isUngroupedRetry: Bool
    ) {
        assert(self.queue.isCurrent())
        let peerId = operation.peerId
        let viewKey = PostboxViewKey.messages(Set(messageIds))
        let statusSignals: [Signal<(PendingMessageStatus?, PendingMessageFailureReason?), NoError>] = messageIds.map { messageId in
            return operation.context.account.pendingMessageManager.pendingMessageStatus(messageId)
        }
        let deliverySignal = combineLatest(
            operation.context.account.postbox.combinedView(keys: [viewKey]),
            combineLatest(statusSignals)
        )
        |> mapToSignal { combinedView, _ -> Signal<PatchgramForwardDeliveryResult, NoError> in
            guard let messagesView = combinedView.views[viewKey] as? MessagesView else {
                return .never()
            }
            var failedMessageIds: [MessageId] = []
            var hasPendingMessages = false
            for messageId in messageIds {
                guard let message = messagesView.messages[messageId] else {
                    continue
                }
                if message.flags.contains(.Failed) {
                    failedMessageIds.append(messageId)
                } else {
                    hasPendingMessages = true
                }
            }
            if hasPendingMessages {
                return .never()
            } else if failedMessageIds.isEmpty {
                return .single(.delivered)
            } else {
                return .single(.failed(failedMessageIds))
            }
        }
        |> take(1)
        |> deliverOn(self.queue)

        operation.deliveryDisposable.set(deliverySignal.start(next: { [weak self, weak operation] result in
            guard let self, let operation, self.operations[peerId] === operation else {
                return
            }
            switch result {
            case .delivered:
                self.completeBatch(batch, operation: operation)
            case let .failed(failedMessageIds):
                let failedMessageIdSet = Set(failedMessageIds)
                let retryMessages: [EnqueueMessage] = zip(messages, enqueuedMessageIds).compactMap { message, messageId in
                    guard let messageId, failedMessageIdSet.contains(messageId) else {
                        return nil
                    }
                    return message.withUpdatedGroupingKey { _ in nil }
                }
                guard !isUngroupedRetry, batch.localGroupingKey != nil, !retryMessages.isEmpty else {
                    self.completeBatch(batch, operation: operation)
                    return
                }

                operation.deliveryDisposable.set(nil)
                operation.enqueueDisposable.set((operation.context.account.postbox.transaction { transaction -> Void in
                    transaction.deleteMessages(failedMessageIds, forEachMedia: nil)
                }
                |> deliverOn(self.queue)).start(next: { [weak self, weak operation] in
                    guard let self, let operation, self.operations[peerId] === operation else {
                        return
                    }
                    self.enqueue(
                        messages: retryMessages,
                        batch: batch,
                        operation: operation,
                        isUngroupedRetry: true
                    )
                }))
            }
        }))
    }

    private func completeBatch(_ batch: PatchgramForwardBatch, operation: PatchgramForwardOperation) {
        assert(self.queue.isCurrent())
        operation.completedItems += batch.items.count
        operation.completedBytes += batch.totalBytes
        operation.batchDownloadedBytes = 0
        operation.currentBytes = 0
        operation.itemIndex = 0
        operation.preparedMessages.removeAll(keepingCapacity: true)
        operation.isEnqueuing = false
        operation.batchIndex += 1
        self.publish()
        self.processNext(peerId: operation.peerId)
    }
}

private func patchgramMessageRawCopyProtected(_ message: Message) -> Bool {
    if message.flags.contains(.CopyProtected) {
        return true
    }
    if let group = message.peers[message.id.peerId] as? TelegramGroup, group.flags.contains(.copyProtectionEnabled) {
        return true
    }
    if let channel = message.peers[message.id.peerId] as? TelegramChannel, channel.flags.contains(.copyProtectionEnabled) {
        return true
    }
    return false
}

private func patchgramMessageHasTTLMedia(_ message: Message) -> Bool {
    let hasTTL = message.attributes.contains(where: {
        $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute
    })
    if !hasTTL {
        return false
    }
    return message.media.contains(where: { $0 is TelegramMediaImage || $0 is TelegramMediaFile })
}

private func patchgramForwardBatches(
    from messages: [Message],
    threadId: Int64?,
    forwardingAttributes: [MessageId: [MessageAttribute]]
) -> [PatchgramForwardBatch] {
    var result: [PatchgramForwardBatch] = []
    for message in messages {
        let items = patchgramForwardItems(
            from: message,
            forwardingAttributes: forwardingAttributes[message.id] ?? []
        )
        guard !items.isEmpty else {
            continue
        }
        if let sourceGroupingKey = message.groupingKey,
           let lastIndex = result.indices.last,
           result[lastIndex].sourceGroupingKey == sourceGroupingKey,
           result[lastIndex].threadId == threadId {
            result[lastIndex].items.append(contentsOf: items)
            if result[lastIndex].items.count > 1 && result[lastIndex].localGroupingKey == nil {
                result[lastIndex].localGroupingKey = Int64.random(in: Int64.min ... Int64.max)
            }
        } else {
            result.append(PatchgramForwardBatch(
                items: items,
                sourceGroupingKey: message.groupingKey,
                localGroupingKey: items.count > 1 ? Int64.random(in: Int64.min ... Int64.max) : nil,
                threadId: threadId
            ))
        }
    }
    return result
}

private func patchgramForwardItems(
    from message: Message,
    forwardingAttributes: [MessageAttribute]
) -> [PatchgramForwardItem] {
    var medias: [Media] = []
    if let paidContent = message.paidContent {
        for case let .full(media) in paidContent.extendedMedia {
            medias.append(media)
        }
    } else {
        medias = message.media
    }

    var mediaItems: [(PatchgramForwardItemMedia, TelegramMediaResource?, Int64)] = []
    for media in medias {
        if let image = media as? TelegramMediaImage,
           let representation = largestImageRepresentation(image.representations) {
            let size = representation.resource.size ?? Int64(representation.progressiveSizes.last ?? 0)
            mediaItems.append((.image(image, representation), representation.resource, size))
        } else if let file = media as? TelegramMediaFile {
            mediaItems.append((.file(file), file.resource, file.size ?? file.resource.size ?? 0))
        } else if let directMedia = patchgramDirectMediaCopy(media) {
            mediaItems.append((.direct(directMedia), nil, 0))
        }
    }

    let hideCaption = mediaItems.count > 0 && forwardingAttributes.contains(where: { attribute in
        return (attribute as? ForwardOptionsMessageAttribute)?.hideCaptions == true
    })
    let outgoingAttributes = patchgramOutgoingForwardAttributes(forwardingAttributes)

    if mediaItems.isEmpty {
        guard !message.text.isEmpty else {
            return []
        }
        return [PatchgramForwardItem(
            message: message,
            media: .text,
            resource: nil,
            size: 0,
            text: message.text,
            attributes: patchgramSourceAttributes(message.attributes, includeText: true) + outgoingAttributes,
            inlineStickers: patchgramInlineStickers(message)
        )]
    }

    return mediaItems.enumerated().map { index, mediaItem in
        let includeText = index == 0 && !hideCaption && !message.text.isEmpty
        return PatchgramForwardItem(
            message: message,
            media: mediaItem.0,
            resource: mediaItem.1,
            size: mediaItem.2,
            text: includeText ? message.text : "",
            attributes: patchgramSourceAttributes(message.attributes, includeText: includeText) + outgoingAttributes,
            inlineStickers: includeText ? patchgramInlineStickers(message) : [:]
        )
    }
}

private func patchgramSourceAttributes(_ attributes: [MessageAttribute], includeText: Bool) -> [MessageAttribute] {
    return attributes.filter { attribute in
        if attribute is TextEntitiesMessageAttribute || attribute is RichTextMessageAttribute {
            return includeText
        }
        return attribute is MediaSpoilerMessageAttribute
            || attribute is InvertMediaMessageAttribute
            || attribute is WebpagePreviewMessageAttribute
            || attribute is EmbeddedMediaStickersMessageAttribute
    }
}

private func patchgramOutgoingForwardAttributes(_ attributes: [MessageAttribute]) -> [MessageAttribute] {
    return attributes.filter { attribute in
        return attribute is NotificationInfoMessageAttribute
            || attribute is OutgoingScheduleInfoMessageAttribute
            || attribute is OutgoingQuickReplyMessageAttribute
            || attribute is PaidStarsMessageAttribute
            || attribute is SendAsMessageAttribute
            || attribute is EffectMessageAttribute
            || attribute is SuggestedPostMessageAttribute
            || attribute is ForwardVideoTimestampAttribute
    }
}

private func patchgramInlineStickers(_ message: Message) -> [MediaId: Media] {
    var result: [MediaId: Media] = [:]
    for attribute in message.attributes {
        guard let entities = attribute as? TextEntitiesMessageAttribute else {
            continue
        }
        for entity in entities.entities {
            if case let .CustomEmoji(_, fileId) = entity.type {
                let mediaId = MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)
                if let media = message.associatedMedia[mediaId] {
                    result[mediaId] = media
                }
            }
        }
    }
    return result
}

private func patchgramDirectMediaCopy(_ media: Media) -> Media? {
    if let contact = media as? TelegramMediaContact {
        return TelegramMediaContact(
            firstName: contact.firstName,
            lastName: contact.lastName,
            phoneNumber: contact.phoneNumber,
            peerId: contact.peerId,
            vCardData: contact.vCardData
        )
    } else if let map = media as? TelegramMediaMap {
        return TelegramMediaMap(
            latitude: map.latitude,
            longitude: map.longitude,
            heading: nil,
            accuracyRadius: map.accuracyRadius,
            venue: map.venue,
            address: map.address,
            liveBroadcastingTimeout: nil,
            liveProximityNotificationRadius: nil
        )
    } else if let poll = media as? TelegramMediaPoll {
        return TelegramMediaPoll(
            pollId: MediaId(namespace: Namespaces.Media.LocalPoll, id: Int64.random(in: Int64.min ... Int64.max)),
            publicity: poll.publicity,
            kind: poll.kind,
            text: poll.text,
            textEntities: poll.textEntities,
            options: poll.options,
            correctAnswers: poll.correctAnswers,
            results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: poll.results.solution, hasUnseenVotes: false, canViewStats: false),
            isClosed: false,
            deadlineTimeout: poll.deadlineTimeout,
            deadlineDate: nil,
            pollHash: 0,
            openAnswers: poll.openAnswers,
            revotingDisabled: poll.revotingDisabled,
            shuffleAnswers: poll.shuffleAnswers,
            hideResultsUntilClose: poll.hideResultsUntilClose,
            isCreator: true,
            attachedMedia: nil,
            restrictToSubscribers: poll.restrictToSubscribers,
            countries: poll.countries
        )
    } else if let todo = media as? TelegramMediaTodo {
        return TelegramMediaTodo(
            flags: todo.flags,
            text: todo.text,
            textEntities: todo.textEntities,
            items: todo.items,
            completions: []
        )
    } else if let dice = media as? TelegramMediaDice {
        return TelegramMediaDice(emoji: dice.emoji)
    } else if let webpage = media as? TelegramMediaWebpage {
        return webpage
    }
    return nil
}

private func patchgramEnqueueMessage(
    item: PatchgramForwardItem,
    media: Media?,
    batch: PatchgramForwardBatch
) -> EnqueueMessage {
    return .message(
        text: item.text,
        attributes: item.attributes,
        inlineStickers: item.inlineStickers,
        mediaReference: media.flatMap(AnyMediaReference.standalone),
        threadId: batch.threadId,
        replyToMessageId: nil,
        replyToStoryId: nil,
        localGroupingKey: media == nil ? nil : batch.localGroupingKey,
        correlationId: nil,
        bubbleUpEmojiOrStickersets: []
    )
}

private func patchgramReuploadMedia(
    from item: PatchgramForwardItem,
    size: Int64,
    mediaBox: MediaBox
) -> Media? {
    let randomId = Int64.random(in: Int64.min ... Int64.max)
    let resource = LocalFileMediaResource(fileId: randomId, size: size)
    if let sourceResource = item.resource {
        mediaBox.copyResourceData(from: sourceResource.id, to: resource.id, synchronous: true)
    }
    switch item.media {
    case .text, .direct:
        return nil
    case let .image(image, representation):
        let newRepresentation = TelegramMediaImageRepresentation(
            dimensions: representation.dimensions,
            resource: resource,
            progressiveSizes: [],
            immediateThumbnailData: nil,
            hasVideo: false,
            isPersonal: false
        )
        return TelegramMediaImage(
            imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: randomId),
            representations: [newRepresentation],
            immediateThumbnailData: image.immediateThumbnailData,
            reference: nil,
            partialReference: nil,
            flags: []
        )
    case let .file(file):
        return TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: randomId),
            partialReference: nil,
            resource: resource,
            previewRepresentations: [],
            videoThumbnails: [],
            videoCover: nil,
            immediateThumbnailData: file.immediateThumbnailData,
            mimeType: file.mimeType,
            size: size,
            attributes: file.attributes,
            alternativeRepresentations: []
        )
    }
}
