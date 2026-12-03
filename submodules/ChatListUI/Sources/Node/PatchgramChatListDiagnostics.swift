import Foundation
import TelegramCore

// Diagnostics only: this cache never decides which messages a row displays.
final class PatchgramChatListDiagnostics {
    enum Stage: String { case engine, producer, row }
    static let shared = PatchgramChatListDiagnostics()
    private struct State: Equatable {
        let sourceCount: Int
        let deletedCount: Int
        let blockedCount: Int
        let effectiveSaveDeleted: Bool
        let premiumActive: Bool
        let hideBlocked: Bool
        let pendingClearHistory: Bool
        let producerSnapshot: Bool?
        let signaledSnapshot: Bool?
    }
    private struct Entry {
        var states: [Stage: State] = [:]
        var producerSnapshot: Bool?
        var signaledSnapshot: Bool?
    }
    private let lock = NSLock()
    private let salt = UUID().uuidString
    private var entries: [String: Entry] = [:]
    private var order: [String] = []
    private var windowStart: TimeInterval?
    private var windowCount = 0
    private var sessionCount = 0
    private let now: () -> TimeInterval
    private let emit: (String) -> Void

    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, emit: @escaping (String) -> Void = { Logger.shared.log("PatchgramChatList", $0) }) {
        self.now = now
        self.emit = emit
    }

    func record(stage: Stage, accountPeerId: Int64, peerId: Int64, threadId: Int64? = nil, sourceCount: Int, deletedCount: Int, blockedCount: Int, effectiveSaveDeleted: Bool, premiumActive: Bool, hideBlocked: Bool, pendingClearHistory: Bool, outputCount: Int, producerSnapshot: Bool? = nil, signaledSnapshot: Bool? = nil) {
        self.lock.lock()
        guard self.sessionCount < 200 else {
            self.lock.unlock()
            return
        }
        var hasher = Hasher()
        hasher.combine(self.salt)
        hasher.combine(accountPeerId)
        hasher.combine(peerId)
        hasher.combine(threadId)
        let fingerprint = String(UInt(bitPattern: hasher.finalize()), radix: 16)

        if self.entries[fingerprint] == nil {
            if self.order.count == 256 {
                self.entries.removeValue(forKey: self.order.removeFirst())
            }
            self.order.append(fingerprint)
        }
        var entry = self.entries[fingerprint] ?? Entry()
        if stage == .producer {
            if let producerSnapshot = producerSnapshot {
                entry.producerSnapshot = producerSnapshot
            }
            if let signaledSnapshot = signaledSnapshot {
                entry.signaledSnapshot = signaledSnapshot
            }
        }
        guard outputCount == 0 else {
            // Track recovery silently so the next empty transition can be reported again.
            entry.states.removeValue(forKey: stage)
            self.entries[fingerprint] = entry
            self.lock.unlock()
            return
        }
        let state = State(sourceCount: sourceCount, deletedCount: deletedCount, blockedCount: blockedCount, effectiveSaveDeleted: effectiveSaveDeleted, premiumActive: premiumActive, hideBlocked: hideBlocked, pendingClearHistory: pendingClearHistory, producerSnapshot: producerSnapshot ?? entry.producerSnapshot, signaledSnapshot: signaledSnapshot ?? entry.signaledSnapshot)
        let timestamp = self.now()
        if self.windowStart == nil || timestamp - self.windowStart! >= 60.0 {
            self.windowStart = timestamp
            self.windowCount = 0
        }
        let shouldLog = entry.states[stage] != state && self.windowCount < 20 && self.sessionCount < 200
        if shouldLog {
            entry.states[stage] = state
            self.windowCount += 1
            self.sessionCount += 1
        }
        self.entries[fingerprint] = entry
        self.lock.unlock()

        if shouldLog {
            let producer = state.producerSnapshot.map { String($0) } ?? "unknown"
            let signaled = state.signaledSnapshot.map { String($0) } ?? "unknown"
            self.emit("stage=\(stage.rawValue) key=\(fingerprint) sourceCount=\(sourceCount) deletedCount=\(deletedCount) blockedCount=\(blockedCount) effectiveSaveDeleted=\(effectiveSaveDeleted) premiumActive=\(premiumActive) hideBlocked=\(hideBlocked) pendingClearHistory=\(pendingClearHistory) outputCount=0 producerSnapshot=\(producer) signaledSnapshot=\(signaled)")
        }
    }
}

func patchgramRecordChatListPreview(stage: PatchgramChatListDiagnostics.Stage, accountPeerId: EnginePeer.Id, item: EngineChatList.Item, outputCount: Int, threadId: Int64? = nil, pendingClearHistory: Bool = false, producerSnapshot: Bool? = nil, signaledSnapshot: Bool? = nil) {
    if outputCount > 0 {
        // Only update recovery/snapshot metadata. These unused flags must not acquire Premium
        // locks or re-evaluate its integrity check for every normal row and pipeline stage.
        PatchgramChatListDiagnostics.shared.record(stage: stage, accountPeerId: accountPeerId.toInt64(), peerId: item.renderedPeer.peerId.toInt64(), threadId: threadId, sourceCount: item.messages.count, deletedCount: 0, blockedCount: 0, effectiveSaveDeleted: false, premiumActive: false, hideBlocked: false, pendingClearHistory: false, outputCount: outputCount, producerSnapshot: producerSnapshot, signaledSnapshot: signaledSnapshot)
        return
    }
    // Message contents and identifiers never enter the emitted payload.
    let deletedCount = item.messages.filter { message in
        message.attributes.contains(where: { $0 is PatchgramDeletedMessageAttribute })
    }.count
    let blockedCount = item.messages.filter { message in
        message.author.map { PatchgramRuntime.patchgramIsPeerBlocked($0.id.toInt64()) } ?? false
    }.count
    PatchgramChatListDiagnostics.shared.record(stage: stage, accountPeerId: accountPeerId.toInt64(), peerId: item.renderedPeer.peerId.toInt64(), threadId: threadId, sourceCount: item.messages.count, deletedCount: deletedCount, blockedCount: blockedCount, effectiveSaveDeleted: PatchgramRuntime.saveDeletedMessages, premiumActive: PatchgramRuntime.premiumActive, hideBlocked: PatchgramRuntime.hideBlockedMessages, pendingClearHistory: pendingClearHistory, outputCount: outputCount, producerSnapshot: producerSnapshot, signaledSnapshot: signaledSnapshot)
}
