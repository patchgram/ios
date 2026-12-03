import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramPresentationData
import ItemListUI

// Patchgram: a row of colour chips — "default", "custom" (opens the system picker), then presets —
// shared by the settings screens that let a hardcoded colour be replaced (the Extended indicator icon,
// the owner / admin rank tags). `nil` means "leave Telegram's own colour alone", which is why the
// value is optional rather than a sentinel.

let patchgramColorSwatchPresets: [Int32] = [0xff3b30, 0xff9500, 0x34c759, 0x007aff, 0xaf52de]

private let patchgramColorSwatchRainbowImage: UIImage? = generateImage(CGSize(width: 30.0, height: 30.0), rotatedContext: { size, context in
    context.clear(CGRect(origin: CGPoint(), size: size))
    let colors: [CGColor] = [UIColor(rgb: 0xff3b30), UIColor(rgb: 0xff9500), UIColor(rgb: 0xffcc00), UIColor(rgb: 0x34c759), UIColor(rgb: 0x007aff), UIColor(rgb: 0xaf52de)].map { $0.cgColor }
    if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0.0, 0.2, 0.4, 0.6, 0.8, 1.0]) {
        context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: size.width, y: size.height), options: [])
    }
})

final class PatchgramColorSwatchItem: ListViewItem, ItemListItem {
    let theme: PresentationTheme
    let systemStyle: ItemListSystemStyle
    let title: String
    // The chip drawn for "no custom colour", so a screen can show what the default actually is.
    let defaultColor: UIColor?
    let value: Int32?
    let presets: [Int32]
    let sectionId: ItemListSectionId
    let updated: (Int32?) -> Void
    let openCustom: () -> Void
    let tag: ItemListItemTag? = nil

    init(theme: PresentationTheme, systemStyle: ItemListSystemStyle = .glass, title: String, defaultColor: UIColor? = nil, value: Int32?, presets: [Int32] = patchgramColorSwatchPresets, sectionId: ItemListSectionId, updated: @escaping (Int32?) -> Void, openCustom: @escaping () -> Void) {
        self.theme = theme
        self.systemStyle = systemStyle.patchgramResolved
        self.title = title
        self.defaultColor = defaultColor
        self.value = value
        self.presets = presets
        self.sectionId = sectionId
        self.updated = updated
        self.openCustom = openCustom
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = PatchgramColorSwatchItemNode()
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
            if let nodeValue = node() as? PatchgramColorSwatchItemNode {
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

private final class PatchgramColorSwatchItemNode: ListViewItemNode, ItemListItemNode {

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
    private let titleNode: TextNode
    private var swatchNodes: [HighlightableButtonNode] = []

    private var item: PatchgramColorSwatchItem?

    var tag: ItemListItemTag? { return nil }

    init() {
        self.backgroundNode = ASDisplayNode()
        self.backgroundNode.isLayerBacked = true
        self.topStripeNode = ASDisplayNode()
        self.topStripeNode.isLayerBacked = true
        self.bottomStripeNode = ASDisplayNode()
        self.bottomStripeNode.isLayerBacked = true
        self.maskNode = ASImageNode()
        self.titleNode = TextNode()
        self.titleNode.isUserInteractionEnabled = false

        super.init(layerBacked: false)

        self.addSubnode(self.titleNode)
    }

    func asyncLayout() -> (_ item: PatchgramColorSwatchItem, _ params: ListViewItemLayoutParams, _ neighbors: ItemListNeighbors) -> (ListViewItemNodeLayout, () -> Void) {
        let makeTitleLayout = TextNode.asyncLayout(self.titleNode)

        return { item, params, neighbors in
            let leftInset: CGFloat = 16.0 + params.leftInset
            let (titleLayout, titleApply) = makeTitleLayout(TextNodeLayoutArguments(attributedString: NSAttributedString(string: item.title, font: Font.regular(17.0), textColor: item.theme.list.itemPrimaryTextColor), backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: params.width, height: .greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))

            let contentSize = CGSize(width: params.width, height: 44.0 + 52.0)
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

                let _ = titleApply()
                strongSelf.titleNode.frame = CGRect(origin: CGPoint(x: leftInset, y: 14.0), size: titleLayout.size)

                // Chip 0 = default, chip 1 = custom, chips 2… = presets.
                let chipCount = 2 + item.presets.count
                if strongSelf.swatchNodes.count != chipCount {
                    for node in strongSelf.swatchNodes {
                        node.removeFromSupernode()
                    }
                    strongSelf.swatchNodes = (0 ..< chipCount).map { _ in HighlightableButtonNode() }
                    for node in strongSelf.swatchNodes {
                        strongSelf.addSubnode(node)
                    }
                }

                let isCustomActive = item.value != nil && !item.presets.contains(item.value!)
                let swatchSize: CGFloat = 30.0
                let usableWidth = params.width - leftInset - params.rightInset - 16.0
                let spacing = max(8.0, min(14.0, (usableWidth - CGFloat(chipCount) * swatchSize) / CGFloat(chipCount - 1)))
                for i in 0 ..< chipCount {
                    let node = strongSelf.swatchNodes[i]
                    node.cornerRadius = swatchSize / 2.0
                    node.clipsToBounds = true
                    node.setBackgroundImage(nil, for: .normal)

                    var selected = false
                    if i == 0 {
                        // Default.
                        selected = item.value == nil
                        if let defaultColor = item.defaultColor {
                            node.backgroundColor = defaultColor
                            node.setTitle("", with: Font.regular(11.0), with: .clear, for: .normal)
                        } else {
                            node.backgroundColor = item.theme.list.itemBlocksBackgroundColor
                            node.setTitle("A", with: Font.regular(15.0), with: item.theme.list.itemPrimaryTextColor, for: .normal)
                        }
                    } else if i == 1 {
                        // Custom (opens the system picker).
                        selected = isCustomActive
                        node.setTitle("", with: Font.regular(11.0), with: .clear, for: .normal)
                        if isCustomActive, let value = item.value {
                            node.backgroundColor = UIColor(rgb: UInt32(value))
                        } else {
                            node.backgroundColor = .clear
                            node.setBackgroundImage(patchgramColorSwatchRainbowImage, for: .normal)
                        }
                    } else {
                        let preset = item.presets[i - 2]
                        selected = item.value == preset
                        node.backgroundColor = UIColor(rgb: UInt32(preset))
                        node.setTitle("", with: Font.regular(11.0), with: .clear, for: .normal)
                    }
                    node.layer.borderWidth = selected ? 2.0 : UIScreenPixel
                    node.layer.borderColor = selected ? item.theme.list.itemAccentColor.cgColor : item.theme.list.itemBlocksSeparatorColor.cgColor

                    node.frame = CGRect(origin: CGPoint(x: leftInset + CGFloat(i) * (swatchSize + spacing), y: 52.0), size: CGSize(width: swatchSize, height: swatchSize))
                    node.view.tag = i
                    node.removeTarget(nil, action: nil, forControlEvents: .touchUpInside)
                    node.addTarget(strongSelf, action: #selector(strongSelf.swatchPressed(_:)), forControlEvents: .touchUpInside)
                }
            })
        }
    }

    @objc private func swatchPressed(_ sender: HighlightableButtonNode) {
        guard let item = self.item else {
            return
        }
        let idx = sender.view.tag
        if idx == 0 {
            item.updated(nil)
        } else if idx == 1 {
            item.openCustom()
        } else {
            let presetIndex = idx - 2
            if presetIndex >= 0, presetIndex < item.presets.count {
                item.updated(item.presets[presetIndex])
            }
        }
    }
}

// MARK: - System colour picker

private final class PatchgramColorPickerDelegate: NSObject, UIColorPickerViewControllerDelegate {
    private let onSelect: (UIColor) -> Void
    // The picker holds its delegate weakly and the presenting screen has nowhere natural to keep it,
    // so the delegate keeps itself alive until the picker is done with it.
    private var retainSelf: PatchgramColorPickerDelegate?

    init(onSelect: @escaping (UIColor) -> Void) {
        self.onSelect = onSelect
        super.init()
        self.retainSelf = self
    }

    func colorPickerViewController(_ viewController: UIColorPickerViewController, didSelect color: UIColor, continuously: Bool) {
        self.onSelect(color)
    }

    func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) {
        self.retainSelf = nil
    }
}

func presentPatchgramColorPicker(from controller: ViewController, current: Int32?, onSelect: @escaping (Int32) -> Void) {
    let picker = UIColorPickerViewController()
    picker.supportsAlpha = false
    if let current {
        picker.selectedColor = UIColor(rgb: UInt32(current))
    }
    picker.delegate = PatchgramColorPickerDelegate(onSelect: { color in
        var red: CGFloat = 0.0, green: CGFloat = 0.0, blue: CGFloat = 0.0, alpha: CGFloat = 0.0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let rgb = (Int32(max(0.0, min(1.0, red)) * 255.0) << 16) | (Int32(max(0.0, min(1.0, green)) * 255.0) << 8) | Int32(max(0.0, min(1.0, blue)) * 255.0)
        onSelect(rgb)
    })
    controller.present(picker, animated: true, completion: nil)
}
