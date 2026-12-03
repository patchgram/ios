import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramPresentationData
import TelegramStringFormatting
import AccountContext
import WallpaperBackgroundNode
import UndoUI
import ContextUI
import PatchgramDesignCore
import ChatScheduleTimeController

// Anchors the context menu on the pressed bubble. The bubbles here are preview items with
// interaction switched off, so there is nothing to extract and lift the way a real chat does —
// a reference source over the bubble's own rectangle puts the menu in the right place.
private final class PatchgramEditHistoryContextReferenceContentSource: ContextReferenceContentSource {
    private let sourceView: UIView

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: UIScreen.main.bounds, insets: UIEdgeInsets())
    }
}

// Lifts the pressed bubble out the way a chat does: the preview item keeps the same extractable
// container a chat bubble has, so the menu highlights it over a blurred background.
private final class PatchgramHistoryViewerExtractedContentSource: ContextExtractedContentSource {
    let keepInPlace: Bool = false
    let ignoreContentTouches: Bool = true
    let blurBackground: Bool = true

    private let containingNode: ContextExtractedContentContainingNode

    init(containingNode: ContextExtractedContentContainingNode) {
        self.containingNode = containingNode
    }

    func takeView() -> ContextControllerTakeViewInfo? {
        return ContextControllerTakeViewInfo(containingItem: .node(self.containingNode), contentAreaInScreenSpace: UIScreen.main.bounds)
    }

    func putBack() -> ContextControllerPutBackViewInfo? {
        return ContextControllerPutBackViewInfo(contentAreaInScreenSpace: UIScreen.main.bounds)
    }
}

/// The extractable container of a preview item: the bubble's own, found breadth-first.
private func patchgramHistoryViewerContainingNode(in node: ASDisplayNode) -> ContextExtractedContentContainingNode? {
    var queue: [ASDisplayNode] = [node]
    while !queue.isEmpty {
        let current = queue.removeFirst()
        if let containingNode = current as? ContextExtractedContentContainingNode {
            return containingNode
        }
        queue.append(contentsOf: current.subnodes ?? [])
    }
    return nil
}

/// One bubble of the viewer: a message already rebuilt in the viewer's fake group chat (see
/// `patchgramHistoryViewerGroupPeerId`), and the text a long press copies.
struct PatchgramHistoryViewerEntry {
    let message: EngineRawMessage
    let author: Peer
    /// The author a tap on the avatar or the name opens; nil for a stand-in author.
    let profilePeer: Peer?
    let copyText: String
    /// The stored message itself, for opening its media; nil for an edit-history version.
    let sourceMessage: Message?

    /// Whether a tap opens the message's media (in the gallery or the player), as it would in a chat.
    var opensMedia: Bool {
        guard let sourceMessage = self.sourceMessage else {
            return false
        }
        return sourceMessage.media.contains(where: { media in
            return media is TelegramMediaImage || media is TelegramMediaFile || media is TelegramMediaMap
        })
    }

    var isIncoming: Bool {
        return self.message.flags.contains(.Incoming)
    }

    /// A service message ("joined the group", "topic renamed") is drawn centred, with no avatar
    /// and no name of its own.
    var isService: Bool {
        return self.message.media.contains(where: { $0 is TelegramMediaAction })
    }

    /// When the message was deleted, for a saved deleted message; `.some(nil)` for one saved before
    /// the time was recorded.
    var deletedTimestamp: Int32?? {
        guard let attribute = self.message.attributes.first(where: { $0 is PatchgramDeletedMessageAttribute }) as? PatchgramDeletedMessageAttribute else {
            return nil
        }
        return .some(attribute.timestamp)
    }
}

// A fake group chat: a group location makes the message items lay out with the author's avatar
// slot and name, and the (real) authors render their names and avatars.
private let patchgramHistoryViewerGroupPeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: EnginePeer.Id.Id._internalFromInt64Value(1))

private func patchgramHistoryViewerGroupPeer(title: String) -> TelegramGroup {
    return TelegramGroup(id: patchgramHistoryViewerGroupPeerId, title: title, photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
}

// Patchgram: full-screen viewer for messages that are no longer in the chat as they were — the
// recorded versions of an edited message ("Save edit history") or a chat's saved deleted messages
// ("Save deleted messages"). Renders them as real chat bubbles (with the author's avatar and the time
// each one was posted) on top of the current chat wallpaper, visually matching a regular chat.
private final class PatchgramEditHistoryControllerNode: ASDisplayNode, UIGestureRecognizerDelegate, UIScrollViewDelegate {
    private let context: AccountContext
    private let presentationData: PresentationData
    private let allEntries: [PatchgramHistoryViewerEntry]
    /// What is shown: every entry, or the ones a search matches.
    private var entries: [PatchgramHistoryViewerEntry]
    private let emptyText: String?
    private var authorsNode: PatchgramHistoryViewerAuthorsNode?
    private var searchPanelNode: PatchgramHistoryViewerSearchPanelNode?
    private var containerHeight: CGFloat = 0.0
    private var visibleContentInsets = UIEdgeInsets()
    private let showsDateHeaders: Bool
    private let startsAtBottom: Bool
    var presentController: ((ViewController) -> Void)?
    var presentGlobalOverlayController: ((ViewController) -> Void)?
    var openPeer: ((EnginePeer) -> Void)?
    var openMessage: ((Message) -> Void)?
    var openUrl: ((String) -> Void)?
    var navigateToMessage: ((EngineMessage.Id) -> Void)?

    private let scrollNode: ASScrollNode
    private let chatBackgroundNode: WallpaperBackgroundNode
    private let messagesContainerNode: ASDisplayNode
    private let emptyTextNode: ImmediateTextNode?
    private let emptyBackgroundNode: ASDisplayNode?
    private var messageNodes: [ListViewItemNode]?
    /// One avatar header per entry, nil for an outgoing message (which has no avatar).
    private var avatarHeaderNodes: [ListViewItemHeaderNode?]?
    /// A date header per entry that starts a new day, nil for the others.
    private var dateHeaderNodes: [(node: ListViewItemHeaderNode, height: CGFloat)?]?
    /// On-screen rectangle of each bubble, kept so a long press can tell which entry it landed on.
    /// The container is vertically flipped, so the node frames themselves cannot be used directly.
    private var visualFrames: [CGRect] = []
    private var didSetInitialScrollPosition = false

    private var validLayout: (ContainerViewLayout, CGFloat)?

    private lazy var itemActions: ChatMessageViewerItemActions = {
        return ChatMessageViewerItemActions(
            openUrl: { [weak self] url in
                self?.openUrl?(url)
            },
            openMessage: { [weak self] message in
                // Media opens from the stored message (its own chat and id), so a deleted photo, video or
                // file plays from the cache.
                guard let self, let index = self.entryIndex(message: message), self.entries[index].opensMedia, let sourceMessage = self.entries[index].sourceMessage else {
                    return false
                }
                self.openMessage?(sourceMessage)
                return true
            },
            openPeer: { [weak self] peer in
                self?.openPeer?(peer)
            },
            navigateToMessage: { [weak self] id in
                self?.navigateToMessage?(id)
            },
            openContextMenu: { [weak self] message, node, gesture in
                guard let self, let index = self.entryIndex(message: message) else {
                    return
                }
                self.presentMenu(index: index, itemNode: node, gesture: gesture)
            }
        )
    }()

    init(context: AccountContext, entries: [PatchgramHistoryViewerEntry], emptyText: String?, showsDateHeaders: Bool, startsAtBottom: Bool) {
        self.context = context
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        self.allEntries = entries
        self.entries = entries
        self.emptyText = emptyText
        self.showsDateHeaders = showsDateHeaders
        self.startsAtBottom = startsAtBottom

        self.scrollNode = ASScrollNode()

        self.chatBackgroundNode = createWallpaperBackgroundNode(context: context, forChatDisplay: false)
        self.chatBackgroundNode.displaysAsynchronously = false

        self.messagesContainerNode = ASDisplayNode()
        self.messagesContainerNode.clipsToBounds = true
        self.messagesContainerNode.transform = CATransform3DMakeScale(1.0, -1.0, 1.0)

        self.chatBackgroundNode.update(wallpaper: self.presentationData.chatWallpaper, animated: false)
        self.chatBackgroundNode.updateBubbleTheme(bubbleTheme: self.presentationData.theme, bubbleCorners: self.presentationData.chatBubbleCorners)

        if let emptyText {
            // Drawn as a service message, so it reads on any wallpaper. Shown while nothing is (an empty
            // chat, or a search without results).
            let components = serviceMessageColorComponents(theme: self.presentationData.theme, wallpaper: self.presentationData.chatWallpaper)
            let emptyTextNode = ImmediateTextNode()
            emptyTextNode.maximumNumberOfLines = 0
            emptyTextNode.textAlignment = .center
            emptyTextNode.attributedText = NSAttributedString(string: emptyText, font: Font.medium(14.0), textColor: components.primaryText)
            self.emptyTextNode = emptyTextNode
            let emptyBackgroundNode = ASDisplayNode()
            emptyBackgroundNode.backgroundColor = components.fill
            emptyBackgroundNode.cornerRadius = 14.0
            emptyBackgroundNode.clipsToBounds = true
            self.emptyBackgroundNode = emptyBackgroundNode
            emptyTextNode.isHidden = !entries.isEmpty
            emptyBackgroundNode.isHidden = !entries.isEmpty
        } else {
            self.emptyTextNode = nil
            self.emptyBackgroundNode = nil
        }

        super.init()

        self.backgroundColor = self.presentationData.theme.list.plainBackgroundColor

        // The wallpaper stays put behind the scrolling bubbles, as in a chat.
        self.addSubnode(self.chatBackgroundNode)
        self.addSubnode(self.scrollNode)
        self.scrollNode.addSubnode(self.messagesContainerNode)
        if let emptyBackgroundNode = self.emptyBackgroundNode {
            self.addSubnode(emptyBackgroundNode)
        }
        if let emptyTextNode = self.emptyTextNode {
            self.addSubnode(emptyTextNode)
        }
    }

    override func didLoad() {
        super.didLoad()

        self.scrollNode.view.showsHorizontalScrollIndicator = false
        self.scrollNode.view.alwaysBounceHorizontal = false
        self.scrollNode.view.alwaysBounceVertical = true
        self.scrollNode.view.scrollsToTop = true
        self.scrollNode.view.delegate = self

        // The bubbles are interactive the way a chat's are (`makeChatMessageViewerItem`): a long press
        // anywhere on one, or a tap with "Open menu on tap", opens its menu, and its name, links, reply
        // header and media answer a tap first. The avatar is a header node without an interaction of
        // its own, so a tap on it is matched by position here, alongside the scroll view's recognizers.
        let tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:)))
        tapRecognizer.cancelsTouchesInView = false
        tapRecognizer.delegate = self
        self.view.addGestureRecognizer(tapRecognizer)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return true
    }

    @objc private func tapGesture(_ recognizer: UITapGestureRecognizer) {
        guard case .ended = recognizer.state, let (layout, _) = self.validLayout else {
            return
        }
        let point = recognizer.location(in: self.scrollNode.view)
        guard let index = self.visualFrames.firstIndex(where: { $0.contains(point) }), index < self.entries.count else {
            return
        }
        let entry = self.entries[index]
        let frame = self.visualFrames[index]
        // The avatar sits at the bottom-left of its bubble, beside it.
        if entry.isIncoming && !entry.isService, let peer = entry.profilePeer {
            let avatarArea = CGRect(x: 0.0, y: frame.maxY - 44.0, width: layout.safeInsets.left + 48.0, height: 44.0)
            if avatarArea.contains(point) {
                self.openPeer?(EnginePeer(peer))
            }
        }
    }

    private func entryIndex(message: EngineMessage) -> Int? {
        return self.entries.firstIndex(where: { $0.message.stableId == message.stableId })
    }

    private func presentMenu(index: Int, itemNode: ASDisplayNode?, gesture: UIGestureRecognizer?) {
        let entry = self.entries[index]
        let copyText = entry.copyText

        var items: [ContextMenuItem] = []
        if let deletedTimestamp = entry.deletedTimestamp {
            let text: String
            if let timestamp = deletedTimestamp {
                let dateText = humanReadableStringForTimestamp(strings: self.presentationData.strings, dateTimeFormat: self.presentationData.dateTimeFormat, timestamp: timestamp, alwaysShowTime: true, allowYesterday: true).string
                text = patchgramLocalizedFormat("Deleted %@", dateText)
            } else {
                text = patchgramLocalized("Deleted")
            }
            items.append(.action(ContextMenuActionItem(text: text, textLayout: .multiline, textFont: .small, icon: { theme in
                return patchgramHistoryViewerTrashIcon(color: theme.contextMenu.secondaryColor)
            }, action: nil as ((ContextControllerProtocol?, @escaping (ContextMenuActionResult) -> Void) -> Void)?)))
        }
        if !copyText.isEmpty {
            if !items.isEmpty {
                items.append(.separator)
            }
            items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Copy"), icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.default)
                guard let self else {
                    return
                }
                UIPasteboard.general.string = copyText
                self.presentController?(UndoOverlayController(presentationData: self.presentationData, content: .copy(text: patchgramLocalized("Text copied to the clipboard.")), elevatedLayout: false, action: { _ in return false }))
            })))
        }
        guard !items.isEmpty else {
            return
        }

        let sourceItemNode: ASDisplayNode? = itemNode ?? self.messageNodes.flatMap { index < $0.count ? $0[index] : nil }
        if let sourceItemNode, let containingNode = patchgramHistoryViewerContainingNode(in: sourceItemNode) {
            let contextController = makeContextController(
                presentationData: self.presentationData,
                source: .extracted(PatchgramHistoryViewerExtractedContentSource(containingNode: containingNode)),
                items: .single(ContextController.Items(content: .list(items))),
                gesture: gesture as? ContextGesture
            )
            self.presentGlobalOverlayController?(contextController)
            return
        }

        // A throwaway view over the bubble the press landed on, for an item with nothing to extract:
        // the item nodes live in a flipped container, so their own views cannot be the anchor.
        let anchorView = UIView(frame: self.visualFrames[index].offsetBy(dx: 0.0, dy: -self.scrollNode.view.contentOffset.y))
        anchorView.isUserInteractionEnabled = false
        self.view.addSubview(anchorView)

        let contextController = makeContextController(
            presentationData: self.presentationData,
            source: .reference(PatchgramEditHistoryContextReferenceContentSource(sourceView: anchorView)),
            items: .single(ContextController.Items(content: .list(items))),
            gesture: nil
        )
        contextController.dismissed = { [weak anchorView] in
            anchorView?.removeFromSuperview()
        }
        self.presentGlobalOverlayController?(contextController)
    }

    /// The authors whose deleted messages were saved, most messages first.
    func authors() -> [PatchgramHistoryViewerAuthor] {
        var counts: [EnginePeer.Id: (peer: Peer, count: Int, newest: Int32)] = [:]
        for entry in self.allEntries {
            guard let peer = entry.profilePeer else {
                continue
            }
            if let current = counts[peer.id] {
                counts[peer.id] = (current.peer, current.count + 1, max(current.newest, entry.message.timestamp))
            } else {
                counts[peer.id] = (peer, 1, entry.message.timestamp)
            }
        }
        return counts.values.sorted(by: { lhs, rhs in
            if lhs.count != rhs.count {
                return lhs.count > rhs.count
            }
            return lhs.newest > rhs.newest
        }).map { PatchgramHistoryViewerAuthor(peer: EnginePeer($0.peer), count: $0.count) }
    }

    /// The entries by `authorId` whose text (or media's indexable text) holds every word of `query`,
    /// newest first; none while there is neither.
    func searchResults(query: String, authorId: EnginePeer.Id?) -> [Int] {
        let tokens = query.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if tokens.isEmpty && authorId == nil {
            return []
        }
        var result: [Int] = []
        for index in (0 ..< self.entries.count).reversed() {
            let entry = self.entries[index]
            if let authorId, entry.profilePeer?.id != authorId {
                continue
            }
            if !tokens.isEmpty {
                var searchableText = entry.copyText.lowercased()
                for media in entry.message.media {
                    if let indexableText = media.indexableText {
                        searchableText.append(" ")
                        searchableText.append(indexableText.lowercased())
                    }
                }
                if !tokens.allSatisfy({ searchableText.contains($0) }) {
                    continue
                }
            }
            result.append(index)
        }
        return result
    }

    /// The first entry sent at or after `timestamp`, else the newest.
    func entryIndex(atOrAfter timestamp: Int32) -> Int? {
        if let index = self.entries.firstIndex(where: { $0.message.timestamp >= timestamp }) {
            return index
        }
        return self.entries.isEmpty ? nil : self.entries.count - 1
    }

    /// Scrolls the entry into the middle of what is visible and flashes it, as a chat does with a
    /// search result.
    func scrollToEntry(at index: Int, animated: Bool) {
        guard index < self.visualFrames.count, let (layout, _) = self.validLayout else {
            return
        }
        let frame = self.visualFrames[index]
        let visibleTop = self.visibleContentInsets.top
        let visibleHeight = layout.size.height - self.visibleContentInsets.top - self.visibleContentInsets.bottom
        let maxOffset = max(0.0, self.scrollNode.view.contentSize.height - layout.size.height)
        var offset = frame.midY - visibleTop - visibleHeight / 2.0
        if frame.height > visibleHeight {
            offset = frame.minY - visibleTop
        }
        offset = max(0.0, min(maxOffset, offset))
        self.scrollNode.view.setContentOffset(CGPoint(x: 0.0, y: offset), animated: animated)

        let highlightNode = ASDisplayNode()
        highlightNode.isUserInteractionEnabled = false
        highlightNode.backgroundColor = self.presentationData.theme.list.itemAccentColor.withAlphaComponent(0.22)
        highlightNode.frame = frame
        self.scrollNode.addSubnode(highlightNode)
        highlightNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.15, completion: { [weak highlightNode] _ in
            highlightNode?.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.6, delay: 0.7, removeOnCompletion: false, completion: { [weak highlightNode] _ in
                highlightNode?.removeFromSupernode()
            })
        })
    }

    /// The chat's bottom search panel while searching (nil hides it).
    func setSearchPanelNode(_ searchPanelNode: PatchgramHistoryViewerSearchPanelNode?, transition: ContainedViewLayoutTransition) {
        if self.searchPanelNode === searchPanelNode {
            return
        }
        if let current = self.searchPanelNode {
            current.removeFromSupernode()
        }
        self.searchPanelNode = searchPanelNode
        if let searchPanelNode {
            self.addSubnode(searchPanelNode)
        }
        if let (layout, navigationBarHeight) = self.validLayout {
            self.containerLayoutUpdated(layout, navigationBarHeight: navigationBarHeight, transition: transition)
        }
    }

    func updateSearchPanelLayout() {
        if let (layout, navigationBarHeight) = self.validLayout {
            self.containerLayoutUpdated(layout, navigationBarHeight: navigationBarHeight, transition: .immediate)
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        self.updateItemAbsoluteRects()
    }

    /// Where each bubble sits over the fixed wallpaper, which a bubble's own background reads to match
    /// it. Given in the bottom-up coordinates a chat's rotated list uses.
    private func updateItemAbsoluteRects() {
        guard let messageNodes = self.messageNodes, let (layout, _) = self.validLayout else {
            return
        }
        let viewportSize = layout.size
        let offset = self.containerHeight - self.scrollNode.view.contentOffset.y - viewportSize.height
        for itemNode in messageNodes {
            itemNode.updateAbsoluteRect(itemNode.frame.offsetBy(dx: 0.0, dy: -offset), within: viewportSize)
        }
    }

    /// The author list a search opens with (nil hides it).
    func setAuthorsNode(_ authorsNode: PatchgramHistoryViewerAuthorsNode?) {
        if self.authorsNode === authorsNode {
            return
        }
        if let current = self.authorsNode {
            current.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak current] _ in
                current?.removeFromSupernode()
            })
        }
        self.authorsNode = authorsNode
        if let authorsNode {
            if let searchPanelNode = self.searchPanelNode {
                self.insertSubnode(authorsNode, belowSubnode: searchPanelNode)
            } else {
                self.addSubnode(authorsNode)
            }
            authorsNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
            if let (layout, navigationBarHeight) = self.validLayout {
                self.layoutAuthorsNode(authorsNode, layout: layout, navigationBarHeight: navigationBarHeight)
            }
        }
    }

    func updateAuthorsQuery(_ query: String) {
        self.authorsNode?.updateQuery(query)
    }

    private func layoutAuthorsNode(_ authorsNode: PatchgramHistoryViewerAuthorsNode, layout: ContainerViewLayout, navigationBarHeight: CGFloat) {
        authorsNode.frame = CGRect(origin: CGPoint(x: 0.0, y: navigationBarHeight), size: CGSize(width: layout.size.width, height: layout.size.height - navigationBarHeight))
        authorsNode.updateLayout(size: authorsNode.frame.size, topInset: 0.0, bottomInset: max(self.visibleContentInsets.bottom, layout.intrinsicInsets.bottom, layout.inputHeight ?? 0.0), leftInset: layout.safeInsets.left, rightInset: layout.safeInsets.right)
    }

    func containerLayoutUpdated(_ layout: ContainerViewLayout, navigationBarHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        self.validLayout = (layout, navigationBarHeight)

        if let authorsNode = self.authorsNode {
            self.layoutAuthorsNode(authorsNode, layout: layout, navigationBarHeight: navigationBarHeight)
        }

        let bounds = CGRect(origin: CGPoint(), size: layout.size)
        self.scrollNode.frame = bounds

        if let emptyTextNode = self.emptyTextNode {
            let textSize = emptyTextNode.updateLayout(CGSize(width: layout.size.width - layout.safeInsets.left - layout.safeInsets.right - 64.0, height: layout.size.height))
            let contentTop = navigationBarHeight
            let contentHeight = layout.size.height - contentTop - layout.intrinsicInsets.bottom
            let textFrame = CGRect(origin: CGPoint(x: floor((layout.size.width - textSize.width) / 2.0), y: contentTop + floor((contentHeight - textSize.height) / 2.0)), size: textSize)
            transition.updateFrame(node: emptyTextNode, frame: textFrame)
            if let emptyBackgroundNode = self.emptyBackgroundNode {
                transition.updateFrame(node: emptyBackgroundNode, frame: textFrame.insetBy(dx: -12.0, dy: -6.0))
            }
        }

        var items: [ListViewItem] = []
        var avatarHeaderItems: [ListViewItemHeader?] = []
        var dateHeaderItems: [ListViewItemHeader?] = []
        var previousDay: Int32?
        for entry in self.entries {
            let message = EngineMessage(entry.message)
            items.append(self.context.sharedContext.makeChatMessageViewerItem(context: self.context, messages: [message], presentationData: self.presentationData, backgroundNode: self.chatBackgroundNode, actions: self.itemActions))
            if entry.isIncoming && !entry.isService {
                avatarHeaderItems.append(self.context.sharedContext.makeChatMessageAvatarHeaderItem(context: self.context, timestamp: entry.message.timestamp, peer: EnginePeer(entry.author), message: message, theme: self.presentationData.theme, strings: self.presentationData.strings, wallpaper: self.presentationData.chatWallpaper, fontSize: self.presentationData.chatFontSize, chatBubbleCorners: self.presentationData.chatBubbleCorners, dateTimeFormat: self.presentationData.dateTimeFormat, nameOrder: self.presentationData.nameDisplayOrder))
            } else {
                avatarHeaderItems.append(nil)
            }
            // The bubbles show only the time, so a list spanning several days says which day each
            // run of messages is from, as a chat does.
            let day = (entry.message.timestamp + Int32(TimeZone.current.secondsFromGMT())) / (24 * 60 * 60)
            if self.showsDateHeaders && day != previousDay {
                dateHeaderItems.append(self.context.sharedContext.makeChatMessageDateHeaderItem(context: self.context, timestamp: entry.message.timestamp, theme: self.presentationData.theme, strings: self.presentationData.strings, wallpaper: self.presentationData.chatWallpaper, fontSize: self.presentationData.chatFontSize, chatBubbleCorners: self.presentationData.chatBubbleCorners, dateTimeFormat: self.presentationData.dateTimeFormat, nameOrder: self.presentationData.nameDisplayOrder))
            } else {
                dateHeaderItems.append(nil)
            }
            previousDay = day
        }

        let params = ListViewItemLayoutParams(width: layout.size.width, leftInset: layout.safeInsets.left, rightInset: layout.safeInsets.right, availableHeight: layout.size.height)
        if let messageNodes = self.messageNodes {
            for i in 0 ..< items.count {
                let itemNode = messageNodes[i]
                items[i].updateNode(async: { $0() }, node: {
                    return itemNode
                }, params: params, neighbors: .none, animation: .None, completion: { (layout, apply) in
                    let nodeFrame = CGRect(origin: itemNode.frame.origin, size: CGSize(width: params.width, height: layout.size.height))

                    itemNode.contentSize = layout.contentSize
                    itemNode.insets = layout.insets
                    itemNode.frame = nodeFrame

                    apply(ListViewItemApply())
                })
            }
        } else {
            var messageNodes: [ListViewItemNode] = []
            for i in 0 ..< items.count {
                var itemNode: ListViewItemNode?
                items[i].nodeConfiguredForParams(async: { $0() }, params: params, synchronousLoads: false, neighbors: .none, completion: { node, apply in
                    itemNode = node
                    apply().1(ListViewItemApply())
                })
                itemNode!.subnodeTransform = CATransform3DMakeScale(-1.0, 1.0, 1.0)
                messageNodes.append(itemNode!)
                self.messagesContainerNode.addSubnode(itemNode!)
                if let extractedBackgroundNode = itemNode!.extractedBackgroundNode {
                    extractedBackgroundNode.subnodeTransform = CATransform3DMakeScale(-1.0, 1.0, 1.0)
                    self.messagesContainerNode.insertSubnode(extractedBackgroundNode, at: 0)
                }
            }
            self.messageNodes = messageNodes
        }

        if self.avatarHeaderNodes == nil {
            var avatarHeaderNodes: [ListViewItemHeaderNode?] = []
            for headerItem in avatarHeaderItems {
                if let headerItem {
                    let headerNode = headerItem.node(synchronousLoad: true)
                    headerNode.subnodeTransform = CATransform3DMakeScale(-1.0, 1.0, 1.0)
                    self.messagesContainerNode.addSubnode(headerNode)
                    avatarHeaderNodes.append(headerNode)
                } else {
                    avatarHeaderNodes.append(nil)
                }
            }
            self.avatarHeaderNodes = avatarHeaderNodes
        }

        if self.dateHeaderNodes == nil {
            var dateHeaderNodes: [(node: ListViewItemHeaderNode, height: CGFloat)?] = []
            for headerItem in dateHeaderItems {
                if let headerItem {
                    let headerNode = headerItem.node(synchronousLoad: true)
                    headerNode.subnodeTransform = CATransform3DMakeScale(-1.0, 1.0, 1.0)
                    self.messagesContainerNode.addSubnode(headerNode)
                    dateHeaderNodes.append((headerNode, headerItem.height))
                } else {
                    dateHeaderNodes.append(nil)
                }
            }
            self.dateHeaderNodes = dateHeaderNodes
        }

        // Total content height (entries laid out top-to-bottom, oldest first).
        var contentHeight: CGFloat = 0.0
        if let messageNodes = self.messageNodes {
            for itemNode in messageNodes {
                contentHeight += itemNode.frame.height
            }
        }
        if let dateHeaderNodes = self.dateHeaderNodes {
            for header in dateHeaderNodes {
                if let header {
                    contentHeight += header.height
                }
            }
        }
        let keyboardHeight = layout.inputHeight ?? 0.0
        var bottomInset = max(layout.intrinsicInsets.bottom, keyboardHeight)
        if let searchPanelNode = self.searchPanelNode {
            let panelHeight = searchPanelNode.updateLayout(width: layout.size.width, leftInset: layout.safeInsets.left, rightInset: layout.safeInsets.right, bottomInset: keyboardHeight > 0.0 ? 0.0 : layout.intrinsicInsets.bottom, transition: transition)
            transition.updateFrame(node: searchPanelNode, frame: CGRect(origin: CGPoint(x: 0.0, y: layout.size.height - keyboardHeight - panelHeight), size: CGSize(width: layout.size.width, height: panelHeight)))
            bottomInset = keyboardHeight + panelHeight
        }
        self.visibleContentInsets = UIEdgeInsets(top: navigationBarHeight, left: 0.0, bottom: bottomInset, right: 0.0)
        if let authorsNode = self.authorsNode {
            self.layoutAuthorsNode(authorsNode, layout: layout, navigationBarHeight: navigationBarHeight)
        }

        let topContentInset = navigationBarHeight + 8.0
        let bottomContentInset = bottomInset + 8.0
        let containerHeight = max(layout.size.height, topContentInset + contentHeight + bottomContentInset)
        self.containerHeight = containerHeight

        let chatFrame = CGRect(x: 0.0, y: 0.0, width: bounds.width, height: containerHeight)
        transition.updateFrame(node: self.chatBackgroundNode, frame: bounds)
        self.chatBackgroundNode.updateLayout(size: bounds.size, displayMode: .aspectFill, transition: transition)
        self.messagesContainerNode.frame = chatFrame
        self.scrollNode.view.contentSize = chatFrame.size

        // Position bubbles: the container is vertically flipped, so an item placed at
        // flipped y appears at (containerHeight - y - height) on screen. The block starts under the
        // navigation bar and reads downward — this is a viewer, not a live chat, and anchoring it to
        // the bottom left the whole screen empty above a single bubble.
        self.visualFrames = []
        if let messageNodes = self.messageNodes, let avatarHeaderNodes = self.avatarHeaderNodes, let dateHeaderNodes = self.dateHeaderNodes {
            var visualTop = topContentInset
            for i in 0 ..< messageNodes.count {
                if i < dateHeaderNodes.count, let header = dateHeaderNodes[i] {
                    let headerFlippedY = containerHeight - visualTop - header.height
                    transition.updateFrame(node: header.node, frame: CGRect(origin: CGPoint(x: 0.0, y: headerFlippedY), size: CGSize(width: chatFrame.width, height: header.height)))
                    header.node.updateLayout(size: CGSize(width: chatFrame.width, height: header.height), leftInset: layout.safeInsets.left, rightInset: layout.safeInsets.right, transition: .immediate)
                    visualTop += header.height
                }

                let itemNode = messageNodes[i]
                let flippedY = containerHeight - visualTop - itemNode.frame.height
                self.visualFrames.append(CGRect(x: 0.0, y: visualTop, width: chatFrame.width, height: itemNode.frame.height))
                transition.updateFrame(node: itemNode, frame: CGRect(origin: CGPoint(x: 0.0, y: flippedY), size: itemNode.frame.size))
                if let extractedBackgroundNode = itemNode.extractedBackgroundNode {
                    transition.updateFrame(node: extractedBackgroundNode, frame: CGRect(origin: CGPoint(x: 0.0, y: flippedY), size: itemNode.frame.size))
                }

                // The avatar sits at the bottom-left of its bubble.
                if i < avatarHeaderNodes.count, let headerNode = avatarHeaderNodes[i] {
                    let headerHeight: CGFloat = 34.0
                    let visualHeaderTop = visualTop + itemNode.frame.height - headerHeight - 4.0
                    let headerFlippedY = containerHeight - visualHeaderTop - headerHeight
                    transition.updateFrame(node: headerNode, frame: CGRect(origin: CGPoint(x: 0.0, y: headerFlippedY), size: CGSize(width: chatFrame.width, height: headerHeight)))
                    headerNode.updateLayout(size: chatFrame.size, leftInset: layout.safeInsets.left, rightInset: layout.safeInsets.right, transition: .immediate)
                }

                visualTop += itemNode.frame.height
            }
        }

        // A chat's deleted messages open at the newest one, where the chat itself would be.
        if self.startsAtBottom && !self.didSetInitialScrollPosition && !self.entries.isEmpty {
            self.didSetInitialScrollPosition = true
            let maxOffset = max(0.0, containerHeight - layout.size.height)
            self.scrollNode.view.contentOffset = CGPoint(x: 0.0, y: maxOffset)
        }
        self.updateItemAbsoluteRects()
    }
}

public final class PatchgramEditHistoryScreen: ViewController {
    private let context: AccountContext
    private let entries: [PatchgramHistoryViewerEntry]
    private let emptyText: String?
    private let showsDateHeaders: Bool
    private let startsAtBottom: Bool

    private var controllerNode: PatchgramEditHistoryControllerNode {
        return self.displayNode as! PatchgramEditHistoryControllerNode
    }

    private let presentationData: PresentationData

    private var searchContentNode: PatchgramHistoryViewerSearchNavigationContentNode?
    private var searchPanelNode: PatchgramHistoryViewerSearchPanelNode?
    private var searchQuery: String = ""
    /// Searching by member: typing a name (`isSearchingMembers`) or with one picked (`searchAuthor`).
    private var isSearchingMembers = false
    private var searchAuthor: EnginePeer?
    private var searchResults: [Int] = []
    private var searchResultIndex: Int = 0

    init(context: AccountContext, title: String, entries: [PatchgramHistoryViewerEntry], emptyText: String?, showsDateHeaders: Bool, startsAtBottom: Bool, isModal: Bool, isSearchable: Bool = false) {
        self.context = context
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        self.entries = entries
        self.emptyText = emptyText
        self.showsDateHeaders = showsDateHeaders
        self.startsAtBottom = startsAtBottom

        super.init(navigationBarPresentationData: NavigationBarPresentationData(theme: NavigationBarTheme(rootControllerTheme: self.presentationData.theme, style: .glass), strings: NavigationBarStrings(presentationStrings: self.presentationData.strings)))

        self._hasGlassStyle = true
        // Pushed as an ordinary page: a profile opened from a modal page (a tap on an author) and
        // closed again closed the page with it.
        self.navigationPresentation = isModal ? .modal : .default

        self.navigationItem.title = title
        if isSearchable && !entries.isEmpty {
            self.navigationItem.rightBarButtonItem = UIBarButtonItem(image: PresentationResourcesRootController.navigationCompactSearchIcon(self.presentationData.theme), style: .plain, target: self, action: #selector(self.searchPressed))
        }

        self.statusBar.statusBarStyle = self.presentationData.theme.rootController.statusBarStyle.style
        self.supportedOrientations = ViewControllerSupportedOrientations(regularSize: .all, compactSize: .portrait)
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // A chat's search over the saved deleted messages, ported from `ChatSearchNavigationContentNode` and
    // `ChatTagSearchInputPanelNode`: the field replaces the navigation bar, the bottom panel has the
    // calendar, the member search and the result position with arrows, and a result is scrolled to and
    // flashed rather than the list narrowed. The member list holds the authors whose deleted messages
    // were saved.
    @objc private func searchPressed() {
        guard self.searchContentNode == nil, self.isNodeLoaded else {
            return
        }
        let searchContentNode = PatchgramHistoryViewerSearchNavigationContentNode(theme: self.presentationData.theme, strings: self.presentationData.strings)
        searchContentNode.textUpdated = { [weak self] query in
            self?.searchTextUpdated(query)
        }
        searchContentNode.prefixCleared = { [weak self] in
            self?.leaveMemberSearch()
        }
        searchContentNode.cancel = { [weak self] in
            self?.endSearch()
        }
        self.searchContentNode = searchContentNode

        let searchPanelNode = PatchgramHistoryViewerSearchPanelNode(theme: self.presentationData.theme, strings: self.presentationData.strings)
        searchPanelNode.openCalendar = { [weak self] in
            self?.openCalendar()
        }
        searchPanelNode.openMembers = { [weak self] in
            self?.enterMemberSearch()
        }
        searchPanelNode.navigateUp = { [weak self] in
            self?.stepSearchResult(by: 1)
        }
        searchPanelNode.navigateDown = { [weak self] in
            self?.stepSearchResult(by: -1)
        }
        self.searchPanelNode = searchPanelNode

        self.navigationBar?.setContentNode(searchContentNode, animated: true)
        self.updateSearchPanelState()
        self.controllerNode.setSearchPanelNode(searchPanelNode, transition: .immediate)
        self.requestLayout(transition: .animated(duration: 0.4, curve: .spring))
        searchContentNode.activate()
    }

    private func endSearch() {
        guard let searchContentNode = self.searchContentNode else {
            return
        }
        searchContentNode.deactivate()
        self.searchContentNode = nil
        self.searchPanelNode = nil
        self.searchQuery = ""
        self.isSearchingMembers = false
        self.searchAuthor = nil
        self.searchResults = []
        self.searchResultIndex = 0
        self.navigationBar?.setContentNode(nil, animated: true)
        self.controllerNode.setAuthorsNode(nil)
        self.controllerNode.setSearchPanelNode(nil, transition: .immediate)
        self.requestLayout(transition: .animated(duration: 0.4, curve: .spring))
    }

    private func searchTextUpdated(_ query: String) {
        if self.isSearchingMembers && self.searchAuthor == nil {
            // Typing narrows the member list.
            self.controllerNode.updateAuthorsQuery(query)
            return
        }
        self.searchQuery = query
        self.updateSearchResults()
    }

    private func enterMemberSearch() {
        guard self.searchContentNode != nil else {
            return
        }
        self.isSearchingMembers = true
        self.searchAuthor = nil
        self.searchQuery = ""
        self.searchContentNode?.clearText()
        self.searchContentNode?.setMemberMode(.searching)

        let authorsNode = PatchgramHistoryViewerAuthorsNode(context: self.context, presentationData: self.presentationData, authors: self.controllerNode.authors())
        authorsNode.selectAuthor = { [weak self] peer in
            self?.pickAuthor(peer)
        }
        self.controllerNode.setAuthorsNode(authorsNode)
        self.updateSearchResults()
    }

    private func pickAuthor(_ peer: EnginePeer) {
        self.searchAuthor = peer
        self.searchQuery = ""
        self.searchContentNode?.clearText()
        self.searchContentNode?.setMemberMode(.picked(peer))
        self.controllerNode.setAuthorsNode(nil)
        self.updateSearchResults()
    }

    /// Backspace in the empty field: drops the picked member, or the member search itself.
    private func leaveMemberSearch() {
        self.isSearchingMembers = false
        self.searchAuthor = nil
        self.searchQuery = ""
        self.searchContentNode?.clearText()
        self.searchContentNode?.setMemberMode(.none)
        self.controllerNode.setAuthorsNode(nil)
        self.updateSearchResults()
    }

    private func updateSearchResults() {
        let previousCurrent = self.searchResults.isEmpty ? nil : self.searchResults[self.searchResultIndex]
        self.searchResults = self.controllerNode.searchResults(query: self.searchQuery, authorId: self.searchAuthor?.id)
        self.searchResultIndex = 0
        self.updateSearchPanelState()
        if let current = self.searchResults.first, current != previousCurrent {
            self.controllerNode.scrollToEntry(at: current, animated: true)
        }
    }

    private func stepSearchResult(by delta: Int) {
        let index = self.searchResultIndex + delta
        guard index >= 0 && index < self.searchResults.count else {
            return
        }
        self.searchResultIndex = index
        self.updateSearchPanelState()
        self.controllerNode.scrollToEntry(at: self.searchResults[index], animated: true)
    }

    private func updateSearchPanelState() {
        guard let searchPanelNode = self.searchPanelNode else {
            return
        }
        let hasCriteria = !self.searchQuery.isEmpty || self.searchAuthor != nil
        searchPanelNode.update(state: PatchgramHistoryViewerSearchPanelNode.State(
            displaysMembersButton: self.searchQuery.isEmpty && !self.isSearchingMembers && self.searchAuthor == nil,
            results: hasCriteria ? (self.searchResultIndex, self.searchResults.count) : nil
        ))
        self.controllerNode.updateSearchPanelLayout()
    }

    /// The chat's search by date: the date picker, then the first message from that time on.
    private func openCalendar() {
        self.view.endEditing(true)
        let controller = ChatScheduleTimeScreen(
            context: self.context,
            mode: .search,
            currentTime: nil,
            currentRepeatPeriod: nil,
            minimalTime: nil,
            isDark: false,
            completion: { [weak self] result in
                guard let self else {
                    return
                }
                self.endSearch()
                if let index = self.controllerNode.entryIndex(atOrAfter: result.time) {
                    self.controllerNode.scrollToEntry(at: index, animated: true)
                }
            }
        )
        self.push(controller)
    }

    override public func loadDisplayNode() {
        super.loadDisplayNode()

        let controllerNode = PatchgramEditHistoryControllerNode(context: self.context, entries: self.entries, emptyText: self.emptyText, showsDateHeaders: self.showsDateHeaders, startsAtBottom: self.startsAtBottom)
        controllerNode.presentController = { [weak self] controller in
            self?.present(controller, in: .window(.root))
        }
        controllerNode.presentGlobalOverlayController = { [weak self] controller in
            self?.presentInGlobalOverlay(controller)
        }
        controllerNode.openMessage = { [weak self] message in
            guard let self, let navigationController = self.navigationController as? NavigationController else {
                return
            }
            let _ = self.context.sharedContext.openChatMessage(OpenChatMessageParams(
                context: self.context,
                chatLocation: nil,
                chatFilterTag: nil,
                chatLocationContextHolder: nil,
                message: message,
                standalone: true,
                reverseMessageGalleryOrder: false,
                navigationController: navigationController,
                dismissInput: {},
                present: { [weak self] c, a, _ in
                    self?.present(c, in: .window(.root), with: a, blockInteraction: true)
                },
                transitionNode: { _, _, _ in
                    return nil
                },
                addToTransitionSurface: { _ in },
                openUrl: { _ in },
                openPeer: { _, _ in },
                callPeer: { _, _ in },
                openConferenceCall: { _ in },
                enqueueMessage: { _ in },
                sendSticker: nil,
                sendEmoji: nil,
                setupTemporaryHiddenMedia: { _, _, _ in },
                chatAvatarHiddenMedia: { _, _ in }
            ))
        }
        controllerNode.openPeer = { [weak self] peer in
            guard let self, let navigationController = self.navigationController as? NavigationController else {
                return
            }
            let context = self.context
            Task { @MainActor [weak navigationController] in
                if let controller = await context.sharedContext.makePeerInfoController(context: context, updatedPresentationData: nil, peer: peer, mode: .generic, avatarInitiallyExpanded: false, fromChat: false, requestsContext: nil) {
                    navigationController?.pushViewController(controller)
                }
            }
        }
        controllerNode.openUrl = { [weak self] url in
            guard let self else {
                return
            }
            self.context.sharedContext.openExternalUrl(context: self.context, urlContext: .generic, url: url, forceExternal: false, presentationData: self.presentationData, navigationController: self.navigationController as? NavigationController, dismissInput: {})
        }
        controllerNode.navigateToMessage = { [weak self] messageId in
            // A reply header: the message it replies to, in its own chat.
            guard let self, let navigationController = self.navigationController as? NavigationController else {
                return
            }
            let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: messageId.peerId))
            |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
                guard let self, let peer else {
                    return
                }
                self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: self.context, chatLocation: .peer(peer), subject: .message(id: .id(messageId), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: false), keepStack: .always))
            })
        }
        self.displayNode = controllerNode
        self.displayNodeDidLoad()
    }

    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)

        self.controllerNode.containerLayoutUpdated(layout, navigationBarHeight: self.navigationLayout(layout: layout).navigationFrame.maxY, transition: transition)
    }
}

/// A stand-in author for a message that has none.
private func patchgramHistoryViewerPlaceholderAuthor(presentationData: PresentationData) -> Peer {
    return TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1)), accessHash: nil, firstName: presentationData.strings.Appearance_ThemePreview_Chat_2_ReplyName, lastName: "", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: .preset(.blue), backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

// Patchgram "Save edit history": the recorded versions of one message, oldest first.
public func patchgramEditHistoryController(context: AccountContext, message: EngineMessage) -> ViewController {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let title = patchgramLocalized("Edit History")
    // Any peer, not just a user: a channel post's author is the channel, and casting it away fell
    // through to a placeholder built from the theme-preview sample name, so the history of a channel
    // post was attributed to "Bob Harris" with a stand-in avatar.
    let author = message._asMessage().author ?? patchgramHistoryViewerPlaceholderAuthor(presentationData: presentationData)

    var peers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>()
    peers[patchgramHistoryViewerGroupPeerId] = patchgramHistoryViewerGroupPeer(title: title)
    peers[author.id] = author

    var entries: [PatchgramHistoryViewerEntry] = []
    if let attribute = message._asMessage().attributes.first(where: { $0 is PatchgramEditHistoryAttribute }) as? PatchgramEditHistoryAttribute {
        var stableId: UInt32 = 1
        for version in attribute.entries {
            // Formatting is what the version actually looked like. Versions recorded before
            // entities were captured carry none, and render as plain text.
            var attributes: [MessageAttribute] = []
            if !version.entities.isEmpty {
                attributes.append(TextEntitiesMessageAttribute(entities: version.entities))
            }
            let rawMessage = EngineRawMessage(stableId: stableId, stableVersion: 0, id: EngineMessage.Id(peerId: patchgramHistoryViewerGroupPeerId, namespace: 0, id: Int32(stableId)), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: version.date, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: version.text, attributes: attributes, media: [], peers: peers, associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            entries.append(PatchgramHistoryViewerEntry(message: rawMessage, author: author, profilePeer: message._asMessage().author, copyText: version.text, sourceMessage: nil))
            stableId += 1
        }
    }
    return PatchgramEditHistoryScreen(context: context, title: title, entries: entries, emptyText: nil, showsDateHeaders: false, startsAtBottom: false, isModal: false)
}

// Patchgram "Save deleted messages": a chat's saved deleted messages, oldest first, opened at the
// newest. Each keeps its own author, media, formatting and trash marker; own messages stay on the
// outgoing side.
public func patchgramDeletedMessagesController(context: AccountContext, messages: [EngineMessage]) -> ViewController {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let title = patchgramLocalized("Deleted Messages")
    let groupPeer = patchgramHistoryViewerGroupPeer(title: title)

    var entries: [PatchgramHistoryViewerEntry] = []
    var stableId: UInt32 = 1
    for message in messages {
        let source = message._asMessage()
        let author = source.author ?? patchgramHistoryViewerPlaceholderAuthor(presentationData: presentationData)
        var peers = source.peers
        peers[groupPeer.id] = groupPeer
        peers[author.id] = author
        let flags: MessageFlags = source.flags.contains(.Incoming) ? [.Incoming] : []
        let rawMessage = EngineRawMessage(stableId: stableId, stableVersion: 0, id: EngineMessage.Id(peerId: groupPeer.id, namespace: 0, id: Int32(stableId)), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: source.timestamp, flags: flags, tags: source.tags, globalTags: [], localTags: [], customTags: [], forwardInfo: source.forwardInfo, author: author, text: source.text, attributes: source.attributes, media: source.media, peers: peers, associatedMessages: source.associatedMessages, associatedMessageIds: source.associatedMessageIds, associatedMedia: source.associatedMedia, associatedThreadInfo: nil, associatedStories: source.associatedStories)
        entries.append(PatchgramHistoryViewerEntry(message: rawMessage, author: author, profilePeer: source.author, copyText: source.text, sourceMessage: source))
        stableId += 1
    }
    return PatchgramEditHistoryScreen(context: context, title: title, entries: entries, emptyText: patchgramLocalized("No deleted messages in this chat"), showsDateHeaders: true, startsAtBottom: true, isModal: false, isSearchable: true)
}

/// The trash glyph a saved deleted message carries beside its time, fitted to a context menu icon.
private func patchgramHistoryViewerTrashIcon(color: UIColor) -> UIImage? {
    guard let glyph = UIImage(bundleImageName: "PatchgramExtendedTrash") else {
        return nil
    }
    let canvasSize = CGSize(width: 20.0, height: 20.0)
    let glyphHeight: CGFloat = 16.0
    let glyphSize = CGSize(width: floor(glyph.size.width * glyphHeight / max(1.0, glyph.size.height)), height: glyphHeight)
    let fitted = generateImage(canvasSize, contextGenerator: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        if let cgImage = glyph.cgImage {
            context.draw(cgImage, in: CGRect(origin: CGPoint(x: floor((size.width - glyphSize.width) / 2.0), y: floor((size.height - glyphSize.height) / 2.0)), size: glyphSize))
        }
    })
    return generateTintedImage(image: fitted, color: color)
}
