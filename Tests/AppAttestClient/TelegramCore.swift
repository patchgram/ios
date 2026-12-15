import Foundation
/// Test boundary. The actual runtime cryptographic evidence store is tested separately.
public enum PatchgramRuntime {
    public static var testRootPublicKey = Data()
    public static var currentPremiumLeaseDeadline: Double?
    public static var appliedRequestIds: [String] = []
    public static var revocationCount = 0
    public static func revalidatePremiumLease() {
        if let deadline = currentPremiumLeaseDeadline, deadline <= PatchgramPremiumLeaseClock.now { currentPremiumLeaseDeadline = nil }
    }
    public static func clearPremiumAccess(leasePending: Bool, keepsOfflineGrant: Bool = false) {
        currentPremiumLeaseDeadline = nil
        revocationCount += 1
        PatchgramPremiumRevocationRecord.noteLease(revoked: revocationReachesDisk)
        if !keepsOfflineGrant { PatchgramPremiumRevocationRecord.noteOfflineGrant(removed: revocationReachesDisk) }
        if !keepsOfflineGrant { premiumOfflineGrantSessionId = nil; premiumOfflineGrantExpiresAt = nil }
    }
    public static var premiumOfflineGrantSessionId: String?
    public static var premiumOfflineGrantExpiresAt: Double?
    public static var premiumDeviceSessionPresent = false
    /// Stands in for the store's own writes, which the lease tests cover against real files.
    public static var revocationReachesDisk = true
    public static func applyVerifiedPremiumLease(responseData: Data, requestId: String, method: String, path: String, sessionId: String?, requestStartedAt: Double) -> Bool {
        guard let lease = PatchgramPremiumLease.verified(responseData: responseData, requestId: requestId, method: method, path: path, sessionId: sessionId, requestStartedAt: requestStartedAt, now: PatchgramPremiumLeaseClock.now, bootIdentity: "test-boot", rootPublicKey: testRootPublicKey) else { return false }
        currentPremiumLeaseDeadline = lease.deadline
        PatchgramPremiumRevocationRecord.noteLease(revoked: false)
        appliedRequestIds.append(requestId)
        return true
    }
}
