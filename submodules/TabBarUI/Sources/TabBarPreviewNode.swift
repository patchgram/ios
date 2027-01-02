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
        /// The tab's stock icon animation (`TabChats`, …), played when the tab is selected, as on the real bar.
        public let animationName: String?
        public let animationOffset: CGPoint

        public init(title: String, imageName: String, badge: String? = nil, animationName: String? = nil, animationOffset: CGPoint = CGPoint()) {
            self.title = title
            self.imageName = imageName
            self.badge = badge
            self.animationName = animationName
            self.animationOffset = animationOffset
        }
    }

    private let tabBarNode: TabBarNode
    private var currentItems: [Item]?
    /// By title. A tab keeps its bar item, and so its node, while the set or its icon changes, as on the real bar.
    private var barItems: [String: UITabBarItem] = [:]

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

        var itemsTransition: ItemsTransition?
        if self.currentItems != items {
            let previousItems = self.currentItems ?? []
            self.currentItems = items
            if transition.isAnimated && !previousItems.isEmpty {
                itemsTransition = self.captureItemsTransition(previousItems: previousItems, items: items)
            }
            var barItems: [String: UITabBarItem] = [:]
            for item in items {
                let barItem: UITabBarItem
                if let current = self.barItems[item.title] {
                    barItem = current
                    if let previousItem = previousItems.first(where: { $0.title == item.title }), previousItem != item {
                        if previousItem.badge != item.badge {
                            barItem.badgeValue = item.badge
                        }
                        // Before the image, whose change redraws the tab and reads the animation.
                        barItem.animationName = item.animationName
                        barItem.animationOffset = item.animationOffset
                        if previousItem.imageName != item.imageName || previousItem.animationName != item.animationName {
                            let icon = UIImage(bundleImageName: item.imageName)
                            barItem.image = icon
                            barItem.selectedImage = icon
                        }
                    }
                } else {
                    let icon = UIImage(bundleImageName: item.imageName)
                    barItem = UITabBarItem(title: item.title, image: icon, selectedImage: icon)
                    barItem.badgeValue = item.badge
                    barItem.animationName = item.animationName
                    barItem.animationOffset = item.animationOffset
                }
                barItems[item.title] = barItem
            }
            self.barItems = barItems
            self.tabBarNode.tabBarItems = items.compactMap { item in
                return barItems[item.title].flatMap { TabBarNodeItem(item: $0, contextActionType: .none) }
            }
        }

        if !items.isEmpty {
            self.tabBarNode.selectedIndex = min(max(0, selectedIndex), items.count - 1)
        }

        // Each title is baked into its item's image, so the switch has to redraw them. The bar itself keeps
        // track of what it last drew, so this costs nothing on the passes where nothing moved. Animated, the
        // old items cross-fade into the new ones.
        self.tabBarNode.updateTabNamesVisibility(transition: itemsTransition != nil ? .immediate : transition)

        transition.updateFrame(node: self.tabBarNode, frame: CGRect(origin: CGPoint(), size: size))
        // The bar makes an item node for a tab that appears; laid out with the transition it would fly in from
        // the corner. They are placed at once and then animated from where their tabs stood.
        self.tabBarNode.updateLayout(size: size, leftInset: 0.0, rightInset: 0.0, additionalSideInsets: UIEdgeInsets(), bottomInset: 0.0, transition: itemsTransition != nil ? .immediate : transition)
        if let itemsTransition {
            self.applyItemsTransition(itemsTransition, items: items, transition: transition)
        }
    }

    /// Where each kept tab stood before the set changed, and snapshots of the tabs that left.
    private struct ItemsTransition {
        var previousFrames: [String: CGRect]
        var removedSnapshots: [UIView]
        /// Badges of kept tabs that went away or changed, to fade out where they stood.
        var removedBadgeSnapshots: [UIView]
        /// Kept tabs whose badge is new or changed, to grow in.
        var appearingBadgeTitles: Set<String>
    }

    private func captureItemsTransition(previousItems: [Item], items: [Item]) -> ItemsTransition {
        let titles = Set(items.map(\.title))
        var badges: [String: String] = [:]
        for item in items {
            if let badge = item.badge, !badge.isEmpty {
                badges[item.title] = badge
            }
        }
        var previousFrames: [String: CGRect] = [:]
        var removedSnapshots: [UIView] = []
        var removedBadgeSnapshots: [UIView] = []
        var appearingBadgeTitles = Set<String>()
        for (index, item) in previousItems.enumerated() {
            guard index < self.tabBarNode.tabBarItems.count, let view = self.tabBarNode.viewForControllerTab(at: index) else {
                continue
            }
            if titles.contains(item.title) {
                previousFrames[item.title] = view.frame
                let previousBadge = (item.badge?.isEmpty ?? true) ? nil : item.badge
                if previousBadge != badges[item.title] {
                    if badges[item.title] != nil {
                        appearingBadgeTitles.insert(item.title)
                    }
                    if previousBadge != nil, let badgeView = self.tabBarNode.badgeViewForControllerTab(at: index), let snapshot = badgeView.snapshotView(afterScreenUpdates: false) {
                        snapshot.frame = badgeView.convert(badgeView.bounds, to: self.view)
                        removedBadgeSnapshots.append(snapshot)
                    }
                }
            } else if let snapshot = view.snapshotView(afterScreenUpdates: false) {
                snapshot.frame = view.frame
                removedSnapshots.append(snapshot)
            }
        }
        return ItemsTransition(previousFrames: previousFrames, removedSnapshots: removedSnapshots, removedBadgeSnapshots: removedBadgeSnapshots, appearingBadgeTitles: appearingBadgeTitles)
    }

    private func applyItemsTransition(_ itemsTransition: ItemsTransition, items: [Item], transition: ContainedViewLayoutTransition) {
        let duration: Double
        let curve: ContainedViewLayoutTransitionCurve
        if case let .animated(animationDuration, animationCurve) = transition {
            duration = animationDuration
            curve = animationCurve
        } else {
            duration = 0.4
            curve = .spring
        }
        for (index, item) in items.enumerated() {
            guard index < self.tabBarNode.tabBarItems.count, let view = self.tabBarNode.viewForControllerTab(at: index) else {
                continue
            }
            if let previousFrame = itemsTransition.previousFrames[item.title] {
                let position = view.layer.position
                let previousPosition = CGPoint(x: previousFrame.midX, y: previousFrame.midY)
                if previousPosition != position {
                    view.layer.animatePosition(from: previousPosition, to: position, duration: duration, timingFunction: curve.timingFunction, mediaTimingFunction: curve.mediaTimingFunction)
                }
                if itemsTransition.appearingBadgeTitles.contains(item.title), let badgeView = self.tabBarNode.badgeViewForControllerTab(at: index) {
                    badgeView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.25)
                    badgeView.layer.animateSpring(from: 0.01 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.5)
                }
            } else {
                view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.25)
                view.layer.animateSpring(from: 0.01 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.5)
            }
        }
        for snapshot in itemsTransition.removedBadgeSnapshots + itemsTransition.removedSnapshots {
            self.view.addSubview(snapshot)
            snapshot.layer.animateScale(from: 1.0, to: 0.01, duration: 0.25, removeOnCompletion: false)
            snapshot.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, removeOnCompletion: false, completion: { [weak snapshot] _ in
                snapshot?.removeFromSuperview()
            })
        }
    }
}
