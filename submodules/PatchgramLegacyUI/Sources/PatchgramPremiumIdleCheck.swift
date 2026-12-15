import Foundation

/// What the 30-second check knows about a device without a Premium session (`PatchgramPremiumManager.refreshEntitlement`).
///
/// The check clears the state, which rewrites the stored state and the revocation files on the main queue. On a device
/// without Premium that happened every 30 seconds for nothing. A clear is skipped only when every one of these says there
/// is nothing left to revoke; anything unknown or unconfirmed clears, as before.
struct PatchgramPremiumIdleCheck: Equatable {
    /// This launch has already cleared once, so whatever an earlier run left behind is gone.
    var clearedThisLaunch: Bool
    /// The state is exactly `.inactive`: no session, link, plan or leftover metadata.
    var stateIsInactive: Bool
    /// A challenge is bound, prepared or waited for.
    var hasPendingActivation: Bool
    /// A refresh or a key repair has not answered yet.
    var hasRequestInFlight: Bool
    /// The runtime still holds the presence for a device session.
    var deviceSessionPresent: Bool
    /// A lease or the saved subscription grants access right now.
    var runtimeGrantsAccess: Bool
    /// The last thing written to the shared evidence was a full revocation, and it reached the disk.
    var revocationIsPersisted: Bool

    var clearIsRedundant: Bool {
        return self.clearedThisLaunch
            && self.stateIsInactive
            && !self.hasPendingActivation
            && !self.hasRequestInFlight
            && !self.deviceSessionPresent
            && !self.runtimeGrantsAccess
            && self.revocationIsPersisted
    }
}
