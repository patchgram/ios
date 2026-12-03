import Foundation
import Postbox

// The codes Telegram sends from 777000 are the one piece of text in the app that is worth hiding by
// default: they arrive in a chat the user opens in front of other people, and each is enough on its
// own to take the account (the app login code) or the developer console (the my.telegram.org code).
//
// The server does not mark them, so the spoiler is added here. Two shapes are recognised:
//
//   * the app login code, plain digits in running text ("Код для входа в Telegram: 12345"). The
//     pattern is the same one the screenshot handler already uses to invalidate a code that has been
//     captured (ChatController.swift), so the two agree on what a code looks like.
//   * the web login code, which the server sends wrapped in monospace ("...авторизации на
//     my.telegram.org. Вот он: `12345`"). Here the formatting itself marks the code, which is a
//     better signal than any pattern — so the whole monospaced span is spoilered, whatever it holds.
//
// The spoiler is added as an entity alongside the message's own, never in place of them: monospace
// and spoiler are independent attributes, so the code stays monospaced under the dust.
private let patchgramLoginCodeRegex = try? NSRegularExpression(pattern: "\\b\\d{5,7}\\b", options: [])

// A monospaced span is only treated as a code when it is short and unbroken. A service message could
// carry monospace for something else — a link, a quoted setting — and blanking a paragraph of it
// would hide text the user needs to read.
//
// Deliberately not "contains a digit": the web login code has no fixed alphabet, and a real one
// (k_xRXBeXxvc) can be letters and underscores alone. Anything longer than a token, or holding
// whitespace or punctuation a code never contains — a dot, so my.telegram.org stays readable — is
// left alone.
private let patchgramCodeSpanLengthRange = 4 ... 32

private func patchgramLooksLikeCodeSpan(_ string: String) -> Bool {
    guard patchgramCodeSpanLengthRange.contains(string.count) else {
        return false
    }
    for scalar in string.unicodeScalars {
        if !CharacterSet.alphanumerics.contains(scalar) && scalar != "-" && scalar != "_" {
            return false
        }
    }
    return true
}

/// Overlapping and touching ranges folded into one. Two spoilers over the same digits would both
/// render, but they fight over the reveal state — tapping clears one and leaves the other.
private func patchgramMergedRanges(_ ranges: [Range<Int>]) -> [Range<Int>] {
    var result: [Range<Int>] = []
    for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
        if let last = result.last, last.upperBound >= range.lowerBound {
            result[result.count - 1] = last.lowerBound ..< max(last.upperBound, range.upperBound)
        } else {
            result.append(range)
        }
    }
    return result
}

public extension Message {
    /// True for the account that sends login codes. Verification-code chats are deliberately not
    /// included: those carry other services' codes, which Telegram itself does not treat as its own.
    var patchgramHidesLoginCode: Bool {
        return PatchgramRuntime.loginCodeSpoiler && self.id.peerId.isTelegramNotifications
    }

    /// Spoiler entities covering any login code in this message, or nothing when it is not that kind
    /// of message. Merged with the message's own entities rather than replacing them.
    ///
    /// Ranges are UTF-16 offsets, which is what MessageTextEntity uses.
    func patchgramLoginCodeSpoilerEntities() -> [MessageTextEntity] {
        guard self.patchgramHidesLoginCode, !self.text.isEmpty else {
            return []
        }
        let nsText = self.text as NSString
        let ownEntities = self.textEntitiesAttribute?.entities ?? []

        var candidates: [Range<Int>] = []
        for entity in ownEntities {
            switch entity.type {
            case .Code, .Pre:
                let range = NSRange(location: entity.range.lowerBound, length: entity.range.count)
                guard range.length > 0, range.location >= 0, range.location + range.length <= nsText.length else {
                    continue
                }
                let content = nsText.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
                if patchgramLooksLikeCodeSpan(content) {
                    candidates.append(entity.range)
                }
            default:
                break
            }
        }
        if let regex = patchgramLoginCodeRegex {
            for match in regex.matches(in: self.text, options: [], range: NSRange(location: 0, length: nsText.length)) {
                candidates.append(match.range.location ..< (match.range.location + match.range.length))
            }
        }
        guard !candidates.isEmpty else {
            return []
        }

        // A spoiler the server itself sent takes precedence for the same reason two of ours would
        // clash: one range per span of text.
        let existing = ownEntities.filter { entity in
            if case .Spoiler = entity.type {
                return true
            }
            return false
        }
        return patchgramMergedRanges(candidates).compactMap { range in
            if existing.contains(where: { $0.range.overlaps(range) }) {
                return nil
            }
            return MessageTextEntity(range: range, type: .Spoiler)
        }
    }

    /// The message's entities with the login-code spoiler folded in.
    func patchgramEntitiesWithLoginCodeSpoiler(_ entities: [MessageTextEntity]?) -> [MessageTextEntity]? {
        let added = self.patchgramLoginCodeSpoilerEntities()
        guard !added.isEmpty else {
            return entities
        }
        return (entities ?? []) + added
    }
}
