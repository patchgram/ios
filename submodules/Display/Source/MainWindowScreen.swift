import UIKit

/// The window the app lays out in, once registered: what the system reports about the screen is read from it.
weak var registeredMainWindow: UIWindow?

/// Registers the window the app lays out in, so `mainWindowScreenBounds` can answer for the screen it is on.
func registerMainWindowForScreenBounds(_ window: UIWindow) {
    registeredMainWindow = window
}

/// The bounds of the screen the app's main window is on: what "the whole screen" means for content that spans it,
/// such as a context menu's content area.
///
/// `UIScreen.main` names the device's main screen, which is not always the one the app is on. On iPhone Duo with
/// the phone unfolded it stays the 466x678 cover screen while the window is on the 669x951 inner screen (measured
/// on the simulator), so a rect taken from it is ~200pt short in both directions. Falls back to `UIScreen.main`
/// before a window is registered and outside the app (extensions, tests).
///
/// On a multi-display device the answer is the window's own bounds: the window always fills its display there,
/// and right after a fold or unfold its `screen` can still name the display it left while its bounds already
/// follow the new one (a context menu dimmed and clamped to the cover screen's rect on the unfolded screen).
public var mainWindowScreenBounds: CGRect {
    if DeviceMetrics.hasMultipleDisplays, let window = registeredMainWindow, !window.bounds.isEmpty {
        return CGRect(origin: CGPoint(), size: window.bounds.size)
    }
    if let screen = registeredMainWindow?.screen {
        return screen.bounds
    }
    return UIScreen.main.bounds
}

/// The size of the window the app lays out in, nil before one is registered.
var registeredMainWindowSize: CGSize? {
    guard let window = registeredMainWindow, !window.bounds.isEmpty else {
        return nil
    }
    return window.bounds.size
}

/// The screen the app's main window is on (see `mainWindowScreenBounds`): the one whose brightness a screen that lights
/// the user's face or shows a code to scan should raise. Falls back to `UIScreen.main` as `mainWindowScreenBounds` does.
public var mainWindowScreen: UIScreen {
    return registeredMainWindow?.screen ?? UIScreen.main
}
