import Foundation
import Display
import AccountContext

/// Screens that SettingsUI opens but that live in modules depending on SettingsUI, so they cannot be
/// referenced directly. They are registered at launch (`patchgramRegisterSettingsUIScreens()` in
/// PatchgramSettingsUI, called from `AppDelegate`).
public enum SettingsUIExternalScreens {
    /// The Patchgram Premium screen, opened when a Premium-only app icon is picked without a subscription.
    public static var patchgramPremium: ((AccountContext) -> ViewController)?
}
