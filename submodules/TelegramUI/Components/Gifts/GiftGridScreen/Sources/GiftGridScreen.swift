import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import PresentationDataUtils
import AccountContext
import ContextUI
import BotPaymentsUI
import GiftViewScreen
import GiftSetupScreen
import PatchgramDesignCore

private final class PatchgramGiftGridReferenceSource: ContextReferenceContentSource {
    private let sourceView: UIView

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: UIScreen.main.bounds, insets: UIEdgeInsets(top: -4.0, left: 0.0, bottom: -4.0, right: 0.0))
    }
}

// Patchgram "Grid sending": pick a set of gifts first, send them in one go.
//
// The grid is a board of squares rather than a list because that is the thing being composed — how
// many of what, side by side, before anything is bought. Nothing here talks to the network until the
// send button is pressed: filling a square only records a choice.
public final class PatchgramGiftGridScreen: ViewController {
    private final class Node: ViewControllerTracingNode, UIScrollViewDelegate {
        private weak var controller: PatchgramGiftGridScreen?
        private let context: AccountContext
        private var presentationData: PresentationData

        private let scrollNode: ASScrollNode
        private let sendButton: HighlightTrackingButton
        private let sendBackgroundNode: ASDisplayNode
        private let sendTitleNode: ImmediateTextNode
        /// 12.0 stands a primary button on a panel with a hairline along its top edge; only the glass
        /// design lets it float free.
        private let panelBackgroundNode: NavigationBackgroundNode
        private let panelSeparatorNode: ASDisplayNode

        private var emptyTileViews: [Int: PatchgramGiftEmptyTileView] = [:]
        private var filledTileViews: [Int: PatchgramGiftFilledTileView] = [:]
        private var validLayout: (ContainerViewLayout, CGFloat)?

        // The board has no end: it is filled out to beyond the bottom of the screen and grows again
        // whenever the scroll approaches it, so there is always another empty row below rather than a
        // fixed number of squares to run out of.
        private var slots: [PatchgramGiftGridSlot?] = []

        var isSending = false
        private var isUpdatingLayout = false

        // Dragging a gift to another square. Held here rather than on the tile: the tile a drag ends
        // on is a different one from the tile it started on, and the board is what knows both.
        private var draggingIndex: Int?
        private var draggingStartPoint: CGPoint?
        private var draggingHasMoved = false
        // Reordering mode: the squares wiggle, a gift can be picked up without holding it first, and
        // the bar offers Done instead of Reset.
        fileprivate var isReordering = false {
            didSet {
                self.dragRecognizer?.minimumPressDuration = self.isReordering ? 0.0 : 0.25
            }
        }
        private var dragRecognizer: UILongPressGestureRecognizer?
        private var cachedStarImage: (UIImage?, PresentationTheme)?

        init(controller: PatchgramGiftGridScreen, context: AccountContext, presentationData: PresentationData) {
            self.controller = controller
            self.context = context
            self.presentationData = presentationData

            self.scrollNode = ASScrollNode()
            self.sendButton = HighlightTrackingButton()
            self.sendBackgroundNode = ASDisplayNode()
            self.sendBackgroundNode.isUserInteractionEnabled = false

            self.sendTitleNode = ImmediateTextNode()
            self.sendTitleNode.isUserInteractionEnabled = false

            self.panelBackgroundNode = NavigationBackgroundNode(color: presentationData.theme.rootController.tabBar.backgroundColor)
            self.panelSeparatorNode = ASDisplayNode()
            self.panelSeparatorNode.isLayerBacked = true
            self.panelSeparatorNode.backgroundColor = presentationData.theme.rootController.tabBar.separatorColor

            super.init()

            self.backgroundColor = presentationData.theme.list.blocksBackgroundColor
            self.addSubnode(self.scrollNode)
            if PatchgramDesign.isLegacyDesignEnabled {
                self.addSubnode(self.panelBackgroundNode)
                self.addSubnode(self.panelSeparatorNode)
            }
            self.addSubnode(self.sendBackgroundNode)
            self.view.addSubview(self.sendButton)
            self.addSubnode(self.sendTitleNode)

            self.scrollNode.view.delegate = self

            let dragRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(self.dragGesture(_:)))
            dragRecognizer.minimumPressDuration = 0.25
            self.dragRecognizer = dragRecognizer
            dragRecognizer.allowableMovement = .greatestFiniteMagnitude
            self.scrollNode.view.addGestureRecognizer(dragRecognizer)
            self.sendButton.addTarget(self, action: #selector(self.sendPressed), for: .touchUpInside)
            self.sendButton.highligthedChanged = { [weak self] highlighted in
                guard let self else {
                    return
                }
                guard self.hasAnyGift else {
                    return
                }
                self.sendBackgroundNode.alpha = highlighted ? 0.7 : 1.0
            }
        }

        var hasAnyGift: Bool {
            return self.slots.contains(where: { $0 != nil })
        }

        func resetGrid() {
            for index in 0 ..< self.slots.count {
                self.slots[index] = nil
            }
            for (_, view) in self.filledTileViews {
                view.removeFromSuperview()
            }
            self.filledTileViews.removeAll()
            if let (layout, navigationBarHeight) = self.validLayout {
                self.containerLayoutUpdated(layout: layout, navigationBarHeight: navigationBarHeight, transition: .immediate)
            }
        }

        private var filledSlots: [PatchgramGiftGridSlot] {
            return self.slots.compactMap { $0 }
        }

        /// The order the gifts go out in: the board read backwards, last square first.
        ///
        /// The recipient sees them in the reverse of the order they were sent — the newest first —
        /// so sending the board backwards is what makes it arrive the right way round. Turning only
        /// the rows around and keeping each row left to right is the version that arrives mirrored:
        /// every square has to move, not just every row.
        ///
        /// This only became visible once two gifts stopped sharing a timestamp; before that the
        /// order was scrambled by the tie and neither arrangement could be judged.
        private var sendPlan: [PatchgramGiftGridSlot] {
            return self.filledSlots.reversed()
        }

        private var totalPrice: Int64 {
            return self.filledSlots.reduce(Int64(0)) { $0 + $1.price }
        }

        /// Keeps at least `rows` rows on the board, and never takes any away — a square that was
        /// filled and then emptied stays where it was.
        private func ensureRowCount(_ rows: Int) {
            let required = max(0, rows) * PatchgramGiftBoard.columnCount
            if self.slots.count < required {
                self.slots.append(contentsOf: Array<PatchgramGiftGridSlot?>(repeating: nil, count: required - self.slots.count))
            }
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            // Laying out sets the content size, and setting it can call back in here. Growing the
            // board from inside its own layout pass is how that becomes a loop with no end.
            guard !self.isUpdatingLayout, let (layout, navigationBarHeight) = self.validLayout else {
                return
            }
            // Two screens of runway below whatever is on screen, so the bottom is never reached.
            let tileHeight = PatchgramGiftBoard.tileSize(width: layout.size.width).height + PatchgramGiftBoard.spacing
            let visibleBottom = scrollView.contentOffset.y + scrollView.bounds.height
            let neededRows = Int(ceil((visibleBottom + scrollView.bounds.height) / tileHeight))
            if neededRows * PatchgramGiftBoard.columnCount > self.slots.count {
                self.ensureRowCount(neededRows)
                self.containerLayoutUpdated(layout: layout, navigationBarHeight: navigationBarHeight, transition: .immediate)
            }
        }

        private func setSlot(_ slot: PatchgramGiftGridSlot?, at index: Int) {
            guard index < self.slots.count else {
                return
            }
            self.slots[index] = slot
            if let (layout, navigationBarHeight) = self.validLayout {
                self.containerLayoutUpdated(layout: layout, navigationBarHeight: navigationBarHeight, transition: .immediate)
            }
        }

        private func chooseGift(at index: Int, replacing: Bool) {
            guard let controller = self.controller, index < self.slots.count else {
                return
            }
            let context = self.context
            let peerId = controller.peerId
            let _ = (patchgramGiftGridAvailableGifts(context: context)
            |> filter { !$0.isEmpty }
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak self, weak controller] gifts in
                guard let self, let controller else {
                    return
                }
                var usedCounts: [Int64: Int] = [:]
                for (slotIndex, slot) in self.slots.enumerated() {
                    guard let slot else {
                        continue
                    }
                    // The square being replaced does not count against itself.
                    if replacing && slotIndex == index {
                        continue
                    }
                    usedCounts[slot.gift.id] = (usedCounts[slot.gift.id] ?? 0) + 1
                }
                let picker = PatchgramGiftPickerController(context: context, gifts: gifts, usedCounts: usedCounts, completion: { [weak self, weak controller] gift in
                    guard let self, let controller else {
                        return
                    }
                    let existing = (replacing && index < self.slots.count) ? self.slots[index] : nil
                    // Back to the board, not one screen back: the gift list is in between.
                    let returnToGrid: () -> Void = { [weak controller] in
                        guard let controller, let navigationController = controller.navigationController as? NavigationController else {
                            return
                        }
                        var controllers = navigationController.viewControllers
                        if let index = controllers.firstIndex(where: { $0 === controller }) {
                            controllers = Array(controllers[0 ... index])
                            navigationController.setViewControllers(controllers, animated: true)
                        }
                    }
                    let slotController = GiftSetupScreen(
                        context: context,
                        peerId: peerId,
                        subject: .starGift(gift, nil),
                        patchgramSlotSelection: PatchgramGiftSlotSelection(
                            isExisting: false,
                            initialText: existing?.text ?? "",
                            initialEntities: existing?.entities ?? [],
                            initialHideName: existing?.hideName ?? false,
                            select: { [weak self] text, entities, hideName in
                                self?.setSlot(PatchgramGiftGridSlot(gift: gift, text: text, entities: entities, hideName: hideName), at: index)
                                returnToGrid()
                            },
                            delete: { [weak self] in
                                self?.setSlot(nil, at: index)
                                returnToGrid()
                            }
                        )
                    )
                    (controller.navigationController as? NavigationController)?.pushViewController(slotController)
                })
                (controller.navigationController as? NavigationController)?.pushViewController(picker)
            })
        }

        private func editSlot(at index: Int) {
            guard let controller = self.controller, index < self.slots.count, let slot = self.slots[index] else {
                return
            }
            // Closes the settings window, not the board behind it.
            var dismissSlotController: (() -> Void)?
            let slotController = GiftSetupScreen(
                context: self.context,
                peerId: controller.peerId,
                subject: .starGift(slot.gift, nil),
                patchgramSlotSelection: PatchgramGiftSlotSelection(
                    isExisting: true,
                    initialText: slot.text,
                    initialEntities: slot.entities,
                    initialHideName: slot.hideName,
                    select: { [weak self] text, entities, hideName in
                        self?.setSlot(PatchgramGiftGridSlot(gift: slot.gift, text: text, entities: entities, hideName: hideName), at: index)
                        dismissSlotController?()
                    },
                    delete: { [weak self] in
                        self?.setSlot(nil, at: index)
                        dismissSlotController?()
                    }
                )
            )
            dismissSlotController = { [weak slotController] in
                slotController?.dismiss()
            }
            (controller.navigationController as? NavigationController)?.pushViewController(slotController)
        }

        private func presentSlotContextMenu(at index: Int, sourceView: UIView, gesture: ContextGesture) {
            guard let controller = self.controller, index < self.slots.count, self.slots[index] != nil else {
                gesture.cancel()
                return
            }
            let presentationData = self.presentationData
            var items: [ContextMenuItem] = []
            items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Reorder"), icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ReorderItems"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.dismissWithoutContent)
                self?.setReordering(true)
            })))
            items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Replace"), icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Replace"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.dismissWithoutContent)
                self?.chooseGift(at: index, replacing: true)
            })))
            items.append(.action(ContextMenuActionItem(text: patchgramLocalized("Delete"), textColor: .destructive, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Delete"), color: theme.contextMenu.destructiveColor)
            }, action: { [weak self] _, f in
                f(.dismissWithoutContent)
                self?.setSlot(nil, at: index)
            })))

            let contextController = makeContextController(
                presentationData: presentationData,
                source: .reference(PatchgramGiftGridReferenceSource(sourceView: sourceView)),
                items: .single(ContextController.Items(content: .list(items))),
                gesture: gesture
            )
            controller.presentInGlobalOverlay(contextController)
        }

        @objc private func sendPressed() {
            guard let controller = self.controller, !self.isSending else {
                return
            }
            let slots = self.sendPlan
            guard !slots.isEmpty else {
                return
            }
            let presentationData = self.presentationData
            let total = self.totalPrice
            let alertController = textAlertController(
                context: self.context,
                title: patchgramLocalized("Send Grid"),
                text: patchgramLocalizedFormat("Send %d gifts for %d stars?", slots.count, Int(total)),
                actions: [
                    TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                    TextAlertAction(type: .defaultAction, title: patchgramLocalized("Send"), action: { [weak self] in
                        guard let self, let controller = self.controller else {
                            return
                        }
                        patchgramConfirmProtectedGiftAction(context: self.context, controller: controller, action: .gridSend, completion: { [weak self] in
                            self?.performSend(slots: slots)
                        })
                    })
                ]
            )
            controller.present(alertController, in: .window(.root))
        }

        private func performSend(slots: [PatchgramGiftGridSlot]) {
            guard let controller = self.controller, !slots.isEmpty else {
                return
            }
            self.isSending = true
            if let (layout, navigationBarHeight) = self.validLayout {
                self.containerLayoutUpdated(layout: layout, navigationBarHeight: navigationBarHeight, transition: .immediate)
            }

            let context = self.context
            let peerId = controller.peerId
            // The plan is already in the order the gifts should leave in. Each gift needs its own
            // single-use payment form, so the sends are chained; a beat between them keeps two gifts
            // from landing on the same second, which is what left a row's order up to chance.
            let plan = slots
            let sendOne: (PatchgramGiftGridSlot) -> Signal<SendBotPaymentResult, SendBotPaymentFormError> = { slot in
                let source: BotPaymentInvoiceSource = .starGift(hideName: slot.hideName, includeUpgrade: false, peerId: peerId, giftId: slot.gift.id, text: slot.text, entities: slot.entities)
                return BotCheckoutController.InputData.fetch(context: context, source: source)
                |> `catch` { _ -> Signal<BotCheckoutController.InputData, SendBotPaymentFormError> in
                    return .fail(.generic)
                }
                |> mapToSignal { inputData -> Signal<SendBotPaymentResult, SendBotPaymentFormError> in
                    return context.engine.payments.sendStarsPaymentForm(formId: inputData.form.id, source: source)
                }
            }
            // Wait only as far as the next whole second, rather than a fixed pause.
            //
            // Message timestamps are whole seconds, and two gifts that share one are left in an order
            // nothing here decides — which is what transposed neighbouring gifts in a row. Landing
            // each send in a second of its own is the thing that actually matters, and waiting for
            // the boundary costs less on average than a flat pause long enough to be safe.
            // Every send starts just after a whole second, its own.
            //
            // Message timestamps are whole seconds, and two gifts sharing one are left in an order
            // nothing here decides — that is what transposed neighbouring gifts. The margin covers
            // the gap between this clock and the server's and the time in flight: the stamp is put
            // on where the request arrives, not where it leaves.
            let afterBoundary: (@escaping () -> Signal<SendBotPaymentResult, SendBotPaymentFormError>) -> Signal<SendBotPaymentResult, SendBotPaymentFormError> = { next in
                return Signal<Void, SendBotPaymentFormError>.single(Void())
                |> mapToSignal { _ -> Signal<Void, SendBotPaymentFormError> in
                    let now = CFAbsoluteTimeGetCurrent()
                    let untilNextSecond = 1.0 - (now - floor(now))
                    return Signal<Void, SendBotPaymentFormError>.single(Void())
                    |> delay(untilNextSecond + 0.2, queue: Queue.concurrentDefaultQueue())
                }
                |> mapToSignal { _ -> Signal<SendBotPaymentResult, SendBotPaymentFormError> in
                    return next()
                }
            }

            var signal = afterBoundary({ sendOne(plan[0]) })
            for slot in plan.dropFirst() {
                signal = signal
                |> mapToSignal { _ -> Signal<SendBotPaymentResult, SendBotPaymentFormError> in
                    return afterBoundary({ sendOne(slot) })
                }
            }

            let presentationData = self.presentationData
            let _ = (signal
            |> deliverOnMainQueue).start(next: { [weak self] _ in
                guard let self, let controller = self.controller else {
                    return
                }
                self.isSending = false
                // The whole gift flow goes, not just the board: the store underneath it was opened to
                // send a gift, and the gifts have been sent.
                if let navigationController = controller.navigationController as? NavigationController {
                    let remaining = navigationController.viewControllers.filter { viewController in
                        if viewController === controller {
                            return false
                        }
                        if viewController is PatchgramGiftPickerController {
                            return false
                        }
                        if viewController is GiftOptionsScreenProtocol {
                            return false
                        }
                        return true
                    }
                    navigationController.setViewControllers(remaining, animated: true)
                } else {
                    controller.dismiss()
                }
            }, error: { [weak self] _ in
                guard let self, let controller = self.controller else {
                    return
                }
                self.isSending = false
                if let (layout, navigationBarHeight) = self.validLayout {
                    self.containerLayoutUpdated(layout: layout, navigationBarHeight: navigationBarHeight, transition: .immediate)
                }
                controller.present(textAlertController(context: self.context, title: nil, text: presentationData.strings.Login_UnknownError, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
            })
        }

        func containerLayoutUpdated(layout: ContainerViewLayout, navigationBarHeight: CGFloat, transition: ContainedViewLayoutTransition) {
            self.validLayout = (layout, navigationBarHeight)
            self.isUpdatingLayout = true
            defer {
                self.isUpdatingLayout = false
            }

            let tileHeight = PatchgramGiftBoard.tileSize(width: layout.size.width).height + PatchgramGiftBoard.spacing
            self.ensureRowCount(Int(ceil(layout.size.height * 2.0 / tileHeight)))

            // A drawn panel needs the same air above and below its button; 56 left only 3pt on top.
            let panelHeight: CGFloat = (PatchgramDesign.isLegacyDesignEnabled ? 68.0 : 56.0) + layout.intrinsicInsets.bottom
            transition.updateFrame(node: self.scrollNode, frame: CGRect(origin: .zero, size: layout.size))
            self.scrollNode.view.scrollIndicatorInsets = UIEdgeInsets(top: navigationBarHeight, left: 0.0, bottom: panelHeight, right: 0.0)

            let topInset = navigationBarHeight + 8.0
            let contentHeight = PatchgramGiftBoard.contentHeight(itemCount: self.slots.count, width: layout.size.width, topInset: topInset, bottomInset: panelHeight + 16.0)
            self.scrollNode.view.contentSize = CGSize(width: layout.size.width, height: contentHeight)

            for index in 0 ..< self.slots.count {
                let frame = PatchgramGiftBoard.tileFrame(index: index, width: layout.size.width, topInset: topInset)
                if let slot = self.slots[index] {
                    if let emptyView = self.emptyTileViews.removeValue(forKey: index) {
                        emptyView.removeFromSuperview()
                    }
                    let tileView: PatchgramGiftFilledTileView
                    if let current = self.filledTileViews[index] {
                        tileView = current
                    } else {
                        tileView = PatchgramGiftFilledTileView()
                        self.filledTileViews[index] = tileView
                        self.scrollNode.view.addSubview(tileView)
                    }
                    tileView.action = { [weak self] in
                        self?.editSlot(at: index)
                    }
                    if self.isReordering {
                        tileView.contextAction = nil
                    } else {
                        tileView.contextAction = { [weak self] sourceView, gesture in
                            self?.presentSlotContextMenu(at: index, sourceView: sourceView, gesture: gesture)
                        }
                    }
                    if tileView.frame.isEmpty || (self.draggingIndex == index && self.draggingHasMoved) {
                        tileView.frame = frame
                    } else {
                        transition.updateFrame(view: tileView, frame: frame)
                    }
                    tileView.update(context: self.context, theme: self.presentationData.theme, strings: self.presentationData.strings, gift: slot.gift, size: frame.size)
                } else {
                    if let filledView = self.filledTileViews.removeValue(forKey: index) {
                        filledView.removeFromSuperview()
                    }
                    let tileView: PatchgramGiftEmptyTileView
                    if let current = self.emptyTileViews[index] {
                        tileView = current
                    } else {
                        tileView = PatchgramGiftEmptyTileView()
                        tileView.addTarget(self, action: #selector(self.emptyTilePressed(_:)), for: .touchUpInside)
                        self.emptyTileViews[index] = tileView
                        self.scrollNode.view.addSubview(tileView)
                    }
                    tileView.tag = index
                    tileView.frame = frame
                    tileView.update(theme: self.presentationData.theme, size: frame.size)
                }
            }

            // The button sits over the board rather than after it: the board has no end, so a control
            // placed below the content would never be reachable. Under the glass design it floats on
            // its own, deliberately without a bar; 12.0 always drew one, so Old Design gets it back.
            let panelFrame = CGRect(origin: CGPoint(x: 0.0, y: layout.size.height - panelHeight), size: CGSize(width: layout.size.width, height: panelHeight))
            if PatchgramDesign.isLegacyDesignEnabled {
                self.panelBackgroundNode.updateColor(color: self.presentationData.theme.rootController.tabBar.backgroundColor, transition: .immediate)
                self.panelSeparatorNode.backgroundColor = self.presentationData.theme.rootController.tabBar.separatorColor
                transition.updateFrame(node: self.panelBackgroundNode, frame: panelFrame)
                self.panelBackgroundNode.update(size: panelFrame.size, transition: transition)
                transition.updateFrame(node: self.panelSeparatorNode, frame: CGRect(origin: panelFrame.origin, size: CGSize(width: panelFrame.width, height: UIScreenPixel)))
            }

            let count = self.filledSlots.count
            let title: String
            if self.isSending {
                title = patchgramLocalized("Sending…")
            } else if count == 0 {
                title = patchgramLocalized("Add a gift to the grid")
            } else if count == 1 {
                title = patchgramLocalizedFormat("Send 1 gift · # %d", Int(self.totalPrice))
            } else {
                title = patchgramLocalizedFormat("Send %d gifts · # %d", count, Int(self.totalPrice))
            }
            let isEnabled = count > 0 && !self.isSending
            // A filled control in the theme's own accent, the way the app's other primary buttons
            // look, rather than a line of tappable text.
            let accentColor = self.presentationData.theme.list.itemCheckColors.fillColor
            let titleColor = isEnabled ? self.presentationData.theme.list.itemCheckColors.foregroundColor : self.presentationData.theme.list.itemDisabledTextColor
            let attributedTitle = NSMutableAttributedString(string: title, font: Font.semibold(17.0), textColor: titleColor)
            if self.cachedStarImage == nil || self.cachedStarImage?.1 !== self.presentationData.theme {
                self.cachedStarImage = (generateTintedImage(image: UIImage(bundleImageName: "Item List/PremiumIcon"), color: titleColor), self.presentationData.theme)
            }
            if let range = attributedTitle.string.range(of: "#"), let starImage = self.cachedStarImage?.0 {
                attributedTitle.addAttribute(.attachment, value: starImage, range: NSRange(range, in: attributedTitle.string))
                attributedTitle.addAttribute(.foregroundColor, value: titleColor, range: NSRange(range, in: attributedTitle.string))
                attributedTitle.addAttribute(.baselineOffset, value: 1.5, range: NSRange(range, in: attributedTitle.string))
                attributedTitle.addAttribute(.kern, value: 2.0, range: NSRange(range, in: attributedTitle.string))
            }
            self.sendTitleNode.attributedText = attributedTitle
            let titleSize = self.sendTitleNode.updateLayout(CGSize(width: layout.size.width - 32.0, height: 44.0))
            let buttonHeight: CGFloat = 50.0
            let buttonFrame = CGRect(origin: CGPoint(x: PatchgramGiftBoard.sideInset, y: panelFrame.minY + (PatchgramDesign.isLegacyDesignEnabled ? 9.0 : 3.0)), size: CGSize(width: panelFrame.width - PatchgramGiftBoard.sideInset * 2.0, height: buttonHeight))
            transition.updateFrame(view: self.sendButton, frame: buttonFrame)
            transition.updateFrame(node: self.sendBackgroundNode, frame: buttonFrame)
            // 12.0's primary button is an 11pt-radius plate, not a capsule.
            self.sendBackgroundNode.cornerRadius = PatchgramDesign.isLegacyDesignEnabled ? 11.0 : buttonHeight / 2.0
            // Opaque in both states: a see-through capsule would show the board sliding past under
            // it. The empty state is the accent mixed into the background rather than the accent at
            // half alpha, which is the same look without the transparency.
            self.sendBackgroundNode.backgroundColor = isEnabled ? accentColor : accentColor.mixedWith(self.presentationData.theme.list.blocksBackgroundColor, alpha: 0.55)
            // Stays tappable even with nothing to send, so it swallows the touch instead of letting
            // it reach the square it happens to be covering.
            self.sendButton.isEnabled = true
            transition.updateFrame(node: self.sendTitleNode, frame: CGRect(origin: CGPoint(x: floor((layout.size.width - titleSize.width) / 2.0), y: buttonFrame.minY + floor((buttonFrame.height - titleSize.height) / 2.0)), size: titleSize))
        }

        func setReordering(_ isReordering: Bool) {
            guard self.isReordering != isReordering else {
                return
            }
            self.isReordering = isReordering
            self.controller?.patchgramUpdateBarButton()
            self.updateWiggle()
            if let (layout, navigationBarHeight) = self.validLayout {
                self.containerLayoutUpdated(layout: layout, navigationBarHeight: navigationBarHeight, transition: .immediate)
            }
        }

        /// The wiggle every filled square does while the board is being rearranged. Phase is derived
        /// from the square's position so neighbours are visibly out of step — all of them turning in
        /// unison reads as the whole board tilting rather than as loose pieces.
        private func updateWiggle() {
            for (index, view) in self.filledTileViews {
                view.layer.removeAnimation(forKey: "patchgramWiggle")
                if !self.isReordering {
                    continue
                }
                let animation = CAKeyframeAnimation(keyPath: "transform.rotation.z")
                let amplitude: Double = 0.035
                animation.values = [-amplitude, amplitude, -amplitude]
                animation.duration = 0.26
                animation.repeatCount = .infinity
                animation.timeOffset = Double(index % 3) * 0.09
                view.layer.add(animation, forKey: "patchgramWiggle")
            }
        }

        private func slotIndex(at point: CGPoint) -> Int? {
            guard let (layout, navigationBarHeight) = self.validLayout else {
                return nil
            }
            let topInset = navigationBarHeight + 8.0
            for index in 0 ..< self.slots.count {
                if PatchgramGiftBoard.tileFrame(index: index, width: layout.size.width, topInset: topInset).contains(point) {
                    return index
                }
            }
            return nil
        }

        @objc private func dragGesture(_ recognizer: UILongPressGestureRecognizer) {
            let point = recognizer.location(in: self.scrollNode.view)
            switch recognizer.state {
            case .began:
                guard let index = self.slotIndex(at: point), index < self.slots.count, self.slots[index] != nil else {
                    self.draggingIndex = nil
                    return
                }
                self.draggingIndex = index
                self.draggingStartPoint = point
                self.draggingHasMoved = false
            case .changed:
                guard let index = self.draggingIndex, let startPoint = self.draggingStartPoint, let tileView = self.filledTileViews[index] else {
                    return
                }
                if !self.draggingHasMoved {
                    let distance = abs(point.x - startPoint.x) + abs(point.y - startPoint.y)
                    if distance < 8.0 {
                        return
                    }
                    tileView.layer.removeAnimation(forKey: "patchgramWiggle")
                    // Past this point it is a drag, not a press, so the menu the press was about to
                    // open has to be called off — otherwise it opens over the gift being carried.
                    self.draggingHasMoved = true
                    patchgramCancelContextGestures(in: tileView)
                    self.scrollNode.view.isScrollEnabled = false
                    self.scrollNode.view.bringSubviewToFront(tileView)
                    tileView.layer.zPosition = 1.0
                    tileView.transform = CGAffineTransform(scaleX: 1.08, y: 1.08)
                }
                tileView.center = CGPoint(x: tileView.center.x + (point.x - startPoint.x), y: tileView.center.y + (point.y - startPoint.y))
                self.draggingStartPoint = point
            case .ended, .cancelled, .failed:
                let draggedIndex = self.draggingIndex
                let hasMoved = self.draggingHasMoved
                self.draggingIndex = nil
                self.draggingStartPoint = nil
                self.draggingHasMoved = false
                self.scrollNode.view.isScrollEnabled = true
                guard let index = draggedIndex, hasMoved else {
                    self.updateWiggle()
                    return
                }
                if let tileView = self.filledTileViews[index] {
                    tileView.transform = .identity
                    tileView.layer.zPosition = 0.0
                }
                if let targetIndex = self.slotIndex(at: point), targetIndex != index, targetIndex < self.slots.count {
                    // A plain swap: whatever was there takes the place the carried gift came from.
                    let carried = self.slots[index]
                    self.slots[index] = self.slots[targetIndex]
                    self.slots[targetIndex] = carried
                    // The views travel with their gifts rather than being rebuilt in place, which is
                    // what lets the displaced one be seen moving to where it is going.
                    let carriedView = self.filledTileViews.removeValue(forKey: index)
                    let displacedView = self.filledTileViews.removeValue(forKey: targetIndex)
                    self.emptyTileViews.removeValue(forKey: index)?.removeFromSuperview()
                    self.emptyTileViews.removeValue(forKey: targetIndex)?.removeFromSuperview()
                    if let carriedView {
                        self.filledTileViews[targetIndex] = carriedView
                    }
                    if let displacedView {
                        self.filledTileViews[index] = displacedView
                    }
                }
                if let (layout, navigationBarHeight) = self.validLayout {
                    self.containerLayoutUpdated(layout: layout, navigationBarHeight: navigationBarHeight, transition: .animated(duration: 0.25, curve: .spring))
                }
                self.updateWiggle()
            default:
                break
            }
        }

        @objc private func emptyTilePressed(_ sender: UIView) {
            self.chooseGift(at: sender.tag, replacing: false)
        }
    }

    private let context: AccountContext
    fileprivate let peerId: EnginePeer.Id
    private var presentationData: PresentationData

    public init(context: AccountContext, peerId: EnginePeer.Id) {
        self.context = context
        self.peerId = peerId
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }

        // The same glass bar and treatment the settings screens opt into by hand; without it the
        // window falls back to the pre-Liquid-Glass look while everything around it does not.
        super.init(navigationBarPresentationData: NavigationBarPresentationData(
            theme: NavigationBarTheme(rootControllerTheme: self.presentationData.theme, style: .glass),
            strings: NavigationBarStrings(presentationStrings: self.presentationData.strings)
        ))

        self.isOpaqueWhenInOverlay = true
        self.blocksBackgroundWhenInOverlay = true
        self.automaticallyControlPresentationContextLayout = false
        self._hasGlassStyle = true
        self.statusBar.statusBarStyle = self.presentationData.theme.rootController.statusBarStyle.style

        self.title = patchgramLocalized("Gift Grid")
        self.navigationItem.backBarButtonItem = UIBarButtonItem(title: patchgramLocalized("Back"), style: .plain, target: nil, action: nil)
        self.patchgramUpdateBarButton()
    }

    required public init(coder: NSCoder) {
        preconditionFailure()
    }

    fileprivate func patchgramUpdateBarButton() {
        let isReordering = (self.displayNode as? Node)?.isReordering ?? false
        if isReordering {
            self.navigationItem.rightBarButtonItem = UIBarButtonItem(title: patchgramLocalized("Done"), style: .done, target: self, action: #selector(self.donePressed))
        } else {
            self.navigationItem.rightBarButtonItem = UIBarButtonItem(title: patchgramLocalized("Reset"), style: .plain, target: self, action: #selector(self.resetPressed))
        }
    }

    @objc private func donePressed() {
        (self.displayNode as? Node)?.setReordering(false)
    }

    @objc private func resetPressed() {
        guard let node = self.displayNode as? Node, node.hasAnyGift else {
            return
        }
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        self.present(textAlertController(
            context: self.context,
            title: patchgramLocalized("Reset Grid"),
            text: patchgramLocalized("Empty every square? The gifts you picked will be cleared."),
            actions: [
                TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                TextAlertAction(type: .destructiveAction, title: patchgramLocalized("Reset"), action: { [weak node] in
                    node?.resetGrid()
                })
            ]
        ), in: .window(.root))
    }

    override public func loadDisplayNode() {
        self.displayNode = Node(controller: self, context: self.context, presentationData: self.presentationData)
        self.displayNodeDidLoad()
    }

    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)

        (self.displayNode as! Node).containerLayoutUpdated(layout: layout, navigationBarHeight: self.navigationLayout(layout: layout).navigationFrame.maxY, transition: transition)
    }
}
