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
import EmojiStatusComponent
import EmojiStatusSelectionComponent
import EntityKeyboard
import PatchgramDesignCore

// Patchgram "Suggest Reaction": choose which reactions a message's context menu offers first, shown
// the way they will appear — the reaction bar above a chat bubble, as the menu draws it. Tapping one
// opens the picker and replaces that one.
//
// The chosen list only reorders what a chat already allows (see `topMessageReactions`), so nothing
// here can offer a reaction that would then be refused.

let patchgramSuggestReactionVisibleCount = 7

// MARK: - Preview item (the reaction bar over an incoming message, on the chat wallpaper)

final class PatchgramSuggestReactionPreviewItem: ListViewItem, ItemListItem {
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
    let reactions: [MessageReaction.Reaction]
    let availableReactions: AvailableReactions?
    let selectReaction: (Int, UIView) -> Void
    let moveReaction: (Int, Int) -> Void
    let sectionId: ItemListSectionId
    let systemStyle: ItemListSystemStyle

    init(
        context: AccountContext,
        presentationData: ItemListPresentationData,
        componentTheme: PresentationTheme,
        wallpaper: TelegramWallpaper,
        chatFontSize: PresentationFontSize,
        chatBubbleCorners: PresentationChatBubbleCorners,
        dateTimeFormat: PresentationDateTimeFormat,
        nameDisplayOrder: PresentationPersonNameOrder,
        strings: PresentationStrings,
        author: TelegramUser,
        reactions: [MessageReaction.Reaction],
        availableReactions: AvailableReactions?,
        selectReaction: @escaping (Int, UIView) -> Void,
        moveReaction: @escaping (Int, Int) -> Void,
        systemStyle: ItemListSystemStyle = .glass,
        sectionId: ItemListSectionId
    ) {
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
        self.reactions = reactions
        self.availableReactions = availableReactions
        self.selectReaction = selectReaction
        self.moveReaction = moveReaction
        // As in every other list item: the style is resolved once here, not wherever it is read.
        self.systemStyle = systemStyle.patchgramResolved
        self.sectionId = sectionId
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = PatchgramSuggestReactionPreviewItemNode()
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
            guard let nodeValue = node() as? PatchgramSuggestReactionPreviewItemNode else {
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
}

private final class PatchgramSuggestReactionPreviewItemNode: ListViewItemNode {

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
    private let topStripeNode: ASDisplayNode
    private let bottomStripeNode: ASDisplayNode
    private let maskNode: ASImageNode

    private var backgroundNode: WallpaperBackgroundNode?
    private let messagesContainerNode: ASDisplayNode
    private let barBackgroundNode: ASDisplayNode
    // ListView builds item nodes on a background queue, and both a `UIView` and `ASDisplayNode.view`
    // are main-thread-only — creating the container in `init` and adding it to `self.view` there
    // tripped ASDisplayNode's main-thread assertion whenever this row happened to be configured off
    // the main thread. It is made on first use (always main) and attached in `didLoad`.
    private lazy var barContainerView = UIView()
    private var reactionViews: [ComponentHostView<Empty>] = []
    private let chevronNode: ASImageNode

    private var messageNode: ListViewItemNode?
    private var avatarHeaderNode: ListViewItemHeaderNode?

    private var item: PatchgramSuggestReactionPreviewItem?

    /// Where the icons sit inside the bar, kept so a drag can lay them out again without going
    /// through a whole item layout pass.
    private var barGeometry: (iconWidth: CGFloat, spacing: CGFloat, sideInset: CGFloat)?
    /// The icon being dragged and where it currently wants to land. `visualOrder` maps a position in
    /// the bar to an index in `reactionViews`, which is how the others make room without their
    /// identities moving.
    private var draggingIndex: Int?
    private var draggingTargetIndex: Int?
    private var visualOrder: [Int] = []

    init() {
        self.topStripeNode = ASDisplayNode()
        self.topStripeNode.isLayerBacked = true
        self.bottomStripeNode = ASDisplayNode()
        self.bottomStripeNode.isLayerBacked = true
        self.maskNode = ASImageNode()

        self.messagesContainerNode = ASDisplayNode()
        self.messagesContainerNode.clipsToBounds = true
        self.messagesContainerNode.transform = CATransform3DMakeScale(1.0, -1.0, 1.0)

        self.barBackgroundNode = ASDisplayNode()
        self.barBackgroundNode.isLayerBacked = true
        self.chevronNode = ASImageNode()
        self.chevronNode.displaysAsynchronously = false

        super.init(layerBacked: false)

        self.clipsToBounds = true
        self.addSubnode(self.messagesContainerNode)
        self.addSubnode(self.barBackgroundNode)
        self.addSubnode(self.chevronNode)
    }

    override func didLoad() {
        super.didLoad()

        self.view.addSubview(self.barContainerView)

        let tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(self.barTapped(_:)))
        self.barContainerView.addGestureRecognizer(tapRecognizer)

        let longPressRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(self.barLongPressed(_:)))
        longPressRecognizer.minimumPressDuration = 0.25
        self.barContainerView.addGestureRecognizer(longPressRecognizer)
    }

    private func reactionIndex(at location: CGPoint) -> Int? {
        for (index, view) in self.reactionViews.enumerated() {
            var hitFrame = view.frame
            hitFrame.origin.y = 0.0
            hitFrame.size.height = self.barContainerView.bounds.height
            if hitFrame.contains(location) {
                return index
            }
        }
        return nil
    }

    private func iconX(position: Int) -> CGFloat {
        guard let geometry = self.barGeometry else {
            return 0.0
        }
        return geometry.sideInset + CGFloat(position) * (geometry.iconWidth + geometry.spacing)
    }

    /// Puts every icon except the dragged one at the place its current position calls for.
    private func layoutIconsForDrag(animated: Bool) {
        for (position, index) in self.visualOrder.enumerated() {
            guard index != self.draggingIndex, index < self.reactionViews.count else {
                continue
            }
            let view = self.reactionViews[index]
            var frame = view.frame
            frame.origin.x = self.iconX(position: position)
            if animated {
                UIView.animate(withDuration: 0.2, delay: 0.0, options: [.curveEaseOut], animations: {
                    view.frame = frame
                })
            } else {
                view.frame = frame
            }
        }
    }

    @objc private func barLongPressed(_ recognizer: UILongPressGestureRecognizer) {
        guard let item = self.item, let geometry = self.barGeometry else {
            return
        }
        let location = recognizer.location(in: self.barContainerView)

        switch recognizer.state {
        case .began:
            guard let index = self.reactionIndex(at: location) else {
                return
            }
            self.draggingIndex = index
            self.draggingTargetIndex = index
            self.visualOrder = Array(0 ..< self.reactionViews.count)
            let view = self.reactionViews[index]
            self.barContainerView.bringSubviewToFront(view)
            UIView.animate(withDuration: 0.15) {
                // The lift is the only sign the icon is being carried rather than tapped.
                view.transform = CGAffineTransform(scaleX: 1.25, y: 1.25)
            }
        case .changed:
            guard let draggingIndex = self.draggingIndex, draggingIndex < self.reactionViews.count else {
                return
            }
            let view = self.reactionViews[draggingIndex]
            // `center` rather than `frame`: the icon carries a scale transform while it is lifted,
            // and a frame written through a transform is not the frame that comes back out.
            view.center = CGPoint(x: location.x, y: self.barContainerView.bounds.height / 2.0)

            let step = geometry.iconWidth + geometry.spacing
            let rawPosition = (location.x - geometry.sideInset - geometry.iconWidth / 2.0) / max(1.0, step)
            let target = max(0, min(self.visualOrder.count - 1, Int(rawPosition.rounded())))
            if target != self.draggingTargetIndex {
                self.draggingTargetIndex = target
                var order = self.visualOrder
                if let currentPosition = order.firstIndex(of: draggingIndex) {
                    order.remove(at: currentPosition)
                }
                order.insert(draggingIndex, at: min(target, order.count))
                self.visualOrder = order
                self.layoutIconsForDrag(animated: true)
            }
        case .ended, .cancelled, .failed:
            guard let draggingIndex = self.draggingIndex else {
                return
            }
            let view = self.reactionViews[draggingIndex]
            let target = self.draggingTargetIndex ?? draggingIndex
            UIView.animate(withDuration: 0.2, animations: {
                view.transform = .identity
                view.frame = CGRect(origin: CGPoint(x: self.iconX(position: target), y: view.frame.origin.y), size: view.frame.size)
            })
            self.draggingIndex = nil
            self.draggingTargetIndex = nil
            if target != draggingIndex {
                // The settings write comes back as a fresh item with the icons already in this
                // order, so the animation above is only what bridges the two.
                item.moveReaction(draggingIndex, target)
            }
        default:
            break
        }
    }

    @objc private func barTapped(_ recognizer: UITapGestureRecognizer) {
        guard let item = self.item, case .ended = recognizer.state else {
            return
        }
        let location = recognizer.location(in: self.barContainerView)
        for (index, view) in self.reactionViews.enumerated() {
            // Generous vertically, exact horizontally: the icons sit in a short bar and the gaps
            // between them are the only place a tap can mean nothing.
            var hitFrame = view.frame
            hitFrame.origin.y = 0.0
            hitFrame.size.height = self.barContainerView.bounds.height
            if hitFrame.contains(location) {
                item.selectReaction(index, view)
                return
            }
        }
    }

    func asyncLayout() -> (_ item: PatchgramSuggestReactionPreviewItem, _ params: ListViewItemLayoutParams, _ neighbors: ItemListNeighbors) -> (ListViewItemNodeLayout, () -> Void) {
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

            // A fake group chat, so the message lays out with the author's avatar and name banner —
            // the same shape the context menu shows it in.
            let groupPeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: EnginePeer.Id.Id._internalFromInt64Value(1))
            let authorPeer = item.author

            var peers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>()
            peers[groupPeerId] = TelegramGroup(id: groupPeerId, title: patchgramLocalized("Preview"), photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
            peers[authorPeer.id] = authorPeer

            let message = EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: groupPeerId, namespace: 0, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 66000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: authorPeer, text: "kotakbas free bypas india", attributes: [], media: [], peers: peers, associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])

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

            let barHeight: CGFloat = 44.0
            let barTopInset: CGFloat = 12.0
            let barBottomSpacing: CGFloat = 10.0
            let iconSize = CGSize(width: 28.0, height: 28.0)
            let iconSpacing: CGFloat = 6.0
            let barSideInset: CGFloat = 10.0
            let chevronDiameter: CGFloat = 30.0

            let visibleReactions = Array(item.reactions.prefix(patchgramSuggestReactionVisibleCount))
            let barContentWidth = barSideInset * 2.0
                + CGFloat(visibleReactions.count) * iconSize.width
                + CGFloat(max(0, visibleReactions.count - 1)) * iconSpacing
                + (visibleReactions.isEmpty ? 0.0 : iconSpacing + chevronDiameter)
            let barWidth = min(params.width - params.leftInset - params.rightInset - 32.0, barContentWidth)

            let bottomInset: CGFloat = 6.0
            let contentSize = CGSize(width: params.width, height: barTopInset + barHeight + barBottomSpacing + messageHeight + bottomInset)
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
                let messageTop = barTopInset + barHeight + barBottomSpacing
                let flippedY = contentSize.height - messageTop - messageHeight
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
                    let visualHeaderTop = messageTop + messageHeight - headerHeight - 4.0
                    let headerFlippedY = contentSize.height - visualHeaderTop - headerHeight
                    headerNode.frame = CGRect(origin: CGPoint(x: 0.0, y: headerFlippedY), size: CGSize(width: params.width, height: headerHeight))
                    headerNode.updateLayout(size: contentSize, leftInset: params.leftInset, rightInset: params.rightInset, transition: .immediate)
                }

                // The bar sits where the context menu puts it: above the message, aligned to the
                // same side the bubble is on.
                let barFrame = CGRect(origin: CGPoint(x: params.leftInset + 16.0, y: barTopInset), size: CGSize(width: barWidth, height: barHeight))
                strongSelf.barBackgroundNode.frame = barFrame
                strongSelf.barBackgroundNode.backgroundColor = item.componentTheme.contextMenu.backgroundColor
                strongSelf.barBackgroundNode.cornerRadius = barHeight / 2.0
                strongSelf.barContainerView.frame = barFrame

                while strongSelf.reactionViews.count > visibleReactions.count {
                    strongSelf.reactionViews.removeLast().removeFromSuperview()
                }
                while strongSelf.reactionViews.count < visibleReactions.count {
                    let view = ComponentHostView<Empty>()
                    view.isUserInteractionEnabled = false
                    strongSelf.barContainerView.addSubview(view)
                    strongSelf.reactionViews.append(view)
                }

                strongSelf.barGeometry = (iconWidth: iconSize.width, spacing: iconSpacing, sideInset: barSideInset)
                strongSelf.visualOrder = Array(0 ..< visibleReactions.count)

                var iconX = barSideInset
                for (index, reaction) in visibleReactions.enumerated() {
                    var animationContent: EmojiStatusComponent.AnimationContent?
                    switch reaction {
                    case .builtin, .stars:
                        if let availableReactions = item.availableReactions {
                            for available in availableReactions.reactions where available.value == reaction {
                                animationContent = .file(file: available.selectAnimation._parse())
                                break
                            }
                        }
                    case let .custom(fileId):
                        animationContent = .customEmoji(fileId: fileId)
                    }
                    guard let animationContent else {
                        continue
                    }

                    let view = strongSelf.reactionViews[index]
                    let size = view.update(
                        transition: .immediate,
                        component: AnyComponent(EmojiStatusComponent(
                            context: item.context,
                            animationCache: item.context.animationCache,
                            animationRenderer: item.context.animationRenderer,
                            content: .animation(content: animationContent, size: iconSize, placeholderColor: item.presentationData.theme.list.mediaPlaceholderColor, themeColor: item.presentationData.theme.list.itemAccentColor, loopMode: .forever),
                            isVisibleForAnimations: true,
                            action: nil
                        )),
                        environment: {},
                        containerSize: iconSize
                    )
                    view.frame = CGRect(origin: CGPoint(x: iconX, y: floorToScreenPixels((barHeight - size.height) / 2.0)), size: size)
                    iconX += iconSize.width + iconSpacing
                }

                // The chevron is the menu's own "show every reaction" control, kept here so the bar
                // reads as the bar. It is not a control in this screen.
                if strongSelf.chevronNode.image == nil || strongSelf.chevronNode.image?.size.width != chevronDiameter {
                    strongSelf.chevronNode.image = generateImage(CGSize(width: chevronDiameter, height: chevronDiameter), rotatedContext: { size, context in
                        context.clear(CGRect(origin: CGPoint(), size: size))
                        context.setFillColor(item.componentTheme.contextMenu.secondaryColor.withMultipliedAlpha(0.2).cgColor)
                        context.fillEllipse(in: CGRect(origin: CGPoint(), size: size))
                        context.setStrokeColor(item.componentTheme.contextMenu.primaryColor.cgColor)
                        context.setLineWidth(1.66)
                        context.setLineCap(.round)
                        context.setLineJoin(.round)
                        context.move(to: CGPoint(x: size.width / 2.0 - 4.5, y: size.height / 2.0 - 2.0))
                        context.addLine(to: CGPoint(x: size.width / 2.0, y: size.height / 2.0 + 2.5))
                        context.addLine(to: CGPoint(x: size.width / 2.0 + 4.5, y: size.height / 2.0 - 2.0))
                        context.strokePath()
                    })
                }
                strongSelf.chevronNode.isHidden = visibleReactions.isEmpty
                strongSelf.chevronNode.frame = CGRect(
                    origin: CGPoint(x: barFrame.maxX - barSideInset - chevronDiameter, y: barFrame.minY + floorToScreenPixels((barHeight - chevronDiameter) / 2.0)),
                    size: CGSize(width: chevronDiameter, height: chevronDiameter)
                )

                if let currentBackgroundNode = currentBackgroundNode, strongSelf.backgroundNode !== currentBackgroundNode {
                    strongSelf.backgroundNode = currentBackgroundNode
                    strongSelf.insertSubnode(currentBackgroundNode, at: 0)
                }
                strongSelf.backgroundNode?.frame = CGRect(origin: CGPoint(), size: contentSize)
                strongSelf.backgroundNode?.updateLayout(size: contentSize, displayMode: .aspectFill, transition: .immediate)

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
                switch neighbors.bottom {
                case .sameSection(false):
                    strongSelf.bottomStripeNode.isHidden = false
                default:
                    hasBottomCorners = true
                    strongSelf.bottomStripeNode.isHidden = hasCorners
                }
                strongSelf.maskNode.image = hasCorners ? PresentationResourcesItemList.cornersImage(item.presentationData.theme, top: hasTopCorners, bottom: hasBottomCorners) : nil

                strongSelf.topStripeNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: layoutSize.width, height: separatorHeight))
                strongSelf.bottomStripeNode.frame = CGRect(origin: CGPoint(x: 0.0, y: contentSize.height - separatorHeight), size: CGSize(width: layoutSize.width, height: separatorHeight))
                strongSelf.maskNode.frame = CGRect(origin: CGPoint(x: params.leftInset, y: 0.0), size: CGSize(width: params.width - params.leftInset - params.rightInset, height: contentSize.height))
            })
        }
    }
}


// MARK: - Picker

/// The account's actual suggested order, shared with the real message menu.
func patchgramDefaultSuggestedReactions(availableReactions: AvailableReactions?, topReactions: [OrderedItemListEntry]) -> [MessageReaction.Reaction] {
    guard let availableReactions else {
        return []
    }
    let top = topReactions.compactMap { item -> MessageReaction.Reaction? in
        guard let recent = item.contents.get(RecentReactionItem.self) else { return nil }
        switch recent.content {
        case let .builtin(value): return .builtin(value)
        case let .custom(file): return .custom(file.fileId.id)
        case .stars: return nil
        }
    }
    return PatchgramRuntime.defaultSuggestedReactionValues(available: availableReactions.reactions.filter { $0.isEnabled }.map { $0.value }, top: top)
}

/// Opens the reaction picker over the tapped icon and puts whatever is chosen in its place.
func patchgramPresentSuggestedReactionPicker(context: AccountContext, controller: ViewController, index: Int, sourceView: UIView) {
    let _ = (combineLatest(queue: .mainQueue(),
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager),
        context.engine.stickers.availableReactions(),
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.OrderedLists.ListItems(collectionId: Namespaces.OrderedItemList.CloudTopReactions))
    )
    |> take(1)
    |> deliverOnMainQueue).start(next: { [weak controller] sharedData, availableReactions, topReactions in
        guard let controller else {
            return
        }
        let settings = sharedData
        let stored = settings.suggestReactions.compactMap(PatchgramRuntime.parseSuggestedReaction)
        // Editing one of the defaults writes the whole list down first: from then on the stored list
        // is what the bar follows, and storing one reaction alone would leave the rest to chance.
        var reactions = stored.isEmpty ? patchgramDefaultSuggestedReactions(availableReactions: availableReactions, topReactions: topReactions) : stored
        guard index < reactions.count else {
            return
        }

        var selectedItems = Set<EngineMedia.Id>()
        switch reactions[index] {
        case let .custom(fileId):
            selectedItems.insert(EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId))
        default:
            if let availableReactions {
                for available in availableReactions.reactions where available.value == reactions[index] {
                    selectedItems.insert(available.selectAnimation.fileId)
                    break
                }
            }
        }

        controller.present(EmojiStatusSelectionController(
            context: context,
            mode: .patchgramReactionSelection(completion: { reaction in
                guard let reaction else {
                    return
                }
                if let existingIndex = reactions.firstIndex(of: reaction), existingIndex != index {
                    // The bar cannot offer the same reaction twice, so the one being replaced takes
                    // the duplicate's place rather than disappearing.
                    reactions[existingIndex] = reactions[index]
                }
                reactions[index] = reaction
                let updated = reactions.compactMap(PatchgramRuntime.formatSuggestedReaction)
                PatchgramRuntime.suggestReactions = updated
                let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                    return settings.withUpdatedSuggestReactions(updated)
                }).start()
            }),
            sourceView: sourceView,
            emojiContent: EmojiPagerContentComponent.emojiInputData(
                context: context,
                animationCache: context.animationCache,
                animationRenderer: context.animationRenderer,
                isStandalone: false,
                subject: .quickReaction,
                hasTrending: false,
                topReactionItems: [],
                areUnicodeEmojiEnabled: false,
                areCustomEmojiEnabled: true,
                chatPeerId: context.account.peerId,
                selectedItems: selectedItems
            ),
            currentSelection: nil,
            destinationItemView: { [weak sourceView] in
                return sourceView
            }
        ), in: .window(.root))
    })
}

/// Moves one suggested reaction to another place in the bar. As with editing one, the first move
/// writes the whole list down: an order is only an order once every reaction in it is stored.
func patchgramMoveSuggestedReaction(context: AccountContext, fromIndex: Int, toIndex: Int) {
    let _ = (combineLatest(queue: .mainQueue(),
        patchgramSettingsSignal(accountManager: context.sharedContext.accountManager),
        context.engine.stickers.availableReactions(),
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.OrderedLists.ListItems(collectionId: Namespaces.OrderedItemList.CloudTopReactions))
    )
    |> take(1)
    |> deliverOnMainQueue).start(next: { sharedData, availableReactions, topReactions in
        let settings = sharedData
        let stored = settings.suggestReactions.compactMap(PatchgramRuntime.parseSuggestedReaction)
        var reactions = stored.isEmpty ? patchgramDefaultSuggestedReactions(availableReactions: availableReactions, topReactions: topReactions) : stored
        guard fromIndex >= 0, fromIndex < reactions.count, toIndex >= 0, toIndex < reactions.count, fromIndex != toIndex else {
            return
        }
        let reaction = reactions.remove(at: fromIndex)
        reactions.insert(reaction, at: toIndex)

        let updated = reactions.compactMap(PatchgramRuntime.formatSuggestedReaction)
        PatchgramRuntime.suggestReactions = updated
        let _ = updatePatchgramSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
            return settings.withUpdatedSuggestReactions(updated)
        }).start()
    })
}
