import Foundation
import UIKit

/// Patchgram: the widest a bubble that may take the chat's full width (a channel post, rich text included, a
/// thread's top message, a widget) grows once the chat is wider than a phone: about a large phone's post, so a post
/// reads as it does on a phone.
public let chatMessageWideFullWidthBubbleMaxWidth: CGFloat = 420.0

/// The width a full-width bubble lays out in. On a phone (`baseWidth` up to the fill's compact boundary, which every
/// phone in portrait and folded iPhone Duo stay under) the full `width`, a readable column there. Wider — unfolded
/// iPhone Duo, an iPad, a phone in landscape — it is a bubble like any other: no wider than an ordinary bubble at that
/// width, nor than `chatMessageWideFullWidthBubbleMaxWidth`. Across 600pt and more a post left a few words to a line
/// in a bubble of empty space, and a square photo grew taller than half the screen.
public func chatMessageFullWidthBubbleWidth(_ width: CGFloat, baseWidth: CGFloat, widthFill: ChatMessageItemWidthFill) -> CGFloat {
    if baseWidth > widthFill.compactWidthBoundary {
        return min(width, widthFill.widthFor(baseWidth), chatMessageWideFullWidthBubbleMaxWidth)
    }
    return width
}
