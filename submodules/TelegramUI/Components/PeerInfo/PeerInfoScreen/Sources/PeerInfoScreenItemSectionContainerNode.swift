import Foundation
import UIKit
import Display
import AsyncDisplayKit
import AccountContext
import TelegramPresentationData

final class PeerInfoScreenItemSectionContainerNode: ASDisplayNode {
    private let backgroundNode: ASDisplayNode
    private let topSeparatorNode: ASDisplayNode
    private let bottomSeparatorNode: ASDisplayNode
    private let itemContainerNode: ASDisplayNode

    private var conceptCardIsStyled = false

    private var currentItems: [PeerInfoScreenItem] = []
    var itemNodes: [AnyHashable: PeerInfoScreenItemNode] = [:]
    
    override init() {
        self.backgroundNode = ASDisplayNode()
        self.backgroundNode.isLayerBacked = true
        
        self.topSeparatorNode = ASDisplayNode()
        self.topSeparatorNode.isLayerBacked = true
        
        self.bottomSeparatorNode = ASDisplayNode()
        self.bottomSeparatorNode.isLayerBacked = true
        
        self.itemContainerNode = ASDisplayNode()
        self.itemContainerNode.clipsToBounds = true
        
        super.init()
        
        self.addSubnode(self.backgroundNode)
        self.addSubnode(self.itemContainerNode)
        self.addSubnode(self.topSeparatorNode)
        self.addSubnode(self.bottomSeparatorNode)
    }
    
    func update(context: AccountContext, width: CGFloat, safeInsets: UIEdgeInsets, hasCorners: Bool, presentationData: PresentationData, items: [PeerInfoScreenItem], conceptCardColor: UIColor? = nil, transition: ContainedViewLayoutTransition) -> CGFloat {
        // Patchgram Liquid Glass concept: when the screen paints a full-bleed cover behind the list
        // (`conceptCardColor` != nil), the card floats on that cover. The stock rounding is an
        // overlay image filled with `list.blocksBackgroundColor` punched out at the corners, which
        // only works while the screen behind it is that exact colour — so the concept path rounds
        // the card itself and stops the items from drawing their corner overlays (`hasCorners:
        // false`). Peers without a cover keep the stock opaque cards.
        let isConcept = conceptCardColor != nil && hasCorners
        let itemsHaveCorners = hasCorners && !isConcept

        // This card used to be a live `GlassBackgroundView`. It is not any more, and that is not a
        // downgrade: the only thing behind a card is the screen's flat cover colour (the header is
        // drawn above the scroll view, so no photo ever passes under one). Real glass over a flat
        // backdrop resolves to a flat tint — the blur and refraction have nothing to work with — but
        // a profile stacks five to eight full-width sheets that re-sample their backdrop on every
        // scroll frame, which is what was cooking the device. `itemBlocksBackgroundColor` is already
        // the cover colour lifted towards the foreground by the profile theme, i.e. the exact tint
        // the glass was resolving to, and the hairline border stands in for the specular edge.
        // `backgroundNode` is layer-backed with no content and no masksToBounds, so the rounding and
        // the border are drawn by Core Animation directly — no offscreen pass.
        self.backgroundNode.backgroundColor = presentationData.theme.list.itemBlocksBackgroundColor
        if isConcept {
            self.backgroundNode.cornerRadius = 26.0
            self.backgroundNode.borderWidth = UIScreenPixel
            self.backgroundNode.borderColor = presentationData.theme.list.itemBlocksSeparatorColor.cgColor
            self.conceptCardIsStyled = true
        } else if self.conceptCardIsStyled {
            self.conceptCardIsStyled = false
            self.backgroundNode.cornerRadius = 0.0
            self.backgroundNode.borderWidth = 0.0
            self.backgroundNode.borderColor = nil
        }
        self.topSeparatorNode.backgroundColor = presentationData.theme.list.itemBlocksSeparatorColor
        self.bottomSeparatorNode.backgroundColor = presentationData.theme.list.itemBlocksSeparatorColor

        self.topSeparatorNode.isHidden = hasCorners
        self.bottomSeparatorNode.isHidden = hasCorners

        var contentHeight: CGFloat = 0.0
        var contentWithBackgroundHeight: CGFloat = 0.0
        var contentWithBackgroundOffset: CGFloat = 0.0
        
        for i in 0 ..< items.count {
            let item = items[i]
            
            let itemNode: PeerInfoScreenItemNode
            var wasAdded = false
            if let current = self.itemNodes[item.id] {
                itemNode = current
            } else {
                wasAdded = true
                itemNode = item.node()
                self.itemNodes[item.id] = itemNode
                self.itemContainerNode.addSubnode(itemNode)
                itemNode.bringToFrontForHighlight = { [weak self, weak itemNode] in
                    guard let strongSelf = self, let itemNode = itemNode else {
                        return
                    }
                    strongSelf.view.bringSubviewToFront(itemNode.view)
                }
            }
            
            let itemTransition: ContainedViewLayoutTransition = wasAdded ? .immediate : transition
            
            let topItem: PeerInfoScreenItem?
            if i == 0 {
                topItem = nil
            } else if items[i - 1] is PeerInfoScreenHeaderItem {
                topItem = nil
            } else {
                topItem = items[i - 1]
            }
            
            let bottomItem: PeerInfoScreenItem?
            if i == items.count - 1 {
                bottomItem = nil
            } else if items[i + 1] is PeerInfoScreenCommentItem {
                bottomItem = nil
            } else {
                bottomItem = items[i + 1]
            }
            
            let itemHeight = itemNode.update(context: context, width: width, safeInsets: safeInsets, presentationData: presentationData, item: item, topItem: topItem, bottomItem: bottomItem, hasCorners: itemsHaveCorners, transition: itemTransition)
            let itemFrame = CGRect(origin: CGPoint(x: 0.0, y: contentHeight), size: CGSize(width: width, height: itemHeight))
            itemTransition.updateFrame(node: itemNode, frame: itemFrame)
            if wasAdded {
                itemNode.alpha = 0.0
                let alphaTransition: ContainedViewLayoutTransition = transition.isAnimated ? .animated(duration: 0.35, curve: .linear) : .immediate
                alphaTransition.updateAlpha(node: itemNode, alpha: 1.0)
            }
            
            if item is PeerInfoScreenCommentItem {
            } else {
                contentWithBackgroundHeight += itemHeight
            }
            contentHeight += itemHeight
            
            if item is PeerInfoScreenHeaderItem {
                contentWithBackgroundOffset = contentHeight
            }
        }
        
        var removeIds: [AnyHashable] = []
        for (id, _) in self.itemNodes {
            if !items.contains(where: { $0.id == id }) {
                removeIds.append(id)
            }
        }
        for id in removeIds {
            if let itemNode = self.itemNodes.removeValue(forKey: id) {
                itemNode.view.superview?.sendSubviewToBack(itemNode.view)
                transition.updateAlpha(node: itemNode, alpha: 0.0, completion: { [weak itemNode] _ in
                    itemNode?.removeFromSupernode()
                })
            }
        }
        
        transition.updateFrame(node: self.itemContainerNode, frame: CGRect(origin: CGPoint(), size: CGSize(width: width, height: contentHeight)))
        let backgroundFrame = CGRect(origin: CGPoint(x: 0.0, y: contentWithBackgroundOffset), size: CGSize(width: width, height: max(0.0, contentWithBackgroundHeight - contentWithBackgroundOffset)))
        transition.updateFrame(node: self.backgroundNode, frame: backgroundFrame)

        // The press highlight is drawn by the item, which is a plain rectangle, so on the concept
        // card it painted square over the card's rounded corners. The stock path never shows this:
        // its items cover their own corners with an overlay filled in `blocksBackgroundColor`, which
        // hides the highlight there too — but that overlay is disabled here, since the colour behind
        // a concept card is the cover, not `blocksBackgroundColor`.
        //
        // Rounding the item container instead would clip at the container's edges, and a section
        // with a header above the card or a comment below it (the personal channel header, the
        // verification note) has the card ending somewhere in the middle. So the rounding goes on
        // whichever items actually sit at the card's edges, found by frame rather than by index.
        for (_, itemNode) in self.itemNodes {
            var corners: CACornerMask = []
            if isConcept && !backgroundFrame.height.isZero {
                let itemFrame = itemNode.frame
                if abs(itemFrame.minY - backgroundFrame.minY) < 0.5 {
                    corners.insert(.layerMinXMinYCorner)
                    corners.insert(.layerMaxXMinYCorner)
                }
                if abs(itemFrame.maxY - backgroundFrame.maxY) < 0.5 {
                    corners.insert(.layerMinXMaxYCorner)
                    corners.insert(.layerMaxXMaxYCorner)
                }
            }
            if corners.isEmpty {
                if itemNode.layer.masksToBounds {
                    itemNode.layer.masksToBounds = false
                    itemNode.layer.cornerRadius = 0.0
                }
            } else {
                itemNode.layer.cornerRadius = 26.0
                itemNode.layer.maskedCorners = corners
                itemNode.layer.masksToBounds = true
            }
        }

        transition.updateFrame(node: self.topSeparatorNode, frame: CGRect(origin: CGPoint(x: 0.0, y: contentWithBackgroundOffset - UIScreenPixel), size: CGSize(width: width, height: UIScreenPixel)))
        transition.updateFrame(node: self.bottomSeparatorNode, frame: CGRect(origin: CGPoint(x: 0.0, y: contentWithBackgroundHeight), size: CGSize(width: width, height: UIScreenPixel)))
        
        if contentHeight.isZero {
            transition.updateAlpha(node: self.topSeparatorNode, alpha: 0.0)
            transition.updateAlpha(node: self.bottomSeparatorNode, alpha: 0.0)
        } else {
            transition.updateAlpha(node: self.topSeparatorNode, alpha: 1.0)
            transition.updateAlpha(node: self.bottomSeparatorNode, alpha: 1.0)
        }
        
        return contentHeight
    }
    
    func animateErrorIfNeeded() {
        for (_, itemNode) in self.itemNodes {
            if let itemNode = itemNode as? PeerInfoScreenMultilineInputItemNode {
                itemNode.animateErrorIfNeeded()
            }
        }
    }
}
