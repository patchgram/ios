import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramPresentationData
import SwitchNode
import AppBundle
import ComponentFlow

public enum ItemListSwitchItemNodeType {
    case regular
    case icon
}

public class ItemListSwitchItem: ListViewItem, ItemListItem {
    public enum TextColor {
        case primary
        case accent
    }
    
    let presentationData: ItemListPresentationData
    let systemStyle: ItemListSystemStyle
    let icon: UIImage?
    public let title: String
    let text: String?
    let textColor: TextColor
    let titleBadgeComponent: AnyComponent<Empty>?
    let value: Bool
    let type: ItemListSwitchItemNodeType
    let enableInteractiveChanges: Bool
    let enabled: Bool
    let displayLocked: Bool
    let disableLeadingInset: Bool
    let maximumNumberOfLines: Int
    let noCorners: Bool
    let displayReorderControl: Bool
    let displaySwitch: Bool
    let reorderingGroup: AnyHashable?
    public let sectionId: ItemListSectionId
    let style: ItemListStyle
    let updated: (Bool) -> Void
    let activatedWhileDisabled: () -> Void
    let action: (() -> Void)?
    let exampleAction: (() -> Void)?
    let exampleAccessibilityLabel: String?
    /// The icon of the `exampleAction` button; the usage example's by default.
    let exampleIconName: String
    /// Enlarges artwork with a margin in its canvas, so that it is drawn as large as the usage example's icon, which has none.
    let exampleIconScale: CGFloat
    /// Off, the button stays in its place, dimmed, and takes no taps.
    let exampleEnabled: Bool
    /// What the row's switch turns on, shown before the switch with option arrows. A tap on it calls `selectionAction`
    /// with the label, for a menu to hang on; the switch works on its own. Not for a row with an `exampleAction`.
    let selectionLabel: String?
    let selectionAccessibilityLabel: String?
    let selectionAction: ((UIView) -> Void)?
    public let tag: ItemListItemTag?
    
    public init(presentationData: ItemListPresentationData, systemStyle: ItemListSystemStyle = .legacy, icon: UIImage? = nil, title: String, text: String? = nil, textColor: TextColor = .primary, titleBadgeComponent: AnyComponent<Empty>? = nil, value: Bool, type: ItemListSwitchItemNodeType = .regular, enableInteractiveChanges: Bool = true, enabled: Bool = true, displayLocked: Bool = false, disableLeadingInset: Bool = false, maximumNumberOfLines: Int = 0, noCorners: Bool = false, sectionId: ItemListSectionId, style: ItemListStyle, updated: @escaping (Bool) -> Void, activatedWhileDisabled: @escaping () -> Void = {}, action: (() -> Void)? = nil, tag: ItemListItemTag? = nil, displayReorderControl: Bool = false, displaySwitch: Bool = true, reorderingGroup: AnyHashable? = nil, exampleAction: (() -> Void)? = nil, exampleAccessibilityLabel: String? = nil, exampleIconName: String = "PatchgramExample", exampleIconScale: CGFloat = 1.0, exampleEnabled: Bool = true, selectionLabel: String? = nil, selectionAccessibilityLabel: String? = nil, selectionAction: ((UIView) -> Void)? = nil) {
        self.presentationData = presentationData
        self.systemStyle = systemStyle.patchgramResolved
        self.icon = icon
        self.title = title
        self.text = text
        self.textColor = textColor
        self.titleBadgeComponent = titleBadgeComponent
        self.value = value
        self.type = type
        self.enableInteractiveChanges = enableInteractiveChanges
        self.enabled = enabled
        self.displayLocked = displayLocked
        self.disableLeadingInset = disableLeadingInset
        self.maximumNumberOfLines = maximumNumberOfLines
        self.noCorners = noCorners
        self.displayReorderControl = displayReorderControl
        self.displaySwitch = displaySwitch
        self.reorderingGroup = reorderingGroup
        self.sectionId = sectionId
        self.style = style
        self.updated = updated
        self.activatedWhileDisabled = activatedWhileDisabled
        self.action = action
        self.exampleAction = exampleAction
        self.exampleAccessibilityLabel = exampleAccessibilityLabel
        self.exampleIconName = exampleIconName
        self.exampleIconScale = exampleIconScale
        self.exampleEnabled = exampleEnabled
        self.selectionLabel = selectionLabel
        self.selectionAccessibilityLabel = selectionAccessibilityLabel
        self.selectionAction = selectionAction
        self.tag = tag
    }
    
    public func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = ItemListSwitchItemNode(type: self.type)
            let (layout, apply) = node.asyncLayout()(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
            
            node.contentSize = layout.contentSize
            node.insets = layout.insets
            
            Queue.mainQueue().async {
                completion(node, {
                    return (nil, { _ in apply(false) })
                })
            }
        }
    }
    
    public func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            if let nodeValue = node() as? ItemListSwitchItemNode {
                let makeLayout = nodeValue.asyncLayout()
                
                async {
                    let (layout, apply) = makeLayout(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
                    Queue.mainQueue().async {
                        completion(layout, { _ in
                            var animated = true
                            if case .None = animation {
                                animated = false
                            }
                            apply(animated)
                        })
                    }
                }
            }
        }
    }
    
    public var selectable: Bool {
        return self.action != nil && self.enabled
    }
    
    public func selected(listView: ListView){
        listView.clearHighlightAnimated(true)
        if self.enabled {
            self.action?()
        }
    }
}

protocol ItemListSwitchNodeImpl {
    var frameColor: UIColor { get set }
    var contentColor: UIColor { get set }
    var handleColor: UIColor { get set }
    var positiveContentColor: UIColor { get set }
    var negativeContentColor: UIColor { get set }
    
    var isOn: Bool { get }
    func setOn(_ value: Bool, animated: Bool)
}

extension SwitchNode: ItemListSwitchNodeImpl {
    var positiveContentColor: UIColor {
        get {
            return .white
        } set(value) {
            
        }
    }
    var negativeContentColor: UIColor {
        get {
            return .white
        } set(value) {
            
        }
    }
}

extension IconSwitchNode: ItemListSwitchNodeImpl {
}

private let patchgramExampleIconSize: CGFloat = 22.0
private let patchgramExampleIconSpacing: CGFloat = 14.0
private let patchgramSelectionArrowsSpacing: CGFloat = 5.0
private let patchgramSelectionSwitchSpacing: CGFloat = 12.0

/// Drawn at the icon's size: some of the artwork sits on a canvas far larger than that.
private func patchgramExampleIconImage(name: String, scale: CGFloat, color: UIColor) -> UIImage? {
    guard let image = UIImage(bundleImageName: name)?.withTintColor(color, renderingMode: .alwaysOriginal) else {
        return nil
    }
    let size = CGSize(width: patchgramExampleIconSize, height: patchgramExampleIconSize)
    return UIGraphicsImageRenderer(size: size).image { _ in
        let margin = patchgramExampleIconSize * (1.0 - scale) / 2.0
        image.draw(in: CGRect(origin: CGPoint(), size: size).insetBy(dx: margin, dy: margin))
    }
}

public class ItemListSwitchItemNode: ListViewItemNode, ItemListItemNode, ItemListNavigationHighlightNode {
    private let backgroundNode: ASDisplayNode
    private let highlightNode: ASDisplayNode
    private let topStripeNode: ASDisplayNode
    private let bottomStripeNode: ASDisplayNode
    private let highlightedBackgroundNode: ASDisplayNode
    private let maskNode: ASImageNode
    
    private let iconNode: ASImageNode
    private let titleNode: TextNode
    private var textNode: TextNode?
    private var reorderControlNode: ItemListEditableReorderControlNode?
    private var switchNode: ASDisplayNode & ItemListSwitchNodeImpl
    private let switchGestureNode: ASDisplayNode
    private var disabledOverlayNode: ASDisplayNode?
    
    private var titleBadgeComponentView: ComponentView<Empty>?
    // Patchgram: the "Show example usage" icon, between the title and the switch.
    private var exampleButtonNode: HighlightTrackingButtonNode?
    private var exampleIconNode: ASImageNode?
    // Patchgram: the current choice and its option arrows, between the title and the switch.
    private var selectionLabelNode: TextNode?
    private var selectionArrowsNode: ASImageNode?
    private var selectionButtonNode: HighlightTrackingButtonNode?
    
    private var lockedIconNode: ASImageNode?
    
    private let activateArea: AccessibilityAreaNode
    
    private var item: ItemListSwitchItem?
    
    public var navigationHighlightFrame: CGRect {
        return self.maskNode.supernode != nil && self.maskNode.image != nil ? self.maskNode.frame : self.backgroundNode.frame
    }

    public var tag: ItemListItemTag? {
        return self.item?.tag
    }

    public var contextSourceView: UIView {
        return self.textNode?.view ?? self.switchNode.view
    }
    
    public init(type: ItemListSwitchItemNodeType) {
        self.backgroundNode = ASDisplayNode()
        self.backgroundNode.isLayerBacked = true
        self.backgroundNode.backgroundColor = .white

        self.highlightNode = ASDisplayNode()
        self.highlightNode.isLayerBacked = true
        
        self.maskNode = ASImageNode()
        self.maskNode.isUserInteractionEnabled = false
        
        self.topStripeNode = ASDisplayNode()
        self.topStripeNode.isLayerBacked = true
        
        self.bottomStripeNode = ASDisplayNode()
        self.bottomStripeNode.isLayerBacked = true
        
        self.iconNode = ASImageNode()
        self.iconNode.isLayerBacked = true
        self.iconNode.displaysAsynchronously = false
        
        self.titleNode = TextNode()
        self.titleNode.anchorPoint = CGPoint()
        self.titleNode.isUserInteractionEnabled = false
        
        switch type {
            case .regular:
                self.switchNode = SwitchNode()
            case .icon:
                self.switchNode = IconSwitchNode()
        }
        
        self.highlightedBackgroundNode = ASDisplayNode()
        self.highlightedBackgroundNode.isLayerBacked = true
        
        self.switchGestureNode = ASDisplayNode()
        
        self.activateArea = AccessibilityAreaNode()
        
        super.init(layerBacked: false)
        
        self.addSubnode(self.titleNode)
        self.addSubnode(self.switchNode)
        self.addSubnode(self.switchGestureNode)
        self.addSubnode(self.activateArea)
        
        self.activateArea.activate = { [weak self] in
            guard let strongSelf = self, let item = strongSelf.item else {
                return false
            }
            // As the tap does (`tapGesture`): a locked or disabled switch explains why instead of toggling.
            if !item.enabled || item.displayLocked {
                item.activatedWhileDisabled()
                return true
            }
            let value = !strongSelf.switchNode.isOn
            if item.enableInteractiveChanges {
                strongSelf.switchNode.setOn(value, animated: true)
            }
            item.updated(value)
            return true
        }
    }
    
    override public func didLoad() {
        super.didLoad()
        
        (self.switchNode.view as? UISwitch)?.addTarget(self, action: #selector(self.switchValueChanged(_:)), for: .valueChanged)
        // The row's element (`activateArea`) carries the title, the on/off value and the toggle; the switch itself
        // would be a second, unlabelled element.
        self.switchNode.view.accessibilityElementsHidden = true
        self.switchGestureNode.view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:))))
    }
    
    /// Put the switch back where the item says it is, animating as if it had been dragged there.
    ///
    /// A row that asks before it turns on has nothing else to undo the finger's change with: when the
    /// question is declined the setting never changes, so no item update arrives to correct the
    /// switch. Leaving the row interactive is what keeps the system's own press treatment — on iOS 26
    /// the glass that lights up inside the knob — which a gesture node laid over the switch swallows.
    public func revertSwitchToItemValue() {
        guard let item = self.item, let switchView = self.switchNode.view as? UISwitch else {
            return
        }
        if switchView.isOn != item.value {
            switchView.setOn(item.value, animated: true)
        }
    }
    
    public func displayHighlight() {
        if self.backgroundNode.supernode != nil {
            self.insertSubnode(self.highlightNode, aboveSubnode: self.backgroundNode)
        } else {
            self.insertSubnode(self.highlightNode, at: 0)
        }
        
        Queue.mainQueue().after(1.2, {
            self.highlightNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false, completion: { _ in
                self.highlightNode.removeFromSupernode()
            })
        })
    }

    public func updateHasContextMenu(hasContextMenu: Bool) {
        let transition: ContainedViewLayoutTransition
        if hasContextMenu {
            transition = .immediate
        } else {
            transition = .animated(duration: 0.3, curve: .easeInOut)
        }
        if let textNode = self.textNode {
            transition.updateAlpha(node: textNode, alpha: hasContextMenu ? 0.5 : 1.0)
        } else {
            transition.updateAlpha(node: self.switchNode, alpha: hasContextMenu ? 0.5 : 1.0)
        }
    }
    
    func asyncLayout() -> (_ item: ItemListSwitchItem, _ params: ListViewItemLayoutParams, _ insets: ItemListNeighbors) -> (ListViewItemNodeLayout, (Bool) -> Void) {
        let makeTitleLayout = TextNode.asyncLayout(self.titleNode)
        let makeTextLayout = TextNode.asyncLayout(self.textNode)
        let makeSelectionLabelLayout = TextNode.asyncLayout(self.selectionLabelNode)
        
        let switchSize = self.switchNode.calculateSizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        let currentItem = self.item
        var currentDisabledOverlayNode = self.disabledOverlayNode
        
        return { [weak self] item, params, neighbors in
            var contentSize: CGSize
            var insets: UIEdgeInsets
            let separatorHeight = UIScreenPixel
            let separatorRightInset: CGFloat = item.systemStyle == .glass ? 16.0 : 0.0
            
            let itemBackgroundColor: UIColor
            let itemSeparatorColor: UIColor
            
            let titleFont = Font.regular(item.presentationData.fontSize.itemListBaseFontSize)
            let textFont = Font.regular(item.presentationData.fontSize.itemListBaseFontSize * 14.0 / 17.0)
            
            var updatedTheme: PresentationTheme?
            if currentItem?.presentationData.theme !== item.presentationData.theme {
                updatedTheme = item.presentationData.theme
            }
            
            var updatedValue = false
            if currentItem?.value != item.value {
                updatedValue = true
            }
            
            var updateIcon = false
            if currentItem?.icon != item.icon {
                updateIcon = true
            }
            
            switch item.style {
            case .plain:
                itemBackgroundColor = item.presentationData.theme.list.plainBackgroundColor
                itemSeparatorColor = item.presentationData.theme.list.itemPlainSeparatorColor
                contentSize = CGSize(width: params.width, height: 44.0)
                insets = itemListNeighborsPlainInsets(neighbors)
            case .blocks:
                itemBackgroundColor = item.presentationData.theme.list.itemBlocksBackgroundColor
                itemSeparatorColor = item.presentationData.theme.list.itemBlocksSeparatorColor
                contentSize = CGSize(width: params.width, height: 44.0)
                insets = itemListNeighborsGroupedInsets(neighbors, params)
            }
            
            
            
            var topInset: CGFloat
            if item.text != nil {
                topInset = 9.0
            } else {
                topInset = 11.0
            }
            if case .glass = item.systemStyle {
                contentSize.height = 52.0
                topInset += 4.0
            }
            
            var leftInset = 16.0 + params.leftInset
            if let _ = item.icon {
                leftInset += 43.0
            }
            
            if item.disableLeadingInset {
                insets.top = 0.0
                insets.bottom = 0.0
            }
            
            // UISwitch follows the OS appearance even when the row uses legacy styling.
            // Reserve the control's footprint and the same gap for both text lines.
            var titleTrailingInset: CGFloat = switchSize.width + 15.0 + 12.0
            if item.exampleAction != nil {
                titleTrailingInset += patchgramExampleIconSize + patchgramExampleIconSpacing
            }
            var selectionLayoutAndApply: (TextNodeLayout, () -> TextNode)?
            let selectionArrowsImage = item.selectionLabel != nil ? PresentationResourcesItemList.disclosureOptionArrowsImage(item.presentationData.theme) : nil
            if let selectionLabel = item.selectionLabel {
                let (selectionLayout, selectionApply) = makeSelectionLabelLayout(TextNodeLayoutArguments(attributedString: NSAttributedString(string: selectionLabel, font: titleFont, textColor: item.presentationData.theme.list.itemSecondaryTextColor), backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: max(1.0, (params.width - leftInset - params.rightInset - titleTrailingInset) * 0.5), height: CGFloat.greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
                selectionLayoutAndApply = (selectionLayout, selectionApply)
                titleTrailingInset += selectionLayout.size.width + patchgramSelectionArrowsSpacing + (selectionArrowsImage?.size.width ?? 0.0) + patchgramSelectionSwitchSpacing
            }
            let textWidth = max(1.0, params.width - leftInset - params.rightInset - titleTrailingInset)
            let (titleLayout, titleApply) = makeTitleLayout(TextNodeLayoutArguments(attributedString: NSAttributedString(string: item.title, font: titleFont, textColor: item.presentationData.theme.list.itemPrimaryTextColor), backgroundColor: nil, maximumNumberOfLines: item.maximumNumberOfLines, truncationType: .end, constrainedSize: CGSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
            
            contentSize.height = max(contentSize.height, titleLayout.size.height + topInset * 2.0)
            
            var textLayoutAndApply: (TextNodeLayout, () -> TextNode)?
            
            if let text = item.text {
                let textColor: UIColor
                switch item.textColor {
                case .primary:
                    textColor = item.presentationData.theme.list.itemSecondaryTextColor
                case .accent:
                    textColor = item.presentationData.theme.list.itemAccentColor
                }
                let (textLayout, textApply) = makeTextLayout(TextNodeLayoutArguments(attributedString: NSAttributedString(string: text, font: textFont, textColor: textColor), backgroundColor: nil, maximumNumberOfLines: 0, truncationType: .end, constrainedSize: CGSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
                contentSize.height += -1.0 + textLayout.size.height
                textLayoutAndApply = (textLayout, textApply)
            }
            
            if !item.enabled {
                if currentDisabledOverlayNode == nil {
                    currentDisabledOverlayNode = ASDisplayNode()
                }
            } else {
                currentDisabledOverlayNode = nil
            }
            
            let layout = ListViewItemNodeLayout(contentSize: contentSize, insets: insets)
            let layoutSize = layout.size
            
            return (ListViewItemNodeLayout(contentSize: contentSize, insets: insets), { [weak self] animated in
                if let strongSelf = self {
                    let transition: ContainedViewLayoutTransition
                    if animated {
                        transition = ContainedViewLayoutTransition.animated(duration: 0.4, curve: .spring)
                    } else {
                        transition = .immediate
                    }
                    
                    strongSelf.item = item
                    
                    strongSelf.activateArea.frame = CGRect(origin: CGPoint(x: params.leftInset, y: 0.0), size: CGSize(width: params.width - params.leftInset - params.rightInset, height: layout.contentSize.height))
                    
                    if let text = item.text, !text.isEmpty {
                        strongSelf.activateArea.accessibilityLabel = "\(item.title), \(text)"
                    } else {
                        strongSelf.activateArea.accessibilityLabel = item.title
                    }
                    strongSelf.activateArea.accessibilityValue = item.value ? item.presentationData.strings.VoiceOver_Common_On : item.presentationData.strings.VoiceOver_Common_Off
                    strongSelf.activateArea.accessibilityHint = item.presentationData.strings.VoiceOver_Common_SwitchHint
                    var accessibilityTraits: UIAccessibilityTraits = .button
                    if item.enabled {
                    } else {
                        accessibilityTraits.insert(.notEnabled)
                    }
                    strongSelf.activateArea.accessibilityTraits = accessibilityTraits
                    
                    if let icon = item.icon {
                        var iconTransition = transition
                        if strongSelf.iconNode.supernode == nil {
                            iconTransition = .immediate
                            strongSelf.addSubnode(strongSelf.iconNode)
                        }
                        if updateIcon {
                            strongSelf.iconNode.image = icon
                        }
                        let iconY: CGFloat
                        if item.text == nil {
                            iconY = floor((layout.contentSize.height - icon.size.height) / 2.0)
                        } else {
                            iconY = max(0.0, floor(topInset + titleLayout.size.height + 1.0 - icon.size.height * 0.5))
                        }
                        iconTransition.updateFrame(node: strongSelf.iconNode, frame: CGRect(origin: CGPoint(x: params.leftInset + floor((leftInset - params.leftInset - icon.size.width) / 2.0), y: iconY), size: icon.size))
                    } else if strongSelf.iconNode.supernode != nil {
                        strongSelf.iconNode.image = nil
                        strongSelf.iconNode.removeFromSupernode()
                    }
                    
                    if let currentDisabledOverlayNode = currentDisabledOverlayNode {
                        if currentDisabledOverlayNode != strongSelf.disabledOverlayNode {
                            strongSelf.disabledOverlayNode = currentDisabledOverlayNode
                            strongSelf.insertSubnode(currentDisabledOverlayNode, belowSubnode: strongSelf.switchGestureNode)
                            currentDisabledOverlayNode.alpha = 0.0
                            transition.updateAlpha(node: currentDisabledOverlayNode, alpha: 1.0)
                            currentDisabledOverlayNode.frame = CGRect(origin: CGPoint(), size: CGSize(width: layout.contentSize.width, height: layout.contentSize.height - separatorHeight))
                        } else {
                            transition.updateFrame(node: currentDisabledOverlayNode, frame: CGRect(origin: CGPoint(), size: CGSize(width: layout.contentSize.width, height: layout.contentSize.height - separatorHeight)))
                        }
                        currentDisabledOverlayNode.backgroundColor = itemBackgroundColor.withAlphaComponent(0.6)
                    } else if let disabledOverlayNode = strongSelf.disabledOverlayNode {
                        transition.updateAlpha(node: disabledOverlayNode, alpha: 0.0, completion: { [weak disabledOverlayNode] _ in
                            disabledOverlayNode?.removeFromSupernode()
                        })
                        strongSelf.disabledOverlayNode = nil
                    }
                    
                    if let _ = updatedTheme {
                        strongSelf.topStripeNode.backgroundColor = itemSeparatorColor
                        strongSelf.bottomStripeNode.backgroundColor = itemSeparatorColor
                        strongSelf.backgroundNode.backgroundColor = itemBackgroundColor
                        strongSelf.switchNode.frameColor = item.presentationData.theme.list.itemSwitchColors.frameColor
                        strongSelf.switchNode.contentColor = item.presentationData.theme.list.itemSwitchColors.contentColor
                        strongSelf.switchNode.handleColor = item.presentationData.theme.list.itemSwitchColors.handleColor
                        strongSelf.switchNode.positiveContentColor = item.presentationData.theme.list.itemSwitchColors.positiveColor
                        strongSelf.switchNode.negativeContentColor = item.presentationData.theme.list.itemSwitchColors.negativeColor
                        strongSelf.highlightedBackgroundNode.backgroundColor = item.presentationData.theme.list.itemHighlightedBackgroundColor
                        strongSelf.highlightNode.backgroundColor = item.presentationData.theme.list.itemSearchHighlightColor
                    }
                    
                    let _ = titleApply()
                    
                    switch item.style {
                        case .plain:
                            if strongSelf.backgroundNode.supernode != nil {
                                strongSelf.backgroundNode.removeFromSupernode()
                            }
                            if strongSelf.topStripeNode.supernode != nil {
                                strongSelf.topStripeNode.removeFromSupernode()
                            }
                            if strongSelf.bottomStripeNode.supernode == nil {
                                strongSelf.insertSubnode(strongSelf.bottomStripeNode, at: 0)
                            }
                            if strongSelf.maskNode.supernode != nil {
                                strongSelf.maskNode.removeFromSupernode()
                            }
                            transition.updateFrame(node: strongSelf.bottomStripeNode, frame: CGRect(origin: CGPoint(x: leftInset, y: contentSize.height - separatorHeight), size: CGSize(width: params.width - leftInset, height: separatorHeight)))
                        case .blocks:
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
                                strongSelf.insertSubnode(strongSelf.maskNode, aboveSubnode: strongSelf.switchGestureNode)
                            }
                            
                            let hasCorners = itemListHasRoundedBlockLayout(params) && !item.noCorners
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
                            switch neighbors.bottom {
                                case .sameSection(false):
                                    bottomStripeInset = leftInset
                                    strongSelf.bottomStripeNode.isHidden = false
                                default:
                                    bottomStripeInset = 0.0
                                    hasBottomCorners = true
                                    strongSelf.bottomStripeNode.isHidden = hasCorners
                            }
                            
                            strongSelf.maskNode.image = hasCorners ? PresentationResourcesItemList.cornersImage(item.presentationData.theme, top: hasTopCorners, bottom: hasBottomCorners, glass: item.systemStyle == .glass) : nil
                            
                            transition.updateFrame(node: strongSelf.backgroundNode, frame: CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: params.width, height: contentSize.height + min(insets.top, separatorHeight) + min(insets.bottom, separatorHeight))))
                            transition.updateFrame(node: strongSelf.highlightNode, frame: CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: params.width, height: contentSize.height + min(insets.top, separatorHeight) + min(insets.bottom, separatorHeight))))
                            // Per side: the margins differ beside iPhone Duo's strip; equal margins give the symmetric frame.
                            let backgroundFrame = strongSelf.backgroundNode.frame
                            transition.updateFrame(node: strongSelf.maskNode, frame: CGRect(x: backgroundFrame.minX + params.leftInset, y: backgroundFrame.minY, width: backgroundFrame.width - params.leftInset - params.rightInset, height: backgroundFrame.height))
                            transition.updateFrame(node: strongSelf.topStripeNode, frame: CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: layoutSize.width, height: separatorHeight)))
                            transition.updateFrame(node: strongSelf.bottomStripeNode, frame: CGRect(origin: CGPoint(x: bottomStripeInset, y: contentSize.height - separatorHeight), size: CGSize(width: layoutSize.width - params.rightInset - bottomStripeInset - separatorRightInset, height: separatorHeight)))
                    }
                    
                    var titleOriginY = floorToScreenPixels((contentSize.height - titleLayout.size.height) / 2.0) + 1.0
                    if textLayoutAndApply != nil {
                        titleOriginY = topInset + 1.0
                    }
                    let titleFrame = CGRect(origin: CGPoint(x: leftInset, y: titleOriginY), size: titleLayout.size)
                    transition.updatePosition(node: strongSelf.titleNode, position: titleFrame.origin)
                    strongSelf.titleNode.bounds = CGRect(origin: CGPoint(), size: titleFrame.size)
                    
                    if let (textLayout, textApply) = textLayoutAndApply {
                        let textNode = textApply()
                        if strongSelf.textNode !== textNode {
                            strongSelf.textNode?.removeFromSupernode()
                            strongSelf.textNode = textNode
                            textNode.isUserInteractionEnabled = false
                            strongSelf.addSubnode(textNode)
                            
                            if transition.isAnimated {
                                textNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                            }
                        }
                        textNode.frame = CGRect(origin: CGPoint(x: leftInset, y: strongSelf.titleNode.frame.maxY + 2.0), size: textLayout.size)
                    } else if let textNode = strongSelf.textNode {
                        strongSelf.textNode = nil
                        if transition.isAnimated {
                            textNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak textNode] _ in
                                textNode?.removeFromSupernode()
                            })
                        } else {
                            textNode.removeFromSupernode()
                        }
                    }
                    
                    if let switchView = strongSelf.switchNode.view as? UISwitch {
                        if strongSelf.switchNode.bounds.size.width.isZero {
                            switchView.sizeToFit()
                        }
                        let switchSize = switchView.bounds.size
                        
                        transition.updateFrame(node: strongSelf.switchNode, frame: CGRect(origin: CGPoint(x: params.width - params.rightInset - switchSize.width - 15.0, y: floor((contentSize.height - switchSize.height) / 2.0)), size: switchSize))
                        strongSelf.switchGestureNode.frame = strongSelf.switchNode.frame
                        if switchView.isOn != item.value {
                            // A switch that is driven by its item rather than by the finger — one
                            // that asks before it turns on — still has to move like one that was
                            // dragged. The list reports `animated: false` for an ordinary value
                            // update, which would snap it into place. `updatedValue` is true on the
                            // first layout as well, so the previous item has to be there for this to
                            // count as a change rather than as the initial state.
                            let animateSwitch = animated || (currentItem != nil && updatedValue)
                            switchView.setOn(item.value, animated: animateSwitch)
                        }
                        switchView.isUserInteractionEnabled = item.enableInteractiveChanges
                    }
                    strongSelf.switchNode.isHidden = !item.displaySwitch || item.displayReorderControl
                    strongSelf.switchGestureNode.isHidden = !item.displaySwitch || item.displayReorderControl || (item.enableInteractiveChanges && item.enabled)
                    if item.displayReorderControl {
                        let (reorderWidth, applyReorder) = ItemListEditableReorderControlNode.asyncLayout(strongSelf.reorderControlNode)(item.presentationData.theme)
                        let reorderNode = applyReorder(contentSize.height, false, .immediate)
                        if strongSelf.reorderControlNode == nil {
                            strongSelf.reorderControlNode = reorderNode
                            strongSelf.addSubnode(reorderNode)
                        }
                        reorderNode.frame = CGRect(x: params.width - params.rightInset - reorderWidth, y: 0.0, width: reorderWidth, height: contentSize.height)
                    } else if let reorderNode = strongSelf.reorderControlNode {
                        strongSelf.reorderControlNode = nil
                        reorderNode.removeFromSupernode()
                    }
                    
                    if item.displayLocked {
                        var lockedIconTransition = transition
                        var updateLockedIconImage = false
                        if let _ = updatedTheme {
                            updateLockedIconImage = true
                        }
                        if updatedValue {
                            updateLockedIconImage = true
                        }
                        
                        let lockedIconNode: ASImageNode
                        if let current = strongSelf.lockedIconNode {
                            lockedIconNode = current
                        } else {
                            lockedIconTransition = .immediate
                            updateLockedIconImage = true
                            lockedIconNode = ASImageNode()
                            strongSelf.lockedIconNode = lockedIconNode
                            strongSelf.insertSubnode(lockedIconNode, aboveSubnode: strongSelf.switchNode)
                        }
                        
                        if updateLockedIconImage, let image = generateTintedImage(image: UIImage(bundleImageName: "Chat/Input/Accessory Panels/TextLockIcon"), color: item.value ? item.presentationData.theme.list.itemSwitchColors.positiveColor : item.presentationData.theme.list.itemSecondaryTextColor) {
                            lockedIconNode.image = image
                        }
                        
                        let switchFrame = strongSelf.switchNode.frame
                        
                        if let icon = lockedIconNode.image {
                            let iconOrigin: CGPoint
                            switch item.systemStyle {
                            case .glass:
                                let offset: CGPoint
                                if #available(iOS 26.0, *) {
                                    offset = .zero
                                } else {
                                    offset = CGPoint(x: 5.0, y: 1.0)
                                }
                                
                                iconOrigin = CGPoint(x: item.value ? switchFrame.maxX - icon.size.width - 16.0 + UIScreenPixel + offset.x : switchFrame.minX + 16.0 - UIScreenPixel - offset.x, y: switchFrame.minY + 8.0 + offset.y)
                            case .legacy:
                                iconOrigin = CGPoint(x: item.value ? switchFrame.maxX - icon.size.width - 11.0 : switchFrame.minX + 11.0, y: switchFrame.minY + 9.0)
                            }
                            lockedIconTransition.updateFrame(node: lockedIconNode, frame: CGRect(origin: iconOrigin, size: icon.size))
                        }
                    } else if let lockedIconNode = strongSelf.lockedIconNode {
                        strongSelf.lockedIconNode = nil
                        lockedIconNode.removeFromSupernode()
                    }
                    
                    if item.exampleAction != nil {
                        let buttonNode: HighlightTrackingButtonNode
                        let iconNode: ASImageNode
                        var updateImage = updatedTheme != nil || currentItem?.exampleIconName != item.exampleIconName
                        if let currentButton = strongSelf.exampleButtonNode, let currentIcon = strongSelf.exampleIconNode {
                            buttonNode = currentButton
                            iconNode = currentIcon
                        } else {
                            iconNode = ASImageNode()
                            iconNode.isLayerBacked = true
                            iconNode.displaysAsynchronously = false
                            buttonNode = HighlightTrackingButtonNode()
                            buttonNode.addTarget(strongSelf, action: #selector(strongSelf.exampleButtonPressed), forControlEvents: .touchUpInside)
                            buttonNode.highligthedChanged = { [weak iconNode] highlighted in
                                guard let iconNode else {
                                    return
                                }
                                if highlighted {
                                    iconNode.layer.removeAnimation(forKey: "opacity")
                                    iconNode.alpha = 0.4
                                } else {
                                    iconNode.alpha = 1.0
                                    iconNode.layer.animateAlpha(from: 0.4, to: 1.0, duration: 0.2)
                                }
                            }
                            strongSelf.exampleIconNode = iconNode
                            strongSelf.exampleButtonNode = buttonNode
                            strongSelf.addSubnode(iconNode)
                            strongSelf.addSubnode(buttonNode)
                            updateImage = true
                        }
                        if updateImage {
                            // Accent-tinted, so it follows the theme the way a link does.
                            iconNode.image = patchgramExampleIconImage(name: item.exampleIconName, scale: item.exampleIconScale, color: item.presentationData.theme.list.itemAccentColor)
                        }
                        iconNode.alpha = item.exampleEnabled ? 1.0 : 0.4
                        buttonNode.isEnabled = item.exampleEnabled
                        buttonNode.accessibilityLabel = item.exampleAccessibilityLabel
                        buttonNode.isAccessibilityElement = true
                        let switchFrame = strongSelf.switchNode.frame
                        let iconFrame = CGRect(origin: CGPoint(x: switchFrame.minX - patchgramExampleIconSpacing - patchgramExampleIconSize, y: floor((contentSize.height - patchgramExampleIconSize) / 2.0)), size: CGSize(width: patchgramExampleIconSize, height: patchgramExampleIconSize))
                        transition.updateFrame(node: iconNode, frame: iconFrame)
                        // A finger-sized target around the small icon, stopping short of the switch.
                        let hitInset: CGFloat = 10.0
                        transition.updateFrame(node: buttonNode, frame: CGRect(x: iconFrame.minX - hitInset, y: 0.0, width: iconFrame.width + hitInset * 2.0, height: contentSize.height))
                    } else if let buttonNode = strongSelf.exampleButtonNode {
                        strongSelf.exampleButtonNode = nil
                        buttonNode.removeFromSupernode()
                        strongSelf.exampleIconNode?.removeFromSupernode()
                        strongSelf.exampleIconNode = nil
                    }
                    
                    if let (selectionLayout, selectionApply) = selectionLayoutAndApply {
                        let labelNode = selectionApply()
                        let arrowsNode: ASImageNode
                        let buttonNode: HighlightTrackingButtonNode
                        if let currentArrows = strongSelf.selectionArrowsNode, let currentButton = strongSelf.selectionButtonNode {
                            arrowsNode = currentArrows
                            buttonNode = currentButton
                        } else {
                            labelNode.isUserInteractionEnabled = false
                            arrowsNode = ASImageNode()
                            arrowsNode.isLayerBacked = true
                            arrowsNode.displaysAsynchronously = false
                            buttonNode = HighlightTrackingButtonNode()
                            buttonNode.isAccessibilityElement = true
                            buttonNode.addTarget(strongSelf, action: #selector(strongSelf.selectionButtonPressed), forControlEvents: .touchUpInside)
                            buttonNode.highligthedChanged = { [weak labelNode, weak arrowsNode] highlighted in
                                for node in [labelNode, arrowsNode] as [ASDisplayNode?] {
                                    guard let node else {
                                        continue
                                    }
                                    if highlighted {
                                        node.layer.removeAnimation(forKey: "opacity")
                                        node.alpha = 0.4
                                    } else {
                                        node.alpha = 1.0
                                        node.layer.animateAlpha(from: 0.4, to: 1.0, duration: 0.2)
                                    }
                                }
                            }
                            strongSelf.selectionLabelNode = labelNode
                            strongSelf.selectionArrowsNode = arrowsNode
                            strongSelf.selectionButtonNode = buttonNode
                            strongSelf.addSubnode(labelNode)
                            strongSelf.addSubnode(arrowsNode)
                            strongSelf.addSubnode(buttonNode)
                        }
                        arrowsNode.image = selectionArrowsImage
                        buttonNode.accessibilityLabel = item.selectionAccessibilityLabel
                        buttonNode.accessibilityValue = item.selectionLabel

                        let arrowsSize = selectionArrowsImage?.size ?? CGSize()
                        let arrowsFrame = CGRect(origin: CGPoint(x: strongSelf.switchNode.frame.minX - patchgramSelectionSwitchSpacing - arrowsSize.width, y: floorToScreenPixels((contentSize.height - arrowsSize.height) / 2.0)), size: arrowsSize)
                        let labelFrame = CGRect(origin: CGPoint(x: arrowsFrame.minX - patchgramSelectionArrowsSpacing - selectionLayout.size.width, y: floorToScreenPixels((contentSize.height - selectionLayout.size.height) / 2.0)), size: selectionLayout.size)
                        // A new choice has another width: the text takes its place at once, never stretched on the way.
                        arrowsNode.frame = arrowsFrame
                        labelNode.frame = labelFrame
                        // The whole height of the row, stopping short of the switch.
                        buttonNode.frame = CGRect(x: labelFrame.minX - 8.0, y: 0.0, width: arrowsFrame.maxX + 6.0 - (labelFrame.minX - 8.0), height: contentSize.height)
                    } else if let labelNode = strongSelf.selectionLabelNode {
                        strongSelf.selectionLabelNode = nil
                        labelNode.removeFromSupernode()
                        strongSelf.selectionArrowsNode?.removeFromSupernode()
                        strongSelf.selectionArrowsNode = nil
                        strongSelf.selectionButtonNode?.removeFromSupernode()
                        strongSelf.selectionButtonNode = nil
                    }
                    
                    if let component = item.titleBadgeComponent {
                        let componentView: ComponentView<Empty>
                        if let current = strongSelf.titleBadgeComponentView {
                            componentView = current
                        } else {
                            componentView = ComponentView<Empty>()
                            strongSelf.titleBadgeComponentView = componentView
                        }
                        
                        let badgeSize = componentView.update(
                            transition: .immediate,
                            component: component,
                            environment: {},
                            containerSize: contentSize
                        )
                        if let view = componentView.view {
                            var titleBadgeTransition = transition
                            if view.superview == nil {
                                titleBadgeTransition = .immediate
                                strongSelf.view.addSubview(view)
                            }
                            titleBadgeTransition.updateFrame(view: view, frame: CGRect(origin: CGPoint(x: strongSelf.titleNode.frame.maxX + 7.0, y: floor((contentSize.height - badgeSize.height) / 2.0)), size: badgeSize))
                        }
                    } else if let componentView = strongSelf.titleBadgeComponentView {
                        strongSelf.titleBadgeComponentView = nil
                        componentView.view?.removeFromSuperview()
                    }
                    
                    transition.updateFrame(node: strongSelf.highlightedBackgroundNode, frame: strongSelf.maskNode.supernode != nil && strongSelf.maskNode.image != nil ? strongSelf.maskNode.frame : CGRect(origin: CGPoint(x: 0.0, y: -UIScreenPixel), size: CGSize(width: params.width, height: layoutSize.height + UIScreenPixel + UIScreenPixel)))
                }
            })
        }
    }
    
    @objc private func exampleButtonPressed() {
        self.item?.exampleAction?()
    }
    
    @objc private func selectionButtonPressed() {
        guard let labelNode = self.selectionLabelNode else {
            return
        }
        self.item?.selectionAction?(labelNode.view)
    }
    
    override public var reorderingGroupId: AnyHashable? {
        guard let item = self.item else { return nil }
        return item.reorderingGroup ?? (item.displayReorderControl ? AnyHashable(item.sectionId) : nil)
    }

    override public func isReorderable(at point: CGPoint) -> Bool {
        return self.reorderControlNode?.frame.contains(point) ?? false
    }

    override public func accessibilityActivate() -> Bool {
        guard let item = self.item else {
            return false
        }
        if !item.enabled || !item.displaySwitch || item.displayReorderControl {
            return false
        }
        if let switchNode = self.switchNode as? IconSwitchNode {
            switchNode.isOn = !switchNode.isOn
            item.updated(switchNode.isOn)
        } else if let switchNode = self.switchNode as? SwitchNode {
            switchNode.isOn = !switchNode.isOn
            item.updated(switchNode.isOn)
        }
        return true
    }
    
    override public func setHighlighted(_ highlighted: Bool, at point: CGPoint, animated: Bool) {
        super.setHighlighted(highlighted, at: point, animated: animated)
        
        if highlighted {
            self.highlightedBackgroundNode.alpha = 1.0
            if self.highlightedBackgroundNode.supernode == nil {
                var anchorNode: ASDisplayNode?
                if self.bottomStripeNode.supernode != nil {
                    anchorNode = self.bottomStripeNode
                } else if self.topStripeNode.supernode != nil {
                    anchorNode = self.topStripeNode
                } else if self.backgroundNode.supernode != nil {
                    anchorNode = self.backgroundNode
                }
                if let anchorNode = anchorNode {
                    self.insertSubnode(self.highlightedBackgroundNode, aboveSubnode: anchorNode)
                } else {
                    self.addSubnode(self.highlightedBackgroundNode)
                }
            }
        } else {
            if self.highlightedBackgroundNode.supernode != nil {
                if animated {
                    self.highlightedBackgroundNode.layer.animateAlpha(from: self.highlightedBackgroundNode.alpha, to: 0.0, duration: 0.4, completion: { [weak self] completed in
                        if let strongSelf = self {
                            if completed {
                                strongSelf.highlightedBackgroundNode.removeFromSupernode()
                            }
                        }
                    })
                    self.highlightedBackgroundNode.alpha = 0.0
                } else {
                    self.highlightedBackgroundNode.removeFromSupernode()
                }
            }
        }
    }
    
    override public func animateInsertion(_ currentTimestamp: Double, duration: Double, options: ListViewItemAnimationOptions) {
        self.layer.allowsGroupOpacity = true
        self.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.4, completion: { [weak self] _ in
            self?.layer.allowsGroupOpacity = false
        })
    }
    
    override public func animateRemoved(_ currentTimestamp: Double, duration: Double) {
        self.layer.allowsGroupOpacity = true
        self.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false)
    }
    
    @objc private func switchValueChanged(_ switchView: UISwitch) {
        if let item = self.item {
            let value = switchView.isOn
            item.updated(value)
        }
    }
    
    @objc private func tapGesture(_ recognizer: UITapGestureRecognizer) {
        if let item = self.item, let switchView = self.switchNode.view as? UISwitch, case .ended = recognizer.state {
            if item.enabled && !item.displayLocked {
                let value = switchView.isOn
                item.updated(!value)
            } else {
                item.activatedWhileDisabled()
            }
        }
    }
}
