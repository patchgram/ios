import Foundation
import TelegramCore

/// Maximum fractional precision for the locally displayed GRAM balance.
public enum PatchgramMoneyBalancePrecision: Int, Codable, CaseIterable {
    case disabled = 0
    case tenths = 1
    case hundredths = 2

    public var decimalPlaces: Int? {
        switch self {
        case .disabled: return nil
        case .tenths: return 1
        case .hundredths: return 2
        }
    }
}

/// Local wallet appearance. The gift is stored with its attributes so a partial inventory load
/// never removes an existing appearance.
public struct PatchgramMoneyAppearance: Codable, Equatable {
    public var enabled: Bool
    public var gift: StarGift.UniqueGift?
    public var syncWithGiftStatus: Bool
    public var showAllBalanceButton: Bool
    public var balancePrecision: PatchgramMoneyBalancePrecision

    public init(enabled: Bool = false, gift: StarGift.UniqueGift? = nil, syncWithGiftStatus: Bool = false, balancePrecision: PatchgramMoneyBalancePrecision = .hundredths, showAllBalanceButton: Bool = false) {
        self.enabled = enabled
        self.gift = gift
        self.syncWithGiftStatus = syncWithGiftStatus
        self.balancePrecision = balancePrecision
        self.showAllBalanceButton = showAllBalanceButton
    }
    private enum CodingKeys: String, CodingKey { case enabled, gift, syncWithGiftStatus, balancePrecision, showAllBalanceButton }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.showAllBalanceButton = try container.decodeIfPresent(Bool.self, forKey: .showAllBalanceButton) ?? false
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        self.gift = try container.decodeIfPresent(StarGift.UniqueGift.self, forKey: .gift)
        self.syncWithGiftStatus = try container.decodeIfPresent(Bool.self, forKey: .syncWithGiftStatus) ?? false
        self.balancePrecision = PatchgramMoneyBalancePrecision(rawValue: Int(try container.decodeIfPresent(Int32.self, forKey: .balancePrecision) ?? 2)) ?? .hundredths
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.showAllBalanceButton, forKey: .showAllBalanceButton)
        try container.encode(self.enabled, forKey: .enabled)
        try container.encodeIfPresent(self.gift, forKey: .gift)
        try container.encode(self.syncWithGiftStatus, forKey: .syncWithGiftStatus)
        try container.encode(Int32(self.balancePrecision.rawValue), forKey: .balancePrecision)
    }

    /// Re-selecting the current gift clears its appearance without hiding the picker.
    public func selecting(_ gift: StarGift.UniqueGift) -> PatchgramMoneyAppearance {
        return PatchgramMoneyAppearance(enabled: true, gift: self.gift?.id == gift.id ? nil : gift, balancePrecision: self.balancePrecision, showAllBalanceButton: self.showAllBalanceButton)
    }

    /// Removing a missing gift preserves independent balance display settings.
    public func clearingGift() -> PatchgramMoneyAppearance {
        var value = self
        value.gift = nil
        if !value.syncWithGiftStatus { value.enabled = false }
        return value
    }

    public func resolvedGift(statusGiftId: Int64?, ownedGifts: [StarGift.UniqueGift]) -> StarGift.UniqueGift? {
        guard self.enabled else { return nil }
        if self.syncWithGiftStatus {
            guard let statusGiftId else { return nil }
            return ownedGifts.first(where: { $0.id == statusGiftId })
        }
        return self.gift
    }
}
