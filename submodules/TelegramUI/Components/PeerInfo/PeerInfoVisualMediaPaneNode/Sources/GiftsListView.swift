import AsyncDisplayKit
import UIKit
import Display
import ComponentFlow
import TelegramCore
import SwiftSignalKit
import TelegramPresentationData
import AccountContext
import ContextUI
import SearchInputPanelComponent
import PhotoResources
import TelegramUIPreferences
import TelegramStringFormatting
import ItemListPeerItem
import ItemListPeerActionItem
import MergeLists
import ItemListUI
import MultilineTextComponent
import BalancedTextComponent
import Markdown
import PeerInfoPaneNode
import PatchgramLegacyUI
import GiftItemComponent
import PlainButtonComponent
import GiftViewScreen
import SolidRoundedButtonNode
import UndoUI
import LottieComponent
import ButtonComponent
import ContextUI
import DustEffect

final class GiftsListView: UIView, UIGestureRecognizerDelegate {
    /// v2: the page's colour around the tiles (the pane's, `PeerInfoIslandPane`), which a Sale ribbon's outline takes; nil:
    /// the grouped colour (today's).
    var pageColor: UIColor?
    /// v2 (the profile's look switch): the cells' colours animate through the update's transition
    /// (`GiftItemComponent.tintsColors`), their avatars drawn in the theme of every look (`baseTheme`).
    var tintsColors = false
    var baseTheme: (() -> PresentationTheme?)?
    private let context: AccountContext
    private let peerId: EnginePeer.Id
    let profileGifts: ProfileGiftsContext
    private let giftsCollections: ProfileGiftsCollectionsContext?
    
    private let allowsLocalConcepts: Bool
    private let conceptsOnly: Bool
    private let canSelect: Bool
    private let allowsSearchWhileSelecting: Bool
    private let ignoreCollection: Int32?
    private let remainingSelectionCount: Int32
    
    private var dataDisposable: Disposable?
        
    weak var parentController: ViewController?
        
    private var footerText: ComponentView<Empty>?
    
    private let emptyResultsClippingView = UIView()
    private let emptyResultsAnimation = ComponentView<Empty>()
    private let emptyResultsTitle = ComponentView<Empty>()
    private let emptyResultsText = ComponentView<Empty>()
    private let emptyResultsAction = ComponentView<Empty>()
    
    private var currentParams: (size: CGSize, sideInset: CGFloat, bottomInset: CGFloat, deviceMetrics: DeviceMetrics, visibleHeight: CGFloat, isScrollingLockedAtTop: Bool, expandProgress: CGFloat, presentationData: PresentationData)?
    private var visibleBounds: CGRect?
    private var topInset: CGFloat?
    private var isPaneVisible = true
    
    private var theme: PresentationTheme?
    private let presentationDataPromise = Promise<PresentationData>()
    
    private let ready = Promise<Bool>()
    private var didSetReady: Bool = false
    var isReady: Signal<Bool, NoError> {
        return self.ready.get()
    }

    private let statusPromise = Promise<PeerInfoStatusData?>(nil)
    var status: Signal<PeerInfoStatusData?, NoError> {
        self.statusPromise.get()
    }
            
    private var starsProducts: [ProfileGiftsContext.State.StarGift]?
    private var starsItems: [AnyHashable: (StarGiftReference?, ComponentView<Empty>)] = [:]
    private let search = ComponentView<Empty>()
    private let searchState = EmptyComponentState()
    private var searchQuery = ""
    private var searchProducts: [ProfileGiftsContext.State.StarGift]?
    private var searchIndex: [(index: Int, text: String, number: Int32?)] = []
    private var searchWorkItem: DispatchWorkItem?
    private var searchGeneration: Int = 0
    private var searchIsProcessing = false
    
    private var deletedReferences = Set<StarGiftReference>()
    private var dustEffectLayer: DustEffectLayer?

    private(set) var resultsAreEmpty = false
    private var filteredResultsAreEmpty = false
    
    var onContentUpdated: () -> Void = { }
    
    private(set) var selectedItemIds = Set<AnyHashable>()
    private var selectedItemsMap: [AnyHashable: ProfileGiftsContext.State.StarGift] = [:]
    var selectionUpdated: () -> Void = { }
    
    var displayUnpinScreen: ((ProfileGiftsContext.State.StarGift, (() -> Void)?) -> Void)?
    
    var selectedItems: [ProfileGiftsContext.State.StarGift] {
        var gifts: [ProfileGiftsContext.State.StarGift] = []
        var existingIds = Set<AnyHashable>()
        if let currentGifts = self.profileGifts.currentState?.gifts {
            for gift in currentGifts {
                if let itemId = gift.reference?.stringValue {
                    if self.selectedItemIds.contains(itemId) {
                        gifts.append(gift)
                        existingIds.insert(itemId)
                    }
                }
            }
        }
        for itemId in self.selectedItemIds {
            if !existingIds.contains(itemId), let item = self.selectedItemsMap[itemId] {
                gifts.append(item)
            }
        }
        return gifts
    }
    
    /// Selection mode normally trades the search field away: the add-to-collection picker has no
    /// room for one. The gift manager selects out of the whole profile, where finding a gift by
    /// name is the point of the screen, so it opts back in.
    private var searchIsSupported: Bool {
        return !self.conceptsOnly && PatchgramRuntime.searchInGifts && (!self.canSelect || self.allowsSearchWhileSelecting)
    }
    
    private var searchIsActive: Bool {
        return self.searchIsSupported && !self.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    
    /// The gifts the grid is currently showing — the search results while a query is being typed,
    /// the filtered list otherwise. What "select all" means, and what the manager counts.
    var displayedItems: [ProfileGiftsContext.State.StarGift] {
        let allItems = self.starsProducts ?? []
        return self.searchIsActive ? (self.searchProducts ?? allItems) : allItems
    }
    
    func replaceSelection(with gifts: [ProfileGiftsContext.State.StarGift]) {
        self.selectedItemIds.removeAll()
        self.selectedItemsMap.removeAll()
        for gift in gifts {
            guard let itemId = gift.reference?.stringValue else {
                continue
            }
            self.selectedItemIds.insert(itemId)
            self.selectedItemsMap[itemId] = gift
        }
        self.selectionUpdated()
        self.updateScrolling(transition: .easeInOut(duration: 0.25))
    }
    
    private(set) var pinnedReferences: [StarGiftReference] = []
    private var isReordering: Bool = false
    private var reorderingItem: (id: AnyHashable, initialPosition: CGPoint, position: CGPoint)?
    private var reorderedReferences: [StarGiftReference]? {
        didSet {
            self.reorderedReferencesPromise.set(self.reorderedReferences)
        }
    }
    private var reorderedReferencesPromise = ValuePromise<[StarGiftReference]?>(nil)
    
    private var reorderedPinnedReferences: Set<StarGiftReference>? {
        didSet {
            self.reorderedPinnedReferencesPromise.set(self.reorderedPinnedReferences)
        }
    }
    private var reorderedPinnedReferencesPromise = ValuePromise<Set<StarGiftReference>?>(nil)
    
    private var reorderRecognizer: ReorderGestureRecognizer?
    /// The pinned Redo gifts as the owner rearranges them in reorder mode; stored when it ends.
    private var reorderedRedoLayout: [PatchgramRedoLayoutEntry]?
    /// The layout ids of the Redo gifts in the grid, by grid item id.
    private var redoLayoutIds: [AnyHashable: String] = [:]
    
    let maxPinnedCount: Int
    
    var contextAction: ((ProfileGiftsContext.State.StarGift, UIView, ContextGesture) -> Void)?
    var addToCollection: (() -> Void)?
    
    init(context: AccountContext, peerId: EnginePeer.Id, profileGifts: ProfileGiftsContext, giftsCollections: ProfileGiftsCollectionsContext?, canSelect: Bool, allowsLocalConcepts: Bool = false, conceptsOnly: Bool = false, allowsSearchWhileSelecting: Bool = false, ignoreCollection: Int32? = nil, remainingSelectionCount: Int32 = 0) {
        self.context = context
        self.peerId = peerId
        self.profileGifts = profileGifts
        self.giftsCollections = giftsCollections
        self.allowsLocalConcepts = allowsLocalConcepts
        self.conceptsOnly = conceptsOnly
        self.canSelect = canSelect
        self.allowsSearchWhileSelecting = allowsSearchWhileSelecting
        self.ignoreCollection = ignoreCollection
        self.remainingSelectionCount = remainingSelectionCount
                
        if let value = context.currentAppConfiguration.with({ $0 }).data?["stargifts_pinned_to_top_limit"] as? Double {
            self.maxPinnedCount = Int(value)
        } else {
            self.maxPinnedCount = 6
        }
        
        super.init(frame: .zero)

        let dismissKeyboardGesture = UITapGestureRecognizer(target: self, action: #selector(self.dismissKeyboard))
        dismissKeyboardGesture.cancelsTouchesInView = false
        dismissKeyboardGesture.delegate = self
        self.addGestureRecognizer(dismissKeyboardGesture)
                                        
        self.dataDisposable = combineLatest(
            queue: Queue.mainQueue(),
            profileGifts.state,
            self.reorderedReferencesPromise.get(),
            combineLatest(
                PatchgramRuntime.redo3DEnabledSignal,
                PatchgramRuntime.disableCustomGiftsSignal,
                PatchgramRedoModelStore.availableModelsSignal(accountId: peerId.id._internalGetInt64Value()),
                PatchgramRedoModelStore.layoutSignal(accountId: peerId.id._internalGetInt64Value())
            )
        ).startStrict(next: { [weak self] state, reorderedReferences, _ in
            guard let self else {
                return
            }
            let isFirstTime = self.starsProducts == nil
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }

            
            if self.isReordering {
                var stateItems: [ProfileGiftsContext.State.StarGift] = state.gifts
                if let reorderedReferences {
                    var fixedStateItems: [ProfileGiftsContext.State.StarGift] = []
                    
                    var seenIds = Set<StarGiftReference>()
                    for reference in reorderedReferences {
                        if let index = stateItems.firstIndex(where: { $0.reference == reference }) {
                            seenIds.insert(reference)
                            var item = stateItems[index]
                            if self.reorderedPinnedReferences?.contains(reference) == true, !item.pinnedToTop {
                                item = item.withPinnedToTop(true)
                            }
                            fixedStateItems.append(item)
                        }
                    }
                    
                    for item in stateItems {
                        if let reference = item.reference, !seenIds.contains(reference) {
                            var item = item
                            if self.reorderedPinnedReferences?.contains(reference) == true, !item.pinnedToTop {
                                item = item.withPinnedToTop(true)
                            }
                            fixedStateItems.append(item)
                        }
                    }
                    stateItems = fixedStateItems
                }
                self.starsProducts = stateItems
                self.pinnedReferences = Array(stateItems.filter { $0.pinnedToTop }.compactMap { $0.reference })
            } else {
                self.starsProducts = state.filteredGifts
                self.pinnedReferences = Array(state.gifts.filter { $0.pinnedToTop }.compactMap { $0.reference })
            }
            
            if self.conceptsOnly {
                self.starsProducts = []
            }
            self.refreshConceptGift()
            let conceptCount = Int32(self.starsProducts?.filter { PatchgramRedoConcept.isGift($0.gift) }.count ?? 0)
            self.statusPromise.set(.single(PeerInfoStatusData(text: presentationData.strings.SharedMedia_GiftCount((self.conceptsOnly ? 0 : (state.count ?? 0)) + conceptCount), isActivity: true, key: self.conceptsOnly ? .concepts : .gifts)))
            self.resultsAreEmpty = state.filter == .All && (self.starsProducts ?? []).isEmpty && state.dataState != .loading
            self.rebuildSearchIndex(stateItems: self.starsProducts ?? [])
            if self.searchIsSupported && !self.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.scheduleSearch()
            } else {
                self.scheduleSearch()
                self.searchProducts = nil
                self.searchIsProcessing = false
                self.filteredResultsAreEmpty = !self.conceptsOnly && state.filter != .All && (self.starsProducts ?? []).isEmpty
            }
        
            if !self.didSetReady {
                self.didSetReady = true
                self.ready.set(.single(true))
            }
            
            let _ = self.updateScrolling(transition: isFirstTime ? .immediate : .easeInOut(duration: 0.25))
            
            if !self.deletedReferences.isEmpty {
                self.deletedReferences = self.deletedReferences.filter { reference in
                    return state.gifts.contains(where: { $0.reference == reference })
                }
            }
            
            Queue.mainQueue().justDispatch {
                self.onContentUpdated()
            }
        })
        
        self.emptyResultsClippingView.clipsToBounds = true
        self.emptyResultsClippingView.isHidden = true
        self.addSubview(self.emptyResultsClippingView)
        self.search.parentState = self.searchState
        self.searchState._updated = { [weak self] transition, _ in
            guard let self else {
                return
            }
            self.updateScrolling(transition: transition)
            if !self.searchIsProcessing {
                self.onContentUpdated()
            }
        }
        
        let reorderRecognizer = ReorderGestureRecognizer(
            shouldBegin: { [weak self] point in
                guard let self, let (id, item) = self.item(at: point) else {
                    return (allowed: false, requiresLongPress: false, id: nil, item: nil)
                }
                return (allowed: true, requiresLongPress: false, id: id, item: item)
            },
            willBegin: { point in
            },
            began: { [weak self] item in
                guard let self else {
                    return
                }
                self.setReorderingItem(item: item)
            },
            ended: { [weak self] in
                guard let self else {
                    return
                }
                self.setReorderingItem(item: nil)
            },
            moved: { [weak self] distance in
                guard let self else {
                    return
                }
                self.moveReorderingItem(distance: distance)
            },
            isActiveUpdated: { _ in
            }
        )
        self.reorderRecognizer = reorderRecognizer
        self.addGestureRecognizer(reorderRecognizer)
        reorderRecognizer.isEnabled = false

        if self.searchIsSupported {
            self.profileGifts.loadAll()
        }
    }
    
    required init?(coder: NSCoder) {
        preconditionFailure()
    }
    
    /// VoiceOver: the gift tiles on screen plus one row beyond each edge (as ListView's edge rows), in reading order.
    /// The list is laid out at full height inside the profile's scroll, so the tiles far below the screen are left out
    /// until the profile scrolls them closer. Computed only when an accessibility client asks.
    override var accessibilityElements: [Any]? {
        get {
            guard let window = self.window else {
                return nil
            }
            let onScreen = self.convert(window.bounds, from: window)
            var rowHeight: CGFloat = 0.0
            for subview in self.subviews where subview.bounds.height > rowHeight {
                rowHeight = subview.bounds.height
            }
            let listed = onScreen.insetBy(dx: 0.0, dy: -(rowHeight + 10.0))
            var elements: [UIView] = []
            for subview in self.subviews {
                if subview.isHidden || subview.alpha < 0.01 || subview.accessibilityElementsHidden {
                    continue
                }
                if !subview.frame.intersects(listed) {
                    continue
                }
                elements.append(subview)
            }
            elements.sort(by: { lhs, rhs in
                if abs(lhs.frame.minY - rhs.frame.minY) > 1.0 {
                    return lhs.frame.minY < rhs.frame.minY
                }
                return lhs.frame.minX < rhs.frame.minX
            })
            return elements
        } set(value) {
        }
    }
    
    deinit {
        self.dataDisposable?.dispose()
        self.searchWorkItem?.cancel()
    }

    @objc private func dismissKeyboard() {
        self.endEditing(true)
    }

    private func clearSearch() {
        self.searchQuery = ""
        self.scheduleSearch()
        if let searchView = self.search.view as? SearchInputPanelComponent.View {
            searchView.setText(text: "", updateState: false)
            _ = searchView.deactivateInput()
        }
        self.searchState.updated(transition: .immediate, isLocal: true)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var view: UIView? = touch.view
        while let currentView = view {
            if currentView is UITextField || currentView is UITextView || currentView is UIControl {
                return false
            }
            view = currentView.superview
        }
        return true
    }
        
    func item(at point: CGPoint) -> (AnyHashable, ComponentView<Empty>)? {
        for (id, visibleItem) in self.starsItems {
            guard let view = visibleItem.1.view, view.frame.contains(point) else {
                continue
            }
            if let reference = visibleItem.0, self.isCollection || self.pinnedReferences.contains(reference) {
                return (id, visibleItem.1)
            }
            if visibleItem.0 == nil, let redoId = self.redoLayoutIds[id], self.currentRedoLayout.contains(where: { $0.id == redoId }), self.canArrangeRedo {
                return (id, visibleItem.1)
            }
        }
        return nil
    }
        
    func beginReordering() {
        self.profileGifts.updateFilter(.All)
        self.profileGifts.updateSorting(.date)
        
        if let parentController = self.parentController as? PeerInfoScreen {
            parentController.togglePaneIsReordering(isReordering: true)
        } else {
            self.updateIsReordering(isReordering: true, animated: true)
        }
    }
    
    func endReordering() {
        if let parentController = self.parentController as? PeerInfoScreen {
            parentController.togglePaneIsReordering(isReordering: false)
        } else {
            self.updateIsReordering(isReordering: false, animated: true)
        }
    }
    
    private func refreshConceptGift() {
        guard var products = self.starsProducts else {
            return
        }
        products.removeAll(where: { PatchgramRedoConcept.isGift($0.gift) })
        guard self.conceptsOnly && !PatchgramRuntime.disableCustomGifts else {
            self.starsProducts = products
            return
        }
        // While reordering, Redo gifts stay only for an owner who can store where they go.
        let hidesForReordering = self.isReordering && !self.canArrangeRedo
        var concepts: [ProfileGiftsContext.State.StarGift] = []
        if PatchgramRedoConcept.shouldDisplay(
            enabled: PatchgramRuntime.redo3DEnabled,
            allowsLocalConcepts: self.allowsLocalConcepts,
            isSelf: self.peerId == self.context.account.peerId,
            isSelecting: self.canSelect, isReordering: hidesForReordering,
            isCollection: self.profileGifts.collectionId != nil,
            filter: .All
        ), let gift = PatchgramRedoConcept.makeGift(ownerPeerId: self.context.account.peerId) {
            concepts.append(gift)
        }
        // Granted models are gifts of the profile's owner and show to everyone who opens it.
        if self.allowsLocalConcepts && !self.canSelect && !hidesForReordering && self.profileGifts.collectionId == nil {
            let languageCode = self.context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode
            concepts.append(contentsOf: PatchgramRedoConcept.makeGrantedGifts(ownerPeerId: self.peerId, viewerIsOwner: self.peerId == self.context.account.peerId, languageCode: languageCode))
        }
        // Pinned Redo gifts sit among the pinned Telegram gifts and the rest right after them, as
        // sorted by date, the order reordering shows. Sorted by value they all stay in front.
        let sortedByDate = (self.profileGifts.currentState?.sorting ?? .date) == .date
        let layout = sortedByDate ? self.currentRedoLayout : []
        let pinnedIds = Set(layout.map { $0.id })
        self.starsProducts = PatchgramRedoLayout.arrange(
            gifts: products,
            pinnedCount: sortedByDate ? products.prefix(while: { $0.pinnedToTop }).count : 0,
            redo: concepts.map { gift in
                let id = PatchgramRedoConcept.layoutId(gift.gift)
                return (id: id, item: pinnedIds.contains(id) ? gift.withPinnedToTop(true) : gift)
            },
            layout: layout
        )
    }

    /// The pinned Redo gifts: the ones being rearranged, or the stored ones.
    private var currentRedoLayout: [PatchgramRedoLayoutEntry] {
        return self.reorderedRedoLayout ?? PatchgramRedoModelStore.layout(accountId: self.peerId.id._internalGetInt64Value())
    }

    /// Pins or unpins a Redo gift on the owner's profile. While reordering the change waits for the
    /// end of it, like every other move there; otherwise it is stored at once.
    func setRedoPinned(_ product: ProfileGiftsContext.State.StarGift, pinned: Bool) {
        guard PatchgramRedoConcept.isGift(product.gift), self.canArrangeRedo, let presentationData = self.currentParams?.presentationData else {
            return
        }
        let id = PatchgramRedoConcept.layoutId(product.gift)
        let items = self.starsProducts ?? []
        let shownIds = Set(items.filter { PatchgramRedoConcept.isGift($0.gift) }.map { PatchgramRedoConcept.layoutId($0.gift) })
        let pinnedGiftCount = items.filter { !PatchgramRedoConcept.isGift($0.gift) && $0.pinnedToTop }.count
        var layout = self.currentRedoLayout.filter { shownIds.contains($0.id) }
        if pinned {
            guard !layout.contains(where: { $0.id == id }) else {
                return
            }
            // One limit for the pinned block, whatever is pinned in it.
            if pinnedGiftCount + layout.count >= self.maxPinnedCount {
                self.parentController?.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: presentationData.strings.PeerInfo_Gifts_ToastPinLimit_Text(Int32(self.maxPinnedCount)), timeout: nil, customUndoText: nil), elevatedLayout: true, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
                return
            }
            layout.append(PatchgramRedoLayoutEntry(id: id, after: pinnedGiftCount))
        } else {
            guard layout.contains(where: { $0.id == id }) else {
                return
            }
            layout.removeAll(where: { $0.id == id })
        }
        if self.isReordering {
            self.reorderedRedoLayout = layout
            self.refreshConceptGift()
            let _ = self.updateScrolling(transition: .easeInOut(duration: 0.25))
            return
        }
        self.saveRedoLayout(layout)
        self.refreshConceptGift()
        let _ = self.updateScrolling(transition: .easeInOut(duration: 0.25))

        let toastTitle: String?
        let toastText: String
        if pinned {
            var title = ""
            if case let .unique(uniqueGift) = product.gift {
                title = "\(uniqueGift.title) #\(formatCollectibleNumber(uniqueGift.number, dateTimeFormat: presentationData.dateTimeFormat))"
            }
            toastTitle = presentationData.strings.PeerInfo_Gifts_ToastPinned_TitleNew(title).string
            toastText = presentationData.strings.PeerInfo_Gifts_ToastPinned_Text
        } else {
            toastTitle = nil
            toastText = presentationData.strings.PeerInfo_Gifts_ToastUnpinned_Text
        }
        self.parentController?.present(UndoOverlayController(presentationData: presentationData, content: .universal(animation: pinned ? "anim_toastpin" : "anim_toastunpin", scale: 0.06, colors: [:], title: toastTitle, text: toastText, customUndoText: nil, timeout: 5), elevatedLayout: true, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
    }

    func updateIsVisible(_ visible: Bool) {
        guard self.isPaneVisible != visible else {
            return
        }
        self.isPaneVisible = visible
        for (_, item) in self.starsItems {
            if let itemView = item.1.view {
                self.updateRedoVisibility(itemView: itemView)
            }
        }
    }

    private func updateRedoVisibility(itemView: UIView) {
        for view in itemView.subviews {
            if let redoView = view as? PatchgramRedo3DView {
                redoView.updateIsVisible(self.isPaneVisible)
            }
        }
    }

    func updateIsReordering(isReordering: Bool, animated: Bool) {
        if self.isReordering != isReordering {
            self.isReordering = isReordering
            if !isReordering, let layout = self.reorderedRedoLayout {
                self.reorderedRedoLayout = nil
                self.saveRedoLayout(layout)
            }
            self.refreshConceptGift()
            self.rebuildSearchIndex(stateItems: self.starsProducts ?? [])
            
            self.reorderRecognizer?.isEnabled = isReordering
            
            if !isReordering, let _ = self.reorderedReferences, let starsProducts = self.starsProducts {
                let serverGifts = starsProducts.filter { !PatchgramRedoConcept.isGift($0.gift) }
                if let collectionId = self.profileGifts.collectionId {
                    var orderedReferences: [StarGiftReference] = []
                    for gift in serverGifts {
                        if let reference = gift.reference {
                            orderedReferences.append(reference)
                        }
                    }
                    let _ = self.giftsCollections?.reorderGifts(id: collectionId, gifts: orderedReferences).start()
                } else {
                    var pinnedReferences: [StarGiftReference] = []
                    for gift in serverGifts.prefix(self.maxPinnedCount) {
                        if gift.pinnedToTop, let reference = gift.reference {
                            pinnedReferences.append(reference)
                        }
                    }
                    self.profileGifts.updatePinnedToTopStarGifts(references: pinnedReferences)
                }
                
                Queue.mainQueue().after(1.0) {
                    self.reorderedReferences = nil
                    self.reorderedPinnedReferences = nil
                }
            }
            
            self.updateScrolling(transition: animated ? .spring(duration: 0.4) : .immediate)
        }
    }
    
    func setReorderingItem(item: AnyHashable?) {
        var mappedItem: (AnyHashable, ComponentView<Empty>)?
        for (id, visibleItem) in self.starsItems {
            if id == item {
                mappedItem = (id, visibleItem.1)
                break
            }
        }
        
        if self.reorderingItem?.id != mappedItem?.0 {
            if let (id, visibleItem) = mappedItem, let view = visibleItem.view {
                self.addSubview(view)
                self.reorderingItem = (id, view.center, view.center)
            } else {
                self.reorderingItem = nil
            }
            self.updateScrolling(transition: item == nil ? .spring(duration: 0.3) : .immediate)
        }
    }
    
    func moveReorderingItem(distance: CGPoint) {
        if let (id, initialPosition, _) = self.reorderingItem {
            let targetPosition = CGPoint(x: initialPosition.x + distance.x, y: initialPosition.y + distance.y)
            self.reorderingItem = (id, initialPosition, targetPosition)
            self.updateScrolling(transition: .immediate)
            
            if let starsProducts = self.starsProducts, let visibleReorderingItem = self.starsItems[id] {
                for (hoveredId, visibleItem) in self.starsItems {
                    if visibleItem.1 === visibleReorderingItem.1 {
                        continue
                    }
                    if let view = visibleItem.1.view, view.frame.contains(targetPosition) {
                        if let targetIndex = starsProducts.indices.first(where: { self.gridItemId(starsProducts[$0], index: $0) == hoveredId }) {
                            if let reorderItemReference = visibleReorderingItem.0 {
                                // Telegram gifts are placed among themselves: Redo gifts in between do not count.
                                let giftIndex = starsProducts[..<targetIndex].filter { !PatchgramRedoConcept.isGift($0.gift) }.count
                                self.reorderIfPossible(reference: reorderItemReference, toIndex: giftIndex)
                            } else if let redoId = self.redoLayoutIds[id] {
                                self.reorderRedoIfPossible(id: redoId, toIndex: targetIndex)
                            }
                        }
                        break
                    }
                }
            }
        }
    }
    
    private var isCollection: Bool {
        return self.profileGifts.collectionId != nil
    }

    /// Whether the owner can pin and move Redo gifts: their place is stored on the backend, which
    /// takes it only from a device bound to this account.
    var canArrangeRedo: Bool {
        return self.allowsLocalConcepts && self.peerId == self.context.account.peerId && !self.isCollection && PatchgramPremiumManager.shared.canManageRedoLayout(forTelegramId: self.peerId.id._internalGetInt64Value())
    }
    
    private func reorderIfPossible(reference: StarGiftReference, toIndex: Int) {
        if let items = self.starsProducts?.filter({ !PatchgramRedoConcept.isGift($0.gift) }) {
            var toIndex = toIndex
            
            let maxPinnedIndex: Int?
            if self.isCollection {
                maxPinnedIndex = items.count - 1
            } else {
                maxPinnedIndex = items.lastIndex(where: { $0.pinnedToTop })
            }
            if let maxPinnedIndex {
                toIndex = min(toIndex, maxPinnedIndex)
            } else {
                return
            }
            
            var ids = items.compactMap { item -> StarGiftReference? in
                return item.reference
            }
            
            if let fromIndex = ids.firstIndex(of: reference) {
                if fromIndex < toIndex {
                    ids.insert(reference, at: toIndex + 1)
                    ids.remove(at: fromIndex)
                } else if fromIndex > toIndex {
                    ids.remove(at: fromIndex)
                    ids.insert(reference, at: toIndex)
                }
            }
            if self.reorderedReferences != ids {
                self.reorderedReferences = ids
                
                HapticFeedback().tap()
            }
        }
    }

    /// Moves a pinned Redo gift to `toIndex` of the grid, keeping it inside the pinned block.
    private func reorderRedoIfPossible(id: String, toIndex: Int) {
        guard let items = self.starsProducts else {
            return
        }
        let pinned = Set(self.currentRedoLayout.map { $0.id })
        let current: [String?] = items.map { PatchgramRedoConcept.isGift($0.gift) ? PatchgramRedoConcept.layoutId($0.gift) : nil }
        guard pinned.contains(id), let fromIndex = current.firstIndex(of: id), fromIndex != toIndex else {
            return
        }
        var ids = current
        ids.remove(at: fromIndex)
        ids.insert(id, at: min(toIndex, ids.count))
        let pinnedGiftCount = items.filter { !PatchgramRedoConcept.isGift($0.gift) && $0.pinnedToTop }.count
        let layout = PatchgramRedoLayout.layout(of: ids, pinned: pinned).map { entry in
            PatchgramRedoLayoutEntry(id: entry.id, after: min(entry.after, pinnedGiftCount))
        }
        if layout != PatchgramRedoLayout.layout(of: current, pinned: pinned) {
            self.reorderedRedoLayout = layout
            HapticFeedback().tap()
            self.refreshConceptGift()
            let _ = self.updateScrolling(transition: .easeInOut(duration: 0.25))
        }
    }

    /// Stores the owner's Redo layout on the backend, showing it at once and taking it back if the
    /// backend refuses: everybody who opens the profile sees the stored one.
    private func saveRedoLayout(_ layout: [PatchgramRedoLayoutEntry]) {
        let accountId = self.peerId.id._internalGetInt64Value()
        let previous = PatchgramRedoModelStore.layout(accountId: accountId)
        guard layout != previous else {
            return
        }
        PatchgramRedoModelStore.updateLayout(accountId: accountId, layout: layout)
        PatchgramPremiumManager.shared.updateRedoLayout(layout) { [weak self] stored in
            if let stored {
                PatchgramRedoModelStore.updateLayout(accountId: accountId, layout: stored)
                return
            }
            PatchgramRedoModelStore.updateLayout(accountId: accountId, layout: previous)
            guard let self, let presentationData = self.currentParams?.presentationData else {
                return
            }
            self.parentController?.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: presentationData.strings.Login_UnknownError, timeout: nil, customUndoText: nil), elevatedLayout: true, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
        }
    }

    private func gridItemId(_ product: ProfileGiftsContext.State.StarGift, index: Int) -> AnyHashable {
        let info: String
        switch product.gift {
        case let .generic(gift):
            info = "g_\(gift.id)"
        case let .unique(gift):
            info = "u_\(gift.id)"
        }
        let stableId = PatchgramRedoConcept.isGift(product.gift) ? PatchgramRedoConcept.stableId(product.gift) : (product.reference?.stringValue ?? "\(index)")
        return AnyHashable("\(stableId)_\(info)")
    }
                    
    func loadMore() {
        guard !self.conceptsOnly else { return }
        self.profileGifts.loadMore()
    }

    private func giftSearchVariants(title: String, number: Int32) -> [String] {
        let titleWords = title.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let normalizedTitle = titleWords.joined(separator: " ")
        let compactTitle = titleWords.joined()
        let numberString = String(number)
        return [
            "\(compactTitle)\(numberString)",
            "\(compactTitle)-\(numberString)",
            "\(normalizedTitle) \(numberString)",
            "\(normalizedTitle) #\(numberString)"
        ]
    }

    private func searchData(for product: ProfileGiftsContext.State.StarGift) -> (text: String, number: Int32?) {
        var components: [String] = []
        var number: Int32?
        switch product.gift {
        case let .generic(gift):
            if let title = gift.title {
                components.append(title)
            }
        case let .unique(gift):
            components.append(gift.title)
            components.append(String(gift.number))
            components.append(contentsOf: self.giftSearchVariants(title: gift.title, number: gift.number))
            components.append(gift.slug)
            number = gift.number
            for attribute in gift.attributes {
                switch attribute {
                case let .model(name, _, _, _), let .backdrop(name, _, _, _, _, _, _):
                    components.append(name)
                case .pattern, .originalInfo:
                    break
                }
            }
        }
        return (text: components.joined(separator: " ").lowercased(), number: number)
    }

    private func rebuildSearchIndex(stateItems: [ProfileGiftsContext.State.StarGift]) {
        self.searchIndex = stateItems.enumerated().map { index, product in
            let data = self.searchData(for: product)
            return (index: index, text: data.text, number: data.number)
        }
    }

    private func scheduleSearch() {
        let query = self.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard self.searchIsSupported, !query.isEmpty else {
            self.searchGeneration += 1
            self.searchWorkItem?.cancel()
            self.searchWorkItem = nil
            self.searchProducts = nil
            self.searchIsProcessing = false
            return
        }

        self.searchGeneration += 1
        let generation = self.searchGeneration
        let searchIndex = self.searchIndex
        let workItem = DispatchWorkItem { [weak self] in
            let numberQuery: Int32? = {
                let value = query.hasPrefix("#") ? String(query.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines) : query
                return Int32(value)
            }()
            let matchingIndices = searchIndex.compactMap { item -> (index: Int, exactNumber: Bool)? in
                guard item.text.contains(query) else {
                    return nil
                }
                return (index: item.index, exactNumber: numberQuery != nil && item.number == numberQuery)
            }.sorted { lhs, rhs in
                if lhs.exactNumber != rhs.exactNumber {
                    return lhs.exactNumber
                }
                return lhs.index < rhs.index
            }.map { $0.index }
            DispatchQueue.main.async {
                guard let self, self.searchGeneration == generation else {
                    return
                }
                let products = self.starsProducts ?? []
                self.searchProducts = matchingIndices.compactMap { index in
                    guard index < products.count else {
                        return nil
                    }
                    return products[index]
                }
                self.searchIsProcessing = false
                self.filteredResultsAreEmpty = self.searchProducts?.isEmpty == true && !products.isEmpty
                self.searchState.updated(transition: .immediate, isLocal: true)
            }
        }
        self.searchWorkItem?.cancel()
        self.searchWorkItem = workItem
        self.searchIsProcessing = true
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.12, execute: workItem)
    }
    
    private func playDustEffect(itemView: UIView) {
        guard itemView.window != nil, !itemView.bounds.isEmpty else {
            itemView.removeFromSuperview()
            return
        }
        let renderer = UIGraphicsImageRenderer(bounds: itemView.bounds)
        let image = renderer.image { _ in
            itemView.drawHierarchy(in: itemView.bounds, afterScreenUpdates: false)
        }
        
        let dustEffectLayer: DustEffectLayer
        if let current = self.dustEffectLayer {
            dustEffectLayer = current
        } else {
            dustEffectLayer = DustEffectLayer()
            dustEffectLayer.frame = self.visibleBounds ?? self.bounds
            dustEffectLayer.zPosition = 10.0
            dustEffectLayer.becameEmpty = { [weak self] in
                guard let self else {
                    return
                }
                self.dustEffectLayer?.removeFromSuperlayer()
                self.dustEffectLayer = nil
            }
            self.dustEffectLayer = dustEffectLayer
            self.layer.addSublayer(dustEffectLayer)
        }
        dustEffectLayer.addItem(frame: itemView.frame.offsetBy(dx: -dustEffectLayer.frame.minX, dy: -dustEffectLayer.frame.minY), image: image)
        
        itemView.removeFromSuperview()
    }
    
    @discardableResult
    private func updateScrolling(interactive: Bool = false, transition: ComponentTransition) -> CGFloat {
        guard let topInset = self.topInset, let visibleBounds = self.visibleBounds else {
            return 0.0
        }
        return self.updateScrolling(interactive: interactive, topInset: topInset, visibleBounds: visibleBounds, transition: transition)
    }
    
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if let topInset = self.topInset, point.y < topInset {
            return false
        }
        return super.point(inside: point, with: event)
    }
        
    func updateScrolling(interactive: Bool = false, topInset: CGFloat, visibleBounds: CGRect, transition: ComponentTransition) -> CGFloat {
        self.topInset = topInset
        self.visibleBounds = visibleBounds
        
        guard let allStarsProducts = self.starsProducts, let params = self.currentParams else {
            return 0.0
        }
        let searchIsActive = self.searchIsActive
        let starsProducts = searchIsActive ? (self.searchProducts ?? allStarsProducts) : allStarsProducts
        if searchIsActive {
            self.filteredResultsAreEmpty = !self.searchIsProcessing && starsProducts.isEmpty && !allStarsProducts.isEmpty
        } else if let state = self.profileGifts.currentState {
            self.filteredResultsAreEmpty = !self.conceptsOnly && state.filter != .All && state.filteredGifts.isEmpty
        }
        
        let optionSpacing: CGFloat = 10.0
        let itemsSideInset = params.sideInset + 16.0
        
        let defaultItemsInRow = peerInfoGiftsItemsInRow(size: params.size, itemsSideInset: itemsSideInset, spacing: optionSpacing, isTablet: params.deviceMetrics.type == .tablet)
        let itemsInRow = max(1, min(starsProducts.count, defaultItemsInRow))
        let defaultOptionWidth = (params.size.width - itemsSideInset * 2.0 - optionSpacing * CGFloat(defaultItemsInRow - 1)) / CGFloat(defaultItemsInRow)
        let optionWidth = (params.size.width - itemsSideInset * 2.0 - optionSpacing * CGFloat(itemsInRow - 1)) / CGFloat(itemsInRow)
        
        let starsOptionSize = CGSize(width: optionWidth, height: defaultOptionWidth)
                    
        let displaysSearch = self.searchIsSupported
        var gridTopInset = topInset
        if displaysSearch {
            let isTablet: Bool
            if case .tablet = params.deviceMetrics.type {
                isTablet = true
            } else {
                isTablet = false
            }
            let searchSize = self.search.update(
                transition: transition,
                component: AnyComponent(SearchInputPanelComponent(
                    theme: params.presentationData.theme,
                    strings: params.presentationData.strings,
                    metrics: LayoutMetrics(
                        widthClass: isTablet ? .regular : .compact,
                        heightClass: isTablet ? .regular : .compact,
                        orientation: nil
                    ),
                    safeInsets: .zero,
                    placeholder: params.presentationData.strings.Common_Search,
                    hasEdgeEffect: false,
                    showsCancelButton: false,
                    // Patchgram Liquid Glass concept: the profile paints the peer's cover colour
                    // behind this pane, so the stock `.panel` material resolves against a backdrop
                    // it was not tuned for and lands on a grey capsule under same-tone text. Hand it
                    // the card fill the rest of the profile already uses instead.
                    backgroundFillColor: PatchgramProfileDesign.isEnabled(.profile) ? params.presentationData.theme.list.itemBlocksBackgroundColor : nil,
                    updated: { [weak self] query in
                        guard let self else {
                            return
                        }
                        self.searchQuery = query
                        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            self.profileGifts.loadAll()
                        }
                        self.scheduleSearch()
                        self.searchState.updated(transition: .immediate, isLocal: true)
                    },
                    cancel: { [weak self] in
                        guard let self else {
                            return
                        }
                        self.clearSearch()
                    }
                )),
                environment: {},
                containerSize: CGSize(width: params.size.width, height: 80.0)
            )
            if let searchView = self.search.view {
                if searchView.superview == nil {
                    self.addSubview(searchView)
                }
                searchView.isHidden = false
                transition.setFrame(view: searchView, frame: CGRect(origin: CGPoint(x: 0.0, y: topInset), size: searchSize))
            }
            gridTopInset += searchSize.height + 4.0
        } else if let searchView = self.search.view {
            searchView.isHidden = true
        }

        var validIds: [AnyHashable] = []
        var itemFrame = CGRect(origin: CGPoint(x: itemsSideInset, y: gridTopInset), size: starsOptionSize)
        
        var index: Int32 = 0
        for product in starsProducts {
            var isVisible = false
            if visibleBounds.intersects(itemFrame) {
                isVisible = true
            }
            
            if isVisible {
                let itemId = self.gridItemId(product, index: Int(index))
                if PatchgramRedoConcept.isGift(product.gift) {
                    self.redoLayoutIds[itemId] = PatchgramRedoConcept.layoutId(product.gift)
                }
                validIds.append(itemId)
                
                var itemTransition = transition
                let visibleItem: ComponentView<Empty>
                if let (_, current) = self.starsItems[itemId] {
                    visibleItem = current
                } else {
                    visibleItem = ComponentView()
                    self.starsItems[itemId] = (product.reference, visibleItem)
                    itemTransition = .immediate
                }
                
                var ribbonText: String?
                var ribbonColor: GiftItemComponent.Ribbon.Color = .blue
                var ribbonFont: GiftItemComponent.Ribbon.Font = .generic
                
                let peer: GiftItemComponent.Peer?
                let subject: GiftItemComponent.Subject
                var resellAmount: CurrencyAmount?
                
                switch product.gift {
                case let .generic(gift):
                    subject = .starGift(gift: gift, price: "# \(gift.price)")
                    peer = product.fromPeer.flatMap { .peer($0) } ?? .anonymous
                    
                    if let availability = gift.availability {
                        ribbonText = params.presentationData.strings.PeerInfo_Gifts_OneOf(compactNumericCountString(Int(availability.total), decimalSeparator: params.presentationData.dateTimeFormat.decimalSeparator)).string
                    } else {
                        ribbonText = nil
                    }
                case let .unique(gift):
                    subject = .uniqueGift(gift: gift, price: nil)
                    if !(product.text ?? "").isEmpty && !product.nameHidden {
                        peer = product.fromPeer.flatMap { .peer($0) }
                    } else {
                        peer = nil
                    }
                    // An on-chain listing sent from here carries only its TON price until the server reports the lot.
                    resellAmount = gift.resellAmounts?.first(where: { $0.currency == .stars }) ?? gift.resellAmounts?.first(where: { $0.currency == .ton })
                    
                    if !(gift.resellAmounts ?? []).isEmpty {
                        ribbonText = params.presentationData.strings.PeerInfo_Gifts_Sale
                        ribbonFont = .larger
                        ribbonColor = .green
                    } else {
                        ribbonFont = .monospaced
                        ribbonText = "#\(gift.number)"
                        for attribute in gift.attributes {
                            if case let .backdrop(_, _, innerColor, outerColor, _, _, _) = attribute {
                                ribbonColor = .custom(outerColor, innerColor)
                                break
                            }
                        }
                    }
                }
                
                let itemReferenceId = product.reference?.stringValue ?? ""
                
                var isAdded = false
                if let ignoreCollection = self.ignoreCollection, let collectionIds = product.collectionIds, collectionIds.contains(ignoreCollection) {
                    isAdded = true
                }
                
                var itemAlpha: CGFloat = 1.0
                if isAdded {
                    itemAlpha = 0.3
                }
                
                let _ = visibleItem.update(
                    transition: itemTransition,
                    component: AnyComponent(
                        GiftItemComponent(
                            context: self.context,
                            style: .glass,
                            theme: params.presentationData.theme,
                            strings: params.presentationData.strings,
                            peer: peer,
                            subject: subject,
                            ribbon: ribbonText.flatMap { GiftItemComponent.Ribbon(text: $0, font: ribbonFont, color: ribbonColor) },
                            resellPrice: resellAmount?.amount.value,
                            resellPriceCurrency: resellAmount?.currency ?? .stars,
                            isHidden: !product.savedToProfile,
                            isSelected: self.selectedItemIds.contains(itemReferenceId),
                            isPinned: !self.canSelect && product.pinnedToTop,
                            isEditing: self.isReordering && !self.isCollection,
                            mode: self.canSelect && !isAdded ? .select : .profile,
                            tintsColors: self.tintsColors,
                            baseTheme: self.tintsColors ? self.baseTheme?() : nil,
                            // v2 (its look switch is on only there): glass tiles, as iOS 27's coloured glass buttons (the user,
                            // 2026-11-16).
                            glassBackground: self.tintsColors,
                            action: { [weak self] in
                                guard let self, !isAdded, let presentationData = self.currentParams?.presentationData else {
                                    return
                                }
                                if self.canSelect {
                                    if self.selectedItemIds.contains(itemReferenceId) {
                                        self.selectedItemIds.remove(itemReferenceId)
                                    } else {
                                        if self.selectedItemIds.count < self.remainingSelectionCount {
                                            self.selectedItemIds.insert(itemReferenceId)
                                            self.selectedItemsMap[itemReferenceId] = product
                                        }
                                    }
                                    self.selectionUpdated()
                                    self.updateScrolling(transition: .easeInOut(duration: 0.25))
                                } else if self.isReordering {
                                    if PatchgramRedoConcept.isGift(product.gift) {
                                        if !product.pinnedToTop {
                                            self.setRedoPinned(product, pinned: true)
                                        }
                                    } else if case .unique = product.gift, !product.pinnedToTop, let reference = product.reference, let items = self.starsProducts?.filter({ !PatchgramRedoConcept.isGift($0.gift) }) {
                                        if self.pinnedReferences.count >= self.maxPinnedCount {
                                            self.parentController?.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: presentationData.strings.PeerInfo_Gifts_ToastPinLimit_Text(Int32(self.maxPinnedCount)), timeout: nil, customUndoText: nil), elevatedLayout: true, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
                                            return
                                        }
                                        
                                        var reorderedPinnedReferences = Set<StarGiftReference>()
                                        if let current = self.reorderedPinnedReferences {
                                            reorderedPinnedReferences = current
                                        }
                                        reorderedPinnedReferences.insert(reference)
                                        self.reorderedPinnedReferences = reorderedPinnedReferences
                                                                                    
                                        if let maxPinnedIndex = items.lastIndex(where: { $0.pinnedToTop }) {
                                            var reorderedReferences: [StarGiftReference]
                                            if let current = self.reorderedReferences {
                                                reorderedReferences = current
                                            } else {
                                                let ids = items.compactMap { item -> StarGiftReference? in
                                                    return item.reference
                                                }
                                                reorderedReferences = ids
                                            }
                                            reorderedReferences.removeAll(where: { $0 == reference })
                                            reorderedReferences.insert(reference, at: maxPinnedIndex + 1)
                                            self.reorderedReferences = reorderedReferences
                                        }
                                    }
                                } else {
                                    let allSubjects: [GiftViewScreen.Subject] = (self.starsProducts ?? []).map { .profileGift(self.peerId, $0) }
                                    let index = self.starsProducts?.firstIndex(where: { $0 == product }) ?? 0
                                    
                                    var dismissImpl: (() -> Void)?
                                    let controller = GiftViewScreen(
                                        context: self.context,
                                        subject: .profileGift(self.peerId, product),
                                        allSubjects: allSubjects,
                                        index: index,
                                        allSubjectsUpdates: self.profileGifts.state
                                        |> map { [peerId = self.peerId] state -> [GiftViewScreen.Subject] in
                                            return state.filteredGifts.map { .profileGift(peerId, $0) }
                                        },
                                        loadMoreSubjects: { [weak self] in
                                            self?.profileGifts.loadMore()
                                        },
                                        profileGiftsContext: self.profileGifts,
                                        updateSavedToProfile: { [weak self] reference, added in
                                            guard let self else {
                                                return
                                            }
                                            self.profileGifts.updateStarGiftAddedToProfile(reference: reference, added: added)
                                        },
                                        convertToStars: { [weak self] reference in
                                            guard let self else {
                                                return
                                            }
                                            self.profileGifts.convertStarGift(reference: reference)
                                        },
                                        deleteGift: { [weak self] reference in
                                            guard let self else {
                                                return
                                            }
                                            self.deletedReferences.insert(reference)
                                            self.profileGifts.deleteStarGift(reference: reference)
                                        },
                                        dropOriginalDetails: { [weak self] reference in
                                            guard let self else {
                                                return .complete()
                                            }
                                            return self.profileGifts.dropOriginalDetails(reference: reference)
                                        },
                                        transferGift: { [weak self] prepaid, reference, peerId in
                                            guard let self else {
                                                return .complete()
                                            }
                                            return self.profileGifts.transferStarGift(prepaid: prepaid, reference: reference, peerId: peerId)
                                        },
                                        upgradeGift: { [weak self] formId, reference, keepOriginalInfo in
                                            guard let self else {
                                                return .never()
                                            }
                                            return self.profileGifts.upgradeStarGift(formId: formId, reference: reference, keepOriginalInfo: keepOriginalInfo)
                                        },
                                        buyGift: { [weak self] slug, peerId, price, hideName, text, entities in
                                            guard let self else {
                                                return .never()
                                            }
                                            return self.profileGifts.buyStarGift(slug: slug, peerId: peerId, price: price, hideName: hideName, text: text, entities: entities)
                                        },
                                        updateResellStars: { [weak self] reference, price in
                                            guard let self else {
                                                return .never()
                                            }
                                            return self.profileGifts.updateStarGiftResellPrice(reference: reference, price: price)
                                        },
                                        updateGiftLocally: { [weak self] reference, gift in
                                            self?.profileGifts.updateUniqueGiftLocally(reference: reference, gift: gift)
                                        },
                                        togglePinnedToTop: { [weak self] reference, pinnedToTop in
                                            guard let self else {
                                                return false
                                            }
                                            if pinnedToTop && self.pinnedReferences.count >= self.maxPinnedCount {
                                                self.displayUnpinScreen?(product, {
                                                    dismissImpl?()
                                                })
                                                return false
                                            }
                                            self.profileGifts.updateStarGiftPinnedToTop(reference: reference, pinnedToTop: pinnedToTop)
                                            
                                            var title = ""
                                            if case let .unique(uniqueGift) = product.gift {
                                                title = "\(uniqueGift.title) #\(formatCollectibleNumber(uniqueGift.number, dateTimeFormat: params.presentationData.dateTimeFormat))"
                                            }
                                            
                                            if pinnedToTop {
                                                Queue.mainQueue().after(0.35) {
                                                    let toastTitle = params.presentationData.strings.PeerInfo_Gifts_ToastPinned_TitleNew(title).string
                                                    let toastText = params.presentationData.strings.PeerInfo_Gifts_ToastPinned_Text
                                                    self.parentController?.present(UndoOverlayController(presentationData: params.presentationData, content: .universal(animation: "anim_toastpin", scale: 0.06, colors: [:], title: toastTitle, text: toastText, customUndoText: nil, timeout: 5), elevatedLayout: true, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
                                                }
                                            }
                                            return true
                                        },
                                        shareStory: { [weak self] uniqueGift in
                                            guard let self, let parentController = self.parentController else {
                                                return
                                            }
                                            Queue.mainQueue().after(0.15) {
                                                let controller = self.context.sharedContext.makeStorySharingScreen(context: self.context, subject: .gift(uniqueGift), parentController: parentController)
                                                parentController.push(controller)
                                            }
                                        }
                                    )
                                    dismissImpl = { [weak controller] in
                                        controller?.dismissAnimated()
                                    }
                                    self.parentController?.push(controller)
                                }
                            },
                            // A Redo gift has a menu only on its owner's profile, where it can be pinned.
                            contextAction: self.isReordering || self.canSelect || (PatchgramRedoConcept.isGift(product.gift) && !(self.allowsLocalConcepts && self.peerId == self.context.account.peerId)) ? nil : { [weak self] view, gesture in
                                guard let self else {
                                    return
                                }
                                self.contextAction?(product, view, gesture)
                            }
                        )
                    ),
                    environment: {},
                    containerSize: starsOptionSize
                )
                if let itemView = visibleItem.view {
                    self.updateRedoVisibility(itemView: itemView)
                    if itemView.superview == nil {
                        self.addSubview(itemView)
                        
                        if !transition.animation.isImmediate {
                            itemView.layer.animateScale(from: 0.01, to: 1.0, duration: 0.25)
                            itemView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.25)
                        }
                    }
                    var itemFrame = itemFrame
                    var isReordering = false
                    if let reorderingItem = self.reorderingItem, itemId == reorderingItem.id {
                        itemFrame = itemFrame.size.centered(around: reorderingItem.position)
                        isReordering = true
                    }
                    if self.isReordering, itemView.layer.animation(forKey: "position") != nil && !isReordering {
                    } else {
                        itemTransition.setFrame(view: itemView, frame: itemFrame)
                    }
                    
                    itemTransition.setAlpha(view: itemView, alpha: itemAlpha)
                    if itemAlpha < 1.0 {
                        itemView.layer.allowsGroupOpacity = true
                    }
                    
                    if self.isReordering && (product.pinnedToTop || self.isCollection) {
                        if itemView.layer.animation(forKey: "shaking_position") == nil {
                            itemView.layer.addReorderingShaking()
                        }
                    } else {
                        if itemView.layer.animation(forKey: "shaking_position") != nil {
                            itemView.layer.removeAnimation(forKey: "shaking_position")
                            itemView.layer.removeAnimation(forKey: "shaking_rotation")
                        }
                    }
                }
            }
            itemFrame.origin.x += itemFrame.width + optionSpacing
            if itemFrame.maxX > params.size.width {
                itemFrame.origin.x = itemsSideInset
                itemFrame.origin.y += starsOptionSize.height + optionSpacing
            }
            index += 1
        }
        
        var removeIds: [AnyHashable] = []
        for (id, item) in self.starsItems {
            if !validIds.contains(id) {
                removeIds.append(id)
                if let itemView = item.1.view {
                    for view in itemView.subviews where view is PatchgramRedo3DView {
                        (view as? PatchgramRedo3DView)?.updateIsVisible(false)
                    }
                    if let reference = item.0, self.deletedReferences.contains(reference) {
                        self.deletedReferences.remove(reference)
                        self.playDustEffect(itemView: itemView)
                    } else if !transition.animation.isImmediate {
                        itemView.layer.animateScale(from: 1.0, to: 0.01, duration: 0.25, removeOnCompletion: false)
                        itemView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, removeOnCompletion: false, completion: { _ in
                            itemView.removeFromSuperview()
                        })
                    } else {
                        itemView.removeFromSuperview()
                    }
                }
            }
        }
        for id in removeIds {
            self.starsItems.removeValue(forKey: id)
            self.redoLayoutIds.removeValue(forKey: id)
        }
        
        var contentHeight = ceil(CGFloat(starsProducts.count) / CGFloat(defaultItemsInRow)) * (starsOptionSize.height + optionSpacing) - optionSpacing + gridTopInset + 16.0
        
        let size = params.size
        let sideInset = params.sideInset
        let bottomInset = params.bottomInset
        let presentationData = params.presentationData
      
        self.theme = presentationData.theme
        
        let textFont = Font.regular(13.0)
        let boldTextFont = Font.semibold(13.0)
        let textColor = presentationData.theme.list.itemSecondaryTextColor
        let linkColor = presentationData.theme.list.itemAccentColor
        let markdownAttributes = MarkdownAttributes(body: MarkdownAttributeSet(font: textFont, textColor: textColor), bold: MarkdownAttributeSet(font: boldTextFont, textColor: textColor), link: MarkdownAttributeSet(font: boldTextFont, textColor: linkColor), linkAttribute: { _ in
            return nil
        })
        
        let buttonSideInset = sideInset + 16.0
        let buttonSize = CGSize(width: size.width - buttonSideInset * 2.0, height: 50.0)
        let effectiveBottomInset = max(8.0, bottomInset)
        let bottomPanelHeight = effectiveBottomInset + buttonSize.height + 8.0
        let visibleHeight = params.visibleHeight
        
        let panelTransition = ComponentTransition.immediate
        let fadeTransition = ComponentTransition.easeInOut(duration: 0.25)
        let contentTopInset = topInset
        var emptyResultsAreVisible = false
        if self.resultsAreEmpty && self.isCollection {
            let sideInset: CGFloat = 44.0
            let emptyTextSpacing: CGFloat = 18.0
            
            self.emptyResultsClippingView.isHidden = false
            
            let emptyResultsTitleSize = self.emptyResultsTitle.update(
                transition: .immediate,
                component: AnyComponent(
                    MultilineTextComponent(
                        text: .plain(NSAttributedString(string: presentationData.strings.PeerInfo_Gifts_EmptyCollection_Title, font: Font.semibold(17.0), textColor: presentationData.theme.list.itemPrimaryTextColor)),
                        horizontalAlignment: .center
                    )
                ),
                environment: {},
                containerSize: CGSize(width: params.size.width - sideInset * 2.0, height: params.size.height)
            )
            let emptyResultsTextSize = self.emptyResultsText.update(
                transition: .immediate,
                component: AnyComponent(
                    MultilineTextComponent(
                        text: .plain(NSAttributedString(string: presentationData.strings.PeerInfo_Gifts_EmptyCollection_Text, font: Font.regular(15.0), textColor: presentationData.theme.list.itemSecondaryTextColor)),
                        horizontalAlignment: .center
                    )
                ),
                environment: {},
                containerSize: CGSize(width: params.size.width - sideInset * 2.0, height: params.size.height)
            )
            let buttonAttributedString = NSAttributedString(string: presentationData.strings.PeerInfo_Gifts_EmptyCollection_Action, font: Font.semibold(17.0), textColor: presentationData.theme.list.itemCheckColors.foregroundColor, paragraphAlignment: .center)
            let emptyResultsActionSize = self.emptyResultsAction.update(
                transition: .immediate,
                component: AnyComponent(
                    ButtonComponent(
                        background: ButtonComponent.Background(
                            style: .glass,
                            color: presentationData.theme.list.itemCheckColors.fillColor,
                            foreground: presentationData.theme.list.itemCheckColors.foregroundColor,
                            pressedColor: presentationData.theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.8)
                        ),
                        content: AnyComponentWithIdentity(
                            id: AnyHashable(buttonAttributedString.string),
                            component: AnyComponent(MultilineTextComponent(text: .plain(buttonAttributedString)))
                        ),
                        isEnabled: true,
                        action: { [weak self] in
                            self?.addToCollection?()
                        }
                    )
                ),
                environment: {},
                containerSize: CGSize(width: 240.0, height: 52.0)
            )
  
            let emptyTotalHeight = emptyResultsTitleSize.height + emptyTextSpacing + emptyResultsTextSize.height + emptyTextSpacing + emptyResultsActionSize.height
            let emptyLayout = peerInfoGiftsEmptyStateLayout(size: params.size, contentTopInset: contentTopInset, visibleHeight: visibleHeight, bottomInset: bottomInset, contentHeight: emptyTotalHeight)
            let emptyTitleY = emptyLayout.contentMinY
            
            panelTransition.setFrame(view: self.emptyResultsClippingView, frame: emptyLayout.clipFrame)
            panelTransition.setBounds(view: self.emptyResultsClippingView, bounds: emptyLayout.clipFrame)
            emptyResultsAreVisible = emptyLayout.isVisible
            let emptyResultsTitleFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((params.size.width - emptyResultsTitleSize.width) / 2.0), y: emptyTitleY), size: emptyResultsTitleSize)
            let emptyResultsTextFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((params.size.width - emptyResultsTextSize.width) / 2.0), y: emptyResultsTitleFrame.maxY + emptyTextSpacing), size: emptyResultsTextSize)
            let emptyResultsActionFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((params.size.width - emptyResultsActionSize.width) / 2.0), y: emptyResultsTextFrame.maxY + emptyTextSpacing), size: emptyResultsActionSize)
            
            if let view = self.emptyResultsTitle.view {
                if view.superview == nil {
                    view.alpha = 0.0
                    fadeTransition.setAlpha(view: view, alpha: 1.0)
                    self.emptyResultsClippingView.addSubview(view)
                }
                view.bounds = CGRect(origin: .zero, size: emptyResultsTitleFrame.size)
                panelTransition.setPosition(view: view, position: emptyResultsTitleFrame.center)
            }
            if let view = self.emptyResultsText.view {
                if view.superview == nil {
                    view.alpha = 0.0
                    fadeTransition.setAlpha(view: view, alpha: 1.0)
                    self.emptyResultsClippingView.addSubview(view)
                }
                view.bounds = CGRect(origin: .zero, size: emptyResultsTextFrame.size)
                panelTransition.setPosition(view: view, position: emptyResultsTextFrame.center)
            }
            if let view = self.emptyResultsAction.view {
                if view.superview == nil {
                    view.alpha = 0.0
                    fadeTransition.setAlpha(view: view, alpha: 1.0)
                    self.emptyResultsClippingView.addSubview(view)
                }
                view.bounds = CGRect(origin: .zero, size: emptyResultsActionFrame.size)
                panelTransition.setPosition(view: view, position: emptyResultsActionFrame.center)
            }
        } else if self.filteredResultsAreEmpty {
            let sideInset: CGFloat = 44.0
            let emptyAnimationHeight = 148.0
            let bottomInset: CGFloat = bottomPanelHeight
            let emptyAnimationSpacing: CGFloat = 20.0
            let emptyTextSpacing: CGFloat = 18.0
            
            self.emptyResultsClippingView.isHidden = false
            
            let emptyResultsTitleSize = self.emptyResultsTitle.update(
                transition: .immediate,
                component: AnyComponent(
                    MultilineTextComponent(
                        text: .plain(NSAttributedString(string: presentationData.strings.PeerInfo_Gifts_NoResults, font: Font.semibold(17.0), textColor: presentationData.theme.list.itemPrimaryTextColor)),
                        horizontalAlignment: .center
                    )
                ),
                environment: {},
                containerSize: params.size
            )
            let emptyResultsActionSize = self.emptyResultsAction.update(
                transition: .immediate,
                component: AnyComponent(
                    PlainButtonComponent(
                        content: AnyComponent(
                            MultilineTextComponent(
                                text: .plain(NSAttributedString(string: presentationData.strings.PeerInfo_Gifts_NoResults_ViewAll, font: Font.regular(17.0), textColor: presentationData.theme.list.itemAccentColor)),
                                horizontalAlignment: .center,
                                maximumNumberOfLines: 0
                            )
                        ),
                        effectAlignment: .center,
                        action: { [weak self] in
                            guard let self else {
                                return
                            }
                            self.clearSearch()
                            self.profileGifts.updateFilter(.All)
                        },
                        animateScale: false
                    )
                ),
                environment: {},
                containerSize: CGSize(width: params.size.width - sideInset * 2.0, height: visibleHeight)
            )
            let emptyResultsAnimationSize = self.emptyResultsAnimation.update(
                transition: .immediate,
                component: AnyComponent(LottieComponent(
                    content: LottieComponent.AppBundleContent(name: "ChatListNoResults")
                )),
                environment: {},
                containerSize: CGSize(width: emptyAnimationHeight, height: emptyAnimationHeight)
            )
  
            let emptyTotalHeight = emptyAnimationHeight + emptyAnimationSpacing + emptyResultsTitleSize.height + emptyResultsActionSize.height + emptyTextSpacing
            // Keep the no-results content centered in the area below the search bar.
            // The search panel occupies roughly 84 points, so the remaining content
            // center moves down by half of that amount.
            let searchContentOffset: CGFloat = searchIsActive ? 42.0 : 0.0
            let emptyLayout = peerInfoGiftsEmptyStateLayout(size: params.size, contentTopInset: contentTopInset, visibleHeight: visibleHeight, bottomInset: bottomInset, contentHeight: emptyTotalHeight)
            let emptyAnimationY = emptyLayout.contentMinY + searchContentOffset
            
            panelTransition.setFrame(view: self.emptyResultsClippingView, frame: emptyLayout.clipFrame)
            panelTransition.setBounds(view: self.emptyResultsClippingView, bounds: emptyLayout.clipFrame)
            emptyResultsAreVisible = emptyLayout.isVisible
            let emptyResultsAnimationFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((params.size.width - emptyResultsAnimationSize.width) / 2.0), y: emptyAnimationY), size: emptyResultsAnimationSize)
            
            let emptyResultsTitleFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((params.size.width - emptyResultsTitleSize.width) / 2.0), y: emptyResultsAnimationFrame.maxY + emptyAnimationSpacing), size: emptyResultsTitleSize)
            
            let emptyResultsActionFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((params.size.width - emptyResultsActionSize.width) / 2.0), y: emptyResultsTitleFrame.maxY + emptyTextSpacing), size: emptyResultsActionSize)
            
            if let view = self.emptyResultsAnimation.view as? LottieComponent.View {
                if view.superview == nil {
                    view.alpha = 0.0
                    fadeTransition.setAlpha(view: view, alpha: 1.0)
                    self.emptyResultsClippingView.addSubview(view)
                    view.playOnce()
                }
                view.bounds = CGRect(origin: .zero, size: emptyResultsAnimationFrame.size)
                panelTransition.setPosition(view: view, position: emptyResultsAnimationFrame.center)
            }
            if let view = self.emptyResultsTitle.view {
                if view.superview == nil {
                    view.alpha = 0.0
                    fadeTransition.setAlpha(view: view, alpha: 1.0)
                    self.emptyResultsClippingView.addSubview(view)
                }
                view.bounds = CGRect(origin: .zero, size: emptyResultsTitleFrame.size)
                panelTransition.setPosition(view: view, position: emptyResultsTitleFrame.center)
            }
            if let view = self.emptyResultsAction.view {
                if view.superview == nil {
                    view.alpha = 0.0
                    fadeTransition.setAlpha(view: view, alpha: 1.0)
                    self.emptyResultsClippingView.addSubview(view)
                }
                view.bounds = CGRect(origin: .zero, size: emptyResultsActionFrame.size)
                panelTransition.setPosition(view: view, position: emptyResultsActionFrame.center)
            }
        } else {
            if let view = self.emptyResultsAnimation.view {
                fadeTransition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                    view.removeFromSuperview()
                })
            }
            if let view = self.emptyResultsTitle.view {
                fadeTransition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                    self.emptyResultsClippingView.isHidden = true
                    view.removeFromSuperview()
                })
            }
            if let view = self.emptyResultsText.view {
                fadeTransition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                    view.removeFromSuperview()
                })
            }
            if let view = self.emptyResultsAction.view {
                fadeTransition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                    view.removeFromSuperview()
                })
            }
        }
        
        fadeTransition.setAlpha(view: self.emptyResultsClippingView, alpha: emptyResultsAreVisible ? 1.0 : 0.0)
        
        if self.peerId == self.context.account.peerId, !self.conceptsOnly && !self.canSelect && !self.filteredResultsAreEmpty && self.profileGifts.collectionId == nil && self.emptyResultsClippingView.isHidden {
            let footerText: ComponentView<Empty>
            if let current = self.footerText {
                footerText = current
            } else {
                footerText = ComponentView<Empty>()
                self.footerText = footerText
            }
            let footerTextSize = footerText.update(
                transition: .immediate,
                component: AnyComponent(
                    BalancedTextComponent(
                        text: .markdown(text: presentationData.strings.PeerInfo_Gifts_Info, attributes: markdownAttributes),
                        horizontalAlignment: .center,
                        maximumNumberOfLines: 0,
                        lineSpacing: 0.2
                    )
                ),
                environment: {},
                containerSize: CGSize(width: size.width - 32.0, height: 200.0)
            )
            if let view = footerText.view {
                if view.superview == nil {
                    self.addSubview(view)
                }
                transition.setFrame(view: view, frame: CGRect(origin: CGPoint(x: floor((size.width - footerTextSize.width) / 2.0), y: contentHeight), size: footerTextSize))
            }
            contentHeight += footerTextSize.height
        } else if let footerText = self.footerText {
            self.footerText = nil
            if let view = footerText.view {
                fadeTransition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                    view.removeFromSuperview()
                })
            }
        }
                        
        return contentHeight
    }
        
    func update(size: CGSize, sideInset: CGFloat, bottomInset: CGFloat, deviceMetrics: DeviceMetrics, visibleHeight: CGFloat, isScrollingLockedAtTop: Bool, expandProgress: CGFloat, presentationData: PresentationData, synchronous: Bool, visibleBounds: CGRect, transition: ContainedViewLayoutTransition) -> CGFloat {
        self.currentParams = (size, sideInset, bottomInset, deviceMetrics, visibleHeight, isScrollingLockedAtTop, expandProgress, presentationData)
        self.presentationDataPromise.set(.single(presentationData))
        
        return self.updateScrolling(topInset: self.topInset ?? 0.0, visibleBounds: visibleBounds, transition: ComponentTransition(transition))
    }
}

private extension StarGiftReference {
    var stringValue: String {
        switch self {
        case let .message(messageId):
            return "m_\(messageId.id)"
        case let .peer(peerId, id):
            return "p_\(peerId.toInt64())_\(id)"
        case let .slug(slug):
            return "s_\(slug)"
        }
    }
}


private final class ReorderGestureRecognizer: UIGestureRecognizer {
    private let shouldBegin: (CGPoint) -> (allowed: Bool, requiresLongPress: Bool, id: AnyHashable?, item: ComponentView<Empty>?)
    private let willBegin: (CGPoint) -> Void
    private let began: (AnyHashable) -> Void
    private let ended: () -> Void
    private let moved: (CGPoint) -> Void
    private let isActiveUpdated: (Bool) -> Void
    
    private var initialLocation: CGPoint?
    private var longTapTimer: SwiftSignalKit.Timer?
    private var longPressTimer: SwiftSignalKit.Timer?
    
    private var id: AnyHashable?
    private var itemView: ComponentView<Empty>?
    
    init(shouldBegin: @escaping (CGPoint) -> (allowed: Bool, requiresLongPress: Bool, id: AnyHashable?, item: ComponentView<Empty>?), willBegin: @escaping (CGPoint) -> Void, began: @escaping (AnyHashable) -> Void, ended: @escaping () -> Void, moved: @escaping (CGPoint) -> Void, isActiveUpdated: @escaping (Bool) -> Void) {
        self.shouldBegin = shouldBegin
        self.willBegin = willBegin
        self.began = began
        self.ended = ended
        self.moved = moved
        self.isActiveUpdated = isActiveUpdated
        
        super.init(target: nil, action: nil)
    }
    
    deinit {
        self.longTapTimer?.invalidate()
        self.longPressTimer?.invalidate()
    }
    
    private func startLongTapTimer() {
        self.longTapTimer?.invalidate()
        let longTapTimer = SwiftSignalKit.Timer(timeout: 0.25, repeat: false, completion: { [weak self] in
            self?.longTapTimerFired()
        }, queue: Queue.mainQueue())
        self.longTapTimer = longTapTimer
        longTapTimer.start()
    }
    
    private func stopLongTapTimer() {
        self.itemView = nil
        self.longTapTimer?.invalidate()
        self.longTapTimer = nil
    }
    
    private func startLongPressTimer() {
        self.longPressTimer?.invalidate()
        let longPressTimer = SwiftSignalKit.Timer(timeout: 0.6, repeat: false, completion: { [weak self] in
            self?.longPressTimerFired()
        }, queue: Queue.mainQueue())
        self.longPressTimer = longPressTimer
        longPressTimer.start()
    }
    
    private func stopLongPressTimer() {
        self.itemView = nil
        self.longPressTimer?.invalidate()
        self.longPressTimer = nil
    }
    
    override func reset() {
        super.reset()
        
        self.itemView = nil
        self.stopLongTapTimer()
        self.stopLongPressTimer()
        self.initialLocation = nil
        
        self.isActiveUpdated(false)
    }
    
    private func longTapTimerFired() {
        guard let location = self.initialLocation else {
            return
        }
        
        self.longTapTimer?.invalidate()
        self.longTapTimer = nil
        
        self.willBegin(location)
    }
    
    private func longPressTimerFired() {
        guard let _ = self.initialLocation else {
            return
        }
        
        self.isActiveUpdated(true)
        self.state = .began
        self.longPressTimer?.invalidate()
        self.longPressTimer = nil
        self.longTapTimer?.invalidate()
        self.longTapTimer = nil
        if let id = self.id {
            self.began(id)
        }
        self.isActiveUpdated(true)
    }
    
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        
        if self.numberOfTouches > 1 {
            self.isActiveUpdated(false)
            self.state = .failed
            self.ended()
            return
        }
        
        if self.state == .possible {
            if let location = touches.first?.location(in: self.view) {
                let (allowed, requiresLongPress, id, itemView) = self.shouldBegin(location)
                if allowed {
                    self.isActiveUpdated(true)
                    
                    self.id = id
                    self.itemView = itemView
                    self.initialLocation = location
                    if requiresLongPress {
                        self.startLongTapTimer()
                        self.startLongPressTimer()
                    } else {
                        self.state = .began
                        if let id = self.id {
                            self.began(id)
                        }
                    }
                } else {
                    self.isActiveUpdated(false)
                    self.state = .failed
                }
            } else {
                self.isActiveUpdated(false)
                self.state = .failed
            }
        }
    }
    
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        
        self.initialLocation = nil
        
        self.stopLongTapTimer()
        if self.longPressTimer != nil {
            self.stopLongPressTimer()
            self.isActiveUpdated(false)
            self.state = .failed
        }
        if self.state == .began || self.state == .changed {
            self.isActiveUpdated(false)
            self.ended()
            self.state = .failed
        }
    }
    
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        
        self.initialLocation = nil
        
        self.stopLongTapTimer()
        if self.longPressTimer != nil {
            self.isActiveUpdated(false)
            self.stopLongPressTimer()
            self.state = .failed
        }
        if self.state == .began || self.state == .changed {
            self.isActiveUpdated(false)
            self.ended()
            self.state = .failed
        }
    }
    
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        
        if (self.state == .began || self.state == .changed), let initialLocation = self.initialLocation, let location = touches.first?.location(in: self.view) {
            self.state = .changed
            let offset = CGPoint(x: location.x - initialLocation.x, y: location.y - initialLocation.y)
            self.moved(offset)
        } else if let touch = touches.first, let initialTapLocation = self.initialLocation, self.longPressTimer != nil {
            let touchLocation = touch.location(in: self.view)
            let dX = touchLocation.x - initialTapLocation.x
            let dY = touchLocation.y - initialTapLocation.y
            
            if dX * dX + dY * dY > 3.0 * 3.0 {
                self.stopLongTapTimer()
                self.stopLongPressTimer()
                self.initialLocation = nil
                self.isActiveUpdated(false)
                self.state = .failed
            }
        }
    }
}
