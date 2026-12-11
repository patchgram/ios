import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import PresentationDataUtils
import AccountContext
import ContextUI
import PatchgramLegacyUI

// Patchgram "Grid sending": the gift list a square is filled from.
//
// Deliberately its own screen rather than the store: the store exists to buy something now, with
// premium options, filters and resale beside the gifts. Here the only question is which gift goes in
// this square, so it offers the ordinary gifts and — when the setting is on — the hidden ones, and
// nothing else.
private final class PatchgramGiftPickerReferenceSource: ContextReferenceContentSource {
    private let sourceView: UIView

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: UIScreen.main.bounds, insets: UIEdgeInsets(top: -4.0, left: 0.0, bottom: -4.0, right: 0.0))
    }
}

/// The glass bar's filter button: the menu grows out of the button's own glass, as the profile's
/// gift filter does (`navigationButtonContextContainer`).
private final class PatchgramGiftPickerGlassReferenceSource: ContextReferenceContentSource {
    private let sourceView: UIView

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: UIScreen.main.bounds)
    }
}

/// What the list is narrowed by, and how it is ordered. The two are asked separately and applied
/// together: a kind of gift and an order are different questions, and answering one should not throw
/// away the other.
private enum PatchgramGiftPickerTypeFilter {
    case all
    case limited
    case unlimited
}

private enum PatchgramGiftPickerPriceOrder {
    case natural
    case ascending
    case descending
}

public final class PatchgramGiftPickerController: ViewController {
    private final class Node: ViewControllerTracingNode {
        private weak var controller: PatchgramGiftPickerController?
        private let context: AccountContext
        private var gifts: [StarGift.Gift]
        private var giftsDisposable: Disposable?
        private var presentationData: PresentationData

        private let scrollNode: ASScrollNode
        private var tileViews: [Int: PatchgramGiftFilledTileView] = [:]
        private var validLayout: (ContainerViewLayout, CGFloat)?

        fileprivate var typeFilter: PatchgramGiftPickerTypeFilter = .all
        fileprivate var priceOrder: PatchgramGiftPickerPriceOrder = .natural

        fileprivate var visibleGifts: [StarGift.Gift] {
            return self.gifts.filter { gift in
                // A gift the account may only send so many times stops being offered once the board
                // already holds that many: the sends left are counted against what is composed, not
                // only against what has been sent.
                if let perUserLimit = gift.perUserLimit {
                    let used = self.usedCounts[gift.id] ?? 0
                    if used >= Int(perUserLimit.remains) {
                        return false
                    }
                }
                switch self.typeFilter {
                case .all:
                    break
                case .limited:
                    if gift.availability == nil {
                        return false
                    }
                case .unlimited:
                    if gift.availability != nil {
                        return false
                    }
                }
                return true
            }
            .sorted { lhs, rhs in
                switch self.priceOrder {
                case .natural:
                    return false
                case .ascending:
                    return lhs.price < rhs.price
                case .descending:
                    return lhs.price > rhs.price
                }
            }
        }

        fileprivate func reload() {
            for (_, view) in self.tileViews {
                view.removeFromSuperview()
            }
            self.tileViews.removeAll()
            if let (layout, navigationBarHeight) = self.validLayout {
                self.containerLayoutUpdated(layout: layout, navigationBarHeight: navigationBarHeight, transition: .immediate)
            }
        }

        private let usedCounts: [Int64: Int]

        init(controller: PatchgramGiftPickerController, context: AccountContext, gifts: [StarGift.Gift], usedCounts: [Int64: Int], presentationData: PresentationData) {
            self.usedCounts = usedCounts
            self.controller = controller
            self.context = context
            self.gifts = gifts
            self.presentationData = presentationData
            self.scrollNode = ASScrollNode()

            super.init()

            self.backgroundColor = presentationData.theme.list.blocksBackgroundColor
            self.addSubnode(self.scrollNode)

            self.giftsDisposable = (patchgramGiftGridAvailableGifts(context: context)
            |> deliverOnMainQueue).start(next: { [weak self] gifts in
                guard let self, self.gifts != gifts else {
                    return
                }
                self.gifts = gifts
                self.reload()
            })
        }

        deinit {
            self.giftsDisposable?.dispose()
        }

        func containerLayoutUpdated(layout: ContainerViewLayout, navigationBarHeight: CGFloat, transition: ContainedViewLayoutTransition) {
            self.validLayout = (layout, navigationBarHeight)

            transition.updateFrame(node: self.scrollNode, frame: CGRect(origin: .zero, size: layout.size))

            let topInset = navigationBarHeight + 8.0
            let bottomInset = (layout.intrinsicInsets.bottom + 16.0)
            let gifts = self.visibleGifts
            let contentHeight = PatchgramGiftBoard.contentHeight(itemCount: gifts.count, width: layout.size.width, topInset: topInset, bottomInset: bottomInset)
            self.scrollNode.view.contentSize = CGSize(width: layout.size.width, height: contentHeight)

            for index in 0 ..< gifts.count {
                let frame = PatchgramGiftBoard.tileFrame(index: index, width: layout.size.width, topInset: topInset)
                let tileView: PatchgramGiftFilledTileView
                if let current = self.tileViews[index] {
                    tileView = current
                } else {
                    tileView = PatchgramGiftFilledTileView()
                    self.tileViews[index] = tileView
                    self.scrollNode.view.addSubview(tileView)
                }
                let gift = gifts[index]
                tileView.action = { [weak self] in
                    guard let self, let controller = self.controller else {
                        return
                    }
                    guard let currentGift = self.visibleGifts.first(where: { $0.id == gift.id }) else {
                        return
                    }
                    controller.completion(currentGift)
                }
                tileView.frame = frame
                tileView.update(context: self.context, theme: self.presentationData.theme, strings: self.presentationData.strings, gift: gift, size: frame.size)
            }
        }
    }

    private let context: AccountContext
    private let gifts: [StarGift.Gift]
    private let usedCounts: [Int64: Int]
    fileprivate let completion: (StarGift.Gift) -> Void
    private var presentationData: PresentationData
    /// Old Design's "Filter" text.
    private var patchgramFilterButtonNode: PatchgramNavigationTextButtonNode?
    /// Elsewhere the profile's filter button.
    private var patchgramFilterIconButtonNode: PatchgramGiftFilterHeaderButton?

    public init(context: AccountContext, gifts: [StarGift.Gift], usedCounts: [Int64: Int], completion: @escaping (StarGift.Gift) -> Void) {
        self.context = context
        self.gifts = gifts
        self.usedCounts = usedCounts
        self.completion = completion
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }

        super.init(navigationBarPresentationData: NavigationBarPresentationData(
            theme: NavigationBarTheme(rootControllerTheme: self.presentationData.theme, style: .glass),
            strings: NavigationBarStrings(presentationStrings: self.presentationData.strings)
        ))

        self.isOpaqueWhenInOverlay = true
        self.blocksBackgroundWhenInOverlay = true
        self.automaticallyControlPresentationContextLayout = false
        self._hasGlassStyle = true
        self.statusBar.statusBarStyle = self.presentationData.theme.rootController.statusBarStyle.style

        self.title = patchgramLocalized("Choose a Gift")
        self.navigationItem.backBarButtonItem = UIBarButtonItem(title: patchgramLocalized("Back"), style: .plain, target: nil, action: nil)
        if PatchgramDesign.isLegacyDesignEnabled {
            let filterButtonNode = PatchgramNavigationTextButtonNode(title: patchgramLocalized("Filter"), color: self.presentationData.theme.rootController.navigationBar.accentTextColor, pressed: { [weak self] in
                guard let self, let sourceView = self.patchgramFilterButtonNode?.view else {
                    return
                }
                self.presentFilterMenu(source: .reference(PatchgramGiftPickerReferenceSource(sourceView: sourceView)), gesture: nil)
            })
            self.patchgramFilterButtonNode = filterButtonNode
            self.navigationItem.rightBarButtonItem = UIBarButtonItem(customDisplayNode: filterButtonNode)
        } else {
            let filterButtonNode = PatchgramGiftFilterHeaderButton(theme: self.presentationData.theme)
            filterButtonNode.contextAction = { [weak self] sourceNode, gesture in
                guard let self else {
                    return
                }
                let sourceView = sourceNode.view
                let referenceView: UIView = self.navigationBar?.navigationButtonContextContainer(sourceView: sourceView) ?? sourceView
                self.presentFilterMenu(source: .reference(PatchgramGiftPickerGlassReferenceSource(sourceView: referenceView)), gesture: gesture)
            }
            filterButtonNode.addTarget(self, action: #selector(self.filterIconPressed), forControlEvents: .touchUpInside)
            self.patchgramFilterIconButtonNode = filterButtonNode
            self.navigationItem.rightBarButtonItem = UIBarButtonItem(customDisplayNode: filterButtonNode)
        }
    }

    @objc private func filterIconPressed() {
        guard let filterButtonNode = self.patchgramFilterIconButtonNode else {
            return
        }
        filterButtonNode.contextAction?(filterButtonNode.containerNode, nil)
    }

    private func presentFilterMenu(source: ContextContentSource, gesture: ContextGesture?) {
        guard let node = self.displayNode as? Node else {
            return
        }
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        let checkmark: (Bool) -> (PresentationTheme) -> UIImage? = { isSelected in
            return { theme in
                if isSelected {
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor)
                } else {
                    return UIImage()
                }
            }
        }

        var items: [ContextMenuItem] = []
        items.append(.action(ContextMenuActionItem(text: patchgramLocalized("All Gifts"), icon: checkmark(node.typeFilter == .all), action: { [weak node] _, f in
            f(.default)
            node?.typeFilter = .all
            node?.reload()
        })))
        items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Limited"), icon: checkmark(node.typeFilter == .limited), action: { [weak node] _, f in
            f(.default)
            node?.typeFilter = .limited
            node?.reload()
        })))
        items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Unlimited"), icon: checkmark(node.typeFilter == .unlimited), action: { [weak node] _, f in
            f(.default)
            node?.typeFilter = .unlimited
            node?.reload()
        })))
        items.append(.separator)
        items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Cheapest First"), icon: checkmark(node.priceOrder == .ascending), action: { [weak node] _, f in
            f(.default)
            node?.priceOrder = node?.priceOrder == .ascending ? .natural : .ascending
            node?.reload()
        })))
        items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Most Expensive First"), icon: checkmark(node.priceOrder == .descending), action: { [weak node] _, f in
            f(.default)
            node?.priceOrder = node?.priceOrder == .descending ? .natural : .descending
            node?.reload()
        })))

        let contextController = makeContextController(
            presentationData: presentationData,
            source: source,
            items: .single(ContextController.Items(content: .list(items))),
            gesture: gesture
        )
        self.presentInGlobalOverlay(contextController)
    }

    required public init(coder: NSCoder) {
        preconditionFailure()
    }

    override public func loadDisplayNode() {
        self.displayNode = Node(controller: self, context: self.context, gifts: self.gifts, usedCounts: self.usedCounts, presentationData: self.presentationData)
        self.displayNodeDidLoad()
    }

    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)

        (self.displayNode as! Node).containerLayoutUpdated(layout: layout, navigationBarHeight: self.navigationLayout(layout: layout).navigationFrame.maxY, transition: transition)
    }
}

/// The gifts a square may be filled with: what the store sells, plus the hidden ones when the
/// setting asks for them. Auctions and unique gifts are left out — a grid sends plain gifts, and
/// those two are each a purchase with its own flow.
public func patchgramGiftGridAvailableGifts(context: AccountContext) -> Signal<[StarGift.Gift], NoError> {
    let hiddenGiftsSignal: Signal<[StarGift.Gift], NoError>
    if PatchgramRuntime.showHiddenGifts {
        hiddenGiftsSignal = PatchgramHiddenGiftsConfiguration.gifts
        |> mapToSignal { hiddenItems -> Signal<[StarGift.Gift], NoError> in
            if hiddenItems.isEmpty {
                return .single([])
            } else {
                let emojiIds = Array(Set(hiddenItems.map { $0.emojiId }))
                // No empty first emission here, unlike the store's version of this: the caller takes the
                // first list it is given, and an empty placeholder would win that race every time and
                // leave the hidden gifts out. A timeout keeps a slow resolve from holding the list back.
                return (
                    context.engine.stickers.resolveInlineStickers(fileIds: emojiIds)
                    |> map { filesById -> [StarGift.Gift] in
                        var result: [StarGift.Gift] = []
                        for item in hiddenItems {
                            guard let file = filesById[item.emojiId] else {
                                continue
                            }
                            result.append(StarGift.Gift(id: item.giftId, title: nil, file: file, price: item.price, convertStars: 0, availability: nil, soldOut: nil, flags: StarGift.Gift.Flags(rawValue: 0), upgradeStars: nil, releasedBy: nil, perUserLimit: nil, lockedUntilDate: nil, auctionSlug: nil, auctionGiftsPerRound: nil, auctionStartDate: nil, upgradeVariantsCount: nil, background: nil))
                        }
                        return result
                    }
                )
                |> timeout(4.0, queue: Queue.concurrentDefaultQueue(), alternate: .single([]))
            }
        }
    } else {
        hiddenGiftsSignal = .single([])
    }

    return combineLatest(
        context.engine.payments.cachedStarGifts(),
        hiddenGiftsSignal
    )
    |> map { starGifts, hiddenGifts -> [StarGift.Gift] in
        var result: [StarGift.Gift] = []
        var existingIds = Set<Int64>()
        for gift in starGifts ?? [] {
            if case let .generic(genericGift) = gift, !genericGift.flags.contains(.isAuction) {
                // A limited gift with nothing left cannot be bought, and the resale market is a
                // different purchase entirely — neither belongs in a list of gifts to put in a square.
                if let availability = genericGift.availability, availability.remains == 0 {
                    continue
                }
                if genericGift.soldOut != nil {
                    continue
                }
                result.append(genericGift)
                existingIds.insert(genericGift.id)
            }
        }
        for gift in hiddenGifts where !existingIds.contains(gift.id) {
            result.append(gift)
        }
        return result
    }
}
