import Foundation
import TelegramCore

// Patchgram "Grid sending": one square of the grid.
//
// A slot is either empty or holds a gift together with the two things that travel with it — the note
// and whether the sender's name is shown. Those settings belong to the slot rather than to the gift:
// the same gift can sit in two squares with different notes, and each is sent on its own terms.
public struct PatchgramGiftGridSlot: Equatable {
    public var gift: StarGift.Gift
    public var text: String
    /// The note's formatting and custom emoji, sent with it.
    public var entities: [MessageTextEntity]
    /// The note as the field held it, custom emoji files included, put back as is when the square is
    /// edited so its Premium emoji show at once.
    public var inputText: NSAttributedString
    public var hideName: Bool

    public init(gift: StarGift.Gift, text: String = "", entities: [MessageTextEntity] = [], inputText: NSAttributedString = NSAttributedString(), hideName: Bool = false) {
        self.gift = gift
        self.text = text
        self.entities = entities
        self.inputText = inputText
        self.hideName = hideName
    }

    public var price: Int64 {
        return self.gift.price
    }
}
