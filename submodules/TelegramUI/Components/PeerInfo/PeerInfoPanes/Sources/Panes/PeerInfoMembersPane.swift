import Foundation
import UIKit
import AsyncDisplayKit
import Display
import ComponentFlow
import TelegramCore
import SwiftSignalKit
import TelegramPresentationData
import AccountContext
import ContextUI
import PhotoResources
import TelegramUIPreferences
import ItemListPeerItem
import ItemListPeerActionItem
import MergeLists
import ItemListUI
import PeerInfoVisualMediaPaneNode
import PeerInfoPaneNode
import ContactsPeerItem
import PatchgramDesignCore
import PeerInfoData

private struct PeerMembersListTransaction {
    let deletions: [ListViewDeleteItem]
    let insertions: [ListViewInsertItem]
    let updates: [ListViewUpdateItem]
    let animated: Bool
}

public enum PeerMembersListAction {
    case open
    case editRank
    case promote
    case restrict
    case remove
    case openStories(sourceView: UIView)
    case openContextMenu(sourceNode: ASDisplayNode, gesture: ContextGesture?)
}

private enum PeerMembersListEntryStableId: Hashable {
    case addMember
    case peer(EnginePeer.Id)
}

private enum PeerMembersListEntry: Comparable, Identifiable {
    case addMember(PresentationTheme, String)
    case member(theme: PresentationTheme, index: Int, member: PeerInfoMember)
        
    var stableId: PeerMembersListEntryStableId {
        switch self {
            case .addMember:
                return .addMember
            case let .member(_, _, member):
                return .peer(member.id)
        }
    }
    
    static func ==(lhs: PeerMembersListEntry, rhs: PeerMembersListEntry) -> Bool {
        switch lhs {
            case let .addMember(lhsTheme, lhsText):
                if case let .addMember(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .member(lhsTheme, lhsIndex, lhsMember):
                if case let .member(rhsTheme, rhsIndex, rhsMember) = rhs, lhsTheme === rhsTheme, lhsIndex == rhsIndex, lhsMember == rhsMember {
                    return true
                } else {
                    return false
                }
        }
    }
    
    static func <(lhs: PeerMembersListEntry, rhs: PeerMembersListEntry) -> Bool {
        switch lhs {
            case .addMember:
                switch rhs {
                    case .addMember:
                        return false
                    case .member:
                        return true
                }
            case let .member(_, lhsIndex, _):
                switch rhs {
                    case .addMember:
                        return false
                    case let .member(_, rhsIndex, _):
                        return lhsIndex < rhsIndex
                }
        }
    }
    
    /// `tintsText` (v2): the rows' colours animate as layer properties on a theme change (the look switch); `baseTheme`: the
    /// theme every look derives from, for what they draw once (avatars, the icon).
    func item(context: AccountContext, presentationData: PresentationData, tintsText: Bool, baseTheme: PresentationTheme?, enclosingPeer: EnginePeer, addMemberAction: @escaping () -> Void, action: @escaping (PeerInfoMember, PeerMembersListAction) -> Void, contextAction: ((PeerInfoMember, ASDisplayNode, ContextGesture?) -> Void)?) -> ListViewItem {
        switch self {
            case let .addMember(_, text):
                let item = ItemListPeerActionItem(presentationData: ItemListPresentationData(presentationData), icon: PresentationResourcesItemList.addPersonIcon(tintsText ? (baseTheme ?? presentationData.theme) : presentationData.theme), title: text, alwaysPlain: true, sectionId: 0, height: .compactPeerList, color: .accent, editing: false, action: {
                    addMemberAction()
                })
                item.tintsText = tintsText
                return item
            case let .member(_, _, member):
                var labelColor = presentationData.theme.list.itemSecondaryTextColor
                var labelBackground = false
                let label: String?
                if let rank = member.rank {
                    label = rank
                } else {
                    switch member.role {
                    case .creator:
                        label = presentationData.strings.GroupInfo_LabelOwner
                    case .admin:
                        label = presentationData.strings.GroupInfo_LabelAdmin
                    case .member:
                        var canEditRank = false
                        if member.id == context.account.peerId {
                            if case let .channel(channel) = enclosingPeer, channel.hasPermission(.editRank) {
                                canEditRank = true
                            } else if case let .legacyGroup(group) = enclosingPeer, !group.hasBannedPermission(.banEditRank) {
                                canEditRank = true
                            }
                        }
                        if canEditRank {
                            label = presentationData.strings.GroupInfo_AddRank
                            labelColor = presentationData.theme.list.itemAccentColor
                        } else {
                            label = nil
                        }
                    }
                }
            
                switch member.role {
                case .creator:
                    labelBackground = true
                    labelColor = patchgramAdaptedRankColor(patchgramOwnerRankBaseColor(), on: presentationData.theme.list.plainBackgroundColor)
                case .admin:
                    labelBackground = true
                    labelColor = patchgramAdaptedRankColor(patchgramAdminRankBaseColor(), on: presentationData.theme.list.plainBackgroundColor)
                default:
                    break
                }
                
                let actions = availableActionsForMemberOfPeer(accountPeerId: context.account.peerId, peer: enclosingPeer, member: member)
                
                var options: [ItemListPeerItemRevealOption] = []
                if actions.contains(.promote), case .channel = enclosingPeer {
                    options.append(ItemListPeerItemRevealOption(type: .neutral, title: presentationData.strings.GroupInfo_ActionPromote, action: {
                        action(member, .promote)
                    }))
                }
                if actions.contains(.restrict) {
                    if case .channel = enclosingPeer {
                        options.append(ItemListPeerItemRevealOption(type: .warning, title: presentationData.strings.GroupInfo_ActionRestrict, action: {
                            action(member, .restrict)
                        }))
                    }
                    options.append(ItemListPeerItemRevealOption(type: .destructive, title: presentationData.strings.Common_Delete, action: {
                        action(member, .remove)
                    }))
                }
            
                var presence: EnginePeer.Presence
                if member.peer.id == context.account.peerId {
                    presence = EnginePeer.Presence(status: .present(until: Int32.max), lastActivity: 0)
                } else if let value = member.presence {
                    presence = EnginePeer.Presence(value)
                } else {
                    presence = EnginePeer.Presence(status: .longTimeAgo, lastActivity: 0)
                }
            
                var status: ContactsPeerItemStatus = .presence(presence, presentationData.dateTimeFormat)
                if case let .user(user) = member.peer, let botInfo = user.botInfo {
                    let botStatus: String
                    if botInfo.flags.contains(.hasAccessToChatHistory) {
                        botStatus = presentationData.strings.Bot_GroupStatusReadsHistory
                    } else {
                        botStatus = presentationData.strings.Bot_GroupStatusDoesNotReadHistory
                    }
                    status = .custom(string: NSAttributedString(string: botStatus, font: Font.regular(floor(presentationData.listsFontSize.itemListBaseFontSize * 14.0 / 17.0)), textColor: presentationData.theme.list.itemSecondaryTextColor), multiline: false, isActive: false, icon: nil)
                }
            
                var canEditRank = false
                if actions.contains(.editRank) {
                    canEditRank = true
                }
                let item = ContactsPeerItem(
                    presentationData: ItemListPresentationData(presentationData),
                    style: .plain,
                    systemStyle: .glass,
                    sectionId: 0,
                    sortOrder: presentationData.nameSortOrder,
                    displayOrder: presentationData.nameDisplayOrder,
                    context: context,
                    peerMode: .memberList,
                    peer: .peer(peer: member.peer, chatPeer: member.peer),
                    status: status,
                    rightLabelText: label.flatMap { .init(text: $0, color: labelColor, hasBackground: labelBackground) },
                    enabled: true,
                    selection: .none,
                    editing: ContactsPeerItemEditing(editable: false, editing: false, revealed: false),
                    options: options,
                    additionalActions: [],
                    actionIcon: .none,
                    index: nil,
                    header: nil,
                    hideBackground: true,
                    action: member.peer.id == context.account.peerId && !canEditRank ? nil : { _ in
                        if member.peer.id == context.account.peerId && canEditRank {
                            action(member, .editRank)
                        } else {
                            action(member, .open)
                        }
                    },
                    disabledAction: nil,
                    setPeerIdWithRevealedOptions: { _, _ in
                    },
                    deletePeer: nil,
                    itemHighlighting: nil,
                    contextAction: contextAction == nil ? nil : { node, gesture, _ in
                        contextAction?(member, node, gesture)
                    },
                    animationCache: context.animationCache,
                    animationRenderer: context.animationRenderer,
                    storyStats: member.storyStats.flatMap { storyStats in
                        return (
                            total: storyStats.totalCount,
                            unseen: storyStats.unseenCount,
                            hasUnseenCloseFriends: storyStats.hasUnseenCloseFriends,
                            hasLiveItems: storyStats.hasLiveItems
                        )
                    },
                    openStories: { _, sourceNode in
                        action(member, .openStories(sourceView: sourceNode.view))
                    }
                )
                item.tintsText = tintsText
                item.baseTheme = baseTheme
                return item

                /*return ItemListPeerItem(
                    presentationData: ItemListPresentationData(presentationData),
                    dateTimeFormat: presentationData.dateTimeFormat,
                    nameDisplayOrder: presentationData.nameDisplayOrder,
                    context: context,
                    peer: EnginePeer(member.peer),
                    presence: member.presence.flatMap(EnginePeer.Presence.init),
                    text: .presence,
                    label: label == nil ? .none : .text(label!, .standard),
                    editing: ItemListPeerItemEditing(editable: !options.isEmpty, editing: false, revealed: false),
                    revealOptions: ItemListPeerItemRevealOptions(options: options),
                    switchValue: nil,
                    enabled: true, 
                    selectable: member.id != context.account.peerId,
                    sectionId: 0,
                    action: {
                        action(member, .open)
                    },
                    setPeerIdWithRevealedOptions: { _, _ in
                    },
                    removePeer: { _ in
                    },
                    contextAction: contextAction == nil ? nil : { node, gesture in
                        contextAction?(member, node, gesture)
                    },
                    hasTopStripe: false,
                    noInsets: true,
                    noCorners: true,
                    disableInteractiveTransitionIfNecessary: true,
                    storyStats: member.storyStats,
                    openStories: { sourceView in
                        action(member, .openStories(sourceView: sourceView))
                    }
                )*/
        }
    }
}

private func preparedTransition(from fromEntries: [PeerMembersListEntry], to toEntries: [PeerMembersListEntry], context: AccountContext, presentationData: PresentationData, tintsText: Bool, baseTheme: PresentationTheme?, enclosingPeer: EnginePeer, addMemberAction: @escaping () -> Void, action: @escaping (PeerInfoMember, PeerMembersListAction) -> Void, contextAction: ((PeerInfoMember, ASDisplayNode, ContextGesture?) -> Void)?) -> PeerMembersListTransaction {
    let (deleteIndices, indicesAndItems, updateIndices) = mergeListsStableWithUpdates(leftList: fromEntries, rightList: toEntries)
    
    let deletions = deleteIndices.map { ListViewDeleteItem(index: $0, directionHint: nil) }
    let insertions = indicesAndItems.map { ListViewInsertItem(index: $0.0, previousIndex: $0.2, item: $0.1.item(context: context, presentationData: presentationData, tintsText: tintsText, baseTheme: baseTheme, enclosingPeer: enclosingPeer, addMemberAction: addMemberAction, action: action, contextAction: contextAction), directionHint: nil) }
    let updates = updateIndices.map { ListViewUpdateItem(index: $0.0, previousIndex: $0.2, item: $0.1.item(context: context, presentationData: presentationData, tintsText: tintsText, baseTheme: baseTheme, enclosingPeer: enclosingPeer, addMemberAction: addMemberAction, action: action, contextAction: contextAction), directionHint: nil) }
    
    return PeerMembersListTransaction(deletions: deletions, insertions: insertions, updates: updates, animated: toEntries.count < fromEntries.count)
}

public final class PeerInfoMembersPaneNode: ASDisplayNode, PeerInfoPaneNode, PeerInfoIslandPane {
    private let context: AccountContext
    private let membersContext: PeerInfoMembersContext
    private let addMemberAction: () -> Void
    private let action: (PeerInfoMember, PeerMembersListAction) -> Void
    
    public weak var parentController: ViewController?
    
    private let listBackgroundView: UIImageView
    /// v2's coloured profile: the island showing the profile's card colours (a portal), over `listBackgroundView`.
    private let islandView = PeerInfoIslandView(cornerRadius: 26.0)
    /// v2: the page's colour around the island (`PeerInfoIslandPane.updateIslandMaskColor`).
    private var islandMaskColor: UIColor?
    private var appliedBlocksBackgroundColor: UIColor?
    /// v2: the island's colour takes the layout's transition (an animated theme update).
    public var animatesThemeChanges = false
    /// v2: the theme every look derives from (`PeerInfoPaneContainerNode.paneBaseTheme`), for the rows' avatars and icon.
    public var baseTheme: (() -> PresentationTheme?)?
    /// The theme the rows were last given, so a change of it under an animated transition reaches them as one.
    private var appliedRowsTheme: PresentationTheme?
    private let listMaskView: UIImageView
    private let listNode: ListViewImpl
    private var currentEntries: [PeerMembersListEntry] = []
    private var enclosingPeer: EnginePeer?
    private var currentState: PeerInfoMembersState?
    private var canLoadMore: Bool = false
    private var enqueuedTransactions: [PeerMembersListTransaction] = []
    
    private var currentParams: (size: CGSize, isScrollingLockedAtTop: Bool)?
    private let presentationDataPromise = Promise<PresentationData>()
    
    private var ignoreListBackgroundUpdates: Bool = false
    
    private let ready = Promise<Bool>()
    private var didSetReady: Bool = false
    public var isReady: Signal<Bool, NoError> {
        return self.ready.get()
    }

    public var status: Signal<PeerInfoStatusData?, NoError> {
        return .single(nil)
    }

    public var tabBarOffsetUpdated: ((ContainedViewLayoutTransition) -> Void)?
    public var tabBarOffset: CGFloat {
        return 0.0
    }
        
    private var disposable: Disposable?
    
    public init(context: AccountContext, peerId: EnginePeer.Id, membersContext: PeerInfoMembersContext, addMemberAction: @escaping () -> Void, action: @escaping (PeerInfoMember, PeerMembersListAction) -> Void) {
        self.context = context
        self.membersContext = membersContext
        self.addMemberAction = addMemberAction
        self.action = action
        
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        self.listNode = ListViewImpl()
        self.listNode.accessibilityPageScrolledString = { row, count in
            return presentationData.strings.VoiceOver_ScrollStatus(row, count).string
        }
        
        self.listBackgroundView = UIImageView()
        self.listBackgroundView.image = generateStretchableFilledCircleImage(diameter: 26.0 * 2.0, color: .white)?.withRenderingMode(.alwaysTemplate)
        self.listMaskView = UIImageView()
        // The rounded list background and its mask are decoration.
        self.listBackgroundView.accessibilityElementsHidden = true
        self.listMaskView.accessibilityElementsHidden = true
        self.listMaskView.image = generateImage(CGSize(width: 16.0 + 26.0 * 2.0 + 16.0, height: 26.0 * 2.0), rotatedContext: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(origin: CGPoint(), size: size))
            context.setFillColor(UIColor.clear.cgColor)
            context.setBlendMode(.copy)
            context.fillEllipse(in: CGRect(origin: CGPoint(x: 16.0, y: 0.0), size: CGSize(width: 26.0 * 2.0, height: 26.0 * 2.0)))
        })?.stretchableImage(withLeftCapWidth: 16 + 26, topCapHeight: 26).withRenderingMode(.alwaysTemplate)
        
        super.init()
        
        self.listNode.preloadPages = true
        self.view.addSubview(self.listBackgroundView)
        self.view.addSubview(self.islandView)
        self.addSubnode(self.listNode)
        self.view.addSubview(self.listMaskView)
        
        self.disposable = (combineLatest(queue: .mainQueue(),
            membersContext.state,
            self.presentationDataPromise.get(),
            context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        )
        |> deliverOnMainQueue).startStrict(next: { [weak self] state, presentationData, enclosingPeer in
            guard let strongSelf = self, let enclosingPeer = enclosingPeer else {
                return
            }
            
            strongSelf.enclosingPeer = enclosingPeer
            strongSelf.currentState = state
            strongSelf.updateState(enclosingPeer: enclosingPeer, state: state, presentationData: presentationData)
        })
        
        self.listNode.visibleBottomContentOffsetChanged = { [weak self] offset in
            guard let strongSelf = self, let state = strongSelf.currentState, case .ready(true) = state.dataState else {
                return
            }
            if case let .known(value) = offset, value < 100.0 {
                strongSelf.membersContext.loadMore()
            }
        }
        
        self.listNode.visibleContentOffsetChanged = { [weak self] offset, transition in
            guard let self else {
                return
            }
            if !self.ignoreListBackgroundUpdates {
                self.updateListBackground(transition: transition)
            }
            self.handOffFlingAtTopIfNeeded(offset: offset)
        }
        self.listNode.beganInteractiveDragging = { [weak self] _ in
            guard let self else {
                return
            }
            self.handsOffFlingAtTop = false
            self.lastDecelerationSample = nil
            self.pullAnchorTranslation = nil
            self.isPullingPage = false
            self.pullRefused = false
        }
        self.listNode.shouldStopScrolling = { [weak self] velocity in
            return self?.listWillEndDragging(velocity: velocity) ?? false
        }
        self.listNode.endedInteractiveDragging = { [weak self] _ in
            self?.listDidEndDragging()
        }
        // After the scroll view's own handler (added first): the list has moved for this step of the pan, so the pull reads
        // where it got to and holds it at its top outside the list's scroll callback.
        self.listNode.scroller.panGestureRecognizer.addTarget(self, action: #selector(self.listPanGesture(_:)))
        self.listNode.displayedItemRangeChanged = { [weak self] _, _ in
            guard let self else {
                return
            }
            if !self.ignoreListBackgroundUpdates {
                self.updateListBackground(transition: .immediate)
            }
        }
    }
    
    deinit {
        self.disposable?.dispose()
    }
    
    public func ensureMessageIsVisible(id: EngineMessage.Id) {   
    }
    
    public func scrollToTop() -> Bool {
        if !self.listNode.scrollToOffsetFromTop(0.0, animated: true) {
            self.listNode.transaction(deleteIndices: [], insertIndicesAndItems: [], updateIndicesAndItems: [], options: [.Synchronous, .LowLatency], scrollToItem: ListViewScrollToItem(index: 0, position: .top(0.0), animated: true, curve: .Default(duration: nil), directionHint: .Up), updateSizeAndInsets: nil, stationaryItemRange: nil, updateOpaqueState: nil, completion: { _ in })
            return true
        } else {
            return false
        }
    }
    
    public func update(size: CGSize, topInset: CGFloat, sideInset: CGFloat, bottomInset: CGFloat, deviceMetrics: DeviceMetrics, visibleHeight: CGFloat, isScrollingLockedAtTop: Bool, expandProgress: CGFloat, navigationHeight: CGFloat, presentationData: PresentationData, synchronous: Bool, transition: ContainedViewLayoutTransition) {
        let isFirstLayout = self.currentParams == nil
        self.currentParams = (size, isScrollingLockedAtTop)
        if self.animatesThemeChanges, let appliedRowsTheme = self.appliedRowsTheme, appliedRowsTheme !== presentationData.theme, transition.isAnimated {
            // The rows' colours animate as layer properties (their tint mode), with no cross-fade: the transition reaches
            // them through their nodes, as the rows' update (on the presentation data's signal) is immediate.
            let tintTransition = ComponentTransition(transition)
            self.listNode.forEachItemNode { itemNode in
                (itemNode as? ContactsPeerItemNode)?.pendingTintTransition = tintTransition
                (itemNode as? ItemListPeerActionItemNode)?.pendingTintTransition = tintTransition
            }
        }
        self.appliedRowsTheme = presentationData.theme
        self.presentationDataPromise.set(.single(presentationData))
        
        self.ignoreListBackgroundUpdates = true
        transition.updateFrame(node: self.listNode, frame: CGRect(origin: CGPoint(), size: size))
        let (duration, curve) = listViewAnimationDurationAndCurve(transition: transition)

        var scrollToItem: ListViewScrollToItem?
        if isScrollingLockedAtTop {
            switch self.listNode.visibleContentOffset() {
            case let .known(value) where value <= CGFloat.ulpOfOne:
                break
            default:
                scrollToItem = ListViewScrollToItem(index: 0, position: .top(0.0), animated: true, curve: .Spring(duration: duration), directionHint: .Up)
            }
        }
        // 12.0 runs the rows edge to edge (reference line 352); the 16 on each side is the inset block.
        let listSideInset: CGFloat = PatchgramDesign.isLegacyDesignEnabled ? 0.0 : 16.0
        self.listNode.transaction(deleteIndices: [], insertIndicesAndItems: [], updateIndicesAndItems: [], options: [.Synchronous, .LowLatency], scrollToItem: scrollToItem, updateSizeAndInsets: ListViewUpdateSizeAndInsets(size: size, insets: UIEdgeInsets(top: topInset, left: sideInset + listSideInset, bottom: bottomInset, right: sideInset + listSideInset), duration: duration, curve: curve), stationaryItemRange: nil, updateOpaqueState: nil, completion: { _ in })
        
        // While a pull moves the page, the lock waits for the release (`applyDeferredScrollingLock`): turning the list's
        // scrolling off under the finger would cancel the drag.
        if !self.isPullingPage {
            self.listNode.scrollEnabled = !isScrollingLockedAtTop
        }
        
        self.ignoreListBackgroundUpdates = false
        self.updateListBackground(transition: transition)
        
        if self.animatesThemeChanges {
            transition.updateTintColor(view: self.listBackgroundView, color: presentationData.theme.list.itemBlocksBackgroundColor)
        } else {
            self.listBackgroundView.tintColor = presentationData.theme.list.itemBlocksBackgroundColor
        }
        // The corner masks follow a theme change as the list background does: a template image whose tint animates (v2's
        // coloured profile switching to the plain page as its tabs pin); today's sets it.
        let maskColor = self.islandMaskColor ?? presentationData.theme.list.blocksBackgroundColor
        if self.animatesThemeChanges {
            peerInfoApplyPageTint(view: self.listMaskView, color: maskColor, transition: transition)
        } else {
            self.listMaskView.tintColor = maskColor
        }
        self.appliedBlocksBackgroundColor = presentationData.theme.list.blocksBackgroundColor
        
        if isFirstLayout, let enclosingPeer = self.enclosingPeer, let state = self.currentState {
            self.updateState(enclosingPeer: enclosingPeer, state: state, presentationData: presentationData)
        }
    }
    
    private func updateState(enclosingPeer: EnginePeer, state: PeerInfoMembersState, presentationData: PresentationData) {
        var entries: [PeerMembersListEntry] = []
        if state.canAddMembers {
            entries.append(.addMember(presentationData.theme, presentationData.strings.GroupInfo_AddParticipant))
        }
        for member in state.members {
            entries.append(.member(theme: presentationData.theme, index: entries.count, member: member))
        }
        
        let transaction = preparedTransition(from: self.currentEntries, to: entries, context: self.context, presentationData: presentationData, tintsText: self.animatesThemeChanges, baseTheme: self.animatesThemeChanges ? self.baseTheme?() : nil, enclosingPeer: enclosingPeer, addMemberAction: { [weak self] in
            self?.addMemberAction()
        }, action: { [weak self] member, action in
            guard let self else {
                return
            }
            
            if case .open = action {
                self.listNode.clearHighlightAnimated(true)
            }
            
            self.action(member, action)
        }, contextAction: { [weak self] member, sourceNode, gesture in
            guard let self else {
                return
            }
            var node: ContextExtractedContentContainingNode?
            if let sourceNode = sourceNode as? ContextExtractedContentContainingNode {
                node = sourceNode
            } else {
                for subnode in sourceNode.subnodes ?? [] {
                    if let subnode = subnode as? ContextExtractedContentContainingNode {
                        node = subnode
                        break
                    }
                }
            }
            guard let node else {
                gesture?.cancel()
                return
            }

            self.action(member, .openContextMenu(sourceNode: node, gesture: gesture))
        })
        self.enclosingPeer = enclosingPeer
        self.currentEntries = entries
        self.enqueuedTransactions.append(transaction)
        self.dequeueTransaction()
    }
    
    private func dequeueTransaction() {
        guard let _ = self.currentParams, let transaction = self.enqueuedTransactions.first else {
            return
        }
        
        self.enqueuedTransactions.remove(at: 0)
        
        var options = ListViewDeleteAndInsertOptions()
        if transaction.animated {
            options.insert(.AnimateInsertion)
        } else {
            options.insert(.Synchronous)
        }
        
        self.listNode.transaction(deleteIndices: transaction.deletions, insertIndicesAndItems: transaction.insertions, updateIndicesAndItems: transaction.updates, options: options, updateSizeAndInsets: nil, updateOpaqueState: nil, completion: { [weak self] _ in
            guard let strongSelf = self else {
                return
            }
            if !strongSelf.didSetReady {
                strongSelf.didSetReady = true
                strongSelf.ready.set(.single(true))
            }
        })
    }
    
    /// Profile v2's page (`PeerInfoPaneNode.topEdgeHandOff`), as the Gifts tab does it: with the tabs pinned, a drag pulled
    /// down past the list's top moves the page instead of stretching the list, its release carries on in the page, and a
    /// fling that runs into the top hands its speed on, so the profile comes back in one gesture.
    public var topEdgeHandOff: ((PeerInfoPaneTopEdgeHandOff) -> Bool)?
    /// Below this speed toward the top (points per second) a fling stops at the top as before.
    private static let topEdgeFlingMinimumVelocity: CGFloat = 150.0
    /// The pan's translation where the finger reached the top, while it is down past it.
    private var pullAnchorTranslation: CGFloat?
    /// The page took the pull: the list holds at its top until the finger comes back above the anchor.
    private var isPullingPage = false
    /// The page refused this drag's pull (editing, searching, moving): the list stretches as before.
    private var pullRefused = false
    /// Our own writes of the offset re-enter the list's scroll callbacks.
    private var isWritingPullOffset = false
    /// The released fling is headed for the top.
    private var handsOffFlingAtTop = false
    /// The deceleration's previous frame, for its speed where it crosses the top.
    private var lastDecelerationSample: (offset: CGFloat, time: CFTimeInterval)?

    /// The list's `scrollViewWillEndDragging`. `velocity`: points per millisecond, offset-signed (negative: toward the
    /// top). True: the list stops where it is (on its top, where the pull holds it).
    private func listWillEndDragging(velocity: CGFloat) -> Bool {
        self.handsOffFlingAtTop = false
        self.lastDecelerationSample = nil
        self.pullAnchorTranslation = nil
        if self.isPullingPage {
            // The finger's own speed, in the window: the list moved with the page, so UIKit's velocity (in the scroll view)
            // undercounts it.
            let fingerVelocity = self.listNode.scroller.panGestureRecognizer.velocity(in: nil).y
            // Still pulling during the call: the page's motion relayouts the tabs, and the lock must wait for the pan's end.
            let _ = self.topEdgeHandOff?(.release(velocity: fingerVelocity))
            self.isPullingPage = false
            // The page's layouts may have asked for the lock while the pull held it off.
            DispatchQueue.main.async { [weak self] in
                self?.applyDeferredScrollingLock()
            }
            return true
        }
        if self.topEdgeHandOff != nil, velocity < 0.0, case let .known(offset) = self.listNode.visibleContentOffset(), offset > 0.5 {
            // Headed for the top: if the deceleration crosses it, it hands on there.
            self.handsOffFlingAtTop = true
        }
        return false
    }

    /// The list's `scrollViewDidEndDragging`: a drag ended without a release (cancelled), the page settles from where the
    /// pull left it.
    private func listDidEndDragging() {
        if self.isPullingPage {
            self.isPullingPage = false
            self.pullAnchorTranslation = nil
            let _ = self.topEdgeHandOff?(.release(velocity: 0.0))
            self.applyDeferredScrollingLock()
        }
    }

    private func applyDeferredScrollingLock() {
        guard !self.isPullingPage, let params = self.currentParams, params.isScrollingLockedAtTop else {
            return
        }
        self.writeTopOffset()
        self.listNode.scrollEnabled = false
    }

    @objc private func listPanGesture(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began, .changed:
            guard let handOff = self.topEdgeHandOff, self.listNode.scroller.isTracking else {
                return
            }
            self.pullIfNeeded(recognizer: recognizer, handOff: handOff)
        default:
            break
        }
    }

    /// The finger down past the top moves the page by as much (no rubber band); back above where it reached the top, the
    /// list scrolls again.
    private func pullIfNeeded(recognizer: UIPanGestureRecognizer, handOff: (PeerInfoPaneTopEdgeHandOff) -> Bool) {
        if self.pullRefused {
            return
        }
        guard case let .known(offset) = self.listNode.visibleContentOffset() else {
            return
        }
        // In the window's coordinates: the list moves down with the page it pulls, which the finger's travel in its own
        // coordinates would subtract (the page would follow at half the finger's speed).
        let translation = recognizer.translation(in: nil).y
        if self.pullAnchorTranslation == nil {
            guard offset < 0.0 else {
                return
            }
            // Where the finger was as the top was reached: the stretch so far is about the finger's travel past it.
            self.pullAnchorTranslation = translation + offset
        }
        guard let anchor = self.pullAnchorTranslation else {
            return
        }
        let distance = max(0.0, translation - anchor)
        // Set before the call: the page's layout inside it locks the tabs below the pin, and the lock must not turn the
        // list's scrolling off under the finger (that cancels the drag).
        self.isPullingPage = self.isPullingPage || distance > 0.0
        if handOff(.pull(distance: distance)) {
            self.isPullingPage = distance > 0.0
            if distance > 0.0 || offset < 0.0 {
                self.writeTopOffset()
            }
            if distance <= 0.0 {
                self.pullAnchorTranslation = nil
            }
        } else {
            self.pullRefused = true
            self.isPullingPage = false
            self.pullAnchorTranslation = nil
        }
    }

    /// From `visibleContentOffsetChanged`: a released fling crossing the list's top stops the list there and hands its
    /// speed to the page.
    private func handOffFlingAtTopIfNeeded(offset: ListViewVisibleContentOffset) {
        if self.isWritingPullOffset {
            return
        }
        guard let handOff = self.topEdgeHandOff, self.handsOffFlingAtTop, !self.listNode.scroller.isTracking, self.listNode.scroller.isDecelerating, case let .known(offset) = offset else {
            self.lastDecelerationSample = nil
            return
        }
        let previous = self.lastDecelerationSample
        if let previous, previous.offset == offset {
            // The list reports its offset more than once per frame.
            return
        }
        let time = CACurrentMediaTime()
        self.lastDecelerationSample = (offset, time)
        guard offset < 0.0, let previous, previous.offset >= 0.0 else {
            return
        }
        self.handsOffFlingAtTop = false
        self.lastDecelerationSample = nil
        let elapsed = time - previous.time
        // The speed over the frame that crossed the top: the list stops on it (no bounce) and the page goes on.
        let speed = elapsed > 0.001 ? (previous.offset - offset) / CGFloat(elapsed) : 0.0
        // Out of the list's scroll callback (this runs inside it), before the frame is drawn.
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            // Setting the offset stops the deceleration.
            self.writeTopOffset()
            if speed >= PeerInfoMembersPaneNode.topEdgeFlingMinimumVelocity {
                // The page's motion relayouts the tabs, which locks the list at its top.
                let _ = handOff(.fling(velocity: speed))
            }
            DispatchQueue.main.async { [weak self] in
                self?.finishStoppedDeceleration()
            }
        }
    }

    /// A deceleration stopped by an offset write may end without `scrollViewDidEndDecelerating`, which leaves the list
    /// believing it still decelerates (and its display link holding the maximum frame rate).
    private func finishStoppedDeceleration() {
        let scroller = self.listNode.scroller
        if self.listNode.isDeceleratingAfterTracking, !scroller.isDecelerating, !scroller.isTracking {
            scroller.delegate?.scrollViewDidEndDecelerating?(scroller)
        }
    }

    /// Moves the list so that its first row sits on its top, through the list's own scroll view so the rows follow.
    private func writeTopOffset() {
        guard case let .known(offset) = self.listNode.visibleContentOffset(), offset != 0.0 else {
            return
        }
        let scroller = self.listNode.scroller
        self.isWritingPullOffset = true
        scroller.contentOffset = CGPoint(x: scroller.contentOffset.x, y: scroller.contentOffset.y - offset)
        self.isWritingPullOffset = false
    }

    public func updateIslandBackgroundSource(_ source: PortalSourceView?, transition: ContainedViewLayoutTransition) {
        self.islandView.update(source: source, transition: transition)
    }

    public func updateIslandMaskColor(_ color: UIColor?, transition: ContainedViewLayoutTransition) {
        self.islandMaskColor = color
        // v2 (its theme follows the page): only stored; the layout that follows in the same pass applies it with its
        // transition and the new theme. Applied here, nil resolved against the previous theme: unpinning a coloured
        // profile faded the masks to the pinned theme's grouped grey before they cleared (review of 3035f543cb, I1).
        if self.animatesThemeChanges {
            return
        }
        if let blocksBackgroundColor = self.appliedBlocksBackgroundColor {
            transition.updateTintColor(view: self.listMaskView, color: color ?? blocksBackgroundColor)
        }
    }

    private func updateListBackground(transition: ContainedViewLayoutTransition) {
        guard self.listNode.visibleSize.width != 0.0 else {
            return
        }
        
        var distanceToTop: CGFloat = -100.0
        var distanceToBottom: CGFloat = -100.0
        switch self.listNode.visibleContentOffset() {
        case let .known(topOffset):
            distanceToTop = -topOffset + self.listNode.insets.top
        default:
            break
        }
        switch self.listNode.visibleBottomContentOffset() {
        case let .known(bottomOffset):
            distanceToBottom = -bottomOffset + self.listNode.insets.bottom
        default:
            break
        }
        
        distanceToTop = max(-100.0, distanceToTop)
        distanceToBottom = max(-100.0, distanceToBottom)
        
        let listBackgroundFrame = CGRect(origin: CGPoint(x: 16.0, y: distanceToTop), size: CGSize(width: max(1.0, self.listNode.visibleSize.width - 16.0 * 2.0), height: max(1.0, self.listNode.visibleSize.height - distanceToBottom - distanceToTop)))
        let listMaskFrame = CGRect(origin: CGPoint(x: 0.0, y: listBackgroundFrame.minY), size: CGSize(width: listBackgroundFrame.width + 16.0 * 2.0, height: listBackgroundFrame.height))
        transition.updateFrame(view: self.listBackgroundView, frame: listBackgroundFrame)
        transition.updateFrame(view: self.listMaskView, frame: listMaskFrame)
        // 12.0 has no pane-level backdrop at all — neither this view nor its mask exists there (reference
        // PeerInfoMembersPane, which owns only the list). The grey the "Add Members" row sits on is that
        // row's own background: it is an `ItemListPeerActionItem` in `.blocks` style, while the members
        // below it are `.plain` and take the list's black. Painting the pane instead inverts the two —
        // it greys every member and leaves the action row bare.
        let isLegacyDesign = PatchgramDesign.isLegacyDesignEnabled
        self.listMaskView.isHidden = isLegacyDesign
        self.listBackgroundView.isHidden = isLegacyDesign
        transition.updateFrame(view: self.islandView, frame: listBackgroundFrame)
    }
    
    public func findLoadedMessage(id: EngineMessage.Id) -> EngineMessage? {
        return nil
    }
    
    public func updateHiddenMedia() {
    }
    
    public func transferVelocity(_ velocity: CGFloat) {
        if velocity > 0.0 {
            self.listNode.transferVelocity(velocity)
        }
    }
    
    public func cancelPreviewGestures() {
    }
    
    public func transitionNodeForGallery(messageId: EngineMessage.Id, media: EngineMedia) -> (ASDisplayNode, CGRect, () -> (UIView?, UIView?))? {
        return nil
    }
    
    public func addToTransitionSurface(view: UIView) {
    }
    
    public func updateSelectedMessages(animated: Bool) {
    }
}

public final class PeerInfoMemberExtractedContentSource: ContextExtractedContentSource {
    public var keepInPlace: Bool
    public let ignoreContentTouches: Bool = false
    public let blurBackground: Bool

    private let sourceNode: ContextExtractedContentContainingNode
    
    public var centerVertically: Bool
    public var shouldBeDismissed: Signal<Bool, NoError>
    
    public init(sourceNode: ContextExtractedContentContainingNode, keepInPlace: Bool, blurBackground: Bool, centerVertically: Bool, shouldBeDismissed: Signal<Bool, NoError>) {
        self.sourceNode = sourceNode
        self.keepInPlace = keepInPlace
        self.blurBackground = blurBackground
        self.centerVertically = centerVertically
        self.shouldBeDismissed = shouldBeDismissed
    }
    
    public func takeView() -> ContextControllerTakeViewInfo? {
        return ContextControllerTakeViewInfo(containingItem: .node(self.sourceNode), contentAreaInScreenSpace: mainWindowScreenBounds)
    }
    
    public func putBack() -> ContextControllerPutBackViewInfo? {
        return ContextControllerPutBackViewInfo(contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}
