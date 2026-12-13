import Foundation
import SwiftSignalKit
import TelegramCore

// A hidden star gift served by the Patchgram backend: a gift Telegram withdrew from
// payments.getStarGifts but which stays purchasable by id. The store screen re-injects
// these when the "Show hidden gifts" toggle is on. Ids are Telegram document ids and
// exceed 2^53, so they travel as Int64 (the backend serves them as JSON strings).
public struct PatchgramHiddenGiftItem: Codable, Equatable {
    public let giftId: Int64
    public let emojiId: Int64
    public let price: Int64

    public init(giftId: Int64, emojiId: Int64, price: Int64) {
        self.giftId = giftId
        self.emojiId = emojiId
        self.price = price
    }
}

public enum PatchgramHiddenGiftsConfiguration {
    private struct State: Equatable {
        var enabled: Bool
        var gifts: [PatchgramHiddenGiftItem]
    }

    private static let state = Atomic(value: State(enabled: false, gifts: []))
    private static let statePromise = ValuePromise(State(enabled: false, gifts: []), ignoreRepeated: true)
    private static let maxItems = 500

    public static var isEnabled: Bool {
        return self.state.with { $0.enabled }
    }

    public static var availability: Signal<Bool, NoError> {
        return self.statePromise.get() |> map { $0.enabled } |> distinctUntilChanged
    }

    public static var gifts: Signal<[PatchgramHiddenGiftItem], NoError> {
        return self.statePromise.get() |> map { $0.gifts } |> distinctUntilChanged
    }

    // Derived from the verification snapshot URL so both endpoints share one host/scheme.
    public static var hiddenGiftsURLString: String {
        let snapshot = PatchgramVerificationConfiguration.snapshotURLString
        let suffix = PatchgramConst.API.verificationSuffix
        guard snapshot.hasSuffix(suffix) else {
            return ""
        }
        return String(snapshot.dropLast(suffix.count)) + PatchgramConst.API.hiddenGiftsSuffix
    }

    // The shared client key gate is identical to the verification API.
    public static var apiRequestHeaders: [String: String]? {
        return PatchgramVerificationConfiguration.apiRequestHeaders
    }

    // Availability must be confirmed by this session. Never inject a persisted list before
    // contacting the server: an administrator may have disabled delivery since the last launch.
    public static var cachedGifts: [PatchgramHiddenGiftItem] {
        return self.state.with { $0.gifts }
    }

    public static func update(enabled: Bool, gifts: [PatchgramHiddenGiftItem]) {
        let sanitized = enabled ? Array(gifts
            .filter { $0.giftId > 0 && $0.emojiId > 0 && $0.price >= 0 }
            .prefix(self.maxItems)) : []
        let value = State(enabled: enabled, gifts: sanitized)
        _ = self.state.modify { _ in value }
        self.statePromise.set(value)
        UserDefaults.standard.removeObject(forKey: "patchgram.hiddenGifts.cache")
    }
}
