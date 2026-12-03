import Foundation
import UIKit
import Display
import AsyncDisplayKit
import ContextUI
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import ItemListUI
import PresentationDataUtils
import AccountContext
import ComponentFlow
import EmojiStatusComponent
import PatchgramDesignCore
import PatchgramSounds

// One soundpad sound in the settings list: the assigned custom (premium) emoji on the left, the
// title, the duration underneath, and swipe-to-reveal Edit / Delete — the chat-list gesture, as
// asked. In list-edit mode the swipe options give way to a drag grip on the right for reordering.
// Adapted from ProxySettingsServerItem, which is the canonical blocks-style
// ItemListRevealOptionsItemNode row.


struct PatchgramSoundpadSoundItemEditing: Equatable {
    let editing: Bool
    let revealed: Bool
}

final class PatchgramSoundpadSoundItem: ListViewItem, ItemListItem, ItemListRevealOptionsStatefulItem {
    let context: AccountContext
    let theme: PresentationTheme
    let systemStyle: ItemListSystemStyle
    let sound: PatchgramSoundpadSound
    let editing: PatchgramSoundpadSoundItemEditing
    let sectionId: ItemListSectionId
    let action: () -> Void
    let contextAction: (PatchgramSoundpadSound, ContextExtractedContentContainingNode, ContextGesture?) -> Void
    /// Whether this sound is the one currently being previewed — the button on the right is a stop
    /// while it is, and a play otherwise.
    let isPlaying: Bool
    let togglePlayback: (PatchgramSoundpadSound) -> Void
    let removeAction: (PatchgramSoundpadSound) -> Void
    let setSoundIdWithRevealedOptions: (String?, String?) -> Void

    var hasActiveRevealOptions: Bool {
        return self.editing.revealed
    }

    init(context: AccountContext, theme: PresentationTheme, systemStyle: ItemListSystemStyle = .legacy, sound: PatchgramSoundpadSound, editing: PatchgramSoundpadSoundItemEditing, sectionId: ItemListSectionId, action: @escaping () -> Void, contextAction: @escaping (PatchgramSoundpadSound, ContextExtractedContentContainingNode, ContextGesture?) -> Void, isPlaying: Bool, togglePlayback: @escaping (PatchgramSoundpadSound) -> Void, removeAction: @escaping (PatchgramSoundpadSound) -> Void, setSoundIdWithRevealedOptions: @escaping (String?, String?) -> Void) {
        self.context = context
        self.theme = theme
        self.systemStyle = systemStyle.patchgramResolved
        self.sound = sound
        self.editing = editing
        self.sectionId = sectionId
        self.action = action
        self.contextAction = contextAction
        self.isPlaying = isPlaying
        self.togglePlayback = togglePlayback
        self.removeAction = removeAction
        self.setSoundIdWithRevealedOptions = setSoundIdWithRevealedOptions
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = PatchgramSoundpadSoundItemNode()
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
            if let nodeValue = node() as? PatchgramSoundpadSoundItemNode {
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
private let emojiSlotWidth: CGFloat = 52.0
private let emojiSize = CGSize(width: 30.0, height: 30.0)

private final class PatchgramSoundpadSoundItemNode: ItemListRevealOptionsItemNode {
    private let backgroundNode: ASDisplayNode
    private let topStripeNode: ASDisplayNode
    private let bottomStripeNode: ASDisplayNode
    private let highlightedBackgroundNode: ASDisplayNode
    private let maskNode: ASImageNode

    // Patchgram: the long-press menu lifts the row itself over a dimmed background, so what is
    // being acted on is visible above the actions. That needs the row's content to live inside an
    // extracted container rather than directly on the node.
    private let containerNode: ContextControllerSourceNode
    private let contextSourceNode: ContextExtractedContentContainingNode
    private let patchgramExtractedBackgroundNode: ASImageNode

    private let titleNode: TextNode
    private let statusNode: TextNode
    // Hosts either the EmojiStatusComponent (a custom emoji was assigned) or a plain glyph.
    private let playbackButtonNode: HighlightableButtonNode
    private let emojiContainerNode: ASDisplayNode
    private var emojiHostView: ComponentHostView<Empty>?
    private let fallbackGlyphNode: ImmediateTextNode

    private let activateArea: AccessibilityAreaNode

    private var reorderControlNode: ItemListEditableReorderControlNode?

    private var item: PatchgramSoundpadSoundItem?
    private var layoutParams: ListViewItemLayoutParams?
    private var isHighlighted = false

    init() {
        self.backgroundNode = ASDisplayNode()
        self.backgroundNode.isLayerBacked = true

        self.topStripeNode = ASDisplayNode()
        self.topStripeNode.isLayerBacked = true

        self.bottomStripeNode = ASDisplayNode()
        self.bottomStripeNode.isLayerBacked = true

        self.maskNode = ASImageNode()
        self.maskNode.isUserInteractionEnabled = false

        self.titleNode = TextNode()
        self.titleNode.isUserInteractionEnabled = false
        self.titleNode.contentMode = .left
        self.titleNode.contentsScale = UIScreen.main.scale

        self.statusNode = TextNode()
        self.statusNode.isUserInteractionEnabled = false
        self.statusNode.contentMode = .left
        self.statusNode.contentsScale = UIScreen.main.scale

        self.emojiContainerNode = ASDisplayNode()
        self.emojiContainerNode.isUserInteractionEnabled = false

        self.fallbackGlyphNode = ImmediateTextNode()
        self.fallbackGlyphNode.isUserInteractionEnabled = false

        self.activateArea = AccessibilityAreaNode()

        self.highlightedBackgroundNode = ASDisplayNode()
        self.highlightedBackgroundNode.isLayerBacked = true

        self.playbackButtonNode = HighlightableButtonNode()
        self.containerNode = ContextControllerSourceNode()
        self.contextSourceNode = ContextExtractedContentContainingNode()
        self.patchgramExtractedBackgroundNode = ASImageNode()
        self.patchgramExtractedBackgroundNode.displaysAsynchronously = false
        self.patchgramExtractedBackgroundNode.alpha = 0.0

        super.init(layerBacked: false, rotated: false, seeThrough: false)

        self.addSubnode(self.containerNode)
        self.containerNode.addSubnode(self.contextSourceNode)
        self.contextSourceNode.contentNode.addSubnode(self.patchgramExtractedBackgroundNode)
        self.contextSourceNode.contentNode.addSubnode(self.titleNode)
        self.contextSourceNode.contentNode.addSubnode(self.statusNode)
        self.contextSourceNode.contentNode.addSubnode(self.emojiContainerNode)
        self.contextSourceNode.contentNode.addSubnode(self.playbackButtonNode)
        self.addSubnode(self.activateArea)

        self.containerNode.activated = { [weak self] gesture, _ in
            guard let self, let item = self.item else {
                gesture.cancel()
                return
            }
            // The drag grip owns the row while the list is being reordered.
            if item.editing.editing {
                gesture.cancel()
                return
            }
            item.contextAction(item.sound, self.contextSourceNode, gesture)
        }

        // Lifted out of the list, the row needs a card of its own to sit on; back in place it must
        // leave the list's own background alone.
        self.contextSourceNode.willUpdateIsExtractedToContextPreview = { [weak self] isExtracted, transition in
            guard let self, let item = self.item else {
                return
            }
            if isExtracted {
                self.patchgramExtractedBackgroundNode.image = generateStretchableFilledCircleImage(diameter: 28.0, color: item.theme.list.itemBlocksBackgroundColor)
            }
            transition.updateAlpha(node: self.patchgramExtractedBackgroundNode, alpha: isExtracted ? 1.0 : 0.0, completion: { [weak self] _ in
                if !isExtracted {
                    self?.patchgramExtractedBackgroundNode.image = nil
                }
            })
        }

        self.playbackButtonNode.addTarget(self, action: #selector(self.playbackButtonPressed), forControlEvents: .touchUpInside)

        self.activateArea.activate = { [weak self] in
            self?.item?.action()
            return true
        }
    }

    func asyncLayout() -> (_ item: PatchgramSoundpadSoundItem, _ params: ListViewItemLayoutParams, _ neighbors: ItemListNeighbors) -> (ListViewItemNodeLayout, (Bool) -> Void) {
        let makeTitleLayout = TextNode.asyncLayout(self.titleNode)
        let makeStatusLayout = TextNode.asyncLayout(self.statusNode)
        let reorderControlLayout = ItemListEditableReorderControlNode.asyncLayout(self.reorderControlNode)

        let currentItem = self.item

        return { item, params, neighbors in
            var updatedTheme: PresentationTheme?
            if currentItem?.theme !== item.theme {
                updatedTheme = item.theme
            }

            // Everything a sound can have done to it now lives in the menu a long press opens, so
            // the row offers no swipe at all. The list's edit mode still owns the drag grip.
            let revealOptions: [ItemListRevealOption] = []

            var reorderControlSizeAndApply: (CGFloat, (CGFloat, Bool, ContainedViewLayoutTransition) -> ItemListEditableReorderControlNode)?
            var reorderInset: CGFloat = 0.0
            if item.editing.editing {
                let reorderSizeAndApply = reorderControlLayout(item.theme)
                reorderControlSizeAndApply = reorderSizeAndApply
                reorderInset = reorderSizeAndApply.0
            }

            // A hidden sound stays listed but reads as switched off.
            let isHidden = item.sound.hidden == true
            let titleAttributedString = NSAttributedString(string: item.sound.title, font: titleFont, textColor: isHidden ? item.theme.list.itemSecondaryTextColor : item.theme.list.itemPrimaryTextColor)
            let durationValue = max(1, Int(item.sound.duration.rounded()))
            var statusString = String(format: "%d:%02d", durationValue / 60, durationValue % 60)
            if isHidden {
                statusString += " · \(patchgramLocalized("hidden"))"
            }
            let statusAttributedString = NSAttributedString(string: statusString, font: statusFont, textColor: item.theme.list.itemSecondaryTextColor)

            let leftInset: CGFloat = emojiSlotWidth + params.leftInset
            // The right-hand slot is occupied either way — the drag grip while reordering, the
            // playback button otherwise — so the text has to give up the same width in both states.
            // Reserving it only for the grip is what let a long title run under the play button.
            let trailingControlWidth: CGFloat = item.editing.editing ? reorderInset : 40.0
            let rightInset: CGFloat = params.rightInset + max(16.0, trailingControlWidth)

            let (titleLayout, titleApply) = makeTitleLayout(TextNodeLayoutArguments(attributedString: titleAttributedString, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: params.width - leftInset - 12.0 - rightInset, height: CGFloat.greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
            let (statusLayout, statusApply) = makeStatusLayout(TextNodeLayoutArguments(attributedString: statusAttributedString, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: params.width - leftInset - 8.0 - rightInset, height: CGFloat.greatestFiniteMagnitude), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))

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

                strongSelf.activateArea.accessibilityLabel = "\(item.sound.title), \(statusString)"

                if let _ = updatedTheme {
                    strongSelf.topStripeNode.backgroundColor = item.theme.list.itemBlocksSeparatorColor
                    strongSelf.bottomStripeNode.backgroundColor = item.theme.list.itemBlocksSeparatorColor
                    strongSelf.backgroundNode.backgroundColor = item.theme.list.itemBlocksBackgroundColor
                    strongSelf.highlightedBackgroundNode.backgroundColor = item.theme.list.itemHighlightedBackgroundColor
                }

                let revealOffset = strongSelf.revealOffset

                let transition: ContainedViewLayoutTransition
                if animated {
                    transition = ContainedViewLayoutTransition.animated(duration: 0.4, curve: .spring)
                } else {
                    transition = .immediate
                }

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

                transition.updateFrame(node: strongSelf.titleNode, frame: CGRect(origin: CGPoint(x: leftInset + revealOffset, y: 12.0 + verticalInset), size: titleLayout.size))
                transition.updateFrame(node: strongSelf.statusNode, frame: CGRect(origin: CGPoint(x: leftInset + revealOffset, y: 37.0 + verticalInset), size: statusLayout.size))

                let emojiFrame = CGRect(origin: CGPoint(x: params.leftInset + revealOffset + floor((emojiSlotWidth - emojiSize.width) / 2.0), y: floor((layout.contentSize.height - emojiSize.height) / 2.0)), size: emojiSize)
                transition.updateFrame(node: strongSelf.emojiContainerNode, frame: emojiFrame)
                transition.updateAlpha(node: strongSelf.emojiContainerNode, alpha: isHidden ? 0.4 : 1.0)
                strongSelf.updateEmoji(item: item)

                if let reorderControlSizeAndApply = reorderControlSizeAndApply {
                    if strongSelf.reorderControlNode == nil {
                        let reorderControlNode = reorderControlSizeAndApply.1(layout.contentSize.height, false, .immediate)
                        strongSelf.reorderControlNode = reorderControlNode
                        strongSelf.addSubnode(reorderControlNode)
                        reorderControlNode.alpha = 0.0
                        transition.updateAlpha(node: reorderControlNode, alpha: 1.0)
                    }
                    let reorderControlFrame = CGRect(origin: CGPoint(x: params.width + revealOffset - params.rightInset - reorderControlSizeAndApply.0, y: 0.0), size: CGSize(width: reorderControlSizeAndApply.0, height: layout.contentSize.height))
                    strongSelf.reorderControlNode?.frame = reorderControlFrame
                } else if let reorderControlNode = strongSelf.reorderControlNode {
                    strongSelf.reorderControlNode = nil
                    transition.updateAlpha(node: reorderControlNode, alpha: 0.0, completion: { [weak reorderControlNode] _ in
                        reorderControlNode?.removeFromSupernode()
                    })
                }

                // The same slot the drag grip uses while reordering — 40 points wide, icon against
                // its leading edge — so the control does not move when edit mode is turned on; only
                // which control it is changes. The two are never shown together.
                let playbackSlotWidth: CGFloat = 40.0
                let playbackIconSide: CGFloat = 22.0
                strongSelf.playbackButtonNode.isHidden = item.editing.editing
                if !item.editing.editing {
                    let iconName = item.isPlaying ? "Chat/Context Menu/Pause" : "Chat/Context Menu/Play"
                    let tintColor = item.theme.list.itemAccentColor
                    let icon = generateImage(CGSize(width: playbackIconSide, height: playbackIconSide), rotatedContext: { size, context in
                        context.clear(CGRect(origin: CGPoint(), size: size))
                        guard let cgImage = UIImage(bundleImageName: iconName)?.cgImage else {
                            return
                        }
                        context.translateBy(x: 0.0, y: size.height)
                        context.scaleBy(x: 1.0, y: -1.0)
                        context.clip(to: CGRect(origin: CGPoint(), size: size), mask: cgImage)
                        context.setFillColor(tintColor.cgColor)
                        context.fill(CGRect(origin: CGPoint(), size: size))
                    })
                    strongSelf.playbackButtonNode.setImage(icon, for: [])
                    strongSelf.playbackButtonNode.contentHorizontalAlignment = .left
                    strongSelf.playbackButtonNode.frame = CGRect(origin: CGPoint(x: params.width + revealOffset - params.rightInset - playbackSlotWidth, y: 0.0), size: CGSize(width: playbackSlotWidth, height: layout.contentSize.height))
                }

                let containerFrame = CGRect(origin: CGPoint(), size: layout.contentSize)
                strongSelf.containerNode.frame = containerFrame
                strongSelf.contextSourceNode.frame = containerFrame
                strongSelf.contextSourceNode.contentNode.frame = containerFrame
                // What the menu lifts: the row's content, without the list separators above and
                // below it.
                strongSelf.contextSourceNode.contentRect = CGRect(origin: CGPoint(x: params.leftInset, y: 0.0), size: CGSize(width: params.width - params.leftInset - params.rightInset, height: layout.contentSize.height))
                strongSelf.patchgramExtractedBackgroundNode.frame = strongSelf.contextSourceNode.contentRect

                strongSelf.activateArea.frame = CGRect(origin: CGPoint(x: leftInset + revealOffset, y: 0.0), size: CGSize(width: params.width - params.rightInset - (leftInset + revealOffset), height: layout.contentSize.height))

                strongSelf.updateRevealOptionsHighlightedBackgroundFrame(strongSelf.highlightedBackgroundNode, frame: strongSelf.maskNode.supernode != nil && strongSelf.maskNode.image != nil ? strongSelf.maskNode.frame : CGRect(origin: CGPoint(x: 0.0, y: -UIScreenPixel), size: CGSize(width: params.width, height: contentSize.height + UIScreenPixel + UIScreenPixel)), transition: transition)

                strongSelf.updateLayout(size: layout.contentSize, leftInset: params.leftInset, rightInset: params.rightInset)

                strongSelf.setRevealOptions((left: [], right: revealOptions))
                strongSelf.setRevealOptionsOpened(item.editing.revealed, animated: animated)
            })
        }
    }

    // Runs on the main thread from apply. A custom emoji renders through EmojiStatusComponent (the
    // way My Badges draws its chips); without one, a plain note glyph.
    private func updateEmoji(item: PatchgramSoundpadSoundItem) {
        if let emojiFileId = item.sound.emojiFileId {
            self.fallbackGlyphNode.removeFromSupernode()
            let hostView: ComponentHostView<Empty>
            if let current = self.emojiHostView {
                hostView = current
            } else {
                hostView = ComponentHostView<Empty>()
                self.emojiHostView = hostView
                self.emojiContainerNode.view.addSubview(hostView)
            }
            let content: EmojiStatusComponent.Content = .animation(
                content: .customEmoji(fileId: emojiFileId),
                size: CGSize(width: 40.0, height: 40.0),
                placeholderColor: item.theme.list.mediaPlaceholderColor,
                themeColor: item.theme.list.itemAccentColor,
                loopMode: .count(2)
            )
            let size = hostView.update(
                transition: .immediate,
                component: AnyComponent(EmojiStatusComponent(
                    context: item.context,
                    animationCache: item.context.animationCache,
                    animationRenderer: item.context.animationRenderer,
                    content: content,
                    isVisibleForAnimations: true,
                    action: nil
                )),
                environment: {},
                containerSize: emojiSize
            )
            hostView.frame = CGRect(origin: CGPoint(x: floor((emojiSize.width - size.width) / 2.0), y: floor((emojiSize.height - size.height) / 2.0)), size: size)
        } else {
            self.emojiHostView?.removeFromSuperview()
            self.emojiHostView = nil
            self.fallbackGlyphNode.attributedText = NSAttributedString(string: "🎵", font: Font.regular(24.0), textColor: item.theme.list.itemPrimaryTextColor)
            let size = self.fallbackGlyphNode.updateLayout(emojiSize)
            self.fallbackGlyphNode.frame = CGRect(origin: CGPoint(x: floor((emojiSize.width - size.width) / 2.0), y: floor((emojiSize.height - size.height) / 2.0)), size: size)
            if self.fallbackGlyphNode.supernode == nil {
                self.emojiContainerNode.addSubnode(self.fallbackGlyphNode)
            }
        }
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

        guard let params = self.layoutParams else {
            return
        }

        let leftInset: CGFloat = emojiSlotWidth + params.leftInset

        transition.updateFrame(node: self.titleNode, frame: CGRect(origin: CGPoint(x: leftInset + offset, y: self.titleNode.frame.minY), size: self.titleNode.bounds.size))
        transition.updateFrame(node: self.statusNode, frame: CGRect(origin: CGPoint(x: leftInset + offset, y: self.statusNode.frame.minY), size: self.statusNode.bounds.size))

        var emojiFrame = self.emojiContainerNode.frame
        emojiFrame.origin.x = params.leftInset + offset + floor((emojiSlotWidth - emojiFrame.width) / 2.0)
        transition.updateFrame(node: self.emojiContainerNode, frame: emojiFrame)
    }

    override func revealOptionsActiveStateUpdated(isActive: Bool, transition: ContainedViewLayoutTransition) {
        super.revealOptionsActiveStateUpdated(isActive: isActive, transition: transition)

        self.updateRevealOptionsHighlightedBackgroundNode(self.highlightedBackgroundNode, isHighlighted: self.isHighlighted || self.isRevealOptionsActive, transition: transition, aboveNodes: [self.bottomStripeNode, self.topStripeNode, self.backgroundNode])
    }

    override func revealOptionsInteractivelyOpened() {
        if let item = self.item {
            item.setSoundIdWithRevealedOptions(item.sound.id, nil)
        }
    }

    override func revealOptionsInteractivelyClosed() {
        if let item = self.item {
            item.setSoundIdWithRevealedOptions(nil, item.sound.id)
        }
    }

    @objc private func playbackButtonPressed() {
        if let item = self.item {
            item.togglePlayback(item.sound)
        }
    }

    override func isReorderable(at point: CGPoint) -> Bool {
        if let reorderControlNode = self.reorderControlNode, reorderControlNode.frame.contains(point), !self.isDisplayingRevealedOptions {
            return true
        }
        return false
    }
}
