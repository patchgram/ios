import Foundation
import Postbox

/// Match the closed-topic exception used by the chat input panel, including topic owners.
func _internal_shouldClearClosedForumTopicDraft(transaction: Transaction, peerId: PeerId, threadId: Int64?) -> Bool {
    guard let threadId,
          let channel = transaction.getPeer(peerId) as? TelegramChannel,
          channel.flags.contains(.isForum),
          let data = transaction.getMessageHistoryThreadInfo(peerId: peerId, threadId: threadId)?.data.get(MessageHistoryThreadData.self),
          data.isClosed else {
        return false
    }
    return !channel.flags.contains(.isCreator) && !channel.hasPermission(.manageTopics) && !data.isOwnedByMe
}

/// Clear the persisted text/media draft when the topic becomes read-only for this account.
func _internal_clearClosedForumTopicDraft(transaction: Transaction, peerId: PeerId, threadId: Int64) {
    guard _internal_shouldClearClosedForumTopicDraft(transaction: transaction, peerId: peerId, threadId: threadId),
          let stored = transaction.getPeerChatThreadInterfaceState(peerId, threadId: threadId),
          let data = stored.data,
          let state = try? AdaptedPostboxDecoder().decode(InternalChatInterfaceState.self, from: data),
          state.synchronizeableInputState != nil || state.mediaDraftState != nil else {
        return
    }
    addSynchronizeChatInputStateOperation(transaction: transaction, peerId: peerId, threadId: threadId)
    _internal_updateChatInputState(transaction: transaction, peerId: peerId, threadId: threadId, inputState: nil)
}
