import Foundation
import TelegramCore
import TextFormat

/// Keep one expression quote, including premium emoji, followed by the monospace result.
public func patchgramCalcmulaMessageContent(expression: NSAttributedString, result: String, giftArguments: [PatchgramCalcmulaGiftArgument] = [], giftIdsByEmojiId: [String: String] = [:], namesByGiftId: [String: String] = [:]) -> ChatInputContent {
    let displayExpression = NSMutableAttributedString(attributedString: expression)
    let edits = patchgramCalcmulaGiftDisplayEdits(expression: expression.string, arguments: giftArguments, giftIdsByEmojiId: giftIdsByEmojiId, namesByGiftId: namesByGiftId)
    for edit in edits.sorted(by: { $0.range.location > $1.range.location }) {
        let replacement = NSMutableAttributedString(attributedString: expression.attributedSubstring(from: edit.emojiRange))
        replacement.append(NSAttributedString(string: edit.suffix))
        displayExpression.replaceCharacters(in: edit.range, with: replacement)
    }
    let range = NSRange(location: 0, length: displayExpression.length)
    displayExpression.removeAttribute(ChatTextInputAttributes.block, range: range)
    displayExpression.removeAttribute(ChatTextInputAttributes.collapsedBlock, range: range)
    displayExpression.removeAttribute(ChatTextInputAttributes.monospace, range: range)
    let resultParagraphs: [ChatInputBlock] = ("= " + result).components(separatedBy: "\n").map { line in
        .paragraph(ChatInputParagraph(runs: [ChatInputRun(text: line, attributes: ChatInputInlineAttributes(monospace: true))]))
    }
    return ChatInputContent(blocks: [
        .blockQuote(ChatInputBlockQuote(content: chatInputContent(from: displayExpression), collapsed: false))
    ] + resultParagraphs)
}
