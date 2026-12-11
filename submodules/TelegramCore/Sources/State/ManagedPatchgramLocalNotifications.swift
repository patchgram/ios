import Foundation
import MtProtoKit
import Postbox
import SwiftSignalKit
internal import TelegramApi

// Fetching unread messages is read-only. It lets the local filter distinguish fresh events
// from server counters that still include notifications dismissed on this device.
private func validatePatchgramLocalNotifications(postbox: Postbox, network: Network, accountPeerId: PeerId, validation: PatchgramLocalNotificationValidation, offsetId: Int32 = 0, accumulatedMessageIds: Set<MessageId> = []) -> Signal<Set<MessageId>?, NoError> {
    return postbox.transaction { transaction -> Signal<Set<MessageId>?, NoError> in
        guard let peer = transaction.getPeer(validation.peerId), let inputPeer = apiInputPeer(peer) else {
            return .single(nil)
        }
        let threadInput = FetchMessageHistoryHoleThreadInput.direct(peerId: validation.peerId, threadId: validation.threadId)
        let threadId = threadInput.requestThreadId(accountPeerId: accountPeerId, peer: peer)
        var savedPeer: Api.InputPeer?
        if let subPeerId = threadInput.requestSubPeerId(accountPeerId: accountPeerId, peer: peer) {
            guard let inputSubPeer = transaction.getPeer(subPeerId).flatMap(apiInputPeer) else {
                return .single(nil)
            }
            savedPeer = inputSubPeer
        }
        let limit: Int32 = 100
        let request: Signal<Api.messages.Messages, MTRpcError>
        if validation.kind == .mention {
            // getUnreadMentions has no saved-peer parameter. Do not complete an unsupported
            // scope as empty, since that would hide notifications without validating them.
            guard savedPeer == nil else {
                return .single(nil)
            }
            request = network.request(Api.functions.messages.getUnreadMentions(flags: threadId == nil ? 0 : (1 << 0), peer: inputPeer, topMsgId: threadId.map { Int32(clamping: $0) }, offsetId: offsetId, addOffset: 0, limit: limit, maxId: offsetId, minId: 0))
        } else if validation.kind == .reaction {
            var flags: Int32 = 0
            if threadId != nil {
                flags |= 1 << 0
            }
            if savedPeer != nil {
                flags |= 1 << 1
            }
            request = network.request(Api.functions.messages.getUnreadReactions(flags: flags, peer: inputPeer, topMsgId: threadId.map { Int32(clamping: $0) }, savedPeerId: savedPeer, offsetId: offsetId, addOffset: 0, limit: limit, maxId: offsetId, minId: 0))
        } else {
            return .single(nil)
        }
        return (request
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.messages.Messages?, NoError> in
            return .single(nil)
        }
        |> mapToSignal { result -> Signal<Set<MessageId>?, NoError> in
            guard let result else {
                return .single(nil)
            }
            let messages: [Api.Message]
            let chats: [Api.Chat]
            let users: [Api.User]
            switch result {
            case let .messages(data):
                messages = data.messages
                chats = data.chats
                users = data.users
            case let .messagesSlice(data):
                messages = data.messages
                chats = data.chats
                users = data.users
            case let .channelMessages(data):
                messages = data.messages
                chats = data.chats
                users = data.users
            case .messagesNotModified:
                return .single(nil)
            }
            let pageMessageIds = messages.compactMap { $0.id() }
            let messageIds = accumulatedMessageIds.union(pageMessageIds)
            let nextOffset = pageMessageIds.map { $0.id }.min()
            return postbox.transaction { transaction -> Void in
                updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(chats: chats, users: users))
                let peerIsForum = transaction.getPeer(validation.peerId)?.isForumOrMonoForum ?? false
                let storeMessages = messages.compactMap { StoreMessage(apiMessage: $0, accountPeerId: accountPeerId, peerIsForum: peerIsForum) }
                let _ = transaction.addMessages(storeMessages, location: .Random)
            }
            |> mapToSignal { _ -> Signal<Set<MessageId>?, NoError> in
                if messages.isEmpty || messages.count < Int(limit) {
                    return .single(messageIds)
                }
                guard let nextOffset, nextOffset > 0, offsetId == 0 || nextOffset < offsetId else {
                    // A malformed/non-progressing page is not proof that the scope is empty.
                    return .single(nil)
                }
                return validatePatchgramLocalNotifications(postbox: postbox, network: network, accountPeerId: accountPeerId, validation: validation, offsetId: nextOffset, accumulatedMessageIds: messageIds)
            }
        })
    }
    |> switchToLatest
}

private final class ManagedPatchgramLocalNotificationsContext {
    private struct Scope: Hashable {
        let peerId: PeerId
        let threadId: Int64?
        let kind: MessageCounterKind
    }

    private let queue: Queue
    private let postbox: Postbox
    private let network: Network
    private let accountPeerId: PeerId
    private let preferencesDisposable = MetaDisposable()
    private let snapshotsDisposable = MetaDisposable()
    private let operationDisposable = MetaDisposable()
    private var includeCompleted = true
    private var pending: [Scope: PatchgramLocalNotificationValidation] = [:]
    private var attempted: [Scope: Int64] = [:]
    private var running = false
    private var disposed = false
    private var retryTimers: [Scope: SwiftSignalKit.Timer] = [:]
    private var retryDelays: [Scope: Double] = [:]
    private var retrySnapshots: [Scope: MetaDisposable] = [:]

    init(queue: Queue, postbox: Postbox, network: Network, accountPeerId: PeerId) {
        self.queue = queue
        self.postbox = postbox
        self.network = network
        self.accountPeerId = accountPeerId
    }

    func start() {
        self.preferencesDisposable.set((self.postbox.preferencesView(keys: [patchgramLocalNotificationsPreferencesKey])
        |> deliverOn(self.queue)).start(next: { [weak self] _ in
            guard let self else {
                return
            }
            let includeCompleted = self.includeCompleted
            let disposable = (self.postbox.transaction { transaction in
                return patchgramPendingLocalNotificationValidations(transaction: transaction, includeCompleted: includeCompleted)
            }
            |> deliverOn(self.queue)).start(next: { [weak self] validations in
                guard let self else {
                    return
                }
                self.includeCompleted = false
                for validation in validations {
                    let scope = Scope(peerId: validation.peerId, threadId: validation.threadId, kind: validation.kind)
                    if let attempted = self.attempted[scope], attempted >= validation.revision {
                        continue
                    }
                    if let pending = self.pending[scope], pending.revision >= validation.revision {
                        continue
                    }
                    self.pending[scope] = validation
                }
                self.beginNext()
            })
            self.snapshotsDisposable.set(disposable)
        }))
    }

    private func scheduleRetry(scope: Scope, validation: PatchgramLocalNotificationValidation) {
        guard !self.disposed, self.attempted[scope] == validation.revision else { return }
        self.retryTimers.removeValue(forKey: scope)?.invalidate()
        let delay = min((self.retryDelays[scope] ?? 15.0) * 2.0, 300.0)
        self.retryDelays[scope] = delay
        let timer = SwiftSignalKit.Timer(timeout: delay, repeat: false, completion: { [weak self] in
            guard let self, !self.disposed, self.attempted[scope] == validation.revision else { return }
            self.retryTimers.removeValue(forKey: scope)?.invalidate()
            self.attempted.removeValue(forKey: scope)
            let disposable = MetaDisposable()
            self.retrySnapshots[scope] = disposable
            disposable.set((self.postbox.transaction { transaction in
                return patchgramPendingLocalNotificationValidations(transaction: transaction, includeCompleted: true)
            }
            |> deliverOn(self.queue)).start(next: { [weak self] validations in
                guard let self, !self.disposed else { return }
                guard let latest = validations.first(where: { $0.peerId == scope.peerId && $0.threadId == scope.threadId && $0.kind == scope.kind }) else { return }
                if let attempted = self.attempted[scope], attempted >= latest.revision { return }
                if let pending = self.pending[scope], pending.revision >= latest.revision { return }
                self.pending[scope] = latest
                self.beginNext()
            }, completed: { [weak self] in
                self?.retrySnapshots.removeValue(forKey: scope)?.dispose()
            }))
        }, queue: self.queue)
        self.retryTimers[scope] = timer
        timer.start()
    }

    private func beginNext() {
        guard !self.disposed, !self.running, let (scope, validation) = self.pending.first else {
            return
        }
        self.pending.removeValue(forKey: scope)
        self.retryTimers.removeValue(forKey: scope)?.invalidate()
        self.attempted[scope] = validation.revision
        self.running = true
        let startedAt = Int32(self.network.context.globalTime())
        let signal = validatePatchgramLocalNotifications(postbox: self.postbox, network: self.network, accountPeerId: self.accountPeerId, validation: validation)
        |> mapToSignal { [postbox = self.postbox] messageIds -> Signal<Bool, NoError> in
            guard let messageIds else {
                return .single(false)
            }
            return postbox.transaction { transaction -> Bool in
                patchgramFinishLocalNotificationValidation(transaction: transaction, validation: validation, messageIds: messageIds, startedAt: startedAt)
                return true
            }
        }
        |> deliverOn(self.queue)
        self.operationDisposable.set(signal.start(next: { [weak self] success in
            guard let self, !self.disposed else { return }
            if success {
                self.retryTimers.removeValue(forKey: scope)?.invalidate()
                self.retryDelays.removeValue(forKey: scope)
                // A validated scope is no longer pending, so it only comes back with a new revision. A scope whose entry
                // the validation dropped (nothing unread on the server) starts its revisions over when it is read again,
                // and the old revision kept here would have skipped it.
                self.attempted.removeValue(forKey: scope)
            } else {
                self.scheduleRetry(scope: scope, validation: validation)
            }
        }, completed: { [weak self] in
            guard let self else {
                return
            }
            self.running = false
            self.beginNext()
        }))
    }

    func dispose() {
        self.disposed = true
        for timer in self.retryTimers.values { timer.invalidate() }
        self.retryTimers.removeAll()
        for disposable in self.retrySnapshots.values { disposable.dispose() }
        self.retrySnapshots.removeAll()
        self.preferencesDisposable.dispose()
        self.snapshotsDisposable.dispose()
        self.operationDisposable.dispose()
    }
}

func managedPatchgramLocalNotifications(postbox: Postbox, network: Network, accountPeerId: PeerId) -> Signal<Never, NoError> {
    return Signal { _ in
        let queue = Queue(name: "PatchgramLocalNotifications")
        let context = ManagedPatchgramLocalNotificationsContext(queue: queue, postbox: postbox, network: network, accountPeerId: accountPeerId)
        queue.async {
            context.start()
        }
        return ActionDisposable {
            queue.async {
                context.dispose()
            }
        }
    }
}
