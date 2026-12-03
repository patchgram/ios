import Foundation
import SettingsUI

/// Fills in the screens SettingsUI opens from this module. Call once at launch, before any settings
/// screen can be shown.
public func patchgramRegisterSettingsUIScreens() {
    SettingsUIExternalScreens.patchgramPremium = { context in
        return patchgramPremiumController(context: context)
    }
}
