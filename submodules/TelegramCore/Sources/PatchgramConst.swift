import Foundation

/// Shared client constants: the backend API path layout, the Premium lease file names, the
/// protocol's domain-separation tags and rejection codes.
public enum PatchgramConst {

    public enum API {
        /// Optional client key sent to the backend as a header. Empty: no key is sent.
        public static let clientKey: String = ""
        public static let feedSnapshotSuffix: String = "/v2/catalog/snapshot"
        public static let snapshotSuffix: String = "/v1/catalog/snapshot"
        public static let verificationSuffix: String = "/catalog/snapshot"
        public static let transportSocketPath: String = "/v1/stream/ws"
        public static let crashDevicesSuffix: String = "/diagnostics/devices"
        public static let usageExamplesSuffix: String = "/examples"
        public static let challengesSuffix: String = "/plus/device/challenges"
        public static let manifestSuffix: String = "/plus/keys/manifest"
        public static let entitlementPrefix: String = "/plus/access/"
        public static let redoLayoutSuffix: String = "/plus/layout"
        public static let registrationSuffix: String = "/plus/accounts/registration"
        public static let appStoreRedeemSuffix: String = "/plus/store/redeem"
        public static let appStoreClaimsPrefix: String = "/plus/store/claims/"
        public static let callSoundsSnapshotSuffix: String = "/sounds/calls/snapshot"
        public static let notificationSoundsSnapshotSuffix: String = "/sounds/alerts/snapshot"
        public static let redoModelsGrantedPrefix: String = "/models/granted/"
    }

    public enum Premium {
        public static let responseTag: String = "PATCHGRAM_PREMIUM_RESPONSE_V1"
        public static let envelopeTag: String = "PATCHGRAM_PREMIUM_ENVELOPE_V1"
        public static let envelopeKeyInfo: String = "PATCHGRAM_PREMIUM_ENVELOPE_KEY_V1"
        public static let deviceProofTag: String = "PATCHGRAM_PREMIUM_DEVICE_PROOF_V1"
        public static let keyManifestTag: String = "PATCHGRAM_PREMIUM_KEY_MANIFEST_V1"
        public static let sharedLeaseInfo: String = "PATCHGRAM_PREMIUM_SHARED_LEASE_V1"
        public static let sessionInactiveCode: String = "PREMIUM_SESSION_INACTIVE"
        public static let sessionPathPrefix: String = "/v1/plus/device/sessions/"
        public static let challengePathPrefix: String = "/v1/plus/device/challenges/"
        public static let leaseFileName: String = "patchgram-premium-lease-v1.json"
        public static let revocationFileName: String = "patchgram-premium-revocation-v1.json"
        public static let lockFileName: String = "/patchgram-premium-lease-v1.lock"
        public static let backgroundAssertionName: String = "patchgram-premium-lease"
    }

    public enum AppAttest {
        public static let enrolmentTag: String = "PATCHGRAM_APP_ATTEST_ENROLMENT_V1"
        public static let repairTag: String = "PATCHGRAM_APP_ATTEST_REPAIR_V1"
        public static let repairRequiredCode: String = "APP_ATTEST_REPAIR_REQUIRED"
        public static let invalidCode: String = "APP_ATTEST_INVALID"
        public static let repairConflictCode: String = "APP_ATTEST_REPAIR_CONFLICT"
        public static let counterStaleCode: String = "APP_ATTEST_COUNTER_STALE"
    }
}
