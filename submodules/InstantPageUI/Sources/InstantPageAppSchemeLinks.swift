import Foundation
import UIKit
import TelegramCore
import TextFormat

/// Restore app links that Telegram delivers as plain text, without changing rich-text offsets or
/// replacing explicit links, button actions and attachments. Run after concatenating styled runs so
/// a URL remains discoverable even when formatting divides it into several plain-text leaves.
func instantPageTextWithAppSchemeLinks(_ text: NSAttributedString, styleStack: InstantPageTextStyleStack) -> NSAttributedString {
    guard let entities = addLocallyGeneratedEntities(text.string, enabledTypes: [.appScheme], entities: []), !entities.isEmpty else {
        return text
    }
    let urlKey = NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)
    let protectedKeys: [NSAttributedString.Key] = [
        urlKey, .link,
        NSAttributedString.Key(rawValue: InstantPageButtonActionAttribute),
        NSAttributedString.Key(rawValue: InstantPageInlineButtonAttribute),
        NSAttributedString.Key(rawValue: InstantPageFormulaAttribute),
        NSAttributedString.Key(rawValue: InstantPageMediaIdAttribute)
    ]
    styleStack.push(.link(false))
    let linkAttributes = styleStack.textAttributes()
    styleStack.pop()
    let result = NSMutableAttributedString(attributedString: text)
    let string = text.string as NSString
    for entity in entities {
        let range = NSRange(location: entity.range.lowerBound, length: entity.range.count)
        var protected = false
        text.enumerateAttributes(in: range, options: []) { attributes, _, stop in
            if protectedKeys.contains(where: { attributes[$0] != nil }) {
                protected = true
                stop.pointee = true
            }
        }
        if protected {
            continue
        }
        let url = string.substring(with: range)
        if let link = PatchgramSettingsDeepLink.parse(url), !link.isAvailable {
            continue
        }
        result.addAttribute(urlKey, value: InstantPageUrlItem(url: url, webpageId: nil), range: range)
        // Preserve fonts, spoilers, quote provenance and other inline formatting on each run.
        for key in [NSAttributedString.Key.foregroundColor, .underlineStyle] {
            if let value = linkAttributes[key] {
                result.addAttribute(key, value: value, range: range)
            }
        }
    }
    return result
}
