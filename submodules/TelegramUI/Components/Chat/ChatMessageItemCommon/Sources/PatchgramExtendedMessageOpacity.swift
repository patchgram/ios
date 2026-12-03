import Foundation
import UIKit
import TelegramCore

/// Patchgram "Extended essentials — Customize": the opacity a saved deleted / edited message is
/// drawn at, or 1.0 for every other message.
///
/// Every chat item node shares this one decision (bubbles, stickers, animated stickers, round
/// videos), so a message dims the same way whatever it carries. "Edited" is matched the same way
/// the pencil marker is (`ChatMessageDateAndStatusNode`): the fork's saved-edit-history attribute
/// or a plain, non-hidden `EditedMessageAttribute`. Deleted takes precedence, matching the marker.
public func patchgramExtendedMessageOpacity(attributes: [EngineMessage.Attribute]) -> CGFloat {
    guard PatchgramRuntime.hasPremiumFeature(.extended) else {
        return 1.0
    }
    if attributes.contains(where: { $0 is PatchgramDeletedMessageAttribute }) {
        return CGFloat(max(1, min(100, PatchgramRuntime.deletedMessageOpacity))) / 100.0
    }
    if attributes.contains(where: { $0 is PatchgramEditHistoryAttribute || (($0 as? EditedMessageAttribute).map { !$0.isHidden } ?? false) }) {
        return CGFloat(max(1, min(100, PatchgramRuntime.editedMessageOpacity))) / 100.0
    }
    return 1.0
}
