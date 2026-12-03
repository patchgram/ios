import Foundation

// Only the account/message and UIKit style values are substituted. Redaction, range arithmetic,
// and Foundation's attributed-string mutations are the production code extracted by run.py.
enum PatchgramRuntime { static var loginCodeCaptureProtection = false }
struct PeerId { var isTelegramNotifications: Bool }
struct MessageId { var peerId: PeerId }
struct Message { var id: MessageId }
struct Item { var messages: [Message] }
extension NSAttributedString.Key {
    static let baselineOffset = Self("baselineOffset")
    static let font = Self("font")
    static let foregroundColor = Self("foregroundColor")
}
enum ChatTextInputAttributes { static let customEmoji = NSAttributedString.Key("customEmoji") }

func preview(protected: Bool, servicePeer: Bool, value: String, ranges: [NSRange]?) -> NSAttributedString {
    PatchgramRuntime.loginCodeCaptureProtection = protected
    let item = Item(messages: [Message(id: MessageId(peerId: PeerId(isTelegramNotifications: servicePeer)))])
    var messageText = value
    var messageEntities: [Int]? = [1]
    var updatedMedia: Int? = 1
    var imageDimensions: CGSize? = CGSize(width: 10, height: 10)
    var gramTransferAmountRanges = ranges
    // PRODUCTION_REDACTION
    if protected && servicePeer {
        precondition(messageText.isEmpty, "Protected notification exposes text")
        precondition(messageEntities == nil && updatedMedia == nil && imageDimensions == nil, "Protected notification exposes auxiliary content")
        precondition(gramTransferAmountRanges == nil, "Protected notification retains stale GRAM ranges")
    } else {
        precondition(messageText == value && gramTransferAmountRanges == ranges, "Unprotected preview was changed")
    }
    let text = NSMutableAttributedString(string: messageText)
    if let amountRanges = gramTransferAmountRanges {
        let diamondLength = ("💎" as NSString).length
        let diamond = "diamond" as NSString
        let amountFont = "medium" as NSString
        let amountColor = "blue" as NSString
        // PRODUCTION_STYLING
    }
    return text
}

let protected = preview(protected: true, servicePeer: true, value: "Received 💎5 GRAM", ranges: [NSRange(location: 11, length: 6)])
precondition(protected.length == 0)
let ordinary = preview(protected: true, servicePeer: true, value: "Login code", ranges: nil)
precondition(ordinary.length == 0)
for (protect, service) in [(false, true), (true, false), (false, false)] {
    let visible = preview(protected: protect, servicePeer: service, value: "Received 💎5 GRAM", ranges: [NSRange(location: 11, length: 6)])
    precondition(visible.string == "Received 💎5 GRAM")
    precondition(visible.attribute(.font, at: 11, effectiveRange: nil) as? String == "medium")
    precondition(visible.attribute(.font, at: 16, effectiveRange: nil) as? String == "medium")
    precondition(visible.attribute(ChatTextInputAttributes.customEmoji, at: 9, effectiveRange: nil) as? String == "diamond")
    precondition(visible.attribute(.font, at: 8, effectiveRange: nil) == nil)
}
let unicode = preview(protected: false, servicePeer: true, value: "🙂💎12", ranges: [NSRange(location: 4, length: 2)])
precondition(unicode.attribute(.font, at: 4, effectiveRange: nil) as? String == "medium")
precondition(unicode.attribute(ChatTextInputAttributes.customEmoji, at: 2, effectiveRange: nil) as? String == "diamond")
let plain = preview(protected: false, servicePeer: false, value: "Ordinary text", ranges: nil)
precondition(plain.string == "Ordinary text" && plain.attributes(at: 0, effectiveRange: nil).isEmpty)
print("PASS: protected GRAM and ordinary previews hide all content; visible GRAM/Unicode ranges and ordinary text remain intact")
