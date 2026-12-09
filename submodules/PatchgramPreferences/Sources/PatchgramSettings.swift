import Foundation
import DeviceModel
import TelegramCore
import TelegramUIPreferences
import SwiftSignalKit

public enum PatchgramProxyMode: Int32, Codable {
    case noProxy = 0
    case webSocket = 1
}

public enum PatchgramAllChatsTitle: Int32, Codable, CaseIterable {
    case automatic = 0
    case short = 1
    case long = 2
}

/// The currency "Collectible Prices" shows a purchase price in.
public enum PatchgramCollectiblePriceCurrency: String, Codable, CaseIterable {
    case gram
    case usd
}

/// Which profile New Design ▸ Profile draws: `custom` is Patchgram's Liquid Glass restyle of today's screen,
/// `telegram` is Telegram's own new profile screen (upstream's Profile v2).
public enum PatchgramProfileStyle: String, Codable, CaseIterable {
    case custom
    case telegram
}

/// Where an account hidden in Manage List Accounts stays out of sight. `full` keeps it only in that
/// list; `inSettings` hides it from the Settings screen's account list alone, so the Settings tab's
/// long-press switcher (and the tab's avatar and badge, which describe that switcher) still offer it.
public enum PatchgramHiddenAccountsMode: String, Codable, CaseIterable {
    case full
    case inSettings
}

public struct PatchgramSettings: Codable, Equatable {
    /// Device-specific fallback only; an explicitly saved preference always takes priority.
    public static let defaultShowTabNames: Bool = patchgramDefaultShowTabNames

    public var emojiTabFirst: Bool = false
    public var standardEmojisFirst: Bool = false
    public var menuLanguage: PatchgramMenuLanguage = .english
    /// Rows of the stock settings screen the user has switched off, by the ids in
    /// `PatchgramSettingsMenuRow`. Empty means everything is shown, which is the default: this is a
    /// list of exceptions, so a row added upstream appears without needing to be registered here.
    public var hiddenSettingsRows: Set<String> = []
    /// Accounts the user has switched off in Accounts ▸ Notifications, by peer id. Their push tokens
    /// are not registered, so the server sends nothing for them at all.
    public var notificationsDisabledAccounts: Set<Int64> = []
    public var hideNotificationAccountName: Bool = false
    public var otherProfileHidePhone: Bool = false
    public var otherProfileHideId: Bool = false
    public var otherProfileHideUsernames: Bool = false
    public var otherProfileHidePhoneOnCapture: Bool = false
    public var otherProfileHideIdOnCapture: Bool = false
    public var otherProfileHideUsernamesOnCapture: Bool = false
    /// Start every line of the interface with a small letter. Message text is untouched — it is
    /// what somebody wrote, not something the app says.
    public var lowercaseInterface: Bool = false
    /// Settings ▸ Show touches: draw a circle under every finger (with a short trail while it
    /// moves), so a screen recording shows what was pressed. Off by default.
    ///
    /// Deliberately absent from `PatchgramSettingsProfile.fields`: it is a recording aid for this
    /// device, never saved to the backend or carried in a shared configuration.
    public var showTouches: Bool = false
    /// The ceiling on what Extended essentials keeps, in megabytes. Zero is no ceiling, which is the
    /// default — the saved material only grows by being sent something, so a fresh install has no
    /// reason to start trimming.
    public var extendedCacheLimitMegabytes: Int32 = 0
    /// How old saved material may get before it is dropped on its own, in days — one answer per kind
    /// of chat it was saved from, the way Storage Usage keeps media. Zero is never.
    public var extendedCacheAutoRemovePrivateHours: Int32 = 0
    public var extendedCacheAutoRemoveGroupHours: Int32 = 0
    public var extendedCacheAutoRemoveChannelHours: Int32 = 0
    /// Per-chat exceptions, the way the storage screen keeps them: a chat with an answer of its
    /// own, in hours, standing instead of the answer its kind of chat was given. Zero is never.
    public var extendedCachePeerExceptions: [Int64: Int32] = [:]
    /// Chats where "disable read messages" / "disable writing status" stand down: the feature is on
    /// everywhere else and behaves in these chats exactly as it would if it were off. Membership is
    /// the whole answer — there is no value to pick.
    ///
    /// Deliberately absent from `PatchgramSettingsProfile.fields`. These name this account's own
    /// chats, so they have no meaning on another install and never travel in a saved or shared
    /// configuration. The registry is an allowlist, so leaving them out is the whole mechanism.
    public var disableReadMessagesExceptions: Set<Int64> = []
    public var disableWritingStatusExceptions: Set<Int64> = []
    /// Kinds the automatic cleanups leave alone — the ceiling and the age above. Clearing by hand
    /// still takes them: an exception is about what happens without asking, not about what may.
    public var extendedCacheAutoRemoveExcludedKinds: Set<Int32> = []
    /// "Full" hiding on other people's profiles: the row is left out of the profile altogether
    /// rather than covered by a spoiler. The account's own profile has the switches above Profiles
    /// for this, which is why these three exist only for other peers.
    public var otherProfileHidePhoneFull: Bool = false
    public var otherProfileHideIdFull: Bool = false
    public var otherProfileHideUsernamesFull: Bool = false

    /// Follow the app's own language instead of the choice above: Russian (and anything based on
    /// it) gets the Russian menu, everything else the English one. On by default — a fresh install
    /// on a Russian interface should not open its menus in English and wait to be told.
    public var menuLanguageAutomatic: Bool = true

    /// The language the Patchgram menus should actually be drawn in.
    public func effectiveMenuLanguage(baseLanguageCode: String) -> PatchgramMenuLanguage {
        guard self.menuLanguageAutomatic else {
            return self.menuLanguage
        }
        // The base code is what a translation is derived from, so a custom pack built on Russian
        // reports "ru" and follows it.
        return baseLanguageCode.lowercased().hasPrefix("ru") ? .russian : .english
    }
    public var useOldDesign: Bool
    public var unlimitedAccounts: Bool
    public var alwaysOffline: Bool
    public var disableReadMessages: Bool
    public var readMessagesOnAction: Bool
    public var disableWritingStatus: Bool
    public var secondsInMessages: Bool
    public var disableTextSpoilers: Bool
    public var disableMediaSpoilers: Bool
    public var hidePhone: Bool
    public var localDrafts: Bool
    public var sendMessagesWithDelay: Bool = false
    // Messages > Context menu visibility switches. The entries a chat rarely needs -- the ones that
    // only make the menu longer for most people -- start off; the rest start on.
    public var contextShowSelectFromUser: Bool = false
    public var contextShowSaveToCloud: Bool = true
    public var contextShowHideForwardName: Bool = false
    public var contextShowRestrict: Bool = false
    public var contextShowReport: Bool = true
    public var contextMenuOrder: [String] = []
    public var contextMenuHiddenActions: [String] = []
    public var contextShowReply: Bool = true
    public var contextShowPin: Bool = true
    public var contextShowSaveMedia: Bool = true
    public var contextShowMessageReplies: Bool = true
    public var contextShowEmbed: Bool = false
    public var contextShowBurn: Bool = false
    public var doubleTapToEditMessages: Bool = false
    /// "Edit Text" in the forward options menu: one forwarded message's text goes into the composer
    /// and is sent as a new message, without the sender (Patchgram → Messages).
    public var editTextWhenForwarding: Bool = true
    /// "Send Without via @bot": an inline bot's result is sent as an ordinary message with its content, so the
    /// recipients see no "via @bot" (Patchgram → Messages → Other, off by default; not a profile field).
    public var sendInlineResultsWithoutVia: Bool = false
    /// The "Export … history" item in a chat profile's ⋯ menu (Patchgram Premium, off by default;
    /// Messages → Extended Essentials → Chat Export).
    public var chatExport: Bool = false
    /// A plain tap on a message opens its context menu, as a long press does. Taps on links,
    /// media, buttons and other content that has its own tap action keep it.
    public var openMessageMenuOnTap: Bool = false
    /// A video sent as a file (mp4, mov, m4v) opens in the app's own player, where a swipe closes
    /// it, rather than in the system's QuickLook viewer. On by default.
    public var openVideoFilesInGallery: Bool = true
    // The two kinds the recording button offers. Either alone leaves the button in that one mode
    // with nothing to switch to; both off take the button away entirely, which is what the older
    // single "Voice Recording Button" switch used to mean when it was off.
    public var voiceRecordingButton: Bool = true
    public var roundVideoRecordingButton: Bool = true
    public var confirmBeforeSendingStickers: Bool = false
    public var confirmBeforeSendingGIFs: Bool = false
    public var confirmBeforeSendingVoiceAndRoundMessages: Bool = false

    // "Other Profiles — Hide Blocked Messages": keep what a blocked person writes out of the chat,
    // out of replies to it, and out of the chat list preview.
    public var hideBlockedMessages: Bool = false

    // Gifts "Grid sending": whether the gift screen offers the grid mode at all. The mode itself is
    // chosen per visit and is not remembered — this only decides whether the switch is there.
    public var giftGridMode: Bool = false

    // Misc "Whisper messages": route a "w …" line to @sottovoxbot as an inline query.
    public var whisperMessages: Bool = false

    // "My Profile": covering applied to the account's own profile.
    public var myProfileHidePhone: Bool = false
    public var myProfileHidePhoneOnCapture: Bool = false
    public var myProfileHideId: Bool = false
    public var myProfileHideIdOnCapture: Bool = false
    public var myProfileHideUsernames: Bool = false
    public var myProfileHideUsernamesOnCapture: Bool = false
    public var hideMyProfileVisualBalance: Bool = false
    public var hideOtherProfilesVisualBalance: Bool = false
    public var messageDeletionEffects: Bool = true
    public var roundVideoRearCamera: Bool
    public var roundVideoSelectCamera: Bool = false
    public var roundVideoForce60FPS: Bool = false
    /// "Round Video in HD": record and send a video note at 640 instead of Telegram's 400. Off by
    /// default — see `PatchgramRuntime.roundVideoSide` for what the larger side risks.
    public var roundVideoHD: Bool = false
    /// Resume voice messages and round videos on this device while their media remains cached.
    public var rememberVoicePlayback: Bool = false
    public var roundVideoForce05Zoom: Bool = false
    public var keyboardAttachButton: Bool = true
    public var keyboardCommandsButton: Bool = true
    public var keyboardTTLButton: Bool = true
    public var keyboardEmojiButton: Bool = true
    public var keyboardGiftButton: Bool = true
    public var keyboardAIEditorButton: Bool = true
    public var hideExpandInputButton: Bool = false
    public var hideSendAsButton: Bool = false
    public var saveDeletedMessages: Bool
    public var saveDeletedFromBots: Bool = false
    public var saveEditHistory: Bool
    public var showProfileId: Bool
    public var showDataCenter: Bool
    // "Data Center next to ID": put the data-center id in brackets after the profile id instead
    // of on a row of its own. Sub-option of "Show Data Center".
    public var showDataCenterWithId: Bool = false
    public var showRegistrationDate: Bool
    public var showMutualContact: Bool = true
    public var showChannelJoinedDate: Bool = false
    // Context-menu entries. All default on except "Send Logs", which is a diagnostic action and
    // does not belong in an everyday menu.
    public var contextShowPatchgram: Bool = true
    public var contextShowSendLogs: Bool = false
    public var contextShowCopyStickerId: Bool = true
    public var contextShowEditSticker: Bool = true
    public var contextShowViewStickerSet: Bool = true
    public var contextShowAddToFavorites: Bool = true
    // Context-menu row on audio messages: save the audio locally as a Patchgram notification sound.
    public var contextShowSaveAsNotificationSound: Bool = true
    public var contextShowSaveForSoundpad: Bool = true
    public var disableAds: Bool
    public var disableProxySponsor: Bool
    public var proxyMode: PatchgramProxyMode
    public var debugActivationClicks: Int32
    public var usePatchgramDebugMenu: Bool
    public var disableTTL: Bool
    public var enableCopyProtectedContent: Bool
    public var fixInvisibleName: Bool
    public var hideStories: Bool
    public var disableSwipeToRecordStory: Bool
    public var warnBeforeViewingStories: Bool
    public var showRepostToStory: Bool
    public var hideMyStoryView: Bool
    public var enableProtectedStories: Bool
    public var downloadTikTokFromLink: Bool
    // TikTok "download type": 0 = download the video (Cobalt, the original behavior); 1 = send the
    // original link with a video preview fronted through vt.kktiktok.com.
    public var tikTokDownloadType: Int32
    public var tikTokSourceLink: Bool = true
    // Downloaded TikTok captions: the video's own description, and its author's @username linked to
    // the TikTok profile. Read from TikTok's embed page; absent when it cannot be reached.
    public var tikTokDescription: Bool = true
    public var tikTokAuthor: Bool = true
    // Send a downloaded TikTok video as a rich message: the video, the description as a quote and a
    // row of buttons (author, source) instead of a caption with text links.
    public var tikTokRichMessage: Bool = true
    // "Instant View for X post": for x.com / twitter.com link-only messages, send the original link
    // with a preview fronted through fixupx.com (which serves an Instant View / rich embed).
    public var instantViewForXPost: Bool
    // "Whois": highlight bare IPv4 addresses in message text and offer an ip-api.com lookup when an
    // address or a domain link is long-pressed.
    public var whois: Bool = false
    // Red icon after a link whose text is an address on another host, and a warning before opening it.
    public var warnMisleadingLinks: Bool = true
    // Show Calcmula results above the chat input when a draft ends with "=".
    public var calcmulaSuggestions: Bool
    // "Calls — Recording calls": show a Record button in calls. callRecordingFormat is a
    // PatchgramCallRecordingFormat raw value (0 = m4a/AAC, 1 = wav).
    public var recordCalls: Bool
    public var callRecordingFormat: Int32
    // Auto-record calls once they become active (default off). callRecordingVoiceCapture: which side(s)
    // of the call to include in the saved file (0 = only me, 1 = only interlocutor, 2 = everyone).
    public var autoRecordCalls: Bool
    public var callRecordingVoiceCapture: Int32
    // "Calls — Custom pitch": when enabled, shift the outgoing microphone pitch in real time.
    // callPitch is -10...10 (0 = neutral / default voice).
    public var customCallPitchEnabled: Bool
    public var callPitch: Int32
    /// Autotune is independent of custom pitch: key C...B, scale major/minor/chromatic.
    public var callAutoTuneEnabled: Bool = false
    public var callAutoTuneKey: Int32 = 0
    public var callAutoTuneScale: Int32 = 0
    public var callAutoTuneStrength: Int32 = 100
    /// The Patchgram notification sound played for every chat that has no per-chat override.
    /// nil = leave the stock Telegram sound alone. The per-chat map is keyed by the composite
    /// "<accountRecordId>:<peerId int64>" — PatchgramSettings is shared across accounts, and the
    /// Notification Service Extension resolves pushes with exactly that pair in hand.
    ///
    /// Both deliberately absent from `PatchgramSettingsProfile.fields`: they reference files staged
    /// on this device (and this account's chats), so they have no meaning on another install.
    ///
    /// Stored as JSON strings, not as Codable values. PatchgramSettings persists through the
    /// PostboxEncoder, whose adapted Codable machinery supports primitives only — its
    /// `singleValueContainer()` is `preconditionFailure()`, which a String-raw enum hits the
    /// moment it encodes, killing the app on the first settings write. Strings are safe; the
    /// structure lives inside them via Foundation's JSON coders.
    public var notificationSoundJson: String? = nil
    public var peerNotificationSoundsJson: String? = nil

    public var notificationSound: PatchgramNotificationSound? {
        get {
            guard let json = self.notificationSoundJson, let data = json.data(using: .utf8) else {
                return nil
            }
            return try? JSONDecoder().decode(PatchgramNotificationSound.self, from: data)
        }
        set {
            self.notificationSoundJson = newValue.flatMap { value in
                (try? JSONEncoder().encode(value)).flatMap { String(data: $0, encoding: .utf8) }
            }
        }
    }

    public var peerNotificationSounds: [String: PatchgramNotificationSound] {
        get {
            guard let json = self.peerNotificationSoundsJson, let data = json.data(using: .utf8) else {
                return [:]
            }
            return (try? JSONDecoder().decode([String: PatchgramNotificationSound].self, from: data)) ?? [:]
        }
        set {
            if newValue.isEmpty {
                self.peerNotificationSoundsJson = nil
            } else {
                self.peerNotificationSoundsJson = (try? JSONEncoder().encode(newValue)).flatMap { String(data: $0, encoding: .utf8) }
            }
        }
    }
    // "Calls — Soundpad": a Discord-style soundboard in calls (Patchgram Premium). soundpadRouting:
    // 0 = the sound is heard by peers and locally, 1 = peers only. soundpadMonitorVolume is the
    // local monitor volume in percent (peers always receive full volume).
    public var soundpad: Bool = false
    public var soundpadRouting: Int32 = 0
    public var soundpadMonitorVolume: Int32 = 100
    public var wsProxyPreferCloudflare: Bool
    // Extended essentials "Customize": 1...100 opacity of a saved deleted / edited message, and an
    // optional RGB tint for its indicator icon (nil = use the message's original secondary color).
    public var deletedMessageOpacity: Int32
    public var deletedMessageIconColor: Int32?
    public var editedMessageOpacity: Int32
    public var editedMessageIconColor: Int32?
    // Appearance "Rank colors": an optional RGB replacement for the owner (purple) / admin (green)
    // rank-tag hue Telegram hardcodes. nil = keep Telegram's own colour.
    public var ownerRankColor: Int32?
    public var adminRankColor: Int32?
    // Gifts "Multiple gift sending": show an Nx multiplier on the gift-send screen that sends the
    // regular gift N times.
    public var multiGiftSending: Bool
    // Gifts "Choose users": allow selecting multiple recipients on the gift-send screen.
    public var chooseGiftRecipients: Bool
    // Gifts "Show hidden gifts": re-inject gifts Telegram withdrew from payments.getStarGifts (but
    // which stay purchasable by id) into the "Buy a Gift" store. The gift/emoji ids and prices are
    // fetched from the Patchgram backend, not hardcoded.
    public var showHiddenGifts: Bool
    public var disableCustomGifts: Bool = false
    public var showGiftIds: Bool = false
    public var searchInGifts: Bool = false
    // Where "Seconds in messages" applies (`TimestampSecondsPlace`): bubbles, chat list rows, last
    // seen, and everything else. Last seen stays relative ("5 minutes ago") unless asked for.
    public var secondsInBubbles: Bool = true
    public var secondsInChatList: Bool = true
    public var secondsInLastSeen: Bool = false
    public var secondsInOtherPlaces: Bool = true
    // Voice origin is opt-in; explicitly saved preferences survive changes to the defaults.
    public var showVoiceOrigin: Bool = false
    public var voiceOriginTargetId: String = ""
    public var roundVideoOriginTargetId: String = ""
    // Preserve the gallery's existing DC/client footer by default.
    public var showMediaOrigin: Bool = true

    // Outgoing JPEG origin: an empty id keeps encoder defaults, "unknown" randomizes
    // the header for each image, and other supported ids select a known client signature.
    public var mediaOriginTargetId: String = ""

    // "Post as channel by default": remember the peer last chosen in a chat's send-as menu and
    // preselect it in every other chat that allows posting as it. The id is stored only while the
    // toggle is on, and selecting your own account clears it — the memory is simply the last choice.
    public var rememberSendAsPeer: Bool = false
    public var defaultSendAsPeerId: Int64?
    // Gifts "Embed": offer the raw server description of a gift in its menu, read in the schema
    // viewer. Off by default — it is a debugging window, not part of looking at a gift.
    public var giftEmbed: Bool = false
    // Gifts "Gift cart": add resale gifts to a temporary marketplace cart and purchase them in a
    // single flow. The cart itself is intentionally session-only because resale listings can expire.
    public var giftCart: Bool = false
    /// Estimate collectible username and number prices using the historical TON/USD rate.
    public var nftPurchaseDatePrices: Bool = false
    /// Show the GRAM price a collectible username or number was bought for beside it in profiles.
    public var nftCollectiblePrices: Bool = false
    /// The currency of those prices: GRAM, or USD (at the purchase date when "Prices at Purchase Date" is on).
    public var nftCollectiblePricesCurrency: PatchgramCollectiblePriceCurrency = .gram
    /// Whether the bulk gift manager gets its button beside the gifts filter. Disabled by default.
    public var giftManager: Bool = false
    /// Show the upgraded gift straight away instead of spinning through sample models, backdrops and
    /// symbols first. The roll is the whole ceremony of an upgrade for some people and pure delay for
    /// others, so it is a switch rather than a judgement.
    public var skipGiftUpgradeRolling: Bool = false
    // Gifts "Confirm actions with 2FA": require device-owner authentication before financial or
    // irreversible gift operations, falling back to Telegram Two-Step Verification when unavailable.
    public var confirmGiftActionsWithTwoStep: Bool = false
    public var giftTwoStepScopes: PatchgramGiftTwoStepScope = .all
    // Which credential the confirmation prompt asks for. Defaults to the account's Two-Step
    // Verification password; the user can switch to biometrics or a local gift-only passcode.
    public var giftTwoStepMethod: PatchgramGiftGuardMethod = .twoStep
    // Accounts hidden from the stock Telegram account switcher (Settings + tab bar). Stored as the
    // AccountRecordId int64 values. They stay reachable via Patchgram → Manage list account.
    public var hiddenAccountIds: [Int64]
    public var hiddenAccountsMode: PatchgramHiddenAccountsMode = .full
    // Selected categories are retained while the master switch is off.
    public var disableAllPaidVisuals: Bool = false
    public var paidVisualsSelection: Int32 {
        return (self.disablePaidVisualsPremium ? 1 : 0)
            | (self.disablePaidVisualsBusiness ? 2 : 0)
            | (self.disablePaidVisualsStars ? 4 : 0)
            | (self.disablePaidVisualsGifts ? 8 : 0)
            | (self.disablePaidVisualsRating ? 16 : 0)
            | (self.hideCustomVerification ? 32 : 0)
            | (self.disablePaidVisualsMoney ? 64 : 0)
    }

    public mutating func normalizePaidVisuals() {
        if self.paidVisualsSelection == 0 {
            self.disableAllPaidVisuals = false
        }
    }

    public func withUpdatedPaidVisualsSelection(_ mask: Int32) -> PatchgramSettings {
        var settings = self
        settings.disablePaidVisualsPremium = mask & 1 != 0
        settings.disablePaidVisualsBusiness = mask & 2 != 0
        settings.disablePaidVisualsStars = mask & 4 != 0
        settings.disablePaidVisualsGifts = mask & 8 != 0
        settings.disablePaidVisualsRating = mask & 16 != 0
        settings.hideCustomVerification = mask & 32 != 0
        settings.disablePaidVisualsMoney = mask & 64 != 0
        settings.normalizePaidVisuals()
        return settings
    }

    public var disablePaidVisualsPremium: Bool
    public var disablePaidVisualsBusiness: Bool
    public var disablePaidVisualsStars: Bool
    public var disablePaidVisualsGifts: Bool
    public var disablePaidVisualsRating: Bool
    public var disablePaidVisualsMoney: Bool = false
    public var moneyAppearanceByAccount: [String: PatchgramMoneyAppearance] = [:]
    public var hideAIButtons: Bool
    public var hideCustomVerification: Bool
    // Appearance switch that restores ordinary file handling for .session attachments.
    public var hideSessionFileFeatures: Bool = false
    // "Telegram Codes". Both on by default: a login code is enough to take the account, so the
    // protected state is the one a user who has never opened this screen should be in.
    // loginCodeSpoiler covers the code in the chat and in in-app notifications; captureProtection
    // keeps the chat with the service account out of screenshots and screen recordings.
    public var loginCodeSpoiler: Bool = true
    public var loginCodeCaptureProtection: Bool = true
    public var walletSecretCaptureProtection: Bool = true
    // "Messages — Other": send photos at the larger of the two upload sizes, without having to
    // reach for the HD switch in the picker each time.
    public var sendMediaInHighQuality: Bool = true
    // "Messages — Other": offer "Shot" — rendering selected messages to a shareable image — in the
    // selection panel and the message context menu.
    public var shot: Bool = true
    // "Messages — Shot": what a shot shows and which of those switches its sheet offers.
    public var shotSettings: PatchgramShotSettings = PatchgramShotSettings()
    /// Messages → Read Actions (`PatchgramReadActionsSettings`).
    public var readActions: PatchgramReadActionsSettings = PatchgramReadActionsSettings()
    /// Appearance → Chats & Channels → Multipanel (`PatchgramMultipanelSettings`). Not a profile field.
    public var multipanel: PatchgramMultipanelSettings = PatchgramMultipanelSettings()
    // "Stories — Story Poster": offer slicing one photo into a 3xN grid of pinned stories that
    // tile into a single seamless image on the profile Posts grid. Entry point is the long-press
    // menu of the profile "+" (post story) button.
    public var storyPoster: Bool = true
    // "Stickers and emoji size — Show timestamp": the time bubble drawn over a sticker or a large
    // emoji. On by default, which is what Telegram does.
    public var addCaptionForSticker: Bool = false
    // "Stickers & Emojis — Download Stickers": offer Download in sticker, emoji and pack menus. Off by
    // default; with it off no menu shows the item.
    public var stickerDownloads: Bool = false
    // Downloader: links to the other sites the Cobalt instance supports (YouTube, Instagram, VK, …)
    // are downloaded too. Off by default: a link to such a site is an ordinary thing to share.
    public var linkDownloadOtherSites: Bool = false
    // Downloader quality: -1 = Auto (the best that stays under 200 MB), 0 = the best Cobalt offers,
    // otherwise the video height in pixels.
    public var linkDownloadVideoQuality: Int32 = -1
    // Downloader sound: 0 = video with sound, 1 = audio only, 2 = video without sound.
    public var linkDownloadMode: Int32 = 0
    // Downloader audio format: 0 = as the site serves it, 1 = MP3, 2 = Opus, 3 = OGG, 4 = WAV.
    public var linkDownloadAudioFormat: Int32 = 0
    // Other sites' own caption switches: a rich message with buttons, and the link to the original.
    public var linkDownloadRichMessage: Bool = true
    public var linkDownloadSourceLink: Bool = true
    public var stickerTimestamp: Bool = true
    // "Round & voice messages — Custom pitch": shift the pitch of a recorded voice message or
    // round video. Same -10...10 scale as the call pitch, but a separate setting: one is what the
    // other side hears live, the other is baked into a file that stays.
    public var customVoicePitchEnabled: Bool = false
    public var voicePitch: Int32 = 0
    /// Autotune is independent of custom pitch: key C...B, scale major/minor/chromatic.
    public var voiceAutoTuneEnabled: Bool = false
    public var voiceAutoTuneKey: Int32 = 0
    public var voiceAutoTuneScale: Int32 = 0
    public var voiceAutoTuneStrength: Int32 = 100
    // "Messages — Other": in the context menu of a forwarded message, show the date it was
    // originally written rather than only the date of the forward.
    public var forwardedOriginalDate: Bool = true
    /// Show how many times a channel post was forwarded, beside its views. Off by default.
    public var showForwardCounts: Bool = false
    /// Show a post's views and forwards as the exact number instead of 6.7K.
    public var exactViewCounts: Bool = false
    /// "Always offline" ▸ "Warn before sending": ask before a send, which the server counts as
    /// activity and shows the account online for a moment. Off by default.
    public var alwaysOfflineSendWarning: Bool = false
    // "Calls — Call Confirmation": ask before placing an outgoing call, so a mistap on the call
    // button does not ring the other side. Off by default.
    public var callConfirmation: Bool = false
    public var showTabNames: Bool = PatchgramSettings.defaultShowTabNames
    public var wideTabBar: Bool = true
    // "Show News Tab": the News feed's tab, shown whether or not the server offers the feed. On by default.
    public var showNewsTab: Bool = true
    // "Tab Bar Notifications": whether the unread badge on the Chats tab and the warning/accounts
    // badge on the Settings tab are drawn. The two stack; both off means no tab-bar badges at all.
    public var tabBarBadgeChats: Bool = true
    public var ratingDefaultView: Int32 = 0
    public var ratingShowRemaining: Bool = false
    public var tabBarBadgeSettings: Bool = true
    // Chat folders "Notifications Badge": whether the folder strip draws unread counts on its tabs.
    public var folderBadge: Bool = true
    public var newProfileDesign: Bool = false
    // Patchgram: the New Design restyle, split into the parts it is actually made of. Each is read
    // through `PatchgramProfileDesign.isEnabled(_:)`, which folds in the master switch above and the
    // Old Design override. They default to on so an install already running the restyle sees no
    // change when it gains the ability to turn pieces of it off.
    public var newDesignProfile: Bool = true
    public var newDesignProfilePosts: Bool = true
    // New Design ▸ Profile ▸ Design: which profile the Profile switch turns on.
    public var newDesignProfileStyle: PatchgramProfileStyle = .custom
    // New Design ▸ Profile ▸ Settings: the Settings tab on Telegram's new Settings screen (upstream's Settings v2).
    public var newDesignSettings: Bool = false
    public var newDesignChatNavigation: Bool = true
    public var newDesignChatAvatar: Bool = true
    public var newDesignChatTitle: Bool = true
    public var newDesignChatAttachButton: Bool = true
    public var newDesignChatContextMenu: Bool = true
    public var newDesignMessage: Bool = false
    public var newDesignChatList: Bool = true
    public var newDesignShareSheet: Bool = true
    public var newDesignShareStories: Bool = true
    public var newDesignAlerts: Bool = true
    // nil marks an installation whose former experimental Fake Glass choice is not migrated yet.
    public var newDesignTelegramGlass: Bool? = nil
    /// Follow the system glass appearance unless a manual level is selected.
    public var newDesignGlassSyncSystem: Bool = true
    /// Manual glass level, from 0 (clear) to 1 (tinted).
    public var newDesignGlassLevel: Double = 0.5
    public var recentChats = PatchgramRecentChatsSettings()
    public var foldersAtBottom: Bool = false
    public var hideAllChats: Bool = false
    public var smallerFolderSpacing: Bool = false
    public var allChatsTitle: PatchgramAllChatsTitle = .automatic
    public var openLastFolder: Bool = false
    /// Offer no reactions at all in a message's context menu -- the menu opens without the bar over
    /// it. Distinct from `hideReactions`, which is about how reactions already on a message are
    /// drawn; this one is only about being offered new ones.
    public var hideSuggestedReactions: Bool = false
    // "Telegram's suggestions": leave the message reaction bar as the server orders it rather than
    // putting the chosen (or default) reactions first.
    public var serverSuggestedReactions: Bool = false
    /// Reactions to offer first in a message's context menu, in order. A built-in reaction is its
    /// own emoji; a custom one is `custom:<fileId>`. Empty leaves the app's own order alone, and a
    /// reaction a chat does not allow is dropped rather than offered and refused.
    public var suggestReactions: [String] = []
    // Percentage used for standalone stickers and large animated emoji in chats.
    public var stickerSize: Int32 = 100
    // Translate Messages / Voice-to-Text services. The raw values are kept in the
    // shared settings record so the UI and chat components use the same selection.
    // Translation: 0 = Telegram, 1 = GTranslate, 2 = System. Transcription: 0 = Telegram, 1 = Apple.
    public var translationService: Int32 = 0
    public var quickTranslateButton: Bool = false
    public var disableChannelJoinedMessage: Bool = false
    public var disableSimilarChannels: Bool = false
    public var disableWelcomeMessage: Bool = false
    // Draw reactions inline next to the timestamp instead of as buttons under the message.
    public var hideReactions: Bool = false
    /// Drop the "someone reacted to your message" nagging: the reactions button over the
    /// scroll-to-bottom button and the chat-list badge. The reactions themselves stay on screen.
    public var hideNotificationsEnabled: Bool = false
    public var hiddenNotificationSelection: Int32 {
        return (self.hideReactionNotifications ? 1 : 0)
            | (self.hideMentionNotifications ? 2 : 0)
            | (self.hideMoneyNotifications ? 4 : 0)
    }

    public mutating func normalizeHiddenNotifications() {
        if self.hiddenNotificationSelection == 0 {
            self.hideNotificationsEnabled = false
        }
    }

    public func withUpdatedHiddenNotificationSelection(_ mask: Int32) -> PatchgramSettings {
        var settings = self
        settings.hideReactionNotifications = mask & 1 != 0
        settings.hideMentionNotifications = mask & 2 != 0
        settings.hideMoneyNotifications = mask & 4 != 0
        settings.normalizeHiddenNotifications()
        return settings
    }

    public var hideReactionNotifications: Bool = false
    /// The same for mentions and replies to me.
    public var hideMoneyNotifications: Bool = false
    public var hideMentionNotifications: Bool = false
    /// Hide link previews in chats and the composer while preserving the link text.
    public var hidePreviewLinks: Bool = false
    /// Message widgets do not run: a widget message shows a "widgets are turned off" pill instead.
    public var disableWidgets: Bool = false
    // Camera tile in the media picker grid, and whether it shows a live preview. The preview is
    // meaningless without the tile, so it is gated on it in the UI as well as here.
    public var galleryCamera: Bool = true
    public var galleryCameraPreview: Bool = true
    public var chatLinksEnabled: Bool = false
    public var compactChatList: Bool = false
    // Pins past the server's pinned-chats limit are kept on this device (PatchgramLocalPinnedChats).
    public var unlimitedPinnedChats: Bool = true
    public var chatListSwipeOptions: Bool = true
    public var swipeToDeleteChat: Bool = true
    public var doubleTapReactions: Bool = true
    /// A quick triple tap on a message sets `tripleTapReaction` (a `PatchgramRuntime.formatSuggestedReaction`
    /// string). Off by default: while on, a double tap waits a moment for a third tap.
    public var tripleTapReactions: Bool = false
    public var tripleTapReaction: String = "❤"
    /// Use the global/theme wallpaper while retaining each peer's custom wallpaper and theme.
    public var disableCustomBackground: Bool = false
    /// Show a green online dot on the avatars of message authors who are online right now.
    public var chatAvatarOnlineIndicator: Bool = false
    /// Display the local Redo concept gift only in the current user's profile.
    public var redo3DEnabled: Bool = false
    /// Animate deleted messages and chats collapsing into a black hole.
    public var blackHoleDeletion: Bool = false
    /// iPhone Duo unfolded in landscape: keep the chat list column beside an open chat or profile (the split view).
    /// Off, an open chat or profile takes the whole screen, as on a phone.
    public var duoChatListBesideChats: Bool = true
    /// Snow falls in chats, between the wallpaper and the messages.
    public var chatSnowfall: Bool = false
    // Pulling past the end of a channel or topic opens the next unread one.
    public var pullToNextChannel: Bool = true
    public var pullToNextTopic: Bool = true
    public var transcriptionService: Int32 = 0
    public var hideTranscriptionButton: Bool = false
    // Network throughput controls. Download values: 0 = disabled, 1 = medium, 2 = maximum.
    // Upload boost is on by default (larger multipart chunks + more of them in flight) — it is
    // also what keeps Story Poster batches fast.
    public var uploadBoost: Bool = true
    public var downloadBoost: Int32 = 0

    public static var defaultSettings: PatchgramSettings {
        return PatchgramSettings(
            useOldDesign: false,
            unlimitedAccounts: true,
            alwaysOffline: false,
            disableReadMessages: false,
            readMessagesOnAction: false,
            disableWritingStatus: false,
            secondsInMessages: false,
            disableTextSpoilers: false,
            disableMediaSpoilers: false,
            hidePhone: false,
            localDrafts: false,
            roundVideoRearCamera: false,
            saveDeletedMessages: false,
            saveEditHistory: false,
            showProfileId: true,
            showDataCenter: true,
            showRegistrationDate: false,
            disableAds: false,
            disableProxySponsor: false,
            proxyMode: .noProxy,
            debugActivationClicks: 10,
            usePatchgramDebugMenu: false,
            disableTTL: false,
            enableCopyProtectedContent: false,
            fixInvisibleName: true,
            hideStories: false,
            disableSwipeToRecordStory: false,
            warnBeforeViewingStories: false,
            showRepostToStory: true,
            hideMyStoryView: false,
            enableProtectedStories: false,
            downloadTikTokFromLink: false,
            tikTokDownloadType: 0,
            instantViewForXPost: false,
            calcmulaSuggestions: false,
            recordCalls: false,
            callRecordingFormat: 0,
            autoRecordCalls: false,
            callRecordingVoiceCapture: 2,
            customCallPitchEnabled: false,
            callPitch: 0,
            wsProxyPreferCloudflare: true,
            deletedMessageOpacity: 100,
            deletedMessageIconColor: nil,
            editedMessageOpacity: 100,
            editedMessageIconColor: nil,
            ownerRankColor: nil,
            adminRankColor: nil,
            multiGiftSending: false,
            chooseGiftRecipients: false,
            showHiddenGifts: false,
            searchInGifts: false,
            hiddenAccountIds: [],
            disablePaidVisualsPremium: false,
            disablePaidVisualsBusiness: false,
            disablePaidVisualsStars: false,
            disablePaidVisualsGifts: false,
            disablePaidVisualsRating: false,
            hideAIButtons: false,
            hideCustomVerification: false,
            foldersAtBottom: false,
            hideAllChats: false,
            smallerFolderSpacing: false,
            allChatsTitle: .automatic,
            openLastFolder: false
        )
    }

    public init(
        useOldDesign: Bool,
        unlimitedAccounts: Bool,
        alwaysOffline: Bool,
        disableReadMessages: Bool,
        readMessagesOnAction: Bool,
        disableWritingStatus: Bool,
        secondsInMessages: Bool,
        disableTextSpoilers: Bool,
        disableMediaSpoilers: Bool,
        hidePhone: Bool,
        localDrafts: Bool,
        roundVideoRearCamera: Bool,
        saveDeletedMessages: Bool,
        saveEditHistory: Bool,
        showProfileId: Bool,
        showDataCenter: Bool,
        showRegistrationDate: Bool,
        disableAds: Bool,
        disableProxySponsor: Bool,
        proxyMode: PatchgramProxyMode,
        debugActivationClicks: Int32,
        usePatchgramDebugMenu: Bool,
        disableTTL: Bool,
        enableCopyProtectedContent: Bool,
        fixInvisibleName: Bool,
        hideStories: Bool,
        disableSwipeToRecordStory: Bool,
        warnBeforeViewingStories: Bool,
        showRepostToStory: Bool,
        hideMyStoryView: Bool,
        enableProtectedStories: Bool,
        downloadTikTokFromLink: Bool,
        tikTokDownloadType: Int32,
        instantViewForXPost: Bool,
        calcmulaSuggestions: Bool,
        recordCalls: Bool,
        callRecordingFormat: Int32,
        autoRecordCalls: Bool,
        callRecordingVoiceCapture: Int32,
        customCallPitchEnabled: Bool,
        callPitch: Int32,
        wsProxyPreferCloudflare: Bool,
        deletedMessageOpacity: Int32,
        deletedMessageIconColor: Int32?,
        editedMessageOpacity: Int32,
        editedMessageIconColor: Int32?,
        ownerRankColor: Int32?,
        adminRankColor: Int32?,
        multiGiftSending: Bool,
        chooseGiftRecipients: Bool,
        showHiddenGifts: Bool,
        searchInGifts: Bool,
        hiddenAccountIds: [Int64],
        disablePaidVisualsPremium: Bool,
        disablePaidVisualsBusiness: Bool,
        disablePaidVisualsStars: Bool,
        disablePaidVisualsGifts: Bool,
        disablePaidVisualsRating: Bool,
        hideAIButtons: Bool,
        hideCustomVerification: Bool,
        foldersAtBottom: Bool,
        hideAllChats: Bool,
        smallerFolderSpacing: Bool,
        allChatsTitle: PatchgramAllChatsTitle,
        openLastFolder: Bool
    ) {
        self.useOldDesign = useOldDesign
        self.unlimitedAccounts = unlimitedAccounts
        self.alwaysOffline = alwaysOffline
        self.disableReadMessages = disableReadMessages
        self.readMessagesOnAction = readMessagesOnAction
        self.disableWritingStatus = disableWritingStatus
        self.secondsInMessages = secondsInMessages
        self.disableTextSpoilers = disableTextSpoilers
        self.disableMediaSpoilers = disableMediaSpoilers
        self.hidePhone = hidePhone
        self.localDrafts = localDrafts
        self.roundVideoRearCamera = roundVideoRearCamera
        self.saveDeletedMessages = saveDeletedMessages
        self.saveEditHistory = saveEditHistory
        self.showProfileId = showProfileId
        self.showDataCenter = showDataCenter
        self.showRegistrationDate = showRegistrationDate
        self.disableAds = disableAds
        self.disableProxySponsor = disableProxySponsor
        self.proxyMode = proxyMode
        self.debugActivationClicks = debugActivationClicks
        self.usePatchgramDebugMenu = usePatchgramDebugMenu
        self.disableTTL = disableTTL
        self.enableCopyProtectedContent = enableCopyProtectedContent
        self.fixInvisibleName = fixInvisibleName
        self.hideStories = hideStories
        self.disableSwipeToRecordStory = disableSwipeToRecordStory
        self.warnBeforeViewingStories = warnBeforeViewingStories
        self.showRepostToStory = showRepostToStory
        self.hideMyStoryView = hideMyStoryView
        self.enableProtectedStories = enableProtectedStories
        self.downloadTikTokFromLink = downloadTikTokFromLink
        self.tikTokDownloadType = tikTokDownloadType
        self.instantViewForXPost = instantViewForXPost
        self.calcmulaSuggestions = calcmulaSuggestions
        self.recordCalls = recordCalls
        self.callRecordingFormat = callRecordingFormat
        self.autoRecordCalls = autoRecordCalls
        self.callRecordingVoiceCapture = callRecordingVoiceCapture
        self.customCallPitchEnabled = customCallPitchEnabled
        self.callPitch = callPitch
        self.wsProxyPreferCloudflare = wsProxyPreferCloudflare
        self.deletedMessageOpacity = deletedMessageOpacity
        self.deletedMessageIconColor = deletedMessageIconColor
        self.editedMessageOpacity = editedMessageOpacity
        self.editedMessageIconColor = editedMessageIconColor
        self.ownerRankColor = ownerRankColor
        self.adminRankColor = adminRankColor
        self.multiGiftSending = multiGiftSending
        self.chooseGiftRecipients = chooseGiftRecipients
        self.showHiddenGifts = showHiddenGifts
        self.searchInGifts = searchInGifts
        self.hiddenAccountIds = hiddenAccountIds
        self.disablePaidVisualsPremium = disablePaidVisualsPremium
        self.disablePaidVisualsBusiness = disablePaidVisualsBusiness
        self.disablePaidVisualsStars = disablePaidVisualsStars
        self.disablePaidVisualsGifts = disablePaidVisualsGifts
        self.disablePaidVisualsRating = disablePaidVisualsRating
        self.hideAIButtons = hideAIButtons
        self.hideCustomVerification = hideCustomVerification
        self.disableAllPaidVisuals = disablePaidVisualsPremium || disablePaidVisualsBusiness || disablePaidVisualsStars || disablePaidVisualsGifts || disablePaidVisualsRating || hideCustomVerification
        self.foldersAtBottom = foldersAtBottom
        self.hideAllChats = hideAllChats
        self.smallerFolderSpacing = smallerFolderSpacing
        self.allChatsTitle = allChatsTitle
        self.openLastFolder = openLastFolder
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        self.menuLanguageAutomatic = try container.decodeIfPresent(Bool.self, forKey: "menuLanguageAutomatic") ?? true
        self.hiddenSettingsRows = Set(try container.decodeIfPresent([String].self, forKey: "hiddenSettingsRows") ?? [])
        self.notificationsDisabledAccounts = Set(try container.decodeIfPresent([Int64].self, forKey: "notificationsDisabledAccounts") ?? [])
        self.hideNotificationAccountName = try container.decodeIfPresent(Bool.self, forKey: "hideNotificationAccountName") ?? false
        self.otherProfileHidePhone = try container.decodeIfPresent(Bool.self, forKey: "otherProfileHidePhone") ?? false
        self.otherProfileHideId = try container.decodeIfPresent(Bool.self, forKey: "otherProfileHideId") ?? false
        self.otherProfileHideUsernames = try container.decodeIfPresent(Bool.self, forKey: "otherProfileHideUsernames") ?? false
        self.otherProfileHidePhoneOnCapture = try container.decodeIfPresent(Bool.self, forKey: "otherProfileHidePhoneOnCapture") ?? false
        self.otherProfileHideIdOnCapture = try container.decodeIfPresent(Bool.self, forKey: "otherProfileHideIdOnCapture") ?? false
        self.otherProfileHideUsernamesOnCapture = try container.decodeIfPresent(Bool.self, forKey: "otherProfileHideUsernamesOnCapture") ?? false
        self.lowercaseInterface = try container.decodeIfPresent(Bool.self, forKey: "lowercaseInterface") ?? false
        self.showTouches = try container.decodeIfPresent(Bool.self, forKey: "showTouches") ?? false
        // Patchgram: the key was `spyCache…` before the Extended Essentials rename. Reading the old
        // spelling as a fallback is what keeps an upgrading install's settings; a new install has
        // neither key and takes the default.
        self.extendedCacheLimitMegabytes = try container.decodeIfPresent(Int32.self, forKey: "extendedCacheLimitMegabytes")
            ?? container.decodeIfPresent(Int32.self, forKey: "spyCacheLimitMegabytes")
            ?? 0
        // The single ceiling this replaced becomes the starting answer for all three.
        // Days became hours when an hour was offered as a choice; a stored day count is carried over
        // as the same span rather than as the same number.
        // The day-based keys are older than the rename and were never written under an
        // `extendedCache…` name, so they keep their original spelling — renaming history would only
        // mean writing a migration for a migration.
        let extendedCacheAutoRemoveLegacyDays = try container.decodeIfPresent(Int32.self, forKey: "spyCacheAutoRemoveDays") ?? 0
        let extendedCacheAutoRemovePrivateDays = try container.decodeIfPresent(Int32.self, forKey: "spyCacheAutoRemovePrivateDays") ?? extendedCacheAutoRemoveLegacyDays
        let extendedCacheAutoRemoveGroupDays = try container.decodeIfPresent(Int32.self, forKey: "spyCacheAutoRemoveGroupDays") ?? extendedCacheAutoRemoveLegacyDays
        let extendedCacheAutoRemoveChannelDays = try container.decodeIfPresent(Int32.self, forKey: "spyCacheAutoRemoveChannelDays") ?? extendedCacheAutoRemoveLegacyDays
        self.extendedCacheAutoRemovePrivateHours = try container.decodeIfPresent(Int32.self, forKey: "extendedCacheAutoRemovePrivateHours")
            ?? container.decodeIfPresent(Int32.self, forKey: "spyCacheAutoRemovePrivateHours")
            ?? extendedCacheAutoRemovePrivateDays * 24
        self.extendedCacheAutoRemoveGroupHours = try container.decodeIfPresent(Int32.self, forKey: "extendedCacheAutoRemoveGroupHours")
            ?? container.decodeIfPresent(Int32.self, forKey: "spyCacheAutoRemoveGroupHours")
            ?? extendedCacheAutoRemoveGroupDays * 24
        self.extendedCacheAutoRemoveChannelHours = try container.decodeIfPresent(Int32.self, forKey: "extendedCacheAutoRemoveChannelHours")
            ?? container.decodeIfPresent(Int32.self, forKey: "spyCacheAutoRemoveChannelHours")
            ?? extendedCacheAutoRemoveChannelDays * 24
        self.extendedCacheAutoRemoveExcludedKinds = Set(try container.decodeIfPresent([Int32].self, forKey: "extendedCacheAutoRemoveExcludedKinds")
            ?? container.decodeIfPresent([Int32].self, forKey: "spyCacheAutoRemoveExcludedKinds")
            ?? [])
        self.disableReadMessagesExceptions = Set(try container.decodeIfPresent([Int64].self, forKey: "disableReadMessagesExceptions") ?? [])
        self.disableWritingStatusExceptions = Set(try container.decodeIfPresent([Int64].self, forKey: "disableWritingStatusExceptions") ?? [])
        // Stored as two arrays: a dictionary keyed by a number does not survive the round trip.
        let extendedCacheExceptionPeerIds = try container.decodeIfPresent([Int64].self, forKey: "extendedCacheExceptionPeerIds")
            ?? container.decodeIfPresent([Int64].self, forKey: "spyCacheExceptionPeerIds")
            ?? []
        let extendedCacheExceptionDays = try container.decodeIfPresent([Int32].self, forKey: "extendedCacheExceptionDays")
            ?? container.decodeIfPresent([Int32].self, forKey: "spyCacheExceptionDays")
            ?? []
        var extendedCachePeerExceptions: [Int64: Int32] = [:]
        for (index, peerId) in extendedCacheExceptionPeerIds.enumerated() where index < extendedCacheExceptionDays.count {
            extendedCachePeerExceptions[peerId] = extendedCacheExceptionDays[index]
        }
        self.extendedCachePeerExceptions = extendedCachePeerExceptions
        self.otherProfileHidePhoneFull = try container.decodeIfPresent(Bool.self, forKey: "otherProfileHidePhoneFull") ?? false
        self.otherProfileHideIdFull = try container.decodeIfPresent(Bool.self, forKey: "otherProfileHideIdFull") ?? false
        self.otherProfileHideUsernamesFull = try container.decodeIfPresent(Bool.self, forKey: "otherProfileHideUsernamesFull") ?? false
        if let value = try container.decodeIfPresent(Int32.self, forKey: "menuLanguage") {
            self.menuLanguage = PatchgramMenuLanguage(rawValue: value) ?? .english
        } else {
            self.menuLanguage = .english
        }
        self.useOldDesign = try container.decodeIfPresent(Bool.self, forKey: "useOldDesign") ?? false
        // "Unlimited accounts" defaults to ON for both fresh installs and any settings
        // record written before this key existed.
        self.unlimitedAccounts = try container.decodeIfPresent(Bool.self, forKey: "unlimitedAccounts") ?? true
        self.alwaysOffline = try container.decodeIfPresent(Bool.self, forKey: "alwaysOffline") ?? false
        self.disableReadMessages = try container.decodeIfPresent(Bool.self, forKey: "disableReadMessages") ?? false
        // Sub-option of "disable read messages"; never auto-enabled with it.
        self.readMessagesOnAction = try container.decodeIfPresent(Bool.self, forKey: "readMessagesOnAction") ?? false
        self.disableWritingStatus = try container.decodeIfPresent(Bool.self, forKey: "disableWritingStatus") ?? false
        self.secondsInMessages = try container.decodeIfPresent(Bool.self, forKey: "secondsInMessages") ?? false
        self.disableTextSpoilers = try container.decodeIfPresent(Bool.self, forKey: "disableTextSpoilers") ?? false
        self.disableMediaSpoilers = try container.decodeIfPresent(Bool.self, forKey: "disableMediaSpoilers") ?? false
        self.hidePhone = try container.decodeIfPresent(Bool.self, forKey: "hidePhone") ?? false
        self.localDrafts = try container.decodeIfPresent(Bool.self, forKey: "localDrafts") ?? false
        self.sendMessagesWithDelay = try container.decodeIfPresent(Bool.self, forKey: "sendMessagesWithDelay") ?? false
        self.contextShowSelectFromUser = try container.decodeIfPresent(Bool.self, forKey: "contextShowSelectFromUser") ?? false
        self.contextShowSaveToCloud = try container.decodeIfPresent(Bool.self, forKey: "contextShowSaveToCloud") ?? true
        self.contextShowHideForwardName = try container.decodeIfPresent(Bool.self, forKey: "contextShowHideForwardName") ?? false
        self.contextShowRestrict = try container.decodeIfPresent(Bool.self, forKey: "contextShowRestrict") ?? false
        self.contextShowReport = try container.decodeIfPresent(Bool.self, forKey: "contextShowReport") ?? true
        self.contextMenuOrder = PatchgramContextMenuAction.storedOrder(try container.decodeIfPresent([String].self, forKey: "contextMenuOrder") ?? [])
        self.contextMenuHiddenActions = PatchgramContextMenuAction.hidden(try container.decodeIfPresent([String].self, forKey: "contextMenuHiddenActions") ?? [])
        self.contextShowReply = try container.decodeIfPresent(Bool.self, forKey: "contextShowReply") ?? true
        self.contextShowPin = try container.decodeIfPresent(Bool.self, forKey: "contextShowPin") ?? true
        self.contextShowSaveMedia = try container.decodeIfPresent(Bool.self, forKey: "contextShowSaveMedia") ?? true
        self.contextShowMessageReplies = try container.decodeIfPresent(Bool.self, forKey: "contextShowMessageReplies") ?? true
        self.contextShowEmbed = try container.decodeIfPresent(Bool.self, forKey: "contextShowEmbed") ?? false
        self.contextShowBurn = try container.decodeIfPresent(Bool.self, forKey: "contextShowBurn") ?? false
        self.doubleTapToEditMessages = try container.decodeIfPresent(Bool.self, forKey: "doubleTapToEditMessages") ?? false
        self.editTextWhenForwarding = try container.decodeIfPresent(Bool.self, forKey: "editTextWhenForwarding") ?? true
        self.sendInlineResultsWithoutVia = try container.decodeIfPresent(Bool.self, forKey: "sendInlineResultsWithoutVia") ?? false
        self.chatExport = try container.decodeIfPresent(Bool.self, forKey: "chatExport") ?? false
        self.openMessageMenuOnTap = try container.decodeIfPresent(Bool.self, forKey: "openMessageMenuOnTap") ?? false
        self.openVideoFilesInGallery = try container.decodeIfPresent(Bool.self, forKey: "openVideoFilesInGallery") ?? true
        self.voiceRecordingButton = try container.decodeIfPresent(Bool.self, forKey: "voiceRecordingButton") ?? true
        self.roundVideoRecordingButton = try container.decodeIfPresent(Bool.self, forKey: "roundVideoRecordingButton") ?? true
        self.confirmBeforeSendingStickers = try container.decodeIfPresent(Bool.self, forKey: "confirmBeforeSendingStickers") ?? false
        self.confirmBeforeSendingGIFs = try container.decodeIfPresent(Bool.self, forKey: "confirmBeforeSendingGIFs") ?? false
        self.confirmBeforeSendingVoiceAndRoundMessages = try container.decodeIfPresent(Bool.self, forKey: "confirmBeforeSendingVoiceAndRoundMessages") ?? false
        self.hideBlockedMessages = try container.decodeIfPresent(Bool.self, forKey: "hideBlockedMessages") ?? false
        self.giftGridMode = try container.decodeIfPresent(Bool.self, forKey: "giftGridMode") ?? false
        self.whisperMessages = try container.decodeIfPresent(Bool.self, forKey: "whisperMessages") ?? false
        self.myProfileHidePhone = try container.decodeIfPresent(Bool.self, forKey: "myProfileHidePhone") ?? false
        self.myProfileHidePhoneOnCapture = try container.decodeIfPresent(Bool.self, forKey: "myProfileHidePhoneOnCapture") ?? false
        self.myProfileHideId = try container.decodeIfPresent(Bool.self, forKey: "myProfileHideId") ?? false
        self.myProfileHideIdOnCapture = try container.decodeIfPresent(Bool.self, forKey: "myProfileHideIdOnCapture") ?? false
        self.myProfileHideUsernames = try container.decodeIfPresent(Bool.self, forKey: "myProfileHideUsernames") ?? false
        self.myProfileHideUsernamesOnCapture = try container.decodeIfPresent(Bool.self, forKey: "myProfileHideUsernamesOnCapture") ?? false
        self.hideMyProfileVisualBalance = try container.decodeIfPresent(Bool.self, forKey: "hideMyProfileVisualBalance") ?? false
        self.hideOtherProfilesVisualBalance = try container.decodeIfPresent(Bool.self, forKey: "hideOtherProfilesVisualBalance") ?? false
        self.messageDeletionEffects = try container.decodeIfPresent(Bool.self, forKey: "messageDeletionEffects") ?? true
        self.roundVideoRearCamera = try container.decodeIfPresent(Bool.self, forKey: "roundVideoRearCamera") ?? false
        self.roundVideoSelectCamera = try container.decodeIfPresent(Bool.self, forKey: "roundVideoSelectCamera") ?? false
        self.roundVideoForce60FPS = try container.decodeIfPresent(Bool.self, forKey: "roundVideoForce60FPS") ?? false
        self.roundVideoHD = try container.decodeIfPresent(Bool.self, forKey: "roundVideoHD") ?? false
        self.rememberVoicePlayback = try container.decodeIfPresent(Bool.self, forKey: "rememberVoicePlayback") ?? false
        self.roundVideoForce05Zoom = try container.decodeIfPresent(Bool.self, forKey: "roundVideoForce05Zoom") ?? false
        self.keyboardAttachButton = try container.decodeIfPresent(Bool.self, forKey: "keyboardAttachButton") ?? true
        self.keyboardCommandsButton = try container.decodeIfPresent(Bool.self, forKey: "keyboardCommandsButton") ?? true
        self.keyboardTTLButton = try container.decodeIfPresent(Bool.self, forKey: "keyboardTTLButton") ?? true
        self.keyboardEmojiButton = try container.decodeIfPresent(Bool.self, forKey: "keyboardEmojiButton") ?? true
        self.keyboardGiftButton = try container.decodeIfPresent(Bool.self, forKey: "keyboardGiftButton") ?? true
        self.keyboardAIEditorButton = try container.decodeIfPresent(Bool.self, forKey: "keyboardAIEditorButton") ?? true
        self.hideExpandInputButton = try container.decodeIfPresent(Bool.self, forKey: "hideExpandInputButton") ?? false
        self.hideSendAsButton = try container.decodeIfPresent(Bool.self, forKey: "hideSendAsButton") ?? false
        self.saveDeletedMessages = try container.decodeIfPresent(Bool.self, forKey: "saveDeletedMessages") ?? false
        self.saveDeletedFromBots = try container.decodeIfPresent(Bool.self, forKey: "saveDeletedFromBots") ?? false
        self.saveEditHistory = try container.decodeIfPresent(Bool.self, forKey: "saveEditHistory") ?? false
        self.showProfileId = try container.decodeIfPresent(Bool.self, forKey: "showProfileId") ?? true
        // Sub-option of "Show Profile ID"; defaults on (only shown while the parent is on).
        self.showDataCenter = try container.decodeIfPresent(Bool.self, forKey: "showDataCenter") ?? true
        self.showDataCenterWithId = try container.decodeIfPresent(Bool.self, forKey: "showDataCenterWithId") ?? false
        // Premium-only and off by default: every profile open costs a paid API lookup.
        self.showRegistrationDate = try container.decodeIfPresent(Bool.self, forKey: "showRegistrationDate") ?? false
        self.showMutualContact = try container.decodeIfPresent(Bool.self, forKey: "showMutualContact") ?? true
        self.showChannelJoinedDate = try container.decodeIfPresent(Bool.self, forKey: "showChannelJoinedDate") ?? false
        self.contextShowPatchgram = try container.decodeIfPresent(Bool.self, forKey: "contextShowPatchgram") ?? true
        self.contextShowSendLogs = try container.decodeIfPresent(Bool.self, forKey: "contextShowSendLogs") ?? false
        self.contextShowCopyStickerId = try container.decodeIfPresent(Bool.self, forKey: "contextShowCopyStickerId") ?? true
        self.contextShowEditSticker = try container.decodeIfPresent(Bool.self, forKey: "contextShowEditSticker") ?? true
        self.contextShowViewStickerSet = try container.decodeIfPresent(Bool.self, forKey: "contextShowViewStickerSet") ?? true
        self.contextShowAddToFavorites = try container.decodeIfPresent(Bool.self, forKey: "contextShowAddToFavorites") ?? true
        self.contextShowSaveAsNotificationSound = try container.decodeIfPresent(Bool.self, forKey: "contextShowSaveAsNotificationSound") ?? true
        self.contextShowSaveForSoundpad = try container.decodeIfPresent(Bool.self, forKey: "contextShowSaveForSoundpad") ?? true
        self.disableAds = try container.decodeIfPresent(Bool.self, forKey: "disableAds") ?? false
        self.disableProxySponsor = try container.decodeIfPresent(Bool.self, forKey: "disableProxySponsor") ?? false
        if let proxyModeValue = try container.decodeIfPresent(Int32.self, forKey: "proxyMode") {
            self.proxyMode = PatchgramProxyMode(rawValue: proxyModeValue) ?? .noProxy
        } else {
            self.proxyMode = .noProxy
        }
        // Clamp to the supported 2...10 range in case of an out-of-range stored value.
        self.debugActivationClicks = min(10, max(2, try container.decodeIfPresent(Int32.self, forKey: "debugActivationClicks") ?? 10))
        // Read the current key first, then the pre-rename one, so an existing install keeps its
        // choice; writes use the current key only.
        self.usePatchgramDebugMenu = try container.decodeIfPresent(Bool.self, forKey: "usePatchgramDebugMenu") ?? (try container.decodeIfPresent(Bool.self, forKey: "usePatchgramDebugMenu") ?? false)
        self.disableTTL = try container.decodeIfPresent(Bool.self, forKey: "disableTTL") ?? false
        self.enableCopyProtectedContent = try container.decodeIfPresent(Bool.self, forKey: "enableCopyProtectedContent") ?? false
        self.fixInvisibleName = try container.decodeIfPresent(Bool.self, forKey: "fixInvisibleName") ?? true
        self.hideStories = try container.decodeIfPresent(Bool.self, forKey: "hideStories") ?? false
        self.disableSwipeToRecordStory = try container.decodeIfPresent(Bool.self, forKey: "disableSwipeToRecordStory") ?? false
        self.warnBeforeViewingStories = try container.decodeIfPresent(Bool.self, forKey: "warnBeforeViewingStories") ?? false
        self.showRepostToStory = try container.decodeIfPresent(Bool.self, forKey: "showRepostToStory") ?? true
        self.hideMyStoryView = try container.decodeIfPresent(Bool.self, forKey: "hideMyStoryView") ?? false
        self.enableProtectedStories = try container.decodeIfPresent(Bool.self, forKey: "enableProtectedStories") ?? false
        self.downloadTikTokFromLink = try container.decodeIfPresent(Bool.self, forKey: "downloadTikTokFromLink") ?? false
        self.tikTokDownloadType = try container.decodeIfPresent(Int32.self, forKey: "tikTokDownloadType") ?? 0
        self.tikTokSourceLink = try container.decodeIfPresent(Bool.self, forKey: "tikTokSourceLink") ?? true
        self.tikTokDescription = try container.decodeIfPresent(Bool.self, forKey: "tikTokDescription") ?? true
        self.tikTokAuthor = try container.decodeIfPresent(Bool.self, forKey: "tikTokAuthor") ?? true
        self.tikTokRichMessage = try container.decodeIfPresent(Bool.self, forKey: "tikTokRichMessage") ?? true
        self.instantViewForXPost = try container.decodeIfPresent(Bool.self, forKey: "instantViewForXPost") ?? false
        self.whois = try container.decodeIfPresent(Bool.self, forKey: "whois") ?? false
        self.warnMisleadingLinks = try container.decodeIfPresent(Bool.self, forKey: "warnMisleadingLinks") ?? true
        self.calcmulaSuggestions = try container.decodeIfPresent(Bool.self, forKey: "calcmulaSuggestions") ?? false
        self.recordCalls = try container.decodeIfPresent(Bool.self, forKey: "recordCalls") ?? false
        self.callRecordingFormat = try container.decodeIfPresent(Int32.self, forKey: "callRecordingFormat") ?? 0
        self.autoRecordCalls = try container.decodeIfPresent(Bool.self, forKey: "autoRecordCalls") ?? false
        self.callRecordingVoiceCapture = try container.decodeIfPresent(Int32.self, forKey: "callRecordingVoiceCapture") ?? 2
        self.customCallPitchEnabled = try container.decodeIfPresent(Bool.self, forKey: "customCallPitchEnabled") ?? false
        self.callPitch = try container.decodeIfPresent(Int32.self, forKey: "callPitch") ?? 0
        self.callAutoTuneStrength = min(100, max(0, try container.decodeIfPresent(Int32.self, forKey: "callAutoTuneStrength") ?? 100))
        self.callAutoTuneScale = min(2, max(0, try container.decodeIfPresent(Int32.self, forKey: "callAutoTuneScale") ?? 0))
        self.callAutoTuneKey = min(11, max(0, try container.decodeIfPresent(Int32.self, forKey: "callAutoTuneKey") ?? 0))
        self.callAutoTuneEnabled = try container.decodeIfPresent(Bool.self, forKey: "callAutoTuneEnabled") ?? false
        self.notificationSoundJson = try container.decodeIfPresent(String.self, forKey: "notificationSoundJson")
        self.peerNotificationSoundsJson = try container.decodeIfPresent(String.self, forKey: "peerNotificationSoundsJson")
        self.soundpad = try container.decodeIfPresent(Bool.self, forKey: "soundpad") ?? false
        self.soundpadRouting = try container.decodeIfPresent(Int32.self, forKey: "soundpadRouting") ?? 0
        self.soundpadMonitorVolume = min(100, max(0, try container.decodeIfPresent(Int32.self, forKey: "soundpadMonitorVolume") ?? 100))
        // Prefer the Cloudflare-fronted fallback domains before Telegram's own WS endpoints; on by
        // default so a blocked network connects without first stalling on the blocked endpoints.
        self.wsProxyPreferCloudflare = try container.decodeIfPresent(Bool.self, forKey: "wsProxyPreferCloudflare") ?? true
        self.deletedMessageOpacity = min(100, max(1, try container.decodeIfPresent(Int32.self, forKey: "deletedMessageOpacity") ?? 100))
        self.deletedMessageIconColor = try container.decodeIfPresent(Int32.self, forKey: "deletedMessageIconColor")
        self.editedMessageOpacity = min(100, max(1, try container.decodeIfPresent(Int32.self, forKey: "editedMessageOpacity") ?? 100))
        self.editedMessageIconColor = try container.decodeIfPresent(Int32.self, forKey: "editedMessageIconColor")
        self.ownerRankColor = try container.decodeIfPresent(Int32.self, forKey: "ownerRankColor")
        self.adminRankColor = try container.decodeIfPresent(Int32.self, forKey: "adminRankColor")
        self.multiGiftSending = try container.decodeIfPresent(Bool.self, forKey: "multiGiftSending") ?? false
        self.chooseGiftRecipients = try container.decodeIfPresent(Bool.self, forKey: "chooseGiftRecipients") ?? false
        self.showHiddenGifts = try container.decodeIfPresent(Bool.self, forKey: "showHiddenGifts") ?? false
        self.disableCustomGifts = try container.decodeIfPresent(Bool.self, forKey: "disableCustomGifts") ?? false
        self.showGiftIds = try container.decodeIfPresent(Bool.self, forKey: "showGiftIds") ?? false
        self.searchInGifts = try container.decodeIfPresent(Bool.self, forKey: "searchInGifts") ?? false
        self.rememberSendAsPeer = try container.decodeIfPresent(Bool.self, forKey: "rememberSendAsPeer") ?? false
        self.secondsInBubbles = try container.decodeIfPresent(Bool.self, forKey: "secondsInBubbles") ?? true
        self.secondsInChatList = try container.decodeIfPresent(Bool.self, forKey: "secondsInChatList") ?? true
        self.secondsInLastSeen = try container.decodeIfPresent(Bool.self, forKey: "secondsInLastSeen") ?? false
        self.secondsInOtherPlaces = try container.decodeIfPresent(Bool.self, forKey: "secondsInOtherPlaces") ?? true
        self.showVoiceOrigin = try container.decodeIfPresent(Bool.self, forKey: "showVoiceOrigin") ?? false
        self.voiceOriginTargetId = try container.decodeIfPresent(String.self, forKey: "voiceOriginTargetId") ?? ""
        self.roundVideoOriginTargetId = try container.decodeIfPresent(String.self, forKey: "roundVideoOriginTargetId") ?? ""
        self.showMediaOrigin = try container.decodeIfPresent(Bool.self, forKey: "showMediaOrigin") ?? true
        let mediaOriginTargetId = try container.decodeIfPresent(String.self, forKey: "mediaOriginTargetId") ?? ""
        self.mediaOriginTargetId = mediaOriginTargetId == "custom" ? "unknown" : mediaOriginTargetId
        self.defaultSendAsPeerId = try container.decodeIfPresent(Int64.self, forKey: "defaultSendAsPeerId")
        self.giftEmbed = try container.decodeIfPresent(Bool.self, forKey: "giftEmbed") ?? false
        self.giftCart = try container.decodeIfPresent(Bool.self, forKey: "giftCart") ?? false
        self.nftPurchaseDatePrices = try container.decodeIfPresent(Bool.self, forKey: "nftPurchaseDatePrices") ?? false
        self.nftCollectiblePrices = try container.decodeIfPresent(Bool.self, forKey: "nftCollectiblePrices") ?? false
        self.nftCollectiblePricesCurrency = (try container.decodeIfPresent(String.self, forKey: "nftCollectiblePricesCurrency")).flatMap(PatchgramCollectiblePriceCurrency.init(rawValue:)) ?? .gram
        self.giftManager = try container.decodeIfPresent(Bool.self, forKey: "giftManager") ?? false
        self.skipGiftUpgradeRolling = try container.decodeIfPresent(Bool.self, forKey: "skipGiftUpgradeRolling") ?? false
        self.confirmGiftActionsWithTwoStep = try container.decodeIfPresent(Bool.self, forKey: "confirmGiftActionsWithTwoStep") ?? false
        self.giftTwoStepScopes = PatchgramGiftTwoStepScope(rawValue: try container.decodeIfPresent(Int32.self, forKey: "giftTwoStepScopes") ?? PatchgramGiftTwoStepScope.all.rawValue)
        self.giftTwoStepMethod = PatchgramGiftGuardMethod(rawValue: try container.decodeIfPresent(Int32.self, forKey: "giftTwoStepMethod") ?? PatchgramGiftGuardMethod.twoStep.rawValue) ?? .twoStep
        self.hiddenAccountIds = try container.decodeIfPresent([Int64].self, forKey: "hiddenAccountIds") ?? []
        self.hiddenAccountsMode = (try container.decodeIfPresent(String.self, forKey: "hiddenAccountsMode")).flatMap(PatchgramHiddenAccountsMode.init(rawValue:)) ?? .full
        self.disablePaidVisualsPremium = try container.decodeIfPresent(Bool.self, forKey: "disablePaidVisualsPremium") ?? false
        self.disablePaidVisualsBusiness = try container.decodeIfPresent(Bool.self, forKey: "disablePaidVisualsBusiness") ?? false
        self.disablePaidVisualsStars = try container.decodeIfPresent(Bool.self, forKey: "disablePaidVisualsStars") ?? false
        self.disablePaidVisualsGifts = try container.decodeIfPresent(Bool.self, forKey: "disablePaidVisualsGifts") ?? false
        self.disablePaidVisualsRating = try container.decodeIfPresent(Bool.self, forKey: "disablePaidVisualsRating") ?? false
        self.disablePaidVisualsMoney = try container.decodeIfPresent(Bool.self, forKey: "disablePaidVisualsMoney") ?? false
        // Dictionaries require allKeys, which the adapted Postbox decoder does not support.
        // Ignore build 43's unsafe object key, including already persisted values.
        if let json = try container.decodeIfPresent(String.self, forKey: "moneyAppearanceByAccountJson"), let data = json.data(using: .utf8) {
            self.moneyAppearanceByAccount = (try? JSONDecoder().decode([String: PatchgramMoneyAppearance].self, from: data)) ?? [:]
        } else {
            self.moneyAppearanceByAccount = [:]
        }
        // Legacy AI hiding is retired; AI Editor visibility has its own keyboard setting.
        self.hideAIButtons = false
        self.emojiTabFirst = try container.decodeIfPresent(Bool.self, forKey: "emojiTabFirst") ?? false
        self.standardEmojisFirst = try container.decodeIfPresent(Bool.self, forKey: "standardEmojisFirst") ?? false
        self.hideCustomVerification = try container.decodeIfPresent(Bool.self, forKey: "hideCustomVerification") ?? false
        self.disableAllPaidVisuals = try container.decodeIfPresent(Bool.self, forKey: "disableAllPaidVisuals") ?? (self.disablePaidVisualsPremium || self.disablePaidVisualsBusiness || self.disablePaidVisualsStars || self.disablePaidVisualsGifts || self.disablePaidVisualsRating || self.hideCustomVerification || self.disablePaidVisualsMoney)
        if !(self.disablePaidVisualsPremium || self.disablePaidVisualsBusiness || self.disablePaidVisualsStars || self.disablePaidVisualsGifts || self.disablePaidVisualsRating || self.hideCustomVerification || self.disablePaidVisualsMoney) {
            self.disableAllPaidVisuals = false
        }
        self.hideSessionFileFeatures = try container.decodeIfPresent(Bool.self, forKey: "hideSessionFileFeatures") ?? false
        self.loginCodeSpoiler = try container.decodeIfPresent(Bool.self, forKey: "loginCodeSpoiler") ?? true
        self.loginCodeCaptureProtection = try container.decodeIfPresent(Bool.self, forKey: "loginCodeCaptureProtection") ?? true
        self.walletSecretCaptureProtection = try container.decodeIfPresent(Bool.self, forKey: "walletSecretCaptureProtection") ?? true
        self.callConfirmation = try container.decodeIfPresent(Bool.self, forKey: "callConfirmation") ?? false
        self.forwardedOriginalDate = try container.decodeIfPresent(Bool.self, forKey: "forwardedOriginalDate") ?? true
        self.showForwardCounts = try container.decodeIfPresent(Bool.self, forKey: "showForwardCounts") ?? false
        self.exactViewCounts = try container.decodeIfPresent(Bool.self, forKey: "exactViewCounts") ?? false
        self.alwaysOfflineSendWarning = try container.decodeIfPresent(Bool.self, forKey: "alwaysOfflineSendWarning") ?? false
        self.customVoicePitchEnabled = try container.decodeIfPresent(Bool.self, forKey: "customVoicePitchEnabled") ?? false
        self.voicePitch = try container.decodeIfPresent(Int32.self, forKey: "voicePitch") ?? 0
        self.voiceAutoTuneStrength = min(100, max(0, try container.decodeIfPresent(Int32.self, forKey: "voiceAutoTuneStrength") ?? 100))
        self.voiceAutoTuneScale = min(2, max(0, try container.decodeIfPresent(Int32.self, forKey: "voiceAutoTuneScale") ?? 0))
        self.voiceAutoTuneKey = min(11, max(0, try container.decodeIfPresent(Int32.self, forKey: "voiceAutoTuneKey") ?? 0))
        self.voiceAutoTuneEnabled = try container.decodeIfPresent(Bool.self, forKey: "voiceAutoTuneEnabled") ?? false
        self.sendMediaInHighQuality = try container.decodeIfPresent(Bool.self, forKey: "sendMediaInHighQuality") ?? true
        self.shot = try container.decodeIfPresent(Bool.self, forKey: "shot") ?? true
        self.shotSettings = (try? container.decodeIfPresent(PatchgramShotSettings.self, forKey: "shotSettings")) ?? PatchgramShotSettings()
        self.readActions = (try? container.decodeIfPresent(PatchgramReadActionsSettings.self, forKey: "readActions")) ?? PatchgramReadActionsSettings()
        self.multipanel = (try? container.decodeIfPresent(PatchgramMultipanelSettings.self, forKey: "multipanel")) ?? PatchgramMultipanelSettings()
        self.storyPoster = try container.decodeIfPresent(Bool.self, forKey: "storyPoster") ?? true
        self.addCaptionForSticker = try container.decodeIfPresent(Bool.self, forKey: "addCaptionForSticker") ?? false
        self.stickerDownloads = try container.decodeIfPresent(Bool.self, forKey: "stickerDownloads") ?? false
        self.linkDownloadOtherSites = try container.decodeIfPresent(Bool.self, forKey: "linkDownloadOtherSites") ?? false
        self.linkDownloadVideoQuality = try container.decodeIfPresent(Int32.self, forKey: "linkDownloadVideoQuality") ?? -1
        self.linkDownloadMode = try container.decodeIfPresent(Int32.self, forKey: "linkDownloadMode") ?? 0
        self.linkDownloadAudioFormat = try container.decodeIfPresent(Int32.self, forKey: "linkDownloadAudioFormat") ?? 0
        self.linkDownloadRichMessage = try container.decodeIfPresent(Bool.self, forKey: "linkDownloadRichMessage") ?? true
        self.linkDownloadSourceLink = try container.decodeIfPresent(Bool.self, forKey: "linkDownloadSourceLink") ?? true
        self.stickerTimestamp = try container.decodeIfPresent(Bool.self, forKey: "stickerTimestamp") ?? true
        self.showTabNames = try container.decodeIfPresent(Bool.self, forKey: "showTabNames") ?? PatchgramSettings.defaultShowTabNames
        self.wideTabBar = try container.decodeIfPresent(Bool.self, forKey: "wideTabBar") ?? true
        // Stored as "showFeedTab" by the build that named it Show Feed Tab.
        self.showNewsTab = try container.decodeIfPresent(Bool.self, forKey: "showNewsTab") ?? container.decodeIfPresent(Bool.self, forKey: "showFeedTab") ?? true
        self.tabBarBadgeChats = try container.decodeIfPresent(Bool.self, forKey: "tabBarBadgeChats") ?? true
        self.ratingDefaultView = (try container.decodeIfPresent(Int32.self, forKey: "ratingDefaultView")) == 1 ? 1 : 0
        self.ratingShowRemaining = try container.decodeIfPresent(Bool.self, forKey: "ratingShowRemaining") ?? false
        self.tabBarBadgeSettings = try container.decodeIfPresent(Bool.self, forKey: "tabBarBadgeSettings") ?? true
        self.folderBadge = try container.decodeIfPresent(Bool.self, forKey: "folderBadge") ?? true
        self.newProfileDesign = try container.decodeIfPresent(Bool.self, forKey: "newProfileDesign") ?? false
        self.newDesignProfile = try container.decodeIfPresent(Bool.self, forKey: "newDesignProfile") ?? true
        self.newDesignProfilePosts = try container.decodeIfPresent(Bool.self, forKey: "newDesignProfilePosts") ?? true
        self.newDesignProfileStyle = (try container.decodeIfPresent(String.self, forKey: "newDesignProfileStyle")).flatMap(PatchgramProfileStyle.init(rawValue:)) ?? .custom
        self.newDesignSettings = try container.decodeIfPresent(Bool.self, forKey: "newDesignSettings") ?? false
        self.newDesignChatNavigation = try container.decodeIfPresent(Bool.self, forKey: "newDesignChatNavigation") ?? true
        self.newDesignChatAvatar = try container.decodeIfPresent(Bool.self, forKey: "newDesignChatAvatar") ?? true
        self.newDesignChatTitle = try container.decodeIfPresent(Bool.self, forKey: "newDesignChatTitle") ?? true
        self.newDesignChatAttachButton = try container.decodeIfPresent(Bool.self, forKey: "newDesignChatAttachButton") ?? true
        self.newDesignChatContextMenu = try container.decodeIfPresent(Bool.self, forKey: "newDesignChatContextMenu") ?? true
        self.newDesignMessage = try container.decodeIfPresent(Bool.self, forKey: "newDesignMessage") ?? false
        self.newDesignChatList = try container.decodeIfPresent(Bool.self, forKey: "newDesignChatList") ?? true
        self.newDesignShareSheet = try container.decodeIfPresent(Bool.self, forKey: "newDesignShareSheet") ?? true
        self.newDesignShareStories = try container.decodeIfPresent(Bool.self, forKey: "newDesignShareStories") ?? true
        self.newDesignAlerts = try container.decodeIfPresent(Bool.self, forKey: "newDesignAlerts") ?? true
        self.newDesignTelegramGlass = try container.decodeIfPresent(Bool.self, forKey: "newDesignTelegramGlass")
        self.newDesignGlassSyncSystem = try container.decodeIfPresent(Bool.self, forKey: "newDesignGlassSyncSystem") ?? true
        let glassLevel = try container.decodeIfPresent(Double.self, forKey: "newDesignGlassLevel") ?? 0.5
        self.newDesignGlassLevel = glassLevel.isFinite ? min(1.0, max(0.0, glassLevel)) : 0.5
        self.recentChats = try container.decodeIfPresent(PatchgramRecentChatsSettings.self, forKey: "recentChats") ?? PatchgramRecentChatsSettings()
        self.foldersAtBottom = try container.decodeIfPresent(Bool.self, forKey: "foldersAtBottom") ?? false
        self.hideAllChats = try container.decodeIfPresent(Bool.self, forKey: "hideAllChats") ?? false
        self.smallerFolderSpacing = try container.decodeIfPresent(Bool.self, forKey: "smallerFolderSpacing") ?? false
        if let value = try container.decodeIfPresent(Int32.self, forKey: "allChatsTitle") {
            self.allChatsTitle = PatchgramAllChatsTitle(rawValue: value) ?? .automatic
        } else {
            self.allChatsTitle = .automatic
        }
        self.openLastFolder = try container.decodeIfPresent(Bool.self, forKey: "openLastFolder") ?? false
        self.hideSuggestedReactions = try container.decodeIfPresent(Bool.self, forKey: "hideSuggestedReactions") ?? false
        self.serverSuggestedReactions = try container.decodeIfPresent(Bool.self, forKey: "serverSuggestedReactions") ?? false
        self.suggestReactions = try container.decodeIfPresent([String].self, forKey: "suggestReactions") ?? []
        self.stickerSize = min(100, max(0, try container.decodeIfPresent(Int32.self, forKey: "stickerSize") ?? 100))
        self.translationService = try container.decodeIfPresent(Int32.self, forKey: "translationService") ?? 0
        self.quickTranslateButton = try container.decodeIfPresent(Bool.self, forKey: "quickTranslateButton") ?? false
        self.disableChannelJoinedMessage = try container.decodeIfPresent(Bool.self, forKey: "disableChannelJoinedMessage") ?? false
        self.disableSimilarChannels = try container.decodeIfPresent(Bool.self, forKey: "disableSimilarChannels") ?? false
        self.disableWelcomeMessage = try container.decodeIfPresent(Bool.self, forKey: "disableWelcomeMessage") ?? false
        self.hideReactions = try container.decodeIfPresent(Bool.self, forKey: "hideReactions") ?? false
        let hiddenReactions = try container.decodeIfPresent(Bool.self, forKey: "hideReactionNotifications") ?? false
        let hiddenMentions = try container.decodeIfPresent(Bool.self, forKey: "hideMentionNotifications") ?? false
        let hiddenMoney = try container.decodeIfPresent(Bool.self, forKey: "hideMoneyNotifications") ?? false
        self.hideReactionNotifications = hiddenReactions
        self.hideMentionNotifications = hiddenMentions
        self.hideMoneyNotifications = hiddenMoney
        let hasHiddenNotifications = hiddenReactions || hiddenMentions || hiddenMoney
        self.hideNotificationsEnabled = (try container.decodeIfPresent(Bool.self, forKey: "hideNotificationsEnabled") ?? hasHiddenNotifications) && hasHiddenNotifications
        self.hidePreviewLinks = try container.decodeIfPresent(Bool.self, forKey: "hidePreviewLinks") ?? false
        self.disableWidgets = try container.decodeIfPresent(Bool.self, forKey: "disableWidgets") ?? false
        self.galleryCamera = try container.decodeIfPresent(Bool.self, forKey: "galleryCamera") ?? true
        self.galleryCameraPreview = try container.decodeIfPresent(Bool.self, forKey: "galleryCameraPreview") ?? true
        self.chatLinksEnabled = try container.decodeIfPresent(Bool.self, forKey: "chatLinksEnabled") ?? false
        self.compactChatList = try container.decodeIfPresent(Bool.self, forKey: "compactChatList") ?? false
        self.unlimitedPinnedChats = try container.decodeIfPresent(Bool.self, forKey: "unlimitedPinnedChats") ?? true
        self.chatListSwipeOptions = try container.decodeIfPresent(Bool.self, forKey: "chatListSwipeOptions") ?? true
        self.swipeToDeleteChat = try container.decodeIfPresent(Bool.self, forKey: "swipeToDeleteChat") ?? true
        self.doubleTapReactions = try container.decodeIfPresent(Bool.self, forKey: "doubleTapReactions") ?? true
        self.tripleTapReactions = try container.decodeIfPresent(Bool.self, forKey: "tripleTapReactions") ?? false
        self.tripleTapReaction = try container.decodeIfPresent(String.self, forKey: "tripleTapReaction") ?? "❤"
        self.disableCustomBackground = try container.decodeIfPresent(Bool.self, forKey: "disableCustomBackground") ?? false
        self.chatAvatarOnlineIndicator = try container.decodeIfPresent(Bool.self, forKey: "chatAvatarOnlineIndicator") ?? false
        self.redo3DEnabled = try container.decodeIfPresent(Bool.self, forKey: "redo3DEnabled") ?? false
        self.blackHoleDeletion = try container.decodeIfPresent(Bool.self, forKey: "blackHoleDeletion") ?? false
        self.duoChatListBesideChats = try container.decodeIfPresent(Bool.self, forKey: "duoChatListBesideChats") ?? true
        self.chatSnowfall = try container.decodeIfPresent(Bool.self, forKey: "chatSnowfall") ?? false
        self.pullToNextChannel = try container.decodeIfPresent(Bool.self, forKey: "pullToNextChannel") ?? true
        self.pullToNextTopic = try container.decodeIfPresent(Bool.self, forKey: "pullToNextTopic") ?? true
        self.hideTranscriptionButton = try container.decodeIfPresent(Bool.self, forKey: "hideTranscriptionButton") ?? false
        self.transcriptionService = try container.decodeIfPresent(Int32.self, forKey: "transcriptionService") ?? 0
        self.uploadBoost = try container.decodeIfPresent(Bool.self, forKey: "uploadBoost") ?? true
        self.downloadBoost = min(2, max(0, try container.decodeIfPresent(Int32.self, forKey: "downloadBoost") ?? 0))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode(self.menuLanguage.rawValue, forKey: "menuLanguage")
        try container.encode(self.menuLanguageAutomatic, forKey: "menuLanguageAutomatic")
        try container.encode(Array(self.hiddenSettingsRows).sorted(), forKey: "hiddenSettingsRows")
        try container.encode(self.hideNotificationAccountName, forKey: "hideNotificationAccountName")
        try container.encode(Array(self.notificationsDisabledAccounts).sorted(), forKey: "notificationsDisabledAccounts")
        try container.encode(self.otherProfileHidePhone, forKey: "otherProfileHidePhone")
        try container.encode(self.otherProfileHideId, forKey: "otherProfileHideId")
        try container.encode(self.otherProfileHideUsernames, forKey: "otherProfileHideUsernames")
        try container.encode(self.otherProfileHidePhoneOnCapture, forKey: "otherProfileHidePhoneOnCapture")
        try container.encode(self.otherProfileHideIdOnCapture, forKey: "otherProfileHideIdOnCapture")
        try container.encode(self.otherProfileHideUsernamesOnCapture, forKey: "otherProfileHideUsernamesOnCapture")
        try container.encode(self.lowercaseInterface, forKey: "lowercaseInterface")
        try container.encode(self.showTouches, forKey: "showTouches")
        try container.encode(self.extendedCacheLimitMegabytes, forKey: "extendedCacheLimitMegabytes")
        try container.encode(self.extendedCacheAutoRemovePrivateHours, forKey: "extendedCacheAutoRemovePrivateHours")
        try container.encode(self.extendedCacheAutoRemoveGroupHours, forKey: "extendedCacheAutoRemoveGroupHours")
        try container.encode(self.extendedCacheAutoRemoveChannelHours, forKey: "extendedCacheAutoRemoveChannelHours")
        try container.encode(Array(self.extendedCacheAutoRemoveExcludedKinds).sorted(), forKey: "extendedCacheAutoRemoveExcludedKinds")
        try container.encode(Array(self.disableReadMessagesExceptions).sorted(), forKey: "disableReadMessagesExceptions")
        try container.encode(Array(self.disableWritingStatusExceptions).sorted(), forKey: "disableWritingStatusExceptions")
        let extendedCacheExceptionPeerIds = self.extendedCachePeerExceptions.keys.sorted()
        try container.encode(extendedCacheExceptionPeerIds, forKey: "extendedCacheExceptionPeerIds")
        try container.encode(extendedCacheExceptionPeerIds.map { self.extendedCachePeerExceptions[$0] ?? 0 }, forKey: "extendedCacheExceptionDays")
        try container.encode(self.otherProfileHidePhoneFull, forKey: "otherProfileHidePhoneFull")
        try container.encode(self.otherProfileHideIdFull, forKey: "otherProfileHideIdFull")
        try container.encode(self.otherProfileHideUsernamesFull, forKey: "otherProfileHideUsernamesFull")
        try container.encode(self.useOldDesign, forKey: "useOldDesign")
        try container.encode(self.unlimitedAccounts, forKey: "unlimitedAccounts")
        try container.encode(self.alwaysOffline, forKey: "alwaysOffline")
        try container.encode(self.disableReadMessages, forKey: "disableReadMessages")
        try container.encode(self.readMessagesOnAction, forKey: "readMessagesOnAction")
        try container.encode(self.disableWritingStatus, forKey: "disableWritingStatus")
        try container.encode(self.secondsInMessages, forKey: "secondsInMessages")
        try container.encode(self.disableTextSpoilers, forKey: "disableTextSpoilers")
        try container.encode(self.disableMediaSpoilers, forKey: "disableMediaSpoilers")
        try container.encode(self.hidePhone, forKey: "hidePhone")
        try container.encode(self.localDrafts, forKey: "localDrafts")
        try container.encode(self.sendMessagesWithDelay, forKey: "sendMessagesWithDelay")
        try container.encode(self.contextShowSelectFromUser, forKey: "contextShowSelectFromUser")
        try container.encode(self.contextShowSaveToCloud, forKey: "contextShowSaveToCloud")
        try container.encode(self.contextShowHideForwardName, forKey: "contextShowHideForwardName")
        try container.encode(self.contextShowRestrict, forKey: "contextShowRestrict")
        try container.encode(self.contextShowReport, forKey: "contextShowReport")
        try container.encode(PatchgramContextMenuAction.storedOrder(self.contextMenuOrder), forKey: "contextMenuOrder")
        try container.encode(PatchgramContextMenuAction.hidden(self.contextMenuHiddenActions), forKey: "contextMenuHiddenActions")
        try container.encode(self.contextShowReply, forKey: "contextShowReply")
        try container.encode(self.contextShowPin, forKey: "contextShowPin")
        try container.encode(self.contextShowSaveMedia, forKey: "contextShowSaveMedia")
        try container.encode(self.contextShowMessageReplies, forKey: "contextShowMessageReplies")
        try container.encode(self.contextShowEmbed, forKey: "contextShowEmbed")
        try container.encode(self.contextShowBurn, forKey: "contextShowBurn")
        try container.encode(self.doubleTapToEditMessages, forKey: "doubleTapToEditMessages")
        try container.encode(self.editTextWhenForwarding, forKey: "editTextWhenForwarding")
        try container.encode(self.sendInlineResultsWithoutVia, forKey: "sendInlineResultsWithoutVia")
        try container.encode(self.chatExport, forKey: "chatExport")
        try container.encode(self.openMessageMenuOnTap, forKey: "openMessageMenuOnTap")
        try container.encode(self.openVideoFilesInGallery, forKey: "openVideoFilesInGallery")
        try container.encode(self.voiceRecordingButton, forKey: "voiceRecordingButton")
        try container.encode(self.roundVideoRecordingButton, forKey: "roundVideoRecordingButton")
        try container.encode(self.confirmBeforeSendingStickers, forKey: "confirmBeforeSendingStickers")
        try container.encode(self.confirmBeforeSendingGIFs, forKey: "confirmBeforeSendingGIFs")
        try container.encode(self.confirmBeforeSendingVoiceAndRoundMessages, forKey: "confirmBeforeSendingVoiceAndRoundMessages")
        try container.encode(self.hideBlockedMessages, forKey: "hideBlockedMessages")
        try container.encode(self.giftGridMode, forKey: "giftGridMode")
        try container.encode(self.whisperMessages, forKey: "whisperMessages")
        try container.encode(self.myProfileHidePhone, forKey: "myProfileHidePhone")
        try container.encode(self.myProfileHidePhoneOnCapture, forKey: "myProfileHidePhoneOnCapture")
        try container.encode(self.myProfileHideId, forKey: "myProfileHideId")
        try container.encode(self.myProfileHideIdOnCapture, forKey: "myProfileHideIdOnCapture")
        try container.encode(self.myProfileHideUsernames, forKey: "myProfileHideUsernames")
        try container.encode(self.myProfileHideUsernamesOnCapture, forKey: "myProfileHideUsernamesOnCapture")
        try container.encode(self.hideMyProfileVisualBalance, forKey: "hideMyProfileVisualBalance")
        try container.encode(self.hideOtherProfilesVisualBalance, forKey: "hideOtherProfilesVisualBalance")
        try container.encode(self.messageDeletionEffects, forKey: "messageDeletionEffects")
        try container.encode(self.roundVideoRearCamera, forKey: "roundVideoRearCamera")
        try container.encode(self.roundVideoSelectCamera, forKey: "roundVideoSelectCamera")
        try container.encode(self.roundVideoForce60FPS, forKey: "roundVideoForce60FPS")
        try container.encode(self.roundVideoHD, forKey: "roundVideoHD")
        try container.encode(self.rememberVoicePlayback, forKey: "rememberVoicePlayback")
        try container.encode(self.roundVideoForce05Zoom, forKey: "roundVideoForce05Zoom")
        try container.encode(self.keyboardAttachButton, forKey: "keyboardAttachButton")
        try container.encode(self.keyboardCommandsButton, forKey: "keyboardCommandsButton")
        try container.encode(self.keyboardTTLButton, forKey: "keyboardTTLButton")
        try container.encode(self.keyboardEmojiButton, forKey: "keyboardEmojiButton")
        try container.encode(self.keyboardGiftButton, forKey: "keyboardGiftButton")
        try container.encode(self.keyboardAIEditorButton, forKey: "keyboardAIEditorButton")
        try container.encode(self.hideExpandInputButton, forKey: "hideExpandInputButton")
        try container.encode(self.hideSendAsButton, forKey: "hideSendAsButton")
        try container.encode(self.saveDeletedMessages, forKey: "saveDeletedMessages")
        try container.encode(self.saveDeletedFromBots, forKey: "saveDeletedFromBots")
        try container.encode(self.saveEditHistory, forKey: "saveEditHistory")
        try container.encode(self.showProfileId, forKey: "showProfileId")
        try container.encode(self.showDataCenter, forKey: "showDataCenter")
        try container.encode(self.showDataCenterWithId, forKey: "showDataCenterWithId")
        try container.encode(self.showRegistrationDate, forKey: "showRegistrationDate")
        try container.encode(self.showMutualContact, forKey: "showMutualContact")
        try container.encode(self.showChannelJoinedDate, forKey: "showChannelJoinedDate")
        try container.encode(self.contextShowPatchgram, forKey: "contextShowPatchgram")
        try container.encode(self.contextShowSendLogs, forKey: "contextShowSendLogs")
        try container.encode(self.contextShowCopyStickerId, forKey: "contextShowCopyStickerId")
        try container.encode(self.contextShowEditSticker, forKey: "contextShowEditSticker")
        try container.encode(self.contextShowViewStickerSet, forKey: "contextShowViewStickerSet")
        try container.encode(self.contextShowAddToFavorites, forKey: "contextShowAddToFavorites")
        try container.encode(self.contextShowSaveAsNotificationSound, forKey: "contextShowSaveAsNotificationSound")
        try container.encode(self.contextShowSaveForSoundpad, forKey: "contextShowSaveForSoundpad")
        try container.encode(self.disableAds, forKey: "disableAds")
        try container.encode(self.disableProxySponsor, forKey: "disableProxySponsor")
        try container.encode(self.proxyMode.rawValue, forKey: "proxyMode")
        try container.encode(self.debugActivationClicks, forKey: "debugActivationClicks")
        try container.encode(self.usePatchgramDebugMenu, forKey: "usePatchgramDebugMenu")
        try container.encode(self.disableTTL, forKey: "disableTTL")
        try container.encode(self.enableCopyProtectedContent, forKey: "enableCopyProtectedContent")
        try container.encode(self.fixInvisibleName, forKey: "fixInvisibleName")
        try container.encode(self.hideStories, forKey: "hideStories")
        try container.encode(self.disableSwipeToRecordStory, forKey: "disableSwipeToRecordStory")
        try container.encode(self.warnBeforeViewingStories, forKey: "warnBeforeViewingStories")
        try container.encode(self.showRepostToStory, forKey: "showRepostToStory")
        try container.encode(self.hideMyStoryView, forKey: "hideMyStoryView")
        try container.encode(self.enableProtectedStories, forKey: "enableProtectedStories")
        try container.encode(self.downloadTikTokFromLink, forKey: "downloadTikTokFromLink")
        try container.encode(self.tikTokDownloadType, forKey: "tikTokDownloadType")
        try container.encode(self.tikTokSourceLink, forKey: "tikTokSourceLink")
        try container.encode(self.tikTokDescription, forKey: "tikTokDescription")
        try container.encode(self.tikTokAuthor, forKey: "tikTokAuthor")
        try container.encode(self.tikTokRichMessage, forKey: "tikTokRichMessage")
        try container.encode(self.instantViewForXPost, forKey: "instantViewForXPost")
        try container.encode(self.whois, forKey: "whois")
        try container.encode(self.warnMisleadingLinks, forKey: "warnMisleadingLinks")
        try container.encode(self.calcmulaSuggestions, forKey: "calcmulaSuggestions")
        try container.encode(self.recordCalls, forKey: "recordCalls")
        try container.encode(self.callRecordingFormat, forKey: "callRecordingFormat")
        try container.encode(self.autoRecordCalls, forKey: "autoRecordCalls")
        try container.encode(self.callRecordingVoiceCapture, forKey: "callRecordingVoiceCapture")
        try container.encode(self.customCallPitchEnabled, forKey: "customCallPitchEnabled")
        try container.encode(self.callPitch, forKey: "callPitch")
        try container.encode(self.callAutoTuneStrength, forKey: "callAutoTuneStrength")
        try container.encode(self.callAutoTuneScale, forKey: "callAutoTuneScale")
        try container.encode(self.callAutoTuneKey, forKey: "callAutoTuneKey")
        try container.encode(self.callAutoTuneEnabled, forKey: "callAutoTuneEnabled")
        try container.encodeIfPresent(self.notificationSoundJson, forKey: "notificationSoundJson")
        try container.encodeIfPresent(self.peerNotificationSoundsJson, forKey: "peerNotificationSoundsJson")
        try container.encode(self.soundpad, forKey: "soundpad")
        try container.encode(self.soundpadRouting, forKey: "soundpadRouting")
        try container.encode(self.soundpadMonitorVolume, forKey: "soundpadMonitorVolume")
        try container.encode(self.wsProxyPreferCloudflare, forKey: "wsProxyPreferCloudflare")
        try container.encode(self.deletedMessageOpacity, forKey: "deletedMessageOpacity")
        try container.encodeIfPresent(self.deletedMessageIconColor, forKey: "deletedMessageIconColor")
        try container.encode(self.editedMessageOpacity, forKey: "editedMessageOpacity")
        try container.encodeIfPresent(self.editedMessageIconColor, forKey: "editedMessageIconColor")
        try container.encodeIfPresent(self.ownerRankColor, forKey: "ownerRankColor")
        try container.encodeIfPresent(self.adminRankColor, forKey: "adminRankColor")
        try container.encode(self.multiGiftSending, forKey: "multiGiftSending")
        try container.encode(self.chooseGiftRecipients, forKey: "chooseGiftRecipients")
        try container.encode(self.showHiddenGifts, forKey: "showHiddenGifts")
        try container.encode(self.disableCustomGifts, forKey: "disableCustomGifts")
        try container.encode(self.showGiftIds, forKey: "showGiftIds")
        try container.encode(self.searchInGifts, forKey: "searchInGifts")
        try container.encode(self.rememberSendAsPeer, forKey: "rememberSendAsPeer")
        try container.encode(self.secondsInBubbles, forKey: "secondsInBubbles")
        try container.encode(self.secondsInChatList, forKey: "secondsInChatList")
        try container.encode(self.secondsInLastSeen, forKey: "secondsInLastSeen")
        try container.encode(self.secondsInOtherPlaces, forKey: "secondsInOtherPlaces")
        try container.encode(self.showVoiceOrigin, forKey: "showVoiceOrigin")
        try container.encode(self.voiceOriginTargetId, forKey: "voiceOriginTargetId")
        try container.encode(self.roundVideoOriginTargetId, forKey: "roundVideoOriginTargetId")
        try container.encode(self.showMediaOrigin, forKey: "showMediaOrigin")
        try container.encode(self.mediaOriginTargetId, forKey: "mediaOriginTargetId")
        try container.encodeIfPresent(self.defaultSendAsPeerId, forKey: "defaultSendAsPeerId")
        try container.encode(self.giftEmbed, forKey: "giftEmbed")
        try container.encode(self.giftCart, forKey: "giftCart")
        try container.encode(self.nftPurchaseDatePrices, forKey: "nftPurchaseDatePrices")
        try container.encode(self.nftCollectiblePrices, forKey: "nftCollectiblePrices")
        try container.encode(self.nftCollectiblePricesCurrency.rawValue, forKey: "nftCollectiblePricesCurrency")
        try container.encode(self.giftManager, forKey: "giftManager")
        try container.encode(self.skipGiftUpgradeRolling, forKey: "skipGiftUpgradeRolling")
        try container.encode(self.confirmGiftActionsWithTwoStep, forKey: "confirmGiftActionsWithTwoStep")
        try container.encode(self.giftTwoStepScopes.rawValue, forKey: "giftTwoStepScopes")
        try container.encode(self.giftTwoStepMethod.rawValue, forKey: "giftTwoStepMethod")
        try container.encode(self.hiddenAccountIds, forKey: "hiddenAccountIds")
        try container.encode(self.hiddenAccountsMode.rawValue, forKey: "hiddenAccountsMode")
        try container.encode(self.disableAllPaidVisuals, forKey: "disableAllPaidVisuals")
        try container.encode(self.disablePaidVisualsPremium, forKey: "disablePaidVisualsPremium")
        try container.encode(self.disablePaidVisualsBusiness, forKey: "disablePaidVisualsBusiness")
        try container.encode(self.disablePaidVisualsStars, forKey: "disablePaidVisualsStars")
        try container.encode(self.disablePaidVisualsGifts, forKey: "disablePaidVisualsGifts")
        try container.encode(self.disablePaidVisualsRating, forKey: "disablePaidVisualsRating")
        try container.encode(self.disablePaidVisualsMoney, forKey: "disablePaidVisualsMoney")
        let moneyAppearanceData = try JSONEncoder().encode(self.moneyAppearanceByAccount)
        try container.encode(String(decoding: moneyAppearanceData, as: UTF8.self), forKey: "moneyAppearanceByAccountJson")
        try container.encode(self.hideAIButtons, forKey: "hideAIButtons")
        try container.encode(self.emojiTabFirst, forKey: "emojiTabFirst")
        try container.encode(self.standardEmojisFirst, forKey: "standardEmojisFirst")
        try container.encode(self.hideCustomVerification, forKey: "hideCustomVerification")
        try container.encode(self.hideSessionFileFeatures, forKey: "hideSessionFileFeatures")
        try container.encode(self.loginCodeSpoiler, forKey: "loginCodeSpoiler")
        try container.encode(self.loginCodeCaptureProtection, forKey: "loginCodeCaptureProtection")
        try container.encode(self.walletSecretCaptureProtection, forKey: "walletSecretCaptureProtection")
        try container.encode(self.callConfirmation, forKey: "callConfirmation")
        try container.encode(self.forwardedOriginalDate, forKey: "forwardedOriginalDate")
        try container.encode(self.showForwardCounts, forKey: "showForwardCounts")
        try container.encode(self.exactViewCounts, forKey: "exactViewCounts")
        try container.encode(self.alwaysOfflineSendWarning, forKey: "alwaysOfflineSendWarning")
        try container.encode(self.customVoicePitchEnabled, forKey: "customVoicePitchEnabled")
        try container.encode(self.voicePitch, forKey: "voicePitch")
        try container.encode(self.voiceAutoTuneStrength, forKey: "voiceAutoTuneStrength")
        try container.encode(self.voiceAutoTuneScale, forKey: "voiceAutoTuneScale")
        try container.encode(self.voiceAutoTuneKey, forKey: "voiceAutoTuneKey")
        try container.encode(self.voiceAutoTuneEnabled, forKey: "voiceAutoTuneEnabled")
        try container.encode(self.sendMediaInHighQuality, forKey: "sendMediaInHighQuality")
        try container.encode(self.shot, forKey: "shot")
        try container.encode(self.shotSettings, forKey: "shotSettings")
        try container.encode(self.readActions, forKey: "readActions")
        try container.encode(self.multipanel, forKey: "multipanel")
        try container.encode(self.storyPoster, forKey: "storyPoster")
        try container.encode(self.addCaptionForSticker, forKey: "addCaptionForSticker")
        try container.encode(self.stickerDownloads, forKey: "stickerDownloads")
        try container.encode(self.linkDownloadOtherSites, forKey: "linkDownloadOtherSites")
        try container.encode(self.linkDownloadVideoQuality, forKey: "linkDownloadVideoQuality")
        try container.encode(self.linkDownloadMode, forKey: "linkDownloadMode")
        try container.encode(self.linkDownloadAudioFormat, forKey: "linkDownloadAudioFormat")
        try container.encode(self.linkDownloadRichMessage, forKey: "linkDownloadRichMessage")
        try container.encode(self.linkDownloadSourceLink, forKey: "linkDownloadSourceLink")
        try container.encode(self.stickerTimestamp, forKey: "stickerTimestamp")
        try container.encode(self.showTabNames, forKey: "showTabNames")
        try container.encode(self.wideTabBar, forKey: "wideTabBar")
        try container.encode(self.showNewsTab, forKey: "showNewsTab")
        try container.encode(self.tabBarBadgeChats, forKey: "tabBarBadgeChats")
        try container.encode(self.ratingDefaultView, forKey: "ratingDefaultView")
        try container.encode(self.ratingShowRemaining, forKey: "ratingShowRemaining")
        try container.encode(self.tabBarBadgeSettings, forKey: "tabBarBadgeSettings")
        try container.encode(self.folderBadge, forKey: "folderBadge")
        try container.encode(self.newProfileDesign, forKey: "newProfileDesign")
        try container.encode(self.newDesignProfile, forKey: "newDesignProfile")
        try container.encode(self.newDesignProfilePosts, forKey: "newDesignProfilePosts")
        try container.encode(self.newDesignProfileStyle.rawValue, forKey: "newDesignProfileStyle")
        try container.encode(self.newDesignSettings, forKey: "newDesignSettings")
        try container.encode(self.newDesignChatNavigation, forKey: "newDesignChatNavigation")
        try container.encode(self.newDesignChatAvatar, forKey: "newDesignChatAvatar")
        try container.encode(self.newDesignChatTitle, forKey: "newDesignChatTitle")
        try container.encode(self.newDesignChatAttachButton, forKey: "newDesignChatAttachButton")
        try container.encode(self.newDesignChatContextMenu, forKey: "newDesignChatContextMenu")
        try container.encode(self.newDesignMessage, forKey: "newDesignMessage")
        try container.encode(self.newDesignChatList, forKey: "newDesignChatList")
        try container.encode(self.newDesignShareSheet, forKey: "newDesignShareSheet")
        try container.encode(self.newDesignShareStories, forKey: "newDesignShareStories")
        try container.encode(self.newDesignAlerts, forKey: "newDesignAlerts")
        try container.encodeIfPresent(self.newDesignTelegramGlass, forKey: "newDesignTelegramGlass")
        try container.encode(self.newDesignGlassSyncSystem, forKey: "newDesignGlassSyncSystem")
        try container.encode(self.newDesignGlassLevel.isFinite ? min(1.0, max(0.0, self.newDesignGlassLevel)) : 0.5, forKey: "newDesignGlassLevel")
        try container.encode(self.recentChats, forKey: "recentChats")
        try container.encode(self.foldersAtBottom, forKey: "foldersAtBottom")
        try container.encode(self.hideAllChats, forKey: "hideAllChats")
        try container.encode(self.smallerFolderSpacing, forKey: "smallerFolderSpacing")
        try container.encode(self.allChatsTitle.rawValue, forKey: "allChatsTitle")
        try container.encode(self.openLastFolder, forKey: "openLastFolder")
        try container.encode(self.hideSuggestedReactions, forKey: "hideSuggestedReactions")
        try container.encode(self.serverSuggestedReactions, forKey: "serverSuggestedReactions")
        try container.encode(self.suggestReactions, forKey: "suggestReactions")
        try container.encode(self.stickerSize, forKey: "stickerSize")
        try container.encode(self.translationService, forKey: "translationService")
        try container.encode(self.quickTranslateButton, forKey: "quickTranslateButton")
        try container.encode(self.disableChannelJoinedMessage, forKey: "disableChannelJoinedMessage")
        try container.encode(self.disableSimilarChannels, forKey: "disableSimilarChannels")
        try container.encode(self.disableWelcomeMessage, forKey: "disableWelcomeMessage")
        try container.encode(self.hideReactions, forKey: "hideReactions")
        try container.encode(self.hideNotificationsEnabled, forKey: "hideNotificationsEnabled")
        try container.encode(self.hideReactionNotifications, forKey: "hideReactionNotifications")
        try container.encode(self.hideMentionNotifications, forKey: "hideMentionNotifications")
        try container.encode(self.hideMoneyNotifications, forKey: "hideMoneyNotifications")
        try container.encode(self.hidePreviewLinks, forKey: "hidePreviewLinks")
        try container.encode(self.disableWidgets, forKey: "disableWidgets")
        try container.encode(self.galleryCamera, forKey: "galleryCamera")
        try container.encode(self.galleryCameraPreview, forKey: "galleryCameraPreview")
        try container.encode(self.chatLinksEnabled, forKey: "chatLinksEnabled")
        try container.encode(self.compactChatList, forKey: "compactChatList")
        try container.encode(self.unlimitedPinnedChats, forKey: "unlimitedPinnedChats")
        try container.encode(self.chatListSwipeOptions, forKey: "chatListSwipeOptions")
        try container.encode(self.swipeToDeleteChat, forKey: "swipeToDeleteChat")
        try container.encode(self.doubleTapReactions, forKey: "doubleTapReactions")
        try container.encode(self.tripleTapReactions, forKey: "tripleTapReactions")
        try container.encode(self.tripleTapReaction, forKey: "tripleTapReaction")
        try container.encode(self.disableCustomBackground, forKey: "disableCustomBackground")
        try container.encode(self.chatAvatarOnlineIndicator, forKey: "chatAvatarOnlineIndicator")
        try container.encode(self.redo3DEnabled, forKey: "redo3DEnabled")
        try container.encode(self.blackHoleDeletion, forKey: "blackHoleDeletion")
        try container.encode(self.duoChatListBesideChats, forKey: "duoChatListBesideChats")
        try container.encode(self.chatSnowfall, forKey: "chatSnowfall")
        try container.encode(self.pullToNextChannel, forKey: "pullToNextChannel")
        try container.encode(self.pullToNextTopic, forKey: "pullToNextTopic")
        try container.encode(self.hideTranscriptionButton, forKey: "hideTranscriptionButton")
        try container.encode(self.transcriptionService, forKey: "transcriptionService")
        try container.encode(self.uploadBoost, forKey: "uploadBoost")
        try container.encode(self.downloadBoost, forKey: "downloadBoost")
    }

    public static func ==(lhs: PatchgramSettings, rhs: PatchgramSettings) -> Bool {
        return lhs.menuLanguage == rhs.menuLanguage
            && lhs.menuLanguageAutomatic == rhs.menuLanguageAutomatic
            && lhs.hiddenSettingsRows == rhs.hiddenSettingsRows
            && lhs.notificationsDisabledAccounts == rhs.notificationsDisabledAccounts
            && lhs.hideNotificationAccountName == rhs.hideNotificationAccountName
            && lhs.otherProfileHidePhone == rhs.otherProfileHidePhone
            && lhs.otherProfileHideId == rhs.otherProfileHideId
            && lhs.otherProfileHideUsernames == rhs.otherProfileHideUsernames
            && lhs.otherProfileHidePhoneOnCapture == rhs.otherProfileHidePhoneOnCapture
            && lhs.otherProfileHideIdOnCapture == rhs.otherProfileHideIdOnCapture
            && lhs.otherProfileHideUsernamesOnCapture == rhs.otherProfileHideUsernamesOnCapture
            && lhs.lowercaseInterface == rhs.lowercaseInterface
            && lhs.showTouches == rhs.showTouches
            && lhs.extendedCacheLimitMegabytes == rhs.extendedCacheLimitMegabytes
            && lhs.extendedCacheAutoRemovePrivateHours == rhs.extendedCacheAutoRemovePrivateHours
            && lhs.extendedCacheAutoRemoveGroupHours == rhs.extendedCacheAutoRemoveGroupHours
            && lhs.extendedCacheAutoRemoveChannelHours == rhs.extendedCacheAutoRemoveChannelHours
            && lhs.extendedCacheAutoRemoveExcludedKinds == rhs.extendedCacheAutoRemoveExcludedKinds
            && lhs.extendedCachePeerExceptions == rhs.extendedCachePeerExceptions
            && lhs.disableReadMessagesExceptions == rhs.disableReadMessagesExceptions
            && lhs.disableWritingStatusExceptions == rhs.disableWritingStatusExceptions
            && lhs.otherProfileHidePhoneFull == rhs.otherProfileHidePhoneFull
            && lhs.otherProfileHideIdFull == rhs.otherProfileHideIdFull
            && lhs.otherProfileHideUsernamesFull == rhs.otherProfileHideUsernamesFull
            && lhs.useOldDesign == rhs.useOldDesign
            && lhs.unlimitedAccounts == rhs.unlimitedAccounts
            && lhs.alwaysOffline == rhs.alwaysOffline
            && lhs.disableReadMessages == rhs.disableReadMessages
            && lhs.readMessagesOnAction == rhs.readMessagesOnAction
            && lhs.disableWritingStatus == rhs.disableWritingStatus
            && lhs.secondsInMessages == rhs.secondsInMessages
            && lhs.disableTextSpoilers == rhs.disableTextSpoilers
            && lhs.disableMediaSpoilers == rhs.disableMediaSpoilers
            && lhs.hidePhone == rhs.hidePhone
            && lhs.localDrafts == rhs.localDrafts
            && lhs.sendMessagesWithDelay == rhs.sendMessagesWithDelay
            && lhs.contextShowSelectFromUser == rhs.contextShowSelectFromUser
            && lhs.contextShowSaveToCloud == rhs.contextShowSaveToCloud
            && lhs.contextShowHideForwardName == rhs.contextShowHideForwardName
            && lhs.contextShowRestrict == rhs.contextShowRestrict
            && lhs.contextShowReport == rhs.contextShowReport
            && lhs.contextMenuOrder == rhs.contextMenuOrder
            && lhs.contextMenuHiddenActions == rhs.contextMenuHiddenActions
            && lhs.contextShowReply == rhs.contextShowReply
            && lhs.contextShowPin == rhs.contextShowPin
            && lhs.contextShowSaveMedia == rhs.contextShowSaveMedia
            && lhs.contextShowMessageReplies == rhs.contextShowMessageReplies
            && lhs.contextShowEmbed == rhs.contextShowEmbed
            && lhs.contextShowBurn == rhs.contextShowBurn
            && lhs.doubleTapToEditMessages == rhs.doubleTapToEditMessages
            && lhs.editTextWhenForwarding == rhs.editTextWhenForwarding
            && lhs.sendInlineResultsWithoutVia == rhs.sendInlineResultsWithoutVia
            && lhs.chatExport == rhs.chatExport
            && lhs.openMessageMenuOnTap == rhs.openMessageMenuOnTap
            && lhs.openVideoFilesInGallery == rhs.openVideoFilesInGallery
            && lhs.voiceRecordingButton == rhs.voiceRecordingButton
            && lhs.roundVideoRecordingButton == rhs.roundVideoRecordingButton
            && lhs.confirmBeforeSendingStickers == rhs.confirmBeforeSendingStickers
            && lhs.confirmBeforeSendingGIFs == rhs.confirmBeforeSendingGIFs
            && lhs.confirmBeforeSendingVoiceAndRoundMessages == rhs.confirmBeforeSendingVoiceAndRoundMessages
            && lhs.hideBlockedMessages == rhs.hideBlockedMessages
            && lhs.giftGridMode == rhs.giftGridMode
            && lhs.whisperMessages == rhs.whisperMessages
            && lhs.myProfileHidePhone == rhs.myProfileHidePhone
            && lhs.myProfileHidePhoneOnCapture == rhs.myProfileHidePhoneOnCapture
            && lhs.myProfileHideId == rhs.myProfileHideId
            && lhs.myProfileHideIdOnCapture == rhs.myProfileHideIdOnCapture
            && lhs.myProfileHideUsernames == rhs.myProfileHideUsernames
            && lhs.myProfileHideUsernamesOnCapture == rhs.myProfileHideUsernamesOnCapture
            && lhs.hideMyProfileVisualBalance == rhs.hideMyProfileVisualBalance
            && lhs.hideOtherProfilesVisualBalance == rhs.hideOtherProfilesVisualBalance
            && lhs.messageDeletionEffects == rhs.messageDeletionEffects
            && lhs.roundVideoRearCamera == rhs.roundVideoRearCamera
            && lhs.roundVideoSelectCamera == rhs.roundVideoSelectCamera
            && lhs.roundVideoForce60FPS == rhs.roundVideoForce60FPS
            && lhs.roundVideoHD == rhs.roundVideoHD
            && lhs.rememberVoicePlayback == rhs.rememberVoicePlayback
            && lhs.roundVideoForce05Zoom == rhs.roundVideoForce05Zoom
            && lhs.keyboardAttachButton == rhs.keyboardAttachButton
            && lhs.keyboardCommandsButton == rhs.keyboardCommandsButton
            && lhs.keyboardTTLButton == rhs.keyboardTTLButton
            && lhs.keyboardEmojiButton == rhs.keyboardEmojiButton
            && lhs.keyboardGiftButton == rhs.keyboardGiftButton
            && lhs.keyboardAIEditorButton == rhs.keyboardAIEditorButton
            && lhs.hideExpandInputButton == rhs.hideExpandInputButton
            && lhs.hideSendAsButton == rhs.hideSendAsButton
            && lhs.saveDeletedMessages == rhs.saveDeletedMessages
            && lhs.saveDeletedFromBots == rhs.saveDeletedFromBots
            && lhs.saveEditHistory == rhs.saveEditHistory
            && lhs.showProfileId == rhs.showProfileId
            && lhs.showDataCenter == rhs.showDataCenter
            && lhs.showDataCenterWithId == rhs.showDataCenterWithId
            && lhs.showRegistrationDate == rhs.showRegistrationDate
            && lhs.showMutualContact == rhs.showMutualContact
            && lhs.showChannelJoinedDate == rhs.showChannelJoinedDate
            && lhs.contextShowPatchgram == rhs.contextShowPatchgram
            && lhs.contextShowSendLogs == rhs.contextShowSendLogs
            && lhs.contextShowCopyStickerId == rhs.contextShowCopyStickerId
            && lhs.contextShowEditSticker == rhs.contextShowEditSticker
            && lhs.contextShowViewStickerSet == rhs.contextShowViewStickerSet
            && lhs.contextShowAddToFavorites == rhs.contextShowAddToFavorites
            && lhs.contextShowSaveAsNotificationSound == rhs.contextShowSaveAsNotificationSound
            && lhs.contextShowSaveForSoundpad == rhs.contextShowSaveForSoundpad
            && lhs.disableAds == rhs.disableAds
            && lhs.disableProxySponsor == rhs.disableProxySponsor
            && lhs.proxyMode == rhs.proxyMode
            && lhs.debugActivationClicks == rhs.debugActivationClicks
            && lhs.usePatchgramDebugMenu == rhs.usePatchgramDebugMenu
            && lhs.disableTTL == rhs.disableTTL
            && lhs.enableCopyProtectedContent == rhs.enableCopyProtectedContent
            && lhs.fixInvisibleName == rhs.fixInvisibleName
            && lhs.hideStories == rhs.hideStories
            && lhs.disableSwipeToRecordStory == rhs.disableSwipeToRecordStory
            && lhs.warnBeforeViewingStories == rhs.warnBeforeViewingStories
            && lhs.showRepostToStory == rhs.showRepostToStory
            && lhs.hideMyStoryView == rhs.hideMyStoryView
            && lhs.enableProtectedStories == rhs.enableProtectedStories
            && lhs.downloadTikTokFromLink == rhs.downloadTikTokFromLink
            && lhs.tikTokDownloadType == rhs.tikTokDownloadType
            && lhs.tikTokSourceLink == rhs.tikTokSourceLink
            && lhs.tikTokDescription == rhs.tikTokDescription
            && lhs.tikTokAuthor == rhs.tikTokAuthor
            && lhs.tikTokRichMessage == rhs.tikTokRichMessage
            && lhs.instantViewForXPost == rhs.instantViewForXPost
            && lhs.whois == rhs.whois
            && lhs.warnMisleadingLinks == rhs.warnMisleadingLinks
            && lhs.calcmulaSuggestions == rhs.calcmulaSuggestions
            && lhs.recordCalls == rhs.recordCalls
            && lhs.callRecordingFormat == rhs.callRecordingFormat
            && lhs.autoRecordCalls == rhs.autoRecordCalls
            && lhs.callRecordingVoiceCapture == rhs.callRecordingVoiceCapture
            && lhs.customCallPitchEnabled == rhs.customCallPitchEnabled
            && lhs.callPitch == rhs.callPitch
            && lhs.callAutoTuneStrength == rhs.callAutoTuneStrength
            && lhs.callAutoTuneScale == rhs.callAutoTuneScale
            && lhs.callAutoTuneKey == rhs.callAutoTuneKey
            && lhs.callAutoTuneEnabled == rhs.callAutoTuneEnabled
            && lhs.notificationSoundJson == rhs.notificationSoundJson
            && lhs.peerNotificationSoundsJson == rhs.peerNotificationSoundsJson
            && lhs.soundpad == rhs.soundpad
            && lhs.soundpadRouting == rhs.soundpadRouting
            && lhs.soundpadMonitorVolume == rhs.soundpadMonitorVolume
            && lhs.wsProxyPreferCloudflare == rhs.wsProxyPreferCloudflare
            && lhs.deletedMessageOpacity == rhs.deletedMessageOpacity
            && lhs.deletedMessageIconColor == rhs.deletedMessageIconColor
            && lhs.editedMessageOpacity == rhs.editedMessageOpacity
            && lhs.editedMessageIconColor == rhs.editedMessageIconColor
            && lhs.ownerRankColor == rhs.ownerRankColor
            && lhs.adminRankColor == rhs.adminRankColor
            && lhs.multiGiftSending == rhs.multiGiftSending
            && lhs.chooseGiftRecipients == rhs.chooseGiftRecipients
            && lhs.showHiddenGifts == rhs.showHiddenGifts
            && lhs.disableCustomGifts == rhs.disableCustomGifts
            && lhs.showGiftIds == rhs.showGiftIds
            && lhs.searchInGifts == rhs.searchInGifts
            && lhs.rememberSendAsPeer == rhs.rememberSendAsPeer
            && lhs.secondsInBubbles == rhs.secondsInBubbles
            && lhs.secondsInChatList == rhs.secondsInChatList
            && lhs.secondsInLastSeen == rhs.secondsInLastSeen
            && lhs.secondsInOtherPlaces == rhs.secondsInOtherPlaces
            && lhs.showVoiceOrigin == rhs.showVoiceOrigin
            && lhs.voiceOriginTargetId == rhs.voiceOriginTargetId
            && lhs.roundVideoOriginTargetId == rhs.roundVideoOriginTargetId
            && lhs.showMediaOrigin == rhs.showMediaOrigin
            && lhs.mediaOriginTargetId == rhs.mediaOriginTargetId
            && lhs.defaultSendAsPeerId == rhs.defaultSendAsPeerId
            && lhs.giftEmbed == rhs.giftEmbed
            && lhs.giftCart == rhs.giftCart
            && lhs.nftPurchaseDatePrices == rhs.nftPurchaseDatePrices
            && lhs.nftCollectiblePrices == rhs.nftCollectiblePrices
            && lhs.nftCollectiblePricesCurrency == rhs.nftCollectiblePricesCurrency
            && lhs.giftManager == rhs.giftManager
            && lhs.skipGiftUpgradeRolling == rhs.skipGiftUpgradeRolling
            && lhs.confirmGiftActionsWithTwoStep == rhs.confirmGiftActionsWithTwoStep
            && lhs.giftTwoStepScopes == rhs.giftTwoStepScopes
            && lhs.giftTwoStepMethod == rhs.giftTwoStepMethod
            && lhs.hiddenAccountIds == rhs.hiddenAccountIds
            && lhs.hiddenAccountsMode == rhs.hiddenAccountsMode
            && lhs.disableAllPaidVisuals == rhs.disableAllPaidVisuals
            && lhs.disablePaidVisualsPremium == rhs.disablePaidVisualsPremium
            && lhs.disablePaidVisualsBusiness == rhs.disablePaidVisualsBusiness
            && lhs.disablePaidVisualsStars == rhs.disablePaidVisualsStars
            && lhs.disablePaidVisualsGifts == rhs.disablePaidVisualsGifts
            && lhs.disablePaidVisualsRating == rhs.disablePaidVisualsRating
            && lhs.disablePaidVisualsMoney == rhs.disablePaidVisualsMoney
            && lhs.moneyAppearanceByAccount == rhs.moneyAppearanceByAccount
            && lhs.hideAIButtons == rhs.hideAIButtons
            && lhs.emojiTabFirst == rhs.emojiTabFirst
            && lhs.standardEmojisFirst == rhs.standardEmojisFirst
            && lhs.hideCustomVerification == rhs.hideCustomVerification
            && lhs.hideSessionFileFeatures == rhs.hideSessionFileFeatures
            && lhs.loginCodeSpoiler == rhs.loginCodeSpoiler
            && lhs.loginCodeCaptureProtection == rhs.loginCodeCaptureProtection
            && lhs.walletSecretCaptureProtection == rhs.walletSecretCaptureProtection
            && lhs.callConfirmation == rhs.callConfirmation
            && lhs.forwardedOriginalDate == rhs.forwardedOriginalDate
            && lhs.showForwardCounts == rhs.showForwardCounts
            && lhs.exactViewCounts == rhs.exactViewCounts
            && lhs.alwaysOfflineSendWarning == rhs.alwaysOfflineSendWarning
            && lhs.customVoicePitchEnabled == rhs.customVoicePitchEnabled
            && lhs.voicePitch == rhs.voicePitch
            && lhs.voiceAutoTuneStrength == rhs.voiceAutoTuneStrength
            && lhs.voiceAutoTuneScale == rhs.voiceAutoTuneScale
            && lhs.voiceAutoTuneKey == rhs.voiceAutoTuneKey
            && lhs.voiceAutoTuneEnabled == rhs.voiceAutoTuneEnabled
            && lhs.sendMediaInHighQuality == rhs.sendMediaInHighQuality
            && lhs.shot == rhs.shot
            && lhs.shotSettings == rhs.shotSettings
            && lhs.readActions == rhs.readActions
            && lhs.multipanel == rhs.multipanel
            && lhs.storyPoster == rhs.storyPoster
            && lhs.addCaptionForSticker == rhs.addCaptionForSticker
            && lhs.stickerDownloads == rhs.stickerDownloads
            && lhs.linkDownloadOtherSites == rhs.linkDownloadOtherSites
            && lhs.linkDownloadVideoQuality == rhs.linkDownloadVideoQuality
            && lhs.linkDownloadMode == rhs.linkDownloadMode
            && lhs.linkDownloadAudioFormat == rhs.linkDownloadAudioFormat
            && lhs.linkDownloadRichMessage == rhs.linkDownloadRichMessage
            && lhs.linkDownloadSourceLink == rhs.linkDownloadSourceLink
            && lhs.stickerTimestamp == rhs.stickerTimestamp
            && lhs.showTabNames == rhs.showTabNames
            && lhs.wideTabBar == rhs.wideTabBar
            && lhs.showNewsTab == rhs.showNewsTab
            && lhs.tabBarBadgeChats == rhs.tabBarBadgeChats
            && lhs.ratingDefaultView == rhs.ratingDefaultView
            && lhs.ratingShowRemaining == rhs.ratingShowRemaining
            && lhs.tabBarBadgeSettings == rhs.tabBarBadgeSettings
            && lhs.folderBadge == rhs.folderBadge
            && lhs.newProfileDesign == rhs.newProfileDesign
            && lhs.newDesignProfile == rhs.newDesignProfile
            && lhs.newDesignProfilePosts == rhs.newDesignProfilePosts
            && lhs.newDesignProfileStyle == rhs.newDesignProfileStyle
            && lhs.newDesignSettings == rhs.newDesignSettings
            && lhs.newDesignChatNavigation == rhs.newDesignChatNavigation
            && lhs.newDesignChatAvatar == rhs.newDesignChatAvatar
            && lhs.newDesignChatTitle == rhs.newDesignChatTitle
            && lhs.newDesignChatAttachButton == rhs.newDesignChatAttachButton
            && lhs.newDesignChatContextMenu == rhs.newDesignChatContextMenu
            && lhs.newDesignMessage == rhs.newDesignMessage
            && lhs.newDesignChatList == rhs.newDesignChatList
            && lhs.newDesignShareSheet == rhs.newDesignShareSheet
            && lhs.newDesignShareStories == rhs.newDesignShareStories
            && lhs.newDesignAlerts == rhs.newDesignAlerts
            && lhs.newDesignTelegramGlass == rhs.newDesignTelegramGlass
            && lhs.newDesignGlassSyncSystem == rhs.newDesignGlassSyncSystem
            && lhs.newDesignGlassLevel == rhs.newDesignGlassLevel
            && lhs.recentChats == rhs.recentChats
            && lhs.foldersAtBottom == rhs.foldersAtBottom
            && lhs.hideAllChats == rhs.hideAllChats
            && lhs.smallerFolderSpacing == rhs.smallerFolderSpacing
            && lhs.allChatsTitle == rhs.allChatsTitle
            && lhs.openLastFolder == rhs.openLastFolder
            && lhs.hideSuggestedReactions == rhs.hideSuggestedReactions
            && lhs.serverSuggestedReactions == rhs.serverSuggestedReactions
            && lhs.suggestReactions == rhs.suggestReactions
            && lhs.stickerSize == rhs.stickerSize
            && lhs.translationService == rhs.translationService
            && lhs.quickTranslateButton == rhs.quickTranslateButton
            && lhs.disableChannelJoinedMessage == rhs.disableChannelJoinedMessage
            && lhs.disableSimilarChannels == rhs.disableSimilarChannels
            && lhs.disableWelcomeMessage == rhs.disableWelcomeMessage
            && lhs.hideReactions == rhs.hideReactions
            && lhs.hideNotificationsEnabled == rhs.hideNotificationsEnabled
            && lhs.hideReactionNotifications == rhs.hideReactionNotifications
            && lhs.hideMentionNotifications == rhs.hideMentionNotifications
            && lhs.hideMoneyNotifications == rhs.hideMoneyNotifications
            && lhs.hidePreviewLinks == rhs.hidePreviewLinks
            && lhs.disableWidgets == rhs.disableWidgets
            && lhs.galleryCamera == rhs.galleryCamera
            && lhs.galleryCameraPreview == rhs.galleryCameraPreview
            && lhs.chatLinksEnabled == rhs.chatLinksEnabled
            && lhs.compactChatList == rhs.compactChatList
            && lhs.unlimitedPinnedChats == rhs.unlimitedPinnedChats
            && lhs.chatListSwipeOptions == rhs.chatListSwipeOptions
            && lhs.swipeToDeleteChat == rhs.swipeToDeleteChat
            && lhs.doubleTapReactions == rhs.doubleTapReactions
            && lhs.tripleTapReactions == rhs.tripleTapReactions
            && lhs.tripleTapReaction == rhs.tripleTapReaction
            && lhs.disableCustomBackground == rhs.disableCustomBackground
            && lhs.chatAvatarOnlineIndicator == rhs.chatAvatarOnlineIndicator
            && lhs.redo3DEnabled == rhs.redo3DEnabled
            && lhs.blackHoleDeletion == rhs.blackHoleDeletion
            && lhs.duoChatListBesideChats == rhs.duoChatListBesideChats
            && lhs.chatSnowfall == rhs.chatSnowfall
            && lhs.pullToNextChannel == rhs.pullToNextChannel
            && lhs.pullToNextTopic == rhs.pullToNextTopic
            && lhs.hideTranscriptionButton == rhs.hideTranscriptionButton
            && lhs.transcriptionService == rhs.transcriptionService
            && lhs.uploadBoost == rhs.uploadBoost
            && lhs.downloadBoost == rhs.downloadBoost
    }

    public func withUpdatedUseOldDesign(_ useOldDesign: Bool) -> PatchgramSettings {
        var settings = self
        settings.useOldDesign = useOldDesign
        return settings
    }

    public func withUpdatedUnlimitedAccounts(_ unlimitedAccounts: Bool) -> PatchgramSettings {
        var settings = self
        settings.unlimitedAccounts = unlimitedAccounts
        return settings
    }

    public func withUpdatedAlwaysOffline(_ alwaysOffline: Bool) -> PatchgramSettings {
        var settings = self
        settings.alwaysOffline = alwaysOffline
        return settings
    }

    public func withUpdatedAlwaysOfflineSendWarning(_ alwaysOfflineSendWarning: Bool) -> PatchgramSettings {
        var settings = self
        settings.alwaysOfflineSendWarning = alwaysOfflineSendWarning
        return settings
    }

    public func withUpdatedDisableReadMessages(_ disableReadMessages: Bool) -> PatchgramSettings {
        var settings = self
        settings.disableReadMessages = disableReadMessages
        return settings
    }

    public func withUpdatedReadMessagesOnAction(_ readMessagesOnAction: Bool) -> PatchgramSettings {
        var settings = self
        settings.readMessagesOnAction = readMessagesOnAction
        return settings
    }

    public func withUpdatedDisableWritingStatus(_ disableWritingStatus: Bool) -> PatchgramSettings {
        var settings = self
        settings.disableWritingStatus = disableWritingStatus
        return settings
    }

    public func withUpdatedSecondsInMessages(_ secondsInMessages: Bool) -> PatchgramSettings {
        var settings = self
        settings.secondsInMessages = secondsInMessages
        return settings
    }

    public func withUpdatedDisableTextSpoilers(_ disableTextSpoilers: Bool) -> PatchgramSettings {
        var settings = self
        settings.disableTextSpoilers = disableTextSpoilers
        return settings
    }

    public func withUpdatedDisableMediaSpoilers(_ disableMediaSpoilers: Bool) -> PatchgramSettings {
        var settings = self
        settings.disableMediaSpoilers = disableMediaSpoilers
        return settings
    }

    public func withUpdatedSaveDeletedMessages(_ saveDeletedMessages: Bool) -> PatchgramSettings {
        var settings = self
        settings.saveDeletedMessages = saveDeletedMessages
        return settings
    }

    public func withUpdatedSaveEditHistory(_ saveEditHistory: Bool) -> PatchgramSettings {
        var settings = self
        settings.saveEditHistory = saveEditHistory
        return settings
    }

    public func withUpdatedShowProfileId(_ showProfileId: Bool) -> PatchgramSettings {
        var settings = self
        settings.showProfileId = showProfileId
        return settings
    }

    public func withUpdatedShowDataCenter(_ showDataCenter: Bool) -> PatchgramSettings {
        var settings = self
        settings.showDataCenter = showDataCenter
        return settings
    }

    public func withUpdatedShowDataCenterWithId(_ showDataCenterWithId: Bool) -> PatchgramSettings {
        var settings = self
        settings.showDataCenterWithId = showDataCenterWithId
        return settings
    }

    public func withUpdatedShowRegistrationDate(_ showRegistrationDate: Bool) -> PatchgramSettings {
        var settings = self
        settings.showRegistrationDate = showRegistrationDate
        return settings
    }

    public func withUpdatedContextShowPatchgram(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.contextShowPatchgram = value
        return settings
    }

    public func withUpdatedContextShowSendLogs(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.contextShowSendLogs = value
        return settings
    }

    public func withUpdatedContextShowCopyStickerId(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.contextShowCopyStickerId = value
        return settings
    }

    public func withUpdatedContextShowEditSticker(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.contextShowEditSticker = value
        return settings
    }

    public func withUpdatedContextShowViewStickerSet(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.contextShowViewStickerSet = value
        return settings
    }

    public func withUpdatedContextShowAddToFavorites(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.contextShowAddToFavorites = value
        return settings
    }

    public func withUpdatedContextShowSaveForSoundpad(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.contextShowSaveForSoundpad = value
        return settings
    }

    public func withUpdatedContextShowSaveAsNotificationSound(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.contextShowSaveAsNotificationSound = value
        return settings
    }

    public func withUpdatedNotificationSound(_ value: PatchgramNotificationSound?) -> PatchgramSettings {
        var settings = self
        settings.notificationSound = value
        return settings
    }

    public func withUpdatedPeerNotificationSounds(_ value: [String: PatchgramNotificationSound]) -> PatchgramSettings {
        var settings = self
        settings.peerNotificationSounds = value
        return settings
    }

    public func withUpdatedSoundpad(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.soundpad = value
        return settings
    }

    public func withUpdatedSoundpadRouting(_ value: Int32) -> PatchgramSettings {
        var settings = self
        settings.soundpadRouting = value
        return settings
    }

    public func withUpdatedSoundpadMonitorVolume(_ value: Int32) -> PatchgramSettings {
        var settings = self
        settings.soundpadMonitorVolume = min(100, max(0, value))
        return settings
    }

    public func withUpdatedShowChannelJoinedDate(_ showChannelJoinedDate: Bool) -> PatchgramSettings {
        var settings = self
        settings.showChannelJoinedDate = showChannelJoinedDate
        return settings
    }

    public func withUpdatedShowMutualContact(_ showMutualContact: Bool) -> PatchgramSettings {
        var settings = self
        settings.showMutualContact = showMutualContact
        return settings
    }

    public func withUpdatedHidePhone(_ hidePhone: Bool) -> PatchgramSettings {
        var settings = self
        settings.hidePhone = hidePhone
        return settings
    }

    public func withUpdatedLocalDrafts(_ localDrafts: Bool) -> PatchgramSettings {
        var settings = self
        settings.localDrafts = localDrafts
        return settings
    }

    public func withUpdatedSendMessagesWithDelay(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.sendMessagesWithDelay = value
        return settings
    }

    public func withUpdatedContextShowSelectFromUser(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.contextShowSelectFromUser = value
        return settings
    }

    public func withUpdatedContextShowSaveToCloud(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.contextShowSaveToCloud = value
        return settings
    }

    public func withUpdatedContextShowHideForwardName(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.contextShowHideForwardName = value
        return settings
    }

    public func withUpdatedContextShowRestrict(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.contextShowRestrict = value
        return settings
    }

    public func withUpdatedContextShowReport(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.contextShowReport = value
        return settings
    }

    public func withUpdatedContextShowReply(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.contextShowReply = value
        return settings
    }

    public func withUpdatedContextShowPin(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.contextShowPin = value
        return settings
    }

    public func withUpdatedContextShowSaveMedia(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.contextShowSaveMedia = value
        return settings
    }

    public func withUpdatedContextShowMessageReplies(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.contextShowMessageReplies = value
        return settings
    }

    public func withUpdatedContextShowEmbed(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.contextShowEmbed = value
        return settings
    }

    public func withUpdatedContextShowBurn(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.contextShowBurn = value
        return settings
    }

    public func withUpdatedRoundVideoRearCamera(_ roundVideoRearCamera: Bool) -> PatchgramSettings {
        var settings = self
        settings.roundVideoRearCamera = roundVideoRearCamera
        return settings
    }

    public func withUpdatedRoundVideoSelectCamera(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.roundVideoSelectCamera = value
        return settings
    }

    public func withUpdatedRoundVideoForce60FPS(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.roundVideoForce60FPS = value
        return settings
    }

    public func withUpdatedRememberVoicePlayback(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.rememberVoicePlayback = value
        return settings
    }

    public func withUpdatedRoundVideoHD(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.roundVideoHD = value
        return settings
    }

    public func withUpdatedRoundVideoForce05Zoom(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.roundVideoForce05Zoom = value
        return settings
    }

    public func withUpdatedHideExpandInputButton(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.hideExpandInputButton = value
        return settings
    }

    public func withUpdatedHideSendAsButton(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.hideSendAsButton = value
        return settings
    }

    public func withUpdatedDoubleTapToEditMessages(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.doubleTapToEditMessages = value
        return settings
    }

    public func withUpdatedOpenMessageMenuOnTap(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.openMessageMenuOnTap = value
        return settings
    }

    public func withUpdatedOpenVideoFilesInGallery(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.openVideoFilesInGallery = value
        return settings
    }

    public func withUpdatedVoiceRecordingButton(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.voiceRecordingButton = value
        return settings
    }

    public func withUpdatedRoundVideoRecordingButton(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.roundVideoRecordingButton = value
        return settings
    }

    public func withUpdatedHideBlockedMessages(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.hideBlockedMessages = value
        return settings
    }

    public func withUpdatedGiftGridMode(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.giftGridMode = value
        return settings
    }

    public func withUpdatedWhisperMessages(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.whisperMessages = value
        return settings
    }

    public func withUpdatedMessageDeletionEffects(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.messageDeletionEffects = value
        return settings
    }

    public func withUpdatedDisableAds(_ disableAds: Bool) -> PatchgramSettings {
        var settings = self
        settings.disableAds = disableAds
        return settings
    }

    public func withUpdatedDisableProxySponsor(_ disableProxySponsor: Bool) -> PatchgramSettings {
        var settings = self
        settings.disableProxySponsor = disableProxySponsor
        return settings
    }

    public func withUpdatedProxyMode(_ proxyMode: PatchgramProxyMode) -> PatchgramSettings {
        var settings = self
        settings.proxyMode = proxyMode
        return settings
    }

    public func withUpdatedDebugActivationClicks(_ debugActivationClicks: Int32) -> PatchgramSettings {
        var settings = self
        settings.debugActivationClicks = min(10, max(2, debugActivationClicks))
        return settings
    }

    public func withUpdatedUsePatchgramDebugMenu(_ usePatchgramDebugMenu: Bool) -> PatchgramSettings {
        var settings = self
        settings.usePatchgramDebugMenu = usePatchgramDebugMenu
        return settings
    }

    public func withUpdatedDisableTTL(_ disableTTL: Bool) -> PatchgramSettings {
        var settings = self
        settings.disableTTL = disableTTL
        return settings
    }

    public func withUpdatedEnableCopyProtectedContent(_ enableCopyProtectedContent: Bool) -> PatchgramSettings {
        var settings = self
        settings.enableCopyProtectedContent = enableCopyProtectedContent
        return settings
    }

    public func withUpdatedFixInvisibleName(_ fixInvisibleName: Bool) -> PatchgramSettings {
        var settings = self
        settings.fixInvisibleName = fixInvisibleName
        return settings
    }

    public func withUpdatedSendMediaInHighQuality(_ sendMediaInHighQuality: Bool) -> PatchgramSettings {
        var settings = self
        settings.sendMediaInHighQuality = sendMediaInHighQuality
        return settings
    }

    public func withUpdatedShot(_ shot: Bool) -> PatchgramSettings {
        var settings = self
        settings.shot = shot
        return settings
    }

    public func withUpdatedStoryPoster(_ storyPoster: Bool) -> PatchgramSettings {
        var settings = self
        settings.storyPoster = storyPoster
        return settings
    }

    public func withUpdatedStickerTimestamp(_ stickerTimestamp: Bool) -> PatchgramSettings {
        var settings = self
        settings.stickerTimestamp = stickerTimestamp
        return settings
    }

    public func withUpdatedCustomVoicePitchEnabled(_ customVoicePitchEnabled: Bool) -> PatchgramSettings {
        var settings = self
        settings.customVoicePitchEnabled = customVoicePitchEnabled
        return settings
    }

    public func withUpdatedVoiceAutoTuneEnabled(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.voiceAutoTuneEnabled = value
        return settings
    }

    public func withUpdatedVoiceAutoTuneKey(_ value: Int32) -> PatchgramSettings {
        var settings = self
        settings.voiceAutoTuneKey = min(11, max(0, value))
        return settings
    }

    public func withUpdatedVoiceAutoTuneScale(_ value: Int32) -> PatchgramSettings {
        var settings = self
        settings.voiceAutoTuneScale = min(2, max(0, value))
        return settings
    }

    public func withUpdatedVoiceAutoTuneStrength(_ value: Int32) -> PatchgramSettings {
        var settings = self
        settings.voiceAutoTuneStrength = min(100, max(0, value))
        return settings
    }

    public func withUpdatedVoicePitch(_ voicePitch: Int32) -> PatchgramSettings {
        var settings = self
        settings.voicePitch = voicePitch
        return settings
    }

    public func withUpdatedForwardedOriginalDate(_ forwardedOriginalDate: Bool) -> PatchgramSettings {
        var settings = self
        settings.forwardedOriginalDate = forwardedOriginalDate
        return settings
    }

    public func withUpdatedCallConfirmation(_ callConfirmation: Bool) -> PatchgramSettings {
        var settings = self
        settings.callConfirmation = callConfirmation
        return settings
    }

    public func withUpdatedLoginCodeSpoiler(_ loginCodeSpoiler: Bool) -> PatchgramSettings {
        var settings = self
        settings.loginCodeSpoiler = loginCodeSpoiler
        return settings
    }

    public func withUpdatedLoginCodeCaptureProtection(_ loginCodeCaptureProtection: Bool) -> PatchgramSettings {
        var settings = self
        settings.loginCodeCaptureProtection = loginCodeCaptureProtection
        return settings
    }

    public func withUpdatedHideSessionFileFeatures(_ hideSessionFileFeatures: Bool) -> PatchgramSettings {
        var settings = self
        settings.hideSessionFileFeatures = hideSessionFileFeatures
        return settings
    }

    public func withUpdatedHideStories(_ hideStories: Bool) -> PatchgramSettings {
        var settings = self
        settings.hideStories = hideStories
        return settings
    }

    public func withUpdatedDisableSwipeToRecordStory(_ disableSwipeToRecordStory: Bool) -> PatchgramSettings {
        var settings = self
        settings.disableSwipeToRecordStory = disableSwipeToRecordStory
        return settings
    }

    public func withUpdatedWarnBeforeViewingStories(_ warnBeforeViewingStories: Bool) -> PatchgramSettings {
        var settings = self
        settings.warnBeforeViewingStories = warnBeforeViewingStories
        return settings
    }

    public func withUpdatedShowRepostToStory(_ showRepostToStory: Bool) -> PatchgramSettings {
        var settings = self
        settings.showRepostToStory = showRepostToStory
        return settings
    }

    public func withUpdatedHideMyStoryView(_ hideMyStoryView: Bool) -> PatchgramSettings {
        var settings = self
        settings.hideMyStoryView = hideMyStoryView
        return settings
    }

    public func withUpdatedEnableProtectedStories(_ enableProtectedStories: Bool) -> PatchgramSettings {
        var settings = self
        settings.enableProtectedStories = enableProtectedStories
        return settings
    }

    public func withUpdatedDownloadTikTokFromLink(_ downloadTikTokFromLink: Bool) -> PatchgramSettings {
        var settings = self
        settings.downloadTikTokFromLink = downloadTikTokFromLink
        return settings
    }

    public func withUpdatedTikTokDownloadType(_ tikTokDownloadType: Int32) -> PatchgramSettings {
        var settings = self
        settings.tikTokDownloadType = tikTokDownloadType
        return settings
    }

    public func withUpdatedTikTokSourceLink(_ enabled: Bool) -> PatchgramSettings {
        var settings = self
        settings.tikTokSourceLink = enabled
        return settings
    }

    public func withUpdatedTikTokDescription(_ enabled: Bool) -> PatchgramSettings {
        var settings = self
        settings.tikTokDescription = enabled
        return settings
    }

    public func withUpdatedTikTokAuthor(_ enabled: Bool) -> PatchgramSettings {
        var settings = self
        settings.tikTokAuthor = enabled
        return settings
    }

    public func withUpdatedTikTokRichMessage(_ enabled: Bool) -> PatchgramSettings {
        var settings = self
        settings.tikTokRichMessage = enabled
        return settings
    }

    public func withUpdatedInstantViewForXPost(_ instantViewForXPost: Bool) -> PatchgramSettings {
        var settings = self
        settings.instantViewForXPost = instantViewForXPost
        return settings
    }

    public func withUpdatedWhois(_ whois: Bool) -> PatchgramSettings {
        var settings = self
        settings.whois = whois
        return settings
    }

    public func withUpdatedCalcmulaSuggestions(_ calcmulaSuggestions: Bool) -> PatchgramSettings {
        var settings = self
        settings.calcmulaSuggestions = calcmulaSuggestions
        return settings
    }

    public func withUpdatedRecordCalls(_ recordCalls: Bool) -> PatchgramSettings {
        var settings = self
        settings.recordCalls = recordCalls
        return settings
    }

    public func withUpdatedCallRecordingFormat(_ callRecordingFormat: Int32) -> PatchgramSettings {
        var settings = self
        settings.callRecordingFormat = callRecordingFormat
        return settings
    }

    public func withUpdatedAutoRecordCalls(_ autoRecordCalls: Bool) -> PatchgramSettings {
        var settings = self
        settings.autoRecordCalls = autoRecordCalls
        return settings
    }

    public func withUpdatedCallRecordingVoiceCapture(_ callRecordingVoiceCapture: Int32) -> PatchgramSettings {
        var settings = self
        settings.callRecordingVoiceCapture = callRecordingVoiceCapture
        return settings
    }

    public func withUpdatedCustomCallPitchEnabled(_ customCallPitchEnabled: Bool) -> PatchgramSettings {
        var settings = self
        settings.customCallPitchEnabled = customCallPitchEnabled
        return settings
    }

    public func withUpdatedCallAutoTuneEnabled(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.callAutoTuneEnabled = value
        return settings
    }

    public func withUpdatedCallAutoTuneKey(_ value: Int32) -> PatchgramSettings {
        var settings = self
        settings.callAutoTuneKey = min(11, max(0, value))
        return settings
    }

    public func withUpdatedCallAutoTuneScale(_ value: Int32) -> PatchgramSettings {
        var settings = self
        settings.callAutoTuneScale = min(2, max(0, value))
        return settings
    }

    public func withUpdatedCallAutoTuneStrength(_ value: Int32) -> PatchgramSettings {
        var settings = self
        settings.callAutoTuneStrength = min(100, max(0, value))
        return settings
    }

    public func withUpdatedCallPitch(_ callPitch: Int32) -> PatchgramSettings {
        var settings = self
        settings.callPitch = callPitch
        return settings
    }

    public func withUpdatedWsProxyPreferCloudflare(_ wsProxyPreferCloudflare: Bool) -> PatchgramSettings {
        var settings = self
        settings.wsProxyPreferCloudflare = wsProxyPreferCloudflare
        return settings
    }

    public func withUpdatedDeletedMessageOpacity(_ deletedMessageOpacity: Int32) -> PatchgramSettings {
        var settings = self
        settings.deletedMessageOpacity = min(100, max(1, deletedMessageOpacity))
        return settings
    }

    public func withUpdatedDeletedMessageIconColor(_ deletedMessageIconColor: Int32?) -> PatchgramSettings {
        var settings = self
        settings.deletedMessageIconColor = deletedMessageIconColor
        return settings
    }

    public func withUpdatedEditedMessageOpacity(_ editedMessageOpacity: Int32) -> PatchgramSettings {
        var settings = self
        settings.editedMessageOpacity = min(100, max(1, editedMessageOpacity))
        return settings
    }

    public func withUpdatedEditedMessageIconColor(_ editedMessageIconColor: Int32?) -> PatchgramSettings {
        var settings = self
        settings.editedMessageIconColor = editedMessageIconColor
        return settings
    }

    public func withUpdatedOwnerRankColor(_ ownerRankColor: Int32?) -> PatchgramSettings {
        var settings = self
        settings.ownerRankColor = ownerRankColor
        return settings
    }

    public func withUpdatedAdminRankColor(_ adminRankColor: Int32?) -> PatchgramSettings {
        var settings = self
        settings.adminRankColor = adminRankColor
        return settings
    }

    public func withUpdatedMultiGiftSending(_ multiGiftSending: Bool) -> PatchgramSettings {
        var settings = self
        settings.multiGiftSending = multiGiftSending
        return settings
    }

    public func withUpdatedChooseGiftRecipients(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.chooseGiftRecipients = value
        return settings
    }

    public func withUpdatedShowHiddenGifts(_ showHiddenGifts: Bool) -> PatchgramSettings {
        var settings = self
        settings.showHiddenGifts = showHiddenGifts
        return settings
    }

    public func withUpdatedDisableCustomGifts(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.disableCustomGifts = value
        return settings
    }

    public func withUpdatedShowGiftIds(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.showGiftIds = value
        return settings
    }

    public func withUpdatedSearchInGifts(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.searchInGifts = value
        return settings
    }

    public func withUpdatedShowMediaOrigin(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.showMediaOrigin = value
        return settings
    }

    public func withUpdatedMediaOrigin(targetId: String) -> PatchgramSettings {
        var settings = self
        settings.mediaOriginTargetId = targetId
        return settings
    }

    public func withUpdatedRememberSendAsPeer(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.rememberSendAsPeer = value
        // A memory that survived being switched off would mean flipping the toggle back on silently
        // resurrects a channel chosen weeks ago.
        if !value {
            settings.defaultSendAsPeerId = nil
        }
        return settings
    }

    public func withUpdatedDefaultSendAsPeerId(_ value: Int64?) -> PatchgramSettings {
        var settings = self
        settings.defaultSendAsPeerId = value
        return settings
    }

    public func withUpdatedGiftEmbed(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.giftEmbed = value
        return settings
    }

    public func withUpdatedGiftCart(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.giftCart = value
        return settings
    }

    public func withUpdatedNftPurchaseDatePrices(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.nftPurchaseDatePrices = value
        return settings
    }

    public func withUpdatedNftCollectiblePrices(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.nftCollectiblePrices = value
        return settings
    }

    public func withUpdatedGiftManager(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.giftManager = value
        return settings
    }

    public func withUpdatedSkipGiftUpgradeRolling(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.skipGiftUpgradeRolling = value
        return settings
    }

    public func withUpdatedConfirmGiftActionsWithTwoStep(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.confirmGiftActionsWithTwoStep = value
        return settings
    }

    public func withUpdatedGiftTwoStepScopes(_ value: PatchgramGiftTwoStepScope) -> PatchgramSettings {
        var settings = self
        settings.giftTwoStepScopes = value
        return settings
    }

    public func withUpdatedGiftTwoStepMethod(_ value: PatchgramGiftGuardMethod) -> PatchgramSettings {
        var settings = self
        settings.giftTwoStepMethod = value
        return settings
    }

    public func withUpdatedHiddenAccountIds(_ hiddenAccountIds: [Int64]) -> PatchgramSettings {
        var settings = self
        settings.hiddenAccountIds = hiddenAccountIds
        return settings
    }

    public func withUpdatedDisablePaidVisualsPremium(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.disablePaidVisualsPremium = value
        return settings
    }

    public func withUpdatedDisablePaidVisualsBusiness(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.disablePaidVisualsBusiness = value
        return settings
    }

    public func withUpdatedDisablePaidVisualsStars(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.disablePaidVisualsStars = value
        return settings
    }

    public func withUpdatedDisablePaidVisualsGifts(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.disablePaidVisualsGifts = value
        return settings
    }

    public func withUpdatedDisablePaidVisualsRating(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.disablePaidVisualsRating = value
        return settings
    }

    public func withUpdatedHideAIButtons(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.hideAIButtons = value
        return settings
    }

    public func withUpdatedHideCustomVerification(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.hideCustomVerification = value
        return settings
    }

    public func withUpdatedShowTabNames(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.showTabNames = value
        return settings
    }

    public func withUpdatedWideTabBar(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.wideTabBar = value
        return settings
    }

    public func withUpdatedShowNewsTab(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.showNewsTab = value
        return settings
    }

    public func withUpdatedTabBarBadgeChats(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.tabBarBadgeChats = value
        return settings
    }

    public func withUpdatedTabBarBadgeSettings(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.tabBarBadgeSettings = value
        return settings
    }

    public func withUpdatedFolderBadge(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.folderBadge = value
        return settings
    }

    public func withUpdatedNewProfileDesign(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.newProfileDesign = value
        return settings
    }

    public func withUpdatedNewDesignProfile(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.newDesignProfile = value
        return settings
    }

    public func withUpdatedNewDesignProfilePosts(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.newDesignProfilePosts = value
        return settings
    }

    public func withUpdatedNewDesignProfileStyle(_ value: PatchgramProfileStyle) -> PatchgramSettings {
        var settings = self
        settings.newDesignProfileStyle = value
        return settings
    }

    public func withUpdatedNewDesignSettings(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.newDesignSettings = value
        return settings
    }

    public func withUpdatedNewDesignChatNavigation(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.newDesignChatNavigation = value
        return settings
    }

    public func withUpdatedNewDesignChatAvatar(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.newDesignChatAvatar = value
        return settings
    }

    public func withUpdatedNewDesignChatTitle(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.newDesignChatTitle = value
        return settings
    }

    public func withUpdatedNewDesignChatAttachButton(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.newDesignChatAttachButton = value
        return settings
    }

    public func withUpdatedNewDesignChatContextMenu(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.newDesignChatContextMenu = value
        return settings
    }

    public func withUpdatedNewDesignMessage(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.newDesignMessage = value
        return settings
    }

    public func withUpdatedNewDesignChatList(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.newDesignChatList = value
        return settings
    }

    public func withUpdatedNewDesignShareSheet(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.newDesignShareSheet = value
        return settings
    }

    public func withUpdatedNewDesignShareStories(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.newDesignShareStories = value
        return settings
    }

    public func withUpdatedNewDesignAlerts(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.newDesignAlerts = value
        return settings
    }

    public func withUpdatedNewDesignGlassSyncSystem(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.newDesignGlassSyncSystem = value
        return settings
    }

    public func withUpdatedNewDesignGlassLevel(_ value: Double) -> PatchgramSettings {
        var settings = self
        settings.newDesignGlassLevel = value.isFinite ? min(1.0, max(0.0, value)) : 0.5
        return settings
    }

    public func withUpdatedFoldersAtBottom(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.foldersAtBottom = value
        return settings
    }

    public func withUpdatedHideAllChats(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.hideAllChats = value
        return settings
    }

    public func withUpdatedSmallerFolderSpacing(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.smallerFolderSpacing = value
        return settings
    }

    public func withUpdatedAllChatsTitle(_ value: PatchgramAllChatsTitle) -> PatchgramSettings {
        var settings = self
        settings.allChatsTitle = value
        return settings
    }

    public func withUpdatedOpenLastFolder(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.openLastFolder = value
        return settings
    }

    public func withUpdatedHideSuggestedReactions(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.hideSuggestedReactions = value
        return settings
    }

    public func withUpdatedServerSuggestedReactions(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.serverSuggestedReactions = value
        return settings
    }

    public func withUpdatedSuggestReactions(_ value: [String]) -> PatchgramSettings {
        var settings = self
        settings.suggestReactions = value
        return settings
    }

    public func withUpdatedMenuLanguage(_ value: PatchgramMenuLanguage) -> PatchgramSettings {
        var settings = self
        settings.menuLanguage = value
        return settings
    }

public func withUpdatedOtherProfileHidePhone(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.otherProfileHidePhone = value
        return settings
    }

    public func withUpdatedOtherProfileHideId(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.otherProfileHideId = value
        return settings
    }

    public func withUpdatedOtherProfileHideUsernames(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.otherProfileHideUsernames = value
        return settings
    }

    public func withUpdatedOtherProfileHidePhoneOnCapture(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.otherProfileHidePhoneOnCapture = value
        return settings
    }

    public func withUpdatedOtherProfileHideIdOnCapture(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.otherProfileHideIdOnCapture = value
        return settings
    }

    public func withUpdatedOtherProfileHideUsernamesOnCapture(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.otherProfileHideUsernamesOnCapture = value
        return settings
    }

    public func withUpdatedAccountNotificationsDisabled(_ peerId: Int64, _ disabled: Bool) -> PatchgramSettings {
        var settings = self
        if disabled {
            settings.notificationsDisabledAccounts.insert(peerId)
        } else {
            settings.notificationsDisabledAccounts.remove(peerId)
        }
        return settings
    }

    public func withUpdatedSettingsRowHidden(_ id: String, _ hidden: Bool) -> PatchgramSettings {
        var settings = self
        if hidden {
            settings.hiddenSettingsRows.insert(id)
        } else {
            settings.hiddenSettingsRows.remove(id)
        }
        return settings
    }

    public func withUpdatedMenuLanguageAutomatic(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.menuLanguageAutomatic = value
        return settings
    }

    public func withUpdatedStickerSize(_ value: Int32) -> PatchgramSettings {
        var settings = self
        settings.stickerSize = min(100, max(0, value))
        return settings
    }

    public func withUpdatedTranslationService(_ value: Int32) -> PatchgramSettings {
        var settings = self
        settings.translationService = value
        return settings
    }

    public func withUpdatedDisableChannelJoinedMessage(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.disableChannelJoinedMessage = value
        return settings
    }

    public func withUpdatedDisableSimilarChannels(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.disableSimilarChannels = value
        return settings
    }

    public func withUpdatedDisableWelcomeMessage(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.disableWelcomeMessage = value
        return settings
    }

    public func withUpdatedHideReactions(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.hideReactions = value
        return settings
    }

    public func withUpdatedHideReactionNotifications(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.hideReactionNotifications = value
        return settings
    }

    public func withUpdatedHideMentionNotifications(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.hideMentionNotifications = value
        return settings
    }

    public func withUpdatedGalleryCamera(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.galleryCamera = value
        return settings
    }

    public func withUpdatedGalleryCameraPreview(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.galleryCameraPreview = value
        return settings
    }

    public func withUpdatedChatListSwipeOptions(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.chatListSwipeOptions = value
        return settings
    }

    public func withUpdatedSwipeToDeleteChat(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.swipeToDeleteChat = value
        return settings
    }

    public func withUpdatedDoubleTapReactions(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.doubleTapReactions = value
        return settings
    }

    public func withUpdatedTripleTapReactions(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.tripleTapReactions = value
        return settings
    }

    public func withUpdatedTripleTapReaction(_ value: String) -> PatchgramSettings {
        var settings = self
        settings.tripleTapReaction = value
        return settings
    }

    public func withUpdatedDisableCustomBackground(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.disableCustomBackground = value
        return settings
    }

    public func withUpdatedChatAvatarOnlineIndicator(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.chatAvatarOnlineIndicator = value
        return settings
    }

    public func withUpdatedRedo3DEnabled(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.redo3DEnabled = value
        return settings
    }

    /// Returns settings with the opt-in deletion animation enabled or disabled.
    public func withUpdatedBlackHoleDeletion(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.blackHoleDeletion = value
        return settings
    }

    /// Returns settings with the iPhone Duo chat list column kept beside chats or hidden.
    public func withUpdatedDuoChatListBesideChats(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.duoChatListBesideChats = value
        return settings
    }

    public func withUpdatedChatSnowfall(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.chatSnowfall = value
        return settings
    }

    public func withUpdatedPullToNextChannel(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.pullToNextChannel = value
        return settings
    }

    public func withUpdatedPullToNextTopic(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.pullToNextTopic = value
        return settings
    }

    public func withUpdatedQuickTranslateButton(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.quickTranslateButton = value
        return settings
    }

    public func withUpdatedTranscriptionService(_ value: Int32) -> PatchgramSettings {
        var settings = self
        settings.transcriptionService = value
        return settings
    }

    public func withUpdatedUploadBoost(_ value: Bool) -> PatchgramSettings {
        var settings = self
        settings.uploadBoost = value
        return settings
    }

    public func withUpdatedDownloadBoost(_ value: Int32) -> PatchgramSettings {
        var settings = self
        settings.downloadBoost = min(2, max(0, value))
        return settings
    }
}

public func updatePatchgramSettingsInteractively(accountManager: AccountManager<TelegramAccountManagerTypes>, _ f: @escaping (PatchgramSettings) -> PatchgramSettings) -> Signal<Void, NoError> {
    return accountManager.transaction { transaction -> Void in
        transaction.updateSharedData(ApplicationSpecificSharedDataKeys.patchgramSettings, { entry in
            let currentSettings: PatchgramSettings
            if let entry = entry?.get(PatchgramSettings.self) {
                currentSettings = entry
            } else {
                currentSettings = PatchgramSettings.defaultSettings
            }
            var updatedSettings = f(currentSettings)
            updatedSettings.normalizePaidVisuals()
            return SharedPreferencesEntry(updatedSettings)
        })
    }
}

private final class PatchgramSettingsSignalStore {
    static let lock = NSLock()
    static var promises: [ObjectIdentifier: Promise<PatchgramSettings>] = [:]
}

/// The decoded settings, shared by every subscriber in the process. The struct has close to three
/// hundred fields, and each subscriber that read `sharedData(keys:)` decoded all of them on every
/// write — some forty long-lived subscriptions plus one per voice message on screen, all at once
/// whenever any switch was flipped. Here a write is decoded once, and an unchanged value is not
/// passed on. Subscribers map the fields they read and keep their own `distinctUntilChanged`.
public func patchgramSettingsSignal(accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<PatchgramSettings, NoError> {
    let key = ObjectIdentifier(accountManager)
    PatchgramSettingsSignalStore.lock.lock()
    defer {
        PatchgramSettingsSignalStore.lock.unlock()
    }
    if let promise = PatchgramSettingsSignalStore.promises[key] {
        return promise.get()
    }
    // The account manager lives as long as the process, so holding its signal here costs nothing.
    let promise = Promise<PatchgramSettings>()
    promise.set(accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.patchgramSettings])
    |> map { sharedData -> PatchgramSettings in
        return sharedData.entries[ApplicationSpecificSharedDataKeys.patchgramSettings]?.get(PatchgramSettings.self) ?? PatchgramSettings.defaultSettings
    }
    |> distinctUntilChanged)
    PatchgramSettingsSignalStore.promises[key] = promise
    return promise.get()
}
