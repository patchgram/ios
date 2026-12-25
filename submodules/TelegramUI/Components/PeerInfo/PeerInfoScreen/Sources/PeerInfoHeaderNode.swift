import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramCore
import AvatarNode
import AccountContext
import SwiftSignalKit
import TelegramPresentationData
import PhotoResources
import PeerAvatarGalleryUI
import TelegramStringFormatting
import PhoneNumberFormat
import ActivityIndicator
import TelegramUniversalVideoContent
import GalleryUI
import UniversalMediaPlayer
import RadialStatusNode
import TelegramUIPreferences
import PeerInfoAvatarListNode
import AnimationUI
import ContextUI
import ManagedAnimationNode
import ComponentFlow
import EmojiStatusComponent
import PatchgramBadgeStrip
import AnimationCache
import MultiAnimationRenderer
import ComponentDisplayAdapters
import ChatTitleView
import AppBundle
import AvatarVideoNode
import PeerInfoVisualMediaPaneNode
import AvatarStoryIndicatorComponent
import ComponentDisplayAdapters
import ChatAvatarNavigationNode
import MultiScaleTextNode
import PeerInfoCoverComponent
import PeerInfoPaneNode
import MultilineTextComponent
import PeerInfoRatingComponent
import UndoUI
import ProfileLevelInfoScreen
import PlainButtonComponent
import BundleIconComponent
import MarqueeComponent
import EdgeEffect
import PatchgramLegacyUI
import LocalizedPeerData
import PeerInfoData

/// Whether text over this colour should be dark.
///
/// The name and the status of a Patchgram profile sit directly on the cover, whose colours the
/// owner picks and which therefore has nothing to do with the theme. Reading `itemPrimaryTextColor`
/// there meant a dark name on a dark cover under a light theme — and the reverse under a dark one.
private func patchgramColorIsLight(_ color: UIColor) -> Bool {
    var red: CGFloat = 0.0
    var green: CGFloat = 0.0
    var blue: CGFloat = 0.0
    var alpha: CGFloat = 0.0
    guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else {
        return true
    }
    // Perceptual weights: the eye reads green as far brighter than blue at the same value, and a
    // plain average called mid-blue covers light and dark-green covers dark.
    return (0.2126 * red + 0.7152 * green + 0.0722 * blue) > 0.5
}

private func patchgramExpandedAvatarSurfaceIsLight(_ image: UIImage) -> Bool? {
    guard let cgImage = image.cgImage else {
        return nil
    }

    let width = 16
    let height = 16
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return nil
    }
    context.interpolationQuality = .medium
    context.draw(cgImage, in: CGRect(x: 0.0, y: 0.0, width: CGFloat(width), height: CGFloat(height)))

    var luminance = 0.0
    var count = 0.0
    for y in Int(Double(height) * 0.55) ..< height {
        for x in 0 ..< width {
            let offset = (y * width + x) * 4
            let alpha = Double(pixels[offset + 3]) / 255.0
            if alpha < 0.2 {
                continue
            }
            let red = Double(pixels[offset]) / 255.0
            let green = Double(pixels[offset + 1]) / 255.0
            let blue = Double(pixels[offset + 2]) / 255.0
            luminance += 0.2126 * red + 0.7152 * green + 0.0722 * blue
            count += 1.0
        }
    }
    guard count > 0.0 else {
        return nil
    }
    return luminance / count > 0.58
}

final class PeerInfoHeaderNavigationTransition {
    let sourceNavigationBar: NavigationBar
    // 12.0 typed this as its `ChatTitleView`; the chat's title is a component now, so the header
    // only needs the view to hold on to — it reads the frames handed over beside it.
    let sourceTitleView: UIView
    let sourceTitleFrame: CGRect
    let sourceSubtitleFrame: CGRect
    let previousAvatarView: UIView?
    let fraction: CGFloat
    
    init(sourceNavigationBar: NavigationBar, sourceTitleView: UIView, sourceTitleFrame: CGRect, sourceSubtitleFrame: CGRect, previousAvatarView: UIView?, fraction: CGFloat) {
        self.sourceNavigationBar = sourceNavigationBar
        self.sourceTitleView = sourceTitleView
        self.sourceTitleFrame = sourceTitleFrame
        self.sourceSubtitleFrame = sourceSubtitleFrame
        self.previousAvatarView = previousAvatarView
        self.fraction = fraction
    }
}

final class PeerInfoHeaderRegularContentNode: SparseNode {
    /// VoiceOver: the action buttons' container spans the header from its top, so the frame sort would read the buttons
    /// before the avatar and the name. They are read where they are drawn: after the name, status and balance, before the
    /// music strip below them.
    weak var accessibilityButtonsNode: ASDisplayNode?
    weak var accessibilityTrailingView: UIView?
    
    override var accessibilityElements: [Any]? {
        get {
            guard var elements = super.accessibilityElements else {
                return nil
            }
            if let buttonsNode = self.accessibilityButtonsNode, buttonsNode.isNodeLoaded, case let buttonsView = buttonsNode.view, let index = elements.firstIndex(where: { ($0 as AnyObject) === buttonsView }) {
                let buttons = elements.remove(at: index)
                if let trailingView = self.accessibilityTrailingView, let trailingIndex = elements.firstIndex(where: { ($0 as AnyObject) === trailingView }) {
                    elements.insert(buttons, at: trailingIndex)
                } else {
                    elements.append(buttons)
                }
            }
            return elements
        } set(value) {
            super.accessibilityElements = value
        }
    }
}

enum PeerInfoHeaderTextFieldNodeKey: Equatable {
    case firstName
    case lastName
    case title
    case description
}

protocol PeerInfoHeaderTextFieldNode: ASDisplayNode {
    var text: String { get }
    
    func update(width: CGFloat, leftInset: CGFloat, rightInset: CGFloat, isSettings: Bool, hasPrevious: Bool, hasNext: Bool, placeholder: String, isEnabled: Bool, presentationData: PresentationData, updateText: String?) -> CGFloat
}

let TitleNodeStateRegular = 0
let TitleNodeStateExpanded = 1

/// Commits on the first clearly horizontal movement instead of waiting for the standard pan
/// threshold. Inside the profile's vertical scroll view the default threshold always loses the
/// race — the scroll view's own pan recognises first and cancels this one, so the badge row
/// could never be dragged at all.
private final class PatchgramTitleRowPanRecognizer: UIPanGestureRecognizer {
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        if case .possible = self.state {
            let translation = self.translation(in: self.view)
            if abs(translation.y) > 6.0 && abs(translation.y) > abs(translation.x) {
                self.state = .failed
            } else if abs(translation.x) > 4.0 && abs(translation.x) > abs(translation.y) {
                self.state = .began
            }
        }
    }
}

final class PeerInfoHeaderNode: ASDisplayNode, ASGestureRecognizerDelegate {
    private var context: AccountContext
    private let isPremiumDisabled: Bool
    private weak var controller: PeerInfoScreenImpl?
    private var presentationData: PresentationData?
    private var state: PeerInfoState?
    private var peer: EnginePeer?
    private var threadData: MessageHistoryThreadData?
    private var isSearching: Bool = false
    private var avatarSize: CGFloat?
    
    /// Opened from the chat with the user: its buttons (`peerInfoHeaderIsInUserChat`).
    private let isInUserChat: Bool
    private let isSettings: Bool
    private let isMyProfile: Bool

    /// Patchgram: the profile restyle dresses a profile. The Saved Messages info screen is this
    /// account's own peer info reached from a chat rather than from Settings — a list of the chats
    /// things were forwarded from, behind an avatar that stands for no one — so it keeps the stock
    /// chrome instead. Mirrors `PeerInfoScreenNode.usesProfileDesign`.
    private var usesProfileDesign: Bool {
        if !self.isSettings && !self.isMyProfile && self.chatLocation.peerId == self.context.account.peerId {
            return false
        }
        return PatchgramProfileDesign.isEnabled(.profile)
    }

    /// Patchgram: where a rating badge alone in the subtitle row starts, in that row's own
    /// coordinates.
    ///
    /// Under a name pinned to the left — the expanded avatar — it begins where the name's first
    /// letter does; under a centred name it stays centred. The point is converted out of the title's
    /// container rather than derived from the frames, because both containers are positioned and
    /// scaled several ways over the course of a collapse and every arithmetic reconstruction of that
    /// missed by a few points in one state or another. `-titleSize.width * 0.5` is the leading edge
    /// of the text box inside that container: `MultiScaleTextNode` lays every state against the main
    /// one, centred on its own origin.
    private func patchgramRatingLeadingX(titleSize: CGSize, ratingSize: CGSize) -> CGFloat {
        guard self.isAvatarExpanded else {
            return floor(-ratingSize.width * 0.5)
        }
        // Both ends are taken inside their containers, not on them: the name is scaled by its
        // container's sublayer transform and the badge sits under the row's, so a point read off
        // either container itself is a point that has not been through that scale.
        let leading = self.subtitleNode.view.convert(CGPoint(x: -titleSize.width * 0.5, y: 0.0), from: self.titleNode.view)
        // The view is wider than the badge drawn in the middle of it, so the shape itself lines up
        // rather than the box around it.
        let visualInset = floor((ratingSize.width - PeerInfoHeaderNode.ratingBadgeVisualWidth) * 0.5)
        return floor(leading.x - visualInset)
    }

    /// The drawn width of the rating badge inside its view (`PeerInfoRatingComponent` centres a 26pt
    /// icon in a 30pt view).
    private static let ratingBadgeVisualWidth: CGFloat = 26.0
    private let videoCallsEnabled: Bool
    private let forumTopicThreadId: Int64?
    private let chatLocation: ChatLocation
    
    private(set) var isAvatarExpanded: Bool
    /// The title and buttons laid on the expanded photo's lower part.
    var expandedAvatarBottomHeight: CGFloat {
        return (self.isSettings || self.isMyProfile) ? 60.0 : 98.0
    }
    /// Upstream's `peerInfoAvatarExpansionFits`, measured against the photo height this header actually lays out:
    /// Patchgram shortens the expanded photo in a short portrait container (`PeerInfoHeaderLayout.expandedAvatarHeight`)
    /// so it still expands there, and the gate must not refuse what the layout makes fit.
    func avatarExpansionFits(containerSize: CGSize) -> Bool {
        if containerSize.width > containerSize.height {
            return false
        }
        let capsShortContainer = self.validLayout.map { $0.deviceMetrics.type != .tablet } ?? true
        let photoHeight = PeerInfoHeaderLayout.expandedAvatarHeight(width: containerSize.width, containerHeight: containerSize.height, bottomBlockHeight: self.expandedAvatarBottomHeight, capsShortContainer: capsShortContainer)
        return containerSize.height - (photoHeight + self.expandedAvatarBottomHeight) >= 44.0
    }
    var skipCollapseCompletion = false
    var ignoreCollapse = false
    
    let avatarClippingNode: SparseNode
    let avatarListNode: PeerInfoAvatarListNode
    
    let backgroundBannerView: UIView
    let backgroundCover = ComponentView<Empty>()
    let giftsCover = ComponentView<Empty>()
    /// Whether the gifts cover was last laid out hidden behind the expanded avatar.
    private var giftsCoverHiddenByExpandedAvatar = false
    var didSetupBackgroundCover = false
    let buttonsContainerNode: SparseNode
    let buttonsBackgroundNode: NavigationBackgroundNode
    let buttonsMaskView: UIView
    // Patchgram Liquid Glass concept: bottom-of-avatar dissolve into the screen's cover colour.
    private var conceptAvatarBottomFadeView: EdgeEffectView?
    let regularContentNode: PeerInfoHeaderRegularContentNode
    let editingContentNode: PeerInfoHeaderEditingContentNode
    let avatarOverlayNode: PeerInfoEditingAvatarOverlayNode
    // Clips the title row at the screen edges and hosts its horizontal scroll. Its frame is the
    // identity rectangle of `regularContentNode`, so nothing inside changes coordinate space —
    // the row is moved by a translation on `titleNodeContainer`, never by the layout, which keeps
    // the header's collapse/expand arithmetic exactly as it was.
    let titleRowClippingNode: ASDisplayNode
    let titleNodeContainer: ASDisplayNode
    let titleNodeRawContainer: ASDisplayNode
    let titleNode: MultiScaleTextNode
    var standardTitle: ComponentView<Empty>?
    private let titleMarqueeRegular: ComponentView<Empty>
    private let titleMarqueeExpanded: ComponentView<Empty>
    
    let titleCredibilityIconView: ComponentHostView<Empty>
    var credibilityIconSize: CGSize?
    let titleExpandedCredibilityIconView: ComponentHostView<Empty>
    var titleExpandedCredibilityIconSize: CGSize?
    
    let titleVerifiedIconView: ComponentHostView<Empty>
    var verifiedIconSize: CGSize?
    let titleExpandedVerifiedIconView: ComponentHostView<Empty>
    var titleExpandedVerifiedIconSize: CGSize?

    // Left-placed badges get their own slot before the title, mirroring how the non-trailing
    // custom-verification icon is placed; right-placed ones continue the trailing icon run.
    let titleLeadingPatchgramIconView: ComponentHostView<Empty>
    var leadingPatchgramIconSize: CGSize?
    let titleExpandedLeadingPatchgramIconView: ComponentHostView<Empty>
    var titleExpandedLeadingPatchgramIconSize: CGSize?

    let titlePatchgramIconView: ComponentHostView<Empty>
    var patchgramIconSize: CGSize?
    let titleExpandedPatchgramIconView: ComponentHostView<Empty>
    var titleExpandedPatchgramIconSize: CGSize?
    
    let titleStatusIconView: ComponentHostView<Empty>
    var statusIconSize: CGSize?
    let titleExpandedStatusIconView: ComponentHostView<Empty>
    var titleExpandedStatusIconSize: CGSize?
    
    var subtitleRating: ComponentView<Empty>?
    
    let subtitleNodeContainer: ASDisplayNode
    let subtitleNodeRawContainer: ASDisplayNode
    let subtitleNode: MultiScaleTextNode
    var subtitleBackgroundNode: ASDisplayNode?
    var subtitleBackgroundButton: HighlightTrackingButtonNode?
    var subtitleArrowNode: ASImageNode?
    var subtitleBadgeView: PeerInfoSubtitleBadgeView?
    let panelSubtitleNode: MultiScaleTextNode
    let usernameNodeContainer: ASDisplayNode
    let usernameNodeRawContainer: ASDisplayNode
    let usernameNode: MultiScaleTextNode
    var actionButtonNodes: [PeerInfoHeaderButtonKey: PeerInfoHeaderActionButtonNode] = [:]
    var buttonNodes: [PeerInfoHeaderButtonKey: PeerInfoHeaderButtonNode] = [:]
    /// The action buttons in their on-screen order.
    var orderedButtonNodes: [PeerInfoHeaderButtonNode] {
        return self.buttonNodes.values.sorted(by: { $0.frame.minX < $1.frame.minX })
    }
    /// The colour the bar's glass is tinted with (the cover's), nil while it is plain: what an expansion's drops tint
    /// toward.
    private(set) var expansionGlassTint: UIColor?
    /// The round avatar's frame in `avatarClippingNode`, also while the photo is expanded (where it would be).
    private(set) var expansionRoundAvatarFrame: CGRect?
    /// What an expansion fades with the list: the header's decorations around the name, which the prototype's header
    /// does not have — those that move with the status (`expansionStatusFollowerViews`), and the music strip and its
    /// platter, which ride the page.
    var expansionDecorationViews: [UIView] {
        var views = self.expansionStatusFollowerViews
        if let view = self.music?.view {
            views.append(view)
        }
        if let view = self.musicBackground {
            views.append(view)
        }
        if let view = self.musicGlassView {
            views.append(view)
        }
        return views
    }
    /// The header's part of the page an expansion moves with the status, with the list (the prototype's actions and
    /// music island): the buttons' container, which carries the buttons and their blur, whose mask draws the buttons'
    /// platters and the music strip's (a platter moved on its own is clipped at the blur's frame, sized to the buttons'
    /// row), and the music strip.
    var expansionPageViews: [UIView] {
        var views: [UIView] = [self.buttonsContainerNode.view]
        if let view = self.music?.view {
            views.append(view)
        }
        if let view = self.musicGlassView {
            views.append(view)
        }
        return views
    }
    /// The decorations an expansion moves with the status: the level badge and rating, the username and the balance.
    var expansionStatusFollowerViews: [UIView] {
        var views: [UIView] = [self.usernameNodeContainer.view]
        if let view = self.subtitleBadgeView {
            views.append(view)
        }
        if let view = self.subtitleRating?.view {
            views.append(view)
        }
        if let view = self.walletBalance?.view {
            views.append(view)
        }
        return views
    }
    let headerEdgeEffectContainer: UIView
    let headerEdgeEffectView: EdgeEffectView
    // Old Design (12.0) header chrome: blurred→opaque background band + hairline separator for the
    // collapsed state, and the edit-mode navigation background pair. All nil unless the legacy
    // design is active.
    private let patchgramLegacyExpandedBackgroundNode: NavigationBackgroundNode?
    private let patchgramLegacySeparatorNode: ASDisplayNode?
    /// How opaque the header's hairline wants to be, before the pane area has had its say.
    ///
    /// 12.0 settles this in two passes: the collapse crossfade decides a first value, and then — once the
    /// tab strip starts closing on the navigation bar — `1 - effectiveAreaExpansionFraction` overrides it,
    /// so the line is gone by the time the strip pins. The two numbers are computed far apart in this
    /// function, hence the carry.
    private var patchgramLegacySeparatorBaseAlpha: CGFloat = 0.0
    private let patchgramLegacyEditingNavigationBackgroundNode: NavigationBackgroundNode?
    private let patchgramLegacyEditingNavigationBackgroundSeparator: ASDisplayNode?
    let navigationButtonContainer: PeerInfoHeaderNavigationButtonContainerNode
    var navigationTransition: PeerInfoHeaderNavigationTransition?
    var navigationTitle: String?
    let searchContainer: ASDisplayNode
    private let memberSearchBackgroundNode: ASDisplayNode
    var searchEdgeEffectView: EdgeEffectView?
    /// Old design: 12.0's opaque bar behind the member search field, status bar included.
    private var legacySearchBackgroundNode: NavigationBackgroundNode?
    let searchBarContainer: SparseNode
    let editingEdgeEffectView: EdgeEffectView
    
    var musicBackground: UIView?
    var musicGlassView: UIView?
    var music: ComponentView<Empty>?
    var walletBalance: ComponentView<Empty>?
    private var walletBalanceCutoutIcon: (color: UIColor, image: UIImage)?
    var hasBottomStrip: Bool {
        return self.music != nil
    }

    /// The track the music strip shows for `peer` and `screenData` (`peerInfoProfileMusic`): none on Settings and on the
    /// account's own peer opened as a profile.
    func profileMusic(peer: EnginePeer?, screenData: PeerInfoScreenData?) -> TelegramMediaFile? {
        guard let peer, peer.id != self.context.account.peerId || self.isMyProfile, let screenData else {
            return nil
        }
        let list = screenData.savedMusicState.map { state -> (files: [TelegramMediaFile], isLoading: Bool) in
            return (state.files, state.dataState == .loading)
        }
        return peerInfoProfileMusic(list: list, fullUserMusic: (screenData.cachedData as? CachedUserData)?.savedMusic)
    }
    
    var performButtonAction: ((PeerInfoHeaderButtonKey, PeerInfoHeaderButtonNode?, ContextGesture?) -> Void)?
    var requestAvatarExpansion: ((Bool, [AvatarGalleryEntry], AvatarGalleryEntry?, (ASDisplayNode, CGRect, () -> (UIView?, UIView?))?) -> Void)?
    var requestOpenAvatarForEditing: ((Bool) -> Void)?
    var cancelUpload: (() -> Void)?
    var requestUpdateLayout: ((Bool) -> Void)?
    var animateOverlaysFadeIn: (() -> Void)?
    var updateUnderHeaderContentsAlpha: ((CGFloat, ContainedViewLayoutTransition) -> Void)?
    
    var displayAvatarContextMenu: ((ASDisplayNode, ContextGesture?) -> Void)?
    var displayCopyContextMenu: ((ASDisplayNode, Bool, Bool) -> Void)?
    var displayEmojiPackTooltip: (() -> Void)?
    
    var displaySavedMusic: (() -> Void)?
    var openWallet: (() -> Void)?
    
    var displayPremiumIntro: ((UIView, PeerEmojiStatus?, Signal<(TelegramMediaFile, LoadedStickerPack)?, NoError>, Bool) -> Void)?
    /// (anchor, badge title, body). The title is drawn as a heading above the body when present.
    var displayPatchgramVerification: ((UIView, String?, String) -> Void)?
    var displayStatusPremiumIntro: (() -> Void)?
    var displayUniqueGiftInfo: ((UIView, String) -> Void)?
    var openUniqueGift: ((UIView, String) -> Void)?
    
    var navigateToForum: (() -> Void)?
    
    var backgroundAlpha: CGFloat = 1.0
    var updateHeaderAlpha: ((CGFloat, ContainedViewLayoutTransition) -> Void)?
    /// The glass under the bar's buttons, reported on every update; the screen applies a change.
    var updateNavigationGlass: ((PeerInfoNavigationGlass, ContainedViewLayoutTransition) -> Void)?
    /// Whether the header puts something in the bar's row place (its search, a pane's own navigation content).
    var updateNavigationRowHidden: ((Bool, ContainedViewLayoutTransition) -> Void)?
    /// The bar's right buttons in its row, the wider of its two sets, which it never shows together (the title clears
    /// them when the header is collapsed).
    var navigationRowRightButtonCount: Int = 0
    
    private(set) var contentButtonBackgroundColor: UIColor?
    
    let animationCache: AnimationCache
    let animationRenderer: MultiAnimationRenderer
    
    var emojiStatusPackDisposable = MetaDisposable()
    var emojiStatusFileAndPackTitle = Promise<(TelegramMediaFile, LoadedStickerPack)?>()
    
    var customNavigationContentNode: PeerInfoPanelNodeNavigationContentNode?
    private var appliedCustomNavigationContentNode: PeerInfoPanelNodeNavigationContentNode?
    
    private var validLayout: (width: CGFloat, statusBarHeight: CGFloat, deviceMetrics: DeviceMetrics)?
    
    private var currentStarRating: TelegramStarRating?
    private var currentPendingStarRating: TelegramStarPendingRating?
    
    init(context: AccountContext, controller: PeerInfoScreenImpl, avatarInitiallyExpanded: Bool, isInUserChat: Bool, isMediaOnly: Bool, isSettings: Bool, isMyProfile: Bool, forumTopicThreadId: Int64?, chatLocation: ChatLocation) {
        self.context = context
        self.controller = controller
        self.isAvatarExpanded = avatarInitiallyExpanded
        self.isInUserChat = isInUserChat
        self.isSettings = isSettings
        self.isMyProfile = isMyProfile
        self.videoCallsEnabled = true
        self.forumTopicThreadId = forumTopicThreadId
        self.chatLocation = chatLocation
        
        let premiumConfiguration = PremiumConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
        self.isPremiumDisabled = premiumConfiguration.isPremiumDisabled
        
        self.avatarClippingNode = SparseNode()
        self.avatarClippingNode.alpha = 0.996
        self.avatarClippingNode.clipsToBounds = true
        
        self.avatarListNode = PeerInfoAvatarListNode(context: context, readyWhenGalleryLoads: avatarInitiallyExpanded, isSettings: isSettings)
        
        self.titleRowClippingNode = ASDisplayNode()
        self.titleRowClippingNode.clipsToBounds = true
        // Drawing only. It spans the whole content area to keep the identity coordinates, so it
        // must never take a touch — the avatar and its swipe-between-photos live underneath.
        // Badge taps still arrive: `hitTest` forwards them straight to the badge views.
        self.titleRowClippingNode.isUserInteractionEnabled = false
        self.titleNodeContainer = ASDisplayNode()
        self.titleNodeRawContainer = ASDisplayNode()
        self.titleNode = MultiScaleTextNode(stateKeys: [TitleNodeStateRegular, TitleNodeStateExpanded])
        self.titleNode.displaysAsynchronously = false
        self.titleMarqueeRegular = ComponentView()
        self.titleMarqueeExpanded = ComponentView()
        // The peer's name is the screen's title. (Its text elements carry the label; the containers stay unlabelled.)
        self.titleNode.textAccessibilityTraits = .header
        
        self.titleCredibilityIconView = ComponentHostView<Empty>()
        self.titleNode.stateNode(forKey: TitleNodeStateRegular)?.view.addSubview(self.titleCredibilityIconView)
        
        self.titleExpandedCredibilityIconView = ComponentHostView<Empty>()
        self.titleNode.stateNode(forKey: TitleNodeStateExpanded)?.view.addSubview(self.titleExpandedCredibilityIconView)
        
        self.titleVerifiedIconView = ComponentHostView<Empty>()
        self.titleNode.stateNode(forKey: TitleNodeStateRegular)?.view.addSubview(self.titleVerifiedIconView)
        
        self.titleExpandedVerifiedIconView = ComponentHostView<Empty>()
        self.titleNode.stateNode(forKey: TitleNodeStateExpanded)?.view.addSubview(self.titleExpandedVerifiedIconView)

        self.titleLeadingPatchgramIconView = ComponentHostView<Empty>()
        self.titleNode.stateNode(forKey: TitleNodeStateRegular)?.view.addSubview(self.titleLeadingPatchgramIconView)

        self.titleExpandedLeadingPatchgramIconView = ComponentHostView<Empty>()
        self.titleNode.stateNode(forKey: TitleNodeStateExpanded)?.view.addSubview(self.titleExpandedLeadingPatchgramIconView)

        self.titlePatchgramIconView = ComponentHostView<Empty>()
        self.titleNode.stateNode(forKey: TitleNodeStateRegular)?.view.addSubview(self.titlePatchgramIconView)

        self.titleExpandedPatchgramIconView = ComponentHostView<Empty>()
        self.titleNode.stateNode(forKey: TitleNodeStateExpanded)?.view.addSubview(self.titleExpandedPatchgramIconView)
        
        self.titleStatusIconView = ComponentHostView<Empty>()
        self.titleNode.stateNode(forKey: TitleNodeStateRegular)?.view.addSubview(self.titleStatusIconView)
        
        self.titleExpandedStatusIconView = ComponentHostView<Empty>()
        self.titleNode.stateNode(forKey: TitleNodeStateExpanded)?.view.addSubview(self.titleExpandedStatusIconView)
        
        self.subtitleNodeContainer = ASDisplayNode()
        self.subtitleNodeRawContainer = ASDisplayNode()
        self.subtitleNode = MultiScaleTextNode(stateKeys: [TitleNodeStateRegular, TitleNodeStateExpanded])
        self.subtitleNode.displaysAsynchronously = false

        self.panelSubtitleNode = MultiScaleTextNode(stateKeys: [TitleNodeStateRegular, TitleNodeStateExpanded])
        self.panelSubtitleNode.displaysAsynchronously = false
        
        self.usernameNodeContainer = ASDisplayNode()
        self.usernameNodeRawContainer = ASDisplayNode()
        self.usernameNode = MultiScaleTextNode(stateKeys: [TitleNodeStateRegular, TitleNodeStateExpanded])
        self.usernameNode.displaysAsynchronously = false
        
        self.backgroundBannerView = UIView()
        self.backgroundBannerView.clipsToBounds = true
        self.backgroundBannerView.isUserInteractionEnabled = false
        self.backgroundBannerView.layer.allowsGroupOpacity = true
        
        self.buttonsContainerNode = SparseNode()
        self.buttonsContainerNode.clipsToBounds = true
        
        self.buttonsBackgroundNode = NavigationBackgroundNode(color: .clear, enableBlur: true, enableSaturation: false)
        self.buttonsBackgroundNode.isUserInteractionEnabled = false
        self.buttonsContainerNode.addSubnode(self.buttonsBackgroundNode)
        self.buttonsMaskView = UIView()
        self.buttonsBackgroundNode.view.mask = self.buttonsMaskView
        
        self.regularContentNode = PeerInfoHeaderRegularContentNode()
        var requestUpdateLayoutImpl: (() -> Void)?
        self.editingContentNode = PeerInfoHeaderEditingContentNode(context: context, requestUpdateLayout: {
            requestUpdateLayoutImpl?()
        })
        self.editingContentNode.alpha = 0.0
        
        self.avatarOverlayNode = PeerInfoEditingAvatarOverlayNode(context: context)
        self.avatarOverlayNode.isUserInteractionEnabled = false
        
        self.navigationButtonContainer = PeerInfoHeaderNavigationButtonContainerNode()
        self.searchBarContainer = SparseNode()
        self.searchContainer = ASDisplayNode()
        self.memberSearchBackgroundNode = ASDisplayNode()
        self.memberSearchBackgroundNode.isLayerBacked = true
        self.memberSearchBackgroundNode.alpha = 0.0
        
        self.headerEdgeEffectView = EdgeEffectView()
        self.headerEdgeEffectView.isUserInteractionEnabled = false
        
        self.headerEdgeEffectContainer = UIView()
        self.headerEdgeEffectContainer.addSubview(self.headerEdgeEffectView)
        
        self.editingEdgeEffectView = EdgeEffectView()
        self.editingEdgeEffectView.isUserInteractionEnabled = false

        if PatchgramDesign.isLegacyDesignEnabled {
            // The 12.0 header chrome. The glass design replaced these with edge effects, which
            // no-op under the legacy flag, so the originals come back here.
            let expandedBackgroundNode = NavigationBackgroundNode(color: .clear)
            expandedBackgroundNode.isUserInteractionEnabled = false
            self.patchgramLegacyExpandedBackgroundNode = expandedBackgroundNode
            let separatorNode = ASDisplayNode()
            separatorNode.isLayerBacked = true
            self.patchgramLegacySeparatorNode = separatorNode
            let editingNavigationBackgroundNode = NavigationBackgroundNode(color: .clear, enableBlur: true)
            self.patchgramLegacyEditingNavigationBackgroundNode = editingNavigationBackgroundNode
            let editingNavigationBackgroundSeparator = ASDisplayNode()
            editingNavigationBackgroundSeparator.isLayerBacked = true
            self.patchgramLegacyEditingNavigationBackgroundSeparator = editingNavigationBackgroundSeparator
        } else {
            self.patchgramLegacyExpandedBackgroundNode = nil
            self.patchgramLegacySeparatorNode = nil
            self.patchgramLegacyEditingNavigationBackgroundNode = nil
            self.patchgramLegacyEditingNavigationBackgroundSeparator = nil
        }

        self.animationCache = context.animationCache
        self.animationRenderer = context.animationRenderer

        super.init()
                
        requestUpdateLayoutImpl = { [weak self] in
            self?.requestUpdateLayout?(false)
        }
        
        if let patchgramLegacyExpandedBackgroundNode = self.patchgramLegacyExpandedBackgroundNode {
            self.addSubnode(patchgramLegacyExpandedBackgroundNode)
        }
        self.view.addSubview(self.backgroundBannerView)
        self.titleNodeContainer.addSubnode(self.titleNode)
        self.subtitleNodeContainer.addSubnode(self.subtitleNode)
        self.subtitleNodeContainer.addSubnode(self.panelSubtitleNode)
        self.usernameNodeContainer.addSubnode(self.usernameNode)

        self.regularContentNode.addSubnode(self.avatarClippingNode)
        self.avatarClippingNode.addSubnode(self.avatarListNode)
        
        self.regularContentNode.addSubnode(self.avatarListNode.listContainerNode.controlsClippingOffsetNode)
        self.regularContentNode.addSubnode(self.titleRowClippingNode)
        self.titleRowClippingNode.addSubnode(self.titleNodeContainer)
        self.regularContentNode.addSubnode(self.subtitleNodeContainer)
        self.regularContentNode.addSubnode(self.subtitleNodeRawContainer)
        self.regularContentNode.addSubnode(self.usernameNodeContainer)
        self.regularContentNode.addSubnode(self.usernameNodeRawContainer)
        
        self.addSubnode(self.regularContentNode)
        
        if !isMediaOnly {
            self.regularContentNode.addSubnode(self.buttonsContainerNode)
            self.regularContentNode.accessibilityButtonsNode = self.buttonsContainerNode
        }
        
        self.addSubnode(self.editingContentNode)
        self.addSubnode(self.avatarOverlayNode)
        self.view.addSubview(self.editingEdgeEffectView)
        if let patchgramLegacyEditingNavigationBackgroundNode = self.patchgramLegacyEditingNavigationBackgroundNode, let patchgramLegacyEditingNavigationBackgroundSeparator = self.patchgramLegacyEditingNavigationBackgroundSeparator {
            self.addSubnode(patchgramLegacyEditingNavigationBackgroundNode)
            self.addSubnode(patchgramLegacyEditingNavigationBackgroundSeparator)
        }
        self.navigationButtonContainer.isHidden = !PatchgramDesign.isLegacyDesignEnabled
        self.addSubnode(self.navigationButtonContainer)
        if let patchgramLegacySeparatorNode = self.patchgramLegacySeparatorNode {
            self.addSubnode(patchgramLegacySeparatorNode)
        }

        self.searchContainer.addSubnode(self.memberSearchBackgroundNode)
        self.addSubnode(self.searchContainer)
        self.addSubnode(self.searchBarContainer)
        
        self.avatarListNode.avatarContainerNode.tapped = { [weak self] in
            self?.initiateAvatarExpansion(gallery: false, first: false)
        }
        self.avatarListNode.avatarContainerNode.contextAction = { [weak self] node, gesture in
            self?.displayAvatarContextMenu?(node, gesture)
        }
        self.avatarListNode.avatarContainerNode.emojiTapped = { [weak self] in
            self?.displayEmojiPackTooltip?()
        }
        
        self.editingContentNode.avatarNode.tapped = { [weak self] confirm in
            self?.initiateAvatarExpansion(gallery: true, first: true)
        }
        self.editingContentNode.requestEditing = { [weak self] in
            self?.requestOpenAvatarForEditing?(true)
        }
        
        self.avatarListNode.itemsUpdated = { [weak self] items in
            guard let strongSelf = self, let state = strongSelf.state, let peer = strongSelf.peer, let presentationData = strongSelf.presentationData, let avatarSize = strongSelf.avatarSize else {
                return
            }
            strongSelf.editingContentNode.avatarNode.update(peer: peer, threadData: strongSelf.threadData, chatLocation: chatLocation, item: strongSelf.avatarListNode.item, updatingAvatar: state.updatingAvatar, uploadProgress: state.avatarUploadProgress, theme: presentationData.theme, avatarSize: avatarSize, isEditing: state.isEditing)
        }

        self.avatarListNode.animateOverlaysFadeIn = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.avatarListNode.listContainerNode.topShadowNode.layer.animateAlpha(from: 0.0, to: strongSelf.avatarListNode.listContainerNode.topShadowNode.alpha, duration: 0.25)
            
            strongSelf.avatarListNode.listContainerNode.bottomShadowNode.alpha = 1.0
            strongSelf.avatarListNode.listContainerNode.bottomShadowNode.layer.animateAlpha(from: 0.0, to: strongSelf.avatarListNode.listContainerNode.bottomShadowNode.alpha, duration: 0.25)
            strongSelf.avatarListNode.listContainerNode.controlsContainerNode.layer.animateAlpha(from: 0.0, to: strongSelf.avatarListNode.listContainerNode.controlsContainerNode.alpha, duration: 0.25)
            
            strongSelf.titleNode.layer.animateAlpha(from: 0.0, to: strongSelf.titleNode.alpha, duration: 0.25)
            strongSelf.subtitleNode.layer.animateAlpha(from: 0.0, to: strongSelf.subtitleNode.alpha, duration: 0.25)

            strongSelf.animateOverlaysFadeIn?()
        }
    }
    
    deinit {
        self.emojiStatusPackDisposable.dispose()
    }
    
    /// VoiceOver: the avatar, name and status (with the buttons, in `PeerInfoHeaderRegularContentNode`), then the gifts
    /// on the cover. The cover spans the header from its top, so the frame sort would read the gifts first.
    override var accessibilityElements: [Any]? {
        get {
            guard var elements = super.accessibilityElements else {
                return nil
            }
            if let giftsCoverView = self.giftsCover.view, let index = elements.firstIndex(where: { ($0 as AnyObject) === giftsCoverView }) {
                elements.append(elements.remove(at: index))
            }
            return elements
        } set(value) {
            super.accessibilityElements = value
        }
    }
    
    override func didLoad() {
        super.didLoad()
        
        let usernameGestureRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(self.handleUsernameLongPress(_:)))
        self.usernameNodeRawContainer.view.addGestureRecognizer(usernameGestureRecognizer)
        
        let phoneGestureRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(self.handlePhoneLongPress(_:)))
        self.subtitleNodeRawContainer.view.addGestureRecognizer(phoneGestureRecognizer)
    }
    
    @objc private func handleUsernameLongPress(_ gestureRecognizer: UILongPressGestureRecognizer) {
        if gestureRecognizer.state == .began {
            self.displayCopyContextMenu?(self.usernameNodeRawContainer, !self.isAvatarExpanded, true)
        }
    }
    
    @objc private func handlePhoneLongPress(_ gestureRecognizer: UILongPressGestureRecognizer) {
        if gestureRecognizer.state == .began {
            self.displayCopyContextMenu?(self.subtitleNodeRawContainer, true, !self.isAvatarExpanded)
        }
    }
    
    @objc private func subtitleBackgroundPressed() {
        self.navigateToForum?()
    }
    
    func invokeDisplayPremiumIntro() {
        self.displayPremiumIntro?(self.isAvatarExpanded ? self.titleExpandedCredibilityIconView : self.titleCredibilityIconView, nil, .never(), self.isAvatarExpanded)
    }
    
    func invokeDisplayGiftInfo() {
        guard case let .emojiStatus(status) = self.currentStatusIcon, case let .starGift(_, _, title, _, _, _, _, _, _) = status.content else {
            return
        }
        self.displayUniqueGiftInfo?(self.isAvatarExpanded ? self.titleExpandedStatusIconView : self.titleStatusIconView, title)
    }
    
    func initiateAvatarExpansion(gallery: Bool, first: Bool) {
        if let peer = self.peer, peer.profileImageRepresentations.isEmpty && gallery {
            self.requestOpenAvatarForEditing?(false)
            return
        }
        if self.isAvatarExpanded || gallery {
            if let currentEntry = self.avatarListNode.listContainerNode.currentEntry, let firstEntry = self.avatarListNode.listContainerNode.galleryEntries.first {
                let entry = first ? firstEntry : currentEntry
                self.requestAvatarExpansion?(true, self.avatarListNode.listContainerNode.galleryEntries, entry, self.avatarTransitionArguments(entry: currentEntry))
            }
        } else if let entry = self.avatarListNode.listContainerNode.galleryEntries.first {
            self.requestAvatarExpansion?(false, self.avatarListNode.listContainerNode.galleryEntries, nil, self.avatarTransitionArguments(entry: entry))
        } else if !PatchgramRuntime.hideStories, let storyParams = self.avatarListNode.listContainerNode.storyParams, storyParams.count != 0 {
            self.requestAvatarExpansion?(false, self.avatarListNode.listContainerNode.galleryEntries, nil, nil)
        } else {
            self.cancelUpload?()
        }
    }
    
    func avatarTransitionArguments(entry: AvatarGalleryEntry) -> (ASDisplayNode, CGRect, () -> (UIView?, UIView?))? {
        if self.isAvatarExpanded {
            if let avatarNode = self.avatarListNode.listContainerNode.currentItemNode?.imageNode {
                return (avatarNode, avatarNode.bounds, { [weak avatarNode] in
                    return (avatarNode?.view.snapshotContentTree(unhide: true), nil)
                })
            } else {
                return nil
            }
        } else if entry == self.avatarListNode.listContainerNode.galleryEntries.first {
            let avatarNode = self.avatarListNode.avatarContainerNode.avatarNode
            return (avatarNode, avatarNode.bounds, { [weak avatarNode] in
                return (avatarNode?.view.snapshotContentTree(unhide: true), nil)
            })
        } else {
            return nil
        }
    }
    
    func addToAvatarTransitionSurface(view: UIView) {
        if self.isAvatarExpanded {
            self.avatarListNode.listContainerNode.view.addSubview(view)
        } else {
            self.view.addSubview(view)
        }
    }
    
    func updateAvatarIsHidden(entry: AvatarGalleryEntry?) {
        if let entry = entry {
            self.avatarListNode.avatarContainerNode.containerNode.isHidden = entry == self.avatarListNode.listContainerNode.galleryEntries.first
            self.editingContentNode.avatarNode.isHidden = entry == self.avatarListNode.listContainerNode.galleryEntries.first
        } else {
            self.avatarListNode.avatarContainerNode.containerNode.isHidden = false
            self.editingContentNode.avatarNode.isHidden = false
        }
        self.avatarListNode.listContainerNode.updateEntryIsHidden(entry: entry)
    }
        
    private enum CredibilityIcon: Equatable {
        case none
        case premium
        case verified
        case patchgramVerified
        case patchgramCustomEmoji(Int64)
        case fake
        case scam
        case emojiStatus(PeerEmojiStatus)
    }
    
    private var currentCredibilityIcon: CredibilityIcon?
    private var currentVerifiedIcon: CredibilityIcon?
    private var currentStatusIcon: CredibilityIcon?
    // Horizontal scroll of the whole title row — name, Telegram's icons and both badge strips
    // move as one. Applied as a translation on `titleNodeContainer` rather than through the
    // layout, so dragging it never re-runs the header's arithmetic. It rests at zero, which is
    // the name centred, and stays wherever the user leaves it.
    // Positive offsets drag the row right (revealing the leading badges), negative drag it
    // left. The two bounds are independent because the sides are: a set that is all on one side
    // must not allow a pointless drag the other way.
    private var titleRowMaxOffset: CGFloat = 0.0
    private var titleRowMinOffset: CGFloat = 0.0
    private var titleRowOffset: CGFloat = 0.0
    private var titleRowOffsetAtPanStart: CGFloat = 0.0
    private var titleRowPanRecognizer: UIPanGestureRecognizer?
    // Latched on the first manual drag: from then on the drift never interrupts the user again.
    // Cleared only when the row stops overflowing (a different peer, fewer badges, rotation) —
    // a fresh overflow is a fresh screen and may introduce itself once more.
    private var titleRowUserInteracted = false

    private var currentPatchgramIcon: CredibilityIcon?
    private var currentPatchgramDescription: String?
    // The peer's full badge set, in display order. The profile shows every badge in the one
    // trailing slot: the title here is a single centred line, so there is no leading icon run
    // for left-placed badges to live in the way the list rows have.
    private var currentPatchgramItems: [PatchgramBadgeItem] = []

    /// The expanded photo's height without the name/buttons block under it, recorded each layout
    /// pass so the gallery's touch claim ends where the photo does.
    private var expandedAvatarPhotoHeight: CGFloat = .greatestFiniteMagnitude

    private var currentPanelStatusData: PeerInfoStatusData?
    func update(width: CGFloat, containerHeight: CGFloat, containerInset: CGFloat, sideInsets: PeerInfoSideInsets, statusBarHeight: CGFloat, navigationHeight: CGFloat, presentedInFormSheet: Bool, isMediaOnly: Bool, contentOffset: CGFloat, paneContainerY: CGFloat, presentationData: PresentationData, peer: EnginePeer?, cachedData: EngineCachedPeerData?, threadData: MessageHistoryThreadData?, peerNotificationSettings: TelegramPeerNotificationSettings?, threadNotificationSettings: TelegramPeerNotificationSettings?, globalNotificationSettings: EngineGlobalNotificationSettings?, statusData: PeerInfoStatusData?, panelStatusData: (PeerInfoStatusData?, PeerInfoStatusData?, CGFloat?), isSecretChat: Bool, isContact: Bool, isSettings: Bool, state: PeerInfoState, profileGiftsContext: ProfileGiftsContext?, screenData: PeerInfoScreenData?, profileAppearanceColors: PatchgramProfileAppearanceColors?, isSearching: Bool, searchPresentationData: PresentationData? = nil, metrics: LayoutMetrics, deviceMetrics: DeviceMetrics, transition: ContainedViewLayoutTransition, additive: Bool, animateHeader: Bool) -> CGFloat {
        // Patchgram: the header's view is the size of the whole screen, so the title row's touch
        // claim below needs to know where the header stops owning the screen. The pane's frame is in
        // the scroll view's content space; subtracting the offset puts its top edge in the header's.
        self.paneContainerTopEdge = paneContainerY - contentOffset

        // iPhone Duo: keep the header out of the side strip; without one every expression below is today's.
        var stripLeft = sideInsets.stripLeft
        var stripRight = sideInsets.stripRight
        // New design on a screen whose margins already clear the strip (iPhone Duo's whole unfolded landscape screen):
        // the sections below are centred on the screen, so the header keeps the strip's width clear on both sides and
        // shares their axis, instead of centring on the band 42pt to the side of them.
        if self.usesProfileDesign && (stripLeft > 0.0 || stripRight > 0.0) && sideInsets.sectionLeft == sideInsets.sectionRight {
            let strip = max(stripLeft, stripRight)
            stripLeft = strip
            stripRight = strip
        }
        let hasStrip = stripLeft > 0.0 || stripRight > 0.0
        // With a strip, the avatar, title, subtitle and username are centered in the band between the strip
        // and the other edge (the action buttons' and sections' axis), kept `margin` inside it when they do
        // not fit.
        func bandCenteredOrigin(width elementWidth: CGFloat, margin: CGFloat) -> CGFloat {
            let bandWidth = width - stripLeft - stripRight
            return stripLeft + horizontallyCenteredOrigin(width: elementWidth, containerWidth: bandWidth, minX: margin, maxX: bandWidth - margin)
        }
        self.avatarListNode.listContainerNode.stripSideInsets = UIEdgeInsets(top: 0.0, left: stripLeft, bottom: 0.0, right: stripRight)
        if self.appliedCustomNavigationContentNode !== self.customNavigationContentNode {
            if let previous = self.appliedCustomNavigationContentNode {
                ComponentTransition(transition).setAlpha(view: previous.view, alpha: 0.0, completion: { [weak previous] _ in
                    previous?.removeFromSupernode()
                })
            }
            
            self.appliedCustomNavigationContentNode = self.customNavigationContentNode
            if let customNavigationContentNode = self.customNavigationContentNode {
                self.searchBarContainer.addSubnode(customNavigationContentNode)
                customNavigationContentNode.frame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: width - sideInsets.navigationLeft - sideInsets.navigationRight, height: navigationHeight))
                customNavigationContentNode.alpha = 0.0
                ComponentTransition(transition).setAlpha(view: customNavigationContentNode.view, alpha: 1.0)
            }
        } else if let customNavigationContentNode = self.customNavigationContentNode {
            transition.updateFrame(node: customNavigationContentNode, frame: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: width - sideInsets.navigationLeft - sideInsets.navigationRight, height: navigationHeight)))
        }
        
        var threadData = threadData
        if case let .replyThread(replyThreadMessage) = self.chatLocation, replyThreadMessage.peerId == self.context.account.peerId {
            threadData = nil
        }
        
        // A suspicious peer's emoji status is not shown, as in their chat's title: neither the icon nor
        // the cover and colours a collectible status brings.
        var peer = peer
        if case let .user(user) = peer, user.emojiStatus != nil, (cachedData as? CachedUserData)?.isSuspiciousPeer == true {
            peer = .user(user.withUpdatedEmojiStatus(nil))
        }

        self.state = state
        self.peer = peer
        self.threadData = threadData
        let searchStateChanged = self.isSearching != isSearching
        self.isSearching = isSearching
        self.avatarListNode.listContainerNode.peer = peer
        
        let isFirstTime = self.validLayout == nil
        self.validLayout = (width, statusBarHeight, deviceMetrics)
        
        self.searchBarContainer.isUserInteractionEnabled = isSearching
        self.searchContainer.isUserInteractionEnabled = isSearching

        // Keep the profile theme underneath search. The member-search backdrop must fade
        // with the search content even when its first layout is immediate.
        self.memberSearchBackgroundNode.frame = CGRect(origin: .zero, size: CGSize(width: width, height: containerHeight))
        if let searchPresentationData {
            self.memberSearchBackgroundNode.backgroundColor = searchPresentationData.theme.list.plainBackgroundColor
        }
        let memberSearchBackgroundTransition: ContainedViewLayoutTransition = .animated(duration: searchPresentationData == nil ? 0.3 : 0.2, curve: .easeInOut)
        memberSearchBackgroundTransition.updateAlpha(node: self.memberSearchBackgroundNode, alpha: searchPresentationData == nil ? 0.0 : 1.0, beginWithCurrentState: true)
        
        let previousPanelStatusData = self.currentPanelStatusData
        self.currentPanelStatusData = panelStatusData.0
        
        let avatarSize: CGFloat = presentedInFormSheet ? 200.0 : 100.0
        self.avatarSize = avatarSize
        
        var contentOffset = contentOffset
        
        if isMediaOnly {
            if presentedInFormSheet {
                contentOffset = 312.0
            } else {
                contentOffset = 212.0
            }
        }
        
        let actionButtonKeys: [PeerInfoHeaderButtonKey] = (self.isSettings || self.isMyProfile) ? [] : peerInfoHeaderActionButtons(peer: peer, isSecretChat: isSecretChat, isContact: isContact)
        let buttonKeys: [PeerInfoHeaderButtonKey] = (self.isSettings || self.isMyProfile) ? [] : peerInfoHeaderButtons(peer: peer, cachedData: cachedData, isOpenedFromChat: self.isInUserChat, isExpanded: true, videoCallsEnabled: width > 320.0 && self.videoCallsEnabled, isSecretChat: isSecretChat, isContact: isContact, threadInfo: threadData?.info)
        
        let backgroundCoverSubject: PeerInfoCoverComponent.Subject?
        var backgroundCoverAnimateIn = false
        var backgroundDefaultHeight: CGFloat = 254.0
        var hasBackground = false
        // Patchgram Liquid Glass concept: the flat colour the cover gradient fades into. The screen
        // node paints it behind the whole list; the header reuses it to tint the collapsed-state top
        // edge blur so the collapse doesn't stamp a dark plain-background band over the cover colour.
        var conceptCoverBackdropColor: UIColor?
        if PatchgramRuntime.disablePaidVisualsPremium {
            // Patchgram "Paid Visuals — Telegram Premium": fully drop the profile cover (both the paid
            // profile-color background and its pattern emoji, and any NFT-status cover).
            backgroundCoverSubject = nil
        } else if let status = peer?.emojiStatus, case .starGift = status.content, !PatchgramRuntime.disablePaidVisualsGifts {
            backgroundCoverSubject = .status(status)
            if case let .starGift(_, _, _, _, _, _, outerColor, _, _) = status.content {
                conceptCoverBackdropColor = UIColor(rgb: UInt32(bitPattern: outerColor))
            }
            if !self.didSetupBackgroundCover {
                if !self.isSettings {
                    backgroundCoverAnimateIn = true
                }
                self.didSetupBackgroundCover = true
            }
            if !buttonKeys.isEmpty {
                backgroundDefaultHeight = 327.0
                if metrics.isTablet {
                    backgroundDefaultHeight += 60.0
                }
            }
            hasBackground = true
        } else if let profileAppearanceColors, self.usesProfileDesign {
            backgroundCoverSubject = .custom(profileAppearanceColors.top, profileAppearanceColors.bottom, nil, peer?.profileBackgroundEmojiId)
            conceptCoverBackdropColor = profileAppearanceColors.bottom
            hasBackground = true
        } else if let peer {
            backgroundCoverSubject = .peer(peer)
            if peer.effectiveProfileColor != nil {
                hasBackground = true
                if let profileColor = peer.profileColor {
                    let colors = self.context.peerNameColors.getProfile(profileColor, dark: presentationData.theme.overallDarkAppearance)
                    conceptCoverBackdropColor = colors.secondary ?? colors.main
                }
            }
        } else {
            backgroundCoverSubject = nil
        }
        if !self.usesProfileDesign || self.isSettings || state.isEditing {
            conceptCoverBackdropColor = nil
        }
        
        let currentSavedMusic = self.profileMusic(peer: peer, screenData: screenData)
        let currentWalletBalance: Int64?
        let hidesVisualBalance = peer?.id == self.context.account.peerId ? PatchgramRuntime.hideMyProfileVisualBalance : PatchgramRuntime.hideOtherProfilesVisualBalance
        if !self.isSettings, !hidesVisualBalance, !PatchgramRuntime.disablePaidVisualsMoney, let balance = (screenData?.cachedData as? CachedUserData)?.walletCard?.balance, balance >= 100_000_000 {
            currentWalletBalance = balance
        } else {
            currentWalletBalance = nil
        }
        let usesConceptMusicBubble = self.usesProfileDesign && !self.isSettings
        let musicHeight: CGFloat = usesConceptMusicBubble ? 28.0 : (hasBackground || self.isAvatarExpanded ? 24.0 : 16.0)
        let musicBottomSpacing: CGFloat = currentSavedMusic != nil && usesConceptMusicBubble ? 24.0 : 0.0
        let sharesMusicBalanceRow = usesConceptMusicBubble && currentSavedMusic != nil && currentWalletBalance != nil
        let expandedBalanceRow = !sharesMusicBalanceRow && self.usesProfileDesign && !self.isSettings && self.isAvatarExpanded && currentWalletBalance != nil
        let expandedBalanceInset = expandedBalanceRow && buttonKeys.isEmpty && actionButtonKeys.isEmpty ? PeerInfoHeaderLayout.balanceReservation(hasMusic: currentSavedMusic != nil) : 0.0
        let hasConceptMediaRow = usesConceptMusicBubble && (currentSavedMusic != nil || currentWalletBalance != nil)
        let conceptMediaRowHeight: CGFloat = currentSavedMusic != nil ? musicHeight : 20.0
        let bottomInset: CGFloat = hasConceptMediaRow ? (self.isAvatarExpanded && buttonKeys.isEmpty && actionButtonKeys.isEmpty ? conceptMediaRowHeight + 24.0 : 0.0) : (currentSavedMusic != nil ? musicHeight + musicBottomSpacing : 0.0) + expandedBalanceInset
        let balanceInset: CGFloat = currentWalletBalance != nil && !sharesMusicBalanceRow ? 32.0 : 0.0
        
        let isLandscape = containerInset > 16.0
        
        let themeUpdated = self.presentationData?.theme !== presentationData.theme
        self.presentationData = presentationData
        
        let premiumConfiguration = PremiumConfiguration.with(appConfiguration: self.context.currentAppConfiguration.with { $0 })
        var credibilityIcon: CredibilityIcon = .none
        var verifiedIcon: CredibilityIcon = .none
        var statusIcon: CredibilityIcon = .none
        var patchgramIcon: CredibilityIcon = .none
        self.currentPatchgramDescription = nil
        self.currentPatchgramItems = []
        if let peer {
            if peer.id == self.context.account.peerId && !self.isSettings && !self.isMyProfile {
                credibilityIcon = .none
            } else if peer.isFake {
                credibilityIcon = .fake
            } else if peer.isScam {
                credibilityIcon = .scam
            } else if let emojiStatus = peer.emojiStatus, !PatchgramRuntime.disablePaidVisualsPremium {
                statusIcon = .emojiStatus(emojiStatus)
            } else if peer.isPremium && !premiumConfiguration.isPremiumDisabled && (peer.id != self.context.account.peerId || self.isSettings || self.isMyProfile) {
                statusIcon = .premium
            } else {
                credibilityIcon = .none
            }
            if peer.isVerified && !peer.isScam && !peer.isFake {
                credibilityIcon = .verified
            }
            // Patchgram "Paid Visuals — Custom Verification": hide Telegram's custom verification icon.
            if let verificationIconFileId = peer.verificationIconFileId, !PatchgramRuntime.hideCustomVerification {
                verifiedIcon = .emojiStatus(PeerEmojiStatus(content: .emoji(fileId: verificationIconFileId), expirationDate: nil))
            }
            if let patchgramVerification = peer.patchgramVerification, !(peer.id == self.context.account.peerId && PatchgramRuntime.disableVisualBadge) {
                self.currentPatchgramItems = patchgramVerification.items
                if let primaryItem = patchgramVerification.primaryItem {
                    if let customEmojiFileId = primaryItem.customEmojiFileId {
                        patchgramIcon = .patchgramCustomEmoji(customEmojiFileId)
                    } else {
                        patchgramIcon = .patchgramVerified
                    }
                }
                // With no entitlement badge there is no line to fall back to; a granted item's
                // tooltip then shows only what the item itself says.
                if patchgramVerification.tier != .none {
                    let patchgramDescription: String
                    if patchgramVerification.kind == .developer {
                        patchgramDescription = patchgramVerification.description ?? PatchgramVerificationConfiguration.developerDescriptionSuffix
                    } else {
                        patchgramDescription = patchgramVerification.description ?? PatchgramVerificationConfiguration.supporterDescription
                    }
                    self.currentPatchgramDescription = patchgramBadgeDescription(patchgramDescription, peer: peer, strings: presentationData.strings, nameDisplayOrder: presentationData.nameDisplayOrder)
                }
            }
        }
        
        var isForum = false
        if case let .channel(channel) = peer, channel.isForumOrMonoForum {
            isForum = true
        }
        
        transition.updateAlpha(node: self.regularContentNode, alpha: (state.isEditing || self.customNavigationContentNode != nil) ? 0.0 : 1.0)
        if PatchgramDesign.isLegacyDesignEnabled, self.navigationTransition == nil {
            transition.updateAlpha(node: self.navigationButtonContainer, alpha: (self.customNavigationContentNode != nil || isSearching) ? 0.0 : 1.0)
        } else if !PatchgramDesign.isLegacyDesignEnabled {
            self.updateNavigationRowHidden?(self.customNavigationContentNode != nil || isSearching, transition)
        }
        
        self.editingContentNode.alpha = state.isEditing ? 1.0 : 0.0
        
        let editingContentHeight = self.editingContentNode.update(width: width, leftInset: sideInsets.sectionLeft, rightInset: sideInsets.sectionRight, statusBarHeight: statusBarHeight, navigationHeight: navigationHeight, presentedInFormSheet: presentedInFormSheet, peer: state.isEditing ? peer : nil, threadData: threadData, chatLocation: self.chatLocation, cachedData: cachedData, isContact: isContact, isSettings: isSettings || isMyProfile, presentationData: presentationData, transition: transition)
        transition.updateFrame(node: self.editingContentNode, frame: CGRect(origin: CGPoint(x: 0.0, y: -contentOffset), size: CGSize(width: width, height: editingContentHeight)))
        
        let avatarOverlayFarme = self.editingContentNode.convert(self.editingContentNode.avatarNode.frame, to: self)
        transition.updateFrame(node: self.avatarOverlayNode, frame: avatarOverlayFarme)
        
        // Everything the entry-from-a-chat animation is interpolated from. The glass profile has no
        // such animation, so all five were pinned to zero here and the machinery below — which is
        // otherwise intact, and reads them in a dozen places — ran permanently at fraction 0. Old
        // Design fills them in from the transition node the way 12.0 does; feeding only one of them
        // (the avatar) leaves the title and status morphing out of an empty rect.
        var transitionSourceHeight: CGFloat = 0.0
        var transitionFraction: CGFloat = 0.0
        var transitionSourceAvatarFrame: CGRect?
        var transitionSourceTitleFrame = CGRect()
        var transitionSourceSubtitleFrame = CGRect()
        
        let avatarFrame = CGRect(origin: CGPoint(x: hasStrip ? bandCenteredOrigin(width: avatarSize, margin: 16.0) : floor((width - avatarSize) / 2.0), y: statusBarHeight + 22.0), size: CGSize(width: avatarSize, height: avatarSize))
        
        if let navigationTransition = self.navigationTransition {
            transitionSourceHeight = navigationTransition.sourceNavigationBar.backgroundNode.bounds.height
            transitionFraction = navigationTransition.fraction
            transitionSourceTitleFrame = navigationTransition.sourceTitleFrame
            transitionSourceSubtitleFrame = navigationTransition.sourceSubtitleFrame
            
            if let avatarNavigationNode = navigationTransition.sourceNavigationBar.rightButtonNode.singleCustomNode as? ChatAvatarNavigationNode {
                if let statusView = avatarNavigationNode.statusView.view {
                    transitionSourceAvatarFrame = statusView.convert(statusView.bounds, to: navigationTransition.sourceNavigationBar.view)
                } else {
                    transitionSourceAvatarFrame = avatarNavigationNode.avatarNode.view.convert(avatarNavigationNode.avatarNode.view.bounds, to: navigationTransition.sourceNavigationBar.view)
                }
                transition.updateAlpha(node: self.avatarListNode.avatarContainerNode.avatarNode, alpha: 1.0 - transitionFraction)
            } else {
                if deviceMetrics.hasDynamicIsland && statusBarHeight > 0.0 && !isLandscape {
                    transitionSourceAvatarFrame = CGRect(origin: CGPoint(x: avatarFrame.minX, y: -20.0), size: avatarFrame.size).insetBy(dx: avatarSize * 0.4, dy: avatarSize * 0.4)
                } else {
                    transitionSourceAvatarFrame = avatarFrame.offsetBy(dx: 0.0, dy: -avatarFrame.maxY).insetBy(dx: avatarSize * 0.4, dy: avatarSize * 0.4)
                }
            }
            
            transition.updateAlpha(layer: self.backgroundBannerView.layer, alpha: 1.0 - transitionFraction)
            
            if self.isAvatarExpanded, case .animated = transition, transitionFraction == 1.0 {
                self.avatarListNode.animateAvatarCollapse(transition: transition)
            }
        }
        
        // Patchgram paid-visuals: when the paid profile cover is disabled, treat the peer as having
        // no custom profile appearance, no profile colour and no gift cover, so the header name and
        // buttons fall back to the plain theme colours (and the name stays readable on a light theme).
        let hasPatchgramProfileAppearance = profileAppearanceColors != nil && self.usesProfileDesign && !PatchgramRuntime.disablePaidVisualsPremium
        let patchgramEffectiveProfileColor = PatchgramRuntime.disablePaidVisualsPremium ? nil : peer?.effectiveProfileColor
        let patchgramCoverEmojiStatus: PeerEmojiStatus? = (PatchgramRuntime.disablePaidVisualsPremium || PatchgramRuntime.disablePaidVisualsGifts) ? nil : peer?.emojiStatus
        // The cover the name sits on, judged where the name actually sits: the bottom of the
        // gradient, which is what the title and the status overlap.
        let patchgramCoverIsLight = profileAppearanceColors.map { patchgramColorIsLight($0.bottom) } ?? true
        let patchgramCoverForegroundColor: UIColor = patchgramCoverIsLight ? .black : .white
        let regularNavigationContentsAccentColor: UIColor = hasPatchgramProfileAppearance ? presentationData.theme.list.itemAccentColor : (patchgramEffectiveProfileColor != nil ? .white : presentationData.theme.list.itemAccentColor)
        let collapsedHeaderNavigationContentsAccentColor = presentationData.theme.list.itemAccentColor
        let expandedAvatarSurfaceIsLight = self.isAvatarExpanded ? self.avatarListNode.listContainerNode.currentItemNode?.imageNode.image.flatMap(patchgramExpandedAvatarSurfaceIsLight) : nil
        let expandedAvatarUsesDarkText = self.usesProfileDesign ? false : (expandedAvatarSurfaceIsLight ?? !presentationData.theme.overallDarkAppearance)
        let expandedAvatarForegroundColor: UIColor = expandedAvatarUsesDarkText ? .black : .white
        let expandedAvatarNavigationContentsAccentColor: UIColor = expandedAvatarForegroundColor
        
        let regularNavigationContentsPrimaryColor: UIColor = hasPatchgramProfileAppearance ? patchgramCoverForegroundColor : (patchgramEffectiveProfileColor != nil ? .white : presentationData.theme.list.itemPrimaryTextColor)
        let collapsedHeaderNavigationContentsPrimaryColor = presentationData.theme.list.itemPrimaryTextColor
        let expandedAvatarNavigationContentsPrimaryColor: UIColor = expandedAvatarForegroundColor
        
        let regularContentButtonBackgroundColor: UIColor
        let collapsedHeaderContentButtonBackgroundColor = presentationData.theme.list.itemBlocksBackgroundColor
        let expandedAvatarContentButtonBackgroundColor: UIColor = expandedAvatarUsesDarkText ? UIColor(white: 1.0, alpha: 0.32) : UIColor(white: 0.0, alpha: 0.46)
        
        let regularHeaderButtonBackgroundColor: UIColor
        let collapsedHeaderButtonBackgroundColor: UIColor = .clear
        let expandedAvatarHeaderButtonBackgroundColor: UIColor = expandedAvatarUsesDarkText ? UIColor(white: 1.0, alpha: 0.28) : UIColor(white: 0.0, alpha: 0.5)
        
        let regularContentButtonForegroundColor: UIColor = hasPatchgramProfileAppearance ? presentationData.theme.list.itemAccentColor : (patchgramEffectiveProfileColor != nil ? UIColor.white : presentationData.theme.list.itemAccentColor)
        let collapsedHeaderContentButtonForegroundColor = presentationData.theme.list.itemAccentColor
        let expandedAvatarContentButtonForegroundColor: UIColor = expandedAvatarForegroundColor
        
        var hasCoverColor = false
        let regularNavigationContentsSecondaryColor: UIColor
        if hasPatchgramProfileAppearance {
            // Same reasoning as the primary colour: keyed to the cover, not to the theme. The name
            // takes the full colour, the status a muted version of it.
            regularNavigationContentsSecondaryColor = patchgramCoverForegroundColor.withAlphaComponent(0.65)
            regularContentButtonBackgroundColor = presentationData.theme.list.itemBlocksBackgroundColor
            regularHeaderButtonBackgroundColor = .clear
            hasCoverColor = true
        } else if let emojiStatus = patchgramCoverEmojiStatus, case let .starGift(_, _, _, _, _, innerColor, outerColor, _, _) = emojiStatus.content {
            let mainColor = UIColor(rgb: UInt32(bitPattern: innerColor))
            let secondaryColor = UIColor(rgb: UInt32(bitPattern: outerColor))
            regularNavigationContentsSecondaryColor = UIColor(white: 1.0, alpha: 0.6).blitOver(mainColor.withMultiplied(hue: 1.0, saturation: 2.2, brightness: 1.5), alpha: 1.0)
            
            let baseButtonBackgroundColor: UIColor
            if presentationData.theme.overallDarkAppearance {
                baseButtonBackgroundColor = UIColor(white: 0.0, alpha: 0.25)
            } else {
                baseButtonBackgroundColor = UIColor(white: 1.0, alpha: 0.25)
            }
            let baseContentButtonBackgroundColor = presentationData.theme.overallDarkAppearance ? baseButtonBackgroundColor : UIColor(white: 1.0, alpha: 0.35)
            regularContentButtonBackgroundColor = baseContentButtonBackgroundColor.blendOver(background: secondaryColor.mixedWith(mainColor, alpha: 0.1))
            regularHeaderButtonBackgroundColor = baseButtonBackgroundColor.blendOver(background: secondaryColor.mixedWith(mainColor, alpha: 0.1))
            
            hasCoverColor = true
        } else if let profileColor = patchgramEffectiveProfileColor {
            let backgroundColors = self.context.peerNameColors.getProfile(profileColor, dark: presentationData.theme.overallDarkAppearance)
            regularNavigationContentsSecondaryColor = UIColor(white: 1.0, alpha: 0.6).blitOver(backgroundColors.main.withMultiplied(hue: 1.0, saturation: 2.2, brightness: 1.5), alpha: 1.0)
            
            let baseButtonBackgroundColor: UIColor
            if presentationData.theme.overallDarkAppearance {
                baseButtonBackgroundColor = UIColor(white: 0.0, alpha: 0.25)
            } else {
                baseButtonBackgroundColor = UIColor(white: 1.0, alpha: 0.25)
            }
            let baseContentButtonBackgroundColor = presentationData.theme.overallDarkAppearance ? baseButtonBackgroundColor : UIColor(white: 1.0, alpha: 0.35)
            regularContentButtonBackgroundColor = baseContentButtonBackgroundColor.blendOver(background: backgroundColors.main)
            regularHeaderButtonBackgroundColor = baseButtonBackgroundColor.blendOver(background: (backgroundColors.secondary ?? backgroundColors.main).mixedWith(backgroundColors.main, alpha: 0.1))
            
            hasCoverColor = true
        } else {
            regularNavigationContentsSecondaryColor = presentationData.theme.list.itemSecondaryTextColor
            regularContentButtonBackgroundColor = presentationData.theme.list.itemBlocksBackgroundColor
            regularHeaderButtonBackgroundColor = .clear
        }
        self.contentButtonBackgroundColor = regularNavigationContentsSecondaryColor.mixedWith(regularContentButtonBackgroundColor, alpha: 0.5)
        
        let collapsedHeaderNavigationContentsSecondaryColor = presentationData.theme.list.itemSecondaryTextColor
        let expandedAvatarNavigationContentsSecondaryColor: UIColor = expandedAvatarForegroundColor.withAlphaComponent(0.72)
        
        let navigationContentsAccentColor: UIColor
        let navigationContentsPrimaryColor: UIColor
        let navigationContentsSecondaryColor: UIColor
        let navigationContentsCanBeExpanded: Bool
        
        let contentButtonBackgroundColor: UIColor
        let contentButtonForegroundColor: UIColor
        
        let headerButtonBackgroundColor: UIColor
        
        var panelWithAvatarHeight: CGFloat = 35.0 + avatarSize + balanceInset
        if threadData != nil {
            panelWithAvatarHeight += 10.0
        }
        
        let innerBackgroundTransitionFraction: CGFloat
        
        let navigationTransition: ContainedViewLayoutTransition
        if transition.isAnimated {
            navigationTransition = transition
        } else {
            navigationTransition = animateHeader ? .animated(duration: 0.2, curve: .easeInOut) : .immediate
        }
        // Avatar-derived theme updates can arrive while the header is already visible. Replacing
        // badge contents without a cross-fade prevents premium/verification icons from flashing as
        // their tint settles on the final foreground colour.
        let badgeComponentTransition: ComponentTransition = self.usesProfileDesign ? .immediate : ComponentTransition(navigationTransition)
        
        let editingEdgeEffectHeight: CGFloat = 40.0
        let editingEdgeEffectFrame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: width, height: navigationHeight + 10.0))
        transition.updateFrame(view: self.editingEdgeEffectView, frame: editingEdgeEffectFrame)
        self.editingEdgeEffectView.update(content: presentationData.theme.list.blocksBackgroundColor, blur: true, rect: editingEdgeEffectFrame, edge: .top, edgeSize: editingEdgeEffectHeight, transition: ComponentTransition(transition))
        let editingBackgroundAlpha: CGFloat
        if state.isEditing {
            editingBackgroundAlpha = max(0.0, min(1.0, contentOffset / 20.0))
        } else {
            editingBackgroundAlpha = 0.0
        }
        ComponentTransition(transition).setAlpha(view: self.editingEdgeEffectView, alpha: editingBackgroundAlpha)

        if let editingBackgroundNode = self.patchgramLegacyEditingNavigationBackgroundNode, let editingBackgroundSeparator = self.patchgramLegacyEditingNavigationBackgroundSeparator {
            editingBackgroundSeparator.backgroundColor = presentationData.theme.rootController.navigationBar.separatorColor
            editingBackgroundNode.updateColor(color: presentationData.theme.rootController.navigationBar.blurredBackgroundColor, transition: .immediate)
            let editingNavigationBackgroundFrame = CGRect(origin: CGPoint(), size: CGSize(width: width, height: navigationHeight))
            transition.updateFrame(node: editingBackgroundNode, frame: editingNavigationBackgroundFrame)
            editingBackgroundNode.update(size: editingNavigationBackgroundFrame.size, transition: transition)
            transition.updateFrame(node: editingBackgroundSeparator, frame: CGRect(origin: CGPoint(x: 0.0, y: editingNavigationBackgroundFrame.maxY), size: CGSize(width: width, height: UIScreenPixel)))
            transition.updateAlpha(node: editingBackgroundNode, alpha: editingBackgroundAlpha)
            transition.updateAlpha(node: editingBackgroundSeparator, alpha: editingBackgroundAlpha)
        }

        if isSearching, PatchgramDesign.isLegacyDesignEnabled {
            // 12.0 drew member search as a plain bar from the top of the screen (`.list` mode), so the
            // status bar strip above the field was covered. Here the field sits below the status bar,
            // and the new design's soft blur edge above it let scrolled results show through the strip.
            // Cover the strip and the field's row with the navigation bar's own background instead.
            let legacySearchBackgroundFrame = CGRect(origin: CGPoint(), size: CGSize(width: width, height: statusBarHeight + 56.0))
            let backgroundColor = (searchPresentationData ?? presentationData).theme.rootController.navigationBar.blurredBackgroundColor
            let legacySearchBackgroundNode: NavigationBackgroundNode
            if let current = self.legacySearchBackgroundNode {
                legacySearchBackgroundNode = current
            } else {
                legacySearchBackgroundNode = NavigationBackgroundNode(color: backgroundColor)
                legacySearchBackgroundNode.isUserInteractionEnabled = false
                self.legacySearchBackgroundNode = legacySearchBackgroundNode
                self.insertSubnode(legacySearchBackgroundNode, aboveSubnode: self.searchContainer)
                legacySearchBackgroundNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
            }
            legacySearchBackgroundNode.updateColor(color: backgroundColor, transition: .immediate)
            transition.updateFrame(node: legacySearchBackgroundNode, frame: legacySearchBackgroundFrame)
            legacySearchBackgroundNode.update(size: legacySearchBackgroundFrame.size, transition: transition)
        } else if let legacySearchBackgroundNode = self.legacySearchBackgroundNode {
            self.legacySearchBackgroundNode = nil
            transition.updateAlpha(node: legacySearchBackgroundNode, alpha: 0.0, completion: { [weak legacySearchBackgroundNode] _ in
                legacySearchBackgroundNode?.removeFromSupernode()
            })
        }

        if isSearching, !PatchgramDesign.isLegacyDesignEnabled {
            let searchNavigationHeight: CGFloat
            if isSettings {
                searchNavigationHeight = statusBarHeight + 10.0
            } else {
                searchNavigationHeight = navigationHeight + 10.0
            }
            
            let searchEdgeEffectHeight: CGFloat = min(40.0, searchNavigationHeight)
            let searchEdgeEffectFrame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: width, height: searchNavigationHeight))
            
            let searchEdgeEffectView: EdgeEffectView
            var searchEdgeEffectTransition = ComponentTransition(transition)
            if let current = self.searchEdgeEffectView {
                searchEdgeEffectView = current
            } else {
                searchEdgeEffectTransition = .immediate
                searchEdgeEffectView = EdgeEffectView()
                searchEdgeEffectView.isUserInteractionEnabled = false
                self.searchEdgeEffectView = searchEdgeEffectView
                self.searchContainer.view.superview?.insertSubview(searchEdgeEffectView, aboveSubview: self.searchContainer.view)
                searchEdgeEffectView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
            }
            
            transition.updateFrame(view: searchEdgeEffectView, frame: searchEdgeEffectFrame)
            searchEdgeEffectView.update(content: (searchPresentationData ?? presentationData).theme.list.plainBackgroundColor, blur: true, rect: searchEdgeEffectFrame, edge: .top, edgeSize: searchEdgeEffectHeight, transition: searchEdgeEffectTransition)
        } else if let searchEdgeEffectView = self.searchEdgeEffectView {
            self.searchEdgeEffectView = nil
            transition.updateAlpha(layer: searchEdgeEffectView.layer, alpha: 0.0, completion: { [weak searchEdgeEffectView] _ in
                searchEdgeEffectView?.removeFromSuperview()
            })
        }
        
        let backgroundBannerAlpha: CGFloat
        
        // 12.0 (`PeerInfoHeaderNode.swift:769`) makes these two mutually exclusive: while a navigation
        // transition is running the header's background follows the transition, and only otherwise
        // does it follow the scroll. Here the scroll half had been left unconditional, so it ran after
        // the transition half and overwrote it — which is why a profile with a backdrop washed the
        // chat's header for the length of the animation.
        if self.navigationTransition == nil {
            let backgroundTransitionStepDistance: CGFloat = 50.0
            var backgroundTransitionDistance: CGFloat = navigationHeight + panelWithAvatarHeight - backgroundTransitionStepDistance
            if self.isSettings || self.isMyProfile {
                backgroundTransitionDistance -= 100.0
            }
            if isMediaOnly {
                innerBackgroundTransitionFraction = 1.0
            } else {
                let contentOffset = max(0.0, contentOffset - backgroundTransitionDistance)
                innerBackgroundTransitionFraction = max(0.0, min(1.0, contentOffset / backgroundTransitionStepDistance))
            }
            
            if state.isEditing {
                backgroundBannerAlpha = 0.0
            } else {
                // Keep the cover and the sampled-color continuation joined while scrolling. The
                // previous thresholded 0/1 alpha produced the visible horizontal cut in profiles.
                backgroundBannerAlpha = max(0.0, min(1.0, 1.0 - innerBackgroundTransitionFraction))
            }
            navigationTransition.updateAlpha(layer: self.backgroundBannerView.layer, alpha: backgroundBannerAlpha)

            if let expandedBackgroundNode = self.patchgramLegacyExpandedBackgroundNode {
                // The 12.0 crossfade: header background at the top, and once collapsed the same fill the
                // tab strip below it uses. It has to be that exact colour and not the navigation bar's own
                // `opaqueBackgroundColor` — the two are a shade apart (0x1a1a1a against 0x1c1c1d in the dark
                // theme), and with the strip pinned they meet along a straight edge where a shade reads as a
                // seam. forceKeepBlur so the band blurs whatever scrolls beneath it.
                expandedBackgroundNode.updateColor(color: presentationData.theme.list.itemBlocksBackgroundColor.mixedWith(presentationData.theme.list.blocksBackgroundColor, alpha: 1.0 - innerBackgroundTransitionFraction), forceKeepBlur: true, transition: navigationTransition)
                navigationTransition.updateAlpha(node: expandedBackgroundNode, alpha: state.isEditing ? 0.0 : 1.0)
            }
            if let separatorNode = self.patchgramLegacySeparatorNode {
                separatorNode.backgroundColor = presentationData.theme.list.itemBlocksSeparatorColor
                // Applied further down, once the pane-area fraction is known.
                self.patchgramLegacySeparatorBaseAlpha = state.isEditing ? 0.0 : innerBackgroundTransitionFraction
            }

            self.avatarClippingNode.clipsToBounds = true
        } else {
            // The profile is always at the top while a transition runs — one is only offered when
            // `contentOffset.y <= .ulpOfOne` — but 12.0 pins this rather than relying on that.
            innerBackgroundTransitionFraction = 0.0

            // Not the banner's alpha: this variable drives the buttons container, the gifts cover and
            // the music capsule further down. 12.0 holds all three still for the whole animation while
            // the banner layer itself fades by `1.0 - transitionFraction`, which is already set above.
            backgroundBannerAlpha = 1.0

            if let expandedBackgroundNode = self.patchgramLegacyExpandedBackgroundNode {
                // Both bars are hidden for the flight, so this band *is* the visible navigation
                // background: it has to start out the colour the chat's bar had and arrive at the
                // profile's, or the real bar reappearing at the end reads as a snap. Driven by
                // `transitionFraction`, not the pinned inner one, and with the plain `transition` —
                // `navigationTransition` upgrades to a 0.2s animation, which would lag the finger
                // through an interactive swipe back.
                expandedBackgroundNode.updateColor(color: presentationData.theme.rootController.navigationBar.blurredBackgroundColor.mixedWith(presentationData.theme.list.blocksBackgroundColor, alpha: 1.0 - transitionFraction), forceKeepBlur: true, transition: transition)
                navigationTransition.updateAlpha(node: expandedBackgroundNode, alpha: state.isEditing ? 0.0 : 1.0)
            }
            if let separatorNode = self.patchgramLegacySeparatorNode {
                separatorNode.backgroundColor = presentationData.theme.list.itemBlocksSeparatorColor
                // 12.0's `effectiveSeparatorAlpha` during a transition.
                self.patchgramLegacySeparatorBaseAlpha = state.isEditing ? 0.0 : transitionFraction
            }

            // 12.0 lifts the clip for the flight. It is not cosmetic: `clipsToBounds` decides a 47pt
            // `avatarClipOffset` on a device with a Dynamic Island (`:2783`).
            self.avatarClippingNode.clipsToBounds = false
        }
        
        let accentRatingBackgroundColor: UIColor
        if let currentStarRating = self.currentStarRating, currentStarRating.level < 0 {
            accentRatingBackgroundColor = UIColor(rgb: 0xFF3B30)
        } else {
            accentRatingBackgroundColor = presentationData.theme.list.itemCheckColors.fillColor
        }
        
        let ratingBackgroundColor: UIColor
        let ratingBorderColor: UIColor
        let ratingForegroundColor: UIColor
        
        if state.isEditing {
            navigationContentsAccentColor = collapsedHeaderNavigationContentsAccentColor
            navigationContentsPrimaryColor = collapsedHeaderNavigationContentsPrimaryColor
            navigationContentsSecondaryColor = collapsedHeaderNavigationContentsSecondaryColor
            navigationContentsCanBeExpanded = true
            
            contentButtonBackgroundColor = collapsedHeaderContentButtonBackgroundColor
            contentButtonForegroundColor = collapsedHeaderContentButtonForegroundColor
            
            headerButtonBackgroundColor = collapsedHeaderButtonBackgroundColor
            
            ratingBackgroundColor = accentRatingBackgroundColor
            ratingBorderColor = .clear
            ratingForegroundColor = presentationData.theme.list.itemCheckColors.foregroundColor
        } else if self.isAvatarExpanded {
            navigationContentsAccentColor = expandedAvatarNavigationContentsAccentColor
            navigationContentsPrimaryColor = expandedAvatarNavigationContentsPrimaryColor
            navigationContentsSecondaryColor = expandedAvatarNavigationContentsSecondaryColor
            contentButtonBackgroundColor = expandedAvatarContentButtonBackgroundColor
            contentButtonForegroundColor = expandedAvatarContentButtonForegroundColor
            
            navigationContentsCanBeExpanded = false
            
            headerButtonBackgroundColor = expandedAvatarHeaderButtonBackgroundColor
            
            ratingBackgroundColor = .white
            ratingBorderColor = .clear
            ratingForegroundColor = .clear
        } else {
            let effectiveTransitionFraction: CGFloat = innerBackgroundTransitionFraction < 0.5 ? 0.0 : 1.0
            
            navigationContentsAccentColor = regularNavigationContentsAccentColor.mixedWith(collapsedHeaderNavigationContentsAccentColor, alpha: effectiveTransitionFraction)
            navigationContentsPrimaryColor = regularNavigationContentsPrimaryColor.mixedWith(collapsedHeaderNavigationContentsPrimaryColor, alpha: effectiveTransitionFraction)
            navigationContentsSecondaryColor = regularNavigationContentsSecondaryColor.mixedWith(collapsedHeaderNavigationContentsSecondaryColor, alpha: effectiveTransitionFraction)
            
            if hasCoverColor {
                navigationContentsCanBeExpanded = effectiveTransitionFraction == 1.0
            } else {
                navigationContentsCanBeExpanded = true
            }
            
            contentButtonBackgroundColor = regularContentButtonBackgroundColor
            contentButtonForegroundColor = regularContentButtonForegroundColor
            
            headerButtonBackgroundColor = regularHeaderButtonBackgroundColor.mixedWith(collapsedHeaderButtonBackgroundColor, alpha: effectiveTransitionFraction)
            
            if let status = patchgramCoverEmojiStatus, case let .starGift(_, _, _, _, _, innerColor, outerColor, patternColorValue, _) = status.content {
                let _ = innerColor
                ratingBackgroundColor = UIColor(white: 1.0, alpha: 1.0).mixedWith(accentRatingBackgroundColor, alpha: effectiveTransitionFraction)
                
                let innerColor = UIColor(rgb: UInt32(bitPattern: innerColor))
                let outerColor = UIColor(rgb: UInt32(bitPattern: outerColor))
                let backgroundColor = innerColor.mixedWith(outerColor, alpha: 0.8)

                let patternColor = UIColor(rgb: UInt32(bitPattern: patternColorValue))
                ratingBorderColor = patternColor.withAlphaComponent(0.1).blendOver(background: backgroundColor).mixedWith(.clear, alpha: effectiveTransitionFraction)
                ratingForegroundColor = ratingBorderColor.mixedWith(presentationData.theme.list.itemCheckColors.foregroundColor, alpha: effectiveTransitionFraction)
            } else if let profileColor = patchgramEffectiveProfileColor {
                ratingBackgroundColor = UIColor(white: 1.0, alpha: 1.0).mixedWith(presentationData.theme.list.itemCheckColors.fillColor, alpha: effectiveTransitionFraction)
                
                let backgroundColors = self.context.peerNameColors.getProfile(profileColor, dark: presentationData.theme.overallDarkAppearance)
                
                let innerColor = backgroundColors.main
                let outerColor = backgroundColors.secondary ?? backgroundColors.main
                let backgroundColor = innerColor.mixedWith(outerColor, alpha: 0.8)

                let patternColor = UIColor(white: 0.0, alpha: 0.6)
                ratingBorderColor = patternColor.withAlphaComponent(0.1).blendOver(background: backgroundColor).mixedWith(.clear, alpha: effectiveTransitionFraction)
                ratingForegroundColor = ratingBorderColor.mixedWith(presentationData.theme.list.itemCheckColors.foregroundColor, alpha: effectiveTransitionFraction)
            } else {
                ratingBackgroundColor = accentRatingBackgroundColor
                ratingBorderColor = UIColor.clear
                ratingForegroundColor = presentationData.theme.list.itemCheckColors.foregroundColor
            }
        }
        
        do {
            self.currentCredibilityIcon = credibilityIcon
            
            var emojiStatusSize: CGSize?
            var currentEmojiStatus: PeerEmojiStatus?
            let particleColor: UIColor?
            switch credibilityIcon {
            case .patchgramVerified, .patchgramCustomEmoji:
                particleColor = PatchgramRuntime.disableBadgeEffect ? nil : presentationData.theme.list.itemAccentColor
            default:
                particleColor = nil
            }
            let emojiRegularStatusContent: EmojiStatusComponent.Content
            let emojiExpandedStatusContent: EmojiStatusComponent.Content
            switch credibilityIcon {
            case .none:
                emojiRegularStatusContent = .none
                emojiExpandedStatusContent = .none
            case .premium:
                emojiRegularStatusContent = .premium(color: navigationContentsAccentColor)
                emojiExpandedStatusContent = .premium(color: navigationContentsAccentColor)
                emojiStatusSize = CGSize(width: 30.0, height: 30.0)
            case .verified:
                emojiRegularStatusContent = .verified(fillColor: presentationData.theme.list.itemCheckColors.fillColor, foregroundColor: presentationData.theme.list.itemCheckColors.foregroundColor, sizeType: .large)
                emojiExpandedStatusContent = .verified(fillColor: navigationContentsAccentColor, foregroundColor: .clear, sizeType: .large)
            case .patchgramVerified:
                emojiRegularStatusContent = .image(image: generateTintedImage(image: UIImage(bundleImageName: "PatchgramVerificationBadge"), color: navigationContentsAccentColor), tintColor: nil)
                emojiExpandedStatusContent = emojiRegularStatusContent
            case let .patchgramCustomEmoji(fileId):
                emojiRegularStatusContent = .animation(content: .customEmoji(fileId: fileId), size: CGSize(width: 80.0, height: 80.0), placeholderColor: presentationData.theme.list.mediaPlaceholderColor, themeColor: navigationContentsAccentColor, loopMode: .forever)
                emojiExpandedStatusContent = .animation(content: .customEmoji(fileId: fileId), size: CGSize(width: 80.0, height: 80.0), placeholderColor: navigationContentsAccentColor, themeColor: navigationContentsAccentColor, loopMode: .forever)
            case .fake:
                emojiRegularStatusContent = .text(color: presentationData.theme.chat.message.incoming.scamColor, string: presentationData.strings.Message_FakeAccount.uppercased())
                emojiExpandedStatusContent = emojiRegularStatusContent
            case .scam:
                emojiRegularStatusContent = .text(color: presentationData.theme.chat.message.incoming.scamColor, string: presentationData.strings.Message_ScamAccount.uppercased())
                emojiExpandedStatusContent = emojiRegularStatusContent
            case let .emojiStatus(emojiStatus):
                currentEmojiStatus = emojiStatus
                emojiRegularStatusContent = .animation(content: .customEmoji(fileId: emojiStatus.fileId), size: CGSize(width: 80.0, height: 80.0), placeholderColor: presentationData.theme.list.mediaPlaceholderColor, themeColor: navigationContentsAccentColor, loopMode: .forever)
                emojiExpandedStatusContent = .animation(content: .customEmoji(fileId: emojiStatus.fileId), size: CGSize(width: 80.0, height: 80.0), placeholderColor: navigationContentsAccentColor, themeColor: navigationContentsAccentColor, loopMode: .forever)
            }
            
            let iconSize = self.titleCredibilityIconView.update(
                transition: badgeComponentTransition,
                component: AnyComponent(EmojiStatusComponent(
                    context: self.context,
                    animationCache: self.animationCache,
                    animationRenderer: self.animationRenderer,
                    content: emojiRegularStatusContent,
                    particleColor: particleColor,
                    size: emojiStatusSize,
                    isVisibleForAnimations: true,
                    useSharedAnimation: true,
                    action: { [weak self] in
                        guard let strongSelf = self else {
                            return
                        }
                        if case .premium = strongSelf.currentCredibilityIcon {
                            strongSelf.displayPremiumIntro?(strongSelf.titleCredibilityIconView, currentEmojiStatus, strongSelf.emojiStatusFileAndPackTitle.get(), false)
                        }
                    }
                )),
                environment: {},
                containerSize: CGSize(width: 26.0, height: 26.0)
            )
            let expandedIconSize = self.titleExpandedCredibilityIconView.update(
                transition: badgeComponentTransition,
                component: AnyComponent(EmojiStatusComponent(
                    context: self.context,
                    animationCache: self.animationCache,
                    animationRenderer: self.animationRenderer,
                    content: emojiExpandedStatusContent,
                    particleColor: particleColor,
                    size: emojiStatusSize,
                    isVisibleForAnimations: true,
                    useSharedAnimation: true,
                    action: { [weak self] in
                        guard let strongSelf = self else {
                            return
                        }
                        if case .premium = strongSelf.currentCredibilityIcon {
                            strongSelf.displayPremiumIntro?(strongSelf.titleExpandedCredibilityIconView, currentEmojiStatus, strongSelf.emojiStatusFileAndPackTitle.get(), true)
                        }
                    }
                )),
                environment: {},
                containerSize: CGSize(width: 26.0, height: 26.0)
            )
            
            self.credibilityIconSize = iconSize
            self.titleExpandedCredibilityIconSize = expandedIconSize
        }
        
        do {
            self.currentStatusIcon = statusIcon
            
            var emojiStatusSize: CGSize?
            var currentEmojiStatus: PeerEmojiStatus?
            var particleColor: UIColor?
            var uniqueGiftSlug: String?
            
            let emojiRegularStatusContent: EmojiStatusComponent.Content
            let emojiExpandedStatusContent: EmojiStatusComponent.Content
            switch statusIcon {
            case .premium:
                emojiRegularStatusContent = .premium(color: navigationContentsAccentColor)
                emojiExpandedStatusContent = .premium(color: navigationContentsAccentColor)
                emojiStatusSize = CGSize(width: 30.0, height: 30.0)
            case let .emojiStatus(emojiStatus):
                currentEmojiStatus = emojiStatus
                emojiRegularStatusContent = .animation(content: .customEmoji(fileId: emojiStatus.fileId), size: CGSize(width: 80.0, height: 80.0), placeholderColor: presentationData.theme.list.mediaPlaceholderColor, themeColor: navigationContentsAccentColor, loopMode: .forever)
                emojiExpandedStatusContent = .animation(content: .customEmoji(fileId: emojiStatus.fileId), size: CGSize(width: 80.0, height: 80.0), placeholderColor: navigationContentsAccentColor, themeColor: navigationContentsAccentColor, loopMode: .forever)
                if case let .starGift(_, _, _, slug, _, _, _, _, _) = emojiStatus.content {
                    particleColor = UIColor.white
                    uniqueGiftSlug = slug
                }
            default:
                emojiRegularStatusContent = .none
                emojiExpandedStatusContent = .none
            }
            
            let iconSize = self.titleStatusIconView.update(
                transition: badgeComponentTransition,
                component: AnyComponent(EmojiStatusComponent(
                    context: self.context,
                    animationCache: self.animationCache,
                    animationRenderer: self.animationRenderer,
                    content: emojiRegularStatusContent,
                    particleColor: particleColor,
                    size: emojiStatusSize,
                    isVisibleForAnimations: true,
                    useSharedAnimation: true,
                    action: { [weak self] in
                        guard let self else {
                            return
                        }
                        if let uniqueGiftSlug, !self.isSettings {
                            self.openUniqueGift?(self.titleStatusIconView, uniqueGiftSlug)
                        } else {
                            self.displayPremiumIntro?(self.titleStatusIconView, currentEmojiStatus, self.emojiStatusFileAndPackTitle.get(), false)
                        }
                    },
                    emojiFileUpdated: { [weak self] emojiFile in
                        guard let strongSelf = self else {
                            return
                        }
                        
                        // `.never()` until the pack is known; nil once it is known there is none (the
                        // emoji names no pack, or its owner deleted it), so a tap still opens the screen.
                        if let emojiFile = emojiFile {
                            strongSelf.emojiStatusFileAndPackTitle.set(.never())
                            
                            strongSelf.emojiStatusPackDisposable.set((strongSelf.context.engine.stickers.customEmojiPack(file: emojiFile)
                            |> map { pack -> (TelegramMediaFile, LoadedStickerPack)? in
                                if let pack, case let .result(_, items, _) = pack {
                                    return items.first.flatMap { ($0.file._parse(), pack) }
                                } else {
                                    return nil
                                }
                            }).startStrict(next: { fileAndPackTitle in
                                guard let strongSelf = self else {
                                    return
                                }
                                strongSelf.emojiStatusFileAndPackTitle.set(.single(fileAndPackTitle))
                            }))
                        } else {
                            strongSelf.emojiStatusPackDisposable.set(nil)
                            strongSelf.emojiStatusFileAndPackTitle.set(.single(nil))
                        }
                    }
                )),
                environment: {},
                containerSize: CGSize(width: 26.0, height: 26.0)
            )
            let expandedIconSize = self.titleExpandedStatusIconView.update(
                transition: badgeComponentTransition,
                component: AnyComponent(EmojiStatusComponent(
                    context: self.context,
                    animationCache: self.animationCache,
                    animationRenderer: self.animationRenderer,
                    content: emojiExpandedStatusContent,
                    particleColor: particleColor,
                    size: emojiStatusSize,
                    isVisibleForAnimations: true,
                    useSharedAnimation: true,
                    action: { [weak self] in
                        guard let self else {
                            return
                        }
                        if let uniqueGiftSlug, !self.isSettings {
                            self.openUniqueGift?(self.titleExpandedStatusIconView, uniqueGiftSlug)
                        } else {
                            self.displayPremiumIntro?(self.titleExpandedStatusIconView, currentEmojiStatus, self.emojiStatusFileAndPackTitle.get(), true)
                        }
                    }
                )),
                environment: {},
                containerSize: CGSize(width: 26.0, height: 26.0)
            )
            
            self.statusIconSize = iconSize
            self.titleExpandedStatusIconSize = expandedIconSize
        }
        
        do {
            self.currentVerifiedIcon = verifiedIcon
            
            let particleColor: UIColor?
            switch verifiedIcon {
            case .patchgramVerified, .patchgramCustomEmoji:
                particleColor = PatchgramRuntime.disableBadgeEffect ? nil : presentationData.theme.list.itemAccentColor
            default:
                particleColor = nil
            }
            let emojiRegularStatusContent: EmojiStatusComponent.Content
            let emojiExpandedStatusContent: EmojiStatusComponent.Content
            switch verifiedIcon {
            case .verified:
                emojiRegularStatusContent = .verified(fillColor: presentationData.theme.list.itemCheckColors.fillColor, foregroundColor: presentationData.theme.list.itemCheckColors.foregroundColor, sizeType: .large)
                emojiExpandedStatusContent = .verified(fillColor: navigationContentsAccentColor, foregroundColor: .clear, sizeType: .large)
            case .patchgramVerified:
                emojiRegularStatusContent = .image(image: generateTintedImage(image: UIImage(bundleImageName: "PatchgramVerificationBadge"), color: navigationContentsAccentColor), tintColor: nil)
                emojiExpandedStatusContent = emojiRegularStatusContent
            case let .patchgramCustomEmoji(fileId):
                emojiRegularStatusContent = .animation(content: .customEmoji(fileId: fileId), size: CGSize(width: 80.0, height: 80.0), placeholderColor: presentationData.theme.list.mediaPlaceholderColor, themeColor: navigationContentsAccentColor, loopMode: .forever)
                emojiExpandedStatusContent = .animation(content: .customEmoji(fileId: fileId), size: CGSize(width: 80.0, height: 80.0), placeholderColor: navigationContentsAccentColor, themeColor: navigationContentsAccentColor, loopMode: .forever)
            case let .emojiStatus(emojiStatus):
                emojiRegularStatusContent = .animation(content: .customEmoji(fileId: emojiStatus.fileId), size: CGSize(width: 80.0, height: 80.0), placeholderColor: presentationData.theme.list.mediaPlaceholderColor, themeColor: navigationContentsAccentColor, loopMode: .forever)
                emojiExpandedStatusContent = .animation(content: .customEmoji(fileId: emojiStatus.fileId), size: CGSize(width: 80.0, height: 80.0), placeholderColor: navigationContentsAccentColor, themeColor: navigationContentsAccentColor, loopMode: .forever)
            default:
                emojiRegularStatusContent = .none
                emojiExpandedStatusContent = .none
            }
            
            let iconSize = self.titleVerifiedIconView.update(
                transition: badgeComponentTransition,
                component: AnyComponent(EmojiStatusComponent(
                    context: self.context,
                    animationCache: self.animationCache,
                    animationRenderer: self.animationRenderer,
                    content: emojiRegularStatusContent,
                    particleColor: particleColor,
                    isVisibleForAnimations: true,
                    useSharedAnimation: true,
                    action: { [weak self] in
                        guard let self, let description = self.currentPatchgramDescription else {
                            return
                        }
                        switch self.currentVerifiedIcon {
                        case .patchgramVerified, .patchgramCustomEmoji:
                            self.displayPatchgramVerification?(self.isAvatarExpanded ? self.titleExpandedVerifiedIconView : self.titleVerifiedIconView, nil, description)
                        default:
                            break
                        }
                    },
                    emojiFileUpdated: nil
                )),
                environment: {},
                containerSize: CGSize(width: 26.0, height: 26.0)
            )
            let expandedIconSize = self.titleExpandedVerifiedIconView.update(
                transition: badgeComponentTransition,
                component: AnyComponent(EmojiStatusComponent(
                    context: self.context,
                    animationCache: self.animationCache,
                    animationRenderer: self.animationRenderer,
                    content: emojiExpandedStatusContent,
                    particleColor: particleColor,
                    isVisibleForAnimations: true,
                    useSharedAnimation: true,
                    action: { [weak self] in
                        guard let self, let description = self.currentPatchgramDescription else {
                            return
                        }
                        switch self.currentVerifiedIcon {
                        case .patchgramVerified, .patchgramCustomEmoji:
                            self.displayPatchgramVerification?(self.titleExpandedVerifiedIconView, nil, description)
                        default:
                            break
                        }
                    }
                )),
                environment: {},
                containerSize: CGSize(width: 26.0, height: 26.0)
            )
            
            self.verifiedIconSize = iconSize
            self.titleExpandedVerifiedIconSize = expandedIconSize
        }

        self.currentPatchgramIcon = patchgramIcon

        // Left-placed badges render before the name and right-placed ones after it, each in its
        // own strip. Their layouts are settled here and the strips drawn once the name's width is
        // known (after the title's constraint), because a narrow row budgets them against it.
        let patchgramStripIconSize = CGSize(width: 26.0, height: 26.0)
        let patchgramStripSpacing: CGFloat = 3.0
        let patchgramLeftItems = self.currentPatchgramItems.filter { $0.placement == .left }
        let patchgramRightItems = self.currentPatchgramItems.filter { $0.placement == .right }

        func patchgramStripLayout(_ items: [PatchgramBadgeItem]) -> PatchgramBadgeStripLayout {
            // Deliberately unconstrained: every badge is drawn at full size, and the title row
            // as a whole scrolls when the result outgrows the screen. Constraining here would
            // shrink the badges, and letting the strip scroll on its own would fight the row's
            // own drag. A row too narrow to keep the name readable is the one exception (below).
            return PatchgramBadgeStripLayout(
                itemCount: items.count,
                iconSize: patchgramStripIconSize,
                spacing: patchgramStripSpacing,
                availableWidth: CGFloat(max(1, items.count)) * (patchgramStripIconSize.width + patchgramStripSpacing)
            )
        }
        var patchgramLeftStripLayout = patchgramStripLayout(patchgramLeftItems)
        var patchgramRightStripLayout = patchgramStripLayout(patchgramRightItems)
        
        var actualNavigationContentsColor = navigationContentsAccentColor
        if !hasPatchgramProfileAppearance && !PatchgramDesign.isLegacyDesignEnabled {
            actualNavigationContentsColor = presentationData.theme.chat.inputPanel.panelControlColor
        }
        
        self.navigationButtonContainer.updateContentsColor(backgroundContentColor: headerButtonBackgroundColor, contentsColor: actualNavigationContentsColor, isOverColoredContents: !navigationContentsCanBeExpanded, transition: navigationTransition)
        self.expansionGlassTint = navigationContentsCanBeExpanded ? nil : headerButtonBackgroundColor
        self.updateNavigationGlass?((hasPatchgramProfileAppearance && !self.isAvatarExpanded) || navigationContentsCanBeExpanded ? .plain : .tinted(headerButtonBackgroundColor), navigationTransition)
        
        self.titleNode.updateTintColor(color: navigationContentsPrimaryColor, transition: navigationTransition)
        self.subtitleNode.updateTintColor(color: navigationContentsSecondaryColor, transition: navigationTransition)
        self.panelSubtitleNode.updateTintColor(color: navigationContentsSecondaryColor, transition: navigationTransition)
        var titleBrightness: CGFloat = 0.0
        navigationContentsPrimaryColor.getHue(nil, saturation: nil, brightness: &titleBrightness, alpha: nil)
        if isSearching {
            self.controller?.setStatusBarStyle((searchPresentationData ?? presentationData).theme.overallDarkAppearance ? .White : .Black, animated: !isFirstTime && (animateHeader || searchStateChanged))
        } else {
            self.controller?.setStatusBarStyle(titleBrightness > 0.5 ? .White : .Black, animated: !isFirstTime && (animateHeader || searchStateChanged))
        }
        
        self.avatarListNode.avatarContainerNode.updateTransitionFraction(transitionFraction, transition: transition)
        self.avatarListNode.listContainerNode.currentItemNode?.updateTransitionFraction(transitionFraction, transition: transition)
        self.avatarOverlayNode.updateTransitionFraction(transitionFraction, transition: transition)
        
        // The expanded photo plus the block under it (name, status, action buttons). Every expanded
        // height below derives from this one size: the gallery's frame, the header's height and so the
        // list's origin, the name and buttons anchored to its bottom, and the gallery's touch claim. In
        // a short container the photo gives way so the buttons and some of the list stay on screen.
        let expandedAvatarBottomBlockHeight: CGFloat = (self.isSettings || self.isMyProfile) ? 60.0 : 98.0
        let expandedAvatarPhotoHeight = PeerInfoHeaderLayout.expandedAvatarHeight(width: width, containerHeight: containerHeight, bottomBlockHeight: expandedAvatarBottomBlockHeight, capsShortContainer: deviceMetrics.type != .tablet)
        self.expandedAvatarPhotoHeight = expandedAvatarPhotoHeight
        let expandedAvatarListHeight = expandedAvatarPhotoHeight + expandedAvatarBottomBlockHeight

        let expandedAvatarListSize = CGSize(width: width, height: expandedAvatarListHeight)
                
        var isPremium = false
        var isVerified = false
        var isFake = false
        var isPatchgramVerified = false
        let titleStringText: String
        let smallTitleAttributes: MultiScaleTextState.Attributes
        let titleAttributes: MultiScaleTextState.Attributes
        let subtitleStringText: String
        var subtitleAttributedText: NSAttributedString?
        let smallSubtitleAttributes: MultiScaleTextState.Attributes
        let subtitleAttributes: MultiScaleTextState.Attributes
        var subtitleIsButton: Bool = false
        var panelSubtitleString: (text: String, attributes: MultiScaleTextState.Attributes)?
        let usernameString: (text: String, attributes: MultiScaleTextState.Attributes)
        if let peer = peer {
            isPremium = peer.isPremium
            isVerified = peer.isVerified
            isFake = peer.isFake || peer.isScam
            isPatchgramVerified = peer.patchgramVerification != nil && !(peer.id == self.context.account.peerId && PatchgramRuntime.disableVisualBadge)
        }
        
        let titleShadowColor: UIColor? = nil
        
        var displayStandardTitle = false
        
        if let peer = peer {
            var title: String
            if peer.id == self.context.account.peerId && !self.isSettings && !self.isMyProfile {
                if case .replyThread = self.chatLocation {
                    title = presentationData.strings.Conversation_MyNotes
                } else {
                    displayStandardTitle = true
                    title = presentationData.strings.Conversation_SavedMessages
                }
            } else if peer.id.isAnonymousSavedMessages {
                title = presentationData.strings.ChatList_AuthorHidden
            } else if let threadData = threadData {
                title = threadData.info.title
            } else {
                title = peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
            }
            title = title.replacingOccurrences(of: "\u{1160}", with: "").replacingOccurrences(of: "\u{3164}", with: "")
            if title.replacingOccurrences(of: "\u{fe0e}", with: "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                title = "" //"\u{00A0}"
            }
            if title.isEmpty {
                // Patchgram: a hidden phone or username must not stand in as the title — a name is
                // read at a glance and cannot be covered the way the row below it is.
                let patchgramIsOwnPeer = peer.id == self.context.account.peerId
                let patchgramHidePhone = patchgramIsOwnPeer
                    ? (PatchgramRuntime.hidePhone || PatchgramRuntime.myProfileHidePhone)
                    : (PatchgramRuntime.otherProfileHidePhone || PatchgramRuntime.otherProfileHidePhoneFull)
                let patchgramHideUsername = patchgramIsOwnPeer
                    ? PatchgramRuntime.myProfileHideUsernames
                    : (PatchgramRuntime.otherProfileHideUsernames || PatchgramRuntime.otherProfileHideUsernamesFull)
                if case let .user(user) = peer, let phone = user.phone, !patchgramHidePhone {
                    title = formatPhoneNumber(context: self.context, number: phone)
                } else if let addressName = peer.addressName, !patchgramHideUsername {
                    title = "@\(addressName)"
                } else {
                    title = "_"
                }
            }

            titleStringText = title
            titleAttributes = MultiScaleTextState.Attributes(font: Font.medium(28.0), color: navigationContentsPrimaryColor)
            smallTitleAttributes = MultiScaleTextState.Attributes(font: Font.medium(28.0), color: navigationContentsPrimaryColor, shadowColor: titleShadowColor)
            
            if self.isSettings, case let .user(user) = peer {
                // Patchgram "My Profile": the settings header is a plain line of text with nowhere
                // to put a spoiler, so anything hidden on the profile is left out of it entirely —
                // "Full" and "Spoiler" alike.
                let patchgramHidePhone = PatchgramRuntime.hidePhone || PatchgramRuntime.myProfileHidePhone
                var subtitle = patchgramHidePhone ? "" : formatPhoneNumber(context: self.context, number: user.phone ?? "")

                if let mainUsername = user.addressName, !mainUsername.isEmpty, !PatchgramRuntime.myProfileHideUsernames {
                    subtitle = subtitle.isEmpty ? "@\(mainUsername)" : "\(subtitle) • @\(mainUsername)"
                }
                subtitleStringText = subtitle
                subtitleAttributes = MultiScaleTextState.Attributes(font: Font.regular(17.0), color: .white)
                smallSubtitleAttributes = MultiScaleTextState.Attributes(font: Font.regular(16.0), color: .white, shadowColor: titleShadowColor)
                
                usernameString = ("", MultiScaleTextState.Attributes(font: Font.regular(16.0), color: .white))
            } else if self.isMyProfile || peer.id == self.context.account.peerId {
                let subtitleColor: UIColor
                subtitleColor = .white
                
                // The account's own status as the server reports it ("online", "last seen at 13:20"),
                // fetched directly because Postbox keeps no presence for the account itself. Until
                // the first answer arrives it reads "online", which is what the account is right now.
                subtitleStringText = statusData?.text ?? presentationData.strings.Presence_online
                subtitleAttributes = MultiScaleTextState.Attributes(font: Font.regular(17.0), color: subtitleColor)
                smallSubtitleAttributes = MultiScaleTextState.Attributes(font: Font.regular(16.0), color: .white, shadowColor: titleShadowColor)
                
                usernameString = ("", MultiScaleTextState.Attributes(font: Font.regular(16.0), color: .white))

                let (maybePanelStatusData, _, _) = panelStatusData
                if let panelStatusData = maybePanelStatusData {
                    let subtitleColor: UIColor
                    if panelStatusData.isActivity {
                        subtitleColor = UIColor.white
                    } else {
                        subtitleColor = UIColor.white
                    }
                    panelSubtitleString = (panelStatusData.text, MultiScaleTextState.Attributes(font: Font.regular(17.0), color: subtitleColor))
                }
            } else if let _ = threadData {
                let subtitleColor: UIColor = .white
                
                let statusText: String
                if case let .user(user) = peer, user.isForum {
                    statusText = " "
                } else {
                    statusText = peer.debugDisplayTitle
                    subtitleIsButton = true
                }
                
                subtitleStringText = statusText
                subtitleAttributes = MultiScaleTextState.Attributes(font: Font.semibold(16.0), color: subtitleColor)
                smallSubtitleAttributes = MultiScaleTextState.Attributes(font: Font.regular(16.0), color: .white, shadowColor: titleShadowColor)
                
                usernameString = ("", MultiScaleTextState.Attributes(font: Font.regular(16.0), color: .white))

                let (maybePanelStatusData, _, _) = panelStatusData
                if let panelStatusData = maybePanelStatusData {
                    let subtitleColor: UIColor
                    if panelStatusData.isActivity {
                        subtitleColor = UIColor.white
                    } else {
                        subtitleColor = UIColor.white
                    }
                    panelSubtitleString = (panelStatusData.text, MultiScaleTextState.Attributes(font: Font.regular(17.0), color: subtitleColor))
                }
            } else if let statusData = statusData {
                let subtitleColor: UIColor
                if statusData.isActivity {
                    subtitleColor = UIColor.white
                } else {
                    subtitleColor = UIColor.white
                }
                
                subtitleStringText = statusData.text
                subtitleAttributes = MultiScaleTextState.Attributes(font: Font.regular(17.0), color: subtitleColor)
                smallSubtitleAttributes = MultiScaleTextState.Attributes(font: Font.regular(16.0), color: .white, shadowColor: titleShadowColor)
                if statusData.hasHiddenCommunityPrefix {
                    let icon = UIImage(bundleImageName: "Chat List/HiddenIcon")?.withRenderingMode(.alwaysTemplate)
                    if let icon {
                        let result = NSMutableAttributedString(string: " #  \(statusData.text)")
                        result.addAttribute(.attachment, value: icon, range: NSRange(location: 1, length: 1))
                        result.addAttribute(.baselineOffset, value: 1.0, range: NSRange(location: 1, length: 1))
                        subtitleAttributedText = result
                    } else {
                        subtitleAttributedText = NSAttributedString(string: statusData.text)
                    }
                }
                
                usernameString = ("", MultiScaleTextState.Attributes(font: Font.regular(16.0), color: .white))

                let (maybePanelStatusData, _, _) = panelStatusData
                if let panelStatusData = maybePanelStatusData {
                    let subtitleColor: UIColor
                    if panelStatusData.isActivity {
                        subtitleColor = UIColor.white
                    } else {
                        subtitleColor = UIColor.white
                    }
                    panelSubtitleString = (panelStatusData.text, MultiScaleTextState.Attributes(font: Font.regular(17.0), color: subtitleColor))
                }
            } else {
                subtitleStringText = " "
                subtitleAttributes = MultiScaleTextState.Attributes(font: Font.regular(16.0), color: .white)
                smallSubtitleAttributes = MultiScaleTextState.Attributes(font: Font.regular(16.0), color: .white, shadowColor: titleShadowColor)
                
                usernameString = ("", MultiScaleTextState.Attributes(font: Font.regular(16.0), color: .white))
                
                let (maybePanelStatusData, _, _) = panelStatusData
                if let panelStatusData = maybePanelStatusData {
                    let subtitleColor: UIColor
                    if panelStatusData.isActivity {
                        subtitleColor = UIColor.white
                    } else {
                        subtitleColor = UIColor.white
                    }
                    panelSubtitleString = (panelStatusData.text, MultiScaleTextState.Attributes(font: Font.regular(17.0), color: subtitleColor))
                }
            }
        } else {
            titleStringText = " "
            titleAttributes = MultiScaleTextState.Attributes(font: Font.regular(24.0), color: navigationContentsPrimaryColor)
            smallTitleAttributes = MultiScaleTextState.Attributes(font: Font.regular(24.0), color: navigationContentsPrimaryColor, shadowColor: titleShadowColor)
            
            subtitleStringText = " "
            subtitleAttributes = MultiScaleTextState.Attributes(font: Font.regular(16.0), color: .white)
            smallSubtitleAttributes = MultiScaleTextState.Attributes(font: Font.regular(16.0), color: .white, shadowColor: titleShadowColor)
            
            usernameString = ("", MultiScaleTextState.Attributes(font: Font.regular(16.0), color: .white))
        }
        
        // In the concept layout the title and all of its badges form a single centred row.
        // Reserve the badge widths before measuring the title so ImmediateTextNode keeps its
        // normal truncation (ellipsis) behavior for long names.
        let conceptCenteredExpandedTitle = self.usesProfileDesign && !self.isSettings
        let titleMinScale: CGFloat = 0.6
        let expandedTitleScale: CGFloat = conceptCenteredExpandedTitle ? 1.0 : 0.8
        var expandedTitleTextWidth: CGFloat = 0.0

        // The name scrolls inside a clipped marquee; badges keep their own frames outside it.
        var conceptLeadingBadgeWidth: CGFloat = 0.0
        var conceptTrailingBadgeWidth: CGFloat = 0.0
        if conceptCenteredExpandedTitle {
            if let size = self.statusIconSize, size.width > 0.0 {
                conceptTrailingBadgeWidth += 4.0 + size.width
            }
            if let size = self.credibilityIconSize, size.width > 0.0 {
                conceptTrailingBadgeWidth += 4.0 + size.width
            }
            if let size = self.verifiedIconSize, size.width > 0.0 {
                switch verifiedIcon {
                case .verified, .patchgramVerified, .patchgramCustomEmoji:
                    conceptTrailingBadgeWidth += 4.0 + size.width
                default:
                    conceptLeadingBadgeWidth = max(conceptLeadingBadgeWidth, 4.0 + size.width)
                }
            }
            // A capped reservation for both strips is applied below so a large badge set cannot
            // consume the entire name. The subtitle has an independent width budget.
        }

        let textSideInset: CGFloat = 36.0
        let expandedAvatarHeight: CGFloat = expandedAvatarListSize.height
        
        var titleConstrainedSize = CGSize(width: width - stripLeft - stripRight - textSideInset * 2.0 - (isPremium || isVerified || isFake || isPatchgramVerified ? 20.0 : 0.0), height: .greatestFiniteMagnitude)
        if let statusIconSize = self.statusIconSize, statusIconSize.width > 0.0, let credibilityIconSize = self.credibilityIconSize, credibilityIconSize.width > 0.0 {
            titleConstrainedSize.width = max(40.0, titleConstrainedSize.width - 4.0 - statusIconSize.width)
        }
        if conceptCenteredExpandedTitle {
            // The badges are laid out unconstrained on purpose — the whole row scrolls when they
            // outgrow the screen. So the reservation taken out of the name is capped: subtracting
            // the full run left a set of ten badges with nothing but the 40pt floor, which reads on
            // screen as the name having disappeared. Past the cap the row simply scrolls further.
            let conceptBadgeWidth = min(conceptLeadingBadgeWidth + conceptTrailingBadgeWidth, max(0.0, (width - stripLeft - stripRight - textSideInset * 2.0) * 0.5))
            titleConstrainedSize.width = max(40.0, width - stripLeft - stripRight - textSideInset * 2.0 - conceptBadgeWidth)
        }
        let unbadgedTitleWidth = titleConstrainedSize.width
        // The name's own icons (status, credibility, verification), which keep their size in any row.
        var titleIconsWidth: (leading: CGFloat, trailing: CGFloat) = (0.0, 0.0)
        do {
            var leadingWidth: CGFloat = 0.0
            var trailingWidth: CGFloat = 0.0
            for size in [self.statusIconSize, self.credibilityIconSize] {
                if let size, size.width > 0.0 { trailingWidth += size.width + 4.0 }
            }
            if let size = self.verifiedIconSize, size.width > 0.0 {
                switch verifiedIcon {
                case .verified, .patchgramVerified, .patchgramCustomEmoji:
                    trailingWidth += size.width + 4.0
                default:
                    leadingWidth += size.width + 4.0
                }
            }
            titleIconsWidth = (leading: leadingWidth, trailing: trailingWidth)
            if patchgramLeftStripLayout.size.width > 0.0 { leadingWidth += patchgramLeftStripLayout.size.width + 4.0 }
            if patchgramRightStripLayout.size.width > 0.0 { trailingWidth += patchgramRightStripLayout.size.width + 4.0 }
            titleConstrainedSize.width = min(titleConstrainedSize.width, PeerInfoHeaderLayout.titleTextWidth(availableWidth: width - stripLeft - stripRight - (conceptCenteredExpandedTitle ? 120.0 : 32.0), leadingWidth: leadingWidth, trailingWidth: trailingWidth))
            expandedTitleTextWidth = max(40.0, PeerInfoHeaderLayout.titleTextWidth(availableWidth: width - stripLeft - stripRight - 32.0, leadingWidth: leadingWidth, trailingWidth: trailingWidth))
        }
        let titleNavigationReservation: CGFloat = (PatchgramDesign.isLegacyDesignEnabled ? self.navigationButtonContainer.rightButtonNodes.count : self.navigationRowRightButtonCount) > 1 ? 60.0 : 0.0
        if titleNavigationReservation > 0.0 {
            titleConstrainedSize.width = max(40.0, titleConstrainedSize.width - titleNavigationReservation)
        }

        // Patchgram: a row narrower than any phone's (the 320pt split master column on iPhone Duo)
        // cannot hold the name between two unconstrained strips: the cap above leaves the name a
        // sliver and the row spills past both edges, where it is clipped. Once the name would be cut
        // below a floor, the strips get a width budget instead: the shared allocation shrinks them and
        // then folds their tail into "+N", as list rows do, so the whole row fits the band. The budget
        // already leaves the Search/Edit reservation out: collapsed into the navigation bar the whole
        // row, strips included, has to fit between those buttons, not only the name.
        // A phone's full width is never this narrow and keeps the layout above.
        var budgetedTitleWidth: CGFloat?
        let titleRowWidth = width - stripLeft - stripRight
        if !conceptCenteredExpandedTitle && !(patchgramLeftItems.isEmpty && patchgramRightItems.isEmpty) && titleRowWidth < PeerInfoHeaderLayout.narrowTitleRowWidth && titleConstrainedSize.width < PeerInfoHeaderLayout.narrowTitleMinimumWidth {
            let naturalTitleWidth = ceil(NSAttributedString(string: titleStringText, font: titleAttributes.font, textColor: titleAttributes.color).boundingRect(with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], context: nil).width)
            if naturalTitleWidth > titleConstrainedSize.width {
                let allocation = PatchgramBadgeStripAllocation.make(
                    availableWidth: titleRowWidth - 32.0 - titleIconsWidth.leading - titleIconsWidth.trailing - titleNavigationReservation,
                    naturalTitleWidth: naturalTitleWidth,
                    leftItemCount: patchgramLeftItems.count,
                    rightItemCount: patchgramRightItems.count,
                    iconSize: patchgramStripIconSize,
                    spacing: patchgramStripSpacing,
                    padding: 4.0,
                    minimumTitleWidth: PeerInfoHeaderLayout.narrowTitleMinimumWidth
                )
                patchgramLeftStripLayout = allocation.left
                patchgramRightStripLayout = allocation.right
                budgetedTitleWidth = min(unbadgedTitleWidth, allocation.titleWidth)
            }
        }

        do {
            let particleColor: UIColor?
            switch patchgramIcon {
            case .patchgramVerified, .patchgramCustomEmoji:
                particleColor = PatchgramRuntime.disableBadgeEffect ? nil : presentationData.theme.list.itemAccentColor
            default:
                particleColor = nil
            }
            let patchgramStripSource = PatchgramBadgeStripSource(context: self.context)

            func patchgramStripComponent(
                items: [PatchgramBadgeItem],
                layout: PatchgramBadgeStripLayout,
                placeholderColor: UIColor
            ) -> AnyComponent<Empty> {
                return AnyComponent(PatchgramBadgeStripComponent(
                    source: patchgramStripSource,
                    items: items,
                    layout: layout,
                    tintColor: navigationContentsAccentColor,
                    placeholderColor: placeholderColor,
                    particleColor: particleColor,
                    isVisibleForAnimations: true,
                    action: { [weak self] item, badgeView in
                        guard let self else {
                            return
                        }
                        // Anchor on the badge that was actually tapped — a shared anchor would park
                        // every tooltip over the same icon. The tooltip carries the badge's name and
                        // nothing else; its description belongs to the badge itself, not to a
                        // popover the user has to dismiss to keep reading.
                        if let title = item.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                            self.displayPatchgramVerification?(badgeView, title, "")
                        } else if let body = item.description ?? self.currentPatchgramDescription {
                            self.displayPatchgramVerification?(badgeView, nil, patchgramBadgeDescription(body, peer: peer, strings: presentationData.strings, nameDisplayOrder: presentationData.nameDisplayOrder))
                        }
                    }
                ))
            }

            let leadingIconSize = self.titleLeadingPatchgramIconView.update(
                transition: badgeComponentTransition,
                component: patchgramStripComponent(items: patchgramLeftItems, layout: patchgramLeftStripLayout, placeholderColor: presentationData.theme.list.mediaPlaceholderColor),
                environment: {},
                containerSize: patchgramLeftStripLayout.size
            )
            let expandedLeadingIconSize = self.titleExpandedLeadingPatchgramIconView.update(
                transition: badgeComponentTransition,
                component: patchgramStripComponent(items: patchgramLeftItems, layout: patchgramLeftStripLayout, placeholderColor: navigationContentsAccentColor),
                environment: {},
                containerSize: patchgramLeftStripLayout.size
            )
            self.leadingPatchgramIconSize = leadingIconSize
            self.titleExpandedLeadingPatchgramIconSize = expandedLeadingIconSize

            let iconSize = self.titlePatchgramIconView.update(
                transition: badgeComponentTransition,
                component: patchgramStripComponent(items: patchgramRightItems, layout: patchgramRightStripLayout, placeholderColor: presentationData.theme.list.mediaPlaceholderColor),
                environment: {},
                containerSize: patchgramRightStripLayout.size
            )
            let expandedIconSize = self.titleExpandedPatchgramIconView.update(
                transition: badgeComponentTransition,
                component: patchgramStripComponent(items: patchgramRightItems, layout: patchgramRightStripLayout, placeholderColor: navigationContentsAccentColor),
                environment: {},
                containerSize: patchgramRightStripLayout.size
            )
            self.patchgramIconSize = iconSize
            self.titleExpandedPatchgramIconSize = expandedIconSize
        }
        
        // VoiceOver reads the badge drawn beside the name, as a chat list row does (ChatListItem).
        var titleAccessibilityText = titleStringText
        switch credibilityIcon {
        case .verified:
            titleAccessibilityText += ", \(presentationData.strings.VoiceOver_Common_Verified)"
        case .premium:
            titleAccessibilityText += ", \(presentationData.strings.Premium_Premium)"
        case .fake:
            titleAccessibilityText += ", \(presentationData.strings.Message_FakeAccount)"
        case .scam:
            titleAccessibilityText += ", \(presentationData.strings.Message_ScamAccount)"
        case .none, .emojiStatus, .patchgramVerified, .patchgramCustomEmoji:
            break
        }
        
        var titleNodeLayout = self.titleNode.updateLayout(attributedText: NSAttributedString(string: titleStringText), accessibilityText: titleAccessibilityText, states: [
            TitleNodeStateRegular: MultiScaleTextState(attributes: titleAttributes, constrainedSize: titleConstrainedSize),
            TitleNodeStateExpanded: MultiScaleTextState(attributes: smallTitleAttributes, constrainedSize: titleConstrainedSize)
        ], mainState: TitleNodeStateRegular)
        self.titleNode.setTextVisible(false)
        
        var subtitleRatingSize: CGSize?

        if let cachedData = cachedData as? CachedUserData, let starRating = cachedData.starRating, !PatchgramRuntime.disablePaidVisualsRating {
            self.currentStarRating = starRating
            self.currentPendingStarRating = cachedData.pendingStarRating
        } else {
            self.currentStarRating = nil
            self.currentPendingStarRating = nil
        }

        #if DEBUG && false
        if "".isEmpty {
            let starRating: TelegramStarRating

            if self.context.account.peerId.id._internalGetInt64Value() == 654152421 {
                starRating = TelegramStarRating(level: -1, currentLevelStars: -1, stars: -100, nextLevelStars: 0)
            } else {
                starRating = TelegramStarRating(level: 2, currentLevelStars: 1000, stars: 2000, nextLevelStars: 3000)
            }
            self.currentStarRating = starRating

            if let _ = starRating.nextLevelStars {
                //self.currentPendingStarRating = TelegramStarPendingRating(rating: TelegramStarRating(level: starRating.level, currentLevelStars: starRating.currentLevelStars, stars: starRating.stars + 234, nextLevelStars: starRating.nextLevelStars), timestamp: Int32(Date().timeIntervalSince1970) + 60 * 60 * 24 * 3)
                self.currentPendingStarRating = TelegramStarPendingRating(rating: TelegramStarRating(level: starRating.level + 2, currentLevelStars: starRating.nextLevelStars!, stars: max(500, starRating.nextLevelStars! + starRating.nextLevelStars! / 2 - starRating.nextLevelStars! / 4), nextLevelStars: max(1000, starRating.nextLevelStars! * 2)), timestamp: Int32(Date().timeIntervalSince1970) + 60 * 60 * 24 * 3)
            }
        }
        #endif

        self.avatarListNode.avatarContainerNode.updateAccessibility(label: presentationData.strings.Privacy_ProfilePhoto, moreLabel: presentationData.strings.Common_More)
        
        if let starRating = self.currentStarRating {
            let subtitleRating: ComponentView<Empty>
            var subtitleRatingTransition = ComponentTransition(transition)
            if let current = self.subtitleRating {
                subtitleRating = current
            } else {
                subtitleRatingTransition = .immediate
                subtitleRating = ComponentView()
                self.subtitleRating = subtitleRating
            }

            subtitleRatingSize = subtitleRating.update(
                transition: subtitleRatingTransition,
                component: AnyComponent(PeerInfoRatingComponent(
                    backgroundColor: ratingBackgroundColor,
                    borderColor: ratingBorderColor,
                    foregroundColor: ratingForegroundColor,
                    level: Int(starRating.level),
                    action: { [weak self] in
                        guard let self, let peer = self.peer, let currentStarRating = self.currentStarRating else {
                            return
                        }
                        self.controller?.push(ProfileLevelInfoScreen(
                            context: self.context,
                            peer: peer,
                            starRating: currentStarRating,
                            pendingStarRating: self.currentPendingStarRating,
                            customTheme: self.presentationData?.theme
                        ))
                    },
                    debugLevel: self.context.sharedContext.immediateExperimentalUISettings.debugRatingLayout,
                    accessibilityLabel: presentationData.strings.ProfileLevelInfo_Title
                )),
                environment: {},
                containerSize: CGSize(width: width - 12.0 * 2.0 - stripLeft - stripRight, height: 100.0)
            )
            if let subtitleRatingView = subtitleRating.view {
                if subtitleRatingView.superview == nil {
                    self.subtitleNodeContainer.view.addSubview(subtitleRatingView)
                }
            }
        } else {
            if let subtitleRating = self.subtitleRating {
                self.subtitleRating = nil
                subtitleRating.view?.removeFromSuperview()
            }
        }

        // The rating is positioned with a 1 pt overlap at the text's leading edge.
        let subtitleRatingInset = subtitleRatingSize.map { $0.width - 1.0 } ?? 0.0
        let subtitleConstrainedSize = CGSize(width: PeerInfoHeaderLayout.subtitleTextWidth(availableWidth: width - stripLeft - stripRight, sideInset: textSideInset, ratingWidth: subtitleRatingInset), height: .greatestFiniteMagnitude)
        let expandedSubtitleConstrainedSize = CGSize(width: PeerInfoHeaderLayout.subtitleTextWidth(availableWidth: width - stripLeft - stripRight, sideInset: self.isSettings ? 16.0 : textSideInset, ratingWidth: subtitleRatingInset), height: .greatestFiniteMagnitude)
        let subtitleMainState = self.isSettings && self.isAvatarExpanded ? TitleNodeStateExpanded : TitleNodeStateRegular

        let subtitleStates: [AnyHashable: MultiScaleTextState] = [
            TitleNodeStateRegular: MultiScaleTextState(attributes: subtitleAttributes, constrainedSize: subtitleConstrainedSize),
            TitleNodeStateExpanded: MultiScaleTextState(attributes: smallSubtitleAttributes, constrainedSize: expandedSubtitleConstrainedSize)
        ]
        let subtitleNodeLayout: [AnyHashable: MultiScaleTextLayout]
        if let subtitleAttributedText {
            subtitleNodeLayout = self.subtitleNode.updateLayout(attributedText: subtitleAttributedText, accessibilityText: subtitleStringText, states: subtitleStates, mainState: subtitleMainState)
        } else {
            subtitleNodeLayout = self.subtitleNode.updateLayout(text: subtitleStringText, states: subtitleStates, mainState: subtitleMainState)
        }
        
        var subtitleButtonHorizontalOffset: CGFloat = 0.0
        if subtitleIsButton {
            let subtitleBackgroundNode: ASDisplayNode
            if let current = self.subtitleBackgroundNode {
                subtitleBackgroundNode = current
            } else {
                subtitleBackgroundNode = ASDisplayNode()
                self.subtitleBackgroundNode = subtitleBackgroundNode
                self.subtitleNode.insertSubnode(subtitleBackgroundNode, at: 0)
            }
            
            let subtitleBackgroundButton: HighlightTrackingButtonNode
            if let current = self.subtitleBackgroundButton {
                subtitleBackgroundButton = current
            } else {
                subtitleBackgroundButton = HighlightTrackingButtonNode()
                self.subtitleBackgroundButton = subtitleBackgroundButton
                self.subtitleNode.addSubnode(subtitleBackgroundButton)
                
                subtitleBackgroundButton.addTarget(self, action: #selector(self.subtitleBackgroundPressed), forControlEvents: .touchUpInside)
                subtitleBackgroundButton.highligthedChanged = { [weak self] highlighted in
                    guard let self else {
                        return
                    }
                    if highlighted {
                        self.subtitleNode.layer.removeAnimation(forKey: "opacity")
                        self.subtitleNode.alpha = 0.4
                    } else {
                        self.subtitleNode.alpha = 1.0
                        self.subtitleNode.layer.animateAlpha(from: 0.4, to: 1.0, duration: 0.2)
                    }
                }
            }
            
            let subtitleArrowNode: ASImageNode
            if let current = self.subtitleArrowNode {
                subtitleArrowNode = current
            } else {
                subtitleArrowNode = ASImageNode()
                self.subtitleArrowNode = subtitleArrowNode
                self.subtitleNode.insertSubnode(subtitleArrowNode, at: 1)
            }
            if subtitleArrowNode.image == nil || themeUpdated {
                subtitleArrowNode.image = generateTintedImage(image: UIImage(bundleImageName: "Item List/DisclosureArrow"), color: presentationData.theme.list.itemSecondaryTextColor)
            }
            self.subtitleNode.updateTintColor(color: presentationData.theme.list.itemSecondaryTextColor, transition: navigationTransition)
            
            transition.updateBackgroundColor(node: subtitleBackgroundNode, color: contentButtonBackgroundColor)
            let subtitleSize = subtitleNodeLayout[TitleNodeStateRegular]!.size
            var subtitleBackgroundFrame = CGRect(origin: CGPoint(), size: subtitleSize).offsetBy(dx: -subtitleSize.width * 0.5, dy: -subtitleSize.height * 0.5).insetBy(dx: -8.0, dy: -4.0)
            subtitleBackgroundFrame.size.width += 12.0
            subtitleButtonHorizontalOffset = subtitleBackgroundFrame.midX
            transition.updateFrame(node: subtitleBackgroundNode, frame: subtitleBackgroundFrame)
            transition.updateCornerRadius(node: subtitleBackgroundNode, cornerRadius: subtitleBackgroundFrame.height * 0.5)
            
            transition.updateFrame(node: subtitleBackgroundButton, frame: subtitleBackgroundFrame)
            
            // The button covers the status text and opens the forum: one element that reads the text, in place of
            // the text's own elements (updateLayout above makes them elements again on every pass).
            subtitleBackgroundButton.isAccessibilityElement = true
            subtitleBackgroundButton.accessibilityLabel = subtitleStringText
            subtitleBackgroundButton.accessibilityTraits = .button
            for key in [TitleNodeStateRegular, TitleNodeStateExpanded] {
                self.subtitleNode.stateNode(forKey: key)?.isAccessibilityElement = false
            }
            
            if let arrowImage = subtitleArrowNode.image {
                let scaleFactor: CGFloat = 0.8
                let arrowSize = CGSize(width: floorToScreenPixels(arrowImage.size.width * scaleFactor), height: floorToScreenPixels(arrowImage.size.height * scaleFactor))
                subtitleArrowNode.frame = CGRect(origin: CGPoint(x: subtitleBackgroundFrame.maxX - arrowSize.width - 1.0, y: subtitleBackgroundFrame.minY + floor((subtitleBackgroundFrame.height - arrowSize.height) / 2.0)), size: arrowSize)
            }
        } else {
            if let subtitleBackgroundNode = self.subtitleBackgroundNode {
                self.subtitleBackgroundNode = nil
                subtitleBackgroundNode.removeFromSupernode()
            }
            if let subtitleArrowNode = self.subtitleArrowNode {
                self.subtitleArrowNode = nil
                subtitleArrowNode.removeFromSupernode()
            }
            if let subtitleBackgroundButton = self.subtitleBackgroundButton {
                self.subtitleBackgroundButton = nil
                subtitleBackgroundButton.removeFromSupernode()
            }
        }
        
        if let previousPanelStatusData = previousPanelStatusData, let currentPanelStatusData = panelStatusData.0, let previousPanelStatusDataKey = previousPanelStatusData.key, let currentPanelStatusDataKey = currentPanelStatusData.key, previousPanelStatusDataKey != currentPanelStatusDataKey {
            if let snapshotView = self.panelSubtitleNode.view.snapshotContentTree() {
                let previousIndex = screenData?.availablePanes.firstIndex(of: previousPanelStatusDataKey)
                let currentIndex = screenData?.availablePanes.firstIndex(of: currentPanelStatusDataKey)
                
                let direction: CGFloat
                if let previousIndex, let currentIndex {
                    direction = previousIndex > currentIndex ? 1.0 : -1.0
                } else {
                    direction = previousPanelStatusDataKey.rawValue > currentPanelStatusDataKey.rawValue ? 1.0 : -1.0
                }
                
                self.panelSubtitleNode.view.superview?.addSubview(snapshotView)
                snapshotView.frame = self.panelSubtitleNode.frame
                snapshotView.layer.animatePosition(from: CGPoint(), to: CGPoint(x: 100.0 * direction, y: 0.0), duration: 0.4, timingFunction: kCAMediaTimingFunctionSpring, removeOnCompletion: false, additive: true, completion: { [weak snapshotView] _ in
                    snapshotView?.removeFromSuperview()
                })
                snapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
                
                self.panelSubtitleNode.layer.animatePosition(from: CGPoint(x: 100.0 * direction * -1.0, y: 0.0), to: CGPoint(), duration: 0.4, timingFunction: kCAMediaTimingFunctionSpring, additive: true)
                self.panelSubtitleNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
            }
        }
        
        let panelSubtitleStates: [AnyHashable: MultiScaleTextState] = [
            TitleNodeStateRegular: MultiScaleTextState(attributes: panelSubtitleString?.attributes ?? subtitleAttributes, constrainedSize: subtitleConstrainedSize),
            TitleNodeStateExpanded: MultiScaleTextState(attributes: panelSubtitleString?.attributes ?? subtitleAttributes, constrainedSize: expandedSubtitleConstrainedSize)
        ]
        let panelSubtitleNodeLayout: [AnyHashable: MultiScaleTextLayout]
        if panelSubtitleString == nil, let subtitleAttributedText {
            panelSubtitleNodeLayout = self.panelSubtitleNode.updateLayout(attributedText: subtitleAttributedText, accessibilityText: subtitleStringText, states: panelSubtitleStates, mainState: subtitleMainState)
        } else {
            panelSubtitleNodeLayout = self.panelSubtitleNode.updateLayout(text: panelSubtitleString?.text ?? subtitleStringText, states: panelSubtitleStates, mainState: subtitleMainState)
        }
        
        let usernameNodeLayout = self.usernameNode.updateLayout(text: usernameString.text, states: [
            TitleNodeStateRegular: MultiScaleTextState(attributes: usernameString.attributes, constrainedSize: CGSize(width: titleConstrainedSize.width, height: titleConstrainedSize.height)),
            TitleNodeStateExpanded: MultiScaleTextState(attributes: usernameString.attributes, constrainedSize: CGSize(width: width - titleNodeLayout[TitleNodeStateExpanded]!.size.width - 8.0, height: titleConstrainedSize.height))
        ], mainState: TitleNodeStateRegular)
        
        let avatarCenter: CGPoint
        if let transitionSourceAvatarFrame = transitionSourceAvatarFrame {
            avatarCenter = CGPoint(x: (1.0 - transitionFraction) * avatarFrame.midX + transitionFraction * transitionSourceAvatarFrame.midX, y: (1.0 - transitionFraction) * avatarFrame.midY + transitionFraction * transitionSourceAvatarFrame.midY)
        } else {
            avatarCenter = avatarFrame.center
        }
        
        let measuredTitleHeight = titleNodeLayout[TitleNodeStateRegular]!.size.height
        let subtitleSize = subtitleNodeLayout[subtitleMainState]!.size
        let measuredUsernameSize = usernameNodeLayout[TitleNodeStateRegular]!.size
        // Patchgram: the rating badge occupies the subtitle row on its own. With no username and the
        // phone hidden the row's text is empty, and the layout then treats the row as absent and
        // moves the name down into it — on top of the badge, which is still there. So "empty" has to
        // mean nothing in the row at all, badge included.
        let subtitleRowIsEmpty = subtitleSize.height.isZero && self.subtitleRating == nil

        let singleTitleLockOffset: CGFloat = ((peer?.id == self.context.account.peerId && !self.isMyProfile) || subtitleRowIsEmpty) ? 8.0 : 0.0

        // Where the title comes to rest once it has collapsed into the navigation bar, measured down
        // from the status bar: the whole collapse animation is derived from it. 12.0 stops it at 7,
        // centred in that bar's 44pt row; the glass profile stops it at 16 because its row is 60.
        // With the row back at 44 the title has to stop where 12.0 stops it, or it sits ~9pt low.
        let titleLockOffset: CGFloat = (PatchgramDesign.isLegacyDesignEnabled ? 7.0 : 16.0) + singleTitleLockOffset
        let titleMaxLockOffset: CGFloat = 7.0

        // Width changes cannot affect this single-line title's height. Resolve its existing
        // vertical collapse first so only the navigation state reserves room for top buttons.
        var expandedMinTitleY = expandedAvatarHeight - bottomInset - 58.0 - UIScreenPixel + (subtitleRowIsEmpty ? 10.0 : 0.0)
        if self.isAvatarExpanded && !self.isSettings && !self.isMyProfile {
            expandedMinTitleY -= 83.0
            if hasConceptMediaRow && !buttonKeys.isEmpty {
                let minTitleHeight = measuredTitleHeight * expandedTitleScale
                let statusBottom = max(expandedMinTitleY + minTitleHeight + 2.0 + subtitleSize.height, expandedMinTitleY + minTitleHeight * 0.5 + measuredUsernameSize.height * 0.5)
                let buttonsTop = expandedAvatarHeight - bottomInset - 16.0 - PeerInfoHeaderButtonNode.conceptDiameter
                expandedMinTitleY -= max(0.0, statusBottom + PeerInfoHeaderLayout.rowSpacing + conceptMediaRowHeight + 16.0 - buttonsTop)
            }
        }
        let titleOriginY: CGFloat
        if self.isAvatarExpanded {
            titleOriginY = expandedMinTitleY + measuredTitleHeight * expandedTitleScale * 0.5 - measuredTitleHeight * 0.5
        } else {
            titleOriginY = avatarFrame.maxY + 9.0 + (subtitleRowIsEmpty ? 11.0 : 0.0)
        }
        var titleCollapseOffset = titleOriginY + measuredTitleHeight * 0.5 - statusBarHeight - titleLockOffset
        if case .regular = metrics.widthClass, !isSettings, !isMyProfile {
            titleCollapseOffset -= 7.0
        }
        let titleOffset = -min(titleCollapseOffset, contentOffset)
        let titleCollapseFraction = max(0.0, min(1.0, contentOffset / titleCollapseOffset))
        let conceptTitleScale = self.isAvatarExpanded ? expandedTitleScale : (1.0 - titleCollapseFraction) + titleCollapseFraction * titleMinScale
        if conceptCenteredExpandedTitle {
            titleConstrainedSize.width = PeerInfoHeaderLayout.titleWidth(expandedWidth: expandedTitleTextWidth, navigationWidth: titleConstrainedSize.width, collapseFraction: titleCollapseFraction, renderScale: conceptTitleScale)
            titleNodeLayout = self.titleNode.updateLayout(attributedText: NSAttributedString(string: titleStringText), accessibilityText: titleAccessibilityText, states: [
                TitleNodeStateRegular: MultiScaleTextState(attributes: titleAttributes, constrainedSize: titleConstrainedSize),
                TitleNodeStateExpanded: MultiScaleTextState(attributes: smallTitleAttributes, constrainedSize: titleConstrainedSize)
            ], mainState: TitleNodeStateRegular)
            self.titleNode.setTextVisible(false)
        } else if let budgetedTitleWidth {
            // A narrow row with budgeted strips: the Search/Edit reservation grows in as the name
            // collapses into the navigation bar.
            titleConstrainedSize.width = PeerInfoHeaderLayout.narrowTitleWidth(budgetedWidth: budgetedTitleWidth, unbudgetedWidth: titleConstrainedSize.width, navigationReservation: 0.0, collapseFraction: titleCollapseFraction)
            titleNodeLayout = self.titleNode.updateLayout(attributedText: NSAttributedString(string: titleStringText), accessibilityText: titleAccessibilityText, states: [
                TitleNodeStateRegular: MultiScaleTextState(attributes: titleAttributes, constrainedSize: titleConstrainedSize),
                TitleNodeStateExpanded: MultiScaleTextState(attributes: smallTitleAttributes, constrainedSize: titleConstrainedSize)
            ], mainState: TitleNodeStateRegular)
            self.titleNode.setTextVisible(false)
        }
        let titleSize = titleNodeLayout[TitleNodeStateRegular]!.size
        let titleExpandedSize = titleNodeLayout[TitleNodeStateExpanded]!.size
        var subtitleBadgeSize: CGSize?
        let _ = panelSubtitleNodeLayout[TitleNodeStateRegular]!.size
        let usernameSize = usernameNodeLayout[TitleNodeStateRegular]!.size

        let regularMarqueeText = NSAttributedString(string: titleStringText, attributes: [
            .font: titleAttributes.font,
            .foregroundColor: titleAttributes.color
        ])
        let expandedMarqueeText = NSAttributedString(string: titleStringText, attributes: [
            .font: smallTitleAttributes.font,
            .foregroundColor: smallTitleAttributes.color
        ])
        let regularMarqueeSize = self.titleMarqueeRegular.update(
            transition: .immediate,
            component: AnyComponent(MarqueeComponent(attributedText: regularMarqueeText, maxWidth: titleSize.width)),
            environment: {},
            containerSize: titleSize
        )
        let expandedMarqueeSize = self.titleMarqueeExpanded.update(
            transition: .immediate,
            component: AnyComponent(MarqueeComponent(attributedText: expandedMarqueeText, maxWidth: titleExpandedSize.width)),
            environment: {},
            containerSize: titleExpandedSize
        )
        if let regularMarqueeView = self.titleMarqueeRegular.view, let regularTitleNode = self.titleNode.stateNode(forKey: TitleNodeStateRegular)?.view {
            if regularMarqueeView.superview == nil {
                regularTitleNode.insertSubview(regularMarqueeView, at: 0)
            }
            regularMarqueeView.frame = CGRect(
                x: 0.0,
                y: floor((titleSize.height - regularMarqueeSize.height) / 2.0),
                width: titleSize.width,
                height: regularMarqueeSize.height
            )
            regularMarqueeView.isHidden = titleStringText.isEmpty
        }
        if let expandedMarqueeView = self.titleMarqueeExpanded.view, let expandedTitleNode = self.titleNode.stateNode(forKey: TitleNodeStateExpanded)?.view {
            if expandedMarqueeView.superview == nil {
                expandedTitleNode.insertSubview(expandedMarqueeView, at: 0)
            }
            expandedMarqueeView.frame = CGRect(
                x: 0.0,
                y: floor((titleExpandedSize.height - expandedMarqueeSize.height) / 2.0),
                width: titleExpandedSize.width,
                height: expandedMarqueeSize.height
            )
            expandedMarqueeView.isHidden = titleStringText.isEmpty
        }
        
        if let statusData, statusData.isHiddenStatus, !self.isPremiumDisabled {
            let subtitleBadgeView: PeerInfoSubtitleBadgeView
            if let current = self.subtitleBadgeView {
                subtitleBadgeView = current
            } else {
                subtitleBadgeView = PeerInfoSubtitleBadgeView(action: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.displayStatusPremiumIntro?()
                })
                self.subtitleBadgeView = subtitleBadgeView
                self.subtitleNodeContainer.view.addSubview(subtitleBadgeView)
            }
            
            subtitleBadgeSize = subtitleBadgeView.update(title: presentationData.strings.PeerInfo_HiddenStatusBadge, fillColor: contentButtonBackgroundColor, foregroundColor: contentButtonForegroundColor)
        } else if let subtitleBadgeView = self.subtitleBadgeView {
            subtitleBadgeView.removeFromSuperview()
        }
        
        var titleHorizontalOffset: CGFloat = 0.0
        var titleExpandedHorizontalOffset: CGFloat = 0.0
        var nextIconX: CGFloat = titleSize.width
        var nextExpandedIconX: CGFloat = titleExpandedSize.width
        var titleLeadingExtension: CGFloat = 0.0
        var expandedTitleLeadingExtension: CGFloat = 0.0

        let isTrailingVerifiedIcon: Bool
        switch verifiedIcon {
        case .verified, .patchgramVerified, .patchgramCustomEmoji:
            isTrailingVerifiedIcon = true
        default:
            isTrailingVerifiedIcon = false
        }

        var conceptTitleLeadingBadgeWidth: CGFloat = 0.0
        var conceptExpandedTitleLeadingBadgeWidth: CGFloat = 0.0
        var conceptTitleTrailingBadgeWidth: CGFloat = 0.0
        var conceptExpandedTitleTrailingBadgeWidth: CGFloat = 0.0
        if conceptCenteredExpandedTitle {
            if let statusIconSize = self.statusIconSize, let expandedStatusIconSize = self.titleExpandedStatusIconSize, statusIconSize.width > 0.0 {
                conceptTitleTrailingBadgeWidth += 4.0 + statusIconSize.width
                conceptExpandedTitleTrailingBadgeWidth += 4.0 + expandedStatusIconSize.width
            }
            if let credibilityIconSize = self.credibilityIconSize, let expandedCredibilityIconSize = self.titleExpandedCredibilityIconSize, credibilityIconSize.width > 0.0 {
                conceptTitleTrailingBadgeWidth += 4.0 + credibilityIconSize.width
                conceptExpandedTitleTrailingBadgeWidth += 4.0 + expandedCredibilityIconSize.width
            }
            if let verifiedIconSize = self.verifiedIconSize, let expandedVerifiedIconSize = self.titleExpandedVerifiedIconSize, verifiedIconSize.width > 0.0 {
                if isTrailingVerifiedIcon {
                    conceptTitleTrailingBadgeWidth += 4.0 + verifiedIconSize.width
                    conceptExpandedTitleTrailingBadgeWidth += 4.0 + expandedVerifiedIconSize.width
                } else {
                    conceptTitleLeadingBadgeWidth = max(conceptTitleLeadingBadgeWidth, 4.0 + verifiedIconSize.width)
                    conceptExpandedTitleLeadingBadgeWidth = max(conceptExpandedTitleLeadingBadgeWidth, 4.0 + expandedVerifiedIconSize.width)
                }
            }
            if let patchgramIconSize = self.patchgramIconSize, let expandedPatchgramIconSize = self.titleExpandedPatchgramIconSize, patchgramIconSize.width > 0.0 {
                conceptTitleTrailingBadgeWidth += 4.0 + patchgramIconSize.width
                conceptExpandedTitleTrailingBadgeWidth += 4.0 + expandedPatchgramIconSize.width
            }
            if let leadingPatchgramIconSize = self.leadingPatchgramIconSize, let expandedLeadingPatchgramIconSize = self.titleExpandedLeadingPatchgramIconSize, leadingPatchgramIconSize.width > 0.0 {
                conceptTitleLeadingBadgeWidth = max(conceptTitleLeadingBadgeWidth, 4.0 + leadingPatchgramIconSize.width)
                conceptExpandedTitleLeadingBadgeWidth = max(conceptExpandedTitleLeadingBadgeWidth, 4.0 + expandedLeadingPatchgramIconSize.width)
            }
        }

        let titleLeadingBadgeCompensation: CGFloat = 0.0
        let expandedTitleLeadingBadgeCompensation: CGFloat = 0.0
        let titleTrailingBadgeCompensation: CGFloat = 0.0
        let expandedTitleTrailingBadgeCompensation: CGFloat = 0.0
        
        if let statusIconSize = self.statusIconSize, let titleExpandedStatusIconSize = self.titleExpandedStatusIconSize, statusIconSize.width > 0.0 {
            let offset = (statusIconSize.width + 4.0) / 2.0
           
            let leftOffset: CGFloat = nextIconX + 4.0
            let leftExpandedOffset: CGFloat = nextExpandedIconX + 4.0
            titleHorizontalOffset -= offset
            
            var collapsedTransitionOffset: CGFloat = 0.0
            if let navigationTransition = self.navigationTransition {
                collapsedTransitionOffset = -10.0 * navigationTransition.fraction
            }
            
            transition.updateFrame(view: self.titleStatusIconView, frame: CGRect(origin: CGPoint(x: leftOffset + collapsedTransitionOffset + titleTrailingBadgeCompensation, y: floor((titleSize.height - statusIconSize.height) / 2.0)), size: statusIconSize))
            transition.updateFrame(view: self.titleExpandedStatusIconView, frame: CGRect(origin: CGPoint(x: leftExpandedOffset + expandedTitleTrailingBadgeCompensation, y: floor((titleExpandedSize.height - titleExpandedStatusIconSize.height) / 2.0) + 1.0), size: titleExpandedStatusIconSize))
            
            nextIconX += 4.0 + statusIconSize.width
            nextExpandedIconX += 4.0 + titleExpandedStatusIconSize.width
        }
        
        if let credibilityIconSize = self.credibilityIconSize, let titleExpandedCredibilityIconSize = self.titleExpandedCredibilityIconSize, credibilityIconSize.width > 0.0 {
            let offset = (credibilityIconSize.width + 4.0) / 2.0
           
            let leftOffset: CGFloat = nextIconX + 4.0
            let leftExpandedOffset: CGFloat = nextExpandedIconX + 4.0
            titleHorizontalOffset -= offset
            
            var collapsedTransitionOffset: CGFloat = 0.0
            if let navigationTransition = self.navigationTransition {
                collapsedTransitionOffset = -10.0 * navigationTransition.fraction
            }
            
            transition.updateFrame(view: self.titleCredibilityIconView, frame: CGRect(origin: CGPoint(x: leftOffset + collapsedTransitionOffset + titleTrailingBadgeCompensation, y: floor((titleSize.height - credibilityIconSize.height) / 2.0)), size: credibilityIconSize))
            transition.updateFrame(view: self.titleExpandedCredibilityIconView, frame: CGRect(origin: CGPoint(x: leftExpandedOffset + expandedTitleTrailingBadgeCompensation, y: floor((titleExpandedSize.height - titleExpandedCredibilityIconSize.height) / 2.0) + 1.0), size: titleExpandedCredibilityIconSize))
            
            nextIconX += 4.0 + credibilityIconSize.width
            nextExpandedIconX += 4.0 + titleExpandedCredibilityIconSize.width
        }
                
        // Leading icons share one cursor, the way the trailing ones share `nextIconX`. Without it the
        // verified icon and the Patchgram strip were both anchored to the title's left edge and drew
        // on top of each other whenever a peer had both.
        var nextLeadingIconX: CGFloat = 0.0
        var nextLeadingExpandedIconX: CGFloat = 0.0

        if let verifiedIconSize = self.verifiedIconSize, let titleExpandedVerifiedIconSize = self.titleExpandedVerifiedIconSize, verifiedIconSize.width > 0.0 {
            let leftOffset: CGFloat
            let leftExpandedOffset: CGFloat
            if isTrailingVerifiedIcon {
                titleHorizontalOffset -= (verifiedIconSize.width + 4.0) / 2.0
                
                leftOffset = nextIconX + 4.0
                leftExpandedOffset = nextExpandedIconX + 4.0
            } else {
                titleHorizontalOffset += (verifiedIconSize.width + 4.0) / 2.0
                titleExpandedHorizontalOffset += titleExpandedVerifiedIconSize.width - 2.0
                titleLeadingExtension = max(titleLeadingExtension, verifiedIconSize.width + 4.0)
                expandedTitleLeadingExtension = max(expandedTitleLeadingExtension, titleExpandedVerifiedIconSize.width + 4.0)
                
                leftOffset = nextLeadingIconX - verifiedIconSize.width - 4.0
                leftExpandedOffset = nextLeadingExpandedIconX - titleExpandedVerifiedIconSize.width - 4.0
            }
           
            var collapsedTransitionOffset: CGFloat = 0.0
            if let navigationTransition = self.navigationTransition {
                collapsedTransitionOffset = -10.0 * navigationTransition.fraction
            }
            
            let regularVerifiedBadgeCompensation = isTrailingVerifiedIcon ? titleTrailingBadgeCompensation : titleLeadingBadgeCompensation
            let expandedVerifiedBadgeCompensation = isTrailingVerifiedIcon ? expandedTitleTrailingBadgeCompensation : expandedTitleLeadingBadgeCompensation
            transition.updateFrame(view: self.titleVerifiedIconView, frame: CGRect(origin: CGPoint(x: leftOffset + collapsedTransitionOffset + regularVerifiedBadgeCompensation, y: floor((titleSize.height - verifiedIconSize.height) / 2.0)), size: verifiedIconSize))
            transition.updateFrame(view: self.titleExpandedVerifiedIconView, frame: CGRect(origin: CGPoint(x: leftExpandedOffset + expandedVerifiedBadgeCompensation, y: floor((titleExpandedSize.height - titleExpandedVerifiedIconSize.height) / 2.0) + 1.0), size: titleExpandedVerifiedIconSize))
            
            if isTrailingVerifiedIcon {
                nextIconX += 4.0 + verifiedIconSize.width
                nextExpandedIconX += 4.0 + titleExpandedVerifiedIconSize.width
            } else {
                nextLeadingIconX -= 4.0 + verifiedIconSize.width
                nextLeadingExpandedIconX -= 4.0 + titleExpandedVerifiedIconSize.width
            }
        }

        // Badge strips share the same group bounds as the name and the other badges.
        var patchgramLeadingOverhang: CGFloat = 0.0
        if let leadingPatchgramIconSize = self.leadingPatchgramIconSize, let titleExpandedLeadingPatchgramIconSize = self.titleExpandedLeadingPatchgramIconSize, leadingPatchgramIconSize.width > 0.0 {
            patchgramLeadingOverhang = leadingPatchgramIconSize.width + 4.0
            if conceptCenteredExpandedTitle {
                titleLeadingExtension = -nextLeadingIconX + patchgramLeadingOverhang
                expandedTitleLeadingExtension = -nextLeadingExpandedIconX + titleExpandedLeadingPatchgramIconSize.width + 4.0
            }

            if !conceptCenteredExpandedTitle {
                titleHorizontalOffset += (leadingPatchgramIconSize.width + 4.0) / 2.0
                titleExpandedHorizontalOffset += titleExpandedLeadingPatchgramIconSize.width + 2.0
            }

            var collapsedTransitionOffset: CGFloat = 0.0
            if let navigationTransition = self.navigationTransition {
                collapsedTransitionOffset = -10.0 * navigationTransition.fraction
            }
            transition.updateFrame(view: self.titleLeadingPatchgramIconView, frame: CGRect(origin: CGPoint(x: nextLeadingIconX - leadingPatchgramIconSize.width - 4.0 + collapsedTransitionOffset + titleLeadingBadgeCompensation, y: floor((titleSize.height - leadingPatchgramIconSize.height) / 2.0)), size: leadingPatchgramIconSize))
            transition.updateFrame(view: self.titleExpandedLeadingPatchgramIconView, frame: CGRect(origin: CGPoint(x: nextLeadingExpandedIconX - titleExpandedLeadingPatchgramIconSize.width - 4.0 + expandedTitleLeadingBadgeCompensation, y: floor((titleExpandedSize.height - titleExpandedLeadingPatchgramIconSize.height) / 2.0) + 1.0), size: titleExpandedLeadingPatchgramIconSize))
        }

        if let patchgramIconSize = self.patchgramIconSize, let titleExpandedPatchgramIconSize = self.titleExpandedPatchgramIconSize, patchgramIconSize.width > 0.0 {
            var collapsedTransitionOffset: CGFloat = 0.0
            if let navigationTransition = self.navigationTransition {
                collapsedTransitionOffset = -10.0 * navigationTransition.fraction
            }
            transition.updateFrame(view: self.titlePatchgramIconView, frame: CGRect(origin: CGPoint(x: nextIconX + 4.0 + collapsedTransitionOffset + titleTrailingBadgeCompensation, y: floor((titleSize.height - patchgramIconSize.height) / 2.0)), size: patchgramIconSize))
            transition.updateFrame(view: self.titleExpandedPatchgramIconView, frame: CGRect(origin: CGPoint(x: nextExpandedIconX + 4.0 + expandedTitleTrailingBadgeCompensation, y: floor((titleExpandedSize.height - titleExpandedPatchgramIconSize.height) / 2.0) + 1.0), size: titleExpandedPatchgramIconSize))
            nextIconX += 4.0 + patchgramIconSize.width
            nextExpandedIconX += 4.0 + titleExpandedPatchgramIconSize.width
        }

        let conceptTrailingIconX = nextIconX
        let conceptTrailingExpandedIconX = nextExpandedIconX

        let conceptTitleTrailingExtension = max(0.0, conceptTrailingIconX - titleSize.width)

        // Clip the row band only — never the whole header — fading at the screen edges. The
        // bounds-origin trick keeps everything inside in `regularContentNode`'s own coordinates,
        // so the title math below neither knows nor cares that this node exists.
        //
        // The band is deliberately full height. Only its horizontal extent does any work — it is
        // what clips the row at the screen edges — while a band sized to the title row clipped the
        // name away outright once the header collapsed: it was measured from
        // `titleNodeRawContainer`, which holds the title's *unshifted* position, and the collapse
        // then moves the title up by `titleOffset` into the navigation bar, out of the band. That
        // was only visible with badge strips, because this clipping node exists only for them.
        let titleRowBand = CGRect(x: 0.0, y: 0.0, width: width, height: max(1000.0, self.bounds.height))
        self.titleRowClippingNode.frame = titleRowBand
        self.titleRowClippingNode.bounds = CGRect(origin: titleRowBand.origin, size: titleRowBand.size)

        var titleFrame: CGRect
        var subtitleFrame: CGRect
        let usernameFrame: CGRect
        let usernameSpacing: CGFloat = 4.0

        var bottomShadowHeight: CGFloat = 88.0
        if !self.isSettings && !self.isMyProfile {
            bottomShadowHeight += 100.0
        }
        let bottomShadowFrame = CGRect(origin: CGPoint(x: 0.0, y: expandedAvatarHeight - bottomShadowHeight), size: CGSize(width: width, height: bottomShadowHeight))
        transition.updateFrame(node: self.avatarListNode.listContainerNode.bottomShadowNode, frame: bottomShadowFrame, beginWithCurrentState: true)
        self.avatarListNode.listContainerNode.bottomShadowNode.update(size: bottomShadowFrame.size, transition: transition)

        // Patchgram Liquid Glass concept: dissolve the bottom of the expanded avatar into the flat
        // cover colour the screen paints behind the list, so the header and the content below read
        // as one surface instead of meeting at a hard horizontal cut.
        //
        // This is the app's own edge treatment (the same one the navigation edge and the screen's
        // bottom use), not a plain colour ramp: it progressively blurs the photo towards the edge
        // *and* washes it into the content colour along Telegram's tuned gradient curve. The blur is
        // what actually kills the seam — a colour ramp alone still leaves the photo's detail running
        // right up to the boundary, so the eye finds the edge even when the colours match. It sits
        // above the legibility shadow so the last row is the backdrop colour itself rather than a
        // darkened version of it.
        if let conceptCoverBackdropColor, self.isAvatarExpanded {
            // Kept short and soft on purpose: the strip has to start below the title so the blur
            // reads as something happening under the name rather than over the photo, and the radius
            // only needs to be enough to stop the photo's detail from running into the boundary.
            let fadeHeight: CGFloat = 150.0
            let fadeFrame = CGRect(origin: CGPoint(x: 0.0, y: expandedAvatarHeight - fadeHeight), size: CGSize(width: width, height: fadeHeight))
            let fadeView: EdgeEffectView
            if let current = self.conceptAvatarBottomFadeView {
                fadeView = current
                transition.updateFrame(view: fadeView, frame: fadeFrame)
            } else {
                fadeView = EdgeEffectView()
                // The edge default (1.0) is tuned for softening text sliding under a bar and is far
                // too weak to dissolve a photograph, but a heavy radius washes the avatar out well
                // above the seam. This is the middle ground.
                fadeView.maxBlurRadius = 10.0
                fadeView.isUserInteractionEnabled = false
                self.conceptAvatarBottomFadeView = fadeView
                self.avatarListNode.listContainerNode.view.insertSubview(fadeView, aboveSubview: self.avatarListNode.listContainerNode.bottomShadowNode.view)
                fadeView.frame = fadeFrame
            }
            // alpha 1.0, not the default 0.75: the very last row has to land on the backdrop colour
            // exactly, or the seam only moves instead of disappearing.
            fadeView.update(content: conceptCoverBackdropColor, blur: true, alpha: 1.0, rect: fadeFrame, edge: .bottom, edgeSize: fadeHeight, transition: ComponentTransition(transition))
            transition.updateAlpha(layer: fadeView.layer, alpha: 1.0 - transitionFraction)
        } else if let fadeView = self.conceptAvatarBottomFadeView {
            self.conceptAvatarBottomFadeView = nil
            transition.updateAlpha(layer: fadeView.layer, alpha: 0.0, completion: { [weak fadeView] _ in
                fadeView?.removeFromSuperview()
            })
        }

        if self.isAvatarExpanded {
            let minTitleSize = CGSize(width: titleSize.width * expandedTitleScale, height: titleSize.height * expandedTitleScale)
            let minTitleX: CGFloat
            if conceptCenteredExpandedTitle {
                let leadingExtension = expandedTitleLeadingExtension * expandedTitleScale
                let trailingExtension = max(0.0, conceptTrailingExpandedIconX - titleExpandedSize.width) * expandedTitleScale
                minTitleX = PeerInfoHeaderLayout.textOrigin(textWidth: minTitleSize.width, leadingWidth: leadingExtension, trailingWidth: trailingExtension, band: CGRect(x: stripLeft, y: 0.0, width: width - stripLeft - stripRight, height: 0.0))
            } else {
                minTitleX = 16.0 + stripLeft
            }
            let minTitleFrame = CGRect(origin: CGPoint(x: minTitleX, y: expandedMinTitleY), size: minTitleSize)
            titleFrame = CGRect(origin: CGPoint(x: minTitleFrame.midX - titleSize.width / 2.0, y: titleOriginY), size: titleSize)

            if conceptCenteredExpandedTitle {
                subtitleFrame = CGRect(origin: CGPoint(x: PeerInfoHeaderLayout.textOrigin(textWidth: subtitleSize.width, leadingWidth: subtitleSize.width.isZero ? 0.0 : subtitleRatingInset, trailingWidth: 0.0, band: CGRect(x: stripLeft, y: 0.0, width: width - stripLeft - stripRight, height: 0.0)) - subtitleButtonHorizontalOffset * (1.0 - titleCollapseFraction), y: minTitleFrame.maxY + 2.0), size: subtitleSize)
            } else {
                subtitleFrame = CGRect(origin: CGPoint(x: 16.0 + stripLeft - subtitleButtonHorizontalOffset * (1.0 - titleCollapseFraction), y: minTitleFrame.maxY + 2.0), size: subtitleSize)
            }
            if self.isSettings {
                subtitleFrame.origin.x += subtitleRatingInset
            } else if !conceptCenteredExpandedTitle && self.subtitleRating != nil && !subtitleSize.width.isZero {
                // The stock layout makes room for the badge before its left-aligned status.
                subtitleFrame.origin.x += 22.0
            }
            usernameFrame = CGRect(origin: CGPoint(x: width - usernameSize.width - 16.0 - stripRight, y: minTitleFrame.midY - usernameSize.height / 2.0), size: usernameSize)
        } else {
            let titleX: CGFloat
            if conceptCenteredExpandedTitle {
                let sideInset = 16.0 * (1.0 - titleCollapseFraction) + 60.0 * titleCollapseFraction
                let band = CGRect(x: stripLeft + sideInset, y: 0.0, width: max(0.0, width - stripLeft - stripRight - sideInset * 2.0), height: 0.0)
                titleX = PeerInfoHeaderLayout.scaledTextOrigin(textWidth: titleSize.width, leadingWidth: titleLeadingExtension, trailingWidth: conceptTitleTrailingExtension, band: band, scale: conceptTitleScale)
            } else {
                titleX = hasStrip ? bandCenteredOrigin(width: titleSize.width, margin: textSideInset) : floorToScreenPixels((width - titleSize.width) / 2.0)
            }
            titleFrame = CGRect(origin: CGPoint(x: titleX, y: titleOriginY), size: titleSize)

            let subtitleLeadingInset = subtitleSize.width.isZero ? 0.0 : subtitleRatingInset
            var effectiveSubtitleWidth = subtitleLeadingInset + subtitleSize.width
            if let subtitleBadgeSize {
                effectiveSubtitleWidth += (subtitleBadgeSize.width + 7.0) * (1.0 - titleCollapseFraction)
            }
            
            let totalSubtitleWidth = effectiveSubtitleWidth + usernameSpacing + usernameSize.width
            if usernameSize.width == 0.0 {
                subtitleFrame = CGRect(origin: CGPoint(x: (hasStrip ? bandCenteredOrigin(width: effectiveSubtitleWidth, margin: 16.0) : floorToScreenPixels((width - effectiveSubtitleWidth) / 2.0)) + subtitleLeadingInset - subtitleButtonHorizontalOffset * (1.0 - titleCollapseFraction), y: titleFrame.maxY + 1.0), size: subtitleSize)
                usernameFrame = CGRect(origin: CGPoint(x: hasStrip ? bandCenteredOrigin(width: usernameSize.width, margin: 16.0) : floorToScreenPixels((width - usernameSize.width) / 2.0), y: subtitleFrame.maxY + 1.0), size: usernameSize)
            } else {
                subtitleFrame = CGRect(origin: CGPoint(x: (hasStrip ? bandCenteredOrigin(width: totalSubtitleWidth, margin: 16.0) : floorToScreenPixels((width - totalSubtitleWidth) / 2.0)) + subtitleLeadingInset - subtitleButtonHorizontalOffset * (1.0 - titleCollapseFraction), y: titleFrame.maxY + 1.0), size: subtitleSize)
                usernameFrame = CGRect(origin: CGPoint(x: subtitleFrame.maxX + usernameSpacing, y: titleFrame.maxY + 1.0), size: usernameSize)
            }

        }

        if !conceptCenteredExpandedTitle && !self.isAvatarExpanded {
            let band = CGRect(x: stripLeft + 16.0, y: 0.0, width: max(0.0, width - stripLeft - stripRight - 32.0), height: 0.0)
            let textX = PeerInfoHeaderLayout.boundedTextOrigin(textWidth: titleSize.width, leadingWidth: titleLeadingExtension + patchgramLeadingOverhang, trailingWidth: max(0.0, nextIconX - titleSize.width), band: band)
            titleHorizontalOffset = textX - titleFrame.minX
        }

        // Derive directional scroll limits from the positioned group, including both strips.
        // The text can move when badge widths differ, so text-centered extents are insufficient.
        let visibleTitleLeft = titleFrame.midX - titleSize.width * conceptTitleScale * 0.5
        let titleGroupLeft = conceptCenteredExpandedTitle ? visibleTitleLeft - titleLeadingExtension * conceptTitleScale : titleFrame.minX + titleHorizontalOffset - titleLeadingExtension - patchgramLeadingOverhang
        let titleGroupRight = conceptCenteredExpandedTitle ? visibleTitleLeft + nextIconX * conceptTitleScale : titleFrame.minX + titleHorizontalOffset + nextIconX
        self.updateTitleRowScrollBounds(
            maxOffset: max(0.0, 8.0 - titleGroupLeft),
            minOffset: -max(0.0, titleGroupRight - (width - 8.0))
        )

        let subtitleMinScale: CGFloat = 0.8
        let avatarMinScale: CGFloat = 0.55
        
        let apparentTitleLockOffset = (1.0 - titleCollapseFraction) * 0.0 + titleCollapseFraction * titleMaxLockOffset

        let paneAreaExpansionDistance: CGFloat = 32.0
        let effectiveAreaExpansionFraction: CGFloat
        let realAreaExpansionFraction: CGFloat
        if state.isEditing {
            effectiveAreaExpansionFraction = 0.0
            realAreaExpansionFraction = effectiveAreaExpansionFraction
        } else if isSettings || (isMyProfile && !PatchgramDesign.isLegacyDesignEnabled) {
            var paneAreaExpansionDelta = (self.frame.maxY - navigationHeight) - contentOffset
            paneAreaExpansionDelta = max(0.0, min(paneAreaExpansionDelta, paneAreaExpansionDistance))
            effectiveAreaExpansionFraction = 1.0 - paneAreaExpansionDelta / paneAreaExpansionDistance
            
            do {
                var paneAreaExpansionDelta = (paneContainerY - navigationHeight) - contentOffset
                paneAreaExpansionDelta = max(0.0, min(paneAreaExpansionDelta, paneAreaExpansionDistance))
                realAreaExpansionFraction = 1.0 - paneAreaExpansionDelta / paneAreaExpansionDistance
            }
        } else {
            var paneAreaExpansionDelta = (paneContainerY - navigationHeight) - contentOffset
            paneAreaExpansionDelta = max(0.0, min(paneAreaExpansionDelta, paneAreaExpansionDistance))
            effectiveAreaExpansionFraction = 1.0 - paneAreaExpansionDelta / paneAreaExpansionDistance
            realAreaExpansionFraction = effectiveAreaExpansionFraction
        }
        
        if let separatorNode = self.patchgramLegacySeparatorNode {
            // 12.0 reference lines 1712-1721. The hairline under the header is fully drawn only while the
            // tab strip is still some way below the navigation bar; as the strip closes on it the line fades
            // out, and by the time the strip has pinned there is nothing between the two. Without this the
            // collapse fraction alone holds the line at full strength and it reads as a stray rule dividing
            // the navigation bar from the strip.
            var separatorAlpha = self.patchgramLegacySeparatorBaseAlpha
            // Measure the separator from the pane position even when the effective fraction uses
            // the full container height (Settings and the new-design My Profile header).
            let secondarySeparatorAlpha = 1.0 - realAreaExpansionFraction
            if self.navigationTransition == nil && !self.isSettings && separatorAlpha == 1.0 && secondarySeparatorAlpha < 1.0 {
                separatorAlpha = secondarySeparatorAlpha
            }
            if self.customNavigationContentNode != nil || state.isEditing {
                separatorAlpha = 0.0
            }
            navigationTransition.updateAlpha(node: separatorNode, alpha: separatorAlpha)
        }
        
        self.titleNode.update(stateFractions: [
            TitleNodeStateRegular: self.isAvatarExpanded ? 0.0 : 1.0,
            TitleNodeStateExpanded: self.isAvatarExpanded ? 1.0 : 0.0
        ], transition: transition)
        
        transition.updateAlpha(node: self.titleNode, alpha: isSearching ? 0.0 : 1.0)
        
        var subtitleAlpha: CGFloat
        var subtitleOffset: CGFloat = 0.0
        var panelSubtitleAlpha: CGFloat
        var panelSubtitleOffset: CGFloat = 0.0
        if self.isSettings {
            subtitleAlpha = 1.0 - titleCollapseFraction
            panelSubtitleAlpha = 0.0
        } else {
            if (panelSubtitleString?.text ?? subtitleStringText) != subtitleStringText {
                subtitleAlpha = 1.0 - effectiveAreaExpansionFraction
                panelSubtitleAlpha = effectiveAreaExpansionFraction
                
                subtitleOffset = -effectiveAreaExpansionFraction * 5.0
                panelSubtitleOffset = (1.0 - effectiveAreaExpansionFraction) * 5.0
            } else {
                if self.navigationTransition != nil {
                    subtitleAlpha = 1.0
                    panelSubtitleAlpha = 0.0
                } else {
                    if effectiveAreaExpansionFraction == 1.0 {
                        subtitleAlpha = 0.0
                        panelSubtitleAlpha = 1.0
                    } else {
                        subtitleAlpha = 1.0
                        panelSubtitleAlpha = 0.0
                    }
                }
            }
        }
        
        if isSearching {
            subtitleAlpha = 0.0
            panelSubtitleAlpha = 0.0
        }
        
        self.subtitleNode.update(stateFractions: [
            TitleNodeStateRegular: self.isAvatarExpanded ? 0.0 : 1.0,
            TitleNodeStateExpanded: self.isAvatarExpanded ? 1.0 : 0.0
        ], alpha: subtitleAlpha, transition: transition)

        self.panelSubtitleNode.update(stateFractions: [
            TitleNodeStateRegular: self.isAvatarExpanded ? 0.0 : 1.0,
            TitleNodeStateExpanded: self.isAvatarExpanded ? 1.0 : 0.0
        ], alpha: panelSubtitleAlpha, transition: transition)
        
        self.usernameNode.update(stateFractions: [
            TitleNodeStateRegular: self.isAvatarExpanded ? 0.0 : 1.0,
            TitleNodeStateExpanded: self.isAvatarExpanded ? 1.0 : 0.0
        ], alpha: subtitleAlpha, transition: transition)
        
        let avatarScale: CGFloat
        let avatarOffset: CGFloat
        if self.navigationTransition != nil {
            if let transitionSourceAvatarFrame = transitionSourceAvatarFrame {
                var trueAvatarSize = transitionSourceAvatarFrame.size
                if let storyStats = self.avatarListNode.avatarContainerNode.avatarNode.storyStats, storyStats.unseenCount != 0 {
                    trueAvatarSize.width -= 1.33 * 4.0
                    trueAvatarSize.height -= 1.33 * 4.0
                }

                avatarScale = ((1.0 - transitionFraction) * avatarFrame.width + transitionFraction * trueAvatarSize.width) / avatarFrame.width
            } else {
                avatarScale = 1.0
            }
            avatarOffset = 0.0
        } else {
            //
            avatarScale = 1.0 * (1.0 - titleCollapseFraction) + avatarMinScale * titleCollapseFraction
            avatarOffset = apparentTitleLockOffset + 0.0 * (1.0 - titleCollapseFraction) + 10.0 * titleCollapseFraction
        }

        if let previousAvatarView = self.navigationTransition?.previousAvatarView, let transitionSourceAvatarFrame {
            let previousScale = ((1.0 - transitionFraction) * avatarFrame.width + transitionFraction * transitionSourceAvatarFrame.width) / transitionSourceAvatarFrame.width

            transition.updateAlpha(layer: previousAvatarView.layer, alpha: transitionFraction)
            transition.updateTransformScale(layer: previousAvatarView.layer, scale: previousScale)
            transition.updatePosition(layer: previousAvatarView.layer, position: self.view.convert(CGPoint(x: avatarCenter.x - (27.0 * (1.0 - transitionFraction) + 10 * transitionFraction), y: avatarCenter.y - (2.66 * (1.0 - transitionFraction) + 1.0 * transitionFraction)), to: previousAvatarView.superview))
        }
        
        if subtitleIsButton {
            subtitleFrame.origin.y += 11.0 * (1.0 - titleCollapseFraction)
            if let subtitleBackgroundButton = self.subtitleBackgroundButton {
                transition.updateAlpha(node: subtitleBackgroundButton, alpha: (1.0 - titleCollapseFraction))
            }
            if let subtitleBackgroundNode = self.subtitleBackgroundNode {
                transition.updateAlpha(node: subtitleBackgroundNode, alpha: (1.0 - titleCollapseFraction))
            }
            if let subtitleArrowNode = self.subtitleArrowNode {
                transition.updateAlpha(node: subtitleArrowNode, alpha: (1.0 - titleCollapseFraction))
            }
        }
                
        let avatarCornerRadius: CGFloat = isForum ? floor(avatarSize * 0.25) : avatarSize / 2.0
 
        if self.isAvatarExpanded {
            self.avatarListNode.listContainerNode.isHidden = false
            if let transitionSourceAvatarFrame = transitionSourceAvatarFrame {
                var trueAvatarSize = transitionSourceAvatarFrame.size
                if let storyStats = self.avatarListNode.avatarContainerNode.avatarNode.storyStats, storyStats.unseenCount != 0 {
                    trueAvatarSize.width -= 1.33 * 4.0
                    trueAvatarSize.height -= 1.33 * 4.0
                }

                transition.updateCornerRadius(node: self.avatarListNode.listContainerNode, cornerRadius: transitionFraction * trueAvatarSize.width / 2.0)
                transition.updateCornerRadius(node: self.avatarListNode.listContainerNode.controlsClippingNode, cornerRadius: transitionFraction * trueAvatarSize.width / 2.0)
            } else {
                transition.updateCornerRadius(node: self.avatarListNode.listContainerNode, cornerRadius: 0.0)
                transition.updateCornerRadius(node: self.avatarListNode.listContainerNode.controlsClippingNode, cornerRadius: 0.0)
            }
        } else if self.avatarListNode.listContainerNode.cornerRadius != avatarCornerRadius {
            transition.updateCornerRadius(node: self.avatarListNode.listContainerNode.controlsClippingNode, cornerRadius: avatarCornerRadius)
            transition.updateCornerRadius(node: self.avatarListNode.listContainerNode, cornerRadius: avatarCornerRadius, completion: { [weak self] _ in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.avatarListNode.avatarContainerNode.canAttachVideo = true
                strongSelf.avatarListNode.listContainerNode.isHidden = true
                if !strongSelf.skipCollapseCompletion {
                    DispatchQueue.main.async {
                        strongSelf.avatarListNode.listContainerNode.isCollapsing = false
                    }
                }
            })
        }
        
        self.avatarListNode.update(size: CGSize(), avatarSize: avatarSize, isExpanded: self.isAvatarExpanded, peer: peer, isForum: isForum, threadId: self.forumTopicThreadId, threadInfo: threadData?.info, theme: presentationData.theme, transition: transition)
        self.editingContentNode.avatarNode.update(peer: peer, threadData: threadData, chatLocation: self.chatLocation, item: self.avatarListNode.item, updatingAvatar: state.updatingAvatar, uploadProgress: state.avatarUploadProgress, theme: presentationData.theme, avatarSize: avatarSize, isEditing: state.isEditing)
        self.avatarOverlayNode.update(peer: peer, threadData: threadData, chatLocation: self.chatLocation, item: self.avatarListNode.item, updatingAvatar: state.updatingAvatar, uploadProgress: state.avatarUploadProgress, theme: presentationData.theme, avatarSize: avatarSize, isEditing: state.isEditing)
        if additive {
            transition.updateSublayerTransformScaleAdditive(node: self.avatarListNode.avatarContainerNode, scale: avatarScale)
            transition.updateSublayerTransformScaleAdditive(node: self.avatarOverlayNode, scale: avatarScale)
        } else {
            transition.updateSublayerTransformScale(node: self.avatarListNode.avatarContainerNode, scale: avatarScale)
            transition.updateSublayerTransformScale(node: self.avatarOverlayNode, scale: avatarScale)
        }
        
        if let avatarStoryView = self.avatarListNode.avatarContainerNode.avatarStoryView?.view {
            transition.updateAlpha(layer: avatarStoryView.layer, alpha: 1.0 - transitionFraction)
        }
        
        var expansionRoundSize = avatarFrame.size
        if let storyStats = self.avatarListNode.avatarContainerNode.avatarNode.storyStats, storyStats.totalCount != 0 {
            expansionRoundSize.width -= 3.0 * 4.0
            expansionRoundSize.height -= 3.0 * 4.0
        }
        self.expansionRoundAvatarFrame = CGRect(origin: CGPoint(x: avatarFrame.midX - expansionRoundSize.width / 2.0, y: -contentOffset + avatarOffset + avatarFrame.midY - expansionRoundSize.height / 2.0), size: expansionRoundSize)

        var apparentAvatarFrame: CGRect
        var apparentAvatarListFrame: CGRect
        let controlsClippingFrame: CGRect
        if self.isAvatarExpanded {
            let expandedAvatarCenter = CGPoint(x: expandedAvatarListSize.width / 2.0, y: expandedAvatarListSize.width / 2.0 - contentOffset / 2.0)
            apparentAvatarFrame = CGRect(origin: CGPoint(x: expandedAvatarCenter.x * (1.0 - transitionFraction) + transitionFraction * avatarCenter.x, y: expandedAvatarCenter.y * (1.0 - transitionFraction) + transitionFraction * avatarCenter.y), size: CGSize())
            
            let expandedAvatarListCenter = CGPoint(x: expandedAvatarListSize.width / 2.0, y: expandedAvatarListSize.height / 2.0 - contentOffset / 2.0)
            apparentAvatarListFrame = CGRect(origin: CGPoint(x: expandedAvatarListCenter.x * (1.0 - transitionFraction) + transitionFraction * avatarCenter.x, y: expandedAvatarListCenter.y * (1.0 - transitionFraction) + transitionFraction * avatarCenter.y), size: CGSize())
            
            if let transitionSourceAvatarFrame = transitionSourceAvatarFrame {
                var trueAvatarSize = transitionSourceAvatarFrame.size
                if let storyStats = self.avatarListNode.avatarContainerNode.avatarNode.storyStats, storyStats.unseenCount != 0 {
                    trueAvatarSize.width -= 1.33 * 4.0
                    trueAvatarSize.height -= 1.33 * 4.0
                }
                let trueAvatarFrame = trueAvatarSize.centered(around: transitionSourceAvatarFrame.center)

                let expandedFrame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: expandedAvatarListSize)
                controlsClippingFrame = CGRect(origin: CGPoint(x: transitionFraction * trueAvatarFrame.minX + (1.0 - transitionFraction) * expandedFrame.minX, y: transitionFraction * trueAvatarFrame.minY + (1.0 - transitionFraction) * expandedFrame.minY), size: CGSize(width: transitionFraction * trueAvatarFrame.width + (1.0 - transitionFraction) * expandedFrame.width, height: transitionFraction * trueAvatarFrame.height + (1.0 - transitionFraction) * expandedFrame.height))
            } else {
                controlsClippingFrame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: expandedAvatarListSize)
            }
        } else {
            var trueAvatarSize = avatarFrame.size
            if let storyStats = self.avatarListNode.avatarContainerNode.avatarNode.storyStats, storyStats.totalCount != 0 {
                trueAvatarSize.width -= 3.0 * 4.0
                trueAvatarSize.height -= 3.0 * 4.0
            }
            apparentAvatarFrame = CGRect(origin: CGPoint(x: avatarCenter.x - trueAvatarSize.width / 2.0, y: -contentOffset + avatarOffset + avatarCenter.y - trueAvatarSize.height / 2.0), size: trueAvatarSize)
            apparentAvatarListFrame = apparentAvatarFrame
            controlsClippingFrame = apparentAvatarFrame
        }
                
        let _ = apparentAvatarListFrame
        transition.updateFrameAdditive(node: self.avatarListNode, frame: CGRect(origin: apparentAvatarFrame.center, size: CGSize()))
        transition.updateFrameAdditive(node: self.avatarOverlayNode, frame: CGRect(origin: apparentAvatarFrame.center, size: CGSize()))
        
        var avatarListContainerFrame: CGRect
        let avatarListContainerScale: CGFloat
        var avatarListVerticalOffset: CGFloat = 0.0
        if self.isAvatarExpanded {
            if let transitionSourceAvatarFrame = transitionSourceAvatarFrame {
                let neutralAvatarListContainerSize = expandedAvatarListSize
                var avatarListContainerSize = CGSize(width: neutralAvatarListContainerSize.width * (1.0 - transitionFraction) + transitionSourceAvatarFrame.width * transitionFraction, height: neutralAvatarListContainerSize.height * (1.0 - transitionFraction) + transitionSourceAvatarFrame.height * transitionFraction)

                if let storyStats = self.avatarListNode.avatarContainerNode.avatarNode.storyStats, storyStats.unseenCount != 0 {
                    avatarListContainerSize.width -= 1.33 * 5.0
                    avatarListContainerSize.height -= 1.33 * 5.0
                }

                avatarListContainerFrame = CGRect(origin: CGPoint(x: -avatarListContainerSize.width / 2.0, y: -avatarListContainerSize.width / 2.0), size: avatarListContainerSize)
            } else {
                avatarListContainerFrame = CGRect(origin: CGPoint(x: -expandedAvatarListSize.width / 2.0, y: -expandedAvatarListSize.width / 2.0), size: expandedAvatarListSize)
            }
            avatarListContainerScale = 1.0 + max(0.0, -contentOffset / avatarListContainerFrame.width)
            // Keep the scaled avatar's bottom edge aligned with the stretched header.
            avatarListVerticalOffset = (avatarListContainerFrame.width - avatarListContainerFrame.height) * (avatarListContainerScale - 1.0)
        } else {
            let expandHeightFraction = expandedAvatarListSize.height / expandedAvatarListSize.width
            avatarListContainerFrame = CGRect(origin: CGPoint(x: -apparentAvatarFrame.width / 2.0, y: -apparentAvatarFrame.width / 2.0 + expandHeightFraction * 0.0 * apparentAvatarFrame.width), size: apparentAvatarFrame.size)
            avatarListContainerScale = avatarScale
        }
        transition.updateFrame(node: self.avatarListNode.listContainerNode, frame: avatarListContainerFrame)
        
        let avatarClipOffset: CGFloat = !self.isAvatarExpanded && deviceMetrics.hasDynamicIsland && statusBarHeight > 0.0 && self.avatarClippingNode.clipsToBounds && !isLandscape ? 47.0 : 0.0
        let clippingNodeTransition = ContainedViewLayoutTransition.immediate
        clippingNodeTransition.updateFrame(layer: self.avatarClippingNode.layer, frame: CGRect(origin: CGPoint(x: 0.0, y: avatarClipOffset + avatarListVerticalOffset), size: CGSize(width: width, height: 1000.0)))
        clippingNodeTransition.updateSublayerTransformOffset(layer: self.avatarClippingNode.layer, offset: CGPoint(x: 0.0, y: -avatarClipOffset))
        let clippingNodeRadiusTransition = ContainedViewLayoutTransition.animated(duration: 0.15, curve: .easeInOut)
        clippingNodeRadiusTransition.updateCornerRadius(node: self.avatarClippingNode, cornerRadius: avatarClipOffset > 0.0 ? width / 2.5 : 0.0)
        
        let innerScale = avatarListContainerFrame.width / expandedAvatarListSize.width
        let innerDeltaX = (avatarListContainerFrame.width - expandedAvatarListSize.width) / 2.0
        var innerDeltaY = (avatarListContainerFrame.height - expandedAvatarListSize.height) / 2.0
        if !self.isAvatarExpanded {
            innerDeltaY += (expandedAvatarListSize.height - expandedAvatarListSize.width) * 0.5
        }
        transition.updateSublayerTransformScale(node: self.avatarListNode.listContainerNode, scale: innerScale)
        transition.updateFrameAdditive(node: self.avatarListNode.listContainerNode.contentNode, frame: CGRect(origin: CGPoint(x: innerDeltaX + expandedAvatarListSize.width / 2.0, y: innerDeltaY + expandedAvatarListSize.height / 2.0), size: CGSize()))
        self.avatarListNode.listContainerNode.contentNode.update(size: expandedAvatarListSize)
        
        transition.updateFrameAdditive(node: self.avatarListNode.listContainerNode.controlsClippingOffsetNode, frame: CGRect(origin: controlsClippingFrame.center, size: CGSize()))
        transition.updateFrame(node: self.avatarListNode.listContainerNode.controlsClippingNode, frame: CGRect(origin: CGPoint(x: -controlsClippingFrame.width / 2.0, y: -controlsClippingFrame.height / 2.0), size: controlsClippingFrame.size))
        transition.updateFrameAdditive(node: self.avatarListNode.listContainerNode.controlsContainerNode, frame: CGRect(origin: CGPoint(x: -controlsClippingFrame.minX, y: -controlsClippingFrame.minY), size: CGSize(width: expandedAvatarListSize.width, height: expandedAvatarListSize.height)))
        
        transition.updateFrame(node: self.avatarListNode.listContainerNode.topShadowNode, frame: CGRect(origin: CGPoint(), size: CGSize(width: expandedAvatarListSize.width, height: navigationHeight + 20.0)))
        transition.updateFrame(node: self.avatarListNode.listContainerNode.stripContainerNode, frame: CGRect(origin: CGPoint(x: 0.0, y: statusBarHeight < 25.0 ? (statusBarHeight + 2.0) : (statusBarHeight - 3.0)), size: CGSize(width: expandedAvatarListSize.width, height: 2.0)))
        transition.updateFrame(node: self.avatarListNode.listContainerNode.highlightContainerNode, frame: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: expandedAvatarListSize.width, height: expandedAvatarListSize.height)))
        transition.updateAlpha(node: self.avatarListNode.listContainerNode.controlsContainerNode, alpha: self.isAvatarExpanded ? (1.0 - transitionFraction) : 0.0)
        
        if additive {
            transition.updateSublayerTransformScaleAdditive(node: self.avatarListNode.listContainerTransformNode, scale: avatarListContainerScale)
        } else {
            transition.updateSublayerTransformScale(node: self.avatarListNode.listContainerTransformNode, scale: avatarListContainerScale)
        }
        
        if deviceMetrics.hasDynamicIsland && statusBarHeight > 0.0 && self.forumTopicThreadId == nil && self.navigationTransition == nil && !isLandscape {
            let maskValue = max(0.0, min(1.0, contentOffset / 120.0))
            self.avatarListNode.containerNode.view.mask = self.avatarListNode.maskNode.view
            if maskValue > 0.03 {
                self.avatarListNode.bottomCoverNode.isHidden = false
                self.avatarListNode.topCoverNode.isHidden = false
                self.avatarListNode.maskNode.backgroundColor = .clear
            } else {
                self.avatarListNode.bottomCoverNode.isHidden = true
                self.avatarListNode.topCoverNode.isHidden = true
                self.avatarListNode.maskNode.backgroundColor = .white
            }
            self.avatarListNode.topCoverNode.update(maskValue)
            self.avatarListNode.maskNode.update(maskValue)
            self.avatarListNode.bottomCoverNode.backgroundColor = UIColor(white: 0.0, alpha: maskValue)
            
            self.avatarListNode.listContainerNode.topShadowNode.isHidden = !self.isAvatarExpanded
            
            var avatarMaskOffset: CGFloat = 0.0
            if contentOffset < 0.0 {
                avatarMaskOffset -= contentOffset
            }
            
            self.avatarListNode.maskNode.position = CGPoint(x: 0.0, y: -self.avatarListNode.frame.minY + 48.0 + 85.0 + avatarMaskOffset)
            self.avatarListNode.maskNode.bounds = CGRect(origin: .zero, size: CGSize(width: 171.0, height: 171.0))
            
            self.avatarListNode.bottomCoverNode.position = self.avatarListNode.maskNode.position
            self.avatarListNode.bottomCoverNode.bounds = self.avatarListNode.maskNode.bounds
            
            self.avatarListNode.topCoverNode.position = self.avatarListNode.maskNode.position
            self.avatarListNode.topCoverNode.bounds = self.avatarListNode.maskNode.bounds
        } else {
            self.avatarListNode.bottomCoverNode.isHidden = true
            self.avatarListNode.topCoverNode.isHidden = true
            self.avatarListNode.containerNode.view.mask = nil
        }
        
        self.avatarListNode.listContainerNode.prioritizesHorizontalPaging = true
        self.avatarListNode.listContainerNode.setByYouBottomInset = bottomInset + ((self.isSettings || self.isMyProfile) ? 0.0 : 83.0)
        self.avatarListNode.listContainerNode.update(size: expandedAvatarListSize, peer: peer, isExpanded: self.isAvatarExpanded, transition: transition)
        if self.avatarListNode.listContainerNode.isCollapsing && !self.ignoreCollapse {
            self.avatarListNode.avatarContainerNode.canAttachVideo = false
        }
        
        if (currentWalletBalance != nil || hasConceptMediaRow) && !self.isAvatarExpanded && !self.isSettings {
            let balanceBottom = max(subtitleFrame.maxY, usernameFrame.maxY) + 8.0 + (hasConceptMediaRow ? conceptMediaRowHeight : 20.0)
            let contentBelowBalance: CGFloat = self.isMyProfile ? 16.0 : (hasConceptMediaRow ? 16.0 + PeerInfoHeaderButtonNode.conceptDiameter + 16.0 : 12.0 + 58.0 + 16.0)
            let existingHeaderExtension: CGFloat = self.isMyProfile ? 20.0 : 99.0
            panelWithAvatarHeight = balanceBottom + contentBelowBalance - navigationHeight - existingHeaderExtension
        }

        let rawHeight: CGFloat
        let height: CGFloat
        let maxY: CGFloat
        let backgroundHeight: CGFloat
        if self.isAvatarExpanded {
            rawHeight = expandedAvatarHeight
            height = max(navigationHeight, rawHeight - contentOffset)
            maxY = height - expandedAvatarBottomBlockHeight
            backgroundHeight = height
        } else {
            rawHeight = navigationHeight + panelWithAvatarHeight
            var expandablePart: CGFloat = panelWithAvatarHeight - contentOffset
            if self.isSettings || self.isMyProfile {
                expandablePart += 20.0
            } else {
                if case let .replyThread(replyThreadMessage) = self.chatLocation, replyThreadMessage.peerId == self.context.account.peerId {
                    expandablePart = 0.0
                } else if peer?.id == self.context.account.peerId && !self.isMyProfile {
                    expandablePart = 0.0
                } else {
                    expandablePart += 99.0
                }
            }
            expandablePart += bottomInset
            height = navigationHeight + max(0.0, expandablePart)
            maxY = navigationHeight + panelWithAvatarHeight - contentOffset
            backgroundHeight = height
        }
        let _ = maxY
        
        let apparentHeight = (1.0 - transitionFraction) * backgroundHeight + transitionFraction * transitionSourceHeight
        let apparentBackgroundHeight = (1.0 - transitionFraction) * backgroundHeight + transitionFraction * transitionSourceHeight
        
        // Laid out whatever the title measures: a name of characters that draw nothing measures zero wide, and skipping
        // this left the status line, its level badge and the title's emoji status at the header's origin (#184).
        if self.navigationTransition != nil {
            var neutralTitleScale: CGFloat = 1.0
            var neutralSubtitleScale: CGFloat = 1.0
            if self.isAvatarExpanded {
                neutralTitleScale = expandedTitleScale
                neutralSubtitleScale = 1.0
            }
                            
            let titleScale = (transitionFraction * transitionSourceTitleFrame.height + (1.0 - transitionFraction) * titleFrame.height * neutralTitleScale) / (titleFrame.height)
            let subtitleScale = max(0.01, min(10.0, (transitionFraction * transitionSourceSubtitleFrame.height + (1.0 - transitionFraction) * subtitleFrame.height * neutralSubtitleScale) / (subtitleFrame.height)))
            
            var titleFrame = titleFrame
            if !self.isAvatarExpanded && !conceptCenteredExpandedTitle {
                titleFrame = titleFrame.offsetBy(dx: titleHorizontalOffset * titleScale, dy: 0.0)
            } else if !conceptCenteredExpandedTitle {
                titleFrame = titleFrame.offsetBy(dx: titleExpandedHorizontalOffset, dy: 0.0)
            }
            
            let titleCenter = CGPoint(x: transitionFraction * transitionSourceTitleFrame.midX + (1.0 - transitionFraction) * titleFrame.midX, y: transitionFraction * transitionSourceTitleFrame.midY + (1.0 - transitionFraction) * titleFrame.midY)
            let subtitleCenter = CGPoint(x: transitionFraction * transitionSourceSubtitleFrame.midX + (1.0 - transitionFraction) * subtitleFrame.midX, y: transitionFraction * transitionSourceSubtitleFrame.midY + (1.0 - transitionFraction) * subtitleFrame.midY)
            
            let rawTitleFrame = CGRect(origin: CGPoint(x: titleCenter.x - titleFrame.size.width * neutralTitleScale / 2.0, y: titleCenter.y - titleFrame.size.height * neutralTitleScale / 2.0), size: CGSize(width: titleFrame.size.width * neutralTitleScale, height: titleFrame.size.height * neutralTitleScale))
            self.titleNodeRawContainer.frame = rawTitleFrame
            transition.updateFrameAdditiveToCenter(node: self.titleNodeContainer, frame: CGRect(origin: rawTitleFrame.center, size: CGSize()))
            transition.updateFrame(node: self.titleNode, frame: CGRect(origin: CGPoint(), size: CGSize()))
            let rawSubtitleFrame = CGRect(origin: CGPoint(x: subtitleCenter.x - subtitleFrame.size.width / 2.0, y: subtitleCenter.y - subtitleFrame.size.height / 2.0), size: subtitleFrame.size)
            self.subtitleNodeRawContainer.frame = rawSubtitleFrame
            transition.updateFrameAdditiveToCenter(node: self.subtitleNodeContainer, frame: CGRect(origin: rawSubtitleFrame.center, size: CGSize()))
            transition.updatePosition(node: self.subtitleNode, position: CGPoint(x: 0.0, y: subtitleOffset))
            transition.updateFrame(node: self.panelSubtitleNode, frame: CGRect(origin: CGPoint(x: 0.0, y: panelSubtitleOffset - 1.0), size: CGSize()))
            transition.updateFrame(node: self.usernameNode, frame: CGRect(origin: CGPoint(), size: CGSize()))
            transition.updateSublayerTransformScale(node: self.titleNodeContainer, scale: titleScale)
            transition.updateSublayerTransformScale(node: self.subtitleNodeContainer, scale: subtitleScale)
            transition.updateSublayerTransformScale(node: self.usernameNodeContainer, scale: subtitleScale)
            
            if let subtitleBadgeView = self.subtitleBadgeView, let subtitleBadgeSize {
                let subtitleBadgeFrame = CGRect(origin: CGPoint(x: (subtitleSize.width + 8.0) * 0.5, y: floor((-subtitleBadgeSize.height) * 0.5)), size: subtitleBadgeSize)
                transition.updateFrameAdditive(view: subtitleBadgeView, frame: subtitleBadgeFrame)
                transition.updateAlpha(layer: subtitleBadgeView.layer, alpha: (1.0 - transitionFraction))
            }
            
            if let subtitleRatingView = self.subtitleRating?.view, let subtitleRatingSize {
                let subtitleBadgeFrame: CGRect
                if subtitleSize.width.isZero {
                    // Alone in the row — no username, phone hidden — the badge takes the row: it
                    // starts where the name starts if the name is left-aligned, and is centred
                    // under a centred one. Either way it hangs from the row's line instead of
                    // straddling it: the row has no text and so no height at all, and a badge
                    // centred on a line rises half its height into the name above.
                    subtitleBadgeFrame = CGRect(origin: CGPoint(x: self.patchgramRatingLeadingX(titleSize: titleSize, ratingSize: subtitleRatingSize), y: subtitleOffset + 1.0), size: subtitleRatingSize)
                } else {
                    subtitleBadgeFrame = CGRect(origin: CGPoint(x: (-subtitleSize.width) * 0.5 - subtitleRatingInset, y: subtitleOffset + floor((-subtitleRatingSize.height) * 0.5)), size: subtitleRatingSize)
                }
                transition.updateFrameAdditive(view: subtitleRatingView, frame: subtitleBadgeFrame)
                transition.updateAlpha(layer: subtitleRatingView.layer, alpha: subtitleAlpha * (1.0 - transitionFraction))
            }
        } else {
            let titleScale: CGFloat
            let subtitleScale: CGFloat
            var subtitleOffset: CGFloat = 0.0
            let subtitleBadgeFraction: CGFloat
            if self.isAvatarExpanded {
                titleScale = expandedTitleScale
                subtitleScale = 1.0
                subtitleBadgeFraction = 1.0
            } else {
                titleScale = (1.0 - titleCollapseFraction) * 1.0 + titleCollapseFraction * titleMinScale
                subtitleScale = (1.0 - titleCollapseFraction) * 1.0 + titleCollapseFraction * subtitleMinScale
                subtitleOffset = titleCollapseFraction * -1.0
                subtitleBadgeFraction = (1.0 - titleCollapseFraction)
            }
            
            let rawTitleHorizontalOffset: CGFloat
            if conceptCenteredExpandedTitle {
                rawTitleHorizontalOffset = 0.0
            } else if self.isAvatarExpanded {
                rawTitleHorizontalOffset = titleExpandedHorizontalOffset
            } else {
                rawTitleHorizontalOffset = titleHorizontalOffset * titleScale
            }
            let rawTitleFrame = titleFrame.offsetBy(dx: rawTitleHorizontalOffset, dy: 0.0)
            self.titleNodeRawContainer.frame = rawTitleFrame
            transition.updateFrame(node: self.titleNode, frame: CGRect(origin: CGPoint(), size: CGSize()))
            let rawSubtitleFrame = subtitleFrame
            self.subtitleNodeRawContainer.frame = rawSubtitleFrame
            let rawUsernameFrame = usernameFrame
            self.usernameNodeRawContainer.frame = rawUsernameFrame
            if self.isAvatarExpanded {
                transition.updateFrameAdditive(node: self.titleNodeContainer, frame: CGRect(origin: rawTitleFrame.center, size: CGSize()).offsetBy(dx: 0.0, dy: titleOffset + apparentTitleLockOffset))
                transition.updateFrameAdditive(node: self.subtitleNodeContainer, frame: CGRect(origin: rawSubtitleFrame.center, size: CGSize()).offsetBy(dx: 0.0, dy: titleOffset))
                transition.updateFrameAdditive(node: self.usernameNodeContainer, frame: CGRect(origin: rawUsernameFrame.center, size: CGSize()).offsetBy(dx: 0.0, dy: titleOffset))
            } else {
                transition.updateFrameAdditiveToCenter(node: self.titleNodeContainer, frame: CGRect(origin: rawTitleFrame.center, size: CGSize()).offsetBy(dx: 0.0, dy: titleOffset + apparentTitleLockOffset))
                
                var subtitleCenter = rawSubtitleFrame.center
                subtitleCenter.x = rawTitleFrame.center.x + (subtitleCenter.x - rawTitleFrame.center.x) * subtitleScale
                subtitleCenter.y += subtitleOffset
                transition.updateFrameAdditiveToCenter(node: self.subtitleNodeContainer, frame: CGRect(origin: subtitleCenter, size: CGSize()).offsetBy(dx: 0.0, dy: titleOffset))
                
                var usernameCenter = rawUsernameFrame.center
                usernameCenter.x = rawTitleFrame.center.x + (usernameCenter.x - rawTitleFrame.center.x) * subtitleScale
                transition.updateFrameAdditiveToCenter(node: self.usernameNodeContainer, frame: CGRect(origin: usernameCenter, size: CGSize()).offsetBy(dx: 0.0, dy: titleOffset))
            }
            transition.updatePosition(node: self.subtitleNode, position: CGPoint(x: 0.0, y: subtitleOffset))
            transition.updateFrame(node: self.panelSubtitleNode, frame: CGRect(origin: CGPoint(x: 0.0, y: panelSubtitleOffset - 1.0), size: CGSize()))
            transition.updateFrame(node: self.usernameNode, frame: CGRect(origin: CGPoint(), size: CGSize()))
            transition.updateSublayerTransformScaleAdditive(node: self.titleNodeContainer, scale: titleScale)
            transition.updateSublayerTransformScaleAdditive(node: self.subtitleNodeContainer, scale: subtitleScale)
            transition.updateSublayerTransformScaleAdditive(node: self.usernameNodeContainer, scale: subtitleScale)
            
            if let subtitleBadgeView = self.subtitleBadgeView, let subtitleBadgeSize {
                let subtitleBadgeFrame = CGRect(origin: CGPoint(x: (subtitleSize.width + 8.0) * 0.5, y: floor((-subtitleBadgeSize.height) * 0.5)), size: subtitleBadgeSize)
                transition.updateFrameAdditive(view: subtitleBadgeView, frame: subtitleBadgeFrame)
                transition.updateAlpha(layer: subtitleBadgeView.layer, alpha: (1.0 - transitionFraction) * subtitleBadgeFraction)
            }
            
            if let subtitleRatingView = self.subtitleRating?.view, let subtitleRatingSize {
                // Same rule as the branch above: alone in the row the badge starts where the
                // name starts when the name is left-aligned, is centred under a centred name,
                // and hangs below the row's line rather than straddling it.
                let subtitleBadgeFrame: CGRect
                if subtitleSize.width.isZero {
                    subtitleBadgeFrame = CGRect(origin: CGPoint(x: self.patchgramRatingLeadingX(titleSize: titleSize, ratingSize: subtitleRatingSize), y: 1.0), size: subtitleRatingSize)
                } else {
                    subtitleBadgeFrame = CGRect(origin: CGPoint(x: (-subtitleSize.width) * 0.5 - subtitleRatingInset, y: floor((-subtitleRatingSize.height) * 0.5)), size: subtitleRatingSize)
                }
                
                if subtitleRatingView.frame.isEmpty {
                    subtitleRatingView.frame = subtitleBadgeFrame
                    subtitleRatingView.alpha = subtitleAlpha
                } else {
                    transition.updateFrameAdditive(view: subtitleRatingView, frame: subtitleBadgeFrame)
                    transition.updateAlpha(layer: subtitleRatingView.layer, alpha: subtitleAlpha)
                }
            }
        }
        
        if displayStandardTitle {
            self.titleNode.isHidden = true
            
            let standardTitle: ComponentView<Empty>
            if let current = self.standardTitle {
                standardTitle = current
            } else {
                standardTitle = ComponentView()
                self.standardTitle = standardTitle
            }
            
            let titleSize = standardTitle.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: titleStringText, font: Font.semibold(17.0), textColor: navigationContentsPrimaryColor))
                )),
                environment: {},
                containerSize: CGSize(width: width, height: navigationHeight)
            )
            if let standardTitleView = standardTitle.view {
                if standardTitleView.superview == nil {
                    // The screen's title (Saved Messages, a media-only profile), read as a heading like the name.
                    standardTitleView.accessibilityTraits = [.staticText, .header]
                    self.regularContentNode.view.addSubview(standardTitleView)
                }
                let standardTitleFrame = titleSize.centered(in: self.titleNodeContainer.frame).offsetBy(dx: 2.0, dy: 0.0)
                standardTitleView.frame = standardTitleFrame
            }
        } else {
            if let standardTitle = self.standardTitle {
                self.standardTitle = nil
                standardTitle.view?.removeFromSuperview()
                
                self.titleNode.isHidden = false
            }
        }
        
        let buttonsTransitionDistance: CGFloat = -min(0.0, apparentBackgroundHeight - backgroundHeight)
        let buttonsTransitionDistanceNorm: CGFloat = 40.0
        
        let innerContentOffset = max(0.0, contentOffset - 140.0)
        let backgroundTransitionFraction: CGFloat = 1.0 - max(0.0, min(1.0, innerContentOffset / 30.0))
        
        let innerButtonsTransitionStepDistance: CGFloat = 58.0
        let innerButtonsTransitionStepInset: CGFloat = 28.0
        let innerButtonsTransitionDistance: CGFloat = navigationHeight + panelWithAvatarHeight - innerButtonsTransitionStepDistance - innerButtonsTransitionStepInset
        let innerButtonsContentOffset = max(0.0, contentOffset - innerButtonsTransitionDistance)
        let innerButtonsTransitionFraction = max(0.0, min(1.0, innerButtonsContentOffset / innerButtonsTransitionStepDistance))
        
        let buttonsTransitionFraction: CGFloat = 1.0 - max(0.0, min(1.0, buttonsTransitionDistance / buttonsTransitionDistanceNorm))
        
        let buttonSpacing: CGFloat = 8.0
        let buttonSideInset = max(16.0, containerInset)
        
        let actionButtonWidth = (width - stripLeft - stripRight - buttonSideInset * 2.0 + buttonSpacing) / CGFloat(actionButtonKeys.count) - buttonSpacing
        let actionButtonSize = CGSize(width: actionButtonWidth, height: 40.0)
        var actionButtonRightOrigin = CGPoint(x: width - stripRight - buttonSideInset, y: backgroundHeight - 16.0 - actionButtonSize.height)
        
        for buttonKey in actionButtonKeys.reversed() {
            let buttonNode: PeerInfoHeaderActionButtonNode
            var wasAdded = false
            if let current = self.actionButtonNodes[buttonKey] {
                buttonNode = current
            } else {
                wasAdded = true
                buttonNode = PeerInfoHeaderActionButtonNode(key: buttonKey, action: { [weak self] buttonNode, gesture in
                    self?.actionButtonPressed(buttonNode, gesture: gesture)
                })
                self.actionButtonNodes[buttonKey] = buttonNode
                self.buttonsContainerNode.addSubnode(buttonNode)
            }
            
            let buttonFrame = CGRect(origin: CGPoint(x: actionButtonRightOrigin.x - actionButtonSize.width, y: actionButtonRightOrigin.y), size: actionButtonSize)
            let buttonTransition: ContainedViewLayoutTransition = wasAdded ? .immediate : transition
            
            if additive {
                buttonTransition.updateFrameAdditiveToCenter(node: buttonNode, frame: buttonFrame)
            } else {
                buttonTransition.updateFrame(node: buttonNode, frame: buttonFrame)
            }
            let buttonText: String
            switch buttonKey {
            case .message:
                buttonText = "Message"
            case .addContact:
                buttonText = "Add"
            default:
                fatalError()
            }
            
            buttonNode.update(size: buttonFrame.size, text: buttonText, presentationData: presentationData, transition: buttonTransition)
            
            if wasAdded {
                buttonNode.alpha = 0.0
            }
            transition.updateAlpha(node: buttonNode, alpha: 1.0)
            actionButtonRightOrigin.x -= actionButtonSize.width + buttonSpacing
        }
        
        for key in self.actionButtonNodes.keys {
            if !actionButtonKeys.contains(key) {
                if let buttonNode = self.actionButtonNodes[key] {
                    self.actionButtonNodes.removeValue(forKey: key)
                    transition.updateAlpha(node: buttonNode, alpha: 0.0) { [weak buttonNode] _ in
                        buttonNode?.removeFromSupernode()
                    }
                }
            }
        }
        
        // Patchgram Liquid Glass concept: big icon-only glass circles. The slot grows to the circle
        // diameter and the shared blur sheet gets a translucent tint picked by the luminance of the
        // surface behind it (dark glass over light covers, light glass over dark ones) instead of the
        // stock opaque fill.
        let isConceptButtons = self.usesProfileDesign && !buttonKeys.isEmpty
        let buttonWidth = (width - stripLeft - stripRight - buttonSideInset * 2.0 + buttonSpacing) / CGFloat(buttonKeys.count) - buttonSpacing
        let buttonSize = CGSize(width: buttonWidth, height: isConceptButtons ? PeerInfoHeaderButtonNode.conceptDiameter : 58.0)
        var buttonRightOrigin = CGPoint(x: width - stripRight - buttonSideInset, y: backgroundHeight - bottomInset - 16.0 - buttonSize.height)
        if !actionButtonKeys.isEmpty {
            buttonRightOrigin.y += actionButtonSize.height + 24.0
        }

        // Expanded, the photo fades into the cover colour over its bottom 150 pt (the concept fade
        // below), which is exactly where these circles sit, yet the expanded palette forces white
        // glyphs and with them dark glass. Over a light cover that was white glyphs on a near-white
        // disc, and the bell's menu fades the other glyphs to 0.3, so they vanished entirely. Key the
        // circles to the colour actually behind them: the page's own foreground, the one the collapsed
        // header already uses, so expanding the avatar does not flip them either.
        let buttonsForegroundColor: UIColor
        if isConceptButtons, self.isAvatarExpanded, hasPatchgramProfileAppearance, conceptCoverBackdropColor != nil {
            buttonsForegroundColor = regularContentButtonForegroundColor
        } else {
            buttonsForegroundColor = contentButtonForegroundColor
        }

        // The glass material follows the glyphs only when the glyphs were chosen to contrast with
        // the photo (white over the expanded avatar, white over a profile colour). The themed accent
        // is a mid-tone either way, so judge the material by what is actually behind the circles:
        // the cover when there is one, otherwise the page.
        let buttonsGlassIsDark: Bool?
        if isConceptButtons, buttonsForegroundColor.isEqual(presentationData.theme.list.itemAccentColor) {
            let backdropColor = conceptCoverBackdropColor ?? presentationData.theme.list.blocksBackgroundColor
            buttonsGlassIsDark = backdropColor.lightness < 0.5
        } else {
            buttonsGlassIsDark = nil
        }

        var effectiveButtonsBackgroundColor = contentButtonBackgroundColor
        if isConceptButtons {
            let usesDarkForeground = buttonsGlassIsDark ?? (buttonsForegroundColor.lightness > 0.5)
            effectiveButtonsBackgroundColor = usesDarkForeground ? UIColor(white: 0.0, alpha: 0.46) : UIColor(white: 1.0, alpha: 0.24)
        }

        // The music bubble is masked by this shared blur sheet. Include its height and the concept
        // layout's bottom spacing so the capsule and shadow are not clipped.
        let buttonsBackgroundBottomInset = max(40.0, bottomInset + 16.0)
        // The concept buttons draw their own glass and keep their mask contribution out of this
        // sheet, so with no music capsule the mask is empty and the full-width blur behind it is
        // pure cost. Skip it entirely rather than blurring a region nothing shows.
        let buttonsBackgroundIsUsed = !self.usesProfileDesign
        if self.buttonsBackgroundNode.isHidden != !buttonsBackgroundIsUsed {
            self.buttonsBackgroundNode.isHidden = !buttonsBackgroundIsUsed
        }
        transition.updateFrameAdditive(node: self.buttonsBackgroundNode, frame: CGRect(origin: CGPoint(x: 0.0, y: buttonRightOrigin.y), size: CGSize(width: width, height: buttonSize.height + buttonsBackgroundBottomInset)))
        self.buttonsBackgroundNode.update(size: self.buttonsBackgroundNode.bounds.size, transition: transition)
        self.buttonsBackgroundNode.updateColor(color: effectiveButtonsBackgroundColor, enableBlur: true, transition: transition)
        if isReduceTransparencyEnabled() && !PatchgramDesign.isLegacyDesignEnabled {
            self.buttonsBackgroundNode.alpha = 0.1
        }
        
        for buttonKey in buttonKeys.reversed() {
            let buttonNode: PeerInfoHeaderButtonNode
            var wasAdded = false
            if let current = self.buttonNodes[buttonKey] {
                buttonNode = current
            } else {
                wasAdded = true
                buttonNode = PeerInfoHeaderButtonNode(key: buttonKey, action: { [weak self] buttonNode, gesture in
                    self?.buttonPressed(buttonNode, gesture: gesture)
                })
                self.buttonNodes[buttonKey] = buttonNode
                self.buttonsContainerNode.addSubnode(buttonNode)
                self.buttonsMaskView.addSubview(buttonNode.backgroundContainerView)
                buttonNode.contextMenuSourceContainer = self.buttonsContainerNode.view
            }
            
            let buttonFrame = CGRect(origin: CGPoint(x: buttonRightOrigin.x - buttonSize.width, y: buttonRightOrigin.y), size: buttonSize)
            let buttonTransition: ContainedViewLayoutTransition = wasAdded ? .immediate : transition
            
            if additive {
                buttonTransition.updateFrameAdditiveToCenter(node: buttonNode, frame: buttonFrame)
            } else {
                buttonTransition.updateFrame(node: buttonNode, frame: buttonFrame)
            }
            buttonTransition.updateFrame(view: buttonNode.backgroundContainerView, frame: buttonFrame.offsetBy(dx: 0.0, dy: -buttonFrame.minY))
            
            let buttonText: String
            let buttonIcon: PeerInfoHeaderButtonIcon
            switch buttonKey {
            case .message:
                buttonText = presentationData.strings.PeerInfo_ButtonMessage
                buttonIcon = .message
            case .discussion:
                buttonText = presentationData.strings.PeerInfo_ButtonDiscuss
                buttonIcon = .message
            case .call:
                buttonText = presentationData.strings.PeerInfo_ButtonCall
                buttonIcon = .call
            case .videoCall:
                buttonText = presentationData.strings.PeerInfo_ButtonVideoCall
                buttonIcon = .videoCall
            case .voiceChat:
                if case let .channel(channel) = peer, case .broadcast = channel.info {
                    buttonText = presentationData.strings.PeerInfo_ButtonLiveStream
                } else {
                    buttonText = presentationData.strings.PeerInfo_ButtonVoiceChat
                }
                buttonIcon = .voiceChat
            case .mute:
                let chatIsMuted = peerInfoIsChatMuted(peer: peer, peerNotificationSettings: peerNotificationSettings, threadNotificationSettings: threadNotificationSettings, globalNotificationSettings: globalNotificationSettings)
                if chatIsMuted {
                    buttonText = presentationData.strings.PeerInfo_ButtonUnmute
                    buttonIcon = .unmute
                } else {
                    buttonText = presentationData.strings.PeerInfo_ButtonMute
                    buttonIcon = .mute
                }
            case .more:
                buttonText = presentationData.strings.PeerInfo_ButtonMore
                buttonIcon = .more
            case .addMember:
                buttonText = presentationData.strings.PeerInfo_ButtonAddMember
                buttonIcon = .addMember
            case .search:
                buttonText = presentationData.strings.PeerInfo_ButtonSearch
                buttonIcon = .search
            case .leave:
                buttonText = presentationData.strings.PeerInfo_ButtonLeave
                buttonIcon = .leave
            case .stop:
                buttonText = presentationData.strings.PeerInfo_ButtonStop
                buttonIcon = .stop
            case .addContact:
                fatalError()
            }
            
            var isActive = true
            if let highlightedButton = state.highlightedButton {
                isActive = buttonKey == highlightedButton
            }
            
            buttonNode.update(size: buttonFrame.size, text: buttonText, icon: buttonIcon, isActive: isActive, presentationData: presentationData, backgroundColor: contentButtonBackgroundColor, foregroundColor: buttonsForegroundColor, fraction: 1.0 - innerButtonsTransitionFraction, usesProfileDesign: self.usesProfileDesign, glassIsDark: buttonsGlassIsDark, transition: buttonTransition)
            
            if wasAdded {
                buttonNode.alpha = 0.0
                buttonNode.backgroundContainerView.alpha = 0.0
            }
            transition.updateAlpha(node: buttonNode, alpha: buttonsTransitionFraction)
            transition.updateAlpha(layer: buttonNode.backgroundContainerView.layer, alpha: buttonsTransitionFraction)
            
            if case .mute = buttonKey, buttonNode.containerNode.alpha.isZero, additive {
                if case let .animated(duration, curve) = transition {
                    ContainedViewLayoutTransition.animated(duration: duration * 0.3, curve: curve).updateAlpha(node: buttonNode.containerNode, alpha: 1.0)
                } else {
                    transition.updateAlpha(node: buttonNode.containerNode, alpha: 1.0)
                }
            } else {
                transition.updateAlpha(node: buttonNode.containerNode, alpha: 1.0)
            }
            buttonRightOrigin.x -= buttonSize.width + buttonSpacing
        }
        
        for key in self.buttonNodes.keys {
            if !buttonKeys.contains(key) {
                if let buttonNode = self.buttonNodes[key] {
                    self.buttonNodes.removeValue(forKey: key)
                    transition.updateAlpha(layer: buttonNode.backgroundContainerView.layer, alpha: 0.0)
                    transition.updateAlpha(node: buttonNode, alpha: 0.0) { [weak buttonNode] _ in
                        buttonNode?.backgroundContainerView.removeFromSuperview()
                        buttonNode?.removeFromSupernode()
                    }
                }
            }
        }
        
        let resolvedRegularHeight: CGFloat
        if self.isAvatarExpanded {
            resolvedRegularHeight = expandedAvatarListSize.height
        } else {
            resolvedRegularHeight = panelWithAvatarHeight + navigationHeight + bottomInset
        }
        
        let backgroundFrame: CGRect
        
        var resolvedHeight: CGFloat
        
        if state.isEditing {
            resolvedHeight = editingContentHeight
            backgroundFrame = CGRect(origin: CGPoint(x: 0.0, y: -2000.0 + max(navigationHeight, resolvedHeight - contentOffset)), size: CGSize(width: width, height: 2000.0))
        } else {
            resolvedHeight = resolvedRegularHeight
            backgroundFrame = CGRect(origin: CGPoint(x: 0.0, y: -2000.0 + apparentHeight), size: CGSize(width: width, height: 2000.0))
        }
        
        if let expandedBackgroundNode = self.patchgramLegacyExpandedBackgroundNode, let separatorNode = self.patchgramLegacySeparatorNode {
            transition.updateFrameAdditive(node: expandedBackgroundNode, frame: backgroundFrame)
            expandedBackgroundNode.update(size: expandedBackgroundNode.bounds.size, transition: transition)
            transition.updateFrameAdditive(node: separatorNode, frame: CGRect(origin: CGPoint(x: 0.0, y: backgroundFrame.maxY), size: CGSize(width: width, height: UIScreenPixel)))
        }

        transition.updateFrame(node: self.regularContentNode, frame: CGRect(origin: CGPoint(), size: CGSize(width: width, height: resolvedHeight)))
        
        transition.updateFrameAdditive(node: self.buttonsContainerNode, frame: CGRect(origin: CGPoint(x: 0.0, y: apparentBackgroundHeight - backgroundHeight), size: CGSize(width: width, height: 1000.0)))
        
        navigationTransition.updateAlpha(node: self.buttonsContainerNode, alpha: backgroundBannerAlpha)
        
        let bannerInset: CGFloat = 3.0
        // Patchgram Liquid Glass concept note: the banner must keep its stock geometry (ending at the
        // apparent header height) — it is layered ABOVE the scroll content, so any attempt to extend
        // the cover to the full screen from here hides the cards. The full-bleed continuation is the
        // screen node's own background colour, which matches the colour this cover fades into.
        let bannerFrame = CGRect(origin: CGPoint(x: -bannerInset, y: -2000.0 + apparentBackgroundHeight), size: CGSize(width: width + bannerInset * 2.0, height: 2000.0))

        if additive {
            transition.updateFrameAdditive(view: self.backgroundBannerView, frame: bannerFrame)
        } else {
            transition.updateFrame(view: self.backgroundBannerView, frame: bannerFrame)
        }
                        
        let backgroundCoverSize = self.backgroundCover.update(
            transition: ComponentTransition(transition),
            component: AnyComponent(PeerInfoCoverComponent(
                context: self.context,
                subject: backgroundCoverSubject,
                files: [:],
                isDark: presentationData.theme.overallDarkAppearance,
                avatarCenter: apparentAvatarFrame.center.offsetBy(dx: bannerInset, dy: 0.0),
                avatarSize: apparentAvatarFrame.size,
                avatarScale: avatarScale,
                defaultHeight: backgroundDefaultHeight,
                usesProfileGradient: true,
                gradientCenter: CGPoint(x: 0.5, y: buttonKeys.isEmpty ? 0.5 : 0.45),
                avatarTransitionFraction: max(0.0, min(1.0, titleCollapseFraction + transitionFraction * 2.0)),
                patternTransitionFraction: buttonsTransitionFraction * backgroundTransitionFraction
            )),
            environment: {},
            containerSize: CGSize(width: width + bannerInset * 2.0, height: apparentBackgroundHeight + bannerInset)
        )
        if let backgroundCoverView = self.backgroundCover.view as? PeerInfoCoverComponent.View {
            if backgroundCoverView.superview == nil {
                self.backgroundBannerView.addSubview(backgroundCoverView)
            }
            if additive {
                transition.updateFrameAdditive(view: backgroundCoverView, frame: CGRect(origin: CGPoint(x: -bannerInset, y: bannerFrame.height - backgroundCoverSize.height), size: backgroundCoverSize))
            } else {
                transition.updateFrame(view: backgroundCoverView, frame: CGRect(origin: CGPoint(x: -bannerInset, y: bannerFrame.height - backgroundCoverSize.height), size: backgroundCoverSize))
            }
            if backgroundCoverAnimateIn {
                if !self.isAvatarExpanded {
                    backgroundCoverView.willAnimateIn()
                    Queue.mainQueue().after(0.2) {
                        backgroundCoverView.animateIn()
                    }
                }
                Queue.mainQueue().after(0.5) {
                    self.invokeDisplayGiftInfo()
                }
            }
        }
        
        if let profileGiftsContext, let peer, !PatchgramRuntime.disablePaidVisualsGifts {
            let giftsCoverSize = self.giftsCover.update(
                transition: ComponentTransition(transition),
                component: AnyComponent(PeerInfoGiftsCoverComponent(
                    context: self.context,
                    peerId: peer.id,
                    giftsContext: profileGiftsContext,
                    hasBackground: hasBackground,
                    avatarCenter: apparentAvatarFrame.center,
                    avatarSize: apparentAvatarFrame.size,
                    defaultHeight: backgroundDefaultHeight,
                    avatarTransitionFraction: max(0.0, min(1.0, titleCollapseFraction + transitionFraction * 2.0)),
                    statusBarHeight: statusBarHeight,
                    topLeftButtonsSize: CGSize(width: (self.isSettings ? 57.0 : 47.0), height: 46.0),
                    topRightButtonsSize: CGSize(width: 76.0 + (self.isMyProfile ? 38.0 : 0.0), height: 46.0),
                    titleWidth: max(140.0, titleFrame.width) + 42.0,
                    titleCenterX: hasStrip ? titleFrame.midX : nil,
                    sideInsets: sideInsets,
                    bottomHeight: !buttonKeys.isEmpty ? 81.0 : 30.0,
                    action: { [weak self] gift in
                        guard let self, case let .unique(gift) = gift.gift else {
                            return
                        }
                        self.openUniqueGift?(self.view, gift.slug)
                    }
                )),
                environment: {},
                containerSize: CGSize(width: width, height: apparentBackgroundHeight)
            )
            if let giftsCoverView = self.giftsCover.view as? PeerInfoGiftsCoverComponent.View {
                if giftsCoverView.superview == nil {
                    self.view.insertSubview(giftsCoverView, aboveSubview: self.backgroundBannerView)
                }
                if additive {
                    transition.updateFrameAdditive(view: giftsCoverView, frame: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: giftsCoverSize))
                } else {
                    transition.updateFrame(view: giftsCoverView, frame: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: giftsCoverSize))
                }
                // The expanded photo is drawn over the cover, so its pinned gifts are hidden with it.
                // Left at full alpha they stayed invisible but still won the hit test, and a tap on the
                // photo where a gift used to sit opened that gift.
                let giftsCoverHidden = self.isAvatarExpanded
                if giftsCoverHidden != self.giftsCoverHiddenByExpandedAvatar {
                    self.giftsCoverHiddenByExpandedAvatar = giftsCoverHidden
                    transition.updateAlpha(layer: giftsCoverView.layer, alpha: giftsCoverHidden ? 0.0 : backgroundBannerAlpha)
                } else {
                    navigationTransition.updateAlpha(layer: giftsCoverView.layer, alpha: giftsCoverHidden ? 0.0 : backgroundBannerAlpha)
                }
                if backgroundCoverAnimateIn {
                    if !self.isAvatarExpanded {
                        giftsCoverView.willAnimateIn()
                        Queue.mainQueue().after(0.2) {
                            giftsCoverView.animateIn()
                        }
                    }
                }
            }
        }
        
        let edgeEffectHeight: CGFloat = 60.0
        var edgeEffectFrame = CGRect(origin: CGPoint(x: 0.0, y: -50.0), size: CGSize(width: backgroundFrame.width, height: navigationHeight + 18.0 + 50.0))
        if self.customNavigationContentNode != nil {
            // A pane's search bar stands in for the tabs, and the pane starts right below it, at `navigationHeight`:
            // the edge effect ends there rather than covering the hidden tabs, which would fade the first result.
            edgeEffectFrame.size.height = navigationHeight + 50.0
        } else {
            edgeEffectFrame.origin.y += floorToScreenPixels(realAreaExpansionFraction * 50.0)
        }
        
        if additive {
            transition.updateFrameAdditive(layer: self.headerEdgeEffectView.layer, frame: edgeEffectFrame)
        } else {
            transition.updateFrame(view: self.headerEdgeEffectView, frame: edgeEffectFrame)
        }
        
        // Not while 12.0's flying-header transition (Old Design's push/pop) owns the header: it lays the
        // header out with `contentOffset: 0, paneContainerY: 0`, which reads as "the panes have pinned
        // under the navigation bar", so the fraction saturates at 1.0 and every info section would be
        // faded to nothing for the length of the swipe. 12.0 has no fade under the header at all, so
        // there the placeholder offsets were harmless. The separator above guards the same way.
        if !isSettings && self.navigationTransition == nil {
            self.updateUnderHeaderContentsAlpha?(1.0 - realAreaExpansionFraction, transition)
        }
        
        // Concept: tint the collapsed-state top blur with a darkened cover colour — same hue as the
        // sheet (no alien dark band), but enough contrast that scrolled content doesn't bleed into
        // the white navigation title.
        let edgeEffectContentColor = conceptCoverBackdropColor.flatMap { $0.mixedWith(.black, alpha: 0.35) } ?? presentationData.theme.list.plainBackgroundColor
        self.headerEdgeEffectView.update(content: edgeEffectContentColor, blur: true, rect: edgeEffectFrame, edge: .top, edgeSize: edgeEffectHeight, transition: ComponentTransition(transition))
        
        navigationTransition.updateAlpha(layer: self.headerEdgeEffectView.layer, alpha: state.isEditing ? 0.0 : 1.0)
        
        if !state.isEditing {
            if !isSettings && !isMyProfile {
                if self.isAvatarExpanded {
                    resolvedHeight -= currentSavedMusic != nil ? 20.0 : 21.0
                } else {
                    resolvedHeight += 79.0
                    
                    if !actionButtonKeys.isEmpty {
                        resolvedHeight += 64.0
                    }
                }
            } else {
                if self.isAvatarExpanded {
                    resolvedHeight -= currentSavedMusic != nil ? 20.0 : 21.0
                }
            }
        }
        
        var expandedBalanceFrame: CGRect?
        var sharedBalanceSize: CGSize?
        if let currentWalletBalance {
            let balance = self.walletBalance ?? {
                let componentView = ComponentView<Empty>()
                self.walletBalance = componentView
                return componentView
            }()
            let formattedBalance = formatTonAmountText(currentWalletBalance, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: 2)
            let decimalSeparator = presentationData.dateTimeFormat.decimalSeparator
            let isOverlay = self.isAvatarExpanded || hasBackground
            let primaryColor = hasPatchgramProfileAppearance && !self.isAvatarExpanded ? presentationData.theme.list.itemPrimaryTextColor : (isOverlay ? UIColor.white : presentationData.theme.list.itemPrimaryTextColor)
            let isColoredBackground = hasBackground && !self.isAvatarExpanded
            let iconColor: UIColor
            if isColoredBackground {
                iconColor = UIColor(white: 1.0, alpha: 0.3)
            } else if isOverlay {
                iconColor = navigationContentsSecondaryColor.mixedWith(.white, alpha: 0.45)
            } else {
                iconColor = presentationData.theme.list.itemAccentColor
            }
            let balanceTitle = presentationData.strings.Wallet_Send_Balance("").string.trimmingCharacters(in: .whitespacesAndNewlines)
            // Shrink unusually long amounts/localizations to fit the profile band.
            let maximumBalanceWidth = max(1.0, sharesMusicBalanceRow ? (backgroundFrame.width - stripLeft - stripRight) * 0.4 : width - stripLeft - stripRight - 32.0)
            let titleWidth = (balanceTitle as NSString).size(withAttributes: [.font: Font.regular(12.0)]).width
            let amountWidth = (formattedBalance as NSString).size(withAttributes: [.font: Font.semibold(12.0)]).width
            let textScale = min(1.0, max(1.0, maximumBalanceWidth - 52.0) / max(1.0, titleWidth + amountWidth))
            let amountText = tonAmountAttributedString(formattedBalance, integralFont: Font.semibold(12.0 * textScale), fractionalFont: Font.semibold(9.0 * textScale), color: primaryColor, decimalSeparator: decimalSeparator)
            let balanceSize = balance.update(
                transition: .immediate,
                component: AnyComponent(PlainButtonComponent(
                    content: AnyComponent(HStack([
                        AnyComponentWithIdentity(
                            id: "title",
                            component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: balanceTitle, font: Font.regular(12.0 * textScale), textColor: primaryColor))))
                        ),
                        AnyComponentWithIdentity(
                            id: self.isAvatarExpanded ? "iconCutout" : "iconWithStar",
                            component: self.isAvatarExpanded ? AnyComponent(Image(image: self.walletBalanceCutoutIcon(color: iconColor), size: CGSize(width: 14.0, height: 14.0), contentMode: .center)) : AnyComponent(ZStack([
                                AnyComponentWithIdentity(
                                    id: "base",
                                    component: AnyComponent(BundleIconComponent(name: "Wallet/TopGram", tintColor: iconColor, maxSize: CGSize(width: 14.0, height: 14.0)))
                                ),
                                AnyComponentWithIdentity(
                                    id: "star",
                                    component: AnyComponent(BundleIconComponent(name: "Wallet/TransactionGramHighlight", tintColor: .white, maxSize: CGSize(width: 14.0, height: 14.0)))
                                )
                            ]))
                        ),
                        AnyComponentWithIdentity(
                            id: "amount",
                            component: AnyComponent(MultilineTextComponent(text: .plain(amountText)))
                        ),
                        AnyComponentWithIdentity(
                            id: "arrow",
                            component: AnyComponent(BundleIconComponent(name: "Item List/InlineTextRightArrow", tintColor: primaryColor))
                        )
                    ], spacing: 4.0)),
                    // New Design draws the pill in the header buttons' glass; Old Design keeps its fill. The two sit in a
                    // stack under their own ids: the profile's design can change while this header is alive, and a
                    // component view traps when its component's type changes.
                    background: AnyComponent(ZStack([
                        usesConceptMusicBubble ? AnyComponentWithIdentity(
                            id: "glass",
                            component: AnyComponent(PeerInfoHeaderGlassPillBackground(isDark: primaryColor.lightness > 0.5))
                        ) : AnyComponentWithIdentity(
                            id: "fill",
                            component: AnyComponent(RoundedRectangle(color: contentButtonBackgroundColor, cornerRadius: sharesMusicBalanceRow ? musicHeight * 0.5 : 10.0))
                        )
                    ])),
                    minSize: CGSize(width: 0.0, height: sharesMusicBalanceRow ? musicHeight : 20.0),
                    contentInsets: UIEdgeInsets(top: 1.0, left: 8.0, bottom: 1.0, right: 8.0),
                    action: { [weak self] in
                        self?.openWallet?()
                    },
                    // Glass under a dimmed or rasterized press goes black: keep only the scale.
                    animateAlpha: !usesConceptMusicBubble,
                    rasterizeOnScaleAnimation: !usesConceptMusicBubble
                )),
                environment: {},
                containerSize: CGSize(width: maximumBalanceWidth, height: sharesMusicBalanceRow ? musicHeight : 20.0)
            )
            var balanceFrame: CGRect
            if sharesMusicBalanceRow {
                sharedBalanceSize = balanceSize
                balanceFrame = CGRect(x: width - stripRight - balanceSize.width, y: apparentBackgroundHeight - musicHeight - musicBottomSpacing, width: balanceSize.width, height: balanceSize.height)
            } else if hasConceptMediaRow {
                balanceFrame = PeerInfoHeaderLayout.balanceFrame(size: balanceSize, statusBottom: max(subtitleFrame.maxY, usernameFrame.maxY) + titleOffset, band: CGRect(x: stripLeft, y: 0.0, width: width - stripLeft - stripRight, height: 0.0))
            } else if expandedBalanceRow {
                balanceFrame = PeerInfoHeaderLayout.balanceFrame(size: balanceSize, statusBottom: max(subtitleFrame.maxY, usernameFrame.maxY) + titleOffset, band: CGRect(x: stripLeft, y: 0.0, width: width - stripLeft - stripRight, height: 0.0))
                expandedBalanceFrame = balanceFrame
            } else if self.isAvatarExpanded {
                let lastRowFrame = usernameFrame.maxY > subtitleFrame.maxY ? usernameFrame : subtitleFrame
                balanceFrame = CGRect(origin: CGPoint(
                    x: width - stripRight - 16.0 - balanceSize.width,
                    y: floor(lastRowFrame.midY + titleOffset - balanceSize.height * 0.5)
                ), size: balanceSize)
            } else {
                balanceFrame = CGRect(origin: CGPoint(
                    x: stripLeft + floor((width - stripLeft - stripRight - balanceSize.width) * 0.5),
                    y: max(subtitleFrame.maxY, usernameFrame.maxY) + titleOffset + 8.0
                ), size: balanceSize)
            }
            if self.navigationTransition != nil && !sharesMusicBalanceRow {
                // The header shrinks into the chat's navigation bar during the push and the swipe
                // back; the pill rides its bottom edge, as the music row does, instead of staying
                // behind over the chat.
                balanceFrame.origin.y += apparentBackgroundHeight - backgroundHeight
            }
            if let balanceView = balance.view {
                balanceView.isAccessibilityElement = true
                balanceView.accessibilityLabel = presentationData.strings.Wallet_Send_Balance(formattedBalance).string
                balanceView.accessibilityTraits = .button
                if balanceView.superview == nil {
                    // Newly loaded balance fades in at its final position.
                    ContainedViewLayoutTransition.immediate.updateFrame(view: balanceView, frame: balanceFrame)
                    self.regularContentNode.view.addSubview(balanceView)
                    if transition.isAnimated {
                        balanceView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    }
                } else if additive && !sharesMusicBalanceRow {
                    transition.updateFrameAdditiveToCenter(view: balanceView, frame: balanceFrame)
                } else if !sharesMusicBalanceRow {
                    transition.updateFrame(view: balanceView, frame: balanceFrame)
                }
                if self.navigationTransition != nil {
                    // Driven by the finger, so the plain transition: the fixed 0.2s one lags a swipe.
                    transition.updateAlpha(layer: balanceView.layer, alpha: 1.0 - transitionFraction)
                } else {
                    ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeInOut).updateAlpha(layer: balanceView.layer, alpha: backgroundBannerAlpha * (1.0 - titleCollapseFraction))
                }
            }
        }

        let fullMusicBandWidth = max(1.0, backgroundFrame.width - stripLeft - stripRight)
        let musicBandWidth = max(1.0, fullMusicBandWidth - (sharedBalanceSize.map { $0.width + PeerInfoHeaderLayout.rowSpacing } ?? 0.0))
        if let currentSavedMusic {
            var musicTransition = transition
            var artist = presentationData.strings.MediaPlayer_UnknownArtist
            var track: String?
            for attribute in currentSavedMusic.attributes {
                if case let  .Audio(_, _, title, performer, _) = attribute {
                    artist = performer ?? artist
                    track = title
                    break
                }
            }
            if track == nil {
                if let fileName = currentSavedMusic.fileName {
                    track = fileName
                } else {
                    track = presentationData.strings.MediaPlayer_UnknownTrack
                }
            }

            let displaysMusicOverlay = hasBackground || self.isAvatarExpanded || usesConceptMusicBubble
            if displaysMusicOverlay && !usesConceptMusicBubble {
                if self.musicBackground == nil {
                    musicTransition = .immediate
                }
                let musicBackground = self.musicBackground ?? {
                    let musicBackground = UIView()
                    musicBackground.backgroundColor = .white
                    self.buttonsMaskView.addSubview(musicBackground)
                    self.musicBackground = musicBackground
                    if transition.isAnimated {
                        musicBackground.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    }
                    return musicBackground
                }()
                musicBackground.layer.cornerRadius = usesConceptMusicBubble ? musicHeight * 0.5 : 0.0
                musicBackground.layer.cornerCurve = .continuous
                musicBackground.layer.masksToBounds = usesConceptMusicBubble
                
                if let _ = self.navigationTransition {
                    transition.updateAlpha(layer: musicBackground.layer, alpha: 1.0 - transitionFraction)
                } else {
                    musicTransition.updateAlpha(layer: musicBackground.layer, alpha: 1.0)
                }
            } else if let musicBackground = self.musicBackground {
                self.musicBackground = nil
                if transition.isAnimated {
                    musicBackground.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { _ in
                        musicBackground.removeFromSuperview()
                    })
                } else {
                    musicBackground.removeFromSuperview()
                }
            }
            
            let music = self.music ?? {
                let componentView = ComponentView<Empty>()
                self.music = componentView
                return componentView
            }()
            
            let musicString = NSMutableAttributedString()
            let isOverlay = displaysMusicOverlay
            let musicPrimaryColor: UIColor
            let musicSecondaryColor: UIColor
            if self.isAvatarExpanded {
                musicPrimaryColor = navigationContentsPrimaryColor
                musicSecondaryColor = navigationContentsSecondaryColor
            } else if usesConceptMusicBubble {
                // Match the balance pill: a concept pill alone is not a colored profile cover.
                musicPrimaryColor = hasPatchgramProfileAppearance || !hasBackground ? presentationData.theme.list.itemPrimaryTextColor : .white
                musicSecondaryColor = musicPrimaryColor.withAlphaComponent(0.7)
            } else if isOverlay && !hasPatchgramProfileAppearance {
                musicPrimaryColor = .white
                musicSecondaryColor = UIColor.white.withAlphaComponent(0.7)
            } else {
                musicPrimaryColor = presentationData.theme.list.itemAccentColor
                musicSecondaryColor = presentationData.theme.list.itemSecondaryTextColor
            }
            musicString.append(NSAttributedString(string: track ?? "", font: Font.semibold(12.0), textColor: musicPrimaryColor))
            musicString.append(NSAttributedString(string: " - \(artist)", font: Font.regular(12.0), textColor: musicSecondaryColor))

            let musicContentInsets = usesConceptMusicBubble ? UIEdgeInsets(top: 0.0, left: 12.0, bottom: 0.0, right: 12.0) : UIEdgeInsets()
            
            let musicSize = music.update(
                transition: .immediate,
                component: AnyComponent(
                    PlainButtonComponent(
                        content: AnyComponent(
                            HStack([
                                AnyComponentWithIdentity(
                                    id: "icon",
                                    component: AnyComponent(BundleIconComponent(name: "Media Editor/SmallAudio", tintColor: musicPrimaryColor))
                                ),
                                AnyComponentWithIdentity(
                                    id: "label",
                                    component: AnyComponent(MarqueeComponent(attributedText: musicString, maxWidth: max(1.0, musicBandWidth - 96.0)))
                                ),
                                AnyComponentWithIdentity(
                                    id: "arrow",
                                    component: AnyComponent(BundleIconComponent(name: "Item List/InlineTextRightArrow", tintColor: musicSecondaryColor))
                                )
                            ], spacing: 4.0)
                        ),
                        background: usesConceptMusicBubble ? AnyComponent(PeerInfoHeaderGlassPillBackground(isDark: musicPrimaryColor.lightness > 0.5)) : nil,
                        minSize: CGSize(width: usesConceptMusicBubble ? 0.0 : musicBandWidth, height: musicHeight),
                        contentInsets: musicContentInsets,
                        action: { [weak self] in
                            self?.displaySavedMusic?()
                        },
                        // Glass under a dimmed or rasterized press goes black: keep only the scale.
                        animateAlpha: !usesConceptMusicBubble,
                        rasterizeOnScaleAnimation: !usesConceptMusicBubble,
                        // Its shown text; nothing while the track's title is still loading.
                        accessibility: ComponentAccessibility(label: musicString.string.trimmingCharacters(in: .whitespacesAndNewlines), isHidden: musicString.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    )
                ),
                environment: {},
                containerSize: CGSize(width: musicBandWidth, height: musicHeight)
            )
            let musicX = usesConceptMusicBubble ? floorToScreenPixels((fullMusicBandWidth - musicSize.width) * 0.5) : 0.0
            var musicFrame = CGRect(origin: CGPoint(x: stripLeft + musicX, y: (apparentBackgroundHeight - backgroundHeight) + backgroundHeight - musicHeight - musicBottomSpacing - (displaysMusicOverlay ? 0.0 : 4.0)), size: musicSize)

            if usesConceptMusicBubble {
                musicFrame.origin.y = max(subtitleFrame.maxY, usernameFrame.maxY) + titleOffset + PeerInfoHeaderLayout.rowSpacing
            } else if let expandedBalanceFrame, buttonKeys.isEmpty && actionButtonKeys.isEmpty {
                musicFrame.origin.y = PeerInfoHeaderLayout.musicOrigin(balanceFrame: expandedBalanceFrame)
            }

            if let sharedBalanceSize, let balanceView = self.walletBalance?.view {
                let frames = PeerInfoHeaderLayout.sharedMusicBalanceFrames(musicSize: musicSize, balanceSize: sharedBalanceSize, band: CGRect(x: stripLeft, y: 0.0, width: fullMusicBandWidth, height: 0.0), originY: musicFrame.minY)
                musicFrame = frames.music
                let frame = frames.balance
                if additive {
                    musicTransition.updateFrameAdditiveToCenter(view: balanceView, frame: frame)
                } else {
                    musicTransition.updateFrame(view: balanceView, frame: frame)
                }
            }

            if let musicBackground = self.musicBackground {
                let musicBackgroundFrame = CGRect(
                    origin: CGPoint(x: musicFrame.minX, y: musicFrame.minY - (apparentBackgroundHeight - backgroundHeight) - buttonRightOrigin.y),
                    size: musicFrame.size
                )
                musicTransition.updateFrame(view: musicBackground, frame: musicBackgroundFrame)
            }

            if let musicGlassView = self.musicGlassView {
                self.musicGlassView = nil
                musicGlassView.removeFromSuperview()
            }
            if let musicView = music.view {
                self.regularContentNode.accessibilityTrailingView = musicView
                if musicView.superview == nil {
                    self.regularContentNode.view.addSubview(musicView)
                    if transition.isAnimated {
                        musicView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    }
                }
                if additive {
                    musicTransition.updateFrameAdditiveToCenter(view: musicView, frame: musicFrame)
                } else {
                    musicTransition.updateFrame(view: musicView, frame: musicFrame)
                }

                if usesConceptMusicBubble {
                    ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeInOut).updateAlpha(layer: musicView.layer, alpha: backgroundBannerAlpha * (1.0 - titleCollapseFraction))
                } else if let _ = self.navigationTransition {
                    transition.updateAlpha(layer: musicView.layer, alpha: 1.0 - transitionFraction)
                } else {
                    ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeInOut).updateAlpha(layer: musicView.layer, alpha: backgroundBannerAlpha)
                }
            }
        } else {
            if let musicBackground = self.musicBackground {
                self.musicBackground = nil
                if transition.isAnimated {
                    musicBackground.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { _ in
                        musicBackground.removeFromSuperview()
                    })
                } else {
                    musicBackground.removeFromSuperview()
                }
            }
            if let music = self.music {
                self.music = nil
                if transition.isAnimated {
                    music.view?.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { _ in
                        music.view?.removeFromSuperview()
                    })
                } else {
                    music.view?.removeFromSuperview()
                }
            }
            if let musicGlassView = self.musicGlassView {
                self.musicGlassView = nil
                musicGlassView.removeFromSuperview()
            }
        }

        if currentWalletBalance == nil, let balance = self.walletBalance {
            self.walletBalance = nil
            balance.view?.isUserInteractionEnabled = false
            if transition.isAnimated {
                balance.view?.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { _ in
                    balance.view?.removeFromSuperview()
                })
            } else {
                balance.view?.removeFromSuperview()
            }
        }

        if isFirstTime {
            self.updateAvatarMask(transition: .immediate)
        }
        
        return resolvedHeight
    }
    
    private func buttonPressed(_ buttonNode: PeerInfoHeaderButtonNode, gesture: ContextGesture?) {
        self.performButtonAction?(buttonNode.key, buttonNode, gesture)
    }
    
    private func actionButtonPressed(_ buttonNode: PeerInfoHeaderActionButtonNode, gesture: ContextGesture?) {
        self.performButtonAction?(buttonNode.key, nil, gesture)
    }
    
    private func walletBalanceCutoutIcon(color: UIColor) -> UIImage? {
        if let current = self.walletBalanceCutoutIcon, current.color == color {
            return current.image
        }
        guard let base = UIImage(bundleImageName: "Wallet/TopGram"), let highlight = UIImage(bundleImageName: "Wallet/TransactionGramHighlight") else {
            return nil
        }
        let maxSize = CGSize(width: 14.0, height: 14.0)
        let size = base.size.aspectFitted(maxSize)
        let highlightSize = highlight.size.aspectFitted(maxSize)
        guard let image = generateImage(size, rotatedContext: { size, context in
            context.clear(CGRect(origin: .zero, size: size))
            UIGraphicsPushContext(context)
            generateTintedImage(image: base, color: color)?.draw(in: CGRect(origin: .zero, size: size))
            highlight.draw(in: CGRect(origin: CGPoint(x: (size.width - highlightSize.width) * 0.5, y: (size.height - highlightSize.height) * 0.5), size: highlightSize), blendMode: .destinationOut, alpha: 1.0)
            UIGraphicsPopContext()
        }) else {
            return nil
        }
        self.walletBalanceCutoutIcon = (color, image)
        return image
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        var result = super.point(inside: point, with: event)
        for stripView in [self.music?.view, self.walletBalance?.view].compactMap({ $0 }) {
            if stripView.alpha > 0.0, stripView.bounds.contains(self.view.convert(point, to: stripView)) {
                result = true
            }
        }
        return result
    }
    
    // MARK: Title row scrolling

    /// Where the pane container's top edge sits in the header's own coordinates, recorded each
    /// layout pass. Below it the screen belongs to the pane, whatever the header's frame says.
    private var paneContainerTopEdge: CGFloat?

    private var titleRowCanScroll: Bool {
        return self.titleRowMaxOffset > 0.5 || self.titleRowMinOffset < -0.5
    }

    /// Records how far each side of the row sticks out past the screen and keeps the current
    /// offset inside those bounds. Called from the layout pass, the only place the widths are
    /// known. With the avatar expanded the title sits in the corner and the row must stay put.
    private func updateTitleRowScrollBounds(maxOffset: CGFloat, minOffset: CGFloat) {
        self.titleRowMaxOffset = self.isAvatarExpanded ? 0.0 : max(0.0, maxOffset)
        self.titleRowMinOffset = self.isAvatarExpanded ? 0.0 : min(0.0, minOffset)

        if !self.titleRowCanScroll {
            if self.titleRowOffset != 0.0 {
                self.titleRowOffset = 0.0
                self.applyTitleRowOffset()
            }
            self.stopTitleRowMarquee()
            self.titleRowUserInteracted = false
            self.updateTitleRowEdgeFade()
            self.titleRowPanRecognizer?.isEnabled = false
            return
        }
        self.updateTitleRowEdgeFade()

        if let recognizer = self.titleRowPanRecognizer {
            recognizer.isEnabled = true
        } else {
            // On the header itself rather than on the clipping node, which is untouchable. The
            // delegate below is what keeps this off the avatar and off the vertical scroll.
            let recognizer = PatchgramTitleRowPanRecognizer(target: self, action: #selector(self.titleRowPanGesture(_:)))
            recognizer.delegate = self.wrappedGestureRecognizerDelegate
            self.view.addGestureRecognizer(recognizer)
            self.titleRowPanRecognizer = recognizer
            // A horizontal drag on a row that scrolls belongs to the row: without this the navigation's back swipe took
            // it first and the whole screen slid instead of the name. A swipe from the screen's left edge still goes back.
            self.view.interactiveTransitionGestureRecognizerTest = { [weak self] point in
                guard let self, self.titleRowCanScroll, !self.isAvatarExpanded else {
                    return false
                }
                return self.titleRowTouchBand.contains(point)
            }
        }

        let clamped = max(self.titleRowMinOffset, min(self.titleRowMaxOffset, self.titleRowOffset))
        if clamped != self.titleRowOffset {
            self.titleRowOffset = clamped
            self.applyTitleRowOffset()
        }
        self.startTitleRowMarqueeIfNeeded()
    }

    private func stopTitleRowMarquee() {
        self.titleNodeContainer.layer.removeAnimation(forKey: "patchgramTitleRowMarquee")
    }

    /// The introduction drift: rest on the name, glide to one end, come back, rest, glide to the
    /// other. It only exists while the row overflows, and only until the user touches the row —
    /// after a manual drag it never speaks again (`titleRowUserInteracted`). Idempotent per
    /// layout pass: an already-running animation is left alone rather than restarted.
    private func startTitleRowMarqueeIfNeeded() {
        guard !self.titleRowUserInteracted, self.titleRowCanScroll, !self.isAvatarExpanded else {
            return
        }
        guard self.titleNodeContainer.layer.animation(forKey: "patchgramTitleRowMarquee") == nil else {
            return
        }
        guard self.titleRowOffset == 0.0 else {
            return
        }

        let restDwell: Double = 2.2
        let endDwell: Double = 1.1
        let speed: Double = 26.0

        var values: [CGFloat] = [0.0]
        var segments: [Double] = []
        // One out-and-back leg per side that actually overflows; a fitted side gets no leg at
        // all, so a one-sided set only ever drifts the direction that has something to show.
        func appendLeg(to target: CGFloat) {
            guard abs(target) > 1.0 else {
                return
            }
            values.append(values[values.count - 1]); segments.append(restDwell)
            values.append(target); segments.append(Double(abs(target)) / speed)
            values.append(target); segments.append(endDwell)
            values.append(0.0); segments.append(Double(abs(target)) / speed)
        }
        // Trailing badges first — sets are usually right-heavy.
        appendLeg(to: self.titleRowMinOffset)
        appendLeg(to: self.titleRowMaxOffset)
        guard segments.count > 0 else {
            return
        }
        // Close with one more rest on the name so the loop breathes before repeating.
        values.append(0.0); segments.append(restDwell)

        let total = segments.reduce(0.0, +)
        var keyTimes: [NSNumber] = [0.0]
        var elapsed: Double = 0.0
        for segment in segments {
            elapsed += segment
            keyTimes.append(NSNumber(value: elapsed / total))
        }

        let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
        animation.values = values.map { $0 as NSNumber }
        animation.keyTimes = keyTimes
        animation.duration = total
        animation.repeatCount = .infinity
        animation.calculationMode = .linear
        animation.timingFunctions = segments.map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
        self.titleNodeContainer.layer.add(animation, forKey: "patchgramTitleRowMarquee")
    }

    private func applyTitleRowOffset() {
        self.titleNodeContainer.layer.transform = CATransform3DMakeTranslation(self.titleRowOffset, 0.0, 0.0)
    }

    /// Fades the row out towards the screen edges instead of cutting it off mid-badge, so an
    /// overflowing row reads as "there is more over there" rather than as a clipped mistake.
    private func updateTitleRowEdgeFade() {
        guard self.titleRowCanScroll else {
            self.titleRowClippingNode.layer.mask = nil
            return
        }
        let bounds = self.titleRowClippingNode.bounds
        guard bounds.width > 1.0 else {
            return
        }
        let gradient: CAGradientLayer
        if let current = self.titleRowClippingNode.layer.mask as? CAGradientLayer {
            gradient = current
        } else {
            gradient = CAGradientLayer()
            gradient.startPoint = CGPoint(x: 0.0, y: 0.5)
            gradient.endPoint = CGPoint(x: 1.0, y: 0.5)
            gradient.colors = [
                UIColor.clear.cgColor,
                UIColor.white.cgColor,
                UIColor.white.cgColor,
                UIColor.clear.cgColor
            ]
            self.titleRowClippingNode.layer.mask = gradient
        }
        let fade = max(0.04, min(0.16, 28.0 / bounds.width))
        gradient.locations = [0.0, fade as NSNumber, (1.0 - fade) as NSNumber, 1.0]
        gradient.frame = bounds
    }

    /// The row band, in the header's own coordinates. `titleNodeRawContainer` is maintained every
    /// layout pass as the title's rect, and the band is it plus room for the badges above and
    /// below — anything outside belongs to the avatar or the rest of the header.
    private var titleRowTouchBand: CGRect {
        let titleRect = self.titleNodeRawContainer.frame
        guard titleRect.height > 0.0 else {
            return CGRect()
        }
        let band = CGRect(x: 0.0, y: titleRect.minY - 22.0, width: self.bounds.width, height: titleRect.height + 44.0)
        // Never claim past the pane. The band is measured from `titleNodeRawContainer`, which holds
        // the title's *unshifted* position, while collapsing moves the real title up into the
        // navigation bar — so once the profile is scrolled up the band stays parked where the title
        // used to be, which by then is inside the pane. Claiming there hands the header's own view
        // back for touches meant for the pane, and the row that lands on that strip goes dead: no
        // highlight, no context menu, nothing. Clipping keeps the claim wherever the header really
        // does own the screen, which is every state the row drag was built for.
        guard let paneTop = self.paneContainerTopEdge else {
            return band
        }
        return band.intersection(CGRect(x: 0.0, y: band.minY, width: self.bounds.width, height: max(0.0, paneTop - band.minY)))
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let recognizer = self.titleRowPanRecognizer, gestureRecognizer === recognizer else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        guard self.titleRowCanScroll, !self.isAvatarExpanded else {
            return false
        }
        guard self.titleRowTouchBand.contains(recognizer.location(in: self.view)) else {
            return false
        }
        // Direction is decided by the recogniser itself (it fails fast on vertical movement),
        // so there is nothing further to veto here.
        return true
    }

    @objc private func titleRowPanGesture(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            self.titleRowUserInteracted = true
            if let presentation = self.titleNodeContainer.layer.presentation() {
                let visibleOffset = presentation.transform.m41
                self.titleRowOffset = max(self.titleRowMinOffset, min(self.titleRowMaxOffset, visibleOffset))
            }
            self.stopTitleRowMarquee()
            self.applyTitleRowOffset()
            self.titleRowOffsetAtPanStart = self.titleRowOffset
        case .changed:
            let translation = recognizer.translation(in: self.view).x
            self.titleRowOffset = max(self.titleRowMinOffset, min(self.titleRowMaxOffset, self.titleRowOffsetAtPanStart + translation))
            self.applyTitleRowOffset()
        default:
            break
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let result = super.hitTest(point, with: event) else {
            return nil
        }
        
        if self.isSearching {
            if !result.isDescendant(of: self.searchBarContainer.view) && !result.isDescendant(of: self.searchContainer.view) {
                return self.view
            }
            
            return result
        }
        
        if let customNavigationContentNode = self.customNavigationContentNode {
            if let result = customNavigationContentNode.view.hitTest(self.view.convert(point, to: customNavigationContentNode.view), with: event) {
                return result
            }
        }
        
        let setByFrame = self.avatarListNode.listContainerNode.setByYouNode.view.convert(self.avatarListNode.listContainerNode.setByYouNode.bounds, to: self.view).insetBy(dx: -44.0, dy: 0.0)
        if self.avatarListNode.listContainerNode.setByYouNode.alpha > 0.0, setByFrame.contains(point) {
            return self.avatarListNode.listContainerNode.setByYouNode.view
        }
        
        if !(self.state?.isEditing ?? false) {
            switch self.currentCredibilityIcon {
            case .premium:
                let iconFrame = self.titleCredibilityIconView.convert(self.titleCredibilityIconView.bounds, to: self.view)
                let expandedIconFrame = self.titleExpandedCredibilityIconView.convert(self.titleExpandedCredibilityIconView.bounds, to: self.view)
                if expandedIconFrame.contains(point) && self.isAvatarExpanded {
                    return self.titleExpandedCredibilityIconView.hitTest(self.view.convert(point, to: self.titleExpandedCredibilityIconView), with: event)
                } else if iconFrame.contains(point) {
                    return self.titleCredibilityIconView.hitTest(self.view.convert(point, to: self.titleCredibilityIconView), with: event)
                }
            default:
                break
            }
            switch self.currentStatusIcon {
            case .emojiStatus:
                let iconFrame = self.titleStatusIconView.convert(self.titleStatusIconView.bounds, to: self.view)
                let expandedIconFrame = self.titleExpandedStatusIconView.convert(self.titleExpandedStatusIconView.bounds, to: self.view)
                if expandedIconFrame.contains(point) && self.isAvatarExpanded {
                    return self.titleExpandedStatusIconView.hitTest(self.view.convert(point, to: self.titleExpandedStatusIconView), with: event)
                } else if iconFrame.contains(point) {
                    return self.titleStatusIconView.hitTest(self.view.convert(point, to: self.titleStatusIconView), with: event)
                }
            default:
                break
            }
            switch self.currentVerifiedIcon {
            case .patchgramVerified, .patchgramCustomEmoji:
                let iconFrame = self.titleVerifiedIconView.convert(self.titleVerifiedIconView.bounds, to: self.view)
                let expandedIconFrame = self.titleExpandedVerifiedIconView.convert(self.titleExpandedVerifiedIconView.bounds, to: self.view)
                if expandedIconFrame.contains(point) && self.isAvatarExpanded {
                    return self.titleExpandedVerifiedIconView.hitTest(self.view.convert(point, to: self.titleExpandedVerifiedIconView), with: event)
                } else if iconFrame.contains(point) {
                    return self.titleVerifiedIconView.hitTest(self.view.convert(point, to: self.titleVerifiedIconView), with: event)
                }
            default:
                break
            }
            switch self.currentPatchgramIcon {
            case .patchgramVerified, .patchgramCustomEmoji:
                // Both strips are tappable, so a badge on either side of the name opens its own
                // description. The expanded pair only takes the touch while the avatar is open.
                for (regularView, expandedView) in [
                    (self.titleLeadingPatchgramIconView, self.titleExpandedLeadingPatchgramIconView),
                    (self.titlePatchgramIconView, self.titleExpandedPatchgramIconView)
                ] {
                    let expandedIconFrame = expandedView.convert(expandedView.bounds, to: self.view)
                    if expandedIconFrame.contains(point) && self.isAvatarExpanded {
                        if let result = expandedView.hitTest(self.view.convert(point, to: expandedView), with: event) {
                            return result
                        }
                    }
                    let iconFrame = regularView.convert(regularView.bounds, to: self.view)
                    if iconFrame.contains(point) {
                        if let result = regularView.hitTest(self.view.convert(point, to: regularView), with: event) {
                            return result
                        }
                    }
                }
            default:
                break
            }

            // Why the row drag needs a hit-test claim: the title sits on the fullscreen photo,
            // and the avatar list underneath runs its own pan for switching photos. Gesture
            // recognisers only receive touches whose hit view is theirs or a descendant — so if
            // the touch hits the photo, the pager's pan wins and the row pan never fires.
            // Claiming the band for the header's own view starves the pager of exactly these
            // touches and nothing else; vertical scrolling still works because the outer scroll
            // view is an ancestor of the header either way.
            if self.titleRowCanScroll, !self.isAvatarExpanded, self.titleRowTouchBand.contains(point) {
                return self.view
            }
        }
        
        if let subtitleBackgroundButton = self.subtitleBackgroundButton, subtitleBackgroundButton.view.convert(subtitleBackgroundButton.bounds, to: self.view).contains(point) {
            if let result = subtitleBackgroundButton.view.hitTest(self.view.convert(point, to: subtitleBackgroundButton.view), with: event) {
                return result
            }
        }
        
        if let subtitleBadgeView = self.subtitleBadgeView, let result = subtitleBadgeView.hitTest(self.view.convert(point, to: subtitleBadgeView), with: event) {
            return result
        }
        
        if let subtitleRatingView = self.subtitleRating?.view, let result = subtitleRatingView.hitTest(self.view.convert(point, to: subtitleRatingView), with: event) {
            return result
        }
        
        if PatchgramDesign.isLegacyDesignEnabled && result.isDescendant(of: self.navigationButtonContainer.view) {
            return result
        }

        if self.isSettings && self.buttonsContainerNode.alpha != 0.0 {
            if self.subtitleNodeRawContainer.bounds.contains(self.view.convert(point, to: self.subtitleNodeRawContainer.view)) {
                return self.subtitleNodeRawContainer.view
            }
        }
        
        if let result = self.buttonsContainerNode.view.hitTest(self.view.convert(point, to: self.buttonsContainerNode.view), with: event) {
            return result
        }
        
        if let giftsCoverView = self.giftsCover.view, giftsCoverView.alpha > 0.0, giftsCoverView.point(inside: self.view.convert(point, to: giftsCoverView), with: event) {
            return giftsCoverView
        }
        
        if let balanceView = self.walletBalance?.view, let result = balanceView.hitTest(self.view.convert(point, to: balanceView), with: event) {
            return result
        }

        if let musicView = self.music?.view, let result = musicView.hitTest(self.view.convert(point, to: musicView), with: event) {
            return result
        }

        if self.isAvatarExpanded && !self.avatarListNode.listContainerNode.isHidden {
            let avatarListPoint = self.view.convert(point, to: self.avatarListNode.listContainerNode.view)
            let avatarPagingFrame = CGRect(
                origin: .zero,
                size: CGSize(
                    width: self.avatarListNode.listContainerNode.bounds.width,
                    // The photo alone, not the name and buttons drawn over its bottom. A photo capped
                    // in a short container is shorter than it is wide, so the width no longer bounds it.
                    height: min(self.avatarListNode.listContainerNode.bounds.width, self.avatarListNode.listContainerNode.bounds.height, self.expandedAvatarPhotoHeight)
                )
            )
            if avatarPagingFrame.contains(avatarListPoint), let avatarResult = self.avatarListNode.listContainerNode.view.hitTest(avatarListPoint, with: event) {
                return avatarResult
            }
        }
        
        if result == self.view || result == self.regularContentNode.view || result == self.editingContentNode.view {
            return nil
        }
        
        return result
    }

    func updateIsAvatarExpanded(_ isAvatarExpanded: Bool, transition: ContainedViewLayoutTransition) {
        if self.isAvatarExpanded != isAvatarExpanded {
            self.isAvatarExpanded = isAvatarExpanded
            if isAvatarExpanded {
                self.avatarListNode.listContainerNode.selectFirstItem()
            }
            if case .animated = transition, !isAvatarExpanded {
                self.avatarListNode.animateAvatarCollapse(transition: transition)
            }
            
            self.updateAvatarMask(transition: transition)
        }
    }
    
    private func updateAvatarMask(transition: ContainedViewLayoutTransition) {
        guard let (width, statusBarHeight, deviceMetrics) = self.validLayout, deviceMetrics.hasDynamicIsland && statusBarHeight > 0.0 else {
            return
        }
        let maskScale: CGFloat = isAvatarExpanded ? width / 100.0 : 1.0
        transition.updateTransformScale(layer: self.avatarListNode.maskNode.layer, scale: maskScale)
        transition.updateTransformScale(layer: self.avatarListNode.bottomCoverNode.layer, scale: maskScale)
        transition.updateTransformScale(layer: self.avatarListNode.topCoverNode.layer, scale: maskScale)
        
        let maskAnchorPoint = CGPoint(x: 0.5, y: self.isAvatarExpanded ? 0.37 : 0.5)
        transition.updateAnchorPoint(layer: self.avatarListNode.maskNode.layer, anchorPoint: maskAnchorPoint)
    }
}
