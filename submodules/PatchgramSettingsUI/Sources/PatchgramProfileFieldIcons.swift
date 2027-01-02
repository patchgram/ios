import PatchgramPreferences
// Shared feature icon names for the settings-profile import preview.
// Existing setting-row assets are reused; compound values use their parent feature's icon.
enum PatchgramProfileFieldIcons {
    static let names: [String: String] = {
        let groups: [(String, [String])] = [
            ("PatchgramAI", [
                "keyboardAIEditorButton",
            ]),
            ("PatchgramAccounts", [
                "contactsTabIcon",
                "tikTokAuthor",
                "hideSendAsButton",
                "hideSessionFileFeatures",
                "newDesignChatAvatar",
                "showMutualContact",
            ]),
            ("PatchgramArchive", [
                "recentChatsIncludeArchive",
            ]),
            ("PatchgramArrowDown", [
                "foldersAtBottom",
                "pullToNextChannel",
                "recentChatsAtBottom",
            ]),
            ("PatchgramAutotune", [
                "callAutoTuneEnabled",
                "callAutoTuneKey",
                "callAutoTuneScale",
                "callAutoTuneStrength",
                "callPitch",
                "customCallPitchEnabled",
                "customVoicePitchEnabled",
                "voiceAutoTuneEnabled",
                "voiceAutoTuneKey",
                "voiceAutoTuneScale",
                "voiceAutoTuneStrength",
                "voicePitch",
            ]),
            ("PatchgramBot", [
                "keyboardCommandsButton",
                "saveDeletedFromBots",
                "whisperMessages",
            ]),
            ("PatchgramBusiness", [
                "disablePaidVisualsBusiness",
            ]),
            ("PatchgramCalc", [
                "calcmulaSuggestions",
            ]),
            ("PatchgramCamera", [
                "roundVideoOriginTargetId",
                "galleryCamera",
                "mediaOriginTargetId",
                "roundVideoForce05Zoom",
                "roundVideoForce60FPS",
                "roundVideoRearCamera",
            ]),
            ("PatchgramChannel", [
                "disableChannelJoinedMessage",
                "rememberSendAsPeer",
            ]),
            ("PatchgramClipboard", [
                "enableCopyProtectedContent",
            ]),
            ("PatchgramClock", [
                "secondsInBubbles",
                "secondsInChatList",
                "secondsInLastSeen",
                "secondsInOtherPlaces",
                "forwardedOriginalDate",
                "nftPurchaseDatePrices",
                "recentChatsEnabled",
                "secondsInMessages",
                "sendMessagesWithDelay",
                "showChannelJoinedDate",
                "showRegistrationDate",
                "skipGiftUpgradeRolling",
                "stickerTimestamp",
            ]),
            ("PatchgramCompact", [
                "compactChatList",
            ]),
            ("PatchgramContext", [
                "contextMenuHiddenActions",
                "contextMenuOrder",
                "newDesignChatContextMenu",
            ]),
            ("PatchgramCustomBackground", [
                "disableCustomBackground",
            ]),
            ("PatchgramCustomVF", [
                "hideCustomVerification",
            ]),
            ("PatchgramDownload", [
                "downloadBoost",
                "enableProtectedStories",
                "tikTokDownloadType",
            ]),
            ("PatchgramDrafts", [
                "localDrafts",
            ]),
            ("PatchgramEmbed", [
                "contextShowEmbed",
                "giftEmbed",
            ]),
            ("PatchgramEmoji", [
                "emojiTabFirst",
                "keyboardEmojiButton",
                "standardEmojisFirst",
                "stickerSize",
                "suggestReactions",
            ]),
            ("PatchgramExtendedPencil", [
                "editedMessageIconColor",
                "editedMessageOpacity",
            ]),
            ("PatchgramExtendedTrash", [
                "deletedMessageIconColor",
                "deletedMessageOpacity",
            ]),
            ("PatchgramFlame", [
                "contextShowBurn",
            ]),
            ("PatchgramFolder", [
                "openLastFolder",
            ]),
            ("PatchgramGifts", [
                "chooseGiftRecipients",
                "disableCustomGifts",
                "disablePaidVisualsGifts",
                "giftCart",
                "keyboardGiftButton",
                "showGiftIds",
            ]),
            ("PatchgramGlass", [
                "newDesignGlassLevel",
                "newDesignGlassSyncSystem",
                "newDesignTelegramGlass",
            ]),
            ("PatchgramHD", [
                "roundVideoHD",
                "sendMediaInHighQuality",
            ]),
            ("PatchgramHiddenGift", [
                "giftGridMode",
            ]),
            ("PatchgramID", [
                "myProfileHideId",
                "myProfileHideIdOnCapture",
                "otherProfileHideId",
                "otherProfileHideIdFull",
                "otherProfileHideIdOnCapture",
                "showProfileId",
            ]),
            ("PatchgramInfinity", [
                "unlimitedAccounts",
            ]),
            ("PatchgramLink", [
                "hidePreviewLinks",
                "tikTokSourceLink",
            ]),
            ("PatchgramList", [
                "disableSimilarChannels",
                "newDesignChatList",
                "pullToNextTopic",
                "recentChatsTypes",
            ]),
            ("PatchgramLogo", [
                "contextShowPatchgram",
            ]),
            ("PatchgramManagerGifts", [
                "giftManager",
            ]),
            ("PatchgramMessage", [
                "chatsTabIcon",
                "tikTokRichMessage",
                "newDesignMessage",
                "tabBarBadgeChats",
            ]),
            ("PatchgramMic", [
                "voiceOriginTargetId",
            ]),
            ("PatchgramMoney", [
                "disablePaidVisualsStars",
                "moneyBalancePrecision",
                "moneyShowAllBalanceButton",
            ]),
            ("PatchgramMoneyNotifications", [
                "disablePaidVisualsMoney",
                "hideMoneyNotifications",
                "hideMyProfileVisualBalance",
                "hideOtherProfilesVisualBalance",
                "nftCollectiblePrices",
                "nftCollectiblePricesCurrency",
            ]),
            ("PatchgramMultiply", [
                "multiGiftSending",
            ]),
            ("PatchgramNotification", [
                "hideMentionNotifications",
                "hideNotificationAccountName",
                "hideReactionNotifications",
                "newDesignAlerts",
            ]),
            ("PatchgramNotify", [
                "alwaysOfflineSendWarning",
                "readActionsConfirmReceipt",
                "confirmBeforeSendingGIFs",
                "confirmBeforeSendingStickers",
                "confirmBeforeSendingVoiceAndRoundMessages",
                "folderBadge",
                "hiddenNotificationSelection",
                "hideNotificationsEnabled",
                "recentChatsBadges",
                "tabBarBadgeSettings",
            ]),
            ("PatchgramOffline", [
                "alwaysOffline",
            ]),
            ("PatchgramOldDesign", [
                "useOldDesign",
            ]),
            ("PatchgramPen", [
                "doubleTapToEditMessages",
                "saveEditHistory",
            ]),
            ("PatchgramPhone", [
                "callsTabIcon",
                "myProfileHidePhone",
                "myProfileHidePhoneOnCapture",
                "otherProfileHidePhone",
                "otherProfileHidePhoneFull",
                "otherProfileHidePhoneOnCapture",
            ]),
            ("PatchgramPhoto", [
                "storyPoster",
            ]),
            ("PatchgramProfileDesign", [
                "newDesignProfile",
                "newDesignProfileStyle",
                "newProfileDesign",
            ]),
            ("PatchgramRating", [
                "disablePaidVisualsRating",
                "ratingDefaultView",
            ]),
            ("PatchgramRecentChatsMode", [
                "recentChatsMode",
            ]),
            ("PatchgramRedo3D", [
                "redo3DEnabled",
            ]),
            ("PatchgramSearch", [
                "searchInGifts",
            ]),
            ("PatchgramSelectCamera", [
                "roundVideoSelectCamera",
            ]),
            ("PatchgramServer", [
                "serverSuggestedReactions",
                "showDataCenter",
                "showDataCenterWithId",
                "whois",
            ]),
            ("PatchgramSettings", [
                "hiddenSettingsRows",
            ]),
            ("PatchgramShield", [
                "callConfirmation",
                "hideBlockedMessages",
                "walletSecretCaptureProtection",
            ]),
            ("PatchgramShot", [
                "disableWidgets",
                "shot",
                "shotGoldenFrame",
                "shotOwnMessagesAsIncoming",
                "shotQuickAccess",
                "shotScale",
                "shotShowBackground",
                "shotShowButtons",
                "shotShowComments",
                "shotShowForwards",
                "shotShowLinkPreviews",
                "shotShowNames",
                "shotShowReactions",
                "shotShowReplies",
                "shotShowSpoilers",
                "shotShowTime",
                "shotShowUserpics",
                "shotShowVia",
                "shotShowViews",
                "shotTheme",
            ]),
            ("PatchgramShow", [
                "exactViewCounts",
                "galleryCameraPreview",
                "newDesignChatNavigation",
                "readMessagesOnAction",
                "showMediaOrigin",
                "showVoiceOrigin",
            ]),
            ("PatchgramMenuSettings", [
                "settingsTabIcon",
                "newDesignSettings",
            ]),
            ("PatchgramNewsOutline", [
                "newsTabIcon",
                "showNewsTab",
            ]),
            ("PatchgramSoundpad", [
                "contextShowSaveForSoundpad",
                "soundpad",
                "soundpadMonitorVolume",
                "soundpadRouting",
            ]),
            ("PatchgramSpace", [
                "smallerFolderSpacing",
                "wideTabBar",
            ]),
            ("PatchgramStorage", [
                "extendedCacheAutoRemoveChannelHours",
                "extendedCacheAutoRemoveExcludedKinds",
                "extendedCacheAutoRemoveGroupHours",
                "extendedCacheAutoRemovePrivateHours",
                "extendedCacheLimitMegabytes",
            ]),
            ("PatchgramStories", [
                "newDesignProfilePosts",
            ]),
            ("PatchgramStoryHide", [
                "disableAds",
                "disableAllPaidVisuals",
                "disableMediaSpoilers",
                "disableProxySponsor",
                "disableReadMessages",
                "disableTextSpoilers",
                "disableWritingStatus",
                "hideAllChats",
                "hideMyStoryView",
                "hidePhone",
                "hideReactions",
                "hideStories",
                "hideSuggestedReactions",
            ]),
            ("PatchgramStoryRepost", [
                "newDesignShareStories",
                "showRepostToStory",
            ]),
            ("PatchgramStorySwipe", [
                "disableSwipeToRecordStory",
            ]),
            ("PatchgramStoryWarn", [
                "warnBeforeViewingStories",
            ]),
            ("PatchgramTTL", [
                "disableTTL",
                "keyboardTTLButton",
            ]),
            ("PatchgramText", [
                "tikTokDescription",
                "adminRankColor",
                "allChatsTitle",
                "fixInvisibleName",
                "lowercaseInterface",
                "myProfileHideUsernames",
                "myProfileHideUsernamesOnCapture",
                "newDesignChatTitle",
                "otherProfileHideUsernames",
                "otherProfileHideUsernamesFull",
                "otherProfileHideUsernamesOnCapture",
                "ownerRankColor",
                "showTabNames",
            ]),
            ("PatchgramTikTok", [
                "downloadTikTokFromLink",
            ]),
            ("PatchgramTranslate", [
                "menuLanguage",
                "menuLanguageAutomatic",
                "quickTranslateButton",
                "translationService",
            ]),
            ("PatchgramTrash", [
                "messageDeletionEffects",
                "saveDeletedMessages",
                "swipeToDeleteChat",
            ]),
            ("PatchgramTwitter", [
                "instantViewForXPost",
            ]),
            ("PatchgramUp", [
                "hideExpandInputButton",
                "newDesignShareSheet",
            ]),
            ("PatchgramUpload", [
                "keyboardAttachButton",
                "newDesignChatAttachButton",
                "uploadBoost",
            ]),
            ("PatchgramVoiceToText", [
                "hideTranscriptionButton",
                "transcriptionService",
            ]),
            ("PatchgramWelcome", [
                "disableWelcomeMessage",
            ]),
            ("Chat/Context Menu/Add", [
                "addCaptionForSticker",
            ]),
            ("Chat/Context Menu/Copy", [
                "contextShowCopyStickerId",
            ]),
            ("Chat/Context Menu/Edit", [
                "contextShowEditSticker",
            ]),
            ("Chat/Context Menu/Fave", [
                "contextShowAddToFavorites",
                "contextShowSaveToCloud",
            ]),
            ("Chat/Context Menu/Forward", [
                "contextShowHideForwardName",
                "showForwardCounts",
            ]),
            ("Chat/Context Menu/Message", [
                "contextShowSendLogs",
            ]),
            ("Chat/Context Menu/MarkAsRead", [
                "readActionsMessageMenu",
                "readActionsMessageMenuAlways",
            ]),
            ("Chat/Context Menu/Mention", [
                "readActionsChatListMentions",
            ]),
            ("Chat/Context Menu/Pin", [
                "contextShowPin",
                "unlimitedPinnedChats",
            ]),
            ("Chat/Context Menu/Stars", [
                "disablePaidVisualsPremium",
                "ratingShowRemaining",
            ]),
            ("Chat/Context Menu/Reactions", [
                "readActionsChatListReactions",
            ]),
            ("Chat/Context Menu/Read", [
                "readActionsChatListReceipt",
            ]),
            ("Chat/Context Menu/ReadAll", [
                "readActionsReadAllChats",
            ]),
            ("Chat/Context Menu/Replies", [
                "contextShowMessageReplies",
            ]),
            ("Chat/Context Menu/Reply", [
                "chatListSwipeOptions",
                "contextShowReply",
            ]),
            ("Chat/Context Menu/Report", [
                "contextShowReport",
            ]),
            ("Chat/Context Menu/Restrict", [
                "contextShowRestrict",
            ]),
            ("Chat/Context Menu/Save", [
                "contextShowSaveMedia",
            ]),
            ("Chat/Context Menu/SelectAll", [
                "contextShowSelectFromUser",
            ]),
            ("Chat/Context Menu/Sticker", [
                "contextShowViewStickerSet",
            ]),
            ("Chat/Input/Text/IconMicrophone", [
                "roundVideoRecordingButton",
                "voiceRecordingButton",
            ]),
            ("Chat/NavigateToReactions", [
                "doubleTapReactions",
            ]),
            ("system:circle.circle.fill", [
                "blackHoleDeletion",
            ]),
            ("system:person.crop.circle.badge", [
                "chatAvatarOnlineIndicator",
            ]),
            ("system:sidebar.left", [
                "duoChatListBesideChats",
            ]),
            ("system:snowflake", [
                "chatSnowfall",
                "chatBackgroundEffect",
            ]),
            ("system:hand.tap", [
                "openMessageMenuOnTap",
            ]),
            ("system:play.rectangle", [
                "openVideoFilesInGallery",
            ]),
            ("system:bold.italic.underline", [
                "formattingToolbar",
            ]),
            ("system:at", [
                "sendInlineResultsWithoutVia",
            ]),
            ("PatchgramChatLink", [
                "chatLinksEnabled",
            ]),
            ("PatchgramChatExport", [
                "chatExport",
            ]),
        ]
        return Dictionary(uniqueKeysWithValues: groups.flatMap { name, keys in
            keys.map { ($0, name) }
        })
    }()

    static func name(for key: String) -> String {
        return names[key] ?? "PatchgramSettings"
    }
}
