import Foundation
import Postbox
import SwiftSignalKit

// Patchgram "Save deleted messages": keep the media of a message, not only its text.
//
// A deleted message survives in the postbox, but its media does not follow on its own.
// Media bytes are downloaded on demand, and once the server drops the message its file
// reference can no longer be revalidated — so whatever was not already cached when the
// deletion arrives is gone for good, and the saved message shows an empty frame. The only
// window in which the media can still be taken is while the message is alive, which is what
// this does: as messages arrive — on every signed-in account whose update loop is running,
// not just the one on screen — their media is pulled into the media box in the background.
//
// It has to be cheap enough to leave switched on permanently, so it is bounded on every
// axis:
//   * only media below a size cap is taken, and the cap is far lower off Wi-Fi — a deleted
//     photo, voice message or round video is the case worth keeping, a 300 MB film is not;
//   * at most two fetches run at a time, so it never competes with what the user is looking
//     at for bandwidth;
//   * the pending queue is bounded and drops its oldest entries, so a busy channel or a long
//     catch-up after an account switch cannot make it grow without limit;
//   * anything already cached is skipped without touching the network, and each message and
//     resource is considered only once.
//
// While fetches are outstanding the manager reports itself as a running important task, so a
// background wake-up is not cut short halfway through storing a message that may be deleted
// before the app is next opened.
private struct PatchgramMediaRetentionItem {
    let peerId: PeerId
    let reference: MediaResourceReference
    let contentType: MediaResourceUserContentType
}

final class PatchgramMediaRetentionManager {
    private static let maximumConcurrentFetches = 2
    private static let maximumPendingItems = 96
    private static let maximumMessagesPerBatch = 64
    private static let maximumFileSizeWifi: Int64 = 6 * 1024 * 1024
    private static let maximumFileSizeCellular: Int64 = 1536 * 1024
    private static let recentIdLimit = 512

    private let queue: Queue
    private let postbox: Postbox

    private var pending: [PatchgramMediaRetentionItem] = []
    private var active: [MediaResourceId: Disposable] = [:]
    private var isProcessing = false

    // Bounded "already considered" sets: a FIFO of the ids plus a matching set for lookup, so
    // repeated updates for the same message (or the same media forwarded around) do not queue
    // the same download twice, without the sets growing for the lifetime of the process.
    private var recentMessageIds: [MessageId] = []
    private var recentMessageIdSet = Set<MessageId>()
    private var recentResourceIds: [MediaResourceId] = []
    private var recentResourceIdSet = Set<MediaResourceId>()

    private var networkType: NetworkType = .none
    private var networkTypeDisposable: Disposable?

    let isRunning = ValuePromise<Bool>(false, ignoreRepeated: true)

    init(queue: Queue, postbox: Postbox) {
        self.queue = queue
        self.postbox = postbox
    }

    deinit {
        self.networkTypeDisposable?.dispose()
        for (_, disposable) in self.active {
            disposable.dispose()
        }
    }

    private var maximumFileSize: Int64 {
        switch self.networkType {
        case .wifi:
            return PatchgramMediaRetentionManager.maximumFileSizeWifi
        default:
            return PatchgramMediaRetentionManager.maximumFileSizeCellular
        }
    }

    // Every subscription to the network type spins up its own queue, reachability watcher and
    // radio-technology observer, so this is started on the first message that actually reaches
    // the manager rather than per account at launch. Until it reports in, the lower cap applies.
    private func beginObservingNetworkTypeIfNeeded() {
        if self.networkTypeDisposable != nil {
            return
        }
        self.networkTypeDisposable = (currentNetworkType()
        |> deliverOn(self.queue)).start(next: { [weak self] value in
            self?.networkType = value
        })
    }

    func add(messageIds: [MessageId]) {
        assert(self.queue.isCurrent())

        var ids: [MessageId] = []
        for id in messageIds {
            if id.namespace != Namespaces.Message.Cloud {
                continue
            }
            // Secret chat media is fetched and decrypted by its own pipeline; touching those
            // resources from here would fetch bytes nothing can read.
            if id.peerId.namespace == Namespaces.Peer.SecretChat {
                continue
            }
            if self.recentMessageIdSet.contains(id) {
                continue
            }
            self.noteMessageId(id)
            ids.append(id)
        }
        if ids.count > PatchgramMediaRetentionManager.maximumMessagesPerBatch {
            // Keep the newest: after a long catch-up the older end of the batch is the part
            // most likely to have been deleted (and thus unfetchable) already.
            ids = Array(ids.suffix(PatchgramMediaRetentionManager.maximumMessagesPerBatch))
        }
        if ids.isEmpty {
            return
        }
        self.beginObservingNetworkTypeIfNeeded()

        let maximumFileSize = self.maximumFileSize
        let _ = (self.postbox.transaction { transaction -> [PatchgramMediaRetentionItem] in
            return patchgramMediaRetentionItems(transaction: transaction, messageIds: ids, maximumFileSize: maximumFileSize)
        }
        |> deliverOn(self.queue)).start(next: { [weak self] items in
            self?.enqueue(items)
        })
    }

    private func noteMessageId(_ id: MessageId) {
        self.recentMessageIdSet.insert(id)
        self.recentMessageIds.append(id)
        if self.recentMessageIds.count > PatchgramMediaRetentionManager.recentIdLimit {
            let removeCount = self.recentMessageIds.count - PatchgramMediaRetentionManager.recentIdLimit
            for removed in self.recentMessageIds.prefix(removeCount) {
                self.recentMessageIdSet.remove(removed)
            }
            self.recentMessageIds.removeFirst(removeCount)
        }
    }

    private func noteResourceId(_ id: MediaResourceId) {
        self.recentResourceIdSet.insert(id)
        self.recentResourceIds.append(id)
        if self.recentResourceIds.count > PatchgramMediaRetentionManager.recentIdLimit {
            let removeCount = self.recentResourceIds.count - PatchgramMediaRetentionManager.recentIdLimit
            for removed in self.recentResourceIds.prefix(removeCount) {
                self.recentResourceIdSet.remove(removed)
            }
            self.recentResourceIds.removeFirst(removeCount)
        }
    }

    private func enqueue(_ items: [PatchgramMediaRetentionItem]) {
        assert(self.queue.isCurrent())

        for item in items {
            let resourceId = item.reference.resource.id
            if self.recentResourceIdSet.contains(resourceId) {
                continue
            }
            if self.postbox.mediaBox.completedResourcePath(item.reference.resource) != nil {
                self.noteResourceId(resourceId)
                continue
            }
            self.noteResourceId(resourceId)
            self.pending.append(item)
        }
        if self.pending.count > PatchgramMediaRetentionManager.maximumPendingItems {
            self.pending.removeFirst(self.pending.count - PatchgramMediaRetentionManager.maximumPendingItems)
        }
        self.processPending()
    }

    private func processPending() {
        assert(self.queue.isCurrent())

        // A fetch of an already-local resource completes synchronously, which re-enters here
        // from its own completion; the guard keeps that from recursing, and the loop below
        // picks the freed slot up on its next turn regardless.
        if self.isProcessing {
            return
        }
        self.isProcessing = true
        while self.active.count < PatchgramMediaRetentionManager.maximumConcurrentFetches, !self.pending.isEmpty {
            let item = self.pending.removeLast()
            let resourceId = item.reference.resource.id
            if self.active[resourceId] != nil {
                continue
            }
            let disposable = MetaDisposable()
            self.active[resourceId] = disposable
            disposable.set((fetchedMediaResource(
                mediaBox: self.postbox.mediaBox,
                userLocation: .peer(item.peerId),
                userContentType: item.contentType,
                reference: item.reference,
                statsCategory: .generic,
                preferBackgroundReferenceRevalidation: true,
                continueInBackground: true
            )
            |> ignoreValues
            |> `catch` { _ -> Signal<Never, NoError> in
                return .complete()
            }
            |> deliverOn(self.queue)).start(completed: { [weak self] in
                guard let self else {
                    return
                }
                self.active.removeValue(forKey: resourceId)
                self.processPending()
            }))
        }
        self.isProcessing = false
        self.isRunning.set(!self.active.isEmpty || !self.pending.isEmpty)
    }
}

private func patchgramMediaRetentionItems(transaction: Transaction, messageIds: [MessageId], maximumFileSize: Int64) -> [PatchgramMediaRetentionItem] {
    var result: [PatchgramMediaRetentionItem] = []
    for id in messageIds {
        guard let message = transaction.getMessage(id) else {
            continue
        }
        // Self-destructing media cannot be fetched before it is opened, and opening it is
        // exactly what the user does not want to do behind their own back.
        if message.containsSecretMedia {
            continue
        }
        let messageReference = MessageReference(message)
        guard messageReference.id != nil else {
            continue
        }
        for media in message.media {
            if let image = media as? TelegramMediaImage {
                guard let representation = largestImageRepresentation(image.representations) else {
                    continue
                }
                if let size = representation.resource.size, size > maximumFileSize {
                    continue
                }
                result.append(PatchgramMediaRetentionItem(
                    peerId: id.peerId,
                    reference: ImageMediaReference.message(message: messageReference, media: image).resourceReference(representation.resource),
                    contentType: .image
                ))
            } else if let file = media as? TelegramMediaFile {
                // Pack media, not the sender's own content: it is shared, tiny, and stays
                // reachable through the sticker set after the message is gone.
                if file.isSticker || file.isVideoSticker || file.isAnimatedSticker || file.isCustomEmoji {
                    continue
                }
                // An unknown size is almost always a stream of unbounded length; the cap
                // exists precisely so this never turns into an unbounded download.
                guard let size = file.size, size <= maximumFileSize else {
                    continue
                }
                result.append(PatchgramMediaRetentionItem(
                    peerId: id.peerId,
                    reference: FileMediaReference.message(message: messageReference, media: file).resourceReference(file.resource),
                    contentType: MediaResourceUserContentType(file: file)
                ))
            }
        }
    }
    return result
}
