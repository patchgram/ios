import Foundation
import XCTest
import SwiftSignalKit
import MtProtoKit
@testable import TelegramApi
@testable import TelegramCore

/// "Always offline" must never let an online status leave the device, whichever path asks for one,
/// including the window on every cold launch where the Premium lease is revoked until the backend
/// renews it (PatchgramRuntime.premiumDeviceSessionPresent).
///
/// The runtime is process-global, so every test resets it and waits for the published gate before
/// it acts. The test process has no Premium lease store, so `hasPremiumFeature` is always false here:
/// exactly the state of the app between a cold launch and the lease renewal.
final class PatchgramAlwaysOfflinePresenceTests: XCTestCase {
    private static let logger: Logger = {
        let path = NSTemporaryDirectory() + "always-offline-tests-logs-\(getpid())"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let logger = Logger(rootPath: path, basePath: path)
        logger.logToFile = false
        logger.logToConsole = false
        return logger
    }()

    private var basePath: String!
    private var server: ScriptedServer!
    private var network: Network!

    override func setUp() {
        super.setUp()
        Logger.setSharedLogger(PatchgramAlwaysOfflinePresenceTests.logger)
        self.basePath = NSTemporaryDirectory() + "always-offline-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: self.basePath, withIntermediateDirectories: true)
        self.server = ScriptedServer()
        self.server.always("account.updateStatus", { _ in .result(Api.Bool.boolTrue) })
        self.network = Network.makeForTesting(engine: self.server, basePath: self.basePath + "/network", encryptionProvider: UnusedEncryptionProvider())
        self.network.shouldKeepConnection.set(.single(true))
    }

    override func tearDown() {
        self.server?.dropHeld()
        self.network = nil
        self.server = nil
        PatchgramRuntime.resetPresenceGateForTesting(isMainApplication: false)
        if let basePath = self.basePath {
            try? FileManager.default.removeItem(atPath: basePath)
        }
        super.tearDown()
    }

    private func waitForGate(holdsOffline: Bool, reassertsOffline: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let expected = PatchgramRuntime.PresenceGate(holdsOffline: holdsOffline, reassertsOffline: reassertsOffline)
        let expectation = self.expectation(description: "gate")
        let disposable = (PatchgramRuntime.presenceGateSignal
        |> filter { $0 == expected }
        |> take(1)).start(next: { _ in
            expectation.fulfill()
        })
        self.wait(for: [expectation], timeout: 5.0)
        disposable.dispose()
    }

    private func statusPayloads() -> [Data] {
        return self.server.requests.filter { $0.name == "account.updateStatus" }.map { $0.payload }
    }

    private let onlinePayload = Api.functions.account.updateStatus(offline: .boolFalse).1.makeData()
    private let offlinePayload = Api.functions.account.updateStatus(offline: .boolTrue).1.makeData()

    // MARK: - The gate

    func testMainAppHoldsPresenceUntilTheSettingIsKnown() {
        PatchgramRuntime.resetPresenceGateForTesting(isMainApplication: true)
        self.waitForGate(holdsOffline: true, reassertsOffline: false)
        XCTAssertTrue(PatchgramRuntime.holdsOfflinePresence)
        XCTAssertFalse(PatchgramRuntime.reassertsOfflinePresence)
    }

    func testPremiumSessionAwaitingItsLeaseKeepsTheAccountOffline() {
        PatchgramRuntime.resetPresenceGateForTesting(isMainApplication: true)
        PatchgramRuntime.premiumDeviceSessionPresent = true
        PatchgramRuntime.alwaysOffline = true
        self.waitForGate(holdsOffline: true, reassertsOffline: true)
        XCTAssertFalse(PatchgramRuntime.alwaysOffline, "no lease in the test process: the effective feature is off")
        XCTAssertTrue(PatchgramRuntime.holdsOfflinePresence)
        XCTAssertTrue(PatchgramRuntime.reassertsOfflinePresence)
    }

    func testSettingWithoutPremiumSessionAllowsOnline() {
        PatchgramRuntime.resetPresenceGateForTesting(isMainApplication: true)
        PatchgramRuntime.alwaysOffline = true
        self.waitForGate(holdsOffline: false, reassertsOffline: false)
    }

    func testSettingOffAllowsOnline() {
        PatchgramRuntime.resetPresenceGateForTesting(isMainApplication: true)
        PatchgramRuntime.premiumDeviceSessionPresent = true
        PatchgramRuntime.alwaysOffline = false
        self.waitForGate(holdsOffline: false, reassertsOffline: false)
    }

    func testExtensionNeverAnnouncesOnlineAndReassertsOnTheStoredSetting() {
        PatchgramRuntime.resetPresenceGateForTesting(isMainApplication: false)
        self.waitForGate(holdsOffline: true, reassertsOffline: false)
        PatchgramRuntime.alwaysOffline = true
        self.waitForGate(holdsOffline: true, reassertsOffline: true)
    }

    // MARK: - The request path

    func testOnlineStatusRequestIsRewrittenToOffline() {
        PatchgramRuntime.resetPresenceGateForTesting(isMainApplication: true)
        PatchgramRuntime.premiumDeviceSessionPresent = true
        PatchgramRuntime.alwaysOffline = true
        self.waitForGate(holdsOffline: true, reassertsOffline: true)

        let _ = self.network.request(Api.functions.account.updateStatus(offline: .boolFalse)).start()
        XCTAssertTrue(self.server.waitForRequest("account.updateStatus"))
        XCTAssertEqual(self.statusPayloads(), [self.offlinePayload])
    }

    func testOnlineStatusPassesWhenNotHeld() {
        PatchgramRuntime.resetPresenceGateForTesting(isMainApplication: true)
        PatchgramRuntime.alwaysOffline = false
        self.waitForGate(holdsOffline: false, reassertsOffline: false)

        let _ = self.network.request(Api.functions.account.updateStatus(offline: .boolFalse)).start()
        XCTAssertTrue(self.server.waitForRequest("account.updateStatus"))
        XCTAssertEqual(self.statusPayloads(), [self.onlinePayload])
    }

    func testSendIsFollowedByOfflineStatusAndSettles() {
        PatchgramRuntime.resetPresenceGateForTesting(isMainApplication: true)
        PatchgramRuntime.premiumDeviceSessionPresent = true
        PatchgramRuntime.alwaysOffline = true
        self.waitForGate(holdsOffline: true, reassertsOffline: true)

        self.server.on("messages.sendMessage", .result(Api.Bool.boolTrue))
        let send = (FunctionDescription(name: "messages.sendMessage", parameters: []), Buffer(), DeserializeFunctionResponse<Api.Bool> { buffer in
            return Api.Bool.boolTrue
        })
        let _ = self.network.request(send).start()
        XCTAssertTrue(self.server.waitForRequest("account.updateStatus"))
        XCTAssertEqual(self.statusPayloads(), [self.offlinePayload])

        let settled = self.expectation(description: "settled")
        let disposable = self.network.patchgramOfflinePresenceSettled().start(completed: {
            settled.fulfill()
        })
        self.wait(for: [settled], timeout: 5.0)
        disposable.dispose()
    }

    func testFailedSendIsFollowedByOfflineStatus() {
        PatchgramRuntime.resetPresenceGateForTesting(isMainApplication: true)
        PatchgramRuntime.premiumDeviceSessionPresent = true
        PatchgramRuntime.alwaysOffline = true
        self.waitForGate(holdsOffline: true, reassertsOffline: true)

        self.server.on("messages.sendMessage", .error(code: 400, text: "PEER_ID_INVALID"))
        let send = (FunctionDescription(name: "messages.sendMessage", parameters: []), Buffer(), DeserializeFunctionResponse<Api.Bool> { _ in
            return Api.Bool.boolTrue
        })
        let _ = self.network.request(send).start(error: { _ in })
        XCTAssertTrue(self.server.waitForRequest("account.updateStatus"))
        XCTAssertEqual(self.statusPayloads(), [self.offlinePayload])
    }

    // MARK: - The presence manager

    func testForegroundAccountNeverGoesOnlineWhileLeaseIsPending() {
        PatchgramRuntime.resetPresenceGateForTesting(isMainApplication: true)
        PatchgramRuntime.premiumDeviceSessionPresent = true
        PatchgramRuntime.alwaysOffline = true
        self.waitForGate(holdsOffline: true, reassertsOffline: true)

        let shouldKeepOnlinePresence = ValuePromise<Bool>(true, ignoreRepeated: true)
        let manager = AccountPresenceManager(shouldKeepOnlinePresence: shouldKeepOnlinePresence.get(), network: self.network)
        XCTAssertTrue(self.server.waitForRequest("account.updateStatus"))
        // Leaving the foreground (an account switch) pushes the offline state again.
        shouldKeepOnlinePresence.set(false)
        XCTAssertTrue(self.server.waitForRequest("account.updateStatus", count: 2))
        XCTAssertFalse(self.statusPayloads().contains(self.onlinePayload))
        let _ = manager
    }

    func testForegroundAccountGoesOnlineOnceTheSettingIsKnownToBeOff() {
        PatchgramRuntime.resetPresenceGateForTesting(isMainApplication: true)
        self.waitForGate(holdsOffline: true, reassertsOffline: false)

        let manager = AccountPresenceManager(shouldKeepOnlinePresence: .single(true), network: self.network)
        // Nothing is announced while the setting is unknown.
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(self.statusPayloads(), [])

        PatchgramRuntime.alwaysOffline = false
        XCTAssertTrue(self.server.waitForRequest("account.updateStatus"))
        XCTAssertEqual(self.statusPayloads(), [self.onlinePayload])
        let _ = manager
    }
}
