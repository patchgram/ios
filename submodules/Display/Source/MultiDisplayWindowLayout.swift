import UIKit

/// Multi-display devices (iPhone Duo) only: how long after a size change the system's reserved regions are trusted
/// again. They are transitional for up to 0.6s after every rotation and fold (see `iPhoneDuoReservedCorners`).
let multiDisplayReservedCornersSettleDelay: Double = 0.7

/// Multi-display devices (iPhone Duo) only: whether the window layout's size has to follow the
/// window's own bounds.
///
/// The size otherwise reaches the layout only through a size transition, and the window can move to
/// the other display without one: when the scene attaches on the inner screen at launch the layout
/// kept the cover screen's 466x678 (the sign-in flow in a 466pt column on the 951pt screen, the
/// chat list laid out for the folded screen while unfolded). Inside a transition the transition's
/// own sizes win; its completion re-reads the bounds anyway.
func multiDisplayWindowSizeNeedsUpdate(stored: CGSize, actual: CGSize, isInSizeTransition: Bool) -> Bool {
    if isInSizeTransition {
        return false
    }
    if actual.width <= 0.0 || actual.height <= 0.0 {
        return false
    }
    return abs(stored.width - actual.width) > 0.5 || abs(stored.height - actual.height) > 0.5
}

/// Multi-display devices (iPhone Duo) only: the keyboard height a `keyboardWillChangeFrame` end frame
/// means for the app's window.
///
/// The window always fills its display there, so the frame is measured in the window's own space
/// (`endFrameMinYInWindow`, converted from the notification's screen) and never against
/// `UIScreen.main`, which stays the cover screen while unfolded. Around a fold UIKit posts the hidden
/// keyboard's frame in the cover's coordinates, `{{0, 466}, {678, 0}}`; read as a keyboard on the
/// 669pt inner screen it left 203pt of bottom inset on every screen, so a frame with no height is a
/// hidden keyboard whatever its origin.
func multiDisplayKeyboardHeight(endFrameHeight: CGFloat, endFrameMinYInWindow: CGFloat, windowHeight: CGFloat) -> CGFloat {
    if endFrameHeight <= 0.0 {
        return 0.0
    }
    if endFrameMinYInWindow >= windowHeight - 1.0 {
        return 0.0
    }
    return max(0.0, windowHeight - endFrameMinYInWindow)
}
