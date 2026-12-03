import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import PresentationDataUtils
import AccountContext
import ComponentFlow
import ViewControllerComponent
import BundleIconComponent
import MultilineTextComponent
import PlainButtonComponent
import GlassBackgroundComponent
import ContextUI
import GiftViewScreen
import PatchgramDesignCore
import UndoUI

// Patchgram: the gift manager. The profile grid acts on one gift at a time — a context menu per
// gift — which is fine for a handful and unusable for a page full of them. This is the same grid in
// selection mode with the four bulk actions that are worth repeating: show, hide, sell, transfer.

private let giftManagerDefaultConvertPeriod: Int32 = 90 * 86400

private func giftManagerConvertPeriod(context: AccountContext) -> Int32 {
    if let value = context.currentAppConfiguration.with({ $0 }).data?["stargifts_convert_period_max"] as? Double {
        return Int32(value)
    }
    return giftManagerDefaultConvertPeriod
}

private func giftManagerCurrentTime() -> Int32 {
    return Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
}

/// Runs one action per gift, one after the other, and reports how many of them failed.
///
/// Deliberately a free function: the chain outlives the screen whenever the user dismisses it while
/// a transfer is still in flight, and capturing the screen weakly would abandon the rest of the
/// selection at that point.
private func giftManagerRunSequentially<E>(_ signals: [Signal<Never, E>], index: Int, failures: Int, completion: @escaping (Int) -> Void) {
    guard index < signals.count else {
        completion(failures)
        return
    }
    let _ = (signals[index]
    |> deliverOnMainQueue).startStandalone(error: { _ in
        giftManagerRunSequentially(signals, index: index + 1, failures: failures + 1, completion: completion)
    }, completed: {
        giftManagerRunSequentially(signals, index: index + 1, failures: failures, completion: completion)
    })
}

private final class PatchgramGiftManagerActionsPanelComponent: Component {
    final class Item: Equatable {
        let id: AnyHashable
        let icon: String
        let title: String
        let isEnabled: Bool
        let action: () -> Void

        init(id: AnyHashable, icon: String, title: String, isEnabled: Bool, action: @escaping () -> Void) {
            self.id = id
            self.icon = icon
            self.title = title
            self.isEnabled = isEnabled
            self.action = action
        }

        static func ==(lhs: Item, rhs: Item) -> Bool {
            if lhs === rhs {
                return true
            }
            return lhs.id == rhs.id && lhs.icon == rhs.icon && lhs.title == rhs.title && lhs.isEnabled == rhs.isEnabled
        }
    }

    let theme: PresentationTheme
    let insets: UIEdgeInsets
    let items: [Item]

    init(theme: PresentationTheme, insets: UIEdgeInsets, items: [Item]) {
        self.theme = theme
        self.insets = insets
        self.items = items
    }

    static func ==(lhs: PatchgramGiftManagerActionsPanelComponent, rhs: PatchgramGiftManagerActionsPanelComponent) -> Bool {
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.insets != rhs.insets {
            return false
        }
        if lhs.items != rhs.items {
            return false
        }
        return true
    }

    final class View: UIView {
        // Each action carries its own glass pill, the way the story selection panel does.
        private var itemBackgroundViews: [AnyHashable: GlassBackgroundView] = [:]
        private var itemViews: [AnyHashable: ComponentView<Empty>] = [:]
        private let legacyBackground = UIView()
        private let legacySeparator = UIView()

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.legacyBackground.isUserInteractionEnabled = false
            self.legacySeparator.isUserInteractionEnabled = false
            self.addSubview(self.legacyBackground)
            self.addSubview(self.legacySeparator)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func update(component: PatchgramGiftManagerActionsPanelComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            let itemHeight: CGFloat = 60.0
            let size = CGSize(width: availableSize.width, height: itemHeight + component.insets.bottom)

            let isLegacy = PatchgramDesign.isLegacyDesignEnabled
            self.legacyBackground.isHidden = !isLegacy
            self.legacySeparator.isHidden = !isLegacy
            self.legacyBackground.backgroundColor = component.theme.rootController.tabBar.backgroundColor.withAlphaComponent(1.0)
            self.legacySeparator.backgroundColor = component.theme.rootController.tabBar.separatorColor
            transition.setFrame(view: self.legacyBackground, frame: CGRect(origin: .zero, size: size))
            transition.setFrame(view: self.legacySeparator, frame: CGRect(x: 0.0, y: 0.0, width: size.width, height: UIScreenPixel))

            let outerInset: CGFloat = component.insets.left + 8.0
            let spacing: CGFloat = 8.0
            let count = max(1, component.items.count)
            let pillWidth = floor((availableSize.width - outerInset * 2.0 - spacing * CGFloat(count - 1)) / CGFloat(count))

            var validIds: [AnyHashable] = []
            for i in 0 ..< component.items.count {
                let item = component.items[i]
                let itemTransition: ComponentTransition = item.id == AnyHashable("sell") ? .immediate : transition
                validIds.append(item.id)

                let itemColor = item.isEnabled ? component.theme.list.itemAccentColor : component.theme.list.itemDisabledTextColor

                let itemBackgroundView: GlassBackgroundView
                if let current = self.itemBackgroundViews[item.id] {
                    itemBackgroundView = current
                } else {
                    itemBackgroundView = GlassBackgroundView()
                    itemBackgroundView.isUserInteractionEnabled = false
                    self.itemBackgroundViews[item.id] = itemBackgroundView
                    self.addSubview(itemBackgroundView)
                }

                itemBackgroundView.isHidden = isLegacy
                let itemView: ComponentView<Empty>
                if let current = self.itemViews[item.id] {
                    itemView = current
                } else {
                    itemView = ComponentView()
                    self.itemViews[item.id] = itemView
                }

                let itemSize = itemView.update(
                    transition: itemTransition,
                    component: AnyComponent(PlainButtonComponent(
                        content: AnyComponent(VStack([
                            AnyComponentWithIdentity(id: "icon", component: AnyComponent(BundleIconComponent(
                                name: item.icon,
                                tintColor: itemColor,
                                maxSize: item.icon == "PatchgramTrash" ? CGSize(width: 24.0, height: 24.0) : nil
                            ))),
                            AnyComponentWithIdentity(id: "title", component: AnyComponent(MultilineTextComponent(
                                text: .plain(NSAttributedString(string: item.title, font: Font.regular(12.0), textColor: itemColor, paragraphAlignment: .center)),
                                horizontalAlignment: .center,
                                maximumNumberOfLines: 1
                            )))
                        ], spacing: 2.0)),
                        effectAlignment: .center,
                        minSize: CGSize(width: pillWidth, height: itemHeight),
                        contentInsets: UIEdgeInsets(top: 0.0, left: 4.0, bottom: 0.0, right: 4.0),
                        action: {
                            item.action()
                        },
                        isEnabled: item.isEnabled,
                        animateAlpha: item.id != AnyHashable("sell"),
                        animateScale: false,
                        animateContents: false
                    )),
                    environment: {},
                    containerSize: CGSize(width: pillWidth, height: itemHeight)
                )

                let pillFrame = CGRect(origin: CGPoint(x: outerInset + CGFloat(i) * (pillWidth + spacing), y: 0.0), size: CGSize(width: pillWidth, height: itemHeight))
                itemTransition.setFrame(view: itemBackgroundView, frame: pillFrame)
                itemBackgroundView.update(
                    size: pillFrame.size,
                    cornerRadius: 20.0,
                    isDark: component.theme.overallDarkAppearance,
                    tintColor: .init(kind: .panel),
                    transition: itemTransition
                )

                if let itemComponentView = itemView.view {
                    if itemComponentView.superview == nil {
                        self.addSubview(itemComponentView)
                        // Behind its own label, never over a neighbour's.
                        self.insertSubview(itemBackgroundView, belowSubview: itemComponentView)
                    }
                    itemTransition.setFrame(view: itemComponentView, frame: CGRect(origin: CGPoint(x: pillFrame.minX + floor((pillWidth - itemSize.width) * 0.5), y: floor((itemHeight - itemSize.height) * 0.5)), size: itemSize))
                }
            }

            var removedIds: [AnyHashable] = []
            for (id, _) in self.itemViews where !validIds.contains(id) {
                removedIds.append(id)
            }
            for id in removedIds {
                self.itemViews.removeValue(forKey: id)?.view?.removeFromSuperview()
                self.itemBackgroundViews.removeValue(forKey: id)?.removeFromSuperview()
            }

            return size
        }
    }

    func makeView() -> View {
        return View()
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

private final class PatchgramGiftManagerScreenComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let peerId: EnginePeer.Id
    let profileGifts: ProfileGiftsContext

    init(context: AccountContext, peerId: EnginePeer.Id, profileGifts: ProfileGiftsContext) {
        self.context = context
        self.peerId = peerId
        self.profileGifts = profileGifts
    }

    static func ==(lhs: PatchgramGiftManagerScreenComponent, rhs: PatchgramGiftManagerScreenComponent) -> Bool {
        return lhs.peerId == rhs.peerId
    }

    private final class ScrollView: UIScrollView {
        override func touchesShouldCancel(in view: UIView) -> Bool {
            return true
        }
    }

    final class View: UIView, UIScrollViewDelegate {
        private let backgroundView: UIView
        private let scrollView: ScrollView

        private var giftsListView: GiftsListView?

        private let actionsPanel = ComponentView<Empty>()
        private var bottomPanelHeight: CGFloat = 60.0
        private var permissionPeerId: EnginePeer.Id?
        private var canDeleteOwnedGifts = false
        private let permissionDisposable = MetaDisposable()

        private var component: PatchgramGiftManagerScreenComponent?
        private weak var state: EmptyComponentState?
        private var environment: EnvironmentType?

        override init(frame: CGRect) {
            self.backgroundView = UIView()

            self.scrollView = ScrollView()
            self.scrollView.showsVerticalScrollIndicator = true
            self.scrollView.showsHorizontalScrollIndicator = false
            self.scrollView.scrollsToTop = false
            self.scrollView.delaysContentTouches = false
            self.scrollView.canCancelContentTouches = true
            self.scrollView.contentInsetAdjustmentBehavior = .never
            if #available(iOS 13.0, *) {
                self.scrollView.automaticallyAdjustsScrollIndicatorInsets = false
            }
            self.scrollView.alwaysBounceVertical = true

            super.init(frame: frame)

            self.addSubview(self.backgroundView)

            self.scrollView.delegate = self
            self.addSubview(self.scrollView)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            self.permissionDisposable.dispose()
        }

        private var controller: ViewController? {
            return self.environment?.controller()
        }

        private var selectedGifts: [ProfileGiftsContext.State.StarGift] {
            return self.giftsListView?.selectedItems ?? []
        }

        var selectedItemCount: Int {
            return self.selectedGifts.count
        }

        var hasDisplayedItems: Bool {
            return !(self.giftsListView?.displayedItems.isEmpty ?? true)
        }

        /// Whether everything the grid is currently showing is selected. Counting instead would get
        /// this wrong while a search narrows the grid: the selection can hold more gifts than are
        /// on screen and still miss one of the ones that are.
        var displayedItemsAreSelected: Bool {
            guard let giftsListView = self.giftsListView else {
                return false
            }
            let displayedReferences = Set(giftsListView.displayedItems.compactMap { $0.reference })
            guard !displayedReferences.isEmpty else {
                return false
            }
            let selectedReferences = Set(giftsListView.selectedItems.compactMap { $0.reference })
            return displayedReferences.isSubset(of: selectedReferences)
        }

        func scrollToTop() {
            self.scrollView.setContentOffset(CGPoint(), animated: true)
        }

        /// Adds or removes what the grid is showing, leaving anything selected outside the current
        /// search alone — narrowing the grid should not quietly throw the rest of the selection away.
        func toggleSelectAll() {
            guard let giftsListView = self.giftsListView else {
                return
            }
            let displayedItems = giftsListView.displayedItems
            let selectedItems = giftsListView.selectedItems
            let displayedReferences = Set(displayedItems.compactMap { $0.reference })
            guard !displayedReferences.isEmpty else {
                return
            }
            let selectedReferences = Set(selectedItems.compactMap { $0.reference })

            if displayedReferences.isSubset(of: selectedReferences) {
                giftsListView.replaceSelection(with: selectedItems.filter { gift in
                    guard let reference = gift.reference else {
                        return false
                    }
                    return !displayedReferences.contains(reference)
                })
            } else {
                var updatedItems = selectedItems
                for item in displayedItems {
                    guard let reference = item.reference, !selectedReferences.contains(reference) else {
                        continue
                    }
                    updatedItems.append(item)
                }
                giftsListView.replaceSelection(with: updatedItems)
            }
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            self.updateScrolling(interactive: true, transition: .immediate)
        }

        private func updateScrolling(interactive: Bool = false, transition: ComponentTransition) {
            guard let environment = self.environment, let giftsListView = self.giftsListView else {
                return
            }
            let visibleBounds = self.scrollView.bounds.insetBy(dx: 0.0, dy: -10.0)
            let contentHeight = giftsListView.updateScrolling(topInset: environment.navigationHeight + 10.0, visibleBounds: visibleBounds, transition: transition)

            var contentSize = CGSize(width: self.scrollView.bounds.width, height: contentHeight)
            contentSize.height += environment.safeInsets.bottom
            contentSize.height = max(contentSize.height, self.scrollView.bounds.size.height)
            contentSize.height += self.bottomPanelHeight
            transition.setFrame(view: giftsListView, frame: CGRect(origin: CGPoint(), size: contentSize))

            if self.scrollView.contentSize != contentSize {
                self.scrollView.contentSize = contentSize
            }

            let bottomContentOffset = max(0.0, self.scrollView.contentSize.height - self.scrollView.contentOffset.y - self.scrollView.frame.height)
            if interactive, bottomContentOffset < 200.0 {
                self.giftsListView?.loadMore()
            }
        }

        // MARK: - Eligibility

        /// Gifts that can still be turned back into Stars: the plain ones, inside the window the
        /// server allows conversion in. A unique gift is never convertible — it is resold instead.
        private func convertibleGifts(_ gifts: [ProfileGiftsContext.State.StarGift]) -> [ProfileGiftsContext.State.StarGift] {
            guard let component = self.component else {
                return []
            }
            let deadline = giftManagerCurrentTime() - giftManagerConvertPeriod(context: component.context)
            return gifts.filter { gift in
                guard case .generic = gift.gift, gift.reference != nil else {
                    return false
                }
                guard let convertStars = gift.convertStars, convertStars > 0 else {
                    return false
                }
                return gift.date > deadline
            }
        }

        private func deletableGifts(_ gifts: [ProfileGiftsContext.State.StarGift]) -> [ProfileGiftsContext.State.StarGift] {
            guard self.canDeleteOwnedGifts else { return [] }
            let convertible = Set(self.convertibleGifts(gifts).compactMap { $0.reference })
            return gifts.filter { gift in
                guard case let .generic(value) = gift.gift, value.availability == nil,
                      !gift.isRefunded, let reference = gift.reference,
                      !convertible.contains(reference) else { return false }
                if case let .peer(peerId, _) = reference { return peerId == self.component?.peerId }
                return self.component?.peerId == self.component?.context.account.peerId
            }
        }

        /// Unique gifts that can be put on the resale market. A gift held on Fragment is out of the
        /// app's hands, and one still inside its lock-up period is refused by the server.
        private func resellableGifts(_ gifts: [ProfileGiftsContext.State.StarGift]) -> [ProfileGiftsContext.State.StarGift] {
            let currentTime = giftManagerCurrentTime()
            return gifts.filter { gift in
                guard case let .unique(uniqueGift) = gift.gift, uniqueGift.hostPeerId == nil, gift.reference != nil else {
                    return false
                }
                if let canResaleDate = gift.canResaleDate, currentTime < canResaleDate {
                    return false
                }
                return true
            }
        }

        private func transferableGifts(_ gifts: [ProfileGiftsContext.State.StarGift]) -> [ProfileGiftsContext.State.StarGift] {
            let currentTime = giftManagerCurrentTime()
            return gifts.filter { gift in
                guard case let .unique(uniqueGift) = gift.gift, uniqueGift.hostPeerId == nil, gift.reference != nil else {
                    return false
                }
                if let canTransferDate = gift.canTransferDate, currentTime < canTransferDate {
                    return false
                }
                return true
            }
        }

        // MARK: - Actions

        private func presentResult(text: String, failures: Int) {
            guard let component = self.component, let controller = self.controller else {
                return
            }
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            var text = text
            if failures > 0 {
                text += " " + patchgramLocalizedFormat("Failed: %d.", failures)
            }
            controller.present(UndoOverlayController(presentationData: presentationData, content: .actionSucceeded(title: nil, text: text, cancel: nil, destructive: false), elevatedLayout: true, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
        }

        private func clearSelection() {
            self.giftsListView?.replaceSelection(with: [])
        }

        private func setSavedToProfile(_ added: Bool) {
            guard let component = self.component, let controller = self.controller else {
                return
            }
            let targets = self.selectedGifts.filter { $0.savedToProfile != added && $0.reference != nil }
            guard !targets.isEmpty else {
                return
            }
            patchgramConfirmProtectedGiftAction(context: component.context, controller: controller, action: .profile, completion: { [weak self] in
                guard let self, let component = self.component else {
                    return
                }
                for gift in targets {
                    guard let reference = gift.reference else {
                        continue
                    }
                    component.profileGifts.updateStarGiftAddedToProfile(reference: reference, added: added)
                }
                self.clearSelection()
                self.presentResult(text: added ? patchgramLocalizedFormat("Gifts shown on your page: %d.", targets.count) : patchgramLocalizedFormat("Gifts hidden from your page: %d.", targets.count), failures: 0)
            })
        }

        private func deleteSelected() {
            guard let component = self.component, let controller = self.controller else { return }
            let targets = self.deletableGifts(self.selectedGifts)
            guard !targets.isEmpty else { return }
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            controller.present(textAlertController(
                context: component.context,
                title: presentationData.strings.Gift_Delete_Title,
                text: patchgramLocalizedFormat("Delete %d selected gifts permanently?", targets.count),
                actions: [
                    TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                    TextAlertAction(type: .destructiveAction, title: presentationData.strings.Common_Delete, action: { [weak self] in
                        guard let self, let component = self.component else { return }
                        // Revalidate the captured selection after the confirmation, including permissions.
                        let references = Set(targets.compactMap { $0.reference })
                        let current = component.profileGifts.currentState?.gifts ?? []
                        let gifts = self.deletableGifts(current.filter { gift in
                            gift.reference.map { references.contains($0) } ?? false
                        })
                        guard !gifts.isEmpty else { return }
                        for gift in gifts {
                            if let reference = gift.reference { component.profileGifts.deleteStarGift(reference: reference) }
                        }
                        self.clearSelection()
                        self.presentResult(text: patchgramLocalizedFormat("Gifts deleted: %d.", gifts.count), failures: 0)
                    })
                ], parseMarkdown: false
            ), in: .window(.root))
        }

        private func sellSelected() {
            guard let component = self.component, let controller = self.controller else {
                return
            }
            let selected = self.selectedGifts
            let resellable = self.resellableGifts(selected)
            let convertible = self.convertibleGifts(selected)

            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }

            if !resellable.isEmpty && !convertible.isEmpty {
                // Two different meanings of "sell" are on screen at once, so the user picks.
                let alertController = textAlertController(
                    context: component.context,
                    title: patchgramLocalized("Sell Gifts"),
                    text: patchgramLocalized("The selection holds both unique gifts, which go on the resale market, and regular gifts, which turn back into Stars."),
                    actions: [
                        TextAlertAction(type: .defaultAction, title: patchgramLocalizedFormat("List %d for Resale", resellable.count), action: { [weak self] in
                            self?.listForResale(resellable)
                        }),
                        TextAlertAction(type: .defaultAction, title: patchgramLocalizedFormat("Convert %d to Stars", convertible.count), action: { [weak self] in
                            self?.convertToStars(convertible)
                        }),
                        TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {})
                    ],
                    actionLayout: .vertical
                )
                controller.present(alertController, in: .window(.root))
            } else if !resellable.isEmpty {
                self.listForResale(resellable)
            } else if !convertible.isEmpty {
                self.convertToStars(convertible)
            }
        }

        private func listForResale(_ gifts: [ProfileGiftsContext.State.StarGift]) {
            guard let component = self.component, let controller = self.controller else {
                return
            }
            guard let firstItem = gifts.first, case let .unique(firstGift) = firstItem.gift else {
                return
            }
            patchgramConfirmProtectedGiftAction(context: component.context, controller: controller, action: .sale, completion: { [weak self] in
                guard let self, let component = self.component, let controller = self.controller else {
                    return
                }
                // The price screen is written around a single gift — it shows that gift's floor and
                // its currency choice. One price is asked for once and applied to the whole
                // selection, so the first gift stands in for the rest.
                //
                // The screen does not close itself: its caller owns the dismissal, which is why
                // GiftViewScreen keeps the same handle.
                var dismissResellScreen: (() -> Void)?
                let resellController = component.context.sharedContext.makeStarGiftResellScreen(context: component.context, gift: firstGift, update: false, completion: { [weak self] price in
                    dismissResellScreen?()
                    
                    guard let self, let component = self.component else {
                        return
                    }
                    self.window?.endEditing(true)
                    
                    let signals = gifts.compactMap { gift -> Signal<Never, UpdateStarGiftPriceError>? in
                        guard let reference = gift.reference else {
                            return nil
                        }
                        return component.profileGifts.updateStarGiftResellPrice(reference: reference, price: price)
                    }
                    giftManagerRunSequentially(signals, index: 0, failures: 0, completion: { [weak self] failures in
                        guard let self else {
                            return
                        }
                        self.clearSelection()
                        self.presentResult(text: patchgramLocalizedFormat("Gifts listed for sale: %d.", signals.count - failures), failures: failures)
                    })
                })
                dismissResellScreen = { [weak resellController] in
                    resellController?.dismiss(animated: true)
                }
                controller.push(resellController)
            })
        }

        private func convertToStars(_ gifts: [ProfileGiftsContext.State.StarGift]) {
            guard let component = self.component, let controller = self.controller else {
                return
            }
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            let totalStars = gifts.reduce(Int64(0)) { $0 + ($1.convertStars ?? 0) }

            let alertController = textAlertController(
                context: component.context,
                title: patchgramLocalized("Sell Gifts"),
                text: patchgramLocalizedFormat("Sell %1$d gifts for %2$d Stars? They will be gone from your page for good.", gifts.count, Int(totalStars)),
                actions: [
                    TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                    TextAlertAction(type: .defaultAction, title: presentationData.strings.Gift_Convert_Convert, action: { [weak self] in
                        guard let self, let component = self.component, let controller = self.controller else {
                            return
                        }
                        patchgramConfirmProtectedGiftAction(context: component.context, controller: controller, action: .conversion, completion: { [weak self] in
                            guard let self, let component = self.component else {
                                return
                            }
                            for gift in gifts {
                                guard let reference = gift.reference else {
                                    continue
                                }
                                component.profileGifts.convertStarGift(reference: reference)
                            }
                            self.clearSelection()
                            Queue.mainQueue().after(1.5, {
                                component.context.starsContext?.load(force: true)
                            })
                            self.presentResult(text: patchgramLocalizedFormat("Gifts sold for Stars: %d.", gifts.count), failures: 0)
                        })
                    })
                ],
                parseMarkdown: false
            )
            controller.present(alertController, in: .window(.root))
        }

        private func transferSelected() {
            guard let component = self.component, let controller = self.controller else {
                return
            }
            let targets = self.transferableGifts(self.selectedGifts)
            guard !targets.isEmpty else {
                return
            }
            let context = component.context
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }

            let selectionController = context.sharedContext.makeContactSelectionController(ContactSelectionControllerParams(
                context: context,
                mode: .starsGifting(birthdays: nil, hasActions: false, showSelf: false, selfSubtitle: nil),
                title: { strings in
                    return strings.Gift_Transfer_Title
                },
                allowChannelsInSearch: true
            ))
            selectionController.navigationPresentation = .modal
            controller.push(selectionController)

            // The picker publishes nil while nothing is chosen yet, so the first *selection* is
            // what to wait for — taking the first value outright would consume that nil instead.
            let _ = (selectionController.result
            |> filter { $0 != nil }
            |> take(1)
            |> deliverOnMainQueue).startStandalone(next: { [weak self] result in
                guard let self else {
                    return
                }
                guard let (peers, _, _, _, _, _) = result, let contactPeer = peers.first, case let .peer(peer, _, _) = contactPeer else {
                    return
                }
                self.confirmTransfer(targets, to: peer, presentationData: presentationData)
            })
        }

        private func confirmTransfer(_ gifts: [ProfileGiftsContext.State.StarGift], to peer: EnginePeer, presentationData: PresentationData) {
            guard let component = self.component, let controller = self.controller else {
                return
            }
            let totalStars = gifts.reduce(Int64(0)) { $0 + ($1.transferStars ?? 0) }
            let peerName = peer.compactDisplayTitle

            let text: String
            if totalStars > 0 {
                text = patchgramLocalizedFormat("Transfer %1$d gifts to %2$@ for %3$d Stars?", gifts.count, peerName, Int(totalStars))
            } else {
                text = patchgramLocalizedFormat("Transfer %1$d gifts to %2$@?", gifts.count, peerName)
            }

            let alertController = textAlertController(
                context: component.context,
                title: patchgramLocalized("Transfer Gifts"),
                text: text,
                actions: [
                    TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                    TextAlertAction(type: .defaultAction, title: presentationData.strings.Gift_Transfer_Confirmation_TransferFree, action: { [weak self] in
                        guard let self, let component = self.component, let controller = self.controller else {
                            return
                        }
                        patchgramConfirmProtectedGiftAction(context: component.context, controller: controller, action: .transfer, completion: { [weak self] in
                            guard let self, let component = self.component else {
                                return
                            }
                            let signals = gifts.compactMap { gift -> Signal<Never, TransferStarGiftError>? in
                                guard let reference = gift.reference else {
                                    return nil
                                }
                                let transferStars = gift.transferStars ?? 0
                                return component.profileGifts.transferStarGift(prepaid: transferStars == 0, reference: reference, peerId: peer.id)
                            }
                            self.clearSelection()
                            giftManagerRunSequentially(signals, index: 0, failures: 0, completion: { [weak self] failures in
                                if totalStars > 0 {
                                    component.context.starsContext?.load(force: true)
                                }
                                if failures > 0 {
                                    // A transfer takes the gift out of the list before the request
                                    // answers, so anything that failed has to be put back.
                                    component.profileGifts.reload()
                                }
                                self?.presentResult(text: patchgramLocalizedFormat("Gifts transferred: %d.", signals.count - failures), failures: failures)
                            })
                        })
                    })
                ],
                parseMarkdown: false
            )
            controller.present(alertController, in: .window(.root))
        }

        // MARK: - Layout

        func update(component: PatchgramGiftManagerScreenComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            let giftsListView: GiftsListView
            if let current = self.giftsListView {
                giftsListView = current
            } else {
                giftsListView = GiftsListView(context: component.context, peerId: component.peerId, profileGifts: component.profileGifts, giftsCollections: nil, canSelect: true, allowsSearchWhileSelecting: true, remainingSelectionCount: Int32.max)
                giftsListView.onContentUpdated = { [weak self] in
                    guard let self else {
                        return
                    }
                    self.state?.updated(transition: .immediate)
                    (self.controller as? PatchgramGiftManagerScreen)?.updateSelectionState()
                }
                giftsListView.selectionUpdated = { [weak self] in
                    guard let self else {
                        return
                    }
                    self.state?.updated(transition: .spring(duration: 0.4))
                    (self.controller as? PatchgramGiftManagerScreen)?.updateSelectionState()
                }
                self.scrollView.addSubview(giftsListView)
                self.giftsListView = giftsListView
            }

            let environment = environment[EnvironmentType.self].value
            self.environment = environment

            self.component = component
            self.state = state
            if self.permissionPeerId != component.peerId {
                self.permissionPeerId = component.peerId
                self.canDeleteOwnedGifts = component.peerId == component.context.account.peerId
                self.permissionDisposable.set(nil)
                if !self.canDeleteOwnedGifts {
                    self.permissionDisposable.set((component.context.engine.data.subscribe(
                        TelegramEngine.EngineData.Item.Peer.Peer(id: component.peerId)
                    ) |> deliverOnMainQueue).start(next: { [weak self] peer in
                        guard let self, self.permissionPeerId == component.peerId else { return }
                        let allowed: Bool
                        if case let .channel(channel)? = peer { allowed = channel.flags.contains(.isCreator) }
                        else { allowed = false }
                        if self.canDeleteOwnedGifts != allowed {
                            self.canDeleteOwnedGifts = allowed
                            self.state?.updated(transition: .immediate)
                        }
                    }))
                }
            }

            giftsListView.parentController = environment.controller()

            let selected = giftsListView.selectedItems
            let hasSelection = !selected.isEmpty
            let canShow = selected.contains(where: { !$0.savedToProfile && $0.reference != nil })
            let canHide = selected.contains(where: { $0.savedToProfile && $0.reference != nil })
            let canSell = !self.resellableGifts(selected).isEmpty || !self.convertibleGifts(selected).isEmpty
            let canTransfer = !self.transferableGifts(selected).isEmpty
            let showsDelete = !canSell && !self.deletableGifts(selected).isEmpty

            let sideInset: CGFloat = environment.safeInsets.left
            let panelSize = self.actionsPanel.update(
                transition: transition,
                component: AnyComponent(PatchgramGiftManagerActionsPanelComponent(
                    theme: environment.theme,
                    insets: UIEdgeInsets(top: 0.0, left: sideInset, bottom: environment.safeInsets.bottom, right: sideInset),
                    items: [
                        PatchgramGiftManagerActionsPanelComponent.Item(
                            id: "show",
                            icon: "Peer Info/ShowIcon",
                            title: patchgramLocalized("Show"),
                            isEnabled: hasSelection && canShow,
                            action: { [weak self] in
                                self?.setSavedToProfile(true)
                            }
                        ),
                        PatchgramGiftManagerActionsPanelComponent.Item(
                            id: "hide",
                            icon: "Peer Info/HideIcon",
                            title: patchgramLocalized("Hide"),
                            isEnabled: hasSelection && canHide,
                            action: { [weak self] in
                                self?.setSavedToProfile(false)
                            }
                        ),
                        PatchgramGiftManagerActionsPanelComponent.Item(
                            id: "sell",
                            icon: showsDelete ? "PatchgramTrash" : "Premium/Collectible/Sell",
                            title: showsDelete ? environment.strings.Common_Delete : patchgramLocalized("Sell"),
                            isEnabled: hasSelection && (canSell || showsDelete),
                            action: { [weak self] in
                                if showsDelete { self?.deleteSelected() }
                                else { self?.sellSelected() }
                            }
                        ),
                        PatchgramGiftManagerActionsPanelComponent.Item(
                            id: "transfer",
                            icon: "Peer Info/TransferIcon",
                            title: patchgramLocalized("Transfer"),
                            isEnabled: hasSelection && canTransfer,
                            action: { [weak self] in
                                self?.transferSelected()
                            }
                        )
                    ]
                )),
                environment: {},
                containerSize: availableSize
            )
            self.bottomPanelHeight = panelSize.height

            if let panelView = self.actionsPanel.view {
                if panelView.superview == nil {
                    self.addSubview(panelView)
                }
                transition.setFrame(view: panelView, frame: CGRect(origin: CGPoint(x: 0.0, y: availableSize.height - panelSize.height), size: panelSize))
            }

            let visibleBounds = self.scrollView.bounds.insetBy(dx: 0.0, dy: -10.0)
            let presentationData = component.context.sharedContext.currentPresentationData.with({ $0 })
            let _ = giftsListView.update(size: availableSize, sideInset: 0.0, bottomInset: max(environment.safeInsets.bottom, panelSize.height), deviceMetrics: environment.deviceMetrics, visibleHeight: availableSize.height, isScrollingLockedAtTop: false, expandProgress: 0.0, presentationData: presentationData, synchronous: false, visibleBounds: visibleBounds, transition: transition.containedViewLayoutTransition)

            transition.setFrame(view: self.backgroundView, frame: CGRect(origin: .zero, size: availableSize))
            self.backgroundView.backgroundColor = environment.theme.list.blocksBackgroundColor

            transition.setFrame(view: self.scrollView, frame: CGRect(origin: .zero, size: availableSize))

            self.updateScrolling(transition: transition)

            return availableSize
        }
    }

    func makeView() -> View {
        return View()
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

public final class PatchgramGiftManagerScreen: ViewControllerComponentContainer {
    private let context: AccountContext
    private let profileGifts: ProfileGiftsContext

    // The manager sorts and filters the very context the profile tab is showing — that is what
    // keeps the two in step while it is open, and what lets an action taken here land there
    // immediately. The narrowing, though, belongs to this screen: the tab is put back the way its
    // owner left it once the manager is gone.
    private let initialFilter: ProfileGiftsContext.Filters
    private let initialSorting: ProfileGiftsContext.Sorting

    private let filterButton: GiftsFilterHeaderButton
    private let filterItem: UIBarButtonItem
    private var selectAllItem: UIBarButtonItem?

    public init(context: AccountContext, peerId: EnginePeer.Id, profileGifts: ProfileGiftsContext) {
        self.context = context
        self.profileGifts = profileGifts
        self.initialFilter = profileGifts.currentState?.filter ?? .All
        self.initialSorting = profileGifts.currentState?.sorting ?? .date

        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let filterButton = GiftsFilterHeaderButton(presentationData: presentationData)
        self.filterButton = filterButton
        self.filterItem = UIBarButtonItem(customDisplayNode: filterButton)

        super.init(context: context, component: PatchgramGiftManagerScreenComponent(
            context: context,
            peerId: peerId,
            profileGifts: profileGifts
        ), navigationBarAppearance: .default, theme: .default, updatedPresentationData: nil)

        self.title = patchgramLocalized("Gift Manager")
        self.navigationPresentation = .modal

        // Selecting from the whole page only works if the whole page is there: the grid pages in
        // as it is scrolled, and "select all" would otherwise mean "all that happen to be loaded".
        profileGifts.loadAll()

        self.scrollToTop = { [weak self] in
            guard let self, let componentView = self.node.hostView.componentView as? PatchgramGiftManagerScreenComponent.View else {
                return
            }
            componentView.scrollToTop()
        }

        self.navigationItem.leftBarButtonItem = UIBarButtonItem(title: "___close", style: .plain, target: self, action: #selector(self.cancelPressed))

        self.filterButton.contextAction = { [weak self] sourceNode, gesture in
            self?.presentFilterContextMenu(sourceView: sourceNode.view, gesture: gesture)
        }
        self.filterButton.addTarget(self, action: #selector(self.filterPressed), forControlEvents: .touchUpInside)

        // Seeded rather than read off the grid: nothing is selected yet, and the component view
        // does not exist until the screen is displayed.
        let selectAllItem = UIBarButtonItem(title: patchgramLocalized("Select All"), style: .plain, target: self, action: #selector(self.selectAllPressed))
        selectAllItem.isEnabled = false
        self.selectAllItem = selectAllItem
        self.navigationItem.rightBarButtonItems = [self.filterItem, selectAllItem]
    }

    deinit {
        self.profileGifts.updateFilter(self.initialFilter)
        self.profileGifts.updateSorting(self.initialSorting)
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var componentView: PatchgramGiftManagerScreenComponent.View? {
        return self.node.hostView.componentView as? PatchgramGiftManagerScreenComponent.View
    }

    fileprivate func updateSelectionState() {
        let selectedCount = self.componentView?.selectedItemCount ?? 0
        let hasDisplayedItems = self.componentView?.hasDisplayedItems ?? false
        let allSelected = self.componentView?.displayedItemsAreSelected ?? false

        let title = selectedCount > 0 ? patchgramLocalizedFormat("Selected: %d", selectedCount) : patchgramLocalized("Gift Manager")
        if self.title != title {
            self.title = title
        }

        let buttonTitle = allSelected ? patchgramLocalized("Deselect All") : patchgramLocalized("Select All")
        if self.selectAllItem?.title != buttonTitle {
            let selectAllItem = UIBarButtonItem(title: buttonTitle, style: .plain, target: self, action: #selector(self.selectAllPressed))
            self.selectAllItem = selectAllItem
            // Rightmost first: the filter button sits where the profile tab keeps it, with the
            // selection action inboard of it.
            self.navigationItem.rightBarButtonItems = [self.filterItem, selectAllItem]
        }
        self.selectAllItem?.isEnabled = hasDisplayedItems
    }

    @objc private func cancelPressed() {
        self.dismiss()
    }

    @objc private func selectAllPressed() {
        self.componentView?.toggleSelectAll()
    }

    @objc private func filterPressed() {
        self.filterButton.contextAction?(self.filterButton.containerNode, nil)
    }

    private func presentFilterContextMenu(sourceView: UIView, gesture: ContextGesture?) {
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        let items = giftsFilterContextMenuItems(strings: presentationData.strings, giftsContext: self.profileGifts)

        let contextController = makeContextController(presentationData: presentationData, source: .reference(GiftsFilterHeaderContextReferenceContentSource(controller: self, sourceView: sourceView)), items: items, gesture: gesture)
        self.presentInGlobalOverlay(contextController)
    }
}
