import Foundation

/// Tracks a peer request on the UI queue until selection and server confirmation finish.
final class WebAppPeerRequest {
    struct Event: Equatable {
        let name: String
        let data: String
    }

    private enum Phase {
        case loading
        case selecting
        case sending
        case finished
    }

    let requestId: String
    private var phase: Phase = .loading
    private var observedSelection = false
    private(set) var selectionLimit: Int32 = 0

    var isSelecting: Bool {
        return self.phase == .selecting
    }

    init(requestId: String) {
        self.requestId = requestId
    }

    func beginSelection(maxQuantity: Int32) -> Bool {
        guard self.phase == .loading, maxQuantity > 0 else {
            return false
        }
        self.selectionLimit = maxQuantity
        self.phase = .selecting
        return true
    }

    func beginSending(peerCount: Int) -> Bool {
        guard self.phase == .selecting, peerCount > 0, peerCount <= Int(self.selectionLimit) else {
            return false
        }
        self.phase = .sending
        return true
    }

    func selectionPresenceChanged(isPresent: Bool) -> Event? {
        guard self.phase == .selecting else {
            return nil
        }
        if isPresent {
            self.observedSelection = true
        } else if self.observedSelection {
            return self.finish(succeeded: false)
        }
        return nil
    }

    func finish(succeeded: Bool) -> Event? {
        guard self.phase != .finished, !succeeded || self.phase == .sending else {
            return nil
        }
        guard let data = try? JSONSerialization.data(withJSONObject: ["req_id": self.requestId]),
              let string = String(data: data, encoding: .utf8) else {
            return nil
        }
        self.phase = .finished
        return Event(name: succeeded ? "requested_chat_sent" : "requested_chat_failed", data: string)
    }
}
