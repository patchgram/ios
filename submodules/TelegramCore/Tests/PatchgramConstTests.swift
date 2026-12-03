import Foundation
import XCTest
@testable import TelegramCore

final class PatchgramConstTests: XCTestCase {
    func testDecodedValues() {

        XCTAssertEqual(PatchgramConst.API.clientKey, "")
        XCTAssertEqual(PatchgramConst.API.feedSnapshotSuffix, "/v2/catalog/snapshot")
        XCTAssertEqual(PatchgramConst.API.snapshotSuffix, "/v1/catalog/snapshot")
        XCTAssertEqual(PatchgramConst.API.verificationSuffix, "/catalog/snapshot")
        XCTAssertEqual(PatchgramConst.API.transportSocketPath, "/v1/stream/ws")
        XCTAssertEqual(PatchgramConst.API.crashDevicesSuffix, "/diagnostics/devices")
        XCTAssertEqual(PatchgramConst.API.usageExamplesSuffix, "/examples")
        XCTAssertEqual(PatchgramConst.API.challengesSuffix, "/plus/device/challenges")
        XCTAssertEqual(PatchgramConst.API.manifestSuffix, "/plus/keys/manifest")
        XCTAssertEqual(PatchgramConst.API.entitlementPrefix, "/plus/access/")
        XCTAssertEqual(PatchgramConst.API.redoLayoutSuffix, "/plus/layout")
        XCTAssertEqual(PatchgramConst.API.registrationSuffix, "/plus/accounts/registration")
        XCTAssertEqual(PatchgramConst.API.appStoreRedeemSuffix, "/plus/store/redeem")
        XCTAssertEqual(PatchgramConst.API.appStoreClaimsPrefix, "/plus/store/claims/")
        XCTAssertEqual(PatchgramConst.API.callSoundsSnapshotSuffix, "/sounds/calls/snapshot")
        XCTAssertEqual(PatchgramConst.API.notificationSoundsSnapshotSuffix, "/sounds/alerts/snapshot")
        XCTAssertEqual(PatchgramConst.API.redoModelsGrantedPrefix, "/models/granted/")
        XCTAssertEqual(PatchgramConst.Premium.responseTag, "PATCHGRAM_PREMIUM_RESPONSE_V1")
        XCTAssertEqual(PatchgramConst.Premium.envelopeTag, "PATCHGRAM_PREMIUM_ENVELOPE_V1")
        XCTAssertEqual(PatchgramConst.Premium.envelopeKeyInfo, "PATCHGRAM_PREMIUM_ENVELOPE_KEY_V1")
        XCTAssertEqual(PatchgramConst.Premium.deviceProofTag, "PATCHGRAM_PREMIUM_DEVICE_PROOF_V1")
        XCTAssertEqual(PatchgramConst.Premium.keyManifestTag, "PATCHGRAM_PREMIUM_KEY_MANIFEST_V1")
        XCTAssertEqual(PatchgramConst.Premium.sharedLeaseInfo, "PATCHGRAM_PREMIUM_SHARED_LEASE_V1")
        XCTAssertEqual(PatchgramConst.Premium.sessionInactiveCode, "PREMIUM_SESSION_INACTIVE")
        XCTAssertEqual(PatchgramConst.Premium.sessionPathPrefix, "/v1/plus/device/sessions/")
        XCTAssertEqual(PatchgramConst.Premium.challengePathPrefix, "/v1/plus/device/challenges/")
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
}
