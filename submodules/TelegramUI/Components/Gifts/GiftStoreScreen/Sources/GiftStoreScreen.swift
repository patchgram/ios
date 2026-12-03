import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import PresentationDataUtils
import AccountContext
import ComponentFlow
import ViewControllerComponent
import MultilineTextComponent
import MultilineTextWithEntitiesComponent
import BalancedTextComponent
import BundleIconComponent
import Markdown
import TelegramStringFormatting
import PlainButtonComponent
import BlurredBackgroundComponent
import PatchgramDesignCore
import PremiumStarComponent
import TextFormat
import GiftItemComponent
import InAppPurchaseManager
import GiftViewScreen
import UndoUI
import ContextUI
import LottieComponent
import GiftLoadingShimmerView
import EdgeEffect
import GlassBackgroundComponent
import ContextUI
import ItemListUI
import ButtonComponent
import CheckComponent

// Debug builds show the filters whatever the number of listings.
#if DEBUG
private let minimumCountToDisplayFilters = 0
#else
private let minimumCountToDisplayFilters = 18
#endif

private enum PatchgramGiftCartValidationState: Equatable {
    case unchecked
    case checking
    case available
    case priceChanged(previousPrice: CurrencyAmount?)
    case unavailable
    case failed
}

private struct PatchgramGiftCartStoredItem: Equatable {
    var gift: StarGift.UniqueGift
    let addedPrice: CurrencyAmount?
    var validationState: PatchgramGiftCartValidationState
}

private enum PatchgramGiftCartValidationResult: Equatable {
    case available(StarGift.UniqueGift)
    case unavailable
    case failed
}

private final class PatchgramGiftCart {
    private static var accountCarts: [EnginePeer.Id: PatchgramGiftCart] = [:]

    static func cart(for accountId: EnginePeer.Id) -> PatchgramGiftCart {
        if let current = self.accountCarts[accountId] {
            return current
        }
        let cart = PatchgramGiftCart()
        self.accountCarts[accountId] = cart
        return cart
    }

    private var itemsBySlug: [String: PatchgramGiftCartStoredItem] = [:]
    private var orderedSlugs: [String] = []
    private let itemsPromise = ValuePromise<[PatchgramGiftCartStoredItem]>([], ignoreRepeated: true)

    var storedItems: [PatchgramGiftCartStoredItem] {
        return self.orderedSlugs.compactMap { self.itemsBySlug[$0] }
    }

    var items: [StarGift.UniqueGift] {
        return self.storedItems.map(\.gift)
    }

    var signal: Signal<[PatchgramGiftCartStoredItem], NoError> {
        return self.itemsPromise.get()
    }

    func contains(_ gift: StarGift.UniqueGift) -> Bool {
        return self.itemsBySlug[gift.slug] != nil
    }

    @discardableResult
    func toggle(_ gift: StarGift.UniqueGift) -> Bool {
        if self.itemsBySlug.removeValue(forKey: gift.slug) != nil {
            self.orderedSlugs.removeAll(where: { $0 == gift.slug })
            self.publish()
            return false
        } else {
            self.itemsBySlug[gift.slug] = PatchgramGiftCartStoredItem(gift: gift, addedPrice: patchgramGiftCartPrice(gift), validationState: .unchecked)
            self.orderedSlugs.append(gift.slug)
            self.publish()
            return true
        }
    }

    func remove(slug: String) {
        guard self.itemsBySlug.removeValue(forKey: slug) != nil else {
            return
        }
        self.orderedSlugs.removeAll(where: { $0 == slug })
        self.publish()
    }

    func beginValidation() {
        for slug in self.orderedSlugs {
            self.itemsBySlug[slug]?.validationState = .checking
        }
        self.publish()
    }

    func applyValidationResults(_ results: [String: PatchgramGiftCartValidationResult]) {
        for slug in self.orderedSlugs {
            guard var item = self.itemsBySlug[slug], let result = results[slug] else {
                continue
            }
            switch result {
            case let .available(gift):
                item.gift = gift
                if let currentPrice = patchgramGiftCartPrice(gift) {
                    if item.addedPrice != currentPrice {
                        item.validationState = .priceChanged(previousPrice: item.addedPrice)
                    } else {
                        item.validationState = .available
                    }
                } else {
                    item.validationState = .unavailable
                }
            case .unavailable:
                item.validationState = .unavailable
            case .failed:
                item.validationState = .failed
            }
            self.itemsBySlug[slug] = item
        }
        self.publish()
    }

    private func publish() {
        self.itemsPromise.set(self.storedItems)
    }
}

private func patchgramGiftCartPrice(_ gift: StarGift.UniqueGift) -> CurrencyAmount? {
    if gift.resellForTonOnly {
        return gift.resellAmounts?.first(where: { $0.currency == .ton })
    } else {
        return gift.resellAmounts?.first(where: { $0.currency == .stars }) ?? gift.resellAmounts?.first
    }
}

private func patchgramGiftCartPriceText(_ price: CurrencyAmount?, dateTimeFormat: PresentationDateTimeFormat) -> String {
    guard let price else {
        return patchgramLocalized("Unavailable")
    }
    switch price.currency {
    case .stars:
        return "\(formatStarsAmountText(price.amount, dateTimeFormat: dateTimeFormat)) Stars"
    case .ton:
        return "\(formatTonAmountText(price.amount.value, dateTimeFormat: dateTimeFormat, maxDecimalPositions: nil)) GRAM"
    }
}

private struct PatchgramGiftCartTotals {
    var stars: StarsAmount = .zero
    var gram: StarsAmount = .zero
}

private func patchgramGiftCartTotals(_ gifts: [StarGift.UniqueGift]) -> PatchgramGiftCartTotals {
    var result = PatchgramGiftCartTotals()
    for gift in gifts {
        guard let price = patchgramGiftCartPrice(gift) else {
            continue
        }
        switch price.currency {
        case .stars:
            result.stars = result.stars + price.amount
        case .ton:
            result.gram = result.gram + price.amount
        }
    }
    return result
}

private func patchgramGiftCartTotalText(_ gifts: [StarGift.UniqueGift], dateTimeFormat: PresentationDateTimeFormat) -> String {
    let totals = patchgramGiftCartTotals(gifts)

    var values: [String] = []
    if totals.stars != .zero {
        values.append("\(formatStarsAmountText(totals.stars, dateTimeFormat: dateTimeFormat)) Stars")
    }
    if totals.gram != .zero {
        values.append("\(formatTonAmountText(totals.gram.value, dateTimeFormat: dateTimeFormat, maxDecimalPositions: nil)) GRAM")
    }
    return values.isEmpty ? "0 Stars" : values.joined(separator: " + ")
}

private final class PatchgramGiftCartArguments {
    let context: AccountContext
    let remove: (String) -> Void
    let buyAll: () -> Void

    init(context: AccountContext, remove: @escaping (String) -> Void, buyAll: @escaping () -> Void) {
        self.context = context
        self.remove = remove
        self.buyAll = buyAll
    }
}

private final class PatchgramGiftCartListItem: ListViewItem, ItemListItem {
    let context: AccountContext
    let presentationData: ItemListPresentationData
    let gift: StarGift.UniqueGift
    let title: String
    let price: String
    let validationState: PatchgramGiftCartValidationState
    let sectionId: ItemListSectionId
    let action: () -> Void

    init(
        context: AccountContext,
        presentationData: ItemListPresentationData,
        gift: StarGift.UniqueGift,
        title: String,
        price: String,
        validationState: PatchgramGiftCartValidationState,
        sectionId: ItemListSectionId,
        action: @escaping () -> Void
    ) {
        self.context = context
        self.presentationData = presentationData
        self.gift = gift
        self.title = title
        self.price = price
        self.validationState = validationState
        self.sectionId = sectionId
        self.action = action
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = PatchgramGiftCartListItemNode()
            let (layout, apply) = node.asyncLayout()(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
            node.contentSize = layout.contentSize
            node.insets = layout.insets

            Queue.mainQueue().async {
                completion(node, {
                    return (nil, { _ in apply() })
                })
            }
        }
    }

    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            guard let nodeValue = node() as? PatchgramGiftCartListItemNode else {
                return
            }
            let makeLayout = nodeValue.asyncLayout()
            async {
                let (layout, apply) = makeLayout(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
                Queue.mainQueue().async {
                    completion(layout, { _ in apply() })
                }
            }
        }
    }

    var selectable: Bool {
        return false
    }

    func selected(listView: ListView) {
        listView.clearHighlightAnimated(true)
    }
}

private final class PatchgramGiftCartListItemNode: ItemListRevealOptionsItemNode, ItemListItemNode {
    private let backgroundNode: ASDisplayNode
    private let topStripeNode: ASDisplayNode
    private let bottomStripeNode: ASDisplayNode
    private let highlightedBackgroundNode: ASDisplayNode
    private let maskNode: ASImageNode
    private let contentParentNode: ASDisplayNode
    private let contentContainerNode: ASDisplayNode
    private let thumbnailNode: ASDisplayNode
    private let titleNode: TextNode
    private let priceNode: TextNode
    private let activateArea: AccessibilityAreaNode
    private let thumbnail = ComponentView<Empty>()

    private var item: PatchgramGiftCartListItem?

    var tag: ItemListItemTag? {
        return nil
    }

    override var controlsContainer: ASDisplayNode {
        return self.contentParentNode
    }

    override func allowsRevealOptionSelectionOnFullSwipe(initiallyRevealed: Bool) -> Bool {
        return initiallyRevealed
    }

    init() {
        self.backgroundNode = ASDisplayNode()
        self.backgroundNode.isLayerBacked = true
        self.topStripeNode = ASDisplayNode()
        self.topStripeNode.isLayerBacked = true
        self.bottomStripeNode = ASDisplayNode()
        self.bottomStripeNode.isLayerBacked = true
        self.highlightedBackgroundNode = ASDisplayNode()
        self.highlightedBackgroundNode.isLayerBacked = true
        self.maskNode = ASImageNode()

        self.contentParentNode = ASDisplayNode()
        self.contentContainerNode = ASDisplayNode()

        self.thumbnailNode = ASDisplayNode()
        self.titleNode = TextNode()
        self.titleNode.isUserInteractionEnabled = false
        self.titleNode.contentMode = .left
        self.titleNode.contentsScale = UIScreen.main.scale
        self.priceNode = TextNode()
        self.priceNode.isUserInteractionEnabled = false
        self.priceNode.contentMode = .left
        self.priceNode.contentsScale = UIScreen.main.scale

        self.activateArea = AccessibilityAreaNode()

        super.init(layerBacked: false, rotated: false, seeThrough: false)

        self.addSubnode(self.contentParentNode)
        self.contentParentNode.addSubnode(self.contentContainerNode)
        self.contentContainerNode.addSubnode(self.thumbnailNode)
        self.contentContainerNode.addSubnode(self.titleNode)
        self.contentContainerNode.addSubnode(self.priceNode)
        self.addSubnode(self.activateArea)

        self.activateArea.activate = { [weak self] in
            self?.setRevealOptionsOpened(true, animated: true)
            return true
        }
    }

    func asyncLayout() -> (_ item: PatchgramGiftCartListItem, _ params: ListViewItemLayoutParams, _ neighbors: ItemListNeighbors) -> (ListViewItemNodeLayout, () -> Void) {
        let makeTitleLayout = TextNode.asyncLayout(self.titleNode)
        let makePriceLayout = TextNode.asyncLayout(self.priceNode)
        let currentItem = self.item

        return { item, params, neighbors in
            let thumbnailSize = CGSize(width: 52.0, height: 52.0)
            let contentHeight: CGFloat = 72.0
            let thumbnailX = params.leftInset + 16.0
            let textLeftInset = thumbnailX + thumbnailSize.width + 14.0
            let textWidth = max(1.0, params.width - textLeftInset - params.rightInset - 16.0)

            let (titleLayout, titleApply) = makeTitleLayout(TextNodeLayoutArguments(
                attributedString: NSAttributedString(string: item.title, font: Font.regular(item.presentationData.fontSize.itemListBaseFontSize), textColor: item.presentationData.theme.list.itemPrimaryTextColor),
                backgroundColor: nil,
                maximumNumberOfLines: 1,
                truncationType: .end,
                constrainedSize: CGSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude),
                alignment: .natural,
                cutout: nil,
                insets: UIEdgeInsets()
            ))
            let priceColor: UIColor
            switch item.validationState {
            case .priceChanged:
                priceColor = item.presentationData.theme.list.itemAccentColor
            case .unavailable, .failed:
                priceColor = item.presentationData.theme.list.itemDestructiveColor
            default:
                priceColor = item.presentationData.theme.list.itemSecondaryTextColor
            }
            let (priceLayout, priceApply) = makePriceLayout(TextNodeLayoutArguments(
                attributedString: NSAttributedString(string: item.price, font: Font.regular(floor(item.presentationData.fontSize.itemListBaseFontSize * 15.0 / 17.0)), textColor: priceColor),
                backgroundColor: nil,
                maximumNumberOfLines: 1,
                truncationType: .end,
                constrainedSize: CGSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude),
                alignment: .natural,
                cutout: nil,
                insets: UIEdgeInsets()
            ))

            let insets = itemListNeighborsGroupedInsets(neighbors, params)
            let layout = ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: contentHeight), insets: insets)
            let themeUpdated = currentItem?.presentationData.theme !== item.presentationData.theme

            return (layout, { [weak self] in
                guard let self else {
                    return
                }
                self.item = item

                self.contentParentNode.frame = CGRect(origin: .zero, size: layout.contentSize)
                self.contentContainerNode.frame = CGRect(origin: CGPoint(x: self.contentContainerNode.frame.minX, y: 0.0), size: layout.contentSize)

                if themeUpdated {
                    self.backgroundNode.backgroundColor = item.presentationData.theme.list.itemBlocksBackgroundColor
                    self.topStripeNode.backgroundColor = item.presentationData.theme.list.itemBlocksSeparatorColor
                    self.bottomStripeNode.backgroundColor = item.presentationData.theme.list.itemBlocksSeparatorColor
                    self.highlightedBackgroundNode.backgroundColor = item.presentationData.theme.list.itemHighlightedBackgroundColor
                }

                let _ = titleApply()
                let _ = priceApply()

                let thumbnailFrame = CGRect(
                    origin: CGPoint(x: thumbnailX, y: floor((contentHeight - thumbnailSize.height) / 2.0)),
                    size: thumbnailSize
                )
                self.thumbnailNode.frame = thumbnailFrame
                let thumbnailComponentSize = self.thumbnail.update(
                    transition: .immediate,
                    component: AnyComponent(GiftItemComponent(
                        context: item.context,
                        style: .glass,
                        theme: item.presentationData.theme,
                        strings: item.presentationData.strings,
                        peer: nil,
                        subject: .uniqueGift(gift: item.gift, price: nil),
                        mode: .thumbnail,
                        cornerRadius: 12.0
                    )),
                    environment: {},
                    containerSize: thumbnailSize
                )
                if let thumbnailView = self.thumbnail.view {
                    if thumbnailView.superview !== self.thumbnailNode.view {
                        self.thumbnailNode.view.addSubview(thumbnailView)
                    }
                    thumbnailView.frame = CGRect(origin: .zero, size: thumbnailComponentSize)
                }

                let textHeight = titleLayout.size.height + priceLayout.size.height
                let textY = floor((contentHeight - textHeight) / 2.0)
                self.titleNode.frame = CGRect(origin: CGPoint(x: textLeftInset, y: textY), size: titleLayout.size)
                self.priceNode.frame = CGRect(origin: CGPoint(x: textLeftInset, y: self.titleNode.frame.maxY), size: priceLayout.size)

                self.activateArea.frame = CGRect(x: params.leftInset, y: 0.0, width: params.width - params.leftInset - params.rightInset, height: contentHeight)
                self.activateArea.accessibilityLabel = item.title
                self.activateArea.accessibilityValue = item.price
                self.activateArea.accessibilityHint = patchgramLocalized("Swipe left to reveal Remove")
                self.activateArea.accessibilityTraits = []

                if self.backgroundNode.supernode == nil {
                    self.insertSubnode(self.backgroundNode, at: 0)
                }
                if self.topStripeNode.supernode == nil {
                    self.insertSubnode(self.topStripeNode, at: 1)
                }
                if self.bottomStripeNode.supernode == nil {
                    self.insertSubnode(self.bottomStripeNode, at: 2)
                }
                if self.maskNode.supernode == nil {
                    self.insertSubnode(self.maskNode, at: 3)
                }

                let separatorHeight = UIScreenPixel
                let hasCorners = itemListHasRoundedBlockLayout(params)
                var hasTopCorners = false
                var hasBottomCorners = false
                switch neighbors.top {
                case .sameSection(false):
                    self.topStripeNode.isHidden = true
                default:
                    hasTopCorners = true
                    self.topStripeNode.isHidden = hasCorners
                }
                let bottomStripeInset: CGFloat
                let bottomStripeOffset: CGFloat
                switch neighbors.bottom {
                case .sameSection(false):
                    bottomStripeInset = textLeftInset
                    bottomStripeOffset = -separatorHeight
                    self.bottomStripeNode.isHidden = false
                default:
                    bottomStripeInset = 0.0
                    bottomStripeOffset = 0.0
                    hasBottomCorners = true
                    self.bottomStripeNode.isHidden = hasCorners
                }

                self.maskNode.image = hasCorners ? PresentationResourcesItemList.cornersImage(item.presentationData.theme, top: hasTopCorners, bottom: hasBottomCorners, glass: true) : nil
                self.backgroundNode.frame = CGRect(x: 0.0, y: -min(insets.top, separatorHeight), width: params.width, height: contentHeight + min(insets.top, separatorHeight) + min(insets.bottom, separatorHeight))
                self.maskNode.frame = self.backgroundNode.frame.inset(by: UIEdgeInsets(top: 0.0, left: params.leftInset, bottom: 0.0, right: params.rightInset))
                self.topStripeNode.frame = CGRect(x: 0.0, y: -min(insets.top, separatorHeight), width: params.width, height: separatorHeight)
                self.bottomStripeNode.frame = CGRect(x: bottomStripeInset, y: contentHeight + bottomStripeOffset, width: params.width - params.rightInset - bottomStripeInset - 16.0, height: separatorHeight)
                self.highlightedBackgroundNode.frame = self.maskNode.supernode != nil && self.maskNode.image != nil ? self.maskNode.frame : CGRect(x: 0.0, y: -UIScreenPixel, width: params.width, height: contentHeight + UIScreenPixel * 2.0)

                self.updateRevealOptionsSeparatorNodes(
                    top: self.topStripeNode,
                    bottom: self.bottomStripeNode,
                    topIsHidden: self.topStripeNode.isHidden,
                    bottomIsHidden: self.bottomStripeNode.isHidden,
                    topHiddenByPreviousRevealOptions: neighbors.topHasActiveRevealOptions,
                    bottomHiddenByNextRevealOptions: neighbors.bottomHasActiveRevealOptions
                )
                self.updateRevealOptionsHighlightedBackgroundFrame(self.highlightedBackgroundNode, frame: self.highlightedBackgroundNode.frame)
                self.updateLayout(size: layout.contentSize, leftInset: params.leftInset, rightInset: params.rightInset)

                let removeIcon = PresentationResourcesItemList.deleteIconImage(item.presentationData.theme) ?? UIImage()
                self.setRevealOptions((
                    left: [],
                    right: [ItemListRevealOption(
                        key: 0,
                        title: patchgramLocalized("Remove"),
                        icon: .image(image: removeIcon),
                        color: item.presentationData.theme.list.itemDisclosureActions.destructive.fillColor,
                        iconColor: item.presentationData.theme.list.itemDisclosureActions.destructive.foregroundColor,
                        textColor: item.presentationData.theme.list.itemSecondaryTextColor
                    )]
                ))
            })
        }
    }

    override func setHighlighted(_ highlighted: Bool, at point: CGPoint, animated: Bool) {
        super.setHighlighted(highlighted, at: point, animated: animated)

        if highlighted {
            self.highlightedBackgroundNode.alpha = 1.0
            if self.highlightedBackgroundNode.supernode == nil {
                self.insertSubnode(self.highlightedBackgroundNode, aboveSubnode: self.bottomStripeNode)
            }
        } else if self.highlightedBackgroundNode.supernode != nil {
            if animated {
                self.highlightedBackgroundNode.layer.animateAlpha(from: self.highlightedBackgroundNode.alpha, to: 0.0, duration: 0.3, completion: { [weak self] completed in
                    if completed {
                        self?.highlightedBackgroundNode.removeFromSupernode()
                    }
                })
                self.highlightedBackgroundNode.alpha = 0.0
            } else {
                self.highlightedBackgroundNode.removeFromSupernode()
            }
        }
    }

    override func animateInsertion(_ currentTimestamp: Double, duration: Double, options: ListViewItemAnimationOptions) {
        self.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
    }

    override func animateRemoved(_ currentTimestamp: Double, duration: Double) {
        self.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false)
    }

    override func updateRevealOffset(offset: CGFloat, transition: ContainedViewLayoutTransition) {
        super.updateRevealOffset(offset: offset, transition: transition)

        transition.updateFrame(
            node: self.contentContainerNode,
            frame: CGRect(origin: CGPoint(x: offset, y: self.contentContainerNode.frame.minY), size: self.contentContainerNode.bounds.size)
        )
    }

    override func revealOptionsActiveStateUpdated(isActive: Bool, transition: ContainedViewLayoutTransition) {
        super.revealOptionsActiveStateUpdated(isActive: isActive, transition: transition)

        self.updateRevealOptionsHighlightedBackgroundNode(
            self.highlightedBackgroundNode,
            isHighlighted: isActive,
            transition: transition,
            aboveNodes: [self.bottomStripeNode, self.topStripeNode, self.backgroundNode]
        )
    }

    override func revealOptionSelected(_ option: ItemListRevealOption, animated: Bool) {
        self.setRevealOptionsOpened(false, animated: true)
        self.revealOptionsInteractivelyClosed()
        self.item?.action()
    }
}

private enum PatchgramGiftCartActionState: Equatable {
    case checking
    case ready
    case review
}

private final class PatchgramGiftCartBalanceNode: ASDisplayNode {
    private let text = ComponentView<Empty>()
    private var contentSize: CGSize = CGSize(width: 44.0, height: 44.0)

    init(context: AccountContext, stars: StarsAmount?, gram: StarsAmount?, presentationData: PresentationData) {
        super.init()

        let starsText = stars.map {
            formatStarsAmountText($0, dateTimeFormat: presentationData.dateTimeFormat)
        } ?? "—"
        let gramText = gram.map {
            formatTonAmountText($0.value, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: nil)
        } ?? "—"
        let attributedText = parseMarkdownIntoAttributedString(
            "**⭐️\(starsText)**\n**💎\(gramText)**",
            attributes: MarkdownAttributes(
                body: MarkdownAttributeSet(font: Font.regular(12.0), textColor: presentationData.theme.rootController.navigationBar.primaryTextColor),
                bold: MarkdownAttributeSet(font: Font.semibold(12.0), textColor: presentationData.theme.rootController.navigationBar.primaryTextColor),
                link: MarkdownAttributeSet(font: Font.regular(12.0), textColor: presentationData.theme.rootController.navigationBar.primaryTextColor),
                linkAttribute: { _ in nil }
            ),
            textAlignment: .right
        ).mutableCopy() as! NSMutableAttributedString
        let starRange = (attributedText.string as NSString).range(of: "⭐️")
        if starRange.location != NSNotFound {
            attributedText.addAttribute(
                ChatTextInputAttributes.customEmoji,
                value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .stars(tinted: false)),
                range: starRange
            )
            attributedText.addAttribute(.baselineOffset, value: 1.0, range: starRange)
        }
        let gramRange = (attributedText.string as NSString).range(of: "💎")
        if gramRange.location != NSNotFound {
            attributedText.addAttribute(
                ChatTextInputAttributes.customEmoji,
                value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .ton(tinted: false)),
                range: gramRange
            )
            attributedText.addAttribute(.baselineOffset, value: 1.0, range: gramRange)
        }
        let textSize = self.text.update(
            transition: .immediate,
            component: AnyComponent(MultilineTextWithEntitiesComponent(
                context: context,
                animationCache: context.animationCache,
                animationRenderer: context.animationRenderer,
                placeholderColor: .white,
                text: .plain(attributedText),
                horizontalAlignment: .right,
                maximumNumberOfLines: 2,
                lineSpacing: 0.1,
                displaysAsynchronously: false
            )),
            environment: {},
            containerSize: CGSize(width: 180.0, height: 44.0)
        )
        self.contentSize = CGSize(width: textSize.width + 24.0, height: 44.0)
        if let textView = self.text.view {
            textView.isUserInteractionEnabled = false
            textView.frame = CGRect(
                x: 12.0,
                y: floor((self.contentSize.height - textSize.height) * 0.5),
                width: textSize.width,
                height: textSize.height
            )
            self.view.addSubview(textView)
        }
    }

    override func calculateSizeThatFits(_ constrainedSize: CGSize) -> CGSize {
        return self.contentSize
    }
}

private enum PatchgramGiftCartEntry: ItemListNodeEntry {
    case gift(order: Int, item: PatchgramGiftCartStoredItem, title: String, detail: String)
    case total(String)
    case hint
    case buyAll(count: Int, state: PatchgramGiftCartActionState)
    case empty

    var section: ItemListSectionId {
        switch self {
        case .gift, .empty:
            return 0
        case .total, .hint, .buyAll:
            return 1
        }
    }

    var stableId: AnyHashable {
        switch self {
        case let .gift(_, item, _, _):
            return AnyHashable("gift:\(item.gift.slug)")
        case .total:
            return AnyHashable("total")
        case .hint:
            return AnyHashable("hint")
        case .buyAll:
            return AnyHashable("buyAll")
        case .empty:
            return AnyHashable("empty")
        }
    }

    private var order: Int {
        switch self {
        case let .gift(order, _, _, _):
            return order
        case .empty:
            return 0
        case .total:
            return 10_000
        case .hint:
            return 10_001
        case .buyAll:
            return 10_002
        }
    }

    static func <(lhs: PatchgramGiftCartEntry, rhs: PatchgramGiftCartEntry) -> Bool {
        return lhs.order < rhs.order
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramGiftCartArguments
        switch self {
        case let .gift(_, item, title, detail):
            return PatchgramGiftCartListItem(
                context: arguments.context,
                presentationData: presentationData,
                gift: item.gift,
                title: title,
                price: detail,
                validationState: item.validationState,
                sectionId: self.section,
                action: {
                    arguments.remove(item.gift.slug)
                }
            )
        case let .total(value):
            return ItemListDisclosureItem(
                presentationData: presentationData,
                systemStyle: .glass,
                title: patchgramLocalized("Total"),
                titleFont: .bold,
                label: value,
                labelStyle: .detailText,
                sectionId: self.section,
                style: .blocks,
                disclosureStyle: .none,
                action: nil
            )
        case .hint:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Swipe left on a gift to remove it. Prices, availability and both balances are checked again before purchase.")), sectionId: self.section)
        case let .buyAll(count, state):
            let title: String
            let kind: ItemListActionKind
            switch state {
            case .checking:
                title = patchgramLocalized("Checking Listings…")
                kind = .disabled
            case .ready:
                title = patchgramLocalizedFormat("Review & Buy (%@)", "\(count)")
                kind = .generic
            case .review:
                title = patchgramLocalized("Review Changes")
                kind = .generic
            }
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: title, kind: kind, alignment: .center, sectionId: self.section, style: .blocks, action: {
                guard state != .checking else {
                    return
                }
                arguments.buyAll()
            })
        case .empty:
            return ItemListTextItem(presentationData: presentationData, text: .plain(patchgramLocalized("Your gift cart is empty.")), sectionId: self.section)
        }
    }
}

private final class PatchgramGiftCartPurchaseCoordinator {
    private let context: AccountContext
    private let recipientPeerId: EnginePeer.Id
    private let cart: PatchgramGiftCart
    private let resaleGiftsContext: ResaleGiftsContext
    weak var controller: ViewController?

    private let validationDisposable = MetaDisposable()
    private let purchaseDisposable = MetaDisposable()
    private var isValidating = false
    private var isPurchasing = false
    private var isAwaitingConfirmation = false

    init(context: AccountContext, recipientPeerId: EnginePeer.Id, cart: PatchgramGiftCart, resaleGiftsContext: ResaleGiftsContext) {
        self.context = context
        self.recipientPeerId = recipientPeerId
        self.cart = cart
        self.resaleGiftsContext = resaleGiftsContext
    }

    deinit {
        self.validationDisposable.dispose()
        self.purchaseDisposable.dispose()
    }

    func refresh() {
        self.validate(beginPurchase: false)
    }

    func start() {
        guard let controller = self.controller else {
            return
        }
        patchgramConfirmProtectedGiftAction(context: self.context, controller: controller, action: .purchase, completion: { [weak self] in
            self?.validate(beginPurchase: true)
        })
    }

    private func validate(beginPurchase: Bool) {
        guard !self.isValidating, !self.isPurchasing, !self.isAwaitingConfirmation else {
            return
        }
        let items = self.cart.storedItems
        guard !items.isEmpty else {
            return
        }

        self.isValidating = true
        self.cart.beginValidation()
        self.context.starsContext?.load(force: true)
        self.context.tonContext?.load(force: true)

        let signals: [Signal<PatchgramGiftCartValidationResult, NoError>] = items.map { item in
            return self.context.engine.payments.getUniqueStarGift(slug: item.gift.slug)
            |> map { gift -> PatchgramGiftCartValidationResult in
                if patchgramGiftCartPrice(gift) == nil {
                    return .unavailable
                }
                return .available(gift)
            }
            |> `catch` { error -> Signal<PatchgramGiftCartValidationResult, NoError> in
                switch error {
                case .invalidSlug, .alreadyBurned:
                    return .single(.unavailable)
                case .generic:
                    return .single(.failed)
                }
            }
        }

        self.validationDisposable.set((combineLatest(signals)
        |> deliverOnMainQueue).start(next: { [weak self] results in
            guard let self else {
                return
            }
            self.isValidating = false

            var resultsBySlug: [String: PatchgramGiftCartValidationResult] = [:]
            for (index, result) in results.enumerated() {
                resultsBySlug[items[index].gift.slug] = result
            }
            self.cart.applyValidationResults(resultsBySlug)

            if beginPurchase {
                if self.cart.storedItems.contains(where: { $0.validationState == .unchecked || $0.validationState == .checking }) {
                    self.validate(beginPurchase: true)
                } else {
                    self.checkValidatedCart()
                }
            }
        }))
    }

    private func checkValidatedCart() {
        let items = self.cart.storedItems
        let unavailableCount = items.filter { $0.validationState == .unavailable }.count
        let failedCount = items.filter { $0.validationState == .failed }.count
        let priceChangedCount = items.filter {
            if case .priceChanged = $0.validationState {
                return true
            }
            return false
        }.count

        if unavailableCount != 0 || failedCount != 0 {
            var messages: [String] = []
            if unavailableCount != 0 {
                messages.append(unavailableCount == 1 ? patchgramLocalized("1 listing is no longer available.") : patchgramLocalizedFormat("%@ listings are no longer available.", "\(unavailableCount)"))
            }
            if failedCount != 0 {
                messages.append(failedCount == 1 ? patchgramLocalized("1 listing could not be verified.") : patchgramLocalizedFormat("%@ listings could not be verified.", "\(failedCount)"))
            }
            if priceChangedCount != 0 {
                messages.append(priceChangedCount == 1 ? patchgramLocalized("1 price has changed.") : patchgramLocalizedFormat("%@ prices have changed.", "\(priceChangedCount)"))
            }
            messages.append(patchgramLocalized("Review the highlighted items before trying again."))
            self.presentAlert(title: patchgramLocalized("Cart Updated"), text: messages.joined(separator: "\n"))
            return
        }

        let gifts = items.map(\.gift).filter { patchgramGiftCartPrice($0) != nil }
        guard !gifts.isEmpty else {
            self.presentAlert(title: patchgramLocalized("Nothing to Buy"), text: patchgramLocalized("None of the listings in this cart are currently available."))
            return
        }

        self.checkBalances(gifts: gifts, priceChangedCount: priceChangedCount)
    }

    private func checkBalances(gifts: [StarGift.UniqueGift], priceChangedCount: Int) {
        self.isValidating = true
        let balances = combineLatest(
            self.context.engine.payments.getStarsBalance(ton: false),
            self.context.engine.payments.getStarsBalance(ton: true)
        )
        self.validationDisposable.set((balances
        |> deliverOnMainQueue).start(next: { [weak self] starsBalance, gramBalance in
            guard let self else {
                return
            }
            self.isValidating = false
            guard let starsBalance, let gramBalance else {
                self.presentAlert(title: patchgramLocalized("Balance Check Failed"), text: patchgramLocalized("Your Stars or GRAM balance could not be verified. Please try again."))
                return
            }

            let totals = patchgramGiftCartTotals(gifts)
            var missing: [String] = []
            if starsBalance < totals.stars {
                missing.append(patchgramGiftCartPriceText(CurrencyAmount(amount: totals.stars - starsBalance, currency: .stars), dateTimeFormat: self.context.sharedContext.currentPresentationData.with { $0 }.dateTimeFormat))
            }
            if gramBalance < totals.gram {
                missing.append(patchgramGiftCartPriceText(CurrencyAmount(amount: totals.gram - gramBalance, currency: .ton), dateTimeFormat: self.context.sharedContext.currentPresentationData.with { $0 }.dateTimeFormat))
            }
            if !missing.isEmpty {
                self.presentAlert(title: patchgramLocalized("Insufficient Balance"), text: patchgramLocalizedFormat("You need %@ more to complete this purchase.", missing.joined(separator: patchgramLocalized(" and "))))
                return
            }

            self.presentPurchaseConfirmation(gifts: gifts, priceChangedCount: priceChangedCount)
        }))
    }

    private func presentPurchaseConfirmation(gifts: [StarGift.UniqueGift], priceChangedCount: Int) {
        guard let controller = self.controller else {
            return
        }
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        let totalText = patchgramGiftCartTotalText(gifts, dateTimeFormat: presentationData.dateTimeFormat)
        var text = gifts.count == 1 ? patchgramLocalizedFormat("Buy 1 gift for %@?", totalText) : patchgramLocalizedFormat("Buy %@ gifts for %@?", "\(gifts.count)", totalText)
        if priceChangedCount != 0 {
            text += "\n\n" + (priceChangedCount == 1 ? patchgramLocalized("1 listing price was updated. This total uses the latest prices.") : patchgramLocalizedFormat("%@ listing prices were updated. This total uses the latest prices.", "\(priceChangedCount)"))
        }
        text += "\n\n" + patchgramLocalized("Availability and balances were checked just now. Purchases are processed one by one.")

        self.isAwaitingConfirmation = true
        let alertController = textAlertController(
            context: self.context,
            title: patchgramLocalized("Confirm Purchase"),
            text: text,
            actions: [
                TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: { [weak self] in
                    self?.isAwaitingConfirmation = false
                }),
                TextAlertAction(type: .defaultAction, title: patchgramLocalized("Buy All"), action: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.isAwaitingConfirmation = false
                    self.isPurchasing = true
                    self.purchase(gifts: gifts, index: 0)
                })
            ],
            parseMarkdown: false
        )
        controller.present(alertController, in: .window(.root))
    }

    private func purchase(gifts: [StarGift.UniqueGift], index: Int) {
        guard index < gifts.count else {
            self.isPurchasing = false
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            if let navigationController = self.controller?.navigationController as? NavigationController {
                let _ = navigationController.popViewController(animated: true)
                Queue.mainQueue().after(0.3) {
                    if let destination = navigationController.viewControllers.last as? ViewController {
                        destination.present(UndoOverlayController(
                            presentationData: presentationData,
                            content: .succeed(text: patchgramLocalized("Gift cart purchased"), timeout: nil, customUndoText: nil),
                            elevatedLayout: false,
                            action: { _ in false }
                        ), in: .current)
                    }
                }
            }
            self.context.starsContext?.load(force: true)
            self.context.tonContext?.load(force: true)
            return
        }

        let gift = gifts[index]
        guard self.cart.contains(gift) else {
            self.purchase(gifts: gifts, index: index + 1)
            return
        }
        guard let price = patchgramGiftCartPrice(gift) else {
            self.purchase(gifts: gifts, index: index + 1)
            return
        }
        let belongsToCurrentCollection = self.resaleGiftsContext.currentState?.gifts.contains(where: { item in
            if case let .unique(uniqueGift) = item {
                return uniqueGift.slug == gift.slug
            }
            return false
        }) ?? false
        let purchaseSignal: Signal<Never, BuyStarGiftError>
        if belongsToCurrentCollection {
            purchaseSignal = self.resaleGiftsContext.buyStarGift(slug: gift.slug, peerId: self.recipientPeerId, price: price)
        } else {
            purchaseSignal = self.context.engine.payments.buyStarGift(slug: gift.slug, peerId: self.recipientPeerId, price: price)
        }

        self.purchaseDisposable.set((purchaseSignal
        |> deliverOnMainQueue).start(error: { [weak self] error in
            guard let self else {
                return
            }
            self.isPurchasing = false
            switch error {
            case .priceChanged:
                self.presentAlert(title: patchgramLocalized("Price Changed Again"), text: patchgramLocalized("A listing changed while the cart was being purchased. The remaining items will be checked again."))
            case let .serverProvided(text):
                self.presentAlert(title: patchgramLocalized("Purchase Failed"), text: text)
            case .generic, .starGiftResellTooEarly:
                self.presentAlert(title: patchgramLocalized("Listing Unavailable"), text: patchgramLocalized("This listing can no longer be purchased. The remaining items will be checked again."))
            }
            self.refresh()
        }, completed: { [weak self] in
                guard let self else {
                    return
                }
                self.cart.remove(slug: gift.slug)
                self.purchase(gifts: gifts, index: index + 1)
        }))
    }

    private func presentAlert(title: String, text: String) {
        guard let controller = self.controller else {
            return
        }
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        controller.present(textAlertController(
            context: self.context,
            title: title,
            text: text,
            actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})],
            parseMarkdown: false
        ), in: .window(.root))
    }
}

private func patchgramGiftCartController(context: AccountContext, recipientPeerId: EnginePeer.Id, cart: PatchgramGiftCart, resaleGiftsContext: ResaleGiftsContext) -> ViewController {
    let purchaseCoordinator = PatchgramGiftCartPurchaseCoordinator(context: context, recipientPeerId: recipientPeerId, cart: cart, resaleGiftsContext: resaleGiftsContext)
    let arguments = PatchgramGiftCartArguments(
        context: context,
        remove: { slug in
            cart.remove(slug: slug)
        },
        buyAll: {
            purchaseCoordinator.start()
        }
    )

    let starsBalance = context.starsContext?.state ?? .single(nil)
    let gramBalance = context.tonContext?.state ?? .single(nil)
    let balances = combineLatest(starsBalance, gramBalance)
    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, cart.signal, balances)
    |> map { presentationData, storedItems, balances -> (ItemListControllerState, (ItemListNodeState, Any)) in
        var entries: [PatchgramGiftCartEntry] = []
        for (index, item) in storedItems.enumerated() {
            let currentPrice = patchgramGiftCartPrice(item.gift)
            let detail: String
            switch item.validationState {
            case .unchecked, .available:
                detail = patchgramGiftCartPriceText(currentPrice, dateTimeFormat: presentationData.dateTimeFormat)
            case .checking:
                detail = "\(patchgramGiftCartPriceText(currentPrice, dateTimeFormat: presentationData.dateTimeFormat)) · Checking…"
            case let .priceChanged(previousPrice):
                let previousText = patchgramGiftCartPriceText(previousPrice, dateTimeFormat: presentationData.dateTimeFormat)
                let currentText = patchgramGiftCartPriceText(currentPrice, dateTimeFormat: presentationData.dateTimeFormat)
                detail = "\(previousText) → \(currentText) · " + patchgramLocalized("Price changed")
            case .unavailable:
                detail = patchgramLocalized("Listing no longer available")
            case .failed:
                detail = patchgramLocalized("Couldn’t verify listing")
            }
            entries.append(.gift(
                order: index,
                item: item,
                title: "\(item.gift.title) #\(formatCollectibleNumber(item.gift.number, dateTimeFormat: presentationData.dateTimeFormat))",
                detail: detail
            ))
        }
        if storedItems.isEmpty {
            entries.append(.empty)
        } else {
            let purchasableItems = storedItems.filter { item in
                switch item.validationState {
                case .unavailable, .failed:
                    return false
                default:
                    return patchgramGiftCartPrice(item.gift) != nil
                }
            }
            let purchasableGifts = purchasableItems.map(\.gift)
            entries.append(.total(patchgramGiftCartTotalText(purchasableGifts, dateTimeFormat: presentationData.dateTimeFormat)))
            entries.append(.hint)
            let actionState: PatchgramGiftCartActionState
            if storedItems.contains(where: { $0.validationState == .checking }) {
                actionState = .checking
            } else if storedItems.contains(where: { $0.validationState == .unavailable || $0.validationState == .failed }) {
                actionState = .review
            } else {
                actionState = .ready
            }
            entries.append(.buyAll(count: purchasableGifts.count, state: actionState))
        }

        let controllerState = ItemListControllerState(
            presentationData: ItemListPresentationData(presentationData),
            title: .text(patchgramLocalized("Gift Cart")),
            leftNavigationButton: nil,
            rightNavigationButton: ItemListNavigationButton(
                content: .node(PatchgramGiftCartBalanceNode(
                    context: context,
                    stars: balances.0?.balance,
                    gram: balances.1?.balance,
                    presentationData: presentationData
                )),
                style: .regular,
                enabled: true,
                action: {}
            ),
            backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back)
        )
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: true)
        return (controllerState, (listState, arguments))
    }

    let result = ItemListController(context: context, state: signal)
    purchaseCoordinator.controller = result
    Queue.mainQueue().after(0.15) {
        purchaseCoordinator.refresh()
    }
    return result
}

public final class GiftStoreContentComponent: Component {
    let context: AccountContext
    let resaleGiftsContext: ResaleGiftsContext
    let theme: PresentationTheme
    let strings: PresentationStrings
    let dateTimeFormat: PresentationDateTimeFormat
    let safeInsets: UIEdgeInsets
    /// How far the pinned filter row keeps further from the right edge to clear a status island (iPhone Duo's
    /// status corner, `navigationBarTrailingButtonsInset`); 0 elsewhere.
    let trailingControlInset: CGFloat
    let statusBarHeight: CGFloat
    let navigationHeight: CGFloat
    let overNavigationContainer: UIView
    let peerId: EnginePeer.Id
    let gift: StarGift.Gift
    let isPlain: Bool
    let confirmPurchaseImmediately: Bool
    let starsTopUpOptions: Signal<[StarsTopUpOption]?, NoError>?
    let cartSlugs: Set<String>
    let cartContains: (StarGift.UniqueGift) -> Bool
    let toggleCart: (StarGift.UniqueGift) -> Bool
    let openCart: () -> Void
    let scrollToTop: () -> Void
    let controller: () -> ViewController?
    let completion: ((StarGift.UniqueGift) -> Void)?
    
    public init(
        context: AccountContext,
        resaleGiftsContext: ResaleGiftsContext,
        theme: PresentationTheme,
        strings: PresentationStrings,
        dateTimeFormat: PresentationDateTimeFormat,
        safeInsets: UIEdgeInsets,
        trailingControlInset: CGFloat = 0.0,
        statusBarHeight: CGFloat,
        navigationHeight: CGFloat,
        overNavigationContainer: UIView,
        peerId: EnginePeer.Id,
        gift: StarGift.Gift,
        isPlain: Bool,
        confirmPurchaseImmediately: Bool,
        starsTopUpOptions: Signal<[StarsTopUpOption]?, NoError>?,
        cartSlugs: Set<String> = [],
        cartContains: @escaping (StarGift.UniqueGift) -> Bool = { _ in false },
        toggleCart: @escaping (StarGift.UniqueGift) -> Bool = { _ in false },
        openCart: @escaping () -> Void = {},
        scrollToTop: @escaping () -> Void,
        controller: @escaping () -> ViewController?,
        completion: ((StarGift.UniqueGift) -> Void)?
    ) {
        self.context = context
        self.resaleGiftsContext = resaleGiftsContext
        self.theme = theme
        self.strings = strings
        self.dateTimeFormat = dateTimeFormat
        self.safeInsets = safeInsets
        self.trailingControlInset = trailingControlInset
        self.statusBarHeight = statusBarHeight
        self.navigationHeight = navigationHeight
        self.overNavigationContainer = overNavigationContainer
        self.peerId = peerId
        self.gift = gift
        self.isPlain = isPlain
        self.confirmPurchaseImmediately = confirmPurchaseImmediately
        self.starsTopUpOptions = starsTopUpOptions
        self.cartSlugs = cartSlugs
        self.cartContains = cartContains
        self.toggleCart = toggleCart
        self.openCart = openCart
        self.scrollToTop = scrollToTop
        self.controller = controller
        self.completion = completion
    }

    public static func ==(lhs: GiftStoreContentComponent, rhs: GiftStoreContentComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.peerId != rhs.peerId {
            return false
        }
        if lhs.gift != rhs.gift {
            return false
        }
        if lhs.safeInsets != rhs.safeInsets {
            return false
        }
        if lhs.trailingControlInset != rhs.trailingControlInset {
            return false
        }
        if lhs.statusBarHeight != rhs.statusBarHeight {
            return false
        }
        if lhs.navigationHeight != rhs.navigationHeight {
            return false
        }
        if lhs.cartSlugs != rhs.cartSlugs {
            return false
        }
        return true
    }
    
    public final class View: UIView {
        private let loadingView = GiftLoadingShimmerView()
        private let emptyResultsAnimation = ComponentView<Empty>()
        private let emptyResultsTitle = ComponentView<Empty>()
        private let clearFilters = ComponentView<Empty>()
        
        private var giftItems: [AnyHashable: ComponentView<Empty>] = [:]
        private var cartMarkers: [AnyHashable: ComponentView<Empty>] = [:]
        private let filterSelector = ComponentView<Empty>()
        
        private var initialCount: Int32?
        private var showLoading = true
        
        private var selectedFilterId: AnyHashable?
        
        private var starGiftsDisposable: Disposable?
        fileprivate var starGiftsContext: ResaleGiftsContext?
        fileprivate var starGiftsState: ResaleGiftsContext.State?
        
        private var component: GiftStoreContentComponent?
        private(set) weak var state: EmptyComponentState?
        private var environment: EnvironmentType?
        private var isUpdating: Bool = false
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            
            self.addSubview(self.loadingView)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        deinit {
            self.starGiftsDisposable?.dispose()
        }

        // The clear-filters button is pinned to the bottom of the viewport, which lies below
        // self.bounds (= contentHeight) when the filtered grid is short or empty; a superview's
        // bounds gate hit-testing even without clipping the drawing (12.0 avoided this by adding
        // the button straight to the scroll view), so probe the button explicitly.
        override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            if let result = super.hitTest(point, with: event) {
                return result
            }
            if let view = self.clearFilters.view, view.superview === self, !view.isHidden, view.alpha > 0.01, view.frame.contains(point) {
                return view.hitTest(self.convert(point, to: view), with: event)
            }
            return nil
        }

        private var currentGifts: ([StarGift], Set<String>, Set<String>, Set<String>)?
        private var effectiveGifts: [StarGift]? {
            if let gifts = self.starGiftsState?.gifts {
                return gifts
            } else {
                return nil
            }
        }
        
        private var effectiveIsLoading: Bool {
            if self.starGiftsState?.gifts == nil || self.starGiftsState?.dataState == .loading {
                return true
            }
            return false
        }
        
        private var currentBounds: CGRect?
        private var contentHeight: CGFloat = 0.0
        private var shouldShowFilters: Bool {
            return (self.initialCount ?? 0) >= minimumCountToDisplayFilters || !(self.starGiftsState?.filterAttributes.isEmpty ?? true)
        }

        public func updateScrolling(bounds: CGRect, interactive: Bool = false, transition: ComponentTransition) {
            guard let component = self.component else {
                return
            }
            self.currentBounds = bounds
                        
            let availableWidth = bounds.width
            let availableHeight = bounds.height
            
            var topInset = component.navigationHeight + (PatchgramDesign.isLegacyDesignEnabled ? 39.0 : 53.0)
            if !self.shouldShowFilters {
                topInset = component.navigationHeight
            }
                        
            let visibleBounds = bounds.insetBy(dx: 0.0, dy: -10.0)
            if let starGifts = self.effectiveGifts {
                let sideInset: CGFloat = 16.0 + component.safeInsets.left
                // iPhone Duo: the right margin is the right side's own (the side strip), so the third column stays out of
                // the strip. With equal insets this is the old width.
                let rightSideInset: CGFloat = 16.0 + component.safeInsets.right
                
                let optionSpacing: CGFloat = 10.0
                let optionWidth = (availableWidth - sideInset - rightSideInset - optionSpacing * 2.0) / 3.0
                let starsOptionSize = CGSize(width: optionWidth, height: 154.0)
                
                var validIds: [AnyHashable] = []
                var validCartMarkerIds: [AnyHashable] = []
                var itemFrame = CGRect(origin: CGPoint(x: sideInset, y: topInset + 9.0), size: starsOptionSize)
                
                let controller = component.controller
                
                for gift in starGifts {
                    guard case let .unique(uniqueGift) = gift else {
                        continue
                    }
                    var isVisible = false
                    if visibleBounds.intersects(itemFrame) {
                        isVisible = true
                    }
                    
                    if isVisible {
                        let itemId = AnyHashable(gift.id)
                        validIds.append(itemId)
                        
                        var itemTransition = transition
                        let visibleItem: ComponentView<Empty>
                        if let current = self.giftItems[itemId] {
                            visibleItem = current
                        } else {
                            visibleItem = ComponentView()
                            if !transition.animation.isImmediate {
                                itemTransition = .immediate
                            }
                            self.giftItems[itemId] = visibleItem
                        }
                        
                        var ribbon: GiftItemComponent.Ribbon?
                        var ribbonColor: GiftItemComponent.Ribbon.Color = .blue
                        for attribute in uniqueGift.attributes {
                            if case let .backdrop(_, _, innerColor, outerColor, _, _, _) = attribute {
                                ribbonColor = .custom(outerColor, innerColor)
                                break
                            }
                        }
                        ribbon = GiftItemComponent.Ribbon(
                            text: "#\(uniqueGift.number)",
                            font: .monospaced,
                            color: ribbonColor
                        )
                                                
                        let priceString: String
                        if uniqueGift.resellAmounts?.contains(where: { $0.currency == .stars }) != true, let tonAmount = uniqueGift.resellAmounts?.first(where: { $0.currency == .ton }) {
                            // A Fragment lot may be priced in TON alone.
                            priceString = formatTonAmountText(tonAmount.amount.value, dateTimeFormat: component.dateTimeFormat, maxDecimalPositions: nil, formatString: component.strings.Currency_Grams)
                        } else {
                            priceString = "# \(presentationStringsFormattedNumber(uniqueGift.resellAmounts?.first(where: { $0.currency == .stars })?.amount.value ?? 0, component.dateTimeFormat.groupingSeparator))"
                        }
                        let subject: GiftItemComponent.Subject = .uniqueGift(
                            gift: uniqueGift,
                            price: priceString
                        )
                        let _ = visibleItem.update(
                            transition: itemTransition,
                            component: AnyComponent(
                                PlainButtonComponent(
                                    content: AnyComponent(
                                        GiftItemComponent(
                                            context: component.context,
                                            style: .glass,
                                            theme: component.theme,
                                            strings: component.strings,
                                            peer: nil,
                                            subject: subject,
                                            ribbon: ribbon
                                        )
                                    ),
                                    effectAlignment: .center,
                                    action: { [weak self] in
                                        guard let self, let component = self.component else {
                                            return
                                        }
                                        if component.confirmPurchaseImmediately, let starsTopUpOptions = component.starsTopUpOptions {
                                            buyStarGiftImpl(
                                                context: component.context,
                                                recipientPeerId: component.context.account.peerId,
                                                uniqueGift: uniqueGift,
                                                showAttributes: true,
                                                acceptedPrice: nil,
                                                skipConfirmation: false,
                                                starsTopUpOptions: starsTopUpOptions,
                                                buyGift: { [weak self] slug, peerId, price, hideName, text, entities in
                                                    return self?.starGiftsContext?.buyStarGift(slug: slug, peerId: peerId, price: price, hideName: hideName, text: text, entities: entities) ?? .complete()
                                                },
                                                getController: controller,
                                                updateProgress: { _ in },
                                                updateIsBalanceVisible: { _ in },
                                                purchaseSentFromWallet: { [weak self] in
                                                    // Paid with Grams from the wallet, not through the context's
                                                    // buyStarGift: the lot leaves the list here.
                                                    self?.starGiftsContext?.removeStarGift(gift: .unique(uniqueGift))
                                                },
                                                completion: { [weak self] in
                                                    if let self, let component = self.component {
                                                        if uniqueGift.flags.contains(.isOnchainSale) {
                                                            // Bought from the wallet, not through the context's buyStarGift.
                                                            self.starGiftsContext?.removeStarGift(gift: .unique(uniqueGift))
                                                        }
                                                        component.completion?(uniqueGift)
                                                    }
                                                }
                                            )
                                        } else {
                                            if let controller = controller() {
                                                let mainController: ViewController
                                                if let controller = controller as? GiftStoreScreen,
                                                   let parentController = controller.parentController() {
                                                    mainController = parentController
                                                } else {
                                                    mainController = controller
                                                }
                                                
                                                let allSubjects: [GiftViewScreen.Subject] = (self.effectiveGifts ?? []).compactMap { gift in
                                                    if case let .unique(uniqueGift) = gift {
                                                        return .uniqueGift(uniqueGift, component.peerId)
                                                    }
                                                    return nil
                                                }
                                                let index = self.effectiveGifts?.firstIndex(where: { $0 == .unique(uniqueGift) }) ?? 0
                                                
                                                let giftController = GiftViewScreen(
                                                    context: component.context,
                                                    subject: .uniqueGift(uniqueGift, component.peerId),
                                                    allSubjects: allSubjects,
                                                    index: index,
                                                    allSubjectsUpdates: self.starGiftsContext.flatMap { starGiftsContext in
                                                        starGiftsContext.state
                                                        |> map { state -> [GiftViewScreen.Subject] in
                                                            return state.gifts.compactMap { gift in
                                                                if case let .unique(uniqueGift) = gift {
                                                                    return .uniqueGift(uniqueGift, component.peerId)
                                                                }
                                                                return nil
                                                            }
                                                        }
                                                    },
                                                    loadMoreSubjects: { [weak self] in
                                                        self?.starGiftsContext?.loadMore()
                                                    },
                                                    buyGift: { slug, peerId, price, hideName, text, entities in
                                                        return self.starGiftsContext?.buyStarGift(slug: slug, peerId: peerId, price: price, hideName: hideName, text: text, entities: entities) ?? .complete()
                                                    },
                                                    updateResellStars: { _, price in
                                                        return self.starGiftsContext?.updateStarGiftResellPrice(slug: uniqueGift.slug, price: price) ?? .complete()
                                                    },
                                                    cart: PatchgramRuntime.giftCart ? GiftViewScreen.Cart(
                                                        contains: { gift in
                                                            return component.cartContains(gift)
                                                        },
                                                        toggle: { gift in
                                                            return component.toggleCart(gift)
                                                        },
                                                        open: {
                                                            component.openCart()
                                                        }
                                                    ) : nil
                                                )
                                                // Bought from the wallet, not through the context's buyStarGift: the lot
                                                // leaves the list here (the page swipes between gifts, so the one bought
                                                // is the one reported).
                                                giftController.onchainPurchaseSent = { [weak self] boughtGift in
                                                    guard let self else {
                                                        return
                                                    }
                                                    // The list's own copy, by slug: the page may hold a refreshed one, and
                                                    // the context removes by equality.
                                                    let listedGift = self.effectiveGifts?.first(where: { gift in
                                                        if case let .unique(uniqueGift) = gift {
                                                            return uniqueGift.slug == boughtGift.slug
                                                        }
                                                        return false
                                                    })
                                                    self.starGiftsContext?.removeStarGift(gift: listedGift ?? .unique(boughtGift))
                                                }
                                                mainController.push(giftController)
                                            }
                                        }
                                    },
                                    animateAlpha: false
                                )
                            ),
                            environment: {
                            },
                            containerSize: starsOptionSize
                        )
                        if let itemView = visibleItem.view {
                            if itemView.superview == nil {
                                if let _ = self.loadingView.superview {
                                    self.insertSubview(itemView, belowSubview: self.loadingView)
                                } else {
                                    self.addSubview(itemView)
                                }
                            }
                            itemTransition.setFrame(view: itemView, frame: itemFrame)
                        }

                        if PatchgramRuntime.giftCart && component.cartContains(uniqueGift) {
                            validCartMarkerIds.append(itemId)
                            let marker: ComponentView<Empty>
                            if let current = self.cartMarkers[itemId] {
                                marker = current
                            } else {
                                marker = ComponentView()
                                self.cartMarkers[itemId] = marker
                            }
                            let checkTheme = CheckComponent.Theme(
                                backgroundColor: component.theme.list.itemCheckColors.fillColor,
                                strokeColor: component.theme.list.itemCheckColors.foregroundColor,
                                borderColor: component.theme.list.itemCheckColors.strokeColor,
                                overlayBorder: false,
                                hasInset: false,
                                hasShadow: true
                            )
                            let markerSize = marker.update(
                                transition: itemTransition,
                                component: AnyComponent(CheckComponent(theme: checkTheme, size: CGSize(width: 26.0, height: 26.0), selected: true)),
                                environment: {},
                                containerSize: CGSize(width: 26.0, height: 26.0)
                            )
                            if let markerView = marker.view {
                                if markerView.superview == nil {
                                    self.addSubview(markerView)
                                }
                                itemTransition.setFrame(view: markerView, frame: CGRect(origin: CGPoint(x: itemFrame.minX + 7.0, y: itemFrame.minY + 7.0), size: markerSize))
                            }
                        }
                    }
                    itemFrame.origin.x += itemFrame.width + optionSpacing
                    if itemFrame.maxX > availableWidth {
                        itemFrame.origin.x = sideInset
                        itemFrame.origin.y += starsOptionSize.height + optionSpacing
                    }
                }
                
                var removeIds: [AnyHashable] = []
                for (id, item) in self.giftItems {
                    if !validIds.contains(id) {
                        removeIds.append(id)
                        if let itemView = item.view {
                            if !transition.animation.isImmediate {
                                itemView.layer.animateScale(from: 1.0, to: 0.01, duration: 0.25, removeOnCompletion: false)
                                itemView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, removeOnCompletion: false, completion: { _ in
                                    itemView.removeFromSuperview()
                                })
                            } else {
                                itemView.removeFromSuperview()
                            }
                        }
                    }
                }
                for id in removeIds {
                    self.giftItems.removeValue(forKey: id)
                }

                var removeCartMarkerIds: [AnyHashable] = []
                for (id, marker) in self.cartMarkers {
                    if !validCartMarkerIds.contains(id) {
                        marker.view?.removeFromSuperview()
                        removeCartMarkerIds.append(id)
                    }
                }
                for id in removeCartMarkerIds {
                    self.cartMarkers.removeValue(forKey: id)
                }
            }
            
            let fadeTransition = ComponentTransition.easeInOut(duration: 0.25)
            let emptyResultsActionSize = self.clearFilters.update(
                transition: .immediate,
                component: AnyComponent(
                    PlainButtonComponent(
                        content: AnyComponent(
                            MultilineTextComponent(
                                text: .plain(NSAttributedString(string: component.strings.Gift_Store_ClearFilters, font: Font.regular(17.0), textColor: component.theme.list.itemAccentColor)),
                                horizontalAlignment: .center,
                                maximumNumberOfLines: 0
                            )
                        ),
                        effectAlignment: .center,
                        action: { [weak self] in
                            guard let self else {
                                return
                            }
                            self.showLoading = true
                            component.resaleGiftsContext.updateFilterAttributes([])
                            component.scrollToTop()
                        },
                        animateScale: false
                    )
                ),
                environment: {},
                containerSize: CGSize(width: availableWidth - 44.0 * 2.0, height: 100.0)
            )
            
            var showClearFilters = false
            if let filterAttributes = self.starGiftsState?.filterAttributes, !filterAttributes.isEmpty {
                showClearFilters = true
            }
            
            let bottomInset: CGFloat = component.safeInsets.bottom
            
            var emptyResultsActionFrame = CGRect(
                origin: CGPoint(
                    x: floorToScreenPixels((availableWidth - emptyResultsActionSize.width) / 2.0),
                    y: max(self.contentHeight - 70.0, availableHeight - bottomInset - emptyResultsActionSize.height - 16.0)
                ),
                size: emptyResultsActionSize
            )
            
            if let effectiveGifts = self.effectiveGifts, effectiveGifts.isEmpty && self.starGiftsState?.dataState != .loading {
                let emptyAnimationHeight = 148.0
                let visibleHeight = availableHeight
                let emptyAnimationSpacing: CGFloat = 20.0
                let emptyTextSpacing: CGFloat = 18.0
                                                                
                let emptyResultsTitleSize = self.emptyResultsTitle.update(
                    transition: .immediate,
                    component: AnyComponent(
                        MultilineTextComponent(
                            text: .plain(NSAttributedString(string: component.strings.Gift_Store_EmptyResults, font: Font.semibold(17.0), textColor: component.theme.list.itemPrimaryTextColor)),
                            horizontalAlignment: .center
                        )
                    ),
                    environment: {},
                    containerSize: CGSize(width: availableWidth, height: 100.0)
                )
               
                let emptyResultsAnimationSize = self.emptyResultsAnimation.update(
                    transition: .immediate,
                    component: AnyComponent(LottieComponent(
                        content: LottieComponent.AppBundleContent(name: "ChatListNoResults")
                    )),
                    environment: {},
                    containerSize: CGSize(width: emptyAnimationHeight, height: emptyAnimationHeight)
                )
      
                let emptyTotalHeight = emptyAnimationHeight + emptyAnimationSpacing + emptyResultsTitleSize.height + emptyResultsActionSize.height + emptyTextSpacing
                let emptyAnimationY = topInset + floorToScreenPixels((visibleHeight - topInset - bottomInset - emptyTotalHeight) / 2.0)
                
                let emptyResultsAnimationFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableWidth - emptyResultsAnimationSize.width) / 2.0), y: emptyAnimationY), size: emptyResultsAnimationSize)
                
                let emptyResultsTitleFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableWidth - emptyResultsTitleSize.width) / 2.0), y: emptyResultsAnimationFrame.maxY + emptyAnimationSpacing), size: emptyResultsTitleSize)
                
                emptyResultsActionFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableWidth - emptyResultsActionSize.width) / 2.0), y: emptyResultsTitleFrame.maxY + emptyTextSpacing), size: emptyResultsActionSize)
                
                if let view = self.emptyResultsAnimation.view as? LottieComponent.View {
                    if view.superview == nil {
                        view.alpha = 0.0
                        fadeTransition.setAlpha(view: view, alpha: 1.0)
                        self.addSubview(view)
                        view.playOnce()
                    }
                    view.bounds = CGRect(origin: .zero, size: emptyResultsAnimationFrame.size)
                    ComponentTransition.immediate.setPosition(view: view, position: emptyResultsAnimationFrame.center)
                }
                if let view = self.emptyResultsTitle.view {
                    if view.superview == nil {
                        view.alpha = 0.0
                        fadeTransition.setAlpha(view: view, alpha: 1.0)
                        self.addSubview(view)
                    }
                    view.bounds = CGRect(origin: .zero, size: emptyResultsTitleFrame.size)
                    ComponentTransition.immediate.setPosition(view: view, position: emptyResultsTitleFrame.center)
                }
            } else {
                if let view = self.emptyResultsAnimation.view {
                    fadeTransition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                        view.removeFromSuperview()
                    })
                }
                if let view = self.emptyResultsTitle.view {
                    fadeTransition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                        view.removeFromSuperview()
                    })
                }
            }
            
            if showClearFilters {
                if let view = self.clearFilters.view {
                    if view.superview == nil {
                        view.alpha = 0.0
                        fadeTransition.setAlpha(view: view, alpha: 1.0)
                        self.addSubview(view)
                    }
                    view.bounds = CGRect(origin: .zero, size: emptyResultsActionFrame.size)
                    ComponentTransition.immediate.setPosition(view: view, position: emptyResultsActionFrame.center)
                    
                    view.alpha = self.starGiftsState?.attributes.isEmpty == true ? 0.0 : 1.0
                }
            } else {
                if let view = self.clearFilters.view {
                    fadeTransition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                        view.removeFromSuperview()
                    })
                }
            }
            
            let bottomContentOffset = max(0.0, self.contentHeight - bounds.origin.y - bounds.height)
            if interactive, bottomContentOffset < 800.0 {
                self.starGiftsContext?.loadMore()
            }
        }
        
        func updateCurrencyFilter(_ currencyFilter: ResaleGiftsContext.CurrencyFilter) {
            guard let component = self.component else {
                return
            }
            self.showLoading = true
            component.resaleGiftsContext.updateCurrencyFilter(currencyFilter)
            component.scrollToTop()
        }

        func updateFilterAttributes(_ attributes: [ResaleGiftsContext.Attribute]) {
            guard let component = self.component else {
                return
            }
            self.showLoading = true
            component.resaleGiftsContext.updateFilterAttributes(attributes)
            component.scrollToTop()
        }
        
        /// Toggles one listing category. The request names every checked category: Stars and TON together are not the
        /// same as the empty filter, which leaves out the on-chain fixed sales held in wallets (`ton_only` brings them).
        func toggleCurrencyFilter(_ item: ResaleGiftsContext.CurrencyFilter) {
            guard let component = self.component else {
                return
            }
            var filter = displayedCurrencyFilter(component.resaleGiftsContext.currentState?.currencyFilter ?? [])
            if filter.contains(item) {
                filter.remove(item)
            } else {
                filter.insert(item)
            }
            // The empty filter would bring back Stars and TON listings, hidden ones included: the last checked
            // category stays checked.
            if filter.isEmpty {
                return
            }
            self.updateCurrencyFilter(filter)
        }
        
        func openSortContextMenu(sourceView: UIView) {
            guard let component = self.component, let controller = component.controller(), !self.effectiveIsLoading else {
                return
            }
            
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            
            var items: [ContextMenuItem] = []
            items.append(.action(ContextMenuActionItem(text: presentationData.strings.Gift_Store_SortByPrice, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Peer Info/SortValue"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.default)
                guard let self else {
                    return
                }
                self.showLoading = true
                self.starGiftsContext?.updateSorting(.value)
                component.scrollToTop()
            })))
            items.append(.action(ContextMenuActionItem(text: presentationData.strings.Gift_Store_SortByDate, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Peer Info/SortDate"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.default)
                guard let self else {
                    return
                }
                self.showLoading = true
                self.starGiftsContext?.updateSorting(.date)
                component.scrollToTop()
            })))
            items.append(.action(ContextMenuActionItem(text: presentationData.strings.Gift_Store_SortByNumber, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Peer Info/SortNumber"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.default)
                guard let self else {
                    return
                }
                self.showLoading = true
                self.starGiftsContext?.updateSorting(.number)
                component.scrollToTop()
            })))
            
            items.append(.separator)
            let displayedFilter = displayedCurrencyFilter(component.resaleGiftsContext.currentState?.currencyFilter ?? [])
            let offeredFilter = offeredResaleCurrencyFilter(context: component.context, forCrafting: component.resaleGiftsContext.forCrafting, peerId: component.peerId)
            let filterItems: [(ResaleGiftsContext.CurrencyFilter, String)] = [
                (.stars, presentationData.strings.Gift_Store_Filter_Stars),
                (.ton, presentationData.strings.Gift_Store_Filter_Ton),
                (.fragment, presentationData.strings.Gift_Store_Filter_Fragment)
            ].filter { offeredFilter.contains($0.0) }
            for (item, title) in filterItems {
                let isChecked = displayedFilter.contains(item)
                items.append(.action(ContextMenuActionItem(text: title, icon: { theme in
                    return isChecked ? generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor) : UIImage()
                }, action: { [weak self] _, f in
                    f(.default)
                    self?.toggleCurrencyFilter(item)
                })))
            }
            
            let contextController = makeContextController(presentationData: presentationData, source: .reference(GiftStoreReferenceContentSource(controller: controller, sourceView: sourceView)), items: .single(ContextController.Items(content: .list(items))), gesture: nil)
            contextController.dismissed = { [weak self] in
                guard let self else {
                    return
                }
                self.selectedFilterId = nil
                self.state?.updated()
            }
            controller.presentInGlobalOverlay(contextController)
        }
        
        func openModelContextMenu(sourceView: UIView) {
            guard let component = self.component, let controller = self.component?.controller(), !self.effectiveIsLoading else {
                return
            }
                        
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            let searchQueryPromise = ValuePromise<String>("")
            
            let attributes = self.starGiftsState?.attributes ?? []
            let modelAttributes = attributes.filter { attribute in
                if case let .model(_, _, _, crafted) = attribute {
                    if component.resaleGiftsContext.forCrafting && crafted {
                        return false
                    }
                    return true
                } else {
                    return false
                }
            }.sorted(by: { lhs, rhs in
                if case let .model(_, lhsFile, _, _) = lhs, case let .model(_, rhsFile, _, _) = rhs, let lhsCount = self.starGiftsState?.attributeCount[.model(lhsFile.fileId.id)], let rhsCount = self.starGiftsState?.attributeCount[.model(rhsFile.fileId.id)] {
                    return lhsCount > rhsCount
                } else {
                    return false
                }
            })
            
            let currentFilterAttributes = self.starGiftsState?.filterAttributes ?? []
            let selectedModelAttributes = currentFilterAttributes.filter { attribute in
                if case .model = attribute {
                    return true
                } else {
                    return false
                }
            }
            
            var items: [ContextMenuItem] = []
            if modelAttributes.count >= 8 {
                items.append(.custom(SearchContextItem(
                    context: component.context,
                    placeholder: presentationData.strings.Gift_Store_Search,
                    value: "",
                    valueChanged: { value in
                        searchQueryPromise.set(value)
                    }
                ), false))
                items.append(.separator)
            }
            items.append(.custom(GiftAttributeListContextItem(
                context: component.context,
                attributes: modelAttributes,
                selectedAttributes: selectedModelAttributes,
                attributeCount: self.starGiftsState?.attributeCount ?? [:],
                searchQuery: searchQueryPromise.get(),
                attributeSelected: { [weak self] attribute, exclusive in
                    guard let self else {
                        return
                    }
                    var updatedFilterAttributes: [ResaleGiftsContext.Attribute]
                    if exclusive {
                        updatedFilterAttributes = currentFilterAttributes.filter { attribute in
                            if case .model = attribute {
                                return false
                            }
                            return true
                        }
                        updatedFilterAttributes.append(attribute)
                    } else {
                        updatedFilterAttributes = currentFilterAttributes
                        if selectedModelAttributes.contains(attribute) {
                            updatedFilterAttributes.removeAll(where: { $0 == attribute })
                        } else {
                            updatedFilterAttributes.append(attribute)
                        }
                    }
                    self.showLoading = true
                    self.starGiftsContext?.updateFilterAttributes(updatedFilterAttributes)
                    component.scrollToTop()
                },
                selectAll: { [weak self] in
                    guard let self else {
                        return
                    }
                    let updatedFilterAttributes = currentFilterAttributes.filter { attribute in
                        if case .model = attribute {
                            return false
                        }
                        return true
                    }
                    self.showLoading = true
                    self.starGiftsContext?.updateFilterAttributes(updatedFilterAttributes)
                    component.scrollToTop()
                }
            ), false))
            
            let contextController = makeContextController(
                context: component.context,
                presentationData: presentationData,
                source: .reference(GiftStoreReferenceContentSource(controller: controller, sourceView: sourceView)),
                items: .single(ContextController.Items(content: .list(items))),
                gesture: nil
            )
            contextController.dismissed = { [weak self] in
                guard let self else {
                    return
                }
                self.selectedFilterId = nil
                self.state?.updated()
            }
            controller.presentInGlobalOverlay(contextController)
        }
        
        func openBackdropContextMenu(sourceView: UIView) {
            guard let component = self.component, let controller = self.component?.controller(), !self.effectiveIsLoading else {
                return
            }
            
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            let searchQueryPromise = ValuePromise<String>("")
            
            let attributes = self.starGiftsState?.attributes ?? []
            let backdropAttributes = attributes.filter { attribute in
                if case .backdrop = attribute {
                    return true
                } else {
                    return false
                }
            }.sorted(by: { lhs, rhs in
                if case let .backdrop(_, lhsId, _, _, _, _, _) = lhs, case let .backdrop(_, rhsId, _, _, _, _, _) = rhs, let lhsCount = self.starGiftsState?.attributeCount[.backdrop(lhsId)], let rhsCount = self.starGiftsState?.attributeCount[.backdrop(rhsId)] {
                    return lhsCount > rhsCount
                } else {
                    return false
                }
            })
            
            let currentFilterAttributes = self.starGiftsState?.filterAttributes ?? []
            let selectedBackdropAttributes = currentFilterAttributes.filter { attribute in
                if case .backdrop = attribute {
                    return true
                } else {
                    return false
                }
            }
            
            var items: [ContextMenuItem] = []
            if backdropAttributes.count >= 8 {
                items.append(.custom(SearchContextItem(
                    context: component.context,
                    placeholder: presentationData.strings.Gift_Store_Search,
                    value: "",
                    valueChanged: { value in
                        searchQueryPromise.set(value)
                    }
                ), false))
                items.append(.separator)
            }
            items.append(.custom(GiftAttributeListContextItem(
                context: component.context,
                attributes: backdropAttributes,
                selectedAttributes: selectedBackdropAttributes,
                attributeCount: self.starGiftsState?.attributeCount ?? [:],
                searchQuery: searchQueryPromise.get(),
                attributeSelected: { [weak self] attribute, exclusive in
                    guard let self else {
                        return
                    }
                    var updatedFilterAttributes: [ResaleGiftsContext.Attribute]
                    if exclusive {
                        updatedFilterAttributes = currentFilterAttributes.filter { attribute in
                            if case .backdrop = attribute {
                                return false
                            }
                            return true
                        }
                        updatedFilterAttributes.append(attribute)
                    } else {
                        updatedFilterAttributes = currentFilterAttributes
                        if selectedBackdropAttributes.contains(attribute) {
                            updatedFilterAttributes.removeAll(where: { $0 == attribute })
                        } else {
                            updatedFilterAttributes.append(attribute)
                        }
                    }
                    self.showLoading = true
                    self.starGiftsContext?.updateFilterAttributes(updatedFilterAttributes)
                    component.scrollToTop()
                },
                selectAll: { [weak self] in
                    guard let self else {
                        return
                    }
                    let updatedFilterAttributes = currentFilterAttributes.filter { attribute in
                        if case .backdrop = attribute {
                            return false
                        }
                        return true
                    }
                    self.showLoading = true
                    self.starGiftsContext?.updateFilterAttributes(updatedFilterAttributes)
                    component.scrollToTop()
                }
            ), false))
            
            let contextController = makeContextController(
                context: component.context,
                presentationData: presentationData,
                source: .reference(GiftStoreReferenceContentSource(controller: controller, sourceView: sourceView)),
                items: .single(ContextController.Items(content: .list(items))),
                gesture: nil
            )
            contextController.dismissed = { [weak self] in
                guard let self else {
                    return
                }
                self.selectedFilterId = nil
                self.state?.updated()
            }
            controller.presentInGlobalOverlay(contextController)
        }
        
        func openSymbolContextMenu(sourceView: UIView) {
            guard let component = self.component, let controller = self.component?.controller(), !self.effectiveIsLoading else {
                return
            }
            
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            let searchQueryPromise = ValuePromise<String>("")
            
            let attributes = self.starGiftsState?.attributes ?? []
            let patternAttributes = attributes.filter { attribute in
                if case .pattern = attribute {
                    return true
                } else {
                    return false
                }
            }.sorted(by: { lhs, rhs in
                if case let .pattern(_, lhsFile, _) = lhs, case let .pattern(_, rhsFile, _) = rhs, let lhsCount = self.starGiftsState?.attributeCount[.pattern(lhsFile.fileId.id)], let rhsCount = self.starGiftsState?.attributeCount[.pattern(rhsFile.fileId.id)] {
                    return lhsCount > rhsCount
                } else {
                    return false
                }
            })
            
            let currentFilterAttributes = self.starGiftsState?.filterAttributes ?? []
            let selectedPatternAttributes = currentFilterAttributes.filter { attribute in
                if case .pattern = attribute {
                    return true
                } else {
                    return false
                }
            }
            
            var items: [ContextMenuItem] = []
            if patternAttributes.count >= 8 {
                items.append(.custom(SearchContextItem(
                    context: component.context,
                    placeholder: presentationData.strings.Gift_Store_Search,
                    value: "",
                    valueChanged: { value in
                        searchQueryPromise.set(value)
                    }
                ), false))
                items.append(.separator)
            }
            items.append(.custom(GiftAttributeListContextItem(
                context: component.context,
                attributes: patternAttributes,
                selectedAttributes: selectedPatternAttributes,
                attributeCount: self.starGiftsState?.attributeCount ?? [:],
                searchQuery: searchQueryPromise.get(),
                attributeSelected: { [weak self] attribute, exclusive in
                    guard let self else {
                        return
                    }
                    var updatedFilterAttributes: [ResaleGiftsContext.Attribute]
                    if exclusive {
                        updatedFilterAttributes = currentFilterAttributes.filter { attribute in
                            if case .pattern = attribute {
                                return false
                            }
                            return true
                        }
                        updatedFilterAttributes.append(attribute)
                    } else {
                        updatedFilterAttributes = currentFilterAttributes
                        if selectedPatternAttributes.contains(attribute) {
                            updatedFilterAttributes.removeAll(where: { $0 == attribute })
                        } else {
                            updatedFilterAttributes.append(attribute)
                        }
                    }
                    self.showLoading = true
                    self.starGiftsContext?.updateFilterAttributes(updatedFilterAttributes)
                    component.scrollToTop()
                },
                selectAll: { [weak self] in
                    guard let self else {
                        return
                    }
                    let updatedFilterAttributes = currentFilterAttributes.filter { attribute in
                        if case .pattern = attribute {
                            return false
                        }
                        return true
                    }
                    self.showLoading = true
                    self.starGiftsContext?.updateFilterAttributes(updatedFilterAttributes)
                    component.scrollToTop()
                }
            ), false))
            
            let contextController = makeContextController(
                context: component.context,
                presentationData: presentationData,
                source: .reference(GiftStoreReferenceContentSource(controller: controller, sourceView: sourceView)),
                items: .single(ContextController.Items(content: .list(items))),
                gesture: nil
            )
            contextController.dismissed = { [weak self] in
                guard let self else {
                    return
                }
                self.selectedFilterId = nil
                self.state?.updated()
            }
            controller.presentInGlobalOverlay(contextController)
        }
        
        func update(component: GiftStoreContentComponent, availableSize: CGSize, state: State, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            self.isUpdating = true
            defer {
                self.isUpdating = false
            }
            self.state = state
            
            if self.component == nil {
                self.starGiftsContext = component.resaleGiftsContext
                self.starGiftsDisposable = (self.starGiftsContext!.state
                |> deliverOnMainQueue).start(next: { [weak self] state in
                    guard let self else {
                        return
                    }
                    let previousFilterAttributes = self.starGiftsState?.filterAttributes
                    let previousSorting = self.starGiftsState?.sorting
                    let previousDataState = self.starGiftsState?.dataState
                    let previousItems = self.starGiftsState?.gifts
                    self.starGiftsState = state
                    
                    // Loading the next page keeps the list on screen, so no shimmer. A currency filter change goes
                    // straight to `.loading` too, from a state that still has an offset, but with the list emptied.
                    if case .loading = state.dataState, case let .ready(_, nextOffset) = previousDataState, nextOffset != nil, !state.gifts.isEmpty {
                        self.showLoading = false
                    }
                    
                    var transition: ComponentTransition = .immediate
                    if let previousFilterAttributes, previousFilterAttributes != state.filterAttributes {
                        transition = .easeInOut(duration: 0.25)
                    } else if let previousSorting, previousSorting != state.sorting {
                        transition = .easeInOut(duration: 0.25)
                    }
                    
                    if previousItems?.isEmpty == true, case .loading = previousDataState, component.confirmPurchaseImmediately {
                        transition = .spring(duration: 0.3)
                    }
                    
                    if !self.isUpdating {
                        self.state?.updated(transition: transition)
                    }
                })
            }
            self.component = component
            
            if let count = self.starGiftsState?.count, count > 0 {
                if self.initialCount == nil {
                    self.initialCount = count
                }
                // A count with no filters applied is the market's true size. The find-similar entry
                // captures a filtered count first, and Clear Filters then reveals the real one — if
                // it stayed stale, the header would collapse while the filter row keeps drawing.
                if PatchgramDesign.isLegacyDesignEnabled, self.starGiftsState?.filterAttributes.isEmpty == true, let current = self.initialCount, count > current {
                    self.initialCount = count
                }
            }
            
            let isLoading = self.effectiveIsLoading
            if case let .ready(loadMore, nextOffset) = self.starGiftsState?.dataState {
                if loadMore && nextOffset == nil {
                } else {
                    self.showLoading = false
                }
            }
            
            let theme = component.theme
            let strings = component.strings
                                    
            let bottomContentInset: CGFloat = component.cartSlugs.isEmpty ? 56.0 : 124.0
            let sideInset: CGFloat = 16.0 + component.safeInsets.left
            // iPhone Duo: the right side's own margin (the side strip), matching `updateScrolling`.
            let rightSideInset: CGFloat = 16.0 + component.safeInsets.right
                        
            var contentHeight: CGFloat = 0.0
            contentHeight += component.navigationHeight
            
            var topInset: CGFloat = 0.0
            if component.statusBarHeight > 0.0 {
                topInset = component.statusBarHeight - 6.0
            }
            
            let optionSpacing: CGFloat = 10.0
            let optionWidth = (availableSize.width - sideInset - rightSideInset - optionSpacing * 2.0) / 3.0
                         
            var sortingTitle = strings.Gift_Store_Sort_Date
            var sortingIcon: String = "GiftFilterDate"
            var sortingIndex: Int = 0
            if let sorting = self.starGiftsState?.sorting {
                switch sorting {
                case .value:
                    sortingTitle = component.strings.Gift_Store_Sort_Price
                    sortingIcon = "GiftFilterPrice"
                    sortingIndex = 0
                case .date:
                    sortingTitle = component.strings.Gift_Store_Sort_Date
                    sortingIcon = "GiftFilterDate"
                    sortingIndex = 1
                case .number:
                    sortingTitle = component.strings.Gift_Store_Sort_Number
                    sortingIcon = "GiftFilterNumber"
                    sortingIndex = 2
                }
            }
            
            enum FilterItemId: Int32 {
                case sort
                case model
                case backdrop
                case symbol
            }
            
            var filterItems: [FilterSelectorComponent.Item] = []
            filterItems.append(FilterSelectorComponent.Item(
                id: AnyHashable(FilterItemId.sort),
                index: sortingIndex,
                iconName: sortingIcon,
                title: sortingTitle,
                action: { [weak self] view in
                    if let self, !self.effectiveIsLoading {
                        self.selectedFilterId = AnyHashable(FilterItemId.sort)
                        self.openSortContextMenu(sourceView: view)
                        self.state?.updated()
                    }
                }
            ))
            
            var modelTitle = component.strings.Gift_Store_Filter_Model
            var backdropTitle = component.strings.Gift_Store_Filter_Backdrop
            var symbolTitle = component.strings.Gift_Store_Filter_Symbol
            var modelCount: Int32 = 0
            var backdropCount: Int32 = 0
            var symbolCount: Int32 = 0
            if let filterAttributes = self.starGiftsState?.filterAttributes {
                for attribute in filterAttributes {
                    switch attribute {
                    case .model:
                        modelCount += 1
                    case .backdrop:
                        backdropCount += 1
                    case .pattern:
                        symbolCount += 1
                    }
                }
                
                if modelCount > 0 {
                    modelTitle = component.strings.Gift_Store_Filter_Selected_Model(modelCount)
                }
                if backdropCount > 0 {
                    backdropTitle = component.strings.Gift_Store_Filter_Selected_Backdrop(backdropCount)
                }
                if symbolCount > 0 {
                    symbolTitle = component.strings.Gift_Store_Filter_Selected_Symbol(symbolCount)
                }
            }
            
            filterItems.append(FilterSelectorComponent.Item(
                id: AnyHashable(FilterItemId.model),
                index: Int(modelCount),
                title: modelTitle,
                action: { [weak self] view in
                    if let self, !self.effectiveIsLoading {
                        self.selectedFilterId = AnyHashable(FilterItemId.model)
                        self.openModelContextMenu(sourceView: view)
                        self.state?.updated()
                    }
                }
            ))
            filterItems.append(FilterSelectorComponent.Item(
                id: AnyHashable(FilterItemId.backdrop),
                index: Int(backdropCount),
                title: backdropTitle,
                action: { [weak self] view in
                    if let self, !self.effectiveIsLoading {
                        self.selectedFilterId = AnyHashable(FilterItemId.backdrop)
                        self.openBackdropContextMenu(sourceView: view)
                        self.state?.updated()
                    }
                }
            ))
            filterItems.append(FilterSelectorComponent.Item(
                id: AnyHashable(FilterItemId.symbol),
                index: Int(symbolCount),
                title: symbolTitle,
                action: { [weak self] view in
                    if let self, !self.effectiveIsLoading {
                        self.selectedFilterId = AnyHashable(FilterItemId.symbol)
                        self.openSymbolContextMenu(sourceView: view)
                        self.state?.updated()
                    }
                }
            ))
                        
            let loadingTransition: ComponentTransition = .easeInOut(duration: 0.25)
            
            var showingFilters = false
            let filterSize = self.filterSelector.update(
                transition: transition,
                component: AnyComponent(FilterSelectorComponent(
                    context: component.context,
                    theme: theme,
                    items: filterItems,
                    selectedItemId: self.selectedFilterId
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width - 10.0 * 2.0 - component.trailingControlInset, height: 50.0)
            )
            if let filterSelectorView = self.filterSelector.view {
                if filterSelectorView.superview == nil {
                    filterSelectorView.alpha = 0.0
                    component.overNavigationContainer.addSubview(filterSelectorView)
                }
                // Centred on the width left of a status island (iPhone Duo's status corner): the row is pinned in the
                // header beside it. With no island this is the whole width's centre, as before.
                transition.setFrame(view: filterSelectorView, frame: CGRect(origin: CGPoint(x: floor((availableSize.width - component.trailingControlInset - filterSize.width) / 2.0), y: topInset + (PatchgramDesign.isLegacyDesignEnabled ? 56.0 : 60.0 + 18.0)), size: filterSize))
                
                if self.shouldShowFilters {
                    loadingTransition.setAlpha(view: filterSelectorView, alpha: 1.0)
                    showingFilters = true
                }
            }
            
            if let starGifts = self.starGiftsState?.gifts {
                let starsOptionSize = CGSize(width: optionWidth, height: 154.0)
                let optionSpacing: CGFloat = 10.0
                contentHeight += ceil(CGFloat(starGifts.count) / 3.0) * (starsOptionSize.height + optionSpacing)
                contentHeight += -optionSpacing + 66.0
            }
            
            contentHeight += bottomContentInset
            contentHeight += component.safeInsets.bottom
            
            self.contentHeight = contentHeight
                        
            self.updateScrolling(bounds: self.currentBounds ?? .zero, transition: transition)
                        
            let loadingSize = CGSize(width: availableSize.width, height: min(1000.0, availableSize.height))
            if isLoading && self.showLoading {
                self.loadingView.update(size: loadingSize, theme: component.theme, showFilters: !showingFilters, isPlain: component.isPlain, transition: .immediate)
                loadingTransition.setAlpha(view: self.loadingView, alpha: 1.0)
            } else {
                loadingTransition.setAlpha(view: self.loadingView, alpha: 0.0)
            }
            transition.setFrame(view: self.loadingView, frame: CGRect(origin: CGPoint(x: 0.0, y: component.navigationHeight + 10.0), size: loadingSize))
                
            return CGSize(width: availableSize.width, height: contentHeight)
        }
    }
    
    public func makeView() -> View {
        return View()
    }
            
    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

private final class GiftStoreScreenComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment
    
    let context: AccountContext
    let resaleGiftsContext: ResaleGiftsContext
    let overNavigationContainer: UIView
    let peerId: EnginePeer.Id
    let gift: StarGift.Gift
    let cart: PatchgramGiftCart
    
    init(
        context: AccountContext,
        resaleGiftsContext: ResaleGiftsContext,
        overNavigationContainer: UIView,
        peerId: EnginePeer.Id,
        gift: StarGift.Gift,
        cart: PatchgramGiftCart
    ) {
        self.context = context
        self.resaleGiftsContext = resaleGiftsContext
        self.overNavigationContainer = overNavigationContainer
        self.peerId = peerId
        self.gift = gift
        self.cart = cart
    }

    static func ==(lhs: GiftStoreScreenComponent, rhs: GiftStoreScreenComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.peerId != rhs.peerId {
            return false
        }
        if lhs.gift != rhs.gift {
            return false
        }
        return true
    }
    
    private final class ScrollView: UIScrollView {
        override func touchesShouldCancel(in view: UIView) -> Bool {
            return true
        }
    }
     
    final class View: UIView, UIScrollViewDelegate {
        private let scrollView: ScrollView
        
        private let edgeEffectView: EdgeEffectView
        /// 12.0 draws its own blurred bar with a hairline under a transparent navigation bar. The glass
        /// design replaced it with a scroll-edge effect, and that effect renders nothing under Old Design,
        /// which left the title, the back button, the filters and the balance floating over the grid.
        private let topPanel = ComponentView<Empty>()
        private let topSeparator = ComponentView<Empty>()

        private let balance = ComponentView<Empty>()
        private let balanceBackgroundView: GlassContextExtractableContainer
        
        private let title = ComponentView<Empty>()
        private let subtitle = ComponentView<Empty>()
        private let content = ComponentView<Empty>()
        private let cartButton = ComponentView<Empty>()
                
        private var legacyTopPanelAlpha: CGFloat = 0.0
        private var starsStateDisposable: Disposable?
        private var cartDisposable: Disposable?
        /// The Grams balance the corner button shows (`giftGramsBalance`): the wallet plus the Gram earnings available to withdraw.
        private var gramsBalance: Int64?
        
        private var initialCount: Int32?
        private var patchgramLegacyPanelWasExpanded = false
        
        private var component: GiftStoreScreenComponent?
        private(set) weak var state: EmptyComponentState?
        private var environment: EnvironmentType?
        private var isUpdating: Bool = false
        
        override init(frame: CGRect) {
            self.balanceBackgroundView = GlassContextExtractableContainer()
            self.balanceBackgroundView.morphsIntoContextMenu = true
            
            self.scrollView = ScrollView()
            self.scrollView.showsVerticalScrollIndicator = true
            self.scrollView.showsHorizontalScrollIndicator = false
            self.scrollView.scrollsToTop = false
            self.scrollView.delaysContentTouches = false
            self.scrollView.canCancelContentTouches = true
            self.scrollView.contentInsetAdjustmentBehavior = .never
            if #available(iOS 13.0, *) {
                self.scrollView.automaticallyAdjustsScrollIndicatorInsets = false
            }
            self.scrollView.alwaysBounceVertical = true
                        
            self.edgeEffectView = EdgeEffectView()
            
            super.init(frame: frame)
            
            self.scrollView.delegate = self
            self.addSubview(self.scrollView)
            
            self.addSubview(self.edgeEffectView)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        deinit {
            self.starsStateDisposable?.dispose()
            self.cartDisposable?.dispose()
        }

        func scrollToTop() {
            self.scrollView.setContentOffset(CGPoint(), animated: true)
        }

        func applyFilterAttributes(_ attributes: [ResaleGiftsContext.Attribute]) {
            if let contentView = self.content.view as? GiftStoreContentComponent.View {
                contentView.updateFilterAttributes(attributes)
            }
            self.scrollToTop()
        }
        
        var nextScrollTransition: ComponentTransition?
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            self.updateScrolling(bounds: scrollView.bounds, interactive: !self.isUpdating, transition: self.nextScrollTransition ?? .immediate)
        }
        
        private func updateScrolling(bounds: CGRect, interactive: Bool = false, transition: ComponentTransition) {
            if let contentView = self.content.view as? GiftStoreContentComponent.View {
                contentView.updateScrolling(bounds: bounds, interactive: interactive, transition: transition)
            }

            if PatchgramDesign.isLegacyDesignEnabled {
                // 12.0 fades its bar in over the first 20pt of scroll, so at rest the header sits on the
                // page and only gains a ground once content passes behind it.
                let alpha = min(20.0, max(0.0, bounds.origin.y + self.scrollView.contentInset.top)) / 20.0
                if self.legacyTopPanelAlpha != alpha {
                    self.legacyTopPanelAlpha = alpha
                    self.topPanel.view?.alpha = alpha
                    self.topSeparator.view?.alpha = alpha
                }
                // The panel's height only recomputes in update(), and after Clear Filters nothing
                // else triggers one until some unrelated threshold fires — so a scroll begun right
                // after the tap ran under a stale, collapsed panel. Absorb the refreshed unfiltered
                // count here and request the one update that grows the panel.
                if let contentView = self.content.view as? GiftStoreContentComponent.View, let giftsState = contentView.starGiftsState, giftsState.filterAttributes.isEmpty, let count = giftsState.count, count > (self.initialCount ?? 0) {
                    self.initialCount = count
                    if self.isUpdating {
                        // Changing the scroll view's geometry can invoke its delegate during a
                        // component update. Apply the refreshed panel height after that update ends.
                        Queue.mainQueue().async { [weak self] in
                            self?.state?.updated(transition: .immediate)
                        }
                    } else {
                        self.state?.updated(transition: .immediate)
                    }
                }
            }
            
        }
        
        func presentBalanceMenu() {
            guard let component = self.component, let starsContext = component.context.starsContext, let controller = self.environment?.controller() else {
                return
            }
            let tonBalance = self.gramsBalance ?? 0
            if tonBalance == 0 {
                let starsController = component.context.sharedContext.makeStarsTransactionsScreen(context: component.context, starsContext: starsContext)
                controller.push(starsController)
                return
            }
            
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
                
            let sourceView = self.balanceBackgroundView
            
            let items: Signal<[ContextMenuItem], NoError> = combineLatest(
                queue: Queue.mainQueue(),
                starsContext.state,
                giftGramsBalance(context: component.context)
            )
            |> take(1)
            |> map { [weak self] starsState, tonBalance -> [ContextMenuItem] in
                let starsBalance = starsState?.balance ?? .zero
                
                var items: [ContextMenuItem] = []
                
                items.append(.action(ContextMenuActionItem(
                    text: presentationData.strings.Gift_Store_Balance_MyStars,
                    textLayout: .secondLineWithValue(formatStarsAmountText(starsBalance, dateTimeFormat: presentationData.dateTimeFormat)),
                    icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Stars"), color: theme.contextMenu.primaryColor) },
                    action: { [weak self] _, f in
                        f(.dismissWithoutContent)
                        guard let self, let component = self.component, let environment = self.environment else {
                            return
                        }
                        Queue.mainQueue().after(0.3) {
                            let controller = component.context.sharedContext.makeStarsTransactionsScreen(context: component.context, starsContext: starsContext)
                            environment.controller()?.push(controller)
                        }
                    }
                )))
                
                items.append(.action(ContextMenuActionItem(
                    text: presentationData.strings.Gift_Store_Balance_MyTon,
                    textLayout: .secondLineWithValue(formatTonAmountText(tonBalance, dateTimeFormat: presentationData.dateTimeFormat)),
                    icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Ton"), color: theme.contextMenu.primaryColor) },
                    action: { [weak self] _, f in
                        f(.dismissWithoutContent)
                        guard let self, let component = self.component, let environment = self.environment else {
                            return
                        }
                        Queue.mainQueue().after(0.3) {
                            let controller = component.context.sharedContext.makeWalletScreen(context: component.context, opensCollectibles: false)
                            environment.controller()?.push(controller)
                        }
                    }
                )))
                
                return items
            }

            let contextController = makeContextController(presentationData: presentationData, source: .reference(GiftStoreReferenceContentSource(controller: controller, sourceView: sourceView)), items: items |> map { ContextController.Items(content: .list($0)) }, gesture: nil)
            controller.presentInGlobalOverlay(contextController)
        }

        func openCart() {
            guard PatchgramRuntime.giftCart, let component = self.component, let controller = self.environment?.controller(), !component.cart.items.isEmpty else {
                return
            }
            controller.push(patchgramGiftCartController(context: component.context, recipientPeerId: component.peerId, cart: component.cart, resaleGiftsContext: component.resaleGiftsContext))
        }
                
        func update(component: GiftStoreScreenComponent, availableSize: CGSize, state: State, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            self.isUpdating = true
            defer {
                self.isUpdating = false
            }
            
            let environment = environment[EnvironmentType.self].value
            let themeUpdated = self.environment?.theme !== environment.theme
            self.environment = environment
            self.state = state
            
            if self.component == nil {
                self.starsStateDisposable = (giftGramsBalance(context: component.context)
                |> deliverOnMainQueue).start(next: { [weak self] gramsBalance in
                    guard let self else {
                        return
                    }
                    self.gramsBalance = gramsBalance
                    if !self.isUpdating {
                        self.state?.updated()
                    }
                })
            }
            if self.component == nil {
                self.cartDisposable = (component.cart.signal
                |> deliverOnMainQueue).start(next: { [weak self] _ in
                    guard let self, !self.isUpdating else {
                        return
                    }
                    self.state?.updated(transition: .spring(duration: 0.3))
                })
            }
            self.component = component
                        
            let theme = environment.theme
            let strings = environment.strings
            
            if themeUpdated {
                self.backgroundColor = environment.theme.list.blocksBackgroundColor
            }
                        
            // The title and the subtitle centre in the band between the side insets, as a navigation bar's title
            // does (the insets differ beside iPhone Duo's strip; with equal insets this is the full width's centre).
            let headerSideInset: CGFloat = 24.0 + environment.safeInsets.left
            let headerRightSideInset: CGFloat = 24.0 + environment.safeInsets.right
                        
            // 12.0's header stack is 14pt shorter, and its title sits level with the back button rather
            // than 15pt below it, hanging out of a 44pt bar.
            var topPanelHeight = environment.navigationHeight + (PatchgramDesign.isLegacyDesignEnabled ? 39.0 : 53.0)
            if let initialCount = self.initialCount, initialCount < minimumCountToDisplayFilters {
                // Entered through "find similar", the first count arrives already filtered, so it
                // undercounts the market — but active filter attributes keep the filter row visible
                // (the content side's shouldShowFilters), and collapsing the panel here would leave
                // that row hanging below the header, over the grid.
                if PatchgramDesign.isLegacyDesignEnabled && !(component.resaleGiftsContext.currentState?.filterAttributes.isEmpty ?? true) {
                } else {
                    topPanelHeight = environment.navigationHeight
                }
            }
            
            let edgeEffectHeight: CGFloat = topPanelHeight + 8.0
            let edgeEffectFrame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: availableSize.width, height: edgeEffectHeight))
            transition.setFrame(view: self.edgeEffectView, frame: edgeEffectFrame)
            self.edgeEffectView.update(content: environment.theme.list.blocksBackgroundColor, blur: true, rect: edgeEffectFrame, edge: .top, edgeSize: min(30, edgeEffectFrame.height), transition: transition)

            if PatchgramDesign.isLegacyDesignEnabled {
                let topPanelSize = self.topPanel.update(
                    transition: transition,
                    component: AnyComponent(BlurredBackgroundComponent(color: environment.theme.rootController.navigationBar.blurredBackgroundColor)),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width, height: topPanelHeight)
                )
                let _ = self.topSeparator.update(
                    transition: transition,
                    component: AnyComponent(Rectangle(color: environment.theme.rootController.navigationBar.separatorColor)),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width, height: UIScreenPixel)
                )
                if let topPanelView = self.topPanel.view {
                    if topPanelView.superview == nil {
                        // Beneath the title, the filters and the balance, all of which live in this container.
                        component.overNavigationContainer.insertSubview(topPanelView, at: 0)
                    }
                    transition.setFrame(view: topPanelView, frame: CGRect(origin: .zero, size: topPanelSize))
                    topPanelView.alpha = self.legacyTopPanelAlpha
                }
                if let topSeparatorView = self.topSeparator.view {
                    if topSeparatorView.superview == nil {
                        component.overNavigationContainer.insertSubview(topSeparatorView, aboveSubview: self.topPanel.view ?? topSeparatorView)
                    }
                    transition.setFrame(view: topSeparatorView, frame: CGRect(origin: CGPoint(x: 0.0, y: topPanelSize.height), size: CGSize(width: availableSize.width, height: UIScreenPixel)))
                    topSeparatorView.alpha = self.legacyTopPanelAlpha
                }
            }
                              
            
            let balanceSize = self.balance.update(
                transition: .immediate,
                component: AnyComponent(
                    BalanceComponent(
                        context: component.context,
                        theme: environment.theme,
                        action: { [weak self] in
                            guard let self else {
                                return
                            }
                            self.presentBalanceMenu()
                        }
                    )
                ),
                environment: {},
                containerSize: availableSize
            )
            let balanceFrame = CGRect(origin: .zero, size: balanceSize)
            if let balanceView = self.balance.view {
                if balanceView.superview == nil {
                    self.balanceBackgroundView.contentView.addSubview(balanceView)
                }
                balanceView.frame = balanceFrame

                // The glass layout assumes a 60pt navigation bar; Old Design's is 44, and the hardcoded
                // difference put the balance above the bar, over the status bar. Centre it in whatever
                // bar is actually there instead.
                let balanceOriginY: CGFloat
                if PatchgramDesign.isLegacyDesignEnabled {
                    balanceOriginY = environment.statusBarHeight + floor(((environment.navigationHeight - environment.statusBarHeight) - balanceSize.height) / 2.0)
                } else {
                    balanceOriginY = environment.navigationHeight - 60.0 + 2.0 + floor((60.0 - 44.0) * 0.5)
                }
                let balanceBackgroundFrame = CGRect(origin: CGPoint(x: availableSize.width - environment.safeInsets.right - environment.navigationBarTrailingButtonsInset - 16.0 - balanceSize.width, y: balanceOriginY), size: balanceSize)

                transition.setFrame(view: self.balanceBackgroundView, frame: balanceBackgroundFrame)
                // 12.0 has no plate behind the balance, and the flat fill the glass one falls back to is
                // all but invisible over the page anyway.
                self.balanceBackgroundView.update(size: balanceBackgroundFrame.size, cornerRadius: balanceBackgroundFrame.height * 0.5, isDark: environment.theme.overallDarkAppearance, tintColor: .init(kind: PatchgramDesign.isLegacyDesignEnabled ? .clear : .panel), isInteractive: !PatchgramDesign.isLegacyDesignEnabled, transition: transition)
            }
            if self.balanceBackgroundView.superview == nil {
                component.overNavigationContainer.addSubview(self.balanceBackgroundView)
            }
            
            var topInset: CGFloat = 0.0
            if environment.statusBarHeight > 0.0 {
                topInset = environment.statusBarHeight - 6.0
            }
            
            let titleSize = self.title.update(
                transition: transition,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: component.gift.title ?? "Gift", font: Font.semibold(17.0), textColor: theme.rootController.navigationBar.primaryTextColor)),
                    horizontalAlignment: .center
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width - headerSideInset - headerRightSideInset, height: 100.0)
            )
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    component.overNavigationContainer.addSubview(titleView)
                }
                transition.setFrame(view: titleView, frame: CGRect(origin: CGPoint(x: floor((availableSize.width - titleSize.width + environment.safeInsets.left - environment.safeInsets.right) / 2.0), y: topInset + (PatchgramDesign.isLegacyDesignEnabled ? 10.0 : 22.0)), size: titleSize))
            }
                            
            let controller = environment.controller
            self.content.parentState = state
            let contentSize = self.content.update(
                transition: transition,
                component: AnyComponent(
                    GiftStoreContentComponent(
                        context: component.context,
                        resaleGiftsContext: component.resaleGiftsContext,
                        theme: theme,
                        strings: strings,
                        dateTimeFormat: environment.dateTimeFormat,
                        safeInsets: environment.safeInsets,
                        trailingControlInset: environment.navigationBarTrailingButtonsInset,
                        statusBarHeight: environment.statusBarHeight,
                        navigationHeight: environment.navigationHeight,
                        overNavigationContainer: component.overNavigationContainer,
                        peerId: component.peerId,
                        gift: component.gift,
                        isPlain: false,
                        confirmPurchaseImmediately: false,
                        starsTopUpOptions: nil,
                        cartSlugs: Set(component.cart.items.map(\.slug)),
                        cartContains: { gift in
                            return component.cart.contains(gift)
                        },
                        toggleCart: { gift in
                            return component.cart.toggle(gift)
                        },
                        openCart: { [weak self] in
                            self?.openCart()
                        },
                        scrollToTop: { [weak self] in
                            self?.scrollToTop()
                        },
                        controller: {
                            return controller()
                        },
                        completion: nil
                    )
                ),
                environment: {
                },
                containerSize: CGSize(width: availableSize.width, height: .greatestFiniteMagnitude)
            )
            let contentFrame = CGRect(origin: .zero, size: contentSize)
            if let contentView = self.content.view {
                if contentView.superview == nil {
                    self.scrollView.addSubview(contentView)
                }
                transition.setFrame(view: contentView, frame: contentFrame)
            }
            

            let effectiveCount: Int32
            if let contentView = self.content.view as? GiftStoreContentComponent.View, let starGiftsState = contentView.starGiftsState, let count = starGiftsState.count, count > 0 || self.initialCount != nil {
                if self.initialCount == nil {
                    self.initialCount = count
                }
                if PatchgramDesign.isLegacyDesignEnabled, starGiftsState.filterAttributes.isEmpty, count > 0, let current = self.initialCount, count > current {
                    self.initialCount = count
                }
                effectiveCount = Int32(count)
            } else if let resale = component.gift.availability?.resale {
                effectiveCount = Int32(resale)
            } else {
                effectiveCount = 0
            }
            
            let subtitleSize = self.subtitle.update(
                transition: transition,
                component: AnyComponent(BalancedTextComponent(
                    text: .plain(NSAttributedString(string: effectiveCount == 0 ? environment.strings.Gift_Store_ForResaleNoResults :  environment.strings.Gift_Store_ForResale(effectiveCount), font: Font.regular(13.0), textColor: theme.rootController.navigationBar.secondaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 1
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width - headerSideInset - headerRightSideInset, height: 100.0)
            )
            let subtitleFrame = CGRect(origin: CGPoint(x: floor((availableSize.width - subtitleSize.width + environment.safeInsets.left - environment.safeInsets.right) / 2.0), y: topInset + (PatchgramDesign.isLegacyDesignEnabled ? 31.0 : 43.0)), size: subtitleSize)
            if let subtitleView = self.subtitle.view {
                if subtitleView.superview == nil {
                    component.overNavigationContainer.addSubview(subtitleView)
                }
                transition.setFrame(view: subtitleView, frame: subtitleFrame)
            }
            
            if PatchgramRuntime.giftCart && !component.cart.items.isEmpty {
                let cartStoredItems = component.cart.storedItems
                let cartItemsForTotal = cartStoredItems.compactMap { item -> StarGift.UniqueGift? in
                    switch item.validationState {
                    case .unavailable, .failed:
                        return nil
                    default:
                        return item.gift
                    }
                }
                let cartTitle = patchgramLocalized("Cart") + " · \(cartStoredItems.count) · \(patchgramGiftCartTotalText(cartItemsForTotal, dateTimeFormat: environment.dateTimeFormat))"
                let cartButtonSize = self.cartButton.update(
                    transition: transition,
                    component: AnyComponent(ButtonComponent(
                        background: ButtonComponent.Background(
                            style: .actualGlass,
                            color: theme.list.itemCheckColors.fillColor,
                            foreground: theme.list.itemCheckColors.foregroundColor,
                            pressedColor: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.9),
                            cornerRadius: 26.0
                        ),
                        content: AnyComponentWithIdentity(
                            id: AnyHashable(cartTitle),
                            component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: cartTitle, font: Font.semibold(16.0), textColor: theme.list.itemCheckColors.foregroundColor, paragraphAlignment: .center))))
                        ),
                        action: { [weak self] in
                            self?.openCart()
                        }
                    )),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width - environment.safeInsets.left - environment.safeInsets.right - 32.0, height: 52.0)
                )
                if let cartButtonView = self.cartButton.view {
                    if cartButtonView.superview == nil {
                        self.addSubview(cartButtonView)
                    }
                    transition.setFrame(view: cartButtonView, frame: CGRect(
                        origin: CGPoint(x: environment.safeInsets.left + 16.0, y: availableSize.height - environment.safeInsets.bottom - cartButtonSize.height - 10.0),
                        size: cartButtonSize
                    ))
                }
            } else if let cartButtonView = self.cartButton.view, cartButtonView.superview != nil {
                transition.setAlpha(view: cartButtonView, alpha: 0.0, completion: { _ in
                    cartButtonView.removeFromSuperview()
                    cartButtonView.alpha = 1.0
                })
            }
            
            let previousBounds = self.scrollView.bounds
            
            if self.scrollView.frame != CGRect(origin: CGPoint(), size: availableSize) {
                self.scrollView.frame = CGRect(origin: CGPoint(), size: availableSize)
            }
            if self.scrollView.contentSize != contentSize {
                if contentSize.height < self.scrollView.contentSize.height, !transition.animation.isImmediate {
                    self.nextScrollTransition = transition
                }
                self.scrollView.contentSize = contentSize
                self.nextScrollTransition = nil
            }
            let scrollInsets = UIEdgeInsets(top: topPanelHeight, left: 0.0, bottom: 0.0, right: 0.0)
            if self.scrollView.verticalScrollIndicatorInsets != scrollInsets {
                self.scrollView.verticalScrollIndicatorInsets = scrollInsets
            }
                        
            if !previousBounds.isEmpty, !transition.animation.isImmediate {
                let bounds = self.scrollView.bounds
                if bounds.maxY != previousBounds.maxY {
                    let offsetY = previousBounds.maxY - bounds.maxY
                    transition.animateBoundsOrigin(view: self.scrollView, from: CGPoint(x: 0.0, y: offsetY), to: CGPoint(), additive: true)
                }
            }
                        
            self.updateScrolling(bounds: self.scrollView.bounds, transition: transition)
                        
            return availableSize
        }
    }
    
    func makeView() -> View {
        return View()
    }
            
    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

public class GiftStoreScreen: ViewControllerComponentContainer, GiftStoreScreenProtocol {
    private let context: AccountContext
    
    private let overNavigationContainer: UIView
    private let cart: PatchgramGiftCart
    
    public var parentController: () -> ViewController? = {
        return nil
    }

    public func applySimilarFilters(_ attributes: [ResaleGiftsContext.Attribute]) {
        guard let componentView = self.node.hostView.componentView as? GiftStoreScreenComponent.View else {
            return
        }
        componentView.applyFilterAttributes(attributes)
    }
    
    public init(
        context: AccountContext,
        peerId: EnginePeer.Id,
        gift: StarGift.Gift,
        initialFilterAttributes: [ResaleGiftsContext.Attribute] = []
    ) {
        self.context = context
        self.overNavigationContainer = SparseContainerView()
        self.cart = PatchgramGiftCart.cart(for: context.account.peerId)
        
        let initialCurrencyFilter = initialResaleCurrencyFilter(context: context, peerId: peerId)
        let resaleGiftsContext = ResaleGiftsContext(account: self.context.account, giftId: gift.id, forCrafting: false, initialFilterAttributes: initialFilterAttributes, currencyFilter: initialCurrencyFilter, onchainFixedSalesOnly: false, ownListingsExcluded: peerId != context.account.peerId)
        
        super.init(context: context, component: GiftStoreScreenComponent(
            context: context,
            resaleGiftsContext: resaleGiftsContext,
            overNavigationContainer: self.overNavigationContainer,
            peerId: peerId,
            gift: gift,
            cart: self.cart
        ), navigationBarAppearance: .transparent, theme: .default, updatedPresentationData: nil)
        
        self.navigationItem.backBarButtonItem = UIBarButtonItem(title: self.context.sharedContext.currentPresentationData.with { $0 }.strings.Common_Back, style: .plain, target: nil, action: nil)
        
        self.scrollToTop = { [weak self] in
            guard let self, let componentView = self.node.hostView.componentView as? GiftStoreScreenComponent.View else {
                return
            }
            componentView.scrollToTop()
        }
        
        if let navigationBar = self.navigationBar {
            navigationBar.customOverBackgroundContentView.insertSubview(self.overNavigationContainer, at: 0)
        }
    }
    
    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
    }
    
    /// iPhone Duo, folded portrait: the status corner as a status island, so the resale grid spans the full width and
    /// back, balance and the filter row stay in the header clear of the corner.
    override public var laysOutSideStripAsStatusIsland: Bool {
        return true
    }

    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
    }
}

private extension StarGift {
    var id: String {
        switch self {
        case let .generic(gift):
            return "\(gift.id)"
        case let .unique(gift):
            return gift.slug
        }
    }
}

private final class GiftStoreReferenceContentSource: ContextReferenceContentSource {
    private let controller: ViewController
    private let sourceView: UIView
    
    let forceDisplayBelowKeyboard = true
    
    init(controller: ViewController, sourceView: UIView) {
        self.controller = controller
        self.sourceView = sourceView
    }
    
    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}

/// The listing categories the catalog's filter menu offers: Stars and TON unless the app config hides them
/// (`stargifts_stars_resale`, `stargifts_ton_resale`), Fragment with `stargifts_fragment_resale_enabled`. Crafting
/// offers Stars and TON only, whatever the config. Fragment lots are bought into the user's own wallet only, so a gift
/// for someone else (`peerId` not the user) never offers them either; the on-chain fixed sales, which can be bought
/// for someone else, come with TON.
private func offeredResaleCurrencyFilter(context: AccountContext, forCrafting: Bool, peerId: EnginePeer.Id) -> ResaleGiftsContext.CurrencyFilter {
    if forCrafting {
        return [.stars, .ton]
    }
    let allowsFragment = peerId == context.account.peerId
    let configuration = StarsSubscriptionConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
    var result: ResaleGiftsContext.CurrencyFilter = []
    if configuration.starGiftStarsResaleFilter != .hidden {
        result.insert(.stars)
    }
    if configuration.starGiftTonResaleFilter != .hidden {
        result.insert(.ton)
    }
    if configuration.starGiftFragmentResaleEnabled && allowsFragment {
        result.insert(.fragment)
    }
    return result
}

/// The filter the catalog opens with: Stars and TON when the config makes them `default`, Fragment when it is enabled.
/// With none of them, every offered category, so the catalog never opens empty; with nothing offered, the server
/// default (the empty filter).
private func initialResaleCurrencyFilter(context: AccountContext, peerId: EnginePeer.Id) -> ResaleGiftsContext.CurrencyFilter {
    let allowsFragment = peerId == context.account.peerId
    let configuration = StarsSubscriptionConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
    var result: ResaleGiftsContext.CurrencyFilter = []
    if configuration.starGiftStarsResaleFilter == .default {
        result.insert(.stars)
    }
    if configuration.starGiftTonResaleFilter == .default {
        result.insert(.ton)
    }
    if configuration.starGiftFragmentResaleEnabled && allowsFragment {
        result.insert(.fragment)
    }
    if result.isEmpty {
        result = offeredResaleCurrencyFilter(context: context, forCrafting: false, peerId: peerId)
    }
    // Stars and TON stay explicit in the request: the empty filter is not the same list (measured 2026-11-18, it
    // leaves out the on-chain fixed sales held in wallets, which `ton_only` brings).
    return result
}

/// The categories a filter shows checked. The empty filter (nothing offered by the config) is the server default,
/// which shows as Stars and TON.
private func displayedCurrencyFilter(_ filter: ResaleGiftsContext.CurrencyFilter) -> ResaleGiftsContext.CurrencyFilter {
    return filter.isEmpty ? [.stars, .ton] : filter
}
