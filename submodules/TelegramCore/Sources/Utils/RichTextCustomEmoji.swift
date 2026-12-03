import Foundation
import Postbox

// A rich message keeps its text inside an InstantPage rather than in `text` + a
// TextEntitiesMessageAttribute, so anything that looks for custom emoji through the entity list
// finds none — the context menu's "emoji pack" tip among them. This walks the page instead.
//
// Unlike instantPageAnchorPath's walk, which has to mirror exactly what the V2 layout lays out so
// its ordinals line up, this one recurses into every container that can hold text. Collecting a
// file id from a block that is never rendered costs nothing; missing one leaves a pack out of the
// list.
private func collectCustomEmojiFileIds(in text: RichText, into result: inout [Int64], seen: inout Set<Int64>) {
    switch text {
    case let .textCustomEmoji(fileId, _):
        if seen.insert(fileId).inserted {
            result.append(fileId)
        }
    case let .textButton(button):
        collectCustomEmojiFileIds(in: button.text, into: &result, seen: &seen)
    case .empty, .plain, .image, .formula:
        break
    case let .concat(parts):
        for part in parts {
            collectCustomEmojiFileIds(in: part, into: &result, seen: &seen)
        }
    case let .bold(inner), let .italic(inner), let .underline(inner), let .strikethrough(inner),
         let .fixed(inner), let .subscript(inner), let .superscript(inner), let .marked(inner),
         let .textAutoEmail(inner), let .textAutoPhone(inner), let .textAutoUrl(inner),
         let .textBankCard(inner), let .textTonAddress(inner), let .textBotCommand(inner), let .textCashtag(inner),
         let .textHashtag(inner), let .textMention(inner), let .textSpoiler(inner):
        collectCustomEmojiFileIds(in: inner, into: &result, seen: &seen)
    case let .url(inner, _, _), let .email(inner, _), let .phone(inner, _), let .anchor(inner, _),
         let .textMentionName(inner, _), let .textDate(inner, _, _):
        collectCustomEmojiFileIds(in: inner, into: &result, seen: &seen)
    }
}

private func collectCustomEmojiFileIds(in blocks: [InstantPageBlock], into result: inout [Int64], seen: inout Set<Int64>) {
    for block in blocks {
        switch block {
        case let .title(text), let .subtitle(text), let .header(text), let .subheader(text),
             let .paragraph(text), let .footer(text), let .kicker(text), let .thinking(text):
            collectCustomEmojiFileIds(in: text, into: &result, seen: &seen)
        case let .heading(text, _), let .preformatted(text, _), let .authorDate(text, _):
            collectCustomEmojiFileIds(in: text, into: &result, seen: &seen)
        case let .pullQuote(text, caption):
            collectCustomEmojiFileIds(in: text, into: &result, seen: &seen)
            collectCustomEmojiFileIds(in: caption, into: &result, seen: &seen)
        case let .blockQuote(innerBlocks, caption, _):
            collectCustomEmojiFileIds(in: innerBlocks, into: &result, seen: &seen)
            collectCustomEmojiFileIds(in: caption, into: &result, seen: &seen)
        case let .details(title, innerBlocks, _):
            collectCustomEmojiFileIds(in: title, into: &result, seen: &seen)
            collectCustomEmojiFileIds(in: innerBlocks, into: &result, seen: &seen)
        case let .list(items, _):
            for item in items {
                switch item {
                case let .text(text, _, _):
                    collectCustomEmojiFileIds(in: text, into: &result, seen: &seen)
                case let .blocks(itemBlocks, _, _):
                    collectCustomEmojiFileIds(in: itemBlocks, into: &result, seen: &seen)
                case .unknown:
                    break
                }
            }
        case let .cover(inner):
            collectCustomEmojiFileIds(in: [inner], into: &result, seen: &seen)
        case let .table(title, rows, _, _, _):
            collectCustomEmojiFileIds(in: title, into: &result, seen: &seen)
            for row in rows {
                for cell in row.cells {
                    if let text = cell.text {
                        collectCustomEmojiFileIds(in: text, into: &result, seen: &seen)
                    }
                }
            }
        case let .image(_, caption, _, _, _), let .video(_, caption, _, _, _), let .audio(_, caption), let .document(_, caption),
             let .map(_, _, _, _, caption):
            collectCustomEmojiFileIds(in: caption.text, into: &result, seen: &seen)
            collectCustomEmojiFileIds(in: caption.credit, into: &result, seen: &seen)
        case let .collage(items, caption), let .slideshow(items, caption):
            collectCustomEmojiFileIds(in: items, into: &result, seen: &seen)
            collectCustomEmojiFileIds(in: caption.text, into: &result, seen: &seen)
            collectCustomEmojiFileIds(in: caption.credit, into: &result, seen: &seen)
        case let .postEmbed(_, _, _, _, _, innerBlocks, caption):
            collectCustomEmojiFileIds(in: innerBlocks, into: &result, seen: &seen)
            collectCustomEmojiFileIds(in: caption.text, into: &result, seen: &seen)
            collectCustomEmojiFileIds(in: caption.credit, into: &result, seen: &seen)
        case let .webEmbed(_, _, _, caption, _, _, _):
            collectCustomEmojiFileIds(in: caption.text, into: &result, seen: &seen)
            collectCustomEmojiFileIds(in: caption.credit, into: &result, seen: &seen)
        case let .relatedArticles(title, _):
            collectCustomEmojiFileIds(in: title, into: &result, seen: &seen)
        case let .buttonRow(_, buttons):
            for button in buttons {
                collectCustomEmojiFileIds(in: button.text, into: &result, seen: &seen)
            }
        case .unsupported, .divider, .anchor, .formula, .channelBanner:
            break
        }
    }
}

public extension InstantPage {
    /// Custom emoji file ids used anywhere in the page, in first-seen order and deduplicated.
    func allCustomEmojiFileIds() -> [Int64] {
        var result: [Int64] = []
        var seen = Set<Int64>()
        collectCustomEmojiFileIds(in: self.blocks, into: &result, seen: &seen)
        return result
    }
}

public extension Message {
    /// Custom emoji used by this message, wherever its text actually lives. For a normal message
    /// that is the entity list; for a rich message it is the instant page.
    var effectiveCustomEmojiFileIds: [Int64] {
        var result: [Int64] = []
        var seen = Set<Int64>()
        if let entitiesAttribute = self.textEntitiesAttribute {
            for entity in entitiesAttribute.entities {
                if case let .CustomEmoji(_, fileId) = entity.type, seen.insert(fileId).inserted {
                    result.append(fileId)
                }
            }
        }
        if let richText = self.richText {
            for fileId in (richText.fullInstantPage ?? richText.instantPage).allCustomEmojiFileIds() where seen.insert(fileId).inserted {
                result.append(fileId)
            }
        }
        return result
    }
}

public extension EngineMessage {
    var effectiveCustomEmojiFileIds: [Int64] {
        return self._asMessage().effectiveCustomEmojiFileIds
    }
}
