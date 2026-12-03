import Foundation
import UIKit
import AsyncDisplayKit
import TelegramCore
import Display
import SwiftSignalKit
import TelegramPresentationData
import AccountContext
import AppBundle
import ReactionButtonListComponent
import ReactionImageComponent
import AnimationCache
import MultiAnimationRenderer
import TelegramStringFormatting
import PatchgramDesignCore
import StaticGlassBackground

// Patchgram "Extended Essentials": which leading status marker (if any) a message shows.
public enum PatchgramExtendedMarker: Equatable {
    case none
    case deleted
    case editHistory
    // Patchgram "Disable TTL": the setting reports self-destruct and view-once media as
    // non-expiring, so it stops looking like self-destruct media at all. These say what the timer
    // was. The Equatable conformance above is load-bearing: an enum with no associated values gets
    // it implicitly, and ttlSeconds ends that.
    case ttlViewOnce
    case ttlSeconds(Int32)
}

// Resolve the extended marker from a message's attributes: a saved-deleted message shows the
// trash marker; a message with recorded edit history shows the pencil marker; a message still
// carrying a self-destruct timer shows what that timer was.
public func patchgramExtendedMarker(for message: EngineMessage) -> PatchgramExtendedMarker {
    // The trash and pencil belong to "Extended Essentials"; the TTL marker below answers to its own
    // setting, so the feature gate sits on these two branches rather than on the whole function.
    if PatchgramRuntime.hasPremiumFeature(.extended) {
        if message.attributes.contains(where: { $0 is PatchgramDeletedMessageAttribute }) {
            return .deleted
        } else if message.attributes.contains(where: { $0 is PatchgramEditHistoryAttribute }) {
            return .editHistory
        }
    }
    return patchgramTTLMarker(for: message)
}

// Patchgram "Disable TTL": the raw attribute survives the setting — only the presentation forgets —
// so the timer can be read back off the message and shown.
private func patchgramTTLMarker(for message: EngineMessage) -> PatchgramExtendedMarker {
    guard PatchgramRuntime.disableTTL else {
        return .none
    }
    // The setting leaves secret chats alone, so their media really does burn and a marker there
    // would be a lie.
    guard message.id.peerId.namespace != Namespaces.Peer.SecretChat else {
        return .none
    }
    for attribute in message.attributes {
        // Autoclear, not Autoremove. In a cloud chat the per-media timer is always the former: an
        // incoming one is built from the media's own ttl_seconds, and an outgoing Autoremove is
        // rewritten into an Autoclear on the way out (EnqueueMessage). Autoremove there carries the
        // chat-wide auto-delete period instead, which is not what this marker means. Secret chats
        // do use Autoremove for the per-media timer, and they are excluded above.
        guard let attribute = attribute as? AutoclearTimeoutMessageAttribute else {
            continue
        }
        // Already opened — for an outgoing message, the moment the recipient saw it. Zero counts as
        // not started, the same reading MarkMessageContentAsConsumedInteractively takes.
        guard attribute.countdownBeginTime == nil || attribute.countdownBeginTime == 0 else {
            continue
        }
        if attribute.timeout == viewOnceTimeout {
            return .ttlViewOnce
        } else if attribute.timeout > 0 && attribute.timeout <= 60 {
            // The same test StoreMessage_Telegram uses to decide the content is consumable, and the
            // reason a cloud chat cannot produce any other value.
            return .ttlSeconds(attribute.timeout)
        }
    }
    return .none
}

private let patchgramExtendedTrashRawImage = UIImage(bundleImageName: "PatchgramExtendedTrash")?.withRenderingMode(.alwaysTemplate)
private let patchgramExtendedPencilRawImage = UIImage(bundleImageName: "PatchgramExtendedPencil")?.withRenderingMode(.alwaysTemplate)

// Patchgram: unlike the 64 px trash and pencil PNGs, these two are 512x512 vector assets — the
// settings icons for "Read on action" and "Seconds in messages". The glyph below is rebuilt on
// every layout pass and uses its source as a clip mask, so handing it a vector would rasterize a
// 1536-pixel-square bitmap per status node per pass. Flatten each one once, here.
// Find what part of an icon is actually drawn on. A settings icon is authored with generous empty
// margins — the eye leaves 15.6% of its box empty on each side, the clock 6.6% — and at timestamp
// size those margins are the whole gap between the glyph and the text next to it. Sampled coarsely:
// this only has to bound the ink, and it runs twice per launch.
private func patchgramIconInkBounds(_ cgImage: CGImage) -> CGRect? {
    let side = 64
    let alpha = UnsafeMutablePointer<UInt8>.allocate(capacity: side * side)
    alpha.initialize(repeating: 0, count: side * side)
    defer {
        alpha.deinitialize(count: side * side)
        alpha.deallocate()
    }
    guard let context = CGContext(data: alpha, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else {
        return nil
    }
    context.draw(cgImage, in: CGRect(x: 0.0, y: 0.0, width: CGFloat(side), height: CGFloat(side)))

    var minX = side, minY = side, maxX = -1, maxY = -1
    for row in 0 ..< side {
        for column in 0 ..< side where alpha[row * side + column] > 8 {
            minX = min(minX, column)
            maxX = max(maxX, column)
            minY = min(minY, row)
            maxY = max(maxY, row)
        }
    }
    guard maxX >= minX, maxY >= minY else {
        return nil
    }
    // Rows and columns of a CGContext bitmap run top-down in memory, which is the order
    // CGImage.cropping(to:) wants, so no flip. A whole cell of slack each way, the grid being coarse.
    let scale = CGFloat(cgImage.width) / CGFloat(side)
    let rect = CGRect(x: CGFloat(minX) * scale, y: CGFloat(minY) * scale, width: CGFloat(maxX - minX + 1) * scale, height: CGFloat(maxY - minY + 1) * scale)
    return rect.integral.intersection(CGRect(x: 0.0, y: 0.0, width: CGFloat(cgImage.width), height: CGFloat(cgImage.height)))
}

// Flatten a vector settings icon down to its ink, at a size the glyph builder can use as a mask.
// The result keeps the ink's own proportions, so it is not necessarily square.
private func patchgramFlattenedIcon(_ name: String, rotation: CGFloat = 0.0) -> UIImage? {
    guard let image = UIImage(bundleImageName: name), let cgImage = image.cgImage else {
        return nil
    }
    var ink = cgImage
    if let bounds = patchgramIconInkBounds(cgImage), let cropped = cgImage.cropping(to: bounds) {
        ink = cropped
    }
    let maximumSide: CGFloat = 64.0
    let aspect = ink.height > 0 ? CGFloat(ink.width) / CGFloat(ink.height) : 1.0
    let canvas = aspect >= 1.0
        ? CGSize(width: maximumSide, height: floor(maximumSide / aspect))
        : CGSize(width: floor(maximumSide * aspect), height: maximumSide)
    return generateImage(canvas, rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        if !rotation.isZero {
            context.translateBy(x: size.width / 2.0, y: size.height / 2.0)
            context.rotate(by: rotation)
            context.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
        }
        context.draw(ink, in: CGRect(origin: CGPoint(), size: size))
    })?.withRenderingMode(.alwaysTemplate)
}

private let patchgramTTLViewOnceRawImage = patchgramFlattenedIcon("PatchgramShow")
private let patchgramTTLTimerRawImage = patchgramFlattenedIcon("PatchgramClock", rotation: CGFloat.pi)

// The trash and pencil are PNGs whose own margins are part of a shipped look; only the two vector
// settings icons are cropped down to their ink, and only they are laid out around it.
private func patchgramExtendedMarkerIsInkCropped(_ marker: PatchgramExtendedMarker) -> Bool {
    switch marker {
    case .ttlViewOnce, .ttlSeconds:
        return true
    case .none, .deleted, .editHistory:
        return false
    }
}

// Cropping gives the eye back the 15.6% it was losing to its own margins on each side, so it no
// longer needs to be drawn oversized to read at this size.
private func patchgramExtendedMarkerGlyphScale(_ marker: PatchgramExtendedMarker) -> CGFloat {
    switch marker {
    case .none, .deleted, .editHistory, .ttlViewOnce, .ttlSeconds:
        return 1.0
    }
}

// The marker and forward-count glyphs are asked for on every layout of every message that shows
// one (every edited message does), and asyncLayout runs again on each scroll, reaction or theme
// pass. They depend only on the kind, colour and font size, so they are drawn once per key.
// NSCache is thread-safe, which asyncLayout's background passes need.
private let patchgramStatusGlyphCache: NSCache<NSString, UIImage> = {
    let cache = NSCache<NSString, UIImage>()
    cache.countLimit = 64
    return cache
}()

// Build a tinted, timestamp-sized attachment image for the given marker, or nil for .none.
private func patchgramExtendedMarkerImage(_ marker: PatchgramExtendedMarker, color: UIColor, fontSize: CGFloat) -> UIImage? {
    let raw: UIImage?
    let kind: String
    switch marker {
    case .none:
        return nil
    case .deleted:
        raw = patchgramExtendedTrashRawImage
        kind = "deleted"
    case .editHistory:
        raw = patchgramExtendedPencilRawImage
        kind = "edited"
    case .ttlViewOnce:
        raw = patchgramTTLViewOnceRawImage
        kind = "viewOnce"
    case .ttlSeconds:
        // The glyph does not depend on the number of seconds.
        raw = patchgramTTLTimerRawImage
        kind = "ttl"
    }
    let cacheKey = "marker-\(kind)-\(color.argb)-\(fontSize)" as NSString
    if let cached = patchgramStatusGlyphCache.object(forKey: cacheKey) {
        return cached
    }
    let result = patchgramDrawExtendedMarkerImage(marker, raw: raw, color: color, fontSize: fontSize)
    if let result {
        patchgramStatusGlyphCache.setObject(result, forKey: cacheKey)
    }
    return result
}

// The forward-count icon, tinted with the timestamp colour.
private func patchgramForwardCountImage(color: UIColor) -> UIImage? {
    let cacheKey = "forward-\(color.argb)" as NSString
    if let cached = patchgramStatusGlyphCache.object(forKey: cacheKey) {
        return cached
    }
    let result = generateTintedImage(image: UIImage(bundleImageName: "Chat/Message/ShareIcon"), color: color)
    if let result {
        patchgramStatusGlyphCache.setObject(result, forKey: cacheKey)
    }
    return result
}

private func patchgramDrawExtendedMarkerImage(_ marker: PatchgramExtendedMarker, raw: UIImage?, color: UIColor, fontSize: CGFloat) -> UIImage? {
    guard let image = raw else {
        return nil
    }
    // The renderer centers the attachment on the line box shifted 1px down, and clips
    // anything outside the text bounds. So: keep the glyph itself line-sized, but give
    // the canvas 2 extra empty pixels at the bottom — they absorb both the down shift
    // and the clip, leaving the visible glyph perfectly centered and never cut.
    let glyphSide = floor(fontSize) + 1.0
    let size: CGSize
    let drawRect: CGRect
    if patchgramExtendedMarkerIsInkCropped(marker) {
        // The mask is the icon's ink and nothing else, so the box is built around it, and the two
        // sides get different margins on purpose. Leading: a point and a half, because ink that
        // reaches its own canvas edge comes out cut there. Trailing: half a point, because that
        // margin is the gap before the label, and the margin an icon carries baked in is several
        // times what this glyph wants — which is what made the gap look wide to begin with.
        let leadingInset: CGFloat = 1.5
        let trailingInset: CGFloat = 0.5
        let box = floor(glyphSide * patchgramExtendedMarkerGlyphScale(marker)) - 1.0
        let aspect = image.size.height > 0.0 ? image.size.width / image.size.height : 1.0
        var inkWidth = box
        var inkHeight = box / aspect
        if inkHeight > box {
            inkHeight = box
            inkWidth = inkHeight * aspect
        }
        size = CGSize(width: inkWidth + leadingInset + trailingInset, height: glyphSide + 2.0)
        drawRect = CGRect(x: leadingInset, y: 2.0 + (glyphSide - inkHeight) / 2.0, width: inkWidth, height: inkHeight)
    } else {
        size = CGSize(width: glyphSide, height: glyphSide + 2.0)
        drawRect = CGRect(x: 0.0, y: 2.0, width: glyphSide, height: glyphSide)
    }
    return generateImage(size, rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        if let cgImage = image.cgImage {
            context.saveGState()
            context.translateBy(x: 0.0, y: size.height)
            context.scaleBy(x: 1.0, y: -1.0)
            context.clip(to: drawRect, mask: cgImage)
            context.setFillColor(color.cgColor)
            context.fill(CGRect(origin: CGPoint(), size: size))
            context.restoreGState()
        }
    })?.withRenderingMode(.alwaysOriginal)
}

// Patchgram: the text half of a marker. Nil for the markers that are a glyph on their own.
private func patchgramExtendedMarkerLabel(_ marker: PatchgramExtendedMarker) -> String? {
    switch marker {
    case .none, .deleted, .editHistory:
        return nil
    case .ttlViewOnce:
        return patchgramLocalized("One view")
    case let .ttlSeconds(seconds):
        return "\(seconds)s"
    }
}

private func maybeAddRotationAnimation(_ layer: CALayer, duration: Double) {
    if let _ = layer.animation(forKey: "clockFrameAnimation") {
        return
    }
    
    let basicAnimation = CABasicAnimation(keyPath: "transform.rotation.z")
    basicAnimation.timingFunction = CAMediaTimingFunction(name: CAMediaTimingFunctionName.easeInEaseOut)
    basicAnimation.duration = duration
    basicAnimation.fromValue = NSNumber(value: Float(0.0))
    basicAnimation.toValue = NSNumber(value: Float(Double.pi * 2.0))
    basicAnimation.repeatCount = Float.infinity
    basicAnimation.timingFunction = CAMediaTimingFunction(name: CAMediaTimingFunctionName.linear)
    basicAnimation.beginTime = 1.0
    layer.add(basicAnimation, forKey: "clockFrameAnimation")
}

public enum ChatMessageDateAndStatusOutgoingType: Equatable {
    case Sent(read: Bool)
    case Sending
    case Failed
}

public enum ChatMessageDateAndStatusType: Equatable {
    case BubbleIncoming
    case BubbleOutgoing(ChatMessageDateAndStatusOutgoingType)
    case ImageIncoming
    case ImageOutgoing(ChatMessageDateAndStatusOutgoingType)
    case FreeIncoming
    case FreeOutgoing(ChatMessageDateAndStatusOutgoingType)
}

private let reactionCountFont = Font.semibold(11.0)
private let reactionFont = Font.regular(12.0)

private final class StatusReactionNode: ASDisplayNode {
    let iconView: ReactionIconView
    
    private let iconImageDisposable = MetaDisposable()
    
    private var theme: PresentationTheme?
    private var value: MessageReaction.Reaction?
    private var isSelected: Bool?
    
    private var resolvedFile: TelegramMediaFile?
    private var fileDisposable: Disposable?
    
    private var alternativeTextView: ImmediateTextView?
    
    override init() {
        self.iconView = ReactionIconView()
        
        super.init()
        
        self.view.addSubview(self.iconView)
    }
    
    deinit {
        self.iconImageDisposable.dispose()
        self.fileDisposable?.dispose()
    }
    
    func update(context: AccountContext, type: ChatMessageDateAndStatusType, value: MessageReaction.Reaction, file: TelegramMediaFile?, fileId: Int64?, alternativeText: String, isSelected: Bool, count: Int, theme: PresentationTheme, wallpaper: TelegramWallpaper, animationCache: AnimationCache, animationRenderer: MultiAnimationRenderer, animated: Bool) {
        if self.value != value {
            self.value = value
            
            let boundingImageSize = CGSize(width: 8.0, height: 8.0)
            
            let iconFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((boundingImageSize.width - boundingImageSize.width) / 2.0), y: floorToScreenPixels((boundingImageSize.height - boundingImageSize.height) / 2.0)), size: boundingImageSize)
            self.iconView.frame = iconFrame
            if let fileId = fileId ?? file?.fileId.id {
                let animateIdle: Bool
                if case .custom = value {
                    animateIdle = true
                } else {
                    animateIdle = false
                }
                
                let placeholderColor: UIColor
                switch type {
                case .BubbleIncoming:
                    placeholderColor = theme.chat.message.incoming.mediaPlaceholderColor
                case .BubbleOutgoing:
                    placeholderColor = theme.chat.message.incoming.mediaPlaceholderColor
                case .ImageIncoming:
                    placeholderColor = UIColor(white: 1.0, alpha: 0.1)
                case .ImageOutgoing:
                    placeholderColor = UIColor(white: 1.0, alpha: 0.1)
                case .FreeIncoming:
                    placeholderColor = UIColor(white: 0.0, alpha: 0.1)
                case .FreeOutgoing:
                    placeholderColor = UIColor(white: 0.0, alpha: 0.1)
                }
                
                self.iconView.update(
                    size: boundingImageSize,
                    context: context,
                    file: file,
                    fileId: fileId,
                    animationCache: animationCache,
                    animationRenderer: animationRenderer,
                    tintColor: nil,
                    placeholderColor: placeholderColor,
                    animateIdle: animateIdle,
                    reaction: value,
                    transition: .immediate
                )
                if let alternativeTextView = self.alternativeTextView {
                    self.alternativeTextView = nil
                    alternativeTextView.removeFromSuperview()
                }
            } else {
                let alternativeTextView: ImmediateTextView
                if let current = self.alternativeTextView {
                    alternativeTextView = current
                } else {
                    alternativeTextView = ImmediateTextView()
                    alternativeTextView.insets = UIEdgeInsets(top: 1.0, left: 1.0, bottom: 1.0, right: 1.0)
                    self.view.addSubview(alternativeTextView)
                }
                alternativeTextView.attributedText = NSAttributedString(string: alternativeText, font: Font.regular(10.0), textColor: .black)
                let alternativeTextSize = alternativeTextView.updateLayout(CGSize(width: 100.0, height: 100.0))
                alternativeTextView.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((boundingImageSize.width - alternativeTextSize.width) / 2.0), y: floorToScreenPixels((boundingImageSize.height - alternativeTextSize.height) / 2.0)), size: alternativeTextSize)
            }
        }
    }
}

/// The status node's vertical geometry, which is a function of the width the node is FINALLY laid
/// out at and so cannot be settled during the measure pass. Produced by the continue closure.
private struct DateAndStatusVerticalLayout {
    /// Where the date/status row is drawn, relative to the node's origin. Negative when the date
    /// rides up onto the caller's last content line.
    var verticalInset: CGFloat
    /// The node's own height — what the caller reserves below its content.
    var resultingHeight: CGFloat
    /// Frame origin per reaction button, positionally parallel to the layout container's `items`.
    var reactionPositions: [CGPoint]
}

/// Reaction buttons bleed 1pt past the node's leading edge, matching the pill artwork.
let reactionButtonLeadingBleed: CGFloat = -1.0
let reactionButtonSpacing: CGFloat = 6.0

/// Packs the reaction buttons into rows for a node laid out at `width`.
///
/// **LOAD-BEARING — there must be exactly ONE of these.** The measure pass (which reserves the
/// height) and the apply pass (which positions the buttons) each ran their own copy of this loop,
/// against two DIFFERENT widths: measure used `arguments.constrainedSize.width`, apply used the
/// `boundingWidth` handed to the continue closure. Whenever a caller's final width differed from
/// the width it measured with, the two disagreed on the ROW COUNT and the node reserved space for
/// rows it never drew.
///
/// A rich-text message in a **channel** is exactly that case: `ChatMessageRichDataBubbleContentNode`
/// measures the status against its own content width, but the bubble is then widened past that by
/// the author-name header (`ChatMessageBubbleItemNode` seeds `maxContentWidth` from
/// `headerSize.width`). Two short reactions packed onto two rows at the narrow content width and
/// onto one row at the wide bubble width, leaving a blank reaction row of dead space above the date.
///
/// The two copies also disagreed at the SAME width: measure tested `currentRowWidth + item.width`
/// while apply tested a running x that already carried the 6pt inter-item gap and the 1pt leading
/// bleed, so they could break at different points regardless. And an item wider than `width` broke
/// on the FIRST iteration in measure, which counted its height once for the flush and again for the
/// trailing row — two rows reserved for one button. The `!positions.isEmpty` guard below is what
/// retires that: a row break before anything has been placed is not a row.
///
/// Internal rather than file-private only so `ChatMessageDateAndStatusNodeTests` can pin the
/// invariant that the reported `size` really is the extent of the returned `positions`.
func packReactionRows(_ itemSizes: [CGSize], width: CGFloat, topInset: CGFloat) -> (positions: [CGPoint], size: CGSize, lastRowWidth: CGFloat) {
    guard !itemSizes.isEmpty else {
        return ([], CGSize(), 0.0)
    }
    var positions: [CGPoint] = []
    var position = CGPoint(x: reactionButtonLeadingBleed, y: topInset)
    var widestRow: CGFloat = 0.0
    var currentRowWidth: CGFloat = 0.0
    var lastRowHeight: CGFloat = 0.0
    for size in itemSizes {
        if !positions.isEmpty, position.x + size.width > width {
            widestRow = max(widestRow, currentRowWidth)
            position.x = reactionButtonLeadingBleed
            position.y += size.height + reactionButtonSpacing
            currentRowWidth = 0.0
        }
        positions.append(position)
        position.x += size.width + reactionButtonSpacing
        currentRowWidth += (currentRowWidth.isZero ? 0.0 : reactionButtonSpacing) + size.width
        lastRowHeight = size.height
    }
    widestRow = max(widestRow, currentRowWidth)
    let totalHeight = (positions[positions.count - 1].y - topInset) + lastRowHeight
    return (positions, CGSize(width: widestRow, height: totalHeight), currentRowWidth)
}

public class ChatMessageDateAndStatusNode: ASDisplayNode {
    public struct TrailingReactionSettings {
        public var displayInline: Bool
        public var preferAdditionalInset: Bool
        
        public init(displayInline: Bool, preferAdditionalInset: Bool) {
            self.displayInline = displayInline
            self.preferAdditionalInset = preferAdditionalInset
        }
    }
    
    public struct StandaloneReactionSettings {
        public init() {
        }
    }
    
    public enum LayoutInput {
        case trailingContent(contentWidth: CGFloat?, reactionSettings: TrailingReactionSettings?)
        case standalone(reactionSettings: StandaloneReactionSettings?)
        
        public var displayInlineReactions: Bool {
            switch self {
            case let .trailingContent(_, reactionSettings):
                if let reactionSettings = reactionSettings {
                    return reactionSettings.displayInline
                } else {
                    return false
                }
            case let .standalone(reactionSettings):
                if let _ = reactionSettings {
                    return true
                } else {
                    return false
                }
            }
        }
    }
    
    public struct Arguments {
        var context: AccountContext
        var presentationData: ChatPresentationData
        var edited: Bool
        var impressionCount: Int?
        var forwardCount: Int?
        var dateText: String
        var type: ChatMessageDateAndStatusType
        var layoutInput: LayoutInput
        var constrainedSize: CGSize
        var availableReactions: AvailableReactions?
        var savedMessageTags: SavedMessageTags?
        var reactions: [MessageReaction]
        var reactionPeers: [(MessageReaction.Reaction, EnginePeer)]
        var displayAllReactionPeers: Bool
        var areReactionsTags: Bool
        var areStarReactionsEnabled: Bool
        var messageEffect: AvailableMessageEffects.MessageEffect?
        var replyCount: Int
        var starsCount: Int64?
        var tonAmount: Int64?
        var isPinned: Bool
        var hasAutoremove: Bool
        var canViewReactionList: Bool
        var animationCache: AnimationCache
        var animationRenderer: MultiAnimationRenderer
        // Patchgram "Extended Essentials": leading marker drawn before the timestamp.
        var extendedMarker: PatchgramExtendedMarker

        public init(
            context: AccountContext,
            presentationData: ChatPresentationData,
            edited: Bool,
            impressionCount: Int?,
            dateText: String,
            type: ChatMessageDateAndStatusType,
            layoutInput: LayoutInput,
            constrainedSize: CGSize,
            availableReactions: AvailableReactions?,
            savedMessageTags: SavedMessageTags?,
            reactions: [MessageReaction],
            reactionPeers: [(MessageReaction.Reaction, EnginePeer)],
            displayAllReactionPeers: Bool,
            areReactionsTags: Bool,
            areStarReactionsEnabled: Bool,
            messageEffect: AvailableMessageEffects.MessageEffect?,
            replyCount: Int,
            starsCount: Int64?,
            tonAmount: Int64? = nil,
            isPinned: Bool,
            hasAutoremove: Bool,
            canViewReactionList: Bool,
            animationCache: AnimationCache,
            animationRenderer: MultiAnimationRenderer,
            message: EngineMessage? = nil
        ) {
            self.context = context
            self.presentationData = presentationData
            self.edited = edited
            self.impressionCount = impressionCount == 0 ? nil : impressionCount
            self.dateText = dateText
            self.type = type
            self.layoutInput = layoutInput
            self.availableReactions = availableReactions
            self.savedMessageTags = savedMessageTags
            self.constrainedSize = constrainedSize
            self.reactions = reactions
            self.reactionPeers = reactionPeers
            self.displayAllReactionPeers = displayAllReactionPeers
            self.areReactionsTags = areReactionsTags
            self.areStarReactionsEnabled = areStarReactionsEnabled
            self.messageEffect = messageEffect
            self.replyCount = replyCount
            self.starsCount = starsCount
            self.tonAmount = tonAmount
            self.isPinned = isPinned
            self.hasAutoremove = hasAutoremove
            self.canViewReactionList = canViewReactionList
            self.animationCache = animationCache
            self.animationRenderer = animationRenderer
            self.extendedMarker = message.map { patchgramExtendedMarker(for: $0) } ?? .none
            if PatchgramRuntime.showForwardCounts, let message, let channel = message.peers[message.id.peerId] as? TelegramChannel, case .broadcast = channel.info,
               (!presentationData.isPreview || impressionCount != nil),
               let count = message.attributes.lazy.compactMap({ ($0 as? ForwardCountMessageAttribute)?.count }).first, count > 0 {
                self.forwardCount = count
            } else {
                self.forwardCount = nil
            }
        }
    }
    
    private var backgroundNode: ASImageNode?
    private var blurredBackgroundNode: NavigationBackgroundNode?
    // Bubble mode off: the time's plate drawn from glass images (`staticGlassPlate` in the layout).
    private var staticGlassView: StaticGlassBackgroundView?
    private var checkSentNode: ASImageNode?
    private var checkReadNode: ASImageNode?
    private var clockFrameNode: ASImageNode?
    private var clockMinNode: ASImageNode?
    private let dateNode: TextNode
    private var impressionIcon: ASImageNode?
    private var prefixMarkerIcon: ASImageNode?
    private var forwardIcon: ASImageNode?
    private var forwardCountNode: TextNode?
    private var reactionNodes: [MessageReaction.Reaction: StatusReactionNode] = [:]
    private let reactionButtonsContainer = ReactionButtonsAsyncLayoutContainer()
    private var reactionButtonNode: HighlightTrackingButtonNode?
    private var repliesIcon: ASImageNode?
    private var selfExpiringIcon: ASImageNode?
    private var replyCountNode: TextNode?
    private var starsIcon: ASImageNode?
    private var starsCountNode: TextNode?

    private var type: ChatMessageDateAndStatusType?
    private var theme: ChatPresentationThemeData?
    private var layoutSize: CGSize?
    
    private var tapGestureRecognizer: UITapGestureRecognizer?

    public var openReplies: (() -> Void)?
    public var pressed: (() -> Void)? {
        didSet {
            if self.pressed != nil {
                if self.tapGestureRecognizer == nil {
                    let tapGestureRecognizer = UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:)))
                    self.tapGestureRecognizer = tapGestureRecognizer
                    self.view.addGestureRecognizer(tapGestureRecognizer)
                }
            } else if let tapGestureRecognizer = self.tapGestureRecognizer{
                self.tapGestureRecognizer = nil
                self.view.removeGestureRecognizer(tapGestureRecognizer)
            }
        }
    }
    public var reactionSelected: ((ReactionButtonAsyncNode, MessageReaction.Reaction, ContextExtractedContentContainingView?) -> Void)?
    public var openReactionPreview: ((ContextGesture?, ContextExtractedContentContainingView, MessageReaction.Reaction) -> Void)?
    
    override public init() {
        self.dateNode = TextNode()
        self.dateNode.isUserInteractionEnabled = false
        self.dateNode.displaysAsynchronously = false
        self.dateNode.contentsScale = UIScreenScale
        self.dateNode.contentMode = .topLeft
        
        super.init()
        
        self.addSubnode(self.dateNode)
    }
    
    @objc private func tapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            self.pressed?()
        }
    }
    
    public func asyncLayout() -> (_ arguments: Arguments) -> (CGFloat, (CGFloat) -> (CGSize, (ListViewItemUpdateAnimation) -> Void)) {
        let dateLayout = TextNode.asyncLayout(self.dateNode)
        
        var checkReadNode = self.checkReadNode
        var checkSentNode = self.checkSentNode
        var clockFrameNode = self.clockFrameNode
        var clockMinNode = self.clockMinNode
        
        var currentBackgroundNode = self.backgroundNode
        var currentImpressionIcon = self.impressionIcon
        var currentPrefixMarkerIcon = self.prefixMarkerIcon
        var currentRepliesIcon = self.repliesIcon
        var currentStarsIcon = self.starsIcon

        let currentType = self.type
        let currentTheme = self.theme

        let forwardIcon = self.forwardIcon
        let makeForwardCountLayout = TextNode.asyncLayout(self.forwardCountNode)
        let makeReplyCountLayout = TextNode.asyncLayout(self.replyCountNode)
        let makeStarsCountLayout = TextNode.asyncLayout(self.starsCountNode)

        let reactionButtonsContainer = self.reactionButtonsContainer
        
        return { [weak self] arguments in
            // Patchgram "Shot": a zero-sized status collapses the corner for every content node at
            // once — they all lay themselves out around whatever size this returns, so nothing has
            // to know that the timestamp is gone. Two things survive it, and keep the corner with everything
            // else emptied out of it: an extended marker (that a message was deleted or edited is the point
            // of the shot, not chrome to strip) and inline reactions the shot asks for.
            var arguments = arguments
            if arguments.presentationData.theme.theme.patchgramHideMessageStatus {
                // A short message carries its reactions inline in this corner, not in a row of their own, so
                // "Reactions" on with "Time" off keeps the corner for them.
                let keepsReactions = arguments.presentationData.theme.theme.patchgramShotShowsReactions && !arguments.reactions.isEmpty
                if case .none = arguments.extendedMarker, !keepsReactions {
                    return (0.0, { _ in
                        return (CGSize(), { _ in })
                    })
                }
                arguments.dateText = ""
                arguments.edited = false
                arguments.impressionCount = nil
                arguments.forwardCount = nil
                arguments.replyCount = 0
                arguments.starsCount = nil
                arguments.tonAmount = nil
                arguments.isPinned = false
                if !keepsReactions {
                    arguments.reactions = []
                    arguments.reactionPeers = []
                }
                arguments.messageEffect = nil
                // The checkmarks are part of the timestamp, so the outgoing types lose their
                // delivery state along with it.
                switch arguments.type {
                case .BubbleOutgoing:
                    arguments.type = .BubbleIncoming
                case .ImageOutgoing:
                    arguments.type = .ImageIncoming
                case .FreeOutgoing:
                    arguments.type = .FreeIncoming
                case .BubbleIncoming, .ImageIncoming, .FreeIncoming:
                    break
                }
            }

            let dateColor: UIColor
            var backgroundImage: UIImage?
            var blurredBackgroundColor: (UIColor, Bool)?
            var outgoingStatus: ChatMessageDateAndStatusOutgoingType?
            var leftInset: CGFloat
            
            let loadedCheckFullImage: UIImage?
            let loadedCheckPartialImage: UIImage?
            let clockFrameImage: UIImage?
            let clockMinImage: UIImage?
            var impressionImage: UIImage?
            var repliesImage: UIImage?
            var starsImage: UIImage?

            let themeUpdated = arguments.presentationData.theme != currentTheme || arguments.type != currentType
            
            let graphics = PresentationResourcesChat.principalGraphics(theme: arguments.presentationData.theme.theme, wallpaper: arguments.presentationData.theme.wallpaper, bubbleCorners: arguments.presentationData.chatBubbleCorners)
            let isDefaultWallpaper = serviceMessageColorHasDefaultWallpaper(arguments.presentationData.theme.wallpaper)
            let offset: CGFloat = -UIScreenPixel
            
            let checkSize: CGFloat = floor(floor(arguments.presentationData.fontSize.baseDisplaySize * 11.0 / 17.0))
            
            let reactionColors: ReactionButtonComponent.Colors
            switch arguments.type {
            case .BubbleIncoming, .ImageIncoming, .FreeIncoming:
                let themeColors = bubbleColorComponents(theme: arguments.presentationData.theme.theme, incoming: true, wallpaper: !arguments.presentationData.theme.wallpaper.isEmpty)
                
                reactionColors = ReactionButtonComponent.Colors(
                    deselectedBackground: themeColors.reactionInactiveBackground.argb,
                    selectedBackground: themeColors.reactionActiveBackground.argb,
                    deselectedForeground: themeColors.reactionInactiveForeground.argb,
                    selectedForeground: themeColors.reactionActiveForeground.argb,
                    selectedIconTintColor: 0,
                    deselectedStarsBackground: themeColors.reactionStarsInactiveBackground.argb,
                    selectedStarsBackground: themeColors.reactionStarsActiveBackground.argb,
                    deselectedStarsForeground: themeColors.reactionStarsInactiveForeground.argb,
                    selectedStarsForeground: themeColors.reactionStarsActiveForeground.argb,
                    extractedBackground: arguments.presentationData.theme.theme.contextMenu.backgroundColor.argb,
                    extractedForeground: arguments.presentationData.theme.theme.contextMenu.primaryColor.argb,
                    extractedSelectedForeground: arguments.presentationData.theme.theme.overallDarkAppearance ? themeColors.reactionActiveForeground.argb : arguments.presentationData.theme.theme.contextMenu.primaryColor.argb,
                    deselectedMediaPlaceholder: themeColors.reactionInactiveMediaPlaceholder.argb,
                    selectedMediaPlaceholder: themeColors.reactionActiveMediaPlaceholder.argb,
                    isDark: arguments.presentationData.theme.theme.overallDarkAppearance
                )
            case .BubbleOutgoing, .ImageOutgoing, .FreeOutgoing:
                let themeColors = bubbleColorComponents(theme: arguments.presentationData.theme.theme, incoming: false, wallpaper: !arguments.presentationData.theme.wallpaper.isEmpty)
                
                reactionColors = ReactionButtonComponent.Colors(
                    deselectedBackground: themeColors.reactionInactiveBackground.argb,
                    selectedBackground: themeColors.reactionActiveBackground.argb,
                    deselectedForeground: themeColors.reactionInactiveForeground.argb,
                    selectedForeground: themeColors.reactionActiveForeground.argb,
                    selectedIconTintColor: 0,
                    deselectedStarsBackground: themeColors.reactionStarsInactiveBackground.argb,
                    selectedStarsBackground: themeColors.reactionStarsActiveBackground.argb,
                    deselectedStarsForeground: themeColors.reactionStarsInactiveForeground.argb,
                    selectedStarsForeground: themeColors.reactionStarsActiveForeground.argb,
                    extractedBackground: arguments.presentationData.theme.theme.contextMenu.backgroundColor.argb,
                    extractedForeground: arguments.presentationData.theme.theme.contextMenu.primaryColor.argb,
                    extractedSelectedForeground: arguments.presentationData.theme.theme.overallDarkAppearance ? themeColors.reactionActiveForeground.argb : arguments.presentationData.theme.theme.list.itemCheckColors.foregroundColor.argb,
                    deselectedMediaPlaceholder: themeColors.reactionInactiveMediaPlaceholder.argb,
                    selectedMediaPlaceholder: themeColors.reactionActiveMediaPlaceholder.argb,
                    isDark: arguments.presentationData.theme.theme.overallDarkAppearance
                )
            }
            
            switch arguments.type {
            case .BubbleIncoming:
                dateColor = arguments.presentationData.theme.theme.chat.message.incoming.secondaryTextColor
                leftInset = 5.0
                loadedCheckFullImage = PresentationResourcesChat.chatOutgoingFullCheck(arguments.presentationData.theme.theme, size: checkSize)
                loadedCheckPartialImage = PresentationResourcesChat.chatOutgoingPartialCheck(arguments.presentationData.theme.theme, size: checkSize)
                clockFrameImage = graphics.clockBubbleIncomingFrameImage
                clockMinImage = graphics.clockBubbleIncomingMinImage
                if arguments.impressionCount != nil {
                    impressionImage = graphics.incomingDateAndStatusImpressionIcon
                }
                if arguments.replyCount != 0 {
                    repliesImage = graphics.incomingDateAndStatusRepliesIcon
                } else if arguments.isPinned {
                    repliesImage = graphics.incomingDateAndStatusPinnedIcon
                }
                if (arguments.starsCount ?? 0) != 0 {
                    starsImage = graphics.incomingDateAndStatusStarsIcon
                } else if (arguments.tonAmount ?? 0) != 0 {
                    starsImage = graphics.incomingDateAndStatusTonIcon
                }
            case let .BubbleOutgoing(status):
                dateColor = arguments.presentationData.theme.theme.chat.message.outgoing.secondaryTextColor
                outgoingStatus = status
                leftInset = 5.0
                loadedCheckFullImage = PresentationResourcesChat.chatOutgoingFullCheck(arguments.presentationData.theme.theme, size: checkSize)
                loadedCheckPartialImage = PresentationResourcesChat.chatOutgoingPartialCheck(arguments.presentationData.theme.theme, size: checkSize)
                clockFrameImage = graphics.clockBubbleOutgoingFrameImage
                clockMinImage = graphics.clockBubbleOutgoingMinImage
                if arguments.impressionCount != nil {
                    impressionImage = graphics.outgoingDateAndStatusImpressionIcon
                }
                if arguments.replyCount != 0 {
                    repliesImage = graphics.outgoingDateAndStatusRepliesIcon
                } else if arguments.isPinned {
                    repliesImage = graphics.outgoingDateAndStatusPinnedIcon
                }
                if (arguments.starsCount ?? 0)  != 0 {
                    starsImage = graphics.outgoingDateAndStatusStarsIcon
                } else if (arguments.tonAmount ?? 0)  != 0 {
                    starsImage = graphics.outgoingDateAndStatusTonIcon
                }
            case .ImageIncoming:
                dateColor = arguments.presentationData.theme.theme.chat.message.mediaDateAndStatusTextColor
                backgroundImage = graphics.dateAndStatusMediaBackground
                leftInset = 0.0
                loadedCheckFullImage = PresentationResourcesChat.chatMediaFullCheck(arguments.presentationData.theme.theme, size: checkSize)
                loadedCheckPartialImage = PresentationResourcesChat.chatMediaPartialCheck(arguments.presentationData.theme.theme, size: checkSize)
                clockFrameImage = graphics.clockMediaFrameImage
                clockMinImage = graphics.clockMediaMinImage
                if arguments.impressionCount != nil {
                    impressionImage = graphics.mediaImpressionIcon
                }
                if arguments.replyCount != 0 {
                    repliesImage = graphics.mediaRepliesIcon
                } else if arguments.isPinned {
                    repliesImage = graphics.mediaPinnedIcon
                }
                if (arguments.starsCount ?? 0)  != 0 {
                    starsImage = graphics.mediaStarsIcon
                } else if (arguments.tonAmount ?? 0)  != 0 {
                    starsImage = graphics.mediaTonIcon
                }
            case let .ImageOutgoing(status):
                dateColor = arguments.presentationData.theme.theme.chat.message.mediaDateAndStatusTextColor
                outgoingStatus = status
                backgroundImage = graphics.dateAndStatusMediaBackground
                leftInset = 0.0
                loadedCheckFullImage = PresentationResourcesChat.chatMediaFullCheck(arguments.presentationData.theme.theme, size: checkSize)
                loadedCheckPartialImage = PresentationResourcesChat.chatMediaPartialCheck(arguments.presentationData.theme.theme, size: checkSize)
                clockFrameImage = graphics.clockMediaFrameImage
                clockMinImage = graphics.clockMediaMinImage
                if arguments.impressionCount != nil {
                    impressionImage = graphics.mediaImpressionIcon
                }
                if arguments.replyCount != 0 {
                    repliesImage = graphics.mediaRepliesIcon
                } else if arguments.isPinned {
                    repliesImage = graphics.mediaPinnedIcon
                }
                if (arguments.starsCount ?? 0)  != 0 {
                    starsImage = graphics.mediaStarsIcon
                } else if (arguments.tonAmount ?? 0)  != 0 {
                    starsImage = graphics.mediaTonIcon
                }
            case .FreeIncoming:
                let serviceColor = serviceMessageColorComponents(theme: arguments.presentationData.theme.theme, wallpaper: arguments.presentationData.theme.wallpaper)
                dateColor = serviceColor.primaryText
                
                blurredBackgroundColor = (selectDateFillStaticColor(theme: arguments.presentationData.theme.theme, wallpaper: arguments.presentationData.theme.wallpaper), arguments.context.sharedContext.energyUsageSettings.fullTranslucency && dateFillNeedsBlur(theme: arguments.presentationData.theme.theme, wallpaper: arguments.presentationData.theme.wallpaper))
                leftInset = 0.0
                loadedCheckFullImage = PresentationResourcesChat.chatFreeFullCheck(arguments.presentationData.theme.theme, size: checkSize, isDefaultWallpaper: isDefaultWallpaper)
                loadedCheckPartialImage = PresentationResourcesChat.chatFreePartialCheck(arguments.presentationData.theme.theme, size: checkSize, isDefaultWallpaper: isDefaultWallpaper)
                clockFrameImage = graphics.clockFreeFrameImage
                clockMinImage = graphics.clockFreeMinImage
                if arguments.impressionCount != nil {
                    impressionImage = graphics.freeImpressionIcon
                }
                if arguments.replyCount != 0 {
                    repliesImage = graphics.freeRepliesIcon
                } else if arguments.isPinned {
                    repliesImage = graphics.freePinnedIcon
                }
                if (arguments.starsCount ?? 0)  != 0 {
                    starsImage = graphics.freeStarsIcon
                } else if (arguments.tonAmount ?? 0)  != 0 {
                    starsImage = graphics.freeTonIcon
                }
            case let .FreeOutgoing(status):
                let serviceColor = serviceMessageColorComponents(theme: arguments.presentationData.theme.theme, wallpaper: arguments.presentationData.theme.wallpaper)
                dateColor = serviceColor.primaryText
                outgoingStatus = status
                blurredBackgroundColor = (selectDateFillStaticColor(theme: arguments.presentationData.theme.theme, wallpaper: arguments.presentationData.theme.wallpaper), arguments.context.sharedContext.energyUsageSettings.fullTranslucency && dateFillNeedsBlur(theme: arguments.presentationData.theme.theme, wallpaper: arguments.presentationData.theme.wallpaper))
                leftInset = 0.0
                loadedCheckFullImage = PresentationResourcesChat.chatFreeFullCheck(arguments.presentationData.theme.theme, size: checkSize, isDefaultWallpaper: isDefaultWallpaper)
                loadedCheckPartialImage = PresentationResourcesChat.chatFreePartialCheck(arguments.presentationData.theme.theme, size: checkSize, isDefaultWallpaper: isDefaultWallpaper)
                clockFrameImage = graphics.clockFreeFrameImage
                clockMinImage = graphics.clockFreeMinImage
                if arguments.impressionCount != nil {
                    impressionImage = graphics.freeImpressionIcon
                }
                if arguments.replyCount != 0 {
                    repliesImage = graphics.freeRepliesIcon
                } else if arguments.isPinned {
                    repliesImage = graphics.freePinnedIcon
                }
                if (arguments.starsCount ?? 0)  != 0 {
                    starsImage = graphics.freeStarsIcon
                } else if (arguments.tonAmount ?? 0)  != 0 {
                    starsImage = graphics.freeTonIcon
                }
            }
            
            var updatedDateText = arguments.dateText
            // Patchgram: a saved-deleted message shows a trash glyph; an edited message
            // (or one with recorded edit history) shows a pencil glyph *instead of* the
            // "edited" text label.
            var effectiveExtendedMarker = arguments.extendedMarker
            if effectiveExtendedMarker != .deleted, arguments.edited {
                effectiveExtendedMarker = .editHistory
            }
            if effectiveExtendedMarker == .none, arguments.edited {
                updatedDateText = "\(arguments.presentationData.strings.Conversation_MessageEditedLabel) \(updatedDateText)"
            }
            if let impressionCount = arguments.impressionCount {
                updatedDateText = messageCounterString(impressionCount, dateTimeFormat: arguments.presentationData.dateTimeFormat) + " " + updatedDateText
            }

            let dateFont = Font.regular(floor(arguments.presentationData.fontSize.baseDisplaySize * 11.0 / 17.0))
            let dateAttributedString: NSAttributedString
            // Patchgram "Extended Essentials": prepend a tinted trash/pencil glyph before the timestamp.
            // The glyph uses the message's secondary text colour by default, or a custom tint from
            // "Customize" (chosen per marker type).
            let extendedMarkerColor: UIColor
            switch effectiveExtendedMarker {
            case .deleted:
                extendedMarkerColor = PatchgramRuntime.deletedMessageIconColor >= 0 ? UIColor(rgb: UInt32(PatchgramRuntime.deletedMessageIconColor)) : dateColor
            case .editHistory:
                extendedMarkerColor = PatchgramRuntime.editedMessageIconColor >= 0 ? UIColor(rgb: UInt32(PatchgramRuntime.editedMessageIconColor)) : dateColor
            case .none, .ttlViewOnce, .ttlSeconds:
                extendedMarkerColor = dateColor
            }
            let markerImage = patchgramExtendedMarkerImage(effectiveExtendedMarker, color: extendedMarkerColor, fontSize: dateFont.pointSize)
            let forwardImage = arguments.forwardCount.flatMap { _ in
                patchgramForwardCountImage(color: dateColor)
            }
            let prefixMarkerImage = (effectiveExtendedMarker == .deleted || effectiveExtendedMarker == .editHistory) && (impressionImage != nil || forwardImage != nil) ? markerImage : nil
            if let markerImage = markerImage, prefixMarkerImage == nil {
                let mutable = NSMutableAttributedString()
                // The attachment image is centered over its placeholder character's advance,
                // so widen that advance with kerning to reserve room for the glyph plus a
                // small trailing gap before the timestamp.
                // Do not trim this kern to tighten the gap. Narrowing the advance below the image
                // plus a full non-breaking space cuts about a point off the glyph's leading edge —
                // observed on both icons, once each was drawn close to its own canvas edge. The gap
                // is tuned inside the glyph instead, by where the ink sits on its canvas.
                let attachmentString = NSMutableAttributedString(string: "\u{00A0}", attributes: [
                    NSAttributedString.Key.font: dateFont,
                    NSAttributedString.Key.foregroundColor: dateColor,
                    NSAttributedString.Key.attachment: markerImage,
                    NSAttributedString.Key.kern: markerImage.size.width as NSNumber
                ])
                mutable.append(attachmentString)
                if let label = patchgramExtendedMarkerLabel(effectiveExtendedMarker) {
                    // "Shot" empties the timestamp but keeps the marker, so the separator travels
                    // with the thing it separates from.
                    let separator = updatedDateText.isEmpty ? "" : " | "
                    mutable.append(NSAttributedString(string: label + separator, font: dateFont, textColor: dateColor))
                }
                mutable.append(NSAttributedString(string: updatedDateText, font: dateFont, textColor: dateColor))
                dateAttributedString = mutable
            } else {
                dateAttributedString = NSAttributedString(string: updatedDateText, font: dateFont, textColor: dateColor)
            }
            let (date, dateApply) = dateLayout(TextNodeLayoutArguments(attributedString: dateAttributedString, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .middle, constrainedSize: arguments.constrainedSize, alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
            
            let checkOffset = floor(arguments.presentationData.fontSize.baseDisplaySize * 6.0 / 17.0)
            
            let statusWidth: CGFloat
            
            var checkSentFrame: CGRect?
            var checkReadFrame: CGRect?
            
            var clockPosition = CGPoint()
            
            var impressionSize = CGSize()
            var metricPrefixWidth: CGFloat = 0.0
            if let impressionImage = impressionImage {
                if currentImpressionIcon == nil {
                    let iconNode = ASImageNode()
                    iconNode.isLayerBacked = true
                    iconNode.displayWithoutProcessing = true
                    iconNode.displaysAsynchronously = false
                    currentImpressionIcon = iconNode
                }
                impressionSize = impressionImage.size
                metricPrefixWidth = impressionSize.width + 3.0
            } else {
                currentImpressionIcon = nil
            }
            
            let prefixMarkerWidth: CGFloat
            if let prefixMarkerImage = prefixMarkerImage {
                if currentPrefixMarkerIcon == nil {
                    let iconNode = ASImageNode()
                    iconNode.isLayerBacked = true
                    iconNode.displayWithoutProcessing = true
                    iconNode.displaysAsynchronously = false
                    currentPrefixMarkerIcon = iconNode
                }
                prefixMarkerWidth = prefixMarkerImage.size.width + 3.0
                metricPrefixWidth += prefixMarkerWidth
            } else {
                prefixMarkerWidth = 0.0
                currentPrefixMarkerIcon = nil
            }

            let forwardSize: CGSize
            let forwardWidth: CGFloat
            let forwardCountLayout: (TextNodeLayout, () -> TextNode)?
            if let forwardImage, let count = arguments.forwardCount {
                let iconSide = floorToScreenPixels(dateFont.pointSize * 1.7)
                forwardSize = CGSize(width: iconSide, height: iconSide)
                let countText = messageCounterString(count, dateTimeFormat: arguments.presentationData.dateTimeFormat)
                let layout = makeForwardCountLayout(TextNodeLayoutArguments(attributedString: NSAttributedString(string: countText, font: dateFont, textColor: dateColor), backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: arguments.constrainedSize, alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
                forwardCountLayout = layout
                forwardWidth = forwardSize.width + layout.0.size.width + 4.0
                metricPrefixWidth += forwardWidth
            } else {
                forwardSize = .zero
                forwardCountLayout = nil
                forwardWidth = 0.0
            }

            var repliesIconSize = CGSize()
            if let repliesImage = repliesImage {
                if currentRepliesIcon == nil {
                    let iconNode = ASImageNode()
                    iconNode.isLayerBacked = true
                    iconNode.displayWithoutProcessing = true
                    iconNode.displaysAsynchronously = false
                    currentRepliesIcon = iconNode
                }
                repliesIconSize = repliesImage.size
            } else {
                currentRepliesIcon = nil
            }
            
            var starsIconSize = CGSize()
            if let starsImage = starsImage {
                if currentStarsIcon == nil {
                    let iconNode = ASImageNode()
                    iconNode.isLayerBacked = true
                    iconNode.displayWithoutProcessing = true
                    iconNode.displaysAsynchronously = false
                    currentStarsIcon = iconNode
                }
                starsIconSize = starsImage.size
            } else {
                currentStarsIcon = nil
            }
            
            if let outgoingStatus = outgoingStatus {
                switch outgoingStatus {
                case .Sending:
                    statusWidth = floor(floor(arguments.presentationData.fontSize.baseDisplaySize * 13.0 / 17.0))
                    
                    if checkReadNode == nil {
                        checkReadNode = ASImageNode()
                        checkReadNode?.isLayerBacked = true
                        checkReadNode?.displaysAsynchronously = false
                        checkReadNode?.displayWithoutProcessing = true
                    }
                    
                    if checkSentNode == nil {
                        checkSentNode = ASImageNode()
                        checkSentNode?.isLayerBacked = true
                        checkSentNode?.displaysAsynchronously = false
                        checkSentNode?.displayWithoutProcessing = true
                    }
                    
                    if clockFrameNode == nil {
                        clockFrameNode = ASImageNode()
                        clockFrameNode?.isLayerBacked = true
                        clockFrameNode?.displaysAsynchronously = false
                        clockFrameNode?.displayWithoutProcessing = true
                        clockFrameNode?.frame = CGRect(origin: CGPoint(), size: clockFrameImage?.size ?? CGSize())
                    }
                    
                    if clockMinNode == nil {
                        clockMinNode = ASImageNode()
                        clockMinNode?.isLayerBacked = true
                        clockMinNode?.displaysAsynchronously = false
                        clockMinNode?.displayWithoutProcessing = true
                        clockMinNode?.frame = CGRect(origin: CGPoint(), size: clockMinImage?.size ?? CGSize())
                    }
                    clockPosition = CGPoint(x: leftInset + date.size.width + 8.5, y: 7.5 + offset)
                case let .Sent(read):
                    let hideStatus: Bool
                    switch arguments.type {
                        case .BubbleOutgoing, .FreeOutgoing, .ImageOutgoing:
                            hideStatus = false
                        default:
                        hideStatus = arguments.impressionCount != nil
                    }
                    
                    if hideStatus {
                        statusWidth = 0.0
                        
                        checkReadNode = nil
                        checkSentNode = nil
                        clockFrameNode = nil
                        clockMinNode = nil
                    } else {
                        statusWidth = floor(floor(arguments.presentationData.fontSize.baseDisplaySize * 13.0 / 17.0))
                        
                        if checkReadNode == nil {
                            checkReadNode = ASImageNode()
                            checkReadNode?.isLayerBacked = true
                            checkReadNode?.displaysAsynchronously = false
                            checkReadNode?.displayWithoutProcessing = true
                        }
                        
                        if checkSentNode == nil {
                            checkSentNode = ASImageNode()
                            checkSentNode?.isLayerBacked = true
                            checkSentNode?.displaysAsynchronously = false
                            checkSentNode?.displayWithoutProcessing = true
                        }
                        
                        clockFrameNode = nil
                        clockMinNode = nil
                        
                        let checkSize = loadedCheckFullImage!.size
                        
                        if read {
                            checkReadFrame = CGRect(origin: CGPoint(x: leftInset + metricPrefixWidth + date.size.width + 5.0 + statusWidth - checkSize.width, y: 3.0 + offset), size: checkSize)
                        }
                        checkSentFrame = CGRect(origin: CGPoint(x: leftInset + metricPrefixWidth + date.size.width + 5.0 + statusWidth - checkSize.width - checkOffset, y: 3.0 + offset), size: checkSize)
                    }
                case .Failed:
                    statusWidth = 0.0
                    
                    checkReadNode = nil
                    checkSentNode = nil
                    clockFrameNode = nil
                    clockMinNode = nil
                }
            } else {
                statusWidth = 0.0
                
                checkReadNode = nil
                checkSentNode = nil
                clockFrameNode = nil
                clockMinNode = nil
            }
            
            var backgroundInsets = UIEdgeInsets()
            
            if let _ = backgroundImage {
                if currentBackgroundNode == nil {
                    let backgroundNode = ASImageNode()
                    backgroundNode.isLayerBacked = true
                    backgroundNode.displayWithoutProcessing = true
                    backgroundNode.displaysAsynchronously = false
                    currentBackgroundNode = backgroundNode
                }
                backgroundInsets = UIEdgeInsets(top: 2.0, left: 7.0, bottom: 2.0, right: 7.0)
            } else if blurredBackgroundColor != nil {
                backgroundInsets = UIEdgeInsets(top: 2.0, left: 7.0, bottom: 2.0, right: 7.0)
            }

            var replyCountLayoutAndApply: (TextNodeLayout, () -> TextNode)?
            var starsCountLayoutAndApply: (TextNodeLayout, () -> TextNode)?

            let reactionSize: CGFloat = 8.0
            let reactionSpacing: CGFloat = 2.0
            let reactionTrailingSpacing: CGFloat = 6.0

            var reactionInset: CGFloat = 0.0
            
            if arguments.replyCount > 0 {
                let countString: String
                if arguments.replyCount > 1000000 {
                    countString = "\(arguments.replyCount / 1000000)M"
                } else if arguments.replyCount > 1000 {
                    countString = "\(arguments.replyCount / 1000)K"
                } else {
                    countString = "\(arguments.replyCount)"
                }
                
                let layoutAndApply = makeReplyCountLayout(TextNodeLayoutArguments(attributedString: NSAttributedString(string: countString, font: dateFont, textColor: dateColor), backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: 100.0, height: 100.0)))
                reactionInset += 14.0 + layoutAndApply.0.size.width + 4.0
                if arguments.starsCount != nil || arguments.tonAmount != nil {
                    reactionInset += 3.0
                }
                replyCountLayoutAndApply = layoutAndApply
            } else if arguments.isPinned {
                reactionInset += 12.0
            }
            
            if let starsCount = arguments.starsCount, starsCount > 0 {
                let countString: String
                if starsCount > 1000000 {
                    countString = "\(starsCount / 1000000)M"
                } else if starsCount > 1000 {
                    countString = "\(starsCount / 1000)K"
                } else {
                    countString = "\(starsCount)"
                }
                
                let layoutAndApply = makeStarsCountLayout(TextNodeLayoutArguments(attributedString: NSAttributedString(string: countString, font: dateFont, textColor: dateColor), backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: 100.0, height: 100.0)))
                reactionInset += 14.0 + layoutAndApply.0.size.width + 4.0
                starsCountLayoutAndApply = layoutAndApply
            } else if let tonAmount = arguments.tonAmount, tonAmount > 0 {
                let countString = formatTonAmountText(tonAmount, dateTimeFormat: arguments.presentationData.dateTimeFormat)
                let layoutAndApply = makeStarsCountLayout(TextNodeLayoutArguments(attributedString: NSAttributedString(string: countString, font: dateFont, textColor: dateColor), backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: 100.0, height: 100.0)))
                reactionInset += 14.0 + layoutAndApply.0.size.width + 4.0
                starsCountLayoutAndApply = layoutAndApply
            }
            
            if arguments.messageEffect != nil {
                reactionInset += 13.0
            }
            
            leftInset += reactionInset
            
            let layoutSize = CGSize(width: leftInset + metricPrefixWidth + date.size.width + statusWidth + backgroundInsets.left + backgroundInsets.right, height: date.size.height + backgroundInsets.top + backgroundInsets.bottom)
            
            let resultingWidth: CGFloat
            /// Deferred to the continue closure, which is the first point that knows the width the
            /// node is actually laid out at. See `packReactionRows` for why settling the reaction
            /// row count during the measure pass is what produced the blank-reaction-row bug.
            let verticalLayoutForWidth: (CGFloat) -> DateAndStatusVerticalLayout

            let reactionButtonsResult: ReactionButtonsAsyncLayoutContainer.Result
            switch arguments.layoutInput {
            case .standalone:
                resultingWidth = layoutSize.width
                verticalLayoutForWidth = { _ in
                    DateAndStatusVerticalLayout(verticalInset: 0.0, resultingHeight: layoutSize.height, reactionPositions: [])
                }
                reactionButtonsResult = reactionButtonsContainer.update(
                    context: arguments.context,
                    action: { itemNode, value, sourceView in
                        guard let strongSelf = self else {
                            return
                        }
                        strongSelf.reactionSelected?(itemNode, value, sourceView)
                    },
                    reactions: [],
                    colors: reactionColors,
                    isTag: arguments.areReactionsTags,
                    constrainedWidth: arguments.constrainedSize.width
                )
            case let .trailingContent(contentWidth, reactionSettings):
                if let reactionSettings = reactionSettings, !reactionSettings.displayInline {
                    var totalReactionCount: Int = 0
                    for reaction in arguments.reactions {
                        totalReactionCount += Int(reaction.count)
                    }
                    
                    var hadStars = false
                    var mappedReactions = arguments.reactions.map { reaction in
                        var centerAnimation: TelegramMediaFile?
                        var animationFileId: Int64?
                        
                        if case .stars = reaction.value {
                            hadStars = true
                        }
                        
                        switch reaction.value {
                        case .builtin, .stars:
                            if let availableReactions = arguments.availableReactions {
                                for availableReaction in availableReactions.reactions {
                                    if availableReaction.value == reaction.value {
                                        centerAnimation = availableReaction.centerAnimation?._parse()
                                        break
                                    }
                                }
                            }
                        case let .custom(fileId):
                            animationFileId = fileId
                        }
                        
                        var peers: [EnginePeer] = []
                        for (value, peer) in arguments.reactionPeers {
                            if value == reaction.value {
                                if !peers.contains(where: { $0.id == peer.id }) {
                                    peers.append(peer)
                                }
                            }
                        }
                        if !arguments.displayAllReactionPeers {
                            if peers.count != Int(reaction.count) || arguments.reactionPeers.count != totalReactionCount {
                                peers.removeAll()
                            }
                        }
                        
                        var title: String?
                        if arguments.areReactionsTags, let savedMessageTags = arguments.savedMessageTags {
                            for tag in savedMessageTags.tags {
                                if tag.reaction == reaction.value {
                                    title = tag.title
                                }
                            }
                        }
                        
                        return ReactionButtonsAsyncLayoutContainer.Reaction(
                            reaction: ReactionButtonComponent.Reaction(
                                value: reaction.value,
                                centerAnimation: centerAnimation,
                                animationFileId: animationFileId,
                                title: title
                            ),
                            count: Int(reaction.count),
                            peers: arguments.areReactionsTags ? [] : peers,
                            chosenOrder: reaction.chosenOrder
                        )
                    }

                    // Patchgram "Paid Visuals — Stars and GRAM": drop any existing paid (Stars) reaction chips.
                    if PatchgramRuntime.disablePaidVisualsStars {
                        mappedReactions = mappedReactions.filter { reaction in
                            if case .stars = reaction.reaction.value {
                                return false
                            }
                            return true
                        }
                    }

                    // Patchgram "Paid Visuals — Stars and GRAM": never show the synthetic paid (Stars)
                    // reaction button that channels attach to posts.
                    if arguments.areStarReactionsEnabled && !hadStars && !mappedReactions.isEmpty && !PatchgramRuntime.disablePaidVisualsStars {
                        var centerAnimation: TelegramMediaFile?
                        let animationFileId: Int64? = nil
                        
                        if let availableReactions = arguments.availableReactions {
                            for availableReaction in availableReactions.reactions {
                                if availableReaction.value == .stars {
                                    centerAnimation = availableReaction.centerAnimation?._parse()
                                    break
                                }
                            }
                        }
                        
                        mappedReactions.insert(ReactionButtonsAsyncLayoutContainer.Reaction(
                            reaction: ReactionButtonComponent.Reaction(
                                value: .stars,
                                centerAnimation: centerAnimation,
                                animationFileId: animationFileId,
                                title: nil
                            ),
                            count: 0,
                            peers: [],
                            chosenOrder: nil
                        ), at: 0)
                    }
                    
                    reactionButtonsResult = reactionButtonsContainer.update(
                        context: arguments.context,
                        action: { itemNode, value, sourceView in
                            guard let strongSelf = self else {
                                return
                            }
                            strongSelf.reactionSelected?(itemNode, value, sourceView)
                        },
                        reactions: mappedReactions,
                        colors: reactionColors,
                        isTag: arguments.areReactionsTags,
                        constrainedWidth: arguments.constrainedSize.width
                    )
                } else {
                    reactionButtonsResult = reactionButtonsContainer.update(
                        context: arguments.context,
                        action: { itemNode, value, sourceView in
                            guard let strongSelf = self else {
                                return
                            }
                            strongSelf.reactionSelected?(itemNode, value, sourceView)
                        },
                        reactions: [],
                        colors: reactionColors,
                        isTag: arguments.areReactionsTags,
                        constrainedWidth: arguments.constrainedSize.width
                    )
                }
                
                let itemSizes = reactionButtonsResult.items.map { $0.size }
                let hasReactionButtons = !itemSizes.isEmpty

                var additionalVerticalInset: CGFloat = 0.0
                let verticalReactionsInset: CGFloat
                if !hasReactionButtons {
                    verticalReactionsInset = 0.0
                } else if let reactionSettings {
                    if reactionSettings.preferAdditionalInset {
                        verticalReactionsInset = 8.0
                        additionalVerticalInset += 1.0
                    } else {
                        verticalReactionsInset = 3.0
                    }
                } else {
                    verticalReactionsInset = 0.0
                }

                // The measure pass packs only to PROPOSE a width. The height and the button
                // positions are settled by `verticalLayoutForWidth` below, at the real width — the
                // two must never be derived from different packings.
                let suggestedPack = packReactionRows(itemSizes, width: arguments.constrainedSize.width, topInset: verticalReactionsInset)

                if !hasReactionButtons {
                    if let contentWidth, contentWidth + layoutSize.width <= arguments.constrainedSize.width {
                        resultingWidth = contentWidth + layoutSize.width
                    } else {
                        resultingWidth = layoutSize.width
                    }
                } else if suggestedPack.lastRowWidth + layoutSize.width > arguments.constrainedSize.width {
                    resultingWidth = max(layoutSize.width, suggestedPack.size.width)
                } else {
                    resultingWidth = max(layoutSize.width + suggestedPack.lastRowWidth, suggestedPack.size.width)
                }

                verticalLayoutForWidth = { width in
                    guard hasReactionButtons else {
                        // No reactions: the date either trails on the caller's last content line
                        // (riding up by a negative inset, reserving nothing) or drops below it.
                        // Keyed on the measure-time constraint deliberately — this decision has no
                        // apply-side counterpart to disagree with, since the date is right-aligned
                        // at `boundingWidth` either way.
                        if let contentWidth, contentWidth + layoutSize.width <= arguments.constrainedSize.width {
                            return DateAndStatusVerticalLayout(verticalInset: -layoutSize.height, resultingHeight: 0.0, reactionPositions: [])
                        }
                        return DateAndStatusVerticalLayout(verticalInset: 0.0, resultingHeight: layoutSize.height, reactionPositions: [])
                    }

                    let pack = packReactionRows(itemSizes, width: width, topInset: verticalReactionsInset)
                    let verticalInset: CGFloat
                    let resultingHeight: CGFloat
                    if pack.lastRowWidth + layoutSize.width > width {
                        // The date does not fit beside the final reaction row, so it takes its own
                        // line underneath.
                        resultingHeight = verticalReactionsInset + pack.size.height + 1.0 + layoutSize.height
                        verticalInset = verticalReactionsInset + pack.size.height + 3.0
                    } else {
                        // The date shares the final reaction row, bottom-aligned against it.
                        verticalInset = verticalReactionsInset + pack.size.height - layoutSize.height + additionalVerticalInset
                        resultingHeight = verticalReactionsInset + pack.size.height + 1.0
                    }
                    return DateAndStatusVerticalLayout(verticalInset: verticalInset, resultingHeight: resultingHeight, reactionPositions: pack.positions)
                }
            }
            
            return (resultingWidth, { boundingWidth in
                // The one evaluation point: the reserved height returned here and the button
                // positions used in the apply closure come from the SAME packing at the SAME width.
                let verticalLayout = verticalLayoutForWidth(boundingWidth)
                let verticalInset = verticalLayout.verticalInset
                return (CGSize(width: boundingWidth, height: verticalLayout.resultingHeight), { animation in
                    if let strongSelf = self {
                        let leftOffset = boundingWidth - layoutSize.width
                        
                        strongSelf.theme = arguments.presentationData.theme
                        strongSelf.type = arguments.type
                        strongSelf.layoutSize = layoutSize
                        
                        let reactionButtons = reactionButtonsResult.apply(
                            animation,
                            ReactionButtonsAsyncLayoutContainer.Arguments(
                                animationCache: arguments.animationCache,
                                animationRenderer: arguments.animationRenderer
                            )
                        )
                        
                        // Positions come from the packing that also produced the reserved height —
                        // NOT re-derived here. `reactionButtons.items` is positionally parallel to
                        // the `reactionButtonsResult.items` that were packed (both are built from
                        // one `applyItems` list in `ReactionButtonsAsyncLayoutContainer.update`), so
                        // the index lines up; the guard keeps a future divergence from crashing.
                        for (index, item) in reactionButtons.items.enumerated() {
                            guard index < verticalLayout.reactionPositions.count else {
                                break
                            }
                            let reactionButtonPosition = verticalLayout.reactionPositions[index]

                            if item.node.view.superview != strongSelf.view {
                                assert(item.node.view.superview == nil)
                                strongSelf.view.addSubview(item.node.view)
                                item.node.view.frame = CGRect(origin: reactionButtonPosition, size: item.size)
                                
                                if animation.isAnimated {
                                    item.node.view.layer.animateScale(from: 0.01, to: 1.0, duration: 0.4, timingFunction: kCAMediaTimingFunctionSpring)
                                    item.node.view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                                }
                            } else {
                                animation.animator.updateFrame(layer: item.node.view.layer, frame: CGRect(origin: reactionButtonPosition, size: item.size), completion: nil)
                            }
                            
                            let itemValue = item.value
                            let itemNode = item.node
                            item.node.view.isGestureEnabled = true
                            let canViewReactionList = arguments.canViewReactionList
                            item.node.view.activateAfterCompletion = !canViewReactionList
                            item.node.view.activated = { [weak itemNode] gesture, _ in
                                guard let strongSelf = self else {
                                    return
                                }
                                guard let itemNode = itemNode else {
                                    return
                                }
                                
                                if let openReactionPreview = strongSelf.openReactionPreview {
                                    openReactionPreview(gesture, itemNode.view.containerView, itemValue)
                                } else {
                                    gesture.cancel()
                                }
                            }
                        }

                        for node in reactionButtons.removedNodes {
                            if animation.isAnimated {
                                node.view.layer.animateScale(from: 1.0, to: 0.01, duration: 0.2, removeOnCompletion: false)
                                node.view.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { _ in
                                    node.view.removeFromSuperview()
                                })
                            } else {
                                node.view.removeFromSuperview()
                            }
                        }
                        
                        // Bubble mode off: the time's plate is glass drawn from images: over media the dark media glass (the
                        // time and checks over a picture are white), under stickers and round videos the page's glass.
                        var staticGlassPlate: (tint: StaticGlassTint, isDark: Bool)?
                        if !arguments.presentationData.chatBubbleCorners.bubbleMode {
                            if backgroundImage != nil {
                                staticGlassPlate = (.media, true)
                            } else if blurredBackgroundColor != nil {
                                staticGlassPlate = (.panel, arguments.presentationData.theme.theme.overallDarkAppearance)
                            }
                        }
                        
                        if backgroundImage != nil && staticGlassPlate == nil {
                            if let currentBackgroundNode = currentBackgroundNode {
                                if currentBackgroundNode.supernode == nil {
                                    strongSelf.backgroundNode = currentBackgroundNode
                                    currentBackgroundNode.image = backgroundImage
                                    strongSelf.insertSubnode(currentBackgroundNode, at: 0)
                                } else if themeUpdated {
                                    currentBackgroundNode.image = backgroundImage
                                }
                            }
                            if let backgroundNode = strongSelf.backgroundNode {
                                animation.animator.updateFrame(layer: backgroundNode.layer, frame: CGRect(origin: CGPoint(), size: layoutSize), completion: nil)
                            }
                        } else {
                            if let backgroundNode = strongSelf.backgroundNode {
                                backgroundNode.removeFromSupernode()
                                strongSelf.backgroundNode = nil
                            }
                        }

                        if let blurredBackgroundColor = blurredBackgroundColor, staticGlassPlate == nil {
                            if let blurredBackgroundNode = strongSelf.blurredBackgroundNode {
                                blurredBackgroundNode.updateColor(color: blurredBackgroundColor.0, enableBlur: blurredBackgroundColor.1, transition: .immediate)
                                animation.animator.updateFrame(layer: blurredBackgroundNode.layer, frame: CGRect(origin: CGPoint(), size: layoutSize), completion: nil)
                                blurredBackgroundNode.update(size: blurredBackgroundNode.bounds.size, cornerRadius: blurredBackgroundNode.bounds.height / 2.0, animator: animation.animator)
                            } else {
                                let blurredBackgroundNode = NavigationBackgroundNode(color: blurredBackgroundColor.0, enableBlur: blurredBackgroundColor.1)
                                strongSelf.blurredBackgroundNode = blurredBackgroundNode
                                strongSelf.insertSubnode(blurredBackgroundNode, at: 0)
                                blurredBackgroundNode.frame = CGRect(origin: CGPoint(), size: layoutSize)
                                blurredBackgroundNode.update(size: blurredBackgroundNode.bounds.size, cornerRadius: blurredBackgroundNode.bounds.height / 2.0, transition: .immediate)
                            }
                        } else if let blurredBackgroundNode = strongSelf.blurredBackgroundNode {
                            strongSelf.blurredBackgroundNode = nil
                            blurredBackgroundNode.removeFromSupernode()
                        }
                        
                        if let staticGlassPlate {
                            let glassView: StaticGlassBackgroundView
                            var glassAnimation = animation
                            if let current = strongSelf.staticGlassView {
                                glassView = current
                            } else {
                                glassAnimation = .None
                                glassView = StaticGlassBackgroundView()
                                glassView.isUserInteractionEnabled = false
                                strongSelf.staticGlassView = glassView
                                strongSelf.view.insertSubview(glassView, at: 0)
                            }
                            let plateFrame = CGRect(origin: CGPoint(), size: layoutSize)
                            glassAnimation.animator.updateFrame(layer: glassView.layer, frame: plateFrame, completion: nil)
                            glassView.update(size: layoutSize, cornerRadius: layoutSize.height * 0.5, isDark: staticGlassPlate.isDark, tint: staticGlassPlate.tint, updateFrame: { view, frame in
                                glassAnimation.animator.updateFrame(layer: view.layer, frame: frame, completion: nil)
                            })
                        } else if let glassView = strongSelf.staticGlassView {
                            strongSelf.staticGlassView = nil
                            glassView.removeFromSuperview()
                        }
                        
                        let _ = dateApply()
                        
                        let statusRowY = backgroundInsets.top + 1.0 + offset + verticalInset
                        if let currentPrefixMarkerIcon = currentPrefixMarkerIcon, let prefixMarkerImage = prefixMarkerImage {
                            let markerFrame = CGRect(origin: CGPoint(x: leftOffset + leftInset + backgroundInsets.left, y: statusRowY + floor((date.size.height - prefixMarkerImage.size.height) / 2.0)), size: prefixMarkerImage.size)
                            currentPrefixMarkerIcon.image = prefixMarkerImage
                            if currentPrefixMarkerIcon.supernode == nil {
                                strongSelf.prefixMarkerIcon = currentPrefixMarkerIcon
                                strongSelf.addSubnode(currentPrefixMarkerIcon)
                                currentPrefixMarkerIcon.frame = markerFrame
                            } else {
                                animation.animator.updateFrame(layer: currentPrefixMarkerIcon.layer, frame: markerFrame, completion: nil)
                            }
                        } else if let prefixMarkerIcon = strongSelf.prefixMarkerIcon {
                            prefixMarkerIcon.removeFromSupernode()
                            strongSelf.prefixMarkerIcon = nil
                        }

                        if let forwardImage, let (countLayout, countApply) = forwardCountLayout {
                            let iconNode = forwardIcon ?? ASImageNode()
                            if iconNode.supernode == nil {
                                iconNode.isLayerBacked = true
                                iconNode.displayWithoutProcessing = true
                                iconNode.displaysAsynchronously = false
                                strongSelf.addSubnode(iconNode)
                                strongSelf.forwardIcon = iconNode
                            }
                            iconNode.image = forwardImage
                            let x = leftOffset + leftInset + backgroundInsets.left + prefixMarkerWidth
                            let frame = CGRect(x: x, y: statusRowY + floor((date.size.height - forwardSize.height) / 2.0), width: forwardSize.width, height: forwardSize.height)
                            animation.animator.updateFrame(layer: iconNode.layer, frame: frame, completion: nil)
                            let countNode = countApply()
                            if strongSelf.forwardCountNode !== countNode {
                                strongSelf.forwardCountNode?.removeFromSupernode()
                                strongSelf.addSubnode(countNode)
                                strongSelf.forwardCountNode = countNode
                            }
                            let countFrame = CGRect(origin: CGPoint(x: x + forwardSize.width, y: statusRowY), size: countLayout.size)
                            animation.animator.updateFrame(layer: countNode.layer, frame: countFrame, completion: nil)
                        } else {
                            strongSelf.forwardIcon?.removeFromSupernode()
                            strongSelf.forwardIcon = nil
                            strongSelf.forwardCountNode?.removeFromSupernode()
                            strongSelf.forwardCountNode = nil
                        }

                        if let currentImpressionIcon = currentImpressionIcon {
                            let impressionIconFrame = CGRect(origin: CGPoint(x: leftOffset + leftInset + backgroundInsets.left + prefixMarkerWidth + forwardWidth, y: statusRowY + floor((date.size.height - impressionSize.height) / 2.0)), size: impressionSize)
                            currentImpressionIcon.displaysAsynchronously = false
                            if currentImpressionIcon.image !== impressionImage {
                                currentImpressionIcon.image = impressionImage
                            }
                            if currentImpressionIcon.supernode == nil {
                                strongSelf.impressionIcon = currentImpressionIcon
                                strongSelf.addSubnode(currentImpressionIcon)
                                currentImpressionIcon.frame = impressionIconFrame
                            } else {
                                animation.animator.updateFrame(layer: currentImpressionIcon.layer, frame: impressionIconFrame, completion: nil)
                            }
                        } else if let impressionIcon = strongSelf.impressionIcon {
                            impressionIcon.removeFromSupernode()
                            strongSelf.impressionIcon = nil
                        }
                        
                        animation.animator.updateFrame(layer: strongSelf.dateNode.layer, frame: CGRect(origin: CGPoint(x: leftOffset + leftInset + backgroundInsets.left + metricPrefixWidth, y: statusRowY), size: date.size), completion: nil)
                        
                        if let clockFrameNode = clockFrameNode {
                            let clockPosition = CGPoint(x: leftOffset + backgroundInsets.left + clockPosition.x + reactionInset, y: backgroundInsets.top + clockPosition.y + verticalInset)
                            if strongSelf.clockFrameNode == nil {
                                strongSelf.clockFrameNode = clockFrameNode
                                clockFrameNode.image = clockFrameImage
                                strongSelf.addSubnode(clockFrameNode)
                                
                                clockFrameNode.position = clockPosition
                            } else {
                                if themeUpdated {
                                    clockFrameNode.image = clockFrameImage
                                }
                                animation.animator.updatePosition(layer: clockFrameNode.layer, position: clockPosition, completion: nil)
                            }
                            if let clockFrameNode = strongSelf.clockFrameNode {
                                maybeAddRotationAnimation(clockFrameNode.layer, duration: 6.0)
                            }
                        } else if let clockFrameNode = strongSelf.clockFrameNode {
                            clockFrameNode.removeFromSupernode()
                            strongSelf.clockFrameNode = nil
                        }
                        
                        if let clockMinNode = clockMinNode {
                            let clockMinPosition = CGPoint(x: leftOffset + backgroundInsets.left + clockPosition.x + reactionInset, y: backgroundInsets.top + clockPosition.y + verticalInset)
                            if strongSelf.clockMinNode == nil {
                                strongSelf.clockMinNode = clockMinNode
                                clockMinNode.image = clockMinImage
                                strongSelf.addSubnode(clockMinNode)
                                
                                clockMinNode.position = clockMinPosition
                            } else {
                                if themeUpdated {
                                    clockMinNode.image = clockMinImage
                                }
                                animation.animator.updatePosition(layer: clockMinNode.layer, position: clockMinPosition, completion: nil)
                            }
                            if let clockMinNode = strongSelf.clockMinNode {
                                maybeAddRotationAnimation(clockMinNode.layer, duration: 1.0)
                            }
                        } else if let clockMinNode = strongSelf.clockMinNode {
                            clockMinNode.removeFromSupernode()
                            strongSelf.clockMinNode = nil
                        }
                        
                        if let checkSentNode = checkSentNode, let checkReadNode = checkReadNode {
                            var animateSentNode = false
                            if strongSelf.checkSentNode == nil {
                                checkSentNode.image = loadedCheckFullImage
                                strongSelf.checkSentNode = checkSentNode
                                strongSelf.addSubnode(checkSentNode)
                                animateSentNode = animation.isAnimated
                            } else if themeUpdated {
                                checkSentNode.image = loadedCheckFullImage
                            }
                            
                            if let checkSentFrame = checkSentFrame {
                                let actualCheckSentFrame = checkSentFrame.offsetBy(dx: leftOffset + backgroundInsets.left + reactionInset, dy: backgroundInsets.top + verticalInset)
                                
                                if checkSentNode.isHidden {
                                    animateSentNode = animation.isAnimated
                                    checkSentNode.isHidden = false
                                    checkSentNode.frame = actualCheckSentFrame
                                } else {
                                    animation.animator.updateFrame(layer: checkSentNode.layer, frame: actualCheckSentFrame, completion: nil)
                                }
                            } else {
                                checkSentNode.isHidden = true
                            }
                            
                            var animateReadNode = false
                            if strongSelf.checkReadNode == nil {
                                animateReadNode = animation.isAnimated
                                checkReadNode.image = loadedCheckPartialImage
                                strongSelf.checkReadNode = checkReadNode
                                strongSelf.addSubnode(checkReadNode)
                            } else if themeUpdated {
                                checkReadNode.image = loadedCheckPartialImage
                            }
                        
                            if let checkReadFrame = checkReadFrame {
                                if checkReadNode.isHidden {
                                    animateReadNode = animation.isAnimated
                                    checkReadNode.frame = checkReadFrame.offsetBy(dx: leftOffset + backgroundInsets.left + reactionInset, dy: backgroundInsets.top + verticalInset)
                                } else {
                                    animation.animator.updateFrame(layer: checkReadNode.layer, frame: checkReadFrame.offsetBy(dx: leftOffset + backgroundInsets.left + reactionInset, dy: backgroundInsets.top + verticalInset), completion: nil)
                                }
                                checkReadNode.isHidden = false
                            } else {
                                checkReadNode.isHidden = true
                            }
                            
                            if animateSentNode {
                                strongSelf.checkSentNode?.layer.animateScale(from: 1.3, to: 1.0, duration: 0.1)
                            }
                            if animateReadNode {
                                strongSelf.checkReadNode?.layer.animateScale(from: 1.3, to: 1.0, duration: 0.1)
                            }
                        } else if let checkSentNode = strongSelf.checkSentNode, let checkReadNode = strongSelf.checkReadNode {
                            checkSentNode.removeFromSupernode()
                            checkReadNode.removeFromSupernode()
                            strongSelf.checkSentNode = nil
                            strongSelf.checkReadNode = nil
                        }
                        
                        var reactionOffset: CGFloat = leftOffset + leftInset - reactionInset + backgroundInsets.left
                        
                        if let messageEffect = arguments.messageEffect {
                            var validReactions = Set<MessageReaction.Reaction>()
                            do {
                                let node: StatusReactionNode
                                var animateNode = true
                                if let current = strongSelf.reactionNodes[.custom(messageEffect.id)] {
                                    node = current
                                } else {
                                    animateNode = false
                                    node = StatusReactionNode()
                                    strongSelf.reactionNodes[.custom(messageEffect.id)] = node
                                }
                                validReactions.insert(.custom(messageEffect.id))
                                
                                var centerAnimation: TelegramMediaFile?
                                
                                centerAnimation = messageEffect.staticIcon?._parse()
                                
                                node.update(
                                    context: arguments.context,
                                    type: arguments.type,
                                    value: .custom(messageEffect.id),
                                    file: centerAnimation,
                                    fileId: centerAnimation?.fileId.id,
                                    alternativeText: messageEffect.emoticon,
                                    isSelected: false,
                                    count: 0,
                                    theme: arguments.presentationData.theme.theme,
                                    wallpaper: arguments.presentationData.theme.wallpaper,
                                    animationCache: arguments.animationCache,
                                    animationRenderer: arguments.animationRenderer,
                                    animated: false
                                )
                                if node.supernode == nil {
                                    strongSelf.addSubnode(node)
                                    if animation.isAnimated {
                                        node.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                                    }
                                }
                                let nodeFrame = CGRect(origin: CGPoint(x: reactionOffset, y: backgroundInsets.top + offset + 3.0 + UIScreenPixel + verticalInset), size: CGSize(width: reactionSize, height: reactionSize))
                                if animateNode {
                                    animation.animator.updateFrame(layer: node.layer, frame: nodeFrame, completion: nil)
                                } else {
                                    node.frame = nodeFrame
                                }
                                reactionOffset += reactionSize + reactionSpacing
                            }
                            if !arguments.reactions.isEmpty {
                                reactionOffset += reactionTrailingSpacing
                            }
                            
                            var removeIds: [MessageReaction.Reaction] = []
                            for (id, node) in strongSelf.reactionNodes {
                                if !validReactions.contains(id) {
                                    removeIds.append(id)
                                    if animation.isAnimated {
                                        node.layer.animateScale(from: 1.0, to: 0.1, duration: 0.2, removeOnCompletion: false)
                                        node.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak node] _ in
                                            node?.layer.removeAllAnimations()
                                            node?.removeFromSupernode()
                                        })
                                    } else {
                                        node.removeFromSupernode()
                                    }
                                }
                            }
                            for id in removeIds {
                                strongSelf.reactionNodes.removeValue(forKey: id)
                            }
                        } else {
                            var removeIds: [MessageReaction.Reaction] = []
                            for (id, node) in strongSelf.reactionNodes {
                                removeIds.append(id)
                                if animation.isAnimated {
                                    node.layer.animateScale(from: 1.0, to: 0.1, duration: 0.2, removeOnCompletion: false)
                                    node.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak node] _ in
                                        node?.layer.removeAllAnimations()
                                        node?.removeFromSupernode()
                                    })
                                } else {
                                    node.removeFromSupernode()
                                }
                            }
                            for id in removeIds {
                                strongSelf.reactionNodes.removeValue(forKey: id)
                            }
                        }
                        
                        if let currentRepliesIcon = currentRepliesIcon {
                            currentRepliesIcon.displaysAsynchronously = false
                            if currentRepliesIcon.image !== repliesImage {
                                currentRepliesIcon.image = repliesImage
                            }
                            if currentRepliesIcon.supernode == nil {
                                strongSelf.repliesIcon = currentRepliesIcon
                                strongSelf.addSubnode(currentRepliesIcon)
                                if animation.isAnimated {
                                    currentRepliesIcon.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.15)
                                }
                            }
                            let repliesIconFrame = CGRect(origin: CGPoint(x: reactionOffset - 2.0, y: backgroundInsets.top + offset + verticalInset + floor((date.size.height - repliesIconSize.height) / 2.0)), size: repliesIconSize)
                            animation.animator.updateFrame(layer: currentRepliesIcon.layer, frame: repliesIconFrame, completion: nil)
                            reactionOffset += 9.0
                        } else if let repliesIcon = strongSelf.repliesIcon {
                            strongSelf.repliesIcon = nil
                            if animation.isAnimated {
                                repliesIcon.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak repliesIcon] _ in
                                    repliesIcon?.removeFromSupernode()
                                })
                            } else {
                                repliesIcon.removeFromSupernode()
                            }
                        }
                        
                        if let (layout, apply) = replyCountLayoutAndApply {
                            let node = apply()
                            if strongSelf.replyCountNode !== node {
                                strongSelf.replyCountNode?.removeFromSupernode()
                                strongSelf.addSubnode(node)
                                strongSelf.replyCountNode = node
                                if animation.isAnimated {
                                    node.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.15)
                                }
                            }
                            let replyCountFrame = CGRect(origin: CGPoint(x: reactionOffset + 4.0, y: backgroundInsets.top + 1.0 + offset + verticalInset), size: layout.size)
                            animation.animator.updateFrame(layer: node.layer, frame: replyCountFrame, completion: nil)
                            reactionOffset += 4.0 + layout.size.width
                            if currentStarsIcon != nil {
                                reactionOffset += 8.0
                            }
                        } else if let replyCountNode = strongSelf.replyCountNode {
                            strongSelf.replyCountNode = nil
                            if animation.isAnimated {
                                replyCountNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak replyCountNode] _ in
                                    replyCountNode?.removeFromSupernode()
                                })
                            } else {
                                replyCountNode.removeFromSupernode()
                            }
                        }
                        
                        if let currentStarsIcon = currentStarsIcon {
                            currentStarsIcon.displaysAsynchronously = false
                            if currentStarsIcon.image !== starsImage {
                                currentStarsIcon.image = starsImage
                            }
                            if currentStarsIcon.supernode == nil {
                                strongSelf.starsIcon = currentStarsIcon
                                strongSelf.addSubnode(currentStarsIcon)
                                if animation.isAnimated {
                                    currentStarsIcon.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.15)
                                }
                            }
                            let starsIconFrame = CGRect(origin: CGPoint(x: reactionOffset - 2.0, y: backgroundInsets.top + offset + verticalInset + floor((date.size.height - starsIconSize.height) / 2.0)), size: starsIconSize)
                            animation.animator.updateFrame(layer: currentStarsIcon.layer, frame: starsIconFrame, completion: nil)
                            reactionOffset += 9.0
                        } else if let starsIcon = strongSelf.starsIcon {
                            strongSelf.starsIcon = nil
                            if animation.isAnimated {
                                starsIcon.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak starsIcon] _ in
                                    starsIcon?.removeFromSupernode()
                                })
                            } else {
                                starsIcon.removeFromSupernode()
                            }
                        }
                        
                        if let (layout, apply) = starsCountLayoutAndApply {
                            let node = apply()
                            if strongSelf.starsCountNode !== node {
                                strongSelf.starsCountNode?.removeFromSupernode()
                                strongSelf.addSubnode(node)
                                strongSelf.starsCountNode = node
                                if animation.isAnimated {
                                    node.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.15)
                                }
                            }
                            let starsCountFrame = CGRect(origin: CGPoint(x: reactionOffset + 4.0, y: backgroundInsets.top + 1.0 + offset + verticalInset), size: layout.size)
                            animation.animator.updateFrame(layer: node.layer, frame: starsCountFrame, completion: nil)
                            reactionOffset += 4.0 + layout.size.width
                        } else if let starsCountNode = strongSelf.starsCountNode {
                            strongSelf.starsCountNode = nil
                            if animation.isAnimated {
                                starsCountNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak starsCountNode] _ in
                                    starsCountNode?.removeFromSupernode()
                                })
                            } else {
                                starsCountNode.removeFromSupernode()
                            }
                        }
                    }
                })
            })
        }
    }
    
    public static func asyncLayout(_ node: ChatMessageDateAndStatusNode?) -> (_ arguments: Arguments) -> (CGFloat, (CGFloat) -> (CGSize, (ListViewItemUpdateAnimation) -> ChatMessageDateAndStatusNode)) {
        let currentLayout = node?.asyncLayout()
        return { arguments in
            let resultNode: ChatMessageDateAndStatusNode
            let resultSuggestedWidthAndContinue: (CGFloat, (CGFloat) -> (CGSize, (ListViewItemUpdateAnimation) -> Void))
            if let node = node, let currentLayout = currentLayout {
                resultNode = node
                resultSuggestedWidthAndContinue = currentLayout(arguments)
            } else {
                resultNode = ChatMessageDateAndStatusNode()
                resultSuggestedWidthAndContinue = resultNode.asyncLayout()(arguments)
            }
            
            return (resultSuggestedWidthAndContinue.0, { boundingWidth in
                let (size, apply) = resultSuggestedWidthAndContinue.1(boundingWidth)
                return (size, { animation in
                    apply(animation)
                    
                    return resultNode
                })
            })
        }
    }
    
    public func reactionView(value: MessageReaction.Reaction) -> UIView? {
        for (key, button) in self.reactionButtonsContainer.buttons {
            if key == value {
                return button.view.iconView
            }
        }
        return nil
    }
    
    public func messageEffectTargetView() -> UIView? {
        for (_, node) in self.reactionNodes {
            return node.iconView
        }
        return nil
    }
    
    override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        for (_, button) in self.reactionButtonsContainer.buttons {
            if button.view.frame.contains(point) {
                if let result = button.view.hitTest(self.view.convert(point, to: button.view), with: event) {
                    return result
                }
            }
        }
        if self.pressed != nil {
            if self.bounds.contains(point) {
                return self.view
            }
        }
        return nil
    }
}

public func shouldDisplayInlineDateReactions(message: EngineMessage, isPremium: Bool, forceInline: Bool) -> Bool {
    // Patchgram: "Hide Reaction" moves reactions out of the buttons under a message and into the
    // status line beside the timestamp, where they render as small counters. Telegram itself stopped
    // using this layout, but the code path is still wired through every bubble content node, so the
    // setting is a single return rather than a change at each call site.
    return PatchgramRuntime.hideReactions
}
