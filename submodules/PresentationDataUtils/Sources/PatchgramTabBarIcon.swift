import Foundation
import UIKit
import Display
import TelegramCore

public extension UITabBarItem {
    /// Shows the icon picked for `tab` (Patchgram → Appearance → Tabs). The animation goes first: the tab bars redraw
    /// the item when its image is set, and read the animation then.
    func setPatchgramTabIcon(_ tab: PatchgramTab, style: PatchgramTabIconStyle, reduceMotion: Bool) {
        self.animationName = reduceMotion ? nil : tab.animationName(style: style)
        let icon = UIImage(bundleImageName: tab.imageName(style: style))?.withRenderingMode(.alwaysTemplate)
        self.image = icon
        self.selectedImage = icon
    }
}
