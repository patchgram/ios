import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import PresentationDataUtils
import AccountContext
import ComponentFlow
import EmojiStatusComponent
import PatchgramLegacyUI

// The account's own badge set, arranged the way it is worn: a live rendition of the profile
// title row — badges on both sides of the account's real name — where the badges themselves are
// the controls.
//
//   · drag a badge to reorder it, or across the name to move it to the other side;
//   · while dragging, a shelf appears at the bottom — drop the badge there to hide it;
//   · keep holding a lifted badge still and it hides right where it is (the "press harder"
//     gesture: pick up, don't move, wait for the second haptic);
//   · tap a badge on the hidden shelf to bring it back.
//
// Every change is written to the server and the screen re-renders from the server's answer, so
// a rejected write can never leave the editor showing an arrangement that does not exist. The
// primary Patchgram mark is shown as a read-only chip on the right. Other badges can move
// before or after it, but it cannot be dragged or hidden.

private let chipIconSide: CGFloat = 34.0
private let chipSpacing: CGFloat = 10.0
private let rowHorizontalInset: CGFloat = 16.0

private final class PatchgramBadgeChipView: UIView {
    let item: PatchgramOwnBadgeItem
    private let iconView: ComponentHostView<Empty>
    private let context: AccountContext

    init(context: AccountContext, item: PatchgramOwnBadgeItem, accentColor: UIColor, placeholderColor: UIColor) {
        self.context = context
        self.item = item
        self.iconView = ComponentHostView<Empty>()

        super.init(frame: CGRect(origin: CGPoint(), size: CGSize(width: chipIconSide, height: chipIconSide)))

        self.addSubview(self.iconView)

        let content: EmojiStatusComponent.Content
        if let fileId = item.customEmojiFileId {
            content = .animation(
                content: .customEmoji(fileId: fileId),
                size: CGSize(width: 40.0, height: 40.0),
                placeholderColor: placeholderColor,
                themeColor: accentColor,
                loopMode: .count(2)
            )
        } else {
            content = .image(image: generateTintedImage(image: UIImage(bundleImageName: "PatchgramVerificationBadge"), color: accentColor), tintColor: nil)
        }
        let iconSize = self.iconView.update(
            transition: .immediate,
            component: AnyComponent(EmojiStatusComponent(
                context: context,
                animationCache: context.animationCache,
                animationRenderer: context.animationRenderer,
                content: content,
                isVisibleForAnimations: true,
                action: nil
            )),
            environment: {},
            containerSize: CGSize(width: chipIconSide, height: chipIconSide)
        )
        self.iconView.frame = CGRect(
            origin: CGPoint(x: floor((chipIconSide - iconSize.width) * 0.5), y: floor((chipIconSide - iconSize.height) * 0.5)),
            size: iconSize
        )
        self.iconView.isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setLifted(_ lifted: Bool) {
        let transform = lifted ? CGAffineTransform(scaleX: 1.35, y: 1.35) : .identity
        UIView.animate(withDuration: 0.18, delay: 0.0, options: [.allowUserInteraction, .curveEaseOut], animations: {
            self.transform = transform
            self.alpha = lifted ? 0.92 : 1.0
        })
        self.layer.shadowOpacity = lifted ? 0.35 : 0.0
        self.layer.shadowRadius = 10.0
        self.layer.shadowOffset = CGSize(width: 0.0, height: 4.0)
    }
}

// The rest of Patchgram's surfaces draw a block as a 26pt-rounded card with a hairline edge; the
// legacy design keeps the old tight radius and no edge. Applied here by hand because this screen is
// laid out directly rather than through ItemList.
private func patchgramApplyBlockStyle(_ view: UIView, theme: PresentationTheme) {
    view.backgroundColor = theme.list.itemBlocksBackgroundColor
    if PatchgramDesign.isLegacyDesignEnabled {
        view.layer.cornerRadius = 14.0
        view.layer.borderWidth = 0.0
        view.layer.borderColor = nil
    } else {
        view.layer.cornerRadius = 26.0
        view.layer.cornerCurve = .continuous
        view.layer.borderWidth = UIScreenPixel
        view.layer.borderColor = theme.list.itemBlocksSeparatorColor.cgColor
    }
}

private final class PatchgramMyBadgesControllerNode: ASDisplayNode {
    private let context: AccountContext
    private var presentationData: PresentationData

    private let scrollNode: ASScrollNode

    // The stage: a horizontally scrollable rendition of the title row.
    private let stageBackground: UIView
    private let stageScrollView: UIScrollView
    private let nameLabel: UILabel
    private var chipViews: [PatchgramBadgeChipView] = []

    private let stageCaption: UILabel

    // The shelf: hidden badges live here; a lifted badge can be dropped onto it.
    private let shelfBackground: UIView
    private let shelfTitleLabel: UILabel
    private var shelfChipViews: [PatchgramBadgeChipView] = []

    private let statusLabel: UILabel
    private let footerLabel: UILabel

    private var items: [PatchgramOwnBadgeItem] = []
    private var loaded = false
    private var failed = false
    private var requestInFlight = false

    // Drag state. `dragOrder` is the working arrangement (visible items only, in row order with
    // a side marker), rebuilt into chip frames on every touch move so the other chips part to
    // make room under the finger.
    private var draggedChip: PatchgramBadgeChipView?
    private var dragHideTimer: Foundation.Timer?
    private var dragOverShelf = false
    private var visibleOrder: [(id: String, left: Bool)] = []

    private let hapticFeedback = HapticFeedback()

    private var validLayout: (ContainerViewLayout, CGFloat)?
    private var accountName: String?
    private var accountNameDisposable: Disposable?

    init(context: AccountContext) {
        self.context = context
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }

        self.scrollNode = ASScrollNode()

        self.stageBackground = UIView()
        self.stageScrollView = UIScrollView()
        self.nameLabel = UILabel()
        self.stageCaption = UILabel()
        self.shelfBackground = UIView()
        self.shelfTitleLabel = UILabel()
        self.statusLabel = UILabel()
        self.footerLabel = UILabel()

        super.init()

        self.setViewBlock({
            return UITracingLayerView()
        })

        self.backgroundColor = self.presentationData.theme.list.blocksBackgroundColor

        self.addSubnode(self.scrollNode)
        self.scrollNode.view.alwaysBounceVertical = true
        self.scrollNode.view.showsVerticalScrollIndicator = false

        let theme = self.presentationData.theme

        patchgramApplyBlockStyle(self.stageBackground, theme: theme)
        self.scrollNode.view.addSubview(self.stageBackground)

        self.stageScrollView.showsHorizontalScrollIndicator = false
        self.stageScrollView.alwaysBounceHorizontal = false
        self.stageScrollView.clipsToBounds = true
        self.stageBackground.addSubview(self.stageScrollView)

        self.nameLabel.font = Font.semibold(21.0)
        self.nameLabel.textColor = theme.list.itemPrimaryTextColor
        self.nameLabel.lineBreakMode = .byTruncatingTail
        self.stageScrollView.addSubview(self.nameLabel)

        self.stageCaption.font = Font.regular(13.0)
        self.stageCaption.textColor = theme.list.itemSecondaryTextColor
        self.stageCaption.numberOfLines = 0
        self.stageCaption.textAlignment = .center
        self.scrollNode.view.addSubview(self.stageCaption)

        patchgramApplyBlockStyle(self.shelfBackground, theme: theme)
        self.scrollNode.view.addSubview(self.shelfBackground)

        self.shelfTitleLabel.font = Font.regular(13.0)
        self.shelfTitleLabel.textColor = theme.list.itemSecondaryTextColor
        self.shelfBackground.addSubview(self.shelfTitleLabel)

        self.statusLabel.font = Font.regular(15.0)
        self.statusLabel.textColor = theme.list.itemSecondaryTextColor
        self.statusLabel.numberOfLines = 0
        self.statusLabel.textAlignment = .center
        self.scrollNode.view.addSubview(self.statusLabel)

        self.footerLabel.font = Font.regular(13.0)
        self.footerLabel.textColor = theme.list.itemSecondaryTextColor
        self.footerLabel.numberOfLines = 0
        self.scrollNode.view.addSubview(self.footerLabel)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(self.longPressGesture(_:)))
        longPress.minimumPressDuration = 0.28
        self.stageScrollView.addGestureRecognizer(longPress)

        self.reload()

        // The stage shows the row the way others see it, so it carries the account's own name.
        self.accountNameDisposable = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
        |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self else {
                return
            }
            self.accountName = peer?.displayTitle(strings: self.presentationData.strings, displayOrder: .firstLast)
            if let (layout, navigationBarHeight) = self.validLayout {
                self.containerLayoutUpdated(layout, navigationBarHeight: navigationBarHeight, transition: .immediate)
            }
        })
    }

    deinit {
        self.dragHideTimer?.invalidate()
        self.accountNameDisposable?.dispose()
    }

    // MARK: Data

    // The badge set the backend returns is the one belonging to the account this device is bound
    // to, not the account currently in front. Asking for it under a different account would show —
    // and let the user rearrange — somebody else's badges.
    private var canManageBadgesForCurrentAccount: Bool {
        guard let telegramId = PatchgramVerification.botApiId(for: self.context.account.peerId) else {
            return false
        }
        return PatchgramPremiumManager.shared.canManageOwnBadges(forTelegramId: telegramId)
    }

    private func reload() {
        guard self.canManageBadgesForCurrentAccount else {
            return
        }
        PatchgramPremiumManager.shared.updateOwnBadges(action: .list) { [weak self] items in
            self?.apply(items: items)
        }
    }

    private func apply(items: [PatchgramOwnBadgeItem]?) {
        self.loaded = true
        self.requestInFlight = false
        if let items {
            self.items = items
            self.failed = false
        } else {
            self.failed = true
        }
        self.rebuildChips()
        if let (layout, navigationBarHeight) = self.validLayout {
            self.containerLayoutUpdated(layout, navigationBarHeight: navigationBarHeight, transition: .immediate)
        }
    }

    private func send(_ action: PatchgramPremiumManager.OwnBadgeAction) {
        guard self.canManageBadgesForCurrentAccount else {
            return
        }
        self.requestInFlight = true
        PatchgramPremiumManager.shared.updateOwnBadges(action: action) { [weak self] items in
            guard let self else {
                return
            }
            self.apply(items: items)
            if items != nil {
                // The editor was the only thing that knew about the change: everywhere else the
                // badges come from the cached snapshot, which would keep showing the old
                // arrangement until its next scheduled poll. Forced, because the per-peer cooldown
                // is meant for scrolling, not for the user watching their own edit.
                self.context.refreshPatchgramVerificationBadge(peerId: self.context.account.peerId, force: true)
            }
        }
    }

    // MARK: Chips

    private func rebuildChips() {
        for chip in self.chipViews {
            chip.removeFromSuperview()
        }
        for chip in self.shelfChipViews {
            chip.removeFromSuperview()
        }
        self.chipViews = []
        self.shelfChipViews = []
        self.draggedChip = nil
        self.dragHideTimer?.invalidate()
        self.dragHideTimer = nil

        let accent = self.presentationData.theme.list.itemAccentColor
        let placeholder = self.presentationData.theme.list.mediaPlaceholderColor

        let visible = self.items.filter { !$0.hidden }
        self.visibleOrder = visible.map { ($0.id, $0.placement == "left") }
        for item in visible {
            let chip = PatchgramBadgeChipView(context: self.context, item: item, accentColor: accent, placeholderColor: placeholder)
            self.chipViews.append(chip)
            self.stageScrollView.addSubview(chip)
        }
        for item in self.items.filter({ $0.hidden }) {
            let chip = PatchgramBadgeChipView(context: self.context, item: item, accentColor: accent, placeholderColor: placeholder)
            chip.alpha = 0.55
            let tap = UITapGestureRecognizer(target: self, action: #selector(self.shelfChipTapped(_:)))
            chip.addGestureRecognizer(tap)
            self.shelfChipViews.append(chip)
            self.shelfBackground.addSubview(chip)
        }
    }

    @objc private func shelfChipTapped(_ recognizer: UITapGestureRecognizer) {
        guard !self.requestInFlight, let chip = recognizer.view as? PatchgramBadgeChipView else {
            return
        }
        self.send(.show(itemId: chip.item.id))
    }

    // MARK: Stage layout
    //
    // Chip frames are a pure function of `visibleOrder`, so the drag can re-run this on every
    // finger move to make the row part under the lifted chip.

    private func stageContentWidth(stageWidth: CGFloat) -> CGFloat {
        let nameWidth = min(ceil(self.nameLabel.intrinsicContentSize.width), stageWidth * 0.6)
        var total = nameWidth
        let leftCount = self.visibleOrder.filter({ $0.left }).count
        let rightCount = self.visibleOrder.count - leftCount
        if leftCount > 0 {
            total += CGFloat(leftCount) * (chipIconSide + chipSpacing)
        }
        if rightCount > 0 {
            total += CGFloat(rightCount) * (chipIconSide + chipSpacing)
        }
        return total + rowHorizontalInset * 2.0
    }

    private func layoutStageChips(stageWidth: CGFloat, stageHeight: CGFloat, animated: Bool) {
        let nameWidth = min(ceil(self.nameLabel.intrinsicContentSize.width), stageWidth * 0.6)
        let contentWidth = max(stageWidth, self.stageContentWidth(stageWidth: stageWidth))
        self.stageScrollView.contentSize = CGSize(width: contentWidth, height: stageHeight)

        let leftIds = self.visibleOrder.filter({ $0.left }).map({ $0.id })
        let rightIds = self.visibleOrder.filter({ !$0.left }).map({ $0.id })

        let rowWidth = CGFloat(leftIds.count) * (chipIconSide + chipSpacing)
            + nameWidth
            + CGFloat(rightIds.count) * (chipIconSide + chipSpacing)
        var nextX = max(rowHorizontalInset, floor((contentWidth - rowWidth) * 0.5))
        let midY = floor(stageHeight * 0.5)

        var frames: [String: CGRect] = [:]
        for id in leftIds {
            frames[id] = CGRect(x: nextX, y: midY - chipIconSide * 0.5, width: chipIconSide, height: chipIconSide)
            nextX += chipIconSide + chipSpacing
        }
        let nameFrame = CGRect(x: nextX, y: midY - 16.0, width: nameWidth, height: 32.0)
        nextX += nameWidth + chipSpacing
        for id in rightIds {
            frames[id] = CGRect(x: nextX, y: midY - chipIconSide * 0.5, width: chipIconSide, height: chipIconSide)
            nextX += chipIconSide + chipSpacing
        }

        let applyBlock = {
            self.nameLabel.frame = nameFrame
            for chip in self.chipViews {
                if chip === self.draggedChip {
                    continue
                }
                if let frame = frames[chip.item.id] {
                    chip.frame = frame
                }
            }
        }
        if animated {
            UIView.animate(withDuration: 0.2, delay: 0.0, options: [.allowUserInteraction, .curveEaseOut], animations: applyBlock)
        } else {
            applyBlock()
        }
    }

    // MARK: Drag

    @objc private func longPressGesture(_ recognizer: UILongPressGestureRecognizer) {
        let location = recognizer.location(in: self.stageScrollView)
        switch recognizer.state {
        case .began:
            guard !self.requestInFlight else {
                return
            }
            guard let chip = self.chipViews.first(where: { $0.frame.insetBy(dx: -8.0, dy: -8.0).contains(location) }) else {
                return
            }
            guard !chip.item.isPrimary else {
                return
            }
            self.draggedChip = chip
            self.stageScrollView.bringSubviewToFront(chip)
            chip.setLifted(true)
            self.hapticFeedback.impact(.medium)
            self.scheduleDragHideTimer()
        case .changed:
            guard let chip = self.draggedChip else {
                return
            }
            chip.center = location
            // Any real movement is a drag, not a press-and-hold — push the hide deadline back.
            self.scheduleDragHideTimer()
            self.updateDragOrder(for: chip, location: location)
            self.updateShelfHighlight(chipCenterInSelf: self.stageScrollView.convert(chip.center, to: self.scrollNode.view))
        case .ended, .cancelled, .failed:
            self.finishDrag(cancelled: recognizer.state != .ended)
        default:
            break
        }
    }

    /// The "press harder" gesture: a lifted chip that stays put hides itself. Movement keeps
    /// rescheduling this, so it only ever fires on a deliberate hold.
    private func scheduleDragHideTimer() {
        self.dragHideTimer?.invalidate()
        self.dragHideTimer = Foundation.Timer.scheduledTimer(withTimeInterval: 0.9, repeats: false, block: { [weak self] _ in
            guard let self, let chip = self.draggedChip else {
                return
            }
            self.hapticFeedback.impact(.heavy)
            self.draggedChip = nil
            chip.setLifted(false)
            UIView.animate(withDuration: 0.2, animations: {
                chip.alpha = 0.0
            })
            self.send(.hide(itemId: chip.item.id))
        })
    }

    private func updateDragOrder(for chip: PatchgramBadgeChipView, location: CGPoint) {
        guard let currentIndex = self.visibleOrder.firstIndex(where: { $0.id == chip.item.id }) else {
            return
        }
        // Which side of the name is the finger on, and before how many of that side's chips?
        let nameMidX = self.nameLabel.frame.midX
        let onLeft = location.x < nameMidX
        var newOrder = self.visibleOrder
        newOrder.remove(at: currentIndex)

        let sameSide = newOrder.enumerated().filter { $0.element.left == onLeft }
        var insertionIndex = onLeft ? newOrder.filter({ $0.left }).count : newOrder.count
        for (index, entry) in sameSide {
            guard let entryChip = self.chipViews.first(where: { $0.item.id == entry.id }) else {
                continue
            }
            if location.x < entryChip.frame.midX {
                insertionIndex = index
                break
            }
        }
        newOrder.insert((chip.item.id, onLeft), at: min(insertionIndex, newOrder.count))

        if newOrder.map({ $0.id }) != self.visibleOrder.map({ $0.id }) || newOrder.map({ $0.left }) != self.visibleOrder.map({ $0.left }) {
            self.visibleOrder = newOrder
            if let (layout, _) = self.validLayout {
                let stageWidth = layout.size.width - 16.0 * 2.0
                self.layoutStageChips(stageWidth: stageWidth, stageHeight: self.stageScrollView.bounds.height, animated: true)
            }
        }
    }

    private func updateShelfHighlight(chipCenterInSelf: CGPoint) {
        let over = self.shelfBackground.frame.contains(chipCenterInSelf)
        if over != self.dragOverShelf {
            self.dragOverShelf = over
            UIView.animate(withDuration: 0.15, animations: {
                self.shelfBackground.backgroundColor = over
                    ? self.presentationData.theme.list.itemAccentColor.withAlphaComponent(0.15)
                    : self.presentationData.theme.list.itemBlocksBackgroundColor
            })
            if over {
                self.hapticFeedback.tap()
            }
        }
    }

    private func finishDrag(cancelled: Bool) {
        self.dragHideTimer?.invalidate()
        self.dragHideTimer = nil
        guard let chip = self.draggedChip else {
            return
        }
        self.draggedChip = nil
        chip.setLifted(false)

        if cancelled {
            self.dragOverShelf = false
            patchgramApplyBlockStyle(self.shelfBackground, theme: self.presentationData.theme)
            self.reload()
            return
        }
        if self.dragOverShelf {
            self.dragOverShelf = false
            patchgramApplyBlockStyle(self.shelfBackground, theme: self.presentationData.theme)
            self.send(.hide(itemId: chip.item.id))
            return
        }

        if let (layout, _) = self.validLayout {
            let stageWidth = layout.size.width - 16.0 * 2.0
            self.layoutStageChips(stageWidth: stageWidth, stageHeight: self.stageScrollView.bounds.height, animated: true)
        }
        // Persist: the working order, split back into sides.
        let left = self.visibleOrder.filter({ $0.left }).map({ $0.id })
        let right = self.visibleOrder.filter({ !$0.left }).map({ $0.id })
        self.send(.arrange(left: left, right: right))
    }

    // MARK: Layout

    func containerLayoutUpdated(_ layout: ContainerViewLayout, navigationBarHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        self.validLayout = (layout, navigationBarHeight)

        let width = layout.size.width
        transition.updateFrame(node: self.scrollNode, frame: CGRect(origin: CGPoint(), size: layout.size))

        let sideInset: CGFloat = 16.0
        let contentWidth = width - sideInset * 2.0
        var contentY = navigationBarHeight + 24.0

        let manager = PatchgramPremiumManager.shared
        let statusText: String?
        if !manager.canManageOwnBadges {
            statusText = patchgramLocalized("To arrange your badges, connect this device in @patchgrambot first — that is how the server knows the request is yours.")
        } else if !self.canManageBadgesForCurrentAccount {
            statusText = patchgramLocalized("This device is connected to another account, and badges are arranged by whoever the device is connected as. Switch back to that account, or connect this one in @patchgrambot.")
        } else if !self.loaded {
            statusText = patchgramLocalized("Loading…")
        } else if self.failed && self.items.isEmpty {
            statusText = patchgramLocalized("Could not reach the server. Check your connection and try again.")
        } else if self.items.isEmpty {
            statusText = patchgramLocalized("You have the standard Patchgram badge. Extra badges will show up here once they are granted to you.")
        } else if self.failed {
            statusText = patchgramLocalized("The last change did not go through.")
        } else {
            statusText = nil
        }

        if let statusText {
            self.statusLabel.text = statusText
            self.statusLabel.isHidden = false
            let statusSize = self.statusLabel.sizeThatFits(CGSize(width: contentWidth - 32.0, height: .greatestFiniteMagnitude))
            self.statusLabel.frame = CGRect(x: sideInset + 16.0, y: contentY, width: contentWidth - 32.0, height: ceil(statusSize.height))
            contentY += ceil(statusSize.height) + 24.0
        } else {
            self.statusLabel.isHidden = true
        }

        let hasStage = !self.items.filter({ !$0.hidden }).isEmpty || !self.items.isEmpty
        self.stageBackground.isHidden = !hasStage
        self.stageCaption.isHidden = !hasStage
        self.shelfBackground.isHidden = self.items.isEmpty
        self.footerLabel.isHidden = self.items.isEmpty

        if hasStage {
            self.nameLabel.text = self.accountName ?? " "

            let stageHeight: CGFloat = 92.0
            self.stageBackground.frame = CGRect(x: sideInset, y: contentY, width: contentWidth, height: stageHeight)
            self.stageScrollView.frame = CGRect(x: 0.0, y: 0.0, width: contentWidth, height: stageHeight)
            self.layoutStageChips(stageWidth: contentWidth, stageHeight: stageHeight, animated: false)
            contentY += stageHeight + 8.0

            self.stageCaption.text = patchgramLocalized("Hold a badge, then drag — across the name to switch sides, onto the shelf below to hide it. Hold still to hide it in place.")
            let captionSize = self.stageCaption.sizeThatFits(CGSize(width: contentWidth - 16.0, height: .greatestFiniteMagnitude))
            self.stageCaption.frame = CGRect(x: sideInset + 8.0, y: contentY, width: contentWidth - 16.0, height: ceil(captionSize.height))
            contentY += ceil(captionSize.height) + 20.0
        }

        if !self.items.isEmpty {
            self.shelfTitleLabel.text = patchgramLocalized("HIDDEN").uppercased()
            let shelfChipY: CGFloat = 34.0
            // The shelf wraps: a row that has run out of width starts another one below it, rather
            // than carrying the rest of the badges off the edge where they cannot be reached.
            let shelfChipInset: CGFloat = 14.0
            let shelfChipAvailableWidth = contentWidth - shelfChipInset * 2.0
            var chipX: CGFloat = shelfChipInset
            var chipY: CGFloat = shelfChipY
            var chipFrames: [CGRect] = []
            for _ in self.shelfChipViews {
                if chipX > shelfChipInset && chipX + chipIconSide > shelfChipInset + shelfChipAvailableWidth {
                    chipX = shelfChipInset
                    chipY += chipIconSide + chipSpacing
                }
                chipFrames.append(CGRect(x: chipX, y: chipY, width: chipIconSide, height: chipIconSide))
                chipX += chipIconSide + chipSpacing
            }
            let shelfHeight: CGFloat = self.shelfChipViews.isEmpty ? 64.0 : chipY + chipIconSide + 14.0
            self.shelfBackground.frame = CGRect(x: sideInset, y: contentY, width: contentWidth, height: shelfHeight)
            self.shelfTitleLabel.frame = CGRect(x: 14.0, y: 10.0, width: contentWidth - 28.0, height: 18.0)
            for (index, chip) in self.shelfChipViews.enumerated() where index < chipFrames.count {
                chip.frame = chipFrames[index]
            }
            contentY += shelfHeight + 8.0

            self.footerLabel.text = patchgramLocalized("A hidden badge is shown to nobody but stays yours — tap it to bring it back. The standard Patchgram badge stays on the right and cannot be dragged or hidden. Drag other badges before or after it. Changes reach other people at their next sync.")
            let footerSize = self.footerLabel.sizeThatFits(CGSize(width: contentWidth - 16.0, height: .greatestFiniteMagnitude))
            self.footerLabel.frame = CGRect(x: sideInset + 8.0, y: contentY, width: contentWidth - 16.0, height: ceil(footerSize.height))
            contentY += ceil(footerSize.height)
        }

        self.scrollNode.view.contentSize = CGSize(width: width, height: contentY + 32.0)
    }

}

public func patchgramMyBadgesController(context: AccountContext) -> ViewController {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let controller = PatchgramMyBadgesViewController(context: context, presentationData: presentationData)
    return controller
}

private final class PatchgramMyBadgesViewController: ViewController {
    private let context: AccountContext

    private var controllerNode: PatchgramMyBadgesControllerNode {
        return self.displayNode as! PatchgramMyBadgesControllerNode
    }

    init(context: AccountContext, presentationData: PresentationData) {
        self.context = context
        // Built like every other settings screen here: a glass navigation bar, and `_hasGlassStyle`
        // so the controller opts into the rest of the treatment. Constructed by hand rather than
        // through ItemListController, which is why this had to be said explicitly — without it the
        // bar fell back to the pre-Liquid-Glass look while its neighbours did not.
        super.init(navigationBarPresentationData: NavigationBarPresentationData(
            theme: NavigationBarTheme(rootControllerTheme: presentationData.theme, style: .glass),
            strings: NavigationBarStrings(presentationStrings: presentationData.strings)
        ))

        self.isOpaqueWhenInOverlay = true
        self.blocksBackgroundWhenInOverlay = true
        self.automaticallyControlPresentationContextLayout = false
        self._hasGlassStyle = true
        self.statusBar.statusBarStyle = presentationData.theme.rootController.statusBarStyle.style

        self.title = patchgramLocalized("My Badges")
        self.navigationItem.backBarButtonItem = UIBarButtonItem(title: patchgramLocalized("Back"), style: .plain, target: nil, action: nil)
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadDisplayNode() {
        self.displayNode = PatchgramMyBadgesControllerNode(context: self.context)
        self.displayNodeDidLoad()
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        self.controllerNode.containerLayoutUpdated(layout, navigationBarHeight: self.navigationLayout(layout: layout).navigationFrame.maxY, transition: transition)
    }
}
