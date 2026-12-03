import UIKit
import Display
import TelegramCore

/// The same locally selected gift colors are used by the card and its action buttons.
public struct WalletGiftColors {
    public let inner: UIColor
    public let outer: UIColor
    public let pattern: UIColor
    public let text: UIColor
    public let patternFileId: Int64?

    public init?(gift: StarGift.UniqueGift) {
        var patternFileId: Int64?
        for attribute in gift.attributes {
            if case let .pattern(_, file, _) = attribute { patternFileId = file.fileId.id }
        }
        for attribute in gift.attributes {
            if case let .backdrop(_, _, inner, outer, pattern, text, _) = attribute {
                self.inner = UIColor(rgb: UInt32(bitPattern: inner))
                self.outer = UIColor(rgb: UInt32(bitPattern: outer))
                self.pattern = UIColor(rgb: UInt32(bitPattern: pattern))
                self.text = UIColor(rgb: UInt32(bitPattern: text))
                self.patternFileId = patternFileId
                return
            }
        }
        return nil
    }
}

/// Expired statuses and ordinary emoji statuses use the stock wallet appearance.
public enum WalletGiftStatus {
    public static func giftId(status: PeerEmojiStatus?, timestamp: Int32 = Int32(Date().timeIntervalSince1970)) -> Int64? {
        guard let status, status.expirationDate.map({ $0 > timestamp }) ?? true,
              case let .starGift(id, _, _, _, _, _, _, _, _) = status.content else { return nil }
        return id
    }
}
