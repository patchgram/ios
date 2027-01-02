import Foundation
import UIKit
import AsyncDisplayKit
import Display
import GlassBackgroundComponent
import PatchgramDesignCore
import TelegramCore
import TelegramPresentationData
import WallpaperBackgroundNode

public enum ChatMessageBackgroundMergeType: Equatable {
    case None, Side, Top(side: Bool), Bottom, Both, Extracted
    
    public init(top: Bool, bottom: Bool, side: Bool) {
        if top && bottom {
            self = .Both
        } else if top {
            self = .Top(side: side)
        } else if bottom {
            if side {
                self = .Side
            } else {
                self = .Bottom
            }
        } else {
            if side {
                self = .Side
            } else {
                self = .None
            }
        }
    }
}

public enum ChatMessageBackgroundType: Equatable {
    case none
    case incoming(ChatMessageBackgroundMergeType)
    case outgoing(ChatMessageBackgroundMergeType)

    public static func ==(lhs: ChatMessageBackgroundType, rhs: ChatMessageBackgroundType) -> Bool {
        switch lhs {
            case .none:
                if case .none = rhs {
                    return true
                } else {
                    return false
                }
            case let .incoming(mergeType):
                if case .incoming(mergeType) = rhs {
                    return true
                } else {
                    return false
                }
            case let .outgoing(mergeType):
                if case .outgoing(mergeType) = rhs {
                    return true
                } else {
                    return false
                }
        }
    }
}

public class ChatMessageBackground: ASDisplayNode {
    public weak var backdropNode: ChatMessageBubbleBackdrop?
        
    public private(set) var type: ChatMessageBackgroundType?
    /// Uses the bubble image for raster exports, whose layer renderer cannot capture native glass.
    public var rendersMessageGlassAsImage: Bool = false {
        didSet {
            guard self.rendersMessageGlassAsImage != oldValue,
                  let type = self.type, let highlighted = self.currentHighlighted,
                  let graphics = self.graphics, let maskMode = self.maskMode,
                  let hasWallpaper = self.hasWallpaper else {
                return
            }
            self.setType(type: type, highlighted: highlighted, graphics: graphics, maskMode: maskMode, hasWallpaper: hasWallpaper, transition: .immediate, backgroundNode: self.backgroundNode)
        }
    }
    private var currentHighlighted: Bool?
    private var messageGlassEnabled = false
    /// Whether the bubble is drawn as native glass. Glass must not be faded in through an opacity
    /// animation: below full opacity it stops sampling its backdrop and shows its flat tint.
    public var drawsMessageGlass: Bool {
        return self.messageGlassEnabled
    }
    private var hasWallpaper: Bool?
    private var graphics: PrincipalThemeEssentialGraphics?
    private var maskMode: Bool?
    private var wallpaperDrawsBubble: Bool?
    private let outlineImageNode: ASImageNode
    private weak var backgroundNode: WallpaperBackgroundNode?
    
    private var imageFrame: CGRect?
    private var imageView: UIImageView?
    private var imageViewImage: UIImage?

    private var tearBands: [BubbleTearBand] = []
    private var tearMaskView: BubbleTearMaskView?
    
    public var customHighlightColor: UIColor? {
        didSet {
            self.imageView?.tintColor = self.customHighlightColor
        }
    }
    
    public var backgroundFrame: CGRect = .zero
    
    public var hasImage: Bool {
        self.imageViewImage != nil
    }
    
    public override init() {
        self.outlineImageNode = ASImageNode()
        self.outlineImageNode.displaysAsynchronously = false
        self.outlineImageNode.displayWithoutProcessing = true
        
        super.init()
                
        self.isUserInteractionEnabled = false
        self.addSubnode(self.outlineImageNode)
    }
    
    override public func didLoad() {
        super.didLoad()
        
        let imageView = UIImageView()
        self.imageView = imageView
        self.view.addSubview(imageView)
        
        imageView.image = self.imageViewImage
        imageView.tintColor = self.customHighlightColor
        
        if let imageFrame = self.imageFrame {
            imageView.frame = imageFrame
        }
    }
    
    public func updateLayout(size: CGSize, transition: ContainedViewLayoutTransition) {
        let imageFrame = CGRect(origin: CGPoint(), size: size).insetBy(dx: -1.0, dy: -1.0)
        self.imageFrame = imageFrame
        if let imageView = self.imageView {
            transition.updateFrame(view: imageView, frame: imageFrame)
        }
        transition.updateFrame(node: self.outlineImageNode, frame: CGRect(origin: CGPoint(), size: size).insetBy(dx: -1.0, dy: -1.0))
        self.updateTearMask(size: size, animation: .None)
    }

    public func updateLayout(size: CGSize, transition: ListViewItemUpdateAnimation) {
        let imageFrame = CGRect(origin: CGPoint(), size: size).insetBy(dx: -1.0, dy: -1.0)
        self.imageFrame = imageFrame
        if let imageView = self.imageView {
            transition.animator.updateFrame(layer: imageView.layer, frame: imageFrame, completion: nil)
        }

        transition.animator.updateFrame(layer: self.outlineImageNode.layer, frame: CGRect(origin: CGPoint(), size: size).insetBy(dx: -1.0, dy: -1.0), completion: nil)
        self.updateTearMask(size: size, animation: transition)
    }

    public func setMaskMode(_ maskMode: Bool) {
        if let type = self.type, let hasWallpaper = self.hasWallpaper, let highlighted = self.currentHighlighted, let graphics = self.graphics, let backgroundNode = self.backgroundNode {
            self.setType(type: type, highlighted: highlighted, graphics: graphics, maskMode: maskMode, hasWallpaper: hasWallpaper, transition: .immediate, backgroundNode: backgroundNode)
        }
    }

    /// Cuts full-width bands out of the bubble. Bands are in this node's own coordinate space and
    /// must already have been through `resolveBubbleTearBands`.
    public func setTearBands(_ bands: [BubbleTearBand], animation: ListViewItemUpdateAnimation) {
        self.tearBands = bands
        self.updateTearMask(size: self.bounds.size, animation: animation)
    }

    /// `size` is passed rather than read from `bounds` because the layout passes above set the
    /// node's own frame afterwards — reading `bounds` here would mask against the previous size.
    private func updateTearMask(size: CGSize, animation: ListViewItemUpdateAnimation) {
        if self.tearBands.isEmpty {
            if let tearMaskView = self.tearMaskView {
                self.tearMaskView = nil
                self.view.mask = nil
                tearMaskView.removeFromSuperview()
            }
            return
        }

        let tearMaskView: BubbleTearMaskView
        if let current = self.tearMaskView {
            tearMaskView = current
        } else if let created = BubbleTearMaskView.make() {
            tearMaskView = created
            self.tearMaskView = created
            self.view.mask = created
        } else {
            // No `luminanceToAlpha` on this build: leave the bubble whole rather than mask it with
            // a surface that cannot punch holes.
            return
        }

        // The image view and the outline node are both inset by -1, and a mask layer clips to its
        // own bounds, so the mask has to cover more than `bounds`.
        let maskFrame = CGRect(origin: CGPoint(), size: size).insetBy(dx: -bubbleTearMaskInset, dy: -bubbleTearMaskInset)
        tearMaskView.frame = maskFrame
        tearMaskView.update(
            bands: self.tearBands.map { $0.offsetBy(dx: -maskFrame.minX, dy: -maskFrame.minY) },
            tailInsets: BubbleTearTailInsets(type: self.type ?? .none),
            animation: animation
        )
    }
    
    public func currentCorners(bubbleCorners: PresentationChatBubbleCorners) -> (topLeftRadius: CGFloat, topRightRadius: CGFloat, bottomLeftRadius: CGFloat, bottomRightRadius: CGFloat, drawTail: Bool)? {
        if !bubbleCorners.bubbleMode {
            // Bubble mode off draws bubbles without a tail (see PrincipalThemeEssentialGraphics).
            guard var corners = self.currentCornersWithTail(bubbleCorners: bubbleCorners) else {
                return nil
            }
            corners.drawTail = false
            return corners
        }
        return self.currentCornersWithTail(bubbleCorners: bubbleCorners)
    }
    
    private func currentCornersWithTail(bubbleCorners: PresentationChatBubbleCorners) -> (topLeftRadius: CGFloat, topRightRadius: CGFloat, bottomLeftRadius: CGFloat, bottomRightRadius: CGFloat, drawTail: Bool)? {
        guard let type = self.type else {
            return nil
        }
        
        let maxRadius = bubbleCorners.mainRadius
        let minRadius = bubbleCorners.auxiliaryRadius
        
        switch type {
        case .none:
            return nil
        case let .incoming(mergeType):
            switch mergeType {
            case .None:
                return messageBubbleArguments(maxCornerRadius: maxRadius, minCornerRadius: minRadius, incoming: true, neighbors: .none)
            case let .Top(side):
                return messageBubbleArguments(maxCornerRadius: maxRadius, minCornerRadius: minRadius, incoming: true, neighbors: .top(side: side))
            case .Bottom:
                return messageBubbleArguments(maxCornerRadius: maxRadius, minCornerRadius: minRadius, incoming: true, neighbors: .bottom)
            case .Both:
                return messageBubbleArguments(maxCornerRadius: maxRadius, minCornerRadius: minRadius, incoming: true, neighbors: .both)
            case .Side:
                return messageBubbleArguments(maxCornerRadius: maxRadius, minCornerRadius: minRadius, incoming: true, neighbors: .side)
            case .Extracted:
                return messageBubbleArguments(maxCornerRadius: maxRadius, minCornerRadius: minRadius, incoming: true, neighbors: .extracted)
            }
        case let .outgoing(mergeType):
            switch mergeType {
            case .None:
                return messageBubbleArguments(maxCornerRadius: maxRadius, minCornerRadius: minRadius, incoming: false, neighbors: .none)
            case let .Top(side):
                return messageBubbleArguments(maxCornerRadius: maxRadius, minCornerRadius: minRadius, incoming: false, neighbors: .top(side: side))
            case .Bottom:
                return messageBubbleArguments(maxCornerRadius: maxRadius, minCornerRadius: minRadius, incoming: false, neighbors: .bottom)
            case .Both:
                return messageBubbleArguments(maxCornerRadius: maxRadius, minCornerRadius: minRadius, incoming: false, neighbors: .both)
            case .Side:
                return messageBubbleArguments(maxCornerRadius: maxRadius, minCornerRadius: minRadius, incoming: false, neighbors: .side)
            case .Extracted:
                return messageBubbleArguments(maxCornerRadius: maxRadius, minCornerRadius: minRadius, incoming: false, neighbors: .extracted)
            }
        }
    }
    
    public func setType(type: ChatMessageBackgroundType, highlighted: Bool, graphics: PrincipalThemeEssentialGraphics, maskMode: Bool, hasWallpaper: Bool, transition: ContainedViewLayoutTransition, backgroundNode: WallpaperBackgroundNode?) {
        let messageGlassEnabled = !self.rendersMessageGlassAsImage && (PatchgramProfileDesign.isEnabled(.message) || (backgroundNode?.previewsMessageGlass == true && !PatchgramDesign.isLegacyDesignEnabled)) && type != .none && !highlighted
        let previousType = self.type
        // The image below follows the wallpaper's `hasBubbleBackground`.
        // `ChatMessageBubbleBackdrop.updateContent` follows the same answer on every pass; this
        // guard (live here, since `self.maskMode` is stored for the glass/raster toggle) must
        // also compare that answer, or a flip leaves the bubble drawn by neither.
        let wallpaperDrawsBubble: Bool
        switch type {
        case .none:
            wallpaperDrawsBubble = false
        case .incoming:
            wallpaperDrawsBubble = backgroundNode?.hasBubbleBackground(for: .incoming) ?? false
        case .outgoing:
            wallpaperDrawsBubble = backgroundNode?.hasBubbleBackground(for: .outgoing) ?? false
        }
        if let currentType = previousType, currentType == type, self.currentHighlighted == highlighted, self.graphics === graphics, backgroundNode === self.backgroundNode, self.maskMode == maskMode, self.hasWallpaper == hasWallpaper, self.messageGlassEnabled == messageGlassEnabled, self.wallpaperDrawsBubble == wallpaperDrawsBubble {
            return
        }
        self.wallpaperDrawsBubble = wallpaperDrawsBubble
        self.messageGlassEnabled = messageGlassEnabled
        self.type = type
        self.currentHighlighted = highlighted
        self.graphics = graphics
        self.backgroundNode = backgroundNode
        self.hasWallpaper = hasWallpaper
        self.maskMode = maskMode
        
        var image: UIImage?
        
        switch type {
        case .none:
            image = nil
        case let .incoming(mergeType):
            if maskMode, let backgroundNode = backgroundNode, backgroundNode.hasBubbleBackground(for: .incoming), !highlighted {
                image = nil
            } else {
                switch mergeType {
                case .None:
                    image = highlighted ? graphics.chatMessageBackgroundIncomingHighlightedImage : graphics.chatMessageBackgroundIncomingImage
                case let .Top(side):
                    if side {
                        image = highlighted ? graphics.chatMessageBackgroundIncomingMergedTopSideHighlightedImage : graphics.chatMessageBackgroundIncomingMergedTopSideImage
                    } else {
                        image = highlighted ? graphics.chatMessageBackgroundIncomingMergedTopHighlightedImage : graphics.chatMessageBackgroundIncomingMergedTopImage
                    }
                case .Bottom:
                    image = highlighted ? graphics.chatMessageBackgroundIncomingMergedBottomHighlightedImage : graphics.chatMessageBackgroundIncomingMergedBottomImage
                case .Both:
                    image = highlighted ? graphics.chatMessageBackgroundIncomingMergedBothHighlightedImage : graphics.chatMessageBackgroundIncomingMergedBothImage
                case .Side:
                    image = highlighted ? graphics.chatMessageBackgroundIncomingMergedSideHighlightedImage : graphics.chatMessageBackgroundIncomingMergedSideImage
                case .Extracted:
                    image = graphics.chatMessageBackgroundIncomingExtractedImage
                }
            }
        case let .outgoing(mergeType):
            if maskMode, let backgroundNode = backgroundNode, backgroundNode.hasBubbleBackground(for: .outgoing), !highlighted {
                image = nil
            } else {
                switch mergeType {
                case .None:
                    image = highlighted ? graphics.chatMessageBackgroundOutgoingHighlightedImage : graphics.chatMessageBackgroundOutgoingImage
                case let .Top(side):
                    if side {
                        image = highlighted ? graphics.chatMessageBackgroundOutgoingMergedTopSideHighlightedImage : graphics.chatMessageBackgroundOutgoingMergedTopSideImage
                    } else {
                        image = highlighted ? graphics.chatMessageBackgroundOutgoingMergedTopHighlightedImage : graphics.chatMessageBackgroundOutgoingMergedTopImage
                    }
                case .Bottom:
                    image = highlighted ? graphics.chatMessageBackgroundOutgoingMergedBottomHighlightedImage : graphics.chatMessageBackgroundOutgoingMergedBottomImage
                case .Both:
                    image = highlighted ? graphics.chatMessageBackgroundOutgoingMergedBothHighlightedImage : graphics.chatMessageBackgroundOutgoingMergedBothImage
                case .Side:
                    image = highlighted ? graphics.chatMessageBackgroundOutgoingMergedSideHighlightedImage : graphics.chatMessageBackgroundOutgoingMergedSideImage
                case .Extracted:
                    image = graphics.chatMessageBackgroundOutgoingExtractedImage
                }
            }
        }
        
        var outlineImage: UIImage?
        if hasWallpaper {
            switch type {
            case .none:
                outlineImage = nil
            case let .incoming(mergeType):
                switch mergeType {
                case .None:
                    outlineImage = graphics.chatMessageBackgroundIncomingOutlineImage
                case let .Top(side):
                    if side {
                        outlineImage = graphics.chatMessageBackgroundIncomingMergedTopSideOutlineImage
                    } else {
                        outlineImage = graphics.chatMessageBackgroundIncomingMergedTopOutlineImage
                    }
                case .Bottom:
                    outlineImage = graphics.chatMessageBackgroundIncomingMergedBottomOutlineImage
                case .Both:
                    outlineImage = graphics.chatMessageBackgroundIncomingMergedBothOutlineImage
                case .Side:
                    outlineImage = graphics.chatMessageBackgroundIncomingMergedSideOutlineImage
                case .Extracted:
                    outlineImage = graphics.chatMessageBackgroundIncomingExtractedOutlineImage
                }
            case let .outgoing(mergeType):
                switch mergeType {
                case .None:
                    outlineImage = graphics.chatMessageBackgroundOutgoingOutlineImage
                case let .Top(side):
                    if side {
                        outlineImage = graphics.chatMessageBackgroundOutgoingMergedTopSideOutlineImage
                    } else {
                        outlineImage = graphics.chatMessageBackgroundOutgoingMergedTopOutlineImage
                    }
                case .Bottom:
                    outlineImage = graphics.chatMessageBackgroundOutgoingMergedBottomOutlineImage
                case .Both:
                    outlineImage = graphics.chatMessageBackgroundOutgoingMergedBothOutlineImage
                case .Side:
                    outlineImage = graphics.chatMessageBackgroundOutgoingMergedSideOutlineImage
                case .Extracted:
                    outlineImage = graphics.chatMessageBackgroundOutgoingExtractedOutlineImage
                }
            }
        } else {
            outlineImage = nil
        }
        
        if messageGlassEnabled {
            image = nil
            outlineImage = nil
        }

        if let previousType = previousType, previousType != .none, type == .none {
            if transition.isAnimated, let imageView = self.imageView {
                let tempLayer = CALayer()
                tempLayer.contents = imageView.layer.contents
                tempLayer.contentsScale = imageView.layer.contentsScale
                tempLayer.rasterizationScale = imageView.layer.rasterizationScale
                tempLayer.contentsGravity = imageView.layer.contentsGravity
                tempLayer.contentsCenter = imageView.layer.contentsCenter
                
                tempLayer.frame = imageView.frame
                self.layer.insertSublayer(tempLayer, above: imageView.layer)
                transition.updateAlpha(layer: tempLayer, alpha: 0.0, completion: { [weak tempLayer] _ in
                    tempLayer?.removeFromSuperlayer()
                })
            }
        } else if transition.isAnimated, let imageView = self.imageView {
            if let previousContents = imageView.layer.contents {
                if let image = image {
                    if (previousContents as AnyObject) !== image.cgImage {
                        imageView.layer.animate(from: previousContents as AnyObject, to: image.cgImage! as AnyObject, keyPath: "contents", timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, duration: 0.42)
                    }
                } else {
                    let tempLayer = CALayer()
                    tempLayer.contents = imageView.layer.contents
                    tempLayer.contentsScale = imageView.layer.contentsScale
                    tempLayer.rasterizationScale = imageView.layer.rasterizationScale
                    tempLayer.contentsGravity = imageView.layer.contentsGravity
                    tempLayer.contentsCenter = imageView.layer.contentsCenter
                    tempLayer.compositingFilter = imageView.layer.compositingFilter
                    
                    tempLayer.frame = imageView.frame
                    
                    imageView.superview?.layer.insertSublayer(tempLayer, above: imageView.layer)
                    transition.updateAlpha(layer: tempLayer, alpha: 0.0, completion: { [weak tempLayer] _ in
                        tempLayer?.removeFromSuperlayer()
                    })
                }
            }
        }
        
        self.imageViewImage = image
        if let imageView = self.imageView {
            imageView.image = image
        }
        
        self.outlineImageNode.image = outlineImage
    }

    public func animateFrom(sourceView: UIView, transition: CombinedTransition) {
        if transition.isAnimated {
            self.imageView?.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.1)
            self.outlineImageNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.1)
            
            let sourceViewFrame = sourceView.frame

            self.view.addSubview(sourceView)

            sourceView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false, completion: { [weak sourceView] _ in
                sourceView?.removeFromSuperview()
            })

            if let imageView = self.imageView {
                transition.animateFrame(layer: imageView.layer, from: sourceView.frame)
                transition.updateFrame(layer: sourceView.layer, frame: CGRect(origin: imageView.frame.origin, size: CGSize(width: imageView.frame.width - 7.0, height: imageView.frame.height)))
            }
            transition.animateFrame(layer: self.outlineImageNode.layer, from: sourceViewFrame)
        }
    }
}

public final class ChatMessageShadowNode: ASDisplayNode {
    private let contentNode: ASImageNode
    private var graphics: PrincipalThemeEssentialGraphics?
    
    public override init() {
        self.contentNode = ASImageNode()
        self.contentNode.isLayerBacked = true
        self.contentNode.displaysAsynchronously = false
        self.contentNode.displayWithoutProcessing = true
        
        super.init()
        
        self.transform = CATransform3DMakeRotation(CGFloat.pi, 0.0, 0.0, 1.0)
        
        self.isLayerBacked = true
        
        self.addSubnode(self.contentNode)
    }
    
    public func setType(type: ChatMessageBackgroundType, hasWallpaper: Bool, graphics: PrincipalThemeEssentialGraphics) {
        let shadowImage: UIImage?
        
        if hasWallpaper {
            switch type {
            case .none:
                shadowImage = nil
            case let .incoming(mergeType):
                switch mergeType {
                case .None:
                    shadowImage = graphics.chatMessageBackgroundIncomingShadowImage
                case let .Top(side):
                    if side {
                        shadowImage = graphics.chatMessageBackgroundIncomingMergedTopSideShadowImage
                    } else {
                        shadowImage = graphics.chatMessageBackgroundIncomingMergedTopShadowImage
                    }
                case .Bottom:
                    shadowImage = graphics.chatMessageBackgroundIncomingMergedBottomShadowImage
                case .Both:
                    shadowImage = graphics.chatMessageBackgroundIncomingMergedBothShadowImage
                case .Side:
                    shadowImage = graphics.chatMessageBackgroundIncomingMergedSideShadowImage
                case .Extracted:
                    shadowImage = nil
                }
            case let .outgoing(mergeType):
                switch mergeType {
                case .None:
                    shadowImage = graphics.chatMessageBackgroundOutgoingShadowImage
                case let .Top(side):
                    if side {
                        shadowImage = graphics.chatMessageBackgroundOutgoingMergedTopSideShadowImage
                    } else {
                        shadowImage = graphics.chatMessageBackgroundOutgoingMergedTopShadowImage
                    }
                case .Bottom:
                    shadowImage = graphics.chatMessageBackgroundOutgoingMergedBottomShadowImage
                case .Both:
                    shadowImage = graphics.chatMessageBackgroundOutgoingMergedBothShadowImage
                case .Side:
                    shadowImage = graphics.chatMessageBackgroundOutgoingMergedSideShadowImage
                case .Extracted:
                    shadowImage = nil
                }
            }
        } else {
            shadowImage = nil
        }
        
        self.contentNode.image = shadowImage
    }
    
    public func updateLayout(backgroundFrame: CGRect, animator: ControlledTransitionAnimator) {
        animator.updateFrame(layer: self.contentNode.layer, frame: CGRect(origin: CGPoint(x: backgroundFrame.minX - 10.0, y: backgroundFrame.minY - 10.0), size: CGSize(width: backgroundFrame.width + 20.0, height: backgroundFrame.height + 20.0)), completion: nil)
    }
    
    public func updateLayout(backgroundFrame: CGRect, transition: ContainedViewLayoutTransition) {
        transition.updateFrame(layer: self.contentNode.layer, frame: CGRect(origin: CGPoint(x: backgroundFrame.minX - 10.0, y: backgroundFrame.minY - 10.0), size: CGSize(width: backgroundFrame.width + 20.0, height: backgroundFrame.height + 20.0)), completion: nil)
    }
}


private let maskInset: CGFloat = 1.0

public func bubbleMaskForType(_ type: ChatMessageBackgroundType, graphics: PrincipalThemeEssentialGraphics) -> UIImage? {
    let image: UIImage?
    switch type {
    case .none:
        image = nil
    case let .incoming(mergeType):
        switch mergeType {
        case .None:
            image = graphics.chatMessageBackgroundIncomingMaskImage
        case let .Top(side):
            if side {
                image = graphics.chatMessageBackgroundIncomingMergedTopSideMaskImage
            } else {
                image = graphics.chatMessageBackgroundIncomingMergedTopMaskImage
            }
        case .Bottom:
            image = graphics.chatMessageBackgroundIncomingMergedBottomMaskImage
        case .Both:
            image = graphics.chatMessageBackgroundIncomingMergedBothMaskImage
        case .Side:
            image = graphics.chatMessageBackgroundIncomingMergedSideMaskImage
        case .Extracted:
            image = graphics.chatMessageBackgroundIncomingExtractedMaskImage
        }
    case let .outgoing(mergeType):
        switch mergeType {
        case .None:
            image = graphics.chatMessageBackgroundOutgoingMaskImage
        case let .Top(side):
            if side {
                image = graphics.chatMessageBackgroundOutgoingMergedTopSideMaskImage
            } else {
                image = graphics.chatMessageBackgroundOutgoingMergedTopMaskImage
            }
        case .Bottom:
            image = graphics.chatMessageBackgroundOutgoingMergedBottomMaskImage
        case .Both:
            image = graphics.chatMessageBackgroundOutgoingMergedBothMaskImage
        case .Side:
            image = graphics.chatMessageBackgroundOutgoingMergedSideMaskImage
        case .Extracted:
            image = graphics.chatMessageBackgroundOutgoingExtractedMaskImage
        }
    }
    return image
}

/// Takes every bubble's native glass off screen while something covers the chat, drawing each glass panel as a flat
/// fill of about its tone instead (the video message recorder's full-screen blur, `VideoMessageCameraScreen`).
///
/// Every bubble's glass is a backdrop of its own, and while the camera preview or the recording animation makes the
/// render server composite every frame it samples and refracts each of them again on every frame, covered or not:
/// measured on an iPhone 13 Pro Max while recording a video message in a chat with Message glass on, 31 ms of GPU
/// time per frame (41 fps, 292 hitches in 17 s) against 7 ms with the stock design's flat bubbles. Under the blur the
/// flat fill is not told apart from the glass. Main thread only.
public enum MessageGlassSuspension {
    public final class Token {
        private var isActive = true

        fileprivate init() {
        }

        /// Puts the glass back once no other token holds it off. Ending a token twice does nothing.
        public func end() {
            guard self.isActive else {
                return
            }
            self.isActive = false
            MessageGlassSuspension.count -= 1
            if MessageGlassSuspension.count == 0 {
                MessageGlassSuspension.apply()
            }
        }

        deinit {
            guard self.isActive else {
                return
            }
            if Thread.isMainThread {
                self.end()
            } else {
                DispatchQueue.main.async {
                    MessageGlassSuspension.count -= 1
                    if MessageGlassSuspension.count == 0 {
                        MessageGlassSuspension.apply()
                    }
                }
            }
        }
    }

    fileprivate private(set) static var count = 0
    static let views = NSHashTable<MessageGlassView>.weakObjects()

    public static var isSuspended: Bool {
        return self.count > 0
    }

    /// Holds the glass off until the token is ended or released.
    public static func begin() -> Token {
        self.count += 1
        if self.count == 1 {
            self.apply()
        }
        return Token()
    }

    fileprivate static func apply() {
        let isSuspended = self.isSuspended
        for view in self.views.allObjects {
            view.updateSuspended(isSuspended)
        }
    }
}

/// Independent native glass panels provide their own rounded edges and refraction.
/// Wallpaper masks must not trim these surfaces or their glass rims.
final class MessageGlassView: UIView {
    /// The message the glass is drawn for, named in the diagnostic log.
    var messageId: EngineMessage.Id?
    private var panels: [(view: GlassBackgroundView, gradient: CAGradientLayer, flat: CALayer, flatGradient: CAGradientLayer)] = []
    private var isDark = false
    private var accent: UIColor = .clear
    private var outgoing = false
    private var cornerRadius: CGFloat = 16.0
    private var regions: [CGRect]?
    private var isSuspended = MessageGlassSuspension.isSuspended

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        MessageGlassSuspension.views.add(self)
    }

    /// The glass panels, for the diagnostic log.
    var glassPanels: [GlassBackgroundView] {
        return self.panels.map { $0.view }
    }

    /// Whether `MessageGlassSuspension` has the flat stand-ins drawn instead of the glass.
    var drawsFlatStandIn: Bool {
        return self.isSuspended
    }

    var isOutgoing: Bool {
        return self.outgoing
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if self.window != nil {
            MessageGlassDiagnostics.startIfNeeded()
        }
    }

    func updateSuspended(_ isSuspended: Bool) {
        guard self.isSuspended != isSuspended else {
            return
        }
        self.isSuspended = isSuspended
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for panel in self.panels {
            panel.view.isHidden = isSuspended
            panel.flat.isHidden = !isSuspended
        }
        CATransaction.commit()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(theme: ChatPresentationThemeData, outgoing: Bool) {
        self.isDark = theme.theme.overallDarkAppearance
        self.accent = theme.theme.list.itemAccentColor
        self.outgoing = outgoing
        self.setNeedsLayout()
    }

    func updateGeometry(cornerRadius: CGFloat, regions: [CGRect]?) {
        self.cornerRadius = cornerRadius
        self.regions = regions
        self.setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Match messageBubbleImage's visible body: its technical bounds include
        // a 1 pt transparent stroke inset and 6 pt reserved for the tail. Painting
        // all of bounds makes glass wider than the ordinary bubble (mirrored for outgoing).
        let bodyInsets = UIEdgeInsets(top: 1.0, left: self.outgoing ? 1.0 : 7.0, bottom: 1.0, right: self.outgoing ? 7.0 : 1.0)
        let bodyRect = self.bounds.inset(by: bodyInsets)
        // Captioned stickers already supply separate visible header/caption regions.
        let regions = (self.regions ?? [bodyRect]).filter { $0.width > 0.0 && $0.height > 0.0 }
        while self.panels.count > regions.count {
            let panel = self.panels.removeLast()
            panel.view.removeFromSuperview()
            panel.flat.removeFromSuperlayer()
        }
        while self.panels.count < regions.count {
            let view = GlassBackgroundView()
            let gradient = CAGradientLayer()
            gradient.startPoint = CGPoint(x: 0.0, y: 0.0)
            gradient.endPoint = CGPoint(x: 1.0, y: 1.0)
            view.contentView.layer.addSublayer(gradient)
            view.isHidden = self.isSuspended
            self.addSubview(view)
            // The stand-in drawn while `MessageGlassSuspension` holds the glass off.
            let flat = CALayer()
            flat.masksToBounds = true
            flat.isHidden = !self.isSuspended
            let flatGradient = CAGradientLayer()
            flatGradient.startPoint = gradient.startPoint
            flatGradient.endPoint = gradient.endPoint
            flat.addSublayer(flatGradient)
            self.layer.addSublayer(flat)
            self.panels.append((view, gradient, flat, flatGradient))
        }
        for (index, rect) in regions.enumerated() {
            let panel = self.panels[index]
            panel.view.frame = rect
            // Round the native surface itself so each visible region has its own glass rim
            // and refraction. An outer clipping mask alone cannot create those optics.
            panel.view.update(size: rect.size, cornerRadius: self.cornerRadius, isDark: self.isDark, tintColor: .init(kind: .panel), transition: .immediate)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let panelCornerRadius = min(self.cornerRadius, min(rect.width, rect.height) * 0.5)
            let accentColors: [CGColor]? = self.outgoing ? [self.accent.withAlphaComponent(0.22).cgColor, self.accent.withAlphaComponent(0.06).cgColor] : nil
            panel.gradient.frame = CGRect(origin: .zero, size: rect.size)
            panel.gradient.cornerRadius = panelCornerRadius
            panel.gradient.masksToBounds = true
            panel.gradient.colors = accentColors
            panel.flat.frame = rect
            panel.flat.cornerRadius = panelCornerRadius
            panel.flat.backgroundColor = UIColor(white: self.isDark ? 0.25 : 1.0, alpha: 0.4).cgColor
            panel.flatGradient.frame = CGRect(origin: .zero, size: rect.size)
            panel.flatGradient.colors = accentColors
            CATransaction.commit()
        }
    }
}

/// A bubble background of one colour, in place of the wallpaper's: `ChatMessageBubbleBackdrop.solidFill`.
private final class SolidBubbleBackgroundNode: ASDisplayNode, WallpaperBubbleBackgroundNode {
    var implicitContentUpdate: Bool = true

    init(color: UIColor) {
        super.init()

        self.isLayerBacked = true
        self.backgroundColor = color
    }

    func reloadBindings() {
    }
}

public final class ChatMessageBubbleBackdrop: ASDisplayNode {
    public private(set) var backgroundContent: WallpaperBubbleBackgroundNode?
    /// Removes the compositor-only glass surface while the bubble's image is exported.
    public var rendersMessageGlassAsImage: Bool = false {
        didSet {
            guard self.rendersMessageGlassAsImage != oldValue,
                  let type = self.currentType, let theme = self.theme,
                  let graphics = self.essentialGraphics else {
                return
            }
            self.setType(type: type, theme: theme, essentialGraphics: graphics, maskMode: self.requestedMaskMode, backgroundNode: self.backgroundNode)
        }
    }
    private let contentContainer = ASDisplayNode()
    private var messageGlassView: MessageGlassView?
    private var messageGlassCornerRadius: CGFloat = 16.0
    private var messageGlassRegions: [CGRect]?
    private var messageGlassEnabled = false
    /// See `ChatMessageBackground.drawsMessageGlass`.
    public var drawsMessageGlass: Bool {
        return self.messageGlassEnabled
    }

    /// The message this bubble belongs to, so the diagnostic log can name it (`MessageGlassDiagnostics`).
    public var messageGlassMessageId: EngineMessage.Id? {
        didSet {
            self.messageGlassView?.messageId = self.messageGlassMessageId
        }
    }

    /// Clips wallpaper content without replacing UIKit's outer bubble mask.
    /// Glass uses explicit rounded regions instead, preserving its native edge optics.
    public var contentClippingMask: CALayer? {
        didSet {
            self.contentContainer.layer.mask = self.contentClippingMask
        }
    }

    /// One colour the bubble is painted in instead of the wallpaper's bubble background (its gradient, the wallpaper
    /// behind a translucent fill): the content's `ChatMessageBubbleContentProperties.bubbleFill`, sdk-v1 §5.1's rule
    /// for a message widget in a gradient bubble. Applied by the next `setType`; nil, the wallpaper's.
    public var solidFill: UIColor?
    
    private var currentType: ChatMessageBackgroundType?
    private var currentMaskMode: Bool?
    private var requestedMaskMode = false
    /// The wallpaper's `hasBubbleBackground` answer `backgroundContent` was built for.
    private var contentDrawsBubble: Bool?
    /// The `solidFill` `backgroundContent` was built for.
    private var contentSolidFill: UIColor?
    private var theme: ChatPresentationThemeData?
    private var essentialGraphics: PrincipalThemeEssentialGraphics?
    private weak var backgroundNode: WallpaperBackgroundNode?
    
    // Not a bare `UIImageView` any more: when the bubble is torn this view also carries the
    // `luminanceToAlpha` filter and the black bands. See `BubbleBackdropMaskView`.
    //
    // Still public — `ChatMessageInstantVideoBubbleContentNode` sets `overrideMask` and adds its
    // own round `BubbleMaskLayer` as a sublayer here. That keeps working: the extra layer lands
    // above the (now empty) shape image, and an instant-video bubble never carries unsupported
    // content, so it is never torn and never filtered.
    public var maskView: BubbleBackdropMaskView?
    private var fixedMaskMode: Bool?
    private var tearBands: [BubbleTearBand] = []

    
    public var overrideMask: Bool = false {
        didSet {
            // Round-video content installs custom circle/caption layers immediately after
            // enabling this flag. It needs a UIKit-owned mask even on the glass path.
            if let type = self.currentType, let theme = self.theme, let graphics = self.essentialGraphics {
                self.setType(type: type, theme: theme, essentialGraphics: graphics, maskMode: self.requestedMaskMode, backgroundNode: self.backgroundNode)
                if !self.overrideMask {
                    self.maskView?.image = bubbleMaskForType(type, graphics: graphics)
                }
            }
            if self.overrideMask {
                self.maskView?.image = nil
            }
        }
    }
    
    public var hasImage: Bool {
        return self.backgroundContent != nil || self.messageGlassView != nil
    }
    
    public override var frame: CGRect {
        didSet {
            self.contentContainer.frame = self.bounds
            self.messageGlassView?.frame = self.bounds
            if let maskView = self.maskView {
                let maskFrame = self.bounds.insetBy(dx: -maskInset, dy: -maskInset)
                if maskView.frame != maskFrame {
                    maskView.frame = maskFrame
                }
            }
            if let backgroundContent = self.backgroundContent {
                backgroundContent.frame = self.bounds
            }
        }
    }
    
    public override init() {
        super.init()
        
        self.clipsToBounds = true
        self.isUserInteractionEnabled = false
        self.addSubnode(self.contentContainer)
    }
    
    /// Supplies the native glass corner radius and optional independent visible panels.
    /// Nil regions restore one surface covering the ordinary message bubble.
    public func updateMessageGlassGeometry(cornerRadius: CGFloat, regions: [CGRect]? = nil) {
        self.messageGlassCornerRadius = cornerRadius
        self.messageGlassRegions = regions
        self.messageGlassView?.updateGeometry(cornerRadius: cornerRadius, regions: regions)
    }

    public func setMaskMode(_ maskMode: Bool) {
        if let currentType = self.currentType, let theme = self.theme, let essentialGraphics = self.essentialGraphics, let backgroundNode = self.backgroundNode {
            self.setType(type: currentType, theme: theme, essentialGraphics: essentialGraphics, maskMode: maskMode, backgroundNode: backgroundNode)
        }
    }

    /// Cuts full-width bands out of the wallpaper backdrop. Bands are in this node's own
    /// coordinate space and must already have been through `resolveBubbleTearBands`.
    public func setTearBands(_ bands: [BubbleTearBand], animation: ListViewItemUpdateAnimation) {
        self.tearBands = bands
        self.updateTearBands(animation: animation)
    }

    private func updateTearBands(animation: ListViewItemUpdateAnimation) {
        guard let maskView = self.maskView else {
            return
        }
        // The mask sits at `bounds.insetBy(-maskInset, -maskInset)`, so its origin is a constant
        // (-1, -1) offset from the node's own space regardless of size.
        let maskOrigin = maskView.frame.origin
        maskView.update(
            bands: self.tearBands.map { $0.offsetBy(dx: -maskOrigin.x, dy: -maskOrigin.y) },
            tailInsets: BubbleTearTailInsets(type: self.currentType ?? .none),
            animation: animation
        )
    }
        
    public func setType(type: ChatMessageBackgroundType, theme: ChatPresentationThemeData, essentialGraphics: PrincipalThemeEssentialGraphics, maskMode inputMaskMode: Bool, backgroundNode: WallpaperBackgroundNode?) {
        self.requestedMaskMode = inputMaskMode
        let messageGlassEnabled = !self.rendersMessageGlassAsImage && (PatchgramProfileDesign.isEnabled(.message) || (backgroundNode?.previewsMessageGlass == true && !PatchgramDesign.isLegacyDesignEnabled)) && type != .none
        // Preserve custom mask sublayers across updates and glass toggles. Ordinary glass
        // remains unmasked so its rounded native rims are not clipped by a bubble image.
        let maskMode = self.overrideMask || (!messageGlassEnabled && (self.fixedMaskMode ?? inputMaskMode))

        var typeUpdated = false
        if self.currentType != type || self.theme != theme || self.currentMaskMode != maskMode || self.essentialGraphics !== essentialGraphics || self.backgroundNode !== backgroundNode || self.messageGlassEnabled != messageGlassEnabled {
            typeUpdated = self.currentType != type || self.theme != theme || self.currentMaskMode != maskMode || self.backgroundNode !== backgroundNode || self.messageGlassEnabled != messageGlassEnabled

            self.messageGlassEnabled = messageGlassEnabled
            self.clipsToBounds = !messageGlassEnabled
            self.currentType = type
            self.theme = theme
            self.essentialGraphics = essentialGraphics
            self.backgroundNode = backgroundNode
            
            if maskMode != self.currentMaskMode {
                self.currentMaskMode = maskMode
                
                if maskMode {
                    let maskView: BubbleBackdropMaskView
                    if let current = self.maskView {
                        maskView = current
                    } else {
                        maskView = BubbleBackdropMaskView()
                        maskView.frame = self.bounds.insetBy(dx: -maskInset, dy: -maskInset)
                        self.maskView = maskView
                        self.view.mask = maskView
                    }
                } else {
                    if let _ = self.maskView {
                        self.view.mask = nil
                        self.maskView = nil
                    }
                }
            }

            if let backgroundContent = self.backgroundContent {
                backgroundContent.frame = self.bounds
            }

            if typeUpdated {
                if messageGlassEnabled {
                    let glassView: MessageGlassView
                    if let current = self.messageGlassView {
                        glassView = current
                    } else {
                        glassView = MessageGlassView(frame: self.bounds)
                        glassView.messageId = self.messageGlassMessageId
                        self.messageGlassView = glassView
                        self.view.addSubview(glassView)
                    }
                    let outgoing: Bool
                    if case .outgoing = type {
                        outgoing = true
                    } else {
                        outgoing = false
                    }
                    glassView.update(theme: theme, outgoing: outgoing)
                    glassView.updateGeometry(cornerRadius: self.messageGlassCornerRadius, regions: self.messageGlassRegions)
                } else {
                    self.messageGlassView?.removeFromSuperview()
                    self.messageGlassView = nil
                }
            }

            self.contentContainer.layer.mask = self.contentClippingMask

            if let maskView = self.maskView {
                maskView.image = self.overrideMask ? nil : bubbleMaskForType(type, graphics: essentialGraphics)
            }

            // A mask created or re-imaged just now has no bands yet.
            self.updateTearBands(animation: .None)
        }

        // Outside the block above on purpose: see `updateContent`.
        self.updateContent(type: type, backgroundNode: backgroundNode, typeUpdated: typeUpdated)
    }

    /// Runs on every pass, not only when the type changes, because `ChatMessageBackground.setType`
    /// re-asks `hasBubbleBackground` on every pass and drops its own image when the wallpaper says
    /// yes. If the answer flips after a bubble's first layout and only one of the two follows it,
    /// neither draws: the bubble's contents sit on the bare wallpaper.
    ///
    /// Internal for the tests; everything else goes through `setType`.
    func updateContent(type: ChatMessageBackgroundType, backgroundNode: WallpaperBackgroundNode?, typeUpdated: Bool) {
        let drawsBubble: Bool
        switch type {
        case .none:
            drawsBubble = false
        case .incoming:
            drawsBubble = backgroundNode?.hasBubbleBackground(for: .incoming) ?? false
        case .outgoing:
            drawsBubble = backgroundNode?.hasBubbleBackground(for: .outgoing) ?? false
        }
        let solidFill = self.solidFill
        if !typeUpdated && self.contentDrawsBubble == drawsBubble && self.contentSolidFill == solidFill {
            return
        }
        self.contentDrawsBubble = drawsBubble
        self.contentSolidFill = solidFill

        if let backgroundContent = self.backgroundContent {
            self.backgroundContent = nil
            backgroundContent.removeFromSupernode()
        }

        if let solidFill, type != .none, !self.messageGlassEnabled {
            // In mask mode the bubble's mask shapes it, and `ChatMessageBackground` draws no image over it when the
            // wallpaper draws the bubble (a gradient fill's images are knocked out anyway); without mask mode (a plain
            // colour wallpaper) the knocked-out image frames it, as it frames the gradient.
            let backgroundContent = SolidBubbleBackgroundNode(color: solidFill)
            backgroundContent.frame = self.bounds
            self.backgroundContent = backgroundContent
            self.contentContainer.insertSubnode(backgroundContent, at: 0)
            return
        }

        // Glass draws the bubble itself; the wallpaper backdrop stays empty under it.
        switch self.messageGlassEnabled ? .none : type {
        case .none:
            break
        case .incoming:
            if let backgroundContent = backgroundNode?.makeBubbleBackground(for: .incoming) {
                backgroundContent.frame = self.bounds
                self.backgroundContent = backgroundContent
                self.contentContainer.insertSubnode(backgroundContent, at: 0)
            }
        case .outgoing:
            if let backgroundContent = backgroundNode?.makeBubbleBackground(for: .outgoing) {
                backgroundContent.frame = self.bounds
                self.backgroundContent = backgroundContent
                self.contentContainer.insertSubnode(backgroundContent, at: 0)
            }
        }
    }
        
    
    public func updateFrame(_ value: CGRect, animator: ControlledTransitionAnimator, completion: @escaping () -> Void = {}) {
        let contentFrame = CGRect(origin: .zero, size: value.size)
        animator.updateFrame(layer: self.contentContainer.layer, frame: contentFrame, completion: nil)
        if let glassView = self.messageGlassView {
            animator.updateFrame(layer: glassView.layer, frame: contentFrame, completion: nil)
        }
        if let maskView = self.maskView {
            maskView.updateFrame(CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: value.size.width, height: value.size.height)).insetBy(dx: -maskInset, dy: -maskInset), animator: animator)
        }
        if let backgroundContent = self.backgroundContent {
            animator.updateFrame(layer: backgroundContent.layer, frame: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: value.size.width, height: value.size.height)), completion: nil)
        }
        animator.updateFrame(layer: self.layer, frame: value, completion: { _ in
            completion()
        })
    }
    
    public func updateFrame(_ value: CGRect, transition: ContainedViewLayoutTransition, completion: @escaping () -> Void = {}) {
        let contentFrame = CGRect(origin: .zero, size: value.size)
        transition.updateFrame(node: self.contentContainer, frame: contentFrame)
        if let glassView = self.messageGlassView {
            transition.updateFrame(view: glassView, frame: contentFrame)
        }
        if let maskView = self.maskView {
            maskView.updateFrame(CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: value.size.width, height: value.size.height)).insetBy(dx: -maskInset, dy: -maskInset), transition: transition)
        }
        if let backgroundContent = self.backgroundContent {
            transition.updateFrame(layer: backgroundContent.layer, frame: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: value.size.width, height: value.size.height)))
        }
        transition.updateFrame(node: self, frame: value, completion: { _ in
            completion()
        })
    }

    public func updateFrame(_ value: CGRect, transition: CombinedTransition, completion: @escaping () -> Void = {}) {
        let contentFrame = CGRect(origin: .zero, size: value.size)
        transition.updateFrame(layer: self.contentContainer.layer, frame: contentFrame)
        if let glassView = self.messageGlassView {
            transition.updateFrame(layer: glassView.layer, frame: contentFrame)
        }
        if let maskView = self.maskView {
            maskView.updateFrame(CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: value.size.width, height: value.size.height)).insetBy(dx: -maskInset, dy: -maskInset), transition: transition)
        }
        if let backgroundContent = self.backgroundContent {
            transition.updateFrame(layer: backgroundContent.layer, frame: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: value.size.width, height: value.size.height)))
        }
        transition.updateFrame(layer: self.layer, frame: value, completion: { _ in
            completion()
        })
    }

    public func animateFrom(sourceView: UIView, transition: CombinedTransition) {
        if transition.isAnimated {
            let previousFrame = self.frame
            self.updateFrame(CGRect(origin: CGPoint(x: previousFrame.minX, y: sourceView.frame.minY), size: sourceView.frame.size), transition: .immediate)
            self.updateFrame(previousFrame, transition: transition)

            self.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.1)
        }
    }
}
