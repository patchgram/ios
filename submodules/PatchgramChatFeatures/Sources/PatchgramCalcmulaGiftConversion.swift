import Foundation

public struct PatchgramCalcmulaGiftArgument: Equatable {
    public let range: NSRange
    public let fileId: Int64
    public let quoted: Bool
}

public struct PatchgramCalcmulaEmojiOccurrence {
    public let range: NSRange
    public let fileId: Int64
}

public struct PatchgramCalcmulaGiftDisplayEdit {
    public let range: NSRange
    public let emojiRange: NSRange
    public let suffix: String
}

public func patchgramCalcmulaGiftNames(data: Data) -> [String: String]? {
    guard data.count <= 1_048_576, let source = try? JSONDecoder().decode([String: String].self, from: data) else { return nil }
    var names: [String: String] = [:]
    var ambiguous = Set<String>()
    var hasValidIds = source.isEmpty
    for (name, giftId) in source {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, patchgramCalcmulaValidId(giftId) else { continue }
        hasValidIds = true
        if names[giftId] != nil { ambiguous.insert(giftId) } else { names[giftId] = title }
    }
    for giftId in ambiguous { names.removeValue(forKey: giftId) }
    return hasValidIds ? names : nil
}

public func patchgramCalcmulaGiftDisplayEdits(expression: String, arguments: [PatchgramCalcmulaGiftArgument], giftIdsByEmojiId: [String: String], namesByGiftId: [String: String]) -> [PatchgramCalcmulaGiftDisplayEdit] {
    let text = expression as NSString
    let whitespace = CharacterSet.whitespacesAndNewlines as NSCharacterSet
    return arguments.compactMap { argument in
        guard argument.range.location >= 0, argument.range.length > 0, NSMaxRange(argument.range) <= text.length,
              let giftId = giftIdsByEmojiId[String(argument.fileId)], patchgramCalcmulaValidId(giftId) else { return nil }
        let prefix = text.substring(to: argument.range.location)
        guard let match = patchgramCalcmulaGiftPrefix.firstMatch(in: prefix, range: NSRange(location: 0, length: (prefix as NSString).length)) else { return nil }
        var end = NSMaxRange(argument.range)
        while end < text.length && whitespace.characterIsMember(text.character(at: end)) { end += 1 }
        if argument.quoted {
            let quote = (prefix as NSString).substring(with: match.range(at: 1)) as NSString
            guard quote.length == 1, end < text.length, text.character(at: end) == quote.character(at: 0) else { return nil }
            end += 1
            while end < text.length && whitespace.characterIsMember(text.character(at: end)) { end += 1 }
        }
        guard end < text.length else { return nil }
        let hasOptions: Bool
        if text.character(at: end) == 41 {
            hasOptions = false
            end += 1
        } else if text.character(at: end) == 44 {
            hasOptions = true
            end += 1
            while end < text.length && whitespace.characterIsMember(text.character(at: end)) { end += 1 }
        } else { return nil }
        let name = namesByGiftId[giftId] ?? "Gift \(giftId)"
        return PatchgramCalcmulaGiftDisplayEdit(
            range: NSRange(location: match.range.location, length: end - match.range.location),
            emojiRange: argument.range,
            suffix: " \(name)" + (hasOptions ? " (" : "")
        )
    }
}

public func patchgramCalcmulaExpressionRange(in text: String) -> NSRange? {
    let display = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard display.hasSuffix("="), !display.hasSuffix("==") else {
        return nil
    }
    let expression = String(display.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !expression.isEmpty, expression.utf8.count <= 4096 else {
        return nil
    }
    return (text as NSString).range(of: expression)
}

private let patchgramCalcmulaGiftPrefix = try! NSRegularExpression(pattern: "\\bgift\\s*\\(\\s*([\"']?)$", options: [.caseInsensitive])

private func patchgramCalcmulaIsInsideString(_ text: NSString, at offset: Int) -> Bool {
    var quote: unichar?
    var escaped = false
    for index in 0 ..< offset {
        let character = text.character(at: index)
        if escaped {
            escaped = false
        } else if let currentQuote = quote {
            if character == 92 {
                escaped = true
            } else if character == currentQuote {
                quote = nil
            }
        } else if character == 34 || character == 39 {
            quote = character
        }
    }
    return quote != nil
}

/// Only a complete premium-emoji first argument of an actual gift() call is substituted.
public func patchgramCalcmulaGiftArguments(expression: String, emojis: [PatchgramCalcmulaEmojiOccurrence]) -> [PatchgramCalcmulaGiftArgument] {
    let text = expression as NSString
    return emojis.compactMap { emoji in
        guard emoji.range.location >= 0, emoji.range.length > 0, NSMaxRange(emoji.range) <= text.length else {
            return nil
        }
        let prefix = text.substring(to: emoji.range.location)
        guard let match = patchgramCalcmulaGiftPrefix.firstMatch(in: prefix, range: NSRange(location: 0, length: (prefix as NSString).length)),
              !patchgramCalcmulaIsInsideString(text, at: match.range.location) else {
            return nil
        }
        let quote = (prefix as NSString).substring(with: match.range(at: 1))
        var suffix = text.substring(from: NSMaxRange(emoji.range)).trimmingCharacters(in: .whitespacesAndNewlines)
        if !quote.isEmpty {
            guard suffix.hasPrefix(quote) else { return nil }
            suffix = String(suffix.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard suffix.hasPrefix(")") || suffix.hasPrefix(",") else {
            return nil
        }
        return PatchgramCalcmulaGiftArgument(range: emoji.range, fileId: emoji.fileId, quoted: !quote.isEmpty)
    }
}

private func patchgramCalcmulaValidId(_ value: String) -> Bool {
    return !value.isEmpty && value.utf8.allSatisfy { (48 ... 57).contains($0) } && (Int64(value) ?? 0) > 0
}

/// The endpoint is giftId -> emojiId. Keep decimal strings intact and reject ambiguous mappings.
public func patchgramCalcmulaEmojiMapping(data: Data) -> [String: String]? {
    guard data.count <= 1_048_576,
          let values = try? JSONDecoder().decode([String: String].self, from: data) else {
        return nil
    }
    var result: [String: String] = [:]
    var ambiguous = Set<String>()
    var hasValidIds = values.isEmpty
    for (giftId, emojiId) in values {
        guard patchgramCalcmulaValidId(giftId), patchgramCalcmulaValidId(emojiId) else { continue }
        hasValidIds = true
        if result[emojiId] != nil {
            ambiguous.insert(emojiId)
        } else {
            result[emojiId] = giftId
        }
    }
    for emojiId in ambiguous {
        result.removeValue(forKey: emojiId)
    }
    // An authoritative empty/ambiguous response must clear stale IDs; malformed data must not.
    return hasValidIds ? result : nil
}

public func patchgramCalcmulaGiftQuery(expression: String, arguments: [PatchgramCalcmulaGiftArgument], giftIdsByEmojiId: [String: String]) -> String? {
    let result = NSMutableString(string: expression)
    var previousStart = result.length
    for argument in arguments.sorted(by: { $0.range.location > $1.range.location }) {
        guard argument.range.location >= 0, argument.range.length > 0, NSMaxRange(argument.range) <= previousStart,
              let giftId = giftIdsByEmojiId[String(argument.fileId)], patchgramCalcmulaValidId(giftId) else {
            return nil
        }
        result.replaceCharacters(in: argument.range, with: argument.quoted ? giftId : "\"\(giftId)\"")
        previousStart = argument.range.location
    }
    let query = result as String
    return query.utf8.count <= 4096 ? query : nil
}
