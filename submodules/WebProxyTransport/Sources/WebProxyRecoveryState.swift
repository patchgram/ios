import Foundation

/// UI lifecycle inputs are main-queue confined. Brief sheet/background transitions leave live
/// streams alone; long suspensions and changed network paths ask the demand-owned carrier to heal.
public struct WebProxyRecoveryState {
    private var backgroundedAt: TimeInterval?
    private var networkSignature: String?
    private var pendingNetworkChange = false
    private var inForeground: Bool

    public init(inForeground: Bool) {
        self.inForeground = inForeground
    }

    public mutating func updateForeground(_ value: Bool, now: TimeInterval) -> Bool {
        if !value {
            if self.inForeground { self.backgroundedAt = now }
            self.inForeground = false
            return false
        }
        self.inForeground = true
        let shouldRecover = self.pendingNetworkChange || self.backgroundedAt.map { now - $0 >= 2.5 } == true
        self.backgroundedAt = nil
        self.pendingNetworkChange = false
        return shouldRecover
    }

    public mutating func updateNetwork(_ signature: String) -> Bool {
        defer { self.networkSignature = signature }
        guard let previous = self.networkSignature, previous != signature else { return false }
        if self.inForeground { return true }
        self.pendingNetworkChange = true
        return false
    }
}
