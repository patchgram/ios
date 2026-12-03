var diagnosticNow: TimeInterval = 0
var events: [String] = []
let diagnostics = PatchgramChatListDiagnostics(now: { diagnosticNow }, emit: { events.append($0) })
func recordDiagnostic(_ peer: Int64 = 987654321987, stage: PatchgramChatListDiagnostics.Stage = .row, output: Int = 0, effective: Bool = true, pending: Bool = false, source: Int = 1, snapshot: Bool? = nil, signaled: Bool? = nil) {
    diagnostics.record(stage: stage, accountPeerId: 456789123456, peerId: peer, threadId: 123456789123, sourceCount: source, deletedCount: 1, blockedCount: 0, effectiveSaveDeleted: effective, premiumActive: effective, hideBlocked: false, pendingClearHistory: pending, outputCount: output, producerSnapshot: snapshot, signaledSnapshot: signaled)
}
recordDiagnostic(stage: .producer, output: 1, snapshot: true, signaled: true)
check(events.isEmpty, "diagnostics do not log ordinary nonempty rows")
recordDiagnostic(effective: false)
check(events.count == 1 && events[0].contains("stage=row") && events[0].contains("effectiveSaveDeleted=false") && events[0].contains("producerSnapshot=true") && events[0].contains("signaledSnapshot=true"), "empty-row diagnostics retain producer snapshot and fresh effective gate")
check(events.allSatisfy { !$0.contains("987654321987") && !$0.contains("456789123456") && !$0.contains("123456789123") && !$0.contains("message text") }, "diagnostics never emit raw peer account thread identifiers or message content")
recordDiagnostic(effective: false)
check(events.count == 1, "identical empty-state rerenders are deduplicated")
recordDiagnostic(effective: false, pending: true)
check(events.count == 2 && events.last!.contains("pendingClearHistory=true"), "pending-clear transition remains distinguishable")
recordDiagnostic(output: 1)
recordDiagnostic(effective: false)
check(events.count == 3, "recovery permits logging a later empty transition")
for id in 1...50 { recordDiagnostic(Int64(id), stage: .engine, source: 0) }
check(events.count == 20, "diagnostic hard limit is twenty events per minute")
diagnosticNow = 60
recordDiagnostic(999, stage: .engine, source: 0)
check(events.count == 21 && events.last!.contains("sourceCount=0"), "empty engine input can be identified after the next rate window")
for minute in 2...20 {
    diagnosticNow = TimeInterval(minute * 60)
    for peer in 1...30 { recordDiagnostic(Int64(minute * 1000 + peer)) }
}
check(events.count == 200, "diagnostic session limit is two hundred events")
var evictionEvents: [String] = []
let eviction = PatchgramChatListDiagnostics(now: { diagnosticNow }, emit: { evictionEvents.append($0) })
func evictionRecord(_ peer: Int64, output: Int) {
    eviction.record(stage: .row, accountPeerId: 7, peerId: peer, sourceCount: 0, deletedCount: 0, blockedCount: 0, effectiveSaveDeleted: true, premiumActive: true, hideBlocked: false, pendingClearHistory: false, outputCount: output)
}
evictionRecord(1, output: 0)
for peer in 2...258 { evictionRecord(Int64(peer), output: 1) }
evictionRecord(1, output: 0)
check(evictionEvents.count == 2, "bounded cache evicts the oldest of more than 256 peer keys")
var reentrantCount = 0
var reentrant: PatchgramChatListDiagnostics!
reentrant = PatchgramChatListDiagnostics(now: { 0 }, emit: { _ in
    reentrantCount += 1
    reentrant.record(stage: .row, accountPeerId: 1, peerId: 1, sourceCount: 0, deletedCount: 0, blockedCount: 0, effectiveSaveDeleted: true, premiumActive: true, hideBlocked: false, pendingClearHistory: false, outputCount: 0)
})
reentrant.record(stage: .row, accountPeerId: 1, peerId: 1, sourceCount: 0, deletedCount: 0, blockedCount: 0, effectiveSaveDeleted: true, premiumActive: true, hideBlocked: false, pendingClearHistory: false, outputCount: 0)
check(reentrantCount == 1, "diagnostic emitter is invoked outside its lock")

let concurrentLock = NSLock()
var concurrentEvents: [String] = []
let concurrentDiagnostics = PatchgramChatListDiagnostics(now: { 0 }, emit: { value in concurrentLock.lock(); concurrentEvents.append(value); concurrentLock.unlock() })
DispatchQueue.concurrentPerform(iterations: 256) { index in
    concurrentDiagnostics.record(stage: .row, accountPeerId: 1, peerId: Int64(index), sourceCount: 0, deletedCount: 0, blockedCount: 0, effectiveSaveDeleted: true, premiumActive: true, hideBlocked: false, pendingClearHistory: false, outputCount: 0)
}
check(concurrentEvents.count == 20, "concurrent empty rows cannot exceed the diagnostic rate limit")
var identityEvents: [String] = []
let identityDiagnostics = PatchgramChatListDiagnostics(now: { 0 }, emit: { identityEvents.append($0) })
for identity in [(Int64(1), Int64(1)), (Int64(2), Int64(1)), (Int64(1), Int64(2))] {
    identityDiagnostics.record(stage: .row, accountPeerId: identity.0, peerId: 777, threadId: identity.1, sourceCount: 0, deletedCount: 0, blockedCount: 0, effectiveSaveDeleted: true, premiumActive: true, hideBlocked: false, pendingClearHistory: false, outputCount: 0)
}
let identityKeys = identityEvents.compactMap { $0.split(separator: " ").first(where: { $0.hasPrefix("key=") }).map(String.init) }
check(Set(identityKeys).count == 3, "diagnostic fingerprints distinguish accounts and threads")

let effectiveReadsBeforeNormalDiagnostic = PatchgramRuntime.effectiveReads
let premiumReadsBeforeNormalDiagnostic = PatchgramRuntime.premiumReads
patchgramRecordChatListPreview(stage: .producer, accountPeerId: PeerId(value: 555), item: update([message(1)]).list.items[0], outputCount: 1, producerSnapshot: true, signaledSnapshot: true)
check(PatchgramRuntime.effectiveReads == effectiveReadsBeforeNormalDiagnostic && PatchgramRuntime.premiumReads == premiumReadsBeforeNormalDiagnostic, "normal-row diagnostics do not read runtime premium or effective flags")
