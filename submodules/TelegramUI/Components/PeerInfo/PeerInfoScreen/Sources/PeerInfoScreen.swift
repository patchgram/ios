import Foundation
import UIKit
import ChatBlackHoleEffect
import Display
import AsyncDisplayKit
import TelegramCore
import SwiftSignalKit
import AccountContext
import WalletContext
import PeerWalletScreen
import WalletGiftStickerMediaComponent
import WalletSendScreen
import TelegramPresentationData
import TelegramUIPreferences
import PatchgramPreferences
import AvatarNode
import TelegramStringFormatting
import PhoneNumberFormat
import AppBundle
import PresentationDataUtils
import NotificationSoundSelectionUI
import OverlayStatusController
import PhotoResources
import PeerAvatarGalleryUI
import TelegramIntents
import PeerInfoUI
import SearchBarNode
import SearchUI
import ContextUI
import AlertComponent
import OpenInExternalAppUI
import SafariServices
import GalleryUI
import LegacyUI
import MapResourceToAvatarSizes
import LegacyComponents
import LocationResources
import LocationUI
import Geocoding
import TextFormat
import StatisticsUI
import StickerResources
import SettingsUI
import PatchgramSettingsUI
import ChatListUI
import CallListUI
import AccountUtils
import PassportUI
import DeviceAccess
import LegacyMediaPickerUI
import TelegramNotices
import SaveToCameraRoll
import PeerInfoUI
import ListMessageItem
import GalleryData
import ChatInterfaceState
import TelegramVoip
import InviteLinksUI
import UndoUI
import MediaResources
import HashtagSearchUI
import ActionSheetPeerItem
import TelegramCallsUI
import PeerInfoAvatarListNode
import PasswordSetupUI
import CalendarMessageScreen
import TooltipUI
import QrCode
import QrCodeUI
import TranslateUI
import ChatPresentationInterfaceState
import CreateExternalMediaStreamScreen
import PaymentMethodUI
import PremiumUI
import InstantPageCache
import EmojiStatusSelectionComponent
import AnimationCache
import MultiAnimationRenderer
import EntityKeyboard
import AvatarNode
import ComponentFlow
import EmojiStatusComponent
import ChatTitleView
import ForumCreateTopicScreen
import NotificationExceptionsScreen
import ChatTimerScreen
import NotificationPeerExceptionController
import StickerPackPreviewUI
import ChatListHeaderComponent
import ChatControllerInteraction
import StorageUsageScreen
import AvatarEditorScreen
import SendInviteLinkScreen
import PeerInfoVisualMediaPaneNode
import PeerInfoStoryGridScreen
import StoryContainerScreen
import ChatAvatarNavigationNode
import PeerReportScreen
import WebUI
import ShareWithPeersScreen
import ItemListPeerItem
import PeerNameColorScreen
import PeerAllowedReactionsScreen
import ChatMessageSelectionInputPanelNode
import ChatHistorySearchContainerNode
import PeerInfoPaneNode
import MediaPickerUI
import AttachmentUI
import BoostLevelIconComponent
import PeerInfoChatPaneNode
import PeerInfoChatListPaneNode
import PeerNameColorItem
import PeerSelectionScreen
import UIKitRuntimeUtils
import OldChannelsController
import UrlHandling
import VerifyAlertController
import GiftViewScreen
import PeerMessagesMediaPlaylist
import EdgeEffect
import Pasteboard
import AccountPeerContextItem
import UrlWhitelist
import SideColumnLayout
import NavigationBarNode
import NavigationExpansionTransition
import QrStudioScreen
import PatchgramLegacyUI
import PatchgramPeerInfoUI
import StoryPosterScreen
import PeerInfoData
import PeerInfoPanes
import PeerInfoCommon

struct PatchgramProfileAppearanceColors: Equatable {
    let top: UIColor
    let bottom: UIColor

    var gradient: TelegramWallpaper {
        return .gradient(TelegramWallpaper.Gradient(id: nil, colors: [bottom.rgb, bottom.rgb], settings: WallpaperSettings()))
    }
}

private func patchgramProfileTheme(_ theme: PresentationTheme, colors: PatchgramProfileAppearanceColors) -> PresentationTheme {
    // Keep the profile surfaces monochromatic. The cover can still use both sampled
    // colors, but content below it must not introduce a second accent hue.
    let profileColor = colors.bottom
    let customized = customizePresentationTheme(
        theme,
        editing: true,
        accentColor: profileColor,
        outgoingAccentColor: profileColor,
        backgroundColors: [profileColor.rgb, profileColor.rgb],
        bubbleColors: [],
        animateBubbleColors: false,
        wallpaper: colors.gradient
    )

    let isLight = profileColor.lightness > 0.62
    let foreground = isLight ? UIColor(rgb: 0x000000) : UIColor(rgb: 0xffffff)
    let secondaryForeground = foreground.withAlphaComponent(0.68)
    let disabledForeground = foreground.withAlphaComponent(0.42)
    let separator = foreground.withAlphaComponent(0.16)
    let highlightedBackground = profileColor.mixedWith(foreground, alpha: isLight ? 0.1 : 0.16)
    let cardBackground = profileColor.mixedWith(foreground, alpha: isLight ? 0.06 : 0.12)
    let accent = foreground

    let inputField = customized.list.itemInputField.withUpdated(
        backgroundColor: cardBackground,
        strokeColor: separator,
        placeholderColor: secondaryForeground,
        primaryColor: foreground,
        controlColor: foreground
    )
    let freeInputField = customized.list.freeInputField.withUpdated(
        backgroundColor: cardBackground,
        strokeColor: separator,
        placeholderColor: secondaryForeground,
        primaryColor: foreground,
        controlColor: foreground
    )
    let freePlainInputField = customized.list.freePlainInputField.withUpdated(
        backgroundColor: cardBackground,
        strokeColor: separator,
        placeholderColor: secondaryForeground,
        primaryColor: foreground,
        controlColor: foreground
    )
    let checkColors = customized.list.itemCheckColors.withUpdated(
        fillColor: foreground,
        strokeColor: foreground,
        foregroundColor: profileColor
    )
    let switchColors = customized.list.itemSwitchColors.withUpdated(
        frameColor: secondaryForeground,
        handleColor: foreground,
        contentColor: foreground,
        positiveColor: foreground,
        negativeColor: secondaryForeground
    )
    let disclosureActions = customized.list.itemDisclosureActions.withUpdated(
        neutral1: customized.list.itemDisclosureActions.neutral1.withUpdated(fillColor: cardBackground, foregroundColor: foreground),
        neutral2: customized.list.itemDisclosureActions.neutral2.withUpdated(fillColor: cardBackground, foregroundColor: foreground),
        destructive: customized.list.itemDisclosureActions.destructive.withUpdated(fillColor: cardBackground, foregroundColor: foreground),
        constructive: customized.list.itemDisclosureActions.constructive.withUpdated(fillColor: cardBackground, foregroundColor: foreground),
        accent: customized.list.itemDisclosureActions.accent.withUpdated(fillColor: cardBackground, foregroundColor: foreground),
        warning: customized.list.itemDisclosureActions.warning.withUpdated(fillColor: cardBackground, foregroundColor: foreground),
        inactive: customized.list.itemDisclosureActions.inactive.withUpdated(fillColor: cardBackground, foregroundColor: foreground)
    )

    let list = customized.list.withUpdated(
        blocksBackgroundColor: profileColor,
        modalBlocksBackgroundColor: profileColor,
        plainBackgroundColor: profileColor,
        modalPlainBackgroundColor: profileColor,
        itemPrimaryTextColor: foreground,
        itemSecondaryTextColor: secondaryForeground,
        itemDisabledTextColor: disabledForeground,
        itemAccentColor: accent,
        itemHighlightedColor: secondaryForeground,
        itemDestructiveColor: foreground,
        itemPlaceholderTextColor: secondaryForeground,
        itemBlocksBackgroundColor: cardBackground,
        itemModalBlocksBackgroundColor: cardBackground,
        itemHighlightedBackgroundColor: highlightedBackground,
        itemBlocksSeparatorColor: separator,
        itemPlainSeparatorColor: separator,
        disclosureArrowColor: secondaryForeground,
        sectionHeaderTextColor: secondaryForeground,
        freeTextColor: foreground,
        freeTextErrorColor: foreground,
        freeTextSuccessColor: foreground,
        freeMonoIconColor: secondaryForeground,
        itemSwitchColors: switchColors,
        itemDisclosureActions: disclosureActions,
        itemCheckColors: checkColors,
        controlSecondaryColor: secondaryForeground,
        freeInputField: freeInputField,
        freePlainInputField: freePlainInputField,
        mediaPlaceholderColor: cardBackground,
        scrollIndicatorColor: secondaryForeground,
        pageIndicatorInactiveColor: secondaryForeground,
        inputClearButtonColor: secondaryForeground,
        itemBarChart: customized.list.itemBarChart.withUpdated(color1: foreground, color2: secondaryForeground, color3: foreground),
        itemInputField: inputField
    )
    let chatList = customized.chatList.withUpdated(
        backgroundColor: profileColor,
        itemSeparatorColor: separator,
        itemBackgroundColor: cardBackground,
        pinnedItemBackgroundColor: cardBackground,
        itemHighlightedBackgroundColor: highlightedBackground,
        pinnedItemHighlightedBackgroundColor: highlightedBackground,
        itemSelectedBackgroundColor: highlightedBackground,
        titleColor: foreground,
        dateTextColor: secondaryForeground,
        authorNameColor: foreground,
        messageTextColor: secondaryForeground,
        messageHighlightedTextColor: foreground,
        messageDraftTextColor: foreground,
        checkmarkColor: foreground,
        muteIconColor: secondaryForeground,
        sectionHeaderFillColor: cardBackground,
        sectionHeaderTextColor: secondaryForeground,
        verifiedIconFillColor: foreground,
        verifiedIconForegroundColor: profileColor,
        secretIconColor: foreground,
        onlineDotColor: foreground
    )
    let navigationBar = customized.rootController.navigationBar.withUpdated(
        buttonColor: foreground,
        disabledButtonColor: disabledForeground,
        primaryTextColor: foreground,
        secondaryTextColor: secondaryForeground,
        controlColor: foreground,
        accentTextColor: accent,
        blurredBackgroundColor: profileColor.withAlphaComponent(0.94),
        opaqueBackgroundColor: profileColor,
        separatorColor: separator,
        badgeBackgroundColor: foreground,
        badgeStrokeColor: foreground,
        badgeTextColor: profileColor,
        segmentedBackgroundColor: cardBackground,
        segmentedForegroundColor: foreground,
        segmentedTextColor: foreground,
        segmentedDividerColor: separator,
        clearButtonBackgroundColor: cardBackground,
        clearButtonForegroundColor: foreground
    )
    let tabBar = customized.rootController.tabBar.withUpdated(
        backgroundColor: profileColor.withAlphaComponent(0.94),
        separatorColor: separator,
        iconColor: secondaryForeground,
        selectedIconColor: accent,
        textColor: secondaryForeground,
        selectedTextColor: accent,
        badgeBackgroundColor: foreground,
        badgeStrokeColor: foreground,
        badgeTextColor: profileColor
    )
    let navigationSearchBar = customized.rootController.navigationSearchBar.withUpdated(
        backgroundColor: profileColor,
        accentColor: foreground,
        inputFillColor: cardBackground,
        inputTextColor: foreground,
        inputPlaceholderTextColor: secondaryForeground,
        inputIconColor: secondaryForeground,
        inputClearButtonColor: secondaryForeground,
        separatorColor: separator
    )
    let rootController = customized.rootController.withUpdated(
        statusBarStyle: isLight ? .black : .white,
        tabBar: tabBar,
        navigationBar: navigationBar,
        navigationSearchBar: navigationSearchBar
    )
    let actionSheet = customized.actionSheet.withUpdated(
        dimColor: UIColor.black.withAlphaComponent(0.32),
        backgroundType: isLight ? .light : .dark,
        opaqueItemBackgroundColor: profileColor,
        itemBackgroundColor: cardBackground,
        opaqueItemHighlightedBackgroundColor: highlightedBackground,
        itemHighlightedBackgroundColor: highlightedBackground,
        opaqueItemSeparatorColor: separator,
        standardActionTextColor: foreground,
        destructiveActionTextColor: foreground,
        disabledActionTextColor: disabledForeground,
        primaryTextColor: foreground,
        secondaryTextColor: secondaryForeground,
        controlAccentColor: foreground,
        inputBackgroundColor: cardBackground,
        inputHollowBackgroundColor: profileColor,
        inputBorderColor: separator,
        inputPlaceholderColor: secondaryForeground,
        inputTextColor: foreground,
        inputClearButtonColor: secondaryForeground,
        checkContentColor: foreground
    )
    let contextMenu = customized.contextMenu.withUpdated(
        dimColor: UIColor.black.withAlphaComponent(0.32),
        backgroundColor: profileColor,
        itemSeparatorColor: separator,
        sectionSeparatorColor: separator,
        itemBackgroundColor: cardBackground,
        itemHighlightedBackgroundColor: highlightedBackground,
        primaryColor: foreground,
        secondaryColor: secondaryForeground,
        destructiveColor: foreground
    )
    let inputPanel = customized.chat.inputPanel.withUpdated(
        panelBackgroundColor: profileColor.withAlphaComponent(0.94),
        panelBackgroundColorNoWallpaper: profileColor,
        panelSeparatorColor: separator,
        panelControlAccentColor: accent,
        panelControlColor: foreground,
        panelControlDisabledColor: disabledForeground,
        inputBackgroundColor: cardBackground,
        inputStrokeColor: separator,
        inputPlaceholderColor: secondaryForeground,
        inputTextColor: foreground,
        inputControlColor: foreground,
        actionControlFillColor: foreground,
        actionControlForegroundColor: profileColor,
        primaryTextColor: foreground,
        secondaryTextColor: secondaryForeground
    )
    let chat = customized.chat.withUpdated(inputPanel: inputPanel)

    return PresentationTheme(
        name: customized.name,
        index: customized.index,
        referenceTheme: customized.referenceTheme,
        overallDarkAppearance: !isLight,
        intro: customized.intro,
        passcode: customized.passcode,
        rootController: rootController,
        list: list,
        chatList: chatList,
        chat: chat,
        actionSheet: actionSheet,
        contextMenu: contextMenu,
        inAppNotification: customized.inAppNotification,
        chart: customized.chart,
        preview: customized.preview
    )
}

private func patchgramSampleBottomAvatarColors(_ image: UIImage) -> PatchgramProfileAppearanceColors? {
    guard let cgImage = image.cgImage else {
        return nil
    }
    let width = 32
    let height = 32
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return nil
    }
    context.interpolationQuality = .medium
    // No vertical flip: in a CGBitmapContext the first pixel row is the top of the drawn image, so
    // the last rows of `pixels` are already the bottom of the avatar. Flipping here would sample the
    // top of the photo and hand the screen a colour that has nothing to do with the edge it has to
    // continue from.
    context.draw(cgImage, in: CGRect(x: 0.0, y: 0.0, width: CGFloat(width), height: CGFloat(height)))

    func average(yRange: Range<Int>) -> UIColor? {
        var red = 0.0
        var green = 0.0
        var blue = 0.0
        var count = 0.0
        for y in yRange {
            for x in 0 ..< width {
                let offset = (y * width + x) * 4
                let alpha = Double(pixels[offset + 3]) / 255.0
                if alpha < 0.2 {
                    continue
                }
                red += Double(pixels[offset])
                green += Double(pixels[offset + 1])
                blue += Double(pixels[offset + 2])
                count += 1.0
            }
        }
        guard count > 0.0 else {
            return nil
        }
        return UIColor(red: CGFloat(red / count / 255.0), green: CGFloat(green / count / 255.0), blue: CGFloat(blue / count / 255.0), alpha: 1.0)
    }

    let transitionStartY = height * 3 / 4
    let edgeStartY = height * 7 / 8
    guard let transitionColor = average(yRange: transitionStartY ..< edgeStartY), let edgeColor = average(yRange: edgeStartY ..< height) else {
        return nil
    }
    return PatchgramProfileAppearanceColors(top: transitionColor, bottom: edgeColor)
}

public enum PeerInfoAvatarEditingMode {
    case generic
    case accept
    case suggest
    case custom
    case fallback
}

enum PeerInfoBotCommand {
    case settings
    case help
    case privacy
}

enum PeerInfoParticipantsSection {
    case members
    case admins
    case banned
    case memberRequests
}

enum PeerInfoMemberAction {
    case promote
    case restrict
    case remove
    case openStories(sourceView: UIView)
    case editRank
}

enum PeerInfoContextSubject {
    case bio
    case phone(String)
    case link(customLink: String?)
    case businessHours(String)
    case businessLocation(String)
    case birthday
    case copy(String)
}

enum PeerInfoSettingsSection {
    case avatar
    case edit
    case proxy
    case patchgram
    case stories
    case savedMessages
    case recentCalls
    case contacts
    case devices
    case chatFolders
    case notificationsAndSounds
    case privacyAndSecurity
    case passwordSetup
    case dataAndStorage
    case appearance
    case language
    case stickers
    case premium
    case premiumGift
    case passport
    case watch
    case support
    case faq
    case tips
    case patchgramFeatures
    case phoneNumber
    case username
    case addAccount
    case logout
    case rememberPassword
    case emojiStatus
    case profileColor
    case powerSaving
    case businessSetup
    case profile
    case premiumManagement
    case stars
    case ton
    case wallet
}

enum PeerInfoReportType {
    case `default`
    case user
    case reaction(EngineMessage.Id)
}

enum TopicsLimitedReason {
    case participants(Int)
    case discussion
}

/// The profile's scroll node. VoiceOver: the shared-media tabs and the current pane share one frame, and the tabs are
/// added after the panes (they float above them), so the frame sort would read the pane before its tabs.
final class PeerInfoScrollNode: ASScrollNode {
    weak var accessibilityTabsView: UIView?
    weak var accessibilityPanesNode: ASDisplayNode?
    
    override var accessibilityElements: [Any]? {
        get {
            guard var elements = super.accessibilityElements else {
                return nil
            }
            if let tabsView = self.accessibilityTabsView, let panesNode = self.accessibilityPanesNode, panesNode.isNodeLoaded, let tabsIndex = elements.firstIndex(where: { ($0 as AnyObject) === tabsView }), let panesIndex = elements.firstIndex(where: { ($0 as AnyObject) === panesNode.view }), tabsIndex > panesIndex {
                let tabs = elements.remove(at: tabsIndex)
                elements.insert(tabs, at: panesIndex)
            }
            return elements
        } set(value) {
            super.accessibilityElements = value
        }
    }
}

final class PeerInfoScreenNode: ViewControllerTracingNode, PeerInfoScreenNodeProtocol, ASScrollViewDelegate {
    weak var controller: PeerInfoScreenImpl?
    
    let context: AccountContext
    let peerId: EnginePeer.Id
    let isOpenedFromChat: Bool
    let videoCallsEnabled: Bool
    let callMessages: [EngineMessage]
    let chatLocation: ChatLocation
    let chatLocationContextHolder: Atomic<ChatLocationContextHolder?>
    let switchToStoryFolder: Int64?
    let switchToMediaTarget: PeerInfoSwitchToMediaTarget?
    let switchToGiftsTarget: PeerInfoSwitchToGiftsTarget?
    let sharedMediaFromForumTopic: (EnginePeer.Id, Int64)?
    /// Whether a user's header is the one of the chat with the user (Search, no Message): not from a channel's
    /// direct-messages thread with the user (`peerInfoHeaderIsInUserChat`).
    var headerIsInUserChat: Bool {
        return peerInfoHeaderIsInUserChat(isOpenedFromChat: self.isOpenedFromChat, sharedMediaFromForumTopic: self.sharedMediaFromForumTopic)
    }
    /// The chat the shared-media panes list (see `peerInfoSharedMediaChatLocation`), resolved once
    /// so the gallery, preview, search and "View in Chat" share one location and context holder.
    let sharedMediaChatLocation: (peerId: EnginePeer.Id, chatLocation: ChatLocation, chatLocationContextHolder: Atomic<ChatLocationContextHolder?>)
    
    let isSettings: Bool
    let isMyProfile: Bool
    let isMediaOnly: Bool
    var initialExpandPanes: Bool

    /// Patchgram: the profile restyle dresses a profile. The Saved Messages info screen is this
    /// account's own peer info reached from a chat rather than from Settings — a list of the chats
    /// things were forwarded from, behind an avatar that stands for no one — so it keeps the stock
    /// chrome instead.
    var usesProfileDesign: Bool {
        if !self.isSettings && !self.isMyProfile && self.peerId == self.context.account.peerId {
            return false
        }
        return PatchgramProfileDesign.isEnabled(.profile)
    }
    
    private(set) var presentationData: PresentationData
    
    let cachedDataPromise = Promise<EngineCachedPeerData?>()
    
    let scrollNode: PeerInfoScrollNode
    let edgeEffectView: EdgeEffectView
    
    let headerNode: PeerInfoHeaderNode
    var underHeaderContentsAlpha: CGFloat = 1.0
    var regularSections: [AnyHashable: PeerInfoScreenItemSectionContainerNode] = [:]
    var editingSections: [AnyHashable: PeerInfoScreenItemSectionContainerNode] = [:]
    let paneContainerNode: PeerInfoPaneContainerNode
    var ignoreScrolling: Bool = false
    lazy var hapticFeedback = { HapticFeedback() }()

    var customStatusData: (PeerInfoStatusData?, PeerInfoStatusData?, CGFloat?)
    let customStatusPromise = Promise<(PeerInfoStatusData?, PeerInfoStatusData?, CGFloat?)>((nil, nil, nil))
    var customStatusDisposable: Disposable?

    var refreshMessageTagStatsDisposable: Disposable?
    
    var searchDisplayController: SearchDisplayController?
    
    private var _interaction: PeerInfoInteraction?
    var interaction: PeerInfoInteraction {
        return self._interaction!
    }
    
    var _chatInterfaceInteraction: ChatControllerInteraction?
    var chatInterfaceInteraction: ChatControllerInteraction {
        return self._chatInterfaceInteraction!
    }
    var hiddenMediaDisposable: Disposable?
    let hiddenAvatarRepresentationDisposable = MetaDisposable()
    
    var autoTranslateDisposable: Disposable?

    // Patchgram: the registration-date row is filled in asynchronously from a cache
    // the store shares across profiles, so this re-lays out when the value lands.
    private var patchgramRegistrationDateDisposable: Disposable?
    // Same arrangement for the joined-date block: the date arrives from a request, and the item list
    // is built during layout, so the value landing has to ask for a relayout.
    private var patchgramChannelJoinDateDisposable: Disposable?
    // "Collectible Prices": the purchase prices arrive from requests after the items are built, so
    // each price landing asks for a relayout.
    private var patchgramCollectiblePriceDisposable: Disposable?
    // Patchgram: the group or channel this profile was opened from, for the "Joined <chat>" row on a
    // member's profile. The screen data knows nothing about it — only the navigation stack does —
    // so it is resolved here and handed to `infoItems`. The title is kept live because it is the
    // chat's own, which can be renamed while the profile is open.
    private var patchgramMemberJoinPeerId: EnginePeer.Id?
    private var patchgramMemberJoinTitle: String?
    private var patchgramMemberJoinTitleDisposable: Disposable?
    private var patchgramCopyProtectionDisposable: Disposable?
    private var patchgramVisualBalanceDisposable: Disposable?
    // Latched rather than read from PatchgramRuntime at the point of use: the runtime mirror is
    // written by SharedAccountContext from the same settings signal, and the delivery order between
    // two independent subscribers of one signal is not guaranteed. Starts false so the screen stays
    // protected if the setting never arrives — the safe direction for a privacy feature.
    private var patchgramAllowsCopyProtectedContent: Bool = false
    // Asked at most once per screen. The store leaves an unanswered lookup uncached on purpose, and
    // a peer who is not a member of the chat below never answers — without this, every data update
    // of the profile would spend another `channels.getParticipant` learning the same nothing.
    private var patchgramMemberJoinRequested = false

    var resolvePeerByNameDisposable: MetaDisposable?
    let navigationActionDisposable = MetaDisposable()
    let enqueueMediaMessageDisposable = MetaDisposable()
    private let openSavedMusicDisposable = MetaDisposable()
    
    private(set) var validLayout: (ContainerViewLayout, CGFloat)?
    /// While an expansion has the profile's views they are held still: layouts wait, and the last one is applied when
    /// the views come back (`applyLayoutHeldDuringExpansion`).
    var isLentToExpansion = false {
        didSet {
            if self.isLentToExpansion && !oldValue {
                self.contentOffsetWhenLent = self.scrollNode.view.contentOffset.y
            }
        }
    }
    /// The list's offset when the expansion took the header's views: the header cannot follow the list while they are
    /// lent, so the list stays there until they come back (a drag begun meanwhile moves it from then on).
    private var contentOffsetWhenLent: CGFloat?
    private var layoutHeldDuringExpansion: (layout: ContainerViewLayout, navigationHeight: CGFloat)?
    /// The page's colour while an expansion fades it in under the card (the node's own colour is clear then).
    var expansionBackgroundView: UIView?
    /// What waits for the expansion to return the header's views (a tooltip pointing at one of them would show under
    /// the lent avatar, which the expansion draws above the profile).
    private var actionsAfterExpansion: [() -> Void] = []

    /// The status gift's name, as a tooltip under its icon.
    private func presentUniqueGiftInfo(sourceView: UIView, text: String) {
        guard let controller = self.controller else {
            return
        }
        let sourceRect = sourceView.convert(sourceView.bounds, to: controller.view)
        guard sourceRect.minY > 44.0 else {
            return
        }
        
        let backgroundColor: UIColor
        if !self.headerNode.isAvatarExpanded, let contentButtonBackgroundColor = self.headerNode.contentButtonBackgroundColor {
            backgroundColor = contentButtonBackgroundColor
        } else {
            backgroundColor = UIColor(rgb: 0x000000, alpha: 0.65)
        }
        
        let tooltipController = TooltipScreen(
            context: self.context,
            account: self.context.account,
            sharedContext: self.context.sharedContext,
            text: .attributedString(text: NSAttributedString(string: text, font: Font.semibold(11.0), textColor: .white)),
            style: .customBlur(backgroundColor, -4.0),
            arrowStyle: .small,
            location: .point(sourceRect, .bottom),
            isShimmering: true,
            cornerRadius: 10.0,
            shouldDismissOnTouch: { _, _ in
                return .dismiss(consume: false)
            }
        )
        controller.present(tooltipController, in: .current)
    }

    /// Runs `action` now, or once the expansion has returned the header's views.
    func performAfterExpansion(_ action: @escaping () -> Void) {
        if self.isLentToExpansion {
            self.actionsAfterExpansion.append(action)
        } else {
            action()
        }
    }
    private(set) var data: PeerInfoScreenData?
    
    var state = PeerInfoState(
        isEditing: false,
        selectedMessageIds: nil,
        selectedStoryIds: nil,
        paneIsReordering: false,
        updatingAvatar: nil,
        updatingBio: nil,
        updatingNote: nil,
        avatarUploadProgress: nil,
        highlightedButton: nil,
        isEditingBirthDate: false,
        updatingBirthDate: nil,
        personalChannels: nil
    )
    var forceIsContactPromise = ValuePromise<Bool>(false)
    let reactionSourceMessageId: EngineMessage.Id?
    let sourceMessageId: EngineMessage.Id?
    var canDeleteReaction = false
    var dataDisposable: Disposable?
    
    let activeActionDisposable = MetaDisposable()
    let logoutConfirmationDisposable = MetaDisposable()
    let resolveUrlDisposable = MetaDisposable()
    let toggleShouldChannelMessagesSignaturesDisposable = MetaDisposable()
    let toggleMessageCopyProtectionDisposable = MetaDisposable()
    let selectAddMemberDisposable = MetaDisposable()
    let addMemberDisposable = MetaDisposable()
    let preloadHistoryDisposable = MetaDisposable()
    var shareStatusDisposable: MetaDisposable?
    let joinChannelDisposable = MetaDisposable()
    
    let updateAvatarDisposable = MetaDisposable()
    let currentAvatarMixin = Atomic<TGMediaAvatarMenuMixin?>(value: nil)
    
    var groupMembersSearchContext: GroupMembersSearchContext?
    
    let displayAsPeersPromise = Promise<[FoundPeer]>([])
    
    let accountsAndPeers = Promise<[(AccountContext, EnginePeer, Int32)]>()
    let activeSessionsContextAndCount = Promise<(ActiveSessionsContext, Int, WebSessionsContext)?>()
    let notificationExceptions = Promise<NotificationExceptionsList?>()
    let privacySettings = Promise<AccountPrivacySettings?>()
    let archivedPacks = Promise<[ArchivedStickerPackItem]?>()
    let blockedPeers = Promise<BlockedPeersContext?>(nil)
    let hasTwoStepAuth = Promise<Bool?>(nil)
    let twoStepAccessConfiguration = Promise<TwoStepVerificationAccessConfiguration?>(nil)
    let twoStepAuthData: Promise<TwoStepAuthData?>
    let supportPeerDisposable = MetaDisposable()
    let tipsPeerDisposable = MetaDisposable()
    
    let cachedFaq = Promise<ResolvedUrl?>(nil)
    var didSetCachedFaq = false
    var isRefreshingWalletAvailability = false
    
    weak var copyProtectionTooltipController: TooltipController?
    weak var emojiStatusSelectionController: ViewController?
    
    var forumTopicNotificationExceptions: [EngineMessageHistoryThread.NotificationException] = []
    var forumTopicNotificationExceptionsDisposable: Disposable?
    
    var translationState: ChatTranslationState?
    var translationStateDisposable: Disposable?
    
    var boostStatus: ChannelBoostStatus?
    var boostStatusDisposable: Disposable?
    
    var expiringStoryList: PeerExpiringStoryListContext?
    var expiringStoryListState: PeerExpiringStoryListContext.State?
    var expiringStoryListDisposable: Disposable?
    var storyUploadProgressDisposable: Disposable?
    var postingAvailabilityDisposable: Disposable?
    
    let storiesReady = ValuePromise<Bool>(true, ignoreRepeated: true)
    
    var personalChannelsDisposable: Disposable?
    
    var effectiveAreaExpansionFraction: CGFloat = 0.0
    /// The bar's buttons (spec 2026-10-16): the profile's sets as bar items, the more/search/sort node, which set shows,
    /// and the glass last applied.
    let navigationIconButton = PeerInfoNavigationIconButton()
    private let patchgramPostStoryButton = PeerInfoHeaderNavigationButton()
    private(set) lazy var navigationItems = PeerInfoNavigationItems(slotNode: self.navigationIconButton, postStoryNode: self.patchgramPostStoryButton)
    private var paneSetLatch = PeerInfoPaneSetLatch()
    private var didApplyNavigationButtons = false
    private var appliedNavigationGlass: (glass: PeerInfoNavigationGlass, theme: PresentationTheme, strings: PresentationStrings)?
    private var cachedNavigationItemResources: (theme: PresentationTheme, strings: PresentationStrings, resources: PeerInfoNavigationItemResources)?
    /// The glyph colour of the bar's theme, which the more/search/sort node (the profile's own) takes while it is shown.
    private var navigationButtonColor: UIColor?
    private var navigationIconButtonColor: UIColor?
    var performNavigationButtonAction: ((PeerInfoHeaderNavigationButtonKey, ContextReferenceContentNode?, ContextGesture?) -> Void)?
    
    private let _ready = Promise<Bool>()
    var ready: Promise<Bool> {
        return self._ready
    }
    private var didSetReady = false

    // Feeds the panes the screen's effective presentation data, profile theme included.
    private let panePresentationDataPromise: Promise<PresentationData>
    
    init(
        controller: PeerInfoScreenImpl,
        context: AccountContext,
        peerId: EnginePeer.Id,
        avatarInitiallyExpanded: Bool,
        isOpenedFromChat: Bool,
        reactionSourceMessageId: EngineMessage.Id?,
        sourceMessageId: EngineMessage.Id?,
        callMessages: [EngineMessage],
        isSettings: Bool,
        isMyProfile: Bool,
        hintGroupInCommon: EnginePeer.Id?,
        requestsContext: PeerInvitationImportersContext?,
        profileGiftsContext: ProfileGiftsContext?,
        starsContext: StarsContext?,
        tonContext: StarsContext?,
        chatLocation: ChatLocation,
        chatLocationContextHolder: Atomic<ChatLocationContextHolder?>,
        switchToGiftsTarget: PeerInfoSwitchToGiftsTarget?,
        switchToStoryFolder: Int64?,
        switchToMediaTarget: PeerInfoSwitchToMediaTarget?,
        initialPaneKey: PeerInfoPaneKey?,
        sharedMediaFromForumTopic: (EnginePeer.Id, Int64)?
    ) {
        self.controller = controller
        self.context = context
        self.twoStepAuthData = context.twoStepAuthData
        self.peerId = peerId
        self.isOpenedFromChat = isOpenedFromChat
        self.videoCallsEnabled = true
        self.presentationData = controller.presentationData
        self.reactionSourceMessageId = reactionSourceMessageId
        self.sourceMessageId = sourceMessageId
        self.callMessages = callMessages
        self.isSettings = isSettings
        self.isMyProfile = isMyProfile
        self.chatLocation = chatLocation
        self.chatLocationContextHolder = chatLocationContextHolder
        self.isMediaOnly = context.account.peerId == peerId && !isSettings && !isMyProfile
        self.initialExpandPanes = initialPaneKey != nil
        self.switchToStoryFolder = switchToStoryFolder
        self.switchToMediaTarget = switchToMediaTarget
        self.switchToGiftsTarget = switchToGiftsTarget
        self.sharedMediaFromForumTopic = sharedMediaFromForumTopic
        self.sharedMediaChatLocation = peerInfoSharedMediaChatLocation(peerId: peerId, chatLocation: chatLocation, chatLocationContextHolder: chatLocationContextHolder, sharedMediaFromForumTopic: sharedMediaFromForumTopic)
        
        self.scrollNode = PeerInfoScrollNode()
        self.scrollNode.view.delaysContentTouches = false
        self.scrollNode.canCancelAllTouchesInViews = true
        
        self.edgeEffectView = EdgeEffectView()
        
        var forumTopicThreadId: Int64?
        if case let .replyThread(message) = chatLocation {
            forumTopicThreadId = message.threadId
        }
        self.headerNode = PeerInfoHeaderNode(context: context, controller: controller, avatarInitiallyExpanded: avatarInitiallyExpanded, isInUserChat: peerInfoHeaderIsInUserChat(isOpenedFromChat: isOpenedFromChat, sharedMediaFromForumTopic: sharedMediaFromForumTopic), isMediaOnly: self.isMediaOnly, isSettings: isSettings, isMyProfile: isMyProfile, forumTopicThreadId: forumTopicThreadId, chatLocation: self.chatLocation)
        
        var switchToGiftCollection: Int64?
        switch switchToGiftsTarget {
        case let .collection(id):
            switchToGiftCollection = id
        default:
            break
        }
        
        // Patchgram Liquid Glass concept: the panes are handed the screen's own presentation data
        // rather than the app's. Under the concept the pane container is transparent and the peer's
        // cover colour shows through it, but the lists inside kept drawing with app-theme colours
        // picked for the app's list background -- readable there, and not against a cover. The
        // screen's data carries the profile theme, whose foreground is chosen from that very cover.
        // Off the concept (or on a peer with no cover) this is the app's data unchanged.
        let panePresentationDataPromise = Promise<PresentationData>(controller.presentationData)
        self.panePresentationDataPromise = panePresentationDataPromise
        self.paneContainerNode = PeerInfoPaneContainerNode(context: context, updatedPresentationData: (initial: controller.presentationData, signal: panePresentationDataPromise.get()), peerId: peerId, chatLocation: chatLocation, sharedMediaFromForumTopic: sharedMediaFromForumTopic, chatLocationContextHolder: chatLocationContextHolder, isMediaOnly: self.isMediaOnly, initialPaneKey: initialPaneKey, initialStoryFolderId: switchToStoryFolder, initialGiftCollectionId: switchToGiftCollection, switchToMediaTarget: switchToMediaTarget)
        
        super.init()
        
        self.paneContainerNode.parentController = controller
        
        self._interaction = PeerInfoInteraction(
            openUsername: { [weak self] value, isMainUsername, progress in
                self?.openUsername(value: value, isMainUsername: isMainUsername, progress: progress)
            },
            openPhone: { [weak self] value, node, gesture, progress in
                self?.openPhone(value: value, node: node, gesture: gesture, progress: progress)
            },
            editingOpenSoundSettings: { [weak self] in
                self?.editingOpenSoundSettings()
            },
            editingToggleShowMessageText: { [weak self] value in
                self?.editingToggleShowMessageText(value: value)
            },
            requestDeleteContact: { [weak self] in
                self?.requestDeleteContact()
            },
            suggestBirthdate: { [weak self] in
                self?.suggestBirthdate()
            },
            suggestPhoto: { [weak self] in
                self?.suggestPhoto()
            },
            setCustomPhoto: { [weak self] in
                self?.setCustomPhoto()
            },
            resetCustomPhoto: { [weak self] in
                self?.resetCustomPhoto()
            },
            openChat: { [weak self] peerId in
                self?.openChat(peerId: peerId)
            },
            openAddContact: { [weak self] in
                self?.openAddContact()
            },
            updateBlocked: { [weak self] block in
                self?.updateBlocked(block: block)
            },
            openReport: { [weak self] type in
                self?.openReport(type: type, contextController: nil)
            },
            openDeleteReaction: { [weak self] messageId in
                self?.openDeleteReaction(messageId: messageId)
            },
            openShareBot: { [weak self] in
                self?.openShareBot()
            },
            openAddBotToGroup: { [weak self] in
                self?.openAddBotToGroup()
            },
            openAgentConnect: { [weak self] in
                self?.openAgentConnect()
            },
            setAgentActiveProvider: { [weak self] provider in
                self?.setAgentActiveProvider(provider)
            },
            openAgentProviderContextMenu: { [weak self] provider, node, gesture in
                self?.openAgentProviderContextMenu(provider: provider, node: node, gesture: gesture)
            },
            performBotCommand: { [weak self] command in
                self?.performBotCommand(command: command)
            },
            editingOpenPublicLinkSetup: { [weak self] in
                self?.editingOpenPublicLinkSetup()
            },
            editingOpenNameColorSetup: { [weak self] in
                self?.editingOpenNameColorSetup()
            },
            editingOpenInviteLinksSetup: { [weak self] in
                self?.editingOpenInviteLinksSetup()
            },
            editingOpenDiscussionGroupSetup: { [weak self] in
                self?.editingOpenDiscussionGroupSetup()
            },
            editingOpenAddToCommunity: { [weak self] in
                self?.editingOpenAddToCommunity()
            },
            editingRemoveFromCommunity: { [weak self] communityId in
                self?.editingRemoveFromCommunity(communityId: communityId)
            },
            editingOpenPostSuggestionsSetup: { [weak self] in
                self?.editingOpenPostSuggestionsSetup()
            },
            editingOpenRevenue: { [weak self] in
                self?.editingOpenRevenue()
            },
            editingOpenStars: { [weak self] in
                self?.editingOpenStars()
            },
            openParticipantsSection: { [weak self] section in
                self?.openParticipantsSection(section: section)
            },
            openRecentActions: { [weak self] in
                self?.openRecentActions()
            },
            openChannelMessages: { [weak self] in
                self?.openChannelMessages()
            },
            openStats: { [weak self] section in
                self?.openStats(section: section)
            },
            editingOpenPreHistorySetup: { [weak self] in
                self?.editingOpenPreHistorySetup()
            },
            editingOpenAutoremoveMesages: { [weak self] in
                self?.editingOpenAutoremoveMesages()
            },
            openPermissions: { [weak self] in
                self?.openPermissions()
            },
            openLocation: { [weak self] in
                self?.openLocation()
            },
            openPeerInfo: { [weak self] peer, isMember in
                self?.openPeerInfo(peer: peer, isMember: isMember)
            },
            performMemberAction: { [weak self] member, action in
                self?.performMemberAction(member: member, action: action)
            },
            openPeerInfoContextMenu: { [weak self] subject, sourceNode, sourceRect in
                self?.openPeerInfoContextMenu(subject: subject, sourceNode: sourceNode, sourceRect: sourceRect)
            },
            performBioLinkAction: { [weak self] action, item, sourceNode, sourceRect in
                self?.performBioLinkAction(action: action, item: item, sourceNode: sourceNode, sourceRect: sourceRect)
            },
            requestLayout: { [weak self] animated in
                self?.requestLayout(animated: animated)
            },
            openEncryptionKey: { [weak self] in
                self?.openEncryptionKey()
            },
            openSettings: { [weak self] section in
                self?.openSettings(section: section)
            },
            openPaymentMethod: { [weak self] in
                self?.openPaymentMethod()
            },
            switchToAccount: { [weak self] accountId in
                self?.switchToAccount(id: accountId)
            },
            logoutAccount: { [weak self] accountId in
                self?.logoutAccount(id: accountId)
            },
            accountContextMenu: { [weak self] accountId, node, gesture in
                self?.accountContextMenu(id: accountId, node: node, gesture: gesture)
            },
            updateBio: { [weak self] bio in
                self?.updateBio(bio)
            },
            updateNote: { [weak self] note in
                if let self {
                    self.state = self.state.withUpdatingNote(note)
                }
            },
            openDeletePeer: { [weak self] in
                self?.openDeletePeer()
            },
            openFaq: { [weak self] anchor in
                self?.openFaq(anchor: anchor)
            },
            openAddMember: { [weak self] in
                self?.openAddMember()
            },
            openQrCode: { [weak self] in
                self?.openQrCode()
            },
            editingOpenReactionsSetup: { [weak self] in
                self?.editingOpenReactionsSetup()
            },
            editingOpenWelcomeMessages: { [weak self] in
                self?.editingOpenWelcomeMessages()
            },
            dismissInput: { [weak self] in
                self?.view.endEditing(true)
            },
            openForumSettings: { [weak self] in
                self?.openForumSettings()
            },
            displayTopicsLimited: { [weak self] reason in
                guard let self else {
                    return
                }
                
                let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                let text: String
                switch reason {
                case let .participants(minCount):
                    text = self.presentationData.strings.PeerInfo_TopicsLimitedParticipantCountText(Int32(minCount))
                case .discussion:
                    text = self.presentationData.strings.PeerInfo_TopicsLimitedDiscussionGroups
                }
                self.controller?.present(UndoOverlayController(presentationData: presentationData, content: .universal(animation: "anim_topics", scale: 0.066, colors: [:], title: nil, text: text, customUndoText: nil, timeout: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
            },
            openPeerMention: { [weak self] mention, navigation in
                self?.openPeerMention(mention, navigation: navigation)
            },
            openBotApp: { [weak self] bot in
                self?.openBotApp(bot)
            },
            openEditing: { [weak self] in
                self?.performNavigationButtonAction?(.edit, nil, nil)
            },
            updateBirthdate: { [weak self] birthDate in
                if let self {
                    self.state = self.state.withUpdatingBirthDate(birthDate)
                    if let (layout, navigationHeight) = self.validLayout {
                        self.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: birthDate == .some(nil) ? .animated(duration: 0.2, curve: .easeInOut) : .immediate, additive: false)
                    }
                }
            },
            updateIsEditingBirthdate: { [weak self] value in
                if let self {
                    if value {
                        if let data = self.data?.cachedData as? CachedUserData {
                            if data.birthday == nil && (self.state.updatingBirthDate == nil || self.state.updatingBirthDate == .some(nil)) {
                                self.state = self.state.withUpdatingBirthDate(TelegramBirthday(day: 1, month: 1, year: nil))
                            } else if self.state.updatingBirthDate == .some(nil) {
                                self.state = self.state.withUpdatingBirthDate(TelegramBirthday(day: 1, month: 1, year: nil))
                            }
                        }
                    }
                    self.state = self.state.withIsEditingBirthDate(value)
                    
                    if let (layout, navigationHeight) = self.validLayout {
                        self.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .animated(duration: 0.2, curve: .easeInOut), additive: false)
                    }
                }
            },
            openBioPrivacy: { [weak self] in
                if let self {
                    self.openBioPrivacy()
                }
            },
            openBirthdatePrivacy: { [weak self] in
                if let self {
                    self.openBirthdatePrivacy()
                }
            },
            openPremiumGift: { [weak self] in
                if let self {
                    self.openPremiumGift()
                }
            },
            editingOpenPersonalChannel: { [weak self] in
                guard let self else {
                    return
                }
                self.editingOpenPersonalChannel()
            }, openUsernameContextMenu: { [weak self] node, gesture in
                guard let self else {
                    return
                }
                self.openUsernameContextMenu(node: node, gesture: gesture)
            }, patchgramOpenCopyValueContextMenu: { [weak self] value, node, gesture in
                guard let self else {
                    return
                }
                self.patchgramOpenCopyValueContextMenu(value: value, node: node, gesture: gesture)
            }, openBioContextMenu: { [weak self] node, gesture in
                guard let self else {
                    return
                }
                self.openBioContextMenu(node: node, gesture: gesture)
            }, openNoteContextMenu: { [weak self] node, gesture in
                guard let self else {
                    return
                }
                self.openNoteContextMenu(node: node, gesture: gesture)
            }, openWorkingHoursContextMenu: { [weak self] node, gesture in
                guard let self else {
                    return
                }
                self.openWorkingHoursContextMenu(node: node, gesture: gesture)
            }, openBusinessLocationContextMenu: { [weak self] node, gesture in
                guard let self else {
                    return
                }
                self.openBusinessLocationContextMenu(node: node, gesture: gesture)
            }, openBirthdayContextMenu: { [weak self] node, gesture in
                guard let self else {
                    return
                }
                self.openBirthdayContextMenu(node: node, gesture: gesture)
            }, openMemberContextMenu: { [weak self] member, node, gesture in
                guard let self else {
                    return
                }
                self.openMemberContextMenu(member: member, node: node, gesture: gesture)
            },
            editingOpenAffiliateProgram: { [weak self] in
                guard let self else {
                    return
                }
                self.editingOpenAffiliateProgram()
            }, editingOpenVerifyAccounts: { [weak self] in
                guard let self else {
                    return
                }
                self.editingOpenVerifyAccounts()
            }, editingToggleAutoTranslate: { [weak self] isEnabled in
                guard let self else {
                    return
                }
                self.toggleAutoTranslate(isEnabled: isEnabled)
            }, displayAutoTranslateLocked: { [weak self] in
                guard let self else {
                    return
                }
                self.displayAutoTranslateLocked()
            }, editingOpenBusinessChatBots: { [weak self] in
                guard let self else {
                    return
                }
                self.editingOpenBusinessChatBots()
            },
            getController: { [weak self] in
                return self?.controller
            }
        )
        
        self._chatInterfaceInteraction = ChatControllerInteraction(openMessage: { [weak self] message, _ in
            guard let strongSelf = self else {
                return false
            }
            return strongSelf.openMessage(id: message.id)
        }, openPeer: { [weak self] peer, navigation, _, _ in
            self?.openPeer(peerId: peer.id, navigation: navigation)
        }, openPeerMention: { _, _ in
        }, openMessageContextMenu: { [weak self] message, _, node, frame, anyRecognizer, _ in
            guard let strongSelf = self, let node = node as? ContextExtractedContentContainingNode else {
                return
            }
            
            strongSelf.context.engine.messages.ensureMessagesAreLocallyAvailable(messages: [EngineMessage(message)])
            
            var linkForCopying: String?
            var currentSupernode: ASDisplayNode? = node
            while true {
                if currentSupernode == nil {
                    break
                } else if let currentSupernode = currentSupernode as? ListMessageSnippetItemNode {
                    linkForCopying = currentSupernode.currentPrimaryUrl
                    break
                } else {
                    currentSupernode = currentSupernode?.supernode
                }
            }
            
            let gesture: ContextGesture? = anyRecognizer as? ContextGesture
            let _ = (strongSelf.context.sharedContext.chatAvailableMessageActions(engine: strongSelf.context.engine, accountPeerId: strongSelf.context.account.peerId, messageIds: [message.id], keepUpdated: false)
            |> deliverOnMainQueue).startStandalone(next: { actions in
                guard let strongSelf = self else {
                    return
                }
                
                var isCopyProtected = false
                if let data = strongSelf.data {
                    isCopyProtected = peerInfoIsCopyProtected(data: data, sharedMediaFromForumTopic: strongSelf.sharedMediaFromForumTopic)
                }
                
                var items: [ContextMenuItem] = []
                items.append(.action(ContextMenuActionItem(text: strongSelf.presentationData.strings.SharedMedia_ViewInChat, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/GoToMessage"), color: theme.contextMenu.primaryColor) }, action: { c, _ in
                    c?.dismiss(completion: {
                        self?.openSharedMediaMessageInChat(message: message)
                    })
                })))
                
                if let linkForCopying = linkForCopying {
                    items.append(.action(ContextMenuActionItem(text: strongSelf.presentationData.strings.Conversation_ContextMenuCopyLink, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor) }, action: { c, _ in
                        c?.dismiss(completion: {})
                        UIPasteboard.general.string = linkForCopying
                        
                        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                        self?.controller?.present(UndoOverlayController(presentationData: presentationData, content: .linkCopied(title: nil, text: presentationData.strings.Conversation_LinkCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
                    })))
                }
                
                if message.isCopyProtected() || isCopyProtected {
                    
                } else if message.id.peerId.namespace != Namespaces.Peer.SecretChat && message.minAutoremoveOrClearTimeout == nil {
                    items.append(.action(ContextMenuActionItem(text: strongSelf.presentationData.strings.Conversation_ContextMenuForward, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Forward"), color: theme.contextMenu.primaryColor) }, action: { c, _ in
                        c?.dismiss(completion: {
                            if let strongSelf = self {
                                strongSelf.forwardMessages(messageIds: Set([message.id]))
                            }
                        })
                    })))
                }
                if actions.options.contains(.deleteLocally) || actions.options.contains(.deleteGlobally) {
                    let context = strongSelf.context
                    let presentationData = strongSelf.presentationData
                    let peerId = strongSelf.peerId
                    items.append(.action(ContextMenuActionItem(text: strongSelf.presentationData.strings.Conversation_ContextMenuDelete, textColor: .destructive, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Delete"), color: theme.contextMenu.destructiveColor) }, action: { c, _ in
                        c?.setItems(context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: message.id.peerId))
                       |> map { peer -> ContextController.Items in
                            var items: [ContextMenuItem] = []
                            let messageIds = [message.id]
                            
                            if let peer = peer {
                                var personalPeerName: String?
                                var isChannel = false
                                if case let .user(user) = peer {
                                    personalPeerName = EnginePeer(user).compactDisplayTitle
                                } else if case let .channel(channel) = peer, case .broadcast = channel.info {
                                    isChannel = true
                                }
                                
                                if actions.options.contains(.deleteGlobally) {
                                    let globalTitle: String
                                    if isChannel {
                                        globalTitle = presentationData.strings.Conversation_DeleteMessagesForEveryone
                                    } else if let personalPeerName = personalPeerName {
                                        globalTitle = presentationData.strings.Conversation_DeleteMessagesFor(personalPeerName).string
                                    } else {
                                        globalTitle = presentationData.strings.Conversation_DeleteMessagesForEveryone
                                    }
                                    items.append(.action(ContextMenuActionItem(text: globalTitle, textColor: .destructive, icon: { _ in nil }, action: { c, f in
                                        c?.dismiss(completion: {
                                            if let strongSelf = self {
                                                strongSelf.performNavigationButtonAction?(.selectionDone, nil, nil)
                                                let _ = strongSelf.context.engine.messages.deleteMessagesInteractively(messageIds: Array(messageIds), type: .forEveryone).startStandalone()
                                            }
                                        })
                                    })))
                                }
                                
                                if actions.options.contains(.deleteLocally) {
                                    var localOptionText = presentationData.strings.Conversation_DeleteMessagesForMe
                                    if context.account.peerId == peerId {
                                        if messageIds.count == 1 {
                                            localOptionText = presentationData.strings.Conversation_Moderate_Delete
                                        } else {
                                            localOptionText = presentationData.strings.Conversation_DeleteManyMessages
                                        }
                                    }
                                    items.append(.action(ContextMenuActionItem(text: localOptionText, textColor: .destructive, icon: { _ in nil }, action: { c, f in
                                        c?.dismiss(completion: {
                                            if let strongSelf = self {
                                                strongSelf.performNavigationButtonAction?(.selectionDone, nil, nil)
                                                let _ = strongSelf.context.engine.messages.deleteMessagesInteractively(messageIds: Array(messageIds), type: .forLocalPeer).startStandalone()
                                            }
                                        })
                                    })))
                                }
                            }
                            
                            return ContextController.Items(content: .list(items))
                        }, minHeight: nil, animated: true)
                    })))
                }
                if strongSelf.searchDisplayController == nil {
                    items.append(.separator)
                    
                    items.append(.action(ContextMenuActionItem(text: strongSelf.presentationData.strings.Conversation_ContextMenuSelect, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Select"), color: theme.contextMenu.primaryColor) }, action: { c, _ in
                        c?.dismiss(completion: {
                            if let strongSelf = self {
                                strongSelf.chatInterfaceInteraction.toggleMessagesSelection([message.id], true)
                                strongSelf.expandTabs(animated: true)
                            }
                        })
                    })))
                }
                
                let controller = makeContextController(presentationData: strongSelf.presentationData, source: .extracted(MessageContextExtractedContentSource(sourceNode: node)), items: .single(ContextController.Items(content: .list(items))), recognizer: nil, gesture: gesture)
                strongSelf.controller?.window?.presentInGlobalOverlay(controller)
            })
        }, openMessageReactionContextMenu: { _, _, _, _ in
        }, updateMessageReaction: { _, _, _, _ in
        }, activateMessagePinch: { _ in
        }, openMessageContextActions: { [weak self] message, node, rect, gesture in
            guard let strongSelf = self else {
                gesture?.cancel()
                return
            }
            
            // Preview within the chat the panes list: the message's own peer is a deactivated basic
            // group for a supergroup's pre-migration history, and the whole channel for a thread of
            // its direct messages.
            let _ = (chatMediaListPreviewControllerData(context: strongSelf.context, chatLocation: strongSelf.sharedMediaChatLocation.chatLocation, chatFilterTag: nil, chatLocationContextHolder: strongSelf.sharedMediaChatLocation.chatLocationContextHolder, message: message, standalone: false, reverseMessageGalleryOrder: false, navigationController: strongSelf.controller?.navigationController as? NavigationController)
            |> deliverOnMainQueue).startStandalone(next: { previewData in
                guard let strongSelf = self else {
                    gesture?.cancel()
                    return
                }
                if let previewData = previewData {
                    var isCopyProtected = false
                    if let data = strongSelf.data {
                        isCopyProtected = peerInfoIsCopyProtected(data: data, sharedMediaFromForumTopic: strongSelf.sharedMediaFromForumTopic)
                    }
                    
                    let context = strongSelf.context
                    let strings = strongSelf.presentationData.strings
                    let items = strongSelf.context.sharedContext.chatAvailableMessageActions(engine: strongSelf.context.engine, accountPeerId: strongSelf.context.account.peerId, messageIds: [message.id], keepUpdated: false)
                    |> map { actions -> [ContextMenuItem] in
                        var items: [ContextMenuItem] = []
                        
                        items.append(.action(ContextMenuActionItem(text: strings.SharedMedia_ViewInChat, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/GoToMessage"), color: theme.contextMenu.primaryColor) }, action: { c, f in
                            c?.dismiss(completion: {
                                self?.openSharedMediaMessageInChat(message: message)
                            })
                        })))
                        
                        if message.isCopyProtected() || isCopyProtected || message.containsSecretMedia {
                            
                        } else if message.id.peerId.namespace != Namespaces.Peer.SecretChat {
                            items.append(.action(ContextMenuActionItem(text: strings.Conversation_ContextMenuForward, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Forward"), color: theme.contextMenu.primaryColor) }, action: { c, f in
                                c?.dismiss(completion: {
                                    if let strongSelf = self {
                                        strongSelf.forwardMessages(messageIds: [message.id])
                                    }
                                })
                            })))
                        }
                        
                        if actions.options.contains(.deleteLocally) || actions.options.contains(.deleteGlobally) {
                            items.append(.action(ContextMenuActionItem(text: strings.Conversation_ContextMenuDelete, textColor: .destructive, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Delete"), color: theme.contextMenu.destructiveColor) }, action: { c, f in
                                c?.setItems(context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: message.id.peerId))
                                |> map { peer -> ContextController.Items in
                                    var items: [ContextMenuItem] = []
                                    let messageIds = [message.id]
                                    
                                    if let peer = peer {
                                        var personalPeerName: String?
                                        var isChannel = false
                                        if case let .user(user) = peer {
                                            personalPeerName = EnginePeer(user).compactDisplayTitle
                                        } else if case let .channel(channel) = peer, case .broadcast = channel.info {
                                            isChannel = true
                                        }
                                        
                                        if actions.options.contains(.deleteGlobally) {
                                            let globalTitle: String
                                            if isChannel {
                                                globalTitle = strongSelf.presentationData.strings.Conversation_DeleteMessagesForEveryone
                                            } else if let personalPeerName = personalPeerName {
                                                globalTitle = strongSelf.presentationData.strings.Conversation_DeleteMessagesFor(personalPeerName).string
                                            } else {
                                                globalTitle = strongSelf.presentationData.strings.Conversation_DeleteMessagesForEveryone
                                            }
                                            items.append(.action(ContextMenuActionItem(text: globalTitle, textColor: .destructive, icon: { _ in nil }, action: { c, f in
                                                c?.dismiss(completion: {
                                                    if let strongSelf = self {
                                                        strongSelf.performNavigationButtonAction?(.selectionDone, nil, nil)
                                                        let _ = strongSelf.context.engine.messages.deleteMessagesInteractively(messageIds: Array(messageIds), type: .forEveryone).startStandalone()
                                                    }
                                                })
                                            })))
                                        }
                                        
                                        if actions.options.contains(.deleteLocally) {
                                            var localOptionText = strongSelf.presentationData.strings.Conversation_DeleteMessagesForMe
                                            if strongSelf.context.account.peerId == strongSelf.peerId {
                                                if messageIds.count == 1 {
                                                    localOptionText = strongSelf.presentationData.strings.Conversation_Moderate_Delete
                                                } else {
                                                    localOptionText = strongSelf.presentationData.strings.Conversation_DeleteManyMessages
                                                }
                                            }
                                            items.append(.action(ContextMenuActionItem(text: localOptionText, textColor: .destructive, icon: { _ in nil }, action: { c, f in
                                                c?.dismiss(completion: {
                                                    if let strongSelf = self {
                                                        strongSelf.performNavigationButtonAction?(.selectionDone, nil, nil)
                                                        let _ = strongSelf.context.engine.messages.deleteMessagesInteractively(messageIds: Array(messageIds), type: .forLocalPeer).startStandalone()
                                                    }
                                                })
                                            })))
                                        }
                                    }
                                    
                                    return ContextController.Items(content: .list(items))
                                }, minHeight: nil, animated: true)
                            })))
                        }
                        
                        items.append(.separator)
                        items.append(.action(ContextMenuActionItem(text: strings.Conversation_ContextMenuSelect, icon: { theme in
                            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Select"), color: theme.actionSheet.primaryTextColor)
                        }, action: { _, f in
                            guard let strongSelf = self else {
                                return
                            }
                            strongSelf.chatInterfaceInteraction.toggleMessagesSelection([message.id], true)
                            strongSelf.expandTabs(animated: true)
                            f(.default)
                        })))
                        
                        return items
                    }
                    
                    switch previewData {
                    case let .gallery(gallery):
                        gallery.setHintWillBePresentedInPreviewingContext(true)
                        let contextController = makeContextController(presentationData: strongSelf.presentationData, source: .controller(ContextControllerContentSourceImpl(controller: gallery, sourceNode: node, sourceRect: rect)), items: items |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
                        strongSelf.controller?.presentInGlobalOverlay(contextController)
                    case .instantPage:
                        break
                    }
                }
            })
        }, navigateToMessage: { _, _, _ in
        }, navigateToMessageStandalone: { _ in
        }, navigateToThreadMessage: { _, _, _ in
        }, tapMessage: nil, clickThroughMessage: { _, _ in
        }, toggleMessagesSelection: { [weak self] ids, value in
            guard let strongSelf = self else {
                return
            }
            if var selectedMessageIds = strongSelf.state.selectedMessageIds {
                for id in ids {
                    if value {
                        selectedMessageIds.insert(id)
                    } else {
                        selectedMessageIds.remove(id)
                    }
                }
                strongSelf.state = strongSelf.state.withSelectedMessageIds(selectedMessageIds)
            } else {
                strongSelf.state = strongSelf.state.withSelectedMessageIds(value ? Set(ids) : Set())
            }
            strongSelf.chatInterfaceInteraction.selectionState = strongSelf.state.selectedMessageIds.flatMap { ChatInterfaceSelectionState(selectedIds: $0) }
            if let (layout, navigationHeight) = strongSelf.validLayout {
                strongSelf.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .animated(duration: 0.4, curve: .spring), additive: false)
            }
            strongSelf.paneContainerNode.updateSelectedMessageIds(strongSelf.state.selectedMessageIds, animated: true)
        }, sendCurrentMessage: { _, _ in
        }, sendMessage: { _, _ in
        }, sendSticker: { _, _, _, _, _, _, _, _, _ in
            return false
        }, sendEmoji: { _, _, _ in
        }, sendGif: { _, _, _, _, _ in
            return false
        }, sendBotContextResultAsGif: { _, _, _, _, _, _ in
            return false
        }, editGif: { _, _ in
        }, requestMessageActionCallback: { _, _, _, _, _ in
        }, requestMessageActionUrlAuth: { _, _ in
        }, activateSwitchInline: { _, _, _ in
        }, openUrl: { [weak self] url in
            guard let strongSelf = self else {
                return
            }
            strongSelf.openUrl(url: url.url, concealed: url.concealed, forceConcealed: url.forceConcealed, external: url.external ?? false)
        }, openExternalInstantPage: { _ in
        }, shareCurrentLocation: { _ in
        }, shareAccountContact: { _ in
        }, sendBotCommand: { _, _ in
        }, openInstantPage: { [weak self] message, associatedData in
            guard let strongSelf = self, let navigationController = strongSelf.controller?.navigationController as? NavigationController else {
                return
            }
            var foundGalleryMessage: EngineMessage?
            if let searchContentNode = strongSelf.searchDisplayController?.contentNode as? ChatHistorySearchContainerNode {
                if let galleryMessage = searchContentNode.messageForGallery(message.id) {
                    strongSelf.context.engine.messages.ensureMessagesAreLocallyAvailable(messages: [galleryMessage])
                    foundGalleryMessage = galleryMessage
                }
            }
            if foundGalleryMessage == nil, let galleryMessage = strongSelf.paneContainerNode.findLoadedMessage(id: message.id) {
                foundGalleryMessage = galleryMessage
            }
            
            if let foundGalleryMessage = foundGalleryMessage {
                if let controller = strongSelf.context.sharedContext.makeInstantPageController(context: strongSelf.context, message: foundGalleryMessage, sourcePeerType: associatedData?.automaticDownloadPeerType) {
                    navigationController.pushViewController(controller)
                }
            }
        }, openWallpaper: { _ in
        }, openTheme: { _ in
        }, openHashtag: { _, _ in
        }, updateInputState: { _ in
        }, updateInputMode: { _ in
        }, updatePresentationState: { _ in
        }, openMessageShareMenu: { _ in
        }, presentController: { [weak self] c, a in
            self?.controller?.present(c, in: .window(.root), with: a)
        }, presentControllerInCurrent: { [weak self] c, a in
            self?.controller?.present(c, in: .current, with: a)
        }, navigationController: { [weak self] in
            return self?.controller?.navigationController as? NavigationController
        }, chatControllerNode: {
            return nil
        }, presentGlobalOverlayController: { _, _ in }, callPeer: { _, _ in
        }, openConferenceCall: { _ in
        }, longTap: { [weak self] content, params in
            guard let strongSelf = self else {
                return
            }
            strongSelf.view.endEditing(true)
            switch content {
            case let .url(url):
                let canOpenIn = availableOpenInOptions(context: strongSelf.context, item: .url(url: url)).count > 1
                let openText = canOpenIn ? strongSelf.presentationData.strings.Conversation_FileOpenIn : strongSelf.presentationData.strings.Conversation_LinkDialogOpen
                
                var items: [ContextMenuItem] = []
                items.append(.action(ContextMenuActionItem(text: openText, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Browser"), color: theme.contextMenu.primaryColor)
                }, action: { _, f in
                    f(.default)
                    if let strongSelf = self {
                        if canOpenIn {
                            let actionSheet = OpenInOptionsScreen(context: strongSelf.context, updatedPresentationData: strongSelf.controller?.updatedPresentationData, item: .url(url: url), openUrl: { [weak self] url in
                                if let strongSelf = self, let navigationController = strongSelf.controller?.navigationController as? NavigationController {
                                    strongSelf.context.sharedContext.openExternalUrl(context: strongSelf.context, urlContext: .generic, url: url, forceExternal: true, presentationData: strongSelf.presentationData, navigationController: navigationController, dismissInput: {
                                    })
                                }
                            })
                            strongSelf.view.endEditing(true)
                            strongSelf.controller?.push(actionSheet)
                        } else {
                            strongSelf.context.sharedContext.openExternalUrl(context: strongSelf.context, urlContext: .generic, url: url, forceExternal: true, presentationData: strongSelf.presentationData, navigationController: strongSelf.controller?.navigationController as? NavigationController, dismissInput: {})
                        }
                    }
                })))
                items.append(.action(ContextMenuActionItem(text: strongSelf.presentationData.strings.ShareMenu_CopyShareLink, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor)
                }, action: { _, f in
                    f(.default)
                    UIPasteboard.general.string = url
                })))
                items.append(.action(ContextMenuActionItem(text: strongSelf.presentationData.strings.Conversation_AddToReadingList, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ReadingList"), color: theme.contextMenu.primaryColor)
                }, action: { _, f in
                    f(.default)
                    if let link = URL(string: url) {
                        let _ = try? SSReadingList.default()?.addItem(with: link, title: nil, previewText: nil)
                    }
                })))
                
                let source: ContextContentSource
                if let contentNode = params?.contentNode {
                    source = .reference(PeerInfoLinkContextReferenceContentSource(sourceView: contentNode.view))
                } else if let messageNode = params?.messageNode {
                    source = .reference(PeerInfoLinkContextReferenceContentSource(sourceView: messageNode.view))
                } else if let location = strongSelf.linkContextMenuLocation(url: url) {
                    source = .location(PeerInfoLinkContextLocationContentSource(location: location))
                } else {
                    source = .location(PeerInfoLinkContextLocationContentSource(location: strongSelf.view.convert(CGPoint(x: strongSelf.view.bounds.midX, y: strongSelf.view.bounds.midY), to: nil)))
                }
                let contextController = makeContextController(presentationData: strongSelf.presentationData, source: source, items: .single(ContextController.Items(content: .list(items))), recognizer: params?.gesture, gesture: nil)
                strongSelf.view.endEditing(true)
                strongSelf.controller?.presentInGlobalOverlay(contextController)
            default:
                break
            }
        }, todoItemLongTap: { _, _ in
        }, pollOptionLongTap: { _, _ in
        }, openCheckoutOrReceipt: { _, _ in
        }, openSearch: {
        }, setupReply: { _ in
        }, canSetupReply: { _ in
            return .none
        }, canSendMessages: {
            return false
        }, navigateToFirstDateMessage: { _, _ in
        }, requestRedeliveryOfFailedMessages: { _ in
        }, addContact: { _ in
        }, rateCall: { _, _, _ in
        }, requestSelectMessagePollOptions: { _, _ in
        }, requestAddMessagePollOption: { _, _, _, _, _ in
        }, requestOpenMessagePollResults: { _, _ in
        }, openAppStorePage: {
        }, displayMessageTooltip: { _, _, _, _, _ in
        }, seekToTimecode: { _, _, _ in
        }, scheduleCurrentMessage: { _ in
        }, sendScheduledMessagesNow: { _ in
        }, editScheduledMessagesTime: { _ in
        }, performTextSelectionAction: { _, _, _, _, _ in
        }, displayImportedMessageTooltip: { _ in
        }, displaySwipeToReplyHint: {
        }, dismissReplyMarkupMessage: { _ in
        }, openMessagePollResults: { _, _ in
        }, openPollCreation: { _, _ in
        }, openPollMedia: { _, _ in
        }, displayPollSolution: { _, _ in
        }, displayPsa: { _, _ in
        }, displayDiceTooltip: { _ in
        }, animateDiceSuccess: { _, _ in
        }, displayPremiumStickerTooltip: { _, _ in
        }, displayEmojiPackTooltip: { _, _ in
        }, openPeerContextMenu: { _, _, _, _, _ in
        }, openMessageReplies: { _, _, _ in
        }, openReplyThreadOriginalMessage: { _ in
        }, openMessageStats: { _ in
        }, editMessageMedia: { _, _ in
        }, copyText: { _ in
        }, displayUndo: { _ in
        }, isAnimatingMessage: { _ in
            return false
        }, getMessageTransitionNode: {
            return nil
        }, updateChoosingSticker: { _ in
        }, commitEmojiInteraction: { _, _, _, _ in
        }, openLargeEmojiInfo: { _, _, _ in
        }, openJoinLink: { _ in
        }, openWebView: { _, _, _, _, _ in
        }, activateAdAction: { _, _, _, _ in
        }, adContextAction: { _, _, _ in
        }, removeAd: { _ in
        }, openRequestedPeerSelection: { _, _, _, _ in
        }, saveMediaToFiles: { _ in
        }, openNoAdsDemo: {
        }, openAdsInfo: {
        }, displayGiveawayParticipationStatus: { _ in
        }, openPremiumStatusInfo: { _, _, _, _ in
        }, openRecommendedChannelContextMenu: { _, _, _ in
        }, openGroupBoostInfo: { _, _ in
        }, openStickerEditor: {
        }, openAgeRestrictedMessageMedia: { _, _ in
        }, playMessageEffect: { _ in
        }, editMessageFactCheck: { _ in
        }, sendGift: { [weak self] _ in
            guard let self else {
                return
            }
            self.openPremiumGift()
        }, openUniqueGift: { _ in
        }, openMessageFeeException: {
        }, requestMessageUpdate: { _, _, _ in
        }, cancelInteractiveKeyboardGestures: {
        }, dismissTextInput: {
        }, scrollToMessageId: { _, _ in
        }, scrollToMessageIdWithAnchor: { _, _ in
        }, navigateToStory: { _, _ in
        }, attemptedNavigationToPrivateQuote: { _ in
        }, forceUpdateWarpContents: {
        }, playShakeAnimation: {
        }, displayQuickShare: { _, _ ,_ in
        }, updateChatLocationThread: { _, _ in
        }, requestToggleTodoMessageItem: { _, _, _ in
        }, displayTodoToggleUnavailable: { _ in
        }, openStarsPurchase: { _ in
        }, openRankInfo: { _, _, _ in
        }, openSetPeerAvatar: {
        }, displayPollRestrictedToast: { _ in
        }, automaticMediaDownloadSettings: MediaAutoDownloadSettings.defaultSettings,
        pollActionState: ChatInterfacePollActionState(), stickerSettings: ChatInterfaceStickerSettings(), presentationContext: ChatPresentationContext(context: context, backgroundNode: nil))
        self.hiddenMediaDisposable = context.sharedContext.mediaManager.galleryHiddenMediaManager.hiddenIds().startStrict(next: { [weak self] ids in
            guard let strongSelf = self else {
                return
            }
            var hiddenMedia: [EngineMessage.Id: [EngineRawMedia]] = [:]
            for id in ids {
                if case let .chat(accountId, messageId, media) = id, accountId == strongSelf.context.account.id {
                    hiddenMedia[messageId] = [media]
                }
            }
            strongSelf.chatInterfaceInteraction.hiddenMedia = hiddenMedia
            strongSelf.paneContainerNode.updateHiddenMedia()
        })
        
        self.backgroundColor = self.presentationData.theme.list.blocksBackgroundColor
        
        self.scrollNode.view.showsVerticalScrollIndicator = false
        if #available(iOS 11.0, *) {
            self.scrollNode.view.contentInsetAdjustmentBehavior = .never
        }
        self.scrollNode.view.alwaysBounceVertical = true
        self.scrollNode.view.scrollsToTop = false
        self.scrollNode.view.delegate = self.wrappedScrollViewDelegate
        self.addSubnode(self.scrollNode)
        self.scrollNode.addSubnode(self.paneContainerNode)
        self.scrollNode.view.addSubview(self.headerNode.headerEdgeEffectContainer)
        self.scrollNode.view.addSubview(self.paneContainerNode.headerContainer)
        self.scrollNode.accessibilityTabsView = self.paneContainerNode.headerContainer
        self.scrollNode.accessibilityPanesNode = self.paneContainerNode
        
        self.view.addSubview(self.edgeEffectView)
        
        self.addSubnode(self.headerNode)
        self.scrollNode.view.isScrollEnabled = !self.isMediaOnly
        
        self.paneContainerNode.chatControllerInteraction = self.chatInterfaceInteraction
        self.paneContainerNode.openPeerContextAction = { [weak self] recommended, peer, node, gesture in
            guard let strongSelf = self, let controller = strongSelf.controller else {
                return
            }
            let presentationData = strongSelf.presentationData
            let chatController = strongSelf.context.sharedContext.makeChatController(context: context, chatLocation: .peer(id: peer.id), subject: nil, botStart: nil, mode: .standard(.previewing), params: nil)
            chatController.canReadHistory.set(false)
            let items: [ContextMenuItem]
            if recommended {
                items = [
                    .action(ContextMenuActionItem(text: presentationData.strings.Conversation_LinkDialogOpen, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ImageEnlarge"), color: theme.actionSheet.primaryTextColor) }, action: { [weak self] _, f in
                        f(.dismissWithoutContent)
                        self?.chatInterfaceInteraction.openPeer(peer, .default, nil, .default)
                    })),
                    .action(ContextMenuActionItem(text: presentationData.strings.Chat_SimilarChannels_Join, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Add"), color: theme.actionSheet.primaryTextColor) }, action: { [weak self] _, f in
                        f(.dismissWithoutContent)
                        
                        guard let self else {
                            return
                        }
                        self.joinChannel(peer: peer)
                    }))
                ]
            } else {
                items = [
                    .action(ContextMenuActionItem(text: presentationData.strings.Conversation_LinkDialogOpen, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ImageEnlarge"), color: theme.actionSheet.primaryTextColor) }, action: { _, f in
                        f(.dismissWithoutContent)
                        self?.chatInterfaceInteraction.openPeer(peer, .default, nil, .default)
                    }))
                ]
            }
            let contextController = makeContextController(presentationData: presentationData, source: .controller(ContextControllerContentSourceImpl(controller: chatController, sourceNode: node, passthroughTouches: true)), items: .single(ContextController.Items(content: .list(items))), gesture: gesture)
            controller.presentInGlobalOverlay(contextController)
        }
        
        self.paneContainerNode.currentPaneUpdated = { [weak self] expand in
            guard let strongSelf = self else {
                return
            }

            if let (layout, navigationHeight) = strongSelf.validLayout {
                if strongSelf.headerNode.isAvatarExpanded {
                    let transition: ContainedViewLayoutTransition = .animated(duration: 0.35, curve: .spring)
                    
                    strongSelf.headerNode.updateIsAvatarExpanded(false, transition: transition)
                    
                    if let (layout, navigationHeight) = strongSelf.validLayout {
                        strongSelf.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: transition, additive: true)
                    }
                }
                
                strongSelf.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .immediate, additive: false)
                if expand {
                    strongSelf.scrollNode.view.setContentOffset(CGPoint(x: 0.0, y: strongSelf.paneContainerNode.frame.minY - navigationHeight), animated: true)
                }
            }
        }

        self.customStatusPromise.set(self.paneContainerNode.currentPaneStatus)
        
        self.paneContainerNode.requestExpandTabs = { [weak self] in
            guard let strongSelf = self, let (_, navigationHeight) = strongSelf.validLayout else {
                return false
            }
            
            if strongSelf.headerNode.isAvatarExpanded {
                let transition: ContainedViewLayoutTransition = .animated(duration: 0.35, curve: .spring)
                
                strongSelf.headerNode.updateIsAvatarExpanded(false, transition: transition)
                
                if let (layout, navigationHeight) = strongSelf.validLayout {
                    strongSelf.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: transition, additive: true)
                }
            }
            
            let contentOffset = strongSelf.scrollNode.view.contentOffset
            let paneAreaExpansionFinalPoint: CGFloat = strongSelf.paneContainerNode.frame.minY - navigationHeight
            if contentOffset.y < paneAreaExpansionFinalPoint - CGFloat.ulpOfOne {
                strongSelf.scrollNode.view.setContentOffset(CGPoint(x: 0.0, y: paneAreaExpansionFinalPoint), animated: true)
                return true
            } else {
                return false
            }
        }
        
        self.paneContainerNode.requestUpdate = { [weak self] transition in
            guard let self else {
                return
            }
            if let (layout, navigationHeight) = self.validLayout {
                self.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: transition, additive: false)
            }
        }
        
        self.paneContainerNode.ensurePaneRectVisible = { [weak self] sourceView, rect in
            guard let self else {
                return
            }
            let localRect = sourceView.convert(rect, to: self.view)
            if !self.view.bounds.insetBy(dx: -1000.0, dy: 0.0).contains(localRect) {
                guard let (_, navigationHeight) = self.validLayout else {
                    return
                }
                
                if self.headerNode.isAvatarExpanded {
                    let transition: ContainedViewLayoutTransition = .animated(duration: 0.35, curve: .spring)
                    
                    self.headerNode.updateIsAvatarExpanded(false, transition: transition)
                    
                    if let (layout, navigationHeight) = self.validLayout {
                        self.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: transition, additive: true)
                    }
                }
                
                let contentOffset = self.scrollNode.view.contentOffset
                let paneAreaExpansionFinalPoint: CGFloat = self.paneContainerNode.frame.minY - navigationHeight
                if contentOffset.y < paneAreaExpansionFinalPoint - CGFloat.ulpOfOne {
                    self.scrollNode.view.setContentOffset(CGPoint(x: 0.0, y: paneAreaExpansionFinalPoint), animated: false)
                }
            }
        }

        self.paneContainerNode.openMediaCalendar = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.openMediaCalendar()
        }
        
        self.paneContainerNode.openAddStory = { [weak self] in
            guard let self else {
                return
            }
            
            self.performNavigationButtonAction?(.postStory, nil, nil)
        }

        // Patchgram: holding the same button goes to the Story Poster, mirroring the long press on
        // the "+" in the header.
        self.paneContainerNode.openStoryPoster = { [weak self] in
            guard let self, let controller = self.controller, PatchgramRuntime.storyPoster else {
                return
            }
            presentStoryPosterPhotoPicker(context: self.context, parentController: controller)
        }

        self.paneContainerNode.paneDidScroll = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            if let mediaGalleryContextMenu = strongSelf.mediaGalleryContextMenu {
                strongSelf.mediaGalleryContextMenu = nil
                mediaGalleryContextMenu.dismiss()
            }
        }
        
        self.paneContainerNode.openAddMemberAction = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.openAddMember()
        }
        
        self.paneContainerNode.requestPerformPeerMemberAction = { [weak self] member, action in
            guard let strongSelf = self else {
                return
            }
            switch action {
            case .open:
                strongSelf.openPeerInfo(peer: member.peer, isMember: true)
            case .promote:
                strongSelf.performMemberAction(member: member, action: .promote)
            case .restrict:
                strongSelf.performMemberAction(member: member, action: .restrict)
            case .editRank:
                strongSelf.performMemberAction(member: member, action: .editRank)
            case .remove:
                strongSelf.performMemberAction(member: member, action: .remove)
            case let .openStories(sourceView):
                strongSelf.performMemberAction(member: member, action: .openStories(sourceView: sourceView))
            case let .openContextMenu(sourceNode, gesture):
                strongSelf.openMemberContextMenu(member: member, node: sourceNode, gesture: gesture)
            }
        }
        
        self.paneContainerNode.openShareLink = { [weak self] url in
            guard let self else {
                return
            }
            self.openShareLink(url: url)
        }
        
        self.headerNode.performButtonAction = { [weak self] key, buttonNode, gesture in
            self?.performButtonAction(key: key, buttonNode: buttonNode, gesture: gesture)
        }
        
        self.headerNode.displaySavedMusic = { [weak self] in
            self?.displaySavedMusic()
        }

        self.headerNode.displayPatchgramVerification = { [weak self] sourceView, title, text in
            guard let self, let controller = self.controller else {
                return
            }
            let sourceRect = sourceView.convert(sourceView.bounds, to: controller.view)
            guard sourceRect.minY > 44.0 else {
                return
            }

            let backgroundColor: UIColor
            if !self.headerNode.isAvatarExpanded, let contentButtonBackgroundColor = self.headerNode.contentButtonBackgroundColor {
                backgroundColor = contentButtonBackgroundColor
            } else {
                backgroundColor = UIColor(rgb: 0x000000, alpha: 0.72)
            }
            let tooltipController = TooltipScreen(
                context: self.context,
                account: self.context.account,
                sharedContext: self.context.sharedContext,
                text: .attributedString(text: patchgramBadgeTooltipText(title: title, body: text)),
                style: .customBlur(backgroundColor, -4.0),
                arrowStyle: .small,
                location: .point(sourceRect, .bottom),
                isShimmering: false,
                cornerRadius: 10.0,
                shouldDismissOnTouch: { _, _ in
                    return .dismiss(consume: false)
                }
            )
            controller.present(tooltipController, in: .current)
        }
        self.headerNode.openWallet = { [weak self] in
            guard let self, let controller = self.controller, let peer = self.data?.peer else { return }
            let screen = PeerWalletScreen(context: self.context, updatedPresentationData: controller.updatedPresentationData, peer: peer, card: (self.data?.cachedData as? CachedUserData)?.walletCard, sourceView: self.headerNode.walletBalance?.view, sendMoney: { [weak self] peerWalletScreen in
                guard let self, let controller = self.controller else { return }
                if peer.id == self.context.account.peerId {
                    guard WalletConfiguration.with(appConfiguration: self.context.currentAppConfiguration.with { $0 }).isAvailable else {
                        self.openSettings(section: .wallet)
                        return
                    }
                    peerWalletScreen.openScreen(self.context.sharedContext.makeWalletScreen(context: self.context))
                    return
                }
                guard let walletContext = self.context.walletContext else { return }
                let sendController = WalletSendScreen(context: self.context, updatedPresentationData: controller.updatedPresentationData, useDefaultAccent: false, peer: peer, walletContext: walletContext, allowOpenRecipientChat: false, completed: { [weak self] in
                    guard let self, let navigationController = self.controller?.navigationController as? NavigationController else { return }
                    self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: self.context, chatLocation: .peer(peer), keepStack: .default, useExisting: true, completion: { chatController in
                        chatController.scrollToEndOfHistory()
                    }))
                })
                sendController.navigationPresentation = .modal
                peerWalletScreen.openScreen(sendController)
            })
            controller.push(screen)
        }
        
        self.headerNode.cancelUpload = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            if strongSelf.state.updatingAvatar != nil {
                strongSelf.updateAvatarDisposable.set(nil)
                strongSelf.state = strongSelf.state.withUpdatingAvatar(nil)
                if let (layout, navigationHeight) = strongSelf.validLayout {
                    strongSelf.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .immediate, additive: false)
                }
            }
        }
        
        self.headerNode.requestAvatarExpansion = { [weak self] gallery, entries, centralEntry, _ in
            guard let strongSelf = self, strongSelf.chatLocation.threadId == nil, let peer = strongSelf.data?.peer else {
                return
            }

            if strongSelf.state.updatingAvatar != nil {
                strongSelf.updateAvatarDisposable.set(nil)
                strongSelf.state = strongSelf.state.withUpdatingAvatar(nil)
                if let (layout, navigationHeight) = strongSelf.validLayout {
                    strongSelf.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .immediate, additive: false)
                }
                return
            }
            
            if !gallery, !PatchgramRuntime.hideStories, let expiringStoryListState = strongSelf.expiringStoryListState, !expiringStoryListState.items.isEmpty {
                strongSelf.openStories(fromAvatar: true)
                
                return
            }
            
            guard peer.smallProfileImage != nil else {
                return
            }
            
            // A layout wider than tall never keeps the photo expanded (the landscape rule in `containerLayoutUpdated`
            // collapses it again at once), so a tap there opens the photos instead of doing nothing: an iPhone Duo
            // profile on the whole unfolded landscape screen.
            var isWideLayout = false
            if let (layout, _) = strongSelf.validLayout, layout.size.width > layout.size.height {
                isWideLayout = true
            }
            if !gallery && isWideLayout {
                strongSelf.openAvatarGallery(peer: peer, entries: entries, centralEntry: centralEntry, animateTransition: true)
                return
            }

            if !gallery {
                // A portrait container too short for the expanded photo (the unfolded Duo's detail pane) would collapse
                // it at once: the tap opens the photo instead. Landscape keeps what it did.
                if let (layout, _) = strongSelf.validLayout, layout.size.width <= layout.size.height, !strongSelf.headerNode.avatarExpansionFits(containerSize: layout.size) {
                    strongSelf.openAvatarGallery(peer: peer, entries: entries, centralEntry: entries.first, animateTransition: true)
                    return
                }
                let transition: ContainedViewLayoutTransition = .animated(duration: 0.35, curve: .spring)
                strongSelf.headerNode.updateIsAvatarExpanded(true, transition: transition)
                
                if let (layout, navigationHeight) = strongSelf.validLayout {
                    strongSelf.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: transition, additive: true)
                }
                return
            }
            
            strongSelf.openAvatarGallery(peer: peer, entries: entries, centralEntry: centralEntry, animateTransition: true, resetsHeaderExpansion: true)
        }
        
        self.headerNode.requestOpenAvatarForEditing = { [weak self] confirm in
            guard let strongSelf = self else {
                return
            }
            if strongSelf.state.updatingAvatar != nil {
                let proceed = {
                    strongSelf.updateAvatarDisposable.set(nil)
                    strongSelf.state = strongSelf.state.withUpdatingAvatar(nil)
                    if let (layout, navigationHeight) = strongSelf.validLayout {
                        strongSelf.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .immediate, additive: false)
                    }
                }
                if confirm {
                    let presentationData = strongSelf.presentationData
                    let controller = AlertScreen(
                        title: presentationData.strings.Avatar_CancelUploadConfirmation_Title,
                        text: "",
                        actions: [
                            .init(title: presentationData.strings.Common_Cancel),
                            .init(title: presentationData.strings.Settings_CancelUpload, type: .defaultDestructive, action: {
                                proceed()
                            })
                        ],
                        updatedPresentationData: (initial: presentationData, signal: .single(presentationData))
                    )
                    strongSelf.controller?.present(controller, in: .window(.root), with: nil)
                } else {
                    proceed()
                }
            } else {
                strongSelf.controller?.openAvatarForEditing()
            }
        }

        self.headerNode.animateOverlaysFadeIn = { [weak self] in
            guard let strongSelf = self, let navigationBar = strongSelf.controller?.navigationBar else {
                return
            }
            navigationBar.layer.animateAlpha(from: 0.0, to: navigationBar.alpha, duration: 0.25)
        }
        
        self.headerNode.requestUpdateLayout = { [weak self] animated in
            guard let strongSelf = self else {
                return
            }
            if let (layout, navigationHeight) = strongSelf.validLayout {
                strongSelf.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: animated ? .animated(duration: 0.35, curve: .slide) : .immediate, additive: false)
            }
        }
        
        self.performNavigationButtonAction = { [weak self] key, source, gesture in
            guard let strongSelf = self else {
                return
            }
            switch key {
            case .back:
                strongSelf.controller?.dismiss()
            case .edit:
                if case let .replyThread(message) = strongSelf.chatLocation {
                    let threadId = message.threadId
                    if let threadData = strongSelf.data?.threadData {
                        let controller = ForumCreateTopicScreen(context: strongSelf.context, peerId: strongSelf.peerId, mode: .edit(threadId: threadId, threadInfo: threadData.info, isHidden: threadData.isHidden))
                        controller.navigationPresentation = .modal
                        let context = strongSelf.context
                        controller.completion = { [weak controller] title, fileId, _, isHidden in
                            let _ = (context.engine.peers.editForumChannelTopic(id: peerId, threadId: threadId, title: title, iconFileId: fileId)
                            |> deliverOnMainQueue).startStandalone(completed: {
                                controller?.dismiss()
                            })
                            
                            if let isHidden = isHidden {
                                let _ = (context.engine.peers.setForumChannelTopicHidden(id: peerId, threadId: threadId, isHidden: isHidden)
                                |> deliverOnMainQueue).startStandalone(completed: {
                                    controller?.dismiss()
                                })
                            }
                        }
                        strongSelf.controller?.push(controller)
                    }
                } else {
                    strongSelf.activateEdit()
                }
            case .done, .cancel:
                strongSelf.view.endEditing(true)
                if case .done = key {
                    guard let data = strongSelf.data else {
                        strongSelf.performNavigationButtonAction?(.cancel, nil, nil)
                        return
                    }
                    if case let .user(peer) = data.peer {
                        if strongSelf.isSettings || strongSelf.isMyProfile, let cachedData = data.cachedData as? CachedUserData {
                            let firstName = strongSelf.headerNode.editingContentNode.editingTextForKey(.firstName) ?? ""
                            let lastName = strongSelf.headerNode.editingContentNode.editingTextForKey(.lastName) ?? ""
                            let bio = strongSelf.state.updatingBio
                            let birthday = strongSelf.state.updatingBirthDate
                            
                            if let bio = bio {
                                if Int32(bio.count) > strongSelf.context.userLimits.maxAboutLength {
                                    for (_, section) in strongSelf.editingSections {
                                        section.animateErrorIfNeeded()
                                    }
                                    strongSelf.hapticFeedback.error()
                                    return
                                }
                            }
                            
                            let peerBio = cachedData.about ?? ""
                                                        
                            if (peer.firstName ?? "") != firstName || (peer.lastName ?? "") != lastName || (bio ?? "") != peerBio || (cachedData.birthday != birthday) {
                                var updateNameSignal: Signal<Void, UpdateInfoError> = .complete()
                                var hasProgress = false
                                if (peer.firstName ?? "") != firstName || (peer.lastName ?? "") != lastName {
                                    updateNameSignal = context.engine.accountData.updateAccountPeerName(firstName: firstName, lastName: lastName)
                                    |> castError(UpdateInfoError.self)
                                    hasProgress = true
                                }
                                
                                enum UpdateInfoError {
                                    case generic
                                    case birthdayFlood
                                }
                                
                                var updateBioSignal: Signal<Void, UpdateInfoError> = .complete()
                                if let bio, bio != cachedData.about {
                                    updateBioSignal = context.engine.accountData.updateAbout(about: bio)
                                    |> `catch` { _ -> Signal<Void, UpdateInfoError> in
                                        return .complete()
                                    }
                                    hasProgress = true
                                }
                                var updatedBirthdaySignal: Signal<Never, UpdateInfoError> = .complete()
                                if let birthday, birthday != cachedData.birthday {
                                    updatedBirthdaySignal = context.engine.accountData.updateBirthday(birthday: birthday)
                                    |> `catch` { error -> Signal<Never, UpdateInfoError> in
                                        if case .flood = error {
                                            return .fail(.birthdayFlood)
                                        }
                                        return .complete()
                                    }
                                    hasProgress = true
                                }
                                
                                var dismissStatus: (() -> Void)?
                                let statusController = OverlayStatusController(theme: strongSelf.presentationData.theme, type: .loading(cancelled: {
                                    dismissStatus?()
                                }))
                                dismissStatus = { [weak statusController] in
                                    self?.activeActionDisposable.set(nil)
                                    statusController?.dismiss()
                                }
                                if hasProgress {
                                    strongSelf.controller?.present(statusController, in: .window(.root))
                                }
                                strongSelf.activeActionDisposable.set((combineLatest(updateNameSignal, updateBioSignal, updatedBirthdaySignal) |> deliverOnMainQueue
                                |> deliverOnMainQueue).startStrict(error: { [weak self] error in
                                    dismissStatus?()
                                    
                                    guard let self else {
                                        return
                                    }
                                    if case .birthdayFlood = error {
                                        self.controller?.present(textAlertController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, title: nil, text: self.presentationData.strings.Birthday_FloodError, actions: [TextAlertAction(type: .defaultAction, title: self.presentationData.strings.Common_OK, action: {})]), in: .window(.root))
                                    }
                                    strongSelf.performNavigationButtonAction?(.cancel, nil, nil)
                                }, completed: {
                                    dismissStatus?()
                                    
                                    guard let strongSelf = self else {
                                        return
                                    }
                                    strongSelf.performNavigationButtonAction?(.cancel, nil, nil)
                                }))
                            } else {
                                strongSelf.performNavigationButtonAction?(.cancel, nil, nil)
                            }
                        } else if let botInfo = peer.botInfo, botInfo.flags.contains(.canEdit), let cachedData = data.cachedData as? CachedUserData, let editableBotInfo = cachedData.editableBotInfo {
                            let firstName = strongSelf.headerNode.editingContentNode.editingTextForKey(.firstName) ?? ""
                            let bio = strongSelf.headerNode.editingContentNode.editingTextForKey(.description)
                            if let bio = bio {
                                if Int32(bio.count) > strongSelf.context.userLimits.maxAboutLength {
                                    for (_, section) in strongSelf.editingSections {
                                        section.animateErrorIfNeeded()
                                    }
                                    strongSelf.hapticFeedback.error()
                                    return
                                }
                            }
                            let peerName = editableBotInfo.name
                            let peerBio = editableBotInfo.about
                            
                            if firstName != peerName || (bio ?? "") != peerBio {
                                var updateNameSignal: Signal<Void, NoError> = .complete()
                                var hasProgress = false
                                if firstName != peerName {
                                    updateNameSignal = context.engine.peers.updateBotName(peerId: peer.id, name: firstName)
                                    |> `catch` { _ -> Signal<Void, NoError> in
                                        return .complete()
                                    }
                                    hasProgress = true
                                }
                                var updateBioSignal: Signal<Void, NoError> = .complete()
                                if let bio = bio, bio != peerBio {
                                    updateBioSignal = context.engine.peers.updateBotAbout(peerId: peer.id, about: bio)
                                    |> `catch` { _ -> Signal<Void, NoError> in
                                        return .complete()
                                    }
                                    hasProgress = true
                                }
                                
                                var dismissStatus: (() -> Void)?
                                let statusController = OverlayStatusController(theme: strongSelf.presentationData.theme, type: .loading(cancelled: {
                                    dismissStatus?()
                                }))
                                dismissStatus = { [weak statusController] in
                                    self?.activeActionDisposable.set(nil)
                                    statusController?.dismiss()
                                }
                                if hasProgress {
                                    strongSelf.controller?.present(statusController, in: .window(.root))
                                }
                                strongSelf.activeActionDisposable.set((combineLatest(updateNameSignal, updateBioSignal) |> deliverOnMainQueue
                                |> deliverOnMainQueue).startStrict(completed: {
                                    dismissStatus?()
                                    
                                    guard let strongSelf = self else {
                                        return
                                    }
                                    strongSelf.performNavigationButtonAction?(.cancel, nil, nil)
                                }))
                            } else {
                                strongSelf.performNavigationButtonAction?(.cancel, nil, nil)
                            }
                        } else if data.isContact {
                            let firstName = strongSelf.headerNode.editingContentNode.editingTextForKey(.firstName) ?? ""
                            let lastName = strongSelf.headerNode.editingContentNode.editingTextForKey(.lastName) ?? ""
                            
                            let note = strongSelf.state.updatingNote
                            
                            let firstNameUpdated = (peer.firstName ?? "") != firstName
                            let lastNameUpdated = (peer.lastName ?? "") != lastName
                            var noteUpdated = false
                            
                            if let cachedData = data.cachedData as? CachedUserData {
                                if let note {
                                    let updatedEntities = generateChatInputTextEntities(note)
                                    if note.string != (cachedData.note?.text ?? "") || updatedEntities != (cachedData.note?.entities ?? []) {
                                        noteUpdated = true
                                    }
                                }
                            }
                            
                            if firstNameUpdated || lastNameUpdated || noteUpdated {
                                if firstName.isEmpty && lastName.isEmpty {
                                    strongSelf.hapticFeedback.error()
                                    strongSelf.headerNode.editingContentNode.shakeTextForKey(.firstName)
                                } else {
                                    var dismissStatus: (() -> Void)?
                                    let statusController = OverlayStatusController(theme: strongSelf.presentationData.theme, type: .loading(cancelled: {
                                        dismissStatus?()
                                    }))
                                    dismissStatus = { [weak statusController] in
                                        self?.activeActionDisposable.set(nil)
                                        statusController?.dismiss()
                                    }
                                    strongSelf.controller?.present(statusController, in: .window(.root))
                                    
                                    enum ContactUpdateError {
                                        case generic
                                    }
                                    let nameUpdateSignal: Signal<Never, ContactUpdateError>
                                    if firstNameUpdated || lastNameUpdated {
                                        nameUpdateSignal = context.engine.contacts.updateContactName(peerId: peer.id, firstName: firstName, lastName: lastName)
                                        |> mapError { _ -> ContactUpdateError in
                                            return .generic
                                        }
                                        |> ignoreValues
                                    } else {
                                        nameUpdateSignal = .complete()
                                    }

                                    let noteUpdateSignal: Signal<Never, ContactUpdateError>
                                    if noteUpdated, let note {
                                        let entities = generateChatInputTextEntities(note)
                                        noteUpdateSignal = context.engine.contacts.updateContactNote(peerId: peer.id, text: note.string, entities: entities)
                                        |> mapError { _ -> ContactUpdateError in
                                            return .generic
                                        }
                                    } else {
                                        noteUpdateSignal = .complete()
                                    }
                                    
                                    strongSelf.activeActionDisposable.set(combineLatest(queue: Queue.mainQueue(), nameUpdateSignal, noteUpdateSignal).startStrict(error: { _ in
                                        dismissStatus?()
                                        
                                        guard let strongSelf = self else {
                                            return
                                        }
                                        strongSelf.performNavigationButtonAction?(.cancel, nil, nil)
                                    }, completed: {
                                        dismissStatus?()
                                        
                                        guard let strongSelf = self else {
                                            return
                                        }
                                        let context = strongSelf.context
                                        
                                        let _ = (getUserPeer(engine: context.engine, peerId: peer.id)
                                        |> mapToSignal { peer -> Signal<Void, NoError> in
                                            guard case let .user(peer) = peer, let phone = peer.phone, !phone.isEmpty else {
                                                return .complete()
                                            }
                                            return (context.sharedContext.contactDataManager?.basicDataForNormalizedPhoneNumber(DeviceContactNormalizedPhoneNumber(rawValue: formatPhoneNumber(context: context, number: phone))) ?? .single([]))
                                            |> take(1)
                                            |> mapToSignal { records -> Signal<Void, NoError> in
                                                var signals: [Signal<DeviceContactExtendedData?, NoError>] = []
                                                if let contactDataManager = context.sharedContext.contactDataManager {
                                                    for (id, basicData) in records {
                                                        signals.append(contactDataManager.appendContactData(DeviceContactExtendedData(basicData: DeviceContactBasicData(firstName: firstName, lastName: lastName, phoneNumbers: basicData.phoneNumbers), middleName: "", prefix: "", suffix: "", organization: "", jobTitle: "", department: "", emailAddresses: [], urls: [], addresses: [], birthdayDate: nil, socialProfiles: [], instantMessagingProfiles: [], note: ""), to: id))
                                                    }
                                                }
                                                return combineLatest(signals)
                                                |> mapToSignal { _ -> Signal<Void, NoError> in
                                                    return .complete()
                                                }
                                            }
                                        }).startStandalone()
                                        strongSelf.performNavigationButtonAction?(.cancel, nil, nil)
                                    }))
                                }
                            } else {
                                strongSelf.performNavigationButtonAction?(.cancel, nil, nil)
                            }
                        } else {
                            strongSelf.performNavigationButtonAction?(.cancel, nil, nil)
                        }
                    } else if case let .legacyGroup(group) = data.peer, canEditPeerInfo(context: strongSelf.context, peer: data.peer, chatLocation: chatLocation, threadData: data.threadData) {
                        let title = strongSelf.headerNode.editingContentNode.editingTextForKey(.title) ?? ""
                        let description = strongSelf.headerNode.editingContentNode.editingTextForKey(.description) ?? ""
                        
                        if title.isEmpty {
                            strongSelf.hapticFeedback.error()
                            
                            strongSelf.headerNode.editingContentNode.shakeTextForKey(.title)
                        } else {
                            var updateDataSignals: [Signal<Never, Void>] = []
                            
                            var hasProgress = false
                            if title != group.title {
                                updateDataSignals.append(
                                    strongSelf.context.engine.peers.updatePeerTitle(peerId: group.id, title: title)
                                    |> ignoreValues
                                    |> mapError { _ in return Void() }
                                )
                                hasProgress = true
                            }
                            if description != (data.cachedData as? CachedGroupData)?.about {
                                updateDataSignals.append(
                                    strongSelf.context.engine.peers.updatePeerDescription(peerId: group.id, description: description.isEmpty ? nil : description)
                                    |> ignoreValues
                                    |> mapError { _ in return Void() }
                                )
                                hasProgress = true
                            }
                            var dismissStatus: (() -> Void)?
                            let statusController = OverlayStatusController(theme: strongSelf.presentationData.theme, type: .loading(cancelled: {
                                dismissStatus?()
                            }))
                            dismissStatus = { [weak statusController] in
                                self?.activeActionDisposable.set(nil)
                                statusController?.dismiss()
                            }
                            if hasProgress {
                                strongSelf.controller?.present(statusController, in: .window(.root))
                            }
                            strongSelf.activeActionDisposable.set((combineLatest(updateDataSignals)
                            |> deliverOnMainQueue).startStrict(error: { _ in
                                dismissStatus?()
                                
                                guard let strongSelf = self else {
                                    return
                                }
                                strongSelf.performNavigationButtonAction?(.cancel, nil, nil)
                            }, completed: {
                                dismissStatus?()
                                
                                guard let strongSelf = self else {
                                    return
                                }
                                strongSelf.performNavigationButtonAction?(.cancel, nil, nil)
                            }))
                        }
                    } else if case let .channel(channel) = data.peer, canEditPeerInfo(context: strongSelf.context, peer: data.peer, chatLocation: strongSelf.chatLocation, threadData: data.threadData) {
                        let title = strongSelf.headerNode.editingContentNode.editingTextForKey(.title) ?? ""
                        let description = strongSelf.headerNode.editingContentNode.editingTextForKey(.description) ?? ""
                        
                        let proceed: () -> Void = {
                            guard let strongSelf = self else {
                                return
                            }
                            
                            if title.isEmpty {
                                strongSelf.headerNode.editingContentNode.shakeTextForKey(.title)
                            } else {
                                var updateDataSignals: [Signal<Never, Void>] = []
                                var hasProgress = false
                                if title != channel.title {
                                    updateDataSignals.append(
                                        strongSelf.context.engine.peers.updatePeerTitle(peerId: channel.id, title: title)
                                        |> ignoreValues
                                        |> mapError { _ in return Void() }
                                    )
                                    hasProgress = true
                                }
                                if description != (data.cachedData as? CachedChannelData)?.about {
                                    updateDataSignals.append(
                                        strongSelf.context.engine.peers.updatePeerDescription(peerId: channel.id, description: description.isEmpty ? nil : description)
                                        |> ignoreValues
                                        |> mapError { _ in return Void() }
                                    )
                                    hasProgress = true
                                }
                                
                                var dismissStatus: (() -> Void)?
                                let statusController = OverlayStatusController(theme: strongSelf.presentationData.theme, type: .loading(cancelled: {
                                    dismissStatus?()
                                }))
                                dismissStatus = { [weak statusController] in
                                    self?.activeActionDisposable.set(nil)
                                    statusController?.dismiss()
                                }
                                if hasProgress {
                                    strongSelf.controller?.present(statusController, in: .window(.root))
                                }
                                strongSelf.activeActionDisposable.set((combineLatest(updateDataSignals)
                                |> deliverOnMainQueue).startStrict(error: { _ in
                                    dismissStatus?()
                                    
                                    guard let strongSelf = self else {
                                        return
                                    }
                                    strongSelf.performNavigationButtonAction?(.cancel, nil, nil)
                                }, completed: {
                                    dismissStatus?()
                                    
                                    guard let strongSelf = self else {
                                        return
                                    }
                                    strongSelf.performNavigationButtonAction?(.cancel, nil, nil)
                                }))
                            }
                        }
                        
                        proceed()
                    } else {
                        strongSelf.performNavigationButtonAction?(.cancel, nil, nil)
                    }
                } else {
                    strongSelf.state = strongSelf.state.withIsEditing(false).withUpdatingBio(nil).withUpdatingBirthDate(nil).withIsEditingBirthDate(false).withUpdatingNote(nil)
                    if let (layout, navigationHeight) = strongSelf.validLayout {
                        strongSelf.scrollNode.view.setContentOffset(CGPoint(), animated: false)
                        strongSelf.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .immediate, additive: false)
                    }
                    strongSelf.crossDissolveContentExceptNavigationBar()
                }
                (strongSelf.controller?.parent as? TabBarController)?.updateIsTabBarHidden(false, transition: .animated(duration: 0.3, curve: .linear))
            case .select:
                strongSelf.state = strongSelf.state.withSelectedMessageIds(Set())
                if let (layout, navigationHeight) = strongSelf.validLayout {
                    strongSelf.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .animated(duration: 0.4, curve: .spring), additive: false)
                }
                strongSelf.chatInterfaceInteraction.selectionState = strongSelf.state.selectedMessageIds.flatMap { ChatInterfaceSelectionState(selectedIds: $0) }
                strongSelf.paneContainerNode.updateSelectedMessageIds(strongSelf.state.selectedMessageIds, animated: true)
            case .selectionDone:
                strongSelf.state = strongSelf.state.withSelectedMessageIds(nil).withSelectedStoryIds(nil).withPaneIsReordering(false)
                if let (layout, navigationHeight) = strongSelf.validLayout {
                    strongSelf.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .animated(duration: 0.4, curve: .spring), additive: false)
                }
                strongSelf.chatInterfaceInteraction.selectionState = strongSelf.state.selectedMessageIds.flatMap { ChatInterfaceSelectionState(selectedIds: $0) }
                strongSelf.paneContainerNode.updateSelectedMessageIds(strongSelf.state.selectedMessageIds, animated: true)
                strongSelf.paneContainerNode.updateSelectedStoryIds(strongSelf.state.selectedStoryIds, animated: true)
                strongSelf.paneContainerNode.updatePaneIsReordering(isReordering: strongSelf.state.paneIsReordering, animated: true)
            case .search, .searchWithTags, .standaloneSearch:
                strongSelf.activateSearch()
            case .more:
                guard let source else {
                    return
                }
                if let currentPaneKey = strongSelf.paneContainerNode.currentPaneKey {
                    switch currentPaneKey {
                    case .savedMessagesChats:
                        if let controller = strongSelf.controller {
                            PeerInfoChatMenus.openSavedMessagesMoreMenu(context: strongSelf.context, sourceController: controller, isViewingAsTopics: true, showViewModeActions: true, sourceView: strongSelf.navigationMenuSourceView(source), gesture: gesture)
                        }
                    case .savedMessages:
                        if let controller = strongSelf.controller {
                            PeerInfoChatMenus.openSavedMessagesMoreMenu(context: strongSelf.context, sourceController: controller, isViewingAsTopics: false, showViewModeActions: false, sourceView: strongSelf.navigationMenuSourceView(source), gesture: gesture)
                        }
                    default:
                        strongSelf.displayMediaGalleryContextMenu(source: source, gesture: gesture)
                    }
                }
            case .sort:
                guard let source else {
                    return
                }
                if let currentPaneKey = strongSelf.paneContainerNode.currentPaneKey, case .gifts = currentPaneKey {
                    strongSelf.displayGiftsContextMenu(source: source, gesture: gesture)
                }
            case .giftManager:
                if let pane = strongSelf.paneContainerNode.currentPane?.node as? PeerInfoGiftsPaneNode {
                    pane.openGiftManager()
                }
            case .qrCode:
                strongSelf.openQrCode(fromNavigationButton: true)
            case .postStory:
                if let source, let gesture, PatchgramRuntime.storyPoster, strongSelf.peerId == strongSelf.context.account.peerId {
                    strongSelf.displayPostStoryContextMenu(source: source, gesture: gesture)
                } else {
                    var sourceFrame: CGRect?
                    if let source {
                        sourceFrame = source.view.convert(source.bounds, to: strongSelf.view)
                    } else if let view = strongSelf.navigationButtonView(for: .postStory) {
                        sourceFrame = view.convert(view.bounds, to: strongSelf.view)
                    }
                    strongSelf.openPostStory(sourceFrame: sourceFrame)
                }
            case .editPhoto, .editVideo, .moreSearchSort:
                break
            }
        }
        self.headerNode.navigationButtonContainer.performAction = { [weak self] key, source, gesture in
            self?.performNavigationButtonAction?(key, source, gesture)
        }
        self.patchgramPostStoryButton.action = { [weak self] _, gesture in
            guard let self else { return }
            self.performNavigationButtonAction?(.postStory, self.patchgramPostStoryButton.contextSourceNode, gesture)
        }
        self.navigationItems.performAction = { [weak self] key in
            self?.performNavigationButtonAction?(key, nil, nil)
        }
        self.navigationIconButton.action = { [weak self] source, gesture in
            guard let self, let key = self.navigationItems.appliedSlotKey else {
                return
            }
            self.performNavigationButtonAction?(key, source, gesture)
        }
        self.headerNode.updateNavigationGlass = { [weak self] glass, transition in
            self?.applyNavigationGlass(glass, transition: transition)
        }
        self.headerNode.updateNavigationRowHidden = { [weak self] hidden, transition in
            self?.controller?.navigationBar?.setRowHiddenByScreen(hidden || PatchgramDesign.isLegacyDesignEnabled, transition: transition)
        }
        
        self.headerNode.updateUnderHeaderContentsAlpha = { [weak self] alpha, transition in
            guard let self else {
                return
            }
            self.underHeaderContentsAlpha = alpha
            if !self.state.isEditing {
                for (_, section) in self.regularSections {
                    transition.updateAlpha(node: section, alpha: alpha)
                }
            }
        }
        
        let screenData: Signal<PeerInfoScreenData, NoError>
        if self.isSettings {
            self.notificationExceptions.set(.single(NotificationExceptionsList(peers: [:], settings: [:]))
            |> then(
                context.engine.peers.notificationExceptionsList()
                |> map(Optional.init)
            ))
            self.privacySettings.set(.single(nil) |> then(context.engine.privacy.requestAccountPrivacySettings() |> map(Optional.init)))
            self.archivedPacks.set(.single(nil) |> then(context.engine.stickers.archivedStickerPacks() |> map(Optional.init)))
            self.twoStepAccessConfiguration.set(.single(nil) |> then(context.engine.auth.twoStepVerificationConfiguration()
            |> map { value -> TwoStepVerificationAccessConfiguration? in
                return TwoStepVerificationAccessConfiguration(configuration: value, password: nil)
            }))
            
            let hasPassport = self.twoStepAuthData.get()
            |> map { data -> Bool in
                return data?.hasSecretValues ?? false
            }
                        
            screenData = peerInfoScreenSettingsData(context: context, peerId: peerId, accountsAndPeers: self.accountsAndPeers.get(), activeSessionsContextAndCount: self.activeSessionsContextAndCount.get(), notificationExceptions: self.notificationExceptions.get(), privacySettings: self.privacySettings.get(), archivedStickerPacks: self.archivedPacks.get(), hasPassport: hasPassport, starsContext: starsContext, tonContext: tonContext)
            
            
            self.headerNode.displayCopyContextMenu = { [weak self] node, copyPhone, copyUsername in
                guard let strongSelf = self, let data = strongSelf.data, case let .user(user) = data.peer else {
                    return
                }
                var actions: [ContextMenuAction] = []
                if copyPhone, let phone = user.phone, !phone.isEmpty {
                    actions.append(ContextMenuAction(content: .text(title: strongSelf.presentationData.strings.Settings_CopyPhoneNumber, accessibilityLabel: strongSelf.presentationData.strings.Settings_CopyPhoneNumber), action: { [weak self] in
                        if let strongSelf = self {
                            UIPasteboard.general.string = formatPhoneNumber(context: strongSelf.context, number: phone)
                            
                            let presentationData = strongSelf.context.sharedContext.currentPresentationData.with { $0 }
                            strongSelf.controller?.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: presentationData.strings.Conversation_PhoneCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
                        }
                    }))
                }
                
                if copyUsername, let username = user.addressName, !username.isEmpty {
                    actions.append(ContextMenuAction(content: .text(title: strongSelf.presentationData.strings.Settings_CopyUsername, accessibilityLabel: strongSelf.presentationData.strings.Settings_CopyUsername), action: { [weak self] in
                        UIPasteboard.general.string = "@\(username)"
                        
                        if let strongSelf = self {
                            let presentationData = strongSelf.context.sharedContext.currentPresentationData.with { $0 }
                            strongSelf.controller?.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: presentationData.strings.Conversation_UsernameCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
                        }
                    }))
                }
                
                let contextMenuController = makeContextMenuController(actions: actions)
                strongSelf.controller?.present(contextMenuController, in: .window(.root), with: ContextMenuControllerPresentationArguments(sourceNodeAndRect: { [weak self] in
                    if let strongSelf = self {
                        return (node, node.bounds.insetBy(dx: 0.0, dy: -2.0), strongSelf, strongSelf.view.bounds)
                    } else {
                        return nil
                    }
                }))
            }
            
            var previousTimestamp: Double?
            self.headerNode.displayPremiumIntro = { [weak self] sourceView, _, _, _ in
                guard let strongSelf = self else {
                    return
                }
                let currentTimestamp = CACurrentMediaTime()
                if let previousTimestamp, currentTimestamp < previousTimestamp + 1.0 {
                    return
                }
                previousTimestamp = currentTimestamp
                
                let animationCache = context.animationCache
                let animationRenderer = context.animationRenderer
                
                strongSelf.emojiStatusSelectionController?.dismiss()
                var selectedItems = Set<EngineMedia.Id>()
                var currentSelectedFileId: Int64?
                var topStatusTitle = strongSelf.presentationData.strings.PeerStatusSetup_NoTimerTitle
                if let peer = strongSelf.data?.peer {
                    if let emojiStatus = peer.emojiStatus {
                        selectedItems.insert(EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: emojiStatus.fileId))
                        currentSelectedFileId = emojiStatus.fileId
                        
                        if let timestamp = emojiStatus.expirationDate {
                            topStatusTitle = peerStatusExpirationString(statusTimestamp: timestamp, relativeTo: Int32(Date().timeIntervalSince1970), strings: strongSelf.presentationData.strings, dateTimeFormat: strongSelf.presentationData.dateTimeFormat)
                        }
                    }
                }
                
                let emojiStatusSelectionController = EmojiStatusSelectionController(
                    context: strongSelf.context,
                    mode: .statusSelection,
                    sourceView: sourceView,
                    emojiContent: EmojiPagerContentComponent.emojiInputData(
                        context: strongSelf.context,
                        animationCache: animationCache,
                        animationRenderer: animationRenderer,
                        isStandalone: false,
                        subject: .status,
                        hasTrending: false,
                        topReactionItems: [],
                        areUnicodeEmojiEnabled: false,
                        areCustomEmojiEnabled: true,
                        chatPeerId: strongSelf.context.account.peerId,
                        selectedItems: selectedItems,
                        topStatusTitle: topStatusTitle
                    ),
                    currentSelection: currentSelectedFileId,
                    destinationItemView: { [weak sourceView] in
                        return sourceView
                    }
                )
                emojiStatusSelectionController.pushController = { [weak self] c in
                    self?.controller?.push(c)
                }
                strongSelf.emojiStatusSelectionController = emojiStatusSelectionController
                strongSelf.controller?.present(emojiStatusSelectionController, in: .window(.root))
            }
        } else {
            if peerId == context.account.peerId {
                self.privacySettings.set(.single(nil) |> then(context.engine.privacy.requestAccountPrivacySettings() |> map(Optional.init)))
            } else {
                self.privacySettings.set(.single(nil))
            }
            
            var switchToUpgradableGifts = false
            if let switchToGiftsTarget, case .upgradable = switchToGiftsTarget {
                switchToUpgradableGifts = true
            }
            
            screenData = peerInfoScreenData(context: context, peerId: peerId, strings: self.presentationData.strings, dateTimeFormat: self.presentationData.dateTimeFormat, isSettings: self.isSettings, isMyProfile: self.isMyProfile, hintGroupInCommon: hintGroupInCommon, existingRequestsContext: requestsContext, existingProfileGiftsContext: profileGiftsContext, existingProfileGiftsCollectionsContext: nil, chatLocation: self.chatLocation, chatLocationContextHolder: self.chatLocationContextHolder, sharedMediaFromForumTopic: self.sharedMediaFromForumTopic, privacySettings: self.privacySettings.get(), forceHasGifts: initialPaneKey == .gifts, switchToUpgradableGifts: switchToUpgradableGifts, hidesSavedMessagesChats: controller.hidesSavedMessagesChats, waitsForUncachedStories: true)
                       
            var previousTimestamp: Double?
            self.headerNode.displayPremiumIntro = { [weak self] sourceView, peerStatus, emojiStatusFileAndPack, white in
                guard let strongSelf = self, let peer = strongSelf.data?.peer else {
                    return
                }
                let currentTimestamp = CACurrentMediaTime()
                if let previousTimestamp, currentTimestamp < previousTimestamp + 1.0 {
                    return
                }
                previousTimestamp = currentTimestamp
                
                let premiumConfiguration = PremiumConfiguration.with(appConfiguration: strongSelf.context.currentAppConfiguration.with { $0 })
                guard !premiumConfiguration.isPremiumDisabled else {
                    return
                }
                
                let source: Signal<PremiumSource, NoError>
                if let peerStatus = peerStatus {
                    source = emojiStatusFileAndPack
                    |> take(1)
                    |> map { emojiStatusFileAndPack -> PremiumSource in
                        return .emojiStatus(peer.id, peerStatus.fileId, emojiStatusFileAndPack?.0, emojiStatusFileAndPack?.1)
                    }
                } else {
                    source = .single(.profile(strongSelf.peerId))
                }
                
                let _ = (source
                |> deliverOnMainQueue).startStandalone(next: { [weak self] source in
                    guard let strongSelf = self else {
                        return
                    }
                    let controller = PremiumIntroScreen(context: strongSelf.context, source: source)
                    controller.sourceView = sourceView
                    controller.containerView = strongSelf.controller?.navigationController?.view
                    controller.animationColor = white ? .white : strongSelf.presentationData.theme.list.itemAccentColor
                    strongSelf.controller?.push(controller)
                })
            }
            
            self.headerNode.displayUniqueGiftInfo = { [weak self] sourceView, text in
                guard let self, self.controller != nil else {
                    return
                }
                // Shown once an expansion has returned the header (else it shows under the lent avatar), pointing at
                // the status icon where it is then.
                self.performAfterExpansion { [weak self, weak sourceView] in
                    guard let self, let sourceView else {
                        return
                    }
                    self.presentUniqueGiftInfo(sourceView: sourceView, text: text)
                }
            }
            
            self.headerNode.displayStatusPremiumIntro = { [weak self] in
                guard let self else {
                    return
                }
                let controller = self.context.sharedContext.makePremiumPrivacyControllerController(context: self.context, subject: .presence, peerId: self.peerId)
                self.controller?.push(controller)
            }
            
            self.headerNode.displayAvatarContextMenu = { [weak self] node, gesture in
                guard let strongSelf = self, let peer = strongSelf.data?.peer else {
                    return
                }
                
                var isPersonal = false
                var currentIsVideo = false
                let item = strongSelf.headerNode.avatarListNode.listContainerNode.currentItemNode?.item
                if let item = item, case let .image(_, representations, videoRepresentations, _, _, _) = item {
                    if representations.first?.representation.isPersonal == true {
                        isPersonal = true
                    }
                    currentIsVideo = !videoRepresentations.isEmpty
                }
                guard !isPersonal else {
                    return
                }
                
                let items: [ContextMenuItem] = [
                    .action(ContextMenuActionItem(text: currentIsVideo ? strongSelf.presentationData.strings.PeerInfo_ReportProfileVideo : strongSelf.presentationData.strings.PeerInfo_ReportProfilePhoto, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Report"), color: theme.actionSheet.primaryTextColor)
                    }, action: { [weak self] c, f in                        
                        if let strongSelf = self, let parent = strongSelf.controller {
                            presentPeerReportOptions(context: context, parent: parent, contextController: c, subject: .profilePhoto(peer.id, 0, sourceMessageId: strongSelf.sourceMessageId), completion: { _, _ in })
                        }
                    }))
                ]
                
                let galleryController = AvatarGalleryController(context: strongSelf.context, peer: peer, remoteEntries: nil, replaceRootController: { controller, ready in
                }, synchronousLoad: true)
                galleryController.setHintWillBePresentedInPreviewingContext(true)
                
                let contextController = makeContextController(presentationData: strongSelf.presentationData, source: .controller(ContextControllerContentSourceImpl(controller: galleryController, sourceNode: node)), items: .single(ContextController.Items(content: .list(items))), gesture: gesture)
                strongSelf.controller?.presentInGlobalOverlay(contextController)
            }
            
            self.headerNode.displayEmojiPackTooltip = { [weak self] in
                guard let strongSelf = self, let threadData = strongSelf.data?.threadData else {
                    return
                }
                
                let premiumConfiguration = PremiumConfiguration.with(appConfiguration: strongSelf.context.currentAppConfiguration.with { $0 })
                guard !premiumConfiguration.isPremiumDisabled else {
                    return
                }
                
                if let icon = threadData.info.icon, icon != 0 {
                    let _ = (strongSelf.context.engine.stickers.resolveInlineStickers(fileIds: [icon])
                    |> deliverOnMainQueue).startStandalone(next: { [weak self] files in
                        if let file = files.first?.value {
                            var stickerPackReference: StickerPackReference?
                            for attribute in file.attributes {
                                if case let .CustomEmoji(_, _, _, packReference) = attribute {
                                    stickerPackReference = packReference
                                    break
                                }
                            }
                            
                            if let stickerPackReference = stickerPackReference {
                                let _ = (strongSelf.context.engine.stickers.loadedStickerPack(reference: stickerPackReference, forceActualized: false)
                                |> deliverOnMainQueue).startStandalone(next: { [weak self] stickerPack in
                                    if let strongSelf = self, case let .result(info, _, _) = stickerPack {
                                        strongSelf.controller?.present(UndoOverlayController(presentationData: strongSelf.presentationData, content: .sticker(context: strongSelf.context, file: file, loop: true, title: nil, text: strongSelf.presentationData.strings.PeerInfo_TopicIconInfoText(info.title).string, undoText: strongSelf.presentationData.strings.Stickers_PremiumPackView, customAction: nil), elevatedLayout: false, action: { [weak self] action in
                                            if let strongSelf = self, action == .undo {
                                                strongSelf.presentEmojiList(packReference: stickerPackReference)
                                            }
                                            return false
                                        }), in: .current)
                                    }
                                })
                            }
                        }
                    })
                }
            }
            
            self.headerNode.navigateToForum = { [weak self] in
                guard let self, let navigationController = self.controller?.navigationController as? NavigationController, let peer = self.data?.peer else {
                    return
                }
                self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: self.context, chatLocation: .peer(peer)))
            }

            if [Namespaces.Peer.CloudGroup, Namespaces.Peer.CloudChannel].contains(peerId.namespace) {
                self.displayAsPeersPromise.set(context.engine.calls.cachedGroupCallDisplayAsAvailablePeers(peerId: peerId))
            }
        }
        
        self.headerNode.openUniqueGift = { [weak self] _, slug in
            guard let self, let profileGifts = self.data?.profileGiftsContext else {
                return
            }
            var found = false
            if let state = profileGifts.currentState {
                for gift in state.gifts {
                    if case let .unique(uniqueGift) = gift.gift, uniqueGift.slug == slug {
                        found = true
                        
                        let controller = GiftViewScreen(
                            context: self.context,
                            subject: .profileGift(self.peerId, gift),
                            profileGiftsContext: profileGifts,
                            updateSavedToProfile: { [weak profileGifts] reference, added in
                                guard let profileGifts else {
                                    return
                                }
                                profileGifts.updateStarGiftAddedToProfile(reference: reference, added: added)
                            },
                            convertToStars: { [weak profileGifts] reference in
                                guard let profileGifts else {
                                    return
                                }
                                profileGifts.convertStarGift(reference: reference)
                            },
                            dropOriginalDetails: { [weak profileGifts] reference in
                                guard let profileGifts else {
                                    return .complete()
                                }
                                return profileGifts.dropOriginalDetails(reference: reference)
                            },
                            transferGift: { [weak profileGifts] prepaid, reference, peerId in
                                guard let profileGifts else {
                                    return .complete()
                                }
                                return profileGifts.transferStarGift(prepaid: prepaid, reference: reference, peerId: peerId)
                            },
                            upgradeGift: { [weak profileGifts] formId, reference, keepOriginalInfo in
                                guard let profileGifts else {
                                    return .never()
                                }
                                return profileGifts.upgradeStarGift(formId: formId, reference: reference, keepOriginalInfo: keepOriginalInfo)
                            },
                            buyGift: { [weak profileGifts] slug, peerId, price, hideName, text, entities in
                                guard let profileGifts else {
                                    return .never()
                                }
                                return profileGifts.buyStarGift(slug: slug, peerId: peerId, price: price, hideName: hideName, text: text, entities: entities)
                            },
                            shareStory: { [weak self] uniqueGift in
                                guard let self, let controller = self.controller else {
                                    return
                                }
                                Queue.mainQueue().after(0.15) {
                                    let shareController = self.context.sharedContext.makeStorySharingScreen(context: self.context, subject: .gift(uniqueGift), parentController: controller)
                                    controller.push(shareController)
                                }
                            }
                        )
                        self.controller?.push(controller)
                        
                        break
                    }
                }
            }
            if !found {
                self.openUrl(url: "https://t.me/nft/\(slug)", concealed: false, external: false)
            }
        }
        
        self.headerNode.avatarListNode.listContainerNode.currentIndexUpdated = { [weak self] in
            self?.updateNavigation(transition: .immediate, additive: true, animateHeader: true)
        }
        
        let reactionSourceMessage: Signal<EngineMessage?, NoError>
        if let reactionSourceMessageId = self.reactionSourceMessageId {
            reactionSourceMessage = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: reactionSourceMessageId))
        } else {
            reactionSourceMessage = .single(nil)
        }

        self.dataDisposable = combineLatest(
            queue: Queue.mainQueue(),
            screenData,
            self.forceIsContactPromise.get(),
            reactionSourceMessage
        ).startStrict(next: { [weak self] data, forceIsContact, reactionSourceMessage in
            guard let strongSelf = self else {
                return
            }

            var canDeleteReaction = false
            if let sourceMessage = reactionSourceMessage?._asMessage(), let reactionPeerId = data.peer?.id, let channel = sourceMessage.peers[sourceMessage.id.peerId] as? TelegramChannel, channel.hasPermission(.deleteAllMessages) {
                for attribute in sourceMessage.attributes {
                    guard let attribute = attribute as? ReactionsMessageAttribute else {
                        continue
                    }
                    if attribute.recentPeers.contains(where: { $0.peerId == reactionPeerId }) || attribute.topPeers.contains(where: { $0.peerId == reactionPeerId }) {
                        canDeleteReaction = true
                        break
                    }
                }
            }
            strongSelf.canDeleteReaction = canDeleteReaction

            if data.isContact && forceIsContact {
                strongSelf.forceIsContactPromise.set(false)
            } else {
                data.forceIsContact = forceIsContact
            }
            strongSelf.updateData(data)
            strongSelf.cachedDataPromise.set(.single(data.cachedData))
        })
        
        self.customStatusDisposable = (self.customStatusPromise.get()
        |> deliverOnMainQueue).startStrict(next: { [weak self] value in
            guard let strongSelf = self else {
                return
            }
            strongSelf.customStatusData = value
            if let (layout, navigationHeight) = strongSelf.validLayout {
                strongSelf.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .immediate)
            }
        })

        self.refreshMessageTagStatsDisposable = context.engine.messages.refreshMessageTagStats(peerId: peerId, threadId: chatLocation.threadId, tags: [.video, .photo, .gif, .music, .voiceOrInstantVideo, .webPage, .file, .polls]).startStrict()
        
        if peerId.namespace == Namespaces.Peer.CloudChannel {
            self.translationStateDisposable = (chatTranslationState(context: context, peerId: peerId, threadId: nil)
            |> deliverOnMainQueue).startStrict(next: { [weak self] translationState in
                self?.translationState = translationState
            })
            
            let _ = context.engine.peers.requestRecommendedChannels(peerId: peerId, forceUpdate: true).startStandalone()
            
            self.boostStatusDisposable = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            |> mapToSignal { peer -> Signal<ChannelBoostStatus?, NoError> in
                if case let .channel(channel) = peer {
                    if case .broadcast = channel.info, (channel.flags.contains(.isCreator) || channel.adminRights != nil) {
                        return context.engine.peers.getChannelBoostStatus(peerId: peerId)
                    } else if case .group = channel.info {
                        return context.engine.peers.getChannelBoostStatus(peerId: peerId)
                    }
                }
                return .single(nil)
            }
            |> deliverOnMainQueue).start(next: { [weak self] boostStatus in
                guard let self else {
                    return
                }
                self.boostStatus = boostStatus
            })
        }
        
        if peerId.namespace == Namespaces.Peer.CloudUser {
            let _ = context.engine.peers.requestRecommendedBots(peerId: peerId, forceUpdate: true).startStandalone()
        }
        
        // Patchgram: with stories hidden there is nothing to fetch them for. The screen is not shown
        // until the avatar, the first pane and the stories are all ready, and this one is a round
        // trip — so a profile opened for somebody nothing is cached about waited on a story list that
        // was then thrown away. `storiesReady` starts out true, so leaving it alone is the whole fix.
        //
        // Everything this block fills is already drawn behind the same switch: the ring around the
        // avatar, the previews in the avatar list, and opening stories from it.
        if !PatchgramRuntime.hideStories, peerId.namespace == Namespaces.Peer.CloudChannel || peerId.namespace == Namespaces.Peer.CloudUser {
            self.storiesReady.set(false)
            let expiringStoryList = PeerExpiringStoryListContext(account: context.account, peerId: peerId)
            self.expiringStoryList = expiringStoryList
            self.storyUploadProgressDisposable = (
                combineLatest(
                    queue: Queue.mainQueue(),
                    context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                    |> distinctUntilChanged,
                    context.engine.messages.allStoriesUploadProgress()
                    |> map { value -> Float? in
                        return value[peerId]
                    }
                    |> distinctUntilChanged
            )).startStrict(next: { [weak self] peer, value in
                guard let self else {
                    return
                }
                var mappedValue = value
                if let value {
                    mappedValue = max(0.027, value)
                }
                
                if self.headerNode.avatarListNode.avatarContainerNode.storyProgress != mappedValue {
                    self.headerNode.avatarListNode.avatarContainerNode.storyProgress = mappedValue
                    self.headerNode.avatarListNode.avatarContainerNode.updateStoryView(transition: .immediate, theme: self.presentationData.theme, peer: peer)
                }
            })
            self.expiringStoryListDisposable = (combineLatest(queue: .mainQueue(),
                context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)),
                expiringStoryList.state
            )
            |> deliverOnMainQueue).startStrict(next: { [weak self] peer, state in
                guard let self, let peer else {
                    return
                }
                self.expiringStoryListState = state
                if state.items.isEmpty {
                    self.headerNode.avatarListNode.avatarContainerNode.storyData = nil
                    self.headerNode.avatarListNode.listContainerNode.storyParams = nil
                } else {
                    let totalCount = state.items.count
                    var unseenCount = 0
                    for item in state.items {
                        if item.id > state.maxReadId {
                            unseenCount += 1
                        }
                    }
                    
                    self.headerNode.avatarListNode.avatarContainerNode.storyData = (totalCount, unseenCount, state.hasUnseenCloseFriends && peer.id != self.context.account.peerId, state.hasLiveItems)
                    self.headerNode.avatarListNode.listContainerNode.storyParams = (peer, state.items.prefix(3).compactMap { item -> EngineStoryItem? in
                        switch item {
                        case let .item(item):
                            return item
                        case .placeholder:
                            return nil
                        }
                    }, state.items.count, state.hasUnseen, state.hasUnseenCloseFriends)
                }
                
                self.storiesReady.set(true)
                
                self.requestLayout(animated: false)
                
                if self.headerNode.avatarListNode.openStories == nil {
                    self.headerNode.avatarListNode.openStories = { [weak self] in
                        guard let self else {
                            return
                        }
                        self.openStories(fromAvatar: false)
                    }
                }
            })
        }
        
        self.patchgramVisualBalanceDisposable = (patchgramSettingsSignal(accountManager: context.sharedContext.accountManager)
        |> map { sharedData -> [Bool] in
            let settings = sharedData
            return [settings.hideMyProfileVisualBalance, settings.hideOtherProfilesVisualBalance, settings.disableAllPaidVisuals && settings.disablePaidVisualsMoney]
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).startStrict(next: { [weak self] values in
            guard let self else { return }
            PatchgramRuntime.hideMyProfileVisualBalance = values[0]
            PatchgramRuntime.hideOtherProfilesVisualBalance = values[1]
            PatchgramRuntime.disablePaidVisualsMoney = values[2]
            self.requestLayout(animated: false)
        })

        // Patchgram "Copy/Save protected content". Re-apply on every change so a profile that is
        // already open follows the setting immediately, instead of waiting to be left and re-entered.
        self.patchgramCopyProtectionDisposable = (patchgramSettingsSignal(accountManager: context.sharedContext.accountManager)
        |> map { sharedData -> Bool in
            let settings = sharedData
            return settings.enableCopyProtectedContent && PatchgramRuntime.hasPremiumFeature(.protectedContent)
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).startStrict(next: { [weak self] value in
            guard let self else {
                return
            }
            self.patchgramAllowsCopyProtectedContent = value
            self.updatePatchgramCaptureProtection()
        })
    }
    
    // The stock client capture-protects the whole profile screen's layer, so the profile of a
    // copy-protected group exports as a blank page. Patchgram's "Copy/Save protected content" is
    // honoured here in the same shape as its other guard sites: `!allowed && protected`.
    private func updatePatchgramCaptureProtection() {
        let isCopyProtected = self.data.flatMap({ peerInfoIsCopyProtected(data: $0, sharedMediaFromForumTopic: self.sharedMediaFromForumTopic) }) ?? false
        setLayerDisableScreenshots(self.layer, !self.patchgramAllowsCopyProtectedContent && isCopyProtected)
    }
    
    /// The navigation bar, then the header (avatar, name, status), then the rows. The header's frame starts where the
    /// scroll node's does and the bar is added last, so UIKit's order would read the header after every row.
    override var screenAccessibilityElements: [Any]? {
        let headerView = self.headerNode.view
        let navigationBarView = self.controller?.navigationBar?.view
        var elements: [Any] = []
        if let navigationBarView, navigationBarView.superview === self.view {
            elements.append(navigationBarView)
        }
        if headerView.superview === self.view {
            elements.append(headerView)
        }
        for subview in self.view.subviews where subview !== headerView && subview !== navigationBarView {
            elements.append(subview)
        }
        return elements
    }
    
    deinit {
        self.dataDisposable?.dispose()
        self.walletStickersPreloadDisposable.dispose()
        self.hiddenMediaDisposable?.dispose()
        self.activeActionDisposable.dispose()
        self.logoutConfirmationDisposable.dispose()
        self.resolveUrlDisposable.dispose()
        self.hiddenAvatarRepresentationDisposable.dispose()
        self.toggleShouldChannelMessagesSignaturesDisposable.dispose()
        self.toggleMessageCopyProtectionDisposable.dispose()
        self.selectAddMemberDisposable.dispose()
        self.addMemberDisposable.dispose()
        self.preloadHistoryDisposable.dispose()
        self.shareThemePreloadDisposable.dispose()
        self.resolvePeerByNameDisposable?.dispose()
        self.navigationActionDisposable.dispose()
        self.enqueueMediaMessageDisposable.dispose()
        self.openSavedMusicDisposable.dispose()
        self.supportPeerDisposable.dispose()
        self.tipsPeerDisposable.dispose()
        self.shareStatusDisposable?.dispose()
        self.customStatusDisposable?.dispose()
        self.refreshMessageTagStatsDisposable?.dispose()
        self.forumTopicNotificationExceptionsDisposable?.dispose()
        self.translationStateDisposable?.dispose()
        self.copyProtectionTooltipController?.dismiss()
        self.expiringStoryListDisposable?.dispose()
        self.postingAvailabilityDisposable?.dispose()
        self.storyUploadProgressDisposable?.dispose()
        self.updateAvatarDisposable.dispose()
        self.joinChannelDisposable.dispose()
        self.boostStatusDisposable?.dispose()
        self.personalChannelsDisposable?.dispose()
        self.autoTranslateDisposable?.dispose()
        self.patchgramRegistrationDateDisposable?.dispose()
        self.patchgramChannelJoinDateDisposable?.dispose()
        self.patchgramCollectiblePriceDisposable?.dispose()
        self.patchgramMemberJoinTitleDisposable?.dispose()
        self.patchgramCopyProtectionDisposable?.dispose()
        self.patchgramVisualBalanceDisposable?.dispose()
    }
    
    override func didLoad() {
        super.didLoad()
                
        self.view.disablesInteractiveTransitionGestureRecognizerNow = { [weak self] in
            if let strongSelf = self {
                return strongSelf.state.isEditing
            } else {
                return false
            }
        }
    }
        
    var canAttachVideo: Bool?
    
    func activateEdit() {
        (self.controller?.parent as? TabBarController)?.updateIsTabBarHidden(true, transition: .animated(duration: 0.3, curve: .linear))
        self.state = self.state.withIsEditing(true)
        var updateOnCompletion = false
        if self.headerNode.isAvatarExpanded {
            updateOnCompletion = true
            self.headerNode.skipCollapseCompletion = true
            self.headerNode.avatarListNode.avatarContainerNode.canAttachVideo = false
            self.headerNode.editingContentNode.avatarNode.canAttachVideo = false
            self.headerNode.avatarListNode.listContainerNode.isCollapsing = true
            self.headerNode.updateIsAvatarExpanded(false, transition: .immediate)
        }
        if let (layout, navigationHeight) = self.validLayout {
            self.scrollNode.view.setContentOffset(CGPoint(), animated: false)
            self.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .immediate, additive: false)
        }
        self.crossDissolveContentExceptNavigationBar(completion: {
            if updateOnCompletion {
                self.headerNode.skipCollapseCompletion = false
                self.headerNode.avatarListNode.listContainerNode.isCollapsing = false
                self.headerNode.avatarListNode.avatarContainerNode.canAttachVideo = true
                self.headerNode.editingContentNode.avatarNode.canAttachVideo = true
                self.headerNode.editingContentNode.avatarNode.reset()
                if let (layout, navigationHeight) = self.validLayout {
                    self.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .immediate, additive: false)
                }
            }
        })
    }

    /// Cross-dissolves the screen into its new state (entering or leaving editing), its navigation bar excepted: the
    /// bar animates its own change in place, and a screen-wide `UIView.transition` would cover it with a still copy in
    /// which native glass draws as opaque white shapes holding the old buttons (Settings' Edit, 2026-10-16).
    private func crossDissolveContentExceptNavigationBar(completion: (() -> Void)? = nil) {
        let navigationBarView = self.controller?.navigationBar?.view
        var pendingCompletion = completion
        for subview in self.view.subviews where subview !== navigationBarView {
            let subviewCompletion = pendingCompletion
            pendingCompletion = nil
            UIView.transition(with: subview, duration: 0.3, options: [.transitionCrossDissolve], animations: {
            }, completion: { _ in
                subviewCompletion?()
            })
        }
        pendingCompletion?()
    }
    
    private let walletStickersPreloadDisposable = MetaDisposable()
    private var preloadedWalletCard: WalletCard?
    private let shareThemePreloadDisposable = MetaDisposable()
    private var didPreloadShareTheme = false

    private func updateData(_ data: PeerInfoScreenData) {
        let previousData = self.data
        if previousData == nil && !self.isSettings {
            PatchgramDiagnostics.operationStep("profile.open", key: "\(self.peerId.toInt64())", step: "data")
        }
        if !self.didPreloadShareTheme, let peer = data.peer, peer.id != self.context.account.peerId, let addressName = peer.addressName, !addressName.isEmpty {
            self.didPreloadShareTheme = true
            self.shareThemePreloadDisposable.set(QrStudioScreen.preloadTheme(context: self.context, peerId: peer.id))
        }
        let walletCard = (data.cachedData as? CachedUserData)?.walletCard
        if walletCard != self.preloadedWalletCard {
            self.preloadedWalletCard = walletCard
            self.walletStickersPreloadDisposable.set(walletCard.map { WalletGiftStickerMedia.preload(context: self.context, card: $0) })
        }
        var previousMemberCount: Int?
        if let data = self.data {
            if let members = data.members, case let .shortList(_, memberList) = members {
                previousMemberCount = memberList.count
            }
        }
        self.data = data
        self.controller?.updateProfileAppearance(peer: data.peer)
        self.patchgramRequestCollectiblePrices(data: data)

        // Patchgram Liquid Glass concept: the design opens a profile with the avatar already
        // expanded, but that only means anything when there is a photo to expand — otherwise it
        // blows the letter placeholder up to full screen. The peer is not known when the node is
        // built, so undo it as soon as it is. Waiting for a non-nil peer matters: `data.peer` is nil
        // while loading, and treating that as "no avatar" would collapse profiles that do have one.
        if self.usesProfileDesign, !self.isSettings, self.headerNode.isAvatarExpanded, let peer = data.peer, peer.smallProfileImage == nil {
            self.headerNode.updateIsAvatarExpanded(false, transition: .immediate)
        }
        if previousData?.members?.membersContext !== data.members?.membersContext {
            if let peer = data.peer, let _ = data.members {
                self.groupMembersSearchContext = GroupMembersSearchContext(context: self.context, peerId: peer.id)
            } else {
                self.groupMembersSearchContext = nil
            }
        }
        
        self.updatePatchgramRegistrationDate(peer: data.peer)
        self.updatePatchgramChannelJoinDate(peer: data.peer)
        self.updatePatchgramMemberJoinDate(peer: data.peer)

        // Patchgram Liquid Glass concept: the screen background is derived from the peer's own cover
        // colour, so it has to be refreshed as soon as the peer data lands.
        if self.usesProfileDesign {
            self.updateBackgroundColor()
        }

        if case let .channel(channel) = data.peer, channel.isForumOrMonoForum, self.chatLocation.threadId == nil {
            if self.forumTopicNotificationExceptionsDisposable == nil {
                self.forumTopicNotificationExceptionsDisposable = (self.context.engine.peers.forumChannelTopicNotificationExceptions(id: channel.id)
                |> deliverOnMainQueue).startStrict(next: { [weak self] list in
                    guard let strongSelf = self else {
                        return
                    }
                    strongSelf.forumTopicNotificationExceptions = list
                })
            }
        }
        
        if let (layout, navigationHeight) = self.validLayout {
            var updatedMemberCount: Int?
            if let data = self.data {
                if let members = data.members, case let .shortList(_, memberList) = members {
                    updatedMemberCount = memberList.count
                }
            }
            
            var membersUpdated = false
            if let previousMemberCount = previousMemberCount, let updatedMemberCount = updatedMemberCount, previousMemberCount > updatedMemberCount {
                membersUpdated = true
            }
            
            var infoUpdated = false
            
            var previousCall: CachedChannelData.ActiveCall?
            var currentCall: CachedChannelData.ActiveCall?
            
            var previousCallsPrivate: Bool?
            var currentCallsPrivate: Bool?
            var previousVideoCallsAvailable: Bool? = true
            var currentVideoCallsAvailable: Bool?
            
            var previousAbout: String?
            var currentAbout: String?
            
            var previousIsBlocked: Bool?
            var currentIsBlocked: Bool?
            
            var previousBusinessHours: TelegramBusinessHours?
            var currentBusinessHours: TelegramBusinessHours?
            
            var previousBusinessLocation: TelegramBusinessLocation?
            var currentBusinessLocation: TelegramBusinessLocation?
            
            var previousPhotoIsPersonal: Bool?
            var currentPhotoIsPersonal: Bool?
            if case let .user(previousUser) = previousData?.peer {
                previousPhotoIsPersonal = previousUser.profileImageRepresentations.first?.isPersonal == true
            }
            if case let .user(user) = data.peer {
                currentPhotoIsPersonal = user.profileImageRepresentations.first?.isPersonal == true
            }
            
            if let previousCachedData = previousData?.cachedData as? CachedChannelData, let cachedData = data.cachedData as? CachedChannelData {
                previousCall = previousCachedData.activeCall
                currentCall = cachedData.activeCall
                previousAbout = previousCachedData.about
                currentAbout = cachedData.about
            } else if let previousCachedData = previousData?.cachedData as? CachedGroupData, let cachedData = data.cachedData as? CachedGroupData {
                previousCall = previousCachedData.activeCall
                currentCall = cachedData.activeCall
                previousAbout = previousCachedData.about
                currentAbout = cachedData.about
            } else if let previousCachedData = previousData?.cachedData as? CachedUserData, let cachedData = data.cachedData as? CachedUserData {
                previousCallsPrivate = previousCachedData.callsPrivate
                currentCallsPrivate = cachedData.callsPrivate
                previousVideoCallsAvailable = previousCachedData.videoCallsAvailable
                currentVideoCallsAvailable = cachedData.videoCallsAvailable
                previousAbout = previousCachedData.about
                currentAbout = cachedData.about
                previousIsBlocked = previousCachedData.isBlocked
                currentIsBlocked = cachedData.isBlocked
                previousBusinessHours = previousCachedData.businessHours
                currentBusinessHours = cachedData.businessHours
                previousBusinessLocation = previousCachedData.businessLocation
                currentBusinessLocation = cachedData.businessLocation
            }
            
            if self.isSettings {
                if let previousSuggestPhoneNumberConfirmation = previousData?.globalSettings?.suggestPhoneNumberConfirmation, previousSuggestPhoneNumberConfirmation != data.globalSettings?.suggestPhoneNumberConfirmation {
                    infoUpdated = true
                }
                if let previousSuggestPasswordConfirmation = previousData?.globalSettings?.suggestPasswordConfirmation, previousSuggestPasswordConfirmation != data.globalSettings?.suggestPasswordConfirmation {
                    infoUpdated = true
                }
                if let previousBots = previousData?.globalSettings?.bots, previousBots.count != (data.globalSettings?.bots ?? []).count {
                    infoUpdated = true
                }
            }
            if previousCallsPrivate != currentCallsPrivate || (previousVideoCallsAvailable != currentVideoCallsAvailable && currentVideoCallsAvailable != nil) {
                infoUpdated = true
            }
            if (previousCall == nil) != (currentCall == nil) {
                infoUpdated = true
            }
            if (previousAbout?.isEmpty ?? true) != (currentAbout?.isEmpty ?? true) {
                infoUpdated = true
            }
            if let previousPhotoIsPersonal, let currentPhotoIsPersonal, previousPhotoIsPersonal != currentPhotoIsPersonal {
                infoUpdated = true
            }
            if let previousIsBlocked, let currentIsBlocked, previousIsBlocked != currentIsBlocked {
                infoUpdated = true
            }
            
            if previousData != nil {
                if (previousBusinessHours == nil) != (currentBusinessHours != nil) {
                    infoUpdated = true
                }
                if (previousBusinessLocation == nil) != (currentBusinessLocation != nil) {
                    infoUpdated = true
                }
                // The music strip arriving or leaving changes the header's height, and the page moves with it.
                if self.hasProfileMusic(data: previousData) != self.hasProfileMusic(data: data) {
                    infoUpdated = true
                }
                if previousData?.agentState != data.agentState {
                    infoUpdated = true
                }
            }
            
            self.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: self.didSetReady && (membersUpdated || infoUpdated) ? .animated(duration: 0.3, curve: .spring) : .immediate)
            
            if let cachedData = data.cachedData as? CachedUserData, let _ = cachedData.birthday {
                self.maybePlayBirthdayAnimation()
            }
        }
        
        self.updatePatchgramCaptureProtection()
    }
    
    func scrollToTop() {
        if !self.paneContainerNode.scrollToTop() {
            self.scrollNode.view.setContentOffset(CGPoint(), animated: true)
        }
    }
    
    func expandTabs(animated: Bool) {
        if self.headerNode.isAvatarExpanded {
            let transition: ContainedViewLayoutTransition = .animated(duration: 0.35, curve: .spring)
            
            self.headerNode.updateIsAvatarExpanded(false, transition: transition)
            
            if let (layout, navigationHeight) = self.validLayout {
                self.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: transition, additive: true)
            }
        }
        
        if let (_, navigationHeight) = self.validLayout {
            let contentOffset = self.scrollNode.view.contentOffset
            let paneAreaExpansionFinalPoint: CGFloat = self.paneContainerNode.frame.minY - navigationHeight
            if contentOffset.y < paneAreaExpansionFinalPoint - CGFloat.ulpOfOne {
                let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.4, curve: .spring) : .immediate
                
                self.ignoreScrolling = true
                transition.updateBounds(node: self.scrollNode, bounds: CGRect(origin: CGPoint(x: 0.0, y: paneAreaExpansionFinalPoint), size: self.scrollNode.bounds.size))
                self.ignoreScrolling = false
                self.headerNode.headerEdgeEffectContainer.center = CGPoint(x: 0.0, y: self.scrollNode.view.contentOffset.y)
                self.updateNavigation(transition: transition, additive: false, animateHeader: true)
                if let (layout, navigationHeight) = self.validLayout {
                    self.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: transition, additive: true)
                }
            }
        }
    }
    
    func openPeer(peerId: EnginePeer.Id, navigation: ChatControllerInteractionNavigateToPeer) {
        guard let navigationController = self.controller?.navigationController as? NavigationController else {
            return
        }
        PeerInfoScreenImpl.openPeer(context: self.context, peerId: peerId, navigation: navigation, navigationController: navigationController)
    }
    
    private func openBotApp(_ bot: AttachMenuBot) {
        guard let controller = self.controller else {
            return
        }
        
        if let navigationController = controller.navigationController as? NavigationController, let minimizedContainer = navigationController.minimizedContainer {
            for controller in minimizedContainer.controllers {
                if let controller = controller as? AttachmentController, let mainController = controller.mainController as? WebAppController, mainController.botId == bot.peer.id && mainController.source == .settings {
                    navigationController.maximizeViewController(controller, animated: true)
                    return
                }
            }
        }
        
        var appSettings: BotAppSettings?
        if let settings = self.data?.cachedData as? CachedUserData {
            appSettings = settings.botInfo?.appSettings
        }
        
        let presentationData = self.presentationData
        let proceed: (Bool) -> Void = { [weak self] installed in
            guard let self else {
                return
            }
            let context = self.context
            let peerId = self.peerId
            let params = WebAppParameters(source: .settings, peerId: self.context.account.peerId, botId: bot.peer.id, botName: bot.peer.compactDisplayTitle, botVerified: bot.peer.isVerified, botAddress: bot.peer.addressName ?? "", appName: "", url: nil, queryId: nil, payload: nil, buttonText: nil, keepAliveSignal: nil, forceHasSettings: bot.flags.contains(.hasSettings), fullSize: true, appSettings: appSettings)
            
            var openUrlImpl: ((String, Bool, Bool, @escaping () -> Void) -> Void)?
            var presentImpl: ((ViewController, Any?) -> Void)?
            
            let controller = standaloneWebAppController(context: context, updatedPresentationData: self.controller?.updatedPresentationData, params: params, threadId: nil, openUrl: { url, concealed, forceUpdate, commit in
               openUrlImpl?(url, concealed, forceUpdate, commit)
            }, requestSwitchInline: { _, _, _ in
            }, getNavigationController: { [weak self] in
                return (self?.controller?.navigationController as? NavigationController) ?? context.sharedContext.mainWindow?.viewController as? NavigationController
            })
            controller.navigationPresentation = .flatModal
            self.controller?.push(controller)
            
            openUrlImpl = { [weak self, weak controller] url, concealed, forceUpdate, commit in
                let _ = context.sharedContext.openUserGeneratedUrl(context: context, peerId: peerId, url: url, webpage: nil, concealed: concealed, forceConcealed: false, skipUrlAuth: false, skipConcealedAlert: false, forceDark: false, present: { [weak self] c in
                    self?.controller?.present(c, in: .window(.root))
                }, openResolved: { result in
                    var navigationController: NavigationController?
                    if let current = self?.controller?.navigationController as? NavigationController {
                        navigationController = current
                    } else if let current = controller?.navigationController as? NavigationController {
                        navigationController = current
                    }
                    context.sharedContext.openResolvedUrl(result, context: context, urlContext: .generic, navigationController: navigationController, forceExternal: false, forceUpdate: forceUpdate, openPeer: { peer, navigation in
                        if let navigationController {
                            PeerInfoScreenImpl.openPeer(context: context, peerId: peer.id, navigation: navigation, navigationController: navigationController)
                        }
                        commit()
                    }, sendFile: nil,
                    sendSticker: nil,
                    sendEmoji: nil,
                    requestMessageActionUrlAuth: nil,
                    joinVoiceChat: { peerId, invite, call in
                        
                    },
                    present: { c, a in
                        presentImpl?(c, a)
                    }, dismissInput: {
                        context.sharedContext.mainWindow?.viewController?.view.endEditing(false)
                    }, contentContext: nil, progress: nil, completion: nil)
                }, progress: nil, alertDisplayUpdated: nil, concealedAlertOption: nil)
            }
            presentImpl = { [weak controller] c, a in
                controller?.present(c, in: .window(.root), with: a)
            }
            
            if installed {
                Queue.mainQueue().after(0.3, {
                    let text: String
                    if bot.flags.contains(.showInSettings) {
                        text = presentationData.strings.WebApp_ShortcutsSettingsAdded(bot.peer.compactDisplayTitle).string
                    } else {
                        text = presentationData.strings.WebApp_ShortcutsAdded(bot.peer.compactDisplayTitle).string
                    }
                    controller.present(
                        UndoOverlayController(presentationData: presentationData, content: .succeed(text: text, timeout: 5.0, customUndoText: nil), elevatedLayout: false, position: .top, action: { _ in return false }),
                        in: .current
                    )
                })
            }
        }
        
        if bot.flags.contains(.notActivated) || bot.flags.contains(.showInSettingsDisclaimer) {
            let alertController = webAppTermsAlertController(context: self.context, updatedPresentationData: controller.updatedPresentationData, completion: { [weak self] allowWrite in
                guard let self else {
                    return
                }
                let showInstalledTooltip = !bot.flags.contains(.showInSettingsDisclaimer)
                if bot.flags.contains(.showInSettingsDisclaimer) {
                    let _ = self.context.engine.messages.acceptAttachMenuBotDisclaimer(botId: bot.peer.id).startStandalone()
                }
                if bot.flags.contains(.notActivated) {
                    let _ = (self.context.engine.messages.addBotToAttachMenu(botId: bot.peer.id, allowWrite: allowWrite)
                    |> deliverOnMainQueue).startStandalone(error: { _ in
                    }, completed: {
                        proceed(showInstalledTooltip)
                    })
                } else {
                    proceed(false)
                }
            })
            controller.present(alertController, in: .window(.root))
        } else {
            proceed(false)
        }
    }
    
    private func hasProfileMusic(data: PeerInfoScreenData?) -> Bool {
        return self.headerNode.profileMusic(peer: data?.savedMessagesPeer ?? data?.peer, screenData: data) != nil
    }

    var previousSavedMusicTimestamp: Double?
    private func displaySavedMusic() {
        guard let savedMusicContext = self.data?.savedMusicContext else {
            return
        }
        
        let currentTimestamp = CACurrentMediaTime()
        if let previousTimestamp = self.previousSavedMusicTimestamp, currentTimestamp < previousTimestamp + 1.0 {
            return
        }
        self.previousSavedMusicTimestamp = currentTimestamp
        
        // Until the list answers, the strip shows the full user's track (`peerInfoProfileMusic`); the player plays the
        // list, so it waits for it.
        let answeredList = savedMusicContext.state
        |> filter { state in
            return !state.files.isEmpty || state.dataState != .loading
        }
        |> take(1)
        self.openSavedMusicDisposable.set((combineLatest(answeredList, self.context.sharedContext.mediaManager.globalMediaPlayerState |> take(1))
        |> deliverOnMainQueue).start(next: { [weak self] listState, accountStateAndType in
            guard let self else {
                return
            }
            let peerId = self.peerId
            var initialId: Int32
            if let initialFileId = listState.files.first?.fileId {
                initialId = Int32(clamping: initialFileId.id % Int64(Int32.max))
            } else {
                initialId = 0
            }

            let canReorder = peerId == self.context.account.peerId
            var playlistLocation: PeerMessagesPlaylistLocation = .savedMusic(context: savedMusicContext, at: initialId, canReorder: canReorder)
            
            if let (account, stateOrLoading, _) = accountStateAndType, self.context.account.peerId == account.peerId, case let .state(state) = stateOrLoading, let location = state.playlistLocation as? PeerMessagesPlaylistLocation, case let .savedMusic(savedMusicContext, _, _) = location, savedMusicContext.peerId == peerId {
                if let itemId = state.item.id as? PeerMessagesMediaPlaylistItemId {
                    initialId = itemId.messageId.id
                }
                playlistLocation = .savedMusic(context: savedMusicContext, at: initialId, canReorder: canReorder)
            } else {
                self.context.sharedContext.mediaManager.setPlaylist((self.context, PeerMessagesMediaPlaylist(context: self.context, location: playlistLocation, chatLocationContextHolder: nil)), type: .music, control: .playback(.play))
            }
            
            Queue.mainQueue().after(0.1) {
                let musicController = self.context.sharedContext.makeOverlayAudioPlayerController(
                    context: self.context,
                    chatLocation: .peer(id: peerId),
                    type: .music,
                    initialMessageId: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Local, id: initialId),
                    initialOrder: .regular,
                    playlistLocation: playlistLocation,
                    parentNavigationController: self.controller?.navigationController as? NavigationController
                )
                musicController.navigationPresentation = .flatModal
                self.controller?.push(musicController)
            }
        }))
    }
    
    func openAutoremove(currentValue: Int32?) {
        let controller = ChatTimerScreen(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, style: .default, mode: .autoremove, currentTime: currentValue, completion: { [weak self] value in
            guard let strongSelf = self else {
                return
            }
            
            let _ = (strongSelf.context.engine.peers.setChatMessageAutoremoveTimeoutInteractively(peerId: strongSelf.peerId, timeout: value == 0 ? nil : value)
            |> deliverOnMainQueue).startStandalone(completed: {
                guard let strongSelf = self else {
                    return
                }
                
                var isOn: Bool = true
                var text: String?
                if value != 0 {
                    text = strongSelf.presentationData.strings.Conversation_AutoremoveChanged("\(timeIntervalString(strings: strongSelf.presentationData.strings, value: value))").string
                } else {
                    isOn = false
                    text = strongSelf.presentationData.strings.Conversation_AutoremoveOff
                }
                if let text = text {
                    strongSelf.controller?.present(UndoOverlayController(presentationData: strongSelf.presentationData, content: .autoDelete(isOn: isOn, title: nil, text: text, customUndoText: nil), elevatedLayout: false, action: { _ in return false }), in: .current)
                }
            })
        })
        self.controller?.view.endEditing(true)
        self.controller?.present(controller, in: .window(.root))
    }
    
    func openCustomMute() {
        let controller = ChatTimerScreen(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, style: .default, mode: .mute, currentTime: nil, completion: { [weak self] value in
            guard let strongSelf = self, let peer = strongSelf.data?.peer else {
                return
            }
            if value <= 0 {
                let _ = strongSelf.context.engine.peers.updatePeerMuteSetting(peerId: peer.id, threadId: strongSelf.chatLocation.threadId, muteInterval: nil).startStandalone()
            } else {
                let _ = strongSelf.context.engine.peers.updatePeerMuteSetting(peerId: peer.id, threadId: strongSelf.chatLocation.threadId, muteInterval: value).startStandalone()
                
                let timeString = stringForPreciseRelativeTimestamp(strings: strongSelf.presentationData.strings, relativeTimestamp: Int32(Date().timeIntervalSince1970) + value, relativeTo: Int32(Date().timeIntervalSince1970), dateTimeFormat: strongSelf.presentationData.dateTimeFormat)
                
                strongSelf.controller?.present(UndoOverlayController(presentationData: strongSelf.presentationData, content: .universal(animation: "anim_mute_for", scale: 0.056, colors: [:], title: nil, text: strongSelf.presentationData.strings.PeerInfo_TooltipMutedUntil(timeString).string, customUndoText: nil, timeout: nil), elevatedLayout: false, animateInAsReplacement: true, action: { _ in return false }), in: .current)
            }
        })
        self.controller?.view.endEditing(true)
        self.controller?.present(controller, in: .window(.root))
    }
    
    func setAutoremove(timeInterval: Int32?) {
        let _ = (self.context.engine.peers.setChatMessageAutoremoveTimeoutInteractively(peerId: self.peerId, timeout: timeInterval)
        |> deliverOnMainQueue).startStandalone(completed: { [weak self] in
            guard let strongSelf = self else {
                return
            }
            var isOn: Bool = true
            var text: String?
            if let myValue = timeInterval {
                text = strongSelf.presentationData.strings.Conversation_AutoremoveChanged("\(timeIntervalString(strings: strongSelf.presentationData.strings, value: myValue))").string
            } else {
                isOn = false
                text = strongSelf.presentationData.strings.Conversation_AutoremoveOff
            }
            if let text = text {
                strongSelf.controller?.present(UndoOverlayController(presentationData: strongSelf.presentationData, content: .autoDelete(isOn: isOn, title: nil, text: text, customUndoText: nil), elevatedLayout: false, action: { _ in return false }), in: .current)
            }
        })
    }
    
    func openStartSecretChat() {
        guard let controller = self.controller, !controller.presentAccountFrozenInfoIfNeeded() else {
            return
        }
        let peerId = self.peerId
        
        let _ = (combineLatest(
            self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.peerId)),
            self.context.engine.peers.mostRecentSecretChat(id: self.peerId)
        )
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer, currentPeerId in
            guard let strongSelf = self else {
                return
            }
            guard let controller = strongSelf.controller else {
                return
            }
            let displayTitle = peer?.displayTitle(strings: strongSelf.presentationData.strings, displayOrder: strongSelf.presentationData.nameDisplayOrder) ?? ""
            controller.present(textAlertController(context: strongSelf.context, updatedPresentationData: strongSelf.controller?.updatedPresentationData, title: nil, text: strongSelf.presentationData.strings.UserInfo_StartSecretChatConfirmation(displayTitle).string, actions: [TextAlertAction(type: .genericAction, title: strongSelf.presentationData.strings.Common_Cancel, action: {}), TextAlertAction(type: .defaultAction, title: strongSelf.presentationData.strings.UserInfo_StartSecretChatStart, action: {
                guard let strongSelf = self else {
                    return
                }
                var createSignal = strongSelf.context.engine.peers.createSecretChat(peerId: peerId)
                var cancelImpl: (() -> Void)?
                let progressSignal = Signal<Never, NoError> { subscriber in
                    if let strongSelf = self {
                        let statusController = OverlayStatusController(theme: strongSelf.presentationData.theme, type: .loading(cancelled: {
                            cancelImpl?()
                        }))
                        strongSelf.controller?.present(statusController, in: .window(.root))
                        return ActionDisposable { [weak statusController] in
                            Queue.mainQueue().async() {
                                statusController?.dismiss()
                            }
                        }
                    } else {
                        return EmptyDisposable
                    }
                }
                |> runOn(Queue.mainQueue())
                |> delay(0.15, queue: Queue.mainQueue())
                let progressDisposable = progressSignal.start()
                
                createSignal = createSignal
                |> afterDisposed {
                    Queue.mainQueue().async {
                        progressDisposable.dispose()
                    }
                }
                let createSecretChatDisposable = MetaDisposable()
                cancelImpl = {
                    createSecretChatDisposable.set(nil)
                }
                
                createSecretChatDisposable.set((createSignal
                |> deliverOnMainQueue).start(next: { peerId in
                    guard let strongSelf = self else {
                        return
                    }
                    let _ = (strongSelf.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                    |> deliverOnMainQueue).start(next: { peer in
                        guard let strongSelf = self, let peer = peer else {
                            return
                        }
                        if let navigationController = (strongSelf.controller?.navigationController as? NavigationController) {
                            strongSelf.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: strongSelf.context, chatLocation: .peer(peer)))
                        }
                    })
                }, error: { error in
                    guard let strongSelf = self else {
                        return
                    }
                    let text: String
                    switch error {
                    case .limitExceeded:
                        text = strongSelf.presentationData.strings.TwoStepAuth_FloodError
                    case .premiumRequired:
                        text = strongSelf.presentationData.strings.Conversation_SendMessageErrorNonPremiumForbidden(displayTitle).string
                    default:
                        text = strongSelf.presentationData.strings.Login_UnknownError
                    }
                    strongSelf.controller?.present(textAlertController(context: strongSelf.context, updatedPresentationData: strongSelf.controller?.updatedPresentationData, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: strongSelf.presentationData.strings.Common_OK, action: {})]), in: .window(.root))
                }))
            })]), in: .window(.root))
        })
    }
    
    func openClearHistory(contextController: ContextControllerProtocol, clearPeerHistory: ClearPeerHistory, chatPeer: EnginePeer) {
        var subItems: [ContextMenuItem] = []
        
        subItems.append(.action(ContextMenuActionItem(text: self.presentationData.strings.Common_Back, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Back"), color: theme.contextMenu.primaryColor)
        }, iconPosition: .left, action: { c, _ in
            c?.popItems()
        })))
        subItems.append(.separator)
        
        guard let anyType = clearPeerHistory.canClearForEveryone ?? clearPeerHistory.canClearForMyself else {
            return
        }
        
        let title: String
        switch anyType {
        case .user, .secretChat, .savedMessages:
            title = self.presentationData.strings.PeerInfo_ClearConfirmationUser(chatPeer.compactDisplayTitle).string
        case .group, .channel:
            title = self.presentationData.strings.PeerInfo_ClearConfirmationGroup(chatPeer.compactDisplayTitle).string
        }
        
        subItems.append(.action(ContextMenuActionItem(text: title, textLayout: .multiline, textFont: .small, icon: { _ in
            return nil
        }, action: nil as ((ContextControllerProtocol?, @escaping (ContextMenuActionResult) -> Void) -> Void)?)))
        
        let beginClear: (InteractiveHistoryClearingType) -> Void = { [weak self] type in
            guard let strongSelf = self else {
                return
            }
            
            strongSelf.openChatWithClearedHistory(type: type)
        }
        
        if let canClearForEveryone = clearPeerHistory.canClearForEveryone {
            let text: String
            switch canClearForEveryone {
            case .user, .secretChat, .savedMessages:
                text = self.presentationData.strings.Conversation_DeleteMessagesFor(chatPeer.compactDisplayTitle).string
            case .channel, .group:
                text = self.presentationData.strings.Conversation_DeleteMessagesForEveryone
            }
            
            subItems.append(.action(ContextMenuActionItem(text: text, textColor: .destructive, icon: { _ in
                return nil
            }, action: { _, f in
                f(.default)
                
                beginClear(.forEveryone)
            })))
        }
        
        if let canClearForMyself = clearPeerHistory.canClearForMyself {
            let text: String
            switch canClearForMyself {
            case .secretChat:
                text = self.presentationData.strings.Conversation_DeleteMessagesFor(chatPeer.compactDisplayTitle).string
            default:
                text = self.presentationData.strings.Conversation_DeleteMessagesForMe
            }
            
            subItems.append(.action(ContextMenuActionItem(text: text, textColor: .destructive, icon: { _ in
                return nil
            }, action: { _, f in
                f(.default)
                
                beginClear(.forLocalPeer)
            })))
        }
        
        contextController.pushItems(items: .single(ContextController.Items(content: .list(subItems))))
    }
    
    private func editingOpenSoundSettings() {
        let _ = (self.context.engine.data.get(
            TelegramEngine.EngineData.Item.Peer.NotificationSettings(id: self.peerId),
            TelegramEngine.EngineData.Item.NotificationSettings.Global()
        )
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peerSettings, globalSettings in
            guard let strongSelf = self else {
                return
            }
            
            let soundController = notificationSoundSelectionController(context: strongSelf.context, updatedPresentationData: strongSelf.controller?.updatedPresentationData, isModal: true, currentSound: peerSettings.messageSound._asMessageSound(), defaultSound: globalSettings.groupChats.sound._asMessageSound(), completion: { sound in
                guard let strongSelf = self else {
                    return
                }
                let _ = strongSelf.context.engine.peers.updatePeerNotificationSoundInteractive(peerId: strongSelf.peerId, threadId: strongSelf.chatLocation.threadId, sound: sound).startStandalone()
            })
            strongSelf.controller?.push(soundController)
        })
    }
    
    private func editingToggleShowMessageText(value: Bool) {
        let _ = (getUserPeer(engine: self.context.engine, peerId: self.peerId)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let strongSelf = self, let peer = peer else {
                return
            }
            let _ = strongSelf.context.engine.peers.updatePeerDisplayPreviewsSetting(peerId: peer.id, threadId: strongSelf.chatLocation.threadId, displayPreviews: value ? .show : .hide).startStandalone()
        })
    }
    
    private func requestDeleteContact() {
        let performDelete: () -> Void = { [weak self] in
                    guard let strongSelf = self else {
                        return
                    }
                    let _ = (getUserPeer(engine: strongSelf.context.engine, peerId: strongSelf.peerId)
                    |> deliverOnMainQueue).startStandalone(next: { peer in
                        guard let peer = peer, let strongSelf = self else {
                            return
                        }
                        let deleteContactFromDevice: Signal<Never, NoError>
                        if let contactDataManager = strongSelf.context.sharedContext.contactDataManager {
                            deleteContactFromDevice = contactDataManager.deleteContactWithAppSpecificReference(peerId: peer.id)
                        } else {
                            deleteContactFromDevice = .complete()
                        }
                        
                        var deleteSignal = strongSelf.context.engine.contacts.deleteContactPeerInteractively(peerId: peer.id)
                        |> then(deleteContactFromDevice)
                        
                        let progressSignal = Signal<Never, NoError> { subscriber in
                            guard let strongSelf = self else {
                                return EmptyDisposable
                            }
                            let presentationData = strongSelf.context.sharedContext.currentPresentationData.with { $0 }
                            let statusController = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
                            strongSelf.controller?.present(statusController, in: .window(.root))
                            return ActionDisposable { [weak statusController] in
                                Queue.mainQueue().async() {
                                    statusController?.dismiss()
                                }
                            }
                        }
                        |> runOn(Queue.mainQueue())
                        |> delay(0.15, queue: Queue.mainQueue())
                        let progressDisposable = progressSignal.start()
                        
                        deleteSignal = deleteSignal
                        |> afterDisposed {
                            Queue.mainQueue().async {
                                progressDisposable.dispose()
                            }
                        }
                        
                        strongSelf.activeActionDisposable.set((deleteSignal
                        |> deliverOnMainQueue).startStrict(completed: { [weak self] in
                            if let strongSelf = self, let peer = strongSelf.data?.peer {
                                let presentationData = strongSelf.context.sharedContext.currentPresentationData.with { $0 }
                                let controller = UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: presentationData.strings.Conversation_DeletedFromContacts(peer.displayTitle(strings: strongSelf.presentationData.strings, displayOrder: strongSelf.presentationData.nameDisplayOrder)).string, timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false })
                                controller.keepOnParentDismissal = true
                                strongSelf.controller?.present(controller, in: .window(.root))
                                
                                strongSelf.controller?.dismiss()
                            }
                        }))
                        
                        deleteSendMessageIntents(peerId: strongSelf.peerId)
                    })
        }
        if PatchgramDesign.isLegacyDesignEnabled {
            // Old Design keeps 12.0's action sheet; 13.2 asks with an alert.
            let actionSheet = ActionSheetController(presentationData: self.presentationData)
            let dismissAction: () -> Void = { [weak actionSheet] in
                actionSheet?.dismissAnimated()
            }
            actionSheet.setItemGroups([
                ActionSheetItemGroup(items: [
                    ActionSheetButtonItem(title: self.presentationData.strings.UserInfo_DeleteContact, color: .destructive, action: {
                        dismissAction()
                        performDelete()
                    })
                ]),
                ActionSheetItemGroup(items: [ActionSheetButtonItem(title: self.presentationData.strings.Common_Cancel, action: { dismissAction() })])
            ])
            self.view.endEditing(true)
            self.controller?.present(actionSheet, in: .window(.root))
            return
        }
        let alertController = textAlertController(
            context: self.context,
            updatedPresentationData: self.controller?.updatedPresentationData,
            title: self.presentationData.strings.UserInfo_DeleteContact,
            text: "",
            actions: [
                TextAlertAction(type: .defaultDestructiveAction, title: self.presentationData.strings.UserInfo_DeleteContact, action: {
                    performDelete()
                }),
                TextAlertAction(type: .genericAction, title: self.presentationData.strings.Common_Cancel, action: {})
            ],
            actionLayout: .vertical
        )
        self.view.endEditing(true)
        self.controller?.present(alertController, in: .window(.root))
    }
    
    func openAddContact() {
        let _ = (getUserPeer(engine: self.context.engine, peerId: self.peerId)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let strongSelf = self, let peer = peer else {
                return
            }
            openAddPersonContactImpl(context: strongSelf.context, peerId: peer.id, pushController: { c in
                self?.controller?.push(c)
            }, present: { c, a in
                self?.controller?.present(c, in: .window(.root), with: a)
            }, completion: { [weak self] in
                if let self {
                    self.forceIsContactPromise.set(true)
                }
            })
        })
    }
    
    func updateBlocked(block: Bool) {
        let _ = (getUserPeer(engine: self.context.engine, peerId: self.peerId)
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let strongSelf = self, let peer = peer else {
                return
            }
            
            let presentationData = strongSelf.presentationData
            if case let .user(peer) = peer, let _ = peer.botInfo {
                strongSelf.activeActionDisposable.set(strongSelf.context.engine.privacy.requestUpdatePeerIsBlocked(peerId: peer.id, isBlocked: block, sourceMessageId: strongSelf.sourceMessageId).startStrict())
                if !block {
                    let _ = enqueueMessages(account: strongSelf.context.account, peerId: peer.id, messages: [.message(text: "/start", attributes: [], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])]).startStandalone()
                    if let navigationController = strongSelf.controller?.navigationController as? NavigationController {
                        strongSelf.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: strongSelf.context, chatLocation: .peer(EnginePeer(peer))))
                    }
                }
            } else {
                if block {
                    let presentationData = strongSelf.presentationData
                    let reportSpam = false
                    let deleteChat = false
                    let alertController = AlertScreen(
                        title: presentationData.strings.UserInfo_BlockConfirmation(peer.compactDisplayTitle).string,
                        text: presentationData.strings.UserInfo_BlockConfirmationTitle(peer.compactDisplayTitle).string,
                        actions: [
                            .init(title: presentationData.strings.Common_Cancel),
                            .init(title: presentationData.strings.Conversation_Block, type: .defaultDestructive, action: {
                                guard let strongSelf = self else {
                                    return
                                }
                                
                                strongSelf.activeActionDisposable.set(strongSelf.context.engine.privacy.requestUpdatePeerIsBlocked(peerId: peer.id, isBlocked: true, sourceMessageId: strongSelf.sourceMessageId).startStrict())
                                if deleteChat {
                                    let _ = strongSelf.context.engine.peers.removePeerChat(peerId: strongSelf.peerId, reportChatSpam: reportSpam).startStandalone()
                                    (strongSelf.controller?.navigationController as? NavigationController)?.popToRoot(animated: true)
                                } else if reportSpam {
                                    let _ = strongSelf.context.engine.peers.reportPeer(peerId: strongSelf.peerId, reason: .spam, message: "", sourceMessageId: strongSelf.sourceMessageId).startStandalone()
                                }
                                
                                deleteSendMessageIntents(peerId: strongSelf.peerId)
                            })
                        ],
                        updatedPresentationData: (initial: presentationData, signal: .single(presentationData))
                    )
                    strongSelf.view.endEditing(true)
                    strongSelf.controller?.present(alertController, in: .window(.root))
                } else {
                    let text: String
                    if block {
                        text = presentationData.strings.UserInfo_BlockConfirmation(peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)).string
                    } else {
                        text = presentationData.strings.UserInfo_UnblockConfirmation(peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)).string
                    }
                    strongSelf.controller?.present(textAlertController(context: strongSelf.context, updatedPresentationData: strongSelf.controller?.updatedPresentationData, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_No, action: {}), TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Yes, action: {
                        guard let strongSelf = self else {
                            return
                        }
                        strongSelf.activeActionDisposable.set(strongSelf.context.engine.privacy.requestUpdatePeerIsBlocked(peerId: peer.id, isBlocked: block, sourceMessageId: strongSelf.sourceMessageId).startStrict())
                    })]), in: .window(.root))
                }
            }
        })
    }
    
    func openStoryArchive() {
        self.controller?.push(PeerInfoStoryGridScreen(context: self.context, peerId: self.peerId, scope: .archive))
    }
    
    func openStats(section: ChannelStatsSection, boostStatus: ChannelBoostStatus? = nil) {
        guard let controller = self.controller, let data = self.data, let peer = data.peer else {
            return
        }
        self.view.endEditing(true)
        
        let statsController: ViewController
        if case let .channel(channel) = peer, case .group = channel.info {
            if case .monetization = section {
                statsController = channelStatsController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, peerId: peer.id, section: section, existingStarsRevenueContext: data.starsRevenueStatsContext, boostStatus: boostStatus)
            } else {
                statsController = groupStatsController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, peerId: peer.id)
            }
        } else {
            statsController = channelStatsController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, peerId: peer.id, section: section, boostStatus: boostStatus)
        }
        controller.push(statsController)
    }
    
    func openBoost() {
        guard case let .channel(channel) = self.data?.peer, let controller = self.controller else {
            return
        }
        
        if channel.flags.contains(.isCreator) || (channel.adminRights?.rights.contains(.canInviteUsers) == true) {
            let boostsController = channelStatsController(context: self.context, updatedPresentationData: controller.updatedPresentationData, peerId: self.peerId, section: .boosts, boostStatus: self.boostStatus, boostStatusUpdated: { [weak self] boostStatus in
                if let self {
                    self.boostStatus = boostStatus
                }
            })
            controller.push(boostsController)
        } else {
            let _ = combineLatest(
                queue: Queue.mainQueue(),
                context.engine.peers.getChannelBoostStatus(peerId: self.peerId),
                context.engine.peers.getMyBoostStatus()
            ).startStandalone(next: { [weak self] boostStatus, myBoostStatus in
                guard let self, let controller = self.controller, let boostStatus, let myBoostStatus else {
                    return
                }
                let boostController = PremiumBoostLevelsScreen(
                    context: self.context,
                    peerId: controller.peerId,
                    mode: .user(mode: .current),
                    status: boostStatus,
                    myBoostStatus: myBoostStatus
                )
                controller.push(boostController)
            })
        }
    }
    
    func openReport(type: PeerInfoReportType, contextController: ContextControllerProtocol?) {
        self.view.endEditing(true)
        
        switch type {
        case let .reaction(sourceMessageId):
            let presentationData = self.presentationData
            let alertController = AlertScreen(
                configuration: AlertScreen.Configuration(actionAlignment: .vertical),
                text: presentationData.strings.ReportPeer_ReportReaction_Text,
                actions: [
                    .init(title: presentationData.strings.ReportPeer_ReportReaction_BanAndReport, type: .destructive, action: { [weak self] in
                        guard let self else {
                            return
                        }
                        self.activeActionDisposable.set(self.context.engine.privacy.requestUpdatePeerIsBlocked(peerId: self.peerId, isBlocked: true, sourceMessageId: sourceMessageId).startStrict())
                        self.controller?.present(UndoOverlayController(presentationData: self.presentationData, content: .emoji(name: "PoliceCar", text: self.presentationData.strings.Report_Succeed), elevatedLayout: false, action: { _ in return false }), in: .current)
                    }),
                    .init(title: presentationData.strings.ReportPeer_ReportReaction_Report, type: .generic, action: { [weak self] in
                        guard let self else {
                            return
                        }
                        let _ = (self.context.engine.peers.reportPeerReaction(authorId: self.peerId, messageId: sourceMessageId)
                        |> deliverOnMainQueue).startStandalone(completed: { [weak self] in
                            guard let strongSelf = self else {
                                return
                            }
                            strongSelf.controller?.present(UndoOverlayController(presentationData: strongSelf.presentationData, content: .emoji(name: "PoliceCar", text: strongSelf.presentationData.strings.Report_Succeed), elevatedLayout: false, action: { _ in return false }), in: .current)
                        })
                    }),
                    .init(title: presentationData.strings.Common_Cancel)
                ],
                updatedPresentationData: (initial: presentationData, signal: .single(presentationData))
            )
            self.controller?.present(alertController, in: .window(.root))
        default:
            contextController?.dismiss()
            
            // A secret chat cannot be reported: its profile reports the user it is with, from the More menu and from
            // the list row alike. Never the secret chat's own id, which the request cannot address.
            var reportedPeerId = self.peerId
            if self.peerId.namespace == Namespaces.Peer.SecretChat {
                guard let chatPeer = self.data?.chatPeer, case let .secretChat(secretChat) = chatPeer else {
                    return
                }
                reportedPeerId = secretChat.regularPeerId
            }
            let reportSubject = ReportContentSubject.peer(reportedPeerId, sourceMessageId: self.sourceMessageId)
            self.context.sharedContext.makeContentReportScreen(context: self.context, subject: reportSubject, forceDark: false, present: { [weak self] controller in
                self?.controller?.push(controller)
            }, completion: {
            }, requestSelectMessages: { [weak self] title, option, message in
                self?.openChatForReporting(title: title, option: option, message: message)
            })
        }
    }
    
    private func openEncryptionKey() {
        guard let data = self.data, let peer = data.peer, let encryptionKeyFingerprint = data.encryptionKeyFingerprint else {
            return
        }
        self.controller?.push(SecretChatKeyController(context: self.context, fingerprint: encryptionKeyFingerprint, peer: peer))
    }
    
    func openShareLink(url: String) {
        let shareController = self.context.sharedContext.makeShareScreen(context: self.context, params: ShareControllerParams(subject: .url(url), updatedPresentationData: self.controller?.updatedPresentationData, actionCompleted: { [weak self] in
            if let strongSelf = self {
                let presentationData = strongSelf.context.sharedContext.currentPresentationData.with { $0 }
                strongSelf.controller?.present(UndoOverlayController(presentationData: presentationData, content: .linkCopied(title: nil, text: presentationData.strings.Conversation_LinkCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
            }
        }, completed: { [weak self] peerIds in
            guard let strongSelf = self else {
                return
            }
            let _ = (strongSelf.context.engine.data.get(
                EngineDataList(
                    peerIds.map(TelegramEngine.EngineData.Item.Peer.Peer.init)
                )
            )
            |> deliverOnMainQueue).startStandalone(next: { [weak self] peerList in
                guard let strongSelf = self else {
                    return
                }

                let peers = peerList.compactMap { $0 }
                let presentationData = strongSelf.context.sharedContext.currentPresentationData.with { $0 }

                let text: String
                var savedMessages = false
                if peerIds.count == 1, let peerId = peerIds.first, peerId == strongSelf.context.account.peerId {
                    text = presentationData.strings.UserInfo_LinkForwardTooltip_SavedMessages_One
                    savedMessages = true
                } else {
                    if peers.count == 1, let peer = peers.first {
                        let peerName = peer.id == strongSelf.context.account.peerId ? presentationData.strings.DialogList_SavedMessages : peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                        text = presentationData.strings.UserInfo_LinkForwardTooltip_Chat_One(peerName).string
                    } else if peers.count == 2, let firstPeer = peers.first, let secondPeer = peers.last {
                        let firstPeerName = firstPeer.id == strongSelf.context.account.peerId ? presentationData.strings.DialogList_SavedMessages : firstPeer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                        let secondPeerName = secondPeer.id == strongSelf.context.account.peerId ? presentationData.strings.DialogList_SavedMessages : secondPeer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                        text = presentationData.strings.UserInfo_LinkForwardTooltip_TwoChats_One(firstPeerName, secondPeerName).string
                    } else if let peer = peers.first {
                        let peerName = peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                        text = presentationData.strings.UserInfo_LinkForwardTooltip_ManyChats_One(peerName, "\(peers.count - 1)").string
                    } else {
                        text = ""
                    }
                }

                strongSelf.controller?.present(UndoOverlayController(presentationData: presentationData, content: .forward(savedMessages: savedMessages, text: text), elevatedLayout: false, animateInAsReplacement: true, action: { action in
                    if savedMessages, let self, action == .info {
                        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.context.account.peerId))
                        |> deliverOnMainQueue).start(next: { [weak self] peer in
                            guard let self, let peer else {
                                return
                            }
                            guard let navigationController = self.controller?.navigationController as? NavigationController else {
                                return
                            }
                            self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: self.context, chatLocation: .peer(peer), forceOpenChat: true))
                        })
                    }
                    return false
                }), in: .current)
            })
        }))
        self.view.endEditing(true)
        self.controller?.present(shareController, in: .window(.root))
    }
    
    func openShareBot() {
        let _ = (getUserPeer(engine: self.context.engine, peerId: self.peerId)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let strongSelf = self else {
                return
            }
            if case let .user(peer) = peer, let username = peer.addressName {
                strongSelf.openShareLink(url: "https://t.me/\(username)")
            }
        })
    }
    
    private func openAddBotToGroup() {
        guard let controller = self.controller else {
            return
        }
        self.context.sharedContext.openResolvedUrl(.groupBotStart(peerId: peerId, payload: "", adminRights: nil, peerType: nil), context: self.context, urlContext: .generic, navigationController: controller.navigationController as? NavigationController, forceExternal: false, forceUpdate: false, openPeer: { id, navigation in
        },
        sendFile: nil,
        sendSticker: nil,
        sendEmoji: nil,
        requestMessageActionUrlAuth: nil,
        joinVoiceChat: nil,
        present: { [weak controller] c, a in
            controller?.present(c, in: .window(.root), with: a)
        }, dismissInput: { [weak controller] in
            controller?.view.endEditing(true)
        }, contentContext: nil, progress: nil, completion: nil)
    }
    
    func performBotCommand(command: PeerInfoBotCommand) {
        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> mapToSignal { peer -> Signal<EnginePeer, NoError> in
            if let peer {
                return .single(peer)
            } else {
                return .never()
            }
        }
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let strongSelf = self else {
                return
            }
            let text: String
            switch command {
            case .settings:
                text = "/settings"
            case .privacy:
                text = "/privacy"
            case .help:
                text = "/help"
            }
            let _ = enqueueMessages(account: strongSelf.context.account, peerId: peer.id, messages: [.message(text: text, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])]).startStandalone()
            
            if let peer = strongSelf.data?.peer, let navigationController = strongSelf.controller?.navigationController as? NavigationController {
                strongSelf.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: strongSelf.context, chatLocation: .peer(peer)))
            }
        })
    }
    
    private func openBioPrivacy() {
        guard let _ = self.data?.globalSettings?.privacySettings else {
            return
        }
        self.context.sharedContext.makeBioPrivacyController(context: self.context, settings: self.privacySettings, present: { [weak self] c in
            self?.controller?.push(c)
        })
    }
    
    private func openBirthdatePrivacy() {
        guard let _ = self.data?.globalSettings?.privacySettings else {
            return
        }
        self.context.sharedContext.makeBirthdayPrivacyController(context: self.context, settings: self.privacySettings, openedFromBirthdayScreen: true, present: { [weak self] c in
            self?.controller?.push(c)
        })
    }
    
    private func editingOpenPublicLinkSetup() {
        if case let .user(peer) = self.data?.peer, peer.botInfo != nil {
            let controller = usernameSetupController(context: self.context, mode: .bot(self.peerId))
            self.controller?.push(controller)
        } else {
            var upgradedToSupergroupImpl: (() -> Void)?
            let controller = channelVisibilityController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, peerId: self.peerId, mode: .generic, upgradedToSupergroup: { _, f in
                upgradedToSupergroupImpl?()
                f()
            })
            self.controller?.push(controller)
            
            upgradedToSupergroupImpl = { [weak controller] in
                if let controller = controller, let navigationController = controller.navigationController as? NavigationController {
                    rebuildControllerStackAfterSupergroupUpgrade(controller: controller, navigationController: navigationController)
                }
            }
        }
    }
    
    private func editingOpenAffiliateProgram() {
        if case let .user(peer) = self.data?.peer, let botInfo = peer.botInfo {
            if botInfo.flags.contains(.canEdit) {
                let _ = (self.context.sharedContext.makeAffiliateProgramSetupScreenInitialData(context: self.context, peerId: peer.id, mode: .editProgram)
                |> deliverOnMainQueue).startStandalone(next: { [weak self] initialData in
                    guard let self else {
                        return
                    }
                    let controller = self.context.sharedContext.makeAffiliateProgramSetupScreen(context: self.context, initialData: initialData)
                    self.controller?.push(controller)
                })
            } else if let starRefProgram = (self.data?.cachedData as? CachedUserData)?.starRefProgram, starRefProgram.endDate == nil {
                self.activeActionDisposable.set((self.context.engine.peers.getStarRefBotConnection(id: peer.id, targetId: self.context.account.peerId)
                |> deliverOnMainQueue).startStrict(next: { [weak self] result in
                    guard let self else {
                        return
                    }
                    let _ = (self.context.engine.data.get(
                        TelegramEngine.EngineData.Item.Peer.Peer(id: self.context.account.peerId)
                    )
                    |> deliverOnMainQueue).startStandalone(next: { [weak self] accountPeer in
                        guard let self, let accountPeer else {
                            return
                        }
                        let mode: JoinAffiliateProgramScreenMode
                        if let result {
                            mode = .active(JoinAffiliateProgramScreenMode.Active(
                                targetPeer: accountPeer,
                                bot: result,
                                copyLink: { [weak self] result in
                                    guard let self else {
                                        return
                                    }
                                    UIPasteboard.general.string = result.url
                                    let presentationData = self.context.sharedContext.currentPresentationData.with({ $0 })
                                    self.controller?.present(UndoOverlayController(presentationData: presentationData, content: .linkCopied(title: presentationData.strings.AffiliateProgram_ToastLinkCopied_Title, text: presentationData.strings.AffiliateProgram_ToastLinkCopied_Text(formatPermille(result.commissionPermille), result.peer.compactDisplayTitle).string), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
                                }
                            ))
                        } else {
                            mode = .join(JoinAffiliateProgramScreenMode.Join(
                                initialTargetPeer: accountPeer,
                                canSelectTargetPeer: true,
                                completion: { [weak self] targetPeer in
                                    guard let self else {
                                        return
                                    }
                                    let _ = (self.context.engine.peers.connectStarRefBot(id: targetPeer.id, botId: self.peerId)
                                    |> deliverOnMainQueue).startStandalone(next: { [weak self] result in
                                        guard let self else {
                                            return
                                        }
                                        let bot = result
                                        
                                        self.controller?.push(self.context.sharedContext.makeAffiliateProgramJoinScreen(
                                            context: self.context,
                                            sourcePeer: bot.peer,
                                            commissionPermille: bot.commissionPermille,
                                            programDuration: bot.durationMonths,
                                            revenuePerUser: bot.participants == 0 ? 0.0 : Double(bot.revenue) / Double(bot.participants),
                                            mode: .active(JoinAffiliateProgramScreenMode.Active(
                                                targetPeer: targetPeer,
                                                bot: bot,
                                                copyLink: { [weak self] result in
                                                    guard let self else {
                                                        return
                                                    }
                                                    UIPasteboard.general.string = result.url
                                                    let presentationData = self.context.sharedContext.currentPresentationData.with({ $0 })
                                                    self.controller?.present(UndoOverlayController(presentationData: presentationData, content: .linkCopied(title: "Link copied to clipboard", text: "Share this link and earn **\(formatPermille(result.commissionPermille))%** of what people who use it spend in **\(result.peer.compactDisplayTitle)**!"), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
                                                }
                                            ))
                                        ))
                                    })
                                }
                            ))
                        }
                        self.controller?.push(self.context.sharedContext.makeAffiliateProgramJoinScreen(
                            context: self.context,
                            sourcePeer: .user(peer),
                            commissionPermille: starRefProgram.commissionPermille,
                            programDuration: starRefProgram.durationMonths,
                            revenuePerUser: starRefProgram.dailyRevenuePerUser?.totalValue ?? 0.0,
                            mode: mode
                        ))
                    })
                }))
            }
        } else if let peer = self.data?.peer {
            let _ = (self.context.sharedContext.makeAffiliateProgramSetupScreenInitialData(context: self.context, peerId: peer.id, mode: .connectedPrograms)
            |> deliverOnMainQueue).startStandalone(next: { [weak self] initialData in
                guard let self else {
                    return
                }
                let controller = self.context.sharedContext.makeAffiliateProgramSetupScreen(context: self.context, initialData: initialData)
                self.controller?.push(controller)
            })
        }
    }
    
    private func editingOpenVerifyAccounts() {
        guard let cachedUserData = self.data?.cachedData as? CachedUserData, let verifierSettings = cachedUserData.botInfo?.verifierSettings else {
            return
        }
        let iconPromise = Promise<TelegramMediaFile?>()
        iconPromise.set(self.context.engine.stickers.resolveInlineStickers(fileIds: [verifierSettings.iconFileId])
        |> map { $0.first?.value })
        
        let controller = self.context.sharedContext.makePeerSelectionController(
            PeerSelectionControllerParams(
                context: self.context,
                filter: [.excludeSecretChats, .excludeRecent, .excludeSavedMessages, .includeSelf, .doNotSearchMessages],
                hasContactSelector: false,
                title: self.presentationData.strings.BotVerification_ChooseChat
            )
        )
        controller.peerSelected = { [weak self, weak controller] peer, _ in
            guard let self else {
                return
            }
            let _ = (iconPromise.get()
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak self] verifierIcon in
                guard let self else {
                    return
                }

                if let _ = peer.verificationIconFileId {
                    let removeController = removeVerificationAlertController(
                        context: self.context,
                        peer: peer,
                        verifierSettings: verifierSettings,
                        verifierIcon: verifierIcon,
                        completion: {  [weak self, weak controller] in
                            guard let self else {
                                return
                            }
                            controller?.dismiss(animated: true)
                            
                            let _ = (self.context.engine.peers.updateCustomVerification(botId: self.peerId, peerId: peer.id, value: .disabled)
                            |> deliverOnMainQueue).start(completed: { [weak self] in
                                guard let self else {
                                    return
                                }
                                let undoController = UndoOverlayController(
                                    presentationData: self.presentationData,
                                    content: .invitedToVoiceChat(context: self.context, peer: peer, title: nil, text: self.presentationData.strings.BotVerification_Removed(peer.compactDisplayTitle).string, action: nil, duration: 5.0),
                                    elevatedLayout: false,
                                    action: { _ in return true }
                                )
                                self.controller?.present(undoController, in: .window(.root))
                            })
                        }
                    )
                    controller?.present(removeController, in: .window(.root))
                } else {
                    let verifyController = verifyAlertController(
                        context: self.context,
                        updatedPresentationData: nil,
                        peer: peer,
                        verifierSettings: verifierSettings,
                        verifierIcon: verifierIcon,
                        apply: { [weak self, weak controller] value, entities in
                            guard let self else {
                                return
                            }
                            controller?.dismiss(animated: true)
                            
                            let _ = (self.context.engine.peers.updateCustomVerification(botId: self.peerId, peerId: peer.id, value: .enabled(description: value, descriptionEntities: entities))
                            |> deliverOnMainQueue).start(completed: { [weak self] in
                                guard let self else {
                                    return
                                }
                                let undoController = UndoOverlayController(
                                    presentationData: self.presentationData,
                                    content: .invitedToVoiceChat(context: self.context, peer: peer, title: nil, text: self.presentationData.strings.BotVerification_Added(peer.compactDisplayTitle).string, action: nil, duration: 5.0),
                                    elevatedLayout: false,
                                    action: { _ in return true }
                                )
                                self.controller?.present(undoController, in: .window(.root))
                            })
                        }
                    )
                    controller?.present(verifyController, in: .window(.root))
                }
            })
        }
        self.controller?.push(controller)
    }
    
    private func editingOpenNameColorSetup() {
        guard let controller = self.controller, !controller.presentAccountFrozenInfoIfNeeded() else {
            return
        }
        if self.peerId == self.context.account.peerId {
            controller.push(UserAppearanceScreen(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData))
        } else if case .channel = self.data?.peer {
            controller.push(ChannelAppearanceScreen(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, peerId: self.peerId, boostStatus: self.boostStatus))
        }
    }
    
    private func editingOpenPersonalChannel() {
        let _ = (PeerSelectionScreen.initialData(context: self.context, channels: self.state.personalChannels)
        |> deliverOnMainQueue).start(next: { [weak self] initialData in
            guard let self else {
                return
            }
            
            self.controller?.push(PeerSelectionScreen(context: self.context, initialData: initialData, updatedPresentationData: self.controller?.updatedPresentationData, completion: { [weak self] channel in
                guard let self else {
                    return
                }
                if initialData.channelId == channel?.peer.id {
                    return
                }
                
                let toastText: String
                var mappedChannel: TelegramPersonalChannel?
                if let channel {
                    mappedChannel = TelegramPersonalChannel(peerId: channel.peer.id, subscriberCount: channel.subscriberCount.flatMap(Int32.init(clamping:)), topMessageId: nil)
                    if initialData.channelId != nil {
                        toastText = self.presentationData.strings.Settings_PersonalChannelUpdatedToast
                    } else {
                        toastText = self.presentationData.strings.Settings_PersonalChannelAddedToast
                    }
                } else {
                    toastText = self.presentationData.strings.Settings_PersonalChannelRemovedToast
                }
                let _ = self.context.engine.accountData.updatePersonalChannel(personalChannel: mappedChannel).startStandalone()
                
                self.controller?.present(UndoOverlayController(presentationData: self.presentationData, content: .actionSucceeded(title: nil, text: toastText, cancel: nil, destructive: false), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
            }))
        })
    }
    
    private func editingOpenBusinessChatBots() {
        let _ = (self.context.sharedContext.makeChatbotSetupScreenInitialData(context: self.context)
        |> take(1)
        |> deliverOnMainQueue).start(next: { [weak self] initialData in
            guard let self else {
                return
            }
            self.controller?.push(self.context.sharedContext.makeChatbotSetupScreen(context: self.context, initialData: initialData))
        })
    }
        
    private func editingOpenInviteLinksSetup() {
        self.controller?.push(inviteLinkListController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, peerId: self.peerId, admin: nil))
    }
    
    private func editingOpenDiscussionGroupSetup() {
        guard let data = self.data, let peer = data.peer else {
            return
        }
        self.controller?.push(channelDiscussionGroupSetupController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, peerId: peer.id))
    }
    
    private func editingOpenAddToCommunity() {
        guard let data = self.data, let peer = data.peer else {
            return
        }
        self.controller?.push(self.context.sharedContext.makeCommunitiesScreen(context: self.context, peerId: peer.id))
    }

    private func editingRemoveFromCommunity(communityId: EnginePeer.Id) {
        guard let data = self.data, let peer = data.peer else {
            return
        }
        
        let action = { [weak self] in
            guard let self else {
                return
            }
            self.activeActionDisposable.set((self.context.engine.peers.toggleCommunityPeerLink(
                communityId: communityId,
                peerId: peer.id,
                action: .unlink
            )
            |> deliverOnMainQueue).startStrict(error: { [weak self] _ in
                guard let self else {
                    return
                }
                self.controller?.present(textAlertController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, title: nil, text: self.presentationData.strings.Login_UnknownError, actions: [
                    TextAlertAction(type: .defaultAction, title: self.presentationData.strings.Common_OK, action: {})
                ]), in: .window(.root))
            }, completed: { [weak self] in
                guard let self else {
                    return
                }
                let _ = self.context.account.postbox.transaction { transaction -> Void in
                    if case let .channel(channel) = peer {
                        updatePeersCustom(transaction: transaction, peers: [channel.withUpdatedLinkedCommunityId(nil)], update: { _, updated in
                            guard let channel = updated as? TelegramChannel else {
                                return updated
                            }
                            return channel.withUpdatedLinkedCommunityId(nil)
                        })
                    }
                    transaction.updatePeerCachedData(peerIds: Set([communityId]), update: { _, current in
                        guard let current = current as? CachedCommunityData else {
                            return current
                        }
                        return current.withUpdatedLinkedPeers(current.linkedPeers.filter { $0.peerId != peer.id })
                    })
                }.startStandalone()
            }))
        }
        
        self.controller?.present(textAlertController(
            context: self.context,
            title: self.presentationData.strings.Community_RemoveChat_Title,
            text: self.presentationData.strings.Community_RemoveChat_Text,
            actions: [
                TextAlertAction(type: .genericAction, title: self.presentationData.strings.Common_Cancel, action: {}),
                TextAlertAction(type: .defaultDestructiveAction, title: self.presentationData.strings.Community_RemoveChat_Remove, action: {
                    action()
                })
            ]
        ), in: .window(.root))
    }

    private func editingOpenPostSuggestionsSetup() {
        if #available(iOS 13.0, *) {
            guard let data = self.data, let peer = data.peer else {
                return
            }
            let context = self.context
            Task { @MainActor [weak self] in
                let postSettingsScreen = await context.sharedContext.makePostSuggestionsSettingsScreen(context: context, peerId: peer.id)
                
                guard let self else {
                    return
                }
                self.controller?.push(postSettingsScreen)
            }
        }
    }
    
    private func editingOpenRevenue() {
        guard let revenueContext = self.data?.revenueStatsContext else {
            return
        }
        let controller = channelStatsController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, peerId: self.peerId, section: .monetization, existingRevenueContext: revenueContext, boostStatus: nil)
        
        self.controller?.push(controller)
    }
    
    private func editingOpenStars() {
        guard let revenueContext = self.data?.starsRevenueStatsContext else {
            return
        }
        self.controller?.push(self.context.sharedContext.makeStarsStatisticsScreen(context: self.context, peerId: self.peerId, revenueContext: revenueContext))
    }
    
    private func editingOpenReactionsSetup() {
        guard let data = self.data, let peer = data.peer else {
            return
        }
        if case let .channel(channel) = peer, case .broadcast = channel.info {
            let subscription = Promise<PeerAllowedReactionsScreen.Content>()
            subscription.set(PeerAllowedReactionsScreen.content(context: self.context, peerId: peer.id))
            let _ = (subscription.get() |> take(1) |> deliverOnMainQueue).start(next: { [weak self] content in
                guard let self else {
                    return
                }
                self.controller?.push(PeerAllowedReactionsScreen(context: self.context, peerId: peer.id, initialContent: content))
            })
        } else {
            self.controller?.push(peerAllowedReactionListController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, peerId: peer.id))
        }
    }

    private func editingOpenWelcomeMessages() {
        let contents = WelcomeMessageSetupChatContents(context: self.context, peerId: self.peerId)
        let chatController = self.context.sharedContext.makeChatController(
            context: self.context,
            chatLocation: .customChatContents,
            subject: .customChatContents(contents: contents),
            botStart: nil,
            mode: .standard(.default),
            params: nil
        )
        chatController.navigationPresentation = .modal
        self.controller?.push(chatController)
    }
    
    private func toggleAutoTranslate(isEnabled: Bool) {
        self.activeActionDisposable.set(self.context.engine.peers.toggleAutoTranslation(peerId: self.peerId, enabled: isEnabled).start())
    }
    
    private func displayAutoTranslateLocked() {
        guard self.autoTranslateDisposable == nil else {
            return
        }
        self.autoTranslateDisposable = combineLatest(
            queue: Queue.mainQueue(),
            context.engine.peers.getChannelBoostStatus(peerId: self.peerId),
            context.engine.peers.getMyBoostStatus()
        ).startStandalone(next: { [weak self] boostStatus, myBoostStatus in
            guard let self, let controller = self.controller, let boostStatus, let myBoostStatus else {
                return
            }
            let boostController = self.context.sharedContext.makePremiumBoostLevelsController(context: self.context, peerId: self.peerId, subject: .autoTranslate, boostStatus: boostStatus, myBoostStatus: myBoostStatus, forceDark: false, openStats: { [weak self] in
                if let self {
                    self.openStats(section: .boosts, boostStatus: boostStatus)
                }
            })
            controller.push(boostController)
            
            self.autoTranslateDisposable?.dispose()
            self.autoTranslateDisposable = nil
        })
    }
    
    private func openForumSettings() {
        guard let controller = self.controller else {
            return
        }
        let settingsController = self.context.sharedContext.makeForumSettingsScreen(context: self.context, peerId: self.peerId)
        controller.push(settingsController)
    }
    
    private func toggleForumTopics(isEnabled: Bool) {
        guard let data = self.data, let peer = data.peer else {
            return
        }
        if case .legacyGroup = peer {
            if isEnabled {
                let context = self.context
                let signal: Signal<EnginePeer.Id?, NoError> = self.context.engine.peers.convertGroupToSupergroup(peerId: self.peerId, additionalProcessing: { upgradedPeerId -> Signal<Never, NoError> in
                    return context.engine.peers.setChannelForumMode(id: upgradedPeerId, isForum: isEnabled, displayForumAsTabs: false, displayForumAsSidebar: false)
                })
                |> map(Optional.init)
                |> `catch` { [weak self] error -> Signal<EnginePeer.Id?, NoError> in
                    switch error {
                    case .tooManyChannels:
                        Queue.mainQueue().async {
                            self?.controller?.push(oldChannelsController(context: context, intent: .upgrade))
                        }
                    default:
                        break
                    }
                    return .single(nil)
                }
                |> mapToSignal { upgradedPeerId -> Signal<EnginePeer.Id?, NoError> in
                    guard let upgradedPeerId = upgradedPeerId else {
                        return .single(nil)
                    }
                    return .single(upgradedPeerId)
                }
                |> deliverOnMainQueue
                
                let _ = signal.startStandalone(next: { [weak self] resultPeerId in
                    guard let self else {
                        return
                    }
                    guard let resultPeerId else {
                        return
                    }
                    
                    let _ = (self.context.engine.peers.setChannelForumMode(id: resultPeerId, isForum: isEnabled, displayForumAsTabs: false, displayForumAsSidebar: false)
                    |> deliverOnMainQueue).startStandalone(completed: { [weak self] in
                        guard let self, let controller = self.controller else {
                            return
                        }
                        /*if let navigationController = controller.navigationController as? NavigationController {
                            rebuildControllerStackAfterSupergroupUpgrade(controller: controller, navigationController: navigationController)
                        }*/
                        controller.dismiss()
                    })
                })
            }
        } else {
            let _ = self.context.engine.peers.setChannelForumMode(id: self.peerId, isForum: isEnabled, displayForumAsTabs: false, displayForumAsSidebar: false).startStandalone()
        }
    }
        
    private func openParticipantsSection(section: PeerInfoParticipantsSection) {
        guard let data = self.data, let peer = data.peer else {
            return
        }
        switch section {
        case .members:
            self.controller?.push(channelMembersController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, peerId: self.peerId))
        case .admins:
            if case .legacyGroup = peer {
                self.controller?.push(channelAdminsController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, peerId: self.peerId))
            } else if case .channel = peer {
                self.controller?.push(channelAdminsController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, peerId: self.peerId))
            }
        case .banned:
            self.controller?.push(channelBlacklistController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, peerId: self.peerId))
        case .memberRequests:
            self.controller?.push(inviteRequestsController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, peerId: self.peerId, existingContext: self.data?.requestsContext))
        }
    }
    
    private func editingOpenPreHistorySetup() {
        guard let data = self.data, let peer = data.peer else {
            return
        }
        var upgradedToSupergroupImpl: (() -> Void)?
        let controller = groupPreHistorySetupController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, peerId: peer.id, upgradedToSupergroup: { _, f in
            upgradedToSupergroupImpl?()
            f()
        })
        self.controller?.push(controller)
        
        upgradedToSupergroupImpl = { [weak controller] in
            if let controller = controller, let navigationController = controller.navigationController as? NavigationController {
                rebuildControllerStackAfterSupergroupUpgrade(controller: controller, navigationController: navigationController)
            }
        }
    }
    
    private func editingOpenAutoremoveMesages() {
        guard let data = self.data, let peer = data.peer else {
            return
        }
        
        let controller = peerAutoremoveSetupScreen(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, peerId: peer.id)
        self.controller?.push(controller)
    }
    
    private func openPermissions() {
        guard let data = self.data, let peer = data.peer else {
            return
        }
        self.controller?.push(channelPermissionsController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, peerId: peer.id))
    }
    
    private func openLocation() {
        guard let data = self.data, let peer = data.peer else {
            return
        }
        
        var location: PeerGeoLocation?
        if let cachedData = data.cachedData as? CachedUserData, let businessLocation = cachedData.businessLocation, let coordinates = businessLocation.coordinates {
            location = PeerGeoLocation(latitude: coordinates.latitude, longitude: coordinates.longitude, address: businessLocation.address)
        }
        
        guard let location else {
            return
        }
        
        let context = self.context
        let presentationData = self.presentationData
        let map = TelegramMediaMap(latitude: location.latitude, longitude: location.longitude, heading: nil, accuracyRadius: nil, venue: MapVenue(title: peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder), address: location.address, provider: nil, id: nil, type: nil), liveBroadcastingTimeout: nil, liveProximityNotificationRadius: nil)
        
        let controllerParams = LocationViewParams(sendLiveLocation: { _ in
        }, stopLiveLocation: { _ in
        }, openUrl: { url in
            context.sharedContext.applicationBindings.openUrl(url)
        }, openPeer: { _ in
        }, showAll: false)
        
        let message = EngineMessage(stableId: 0, stableVersion: 0, id: EngineMessage.Id(peerId: peer.id, namespace: 0, id: 0), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: "", attributes: [], media: [.geo(map)], peers: [:], associatedMessages: [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        
        let controller = LocationViewController(context: context, updatedPresentationData: self.controller?.updatedPresentationData, subject: message, params: controllerParams)
        self.controller?.push(controller)
    }
        
    private func openPeerInfo(peer: EnginePeer, isMember: Bool) {
        let mode: PeerInfoControllerMode = .generic
        // Through the controller, which is on the main actor (this node isn't): today's kinds keep their timing.
        self.controller?.openMemberPeerInfo(peer: peer, mode: mode)
    }
    
    func performMemberAction(member: PeerInfoMember, action: PeerInfoMemberAction) {
        guard let data = self.data, let peer = data.peer else {
            return
        }
        switch action {
        case .editRank:
            let rank: String?
            let role: ChatRankInfoScreenRole
            switch member {
            case let .channelMember(participant, _):
                rank = participant.participant.rank
                switch participant.participant {
                case .creator:
                    role = .creator
                case let .member(_, _, adminInfo, _, _, _):
                    role = adminInfo != nil ? .admin : .member
                }
            case let .legacyGroupMember(_, roleValue, _, _, _, rankValue):
                rank = rankValue
                switch roleValue {
                case .creator:
                    role = .creator
                case .admin:
                    role = .admin
                case .member:
                    role = .member
                }
            default:
                rank = nil
                role = .member
            }
            let controller = self.context.sharedContext.makeChatCustomRankSetupScreen(context: self.context, peerId: peer.id, participantId: member.id, rank: rank, role: role)
            self.controller?.push(controller)
        case .promote:
            if case let .channelMember(channelMember, _) = member {
                var upgradedToSupergroupImpl: (() -> Void)?
                let controller = channelAdminController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, peerId: peer.id, adminId: member.id, initialParticipant: channelMember.participant, updated: { _ in
                }, upgradedToSupergroup: { _, f in
                    upgradedToSupergroupImpl?()
                    f()
                }, transferedOwnership: { _ in })
                
                self.controller?.push(controller)
                
                upgradedToSupergroupImpl = { [weak controller] in
                    if let controller = controller, let navigationController = controller.navigationController as? NavigationController {
                        rebuildControllerStackAfterSupergroupUpgrade(controller: controller, navigationController: navigationController)
                    }
                }
            }
        case .restrict:
            if case let .channelMember(channelMember, _) = member {
                var upgradedToSupergroupImpl: (() -> Void)?
                
                let controller = channelBannedMemberController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, peerId: peer.id, memberId: member.id, initialParticipant: channelMember.participant, updated: { _ in
                }, upgradedToSupergroup: { _, f in
                    upgradedToSupergroupImpl?()
                    f()
                })
                
                self.controller?.push(controller)
                
                upgradedToSupergroupImpl = { [weak controller] in
                    if let controller = controller, let navigationController = controller.navigationController as? NavigationController {
                        rebuildControllerStackAfterSupergroupUpgrade(controller: controller, navigationController: navigationController)
                    }
                }
            }
        case .remove:
            data.members?.membersContext.removeMember(memberId: member.id, failed: { [weak self] in
                guard let self else {
                    return
                }
                self.controller?.present(textAlertController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, title: nil, text: self.presentationData.strings.Login_UnknownError, actions: [TextAlertAction(type: .defaultAction, title: self.presentationData.strings.Common_OK, action: {})]), in: .window(.root))
            })
        case let .openStories(sourceView):
            guard let controller = self.controller else {
                return
            }
            if let avatarNode = sourceView.asyncdisplaykit_node as? AvatarNode {
                StoryContainerScreen.openPeerStories(context: self.context, peerId: member.id, parentController: controller, avatarNode: avatarNode)
                return
            }
            let storyContent = StoryContentContextImpl(context: self.context, isHidden: false, focusedPeerId: member.id, singlePeer: true)
            let _ = (storyContent.state
            |> filter { $0.slice != nil }
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak self, weak sourceView] _ in
                guard let self else {
                    return
                }
                
                var transitionIn: StoryContainerScreen.TransitionIn?
                if let sourceView {
                    transitionIn = StoryContainerScreen.TransitionIn(
                        sourceView: sourceView,
                        sourceRect: sourceView.bounds,
                        sourceCornerRadius: sourceView.bounds.width * 0.5,
                        sourceIsAvatar: false
                    )
                    sourceView.isHidden = true
                }
                
                let storyContainerScreen = StoryContainerScreen(
                    context: self.context,
                    content: storyContent,
                    transitionIn: transitionIn,
                    transitionOut: { peerId, _ in
                        if let sourceView {
                            let destinationView = sourceView
                            return StoryContainerScreen.TransitionOut(
                                destinationView: destinationView,
                                transitionView: StoryContainerScreen.TransitionView(
                                    makeView: { [weak destinationView] in
                                        let parentView = UIView()
                                        if let copyView = destinationView?.snapshotContentTree(unhide: true) {
                                            parentView.addSubview(copyView)
                                        }
                                        return parentView
                                    },
                                    updateView: { copyView, state, transition in
                                        guard let view = copyView.subviews.first else {
                                            return
                                        }
                                        let size = state.sourceSize.interpolate(to: state.destinationSize, amount: state.progress)
                                        transition.setPosition(view: view, position: CGPoint(x: size.width * 0.5, y: size.height * 0.5))
                                        transition.setScale(view: view, scale: size.width / state.destinationSize.width)
                                    },
                                    insertCloneTransitionView: nil
                                ),
                                destinationRect: destinationView.bounds,
                                destinationCornerRadius: destinationView.bounds.width * 0.5,
                                destinationIsAvatar: false,
                                completed: { [weak sourceView] in
                                    guard let sourceView else {
                                        return
                                    }
                                    sourceView.isHidden = false
                                }
                            )
                        } else {
                            return nil
                        }
                    }
                )
                self.controller?.push(storyContainerScreen)
            })
        }
    }
    
    private func performBioLinkAction(action: TextLinkItemActionType, item: TextLinkItem, sourceNode: ASDisplayNode?, sourceRect: CGRect?) {
        guard let data = self.data, let peer = data.peer, let controller = self.controller else {
            return
        }
        self.context.sharedContext.handleTextLinkAction(context: self.context, peerId: peer.id, navigateDisposable: self.resolveUrlDisposable, controller: controller, action: action, itemLink: item, sourceView: sourceNode?.view, sourceRect: sourceRect)
    }
    
    /// The long-pressed link's position on screen, found among the visible shared-link rows of the current pane: the
    /// list rows report a long tap with only the message, so the anchor is looked up by the link itself.
    fileprivate func linkContextMenuLocation(url: String) -> CGPoint? {
        guard let paneNode = self.paneContainerNode.currentPane?.node else {
            return nil
        }
        var result: CGPoint?
        func search(_ node: ASDisplayNode) {
            if result != nil {
                return
            }
            if let itemNode = node as? ListMessageSnippetItemNode {
                let linkNode = itemNode.linkNode
                if let attributedString = linkNode.cachedLayout?.attributedString {
                    attributedString.enumerateAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.URL), in: NSRange(location: 0, length: attributedString.length), options: []) { value, range, stop in
                        guard let value = value as? String, value == url else {
                            return
                        }
                        if let rects = linkNode.attributeRects(name: TelegramTextAttributes.URL, at: range.location), let firstRect = rects.first {
                            let rect = rects.dropFirst().reduce(firstRect, { $0.union($1) })
                            result = linkNode.view.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
                        } else {
                            result = linkNode.view.convert(CGPoint(x: linkNode.bounds.midX, y: linkNode.bounds.midY), to: nil)
                        }
                        stop.pointee = true
                    }
                }
                return
            }
            for subnode in node.subnodes ?? [] {
                search(subnode)
            }
        }
        search(paneNode)
        return result
    }
    
    private func requestLayout(animated: Bool = false) {
        self.headerNode.requestUpdateLayout?(animated)
    }

    // Patchgram: kick off the "Show Registration Date" lookup for this peer. The store
    // answers from its persistent cache whenever it can — an account creation date never
    // changes — so a peer that has been opened before costs no request at all, and the
    // paid backend lookup only happens the first time an id is seen.
    private func updatePatchgramRegistrationDate(peer: EnginePeer?) {
        // Bots are excluded: a bot has no registration date worth showing, and the upstream lookup
        // is billed per id — asking for one spends a request to learn nothing.
        guard PatchgramRuntime.showRegistrationDate, case let .user(user) = peer, !user.isDeleted, user.botInfo == nil else {
            return
        }
        let userId = user.id.id._internalGetInt64Value()
        if self.patchgramRegistrationDateDisposable == nil {
            self.patchgramRegistrationDateDisposable = (PatchgramRegistrationDateStore.shared.updated
            |> deliverOnMainQueue).startStrict(next: { [weak self] updatedUserId in
                guard let self, case let .user(user) = self.data?.peer, user.id.id._internalGetInt64Value() == updatedUserId else {
                    return
                }
                // infoItems reads the store during layout, so a relayout is what
                // actually inserts the row.
                self.requestLayout(animated: true)
            })
        }
        PatchgramRegistrationDateStore.shared.request(userId: userId)
    }

    // Patchgram: ask when this account joined the channel or supergroup being shown. Only its own
    // membership has a date to show, so a peer the account is not in produces nothing.
    private func updatePatchgramChannelJoinDate(peer: EnginePeer?) {
        guard PatchgramRuntime.showChannelJoinedDate, case let .channel(channel) = peer, channel.participationStatus == .member else {
            return
        }
        self.observePatchgramJoinDateStore()
        PatchgramChannelJoinDateStore.shared.request(context: self.context, peerId: channel.id, participantId: self.context.account.peerId)
    }

    // Patchgram: ask when the user whose profile this is joined the group or channel it was opened
    // from — the member-list counterpart of the row above. The screen is handed only the peer, so
    // the chat has to come from the navigation stack: the nearest group or channel below this
    // profile, whether that is its info screen (the member list lives there) or the chat itself
    // (an avatar tapped in the history).
    private func updatePatchgramMemberJoinDate(peer: EnginePeer?) {
        guard PatchgramRuntime.showChannelJoinedDate, !self.isSettings, !self.isMyProfile, case let .user(user) = peer else {
            return
        }
        // Resolved once. Until then every data update retries, because the controller is not yet in
        // a navigation stack while the first ones arrive.
        if self.patchgramMemberJoinPeerId == nil {
            guard let sourcePeerId = self.patchgramMemberJoinSourcePeerId() else {
                return
            }
            self.patchgramMemberJoinPeerId = sourcePeerId
            self.patchgramMemberJoinTitleDisposable = (self.context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: sourcePeerId))
            |> deliverOnMainQueue).startStrict(next: { [weak self] sourcePeer in
                guard let self, let sourcePeer else {
                    return
                }
                let title = sourcePeer.compactDisplayTitle
                if self.patchgramMemberJoinTitle != title {
                    self.patchgramMemberJoinTitle = title
                    self.requestLayout(animated: false)
                }
            })
        }
        guard let sourcePeerId = self.patchgramMemberJoinPeerId, !self.patchgramMemberJoinRequested else {
            return
        }
        self.patchgramMemberJoinRequested = true
        self.observePatchgramJoinDateStore()
        PatchgramChannelJoinDateStore.shared.request(context: self.context, peerId: sourcePeerId, participantId: user.id)
    }

    // The formatted "Joined <chat>" value, or nil while either half of it is still missing.
    private var patchgramMemberJoined: (title: String, timestamp: Int32)? {
        guard PatchgramRuntime.showChannelJoinedDate, let sourcePeerId = self.patchgramMemberJoinPeerId, let title = self.patchgramMemberJoinTitle else {
            return nil
        }
        guard let timestamp = PatchgramChannelJoinDateStore.shared.cachedDate(accountPeerId: self.context.account.peerId, peerId: sourcePeerId, participantId: self.peerId) else {
            return nil
        }
        return (title, timestamp)
    }

    private func patchgramMemberJoinSourcePeerId() -> EnginePeer.Id? {
        guard let navigationController = self.controller?.navigationController as? NavigationController else {
            return nil
        }
        let groupNamespaces = [Namespaces.Peer.CloudGroup, Namespaces.Peer.CloudChannel]
        for controller in navigationController.viewControllers.reversed() {
            if let infoController = controller as? PeerInfoScreenImpl {
                if infoController === self.controller {
                    continue
                }
                if groupNamespaces.contains(infoController.peerId.namespace) {
                    return infoController.peerId
                }
            } else if let chatController = controller as? ChatController, let chatPeerId = chatController.chatLocation.peerId, groupNamespaces.contains(chatPeerId.namespace) {
                return chatPeerId
            }
        }
        return nil
    }

    // Both joined-date rows are built during layout out of the store's cache, so a value landing has
    // to ask for a relayout. One subscription serves both; the key says which row it was for.
    // Patchgram "Collectible Prices": ask for the purchase price of every username and +888 number
    // this profile shows, so the rows can tag the collectibles among them.
    private func patchgramRequestCollectiblePrices(data: PeerInfoScreenData) {
        guard PatchgramRuntime.nftCollectiblePrices, !self.isSettings, let peer = data.peer else {
            return
        }
        var subjects: [PatchgramCollectiblePriceStore.Subject] = []
        switch peer {
        case let .user(user):
            if let phone = user.phone, PatchgramCollectiblePriceStore.Subject.isCollectiblePhoneNumber(phone) {
                subjects.append(.phoneNumber(phone))
            }
            subjects.append(contentsOf: user.usernames.filter { $0.isActive }.map { .username($0.username) })
            if user.usernames.isEmpty, let addressName = user.addressName {
                subjects.append(.username(addressName))
            }
        case let .channel(channel):
            subjects.append(contentsOf: channel.usernames.filter { $0.isActive }.map { .username($0.username) })
            if channel.usernames.isEmpty, let addressName = channel.addressName {
                subjects.append(.username(addressName))
            }
        default:
            break
        }
        guard !subjects.isEmpty else {
            return
        }
        if self.patchgramCollectiblePriceDisposable == nil {
            self.patchgramCollectiblePriceDisposable = (PatchgramCollectiblePriceStore.shared.updated
            |> deliverOnMainQueue).startStrict(next: { [weak self] _ in
                self?.requestLayout(animated: false)
            })
        }
        for subject in subjects {
            PatchgramCollectiblePriceStore.shared.request(context: self.context, subject: subject)
        }
    }

    private func observePatchgramJoinDateStore() {
        guard self.patchgramChannelJoinDateDisposable == nil else {
            return
        }
        self.patchgramChannelJoinDateDisposable = (PatchgramChannelJoinDateStore.shared.updated
        |> deliverOnMainQueue).startStrict(next: { [weak self] key in
            guard let self, key.accountPeerId == self.context.account.peerId else {
                return
            }
            let isOwnMembershipRow = key.participantId == self.context.account.peerId && self.data?.peer?.id == key.peerId
            let isMemberRow = key.participantId == self.peerId && key.peerId == self.patchgramMemberJoinPeerId
            if isOwnMembershipRow || isMemberRow {
                self.requestLayout(animated: true)
            }
        })
    }

    private func openDeletePeer() {
        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.peerId))
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let strongSelf = self, let peer = peer else {
                return
            }
            var isGroup = false
            if case let .channel(channel) = peer {
                if case .group = channel.info {
                    isGroup = true
                }
            } else if case .legacyGroup = peer {
                isGroup = true
            }
            let presentationData = strongSelf.presentationData
            
            let alertTitle: String
            let title: String
            let text: String
            if isGroup {
                alertTitle = strongSelf.presentationData.strings.ChannelInfo_DeleteGroup
                title = strongSelf.presentationData.strings.PeerInfo_DeleteGroupTitle
                text = strongSelf.presentationData.strings.PeerInfo_DeleteGroupText(peer.debugDisplayTitle).string
            } else {
                alertTitle = strongSelf.presentationData.strings.ChannelInfo_DeleteChannel
                title = strongSelf.presentationData.strings.PeerInfo_DeleteChannelTitle
                text = strongSelf.presentationData.strings.PeerInfo_DeleteChannelText(peer.debugDisplayTitle).string
            }
            
            let alertController = AlertScreen(
                title: alertTitle,
                text: text,
                actions: [
                    .init(title: presentationData.strings.Common_Cancel),
                    .init(title: title, type: .defaultDestructive, action: {
                        self?.deletePeerChat(peer: peer, globally: true)
                    })
                ],
                updatedPresentationData: (initial: presentationData, signal: .single(presentationData))
            )
            strongSelf.view.endEditing(true)
            strongSelf.controller?.present(alertController, in: .window(.root))
        })
    }
    
    func openLeavePeer(delete: Bool) {
        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.peerId))
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let strongSelf = self, let peer = peer else {
                return
            }
            
            var isGroup = false
            if case let .channel(channel) = peer {
                if case .group = channel.info {
                    isGroup = true
                }
            } else if case .legacyGroup = peer {
                isGroup = true
            }
            
            let title: String
            let text: String
            let actionText: String
            
            if delete {
                if isGroup {
                    title = strongSelf.presentationData.strings.PeerInfo_DeleteGroupTitle
                    text = strongSelf.presentationData.strings.PeerInfo_DeleteGroupText(peer.debugDisplayTitle).string
                } else {
                    title = strongSelf.presentationData.strings.PeerInfo_DeleteChannelTitle
                    text = strongSelf.presentationData.strings.PeerInfo_DeleteChannelText(peer.debugDisplayTitle).string
                }
                actionText = strongSelf.presentationData.strings.Common_Delete
            } else {
                if isGroup {
                    title = strongSelf.presentationData.strings.PeerInfo_LeaveGroupTitle
                    text = strongSelf.presentationData.strings.PeerInfo_LeaveGroupText(peer.debugDisplayTitle).string
                } else {
                    title = strongSelf.presentationData.strings.PeerInfo_LeaveChannelTitle
                    text = strongSelf.presentationData.strings.PeerInfo_LeaveChannelText(peer.debugDisplayTitle).string
                }
                actionText = strongSelf.presentationData.strings.PeerInfo_AlertLeaveAction
            }
            
            strongSelf.view.endEditing(true)

            strongSelf.controller?.present(textAlertController(context: strongSelf.context, title: title, text: text, actions: [
                TextAlertAction(type: .destructiveAction, title: actionText, action: {
                    self?.deletePeerChat(peer: peer, globally: delete)
                }),
                TextAlertAction(type: .genericAction, title: strongSelf.presentationData.strings.Common_Cancel, action: {
                })
            ], parseMarkdown: true), in: .window(.root))
        })
    }
    
    private func deletePeerChat(peer: EnginePeer, globally: Bool) {
        guard let controller = self.controller, let navigationController = controller.navigationController as? NavigationController else {
            return
        }
        guard let navigationTarget = resolveChatListNavigationTarget(navigationController: navigationController, excluding: controller) else {
            return
        }
        navigationTarget.chatListController.maybeAskForPeerChatRemoval(peer: EngineRenderedPeer(peer: peer), joined: false, deleteGloballyIfPossible: globally, completion: { [weak navigationController, weak self] deleted in
            guard deleted, let navigationController = navigationController else {
                return
            }
            if PatchgramRuntime.blackHoleDeletion, self?.presentationData.reduceMotion == false, let source = self?.scrollNode.view, let window = source.window {
                let _ = ChatBlackHoleEffect.play(sources: [source], in: window)
            }
            if let popToController = navigationTarget.popToController {
                let _ = navigationController.popToViewController(popToController, animated: true)
            } else {
                navigationController.popToRoot(animated: true)
            }
        }, removed: {
        })
    }
    
    func deleteProfilePhoto(_ item: PeerInfoAvatarListItem) {
        let dismiss = self.headerNode.avatarListNode.listContainerNode.deleteItem(item)
        if dismiss {
            if self.headerNode.isAvatarExpanded {
                self.headerNode.updateIsAvatarExpanded(false, transition: .immediate)
            }
            if let (layout, navigationHeight) = self.validLayout {
                self.scrollNode.view.setContentOffset(CGPoint(), animated: false)
                self.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .immediate, additive: false)
            }
        }
    }
    
    func openAddMember() {
        guard let controller = self.controller, !controller.presentAccountFrozenInfoIfNeeded() else {
            return
        }
        guard let data = self.data, let groupPeer = data.peer else {
            return
        }
        
        presentAddMembersImpl(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, parentController: controller, groupPeer: groupPeer, selectAddMemberDisposable: self.selectAddMemberDisposable, addMemberDisposable: self.addMemberDisposable)
    }
    
    private var isPreparingQrCode = false

    func openQrCode(fromNavigationButton: Bool = false) {
        guard let data = self.data, let peer = data.peer, let controller = self.controller else {
            return
        }
        
        var threadId: Int64?
        if case let .replyThread(message) = self.chatLocation {
            threadId = message.threadId
        }
        
        var temporary = false
        if (self.isSettings || self.isMyProfile) && self.data?.globalSettings?.privacySettings?.phoneDiscoveryEnabled == false && (self.data?.peer?.addressName ?? "").isEmpty {
            temporary = true
        }
        let qrController = self.context.sharedContext.makeChatQrCodeScreen(context: self.context, peer: peer, threadId: threadId, temporary: temporary)
        if fromNavigationButton, self.isSettings, let qrController = qrController as? ChatQrCodeScreen {
            guard !self.isPreparingQrCode else {
                return
            }
            self.isPreparingQrCode = true
            let layout = (controller.parent as? ViewController)?.currentlyAppliedLayout ?? controller.currentlyAppliedLayout
            qrController.prepareForNavigationExpansion(layout: layout, ready: { [weak self, weak controller] in
                self?.isPreparingQrCode = false
                guard let controller, controller.view.window != nil else {
                    return
                }
                controller.expansionQrCodeToPush = qrController
                controller.push(qrController)
            })
            return
        }
        controller.push(qrController)
    }
    
    func openPremiumGift() {
        // Patchgram "Paid Visuals — Gifts": suppress every "Send a gift" entry point.
        if PatchgramRuntime.disablePaidVisualsGifts {
            return
        }
        guard let controller = self.controller, !controller.presentAccountFrozenInfoIfNeeded() else {
            return
        }
        let premiumGiftOptions = self.data?.premiumGiftOptions ?? []
        let premiumOptions = premiumGiftOptions.filter { $0.users == 1 }.map { CachedPremiumGiftOption(months: $0.months, currency: $0.currency, amount: $0.amount, botUrl: "", storeProductId: $0.storeProductId) }
    
        var hasBirthday = false
        if let cachedUserData = self.data?.cachedData as? CachedUserData {
            hasBirthday = hasBirthdayToday(cachedData: cachedUserData)
        }
        
        // The recipient is the peer the profile describes: on a secret chat's profile `peerId` is
        // the secret chat, which a gift cannot be sent to, and `data.peer` is the user.
        let giftsController = self.context.sharedContext.makeGiftOptionsController(
            context: self.context,
            peerId: self.data?.peer?.id ?? self.peerId,
            premiumOptions: premiumOptions,
            hasBirthday: hasBirthday,
            completion: { [weak self] in
                guard let self, let profileGiftsContext = self.data?.profileGiftsContext else {
                    return
                }
                Queue.mainQueue().after(0.5) {
                    profileGiftsContext.reload()
                }
            }
        )
        controller.push(giftsController)
    }
    
    private func openBotPreviewEditor(target: Stories.PendingTarget, source: Any, transitionIn: (UIView, CGRect, UIImage?)?) {
        let context = self.context

        let externalState = MediaEditorTransitionOutExternalState(
            storyTarget: target,
            isForcedTarget: false,
            isPeerArchived: false,
            transitionOut: nil
        )
        
        let controller = context.sharedContext.makeBotPreviewEditorScreen(
            context: context,
            source: source,
            target: target,
            transitionArguments: transitionIn,
            transitionOut: { [weak self] in
                guard let self else {
                    return nil
                }
                
                if let pane = self.paneContainerNode.currentPane?.node as? PeerInfoStoryPaneNode, let transitionView = pane.extractPendingStoryTransitionView() {
                    return BotPreviewEditorTransitionOut(
                        destinationView: transitionView,
                        destinationRect: transitionView.bounds,
                        destinationCornerRadius: 0.0,
                        completion: { [weak transitionView] in
                            transitionView?.removeFromSuperview()
                        }
                    )
                }
                
                return nil
            },
            externalState: externalState,
            completion: { result, commit in
                if let rootController = context.sharedContext.mainWindow?.viewController as? TelegramRootControllerInterface {
                    var viewControllers = rootController.viewControllers
                    viewControllers = viewControllers.filter { !($0 is AttachmentController)}
                    rootController.setViewControllers(viewControllers, animated: false)
                    
                    rootController.proceedWithStoryUpload(target: target, results: [result], existingMedia: nil, forwardInfo: nil, externalState: externalState, commit: commit)
                }
            },
            cancelled: {}
        )
        self.controller?.push(controller)
    }
    
    private func openPostStory(sourceFrame: CGRect?) {
        guard let controller = self.controller, !controller.presentAccountFrozenInfoIfNeeded() else {
            return
        }
        self.postingAvailabilityDisposable?.dispose()
        
        if let data = self.data, case let .user(user) = data.peer, let botInfo = user.botInfo {
            if !botInfo.flags.contains(.canEdit) {
                return
            }
            let storyController = self.context.sharedContext.makeStoryMediaPickerScreen(
                context: self.context,
                isDark: false,
                forCollage: false,
                selectionLimit: nil,
                getSourceRect: { return .zero },
                completion: { [weak self] result, transitionView, transitionRect, transitionImage, transitionOut, dismissed in
                    guard let self else {
                        return
                    }
                    
                    guard let pane = self.paneContainerNode.currentPane?.node as? PeerInfoStoryPaneNode else {
                        return
                    }
                    
                    self.openBotPreviewEditor(target: .botPreview(id: self.peerId, language: pane.currentBotPreviewLanguage?.id), source: result, transitionIn: (transitionView, transitionRect, transitionImage))
                },
                multipleCompletion: { _, _ in },
                dismissed: {},
                groupsPresented: {}
            )
            controller.push(storyController)
        } else {
            let canPostStatus: Signal<StoriesUploadAvailability, NoError>
            canPostStatus = self.context.engine.messages.checkStoriesUploadAvailability(target: .peer(self.peerId))
            
            self.postingAvailabilityDisposable = (canPostStatus
            |> deliverOnMainQueue).startStrict(next: { [weak self] status in
                guard let self else {
                    return
                }
                switch status {
                case .available:
                    var cameraTransitionIn: StoryCameraTransitionIn?
                    if let rightButtonView = self.navigationButtonView(for: .postStory) {
                        cameraTransitionIn = StoryCameraTransitionIn(
                            sourceView: rightButtonView,
                            sourceRect: rightButtonView.bounds,
                            sourceCornerRadius: rightButtonView.bounds.height * 0.5,
                            useFillAnimation: false
                        )
                    }
                    
                    if let rootController = self.context.sharedContext.mainWindow?.viewController as? TelegramRootControllerInterface {
                        let coordinator = rootController.openStoryCamera(mode: .photo, customTarget: self.peerId == self.context.account.peerId ? nil : .peer(self.peerId), resumeLiveStream: false, transitionIn: cameraTransitionIn, transitionedIn: {}, transitionOut: self.storyCameraTransitionOut())
                        coordinator?.animateIn()
                    }
                case .channelBoostRequired:
                    self.postingAvailabilityDisposable?.dispose()
                    
                    self.postingAvailabilityDisposable = combineLatest(
                        queue: Queue.mainQueue(),
                        self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.peerId)),
                        self.context.engine.peers.getChannelBoostStatus(peerId: self.peerId),
                        self.context.engine.peers.getMyBoostStatus()
                    ).startStrict(next: { [weak self] peer, boostStatus, myBoostStatus in
                        guard let self, let peer, let boostStatus, let myBoostStatus else {
                            return
                        }
                        
                        if let navigationController = self.controller?.navigationController as? NavigationController {
                            if let previousController = navigationController.viewControllers.last as? ShareWithPeersScreen {
                                previousController.dismiss()
                            }
                            let controller = self.context.sharedContext.makePremiumBoostLevelsController(context: self.context, peerId: peer.id, subject: .stories, boostStatus: boostStatus, myBoostStatus: myBoostStatus, forceDark: false, openStats: { [weak self] in
                                if let self {
                                    self.openStats(section: .boosts, boostStatus: boostStatus)
                                }
                            })
                            navigationController.pushViewController(controller)
                        }
                        
                        self.hapticFeedback.impact(.light)
                    }).strict()
                case .premiumRequired, .monthlyLimit, .weeklyLimit, .expiringLimit:
                    if let sourceFrame {
                        let context = self.context
                        let location = CGRect(origin: CGPoint(x: sourceFrame.midX, y: sourceFrame.maxY), size: CGSize())
                        
                        let text: String
                        text = self.presentationData.strings.StoryFeed_TooltipPremiumPostingLimited
                        
                        let tooltipController = TooltipScreen(
                            context: context,
                            account: context.account,
                            sharedContext: context.sharedContext,
                            text: .markdown(text: text),
                            style: .customBlur(UIColor(rgb: 0x2a2a2a), 2.0),
                            icon: .none,
                            location: .point(location, .top),
                            shouldDismissOnTouch: { [weak self] point, containerFrame in
                                if containerFrame.contains(point) {
                                    let controller = context.sharedContext.makePremiumIntroController(context: context, source: .stories, forceDark: false, dismissed: nil)
                                    self?.controller?.push(controller)
                                    return .dismiss(consume: true)
                                } else {
                                    return .dismiss(consume: false)
                                }
                            }
                        )
                        self.controller?.present(tooltipController, in: .current)
                    }
                default:
                    break
                }
            }).strict()
        }
    }
    
    private func storyCameraTransitionOut() -> (Stories.PendingTarget?, Bool) -> StoryCameraTransitionOut? {
        return { [weak self] target, _ in
            guard let self else {
                return nil
            }
            
            if let data = self.data, case let .user(user) = data.peer, let _ = user.botInfo {
                if let pane = self.paneContainerNode.currentPane?.node as? PeerInfoStoryPaneNode, let transitionView = pane.extractPendingStoryTransitionView() {
                    return StoryCameraTransitionOut(
                        destinationView: transitionView,
                        destinationRect: transitionView.bounds,
                        destinationCornerRadius: 0.0,
                        completion: { [weak transitionView] in
                            transitionView?.removeFromSuperview()
                        }
                    )
                }
                
                return nil
            } else {
                if !self.headerNode.isAvatarExpanded {
                    let transitionView = self.headerNode.avatarListNode.avatarContainerNode.avatarNode.contentNode.view
                    return StoryCameraTransitionOut(
                        destinationView: transitionView,
                        destinationRect: transitionView.bounds,
                        destinationCornerRadius: transitionView.bounds.height * 0.5
                    )
                }
                
                return nil
            }
        }
    }
    
    fileprivate func openPaymentMethod() {
        self.controller?.push(AddPaymentMethodSheetScreen(context: self.context, action: { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.controller?.push(PaymentCardEntryScreen(context: strongSelf.context, completion: { result in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.controller?.push(paymentMethodListScreen(context: strongSelf.context, items: [result]))
            }))
        }))
    }
    
    private func updateBio(_ bio: String) {
        self.state = self.state.withUpdatingBio(bio)
        if let (layout, navigationHeight) = self.validLayout {
            self.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .animated(duration: 0.2, curve: .easeInOut), additive: false)
        }
    }
    
    func activateSearch() {
        guard let (layout, navigationBarHeight) = self.validLayout, self.searchDisplayController == nil else {
            return
        }
        guard let controller = self.controller else {
            return
        }
        
        if let currentPaneKey = self.paneContainerNode.currentPaneKey, case .savedMessages = currentPaneKey, let paneNode = self.paneContainerNode.currentPane?.node as? PeerInfoChatPaneNode {
            paneNode.activateSearch()
            return
        } else if let currentPaneKey = self.paneContainerNode.currentPaneKey, case .savedMessagesChats = currentPaneKey, let paneNode = self.paneContainerNode.currentPane?.node as? PeerInfoChatListPaneNode {
            paneNode.activateSearch()
            return
        }
        
        self.controller?.navigationBar?.setRowHiddenByScreen(true, transition: .animated(duration: 0.3, curve: .easeInOut))
        
        // A glass search bar, with its own glass close (X) at the row's right end.
        var searchHasGlassClose = false
        if self.isSettings {
            self.setupFaqIfNeeded()
            
            if let settings = self.data?.globalSettings {
                searchHasGlassClose = true
                self.searchDisplayController = SearchDisplayController(
                    presentationData: self.presentationData,
                    mode: .navigation,
                    placeholder: self.presentationData.strings.Settings_Search,
                    hasBackground: false,
                    contentNode: SettingsSearchContainerNode(
                        context: self.context,
                        openResult: { [weak self] result in
                            if let strongSelf = self, let navigationController = strongSelf.controller?.navigationController as? NavigationController {
                                result.present(strongSelf.context, navigationController, { [weak self] mode, controller in
                                    if let strongSelf = self {
                                        switch mode {
                                            case .push:
                                                if let controller = controller {
                                                    strongSelf.controller?.push(controller)
                                                }
                                            case .modal:
                                                if let controller = controller {
                                                    strongSelf.controller?.present(controller, in: .window(.root), with: ViewControllerPresentationArguments(presentationAnimation: .modalSheet, completion: { [weak self] in
                                                        self?.deactivateSearch()
                                                    }))
                                                }
                                            case .immediate:
                                                if let controller = controller {
                                                    strongSelf.controller?.present(controller, in: .window(.root), with: nil)
                                                }
                                            case .dismiss:
                                                strongSelf.deactivateSearch()
                                        }
                                    }
                                })
                            }
                        },
                        openContextMenu: { [weak self] item, sourceNode, rect, gesture in
                            guard let self else {
                                return
                            }

                            let link = "tg://settings/\(item.id)"
                            let items: [ContextMenuItem] = [
                                .action( ContextMenuActionItem(
                                    text: "Copy Link",
                                    icon: { theme in
                                        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Link"), color: theme.contextMenu.primaryColor)
                                    },
                                    action: { [weak self] _, f in
                                        f(.default)
                                        
                                        UIPasteboard.general.string = link
                                        guard let self else {
                                            return
                                        }
                                        self.controller?.present(UndoOverlayController(presentationData: presentationData, content: .linkCopied(title: nil, text: self.presentationData.strings.Conversation_LinkCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
                                    }
                                ))
                            ]
                            let contextController = makeContextController(
                                presentationData: self.presentationData,
                                source: .extracted(PeerInfoContextExtractedContentSource(sourceNode: sourceNode)),
                                items: .single(ContextController.Items(content: .list(items))),
                                recognizer: nil,
                                gesture: gesture as? ContextGesture
                            )
                            self.context.sharedContext.mainWindow?.presentInGlobalOverlay(contextController)
                        },
                        resolvedFaqUrl: self.cachedFaq.get(),
                        exceptionsList: .single(settings.notificationExceptions),
                        archivedStickerPacks: .single(settings.archivedStickerPacks),
                        privacySettings: .single(settings.privacySettings),
                        hasTwoStepAuth: self.hasTwoStepAuth.get(),
                        twoStepAuthData: self.twoStepAccessConfiguration.get(),
                        activeSessionsContext: self.activeSessionsContextAndCount.get() |> map { $0?.0 },
                        webSessionsContext: self.activeSessionsContextAndCount.get() |> map { $0?.2 }
                    ),
                    cancel: { [weak self] in
                        self?.deactivateSearch()
                    },
                    fieldStyle: .glass
                )
            }
        } else if let currentPaneKey = self.paneContainerNode.currentPaneKey, case .members = currentPaneKey {
            searchHasGlassClose = true
            self.searchDisplayController = SearchDisplayController(presentationData: self.memberSearchPresentationData, mode: .navigation, placeholder: self.presentationData.strings.Common_Search, hasBackground: true, hasSeparator: true, contentNode: ChannelMembersSearchContainerNode(context: self.context, forceTheme: nil, peerId: self.peerId, mode: .searchMembers, filters: [], searchContext: self.groupMembersSearchContext, openPeer: { [weak self] peer, participant in
                self?.openPeer(peerId: peer.id, navigation: .info(nil))
            }, updateActivity: { _ in
            }, pushController: { [weak self] c in
                self?.controller?.push(c)
            }), cancel: { [weak self] in
                self?.deactivateSearch()
            }, fieldStyle: .glass)
        } else if let currentPaneKey = self.paneContainerNode.currentPaneKey, case .savedMessagesChats = currentPaneKey {
            let contentNode = ChatListSearchContainerNode(context: self.context, animationCache: self.context.animationCache, animationRenderer: self.context.animationRenderer, filter: [.removeSearchHeader], requestPeerType: nil, location: .savedMessagesChats(peerId: self.context.account.peerId), folder: nil, displaySearchFilters: false, hasDownloads: false, initialFilter: .chats, openPeer: { [weak self] peer, _, _, _ in
                guard let self else {
                    return
                }
                guard let navigationController = self.controller?.navigationController as? NavigationController else {
                    return
                }
                self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(
                    navigationController: navigationController,
                    context: self.context,
                    chatLocation: .replyThread(ChatReplyThreadMessage(
                        peerId: self.context.account.peerId,
                        threadId: peer.id.toInt64(),
                        channelMessageId: nil,
                        isChannelPost: false,
                        isForumPost: false,
                        isMonoforumPost: false,
                        maxMessage: nil,
                        maxReadIncomingMessageId: nil,
                        maxReadOutgoingMessageId: nil,
                        unreadCount: 0,
                        initialFilledHoles: IndexSet(),
                        initialAnchor: .automatic,
                        isNotAvailable: false
                    )),
                    subject: nil,
                    keepStack: .always
                ))
            }, openDisabledPeer: { _, _, _ in
            }, openRecentPeerOptions: { _ in
            }, openMessage: { [weak self] peer, threadId, messageId, deactivateOnAction in
                guard let self else {
                    return
                }
                guard let navigationController = self.controller?.navigationController as? NavigationController else {
                    return
                }
                self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(
                    navigationController: navigationController,
                    context: self.context,
                    chatLocation: .replyThread(ChatReplyThreadMessage(
                        peerId: self.context.account.peerId,
                        threadId: peer.id.toInt64(),
                        channelMessageId: nil,
                        isChannelPost: false,
                        isForumPost: false,
                        isMonoforumPost: false,
                        maxMessage: nil,
                        maxReadIncomingMessageId: nil,
                        maxReadOutgoingMessageId: nil,
                        unreadCount: 0,
                        initialFilledHoles: IndexSet(),
                        initialAnchor: .automatic,
                        isNotAvailable: false
                    )),
                    subject: nil,
                    keepStack: .always
                ))
            }, addContact: { _ in
            }, peerContextAction: nil, present: { [weak self] c, a in
                guard let self else {
                    return
                }
                self.controller?.present(c, in: .window(.root), with: a)
            }, presentInGlobalOverlay: { [weak self] c, a in
                guard let self else {
                    return
                }
                self.controller?.presentInGlobalOverlay(c, with: a)
            }, navigationController: self.controller?.navigationController as? NavigationController, parentController: { [weak self] in
                guard let self else {
                    return nil
                }
                return self.controller
            })
            
            self.searchDisplayController = SearchDisplayController(presentationData: self.presentationData, mode: .list, placeholder: self.presentationData.strings.Common_Search, hasBackground: true, hasSeparator: true, contentNode: contentNode, cancel: { [weak self] in
                self?.deactivateSearch()
            })
        } else {
            var tagMask: EngineMessage.Tags = .file
            if let currentPaneKey = self.paneContainerNode.currentPaneKey {
                switch currentPaneKey {
                case .links:
                    tagMask = .webPage
                case .music:
                    tagMask = .music
                default:
                    break
                }
            }
            
            // Search the chat the panes list, not the profile's own chat.
            let sharedMediaChatLocation = self.sharedMediaChatLocation
            searchHasGlassClose = true
            self.searchDisplayController = SearchDisplayController(presentationData: self.presentationData, mode: .navigation, placeholder: self.presentationData.strings.Common_Search, hasBackground: false, contentNode: ChatHistorySearchContainerNode(context: self.context, peerId: sharedMediaChatLocation.peerId, threadId: sharedMediaChatLocation.chatLocation.threadId, tagMask: tagMask, interfaceInteraction: self.chatInterfaceInteraction), cancel: { [weak self] in
                self?.deactivateSearch()
            }, fieldStyle: .glass)
        }
        
        // The close comes in where the slot's search fades out with the row: the two swap icons one at a time.
        if searchHasGlassClose, self.navigationItems.appliedSlotIsRightmost, let searchDisplayController = self.searchDisplayController {
            searchDisplayController.closeReplacesScreenButton = true
            self.navigationIconButton.setIconHiddenBySearch(true, animated: true)
        }
        
        self.searchDisplayController?.containerLayoutUpdated(layout, navigationBarHeight: navigationBarHeight, transition: .immediate)
        self.searchDisplayController?.activate(insertSubnode: { [weak self] subnode, isSearchBar in
            guard let self else {
                return
            }
            if isSearchBar {
                self.headerNode.searchBarContainer.addSubnode(subnode)
            } else {
                self.headerNode.searchContainer.addSubnode(subnode)
            }
        }, placeholder: nil)
        
        if self.isSettings {
            (controller.parent as? TabBarController)?.updateIsTabBarHidden(true, transition: .animated(duration: 0.4, curve: .spring))
        }
        
        self.containerLayoutUpdated(layout: layout, navigationHeight: navigationBarHeight, transition: .immediate)
    }
    
    func deactivateSearch() {
        guard let controller = self.controller, let searchDisplayController = self.searchDisplayController else {
            return
        }
        self.searchDisplayController = nil
        searchDisplayController.deactivate(placeholder: nil)
        self.navigationIconButton.setIconHiddenBySearch(false, animated: true)
        
        controller.dismissAllTooltips()
        
        if self.isSettings {
            (self.controller?.parent as? TabBarController)?.updateIsTabBarHidden(false, transition: .animated(duration: 0.4, curve: .spring))
        }
        
        if let (layout, navigationHeight) = self.validLayout {
            self.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .animated(duration: 0.4, curve: .spring), additive: false)
        }
    }

    weak var mediaGalleryContextMenu: ContextController?

    func displaySharedMediaFastScrollingTooltip() {
        guard let buttonView = self.navigationButtonView(for: .more) else {
            return
        }
        guard let controller = self.controller else {
            return
        }
        let buttonFrame = buttonView.convert(buttonView.bounds, to: self.view)
        controller.present(TooltipScreen(account: self.context.account, sharedContext: self.context.sharedContext, text: .plain(text: self.presentationData.strings.SharedMedia_CalendarTooltip), style: .default, icon: .none, location: .point(buttonFrame.insetBy(dx: 0.0, dy: 5.0), .top), shouldDismissOnTouch: { point, _ in
            return .dismiss(consume: false)
        }), in: .current)
    }

    func openMediaCalendar() {
        var initialTimestamp = Int32(Date().timeIntervalSince1970)

        guard let pane = self.paneContainerNode.currentPane?.node as? PeerInfoVisualMediaPane, let calendarSource = pane.calendarSource else {
            return
        }
        // The grid has no top item while it is empty or still loading; the calendar then opens at
        // the current date.
        if let timestamp = pane.currentTopTimestamp() {
            initialTimestamp = timestamp
        }

        var dismissCalendarScreen: (() -> Void)?

        let calendarScreen = CalendarMessageScreen(
            context: self.context,
            peerId: self.peerId,
            calendarSource: calendarSource,
            initialTimestamp: initialTimestamp,
            enableMessageRangeDeletion: false,
            canNavigateToEmptyDays: false,
            navigateToDay: { [weak self] c, index, _ in
                guard let strongSelf = self else {
                    c.dismiss()
                    return
                }
                guard let pane = strongSelf.paneContainerNode.currentPane?.node as? PeerInfoVisualMediaPane else {
                    c.dismiss()
                    return
                }

                pane.scrollToItem(index: index)

                c.dismiss()
            },
            previewDay: { [weak self] _, index, sourceNode, sourceRect, gesture in
                guard let strongSelf = self, let index = index else {
                    return
                }

                var items: [ContextMenuItem] = []

                items.append(.action(ContextMenuActionItem(text: strongSelf.presentationData.strings.SharedMedia_ViewInChat, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/GoToMessage"), color: theme.contextMenu.primaryColor)
                }, action: { _, f in
                    f(.dismissWithoutContent)
                    dismissCalendarScreen?()

                    guard let strongSelf = self else {
                        return
                    }

                    // The calendar has only the day's message index; the message itself (which the
                    // calendar stores locally) tells which topic of a forum it is in. Without it, a
                    // forum opens its topic list and drops the message.
                    let _ = (strongSelf.context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: index.id))
                    |> deliverOnMainQueue).startStandalone(next: { message in
                        guard let strongSelf = self else {
                            return
                        }
                        let destination: PeerInfoMessageChatDestination
                        if let message, let messageDestination = strongSelf.sharedMediaMessageChatDestination(message: message) {
                            destination = messageDestination
                        } else if let peer = strongSelf.data?.chatPeer {
                            destination = .peer(peer)
                        } else {
                            return
                        }
                        strongSelf.openSharedMediaChat(destination: destination, messageId: index.id, navigation: .returnToExisting)
                    })
                })))

                let chatController = strongSelf.context.sharedContext.makeChatController(context: strongSelf.context, chatLocation: .peer(id: strongSelf.peerId), subject: .message(id: .id(index.id), highlight: nil, timecode: nil, setupReply: false), botStart: nil, mode: .standard(.previewing), params: nil)
                chatController.canReadHistory.set(false)
                let contextController = makeContextController(presentationData: strongSelf.presentationData, source: .controller(ContextControllerContentSourceImpl(controller: chatController, sourceNode: sourceNode, sourceRect: sourceRect, passthroughTouches: true)), items: .single(ContextController.Items(content: .list(items))), gesture: gesture)
                strongSelf.controller?.presentInGlobalOverlay(contextController)
            }
        )

        self.controller?.push(calendarScreen)
        dismissCalendarScreen = { [weak calendarScreen] in
            calendarScreen?.dismiss(completion: nil)
        }
    }
    
    func presentEmojiList(packReference: StickerPackReference) {
        guard let peerController = self.controller else {
            return
        }
        let presentationData = self.presentationData
        let navigationController = peerController.navigationController as? NavigationController
        let controller = StickerPackScreen(context: self.context, updatedPresentationData: peerController.updatedPresentationData, mainStickerPack: packReference, stickerPacks: [packReference], parentNavigationController: navigationController, sendEmoji: nil, actionPerformed: { [weak self] actions in
            guard let strongSelf = self else {
                return
            }
            let context = strongSelf.context
            if let (info, items, action) = actions.first {
                let isEmoji = info.id.namespace == Namespaces.ItemCollection.CloudEmojiPacks
                
                switch action {
                case .add:
                    strongSelf.controller?.presentInGlobalOverlay(UndoOverlayController(presentationData: presentationData, content: .stickersModified(title: isEmoji ? presentationData.strings.EmojiPackActionInfo_AddedTitle : presentationData.strings.StickerPackActionInfo_AddedTitle, text: isEmoji ? presentationData.strings.EmojiPackActionInfo_AddedText(info.title).string : presentationData.strings.StickerPackActionInfo_AddedText(info.title).string, undo: false, info: info, topItem: items.first, context: context), elevatedLayout: false, animateInAsReplacement: false, action: { _ in
                        return true
                    }))
                case let .remove(positionInList):
                    strongSelf.controller?.presentInGlobalOverlay(UndoOverlayController(presentationData: presentationData, content: .stickersModified(title: isEmoji ? presentationData.strings.EmojiPackActionInfo_RemovedTitle : presentationData.strings.StickerPackActionInfo_RemovedTitle, text: isEmoji ? presentationData.strings.EmojiPackActionInfo_RemovedText(info.title).string : presentationData.strings.StickerPackActionInfo_RemovedText(info.title).string, undo: true, info: info, topItem: items.first, context: context), elevatedLayout: false, animateInAsReplacement: false, action: { action in
                        if case .undo = action {
                            let _ = context.engine.stickers.addStickerPackInteractively(info: info, items: items, positionInList: positionInList).startStandalone()
                        }
                        return true
                    }))
                }
            }
        })
        peerController.present(controller, in: .window(.root))
    }
    
    private func suggestBirthdate() {
        // The user the profile describes, not `peerId`: on a secret chat's profile that is
        // the secret chat, which the request cannot address. The suggestion is posted in
        // the cloud chat with the user, so that is the chat to open afterwards.
        guard let peerId = self.data?.peer?.id else {
            return
        }
        let controller = context.sharedContext.makeBirthdaySuggestionScreen(
            context: self.context,
            peerId: peerId,
            completion: { [weak self] value in
                guard let self else {
                    return
                }
                
                let _ = self.context.engine.peers.suggestBirthday(peerId: peerId, birthday: value).startStandalone()
                                
                self.performNavigationButtonAction?(.cancel, nil, nil)
                self.openChat(peerId: peerId)
            }
        )
        self.controller?.push(controller)
    }
    
    private func suggestPhoto() {
        self.controller?.openAvatarForEditing(mode: .suggest)
    }
    
    private func setCustomPhoto() {
        self.controller?.openAvatarForEditing(mode: .custom)
    }
    
    private func resetCustomPhoto() {
        // `peer`, not `peerId`: on a secret chat's profile `peerId` is the secret chat.
        guard let peer = self.data?.peer else {
            return
        }
        let alertController = textAlertController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, title: nil, text: self.presentationData.strings.UserInfo_ResetToOriginalAlertText(peer.compactDisplayTitle).string, actions: [
            TextAlertAction(type: .genericAction, title: self.presentationData.strings.Common_Cancel, action: {
                
            }),
            TextAlertAction(type: .defaultAction, title: self.presentationData.strings.UserInfo_ResetToOriginalAlertReset, action: { [weak self] in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.updateAvatarDisposable.set((strongSelf.context.engine.contacts.updateContactPhoto(peerId: peer.id, resource: nil, videoResource: nil, videoStartTimestamp: nil, markup: nil, mode: .custom, mapResourceToAvatarSizes: { resource, representations in
                    mapResourceToAvatarSizes(engine: strongSelf.context.engine, resource: resource, representations: representations)
                })
                |> deliverOnMainQueue).startStrict(next: { [weak self] _ in
                    guard let strongSelf = self else {
                        return
                    }
                    strongSelf.state = strongSelf.state.withUpdatingAvatar(nil).withAvatarUploadProgress(nil)

                    if let (layout, navigationHeight) = strongSelf.validLayout {
                        strongSelf.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .animated(duration: 0.2, curve: .easeInOut), additive: false)
                    }
                }))
            })
        ])
        self.controller?.present(alertController, in: .window(.root))
    }
 
    private var memberSearchPresentationData: PresentationData {
        return self.controller?.untintedPresentationData ?? self.presentationData
    }

    private var memberSearchBackgroundPresentationData: PresentationData? {
        if self.searchDisplayController != nil, self.paneContainerNode.currentPaneKey == .members {
            return self.memberSearchPresentationData
        }
        return nil
    }

    private func navigationItemResources() -> PeerInfoNavigationItemResources {
        let theme = self.presentationData.theme
        let strings = self.presentationData.strings
        if let cached = self.cachedNavigationItemResources, cached.theme === theme, cached.strings === strings {
            return cached.resources
        }
        let resources = PeerInfoNavigationItemResources(
            edit: strings.Common_Edit,
            cancel: strings.Common_Cancel,
            done: strings.Common_Done,
            qrCodeImage: PresentationResourcesRootController.navigationQrCodeIcon(theme),
            qrCodeLabel: strings.PeerInfo_QRCode_Title,
            postStoryImage: PresentationResourcesRootController.navigationPostStoryIcon(theme),
            postStoryLabel: strings.Story_Privacy_PostStory,
            standaloneSearchImage: PresentationResourcesRootController.navigationCompactSearchWhiteIcon(theme),
            searchWithTagsImage: PresentationResourcesRootController.navigationCompactTagsSearchWhiteIcon(theme),
            searchLabel: strings.Common_Search,
            moreLabel: strings.Common_More,
            giftManagerImage: UIImage(bundleImageName: "PatchgramManagerGifts").flatMap { generateScaledImage(image: $0, size: CGSize(width: 30.0, height: 30.0), opaque: false) },
            giftManagerLabel: patchgramLocalized("Manage Gifts")
        )
        self.cachedNavigationItemResources = (theme, strings, resources)
        return resources
    }

    /// Changes animate on the bar's capsules once the screen is on screen; before (the first set, data arriving while it
    /// loads, a profile opened at a pane swapping to the pane's set) they apply as they are.
    private func applyNavigationButtons(_ set: PeerInfoNavigationButtonSet) {
        guard let controller = self.controller else {
            return
        }
        let postStorySize = self.patchgramPostStoryButton.update(key: .postStory, presentationData: self.presentationData, height: 44.0, hasBackdrop: false)
        self.patchgramPostStoryButton.frame = CGRect(origin: .zero, size: postStorySize)
        self.patchgramPostStoryButton.updateContentsColor(contentsColor: self.navigationButtonColor ?? self.presentationData.theme.rootController.navigationBar.buttonColor, transition: .immediate)
        // The custom node is hosted after this call. Render its image now so the first glass
        // frame has content, even before the node enters a display interface state.
        self.patchgramPostStoryButton.recursivelyEnsureDisplaySynchronously(true)
        self.navigationItems.apply(set, resources: self.navigationItemResources(), to: controller.navigationItem, animated: self.didApplyNavigationButtons && controller.didAppear)
        self.didApplyNavigationButtons = true
        if let slotKey = self.navigationItems.appliedSlotKey {
            self.navigationIconButton.update(key: slotKey, strings: self.presentationData.strings)
            // Only while it is shown: a node leaving with the glass's change keeps its colour as the bar's own leaving
            // items do (recoloured at once, the leaving search glyph flashed dark on the cover).
            if let navigationButtonColor = self.navigationButtonColor, self.navigationIconButtonColor != navigationButtonColor {
                self.navigationIconButtonColor = navigationButtonColor
                self.navigationIconButton.updateContentsColor(navigationButtonColor, transition: .immediate)
            }
        }
    }

    private func applyNavigationGlass(_ glass: PeerInfoNavigationGlass, transition: ContainedViewLayoutTransition) {
        guard !PatchgramDesign.isLegacyDesignEnabled else { return }
        guard let navigationBar = self.controller?.navigationBar else {
            return
        }
        if let applied = self.appliedNavigationGlass, applied.glass == glass, applied.theme === self.presentationData.theme, applied.strings === self.presentationData.strings {
            return
        }
        self.appliedNavigationGlass = (glass, self.presentationData.theme, self.presentationData.strings)
        let base = NavigationBarPresentationData(presentationData: self.presentationData)
        let theme = peerInfoNavigationBarTheme(glass: glass, base: base.theme)
        let colorTransition: ContainedViewLayoutTransition = self.didApplyNavigationButtons ? transition : .immediate
        navigationBar.updatePresentationData(NavigationBarPresentationData(theme: theme, strings: base.strings), transition: colorTransition)
        self.navigationButtonColor = theme.buttonColor
        self.patchgramPostStoryButton.updateContentsColor(contentsColor: theme.buttonColor, transition: colorTransition)
    }

    /// A bar button's view, for a tooltip or a transition's source.
    func navigationButtonView(for key: PeerInfoHeaderNavigationButtonKey) -> UIView? {
        if peerInfoNavigationKeyUsesSlot(key) {
            return self.navigationItems.appliedSlotKey == key ? self.navigationIconButton.view : nil
        }
        guard let item = self.navigationItems.existingItem(for: key) else {
            return nil
        }
        return self.controller?.navigationBar?.rightButtonView(for: item)
    }

    func updatePresentationData(_ presentationData: PresentationData) {
        self.presentationData = presentationData
        self.panePresentationDataPromise.set(.single(presentationData))
        self.searchDisplayController?.updatePresentationData(self.memberSearchBackgroundPresentationData ?? self.presentationData)

        self.updateBackgroundColor()
    
        
        if let (layout, navigationHeight) = self.validLayout {
            self.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .immediate)
        }
    }
    
    private func updateNavigationHeight(width: CGFloat, defaultHeight: CGFloat, insets: UIEdgeInsets, transition: ContainedViewLayoutTransition) -> CGFloat {
        var navigationHeight = defaultHeight
        if let customNavigationContentNode = self.headerNode.customNavigationContentNode {
            var mappedTransition = transition
            if customNavigationContentNode.supernode == nil {
                mappedTransition = .immediate
            }
            let contentHeight = customNavigationContentNode.update(width: width, defaultHeight: defaultHeight, insets: insets, transition: mappedTransition)
            navigationHeight = contentHeight
        }
        return navigationHeight
    }
    
    func applyLayoutHeldDuringExpansion() {
        self.contentOffsetWhenLent = nil
        if let held = self.layoutHeldDuringExpansion ?? self.validLayout.flatMap({ (layout: $0.0, navigationHeight: $0.1) }) {
            self.layoutHeldDuringExpansion = nil
            // The music strip arrived or left while the views were lent (the header still has what it had when they were
            // lent): it moves in as it does outside an expansion, instead of appearing in one frame.
            let stripChanged = self.headerNode.hasBottomStrip != self.hasProfileMusic(data: self.data)
            self.containerLayoutUpdated(layout: held.layout, navigationHeight: held.navigationHeight, transition: stripChanged ? .animated(duration: 0.3, curve: .spring) : .immediate)
        }
        let actions = self.actionsAfterExpansion
        self.actionsAfterExpansion = []
        actions.forEach { $0() }
    }

    func containerLayoutUpdated(layout: ContainerViewLayout, navigationHeight: CGFloat, transition: ContainedViewLayoutTransition, additive: Bool = false) {
        if self.isLentToExpansion {
            self.layoutHeldDuringExpansion = (layout, navigationHeight)
            return
        }
        self.validLayout = (layout, navigationHeight)

        // Patchgram Liquid Glass concept: the screen colour depends on editing state and peer data,
        // both of which funnel through this relayout — keep it in sync here (cheap, idempotent).
        if self.usesProfileDesign {
            self.updateBackgroundColor()
        }

        let hadCustomNavigationContent = self.headerNode.customNavigationContentNode != nil
        self.headerNode.customNavigationContentNode = self.paneContainerNode.currentPane?.node.navigationContentNode
        let endedCustomNavigationContent = hadCustomNavigationContent && self.headerNode.customNavigationContentNode == nil
        
        var isScrollEnabled = !self.isMediaOnly && self.headerNode.customNavigationContentNode == nil
        if self.state.selectedStoryIds != nil || self.state.paneIsReordering {
            isScrollEnabled = false
        }
        if self.scrollNode.view.isScrollEnabled != isScrollEnabled {
            self.scrollNode.view.isScrollEnabled = isScrollEnabled
        }
        
        let navigationHeight = self.updateNavigationHeight(width: layout.size.width - layout.safeInsets.left - layout.safeInsets.right, defaultHeight: navigationHeight, insets: UIEdgeInsets(), transition: transition)
        
        if self.headerNode.isAvatarExpanded && !self.headerNode.avatarExpansionFits(containerSize: layout.size) {
            self.headerNode.updateIsAvatarExpanded(false, transition: transition)
        }
        
        if let searchDisplayController = self.searchDisplayController {
            searchDisplayController.containerLayoutUpdated(layout, navigationBarHeight: navigationHeight + 10.0, transition: transition)
            if !searchDisplayController.isDeactivating {
                //vanillaInsets.top += (layout.statusBarHeight ?? 0.0) - navigationBarHeightDelta
            }
        }
        
        self.ignoreScrolling = true
        
        transition.updateFrame(node: self.scrollNode, frame: CGRect(origin: CGPoint(), size: layout.size))
        
        if self.isSettings {
            let edgeEffectHeight: CGFloat = layout.intrinsicInsets.bottom
            let edgeEffectFrame = CGRect(origin: CGPoint(x: 0.0, y: layout.size.height - edgeEffectHeight), size: CGSize(width: layout.size.width, height: edgeEffectHeight))
            transition.updateFrame(view: self.edgeEffectView, frame: edgeEffectFrame)
            self.edgeEffectView.update(content: self.presentationData.theme.list.blocksBackgroundColor, rect: edgeEffectFrame, edge: .bottom, edgeSize: edgeEffectFrame.height, transition: ComponentTransition(transition))
        }
        
        let sectionSpacing: CGFloat = 24.0
        
        var contentHeight: CGFloat = 0.0
        
        let sideInsets = peerInfoSideInsets(layout: layout)
        let headerInset = sideInsets.base
        
        let _ = self.updateNavigationButtonSets(layout: layout)
        let headerHeight = self.headerNode.update(width: layout.size.width, containerHeight: layout.size.height, containerInset: headerInset, sideInsets: sideInsets, statusBarHeight: layout.navigationBarStatusBarHeight ?? 0.0, navigationHeight: navigationHeight, presentedInFormSheet: layout.presentedInFormSheet, isMediaOnly: self.isMediaOnly, contentOffset: self.isMediaOnly ? 212.0 : self.scrollNode.view.contentOffset.y, paneContainerY: self.paneContainerNode.frame.minY, presentationData: self.presentationData, peer: self.data?.savedMessagesPeer ?? self.data?.peer, cachedData: self.data?.cachedData, threadData: self.data?.threadData, peerNotificationSettings: self.data?.peerNotificationSettings, threadNotificationSettings: self.data?.threadNotificationSettings, globalNotificationSettings: self.data?.globalNotificationSettings, statusData: self.data?.status, panelStatusData: self.customStatusData, isSecretChat: self.peerId.namespace == Namespaces.Peer.SecretChat, isContact: self.data?.isContact ?? false, isSettings: self.isSettings, state: self.state, profileGiftsContext: self.data?.profileGiftsContext, screenData: self.data, profileAppearanceColors: self.controller?.effectiveProfileAppearanceColors, isSearching: self.searchDisplayController != nil, searchPresentationData: self.memberSearchBackgroundPresentationData, metrics: layout.metrics, deviceMetrics: layout.deviceMetrics, transition: self.headerNode.navigationTransition == nil ? transition : .immediate, additive: additive, animateHeader: transition.isAnimated && self.headerNode.navigationTransition == nil)
        
        let headerFrame = CGRect(origin: CGPoint(x: 0.0, y: contentHeight), size: CGSize(width: layout.size.width, height: layout.size.height))
        if additive {
            transition.updateFrameAdditive(node: self.headerNode, frame: headerFrame)
        } else {
            transition.updateFrame(node: self.headerNode, frame: headerFrame)
        }
        if self.isMediaOnly {
            contentHeight += navigationHeight
        }
        
        var validRegularSections: [AnyHashable] = []
        if !self.isMediaOnly {
            var insets = UIEdgeInsets()
            insets.left += sideInsets.sectionLeft
            insets.right += sideInsets.sectionRight
            
            let items = self.isSettings ? settingsItems(data: self.data, context: self.context, presentationData: self.presentationData, interaction: self.interaction, isExpanded: self.headerNode.isAvatarExpanded) : infoItems(data: self.data, context: self.context, presentationData: self.presentationData, interaction: self.interaction, reactionSourceMessageId: self.reactionSourceMessageId, canDeleteReaction: self.canDeleteReaction, callMessages: self.callMessages, chatLocation: self.chatLocation, isOpenedFromChat: self.isOpenedFromChat, isMyProfile: self.isMyProfile, patchgramMemberJoined: self.patchgramMemberJoined)
            
            contentHeight += headerHeight
            if !((self.isSettings || self.isMyProfile) && self.state.isEditing) {
                contentHeight += sectionSpacing + 12.0
            }
              
            var isFirst = true
            for (sectionId, sectionItems) in items {
                let isFirstSection = isFirst
                isFirst = false
                validRegularSections.append(sectionId)
                
                var wasAdded = false
                let sectionNode: PeerInfoScreenItemSectionContainerNode
                if let current = self.regularSections[sectionId] {
                    sectionNode = current
                } else {
                    sectionNode = PeerInfoScreenItemSectionContainerNode()
                    self.regularSections[sectionId] = sectionNode
                    self.scrollNode.insertSubnode(sectionNode, belowSubnode: self.paneContainerNode)
                    wasAdded = true
                }
                
                let fadesIn = wasAdded && transition.isAnimated && (self.isSettings || self.isMyProfile || sectionId == AnyHashable(InfoSection.agentProviders)) && !self.state.isEditing
                if fadesIn {
                    sectionNode.alpha = 0.0
                    transition.updateAlpha(node: sectionNode, alpha: self.underHeaderContentsAlpha, delay: 0.1)
                }
                             
                let sectionWidth = layout.size.width - insets.left - insets.right
                // A badge description on its own is a footer, not an empty profile card.
                // Remove the card-to-card gap when there are no profile values in its section.
                if !self.state.isEditing, sectionItems.count == 1,
                   let comment = sectionItems.first as? PeerInfoScreenCommentItem,
                   comment.id == AnyHashable(9005) {
                    contentHeight -= sectionSpacing
                }
                if isFirstSection && sectionItems.first is PeerInfoScreenHeaderItem && !self.state.isEditing {
                    // These 16 are taken back only when the header has no cover behind it, so a section
                    // title does not float in empty space. 12.0 asks `Peer.profileColor`, and there that
                    // property folds in a star-gift status — a gift cover answers it with the gift's own
                    // outer colour. Here it was split in two: `profileColor` is now the raw field alone
                    // and the gift lives in `effectiveProfileColor`, so this guard stopped seeing a gift
                    // cover and tightened the gap under one by 16.
                    let hasCover: Bool
                    if PatchgramDesign.isLegacyDesignEnabled {
                        hasCover = self.data?.peer?.effectiveProfileColor != nil
                    } else {
                        hasCover = self.data?.peer?.profileColor != nil
                    }
                    if !hasCover && !self.headerNode.hasBottomStrip {
                        contentHeight -= 16.0
                    }
                }
                let sectionHeight = sectionNode.update(context: self.context, width: sectionWidth, safeInsets: UIEdgeInsets(), hasCorners: !insets.left.isZero, presentationData: self.presentationData, items: sectionItems, conceptCardColor: self.conceptCardColor, transition: fadesIn ? .immediate : transition)
                let sectionFrame = CGRect(origin: CGPoint(x: insets.left, y: contentHeight), size: CGSize(width: sectionWidth, height: sectionHeight))
                if fadesIn {
                    sectionNode.frame = sectionFrame
                } else if additive {
                    transition.updateFrameAdditive(node: sectionNode, frame: sectionFrame)
                } else {
                    transition.updateFrame(node: sectionNode, frame: sectionFrame)
                }
                
                if !fadesIn {
                    transition.updateAlpha(node: sectionNode, alpha: self.state.isEditing ? 0.0 : self.underHeaderContentsAlpha)
                }
                if !sectionHeight.isZero && !self.state.isEditing {
                    contentHeight += sectionHeight
                    contentHeight += sectionSpacing
                }
            }
            var removeRegularSections: [AnyHashable] = []
            for (sectionId, _) in self.regularSections {
                if !validRegularSections.contains(sectionId) {
                    removeRegularSections.append(sectionId)
                }
            }
            for sectionId in removeRegularSections {
                if let sectionNode = self.regularSections.removeValue(forKey: sectionId) {
                    var alphaTransition = transition
                    if let sectionId = sectionId as? SettingsSection, case .edit = sectionId {
                        sectionNode.layer.animatePosition(from: CGPoint(), to: CGPoint(x: 0.0, y: -layout.size.width * 0.7), duration: 0.4, delay: 0.0, timingFunction: kCAMediaTimingFunctionSpring, mediaTimingFunction: nil, removeOnCompletion: false, additive: true, completion: nil)
                        
                        if alphaTransition.isAnimated {
                            alphaTransition = .animated(duration: 0.12, curve: .easeInOut)
                        }
                    }
                    transition.updateAlpha(node: sectionNode, alpha: 0.0, completion: { [weak sectionNode] _ in
                        sectionNode?.removeFromSupernode()
                    })
                }
            }
            
            var validEditingSections: [AnyHashable] = []
            let editItems = (self.isSettings || self.isMyProfile) ? settingsEditingItems(data: self.data, state: self.state, context: self.context, presentationData: self.presentationData, interaction: self.interaction, isMyProfile: self.isMyProfile) : editingItems(data: self.data, boostStatus: self.boostStatus, state: self.state, chatLocation: self.chatLocation, context: self.context, presentationData: self.presentationData, interaction: self.interaction)

            for (sectionId, sectionItems) in editItems {
                var insets = UIEdgeInsets()
                insets.left += sideInsets.sectionLeft
                insets.right += sideInsets.sectionRight

                validEditingSections.append(sectionId)
                
                var wasAdded = false
                let sectionNode: PeerInfoScreenItemSectionContainerNode
                if let current = self.editingSections[sectionId] {
                    sectionNode = current
                } else {
                    wasAdded = true
                    sectionNode = PeerInfoScreenItemSectionContainerNode()
                    self.editingSections[sectionId] = sectionNode
                    self.scrollNode.insertSubnode(sectionNode, belowSubnode: self.paneContainerNode)
                }
                
                let sectionWidth = layout.size.width - insets.left - insets.right
                let sectionHeight = sectionNode.update(context: self.context, width: sectionWidth, safeInsets: UIEdgeInsets(), hasCorners: !insets.left.isZero, presentationData: self.presentationData, items: sectionItems, transition: transition)
                let sectionFrame = CGRect(origin: CGPoint(x: insets.left, y: contentHeight), size: CGSize(width: sectionWidth, height: sectionHeight))
                
                if wasAdded {
                    sectionNode.frame = sectionFrame
                    sectionNode.alpha = self.state.isEditing ? 1.0 : 0.0
                } else {
                    if additive {
                        transition.updateFrameAdditive(node: sectionNode, frame: sectionFrame)
                    } else {
                        transition.updateFrame(node: sectionNode, frame: sectionFrame)
                    }
                    transition.updateAlpha(node: sectionNode, alpha: self.state.isEditing ? 1.0 : 0.0)
                }
                if !sectionHeight.isZero && self.state.isEditing {
                    contentHeight += sectionHeight
                    contentHeight += sectionSpacing
                }
            }
            var removeEditingSections: [AnyHashable] = []
            for (sectionId, _) in self.editingSections {
                if !validEditingSections.contains(sectionId) {
                    removeEditingSections.append(sectionId)
                }
            }
            for sectionId in removeEditingSections {
                if let sectionNode = self.editingSections.removeValue(forKey: sectionId) {
                    sectionNode.removeFromSupernode()
                }
            }
        }
        
        let paneContainerSize = CGSize(width: layout.size.width, height: layout.size.height - navigationHeight)
        var restoreContentOffset: CGPoint?
        if additive {
            restoreContentOffset = self.scrollNode.view.contentOffset
        }
        
        if !self.isMediaOnly && !PatchgramDesign.isLegacyDesignEnabled {
            // 12.0 puts nothing between the last section and the pane container: the loop above has already
            // added `sectionSpacing` (24) after the section, and that is the gap. The glass layout claws 18
            // of it back, which is why the strip sat almost against the block above it.
            contentHeight -= 18.0
        }
        let paneContainerFrame = CGRect(origin: CGPoint(x: 0.0, y: contentHeight), size: paneContainerSize)
        if self.state.isEditing || (self.data?.availablePanes ?? []).isEmpty {
            transition.updateAlpha(node: self.paneContainerNode, alpha: 0.0)
            ComponentTransition(transition).setAlpha(view: self.paneContainerNode.headerContainer, alpha: 0.0)
            // No pane follows the last section: restore its spacing and clear the home indicator.
            if !self.isMediaOnly {
                contentHeight += 18.0
            }
            if !self.isSettings {
                // Settings already reserves this via scrollNode.contentInset.
                contentHeight += layout.intrinsicInsets.bottom
            }
        } else {
            contentHeight += layout.size.height - navigationHeight
            transition.updateAlpha(node: self.paneContainerNode, alpha: 1.0)
            ComponentTransition(transition).setAlpha(view: self.paneContainerNode.headerContainer, alpha: 1.0)
        }
        
        if let selectedMessageIds = self.state.selectedMessageIds {
            var wasAdded = false
            let selectionPanelNode: PeerInfoSelectionPanelNode
            if let current = self.paneContainerNode.selectionPanelNode {
                selectionPanelNode = current
            } else {
                wasAdded = true
                selectionPanelNode = PeerInfoSelectionPanelNode(context: self.context, presentationData: self.presentationData, peerId: self.peerId, deleteMessages: { [weak self] in
                    guard let strongSelf = self else {
                        return
                    }
                    strongSelf.deleteMessages(messageIds: nil)
                }, shareMessages: { [weak self] in
                    guard let strongSelf = self, let messageIds = strongSelf.state.selectedMessageIds, !messageIds.isEmpty, strongSelf.peerId.namespace != Namespaces.Peer.SecretChat else {
                        return
                    }
                    let _ = (strongSelf.context.engine.data.get(EngineDataMap(
                        messageIds.map(TelegramEngine.EngineData.Item.Messages.Message.init)
                    ))
                    |> deliverOnMainQueue).startStandalone(next: { messageMap in
                        let messages = messageMap.values.compactMap { $0 }
                        
                        if let strongSelf = self, !messages.isEmpty {
                            strongSelf.performNavigationButtonAction?(.selectionDone, nil, nil)
                            
                            strongSelf.view.endEditing(true)
                            strongSelf.context.sharedContext.presentExternalShare(context: strongSelf.context, subject: .messages(messages.sorted(by: { lhs, rhs in
                                return lhs.index < rhs.index
                            }).map({ $0._asMessage() })), shareAsLink: false)
                        }
                    })
                }, forwardMessages: { [weak self] in
                    guard let strongSelf = self, strongSelf.peerId.namespace != Namespaces.Peer.SecretChat else {
                        return
                    }
                    strongSelf.forwardMessages(messageIds: nil)
                }, reportMessages: { [weak self] in
                    guard let strongSelf = self, let messageIds = strongSelf.state.selectedMessageIds, !messageIds.isEmpty else {
                        return
                    }
                    strongSelf.view.endEditing(true)
                    
                    strongSelf.context.sharedContext.makeContentReportScreen(context: strongSelf.context, subject: .messages(Array(messageIds).sorted()), forceDark: false, present: { [weak self] controller in
                        self?.controller?.push(controller)
                    }, completion: {}, requestSelectMessages: nil)
                }, displayCopyProtectionTip: { [weak self] sourceView, save in
                    if let strongSelf = self, let peer = strongSelf.data?.peer, let messageIds = strongSelf.state.selectedMessageIds, !messageIds.isEmpty {
                        let _ = (strongSelf.context.engine.data.get(EngineDataMap(
                            messageIds.map(TelegramEngine.EngineData.Item.Messages.Message.init)
                        ))
                        |> deliverOnMainQueue).startStandalone(next: { [weak self] messageMap in
                            guard let strongSelf = self else {
                                return
                            }
                            let messages = messageMap.values.compactMap { $0 }
                            enum PeerType {
                                case group
                                case channel
                                case bot
                                case user
                            }
                            var isBot = false
                            for message in messages {
                                if let author = message.author, case let .user(user) = author {
                                    if user.botInfo != nil && !user.id.isVerificationCodes {
                                        isBot = true
                                    }
                                    break
                                }
                            }
                            let type: PeerType
                            if isBot {
                                type = .bot
                            } else if case let .user(user) = peer {
                                if user.botInfo != nil && !user.id.isVerificationCodes {
                                    type = .bot
                                } else {
                                    type = .user
                                }
                            } else if case let .channel(channel) = peer, case .broadcast = channel.info {
                                type = .channel
                            }  else {
                                type = .group
                            }
                            
                            let text: String
                            switch type {
                            case .group:
                                text = save ? strongSelf.presentationData.strings.Conversation_CopyProtectionSavingDisabledGroup : strongSelf.presentationData.strings.Conversation_CopyProtectionForwardingDisabledGroup
                            case .channel:
                                text = save ? strongSelf.presentationData.strings.Conversation_CopyProtectionSavingDisabledChannel : strongSelf.presentationData.strings.Conversation_CopyProtectionForwardingDisabledChannel
                            case .bot:
                                text = save ? strongSelf.presentationData.strings.Conversation_CopyProtectionSavingDisabledBot : strongSelf.presentationData.strings.Conversation_CopyProtectionForwardingDisabledBot
                            case .user:
                                text = save ? strongSelf.presentationData.strings.Conversation_CopyProtectionSavingDisabledSecret : strongSelf.presentationData.strings.Conversation_CopyProtectionForwardingDisabledSecret
                            }
                            
                            strongSelf.copyProtectionTooltipController?.dismiss()
                            let tooltipController = TooltipController(content: .text(text), baseFontSize: strongSelf.presentationData.listsFontSize.baseDisplaySize, dismissByTapOutside: true, dismissImmediatelyOnLayoutUpdate: true)
                            strongSelf.copyProtectionTooltipController = tooltipController
                            tooltipController.dismissed = { [weak tooltipController] _ in
                                if let strongSelf = self, let tooltipController = tooltipController, strongSelf.copyProtectionTooltipController === tooltipController {
                                    strongSelf.copyProtectionTooltipController = nil
                                }
                            }
                            strongSelf.controller?.present(tooltipController, in: .window(.root), with: TooltipControllerPresentationArguments(sourceNodeAndRect: {
                                if let strongSelf = self {
                                    let rect = sourceView.convert(sourceView.bounds, to: strongSelf.view).offsetBy(dx: 0.0, dy: 3.0)
                                    return (strongSelf, rect)
                                }
                                return nil
                            }))
                        })
                   }
                })
                self.paneContainerNode.selectionPanelNode = selectionPanelNode
                self.paneContainerNode.addSubnode(selectionPanelNode)
                if let viewForOverlayContent = selectionPanelNode.viewForOverlayContent {
                    self.paneContainerNode.view.addSubview(viewForOverlayContent)
                }
            }
            selectionPanelNode.selectionPanel.selectedMessages = selectedMessageIds
            let panelHeight = selectionPanelNode.update(layout: layout, presentationData: self.presentationData, transition: wasAdded ? .immediate : transition)
            let panelFrame = CGRect(origin: CGPoint(x: 0.0, y: paneContainerSize.height - panelHeight), size: CGSize(width: layout.size.width, height: panelHeight))
            if wasAdded {
                selectionPanelNode.frame = panelFrame
                transition.animatePositionAdditive(node: selectionPanelNode, offset: CGPoint(x: 0.0, y: panelHeight))
                
                if let viewForOverlayContent = selectionPanelNode.viewForOverlayContent {
                    viewForOverlayContent.frame = panelFrame
                    transition.animatePositionAdditive(layer: viewForOverlayContent.layer, offset: CGPoint(x: 0.0, y: panelHeight))
                }
            } else {
                transition.updateFrame(node: selectionPanelNode, frame: panelFrame)
                
                if let viewForOverlayContent = selectionPanelNode.viewForOverlayContent {
                    transition.updateFrame(view: viewForOverlayContent, frame: panelFrame)
                }
            }
        } else if let selectionPanelNode = self.paneContainerNode.selectionPanelNode {
            self.paneContainerNode.selectionPanelNode = nil
            transition.updateFrame(node: selectionPanelNode, frame: CGRect(origin: CGPoint(x: 0.0, y: layout.size.height), size: selectionPanelNode.bounds.size), completion: { [weak selectionPanelNode] _ in
                selectionPanelNode?.removeFromSupernode()
                selectionPanelNode?.viewForOverlayContent?.removeFromSuperview()
            })
        }
        
        if self.isSettings {
            contentHeight = max(contentHeight, layout.size.height + 140.0 - layout.intrinsicInsets.bottom)
        }
        self.scrollNode.view.contentSize = CGSize(width: layout.size.width, height: contentHeight)
        if self.isSettings {
            self.scrollNode.view.contentInset = UIEdgeInsets(top: 0.0, left: 0.0, bottom: layout.intrinsicInsets.bottom, right: 0.0)
        }
        if let restoreContentOffset = restoreContentOffset {
            self.scrollNode.view.contentOffset = restoreContentOffset
        }
        if endedCustomNavigationContent && !self.isSettings && !self.isMyProfile {
            // When a pane's own navigation content (Saved Messages' search) goes, the offset must not rest inside the band
            // where the header cross-fades the peer's status with the pane's: both then show at once ("last seen" over
            // "4 messages", seen after cancelling that search). A drag never rests there (`scrollViewWillEndDragging`
            // pins it), so neither does this.
            let paneAreaExpansionDistance: CGFloat = 32.0
            let paneAreaExpansionFinalPoint = paneContainerFrame.minY - navigationHeight
            let offsetY = self.scrollNode.view.contentOffset.y
            if offsetY > paneAreaExpansionFinalPoint - paneAreaExpansionDistance && offsetY < paneAreaExpansionFinalPoint {
                self.scrollNode.view.contentOffset = CGPoint(x: 0.0, y: paneAreaExpansionFinalPoint)
            }
        }
                
        if additive {
            transition.updateFrameAdditive(node: self.paneContainerNode, frame: paneContainerFrame)
        } else {
            transition.updateFrame(node: self.paneContainerNode, frame: paneContainerFrame)
        }
        if additive {
            transition.updateFrameAdditive(view: self.paneContainerNode.headerContainer, frame: paneContainerFrame)
        } else {
            transition.updateFrame(view: self.paneContainerNode.headerContainer, frame: paneContainerFrame)
        }
                
        self.ignoreScrolling = false
        self.updateNavigation(transition: transition, additive: additive, animateHeader: self.controller?.didAppear ?? false)
        
        if !self.didSetReady && self.data != nil {
            self.didSetReady = true
            let avatarReady = self.headerNode.avatarListNode.isReady.get()
            let combinedSignal = combineLatest(queue: .mainQueue(),
                avatarReady,
                self.storiesReady.get(),
                self.paneContainerNode.isReady.get()
            )
            |> map { a, b, c in
                return a && b && c
            }
            let diagnosticsKey = self.isSettings ? nil : "\(self.peerId.toInt64())"
            self._ready.set(combinedSignal
            |> filter { $0 }
            |> take(1)
            |> afterNext { _ in
                if let diagnosticsKey {
                    PatchgramDiagnostics.operationStep("profile.open", key: diagnosticsKey, step: "ready", endAfter: "appeared")
                }
            })
        }
    }
    
    // Patchgram Liquid Glass concept: the flat colour the header's cover gradient fades into, so the
    // profile colour can continue past the header instead of hard-cutting into the list background.
    // nil whenever the peer has no cover (or the concept design is off), which keeps the stock look.
    private var conceptScreenBackgroundColor: UIColor? {
        guard self.usesProfileDesign, !self.isSettings, !self.state.isEditing else {
            return nil
        }
        // Mirrors the header's own cover-subject resolution, including the Patchgram paid-visual
        // switches that suppress the cover entirely.
        if PatchgramRuntime.disablePaidVisualsPremium {
            return nil
        }
        let isDark = self.presentationData.theme.overallDarkAppearance
        if let status = self.data?.peer?.emojiStatus, case let .starGift(_, _, _, _, _, _, outerColor, _, _) = status.content, !PatchgramRuntime.disablePaidVisualsGifts {
            return UIColor(rgb: UInt32(bitPattern: outerColor))
        }
        if let sampledColors = self.controller?.effectiveProfileAppearanceColors {
            return sampledColors.bottom
        }
        if let profileColor = self.data?.peer?.profileColor {
            let colors = self.context.peerNameColors.getProfile(profileColor, dark: isDark)
            return colors.secondary ?? colors.main
        }
        return nil
    }

    // Non-nil switches the cards to the floating glass style over a cover colour. The colour itself
    // is a legacy hint; the cards render real glass regardless.
    private var conceptCardColor: UIColor? {
        if let coverColor = self.conceptScreenBackgroundColor {
            var coverBrightness: CGFloat = 0.0
            coverColor.getHue(nil, saturation: nil, brightness: &coverBrightness, alpha: nil)
            return coverBrightness > 0.6 ? UIColor(white: 0.0, alpha: 0.15) : UIColor(white: 1.0, alpha: 0.1)
        }
        return nil
    }

    private func updateBackgroundColor() {
        if let conceptColor = self.conceptScreenBackgroundColor {
            self.backgroundColor = conceptColor
            return
        }
        let color: UIColor
        if self.paneContainerNode.currentPaneKey == .gifts {
            color = self.presentationData.theme.list.blocksBackgroundColor
        } else {
            color = self.presentationData.theme.list.blocksBackgroundColor.mixedWith(self.presentationData.theme.list.plainBackgroundColor, alpha: self.effectiveAreaExpansionFraction)
        }
        if let expansionBackgroundView = self.expansionBackgroundView {
            expansionBackgroundView.backgroundColor = color
            return
        }
        self.backgroundColor = color
    }
        
    private var hasQrButton = false
    fileprivate func updateNavigation(transition: ContainedViewLayoutTransition, additive: Bool, animateHeader: Bool) {
        // Held with the layout while an expansion has the header's views; the held layout's application runs it.
        if self.isLentToExpansion {
            return
        }
        let offsetY = self.scrollNode.view.contentOffset.y
        
        if self.isSettings, !(self.controller?.movingInHierarchy == true) {
            var bottomInset = self.scrollNode.view.contentInset.bottom
            if let layout = self.validLayout?.0, case .compact = layout.metrics.widthClass {
                bottomInset = min(83.0, bottomInset)
            }
            let bottomOffsetY = max(0.0, self.scrollNode.view.contentSize.height + bottomInset - offsetY - self.scrollNode.frame.height)
            let backgroundAlpha: CGFloat = min(30.0, bottomOffsetY) / 30.0
            
            if let tabBarController = self.controller?.parent as? TabBarController {
                tabBarController.updateBackgroundAlpha(backgroundAlpha, transition: transition)
            }
        }
                
        if self.state.isEditing || offsetY <= 50.0 || self.paneContainerNode.alpha.isZero {
            if !self.scrollNode.view.bounces {
                self.scrollNode.view.bounces = true
                self.scrollNode.view.alwaysBounceVertical = true
            }
        } else {
            if self.scrollNode.view.bounces {
                self.scrollNode.view.bounces = false
                self.scrollNode.view.alwaysBounceVertical = false
            }
        }
                
        if let (layout, navigationHeight) = self.validLayout {
            let navigationHeight = self.updateNavigationHeight(width: layout.size.width - layout.safeInsets.left - layout.safeInsets.right, defaultHeight: navigationHeight, insets: UIEdgeInsets(), transition: transition)
            let _ = self.updateNavigationButtonSets(layout: layout)
            
            let updateHeader = {
                let sideInsets = peerInfoSideInsets(layout: layout)
                let headerInset = sideInsets.base

                let _ = self.headerNode.update(width: layout.size.width, containerHeight: layout.size.height, containerInset: headerInset, sideInsets: sideInsets, statusBarHeight: layout.navigationBarStatusBarHeight ?? 0.0, navigationHeight: navigationHeight, presentedInFormSheet: layout.presentedInFormSheet, isMediaOnly: self.isMediaOnly, contentOffset: self.isMediaOnly ? 212.0 : offsetY, paneContainerY: self.paneContainerNode.frame.minY, presentationData: self.presentationData, peer: self.data?.savedMessagesPeer ?? self.data?.peer, cachedData: self.data?.cachedData, threadData: self.data?.threadData, peerNotificationSettings: self.data?.peerNotificationSettings, threadNotificationSettings: self.data?.threadNotificationSettings, globalNotificationSettings: self.data?.globalNotificationSettings, statusData: self.data?.status, panelStatusData: self.customStatusData, isSecretChat: self.peerId.namespace == Namespaces.Peer.SecretChat, isContact: self.data?.isContact ?? false, isSettings: self.isSettings, state: self.state, profileGiftsContext: self.data?.profileGiftsContext, screenData: self.data, profileAppearanceColors: self.controller?.effectiveProfileAppearanceColors, isSearching: self.searchDisplayController != nil, searchPresentationData: self.memberSearchBackgroundPresentationData, metrics: layout.metrics, deviceMetrics: layout.deviceMetrics, transition: self.headerNode.navigationTransition == nil ? transition : .immediate, additive: additive, animateHeader: animateHeader && self.headerNode.navigationTransition == nil)
            }
            if !additive {
                updateHeader()
            }

            let paneAreaExpansionDistance: CGFloat = 32.0
            let effectiveAreaExpansionFraction: CGFloat
            if self.state.isEditing {
                effectiveAreaExpansionFraction = 0.0
            } else if self.isSettings {
                effectiveAreaExpansionFraction = 0.0
            } else {
                var paneAreaExpansionDelta = (self.paneContainerNode.frame.minY - navigationHeight) - self.scrollNode.view.contentOffset.y
                paneAreaExpansionDelta = max(0.0, min(paneAreaExpansionDelta, paneAreaExpansionDistance))
                effectiveAreaExpansionFraction = 1.0 - paneAreaExpansionDelta / paneAreaExpansionDistance
            }
            
            self.effectiveAreaExpansionFraction = effectiveAreaExpansionFraction
            
            self.updateBackgroundColor()
            
            let visibleHeight = self.scrollNode.view.contentOffset.y + self.scrollNode.view.bounds.height - self.paneContainerNode.frame.minY
            
            var bottomInset = layout.intrinsicInsets.bottom
            if let selectionPanelNode = self.paneContainerNode.selectionPanelNode {
                bottomInset = max(bottomInset, selectionPanelNode.bounds.height)
            }
            
            var disableTabSwitching = false
            if self.state.selectedStoryIds != nil || self.state.paneIsReordering {
                disableTabSwitching = true
            }
                        
            // The row the profile's title and navigation buttons are centred in. 12.0 gives it 44
            // (56 for a modal overlay); the glass profile grew it to 60/68 for the taller glass
            // buttons, which drops the title and the buttons ~8pt down the bar.
            let navigationBarHeight: CGFloat
            if PatchgramDesign.isLegacyDesignEnabled {
                navigationBarHeight = !self.isSettings && layout.presentedInFormSheet ? 56.0 : 44.0
            } else {
                navigationBarHeight = !self.isSettings && layout.presentedInFormSheet ? 68.0 : 60.0
            }
            let paneContainerTopInset = navigationBarHeight + (layout.navigationBarStatusBarHeight ?? 0.0)
            // iPhone Duo: the panes and tabs stay out of the side strip; the container stays full width.
            let paneSideInsets = peerInfoSideInsets(layout: layout)
            self.paneContainerNode.conceptTransparentBackground = self.conceptScreenBackgroundColor != nil
            self.paneContainerNode.stripInsets = (paneSideInsets.stripLeft, paneSideInsets.stripRight)
            self.paneContainerNode.update(size: self.paneContainerNode.bounds.size, sideInset: paneSideInsets.paneSideInset, topInset: paneContainerTopInset, bottomInset: bottomInset, deviceMetrics: layout.deviceMetrics, visibleHeight: visibleHeight, expansionFraction: self.initialExpandPanes ? 1.0 : effectiveAreaExpansionFraction, presentationData: self.presentationData, data: self.data, areTabsHidden: self.headerNode.customNavigationContentNode != nil, disableTabSwitching: disableTabSwitching, navigationHeight: navigationHeight, transition: transition)
            // A pinned tab on CoreList's engine at its top hands a drag down to the page, which unpins the tabs in one
            // gesture (the user, 2026-11-18); a tab that is not pinned is locked at its top anyway.
            self.paneContainerNode.currentPane?.node.setYieldsDownwardDragsAtTop(true)
          
            // iPhone Duo unfolded portrait: the search field ends left of the status island.
            let navigationButtonsWidth = layout.size.width - layout.safeInsets.left - layout.safeInsets.right - layout.navigationBarTrailingButtonsInset
            var searchBarContainerY: CGFloat = layout.navigationBarStatusBarHeight ?? 0.0
            searchBarContainerY += floor((navigationBarHeight - 44.0) * 0.5) + 2.0
            transition.updateFrame(node: self.headerNode.searchBarContainer, frame: CGRect(origin: CGPoint(x: layout.safeInsets.left, y: searchBarContainerY), size: CGSize(width: navigationButtonsWidth, height: navigationBarHeight)))
            transition.updateFrame(node: self.headerNode.searchContainer, frame: CGRect(origin: CGPoint(), size: layout.size))

            let showsPaneSet = self.paneSetLatch.update(fraction: effectiveAreaExpansionFraction)

            // Again: the pane container's update above may have switched the current pane.
            let navigationSets = self.updateNavigationButtonSets(layout: layout)
            if self.usesProfileDesign {
                // The profile design shows one set at a time and swaps them as the tabs pin: the title clears the
                // one on screen.
                let iconsInSideColumn = !layout.presentedInFormSheet && sideColumnRegion(layout: layout, minY: (layout.navigationBarStatusBarHeight ?? 0.0) + 8.0, reservedBelow: (self.controller?.parent as? TabBarController)?.verticalTabBarFrame(for: layout)) != nil
                let titleNavigationKeys = showsPaneSet ? navigationSets.expanded.right : navigationSets.normal.right
                let titleButtonCount = peerInfoNavigationRowButtonCount(titleNavigationKeys, iconsInSideColumn: iconsInSideColumn)
                if self.headerNode.navigationRowRightButtonCount != titleButtonCount {
                    self.headerNode.navigationRowRightButtonCount = titleButtonCount
                    // Apply the new width in this layout pass, including one-shot pane switches.
                    updateHeader()
                }
            }
            if PatchgramDesign.isLegacyDesignEnabled {
                transition.updateFrame(node: self.headerNode.navigationButtonContainer, frame: CGRect(origin: CGPoint(x: layout.safeInsets.left, y: layout.statusBarHeight ?? 0.0), size: CGSize(width: layout.size.width - layout.safeInsets.left * 2.0, height: navigationBarHeight)))
                var left = navigationSets.normal.left.map { PeerInfoHeaderNavigationButtonSpec(key: $0, isForExpandedView: false) } + navigationSets.expanded.left.map { PeerInfoHeaderNavigationButtonSpec(key: $0, isForExpandedView: true) }
                let right = navigationSets.normal.right.map { PeerInfoHeaderNavigationButtonSpec(key: $0, isForExpandedView: false) } + navigationSets.expanded.right.map { PeerInfoHeaderNavigationButtonSpec(key: $0, isForExpandedView: true) }
                if left.isEmpty, self.controller?.previousItem != nil {
                    left.append(PeerInfoHeaderNavigationButtonSpec(key: .back, isForExpandedView: false))
                    left.append(PeerInfoHeaderNavigationButtonSpec(key: .back, isForExpandedView: true))
                }
                self.headerNode.navigationButtonContainer.update(size: CGSize(width: layout.size.width - layout.safeInsets.left * 2.0, height: navigationBarHeight), presentationData: self.presentationData, leftButtons: left, rightButtons: right, expandFraction: effectiveAreaExpansionFraction, shouldAnimateIn: animateHeader, transition: transition)
            } else {
                self.applyNavigationButtons(showsPaneSet ? navigationSets.expanded : navigationSets.normal)
            }
        }
    }

    /// The bar's button sets for the current state. The header's title clears their right buttons, so this runs before
    /// the header lays out: set after it, the title's first pass took the previous count.
    private func updateNavigationButtonSets(layout: ContainerViewLayout) -> (normal: PeerInfoNavigationButtonSet, expanded: PeerInfoNavigationButtonSet) {
        var navigationFlags = PeerInfoNavigationFlags()
        navigationFlags.isEditing = self.state.isEditing
        navigationFlags.isSettings = self.isSettings
        navigationFlags.isMyProfile = self.isMyProfile
        navigationFlags.canEdit = peerInfoCanEdit(peer: self.data?.peer, chatLocation: self.chatLocation, threadData: self.data?.threadData, cachedData: self.data?.cachedData, isContact: self.data?.isContact)
        if let data = self.data, !data.isPremiumRequiredForStoryPosting || data.accountIsPremium, case let .channel(channel) = data.peer, channel.hasPermission(.postStories) {
            navigationFlags.channelCanPostStories = true
        }
        navigationFlags.paneKey = self.paneContainerNode.currentPaneKey
        navigationFlags.isSelectingOrReordering = self.state.selectedMessageIds != nil || self.state.selectedStoryIds != nil || self.state.paneIsReordering
        navigationFlags.hasSavedMessageTags = self.data?.hasSavedMessageTags ?? false
        if let data = self.data, data.hasBotPreviewItems, case let .user(user) = data.peer, let botInfo = user.botInfo, botInfo.flags.contains(.canEdit) {
            navigationFlags.canEditBotPreviews = true
        }
        navigationFlags.isOwnStories = self.data?.peer?.id == self.context.account.peerId
        var navigationSets = peerInfoNavigationButtonSets(navigationFlags)
        if self.isSettings {
            if !PatchgramRuntime.showsSettingsRow("search") { navigationSets.normal.right.removeAll(where: { $0 == .search }) }
            if !PatchgramRuntime.showsSettingsRow("qrCode") { navigationSets.normal.left.removeAll(where: { $0 == .qrCode }) }
            if !PatchgramRuntime.showsSettingsRow("editProfile") { navigationSets.normal.right.removeAll(where: { $0 == .edit }) }
        }
        if self.isMyProfile && PatchgramRuntime.hideStories && !navigationFlags.channelCanPostStories {
            navigationSets.normal.right.removeAll(where: { $0 == .postStory })
        }
        if navigationFlags.paneKey == .gifts && !navigationFlags.isSelectingOrReordering && self.data?.peer?.id == self.context.account.peerId && PatchgramRuntime.giftManager {
            navigationSets.expanded.right.insert(.giftManager, at: 0)
        }

        // iPhone Duo: the bar's column takes the icons; the header's title clears what stays in the row.
        let iconsInSideColumn = !layout.presentedInFormSheet && sideColumnRegion(layout: layout, minY: (layout.navigationBarStatusBarHeight ?? 0.0) + 8.0, reservedBelow: (self.controller?.parent as? TabBarController)?.verticalTabBarFrame(for: layout)) != nil
        self.headerNode.navigationRowRightButtonCount = peerInfoNavigationTitleRowButtonCount(navigationSets, iconsInSideColumn: iconsInSideColumn)
        return navigationSets
    }
    
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        func cancelContextGestures(view: UIView) {
            if let gestureRecognizers = view.gestureRecognizers {
                for gesture in gestureRecognizers {
                    if let gesture = gesture as? ContextGesture {
                        gesture.cancel()
                    }
                }
            }
            for subview in view.subviews {
                cancelContextGestures(view: subview)
            }
        }
        
        cancelContextGestures(view: scrollView)
        
        self.canAddVelocity = true
        // Patchgram: a page without a navigation controller is New Design's profile preview, which opens nothing.
        self.canOpenAvatarByDragging = self.headerNode.isAvatarExpanded && self.controller?.navigationController != nil
        self.paneContainerNode.currentPane?.node.cancelPreviewGestures()
        self.scrollRefreshLease.begin(in: scrollView, scrollView: scrollView)
    }
    
    // Patchgram: the header is re-laid out on every scroll, and a ProMotion screen drops the drag to
    // 80–90 Hz; held until the scroll view stops moving.
    private let scrollRefreshLease = ProMotionRefreshRateLease()
    private var previousVelocityM1: CGFloat = 0.0
    private var previousVelocity: CGFloat = 0.0
    private var canAddVelocity: Bool = false
    
    private var canOpenAvatarByDragging = false
    
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !self.ignoreScrolling else {
            return
        }
        // While an expansion has the header's views the header cannot follow the list, which would leave it to jump
        // when they come back: the list waits where it was. A drag keeps tracking, and moves it from there once they are
        // back (the scroll view applies a drag incrementally).
        if self.isLentToExpansion, let offset = self.contentOffsetWhenLent, scrollView.contentOffset.y != offset {
            self.ignoreScrolling = true
            scrollView.contentOffset = CGPoint(x: scrollView.contentOffset.x, y: offset)
            self.ignoreScrolling = false
            return
        }
        
        self.headerNode.headerEdgeEffectContainer.center = CGPoint(x: 0.0, y: scrollView.contentOffset.y)
                        
        if !self.state.isEditing {
            if self.canAddVelocity {
                self.previousVelocityM1 = self.previousVelocity
                if let value = (scrollView.value(forKey: (["_", "verticalVelocity"] as [String]).joined()) as? NSNumber)?.doubleValue {
                    self.previousVelocity = CGFloat(value)
                }
            }
            
            let offsetY = self.scrollNode.view.contentOffset.y
            var shouldBeExpanded: Bool?
            
            let expansionFits = self.validLayout.flatMap { self.headerNode.avatarExpansionFits(containerSize: $0.0.size) } ?? true
            if offsetY <= -32.0 && scrollView.isDragging && scrollView.isTracking {
                if let peer = self.data?.peer, self.chatLocation.threadId == nil, peer.smallProfileImage != nil && self.state.updatingAvatar == nil && expansionFits {
                    shouldBeExpanded = true
                    
                    if self.canOpenAvatarByDragging && self.headerNode.isAvatarExpanded && offsetY <= -32.0 {
                        self.hapticFeedback.impact()
                        
                        self.canOpenAvatarByDragging = false
                        let contentOffset = scrollView.contentOffset.y
                        scrollView.panGestureRecognizer.isEnabled = false
                        self.headerNode.initiateAvatarExpansion(gallery: true, first: false)
                        scrollView.panGestureRecognizer.isEnabled = true
                        scrollView.contentOffset = CGPoint(x: 0.0, y: contentOffset)
                        UIView.animate(withDuration: 0.1) {
                            scrollView.contentOffset = CGPoint()
                        }
                    }
                }
            } else if offsetY >= 1.0 {
                shouldBeExpanded = false
                self.canOpenAvatarByDragging = false
            }
            if let shouldBeExpanded = shouldBeExpanded, shouldBeExpanded != self.headerNode.isAvatarExpanded {
                let transition: ContainedViewLayoutTransition = .animated(duration: 0.35, curve: .spring)
                
                if shouldBeExpanded {
                    self.hapticFeedback.impact()
                } else {
                    self.hapticFeedback.tap()
                }
                
                self.headerNode.updateIsAvatarExpanded(shouldBeExpanded, transition: transition)
                
                if let (layout, navigationHeight) = self.validLayout {
                    self.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: transition, additive: true)
                }
            }
        }
        
        self.updateNavigation(transition: .immediate, additive: false, animateHeader: true)
    }
    
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        guard let (_, navigationHeight) = self.validLayout else {
            return
        }
        
        let paneAreaExpansionFinalPoint: CGFloat = self.paneContainerNode.frame.minY - navigationHeight
        if abs(scrollView.contentOffset.y - paneAreaExpansionFinalPoint) < .ulpOfOne {
            self.paneContainerNode.currentPane?.node.transferVelocity(self.previousVelocityM1)
        }
    }
    
    fileprivate func resetHeaderExpansion() {
        if self.headerNode.isAvatarExpanded {
            self.headerNode.ignoreCollapse = true
            self.headerNode.updateIsAvatarExpanded(false, transition: .immediate)
            if let (layout, navigationHeight) = self.validLayout {
                self.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .immediate, additive: false)
            }
            self.headerNode.ignoreCollapse = false
        }
    }
    
    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard let (_, navigationHeight) = self.validLayout else {
            return
        }
        if self.state.isEditing {
            if self.isSettings || self.isMyProfile {
                if targetContentOffset.pointee.y < navigationHeight {
                    if targetContentOffset.pointee.y < navigationHeight / 2.0 {
                        targetContentOffset.pointee.y = 0.0
                    } else {
                        targetContentOffset.pointee.y = navigationHeight
                    }
                }
            }
        } else {
            let height: CGFloat = (self.isSettings || self.isMyProfile) ? 140.0 : 140.0
            if targetContentOffset.pointee.y < height {
                if targetContentOffset.pointee.y < height / 2.0 {
                    targetContentOffset.pointee.y = 0.0
                    self.canAddVelocity = false
                    self.previousVelocity = 0.0
                    self.previousVelocityM1 = 0.0
                } else {
                    targetContentOffset.pointee.y = height
                    self.canAddVelocity = false
                    self.previousVelocity = 0.0
                    self.previousVelocityM1 = 0.0
                }
            }
            if !self.isSettings && !self.isMyProfile {
                let paneAreaExpansionDistance: CGFloat = 32.0
                let paneAreaExpansionFinalPoint: CGFloat = self.paneContainerNode.frame.minY - navigationHeight
                if targetContentOffset.pointee.y > paneAreaExpansionFinalPoint - paneAreaExpansionDistance && targetContentOffset.pointee.y < paneAreaExpansionFinalPoint {
                    targetContentOffset.pointee.y = paneAreaExpansionFinalPoint
                    self.canAddVelocity = false
                    self.previousVelocity = 0.0
                    self.previousVelocityM1 = 0.0
                }
            }
        }
    }
    
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let result = super.hitTest(point, with: event) else {
            return nil
        }
        var currentParent: UIView? = result
        while true {
            if currentParent == nil || currentParent === self.view {
                break
            }
            if let scrollView = currentParent as? UIScrollView {
                if scrollView === self.scrollNode.view {
                    break
                }
                if scrollView.isDecelerating && scrollView.contentOffset.y < -scrollView.contentInset.top {
                    return self.scrollNode.view
                }
            } else if let listView = currentParent as? ListViewBackingView, let listNode = listView.target {
                if listNode.scroller.isDecelerating && listNode.scroller.contentOffset.y < listNode.scroller.contentInset.top {
                    return self.scrollNode.view
                }
            } else if let pane = self.paneContainerNode.currentPane, currentParent === pane.node.view, pane.node.isSpringingBackOntoTop {
                // A tab on CoreList's engine (the Media tab's MediaGrid, the SparseItemGrid tabs) has no scroll view to
                // find above: its spring back onto its top hands the touch to the page the same way, or a pinned tab
                // could never be dragged back down (the user's report, 2026-11-18).
                return self.scrollNode.view
            }
            currentParent = currentParent?.superview
        }
        return result
    }
    
    fileprivate func presentSelectionDiscardAlert(action: @escaping () -> Void = {}) -> Bool {
        if let selectedIds = self.chatInterfaceInteraction.selectionState?.selectedIds, !selectedIds.isEmpty {
            self.controller?.present(textAlertController(context: self.context, updatedPresentationData: self.controller?.updatedPresentationData, title: nil, text: self.presentationData.strings.PeerInfo_CancelSelectionAlertText, actions: [TextAlertAction(type: .genericAction, title: self.presentationData.strings.PeerInfo_CancelSelectionAlertNo, action: {}), TextAlertAction(type: .defaultAction, title: self.presentationData.strings.PeerInfo_CancelSelectionAlertYes, action: {
                action()
            })]), in: .window(.root))
            return true
        }
        return false
    }
    
    fileprivate func joinChannel(peer: EnginePeer) {
        let presentationData = self.presentationData
        self.joinChannelDisposable.set((
            self.context.peerChannelMemberCategoriesContextsManager.join(engine: self.context.engine, peerId: peer.id, hash: nil)
            |> deliverOnMainQueue
        ).startStrict(next: { [weak self] result in
            guard let self else {
                return
            }
            switch result {
            case .joined:
                self.controller?.present(UndoOverlayController(presentationData: presentationData, content: .succeed(text: presentationData.strings.Chat_SimilarChannels_JoinedChannel(peer.compactDisplayTitle).string, timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
            case let .webView(webView):
                if let controller = self.controller {
                    self.context.sharedContext.openJoinChatWebView(context: self.context, parentController: controller, updatedPresentationData: self.controller?.updatedPresentationData, webView: webView, chatTitle: peer.compactDisplayTitle)
                }
            }
        }, error: { [weak self] error in
            guard let self else {
                return
            }
            let text: String
            switch error {
            case .inviteRequestSent:
                self.controller?.present(UndoOverlayController(presentationData: presentationData, content: .inviteRequestSent(title: presentationData.strings.Group_RequestToJoinSent, text: presentationData.strings.Group_RequestToJoinSentDescriptionGroup), elevatedLayout: true, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
                return
            case .tooMuchJoined:
                self.controller?.push(oldChannelsController(context: context, intent: .join, completed: { [weak self] value in
                    if value {
                        self?.joinChannel(peer: peer)
                    }
                }))
                return
            case .tooMuchUsers:
                text = self.presentationData.strings.Conversation_UsersTooMuchError
            case .generic:
                text = self.presentationData.strings.Channel_ErrorAccessDenied
            }
            self.controller?.present(textAlertController(context: context, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
        }))
    }
    
    private var didPlayBirthdayAnimation = false
    private weak var birthdayOverlayNode: PeerInfoBirthdayOverlay?
    func maybePlayBirthdayAnimation() {
        guard !self.didPlayBirthdayAnimation, !self.isSettings && !self.isMyProfile && !self.isMediaOnly, let cachedData = self.data?.cachedData as? CachedUserData, let birthday = cachedData.birthday, let (layout, _) = self.validLayout else {
            return
        }
        
        self.didPlayBirthdayAnimation = true
        
        if hasBirthdayToday(cachedData: cachedData) {
            Queue.mainQueue().after(0.3) {
                var birthdayItemFrame: CGRect?
                if let section = self.regularSections[InfoSection.peerInfo] {
                    if let birthdayItem = section.itemNodes[AnyHashable(400)] {
                        birthdayItemFrame = birthdayItem.view.convert(birthdayItem.view.bounds, to: self.view)
                    }
                }
                
                let overlayNode = PeerInfoBirthdayOverlay(context: self.context)
                overlayNode.frame = CGRect(origin: .zero, size: layout.size)
                overlayNode.setup(size: layout.size, birthday: birthday, sourceRect: birthdayItemFrame)
                self.addSubnode(overlayNode)
            }
        }
    }
    
    func refreshHasPersonalChannelsIfNeeded() {
        if !self.isSettings && !self.isMyProfile {
            return
        }
        if self.personalChannelsDisposable != nil {
            return
        }
        self.personalChannelsDisposable = (self.context.engine.peers.adminedPublicChannels(scope: .forPersonalProfile)
        |> deliverOnMainQueue).startStrict(next: { [weak self] personalChannels in
            guard let self else {
                return
            }
            self.personalChannelsDisposable?.dispose()
            self.personalChannelsDisposable = nil
            
            if self.state.personalChannels != personalChannels {
                self.state = self.state.withPersonalChannels(personalChannels)
                
                if let (layout, navigationHeight) = self.validLayout {
                    self.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .animated(duration: 0.3, curve: .spring))
                }
            }
        })
    }
    
    func toggleStorySelection(ids: [Int32], isSelected: Bool) {
        self.expandTabs(animated: true)
        
        if var selectedStoryIds = self.state.selectedStoryIds {
            for id in ids {
                if isSelected {
                    selectedStoryIds.insert(id)
                } else {
                    selectedStoryIds.remove(id)
                }
            }
            self.state = self.state.withSelectedStoryIds(selectedStoryIds)
        } else {
            self.state = self.state.withSelectedStoryIds(isSelected ? Set(ids) : Set())
        }
        if let (layout, navigationHeight) = self.validLayout {
            self.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .animated(duration: 0.4, curve: .spring), additive: false)
        }
        self.paneContainerNode.updateSelectedStoryIds(self.state.selectedStoryIds, animated: true)
    }
    
    func togglePaneIsReordering(isReordering: Bool) {
        self.expandTabs(animated: true)
        
        self.state = self.state.withPaneIsReordering(true)
        
        if let (layout, navigationHeight) = self.validLayout {
            self.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .animated(duration: 0.4, curve: .spring), additive: false)
        }
        self.paneContainerNode.updatePaneIsReordering(isReordering: self.state.paneIsReordering, animated: true)
    }
    
    func cancelItemSelection() {
        self.performNavigationButtonAction?(.selectionDone, nil, nil)
    }
    
    func openAvatarGallery(peer: EnginePeer, entries: [AvatarGalleryEntry], centralEntry: AvatarGalleryEntry?, animateTransition: Bool, resetsHeaderExpansion: Bool = false) {
        let entriesPromise = Promise<[AvatarGalleryEntry]>(entries)
        let galleryController = AvatarGalleryController(context: self.context, peer: peer, sourceCorners: .round, remoteEntries: entriesPromise, skipInitial: true, centralEntryIndex: centralEntry.flatMap { entries.firstIndex(of: $0) }, replaceRootController: { controller, ready in
        })
        galleryController.openAvatarSetup = { [weak self] completion in
            self?.controller?.openAvatarForEditing(fromGallery: true, completion: { _ in
                completion()
            })
        }
        galleryController.removedEntry = { [weak self] entry in
            if let item = PeerInfoAvatarListItem(entry: entry) {
                let _ = self?.headerNode.avatarListNode.listContainerNode.deleteItem(item)
            }
        }
        self.hiddenAvatarRepresentationDisposable.set((galleryController.hiddenMedia |> deliverOnMainQueue).startStrict(next: { [weak self] entry in
            self?.headerNode.updateAvatarIsHidden(entry: entry)
        }))
        self.view.endEditing(true)
        // The gallery asks for its transition once as it appears and again as it starts to close.
        var transitionRequestCount = 0
        if resetsHeaderExpansion {
            Queue.mainQueue().after(0.4) { [weak self] in
                // Collapse the header while the gallery covers it. A gallery that is already closing
                // is flying its photo back into the expanded header: collapsing now would strand
                // that photo in a frame that no longer exists until its animation ends.
                guard transitionRequestCount < 2 else {
                    return
                }
                self?.resetHeaderExpansion()
            }
        }
        let arguments = AvatarGalleryControllerPresentationArguments(transitionArguments: { [weak self] _ in
            transitionRequestCount += 1
            if animateTransition, let entry = centralEntry, let transitionNode = self?.headerNode.avatarTransitionArguments(entry: entry) {
                return GalleryTransitionArguments(transitionNode: transitionNode, addToTransitionSurface: { view in
                    self?.headerNode.addToAvatarTransitionSurface(view: view)
                })
            } else {
                return nil
            }
        })
        if self.controller?.navigationController != nil {
            self.controller?.present(galleryController, in: .window(.root), with: arguments)
        } else {
            galleryController.presentationArguments = arguments
            self.context.sharedContext.mainWindow?.present(galleryController, on: .root)
        }
    }
}

public enum PeerInfoSwitchToGiftsTarget {
    case generic
    case upgradable
    case collection(Int64)
}

// A badge tooltip reads as a heading over a body when the badge carries both; with only one of
// them it stays the single line it always was.
private func patchgramBadgeTooltipText(title: String?, body: String) -> NSAttributedString {
    let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
    let result = NSMutableAttributedString()
    if let trimmedTitle, !trimmedTitle.isEmpty {
        result.append(NSAttributedString(string: trimmedTitle, font: Font.semibold(15.0), textColor: .white))
        if !trimmedBody.isEmpty {
            result.append(NSAttributedString(string: "\n", font: Font.regular(4.0), textColor: .white))
        }
    }
    if !trimmedBody.isEmpty {
        result.append(NSAttributedString(string: trimmedBody, font: Font.regular(14.0), textColor: UIColor(white: 1.0, alpha: 0.85)))
    }
    return result
}

public final class PeerInfoScreenImpl: ViewController, PeerInfoScreen, KeyShortcutResponder {
    let context: AccountContext
    let updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?
    public let peerId: EnginePeer.Id
    private let avatarInitiallyExpanded: Bool
    private let isOpenedFromChat: Bool
    private let reactionSourceMessageId: EngineMessage.Id?
    private let sourceMessageId: EngineMessage.Id?
    private let callMessages: [EngineMessage]
    let isSettings: Bool
    let isMyProfile: Bool

    /// See `PeerInfoScreenNode.usesProfileDesign`: the Saved Messages info screen keeps the stock
    /// chrome.
    var usesProfileDesign: Bool {
        if !self.isSettings && !self.isMyProfile && self.peerId == self.context.account.peerId {
            return false
        }
        return PatchgramProfileDesign.isEnabled(.profile)
    }

    /// Opened from the chat side list, which already lists Saved Messages' chats.
    let hidesSavedMessagesChats: Bool
    private let hintGroupInCommon: EnginePeer.Id?
    private weak var requestsContext: PeerInvitationImportersContext?
    private weak var profileGiftsContext: ProfileGiftsContext?
    let starsContext: StarsContext?
    let tonContext: StarsContext?
    private let switchToRecommendedChannels: Bool
    private let switchToGiftsTarget: PeerInfoSwitchToGiftsTarget?
    private let switchToGroupsInCommon: Bool
    private let switchToStoryFolder: Int64?
    private let switchToMediaTarget: PeerInfoSwitchToMediaTarget?
    private let sharedMediaFromForumTopic: (EnginePeer.Id, Int64)?
    public let chatLocation: ChatLocation
    private let chatLocationContextHolder = Atomic<ChatLocationContextHolder?>(value: nil)
    
    public weak var parentController: TelegramRootControllerInterface?
    
    private(set) var presentationData: PresentationData
    private var basePresentationData: PresentationData
    private var presentationDataDisposable: Disposable?
    var profileAppearanceColors: PatchgramProfileAppearanceColors?
    private var profileAppearancePeer: EnginePeer?
    private var profileAppearanceAvatarResourceId: String?
    private var profileAppearanceDisposable: Disposable?
    private var cachedProfileAppearanceTheme: (baseTheme: PresentationTheme, colors: PatchgramProfileAppearanceColors, theme: PresentationTheme)?
    private let cachedDataPromise = Promise<EngineCachedPeerData?>()
    
    private let accountsAndPeers = Promise<((AccountContext, EnginePeer)?, [(AccountContext, EnginePeer, Int32)])>()
    // Patchgram: the Settings screen's own account list. It equals `accountsAndPeers` (the tab bar's
    // switcher) except for the accounts hidden only in Settings, which leave just this one.
    private let settingsAccountsAndPeers = Promise<((AccountContext, EnginePeer)?, [(AccountContext, EnginePeer, Int32)])>()
    private var accountsAndPeersValue: ((AccountContext, EnginePeer)?, [(AccountContext, EnginePeer, Int32)])?
    private var accountsAndPeersDisposable: Disposable?
    
    private let activeSessionsContextAndCount = Promise<(ActiveSessionsContext, Int, WebSessionsContext)?>(nil)

    private var tabBarItemDisposable: Disposable?

    var avatarPickerHolder: Any?
    
    var controllerNode: PeerInfoScreenNode {
        return self.displayNode as! PeerInfoScreenNode
    }
    
    private let _readyProxy = Promise<Bool>()
    private let _readyInternal = Promise<Bool>()
    private var readyInternalDisposable: Disposable?
    override public var ready: Promise<Bool> {
        return self._readyProxy
    }
    
    public var privacySettings: Promise<AccountPrivacySettings?> {
        return self.controllerNode.privacySettings
    }
    
    public var twoStepAuthData: Promise<TwoStepAuthData?> {
        return self.controllerNode.twoStepAuthData
    }
    
    public var notificationExceptions: Promise<NotificationExceptionsList?> {
        return self.controllerNode.notificationExceptions
    }
    
    public var isGiftsBottomPanelVisible: Bool {
        guard let pane = self.controllerNode.paneContainerNode.currentPane?.node as? PeerInfoGiftsPaneNode else {
            return false
        }
        return pane.isBottomPanelVisible
    }
    
    override public var customNavigationData: CustomViewControllerNavigationData? {
        get {
            if !self.isSettings {
                return ChatControllerNavigationData(peerId: self.peerId, threadId: self.chatLocation.threadId)
            } else {
                return nil
            }
        }
    }
    
    override public var previousItem: NavigationPreviousAction? {
        didSet {
            if self.isNodeLoaded {
                if let (layout, navigationHeight) = self.validLayout {
                    self.controllerNode.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: .immediate)
                }
            }
        }
    }
    
    var didAppear: Bool = false
    
    private var validLayout: (layout: ContainerViewLayout, navigationHeight: CGFloat)?
    
    public init(
        context: AccountContext,
        updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?,
        peerId: EnginePeer.Id,
        avatarInitiallyExpanded: Bool,
        isOpenedFromChat: Bool,
        reactionSourceMessageId: EngineMessage.Id?,
        sourceMessageId: EngineMessage.Id? = nil,
        callMessages: [EngineMessage],
        isSettings: Bool = false,
        isMyProfile: Bool = false,
        hintGroupInCommon: EnginePeer.Id? = nil,
        requestsContext: PeerInvitationImportersContext? = nil,
        profileGiftsContext: ProfileGiftsContext? = nil,
        forumTopicThread: ChatReplyThreadMessage? = nil,
        sharedMediaFromForumTopic: (EnginePeer.Id, Int64)? = nil,
        switchToRecommendedChannels: Bool = false,
        switchToGiftsTarget: PeerInfoSwitchToGiftsTarget? = nil,
        switchToGroupsInCommon: Bool = false,
        switchToStoryFolder: Int64? = nil,
        switchToMediaTarget: PeerInfoSwitchToMediaTarget? = nil,
        hidesSavedMessagesChats: Bool = false
    ) {
        self.context = context
        self.hidesSavedMessagesChats = hidesSavedMessagesChats
        self.updatedPresentationData = updatedPresentationData
        self.peerId = peerId
        if !isSettings {
            PatchgramDiagnostics.beginOperation("profile.open", key: "\(peerId.toInt64())")
        }
        self.avatarInitiallyExpanded = avatarInitiallyExpanded
        self.isOpenedFromChat = isOpenedFromChat
        self.reactionSourceMessageId = reactionSourceMessageId
        self.sourceMessageId = sourceMessageId
        self.callMessages = callMessages
        self.isSettings = isSettings
        self.isMyProfile = isMyProfile
        self.hintGroupInCommon = hintGroupInCommon
        self.requestsContext = requestsContext
        self.profileGiftsContext = profileGiftsContext
        self.switchToRecommendedChannels = switchToRecommendedChannels
        self.switchToGiftsTarget = switchToGiftsTarget
        self.switchToGroupsInCommon = switchToGroupsInCommon
        self.switchToStoryFolder = switchToStoryFolder
        self.switchToMediaTarget = switchToMediaTarget
        self.sharedMediaFromForumTopic = sharedMediaFromForumTopic
        
        if let forumTopicThread = forumTopicThread {
            self.chatLocation = .replyThread(message: forumTopicThread)
        } else {
            self.chatLocation = .peer(id: peerId)
        }
        
        if isSettings {
            if let starsContext = context.starsContext {
                self.starsContext = starsContext
                starsContext.load(force: true)
            } else {
                self.starsContext = nil
            }
            if let tonContext = context.tonContext {
                self.tonContext = tonContext
                tonContext.load(force: true)
            } else {
                self.tonContext = nil
            }
        } else {
            self.starsContext = nil
            self.tonContext = nil
        }
        
        if isMyProfile, let profileGiftsContext {
            profileGiftsContext.updateFilter(.All)
            profileGiftsContext.updateSorting(.date)
            profileGiftsContext.reload()
        }
        
        self.presentationData = updatedPresentationData?.0 ?? context.sharedContext.currentPresentationData.with { $0 }
        self.basePresentationData = self.presentationData
        self.profileAppearanceColors = nil
        
        let baseNavigationBarPresentationData = NavigationBarPresentationData(presentationData: self.presentationData)
        super.init(navigationBarPresentationData: NavigationBarPresentationData(
            theme: peerInfoNavigationBarTheme(glass: .plain, base: baseNavigationBarPresentationData.theme),
            strings: baseNavigationBarPresentationData.strings
        ))
        
        self._hasGlassStyle = true
        
                
        if isSettings || isMyProfile {
            let activeSessionsContextAndCountSignal = deferred { () -> Signal<(ActiveSessionsContext, Int, WebSessionsContext)?, NoError> in
                let activeSessionsContext = context.engine.privacy.activeSessions()
                let webSessionsContext = context.engine.privacy.webSessions()
                let otherSessionCount = activeSessionsContext.state
                |> map { state -> Int in
                    return state.sessions.filter({ !$0.isCurrent }).count
                }
                |> distinctUntilChanged
                return otherSessionCount
                |> map { value in
                    return (activeSessionsContext, value, webSessionsContext)
                }
            }
            self.activeSessionsContextAndCount.set(activeSessionsContextAndCountSignal)
            
            // Patchgram: hide accounts marked "Hide from Telegram list" (Manage List Accounts) from the
            // stock switcher. `settingsAccountsAndPeers` feeds the Settings list and always leaves them
            // out; `accountsAndPeers` feeds the tab-bar avatar/badge and the long-press account menu and
            // leaves out only the ones hidden everywhere. Preferences remain stored while an expired
            // lease makes every account visible.
            let patchgramAccounts = Promise<(((AccountContext, EnginePeer)?, [(AccountContext, EnginePeer, Int32)]), PatchgramHiddenAccounts)>()
            patchgramAccounts.set(combineLatest(queue: .mainQueue(),
                activeAccountsAndPeers(context: context),
                patchgramSettingsSignal(accountManager: context.sharedContext.accountManager),
                PatchgramRuntime.premiumAccessSignal
            )
            |> map { accountsAndPeers, settings, _ in
                let hidden = PatchgramRuntime.hasPremiumFeature(.accounts) ? settings.hiddenAccounts : PatchgramHiddenAccounts(ids: Set(), menuIds: Set())
                return (accountsAndPeers, hidden)
            })
            let filterHidden: (((AccountContext, EnginePeer)?, [(AccountContext, EnginePeer, Int32)]), Set<Int64>) -> ((AccountContext, EnginePeer)?, [(AccountContext, EnginePeer, Int32)]) = { accountsAndPeers, hidden in
                if hidden.isEmpty {
                    return accountsAndPeers
                }
                return (accountsAndPeers.0, accountsAndPeers.1.filter { !hidden.contains($0.0.account.id.int64) })
            }
            self.settingsAccountsAndPeers.set(patchgramAccounts.get()
            |> map { accountsAndPeers, hidden in
                return filterHidden(accountsAndPeers, hidden.ids)
            })
            self.accountsAndPeers.set(patchgramAccounts.get()
            |> map { accountsAndPeers, hidden in
                return filterHidden(accountsAndPeers, hidden.menuIds)
            })
            self.accountsAndPeersDisposable = (self.accountsAndPeers.get()
            |> deliverOnMainQueue).startStrict(next: { [weak self] value in
                self?.accountsAndPeersValue = value
            })
            
            self.tabBarItemContextActionType = .always
            
            let notificationsFromAllAccounts = self.context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.inAppNotificationSettings])
            |> map { sharedData -> Bool in
                let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.inAppNotificationSettings]?.get(InAppNotificationSettings.self) ?? InAppNotificationSettings.defaultSettings
                return settings.displayNotificationsFromAllAccounts
            }
            |> distinctUntilChanged
            
            // The tab bar is ready once every tab has its image, and with several accounts this tab's image is the
            // primary account's avatar, which `accountsAndPeers` gives only once every account is open. On a cold
            // start with several accounts the avatar therefore comes from the primary account alone until then
            // (`launchPrimaryAccountContext` emits only in that case), and the other accounts' badge shows once they
            // are open. In every other case both wait for `accountsAndPeers`, as before.
            let launchAvatarPeer: Signal<(Account, EnginePeer)?, NoError> = context.sharedContext.launchPrimaryAccountContext
            |> filter { launchPrimary in
                return launchPrimary?.account.id == context.account.id
            }
            |> take(1)
            |> mapToSignal { _ -> Signal<(Account, EnginePeer)?, NoError> in
                return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
                |> map { peer -> (Account, EnginePeer)? in
                    return peer.flatMap { (context.account, $0) }
                }
            }
            let accountsAndPeers = self.accountsAndPeers.get()
            let avatarPeerAndOthersBadge: Signal<((Account, EnginePeer)?, Int32?), NoError> = Signal { subscriber in
                // The launch value is dropped once `accountsAndPeers` has emitted; both are checked and sent under one
                // lock, so a late launch value cannot follow the accounts' one.
                let hasAccountsAndPeers = Atomic<Bool>(value: false)
                let disposables = DisposableSet()
                disposables.add(launchAvatarPeer.start(next: { value in
                    hasAccountsAndPeers.with { hasAccountsAndPeers in
                        if !hasAccountsAndPeers {
                            subscriber.putNext((value, nil))
                        }
                    }
                }))
                disposables.add(accountsAndPeers.start(next: { primaryAndOther in
                    let (primary, other) = primaryAndOther
                    var avatarPeer: (Account, EnginePeer)?
                    var othersBadge: Int32 = 0
                    if let primary, !other.isEmpty {
                        avatarPeer = (primary.0.account, primary.1)
                        othersBadge = other.reduce(into: 0, { (result, next) in
                            result += next.2
                        })
                    }
                    let _ = hasAccountsAndPeers.modify { _ in
                        subscriber.putNext((avatarPeer, othersBadge))
                        return true
                    }
                }))
                return disposables
            }
            
            let accountTabBarAvatarBadge: Signal<Int32, NoError> = combineLatest(notificationsFromAllAccounts, avatarPeerAndOthersBadge)
            |> map { notificationsFromAllAccounts, avatarPeerAndOthersBadge -> Int32 in
                if !notificationsFromAllAccounts {
                    return 0
                }
                return avatarPeerAndOthersBadge.1 ?? 0
            }
            |> distinctUntilChanged
            
            let accountTabBarAvatar: Signal<(UIImage, UIImage)?, NoError> = combineLatest(avatarPeerAndOthersBadge, context.sharedContext.presentationData)
            |> map { avatarPeerAndOthersBadge, presentationData -> (Account, EnginePeer, PresentationTheme)? in
                if let (account, peer) = avatarPeerAndOthersBadge.0 {
                    return (account, peer, presentationData.theme)
                } else {
                    return nil
                }
            }
            |> distinctUntilChanged(isEqual: { $0?.0 === $1?.0 && $0?.1 == $1?.1 && $0?.2 === $1?.2 })
            |> mapToSignal { primary -> Signal<(UIImage, UIImage)?, NoError> in
                if let primary = primary {
                    let size = CGSize(width: 31.0, height: 31.0)
                    let inset: CGFloat = 3.0
                    if let signal = peerAvatarImage(account: primary.0, peerReference: PeerReference(primary.1), authorOfMessage: nil, representation: primary.1.profileImageRepresentations.first, displayDimensions: size, inset: 3.0, emptyColor: nil, synchronousLoad: false) {
                        return signal
                        |> map { imageVersions -> (UIImage, UIImage)? in
                            if let image = imageVersions?.0 {
                                return (image.withRenderingMode(.alwaysOriginal), image.withRenderingMode(.alwaysOriginal))
                            } else {
                                return nil
                            }
                        }
                    } else {
                        return Signal { subscriber in
                            let avatarFont = avatarPlaceholderFont(size: 13.0)
                            var displayLetters = primary.1.displayLetters
                            if displayLetters.count == 2 && displayLetters[0].isSingleEmoji && displayLetters[1].isSingleEmoji {
                                displayLetters = [displayLetters[0]]
                            }
                            let image = generateImage(size, rotatedContext: { size, context in
                                context.clear(CGRect(origin: CGPoint(), size: size))
                                context.translateBy(x: inset, y: inset)
                                
                                drawPeerAvatarLetters(context: context, size: CGSize(width: size.width - inset * 2.0, height: size.height - inset * 2.0), font: avatarFont, letters: displayLetters, peerId: primary.1.id, nameColor: primary.1.nameColor)
                            })?.withRenderingMode(.alwaysOriginal)
                            if let image = image {
                                subscriber.putNext((image, image))
                            } else {
                                subscriber.putNext(nil)
                            }
                            subscriber.putCompletion()
                            return EmptyDisposable
                        }
                        |> runOn(.concurrentDefaultQueue())
                    }
                } else {
                    return .single(nil)
                }
            }
            |> distinctUntilChanged(isEqual: { lhs, rhs in
                if let lhs = lhs, let rhs = rhs {
                    if lhs.0 !== rhs.0 || lhs.1 !== rhs.1 {
                        return false
                    } else {
                        return true
                    }
                } else if (lhs == nil) != (rhs == nil) {
                    return false
                }
                return true
            })
            
            let notificationsAuthorizationStatus = Promise<AccessType>(.allowed)
            if #available(iOSApplicationExtension 10.0, iOS 10.0, *) {
                notificationsAuthorizationStatus.set(
                    .single(.allowed)
                    |> then(DeviceAccess.authorizationStatus(applicationInForeground: context.sharedContext.applicationBindings.applicationInForeground, subject: .notifications)
                    )
                )
            }
            
            let notificationsWarningSuppressed = Promise<Bool>(true)
            if #available(iOSApplicationExtension 10.0, iOS 10.0, *) {
                notificationsWarningSuppressed.set(
                    .single(true)
                    |> then(context.sharedContext.accountManager.noticeEntry(key: ApplicationSpecificNotice.permissionWarningKey(permission: .notifications)!)
                        |> map { noticeView -> Bool in
                            let timestamp = noticeView.value.flatMap({ ApplicationSpecificNotice.getTimestampValue($0) })
                            if let timestamp = timestamp, timestamp > 0 {
                                return true
                            } else {
                                return false
                            }
                        }
                    )
                )
            }
            
            // Patchgram "Tab Bar Notifications": the settings signal is part of the badge's inputs
            // so switching the Settings badge off (or a settings profile carrying it in) clears the
            // badge immediately rather than on the next warning/unread change.
            let patchgramTabBarBadgeSettings = patchgramSettingsSignal(accountManager: context.sharedContext.accountManager)
            |> map { settings -> (Bool, PatchgramTabIconStyle) in
                return (settings.tabBarBadgeSettings, settings.tabIcons.settings)
            }
            |> distinctUntilChanged(isEqual: { $0 == $1 })
            let tabBarItem: Signal<(String, UIImage?, UIImage?, String?, String?, Bool, String?), NoError> = combineLatest(queue: .mainQueue(), self.context.sharedContext.presentationData, notificationsAuthorizationStatus.get(), notificationsWarningSuppressed.get(), context.engine.notices.getServerProvidedSuggestions(), accountTabBarAvatar, accountTabBarAvatarBadge, patchgramTabBarBadgeSettings)
            |> map { presentationData, notificationsAuthorizationStatus, notificationsWarningSuppressed, suggestions, accountTabBarAvatar, accountTabBarAvatarBadge, patchgramSettings -> (String, UIImage?, UIImage?, String?, String?, Bool, String?) in
                let (tabBarBadgeSettings, tabIconStyle) = patchgramSettings
                // Patchgram: an icon picked for the tab shows instead of the account's picture, which the default leaves.
                let accountTabBarAvatar = tabIconStyle == .standard ? accountTabBarAvatar : nil
                let icon = UIImage(bundleImageName: PatchgramTab.settings.imageName(style: tabIconStyle))
                let notificationsWarning = shouldDisplayNotificationsPermissionWarning(status: notificationsAuthorizationStatus, suppressed:  notificationsWarningSuppressed)
                let phoneNumberWarning = suggestions.contains(.validatePhoneNumber)
                let passwordWarning = suggestions.contains(.validatePassword)
                var otherAccountsBadge: String?
                if accountTabBarAvatarBadge > 0 {
                    otherAccountsBadge = compactNumericCountString(Int(accountTabBarAvatarBadge), decimalSeparator: presentationData.dateTimeFormat.decimalSeparator)
                }
                let hasWarning = notificationsWarning || phoneNumberWarning || passwordWarning
                var badgeValue: String? = hasWarning ? "!" : otherAccountsBadge
                var badgeAccessibilityValue: String? = hasWarning ? presentationData.strings.VoiceOver_TabBar_AttentionRequired : nil
                if !tabBarBadgeSettings {
                    badgeValue = nil
                    badgeAccessibilityValue = nil
                }
                // The numeric badge of the other accounts is read as it shows; the warning mark is not.
                return (presentationData.strings.Settings_Title, accountTabBarAvatar?.0 ?? icon, accountTabBarAvatar?.1 ?? icon, badgeValue, badgeAccessibilityValue, accountTabBarAvatar != nil, accountTabBarAvatar != nil || presentationData.reduceMotion ? nil : PatchgramTab.settings.animationName(style: tabIconStyle))
            }
            
            self.tabBarItemDisposable = (tabBarItem |> deliverOnMainQueue).startStrict(next: { [weak self] title, image, selectedImage, badgeValue, badgeAccessibilityValue, isAvatar, animationName in
                if let strongSelf = self {
                    strongSelf.tabBarItem.title = title
                    // Before the image: setting that redraws the tab bar's item, which reads these two.
                    strongSelf.tabBarItem.animationName = animationName
                    strongSelf.tabBarItem.ringSelection = isAvatar
                    strongSelf.tabBarItem.image = image
                    strongSelf.tabBarItem.selectedImage = selectedImage
                    strongSelf.tabBarItem.badgeValue = badgeValue
                    strongSelf.tabBarItem.accessibilityValue = badgeAccessibilityValue
                }
            })
            
            self.navigationItem.backBarButtonItem = UIBarButtonItem(title: self.presentationData.strings.Common_Back, style: .plain, target: nil, action: nil)
        }
           
        if PatchgramDesign.isLegacyDesignEnabled {
            self.navigationBar?.enableAutomaticBackButton = false
        }
        if self.chatLocation.peerId != nil {
            self.navigationBar?.makeCustomTransitionNode = { [weak self] other, isInteractive in
                // The glass profile has no entry animation of its own — it simply pushes — so this
                // returns nil there. Old Design restores 12.0's: the chat's avatar, title and status
                // fly into the profile header. The guards are 12.0's own.
                guard PatchgramDesign.isLegacyDesignEnabled else {
                    return nil
                }
                guard let self else {
                    return nil
                }
                if self.navigationItem.leftBarButtonItem != nil {
                    return nil
                }
                if other.item?.leftBarButtonItem != nil {
                    return nil
                }
                if self.controllerNode.scrollNode.view.contentOffset.y > .ulpOfOne {
                    return nil
                }
                if self.controllerNode.initialExpandPanes {
                    return nil
                }
                if isInteractive && self.controllerNode.headerNode.isAvatarExpanded {
                    return nil
                }
                if let allowsCustomTransition = other.allowsCustomTransition, !allowsCustomTransition() {
                    return nil
                }
                guard let peerId = self.chatLocation.peerId else {
                    return nil
                }
                if let tag = other.userInfo as? PeerInfoNavigationSourceTag, (tag.peerId == peerId || tag.threadId == peerId.toInt64()) {
                    return PeerInfoLegacyNavigationTransitionNode(screenNode: self.controllerNode, presentationData: self.presentationData, headerNode: self.controllerNode.headerNode)
                }
                return nil
            }
        }
        
        self.scrollToTop = { [weak self] in
            self?.controllerNode.scrollToTop()
        }
        
        let presentationDataSignal: Signal<PresentationData, NoError>
        if let updatedPresentationData = updatedPresentationData {
            presentationDataSignal = updatedPresentationData.signal
        } else if self.peerId != self.context.account.peerId {
            let chatTheme: Signal<ChatTheme?, NoError> = self.cachedDataPromise.get()
            |> map { cachedData -> ChatTheme? in
                if let cachedData = cachedData as? CachedUserData {
                    return cachedData.chatTheme
                } else if let cachedData = cachedData as? CachedGroupData {
                    return cachedData.chatTheme
                } else if let cachedData = cachedData as? CachedChannelData {
                    return cachedData.chatTheme
                } else {
                    return nil
                }
            }
            |> distinctUntilChanged
            
            presentationDataSignal = combineLatest(
                queue: Queue.mainQueue(),
                context.sharedContext.presentationData,
                context.engine.themes.getChatThemes(accountManager: context.sharedContext.accountManager, onlyCached: false),
                chatTheme
            )
            |> map { presentationData, chatThemes, chatTheme -> PresentationData in
                var presentationData = presentationData
                if let chatTheme {
                    switch chatTheme {
                    case let .emoticon(emoticon):
                        if let theme = chatThemes.first(where: { $0.emoticon == emoticon }) {
                            if let theme = makePresentationTheme(cloudTheme: theme, dark: presentationData.theme.overallDarkAppearance) {
                                presentationData = presentationData.withUpdated(theme: theme)
                                presentationData = presentationData.withUpdated(chatWallpaper: theme.chat.defaultWallpaper)
                            }
                        }
                    case .gift:
                        break
                    }
                }
                return presentationData
            }
        } else {
            presentationDataSignal = context.sharedContext.presentationData
        }
        
        self.presentationDataDisposable = (presentationDataSignal
        |> deliverOnMainQueue).startStrict(next: { [weak self] presentationData in
            if let strongSelf = self {
                let previousTheme = strongSelf.presentationData.theme
                let previousStrings = strongSelf.presentationData.strings
                
                strongSelf.basePresentationData = presentationData
                let effectivePresentationData = strongSelf.profilePresentationData(presentationData)
                strongSelf.presentationData = effectivePresentationData
                
                if previousTheme !== effectivePresentationData.theme || previousStrings !== effectivePresentationData.strings {
                    strongSelf.controllerNode.updatePresentationData(strongSelf.presentationData)
                    
                    if strongSelf.navigationItem.backBarButtonItem != nil {
                        strongSelf.navigationItem.backBarButtonItem = UIBarButtonItem(title: strongSelf.presentationData.strings.Common_Back, style: .plain, target: nil, action: nil)
                    }
                }
            }
        })
        
        if !isSettings {
            self.attemptNavigation = { [weak self] action in
                guard let strongSelf = self else {
                    return true
                }

                if strongSelf.controllerNode.presentSelectionDiscardAlert(action: action) {
                    return false
                }
                
                return true
            }
        }
        
        self.readyInternalDisposable = (self._readyInternal.get()
        |> filter { $0 }
        |> take(1)
        |> deliverOnMainQueue).start(next: { [weak self] _ in
            guard let self else {
                return
            }
            if self.controllerNode.initialExpandPanes {
                self.controllerNode.expandTabs(animated: false)
            }
            self._readyProxy.set(.single(true))
        })
        
        if let sourceMessageId {
            let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            |> deliverOnMainQueue).start(next: { peer in
                guard case let .user(user) = peer else {
                    return
                }
                if case .personal = user.accessHash {
                } else {
                    let _ = context.engine.peers.fetchAndUpdateCachedPeerData(peerId: peerId, sourceMessageId: sourceMessageId).startStandalone()
                }
            })
        }
    }
    
    func updateProfileAppearance(peer: EnginePeer?) {
        let previousPeerId = self.profileAppearancePeer?.id
        let avatarResourceId = peer?.largeProfileImage?.resource.id.stringRepresentation
        self.profileAppearancePeer = peer

        if let peer, previousPeerId == peer.id, self.profileAppearanceAvatarResourceId == avatarResourceId {
            // Peer data is delivered more than once while the screen is open. Reusing the sampled
            // colour avoids briefly falling back to the base theme (and rebuilding every badge) on
            // each delivery.
            self.refreshProfilePresentation()
            return
        }

        self.profileAppearanceDisposable?.dispose()
        self.profileAppearanceDisposable = nil
        self.profileAppearanceAvatarResourceId = avatarResourceId

        if previousPeerId != peer?.id || avatarResourceId == nil {
            self.profileAppearanceColors = nil
        }

        // Gift/profile colours are available synchronously. Apply those immediately, while an
        // avatar replacement keeps the previous sampled colour until its new image is ready.
        self.refreshProfilePresentation()

        guard self.usesProfileDesign, !self.isSettings, let peer, let representation = peer.largeProfileImage, let signal = peerAvatarImage(account: self.context.account, peerReference: PeerReference(peer), authorOfMessage: nil, representation: representation, displayDimensions: CGSize(width: 64.0, height: 64.0), clipStyle: .none, synchronousLoad: false) else {
            return
        }

        self.profileAppearanceDisposable = (signal
        |> deliverOnMainQueue).startStrict(next: { [weak self] imageVersions in
            guard let self else {
                return
            }
            guard self.profileAppearancePeer?.id == peer.id, self.profileAppearanceAvatarResourceId == representation.resource.id.stringRepresentation, let image = imageVersions?.0, let colors = patchgramSampleBottomAvatarColors(image) else {
                return
            }
            if self.profileAppearanceColors != colors {
                self.profileAppearanceColors = colors
                self.refreshProfilePresentation()
            }
        })
    }

    var untintedPresentationData: PresentationData {
        return self.basePresentationData
    }

    var effectiveProfileAppearanceColors: PatchgramProfileAppearanceColors? {
        return self.profileAppearanceColorsForCurrentPeer()
    }

    private func profileAppearanceColorsForCurrentPeer() -> PatchgramProfileAppearanceColors? {
        guard self.usesProfileDesign, !self.isSettings, let peer = self.profileAppearancePeer else {
            return nil
        }
        // Patchgram paid-visuals: the New Design profile tints from the avatar sample by default and
        // overrides with the paid gift / profile colour when present. With those visuals disabled,
        // skip the paid override so it falls back to the avatar-derived colours (and, failing a
        // sample, to no tint) — this is the single source the whole tinted profile theme, the screen
        // background and the header cover all read from.
        let allowGift = !PatchgramRuntime.disablePaidVisualsPremium && !PatchgramRuntime.disablePaidVisualsGifts
        let allowProfileColor = !PatchgramRuntime.disablePaidVisualsPremium
        if allowGift, case let .starGift(_, _, _, _, _, innerColor, outerColor, _, _) = peer.emojiStatus?.content {
            return PatchgramProfileAppearanceColors(top: UIColor(rgb: UInt32(bitPattern: innerColor)), bottom: UIColor(rgb: UInt32(bitPattern: outerColor)))
        }
        if let colors = self.profileAppearanceColors {
            if allowProfileColor, let profileColor = peer.effectiveProfileColor {
                let profile = self.context.peerNameColors.getProfile(profileColor, dark: self.basePresentationData.theme.overallDarkAppearance)
                return PatchgramProfileAppearanceColors(top: colors.top, bottom: profile.secondary ?? profile.main)
            }
            return colors
        }
        if allowProfileColor, let profileColor = peer.effectiveProfileColor {
            let profile = self.context.peerNameColors.getProfile(profileColor, dark: self.basePresentationData.theme.overallDarkAppearance)
            return PatchgramProfileAppearanceColors(top: profile.main, bottom: profile.secondary ?? profile.main)
        }
        return nil
    }

    private func profilePresentationData(_ presentationData: PresentationData) -> PresentationData {
        guard let colors = self.profileAppearanceColorsForCurrentPeer() else {
            return presentationData
        }
        let profileTheme: PresentationTheme
        if let cached = self.cachedProfileAppearanceTheme, cached.baseTheme === presentationData.theme, cached.colors == colors {
            profileTheme = cached.theme
        } else {
            profileTheme = patchgramProfileTheme(presentationData.theme, colors: colors)
            self.cachedProfileAppearanceTheme = (presentationData.theme, colors, profileTheme)
        }
        return presentationData.withUpdated(theme: profileTheme).withUpdated(chatWallpaper: colors.gradient)
    }

    private func refreshProfilePresentation() {
        guard self.isNodeLoaded else {
            return
        }
        let updatedPresentationData = self.profilePresentationData(self.basePresentationData)
        if self.presentationData.theme !== updatedPresentationData.theme || self.presentationData.chatWallpaper != updatedPresentationData.chatWallpaper {
            self.presentationData = updatedPresentationData
            self.controllerNode.updatePresentationData(updatedPresentationData)
        }
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        self.readyInternalDisposable?.dispose()
        self.presentationDataDisposable?.dispose()
        self.profileAppearanceDisposable?.dispose()
        self.accountsAndPeersDisposable?.dispose()
        self.tabBarItemDisposable?.dispose()
    }
    
    override public func loadDisplayNode() {
        var initialPaneKey: PeerInfoPaneKey?
        if self.switchToRecommendedChannels {
            initialPaneKey = .similarChannels
        } else if let _ = self.switchToGiftsTarget {
            initialPaneKey = .gifts
        } else if self.switchToGroupsInCommon {
            initialPaneKey = .groupsInCommon
        } else if self.switchToStoryFolder != nil {
            initialPaneKey = .stories
        } else if let switchToMediaTarget = self.switchToMediaTarget {
            switch switchToMediaTarget.kind {
            case .photoVideo:
                initialPaneKey = .media
            case .file:
                initialPaneKey = .files
            }
        }
        // Upstream un-expands the avatar whenever the layout is wider than it is tall, but on a pad
        // the profile sits in the split container's detail column, which stays taller than it is
        // wide even in landscape — so that rule never fires and the expanded avatar eats the whole
        // column. Skip the automatic expansion there; a tap still expands it. (The screen the window
        // is on: `UIScreen.main` is the cover screen on an unfolded iPhone Duo.)
        let screenSize = mainWindowScreenBounds.size
        let isLandscapePad = UIDevice.current.userInterfaceIdiom == .pad && screenSize.width > screenSize.height
        // A topic has its own icon; the avatar gallery belongs to its parent group.
        let avatarInitiallyExpanded = self.chatLocation.threadId == nil && (self.avatarInitiallyExpanded || (self.usesProfileDesign && !self.isSettings && initialPaneKey == nil && !isLandscapePad))
        self.displayNode = PeerInfoScreenNode(controller: self, context: self.context, peerId: self.peerId, avatarInitiallyExpanded: avatarInitiallyExpanded, isOpenedFromChat: self.isOpenedFromChat, reactionSourceMessageId: self.reactionSourceMessageId, sourceMessageId: self.sourceMessageId, callMessages: self.callMessages, isSettings: self.isSettings, isMyProfile: self.isMyProfile, hintGroupInCommon: self.hintGroupInCommon, requestsContext: self.requestsContext, profileGiftsContext: self.profileGiftsContext, starsContext: self.starsContext, tonContext: self.tonContext, chatLocation: self.chatLocation, chatLocationContextHolder: self.chatLocationContextHolder, switchToGiftsTarget: self.switchToGiftsTarget, switchToStoryFolder: self.switchToStoryFolder, switchToMediaTarget: self.switchToMediaTarget, initialPaneKey: initialPaneKey, sharedMediaFromForumTopic: self.sharedMediaFromForumTopic)
        self.controllerNode.accountsAndPeers.set(self.settingsAccountsAndPeers.get() |> map { $0.1 })
        self.controllerNode.activeSessionsContextAndCount.set(self.activeSessionsContextAndCount.get())
        self.cachedDataPromise.set(self.controllerNode.cachedDataPromise.get())
        self._readyInternal.set(self.controllerNode.ready.get())
        
        super.displayNodeDidLoad()
    }
    
    fileprivate var movingInHierarchy = false
    public override func willMove(toParent viewController: UIViewController?) {
        super.willMove(toParent: parent)
        
        if self.isSettings, viewController == nil, let tabBarController = self.parent as? TabBarController {
            self.movingInHierarchy = true
            tabBarController.updateBackgroundAlpha(1.0, transition: .immediate)
        }
    }
    
    /// Settings left the tab bar while still on screen: its header collapses once it is off it (`viewDidDisappear`).
    private var resetsHeaderExpansionOnDisappear = false
    
    public override func didMove(toParent viewController: UIViewController?) {
        super.didMove(toParent: viewController)
        
        if self.isSettings {
            if viewController == nil {
                self.movingInHierarchy = false
                Queue.mainQueue().after(0.1) {
                    // A swipe between tabs takes Settings out of the tab bar when it commits and slides it out for
                    // 0.4 s more (`TabBarControllerImpl.commitTabSwipe`): collapsed now, the expanded photo would vanish
                    // on screen. After a tap Settings is off the screen by now.
                    if self.isViewLoaded, self.view.window != nil {
                        self.resetsHeaderExpansionOnDisappear = true
                        return
                    }
                    self.controllerNode.resetHeaderExpansion()
                }
            } else {
                self.controllerNode.updateNavigation(transition: .animated(duration: 0.15, curve: .easeInOut), additive: false, animateHeader: false)
            }
        }
    }
    
    fileprivate func dismissAllTooltips() {
        self.window?.forEachController({ controller in
            if let controller = controller as? UndoOverlayController, !controller.keepOnParentDismissal {
                controller.dismissWithCommitAction()
            }
        })
        self.forEachController({ controller in
            if let controller = controller as? UndoOverlayController, !controller.keepOnParentDismissal {
                controller.dismissWithCommitAction()
            }
            return true
        })
    }
    
    override public func present(_ controller: ViewController, in context: PresentationContextType, with arguments: Any? = nil, blockInteraction: Bool = false, completion: @escaping () -> Void = {}) {
        self.dismissAllTooltips()
        
        super.present(controller, in: context, with: arguments, blockInteraction: blockInteraction, completion: completion)
    }
    
    override public func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        
        if self.resetsHeaderExpansionOnDisappear {
            self.resetsHeaderExpansionOnDisappear = false
            if self.parent == nil {
                self.controllerNode.resetHeaderExpansion()
            }
        }
    }
    
    override public func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)

        self.controllerNode.logoutConfirmationDisposable.set(nil)
        
        self.dismissAllTooltips()
        
        if let emojiStatusSelectionController = self.controllerNode.emojiStatusSelectionController {
            self.controllerNode.emojiStatusSelectionController = nil
            emojiStatusSelectionController.dismiss()
        }
    }
    
    public func activateEdit() {
        self.controllerNode.activateEdit()
    }
    
    public func openAvatarSetup(completedWithUploadingImage: @escaping (UIImage, Signal<PeerInfoAvatarUploadStatus, NoError>) -> UIView?) {
        let proceed = { [weak self] in
            self?.openAvatarForEditing(completedWithUploadingImage: completedWithUploadingImage)
        }
        if !self.isNodeLoaded {
            self.loadDisplayNode()
            Queue.mainQueue().after(0.1) {
                proceed()
            }
        } else {
            proceed()
        }
    }
    
    public func openAvatars() {
        let _ = (self.context.engine.data.get(
            TelegramEngine.EngineData.Item.Peer.Peer(id: self.peerId)
        )
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let self, let peer else {
                return
            }
            self.controllerNode.openAvatarGallery(peer: peer, entries: self.controllerNode.headerNode.avatarListNode.listContainerNode.galleryEntries, centralEntry: nil, animateTransition: false)
        })
    }
    
    /// A member's profile, opened from this screen: on the main actor, so today's kinds are pushed in this turn.
    func openMemberPeerInfo(peer: EnginePeer, mode: PeerInfoControllerMode) {
        self.context.sharedContext.pushPeerInfoController(context: self.context, peer: peer, mode: mode, source: self, push: { [weak self] infoController in
            (self?.navigationController as? NavigationController)?.pushViewController(infoController)
        })
    }

    static func openPeer(context: AccountContext, peerId: EnginePeer.Id, navigation: ChatControllerInteractionNavigateToPeer, navigationController: NavigationController) {
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> deliverOnMainQueue).startStandalone(next: { peer in
            guard let peer else {
                return
            }
            switch navigation {
            case .default:
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), keepStack: .always))
            case let .chat(_, subject, peekData):
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), subject: subject, keepStack: .always, peekData: peekData))
            case .info:
                if peer.restrictionText(platform: "ios", contentSettings: context.currentContentSettings.with { $0 }) == nil {
                    // A strong capture, as the enclosing closure's: the task lives only until the local read finishes.
                    Task { @MainActor in
                        context.sharedContext.pushPeerInfoController(context: context, peer: peer, push: { infoController in
                            navigationController.pushViewController(infoController)
                        })
                    }
                }
            case let .withBotStartPayload(startPayload):
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), botStart: startPayload))
            case let .withAttachBot(attachBotStart):
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), attachBotStart: attachBotStart))
            case let .withBotApp(botAppStart):
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), botAppStart: botAppStart))
            }
        })
    }
    
    override public func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !self.isSettings {
            PatchgramDiagnostics.operationStep("profile.open", key: "\(self.peerId.toInt64())", step: "appeared", endAfter: "ready")
        }

        if !self.isSettings && !self.isMyProfile && self.peerId.namespace == Namespaces.Peer.CloudUser && self.peerId != self.context.account.peerId {
            let _ = self.context.engine.messages.patchgramNoteChatOpened(peerId: self.peerId, threadId: nil).startStandalone()
        }
        
        DispatchQueue.main.async { [weak self] in
            self?.didAppear = true
        }
        
        self.controllerNode.refreshHasPersonalChannelsIfNeeded()
        self.controllerNode.initialExpandPanes = false
        
        if self.isSettings {
            preheatQrCode()
        }
    }
    
    fileprivate weak var expansionQrCodeToPush: ViewController?
    private weak var expandedQrCode: ViewController?

    override public func navigationExpansionSource(above controller: ViewController, operation: NavigationExpansionOperation) -> NavigationExpansionSource? {
        switch operation {
        case .push:
            guard let qrCode = self.expansionQrCodeToPush, qrCode === controller else {
                return nil
            }
            self.expansionQrCodeToPush = nil
        case .pop, .interactivePop:
            guard let qrCode = self.expandedQrCode, qrCode === controller else {
                return nil
            }
        }
        guard self.isSettings, self.isNodeLoaded, let navigationBar = self.navigationBar as? NavigationBarNode else {
            return nil
        }
        if case .push = operation {
            self.expandedQrCode = controller
        }
        return PeerInfoQrCodeExpansionSource(navigationBar: navigationBar)
    }

    override public func navigationExpansionDestination(below controller: ViewController, operation: NavigationExpansionOperation) -> NavigationExpansionDestination? {
        guard !PatchgramDesign.isLegacyDesignEnabled, self.isNodeLoaded else {
            return nil
        }
        let node = self.controllerNode
        guard peerInfoExpansionAllowed(isOpenedFromChat: self.isOpenedFromChat, isSettings: self.isSettings, scrollOffset: node.scrollNode.view.contentOffset.y, isEditing: node.state.isEditing, isSearching: node.searchDisplayController != nil) else {
            return nil
        }
        let path: ExpansionPath = peerInfoExpansionPath(isAvatarExpanded: node.headerNode.isAvatarExpanded) == .photo ? .photo : .origin
        if operation != .push, node.scrollNode.view.contentOffset.y > 0.0 {
            // At most 8 pt (the policy): back to the top at once, under the card's first frames, before its views are
            // measured and lent.
            node.scrollNode.view.setContentOffset(CGPoint(), animated: false)
        }
        return PeerInfoExpansionDestination(screenNode: node, navigationBar: self.navigationBar as? NavigationBarNode, path: path)
    }

    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        
        let navigationHeight = self.isSettings ? (self.navigationBar?.frame.height ?? 0.0) : self.navigationLayout(layout: layout).navigationFrame.maxY
        self.validLayout = (layout, navigationHeight)
        
        self.controllerNode.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: transition)
    }
    
    override public func tabBarItemHasDoubleTapAction() -> Bool {
        return false
    }
    
    override public func tabBarItemPerformDoubleTapAction() {
        guard let (maybePrimary, other) = self.accountsAndPeersValue, let _ = maybePrimary else {
            return
        }
        for account in other {
            self.controllerNode.switchToAccount(id: account.0.account.id)
            break
        }
    }
    
    override public func tabBarItemContextAction(sourceView: ContextExtractedContentContainingView, gesture: ContextGesture) {
        guard let (maybePrimary, other) = self.accountsAndPeersValue, let primary = maybePrimary else {
            return
        }
        
        let strings = self.presentationData.strings
        
        var items: [ContextMenuItem] = []
        items.append(.action(ContextMenuActionItem(text: strings.Settings_AddAccount, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Add"), color: theme.contextMenu.primaryColor)
        }, action: { [weak self] _, f in
            guard let strongSelf = self else {
                return
            }
            strongSelf.controllerNode.openSettings(section: .addAccount)
            f(.dismissWithoutContent)
        })))
        
        
        //let avatarSize = CGSize(width: 28.0, height: 28.0)
        
        items.append(.custom(AccountPeerContextItem(context: self.context, account: self.context.account, peer: primary.1, namePrefix: self.context.account.testingEnvironment ? "[T] " : nil, action: { _, f in
            f(.default)
        }), true))
        
        /*items.append(.action(ContextMenuActionItem(text: primary.1.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder), icon: { _ in nil }, iconSource: ContextMenuActionItemIconSource(size: avatarSize, signal: peerAvatarCompleteImage(account: primary.0.account, peer: primary.1, size: avatarSize)), action: { _, f in
            f(.default)
        })))*/
        
        if !other.isEmpty {
            items.append(.separator)
        }
        
        for account in other {
            let id = account.0.account.id
            items.append(.custom(AccountPeerContextItem(context: self.context, account: account.0.account, peer: account.1, namePrefix: account.0.account.testingEnvironment ? "[T] " : nil, unreadCount: account.2, action: { [weak self] _, f in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.controllerNode.switchToAccount(id: id)
                f(.dismissWithoutContent)
            }), true))
            /*items.append(.action(ContextMenuActionItem(text: account.1.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder), badge: account.2 != 0 ? ContextMenuActionBadge(value: "\(account.2)", color: .accent) : nil, icon: { _ in nil }, iconSource: ContextMenuActionItemIconSource(size: avatarSize, signal: peerAvatarCompleteImage(account: account.0.account, peer: account.1, size: avatarSize)), action: { [weak self] _, f in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.controllerNode.switchToAccount(id: id)
                f(.dismissWithoutContent)
            })))*/
        }
        
        let controller = makeContextController(presentationData: self.presentationData, source: PatchgramDesign.isLegacyDesignEnabled ? .extracted(SettingsTabBarContextExtractedContentSource(controller: self, sourceView: sourceView)) : .reference(SettingsTabBarContextReferenceContentSource(controller: self, sourceView: sourceView)), items: .single(ContextController.Items(content: .list(items))), recognizer: nil, gesture: gesture)
        self.context.sharedContext.mainWindow?.presentInGlobalOverlay(controller)
    }
    
    public var keyShortcuts: [KeyShortcut] {
        if self.isSettings {
            return [
                KeyShortcut(
                    input: "0",
                    modifiers: [.command],
                    action: { [weak self] in
                        self?.controllerNode.openSettings(section: .savedMessages)
                    }
                )
            ]
        } else {
            return [
                KeyShortcut(
                    input: "W",
                    modifiers: [.command],
                    action: { [weak self] in
                        self?.dismiss(animated: true, completion: nil)
                    }
                ),
                KeyShortcut(
                    input: UIKeyCommand.inputEscape,
                    modifiers: [],
                    action: { [weak self] in
                        self?.dismiss(animated: true, completion: nil)
                    }
                )
            ]
        }
    }
    
    public func openEmojiStatusSetup() {
        self.controllerNode.openSettings(section: .emojiStatus)
    }
    
    public func openBirthdaySetup() {
        self.controllerNode.interaction.updateIsEditingBirthdate(true)
        self.controllerNode.performNavigationButtonAction?(.edit, nil, nil)
    }
    
    override public func tabBarActivateSearch() {
        self.controllerNode.activateSearch()
    }
    
    override public func tabBarDeactivateSearch() {
        self.controllerNode.deactivateSearch()
    }
    
    /// Over the expanded photo a horizontal swipe pages between the photos: it does not switch tabs (the Settings
    /// tab).
    override public func tabBarSwipeAllowedDirections(at point: CGPoint) -> InteractiveTransitionGestureRecognizerDirections {
        if self.isNodeLoaded, self.controllerNode.headerNode.isAvatarExpanded {
            let listView = self.controllerNode.headerNode.avatarListNode.listContainerNode.view
            if listView.bounds.contains(self.view.convert(point, to: listView)) {
                return []
            }
        }
        return super.tabBarSwipeAllowedDirections(at: point)
    }
    
    public func toggleStorySelection(ids: [Int32], isSelected: Bool) {
        self.controllerNode.toggleStorySelection(ids: ids, isSelected: isSelected)
    }
    
    public func togglePaneIsReordering(isReordering: Bool) {
        self.controllerNode.togglePaneIsReordering(isReordering: isReordering)
    }
    
    public func cancelItemSelection() {
        self.controllerNode.cancelItemSelection()
    }
}

/// 12.0 opened this menu by lifting the button out of the bar and blurring everything behind it
/// (`blurBackground`). The glass design shows the same items as a plain reference popover, with nothing
/// dimmed. Old Design asks for the lift back.
private final class SettingsTabBarContextExtractedContentSource: ContextExtractedContentSource {
    let keepInPlace: Bool = true
    let ignoreContentTouches: Bool = true
    let blurBackground: Bool = true
    let actionsHorizontalAlignment: ContextActionsHorizontalAlignment = .center

    private let controller: ViewController
    private let sourceView: ContextExtractedContentContainingView

    init(controller: ViewController, sourceView: ContextExtractedContentContainingView) {
        self.controller = controller
        self.sourceView = sourceView
    }

    func takeView() -> ContextControllerTakeViewInfo? {
        return ContextControllerTakeViewInfo(containingItem: .view(self.sourceView), contentAreaInScreenSpace: UIScreen.main.bounds)
    }

    func putBack() -> ContextControllerPutBackViewInfo? {
        return ContextControllerPutBackViewInfo(contentAreaInScreenSpace: UIScreen.main.bounds)
    }
}

final class SettingsTabBarContextReferenceContentSource: ContextReferenceContentSource {
    let keepInPlace: Bool = true
    
    private let controller: ViewController
    private let sourceView: ContextExtractedContentContainingView
    
    init(controller: ViewController, sourceView: ContextExtractedContentContainingView) {
        self.controller = controller
        self.sourceView = sourceView
    }
    
    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(
            referenceView: self.sourceView.contentView,
            contentAreaInScreenSpace: mainWindowScreenBounds,
            actionsPosition: .top
        )
    }
}

func getUserPeer(engine: TelegramEngine, peerId: EnginePeer.Id) -> Signal<EnginePeer?, NoError> {
    return engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
    |> mapToSignal { peer -> Signal<EnginePeer?, NoError> in
        guard let peer = peer else {
            return .single(nil)
        }
        if case let .secretChat(secretChat) = peer {
            return engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: secretChat.regularPeerId))
        } else {
            return .single(peer)
        }
    }
}

final class ContextControllerContentSourceImpl: ContextControllerContentSource {
    let controller: ViewController
    weak var sourceNode: ASDisplayNode?
    let sourceRect: CGRect
    
    let navigationController: NavigationController? = nil
    
    let passthroughTouches: Bool
    
    init(controller: ViewController, sourceNode: ASDisplayNode?, sourceRect: CGRect = CGRect(origin: CGPoint(), size: CGSize()), passthroughTouches: Bool = false) {
        self.controller = controller
        self.sourceNode = sourceNode
        self.sourceRect = sourceRect
        self.passthroughTouches = passthroughTouches
    }
    
    func transitionInfo() -> ContextControllerTakeControllerInfo? {
        let sourceNode = self.sourceNode
        let sourceRect = self.sourceRect
        return ContextControllerTakeControllerInfo(contentAreaInScreenSpace: CGRect(origin: CGPoint(), size: CGSize(width: 10.0, height: 10.0)), sourceNode: { [weak sourceNode] in
            if let sourceNode = sourceNode {
                let rect = sourceRect.isEmpty ? sourceNode.bounds : sourceRect
                return (sourceNode.view, rect)
            } else {
                return nil
            }
        })
    }
    
    func animatedIn() {
        self.controller.didAppearInContextPreview()
    }
}

final class MessageContextExtractedContentSource: ContextExtractedContentSource {
    let keepInPlace: Bool = false
    let ignoreContentTouches: Bool = true
    let blurBackground: Bool = true
    
    private let sourceNode: ContextExtractedContentContainingNode
    
    init(sourceNode: ContextExtractedContentContainingNode) {
        self.sourceNode = sourceNode
    }
    
    func takeView() -> ContextControllerTakeViewInfo? {
        return ContextControllerTakeViewInfo(containingItem: .node(self.sourceNode), contentAreaInScreenSpace: mainWindowScreenBounds)
    }
    
    func putBack() -> ContextControllerPutBackViewInfo? {
        return ContextControllerPutBackViewInfo(contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}

final class PeerInfoContextExtractedContentSource: ContextExtractedContentSource {
    var keepInPlace: Bool = false
    let ignoreContentTouches: Bool = true
    let blurBackground: Bool = true
    
    let actionsHorizontalAlignment: ContextActionsHorizontalAlignment = .right
      
    private let sourceNode: ContextExtractedContentContainingNode
    
    init(sourceNode: ContextExtractedContentContainingNode) {
        self.sourceNode = sourceNode
    }
    
    func takeView() -> ContextControllerTakeViewInfo? {
        return ContextControllerTakeViewInfo(containingItem: .node(self.sourceNode), contentAreaInScreenSpace: mainWindowScreenBounds)
    }
    
    func putBack() -> ContextControllerPutBackViewInfo? {
        return ContextControllerPutBackViewInfo(contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}

final class PeerInfoContextReferenceContentSource: ContextReferenceContentSource {
    private let controller: ViewController
    private let sourceView: UIView
    
    init(controller: ViewController, sourceNode: ASDisplayNode) {
        self.controller = controller
        self.sourceView = sourceNode.view
    }
    
    init(controller: ViewController, sourceView: UIView) {
        self.controller = controller
        self.sourceView = sourceView
    }
    
    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}

private final class PeerInfoLinkContextReferenceContentSource: ContextReferenceContentSource {
    private let sourceView: UIView
    
    init(sourceView: UIView) {
        self.sourceView = sourceView
    }
    
    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}

private final class PeerInfoLinkContextLocationContentSource: ContextLocationContentSource {
    private let location: CGPoint
    
    init(location: CGPoint) {
        self.location = location
    }
    
    func transitionInfo() -> ContextControllerLocationViewInfo? {
        return ContextControllerLocationViewInfo(location: self.location, contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}

struct ClearPeerHistory {
    enum ClearType {
        case savedMessages
        case secretChat
        case group
        case channel
        case user
    }
    
    var canClearCache: Bool = false
    var canClearForMyself: ClearType? = nil
    var canClearForEveryone: ClearType? = nil
    
    init(context: AccountContext, peer: EnginePeer, chatPeer: EnginePeer, cachedData: EngineCachedPeerData?) {
        if peer.id == context.account.peerId {
            canClearCache = false
            canClearForMyself = .savedMessages
            canClearForEveryone = nil
        } else if case .secretChat = chatPeer {
            canClearCache = false
            canClearForMyself = .secretChat
            canClearForEveryone = nil
        } else if case let .legacyGroup(group) = chatPeer {
            canClearCache = false
            
            switch group.role {
            case .creator:
                canClearForMyself = .group
                canClearForEveryone = .group
            case .admin, .member:
                canClearForMyself = .group
                canClearForEveryone = nil
            }
        } else if case let .channel(channel) = chatPeer {
            var canDeleteHistory = false
            if let cachedData = cachedData as? CachedChannelData {
                canDeleteHistory = cachedData.flags.contains(.canDeleteHistory)
            }
            
            var canDeleteLocally = true
            if case .broadcast = channel.info {
                canDeleteLocally = false
            } else if channel.addressName != nil {
                canDeleteLocally = false
            }
            
            if !canDeleteHistory {
                canClearCache = true
                
                canClearForMyself = canDeleteLocally ? .channel : nil
                canClearForEveryone = nil
            } else {
                canClearCache = true
                canClearForMyself = canDeleteLocally ? .channel : nil
                
                canClearForEveryone = .channel
            }
        } else {
            canClearCache = false
            canClearForMyself = .user
            
            if case let .user(user) = chatPeer, user.botInfo != nil {
                canClearForEveryone = nil
            } else {
                canClearForEveryone = .user
            }
        }
    }
}

/// Old Design: the entry animation from a chat into its profile, ported from 12.0
/// (`PeerInfoScreen.swift:14139` there). For the length of the push it hides both navigation bars
/// and stands in for them, carrying the chat's avatar, title and status across into the profile
/// header while the header itself is driven through `PeerInfoHeaderNavigationTransition`.
///
/// Two things 12.0 leans on are gone from this tree: `NavigationBar.customHeaderContentView` (its
/// chat-list-as-source branch — irrelevant here, the source is always a chat) and the
/// `makeTransition*` snapshot helpers, replaced below by plain snapshot views of the same nodes.
private final class PeerInfoLegacyNavigationTransitionNode: ASDisplayNode, CustomNavigationTransitionNode {
    private let screenNode: PeerInfoScreenNode
    private let presentationData: PresentationData

    private var topNavigationBar: NavigationBar?
    private var bottomNavigationBar: NavigationBar?
    private var reverseFraction: Bool = false

    private let headerNode: PeerInfoHeaderNode

    private var previousBackButtonArrow: UIView?
    private var previousBackButton: UIView?
    private var previousBackButtonBadge: UIView?
    private var previousRightButton: CALayer?

    private var previousContentNode: ASDisplayNode?
    private var previousContentNodeFrame: CGRect?
    private var previousContentNodeAlpha: CGFloat = 1.0

    private var previousSecondaryContentNode: ASDisplayNode?
    private var previousSecondaryContentNodeFrame: CGRect?
    private var previousSecondaryContentNodeAlpha: CGFloat = 1.0

    private var previousTitleNode: (ASDisplayNode, UIView)?
    private var previousStatusNode: (ASDisplayNode, ASDisplayNode)?

    private var previousAvatarView: UIView?

    init(screenNode: PeerInfoScreenNode, presentationData: PresentationData, headerNode: PeerInfoHeaderNode) {
        self.screenNode = screenNode
        self.presentationData = presentationData
        self.headerNode = headerNode

        super.init()

        self.addSubnode(headerNode)
    }

    func setup(topNavigationBar: NavigationBar, bottomNavigationBar: NavigationBar) {
        if let _ = bottomNavigationBar.userInfo as? PeerInfoNavigationSourceTag {
            self.topNavigationBar = topNavigationBar
            self.bottomNavigationBar = bottomNavigationBar
        } else {
            self.topNavigationBar = bottomNavigationBar
            self.bottomNavigationBar = topNavigationBar
            self.reverseFraction = true
        }

        topNavigationBar.isHidden = true
        bottomNavigationBar.isHidden = true

        guard let bottomNavigationBar = self.bottomNavigationBar else {
            return
        }

        self.addSubnode(bottomNavigationBar.additionalContentNode)

        if bottomNavigationBar.backButtonArrow.supernode != nil, let snapshot = bottomNavigationBar.backButtonArrow.view.snapshotContentTree() {
            self.previousBackButtonArrow = snapshot
            self.view.addSubview(snapshot)
        }
        if bottomNavigationBar.backButtonNode.supernode != nil, let snapshot = bottomNavigationBar.backButtonNode.view.snapshotContentTree() {
            self.previousBackButton = snapshot
            self.view.addSubview(snapshot)
        }
        if bottomNavigationBar.badgeNode.supernode != nil, !bottomNavigationBar.badgeNode.isHidden, let snapshot = bottomNavigationBar.badgeNode.view.snapshotContentTree() {
            self.previousBackButtonBadge = snapshot
            self.view.addSubview(snapshot)
        }

        if let avatarNavigationNode = bottomNavigationBar.rightButtonNode.singleCustomNode as? ChatAvatarNavigationNode, let previousAvatarView = avatarNavigationNode.view.snapshotContentTree() {
            self.previousAvatarView = previousAvatarView
            self.view.addSubview(previousAvatarView)
        } else if let previousRightButton = bottomNavigationBar.rightButtonNode.view.layer.snapshotContentTree() {
            self.previousRightButton = previousRightButton
            self.view.layer.addSublayer(previousRightButton)
        }

        if let contentNode = bottomNavigationBar.contentNode {
            self.previousContentNode = contentNode
            self.previousContentNodeFrame = contentNode.view.convert(contentNode.view.bounds, to: bottomNavigationBar.view)
            self.previousContentNodeAlpha = contentNode.alpha
            self.addSubnode(contentNode)
        }

        if let secondaryContentNode = bottomNavigationBar.secondaryContentNode {
            self.previousSecondaryContentNode = secondaryContentNode
            self.previousSecondaryContentNodeFrame = secondaryContentNode.view.convert(secondaryContentNode.view.bounds, to: bottomNavigationBar.view)
            self.previousSecondaryContentNodeAlpha = secondaryContentNode.alpha
            self.addSubnode(secondaryContentNode)
        }

        // 12.0 portals the live title out of its `ChatTitleView`, where the name and everything on
        // its line live in one container. The chat's title is a component now, with no portal source
        // and a flat row — the icons and both badge strips are siblings of the name — so the row is
        // copied view by view into a container of its own. Copying the name alone, which is what
        // `transitionTitleView` is, flew a title with no verification, no emoji status and no badges.
        if let contentView = Self.sourceTitleContentView(bottomNavigationBar), let rowSnapshot = Self.makeTitleRowSnapshot(contentView: contentView) {
            let previousTitleContainerNode = ASDisplayNode()
            previousTitleContainerNode.view.addSubview(rowSnapshot)
            rowSnapshot.frame = CGRect(origin: CGPoint(x: -rowSnapshot.bounds.width / 2.0, y: -rowSnapshot.bounds.height / 2.0), size: rowSnapshot.bounds.size)
            self.previousTitleNode = (previousTitleContainerNode, rowSnapshot)
            self.addSubnode(previousTitleContainerNode)

            let previousStatusNode = ASDisplayNode()
            if let subtitleView = contentView.transitionSubtitleView, let subtitleSnapshot = subtitleView.snapshotContentTree() {
                previousStatusNode.frame = CGRect(origin: CGPoint(), size: subtitleView.bounds.size)
                subtitleSnapshot.frame = CGRect(origin: CGPoint(), size: subtitleView.bounds.size)
                previousStatusNode.view.addSubview(subtitleSnapshot)
            }
            let previousStatusContainerNode = ASDisplayNode()
            previousStatusContainerNode.addSubnode(previousStatusNode)
            previousStatusNode.frame = previousStatusNode.frame.offsetBy(dx: -previousStatusNode.frame.width / 2.0, dy: -previousStatusNode.frame.height / 2.0)
            self.previousStatusNode = (previousStatusContainerNode, previousStatusNode)
            self.addSubnode(previousStatusContainerNode)
        }
    }

    private static func sourceTitleContentView(_ navigationBar: NavigationBar) -> ChatTitleComponent.View? {
        return (navigationBar.titleView as? ChatNavigationBarTitleView)?.transitionContentView
    }

    /// One view holding a copy of the whole title row, sized to it, in the row's own coordinates.
    ///
    /// Each piece is copied where it sits relative to the row rather than to the title view, so the
    /// result can be centred and scaled as a unit the way 12.0 scales its portal.
    private static func makeTitleRowSnapshot(contentView: ChatTitleComponent.View) -> UIView? {
        let rowViews = contentView.transitionTitleRowViews
        guard let rowFrame = Self.titleRowFrame(contentView: contentView) else {
            return nil
        }
        let container = UIView(frame: CGRect(origin: CGPoint(), size: rowFrame.size))
        for view in rowViews {
            guard let snapshot = view.snapshotContentTree() else {
                continue
            }
            let frameInRow = view.convert(view.bounds, to: contentView).offsetBy(dx: -rowFrame.minX, dy: -rowFrame.minY)
            snapshot.frame = frameInRow
            snapshot.alpha = view.alpha
            container.addSubview(snapshot)
        }
        return container
    }

    /// The union of the title row, in the content view's own coordinates. `nil` when there is no row
    /// to fly — the caller then leaves the title out of the transition entirely.
    private static func titleRowFrame(contentView: ChatTitleComponent.View) -> CGRect? {
        var rowFrame = CGRect.null
        for view in contentView.transitionTitleRowViews {
            rowFrame = rowFrame.union(view.convert(view.bounds, to: contentView))
        }
        if rowFrame.isNull || rowFrame.width <= 0.0 || rowFrame.height <= 0.0 {
            return nil
        }
        return rowFrame
    }

    func update(containerSize: CGSize, fraction: CGFloat, transition: ContainedViewLayoutTransition) {
        guard let topNavigationBar = self.topNavigationBar, let bottomNavigationBar = self.bottomNavigationBar else {
            return
        }

        let fraction = self.reverseFraction ? (1.0 - fraction) : fraction

        if let previousBackButtonArrow = self.previousBackButtonArrow {
            previousBackButtonArrow.frame = bottomNavigationBar.backButtonArrow.view.convert(bottomNavigationBar.backButtonArrow.view.bounds, to: bottomNavigationBar.view)
            transition.updateAlpha(layer: previousBackButtonArrow.layer, alpha: fraction)
        }

        if let previousBackButton = self.previousBackButton {
            previousBackButton.frame = bottomNavigationBar.backButtonNode.view.convert(bottomNavigationBar.backButtonNode.view.bounds, to: bottomNavigationBar.view)
            transition.updateAlpha(layer: previousBackButton.layer, alpha: fraction)
        }

        if let previousBackButtonBadge = self.previousBackButtonBadge {
            previousBackButtonBadge.frame = bottomNavigationBar.badgeNode.view.convert(bottomNavigationBar.badgeNode.view.bounds, to: bottomNavigationBar.view)
            transition.updateAlpha(layer: previousBackButtonBadge.layer, alpha: fraction)
        }

        if let previousRightButton = self.previousRightButton {
            previousRightButton.frame = bottomNavigationBar.rightButtonNode.view.convert(bottomNavigationBar.rightButtonNode.view.bounds, to: bottomNavigationBar.view)
            transition.updateAlpha(layer: previousRightButton, alpha: fraction)
        }

        guard let contentView = Self.sourceTitleContentView(bottomNavigationBar), let titleView = contentView.transitionTitleView, let (previousTitleContainerNode, previousTitleNode) = self.previousTitleNode, let (previousStatusContainerNode, previousStatusNode) = self.previousStatusNode else {
            return
        }

        // The row, not the bare name: the copy that flies is the whole row, so its source rect has to
        // be the row's as well or the two would be scaled against different heights.
        let previousTitleFrame: CGRect
        if let rowFrame = Self.titleRowFrame(contentView: contentView) {
            previousTitleFrame = contentView.convert(rowFrame, to: bottomNavigationBar.view)
        } else {
            previousTitleFrame = titleView.convert(titleView.bounds, to: bottomNavigationBar.view)
        }
        let previousStatusFrame: CGRect
        if let subtitleView = contentView.transitionSubtitleView {
            previousStatusFrame = subtitleView.convert(subtitleView.bounds, to: bottomNavigationBar.view)
        } else {
            previousStatusFrame = CGRect(origin: CGPoint(x: previousTitleFrame.midX, y: previousTitleFrame.maxY), size: CGSize())
        }

        self.headerNode.navigationTransition = PeerInfoHeaderNavigationTransition(sourceNavigationBar: bottomNavigationBar, sourceTitleView: contentView, sourceTitleFrame: previousTitleFrame, sourceSubtitleFrame: previousStatusFrame, previousAvatarView: self.previousAvatarView, fraction: fraction)
        var topHeight = topNavigationBar.backgroundNode.bounds.height

        // 12.0 nudges the live credibility icon here, and parks it back at the title's origin in
        // `restore()`. Neither is done in this port. `setup()` hides the bottom navigation bar for the
        // whole animation, so the live title is never on screen: 12.0 has to move it because it
        // portals the live title into the flying header, while this port copies it with a snapshot
        // that already holds the icon where it belongs. The only thing the two lines achieved here was
        // to leave the icon at the title's origin afterwards — in front of the name — until something
        // unrelated made the title's component lay itself out again.

        if let (layout, _) = self.screenNode.validLayout {
            let sectionInset: CGFloat
            if layout.size.width >= 375.0 {
                sectionInset = max(16.0, floor((layout.size.width - 674.0) / 2.0))
            } else {
                sectionInset = 0.0
            }

            topHeight = self.headerNode.update(width: layout.size.width, containerHeight: layout.size.height, containerInset: sectionInset, sideInsets: peerInfoSideInsets(layout: layout), statusBarHeight: layout.statusBarHeight ?? 0.0, navigationHeight: topNavigationBar.bounds.height, presentedInFormSheet: layout.presentedInFormSheet, isMediaOnly: false, contentOffset: 0.0, paneContainerY: 0.0, presentationData: self.presentationData, peer: self.screenNode.data?.savedMessagesPeer ?? self.screenNode.data?.peer, cachedData: self.screenNode.data?.cachedData, threadData: self.screenNode.data?.threadData, peerNotificationSettings: self.screenNode.data?.peerNotificationSettings, threadNotificationSettings: self.screenNode.data?.threadNotificationSettings, globalNotificationSettings: self.screenNode.data?.globalNotificationSettings, statusData: self.screenNode.data?.status, panelStatusData: (nil, nil, nil), isSecretChat: self.screenNode.peerId.namespace == Namespaces.Peer.SecretChat, isContact: self.screenNode.data?.isContact ?? false, isSettings: self.screenNode.isSettings, state: self.screenNode.state, profileGiftsContext: self.screenNode.data?.profileGiftsContext, screenData: self.screenNode.data, profileAppearanceColors: nil, isSearching: false, metrics: layout.metrics, deviceMetrics: layout.deviceMetrics, transition: transition, additive: false, animateHeader: false)
        }

        let titleScale = (fraction * previousTitleNode.bounds.height + (1.0 - fraction) * self.headerNode.titleNodeRawContainer.bounds.height) / max(1.0, previousTitleNode.bounds.height)
        let subtitleScale = max(0.01, min(10.0, (fraction * previousStatusNode.bounds.height + (1.0 - fraction) * self.headerNode.subtitleNodeRawContainer.bounds.height) / max(1.0, previousStatusNode.bounds.height)))

        transition.updateFrame(node: previousTitleContainerNode, frame: CGRect(origin: self.headerNode.titleNodeRawContainer.frame.center, size: CGSize()))
        transition.updateFrame(view: previousTitleNode, frame: CGRect(origin: CGPoint(x: -previousTitleFrame.width / 2.0, y: -previousTitleFrame.height / 2.0), size: previousTitleFrame.size))
        transition.updateFrame(node: previousStatusContainerNode, frame: CGRect(origin: self.headerNode.subtitleNodeRawContainer.frame.center, size: CGSize()))
        transition.updateFrame(node: previousStatusNode, frame: CGRect(origin: CGPoint(x: -previousStatusFrame.size.width / 2.0, y: -previousStatusFrame.size.height / 2.0), size: previousStatusFrame.size))

        transition.updateSublayerTransformScale(node: previousTitleContainerNode, scale: titleScale)
        transition.updateSublayerTransformScale(node: previousStatusContainerNode, scale: subtitleScale)

        transition.updateAlpha(node: self.headerNode.titleNode, alpha: (1.0 - fraction))
        transition.updateAlpha(layer: previousTitleNode.layer, alpha: fraction)
        transition.updateAlpha(node: self.headerNode.subtitleNode, alpha: (1.0 - fraction))
        transition.updateAlpha(node: previousStatusNode, alpha: fraction)

        transition.updateAlpha(node: self.headerNode.navigationButtonContainer, alpha: (1.0 - fraction))

        if case .animated = transition, (bottomNavigationBar.additionalContentNode.alpha.isZero || bottomNavigationBar.additionalContentNode.alpha == 1.0) {
            bottomNavigationBar.additionalContentNode.alpha = fraction
            if fraction.isZero {
                bottomNavigationBar.additionalContentNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15)
            } else {
                transition.updateAlpha(node: bottomNavigationBar.additionalContentNode, alpha: fraction)
            }
        } else {
            transition.updateAlpha(node: bottomNavigationBar.additionalContentNode, alpha: fraction)
        }

        let bottomHeight = bottomNavigationBar.backgroundNode.bounds.height

        transition.updateSublayerTransformOffset(layer: bottomNavigationBar.additionalContentNode.layer, offset: CGPoint(x: 0.0, y: (1.0 - fraction) * (topHeight - bottomHeight)))

        if let previousContentNode = self.previousContentNode, let previousContentNodeFrame = self.previousContentNodeFrame {
            var updatedFrame = previousContentNodeFrame
            updatedFrame.origin.y += (1.0 - fraction) * (topHeight - bottomHeight)
            transition.updateFrame(node: previousContentNode, frame: updatedFrame)
            transition.updateAlpha(node: previousContentNode, alpha: fraction)
        }

        if let previousSecondaryContentNode = self.previousSecondaryContentNode, let previousSecondaryContentNodeFrame = self.previousSecondaryContentNodeFrame {
            var updatedFrame = previousSecondaryContentNodeFrame
            updatedFrame.origin.y += (1.0 - fraction) * (topHeight - bottomHeight)
            transition.updateFrame(node: previousSecondaryContentNode, frame: updatedFrame)
            transition.updateAlpha(node: previousSecondaryContentNode, alpha: fraction)
        }
    }

    func restore() {
        guard let topNavigationBar = self.topNavigationBar, let bottomNavigationBar = self.bottomNavigationBar else {
            return
        }

        topNavigationBar.additionalContentNode.alpha = 1.0
        ContainedViewLayoutTransition.immediate.updateSublayerTransformOffset(layer: topNavigationBar.additionalContentNode.layer, offset: CGPoint())
        topNavigationBar.reattachAdditionalContentNode()

        bottomNavigationBar.additionalContentNode.alpha = 1.0
        ContainedViewLayoutTransition.immediate.updateSublayerTransformOffset(layer: bottomNavigationBar.additionalContentNode.layer, offset: CGPoint())
        bottomNavigationBar.reattachAdditionalContentNode()

        topNavigationBar.isHidden = false
        bottomNavigationBar.isHidden = false
        self.headerNode.navigationTransition = nil
        self.screenNode.insertSubnode(self.headerNode, aboveSubnode: self.screenNode.scrollNode)

        if let previousContentNode = self.previousContentNode, let previousContentNodeFrame = self.previousContentNodeFrame {
            previousContentNode.frame = previousContentNodeFrame
            previousContentNode.alpha = self.previousContentNodeAlpha
            bottomNavigationBar.insertSubnode(previousContentNode, belowSubnode: bottomNavigationBar.stripeNode)
        }

        if let previousSecondaryContentNode = self.previousSecondaryContentNode, let previousSecondaryContentNodeFrame = self.previousSecondaryContentNodeFrame {
            previousSecondaryContentNode.frame = previousSecondaryContentNodeFrame
            previousSecondaryContentNode.alpha = self.previousSecondaryContentNodeAlpha
            bottomNavigationBar.clippingNode.addSubnode(previousSecondaryContentNode)
        }
    }
}
