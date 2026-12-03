import Foundation

func makeDraft() -> StoredPeerChatInterfaceState {
    let internalState = InternalChatInterfaceState(synchronizeableInputState: SynchronizeableChatInputState(text: "draft", timestamp: 12), historyScrollMessageIndex: 42, mediaDraftState: MediaDraftState(timestamp: 11), opaqueData: Data([1, 2]))
    return StoredPeerChatInterfaceState(overrideChatTimestamp: 12, historyScrollMessageIndex: 42, associatedMessageIds: [], data: try! JSONEncoder().encode(internalState))
}
func decode(_ draft: StoredPeerChatInterfaceState) -> InternalChatInterfaceState { try! JSONDecoder().decode(InternalChatInterfaceState.self, from: draft.data!) }
for privilege in ["member", "creator", "manager", "owner", "open", "nonforum"] {
    let t = Transaction()
    t.threads[5] = MessageHistoryThreadData(isClosed: privilege != "open", isOwnedByMe: privilege == "owner")
    if privilege == "creator" { t.peer.flags.insert(.isCreator) }
    if privilege == "manager" { t.peer.canManageTopics = true }
    if privilege == "nonforum" { t.peer.flags = [] }
    t.drafts[5] = makeDraft()
    _internal_clearClosedForumTopicDraft(transaction: t, peerId: 1, threadId: 5)
    let state = decode(t.drafts[5]!)
    if privilege == "member" {
        assert(state.synchronizeableInputState == nil && state.mediaDraftState == nil && state.opaqueData == nil)
        assert(state.historyScrollMessageIndex == 42 && t.drafts[5]!.overrideChatTimestamp == nil)
        assert(t.syncOperations.count == 1)
        // Stale local/cloud updates after closure must not recreate the draft.
        _internal_updateChatInputState(transaction: t, peerId: 1, threadId: 5, inputState: SynchronizeableChatInputState(text: "late save", timestamp: 13))
        assert(decode(t.drafts[5]!).synchronizeableInputState == nil)
        _internal_clearClosedForumTopicDraft(transaction: t, peerId: 1, threadId: 5)
        assert(t.syncOperations.count == 1)
        t.threads[5]!.isClosed = false
        assert(decode(t.drafts[5]!).synchronizeableInputState == nil)
    } else {
        assert(state.synchronizeableInputState?.text == "draft" && state.mediaDraftState != nil && state.opaqueData != nil)
        assert(t.syncOperations.isEmpty)
    }
    assert(!_internal_shouldClearClosedForumTopicDraft(transaction: t, peerId: 1, threadId: nil))
}
for unreadCount: Int32 in [0, 4] {
    for hasTopMessage in [false, true] {
        let t = Transaction()
        let tracker = AccountViewTracker()
        t.threads[5] = MessageHistoryThreadData(incomingUnreadCount: unreadCount, isMarkedUnread: true)
        if !hasTopMessage { t.topMessage = nil }
        _internal_markForumThreadAsReadInteractively(transaction: t, network: Network(), viewTracker: tracker, peerId: 1, threadId: 5)
        assert(tracker.marked.count == 1 && tracker.marked[0] == 5, "clear mentions even without unread messages or a loaded top message")
        if hasTopMessage { assert(t.threads[5]!.incomingUnreadCount == 0 && !t.threads[5]!.isMarkedUnread) }
    }
}
print("PASS: closed-topic drafts, permission exceptions, late saves, scroll preservation, and mention-only topic reads")
// No message bodies are cached: only server summaries for two topics are present.
let summaries = Transaction()
summaries.filterCountsUsingCachedMessages = true // offline/privacy filter would replace counts with zero cached bodies
summaries.threads[5] = MessageHistoryThreadData()
summaries.threads[6] = MessageHistoryThreadData()
summaries.summaries[0] = TagSummary(count: 5, range: .init(maxId: 200))
summaries.summaries[5] = TagSummary(count: 0, range: .init(maxId: 100)) // topic read applied
summaries.summaries[6] = TagSummary(count: 3, range: .init(maxId: 200))
_internal_reconcileForumMentionReadState(transaction: summaries, peerId: 1, threadId: 5, previousPeerCount: 5, previousTopicCount: 2, maxId: 200)
assert(summaries.summaries[0]!.count == 3 && summaries.summaries[6]!.count == 3)
summaries.summaries[0] = TagSummary(count: 0, range: .init(maxId: 200)) // whole forum read applied
_internal_reconcileForumMentionReadState(transaction: summaries, peerId: 1, threadId: nil, previousPeerCount: 3, previousTopicCount: 3, maxId: 200)
assert(summaries.summaries.values.allSatisfy { $0.count == 0 })
assert(summaries.summaries[6]!.range.maxId == 200)
let operations = Transaction()
for scope: Int64? in [nil, 5, 6] { addSynchronizeMarkAllUnseenPersonalMessagesOperation(transaction: operations, peerId: 1, maxId: 100, threadId: scope) }
addSynchronizeMarkAllUnseenPersonalMessagesOperation(transaction: operations, peerId: 1, maxId: 200, threadId: 5)
addSynchronizeMarkAllUnseenPersonalMessagesOperation(transaction: operations, peerId: 1, maxId: 150, threadId: 5)
assert(operations.operations.count == 3, "coalescing one topic must retain other topics and global reads")
for entry in operations.operations {
    let operation = entry.contents as! SynchronizeMarkAllUnseenPersonalMessagesOperation
    assert(operation.maxId == (operation.threadId == 5 ? 200 : 100))
    let encoder = PostboxEncoder()
    operation.encode(encoder)
    let decoded = SynchronizeMarkAllUnseenPersonalMessagesOperation(decoder: PostboxDecoder(encoder.values))
    assert(decoded.threadId == operation.threadId && decoded.maxId == operation.maxId)
}
let legacy = SynchronizeMarkAllUnseenPersonalMessagesOperation(decoder: PostboxDecoder(["maxId": 50]))
assert(legacy.threadId == nil && legacy.maxId == 50)
print("PASS: unloaded topic summary reconciliation, isolated sync operations, and legacy operation decoding")

let topicRequest = mentionRequest(SynchronizeMarkAllUnseenPersonalMessagesOperation(maxId: 100, threadId: 5))
let parentRequest = mentionRequest(SynchronizeMarkAllUnseenPersonalMessagesOperation(maxId: 100))
assert(topicRequest.threadId == 5 && topicRequest.flags == 1)
assert(parentRequest.threadId == nil && parentRequest.flags == 0)
print("PASS: actual server query scopes a topic read and retains whole-forum reads")

let pendingReads = [PendingMessageActionsEntry(id: MessageId(id: 1)), PendingMessageActionsEntry(id: MessageId(peerId: 2, id: 2)), PendingMessageActionsEntry(id: MessageId(namespace: 1, id: 3))]
let counts = pendingMessageActionCountsByThread(entries: pendingReads, peerId: 1, namespace: 0, threadIdForMessage: { $0.id == 1 ? 5 : 6 })
assert(counts[5] == 1 && counts[6] == nil, "pending read in A must not hide B's unread mention")
print("PASS: pending mention reads stay within their peer, namespace and topic")

assert(revealGeneral(1, state: RevealState(), entry: RevealEntry(hasUnseenMentions: true)))
assert(!revealGeneral(1, state: RevealState(), entry: RevealEntry(hasUnseenMentions: false)))
assert(!revealGeneral(5, state: RevealState(), entry: RevealEntry(hasUnseenMentions: true)))
assert(offersMarkAsRead(isUnread: false, unseenMentionCount: 1))
assert(!offersMarkAsRead(isUnread: false, unseenMentionCount: 0))
assert(offersMarkAsRead(isUnread: true, unseenMentionCount: nil))
print("PASS: hidden General reveals mentions and mention-only chats offer Mark as Read")

let mono = Transaction()
mono.peer.flags = []
mono.peer.monoforum = true
mono.threads[5] = MessageHistoryThreadData(incomingUnreadCount: 1)
let monoTracker = AccountViewTracker()
_internal_markForumThreadAsReadInteractively(transaction: mono, network: Network(), viewTracker: monoTracker, peerId: 1, threadId: 5)
assert(monoTracker.marked.isEmpty, "a monoforum history must not enqueue an unscoped mention read")
print("PASS: monoforum histories retain their existing mention behavior")
