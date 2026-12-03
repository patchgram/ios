import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import StickerResources
import AnimatedStickerNode
import TelegramAnimatedStickerNode
import ChatMessageBubbleContentNode
import ChatMessageItemCommon

/// Matches the standalone sticker renderer's size and secret-chat validation rules.
public func captionedStickerFile(in message: EngineRawMessage) -> TelegramMediaFile? {
    guard !message.text.isEmpty else {
        return nil
    }
    for media in message.media {
        guard let file = media as? TelegramMediaFile else {
            continue
        }
        if file.isVideoSticker {
            return file
        }
        if file.isAnimatedSticker, let size = file.size, size > 0 && size <= 128 * 1024 {
            if message.id.peerId.namespace != Namespaces.Peer.SecretChat {
                return file
            }
            guard file.fileId.namespace == Namespaces.Media.CloudFile else {
                return nil
            }
            let isValidated = file.attributes.contains { attribute in
                if case .hintIsValidated = attribute { return true }
                return false
            }
            for attribute in file.attributes {
                if case let .Sticker(_, packReference, _) = attribute {
                    if case .name = packReference { return file }
                    return isValidated ? file : nil
                }
            }
            return nil
        }
        if file.isSticker, let size = file.size, size > 0 && size <= 512 * 1024 {
            return file
        }
        return nil
    }
    return nil
}

/// A transparent sticker above the ordinary caption bubble. Text, entities, status and
/// reactions remain owned by the existing bubble content nodes.
final class ChatMessageCaptionedStickerContentNode: ChatMessageBubbleContentNode {
    private let captionMask = SimpleLayer()
    private let captionShape = CAShapeLayer()
    private let backdropCaptionMask = CAShapeLayer()
    private let imageNode = TransformImageNode()
    private var animationNode: DefaultAnimatedStickerNodeImpl?
    private var file: TelegramMediaFile?
    private let fetchDisposable = MetaDisposable()

    required public init() {
        super.init()
        self.captionShape.fillColor = UIColor.white.cgColor
        self.backdropCaptionMask.fillColor = UIColor.white.cgColor
        self.captionMask.addSublayer(self.captionShape)
        self.imageNode.isUserInteractionEnabled = false
        self.addSubnode(self.imageNode)
    }

    deinit {
        self.fetchDisposable.dispose()
        self.clearCaptionMasks()
    }

    private func clearCaptionMasks() {
        if self.bubbleBackgroundNode?.layer.mask === self.captionMask {
            self.bubbleBackgroundNode?.layer.mask = nil
        }
        if self.bubbleBackdropNode?.contentClippingMask === self.backdropCaptionMask {
            self.bubbleBackdropNode?.contentClippingMask = nil
            self.bubbleBackdropNode?.updateMessageGlassGeometry(cornerRadius: self.item?.presentationData.chatBubbleCorners.mainRadius ?? 16.0)
        }
    }

    override func animateRemovalFromBubble(_ duration: Double, completion: @escaping () -> Void) {
        self.clearCaptionMasks()
        super.animateRemovalFromBubble(duration, completion: completion)
    }

    override var visibility: ListViewItemNodeVisibility {
        didSet {
            self.updateAnimationVisibility()
        }
    }

    private func updateAnimationVisibility() {
        if case .visible = self.visibility {
            self.animationNode?.visibility = true
        } else {
            self.animationNode?.visibility = false
        }
    }

    override func asyncLayoutContent() -> (_ item: ChatMessageBubbleContentItem, _ layoutConstants: ChatMessageItemLayoutConstants, _ preparePosition: ChatMessageBubblePreparePosition, _ messageSelection: Bool?, _ constrainedSize: CGSize, _ avatarInset: CGFloat) -> (ChatMessageBubbleContentProperties, CGSize?, CGFloat, (CGSize, ChatMessageBubbleContentPosition) -> (CGFloat, (CGFloat) -> (CGSize, (ListViewItemUpdateAnimation, Bool, ListViewItemApply?) -> Void))) {
        let imageLayout = self.imageNode.asyncLayout()
        return { item, _, _, _, constrainedSize, _ in
            let file = captionedStickerFile(in: item.message)
            let dimensions = file?.dimensions?.cgSize ?? CGSize(width: 512.0, height: 512.0)
            let limit = min(180.0, constrainedSize.width)
            let size = dimensions.aspectFitted(CGSize(width: limit, height: limit))
            let imageApply = imageLayout(TransformImageArguments(corners: ImageCorners(), imageSize: size, boundingSize: size, intrinsicInsets: .zero))
            let properties = ChatMessageBubbleContentProperties(hidesSimpleAuthorHeader: false, headerSpacing: 17.0, hidesBackground: .never, forceFullCorners: false, forceAlignment: .none)
            return (properties, nil, constrainedSize.width, { _, _ in
                return (size.width, { boundingWidth in
                    return (CGSize(width: boundingWidth, height: size.height + 4.0), { [weak self] animation, synchronousLoads, _ in
                        guard let self, let file else {
                            return
                        }
                        self.item = item
                        imageApply()
                        let incoming = item.message.effectivelyIncoming(item.context.account.peerId)
                        let frame = CGRect(origin: CGPoint(x: incoming ? 0.0 : boundingWidth - size.width, y: 0.0), size: size)
                        animation.animator.updateFrame(layer: self.imageNode.layer, frame: frame, completion: nil)
                        if self.file != file {
                            self.file = file
                            self.animationNode?.removeFromSupernode()
                            self.animationNode = nil
                            self.imageNode.isHidden = false
                            let isAnimated = file.isVideoSticker || (file.isAnimatedSticker && (file.size ?? 0) > 0 && (file.size ?? 0) <= 128 * 1024)
                            if isAnimated {
                                let renderSize = dimensions.aspectFitted(CGSize(width: 384.0, height: 384.0))
                                self.imageNode.setSignal(chatMessageAnimatedSticker(postbox: item.context.account.postbox, userLocation: .peer(item.message.id.peerId), file: file, small: false, size: renderSize, thumbnail: false, synchronousLoad: synchronousLoads), attemptSynchronously: synchronousLoads)
                                let animationNode = DefaultAnimatedStickerNodeImpl(useMetalCache: false)
                                animationNode.isUserInteractionEnabled = false
                                animationNode.started = { [weak self, weak animationNode] in
                                    guard let self, let animationNode, self.animationNode === animationNode else {
                                        return
                                    }
                                    self.imageNode.isHidden = true
                                }
                                self.animationNode = animationNode
                                self.addSubnode(animationNode)
                                let cachePath = item.context.engine.resources.shortLivedResourceCachePathPrefix(id: EngineMediaResource.Id(file.resource.id))
                                animationNode.setup(source: AnimatedStickerResourceSource(account: item.context.account, resource: file.resource, isVideo: file.isVideoSticker), width: Int(renderSize.width), height: Int(renderSize.height), playbackMode: item.context.sharedContext.energyUsageSettings.loopStickers ? .loop : .once, mode: .direct(cachePathPrefix: cachePath))
                            } else {
                                self.imageNode.setSignal(chatMessageSticker(account: item.context.account, userLocation: .peer(item.message.id.peerId), file: file, small: false, synchronousLoad: synchronousLoads), attemptSynchronously: synchronousLoads)
                            }
                            self.fetchDisposable.set(freeMediaFileInteractiveFetched(account: item.context.account, userLocation: .peer(item.message.id.peerId), fileReference: .message(message: MessageReference(item.message), media: file)).startStrict())
                        }
                        if let animationNode = self.animationNode {
                            animation.animator.updateFrame(layer: animationNode.layer, frame: frame, completion: nil)
                            animationNode.updateLayout(size: size)
                        }
                        self.updateAnimationVisibility()
                    })
                })
            })
        }
    }

    // Called after the parent positions this content, so headers and bubble insets are
    // accounted for in the mask. Reply/forward information keeps its own background.
    func updateCaptionMasks(stickerFrame: CGRect, bubbleSize: CGSize) {
        guard let item = self.item else { return }
        let radius = item.presentationData.chatBubbleCorners.mainRadius
        let incoming = item.message.effectivelyIncoming(item.context.account.peerId)
        // The bubble image reserves six points for its tail. Round the actual body,
        // otherwise its straight edge cuts off the leading rounded corner.
        let bodyX: CGFloat = incoming ? 6.0 : 0.0
        let bodyWidth = max(0.0, bubbleSize.width - 6.0)
        let captionTop = stickerFrame.maxY
        let captionRect = CGRect(x: bodyX, y: captionTop, width: bodyWidth, height: max(0.0, bubbleSize.height - captionTop))
        // headerSpacing includes bottom padding plus a gap before the sticker.
        let headerRect = CGRect(x: bodyX, y: 0.0, width: bodyWidth, height: max(0.0, stickerFrame.minY - 4.0))
        let hasHeader = stickerFrame.minY > 8.0
        let path = UIBezierPath(roundedRect: captionRect, byRoundingCorners: [.topLeft, .topRight], cornerRadii: CGSize(width: radius, height: radius))
        // Preserve the normal bubble's tail and bottom corners beneath the new top.
        path.append(UIBezierPath(rect: CGRect(x: 0.0, y: min(captionRect.maxY, captionTop + radius), width: bubbleSize.width, height: max(0.0, captionRect.height - radius))))
        if hasHeader {
            path.append(UIBezierPath(roundedRect: headerRect, cornerRadius: radius))
        }
        // Clip the shared bubble fill and inner wallpaper content; the backdrop's
        // UIView-owned outer mask remains untouched during extraction/removal.
        self.captionMask.frame = CGRect(origin: .zero, size: bubbleSize)
        self.captionShape.frame = self.captionMask.bounds
        self.captionShape.path = path.cgPath
        self.bubbleBackgroundNode?.layer.mask = self.captionMask
        self.backdropCaptionMask.frame = self.captionMask.bounds
        self.backdropCaptionMask.path = path.cgPath
        self.bubbleBackdropNode?.contentClippingMask = self.backdropCaptionMask
        // Keep header and caption as independent native glass surfaces. A clipped full-height
        // surface still refracts through the transparent sticker gap and has no rounded rim here.
        self.bubbleBackdropNode?.updateMessageGlassGeometry(cornerRadius: radius, regions: hasHeader ? [headerRect, captionRect] : [captionRect])
    }

    override func tapActionAtPoint(_ point: CGPoint, gesture: TapLongTapOrDoubleTapGesture, isEstimating: Bool) -> ChatMessageBubbleContentTapAction {
        if case .tap = gesture, self.imageNode.frame.contains(point) {
            return ChatMessageBubbleContentTapAction(content: .openMessage)
        }
        return super.tapActionAtPoint(point, gesture: gesture, isEstimating: isEstimating)
    }
}
