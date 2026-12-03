import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramCore
import SwiftSignalKit
import TelegramPresentationData
import TelegramUIPreferences
import AvatarNode
import AccountContext
import PatchgramDesignCore
import ItemListUI

final class CommandChatInputPanelItem: ListViewItem {
    var neighborDescriptor: AnyEquatable {
        return AnyEquatable.noNeighborInfluence
    }

    fileprivate let context: AccountContext
    fileprivate let presentationData: ItemListPresentationData
    fileprivate let command: PeerCommand
    fileprivate let commandSelected: (PeerCommand, Bool) -> Void
    
    let selectable: Bool = true
    
    public init(context: AccountContext, presentationData: ItemListPresentationData, command: PeerCommand, commandSelected: @escaping (PeerCommand, Bool) -> Void) {
        self.context = context
        self.presentationData = presentationData
        self.command = command
        self.commandSelected = commandSelected
    }
    
    public func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        let configure = { () -> Void in
            let node = CommandChatInputPanelItemNode()
            
            let nodeLayout = node.asyncLayout()
            let (top, bottom) = (neighbors.previous != nil, neighbors.next != nil)
            let (layout, apply) = nodeLayout(self, params, top, bottom)
            
            node.contentSize = layout.contentSize
            node.insets = layout.insets
            
            Queue.mainQueue().async {
                completion(node, {
                    return (nil, { _ in apply(.None) })
                })
            }
        }
        if Thread.isMainThread {
            async {
                configure()
            }
        } else {
            configure()
        }
    }
    
    public func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            if let nodeValue = node() as? CommandChatInputPanelItemNode {
                let nodeLayout = nodeValue.asyncLayout()
                
                async {
                    let (top, bottom) = (neighbors.previous != nil, neighbors.next != nil)
                    
                    let (layout, apply) = nodeLayout(self, params, top, bottom)
                    Queue.mainQueue().async {
                        completion(layout, { _ in
                            apply(animation)
                        })
                    }
                }
            } else {
                assertionFailure()
            }
        }
    }
    
    func selected(listView: ListView) {
        self.commandSelected(self.command, true)
    }
}

private let avatarFont = avatarPlaceholderFont(size: 16.0)

final class CommandChatInputPanelItemNode: ListViewItemNode {
    static let itemHeight: CGFloat = 42.0
    
    private var item: CommandChatInputPanelItem?
    private let avatarNode: AvatarNode
    private let textNode: TextNode
    private let ephemeralIconNode: ASImageNode
    private let separatorNode: ASDisplayNode
    /// 12.0 rules the top of the first row as well as the bottom of every other one; the glass list
    /// draws neither and lets the material separate them.
    private let topSeparatorNode: ASDisplayNode?
    private let highlightedBackgroundNode: ASDisplayNode
    private let arrowNode: ASButtonNode
    
    private let activateAreaNode: AccessibilityAreaNode
    
    init() {
        self.avatarNode = AvatarNode(font: avatarFont)
        self.textNode = TextNode()
        self.ephemeralIconNode = ASImageNode()
        self.ephemeralIconNode.isLayerBacked = true
        self.ephemeralIconNode.displayWithoutProcessing = true
        self.ephemeralIconNode.displaysAsynchronously = false
        
        self.separatorNode = ASDisplayNode()
        self.separatorNode.isLayerBacked = true
        
        if PatchgramDesign.isLegacyDesignEnabled {
            let topSeparatorNode = ASDisplayNode()
            topSeparatorNode.isLayerBacked = true
            self.topSeparatorNode = topSeparatorNode
        } else {
            self.topSeparatorNode = nil
        }
        
        self.highlightedBackgroundNode = ASDisplayNode()
        self.highlightedBackgroundNode.isLayerBacked = true
        
        self.arrowNode = HighlightableButtonNode()
        
        self.activateAreaNode = AccessibilityAreaNode()
        self.activateAreaNode.accessibilityTraits = [.button]
        
        super.init(layerBacked: false)
        
        // 12.0's order, and the order the highlight relies on: it is inserted above `separatorNode`, so
        // that node has to be the upper of the two rules for the highlight to cover both.
        self.topSeparatorNode.flatMap(self.addSubnode)
        self.addSubnode(self.separatorNode)

        self.addSubnode(self.avatarNode)
        self.addSubnode(self.textNode)
        self.addSubnode(self.ephemeralIconNode)
        self.addSubnode(self.arrowNode)
        
        self.arrowNode.addTarget(self, action: #selector(self.arrowButtonPressed), forControlEvents: [.touchUpInside])
        
        self.addSubnode(self.activateAreaNode)
    }
    
    override public func layoutForParams(_ params: ListViewItemLayoutParams, item: ListViewItem, neighbors: ListViewItemNeighbors) {
        if let item = item as? CommandChatInputPanelItem {
            let doLayout = self.asyncLayout()
            let merged = (top: neighbors.previous != nil, bottom: neighbors.next != nil)
            let (layout, apply) = doLayout(item, params, merged.top, merged.bottom)
            self.contentSize = layout.contentSize
            self.insets = layout.insets
            apply(.None)
        }
    }
    
    func asyncLayout() -> (_ item: CommandChatInputPanelItem, _ params: ListViewItemLayoutParams, _ mergedTop: Bool, _ mergedBottom: Bool) -> (ListViewItemNodeLayout, (ListViewItemUpdateAnimation) -> Void) {
        let makeTextLayout = TextNode.asyncLayout(self.textNode)

        return { [weak self] item, params, mergedTop, mergedBottom in
            let textFont = Font.medium(floor(item.presentationData.fontSize.baseDisplaySize * 14.0 / 17.0))
            let descriptionFont = Font.regular(floor(item.presentationData.fontSize.baseDisplaySize * 14.0 / 17.0))
            
            let leftInset: CGFloat = 55.0 + params.leftInset
            let rightInset: CGFloat = 10.0 + params.rightInset
            
            let peerName = item.command.peer.displayTitle(strings: item.presentationData.strings, displayOrder: item.presentationData.nameDisplayOrder)
            
            let commandString = NSMutableAttributedString()
            let commandText = "/" + item.command.command.text
            commandString.append(NSAttributedString(string: commandText, font: textFont, textColor: item.presentationData.theme.list.itemPrimaryTextColor))
            let command = commandString.string

            let commandSize = (commandText as NSString).size(withAttributes: [
                .font: textFont
            ])
            let ephemeralIconImage = item.command.command.isEphemeral ? PresentationResourcesChat.chatCommandPanelEphemeralIconImage(item.presentationData.theme) : nil
            let ephemeralIconSize = ephemeralIconImage?.size ?? CGSize(width: 14.0, height: 17.0)

            // Every row separates its command from its description with the same two spaces. An ephemeral
            // row puts the icon in the middle of that separation and repeats it on the far side, so the
            // icon reads as part of the line rather than something floating in a gap of its own.
            let descriptionGapWidth = ("  " as NSString).size(withAttributes: [.font: descriptionFont]).width
            var ephemeralIconOffset: CGFloat = 0.0
            var ephemeralSpacerWidth: CGFloat = 0.0
            if let _ = ephemeralIconImage {
                // The icon is drawn over this run, so the run has to advance by exactly what the icon
                // occupies, or the description behind it lands out of line with a row that has none.
                ephemeralIconOffset = descriptionGapWidth
                ephemeralSpacerWidth = ephemeralIconOffset + ephemeralIconSize.width
                let spaceWidth = (" " as NSString).size(withAttributes: [.font: textFont]).width
                commandString.append(NSAttributedString(string: " ", attributes: [
                    .font: textFont,
                    .foregroundColor: item.presentationData.theme.list.itemSecondaryTextColor,
                    .kern: max(0.0, ephemeralSpacerWidth - spaceWidth) as NSNumber
                ]))
            }

            if !item.command.command.description.isEmpty {
                commandString.append(NSAttributedString(string: "  " + item.command.command.description, font: descriptionFont, textColor: item.presentationData.theme.list.itemSecondaryTextColor))
            }
            
            // The spacer is the icon's own room, not text: given back here so an ephemeral row truncates
            // its description at the same place a plain one does.
            let (textLayout, textApply) = makeTextLayout(TextNodeLayoutArguments(attributedString: commandString, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: params.width - leftInset - rightInset - 40.0 + ephemeralSpacerWidth, height: 100.0), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
            
            let nodeLayout = ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: HashtagChatInputPanelItemNode.itemHeight), insets: UIEdgeInsets())
            
            let iconImage = PresentationResourcesChat.chatCommandPanelArrowImage(item.presentationData.theme)
            
            return (nodeLayout, { _ in
                if let strongSelf = self {
                    strongSelf.item = item
                    
                    strongSelf.separatorNode.backgroundColor = item.presentationData.theme.list.itemPlainSeparatorColor
                    if let topSeparatorNode = strongSelf.topSeparatorNode {
                        topSeparatorNode.backgroundColor = item.presentationData.theme.list.itemPlainSeparatorColor
                        // 12.0's row is the panel: it carries the opaque list background itself.
                        strongSelf.backgroundColor = item.presentationData.theme.list.plainBackgroundColor
                    }
                    strongSelf.highlightedBackgroundNode.backgroundColor = item.presentationData.theme.list.itemHighlightedBackgroundColor
                    
                    strongSelf.arrowNode.setImage(iconImage, for: [])
                    strongSelf.ephemeralIconNode.image = ephemeralIconImage
                    strongSelf.ephemeralIconNode.isHidden = ephemeralIconImage == nil

                    strongSelf.avatarNode.setPeer(context: item.context, theme: item.presentationData.theme, peer: item.command.peer, emptyColor: item.presentationData.theme.list.mediaPlaceholderColor)
                    
                    let _ = textApply()
                    
                    strongSelf.avatarNode.frame = CGRect(origin: CGPoint(x: params.leftInset + 12.0, y: floor((nodeLayout.contentSize.height - 30.0) / 2.0)), size: CGSize(width: 30.0, height: 30.0))
                    strongSelf.textNode.frame = CGRect(origin: CGPoint(x: leftInset, y: floor((nodeLayout.contentSize.height - textLayout.size.height) / 2.0)), size: textLayout.size)
                    // Unrounded, so the icon lands exactly where the run reserved its room.
                    strongSelf.ephemeralIconNode.frame = CGRect(origin: CGPoint(x: leftInset + commandSize.width + ephemeralIconOffset, y: floor((nodeLayout.contentSize.height - ephemeralIconSize.height) / 2.0)), size: ephemeralIconSize)
                    
                    let arrowSize = CGSize(width: 42.0, height: nodeLayout.contentSize.height)
                    strongSelf.arrowNode.frame = CGRect(origin: CGPoint(x: nodeLayout.size.width - arrowSize.width - params.rightInset, y: 0.0), size: arrowSize)
                    
                    if let topSeparatorNode = strongSelf.topSeparatorNode {
                        topSeparatorNode.isHidden = mergedTop
                        topSeparatorNode.frame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: params.width, height: UIScreenPixel))
                    }
                    strongSelf.separatorNode.isHidden = !mergedBottom
                    
                    strongSelf.separatorNode.frame = CGRect(origin: CGPoint(x: leftInset, y: nodeLayout.contentSize.height - UIScreenPixel), size: CGSize(width: params.width - leftInset, height: UIScreenPixel))
                    
                    strongSelf.highlightedBackgroundNode.frame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: params.width, height: nodeLayout.size.height + UIScreenPixel))
                
                    strongSelf.activateAreaNode.accessibilityLabel = "\(peerName), \(command)"
                    strongSelf.activateAreaNode.accessibilityValue = item.command.command.description
                    strongSelf.activateAreaNode.frame = CGRect(origin: .zero, size: nodeLayout.size)
                }
            })
        }
    }
    
    override func setHighlighted(_ highlighted: Bool, at point: CGPoint, animated: Bool) {
        super.setHighlighted(highlighted, at: point, animated: animated)
        
        if highlighted {
            self.highlightedBackgroundNode.alpha = 1.0
            if self.highlightedBackgroundNode.supernode == nil {
                if PatchgramDesign.isLegacyDesignEnabled {
                    self.insertSubnode(self.highlightedBackgroundNode, aboveSubnode: self.separatorNode)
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
    
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if self.arrowNode.frame.contains(point) {
            return self.arrowNode.view
        } else {
            return super.hitTest(point, with: event)
        }
    }
    
    @objc func arrowButtonPressed() {
        if let item = self.item {
            item.commandSelected(item.command, false)
        }
    }
}
