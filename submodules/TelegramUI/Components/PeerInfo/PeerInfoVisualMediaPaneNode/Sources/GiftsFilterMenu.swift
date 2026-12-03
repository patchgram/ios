import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import ComponentFlow
import ContextUI
import BundleIconComponent
import PatchgramDesignCore

// The sort-and-filter menu behind the header button, shared by every screen that shows a profile's
// gift grid: the add-to-collection picker and the gift manager both want exactly this menu, and it
// used to exist twice.

func giftsFilterContextMenuItems(strings: PresentationStrings, giftsContext: ProfileGiftsContext) -> Signal<ContextController.Items, NoError> {
    let currentSettings: Signal<(ProfileGiftsContext.Filters, ProfileGiftsContext.Sorting), NoError> = giftsContext.state
    |> map { state -> (ProfileGiftsContext.Filters, ProfileGiftsContext.Sorting) in
        return (state.filter, state.sorting)
    }
    |> distinctUntilChanged(isEqual: { lhs, rhs -> Bool in
        return lhs.0 == rhs.0 && lhs.1 == rhs.1
    })

    return currentSettings
    |> map { [weak giftsContext] settings -> ContextController.Items in
        guard let giftsContext else {
            return ContextController.Items(content: .list([]))
        }
        let items = giftsFilterMenuItems(strings: strings, giftsContext: giftsContext, filter: settings.0, sorting: settings.1)
        return ContextController.Items(content: .list(items))
    }
}

/// Kept out of the signal chain above on purpose: inside a `|> map` closure the type checker has to
/// resolve this whole body together with the operator chain around it, and it gives up.
private func giftsFilterMenuItems(
    strings: PresentationStrings,
    giftsContext: ProfileGiftsContext,
    filter: ProfileGiftsContext.Filters,
    sorting: ProfileGiftsContext.Sorting
) -> [ContextMenuItem] {
    var items: [ContextMenuItem] = []

    items.append(.action(ContextMenuActionItem(text: sorting == .date ? strings.PeerInfo_Gifts_SortByValue : strings.PeerInfo_Gifts_SortByDate, icon: { theme in
        return generateTintedImage(image: UIImage(bundleImageName: sorting == .date ? "Peer Info/SortValue" : "Peer Info/SortDate"), color: theme.contextMenu.primaryColor)
    }, action: { [weak giftsContext] _, f in
        f(.default)

        giftsContext?.updateSorting(sorting == .date ? .value : .date)
    })))

    items.append(.separator)

    let toggleFilter: (ProfileGiftsContext.Filters) -> Void = { [weak giftsContext] value in
        var updatedFilter: ProfileGiftsContext.Filters = filter
        if updatedFilter.contains(value) {
            updatedFilter.remove(value)
        } else {
            updatedFilter.insert(value)
        }
        let hasKind: Bool = updatedFilter.contains(.unlimited) || updatedFilter.contains(.limitedUpgradable) || updatedFilter.contains(.limitedNonUpgradable) || updatedFilter.contains(.unique)
        if !hasKind {
            updatedFilter.insert(.unlimited)
        }
        let hasVisibility: Bool = updatedFilter.contains(.displayed) || updatedFilter.contains(.hidden)
        if !hasVisibility {
            if value == ProfileGiftsContext.Filters.displayed {
                updatedFilter.insert(.hidden)
            } else {
                updatedFilter.insert(.displayed)
            }
        }
        giftsContext?.updateFilter(updatedFilter)
    }

    let switchToFilter: (ProfileGiftsContext.Filters) -> Void = { [weak giftsContext] value in
        var updatedFilter: ProfileGiftsContext.Filters = filter
        updatedFilter.remove(.unlimited)
        updatedFilter.remove(.limitedUpgradable)
        updatedFilter.remove(.limitedNonUpgradable)
        updatedFilter.remove(.unique)
        updatedFilter.insert(value)
        giftsContext?.updateFilter(updatedFilter)
    }

    let switchToVisiblityFilter: (ProfileGiftsContext.Filters) -> Void = { [weak giftsContext] value in
        var updatedFilter: ProfileGiftsContext.Filters = filter
        updatedFilter.remove(.hidden)
        updatedFilter.remove(.displayed)
        updatedFilter.insert(value)
        giftsContext?.updateFilter(updatedFilter)
    }

    let checkIcon: (Bool) -> (PresentationTheme) -> UIImage? = { isChecked in
        return { theme in
            return isChecked ? generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor) : UIImage()
        }
    }

    items.append(.action(ContextMenuActionItem(text: strings.PeerInfo_Gifts_Unlimited, icon: checkIcon(filter.contains(.unlimited)), action: { _, f in
        toggleFilter(.unlimited)
    }, longPressAction: { _, f in
        switchToFilter(.unlimited)
    })))
    items.append(.action(ContextMenuActionItem(text: strings.PeerInfo_Gifts_Limited, icon: checkIcon(filter.contains(.limitedNonUpgradable)), action: { _, f in
        toggleFilter(.limitedNonUpgradable)
    }, longPressAction: { _, f in
        switchToFilter(.limitedNonUpgradable)
    })))
    items.append(.action(ContextMenuActionItem(text: strings.PeerInfo_Gifts_Upgradable, icon: checkIcon(filter.contains(.limitedUpgradable)), action: { _, f in
        toggleFilter(.limitedUpgradable)
    }, longPressAction: { _, f in
        switchToFilter(.limitedUpgradable)
    })))
    items.append(.action(ContextMenuActionItem(text: strings.PeerInfo_Gifts_Unique, icon: checkIcon(filter.contains(.unique)), action: { _, f in
        toggleFilter(.unique)
    }, longPressAction: { _, f in
        switchToFilter(.unique)
    })))

    items.append(.separator)

    items.append(.action(ContextMenuActionItem(text: strings.PeerInfo_Gifts_Displayed, icon: checkIcon(filter.contains(.displayed)), action: { _, f in
        toggleFilter(.displayed)
    }, longPressAction: { _, f in
        switchToVisiblityFilter(.displayed)
    })))
    items.append(.action(ContextMenuActionItem(text: strings.PeerInfo_Gifts_Hidden, icon: checkIcon(filter.contains(.hidden)), action: { _, f in
        toggleFilter(.hidden)
    }, longPressAction: { _, f in
        switchToVisiblityFilter(.hidden)
    })))

    return items
}

final class GiftsFilterHeaderButton: HighlightableButtonNode {
    let referenceNode: ContextReferenceContentNode
    let containerNode: ContextControllerSourceNode
    private let icon = ComponentView<Empty>()

    var contextAction: ((ASDisplayNode, ContextGesture?) -> Void)?

    init(presentationData: PresentationData) {
        self.referenceNode = ContextReferenceContentNode()
        self.containerNode = ContextControllerSourceNode()
        self.containerNode.animateScale = false

        super.init()

        self.containerNode.addSubnode(self.referenceNode)
        self.addSubnode(self.containerNode)

        self.containerNode.shouldBegin = { [weak self] _ in
            guard let self, let _ = self.contextAction else {
                return false
            }
            return true
        }
        self.containerNode.activated = { [weak self] gesture, _ in
            guard let self else {
                return
            }
            self.contextAction?(self.containerNode, gesture)
        }

        self.update(theme: presentationData.theme, strings: presentationData.strings)
    }

    func update(theme: PresentationTheme, strings: PresentationStrings) {
        let iconSize = self.icon.update(
            transition: .immediate,
            component: AnyComponent(
                BundleIconComponent(
                    name: "Peer Info/SortIcon",
                    tintColor: PatchgramDesign.isLegacyDesignEnabled ? theme.rootController.navigationBar.accentTextColor : theme.chat.inputPanel.panelControlColor
                )
            ),
            environment: {},
            containerSize: CGSize(width: 44.0, height: 44.0)
        )
        if let view = self.icon.view {
            if view.superview == nil {
                view.isUserInteractionEnabled = false
                self.referenceNode.view.addSubview(view)
            }
            view.frame = CGRect(origin: CGPoint(x: 7.0, y: 7.0), size: iconSize)
        }

        self.containerNode.frame = CGRect(origin: CGPoint(), size: CGSize(width: 44.0, height: 44.0))
        self.referenceNode.frame = self.containerNode.bounds
    }

    override func calculateSizeThatFits(_ constrainedSize: CGSize) -> CGSize {
        return CGSize(width: 44.0, height: 44.0)
    }
}

final class GiftsFilterHeaderContextReferenceContentSource: ContextReferenceContentSource {
    private let controller: ViewController
    private let sourceView: UIView

    init(controller: ViewController, sourceView: UIView) {
        self.controller = controller
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: UIScreen.main.bounds)
    }
}
