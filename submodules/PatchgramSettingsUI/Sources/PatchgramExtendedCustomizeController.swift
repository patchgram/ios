import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramPresentationData
import TelegramUIPreferences
import PatchgramPreferences
import ItemListUI
import PresentationDataUtils
import AccountContext
import WallpaperBackgroundNode
import ComponentFlow
import SliderComponent
import PatchgramDesignCore

// Patchgram "Extended essentials — Customize": tune how a saved deleted / edited message is drawn
// (whole-message opacity + indicator-icon colour), with a live themed chat-bubble preview.

private enum PatchgramExtendedMarkerKind {
    case deleted
    case edited
}

// MARK: - Preview item (one incoming group message with avatar + name banner, on the chat wallpaper)

private final class PatchgramExtendedPreviewItem: ListViewItem, ItemListItem {
    let context: AccountContext
    let presentationData: ItemListPresentationData
    let componentTheme: PresentationTheme
    let wallpaper: TelegramWallpaper
    let chatFontSize: PresentationFontSize
    let chatBubbleCorners: PresentationChatBubbleCorners
    let dateTimeFormat: PresentationDateTimeFormat
    let nameDisplayOrder: PresentationPersonNameOrder
    let strings: PresentationStrings
    let author: TelegramUser
    let markerKind: PatchgramExtendedMarkerKind
    // Included in the item identity so the list rebuilds the bubble when these change.
    let opacity: Int32
    let iconColor: Int32?
    let systemStyle: ItemListSystemStyle
    let sectionId: ItemListSectionId

    init(context: AccountContext, presentationData: ItemListPresentationData, componentTheme: PresentationTheme, wallpaper: TelegramWallpaper, chatFontSize: PresentationFontSize, chatBubbleCorners: PresentationChatBubbleCorners, dateTimeFormat: PresentationDateTimeFormat, nameDisplayOrder: PresentationPersonNameOrder, strings: PresentationStrings, author: TelegramUser, markerKind: PatchgramExtendedMarkerKind, opacity: Int32, iconColor: Int32?, systemStyle: ItemListSystemStyle = .glass, sectionId: ItemListSectionId) {
        self.context = context
        self.presentationData = presentationData
        self.componentTheme = componentTheme
        self.wallpaper = wallpaper
        self.chatFontSize = chatFontSize
        self.chatBubbleCorners = chatBubbleCorners
        self.dateTimeFormat = dateTimeFormat
        self.nameDisplayOrder = nameDisplayOrder
        self.strings = strings
        self.author = author
        self.markerKind = markerKind
        self.opacity = opacity
        self.iconColor = iconColor
        self.systemStyle = systemStyle.patchgramResolved
        self.sectionId = sectionId
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = PatchgramExtendedPreviewItemNode()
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
            if let nodeValue = node() as? PatchgramExtendedPreviewItemNode {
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

private final class PatchgramExtendedPreviewItemNode: ListViewItemNode {
    private var backgroundNode: WallpaperBackgroundNode?
    private let topStripeNode: ASDisplayNode
    private let bottomStripeNode: ASDisplayNode
    private let maskNode: ASImageNode
    private let messagesContainerNode: ASDisplayNode

    private var messageNode: ListViewItemNode?
    private var avatarHeaderNode: ListViewItemHeaderNode?

    private var item: PatchgramExtendedPreviewItem?

    init() {
        self.topStripeNode = ASDisplayNode()
        self.topStripeNode.isLayerBacked = true
        self.bottomStripeNode = ASDisplayNode()
        self.bottomStripeNode.isLayerBacked = true
        self.maskNode = ASImageNode()

        self.messagesContainerNode = ASDisplayNode()
        self.messagesContainerNode.clipsToBounds = true
        self.messagesContainerNode.transform = CATransform3DMakeScale(1.0, -1.0, 1.0)

        super.init(layerBacked: false)

        self.clipsToBounds = true
        self.addSubnode(self.messagesContainerNode)
    }

    func asyncLayout() -> (_ item: PatchgramExtendedPreviewItem, _ params: ListViewItemLayoutParams, _ neighbors: ItemListNeighbors) -> (ListViewItemNodeLayout, () -> Void) {
        var currentBackgroundNode = self.backgroundNode
        let currentMessageNode = self.messageNode

        return { item, params, neighbors in
            // WallpaperBackgroundNodeImpl's init adds its portal source views through `self.view`,
            // which is main-thread-only, while this closure is the async measure pass — creating it
            // here aborted the app on any build with assertions compiled in. The list never blocks
            // the main thread waiting on this worker, and Queue.sync runs inline when it is already
            // the main thread, so the hop is safe in both directions.
            Queue.mainQueue().sync {
                if currentBackgroundNode == nil {
                    currentBackgroundNode = createWallpaperBackgroundNode(context: item.context, forChatDisplay: false)
                }
                currentBackgroundNode?.update(wallpaper: item.wallpaper, animated: false)
                currentBackgroundNode?.updateBubbleTheme(bubbleTheme: item.componentTheme, bubbleCorners: item.chatBubbleCorners)
            }

            // A fake group chat so the message lays out with the author's avatar slot + name banner.
            let groupPeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: EnginePeer.Id.Id._internalFromInt64Value(1))
            let authorPeer = item.author

            var peers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>()
            peers[groupPeerId] = TelegramGroup(id: groupPeerId, title: patchgramLocalized("Preview"), photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
            peers[authorPeer.id] = authorPeer

            let markerAttributes: [MessageAttribute]
            switch item.markerKind {
            case .deleted:
                markerAttributes = [PatchgramDeletedMessageAttribute()]
            case .edited:
                markerAttributes = [PatchgramEditHistoryAttribute(entries: [PatchgramEditHistoryEntry(date: 66000, text: "old text")])]
            }

            let message = EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: groupPeerId, namespace: 0, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 66000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: authorPeer, text: "kotakbas free bypas india", attributes: markerAttributes, media: [], peers: peers, associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])

            let messageItem = item.context.sharedContext.makeChatMessagePreviewItem(context: item.context, messages: [EngineMessage(message)], theme: item.componentTheme, strings: item.strings, wallpaper: item.wallpaper, fontSize: item.chatFontSize, chatBubbleCorners: item.chatBubbleCorners, dateTimeFormat: item.dateTimeFormat, nameOrder: item.nameDisplayOrder, forcedResourceStatus: nil, tapMessage: nil, clickThroughMessage: nil, backgroundNode: currentBackgroundNode, availableReactions: nil, accountPeer: nil, isCentered: false, isPreview: true, isStandalone: false, rank: nil, rankRole: nil, showTextAsPlaceholder: false)
            let headerItem = item.context.sharedContext.makeChatMessageAvatarHeaderItem(context: item.context, timestamp: 66000, peer: EnginePeer(authorPeer), message: EngineMessage(message), theme: item.componentTheme, strings: item.strings, wallpaper: item.wallpaper, fontSize: item.chatFontSize, chatBubbleCorners: item.chatBubbleCorners, dateTimeFormat: item.dateTimeFormat, nameOrder: item.nameDisplayOrder)

            let messageParams = ListViewItemLayoutParams(width: params.width, leftInset: params.leftInset, rightInset: params.rightInset, availableHeight: params.availableHeight)

            var messageNode: ListViewItemNode
            if let currentMessageNode = currentMessageNode {
                messageNode = currentMessageNode
                messageItem.updateNode(async: { $0() }, node: { currentMessageNode }, params: messageParams, neighbors: .none, animation: .None, completion: { layout, apply in
                    currentMessageNode.contentSize = layout.contentSize
                    currentMessageNode.insets = layout.insets
                    currentMessageNode.frame = CGRect(origin: currentMessageNode.frame.origin, size: CGSize(width: messageParams.width, height: layout.size.height))
                    currentMessageNode.isUserInteractionEnabled = false
                    apply(ListViewItemApply())
                })
            } else {
                messageNode = patchgramConfiguredMessagePreviewNode(item: messageItem, params: messageParams)
                messageNode.subnodeTransform = CATransform3DMakeScale(-1.0, 1.0, 1.0)
                messageNode.isUserInteractionEnabled = false
            }

            let messageHeight = max(messageNode.frame.height, messageNode.contentSize.height)
            let topInset: CGFloat = 4.0
            let bottomInset: CGFloat = 4.0
            let contentSize = CGSize(width: params.width, height: topInset + messageHeight + bottomInset)
            let insets = itemListNeighborsGroupedInsets(neighbors, params)
            let separatorHeight = UIScreenPixel
            let layout = ListViewItemNodeLayout(contentSize: contentSize, insets: insets)
            let layoutSize = layout.size

            return (layout, { [weak self] in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.item = item
                strongSelf.messageNode = messageNode
                strongSelf.messagesContainerNode.frame = CGRect(origin: CGPoint(), size: contentSize)

                if messageNode.supernode == nil {
                    strongSelf.messagesContainerNode.addSubnode(messageNode)
                }
                // The container is Y-flipped, so a node placed at flipped y appears at
                // (contentHeight - y - height) on screen.
                let flippedY = contentSize.height - topInset - messageHeight
                messageNode.frame = CGRect(origin: CGPoint(x: 0.0, y: flippedY), size: CGSize(width: params.width, height: messageHeight))
                messageNode.updateFrame(messageNode.frame, within: contentSize)

                if strongSelf.avatarHeaderNode == nil {
                    let headerNode = headerItem.node(synchronousLoad: true)
                    headerNode.subnodeTransform = CATransform3DMakeScale(-1.0, 1.0, 1.0)
                    strongSelf.messagesContainerNode.addSubnode(headerNode)
                    strongSelf.avatarHeaderNode = headerNode
                }
                if let headerNode = strongSelf.avatarHeaderNode {
                    let headerHeight: CGFloat = 34.0
                    let visualHeaderTop = topInset + messageHeight - headerHeight - 4.0
                    let headerFlippedY = contentSize.height - visualHeaderTop - headerHeight
                    headerNode.frame = CGRect(origin: CGPoint(x: 0.0, y: headerFlippedY), size: CGSize(width: params.width, height: headerHeight))
                    headerNode.updateLayout(size: contentSize, leftInset: params.leftInset, rightInset: params.rightInset, transition: .immediate)
                }

                if let currentBackgroundNode = currentBackgroundNode, strongSelf.backgroundNode !== currentBackgroundNode {
                    strongSelf.backgroundNode = currentBackgroundNode
                    strongSelf.insertSubnode(currentBackgroundNode, at: 0)
                }
                strongSelf.topStripeNode.backgroundColor = item.presentationData.theme.list.itemBlocksSeparatorColor
                strongSelf.bottomStripeNode.backgroundColor = item.presentationData.theme.list.itemBlocksSeparatorColor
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
                strongSelf.maskNode.image = hasCorners ? PresentationResourcesItemList.cornersImage(item.presentationData.theme, top: hasTopCorners, bottom: hasBottomCorners, glass: item.systemStyle == .glass) : nil

                let backgroundFrame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: params.width, height: contentSize.height + min(insets.top, separatorHeight) + min(insets.bottom, separatorHeight)))
                if let backgroundNode = strongSelf.backgroundNode {
                    backgroundNode.frame = backgroundFrame.insetBy(dx: 0.0, dy: -100.0)
                    backgroundNode.updateLayout(size: backgroundNode.bounds.size, displayMode: .aspectFill, transition: .immediate)
                }
                strongSelf.maskNode.frame = backgroundFrame.inset(by: UIEdgeInsets(top: 0.0, left: params.leftInset, bottom: 0.0, right: params.rightInset))
                strongSelf.topStripeNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: layoutSize.width, height: separatorHeight))
                strongSelf.bottomStripeNode.frame = CGRect(origin: CGPoint(x: bottomStripeInset, y: contentSize.height + bottomStripeOffset), size: CGSize(width: layoutSize.width - bottomStripeInset, height: separatorHeight))
            })
        }
    }

    // Applies the current PatchgramRuntime opacity to the shown message right away, without
    // implicit animations, so the preview tracks the slider in the same frame.
    func reapplyOpacity() {
        guard let messageNode = self.messageNode as? PatchgramExtendedOpacityReapplying else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        messageNode.patchgramReapplyExtendedOpacity()
        CATransaction.commit()
    }

    override func animateInsertion(_ currentTimestamp: Double, duration: Double, options: ListViewItemAnimationOptions) {
        self.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.4)
    }

    override func animateRemoved(_ currentTimestamp: Double, duration: Double) {
        self.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false)
    }
}

// MARK: - Opacity slider item (1...100 %)

private final class PatchgramExtendedOpacityItem: ListViewItem, ItemListItem {
    let theme: PresentationTheme
    let systemStyle: ItemListSystemStyle
    let value: Int32
    let sectionId: ItemListSectionId
    let updated: (Int32) -> Void
    let tag: ItemListItemTag? = nil

    init(theme: PresentationTheme, systemStyle: ItemListSystemStyle = .glass, value: Int32, sectionId: ItemListSectionId, updated: @escaping (Int32) -> Void) {
        self.theme = theme
        self.systemStyle = systemStyle.patchgramResolved
        self.value = value
        self.sectionId = sectionId
        self.updated = updated
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = PatchgramExtendedOpacityItemNode()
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
            if let nodeValue = node() as? PatchgramExtendedOpacityItemNode {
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

private final class PatchgramExtendedOpacityItemNode: ListViewItemNode, ItemListItemNode {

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
    private let valueNode: TextNode
    private let slider = ComponentView<Empty>()

    private var item: PatchgramExtendedOpacityItem?
    // Same as the value slider in PatchgramSettingsController: report only whole-value changes and
    // keep the thumb under the finger instead of snapping it back to the stored value on each rebuild.
    private var userSliderValue: CGFloat?
    private var lastReportedValue: Int32?
    private var valueLabelLayout: (theme: PresentationTheme, width: CGFloat, rightInset: CGFloat)?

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
        self.valueNode = TextNode()
        self.valueNode.isUserInteractionEnabled = false

        super.init(layerBacked: false)

        self.addSubnode(self.titleNode)
        self.addSubnode(self.valueNode)
    }

    // Sets the percentage label at once, for the value the finger just produced, rather than when the
    // settings write comes back as a rebuild.
    private func updateValueLabel(_ value: Int32) {
        guard let (theme, width, rightInset) = self.valueLabelLayout else {
            return
        }
        let (valueLayout, valueApply) = TextNode.asyncLayout(self.valueNode)(TextNodeLayoutArguments(attributedString: NSAttributedString(string: "\(value)%", font: Font.regular(17.0), textColor: theme.list.itemSecondaryTextColor), backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: width, height: .greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
        let _ = valueApply()
        self.valueNode.frame = CGRect(origin: CGPoint(x: width - rightInset - 16.0 - valueLayout.size.width, y: 14.0), size: valueLayout.size)
    }

    func asyncLayout() -> (_ item: PatchgramExtendedOpacityItem, _ params: ListViewItemLayoutParams, _ neighbors: ItemListNeighbors) -> (ListViewItemNodeLayout, () -> Void) {
        let makeTitleLayout = TextNode.asyncLayout(self.titleNode)
        let makeValueLayout = TextNode.asyncLayout(self.valueNode)

        return { item, params, neighbors in
            let leftInset: CGFloat = 16.0 + params.leftInset
            let value = max(1, min(100, item.value))

            let (titleLayout, titleApply) = makeTitleLayout(TextNodeLayoutArguments(attributedString: NSAttributedString(string: patchgramLocalized("Opacity"), font: Font.regular(17.0), textColor: item.theme.list.itemPrimaryTextColor), backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: params.width, height: .greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
            let (valueLayout, valueApply) = makeValueLayout(TextNodeLayoutArguments(attributedString: NSAttributedString(string: "\(value)%", font: Font.regular(17.0), textColor: item.theme.list.itemSecondaryTextColor), backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: params.width, height: .greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))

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
                let _ = valueApply()
                strongSelf.titleNode.frame = CGRect(origin: CGPoint(x: leftInset, y: 14.0), size: titleLayout.size)
                strongSelf.valueNode.frame = CGRect(origin: CGPoint(x: params.width - params.rightInset - 16.0 - valueLayout.size.width, y: 14.0), size: valueLayout.size)
                strongSelf.valueLabelLayout = (item.theme, params.width, params.rightInset)

                // An outside change moves the thumb as before. While a reported value has not come
                // back yet, a rebuild carrying an older value is the list catching up with the finger.
                let awaitsReportedValue = strongSelf.lastReportedValue != nil && strongSelf.lastReportedValue != value
                if !awaitsReportedValue, let userSliderValue = strongSelf.userSliderValue, Int32(max(1.0, min(100.0, userSliderValue.rounded()))) != value {
                    strongSelf.userSliderValue = nil
                }
                if strongSelf.lastReportedValue == value {
                    strongSelf.lastReportedValue = nil
                } else if let lastReportedValue = strongSelf.lastReportedValue {
                    // A rebuild that still carries an older stored value must not pull the label back.
                    strongSelf.updateValueLabel(lastReportedValue)
                }

                let sliderSize = strongSelf.slider.update(
                    transition: .immediate,
                    component: AnyComponent(
                        SliderComponent(
                            content: .continuous(.init(
                                value: strongSelf.userSliderValue ?? CGFloat(value),
                                range: 1.0 ... 100.0,
                                valueUpdated: { [weak self] newValue in
                                    guard let self, let item = self.item else {
                                        return
                                    }
                                    self.userSliderValue = newValue
                                    let roundedValue = Int32(max(1.0, min(100.0, newValue.rounded())))
                                    if roundedValue != (self.lastReportedValue ?? max(1, min(100, item.value))) {
                                        self.lastReportedValue = roundedValue
                                        self.updateValueLabel(roundedValue)
                                        item.updated(roundedValue)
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
                if let sliderView = strongSelf.slider.view {
                    if sliderView.superview == nil {
                        strongSelf.view.addSubview(sliderView)
                    }
                    // Centred between the insets it is sized to (they differ beside iPhone Duo's strip).
                    sliderView.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((params.width - sliderSize.width + params.leftInset - params.rightInset) / 2.0), y: 44.0), size: sliderSize)
                }
            })
        }
    }
}

// MARK: - Controller

private final class PatchgramExtendedCustomizeArguments {
    let context: AccountContext
    let updateDeletedOpacity: (Int32) -> Void
    let updateDeletedIconColor: (Int32?) -> Void
    let openDeletedCustomColor: () -> Void
    let updateEditedOpacity: (Int32) -> Void
    let updateEditedIconColor: (Int32?) -> Void
    let openEditedCustomColor: () -> Void

    init(context: AccountContext, updateDeletedOpacity: @escaping (Int32) -> Void, updateDeletedIconColor: @escaping (Int32?) -> Void, openDeletedCustomColor: @escaping () -> Void, updateEditedOpacity: @escaping (Int32) -> Void, updateEditedIconColor: @escaping (Int32?) -> Void, openEditedCustomColor: @escaping () -> Void) {
        self.context = context
        self.updateDeletedOpacity = updateDeletedOpacity
        self.updateDeletedIconColor = updateDeletedIconColor
        self.openDeletedCustomColor = openDeletedCustomColor
        self.updateEditedOpacity = updateEditedOpacity
        self.updateEditedIconColor = updateEditedIconColor
        self.openEditedCustomColor = openEditedCustomColor
    }
}

private enum PatchgramExtendedCustomizeSection: Int32 {
    case deleted
    case edited
}

private enum PatchgramExtendedCustomizeEntry: ItemListNodeEntry {
    case deletedHeader
    case deletedPreview(PresentationData, TelegramUser, Int32, Int32?)
    case deletedOpacity(PresentationTheme, Int32)
    case deletedColor(PresentationTheme, Int32?)
    case editedHeader
    case editedPreview(PresentationData, TelegramUser, Int32, Int32?)
    case editedOpacity(PresentationTheme, Int32)
    case editedColor(PresentationTheme, Int32?)

    var section: ItemListSectionId {
        switch self {
        case .deletedHeader, .deletedPreview, .deletedOpacity, .deletedColor:
            return PatchgramExtendedCustomizeSection.deleted.rawValue
        case .editedHeader, .editedPreview, .editedOpacity, .editedColor:
            return PatchgramExtendedCustomizeSection.edited.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .deletedHeader:
            return 0
        case .deletedPreview:
            return 1
        case .deletedOpacity:
            return 2
        case .deletedColor:
            return 3
        case .editedHeader:
            return 4
        case .editedPreview:
            return 5
        case .editedOpacity:
            return 6
        case .editedColor:
            return 7
        }
    }

    static func <(lhs: PatchgramExtendedCustomizeEntry, rhs: PatchgramExtendedCustomizeEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    static func ==(lhs: PatchgramExtendedCustomizeEntry, rhs: PatchgramExtendedCustomizeEntry) -> Bool {
        switch (lhs, rhs) {
        case (.deletedHeader, .deletedHeader), (.editedHeader, .editedHeader):
            return true
        // Opacity is left out on purpose: the slider applies it to the shown preview directly
        // (`reapplyOpacity`), and relaying the whole message on every step of a drag queued layouts
        // behind the finger, so the preview eased in late instead of following it.
        case let (.deletedPreview(lData, lAuthor, _, lColor), .deletedPreview(rData, rAuthor, _, rColor)),
             let (.editedPreview(lData, lAuthor, _, lColor), .editedPreview(rData, rAuthor, _, rColor)):
            return lData.theme === rData.theme && lData.chatWallpaper == rData.chatWallpaper && lAuthor == rAuthor && lColor == rColor
        case let (.deletedOpacity(lTheme, lValue), .deletedOpacity(rTheme, rValue)),
             let (.editedOpacity(lTheme, lValue), .editedOpacity(rTheme, rValue)):
            return lTheme === rTheme && lValue == rValue
        case let (.deletedColor(lTheme, lValue), .deletedColor(rTheme, rValue)),
             let (.editedColor(lTheme, lValue), .editedColor(rTheme, rValue)):
            return lTheme === rTheme && lValue == rValue
        default:
            return false
        }
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PatchgramExtendedCustomizeArguments
        switch self {
        case .deletedHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("DELETED MESSAGES"), sectionId: self.section)
        case let .deletedPreview(data, author, opacity, iconColor):
            return PatchgramExtendedPreviewItem(context: arguments.context, presentationData: presentationData, componentTheme: data.theme, wallpaper: data.chatWallpaper, chatFontSize: data.chatFontSize, chatBubbleCorners: data.chatBubbleCorners, dateTimeFormat: data.dateTimeFormat, nameDisplayOrder: data.nameDisplayOrder, strings: data.strings, author: author, markerKind: .deleted, opacity: opacity, iconColor: iconColor, sectionId: self.section)
        case let .deletedOpacity(theme, value):
            return PatchgramExtendedOpacityItem(theme: theme, value: value, sectionId: self.section, updated: { newValue in
                arguments.updateDeletedOpacity(newValue)
            })
        case let .deletedColor(theme, value):
            return PatchgramColorSwatchItem(theme: theme, title: patchgramLocalized("Icon color"), value: value, sectionId: self.section, updated: { newValue in
                arguments.updateDeletedIconColor(newValue)
            }, openCustom: {
                arguments.openDeletedCustomColor()
            })
        case .editedHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: patchgramLocalized("EDITED MESSAGES"), sectionId: self.section)
        case let .editedPreview(data, author, opacity, iconColor):
            return PatchgramExtendedPreviewItem(context: arguments.context, presentationData: presentationData, componentTheme: data.theme, wallpaper: data.chatWallpaper, chatFontSize: data.chatFontSize, chatBubbleCorners: data.chatBubbleCorners, dateTimeFormat: data.dateTimeFormat, nameDisplayOrder: data.nameDisplayOrder, strings: data.strings, author: author, markerKind: .edited, opacity: opacity, iconColor: iconColor, sectionId: self.section)
        case let .editedOpacity(theme, value):
            return PatchgramExtendedOpacityItem(theme: theme, value: value, sectionId: self.section, updated: { newValue in
                arguments.updateEditedOpacity(newValue)
            })
        case let .editedColor(theme, value):
            return PatchgramColorSwatchItem(theme: theme, title: patchgramLocalized("Icon color"), value: value, sectionId: self.section, updated: { newValue in
                arguments.updateEditedIconColor(newValue)
            }, openCustom: {
                arguments.openEditedCustomColor()
            })
        }
    }
}

public func patchgramExtendedCustomizeController(context: AccountContext) -> ViewController {
    let updateSettings: (@escaping (PatchgramSettings) -> PatchgramSettings) -> Void = { f in
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, f).start()
    }

    let updateDeletedIconColor: (Int32?) -> Void = { value in
        PatchgramRuntime.deletedMessageIconColor = value.map(Int64.init) ?? -1
        updateSettings { $0.withUpdatedDeletedMessageIconColor(value) }
    }
    let updateEditedIconColor: (Int32?) -> Void = { value in
        PatchgramRuntime.editedMessageIconColor = value.map(Int64.init) ?? -1
        updateSettings { $0.withUpdatedEditedMessageIconColor(value) }
    }
    var presentColorPickerImpl: ((Int32?, @escaping (Int32) -> Void) -> Void)?
    var reapplyPreviewOpacityImpl: (() -> Void)?

    let arguments = PatchgramExtendedCustomizeArguments(
        context: context,
        updateDeletedOpacity: { value in
            PatchgramRuntime.deletedMessageOpacity = value
            reapplyPreviewOpacityImpl?()
            updateSettings { $0.withUpdatedDeletedMessageOpacity(value) }
        },
        updateDeletedIconColor: updateDeletedIconColor,
        openDeletedCustomColor: {
            let current: Int32? = PatchgramRuntime.deletedMessageIconColor >= 0 ? Int32(PatchgramRuntime.deletedMessageIconColor) : nil
            presentColorPickerImpl?(current, updateDeletedIconColor)
        },
        updateEditedOpacity: { value in
            PatchgramRuntime.editedMessageOpacity = value
            reapplyPreviewOpacityImpl?()
            updateSettings { $0.withUpdatedEditedMessageOpacity(value) }
        },
        updateEditedIconColor: updateEditedIconColor,
        openEditedCustomColor: {
            let current: Int32? = PatchgramRuntime.editedMessageIconColor >= 0 ? Int32(PatchgramRuntime.editedMessageIconColor) : nil
            presentColorPickerImpl?(current, updateEditedIconColor)
        }
    )

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager),
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
    )
    |> deliverOnMainQueue
    |> map { presentationData, sharedData, accountPeer -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let settings = sharedData

        // Use a NON-account peer id so the message is treated as incoming (left-aligned, with the
        // author's name banner + avatar); keep the account user's name / avatar / colour so it still
        // reads as the local user. If the author id were the account's, the bubble would render as
        // an outgoing message with no name and the avatar detached on the far side.
        let displayAuthorId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(2))
        let author: TelegramUser
        if let accountPeer, case let .user(user) = accountPeer {
            author = TelegramUser(id: displayAuthorId, accessHash: user.accessHash, firstName: user.firstName ?? "User", lastName: user.lastName, username: nil, phone: nil, photo: user.photo, botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: user.nameColor ?? .preset(.blue), backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        } else {
            author = TelegramUser(id: displayAuthorId, accessHash: nil, firstName: "User", lastName: "", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: .preset(.blue), backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        }

        var entries: [PatchgramExtendedCustomizeEntry] = []
        entries.append(.deletedHeader)
        entries.append(.deletedPreview(presentationData, author, settings.deletedMessageOpacity, settings.deletedMessageIconColor))
        entries.append(.deletedOpacity(presentationData.theme, settings.deletedMessageOpacity))
        entries.append(.deletedColor(presentationData.theme, settings.deletedMessageIconColor))
        entries.append(.editedHeader)
        entries.append(.editedPreview(presentationData, author, settings.editedMessageOpacity, settings.editedMessageIconColor))
        entries.append(.editedOpacity(presentationData.theme, settings.editedMessageOpacity))
        entries.append(.editedColor(presentationData.theme, settings.editedMessageIconColor))

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(patchgramLocalized("Customize")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: patchgramLocalized("Back")))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: false)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    reapplyPreviewOpacityImpl = { [weak controller] in
        controller?.forEachItemNode { itemNode in
            (itemNode as? PatchgramExtendedPreviewItemNode)?.reapplyOpacity()
        }
    }
    presentColorPickerImpl = { [weak controller] current, onSelect in
        guard let controller else {
            return
        }
        presentPatchgramColorPicker(from: controller, current: current, onSelect: onSelect)
    }
    return controller
}
