import Foundation
import TextFormat

public struct PatchgramCalcmulaInput {
    public let expression: NSAttributedString
    public let giftArguments: [PatchgramCalcmulaGiftArgument]
}

public func patchgramCalcmulaInput(from text: NSAttributedString) -> PatchgramCalcmulaInput? {
    guard let range = patchgramCalcmulaExpressionRange(in: text.string) else {
        return nil
    }
    let expression = text.attributedSubstring(from: range)
    var emojis: [PatchgramCalcmulaEmojiOccurrence] = []
    expression.enumerateAttribute(ChatTextInputAttributes.customEmoji, in: NSRange(location: 0, length: expression.length)) { value, range, _ in
        if let value = value as? ChatTextInputTextCustomEmojiAttribute {
            emojis.append(PatchgramCalcmulaEmojiOccurrence(range: range, fileId: value.fileId))
        }
    }
    return PatchgramCalcmulaInput(
        expression: expression,
        giftArguments: patchgramCalcmulaGiftArguments(expression: expression.string, emojis: emojis)
    )
}
