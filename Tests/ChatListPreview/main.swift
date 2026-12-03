func spinUntil(timeout: TimeInterval = 3, _ predicate: () -> Bool) {
    let deadline = Date().addingTimeInterval(timeout)
    while !predicate() && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.001))
    }
}
var failures: [String] = []
func check(_ condition: Bool, _ name: String) { if condition { print("PASS: \(name)") } else { failures.append(name); print("FAIL: \(name)") } }
let peer = PeerId(value: 1)
func message(_ id: Int32, deleted: Bool = false, author: Int64 = 2, group: Int64? = nil, namespace: Int32 = 0) -> Message {
    Message(id: MessageId(peerId: peer, namespace: namespace, id: id), author: EnginePeer(id: PeerId(value: author)), attributes: deleted ? [PatchgramDeletedMessageAttribute()] : [], groupingKey: group)
}
func update(_ messages: [Message]) -> ChatListNodeViewUpdate {
    let item = EngineChatList.Item(messages: messages.map(EngineMessage.init), renderedPeer: .init(peerId: peer), index: 999)
    return ChatListNodeViewUpdate(list: EngineChatList(items: [item], groupItems: [], additionalItems: [], hasEarlier: true, hasLater: false, isLoading: false), type: .Initial, scrollPosition: .anchor)
}
func preview(_ history: [Message], top: [Message], _ assertResult: ([Int32], ChatListNodeViewUpdate) -> Void) {
    let account = Account(postbox: Postbox(history))
    var received: ChatListNodeViewUpdate?
    let disposable = chatListNodeViewUpdateHidingUnavailableMessages(account: account, update: update(top)).start(next: { received = $0 })
    spinUntil { received != nil }
    if let received { assertResult(displayedMessages(received.list.items[0]).map { $0.id.id }, received) } else { check(false, "producer emitted an update") }
    disposable.dispose()
}
PatchgramRuntime.saveDeletedMessages = true
preview([message(1), message(2, deleted: true)], top: [message(2, deleted: true)]) { ids, _ in check(ids == [2], "effective save-deleted true preserves the retained top preview") }
PatchgramRuntime.saveDeletedMessages = false
PatchgramRuntime.saved.set(true)
preview([message(1), message(2, deleted: true)], top: [message(2, deleted: true)]) { ids, _ in check(ids == [1], "stale true promise cannot override fresh effective false") }
PatchgramRuntime.saveDeletedMessages = true
PatchgramRuntime.saved.set(false)
preview([message(1), message(2, deleted: true)], top: [message(2, deleted: true)]) { ids, _ in check(ids == [2], "startup false promise cannot hide a currently allowed saved message") }
PatchgramRuntime.saveDeletedMessages = false
preview([message(1), message(2, deleted: true)], top: [message(2, deleted: true)]) { ids, result in
    check(ids == [1], "hidden latest deletion falls back to live preview and date")
    check(result.list.items[0].index == 999 && result.scrollPosition == .anchor && result.type == .Initial, "fallback preserves sort index and initial navigation")
}
preview([message(1, deleted: true), message(2, deleted: true)], top: [message(2, deleted: true)]) { ids, _ in check(ids.isEmpty, "entirely hidden history stays empty") }
preview([message(1), message(2)], top: [message(2)]) { ids, _ in check(ids == [2], "new live top message replaces fallback") }
preview([message(1, group: 7), message(2, deleted: true, group: 7)], top: [message(1, group: 7), message(2, deleted: true, group: 7)]) { ids, _ in check(ids == [1], "partially hidden album retains its visible member") }
preview([message(1, group: 7), message(2, group: 7), message(3, deleted: true)], top: [message(3, deleted: true)]) { ids, _ in check(ids == [1, 2], "fallback preserves previous visible album") }
preview([message(1)] + (2...125).map { message(Int32($0), deleted: true) }, top: [message(125, deleted: true)]) { ids, _ in check(ids == [1], "live preview beyond 100 hidden messages is found") }
preview([message(1, namespace: 1), message(2, deleted: true, namespace: 1)], top: [message(2, deleted: true, namespace: 1)]) { ids, _ in check(ids == [1], "fallback scans the message namespace") }
let untouchedAccount = Account(postbox: Postbox([message(1), message(2)]))
let untouchedDisposable = chatListNodeViewUpdateHidingUnavailableMessages(account: untouchedAccount, update: update([message(2)])).start()
check(untouchedAccount.postbox.transactions == 0, "visible top preview does not scan history")
untouchedDisposable.dispose()
let partialAccount = Account(postbox: Postbox([message(1, group: 7), message(2, deleted: true, group: 7)]))
let partialDisposable = chatListNodeViewUpdateHidingUnavailableMessages(account: partialAccount, update: update([message(1, group: 7), message(2, deleted: true, group: 7)])).start()
check(partialAccount.postbox.transactions == 0, "partially visible album does not scan history")
partialDisposable.dispose()
preview((1...34).map { message(Int32($0)) } + [message(35, deleted: true)], top: [message(35, deleted: true)]) { ids, _ in check(ids == [34], "history pages cannot overwrite the newest visible fallback") }
let toggleAccount = Account(postbox: Postbox([message(1), message(2, deleted: true)]))
var toggles: [([Int32], ViewUpdateType, ChatListNodeViewScrollPosition?)] = []
let toggleDisposable = chatListNodeViewUpdateHidingUnavailableMessages(account: toggleAccount, update: update([message(2, deleted: true)])).start(next: { value in toggles.append((displayedMessages(value.list.items[0]).map { $0.id.id }, value.type, value.scrollPosition)) })
spinUntil { toggles.count == 1 }
PatchgramRuntime.saveDeletedMessages = true
spinUntil { toggles.count == 2 }
PatchgramRuntime.saveDeletedMessages = false
spinUntil { toggles.count == 3 }
check(toggles.map { $0.0 } == [[1], [2], [1]], "setting toggle restores and hides saved messages without a new list update")
check(toggles.count == 3 && toggles.dropFirst().allSatisfy { $0.1 == .Generic && $0.2 == nil }, "setting updates do not repeat initial scrolling")
toggleDisposable.dispose()
PatchgramRuntime.hideBlockedMessages = true
PatchgramRuntime.blockedIds = [9]
preview([message(1), message(2, deleted: true), message(3, author: 9)], top: [message(3, author: 9)]) { ids, _ in check(ids == [1], "blocked fallback also skips hidden saved deletions") }
PatchgramRuntime.hideBlockedMessages = false
let storage = Transaction((1...35).map { message(Int32($0)) })
var visited: [Int32] = []
storage.scanTopMessages(peerId: peer, namespace: 0, limit: 100) { value in visited.append(value.id.id); return false }
check(visited == [35], "scan stops across page boundaries when consumer returns false")
visited = []
storage.scanTopMessages(peerId: peer, namespace: 0, limit: 3) { value in visited.append(value.id.id); return true }
check(visited == [35, 34, 33], "scan respects a limit smaller than one page")
visited = []
storage.scanTopMessages(peerId: peer, namespace: 0, limit: 0) { value in visited.append(value.id.id); return true }
check(visited.isEmpty, "zero scan limit does not invoke the consumer")
let longHistory = [message(1)] + (2...350).map { message(Int32($0), deleted: true) }
let pagedAccount = Account(postbox: Postbox(longHistory))
pagedAccount.postbox.deferred = true
var pagedIds: [Int32] = []
let pagedDisposable = chatListNodeViewUpdateHidingUnavailableMessages(account: pagedAccount, update: update([message(350, deleted: true)])).start(next: { pagedIds = displayedMessages($0.list.items[0]).map { $0.id.id } })
spinUntil { pagedAccount.postbox.drainOne(); return !pagedIds.isEmpty }
check(pagedIds == [1] && pagedAccount.postbox.readsPerTransaction.allSatisfy { $0 <= 100 }, "long fallback uses bounded transactions without losing older live message")
check(pagedAccount.postbox.transactions >= 4, "long fallback yields between history pages")
pagedDisposable.dispose()
let cancelledAccount = Account(postbox: Postbox(longHistory))
cancelledAccount.postbox.deferred = true
var cancelledIds: [[Int32]] = []
var cancelledMetadata: [(ViewUpdateType, ChatListNodeViewScrollPosition?)] = []
let cancelledDisposable = chatListNodeViewUpdateHidingUnavailableMessages(account: cancelledAccount, update: update([message(350, deleted: true)])).start(next: { cancelledIds.append(displayedMessages($0.list.items[0]).map { $0.id.id }); cancelledMetadata.append(($0.type, $0.scrollPosition)) })
spinUntil { !cancelledAccount.postbox.pending.isEmpty }
cancelledAccount.postbox.drainOne()
let readBeforeToggle = cancelledAccount.postbox.storage.messageHistoryTable.fetched
PatchgramRuntime.saveDeletedMessages = true
RunLoop.current.run(until: Date().addingTimeInterval(0.01))
cancelledAccount.postbox.drain()
check(cancelledIds == [[350]] && cancelledAccount.postbox.storage.messageHistoryTable.fetched == readBeforeToggle, "setting toggle cancels queued old preview scans")
check(cancelledMetadata.count == 1 && cancelledMetadata[0].0 == .Initial && cancelledMetadata[0].1 == .anchor, "first actual result retains initial navigation after cancelled search")
cancelledDisposable.dispose()
PatchgramRuntime.saveDeletedMessages = false
let replacedAccount = Account(postbox: Postbox(longHistory))
replacedAccount.postbox.deferred = true
let updates = ValuePipe<ChatListNodeViewUpdate>()
var replacedIds: [[Int32]] = []
let replacedDisposable = (updates.signal() |> mapToSignal { chatListNodeViewUpdateHidingUnavailableMessages(account: replacedAccount, update: $0) }).start(next: { replacedIds.append(displayedMessages($0.list.items[0]).map { $0.id.id }) })
updates.putNext(update([message(350, deleted: true)]))
spinUntil { !replacedAccount.postbox.pending.isEmpty }
updates.putNext(update([message(351)]))
replacedAccount.postbox.drain()
check(replacedIds == [[351]] && replacedAccount.postbox.storage.messageHistoryTable.fetched == 0, "new list update cancels an already queued fallback before it reads")
replacedDisposable.dispose()
preview([message(2), message(3, namespace: 1), message(4, deleted: true)], top: [message(4, deleted: true)]) { ids, _ in check(ids == [3], "newer visible Local message wins over older Cloud fallback") }
preview([message(3, namespace: 1), message(4, deleted: true)], top: [message(4, deleted: true)]) { ids, _ in check(ids == [3], "Local-only visible history prevents empty Cloud preview") }
preview([message(3, namespace: 2), message(4, deleted: true, namespace: 1)], top: [message(4, deleted: true, namespace: 1)]) { ids, _ in check(ids == [3], "SecretIncoming history is included among regular message namespaces") }
let stressAccount = Account(postbox: Postbox([]))
stressAccount.postbox.deferred = true
stressAccount.postbox.storage.messageHistoryTable.virtualDescendingCount = 50000
var stressResult: [Int32] = []
let stressDisposable = chatListNodeViewUpdateHidingUnavailableMessages(account: stressAccount, update: update([message(50000, deleted: true)])).start(next: { stressResult = displayedMessages($0.list.items[0]).map { $0.id.id } })
spinUntil(timeout: 10) { stressAccount.postbox.drainOne(); return !stressResult.isEmpty }
check(stressResult == [1] && stressAccount.postbox.transactions >= 500 && stressAccount.postbox.readsPerTransaction.allSatisfy { $0 <= 100 }, "fifty-thousand-message search completes without recursive Signal stack growth")
stressDisposable.dispose()
let cancelStress = Account(postbox: Postbox([]))
cancelStress.postbox.deferred = true
cancelStress.postbox.storage.messageHistoryTable.virtualDescendingCount = 100000
var cancelStressEmitted = false
let cancelStressDisposable = chatListNodeViewUpdateHidingUnavailableMessages(account: cancelStress, update: update([message(100000, deleted: true)])).start(next: { _ in cancelStressEmitted = true })
spinUntil(timeout: 10) { cancelStress.postbox.drainOne(); return cancelStress.postbox.transactions >= 500 }
let cancelStressReads = cancelStress.postbox.storage.messageHistoryTable.fetched
cancelStressDisposable.dispose()
RunLoop.current.run(until: Date().addingTimeInterval(0.01))
cancelStress.postbox.drain()
check(!cancelStressEmitted && cancelStressReads >= 50000 && cancelStress.postbox.storage.messageHistoryTable.fetched == cancelStressReads, "cancelling after five hundred pages does not recursively dispose history or perform new reads")
if !failures.isEmpty { print("\(failures.count) regression failures"); exit(1) }
print("All chat-list preview regressions passed")
