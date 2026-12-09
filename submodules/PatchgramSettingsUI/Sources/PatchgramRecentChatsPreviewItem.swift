import UIKit
import AccountContext
import AsyncDisplayKit
import ChatListUI
import Display
import ItemListUI
import PatchgramDesignCore
import SwiftSignalKit
import TelegramPresentationData
import TelegramUIPreferences
import PatchgramPreferences

final class PatchgramRecentChatsPreviewItem: ListViewItem, ItemListItem {
    let context: AccountContext
    let presentationData: ItemListPresentationData
    let settings: PatchgramRecentChatsSettings
    let sectionId: ItemListSectionId
    let tag: ItemListItemTag? = nil

    init(context: AccountContext, presentationData: ItemListPresentationData, settings: PatchgramRecentChatsSettings, sectionId: ItemListSectionId) {
        self.context = context
        self.presentationData = presentationData
        self.settings = settings
        self.sectionId = sectionId
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        Queue.mainQueue().async {
            let node = PatchgramRecentChatsPreviewItemNode()
            let itemNeighbors = itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self))
            let layout = node.layout(params: params, neighbors: itemNeighbors)
            node.contentSize = layout.contentSize
            node.insets = layout.insets
            completion(node, { (nil, { _ in node.apply(item: self, params: params, neighbors: itemNeighbors) }) })
        }
    }

    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            guard let node = node() as? PatchgramRecentChatsPreviewItemNode else { return }
            let itemNeighbors = itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self))
            completion(node.layout(params: params, neighbors: itemNeighbors), { _ in node.apply(item: self, params: params, neighbors: itemNeighbors) })
        }
    }
}

private final class PatchgramRecentChatsPreviewItemNode: ListViewItemNode, ItemListItemNode {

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
    var tag: ItemListItemTag? { return nil }
    private let backgroundNode = ASDisplayNode()
    private let maskNode = ASImageNode()
    private let arrow = UIImageView()
    private let bar = PatchgramRecentChatsBar(frame: .zero)
    private let label = UILabel()
    private var didApply = false
    private var currentSettings: PatchgramRecentChatsSettings?

    init() {
        super.init(layerBacked: false)
        self.backgroundNode.isLayerBacked = true
        self.addSubnode(self.backgroundNode)
        self.addSubnode(self.maskNode)
        self.view.addSubview(self.bar)
        self.view.addSubview(self.arrow)
        self.arrow.contentMode = .scaleAspectFit
        self.view.addSubview(self.label)
        self.label.textAlignment = .center
        self.label.font = Font.regular(13.0)
        self.bar.isUserInteractionEnabled = false
    }

    func layout(params: ListViewItemLayoutParams, neighbors: ItemListNeighbors) -> ListViewItemNodeLayout {
        return ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: 138.0), insets: itemListNeighborsGroupedInsets(neighbors, params))
    }

    func apply(item: PatchgramRecentChatsPreviewItem, params: ListViewItemLayoutParams, neighbors: ItemListNeighbors) {
        let theme = item.presentationData.theme
        let insets = itemListNeighborsGroupedInsets(neighbors, params)
        let contentHeight: CGFloat = 138.0
        self.backgroundNode.backgroundColor = theme.list.itemBlocksBackgroundColor
        self.backgroundNode.frame = CGRect(x: 0.0, y: -min(insets.top, UIScreenPixel), width: params.width, height: contentHeight + min(insets.top, UIScreenPixel) + min(insets.bottom, UIScreenPixel))
        self.maskNode.image = itemListHasRoundedBlockLayout(params) ? PresentationResourcesItemList.cornersImage(theme, top: true, bottom: false, glass: true) : nil
        self.maskNode.frame = self.backgroundNode.frame.inset(by: UIEdgeInsets(top: 0.0, left: params.leftInset, bottom: 0.0, right: params.rightInset))

        let sideInset: CGFloat = PatchgramDesign.isLegacyDesignEnabled ? 0.0 : 16.0
        let inset = params.leftInset + sideInset
        let frame = CGRect(x: inset, y: item.settings.atBottom ? 28.0 : 18.0, width: max(0.0, params.width - inset - params.rightInset - sideInset), height: PatchgramRecentChatsBar.height)
        // "Chats at Bottom" flipped in the section drops and lifts the strip, and its arrow with it, as the folder
        // preview does; every other re-layout places them at once.
        let previousSettings = self.currentSettings
        self.currentSettings = item.settings
        let animateAtBottom = self.didApply && !UIAccessibility.isReduceMotionEnabled && previousSettings != nil && previousSettings?.atBottom != item.settings.atBottom
        if animateAtBottom {
            UIView.animate(withDuration: 0.4, delay: 0.0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0.0, options: [.beginFromCurrentState, .allowUserInteraction], animations: {
                self.bar.frame = frame
            })
        } else {
            self.bar.frame = frame
        }
        let colors: [UIColor] = [.systemBlue, .systemGreen, .systemOrange, .systemPurple, .systemPink]
        let names = ["Alex", "Friends", "News", "Bot", "Topic"]
        let items = (0..<5).filter { item.settings.includesType($0) }.map { index in
            PatchgramRecentChatAvatar(id: "preview\(index)", title: names[index], color: colors[index], unreadCount: index == 0 ? 3 : 0, mentions: index == 1, reactions: index == 2, onlineUntil: index == 0 ? Int32.max : 0, videoChat: index == 1)
        }
        self.bar.update(context: item.context, theme: item.presentationData.theme, items: items, settings: item.settings, legacy: PatchgramDesign.isLegacyDesignEnabled, size: frame.size, animated: self.didApply, preview: true)
        self.arrow.image = generateTintedImage(image: UIImage(bundleImageName: "PatchgramArrowDown"), color: theme.list.itemSecondaryTextColor)
        // The arrow and the caption are centred between the insets, on the bar (they differ beside iPhone Duo's
        // strip; with equal insets this is the row's centre).
        let arrowFrame = CGRect(x: floor((params.width - 18.0 + params.leftInset - params.rightInset) * 0.5), y: 7.0, width: 18.0, height: 18.0)
        let arrowCenter = CGPoint(x: arrowFrame.midX, y: arrowFrame.midY)
        let arrowRaisedCenter = CGPoint(x: arrowFrame.midX, y: arrowFrame.midY - 8.0)
        self.arrow.isHidden = false
        self.arrow.bounds = CGRect(origin: CGPoint(), size: arrowFrame.size)
        if animateAtBottom {
            if item.settings.atBottom {
                self.arrow.center = arrowRaisedCenter
                self.arrow.alpha = 0.0
            }
            UIView.animate(withDuration: 0.4, delay: 0.0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0.0, options: [.beginFromCurrentState, .allowUserInteraction], animations: {
                self.arrow.center = item.settings.atBottom ? arrowCenter : arrowRaisedCenter
            })
            UIView.animate(withDuration: 0.25, delay: 0.0, options: [.beginFromCurrentState, .allowUserInteraction], animations: {
                self.arrow.alpha = item.settings.atBottom ? 1.0 : 0.0
            })
        } else {
            self.arrow.center = arrowCenter
            self.arrow.alpha = item.settings.atBottom ? 1.0 : 0.0
        }
        self.label.text = patchgramLocalized("Preview")
        self.label.textColor = theme.list.itemSecondaryTextColor
        self.label.frame = CGRect(x: floor((params.leftInset - params.rightInset) * 0.5), y: contentHeight - 26.0, width: params.width, height: 20.0)
        self.didApply = true
    }
}
