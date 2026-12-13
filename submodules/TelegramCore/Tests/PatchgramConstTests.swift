import Foundation
import XCTest
@testable import TelegramCore

final class PatchgramConstTests: XCTestCase {
    func testDecodedValues() {
        XCTAssertEqual(PatchgramConst.Premium.responseTag, "PATCHGRAM_PREMIUM_RESPONSE_V1")
        XCTAssertEqual(PatchgramConst.Premium.envelopeTag, "PATCHGRAM_PREMIUM_ENVELOPE_V1")
        XCTAssertEqual(PatchgramConst.Premium.envelopeKeyInfo, "PATCHGRAM_PREMIUM_ENVELOPE_KEY_V1")
        XCTAssertEqual(PatchgramConst.Premium.deviceProofTag, "PATCHGRAM_PREMIUM_DEVICE_PROOF_V1")
        XCTAssertEqual(PatchgramConst.Premium.keyManifestTag, "PATCHGRAM_PREMIUM_KEY_MANIFEST_V1")
        XCTAssertEqual(PatchgramConst.Premium.sharedLeaseInfo, "PATCHGRAM_PREMIUM_SHARED_LEASE_V1")
        XCTAssertEqual(PatchgramConst.Premium.sessionInactiveCode, "PREMIUM_SESSION_INACTIVE")
        XCTAssertEqual(PatchgramConst.Premium.leaseFileName, "patchgram-premium-lease-v1.json")
        XCTAssertEqual(PatchgramConst.Premium.revocationFileName, "patchgram-premium-revocation-v1.json")
        XCTAssertEqual(PatchgramConst.Premium.lockFileName, "/patchgram-premium-lease-v1.lock")
        XCTAssertEqual(PatchgramConst.Premium.backgroundAssertionName, "patchgram-premium-lease")
        XCTAssertEqual(PatchgramConst.AppAttest.enrolmentTag, "PATCHGRAM_APP_ATTEST_ENROLMENT_V1")
        XCTAssertEqual(PatchgramConst.AppAttest.repairTag, "PATCHGRAM_APP_ATTEST_REPAIR_V1")
        XCTAssertEqual(PatchgramConst.AppAttest.repairRequiredCode, "APP_ATTEST_REPAIR_REQUIRED")
        XCTAssertEqual(PatchgramConst.AppAttest.invalidCode, "APP_ATTEST_INVALID")
        XCTAssertEqual(PatchgramConst.AppAttest.repairConflictCode, "APP_ATTEST_REPAIR_CONFLICT")
        XCTAssertEqual(PatchgramConst.AppAttest.counterStaleCode, "APP_ATTEST_COUNTER_STALE")
    }

    // The backend's routes and key come from the build configuration ("patchgram" object), so only
    // their shape is pinned here: every route is a path, prefixes end with a slash, and the derived
    // values keep the layout the client composes URLs from.
    func testRoutesFromBuildConfiguration() {
        let routes = PatchgramBuildConfiguration.Routes.self
        XCTAssertEqual(PatchgramConst.API.clientKey, PatchgramBuildConfiguration.apiClientKey)
        XCTAssertEqual(PatchgramConst.API.verificationSuffix, routes.verificationSnapshot)
        XCTAssertEqual(PatchgramConst.API.snapshotSuffix, "/v1" + routes.verificationSnapshot)
        XCTAssertEqual(PatchgramConst.API.feedSnapshotSuffix, "/v2" + routes.verificationSnapshot)
        XCTAssertTrue(PatchgramConst.API.verificationSuffix.hasSuffix("/snapshot"))
        XCTAssertTrue(PatchgramConst.API.transportSocketPath.hasPrefix(PatchgramConst.API.transportPrefix))
        XCTAssertTrue(PatchgramConst.API.transportPrefix.hasSuffix("/"))
        XCTAssertEqual(PatchgramConst.Premium.sessionPathPrefix, "/v1" + routes.premiumSessions + "/")
        XCTAssertEqual(PatchgramConst.Premium.challengePathPrefix, "/v1" + routes.premiumChallenges + "/")

        let paths = [
            PatchgramConst.API.transportSocketPath, PatchgramConst.API.crashDevicesSuffix,
            PatchgramConst.API.usageExamplesSuffix, PatchgramConst.API.settingsProfilesSuffix,
            PatchgramConst.API.proxyDomainsSuffix, PatchgramConst.API.hiddenGiftsSuffix,
            PatchgramConst.API.premiumPlansSuffix, PatchgramConst.API.premiumBadgesSuffix,
            PatchgramConst.API.challengesSuffix, PatchgramConst.API.sessionsSuffix,
            PatchgramConst.API.manifestSuffix, PatchgramConst.API.redoLayoutSuffix,
            PatchgramConst.API.registrationSuffix, PatchgramConst.API.appStoreRedeemSuffix,
            PatchgramConst.API.callSoundsSnapshotSuffix, PatchgramConst.API.notificationSoundsSnapshotSuffix
        ]
        for path in paths {
            XCTAssertTrue(path.hasPrefix("/") && !path.hasSuffix("/"), path)
        }
        let prefixes = [
            PatchgramConst.API.reviewPrefix, PatchgramConst.API.entitlementPrefix,
            PatchgramConst.API.appStoreClaimsPrefix, PatchgramConst.API.redoModelsGrantedPrefix
        ]
        for prefix in prefixes {
            XCTAssertTrue(prefix.hasPrefix("/") && prefix.hasSuffix("/"), prefix)
        }
        XCTAssertEqual(PatchgramPremiumTrust.rootPublicKey.count, 32)
    }
}
