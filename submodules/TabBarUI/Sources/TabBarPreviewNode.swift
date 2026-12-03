import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramPresentationData
import PatchgramDesignCore

/// The legacy (12.0) tab bar, for the Patchgram Appearance preview.
///
/// It is the real `TabBarNode` rather than a drawing of one: a preview whose whole job is to show what a
/// setting will do is worth nothing the moment it can disagree with the bar it is previewing. A tap reports
/// the index through `itemSelected` and the owner answers with the next `update`, the way the root
/// controller drives the real bar; long presses and swipes, which open menus and switch accounts there,
/// are left off.
public final class TabBarPreviewNode: ASDisplayNode {
    public struct Item: Equatable {
        public let title: String
        public let imageName: String
        public let badge: String?

        public init(title: String, imageName: String, badge: String? = nil) {
            self.title = title
            self.imageName = imageName
            self.badge = badge
        }
    }

    private let tabBarNode: TabBarNode
    private var currentItems: [Item]?

    public var itemSelected: ((Int) -> Void)?

    public init(theme: PresentationTheme) {
        // The bar wants its callback before `self` exists; the box is filled in right after.
        var itemSelectedImpl: ((Int) -> Void)?
        self.tabBarNode = TabBarNode(theme: theme, itemSelected: { index, _, _ in
            itemSelectedImpl?(index)
        }, contextAction: { _, _, _ in }, swipeAction: { _, _ in })

        super.init()

        itemSelectedImpl = { [weak self] index in
            self?.itemSelected?(index)
        }

        self.addSubnode(self.tabBarNode)
    }

    public func update(theme: PresentationTheme, items: [Item], selectedIndex: Int, size: CGSize, transition: ContainedViewLayoutTransition) {
        self.tabBarNode.updateTheme(theme)

        if self.currentItems != items {
            self.currentItems = items
            self.tabBarNode.tabBarItems = items.map { item in
                let icon = UIImage(bundleImageName: item.imageName)
                let barItem = UITabBarItem(title: item.title, image: icon, selectedImage: icon)
                barItem.badgeValue = item.badge
                return TabBarNodeItem(item: barItem, contextActionType: .none)
            }
        }

        if !items.isEmpty {
            self.tabBarNode.selectedIndex = min(max(0, selectedIndex), items.count - 1)
        }

        // Each title is baked into its item's image, so the switch has to redraw them. The bar itself keeps
        // track of what it last drew, so this costs nothing on the passes where nothing moved.
        self.tabBarNode.updateTabNamesVisibility()

        transition.updateFrame(node: self.tabBarNode, frame: CGRect(origin: CGPoint(), size: size))
        self.tabBarNode.updateLayout(size: size, leftInset: 0.0, rightInset: 0.0, additionalSideInsets: UIEdgeInsets(), bottomInset: 0.0, transition: transition)
    }
}
