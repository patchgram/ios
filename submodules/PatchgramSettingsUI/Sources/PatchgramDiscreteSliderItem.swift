import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramPresentationData
import ItemListUI
import PresentationDataUtils
import ComponentFlow
import SliderComponent
import PatchgramDesignCore

/// The discrete slider the storage screens use: the scale written across the top of the row and the
/// track under it, with a mark at every position. The labels are the whole label — there is no title
/// beside them and no value repeated on the right, because the scale already says both.
final class PatchgramDiscreteSliderItem: ListViewItem, ItemListItem {
    let theme: PresentationTheme
    let systemStyle: ItemListSystemStyle
    let titles: [String]
    let index: Int
    let sectionId: ItemListSectionId
    let updated: (Int) -> Void
    let tag: ItemListItemTag? = nil

    init(theme: PresentationTheme, systemStyle: ItemListSystemStyle = .glass, titles: [String], index: Int, sectionId: ItemListSectionId, updated: @escaping (Int) -> Void) {
        self.theme = theme
        self.systemStyle = systemStyle.patchgramResolved
        self.titles = titles
        self.index = index
        self.sectionId = sectionId
        self.updated = updated
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = PatchgramDiscreteSliderItemNode()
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
            if let nodeValue = node() as? PatchgramDiscreteSliderItemNode {
                let makeLayout = nodeValue.asyncLayout()
                async {
                    let (layout, apply) = makeLayout(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
                    Queue.mainQueue().async {
                        completion(layout, { _ in apply() })
                    }
                }
            }
        }
    }
}

final class PatchgramDiscreteSliderItemNode: ListViewItemNode, ItemListItemNode {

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
    private let backgroundNode: ASDisplayNode
    private let topStripeNode: ASDisplayNode
    private let bottomStripeNode: ASDisplayNode
    private let maskNode: ASImageNode
    private let slider = ComponentView<Empty>()
    private var markNodes: [ImmediateTextNode] = []

    private var item: PatchgramDiscreteSliderItem?
    // The index last handed to `updated`: a drag reports every point it passes, and each report is a
    // settings write and a list rebuild, so only a change of index is reported.
    private var lastReportedIndex: Int?

    var tag: ItemListItemTag? { return nil }

    init() {
        self.backgroundNode = ASDisplayNode()
        self.backgroundNode.isLayerBacked = true
        self.topStripeNode = ASDisplayNode()
        self.topStripeNode.isLayerBacked = true
        self.bottomStripeNode = ASDisplayNode()
        self.bottomStripeNode.isLayerBacked = true
        self.maskNode = ASImageNode()

        super.init(layerBacked: false)
    }

    // Highlights the label of `index` at once, rather than when the settings write comes back as a
    // rebuild. The font does not change with the selection, so the labels keep their frames.
    private func applyDisplayedIndex(_ index: Int) {
        guard let item = self.item, self.markNodes.count == item.titles.count else {
            return
        }
        for i in 0 ..< item.titles.count {
            self.markNodes[i].attributedText = NSAttributedString(string: item.titles[i], font: Font.regular(13.0), textColor: i == index ? item.theme.list.itemPrimaryTextColor : item.theme.list.itemSecondaryTextColor)
            let _ = self.markNodes[i].updateLayout(CGSize(width: self.bounds.width > 0.0 ? self.bounds.width : 10000.0, height: 20.0))
        }
    }

    func asyncLayout() -> (_ item: PatchgramDiscreteSliderItem, _ params: ListViewItemLayoutParams, _ neighbors: ItemListNeighbors) -> (ListViewItemNodeLayout, () -> Void) {
        return { item, params, neighbors in
            let leftInset: CGFloat = 16.0 + params.leftInset
            let index = max(0, min(item.titles.count - 1, item.index))

            // The scale sits above the track, so the row is a line of labels and a slider under it.
            let contentSize = CGSize(width: params.width, height: 78.0)
            let insets = itemListNeighborsGroupedInsets(neighbors, params)
            let separatorHeight = UIScreenPixel
            let layout = ListViewItemNodeLayout(contentSize: contentSize, insets: insets)
            let layoutSize = layout.size

            return (layout, { [weak self] in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.item = item

                strongSelf.backgroundNode.backgroundColor = item.theme.list.itemBlocksBackgroundColor
                strongSelf.topStripeNode.backgroundColor = item.theme.list.itemBlocksSeparatorColor
                strongSelf.bottomStripeNode.backgroundColor = item.theme.list.itemBlocksSeparatorColor
                if strongSelf.backgroundNode.supernode == nil {
                    strongSelf.insertSubnode(strongSelf.backgroundNode, at: 0)
                }
                if strongSelf.topStripeNode.supernode == nil {
                    strongSelf.insertSubnode(strongSelf.topStripeNode, at: 1)
                }
                if strongSelf.bottomStripeNode.supernode == nil {
                    strongSelf.insertSubnode(strongSelf.bottomStripeNode, at: 2)
                }
                if strongSelf.maskNode.supernode == nil {
                    strongSelf.insertSubnode(strongSelf.maskNode, at: 3)
                }

                let hasCorners = itemListHasRoundedBlockLayout(params)
                var hasTopCorners = false
                var hasBottomCorners = false
                switch neighbors.top {
                case .sameSection(false):
                    strongSelf.topStripeNode.isHidden = true
                default:
                    hasTopCorners = true
                    strongSelf.topStripeNode.isHidden = hasCorners
                }
                switch neighbors.bottom {
                case .sameSection(false):
                    strongSelf.bottomStripeNode.isHidden = false
                default:
                    hasBottomCorners = true
                    strongSelf.bottomStripeNode.isHidden = hasCorners
                }
                strongSelf.maskNode.image = hasCorners ? PresentationResourcesItemList.cornersImage(item.theme, top: hasTopCorners, bottom: hasBottomCorners, glass: item.systemStyle == .glass) : nil
                strongSelf.backgroundNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: params.width, height: contentSize.height + min(insets.top, separatorHeight) + min(insets.bottom, separatorHeight)))
                strongSelf.maskNode.frame = strongSelf.backgroundNode.frame.inset(by: UIEdgeInsets(top: 0.0, left: params.leftInset, bottom: 0.0, right: params.rightInset))
                strongSelf.topStripeNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: layoutSize.width, height: separatorHeight))
                strongSelf.bottomStripeNode.frame = CGRect(origin: CGPoint(x: 0.0, y: contentSize.height), size: CGSize(width: layoutSize.width, height: separatorHeight))

                if strongSelf.lastReportedIndex == index {
                    strongSelf.lastReportedIndex = nil
                }

                let sliderSize = strongSelf.slider.update(
                    transition: .immediate,
                    component: AnyComponent(
                        SliderComponent(
                            content: .discrete(.init(
                                valueCount: max(1, item.titles.count),
                                value: index,
                                markPositions: true,
                                valueUpdated: { [weak self] newValue in
                                    guard let self, let item = self.item else {
                                        return
                                    }
                                    let newIndex = max(0, min(item.titles.count - 1, newValue))
                                    if newIndex != (self.lastReportedIndex ?? item.index) {
                                        self.lastReportedIndex = newIndex
                                        self.applyDisplayedIndex(newIndex)
                                        item.updated(newIndex)
                                    }
                                }
                            )),
                            useNative: true,
                            trackBackgroundColor: item.theme.list.itemSwitchColors.frameColor,
                            trackForegroundColor: item.theme.list.itemAccentColor
                        )
                    ),
                    environment: {},
                    containerSize: CGSize(width: params.width - params.leftInset - params.rightInset - 15.0 * 2.0, height: 44.0)
                )
                // Centred between the insets it is sized to (they differ beside iPhone Duo's strip).
                let sliderFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((params.width - sliderSize.width + params.leftInset - params.rightInset) / 2.0), y: 30.0), size: sliderSize)
                if let sliderView = strongSelf.slider.view {
                    if sliderView.superview == nil {
                        strongSelf.view.addSubview(sliderView)
                    }
                    sliderView.frame = sliderFrame
                }

                // The scale under the track. The ends are pulled inside the row rather than centred
                // on their marks, which would hang the first and last label off the edge.
                while strongSelf.markNodes.count > item.titles.count {
                    strongSelf.markNodes.removeLast().removeFromSupernode()
                }
                while strongSelf.markNodes.count < item.titles.count {
                    let markNode = ImmediateTextNode()
                    markNode.displaysAsynchronously = false
                    markNode.isUserInteractionEnabled = false
                    strongSelf.addSubnode(markNode)
                    strongSelf.markNodes.append(markNode)
                }
                if item.titles.count > 1 {
                    let markInset: CGFloat = 8.0
                    let trackWidth = max(1.0, sliderFrame.width - markInset * 2.0)
                    let step = trackWidth / CGFloat(item.titles.count - 1)
                    for i in 0 ..< item.titles.count {
                        let markNode = strongSelf.markNodes[i]
                        markNode.attributedText = NSAttributedString(string: item.titles[i], font: Font.regular(13.0), textColor: i == index ? item.theme.list.itemPrimaryTextColor : item.theme.list.itemSecondaryTextColor)
                        let markSize = markNode.updateLayout(CGSize(width: params.width, height: 20.0))
                        var markX = sliderFrame.minX + markInset + CGFloat(i) * step - markSize.width / 2.0
                        markX = max(leftInset, min(params.width - params.rightInset - 16.0 - markSize.width, markX))
                        markNode.frame = CGRect(origin: CGPoint(x: markX, y: 12.0), size: markSize)
                    }
                } else {
                    for markNode in strongSelf.markNodes {
                        markNode.attributedText = nil
                    }
                }
                if let lastReportedIndex = strongSelf.lastReportedIndex {
                    strongSelf.applyDisplayedIndex(lastReportedIndex)
                }
            })
        }
    }
}
