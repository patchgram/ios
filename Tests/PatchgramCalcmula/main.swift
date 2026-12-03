import Foundation
let sample = #"""
['obelisk', 'salem', 'vampkitty', 'phantom'].map(m -> {
  price = gift('cat', model: m)

  '- $m: $(price in gram) ($(price in $))'
}).join('\n')
"""#
for expression in [sample, "2 + 2", "🐈 + 🐈\n\nцена", "a\n\n\nb\n"] {
    let result = "- obelisk: 2,999 GRAM\n- salem: 1,799 GRAM"
    let content = patchgramCalcmulaMessageContent(expression: NSAttributedString(string: expression), result: result)
    precondition(content.isEntityExpressible(options: []), "Calculator output must not require Premium rich text")
    let quotes = content.blocks.compactMap { block -> ChatInputBlockQuote? in
        if case let .blockQuote(quote) = block { return quote }; return nil
    }
    precondition(quotes.count == 1 && quotes[0].content.plainText == expression)
    precondition(content.plainText == expression + "\n= " + result)
    let text = attributedString(from: content)
    let readBack = chatInputContent(from: text)
    let readBackQuotes = readBack.blocks.compactMap { block -> ChatInputBlockQuote? in
        if case let .blockQuote(quote) = block { return quote }; return nil
    }
    precondition(readBackQuotes.count == 1, "Composer read-back split a single quote")
    precondition(readBackQuotes[0].content.plainText == expression)
    precondition(readBack.plainText == content.plainText)
    let sentText = attributedString(from: readBack)
    let entities = generateChatInputTextEntities(sentText)
    let sentQuotes = entities.filter { if case .BlockQuote = $0.type { return true }; return false }
    precondition(sentQuotes.count == 1 && sentQuotes[0].range == 0 ..< (expression as NSString).length)
    var quoteRanges: [NSRange] = []
    sentText.enumerateAttribute(ChatTextInputAttributes.block, in: NSRange(location: 0, length: text.length)) { value, range, _ in
        if let quote = value as? ChatTextInputTextQuoteAttribute, case .quote = quote.kind { quoteRanges.append(range) }
    }
    precondition(quoteRanges == [NSRange(location: 0, length: (expression as NSString).length)])
    precondition(text.attribute(ChatTextInputAttributes.monospace, at: (expression as NSString).length + 1, effectiveRange: nil) != nil)
    let restored = try JSONDecoder().decode(ChatInputContent.self, from: JSONEncoder().encode(content))
    precondition(restored == content)
}
print("PASS: composer set/read/send round-trip preserves one complete quote, blank lines, Unicode, result formatting and persistence")

// Separate quotes must stay separate; quote-adjacent code and collapsed blocks keep their kind.
let mixed = ChatInputContent(blocks: [
    .paragraph(ChatInputParagraph(runs: [ChatInputRun(text: "before")])),
    .blockQuote(ChatInputBlockQuote(content: ChatInputContent(blocks: [.paragraph(ChatInputParagraph(runs: [ChatInputRun(text: "first\n\nquote")]))]), collapsed: false)),
    .blockQuote(ChatInputBlockQuote(content: ChatInputContent(blocks: [.paragraph(ChatInputParagraph(runs: [ChatInputRun(text: "second")]))]), collapsed: false)),
    .code(ChatInputCode(language: "swift", runs: [ChatInputRun(text: "let x = 1\nprint(x)")])),
    .blockQuote(ChatInputBlockQuote(content: ChatInputContent(blocks: [.paragraph(ChatInputParagraph(runs: [ChatInputRun(text: "hidden")]))]), collapsed: true)),
    .paragraph(ChatInputParagraph(runs: [ChatInputRun(text: "after")]))
])
let mixedReadBack = chatInputContent(from: attributedString(from: mixed))
precondition(mixedReadBack.blocks.count == 6)
precondition(mixedReadBack.plainText == mixed.plainText)
if case let .blockQuote(quote) = mixedReadBack.blocks[1] { precondition(quote.content.plainText == "first\n\nquote") } else { fatalError() }
if case let .blockQuote(quote) = mixedReadBack.blocks[2] { precondition(quote.content.plainText == "second") } else { fatalError() }
if case let .code(code) = mixedReadBack.blocks[3] { precondition(code.language == "swift") } else { fatalError() }
if case let .blockQuote(quote) = mixedReadBack.blocks[4] { precondition(quote.collapsed) } else { fatalError() }
print("PASS: separate quotes, surrounding text, code and collapsed quotes remain intact; send generates one quote entity for the calculation")

let premiumExpression = NSMutableAttributedString(string: "gift(👨‍💼) in rub")
let premiumRange = (premiumExpression.string as NSString).range(of: "👨‍💼")
let premiumId: Int64 = 5283202115047545146
premiumExpression.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: premiumId, file: nil, enableAnimation: true), range: premiumRange)
let premiumContent = patchgramCalcmulaMessageContent(expression: premiumExpression, result: "29,780.51 ₽")
precondition(premiumContent.isEntityExpressible(options: []))
let premiumReadBack = chatInputContent(from: attributedString(from: premiumContent))
let premiumSent = attributedString(from: premiumReadBack)
let premiumEntities = generateChatInputTextEntities(premiumSent)
precondition(premiumReadBack.plainText == "gift(👨‍💼) in rub\n= 29,780.51 ₽")
precondition(premiumEntities.contains { if case .BlockQuote = $0.type { return true }; return false })
let customEntities = premiumEntities.filter { if case let .CustomEmoji(_, fileId) = $0.type { return fileId == premiumId }; return false }
precondition(customEntities.count == 1 && customEntities[0].range == premiumRange.location ..< NSMaxRange(premiumRange))
for offset in 0 ..< premiumExpression.length {
    precondition(premiumSent.attribute(ChatTextInputAttributes.monospace, at: offset, effectiveRange: nil) == nil)
}
precondition(premiumSent.attribute(ChatTextInputAttributes.monospace, at: premiumExpression.length + 1, effectiveRange: nil) != nil)
let restoredPremium = try JSONDecoder().decode(ChatInputContent.self, from: JSONEncoder().encode(premiumContent))
precondition(restoredPremium == premiumContent)
print("PASS: premium emoji document ID and UTF-16 entity range survive quoted composer set/read/send and persistence")

let giftArguments = patchgramCalcmulaGiftArguments(expression: premiumExpression.string, emojis: [PatchgramCalcmulaEmojiOccurrence(range: premiumRange, fileId: premiumId)])
let namedContent = patchgramCalcmulaMessageContent(expression: premiumExpression, result: "29,780.51 ₽", giftArguments: giftArguments, giftIdsByEmojiId: [String(premiumId): "5837059369300132790"], namesByGiftId: ["5837059369300132790": "Scared Cat"])
let namedReadBack = chatInputContent(from: attributedString(from: namedContent))
let namedSent = attributedString(from: namedReadBack)
let namedEntities = generateChatInputTextEntities(namedSent)
let namedExpression = "👨‍💼 Scared Cat in rub"
precondition(namedReadBack.plainText == namedExpression + "\n= 29,780.51 ₽")
let namedQuotes = namedEntities.filter { if case .BlockQuote = $0.type { return true }; return false }
precondition(namedQuotes.count == 1 && namedQuotes[0].range == 0 ..< (namedExpression as NSString).length)
let namedEmoji = namedEntities.filter { if case let .CustomEmoji(_, fileId) = $0.type { return fileId == premiumId }; return false }
precondition(namedEmoji.count == 1 && namedEmoji[0].range == 0 ..< ("👨‍💼" as NSString).length)
precondition(namedSent.attribute(ChatTextInputAttributes.monospace, at: (namedExpression as NSString).length + 1, effectiveRange: nil) != nil)
print("PASS: quoted emoji + gift name, arithmetic suffix and separate '= result' preserve entities through composer send")
