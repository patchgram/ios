import UIKit

// A locally selected gift owns both the background and the title palette. Sticker waves
// may tint stock buttons, but must not replace only half of the selected gift's palette.
func walletMoneyButtonRevealColors(customBackground: UIColor?, from: UIColor, to: UIColor, progress: CGFloat) -> (from: UIColor, to: UIColor, progress: CGFloat) {
    if let customBackground {
        return (customBackground, customBackground, 1.0)
    }
    return (from, to, progress)
}

func walletMoneyButtonHeight(isLegacy: Bool) -> CGFloat {
    return isLegacy ? 50.0 : 52.0
}
