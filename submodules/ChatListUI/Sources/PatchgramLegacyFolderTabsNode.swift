import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramPresentationData

/// The host for the Old Design (12.0) folder strip, and the chrome it needs wherever it is standing.
///
/// Under the header the navigation bar is already drawing behind the strip, so it needs nothing of its own
/// and this node stays an empty holder. Moved to the bottom of the list — Patchgram's "Folders at Bottom" —
/// there is nothing behind it but the chats scrolling past, so there it brings a panel of its own and the
/// hairline that separates the two. The chrome is built on demand and torn down again, so the strip in its
/// usual place carries no extra layers.
final class PatchgramLegacyFolderTabsNode: SparseNode {
    private var backgroundNode: NavigationBackgroundNode?
    private var separatorNode: ASDisplayNode?

    /// `bottomExtension` is the height of the tab bar standing under the strip. While the strip is down
    /// here it draws the tab bar's background as well as its own: two blurred surfaces sampling two
    /// different slices of the chat list can never match each other, however carefully their colours are
    /// paired, and on a theme whose tab-bar colour is opaque (Night, most custom ones) one of them would
    /// not be blurred at all. One node over both regions is the only thing that guarantees one material.
    /// The tab bar suppresses its own background in return — see `providesTabBarBackground`.
    func updateChrome(theme: PresentationTheme, isVisible: Bool, size: CGSize, bottomExtension: CGFloat, transition: ContainedViewLayoutTransition) {
        if !isVisible {
            if let backgroundNode = self.backgroundNode {
                self.backgroundNode = nil
                backgroundNode.removeFromSupernode()
            }
            if let separatorNode = self.separatorNode {
                self.separatorNode = nil
                separatorNode.removeFromSupernode()
            }
            return
        }

        // This node is the tab bar's background as much as its own, so it takes the tab bar's colour.
        // The navigation bar's is the same value on the built-in light and dark themes but not on the
        // tinted ones, where the tab bar's is fully opaque and would not blur at all.
        let backgroundColor = theme.rootController.tabBar.backgroundColor

        let backgroundNode: NavigationBackgroundNode
        if let current = self.backgroundNode {
            backgroundNode = current
            backgroundNode.updateColor(color: backgroundColor, transition: .immediate)
        } else {
            backgroundNode = NavigationBackgroundNode(color: backgroundColor)
            self.backgroundNode = backgroundNode
            // Behind the strip, and deliberately left touchable: a bar lying flush over the list has to stop
            // taps that land beside a folder, or they reach the chat underneath it.
            self.insertSubnode(backgroundNode, at: 0)
        }

        let separatorNode: ASDisplayNode
        if let current = self.separatorNode {
            separatorNode = current
        } else {
            separatorNode = ASDisplayNode()
            separatorNode.isLayerBacked = true
            self.separatorNode = separatorNode
            self.insertSubnode(separatorNode, at: 1)
        }
        separatorNode.backgroundColor = theme.rootController.navigationBar.separatorColor

        let backgroundSize = CGSize(width: size.width, height: size.height + bottomExtension)
        transition.updateFrame(node: backgroundNode, frame: CGRect(origin: CGPoint(), size: backgroundSize))
        backgroundNode.update(size: backgroundSize, transition: transition)
        // The strip is below the chats now, so its edge is its top one.
        transition.updateFrame(node: separatorNode, frame: CGRect(origin: CGPoint(), size: CGSize(width: size.width, height: UIScreenPixel)))
    }
}
