import Foundation
import UIKit
import TelegramCore

// Patchgram: Telegram's own owner / admin rank hues, and the user's replacements for them.
//
// Every surface that draws a rank tag — message bubbles, the members and administrators lists,
// member search, the profile panes, the rank info sheet — asks for the base colour here instead of
// writing the hex literal, so a colour picked in Appearance ▸ Rank colors reaches all of them at
// once. The value is mirrored on `PatchgramRuntime` (not read from `PatchgramSettings` per row)
// because most of these call sites sit deep in a layout pass with no settings access.
//
// The result is still meant to go through `patchgramAdaptedRankColor` at the call site: the picked
// hue is preserved, only its lightness moves to stay legible on the surface it lands on.
public let patchgramDefaultOwnerRankColor = UIColor(patchgramRgb: 0x956ac8)
public let patchgramDefaultAdminRankColor = UIColor(patchgramRgb: 0x49a355)

public func patchgramOwnerRankBaseColor() -> UIColor {
    return patchgramRankColor(PatchgramRuntime.ownerRankColor, default: patchgramDefaultOwnerRankColor)
}

public func patchgramAdminRankBaseColor() -> UIColor {
    return patchgramRankColor(PatchgramRuntime.adminRankColor, default: patchgramDefaultAdminRankColor)
}

// Telegram's copy names the colour it hardcodes ("This green tag …"), so anything written against
// the default hue has to be suppressed once the user picks their own.
public func patchgramHasCustomOwnerRankColor() -> Bool {
    return PatchgramRuntime.ownerRankColor >= 0
}

public func patchgramHasCustomAdminRankColor() -> Bool {
    return PatchgramRuntime.adminRankColor >= 0
}

// A negative value means "the user has not picked one" — the setting is stored as an optional and
// flattened to -1 on the way to the runtime mirror.
private func patchgramRankColor(_ value: Int64, default defaultColor: UIColor) -> UIColor {
    guard value >= 0 else {
        return defaultColor
    }
    return UIColor(patchgramRgb: UInt32(truncatingIfNeeded: value))
}

// Display has `UIColor(rgb:)`, but this module deliberately sits below the UI layer.
private extension UIColor {
    convenience init(patchgramRgb: UInt32) {
        self.init(
            red: CGFloat((patchgramRgb >> 16) & 0xff) / 255.0,
            green: CGFloat((patchgramRgb >> 8) & 0xff) / 255.0,
            blue: CGFloat(patchgramRgb & 0xff) / 255.0,
            alpha: 1.0
        )
    }
}

// Patchgram: re-light an owner/admin rank colour for the surface it is drawn on.
//
// Telegram hardcodes these two hues (0x956ac8 for the owner, 0x49a355 for an admin) and uses them
// unchanged everywhere a rank appears — message bubbles, the members list, admin lists, search
// results. Against a background of similar lightness the label all but disappears, which the New
// Design profile hits routinely because its surfaces are derived from the peer's cover colour rather
// than from a fixed theme.
//
// The hue is preserved — purple still reads as owner, green as admin — and only the lightness moves.
//
// The choice is made by measuring contrast against the actual background rather than by asking
// whether the surface is "dark". A binary test gets mid-tones wrong: a medium teal cover is dark
// enough that the theme picks white body text, yet light enough that a pale lilac badge on it is
// still unreadable. Comparing both candidates against the real backdrop picks the deep variant there
// and the pale one on a genuinely dark bubble, with no threshold to tune.
public func patchgramAdaptedRankColor(_ color: UIColor, on background: UIColor) -> UIColor {
    var hue: CGFloat = 0.0
    var saturation: CGFloat = 0.0
    var brightness: CGFloat = 0.0
    var alpha: CGFloat = 0.0
    guard color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) else {
        return color
    }

    // Saturation is eased back on the pale variant so it does not read as neon, and pushed on the
    // deep one so it does not go muddy.
    let lightVariant = UIColor(hue: hue, saturation: max(0.0, saturation * 0.7), brightness: 1.0, alpha: alpha)
    let darkVariant = UIColor(hue: hue, saturation: min(1.0, saturation * 1.15), brightness: 0.45, alpha: alpha)

    let lightContrast = patchgramContrastRatio(lightVariant, background)
    let darkContrast = patchgramContrastRatio(darkVariant, background)
    let preferLight = lightContrast >= darkContrast

    // Where the background shares the badge's hue there is little lightness contrast to be had in
    // either direction — a green tag on a teal cover, say. Push the better candidate further rather
    // than settling for whichever happened to be marginally ahead.
    let minimumContrast: CGFloat = 2.2
    if max(lightContrast, darkContrast) < minimumContrast {
        if preferLight {
            return UIColor(hue: hue, saturation: max(0.0, saturation * 0.45), brightness: 1.0, alpha: alpha)
        } else {
            return UIColor(hue: hue, saturation: min(1.0, saturation * 1.25), brightness: 0.3, alpha: alpha)
        }
    }
    return preferLight ? lightVariant : darkVariant
}

// Display has equivalents, but this module sits below it on purpose (TelegramCore, SwiftSignalKit
// and preferences only), and four lines of arithmetic are not worth pulling the whole UI layer in.
private func patchgramRelativeLuminance(_ color: UIColor) -> CGFloat {
    var red: CGFloat = 0.0
    var green: CGFloat = 0.0
    var blue: CGFloat = 0.0
    if color.getRed(&red, green: &green, blue: &blue, alpha: nil) {
        return 0.2126 * red + 0.7152 * green + 0.0722 * blue
    }
    var white: CGFloat = 0.0
    if color.getWhite(&white, alpha: nil) {
        return white
    }
    return 0.0
}

private func patchgramContrastRatio(_ lhs: UIColor, _ rhs: UIColor) -> CGFloat {
    let first = patchgramRelativeLuminance(lhs)
    let second = patchgramRelativeLuminance(rhs)
    return (max(first, second) + 0.05) / (min(first, second) + 0.05)
}
