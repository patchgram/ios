import Foundation

/// The word a formatting button works on when nothing is selected: the text between the last whitespace before the
/// caret and the caret, skipping whitespace right before it. A caret inside a word takes only the part before it.
/// Nil with a selection, or with no word before the caret. Offsets are UTF-16, as the editors' selection is.
/// Ported from Swiftgram (`sgChatTextInputStateSelectingLastWordIfIdle`).
public func chatFormattingToolbarWordRange(text: String, selection: NSRange) -> NSRange? {
    let text = text as NSString
    guard selection.length == 0, selection.location > 0, selection.location <= text.length else {
        return nil
    }
    let boundaries = CharacterSet.whitespacesAndNewlines
    var end = selection.location
    while end > 0, (boundaries as NSCharacterSet).characterIsMember(text.character(at: end - 1)) {
        end -= 1
    }
    guard end > 0 else {
        return nil
    }
    let boundary = text.rangeOfCharacter(from: boundaries, options: .backwards, range: NSRange(location: 0, length: end))
    let start = boundary.location == NSNotFound ? 0 : NSMaxRange(boundary)
    return NSRange(location: start, length: end - start)
}
