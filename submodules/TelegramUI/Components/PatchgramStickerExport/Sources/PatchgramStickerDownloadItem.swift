import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramPresentationData
import ItemListUI
import PatchgramDesignCore

// One export in Sticker Downloads: the sticker (or the pack's first sticker) on the left, its name,
// a status line under it — progress with a bar while it runs, format, size and date once it is done,
// the reason when it failed — and on the right Cancel while running or Retry after a failure.
// Swiping reveals Delete (Stop while it runs). Adapted from the soundpad's sound row, which is the
// glass blocks-style ItemListRevealOptionsItemNode this settings area uses.

enum PatchgramStickerDownloadItemStatus: Equatable {
    case running(progress: CGFloat, text: String)
    case done(text: String)
    case failed(text: String)
}

final class PatchgramStickerDownloadItem: ListViewItem, ItemListItem, ItemListRevealOptionsStatefulItem {
    let theme: PresentationTheme
    let systemStyle: ItemListSystemStyle
    let id: String
    let title: String
    let thumbnailPath: String?
    let status: PatchgramStickerDownloadItemStatus
    let revealed: Bool
    let sectionId: ItemListSectionId
    let action: () -> Void
    let trailingAction: () -> Void
    let deleteAction: () -> Void
    let setIdWithRevealedOptions: (String?, String?) -> Void

    var hasActiveRevealOptions: Bool {
        return self.revealed
    }

    init(theme: PresentationTheme, systemStyle: ItemListSystemStyle = .glass, id: String, title: String, thumbnailPath: String?, status: PatchgramStickerDownloadItemStatus, revealed: Bool, sectionId: ItemListSectionId, action: @escaping () -> Void, trailingAction: @escaping () -> Void, deleteAction: @escaping () -> Void, setIdWithRevealedOptions: @escaping (String?, String?) -> Void) {
        self.theme = theme
        self.systemStyle = systemStyle.patchgramResolved
        self.id = id
        self.title = title
        self.thumbnailPath = thumbnailPath
        self.status = status
        self.revealed = revealed
        self.sectionId = sectionId
        self.action = action
        self.trailingAction = trailingAction
        self.deleteAction = deleteAction
        self.setIdWithRevealedOptions = setIdWithRevealedOptions
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = PatchgramStickerDownloadItemNode()
            let (layout, apply) = node.asyncLayout()(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
            node.contentSize = layout.contentSize
            node.insets = layout.insets
            Queue.mainQueue().async {
                completion(node, {
                    return (nil, { _ in apply(false) })
                })
            }
        }
    }

    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            if let nodeValue = node() as? PatchgramStickerDownloadItemNode {
                let makeLayout = nodeValue.asyncLayout()
                var animated = true
                if case .None = animation {
                    animated = false
                }
                async {
                    let (layout, apply) = makeLayout(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
                    Queue.mainQueue().async {
                        completion(layout, { _ in
                            apply(animated)
                        })
                    }
                }
            }
        }
    }

    var selectable: Bool = true

    func selected(listView: ListView) {
        listView.clearHighlightAnimated(true)
        self.action()
    }
}

private let titleFont = Font.regular(17.0)
private let statusFont = Font.regular(14.0)
private let thumbnailSlotWidth: CGFloat = 64.0
private let thumbnailSize = CGSize(width: 44.0, height: 44.0)
private let trailingSlotWidth: CGFloat = 44.0

private final class PatchgramStickerDownloadItemNode: ItemListRevealOptionsItemNode {
    private let backgroundNode: ASDisplayNode
    private let topStripeNode: ASDisplayNode
    private let bottomStripeNode: ASDisplayNode
    private let highlightedBackgroundNode: ASDisplayNode
    private let maskNode: ASImageNode

    private let thumbnailNode: ASImageNode
    private let titleNode: TextNode
    private let statusNode: TextNode
    private let progressTrackNode: ASDisplayNode
    private let progressFillNode: ASDisplayNode
    private let trailingButtonNode: HighlightableButtonNode
    private let activateArea: AccessibilityAreaNode

    private var item: PatchgramStickerDownloadItem?
    private var layoutParams: ListViewItemLayoutParams?
    private var loadedThumbnailPath: String?
    private var isHighlighted = false

    init() {
        self.backgroundNode = ASDisplayNode()
        self.backgroundNode.isLayerBacked = true
        self.topStripeNode = ASDisplayNode()
        self.topStripeNode.isLayerBacked = true
        self.bottomStripeNode = ASDisplayNode()
        self.bottomStripeNode.isLayerBacked = true
        self.highlightedBackgroundNode = ASDisplayNode()
        self.highlightedBackgroundNode.isLayerBacked = true
        self.maskNode = ASImageNode()
        self.maskNode.isUserInteractionEnabled = false

        self.thumbnailNode = ASImageNode()
        self.thumbnailNode.displaysAsynchronously = false
        self.thumbnailNode.contentMode = .scaleAspectFit
        self.thumbnailNode.isUserInteractionEnabled = false

        self.titleNode = TextNode()
        self.titleNode.isUserInteractionEnabled = false
        self.titleNode.contentMode = .left
        self.titleNode.contentsScale = UIScreen.main.scale

        self.statusNode = TextNode()
        self.statusNode.isUserInteractionEnabled = false
        self.statusNode.contentMode = .left
        self.statusNode.contentsScale = UIScreen.main.scale

        self.progressTrackNode = ASDisplayNode()
        self.progressTrackNode.isLayerBacked = true
        self.progressTrackNode.cornerRadius = 1.5
        self.progressFillNode = ASDisplayNode()
        self.progressFillNode.isLayerBacked = true
        self.progressFillNode.cornerRadius = 1.5

        self.trailingButtonNode = HighlightableButtonNode()
        self.activateArea = AccessibilityAreaNode()

        super.init(layerBacked: false, rotated: false, seeThrough: false)

        self.addSubnode(self.thumbnailNode)
        self.addSubnode(self.titleNode)
        self.addSubnode(self.statusNode)
        self.addSubnode(self.progressTrackNode)
        self.progressTrackNode.addSubnode(self.progressFillNode)
        self.addSubnode(self.trailingButtonNode)
        self.addSubnode(self.activateArea)

        self.trailingButtonNode.addTarget(self, action: #selector(self.trailingButtonPressed), forControlEvents: .touchUpInside)
        self.activateArea.activate = { [weak self] in
            self?.item?.action()
            return true
        }
    }

    func asyncLayout() -> (_ item: PatchgramStickerDownloadItem, _ params: ListViewItemLayoutParams, _ neighbors: ItemListNeighbors) -> (ListViewItemNodeLayout, (Bool) -> Void) {
        let makeTitleLayout = TextNode.asyncLayout(self.titleNode)
        let makeStatusLayout = TextNode.asyncLayout(self.statusNode)
        let currentItem = self.item

        return { item, params, neighbors in
            var updatedTheme: PresentationTheme?
            if currentItem?.theme !== item.theme {
                updatedTheme = item.theme
            }

            let statusText: String
            let statusColor: UIColor
            var progress: CGFloat?
            var trailingIconName: String?
            switch item.status {
            case let .running(value, text):
                statusText = text
                statusColor = item.theme.list.itemSecondaryTextColor
                progress = value
                trailingIconName = "Chat/Context Menu/Clear"
            case let .done(text):
                statusText = text
                statusColor = item.theme.list.itemSecondaryTextColor
            case let .failed(text):
                statusText = text
                statusColor = item.theme.list.itemDestructiveColor
                trailingIconName = "Chat/Context Menu/Reload"
            }

            let deleteTitle: String
            if case .running = item.status {
                deleteTitle = patchgramLocalized("Stop")
            } else {
                deleteTitle = patchgramLocalized("Delete")
            }
            let revealOptions: [ItemListRevealOption] = [
                ItemListRevealOption(key: 0, title: deleteTitle, icon: .none, color: item.theme.list.itemDisclosureActions.destructive.fillColor, iconColor: item.theme.list.itemDisclosureActions.destructive.foregroundColor, textColor: item.theme.list.itemDisclosureActions.destructive.foregroundColor, isDestructive: true)
            ]

            let leftInset: CGFloat = thumbnailSlotWidth + params.leftInset
            let rightInset: CGFloat = params.rightInset + (trailingIconName != nil ? trailingSlotWidth : 16.0)

            let (titleLayout, titleApply) = makeTitleLayout(TextNodeLayoutArguments(attributedString: NSAttributedString(string: item.title, font: titleFont, textColor: item.theme.list.itemPrimaryTextColor), backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: params.width - leftInset - rightInset, height: CGFloat.greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
            let (statusLayout, statusApply) = makeStatusLayout(TextNodeLayoutArguments(attributedString: NSAttributedString(string: statusText, font: statusFont, textColor: statusColor), backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: params.width - leftInset - rightInset, height: CGFloat.greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))

            var verticalInset: CGFloat = 0.0
            if case .glass = item.systemStyle {
                verticalInset = 4.0
            }
            let insets = itemListNeighborsGroupedInsets(neighbors, params)
            let contentSize = CGSize(width: params.width, height: 64.0 + verticalInset * 2.0)
            let separatorHeight = UIScreenPixel
            let separatorRightInset: CGFloat = item.systemStyle == .glass ? 16.0 : 0.0
            let layout = ListViewItemNodeLayout(contentSize: contentSize, insets: insets)
            let layoutSize = layout.size

            return (layout, { [weak self] animated in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.item = item
                strongSelf.layoutParams = params
                strongSelf.activateArea.accessibilityLabel = "\(item.title), \(statusText)"

                if let _ = updatedTheme {
                    strongSelf.topStripeNode.backgroundColor = item.theme.list.itemBlocksSeparatorColor
                    strongSelf.bottomStripeNode.backgroundColor = item.theme.list.itemBlocksSeparatorColor
                    strongSelf.backgroundNode.backgroundColor = item.theme.list.itemBlocksBackgroundColor
                    strongSelf.highlightedBackgroundNode.backgroundColor = item.theme.list.itemHighlightedBackgroundColor
                    strongSelf.progressTrackNode.backgroundColor = item.theme.list.itemSecondaryTextColor.withAlphaComponent(0.2)
                    strongSelf.progressFillNode.backgroundColor = item.theme.list.itemAccentColor
                }

                let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.3, curve: .easeInOut) : .immediate
                let revealOffset = strongSelf.revealOffset

                let _ = titleApply()
                let _ = statusApply()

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
                    strongSelf.addSubnode(strongSelf.maskNode)
                }

                let hasCorners = itemListHasRoundedBlockLayout(params)
                var hasTopCorners = false
                var hasBottomCorners = false
                let topStripeIsHidden: Bool
                switch neighbors.top {
                case .sameSection(false):
                    topStripeIsHidden = true
                default:
                    hasTopCorners = true
                    topStripeIsHidden = hasCorners
                }
                let bottomStripeInset: CGFloat
                let bottomStripeOffset: CGFloat
                let bottomStripeIsHidden: Bool
                switch neighbors.bottom {
                case .sameSection(false):
                    bottomStripeInset = leftInset
                    bottomStripeOffset = -separatorHeight
                    bottomStripeIsHidden = false
                default:
                    bottomStripeInset = 0.0
                    bottomStripeOffset = 0.0
                    hasBottomCorners = true
                    bottomStripeIsHidden = hasCorners
                }
                strongSelf.updateRevealOptionsSeparatorNodes(top: strongSelf.topStripeNode, bottom: strongSelf.bottomStripeNode, topIsHidden: topStripeIsHidden, bottomIsHidden: bottomStripeIsHidden, topHiddenByPreviousRevealOptions: neighbors.topHasActiveRevealOptions, bottomHiddenByNextRevealOptions: neighbors.bottomHasActiveRevealOptions)

                strongSelf.maskNode.image = hasCorners ? PresentationResourcesItemList.cornersImage(item.theme, top: hasTopCorners, bottom: hasBottomCorners, glass: item.systemStyle == .glass) : nil
                strongSelf.backgroundNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: params.width, height: contentSize.height + min(insets.top, separatorHeight) + min(insets.bottom, separatorHeight)))
                strongSelf.maskNode.frame = strongSelf.backgroundNode.frame.inset(by: UIEdgeInsets(top: 0.0, left: params.leftInset, bottom: 0.0, right: params.rightInset))
                transition.updateFrame(node: strongSelf.topStripeNode, frame: CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: layoutSize.width, height: separatorHeight)))
                transition.updateFrame(node: strongSelf.bottomStripeNode, frame: CGRect(origin: CGPoint(x: bottomStripeInset, y: contentSize.height + bottomStripeOffset), size: CGSize(width: layoutSize.width - bottomStripeInset - params.rightInset - separatorRightInset, height: separatorHeight)))

                // The thumbnail: the export's own first-frame preview, or a sticker glyph until there is one.
                if strongSelf.loadedThumbnailPath != item.thumbnailPath || updatedTheme != nil {
                    strongSelf.loadedThumbnailPath = item.thumbnailPath
                    if let path = item.thumbnailPath, let image = UIImage(contentsOfFile: path) {
                        strongSelf.thumbnailNode.image = image
                        strongSelf.thumbnailNode.contentMode = .scaleAspectFit
                    } else {
                        strongSelf.thumbnailNode.image = generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Sticker"), color: item.theme.list.itemSecondaryTextColor)
                        strongSelf.thumbnailNode.contentMode = .center
                    }
                }

                strongSelf.layoutContent(item: item, params: params, contentHeight: contentSize.height, verticalInset: verticalInset, titleSize: titleLayout.size, statusSize: statusLayout.size, progress: progress, revealOffset: revealOffset, transition: transition)

                if let trailingIconName {
                    strongSelf.trailingButtonNode.isHidden = false
                    strongSelf.trailingButtonNode.setImage(generateTintedImage(image: UIImage(bundleImageName: trailingIconName), color: item.theme.list.itemAccentColor), for: [])
                    strongSelf.trailingButtonNode.accessibilityLabel = trailingIconName.hasSuffix("Reload") ? patchgramLocalized("Retry") : patchgramLocalized("Cancel")
                } else {
                    strongSelf.trailingButtonNode.isHidden = true
                }

                strongSelf.activateArea.frame = CGRect(origin: CGPoint(x: params.leftInset, y: 0.0), size: CGSize(width: params.width - params.leftInset - params.rightInset - (trailingIconName != nil ? trailingSlotWidth : 0.0), height: contentSize.height))

                strongSelf.updateRevealOptionsHighlightedBackgroundFrame(strongSelf.highlightedBackgroundNode, frame: strongSelf.maskNode.image != nil ? strongSelf.maskNode.frame : CGRect(origin: CGPoint(x: 0.0, y: -UIScreenPixel), size: CGSize(width: params.width, height: contentSize.height + UIScreenPixel + UIScreenPixel)), transition: transition)
                strongSelf.updateLayout(size: contentSize, leftInset: params.leftInset, rightInset: params.rightInset)
                strongSelf.setRevealOptions((left: [], right: revealOptions))
                strongSelf.setRevealOptionsOpened(item.revealed, animated: animated)
            })
        }
    }

    private func layoutContent(item: PatchgramStickerDownloadItem, params: ListViewItemLayoutParams, contentHeight: CGFloat, verticalInset: CGFloat, titleSize: CGSize, statusSize: CGSize, progress: CGFloat?, revealOffset: CGFloat, transition: ContainedViewLayoutTransition) {
        let leftInset = thumbnailSlotWidth + params.leftInset
        transition.updateFrame(node: self.thumbnailNode, frame: CGRect(origin: CGPoint(x: params.leftInset + revealOffset + floor((thumbnailSlotWidth - thumbnailSize.width) / 2.0), y: floor((contentHeight - thumbnailSize.height) / 2.0)), size: thumbnailSize))

        let hasProgress = progress != nil
        let titleY: CGFloat = (hasProgress ? 8.0 : 12.0) + verticalInset
        transition.updateFrame(node: self.titleNode, frame: CGRect(origin: CGPoint(x: leftInset + revealOffset, y: titleY), size: titleSize))
        transition.updateFrame(node: self.statusNode, frame: CGRect(origin: CGPoint(x: leftInset + revealOffset, y: titleY + 25.0), size: statusSize))

        let trailingWidth: CGFloat = self.trailingButtonNode.isHidden ? 16.0 : trailingSlotWidth
        let barWidth = max(0.0, params.width - params.rightInset - trailingWidth - leftInset)
        self.progressTrackNode.isHidden = !hasProgress
        if let progress {
            let trackFrame = CGRect(origin: CGPoint(x: leftInset + revealOffset, y: titleY + 25.0 + statusSize.height + 6.0), size: CGSize(width: barWidth, height: 3.0))
            transition.updateFrame(node: self.progressTrackNode, frame: trackFrame)
            // A sliver from the start, so a job that is preparing still reads as under way.
            let fraction = max(0.02, min(1.0, progress))
            transition.updateFrame(node: self.progressFillNode, frame: CGRect(origin: CGPoint(), size: CGSize(width: floor(barWidth * fraction), height: 3.0)))
        }

        transition.updateFrame(node: self.trailingButtonNode, frame: CGRect(origin: CGPoint(x: params.width - params.rightInset - trailingSlotWidth + revealOffset, y: 0.0), size: CGSize(width: trailingSlotWidth, height: contentHeight)))
    }

    override func setHighlighted(_ highlighted: Bool, at point: CGPoint, animated: Bool) {
        super.setHighlighted(highlighted, at: point, animated: animated)
        self.isHighlighted = highlighted
        self.updateRevealOptionsHighlightedBackgroundNode(self.highlightedBackgroundNode, isHighlighted: self.isHighlighted || self.isRevealOptionsActive, transition: (animated && !highlighted) ? .animated(duration: 0.4, curve: .easeInOut) : .immediate, aboveNodes: [self.bottomStripeNode, self.topStripeNode, self.backgroundNode])
    }

    override func animateInsertion(_ currentTimestamp: Double, duration: Double, options: ListViewItemAnimationOptions) {
        self.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.4)
    }

    override func animateRemoved(_ currentTimestamp: Double, duration: Double) {
        self.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false)
    }

    override func updateRevealOffset(offset: CGFloat, transition: ContainedViewLayoutTransition) {
        super.updateRevealOffset(offset: offset, transition: transition)
        guard let params = self.layoutParams, let item = self.item else {
            return
        }
        var progress: CGFloat?
        if case let .running(value, _) = item.status {
            progress = value
        }
        let verticalInset: CGFloat = item.systemStyle == .glass ? 4.0 : 0.0
        self.layoutContent(item: item, params: params, contentHeight: self.contentSize.height, verticalInset: verticalInset, titleSize: self.titleNode.bounds.size, statusSize: self.statusNode.bounds.size, progress: progress, revealOffset: offset, transition: transition)
    }

    override func revealOptionsActiveStateUpdated(isActive: Bool, transition: ContainedViewLayoutTransition) {
        super.revealOptionsActiveStateUpdated(isActive: isActive, transition: transition)
        self.updateRevealOptionsHighlightedBackgroundNode(self.highlightedBackgroundNode, isHighlighted: self.isHighlighted || self.isRevealOptionsActive, transition: transition, aboveNodes: [self.bottomStripeNode, self.topStripeNode, self.backgroundNode])
    }

    override func revealOptionsInteractivelyOpened() {
        if let item = self.item {
            item.setIdWithRevealedOptions(item.id, nil)
        }
    }

    override func revealOptionsInteractivelyClosed() {
        if let item = self.item {
            item.setIdWithRevealedOptions(nil, item.id)
        }
    }

    override func revealOptionSelected(_ option: ItemListRevealOption, animated: Bool) {
        self.setRevealOptionsOpened(false, animated: true)
        self.revealOptionsInteractivelyClosed()
        self.item?.deleteAction()
    }

    @objc private func trailingButtonPressed() {
        self.item?.trailingAction()
    }
}
