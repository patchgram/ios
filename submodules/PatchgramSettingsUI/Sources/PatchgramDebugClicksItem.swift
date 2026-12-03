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

// Patchgram: a discrete slider row for the debug-activation click count (2...10), modelled on
// `AutodownloadDataUsagePickerItem`. The slider sits on top; the tick labels sit below with the
// selected value emphasised.
final class PatchgramDebugClicksItem: ListViewItem, ItemListItem {
    static let values: [Int] = Array(2 ... 10)

    let theme: PresentationTheme
    let systemStyle: ItemListSystemStyle
    let value: Int
    let sectionId: ItemListSectionId
    let updated: (Int) -> Void
    let tag: ItemListItemTag?

    init(theme: PresentationTheme, systemStyle: ItemListSystemStyle = .legacy, value: Int, sectionId: ItemListSectionId, updated: @escaping (Int) -> Void, tag: ItemListItemTag? = nil) {
        self.theme = theme
        self.systemStyle = systemStyle.patchgramResolved
        self.value = value
        self.sectionId = sectionId
        self.updated = updated
        self.tag = tag
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = PatchgramDebugClicksItemNode()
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
            if let nodeValue = node() as? PatchgramDebugClicksItemNode {
                let makeLayout = nodeValue.asyncLayout()
                async {
                    let (layout, apply) = makeLayout(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
                    Queue.mainQueue().async {
                        completion(layout, { _ in
                            apply()
                        })
                    }
                }
            }
        }
    }
}

private final class PatchgramDebugClicksItemNode: ListViewItemNode, ItemListItemNode {
    private let backgroundNode: ASDisplayNode
    private let topStripeNode: ASDisplayNode
    private let bottomStripeNode: ASDisplayNode
    private let maskNode: ASImageNode

    private var textNodes: [TextNode]
    private let slider = ComponentView<Empty>()

    private var item: PatchgramDebugClicksItem?
    // The value last handed to `updated`: only a change of value is reported while dragging.
    private var lastReportedValue: Int?
    private var labelLayout: (params: ListViewItemLayoutParams, sliderFrame: CGRect)?

    var tag: ItemListItemTag? {
        return self.item?.tag
    }

    init() {
        self.backgroundNode = ASDisplayNode()
        self.backgroundNode.isLayerBacked = true
        self.topStripeNode = ASDisplayNode()
        self.topStripeNode.isLayerBacked = true
        self.bottomStripeNode = ASDisplayNode()
        self.bottomStripeNode.isLayerBacked = true
        self.maskNode = ASImageNode()

        self.textNodes = PatchgramDebugClicksItem.values.map { _ in
            let node = TextNode()
            node.isUserInteractionEnabled = false
            node.displaysAsynchronously = false
            return node
        }

        super.init(layerBacked: false)

        for node in self.textNodes {
            self.addSubnode(node)
        }
    }

    // Lays the tick labels out with `value` selected at once, rather than when the settings write
    // comes back as a rebuild.
    private func applyDisplayedValue(_ value: Int) {
        guard let item = self.item, let (params, sliderFrame) = self.labelLayout else {
            return
        }
        let values = PatchgramDebugClicksItem.values
        let selectedIndex = max(0, min(values.count - 1, value - values[0]))
        let markInset: CGFloat = 10.0
        let delta = (sliderFrame.width - markInset * 2.0) / CGFloat(values.count - 1)
        for i in 0 ..< values.count {
            let isSelected = i == selectedIndex
            let attributed = NSAttributedString(string: "\(values[i])", font: isSelected ? Font.semibold(13.0) : Font.regular(13.0), textColor: isSelected ? item.theme.list.itemPrimaryTextColor : item.theme.list.itemSecondaryTextColor)
            let (textLayout, textApply) = TextNode.asyncLayout(self.textNodes[i])(TextNodeLayoutArguments(attributedString: attributed, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: params.width, height: .greatestFiniteMagnitude), alignment: .center, lineSpacing: 0.0, cutout: nil, insets: UIEdgeInsets()))
            let _ = textApply()
            let leftEdge = params.leftInset + 12.0
            let rightEdge = params.width - params.rightInset - 12.0
            let position = sliderFrame.minX + markInset + delta * CGFloat(i)
            let origin = max(leftEdge, min(rightEdge - textLayout.size.width, position - textLayout.size.width / 2.0))
            self.textNodes[i].frame = CGRect(origin: CGPoint(x: origin, y: 60.0), size: textLayout.size)
        }
    }

    func asyncLayout() -> (_ item: PatchgramDebugClicksItem, _ params: ListViewItemLayoutParams, _ neighbors: ItemListNeighbors) -> (ListViewItemNodeLayout, () -> Void) {
        let makeTextLayouts = self.textNodes.map { TextNode.asyncLayout($0) }
        let values = PatchgramDebugClicksItem.values

        return { item, params, neighbors in
            let selectedIndex = max(0, min(values.count - 1, item.value - values[0]))

            var textLayouts: [(TextNodeLayout, () -> TextNode)] = []
            for i in 0 ..< values.count {
                let isSelected = i == selectedIndex
                let attributed = NSAttributedString(string: "\(values[i])", font: isSelected ? Font.semibold(13.0) : Font.regular(13.0), textColor: isSelected ? item.theme.list.itemPrimaryTextColor : item.theme.list.itemSecondaryTextColor)
                textLayouts.append(makeTextLayouts[i](TextNodeLayoutArguments(attributedString: attributed, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: params.width, height: .greatestFiniteMagnitude), alignment: .center, lineSpacing: 0.0, cutout: nil, insets: UIEdgeInsets())))
            }

            let contentSize = CGSize(width: params.width, height: 88.0)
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
                let bottomStripeInset: CGFloat
                let bottomStripeOffset: CGFloat
                switch neighbors.bottom {
                case .sameSection(false):
                    bottomStripeInset = 0.0
                    bottomStripeOffset = -separatorHeight
                    strongSelf.bottomStripeNode.isHidden = false
                default:
                    bottomStripeInset = 0.0
                    bottomStripeOffset = 0.0
                    hasBottomCorners = true
                    strongSelf.bottomStripeNode.isHidden = hasCorners
                }

                strongSelf.maskNode.image = hasCorners ? PresentationResourcesItemList.cornersImage(item.theme, top: hasTopCorners, bottom: hasBottomCorners, glass: item.systemStyle == .glass) : nil

                strongSelf.backgroundNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: params.width, height: contentSize.height + min(insets.top, separatorHeight) + min(insets.bottom, separatorHeight)))
                strongSelf.maskNode.frame = strongSelf.backgroundNode.frame.inset(by: UIEdgeInsets(top: 0.0, left: params.leftInset, bottom: 0.0, right: params.rightInset))
                strongSelf.topStripeNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: layoutSize.width, height: separatorHeight))
                strongSelf.bottomStripeNode.frame = CGRect(origin: CGPoint(x: bottomStripeInset, y: contentSize.height + bottomStripeOffset), size: CGSize(width: layoutSize.width - bottomStripeInset, height: separatorHeight))

                if strongSelf.lastReportedValue == item.value {
                    strongSelf.lastReportedValue = nil
                }

                // The slider on top.
                let sliderSize = strongSelf.slider.update(
                    transition: .immediate,
                    component: AnyComponent(
                        SliderComponent(
                            content: .discrete(.init(
                                valueCount: values.count,
                                value: selectedIndex,
                                markPositions: true,
                                valueUpdated: { [weak self] position in
                                    guard let self, let item = self.item else {
                                        return
                                    }
                                    let clamped = max(0, min(values.count - 1, position))
                                    let newValue = values[clamped]
                                    if newValue != (self.lastReportedValue ?? item.value) {
                                        self.lastReportedValue = newValue
                                        self.applyDisplayedValue(newValue)
                                        item.updated(newValue)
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
                let sliderFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((params.width - sliderSize.width + params.leftInset - params.rightInset) / 2.0), y: 14.0), size: sliderSize)
                if let sliderView = strongSelf.slider.view {
                    if sliderView.superview == nil {
                        strongSelf.view.addSubview(sliderView)
                    }
                    sliderView.frame = sliderFrame
                }

                // The tick labels below, aligned to the slider's mark positions, 10pt inside its ends.
                let markInset: CGFloat = 10.0
                let delta = (sliderFrame.width - markInset * 2.0) / CGFloat(values.count - 1)
                for i in 0 ..< values.count {
                    let (textLayout, textApply) = textLayouts[i]
                    let _ = textApply()
                    let textNode = strongSelf.textNodes[i]
                    let leftEdge = params.leftInset + 12.0
                    let rightEdge = params.width - params.rightInset - 12.0
                    let position = sliderFrame.minX + markInset + delta * CGFloat(i)
                    let origin = max(leftEdge, min(rightEdge - textLayout.size.width, position - textLayout.size.width / 2.0))
                    textNode.frame = CGRect(origin: CGPoint(x: origin, y: 60.0), size: textLayout.size)
                }

                strongSelf.labelLayout = (params, sliderFrame)
                if let lastReportedValue = strongSelf.lastReportedValue {
                    strongSelf.applyDisplayedValue(lastReportedValue)
                }
            })
        }
    }

    override func animateInsertion(_ currentTimestamp: Double, duration: Double, options: ListViewItemAnimationOptions) {
        self.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.4)
    }

    override func animateRemoved(_ currentTimestamp: Double, duration: Double) {
        self.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false)
    }
}
