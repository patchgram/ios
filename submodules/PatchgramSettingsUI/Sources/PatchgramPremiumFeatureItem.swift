import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import ItemListUI

/// A self-contained feature card: both labels wrap and its height follows the user's text size.
final class PatchgramPremiumFeatureItem: ListViewItem, ItemListItem {
    let presentationData: ItemListPresentationData
    let title: String
    let subtitle: String
    let symbolName: String
    let action: (() -> Void)?
    let sectionId: ItemListSectionId
    let isAlwaysPlain = true
    let tag: ItemListItemTag? = nil
    var selectable: Bool { return self.action != nil }

    init(presentationData: ItemListPresentationData, title: String, subtitle: String, symbolName: String, sectionId: ItemListSectionId, action: (() -> Void)?) {
        self.presentationData = presentationData
        self.title = title
        self.subtitle = subtitle
        self.symbolName = symbolName
        self.sectionId = sectionId
        self.action = action
    }

    func selected(listView: ListView) {
        listView.clearHighlightAnimated(true)
        self.action?()
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = PatchgramPremiumFeatureItemNode()
            let (layout, apply) = node.asyncLayout()(self, params)
            node.contentSize = layout.contentSize
            node.insets = layout.insets
            Queue.mainQueue().async {
                completion(node, { (nil, { _ in apply() }) })
            }
        }
    }

    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            guard let node = node() as? PatchgramPremiumFeatureItemNode else { return }
            let makeLayout = node.asyncLayout()
            async {
                let (layout, apply) = makeLayout(self, params)
                Queue.mainQueue().async {
                    completion(layout, { _ in apply() })
                }
            }
        }
    }
}

private final class PatchgramPremiumFeatureItemNode: ListViewItemNode {

    // A row shown or hidden under a switch fades like the stock ItemList rows. Without these the row stayed
    // opaque until the list removed it, while the rows below slid up over it.
    override func animateInsertion(_ currentTimestamp: Double, duration: Double, options: ListViewItemAnimationOptions) {
        self.layer.allowsGroupOpacity = true
        self.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.4, completion: { [weak self] _ in
            self?.layer.allowsGroupOpacity = false
        })
    }

    override func animateRemoved(_ currentTimestamp: Double, duration: Double) {
        self.layer.allowsGroupOpacity = true
        self.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false)
    }
    private let backgroundNode = ASDisplayNode()
    private let iconNode = ASImageNode()
    private let titleNode = TextNode()
    private let subtitleNode = TextNode()
    private let arrowNode = ASImageNode()
    private var item: PatchgramPremiumFeatureItem?

    init() {
        super.init(layerBacked: false)
        for node in [self.backgroundNode, self.iconNode, self.titleNode, self.subtitleNode, self.arrowNode] {
            node.isUserInteractionEnabled = false
            self.addSubnode(node)
        }
        self.backgroundNode.cornerRadius = 12.0
        self.iconNode.contentMode = .scaleAspectFit
        self.iconNode.displaysAsynchronously = false
        self.arrowNode.contentMode = .scaleAspectFit
        self.arrowNode.displaysAsynchronously = false
        self.isAccessibilityElement = true
    }

    override func accessibilityActivate() -> Bool {
        guard let action = self.item?.action else { return false }
        action()
        return true
    }

    override func setHighlighted(_ highlighted: Bool, at point: CGPoint, animated: Bool) {
        guard let item = self.item else { return }
        self.backgroundNode.backgroundColor = highlighted && item.action != nil ? item.presentationData.theme.list.itemHighlightedBackgroundColor : item.presentationData.theme.list.itemBlocksBackgroundColor
    }

    func asyncLayout() -> (PatchgramPremiumFeatureItem, ListViewItemLayoutParams) -> (ListViewItemNodeLayout, () -> Void) {
        let makeTitle = TextNode.asyncLayout(self.titleNode)
        let makeSubtitle = TextNode.asyncLayout(self.subtitleNode)
        return { [weak self] item, params in
            // List layout already includes the standard block margins and safe area.
            let left = params.leftInset
            let right = params.rightInset
            let cardWidth = params.width - left - right
            let textX: CGFloat = 60.0
            let textWidth = max(1.0, cardWidth - textX - 34.0)
            let fontSize = item.presentationData.fontSize.itemListBaseFontSize
            let (titleLayout, titleApply) = makeTitle(TextNodeLayoutArguments(attributedString: NSAttributedString(string: item.title, font: Font.semibold(fontSize), textColor: item.presentationData.theme.list.itemPrimaryTextColor), backgroundColor: nil, maximumNumberOfLines: 0, truncationType: .end, constrainedSize: CGSize(width: textWidth, height: .greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
            let (subtitleLayout, subtitleApply) = makeSubtitle(TextNodeLayoutArguments(attributedString: NSAttributedString(string: item.subtitle, font: Font.regular(fontSize - 1.0), textColor: item.presentationData.theme.list.itemSecondaryTextColor), backgroundColor: nil, maximumNumberOfLines: 0, truncationType: .end, constrainedSize: CGSize(width: textWidth, height: .greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
            let height = max(60.0, 20.0 + titleLayout.size.height + 3.0 + subtitleLayout.size.height)
            let layout = ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: height), insets: UIEdgeInsets(top: 0, left: 0, bottom: 8, right: 0))
            return (layout, {
                guard let self else { return }
                self.item = item
                let _ = titleApply()
                let _ = subtitleApply()
                self.backgroundNode.frame = CGRect(x: left, y: 0, width: cardWidth, height: height)
                self.backgroundNode.backgroundColor = item.presentationData.theme.list.itemBlocksBackgroundColor
                self.iconNode.image = UIImage(systemName: item.symbolName, withConfiguration: UIImage.SymbolConfiguration(pointSize: 21.0, weight: .semibold)).flatMap { generateTintedImage(image: $0, color: item.presentationData.theme.list.itemPrimaryTextColor) }
                self.iconNode.frame = CGRect(x: left + 21, y: 15, width: 22, height: 22)
                self.titleNode.frame = CGRect(origin: CGPoint(x: left + textX, y: 10), size: titleLayout.size)
                self.subtitleNode.frame = CGRect(origin: CGPoint(x: left + textX, y: 13 + titleLayout.size.height), size: subtitleLayout.size)
                self.arrowNode.image = UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12.0, weight: .semibold)).flatMap { generateTintedImage(image: $0, color: item.presentationData.theme.list.itemSecondaryTextColor) }
                self.arrowNode.frame = CGRect(x: left + cardWidth - 24, y: floor((height - 14) / 2), width: 8, height: 14)
                self.arrowNode.isHidden = item.action == nil
                self.accessibilityLabel = item.title + ". " + item.subtitle
                self.accessibilityTraits = item.action == nil ? [.staticText] : [.button]
            })
        }
    }
}
