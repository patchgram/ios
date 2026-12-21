import Foundation
import UIKit
import Display
import AccountContext
import TelegramPresentationData
import TelegramCore
import PeerInfoUI
import TextFormat
import PhoneNumberFormat
import SwiftSignalKit
import TelegramStringFormatting
import AsyncDisplayKit
import LocationResources
import AttachmentUI
import WebUI
import AvatarNode
import PeerNameColorItem
import BoostLevelIconComponent
import PatchgramLegacyUI
import PatchgramPeerInfoUI
import TooltipUI
import LocalizedPeerData
import PeerInfoData

private let enabledPublicBioEntities: EnabledEntityTypes = [.allUrl, .mention, .hashtag]
private let enabledPrivateBioEntities: EnabledEntityTypes = [.internalUrl, .mention, .hashtag]

// Patchgram: the city each Telegram data centre lives in (from the public DC list), used
// to annotate the profile "dc" row. Unknown ids fall back to no city.
// Patchgram "Collectible Prices": the price a collectible was bought for, once known, in the currency
// the settings ask for. A GRAM amount is drawn after the GRAM icon; a USD one carries its own "$".
private struct PatchgramCollectiblePriceText {
    let text: String
    let hasGramIcon: Bool
}

private func patchgramCollectiblePrice(context: AccountContext, subject: PatchgramCollectiblePriceStore.Subject, presentationData: PresentationData) -> PatchgramCollectiblePriceText? {
    guard PatchgramRuntime.nftCollectiblePrices, let amount = PatchgramCollectiblePriceStore.shared.cachedAmount(accountPeerId: context.account.peerId, subject: subject) else {
        return nil
    }
    switch amount {
    case let .gram(nano):
        return PatchgramCollectiblePriceText(text: formatTonAmountText(nano, dateTimeFormat: presentationData.dateTimeFormat), hasGramIcon: true)
    case let .usd(cents):
        return PatchgramCollectiblePriceText(text: formatTonUsdValue(cents, divide: false, rate: 0.01, dateTimeFormat: presentationData.dateTimeFormat), hasGramIcon: false)
    }
}

// Appends " (<GRAM icon><amount>)" or " ($<amount>)" to `text`. `linkStart` is where the username it
// belongs to starts, so the username and its price open as one link.
private func patchgramAppendCollectiblePrice(_ text: inout String, price: PatchgramCollectiblePriceText, linkStart: Int? = nil, mention: String? = nil) -> PeerInfoScreenLabeledValuePrice {
    let start = (text as NSString).length
    let tag = price.hasGramIcon ? "(#\(price.text))" : "(\(price.text))"
    text += " " + tag
    let priceRange = NSRange(location: start + 1, length: (tag as NSString).length)
    let iconRange: NSRange? = price.hasGramIcon ? NSRange(location: start + 2, length: 1) : nil
    let linkRange = linkStart.map { NSRange(location: $0, length: priceRange.location + priceRange.length - $0) }
    return PeerInfoScreenLabeledValuePrice(priceRange: priceRange, iconRange: iconRange, linkRange: linkRange, linkedMention: mention)
}

// The "also @a, @b" line under a username, with each collectible username followed by its price.
private func patchgramAdditionalUsernames(_ usernames: [String], context: AccountContext, presentationData: PresentationData) -> (String, [PeerInfoScreenLabeledValuePrice])? {
    guard !usernames.isEmpty else {
        return nil
    }
    var list = ""
    var prices: [PeerInfoScreenLabeledValuePrice] = []
    for username in usernames {
        if !list.isEmpty {
            list += ", "
        }
        let mention = "@\(username)"
        let start = (list as NSString).length
        list += mention
        if let price = patchgramCollectiblePrice(context: context, subject: .username(username), presentationData: presentationData) {
            prices.append(patchgramAppendCollectiblePrice(&list, price: price, linkStart: start, mention: mention))
        }
    }
    let formatted = presentationData.strings.Profile_AdditionalUsernames(list)
    if prices.isEmpty {
        return (formatted.string, [])
    }
    guard let listRange = formatted.ranges.first?.range else {
        let plain = presentationData.strings.Profile_AdditionalUsernames(usernames.map { "@\($0)" }.joined(separator: ", ")).string
        return (plain, [])
    }
    let offset = listRange.location
    func shifted(_ range: NSRange) -> NSRange {
        return NSRange(location: range.location + offset, length: range.length)
    }
    return (formatted.string, prices.map { price in
        PeerInfoScreenLabeledValuePrice(priceRange: shifted(price.priceRange), iconRange: price.iconRange.map(shifted), linkRange: price.linkRange.map(shifted), linkedMention: price.linkedMention)
    })
}

private func patchgramDataCenterCity(_ dcId: Int) -> String? {
    switch dcId {
    case 1, 3:
        return "Miami, FL, USA"
    case 2, 4:
        return "Amsterdam, NL"
    case 5:
        return "Singapore, SG"
    default:
        return nil
    }
}

/// Use the badge's custom emoji in the same attributed-text path as Telegram verification.
/// Old granted items without an emoji keep the legacy image icon.
private func patchgramVerificationFooterIcon(_ verification: PatchgramVerification) -> (PeerInfoScreenCommentItem.Icon?, NSAttributedString?) {
    guard let fileId = verification.descriptionItem?.customEmojiFileId else {
        return (.patchgram, nil)
    }
    let prefix = NSMutableAttributedString(string: "  ")
    prefix.addAttribute(ChatTextInputAttributes.customEmoji,
        value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: fileId, file: nil),
        range: NSMakeRange(0, 1))
    return (nil, prefix)
}

/// The profile footer follows the first badge before the name, otherwise the first after it.
/// `nil` when that badge has no description.
private func patchgramVerificationFooterText(_ verification: PatchgramVerification, peer: EnginePeer?, presentationData: PresentationData) -> String? {
    let defaultDescription = verification.kind == .developer
        ? PatchgramVerificationConfiguration.developerDescriptionSuffix
        : PatchgramVerificationConfiguration.supporterDescription
    guard let template = verification.descriptionTemplate(defaultEntitlementDescription: defaultDescription) else {
        return nil
    }
    let description = patchgramBadgeDescription(template, peer: peer, strings: presentationData.strings, nameDisplayOrder: presentationData.nameDisplayOrder)
    // Learn More offers the reader a badge to buy, so it follows the purchasable tiers only.
    if verification.tier.isPurchasable {
        return "\(description) [\(PatchgramVerificationConfiguration.learnMoreTitle)](\(PatchgramVerificationConfiguration.learnMoreURL))"
    }
    return description
}

private func peerVerificationDescriptionEntities(_ verification: PeerVerification) -> [MessageTextEntity] {
    var result = verification.descriptionEntities
    for entity in generateTextEntities(verification.description, enabledTypes: [.allUrl]) {
        let hasOverlappingLink = result.contains(where: { current in
            switch current.type {
            case .Url, .TextUrl, .Email:
                return current.range.overlaps(entity.range)
            default:
                return false
            }
        })
        if !hasOverlappingLink {
            result.append(entity)
        }
    }
    return result
}

enum InfoSection: Int, CaseIterable {
    case unofficial
    // Patchgram (matching Swiftgram placement): id/dc block renders above the phone/username block.
    case idInfo
    // Patchgram: join dates in a block of their own — this account's membership of the channel or
    // group being shown, and a member's membership of the chat their profile was opened from.
    case patchgramJoined
    case community
    case calls
    case personalChannel
    case peerInfo
    case agentProviders
    case balances
    case permissions
    case peerInfoTrailing
    case peerSettings
    case peerMembers
    case channelMonoforum
    case botAffiliateProgram
}

func infoItems(
    data: PeerInfoScreenData?,
    context: AccountContext,
    presentationData: PresentationData,
    interaction: PeerInfoInteraction,
    reactionSourceMessageId: EngineMessage.Id?,
    canDeleteReaction: Bool,
    callMessages: [EngineMessage],
    chatLocation: ChatLocation,
    isOpenedFromChat: Bool,
    isMyProfile: Bool,
    // Patchgram: when this peer joined the group or channel the profile was opened from, with that
    // chat's title. Nil whenever there is no such chat behind the profile.
    patchgramMemberJoined: (title: String, timestamp: Int32)?
) -> [(AnyHashable, [PeerInfoScreenItem])] {
    guard let data = data else {
        return []
    }
    
    var currentPeerInfoSection: InfoSection = .peerInfo
        
    var items: [InfoSection: [PeerInfoScreenItem]] = [:]
    for section in InfoSection.allCases {
        items[section] = []
    }
    
    let bioContextAction: (ASDisplayNode, ContextGesture?, CGPoint?) -> Void = { node, gesture, _ in
        interaction.openBioContextMenu(node, gesture)
    }
    let noteContextAction: (ASDisplayNode, ContextGesture?, CGPoint?) -> Void = { node, gesture, _ in
        interaction.openNoteContextMenu(node, gesture)
    }
    let bioLinkAction: (TextLinkItemActionType, TextLinkItem, ASDisplayNode, CGRect?, Promise<Bool>?) -> Void = { action, item, node, rect, _ in
        interaction.performBioLinkAction(action, item, node, rect)
    }
    let workingHoursContextAction: (ASDisplayNode, ContextGesture?, CGPoint?) -> Void = { node, gesture, _ in
        interaction.openWorkingHoursContextMenu(node, gesture)
    }
    let businessLocationContextAction: (ASDisplayNode, ContextGesture?, CGPoint?) -> Void = { node, gesture, _ in
        interaction.openBusinessLocationContextMenu(node, gesture)
    }
    let birthdayContextAction: (ASDisplayNode, ContextGesture?, CGPoint?) -> Void = { node, gesture, _ in
        interaction.openBirthdayContextMenu(node, gesture)
    }
    
    if case let .user(user) = data.peer {
        let ItemCallList = 1000
        let ItemPersonalChannelHeader = 2000
        let ItemPersonalChannel = 2001
        let ItemPhoneNumber = 3000
        let ItemUsername = 3001
        let ItemBirthdate = 3002
        let ItemAbout = 3003
        let ItemNote = 3004
        let ItemAppFooter = 3005
        let ItemAffiliate = 4000
        let ItemAffiliateInfo = 4001
        let ItemBusinessHours = 5000
        let ItemLocation = 5001
        let ItemAddToContacts = 6000
        let ItemDeleteReaction = 6001
        let ItemReport = 6002
        let ItemBlock = 6003
        let ItemEncryptionKey = 6004
        let ItemBalanceHeader = 7000
        let ItemBalanceTon = 7001
        let ItemBalanceStars = 7002
        let ItemBotPermissionsHeader = 8000
        let ItemBotPermissionsEmojiStatus = 8001
        let ItemBotPermissionsLocation = 8002
        let ItemBotPermissionsBiometry = 8003
        let ItemBotPermissionsCamera = 8004
        let ItemBotPermissionsMicrophone = 8005
        let ItemBotSettings = 9000
        let ItemBotReport = 9001
        let ItemBotAddToChat = 9002
        let ItemBotAddToChatInfo = 9003
        let ItemBotInviteUsers = 9005
        let ItemVerification = 9004
        // Its own id: a section keys its item nodes by id, and upstream's `ItemBotInviteUsers` took 9005. Sharing
        // it, the footer reused the Invite to Bot row's node, moved it a row down under the tabs and left an empty
        // row in its place on Patchgram-verified bots.
        let ItemPatchgramVerification = 9006

        var patchgramVerificationItem: PeerInfoScreenItem?
        let ItemAgentInfo = 9100
        let ItemAgentAddProvider = 9101
        let ItemAgentProvidersInfo = 9102
        let ItemCommunity = 10000
        
        if let cachedUserData = data.cachedData as? CachedUserData, cachedUserData.flags.contains(.unofficialSecurityRisk) {
            items[.unofficial]!.append(PeerInfoScreenInfoItem(id: 0, title: "", text: .plain(presentationData.strings.PeerInfo_UnofficialSecurityRisk(EnginePeer(user).compactDisplayTitle).string), style: .compact, linkAction: nil))
        }
        
        if !callMessages.isEmpty {
            items[.calls]!.append(PeerInfoScreenCallListItem(id: ItemCallList, messages: callMessages))
        }
        
        if let personalChannel = data.personalChannel {
            let peerId = personalChannel.peer.peerId
            var label: String?
            if let subscriberCount = personalChannel.subscriberCount {
                label = presentationData.strings.Conversation_StatusSubscribers(Int32(subscriberCount))
            }
            items[.personalChannel]?.append(PeerInfoScreenHeaderItem(id: ItemPersonalChannelHeader, text: presentationData.strings.Profile_PersonalChannelSectionTitle, label: label))
            items[.personalChannel]?.append(PeerInfoScreenPersonalChannelItem(id: ItemPersonalChannel, context: context, data: personalChannel, controller: { [weak interaction] in
                guard let interaction else {
                    return nil
                }
                return interaction.getController()
            }, action: { [weak interaction] in
                guard let interaction else {
                    return
                }
                interaction.openChat(peerId)
            }))
        }
        
        if let linkedCommunityData = data.linkedCommunityData {
            items[.community]!.append(PeerInfoScreenCommunityItem(
                id: ItemCommunity,
                context: context,
                community: linkedCommunityData.peer,
                chatCount: linkedCommunityData.cachedData?.linkedPeers.count,
                action: {
                    guard let controller = interaction.getController() else {
                        return
                    }
                    let communityController = context.sharedContext.makeCommunityViewScreen(context: context, communityId: linkedCommunityData.peer.id, mode: .sheet)
                    controller.push(communityController)
                }
            ))
        }
        
        // Patchgram "Other Profiles": the spoiler covering a value the user chose to keep out of sight.
    // Empty for their own profile — the switches above govern that, and hiding your own data from
    // yourself protects nobody.
    func patchgramSpoilerEntities(_ text: String, hidden: Bool) -> [MessageTextEntity] {
        guard hidden, !text.isEmpty else {
            return []
        }
        return [MessageTextEntity(range: 0 ..< (text as NSString).length, type: .Spoiler)]
    }
    let patchgramIsOtherProfile = user.id != context.account.peerId
    // Patchgram: the same three coverings exist twice — once for other people's profiles, once for
    // this account's own — so each site asks whose profile it is drawing rather than assuming.
    let patchgramHidePhone = patchgramIsOtherProfile ? PatchgramRuntime.otherProfileHidePhone : PatchgramRuntime.myProfileHidePhone
    let patchgramHidePhoneOnCapture = patchgramIsOtherProfile ? PatchgramRuntime.otherProfileHidePhoneOnCapture : PatchgramRuntime.myProfileHidePhoneOnCapture
    let patchgramHideUsernames = patchgramIsOtherProfile ? PatchgramRuntime.otherProfileHideUsernames : PatchgramRuntime.myProfileHideUsernames
    let patchgramHideUsernamesOnCapture = patchgramIsOtherProfile ? PatchgramRuntime.otherProfileHideUsernamesOnCapture : PatchgramRuntime.myProfileHideUsernamesOnCapture

    // Patchgram: "Full" leaves the row out of the profile altogether, rather than covering what it
    // says. Each side has its own switch for it — "Hide Phone" above Profiles for this account,
    // these three for everybody else.
    let patchgramHidePhoneFull = patchgramIsOtherProfile ? PatchgramRuntime.otherProfileHidePhoneFull : PatchgramRuntime.hidePhone
    let patchgramHideUsernamesFull = patchgramIsOtherProfile && PatchgramRuntime.otherProfileHideUsernamesFull

    // Patchgram "Hide Phone": hide the phone row entirely in the current account's own profile.
        if let phone = user.phone, !patchgramHidePhoneFull {
            let formattedPhone = formatPhoneNumber(context: context, number: phone)
            let label: String
            if formattedPhone.hasPrefix("+888 ") {
                label = presentationData.strings.UserInfo_AnonymousNumberLabel
            } else {
                label = presentationData.strings.ContactInfo_PhoneLabelMobile
            }
            var patchgramPhoneText = formattedPhone
            var patchgramPhonePrices: [PeerInfoScreenLabeledValuePrice] = []
            if PatchgramCollectiblePriceStore.Subject.isCollectiblePhoneNumber(phone), let price = patchgramCollectiblePrice(context: context, subject: .phoneNumber(phone), presentationData: presentationData) {
                patchgramPhonePrices.append(patchgramAppendCollectiblePrice(&patchgramPhoneText, price: price))
            }
            let patchgramPhoneEntities = patchgramSpoilerEntities(patchgramPhoneText, hidden: patchgramHidePhone)
            items[currentPeerInfoSection]!.append(PeerInfoScreenLabeledValueItem(id: ItemPhoneNumber, label: label, text: patchgramPhoneText, entities: patchgramPhoneEntities, prices: patchgramPhonePrices, handleSpoilers: !patchgramPhoneEntities.isEmpty, isCaptureProtected: patchgramHidePhoneOnCapture, textColor: .accent, action: { node, progress in
                interaction.openPhone(phone, node, nil, progress)
            }, longTapAction: nil, contextAction: { node, gesture, _ in
                interaction.openPhone(phone, node, gesture, nil)
            }, requestLayout: { animated in
                interaction.requestLayout(animated)
            }))
        }
        if let mainUsername = user.addressName, !patchgramHideUsernamesFull {
            let usernames = user.usernames.filter { $0.isActive && $0.username != mainUsername }
            let patchgramAdditional = patchgramAdditionalUsernames(usernames.map { $0.username }, context: context, presentationData: presentationData)
            let additionalUsernames: String? = patchgramAdditional?.0

            var patchgramUsernameText = "@\(mainUsername)"
            var patchgramUsernamePrices: [PeerInfoScreenLabeledValuePrice] = []
            if let price = patchgramCollectiblePrice(context: context, subject: .username(mainUsername), presentationData: presentationData) {
                patchgramUsernamePrices.append(patchgramAppendCollectiblePrice(&patchgramUsernameText, price: price))
            }
            
            items[currentPeerInfoSection]!.append(
                PeerInfoScreenLabeledValueItem(
                    id: ItemUsername,
                    label: presentationData.strings.Profile_Username,
                    text: patchgramUsernameText,
                    entities: patchgramSpoilerEntities(patchgramUsernameText, hidden: patchgramHideUsernames),
                    additionalText: additionalUsernames,
                    prices: patchgramUsernamePrices,
                    additionalPrices: patchgramAdditional?.1 ?? [],
                    handleSpoilers: patchgramHideUsernames,
                    isCaptureProtected: patchgramHideUsernamesOnCapture,
                    textColor: .accent,
                    icon: .qrCode,
                    action: { _, progress in
                        interaction.openUsername(mainUsername, true, progress)
                    }, linkItemAction: { type, item, _, _, progress in
                        if case .tap = type {
                            if case let .mention(username) = item {
                                interaction.openUsername(String(username[username.index(username.startIndex, offsetBy: 1)...]), false, progress)
                            }
                        }
                    }, iconAction: {
                        interaction.openQrCode()
                    }, contextAction: { node, gesture, _ in
                        interaction.openUsernameContextMenu(node, gesture)
                    }, requestLayout: { animated in
                        interaction.requestLayout(animated)
                    }
                )
            )
        }

        if isMyProfile, user.isPatchgramVerified, !PatchgramRuntime.disableVisualBadge, let verification = user.patchgramVerification, let text = patchgramVerificationFooterText(verification, peer: data.peer, presentationData: presentationData) {
            let (badgeIcon, badgePrefix) = patchgramVerificationFooterIcon(verification)
            patchgramVerificationItem = PeerInfoScreenCommentItem(id: ItemPatchgramVerification, icon: badgeIcon, text: text, attributedPrefix: badgePrefix, useAccentLinkColor: true, linkAction: { action in
                if case .tap = action, let controller = interaction.getController() {
                    controller.push(PatchgramVerificationInfoScreen(context: context))
                }
            })
        }

        if let cachedData = data.cachedData as? CachedUserData {
            if let birthday = cachedData.birthday {
                let isBirthdayToday = hasBirthdayToday(birthday: birthday)
                
                var birthdayAction: ((ASDisplayNode, Promise<Bool>?) -> Void)?
                if isMyProfile {
                    birthdayAction = { node, _ in
                        birthdayContextAction(node, nil, nil)
                    }
                } else if isBirthdayToday && cachedData.disallowedGifts != TelegramDisallowedGifts.All {
                    birthdayAction = { _, _ in
                        interaction.openPremiumGift()
                    }
                }
                
                items[currentPeerInfoSection]!.append(PeerInfoScreenLabeledValueItem(id: ItemBirthdate, context: context, label: isBirthdayToday ? presentationData.strings.UserInfo_BirthdayToday : presentationData.strings.UserInfo_Birthday, text: stringForCompactBirthday(birthday, strings: presentationData.strings, showAge: true), textColor: .primary, leftIcon: isBirthdayToday ? .birthday : nil, icon: isBirthdayToday ? .premiumGift : nil, action: birthdayAction, longTapAction: nil, iconAction: {
                    interaction.openPremiumGift()
                }, contextAction: birthdayContextAction, requestLayout: { _ in
                }))
            }
            
            var hasAbout = false
            if let about = cachedData.about, !about.isEmpty {
                hasAbout = true
            }
            var hasNote = false
            if let note = cachedData.note, !note.text.isEmpty {
                hasNote = true
            }
            
            var hasWebApp = false
            if let botInfo = user.botInfo, botInfo.flags.contains(.hasWebApp) {
                hasWebApp = true
            }
            
            // An agent bot asks for a key until one is connected, then lists the connected providers.
            var agentKeys: [EngineAgentProviderKey]?
            if data.agentSettingsContext != nil, let settings = data.agentState?.settings {
                agentKeys = settings.keys
            }
            let hasAgentKeyButton = agentKeys?.isEmpty == true
            
            if user.isFake {
                items[currentPeerInfoSection]!.append(PeerInfoScreenLabeledValueItem(id: ItemAbout, label: "", text: user.botInfo != nil ? presentationData.strings.UserInfo_FakeBotWarning : presentationData.strings.UserInfo_FakeUserWarning, textColor: .primary, textBehavior: .multiLine(maxLines: 100, enabledEntities: user.botInfo != nil ? enabledPrivateBioEntities : []), action: nil, requestLayout: { animated in
                    interaction.requestLayout(animated)
                }))
            } else if user.isScam {
                items[currentPeerInfoSection]!.append(PeerInfoScreenLabeledValueItem(id: ItemAbout, label: user.botInfo == nil ? presentationData.strings.Profile_About : presentationData.strings.Profile_BotInfo, text: user.botInfo != nil ? presentationData.strings.UserInfo_ScamBotWarning : presentationData.strings.UserInfo_ScamUserWarning, textColor: .primary, textBehavior: .multiLine(maxLines: 100, enabledEntities: user.botInfo != nil ? enabledPrivateBioEntities : []), action: nil, requestLayout: { animated in
                    interaction.requestLayout(animated)
                }))
            } else if hasAbout || hasNote || hasWebApp || hasAgentKeyButton {
                var actionButton: PeerInfoScreenLabeledValueItem.Button?
                if hasAgentKeyButton {
                    actionButton = PeerInfoScreenLabeledValueItem.Button(title: presentationData.strings.Agent_AddKey, action: {
                        interaction.openAgentConnect()
                    })
                } else if hasWebApp {
                    actionButton = PeerInfoScreenLabeledValueItem.Button(title: presentationData.strings.PeerInfo_OpenAppButton, action: {
                        guard let parentController = interaction.getController() else {
                            return
                        }
                        
                        if let navigationController = parentController.navigationController as? NavigationController, let minimizedContainer = navigationController.minimizedContainer {
                            for controller in minimizedContainer.controllers {
                                if let controller = controller as? AttachmentController, let mainController = controller.mainController as? WebAppController, mainController.botId == user.id && mainController.source == .generic {
                                    navigationController.maximizeViewController(controller, animated: true)
                                    return
                                }
                            }
                        }
                        
                        context.sharedContext.openWebApp(
                            context: context,
                            parentController: parentController,
                            updatedPresentationData: nil,
                            botPeer: .user(user),
                            chatPeer: nil,
                            threadId: nil,
                            buttonText: "",
                            url: "",
                            simple: true,
                            source: .generic,
                            skipTermsOfService: true,
                            payload: nil,
                            verifyAgeCompletion: nil
                        )
                    })
                }
                
                if hasAbout || hasWebApp || hasAgentKeyButton {
                    var label: String = ""
                    if let about = cachedData.about, !about.isEmpty {
                        label = user.botInfo == nil ? presentationData.strings.Profile_About : presentationData.strings.Profile_BotInfo
                    }
                    items[currentPeerInfoSection]!.append(PeerInfoScreenLabeledValueItem(id: ItemAbout, label: label, text: cachedData.about ?? "", textColor: .primary, textBehavior: .multiLine(maxLines: 100, enabledEntities: user.isPremium ? enabledPublicBioEntities : enabledPrivateBioEntities), action: isMyProfile ? { node, _ in
                        bioContextAction(node, nil, nil)
                    } : nil, linkItemAction: bioLinkAction, button: actionButton, contextAction: bioContextAction, requestLayout: { animated in
                        interaction.requestLayout(animated)
                    }))
                }
                
                if let note = cachedData.note, !note.text.isEmpty {
                    var entities = note.entities
                    if context.isPremium {
                        entities = generateTextEntities(note.text, enabledTypes: [.mention, .hashtag, .allUrl], currentEntities: entities)
                    }
                    items[currentPeerInfoSection]!.append(PeerInfoScreenLabeledValueItem(id: ItemNote, label: presentationData.strings.PeerInfo_Notes, rightLabel: presentationData.strings.PeerInfo_NotesInfo, text: note.text, entities: entities, handleSpoilers: true, textColor: .primary, textBehavior: .multiLine(maxLines: 100, enabledEntities: []), action: nil, linkItemAction: bioLinkAction, button: nil, contextAction: noteContextAction, requestLayout: { animated in
                        interaction.requestLayout(animated)
                    }))
                }
                
                if hasAgentKeyButton {
                    items[currentPeerInfoSection]!.append(PeerInfoScreenCommentItem(id: ItemAgentInfo, text: presentationData.strings.Agent_AddKeyInfo))
                    
                    currentPeerInfoSection = .peerInfoTrailing
                } else if let botInfo = user.botInfo, botInfo.flags.contains(.canEdit) {
                    items[currentPeerInfoSection]!.append(PeerInfoScreenCommentItem(id: ItemAppFooter, text: presentationData.strings.PeerInfo_AppFooterAdmin, linkAction: { action in
                        if case let .tap(url) = action {
                            context.sharedContext.applicationBindings.openUrl(url)
                        }
                    }))
                    
                    currentPeerInfoSection = .peerInfoTrailing
                } else if actionButton != nil {
                    items[currentPeerInfoSection]!.append(PeerInfoScreenCommentItem(id: ItemAppFooter, text: presentationData.strings.PeerInfo_AppFooter, linkAction: { action in
                        if case let .tap(url) = action {
                            context.sharedContext.applicationBindings.openUrl(url)
                        }
                    }))
                    
                    currentPeerInfoSection = .peerInfoTrailing
                }
                
                if let agentKeys, !agentKeys.isEmpty {
                    let providers = data.agentState?.providers ?? []
                    for key in agentKeys {
                        let provider = providers.first(where: { $0.id == key.provider }) ?? EngineAgentProvider(id: key.provider, title: key.provider, vendor: "", keyUrl: "", modelsSearchable: false, iconEmojiId: nil)
                        let isActive = agentKeys.count > 1 && data.agentState?.settings?.activeProvider == key.provider
                        items[.agentProviders]!.append(PeerInfoScreenAgentProviderItem(id: "agent_\(key.provider)", context: context, provider: provider, isActive: isActive, action: agentKeys.count > 1 ? {
                            interaction.setAgentActiveProvider(key.provider)
                        } : nil, contextAction: { node, gesture in
                            interaction.openAgentProviderContextMenu(key.provider, node, gesture)
                        }))
                    }
                    let connectedIds = Set(agentKeys.map(\.provider))
                    if providers.contains(where: { !connectedIds.contains($0.id) }) {
                        items[.agentProviders]!.append(PeerInfoScreenActionItem(id: ItemAgentAddProvider, text: presentationData.strings.Agent_AddAnotherProvider, color: .accent, icon: generateTintedImage(image: UIImage(bundleImageName: "Chat/Input/Text/InputAIIcon"), color: presentationData.theme.list.itemAccentColor), alignment: .peerList, action: {
                            interaction.openAgentConnect()
                        }))
                    }
                    items[.agentProviders]!.append(PeerInfoScreenCommentItem(id: ItemAgentProvidersInfo, text: presentationData.strings.Agent_ProvidersInfo))
                    
                    currentPeerInfoSection = .peerInfoTrailing
                }
                
                if let botInfo = user.botInfo, botInfo.flags.contains(.canEdit) {
                } else {
                    if let starRefProgram = cachedData.starRefProgram, starRefProgram.endDate == nil {
                        var canJoinRefProgram = false
                        if let data = context.currentAppConfiguration.with({ $0 }).data, let value = data["starref_connect_allowed"] {
                            if let value = value as? Double {
                                canJoinRefProgram = value != 0.0
                            } else if let value = value as? Bool {
                                canJoinRefProgram = value
                            }
                        }
                        
                        if canJoinRefProgram {
                            if items[.botAffiliateProgram] == nil {
                                items[.botAffiliateProgram] = []
                            }
                            let programTitleValue: String
                            programTitleValue = "\(formatPermille(starRefProgram.commissionPermille))%"
                            items[.botAffiliateProgram]!.append(PeerInfoScreenDisclosureItem(id: ItemAffiliate, label: .labelBadge(programTitleValue), additionalBadgeLabel: nil, text: presentationData.strings.PeerInfo_ItemAffiliateProgram_Title, icon: PresentationResourcesSettings.affiliateProgram, action: {
                                interaction.editingOpenAffiliateProgram()
                            }))
                            items[.botAffiliateProgram]!.append(PeerInfoScreenCommentItem(id: ItemAffiliateInfo, text: presentationData.strings.PeerInfo_ItemAffiliateProgram_Footer(EnginePeer.user(user).compactDisplayTitle, formatPermille(starRefProgram.commissionPermille)).string))
                        }
                    }
                }
            }
            
            if let businessHours = cachedData.businessHours, !PatchgramRuntime.disablePaidVisualsBusiness {
                items[currentPeerInfoSection]!.append(PeerInfoScreenBusinessHoursItem(id: ItemBusinessHours, label: presentationData.strings.PeerInfo_BusinessHours_Label, businessHours: businessHours, requestLayout: { animated in
                    interaction.requestLayout(animated)
                }, longTapAction: nil, contextAction: workingHoursContextAction))
            }

            if let businessLocation = cachedData.businessLocation, !PatchgramRuntime.disablePaidVisualsBusiness {
                if let coordinates = businessLocation.coordinates {
                    let imageSignal = chatMapSnapshotImage(engine: context.engine, resource: MapSnapshotMediaResource(latitude: coordinates.latitude, longitude: coordinates.longitude, width: 90, height: 90))
                    items[currentPeerInfoSection]!.append(PeerInfoScreenAddressItem(
                        id: ItemLocation,
                        label: presentationData.strings.PeerInfo_Location_Label,
                        text: businessLocation.address,
                        imageSignal: imageSignal,
                        action: {
                            interaction.openLocation()
                        },
                        contextAction: businessLocationContextAction
                    ))
                } else {
                    items[currentPeerInfoSection]!.append(PeerInfoScreenAddressItem(
                        id: ItemLocation,
                        label: presentationData.strings.PeerInfo_Location_Label,
                        text: businessLocation.address,
                        imageSignal: nil,
                        action: nil,
                        contextAction: businessLocationContextAction
                    ))
                }
            }
        }

        // Comment items are section footers. Keeping this footer after the profile values
        // prevents birthday and multi-line bio rows from being excluded from the card height.
        if let patchgramVerificationItem {
            items[currentPeerInfoSection]!.append(patchgramVerificationItem)
        }
        
        if !isMyProfile {
            if !data.isContact, user.botInfo == nil {
                items[currentPeerInfoSection]!.append(PeerInfoScreenActionItem(id: ItemAddToContacts, text: presentationData.strings.PeerInfo_AddToContacts, action: {
                    interaction.openAddContact()
                }))
            }

            if let reactionSourceMessageId = reactionSourceMessageId {
                if canDeleteReaction {
                    items[currentPeerInfoSection]!.append(PeerInfoScreenActionItem(id: ItemDeleteReaction, text: presentationData.strings.PeerInfo_DeleteReaction, color: .destructive, action: {
                        interaction.openDeleteReaction(reactionSourceMessageId)
                    }))
                }
                items[currentPeerInfoSection]!.append(PeerInfoScreenActionItem(id: ItemReport, text: presentationData.strings.ReportPeer_BanAndReport, color: .destructive, action: {
                    interaction.openReport(.reaction(reactionSourceMessageId))
                }))
            } else {
                var isBlocked = false
                if let cachedData = data.cachedData as? CachedUserData, cachedData.isBlocked {
                    isBlocked = true
                }
                
                if isBlocked {
                    items[currentPeerInfoSection]!.append(PeerInfoScreenActionItem(id: ItemBlock, text: user.botInfo != nil ? presentationData.strings.Bot_Unblock : presentationData.strings.Conversation_Unblock, action: {
                        interaction.updateBlocked(false)
                    }))
                } else {
                    if user.flags.contains(.isSupport) || data.isContact {
                    } else {
                        if user.botInfo == nil {
                            items[currentPeerInfoSection]!.append(PeerInfoScreenActionItem(id: ItemBlock, text: presentationData.strings.Conversation_BlockUser, color: .destructive, action: {
                                interaction.updateBlocked(true)
                            }))
                        }
                    }
                }
                
                // Report is in the More menu; a header without More (a secret chat with a non-contact) offers it as a
                // row instead. On a secret chat it reports the user.
                var isSecretChat = false
                if let chatPeer = data.chatPeer, case .secretChat = chatPeer {
                    isSecretChat = true
                }
                if !peerInfoUserHeaderHasMore(user, isSecretChat: isSecretChat, isContact: data.isContact) && peerInfoCanReportUser(user, accountPeerId: context.account.peerId) {
                    items[currentPeerInfoSection]!.append(PeerInfoScreenActionItem(id: ItemReport, text: presentationData.strings.ReportPeer_Report, action: {
                        interaction.openReport(.default)
                    }))
                }
                
                if let encryptionKeyFingerprint = data.encryptionKeyFingerprint {
                    items[currentPeerInfoSection]!.append(PeerInfoScreenDisclosureEncryptionKeyItem(id: ItemEncryptionKey, text: presentationData.strings.Profile_EncryptionKey, fingerprint: encryptionKeyFingerprint, action: {
                        interaction.openEncryptionKey()
                    }))
                }
                                
                let revenueBalance = data.revenueStatsState?.balances.currentBalance.amount.value ?? 0
                let overallRevenueBalance = data.revenueStatsState?.balances.overallRevenue.amount.value ?? 0
                
                let starsBalance = data.starsRevenueStatsState?.balances.currentBalance.amount ?? StarsAmount.zero
                let overallStarsBalance = data.starsRevenueStatsState?.balances.overallRevenue.amount ?? StarsAmount.zero
                
                if overallRevenueBalance > 0 || overallStarsBalance > StarsAmount.zero {
                    items[.balances]!.append(PeerInfoScreenHeaderItem(id: ItemBalanceHeader, text: presentationData.strings.PeerInfo_BotBalance_Title))
                    if overallRevenueBalance > 0 {
                        let string = "*\(formatTonAmountText(revenueBalance, dateTimeFormat: presentationData.dateTimeFormat))"
                        let attributedString = NSMutableAttributedString(string: string, font: Font.regular(presentationData.listsFontSize.itemListBaseFontSize), textColor: presentationData.theme.list.itemSecondaryTextColor)
                        if let range = attributedString.string.range(of: "*") {
                            attributedString.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .ton(tinted: false)), range: NSRange(range, in: attributedString.string))
                            attributedString.addAttribute(.baselineOffset, value: 1.5, range: NSRange(range, in: attributedString.string))
                        }
                        items[.balances]!.append(PeerInfoScreenDisclosureItem(id: ItemBalanceTon, label: .attributedText(attributedString), text: presentationData.strings.PeerInfo_BotBalance_Ton, icon: PresentationResourcesSettings.ton, action: {
                            interaction.editingOpenRevenue()
                        }))
                    }

                    if overallStarsBalance > StarsAmount.zero {
                        let formattedLabel = formatStarsAmountText(starsBalance, dateTimeFormat: presentationData.dateTimeFormat)
                        let smallLabelFont = Font.regular(floor(presentationData.listsFontSize.itemListBaseFontSize / 17.0 * 13.0))
                        let labelFont = Font.regular(presentationData.listsFontSize.itemListBaseFontSize)
                        let labelColor = presentationData.theme.list.itemSecondaryTextColor
                        let attributedString = tonAmountAttributedString(formattedLabel, integralFont: labelFont, fractionalFont: smallLabelFont, color: labelColor, decimalSeparator: presentationData.dateTimeFormat.decimalSeparator).mutableCopy() as! NSMutableAttributedString
                        attributedString.insert(NSAttributedString(string: "*", font: labelFont, textColor: labelColor), at: 0)
                        
                        if let range = attributedString.string.range(of: "*") {
                            attributedString.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .stars(tinted: false)), range: NSRange(range, in: attributedString.string))
                            attributedString.addAttribute(.baselineOffset, value: 1.5, range: NSRange(range, in: attributedString.string))
                        }
                        items[.balances]!.append(PeerInfoScreenDisclosureItem(id: ItemBalanceStars, label: .attributedText(attributedString), text: presentationData.strings.PeerInfo_BotBalance_Stars, icon: PresentationResourcesSettings.stars, action: {
                            interaction.editingOpenStars()
                        }))
                    }
                }
                
                if let _ = user.botInfo {
                    var canManageEmojiStatus = false
                    if let cachedData = data.cachedData as? CachedUserData, cachedData.flags.contains(.botCanManageEmojiStatus) {
                        canManageEmojiStatus = true
                    }
                    if canManageEmojiStatus || data.webAppPermissions?.emojiStatus?.isRequested == true {
                        items[.permissions]!.append(PeerInfoScreenSwitchItem(id: ItemBotPermissionsEmojiStatus, text: presentationData.strings.PeerInfo_Permissions_EmojiStatus, value: canManageEmojiStatus, icon: PresentationResourcesSettings.emojiStatus, isLocked: false, toggled: { value in
                            let _ = (context.engine.peers.toggleBotEmojiStatusAccess(peerId: user.id, enabled: value)
                            |> deliverOnMainQueue).startStandalone()
                            
                            let _ = updateWebAppPermissionsStateInteractively(context: context, peerId: user.id) { current in
                                var state = current ?? .empty
                                state.emojiStatus = WebAppPermissionsState.EmojiStatus(isRequested: true)
                                return state
                            }.startStandalone()
                        }))
                    }
                    if data.webAppPermissions?.location?.isRequested == true || data.webAppPermissions?.location?.isAllowed == true {
                        items[.permissions]!.append(PeerInfoScreenSwitchItem(id: ItemBotPermissionsLocation, text: presentationData.strings.PeerInfo_Permissions_Geolocation, value: data.webAppPermissions?.location?.isAllowed ?? false, icon: PresentationResourcesSettings.location, isLocked: false, toggled: { value in
                            let _ = updateWebAppPermissionsStateInteractively(context: context, peerId: user.id) { current in
                                var state = current ?? .empty
                                state.location = WebAppPermissionsState.Location(isRequested: true, isAllowed: value)
                                return state
                            }.startStandalone()
                        }))
                    }
                    if let camera = data.webAppPermissions?.camera, camera.isRequested || camera.isAllowed {
                        items[.permissions]!.append(PeerInfoScreenSwitchItem(id: ItemBotPermissionsCamera, text: presentationData.strings.PeerInfo_Permissions_Camera, value: camera.isAllowed, icon: PresentationResourcesSettings.camera, isLocked: false, toggled: { value in
                            let _ = updateWebAppPermissionsStateInteractively(context: context, peerId: user.id) { current in
                                var state = current ?? .empty
                                state.camera = WebAppPermissionsState.MediaAccess(isRequested: true, isAllowed: value)
                                return state
                            }.startStandalone()
                        }))
                    }
                    if let microphone = data.webAppPermissions?.microphone, microphone.isRequested || microphone.isAllowed {
                        items[.permissions]!.append(PeerInfoScreenSwitchItem(id: ItemBotPermissionsMicrophone, text: presentationData.strings.PeerInfo_Permissions_Microphone, value: microphone.isAllowed, icon: PresentationResourcesSettings.microphone, isLocked: false, toggled: { value in
                            let _ = updateWebAppPermissionsStateInteractively(context: context, peerId: user.id) { current in
                                var state = current ?? .empty
                                state.microphone = WebAppPermissionsState.MediaAccess(isRequested: true, isAllowed: value)
                                return state
                            }.startStandalone()
                        }))
                    }
                    if !"".isEmpty {
                        items[.permissions]!.append(PeerInfoScreenSwitchItem(id: ItemBotPermissionsBiometry, text: presentationData.strings.PeerInfo_Permissions_Biometry, value: true, icon: renderAttachAppIcon(iconImage: UIImage(bundleImageName: "Settings/Menu/TouchId")), isLocked: false, toggled: { value in
                          
                        }))
                    }
                    
                    if !items[.permissions]!.isEmpty {
                        items[.permissions]!.insert(PeerInfoScreenHeaderItem(id: ItemBotPermissionsHeader, text: presentationData.strings.PeerInfo_Permissions_Title), at: 0)
                    }
                }
                
                if let botInfo = user.botInfo, botInfo.flags.contains(.canEdit) {
                    items[currentPeerInfoSection]!.append(PeerInfoScreenDisclosureItem(id: ItemBotSettings, label: .none, text: presentationData.strings.Bot_Settings, icon: PresentationResourcesSettings.settings, action: {
                        interaction.openEditing()
                    }))
                }
                
                if canInviteUsersToBot(user) {
                    items[currentPeerInfoSection]!.append(PeerInfoScreenActionItem(id: ItemBotInviteUsers, text: presentationData.strings.PeerInfo_InviteToBot, color: .accent, icon: UIImage(bundleImageName: "Contact List/AddMemberIcon"), action: {
                        guard let controller = interaction.getController() else {
                            return
                        }
                        context.sharedContext.openResolvedUrl(.botInvite(peerId: user.id), context: context, urlContext: .generic, navigationController: controller.navigationController as? NavigationController, forceExternal: false, forceUpdate: false, openPeer: { _, _ in
                        }, sendFile: nil, sendSticker: nil, sendEmoji: nil, requestMessageActionUrlAuth: nil, joinVoiceChat: nil, present: { [weak controller] c, a in
                            controller?.present(c, in: .window(.root), with: a)
                        }, dismissInput: { [weak controller] in
                            controller?.view.endEditing(true)
                        }, contentContext: nil, progress: nil, completion: nil)
                    }))
                }
                
                if let botInfo = user.botInfo, !botInfo.flags.contains(.canEdit) {
                    items[currentPeerInfoSection]!.append(PeerInfoScreenActionItem(id: ItemBotReport, text: presentationData.strings.ReportPeer_Report, action: {
                        interaction.openReport(.default)
                    }))
                }
                                
                if let verification = (data.cachedData as? CachedUserData)?.verification, !PatchgramRuntime.shouldHideCustomVerification(verification) {
                    let attributedPrefix = NSMutableAttributedString(string: "  ")
                    attributedPrefix.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: verification.iconFileId, file: nil), range: NSMakeRange(0, 1))
                    
                    items[currentPeerInfoSection]!.append(PeerInfoScreenCommentItem(id: ItemVerification, text: verification.description, entities: peerVerificationDescriptionEntities(verification), attributedPrefix: attributedPrefix, useAccentLinkColor: false, linkAction: { action in
                        if case let .tap(url) = action, let navigationController = interaction.getController()?.navigationController as? NavigationController {
                            context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: url, forceExternal: false, presentationData: presentationData, navigationController: navigationController, dismissInput: {})
                        }
                    }))
                } else if let botInfo = user.botInfo, botInfo.flags.contains(.worksWithGroups) {
                    items[currentPeerInfoSection]!.append(PeerInfoScreenActionItem(id: ItemBotAddToChat, text: presentationData.strings.Bot_AddToChat, color: .accent, action: {
                        interaction.openAddBotToGroup()
                    }))

                    if let managedByBot = data.managedByBot {
                        items[currentPeerInfoSection]!.append(PeerInfoScreenCommentItem(id: ItemBotAddToChatInfo, icon: .managedBot, text: presentationData.strings.PeerInfo_ManagedBotFooter(managedByBot.compactDisplayTitle).string, linkAction: { _ in
                            interaction.openPeerInfo(managedByBot, false)
                        }))
                    } else {
                        items[currentPeerInfoSection]!.append(PeerInfoScreenCommentItem(id: ItemBotAddToChatInfo, text: presentationData.strings.Bot_AddToChatInfo))
                    }
                }

                // Patchgram verification footer must be the LAST item in the section: a comment item is
                // excluded from the rounded background and forces the item above it to render as the
                // section end, so an action item appended after it (e.g. "Add to Group") would overlap.
                if user.isPatchgramVerified && !isMyProfile, let patchgramVerification = user.patchgramVerification, let text = patchgramVerificationFooterText(patchgramVerification, peer: data.peer, presentationData: presentationData) {
                    let (badgeIcon, badgePrefix) = patchgramVerificationFooterIcon(patchgramVerification)
                    items[currentPeerInfoSection]!.append(PeerInfoScreenCommentItem(id: ItemPatchgramVerification, icon: badgeIcon, text: text, attributedPrefix: badgePrefix, useAccentLinkColor: true, linkAction: { action in
                        if case .tap = action, let controller = interaction.getController() {
                            controller.push(PatchgramVerificationInfoScreen(context: context))
                        }
                    }))
                }
            }
        }
    } else if case let .channel(channel) = data.peer {
        let ItemUsername = 1
        let ItemUsernameInfo = 2
        let ItemAbout = 3
        let ItemAdmins = 6
        let ItemMembers = 7
        let ItemMemberRequests = 8
        let ItemBalance = 9
        let ItemEdit = 10
        let ItemPeerPersonalChannel = 11
        let ItemPatchgramVerification = 9005

        let ItemCommunity = 12
        
        if let _ = data.threadData {
            let mainUsername: String
            if let addressName = channel.addressName {
                mainUsername = addressName
            } else {
                mainUsername = "c/\(channel.id.id._internalGetInt64Value())"
            }
            
            var threadId: Int64 = 0
            if case let .replyThread(message) = chatLocation {
                threadId = message.threadId
            }
            
            let linkText = "https://t.me/\(mainUsername)/\(threadId)"
            
            items[currentPeerInfoSection]!.append(
                PeerInfoScreenLabeledValueItem(
                    id: ItemUsername,
                    label: presentationData.strings.Channel_LinkItem,
                    text: linkText,
                    textColor: .accent,
                    icon: .qrCode,
                    action: { _, progress in
                        interaction.openUsername(linkText, true, progress)
                    }, longTapAction: { sourceNode in
                        interaction.openPeerInfoContextMenu(.link(customLink: linkText), sourceNode, nil)
                    }, linkItemAction: { type, item, _, _, progress in
                        if case .tap = type {
                            if case let .mention(username) = item {
                                interaction.openUsername(String(username.suffix(from: username.index(username.startIndex, offsetBy: 1))), false, progress)
                            }
                        }
                    }, iconAction: {
                        interaction.openQrCode()
                    }, requestLayout: { animated in
                        interaction.requestLayout(animated)
                    }
                )
            )
            if let _ = channel.addressName {
                
            } else {
                items[currentPeerInfoSection]!.append(PeerInfoScreenCommentItem(id: ItemUsernameInfo, text: presentationData.strings.PeerInfo_PrivateShareLinkInfo))
            }
        } else {
            if let mainUsername = channel.addressName {
                let usernames = channel.usernames.filter { $0.isActive && $0.username != mainUsername }
                let patchgramAdditional = patchgramAdditionalUsernames(usernames.map { $0.username }, context: context, presentationData: presentationData)
                let additionalUsernames: String? = patchgramAdditional?.0

                var patchgramLinkText = "https://t.me/\(mainUsername)"
                var patchgramLinkPrices: [PeerInfoScreenLabeledValuePrice] = []
                if let price = patchgramCollectiblePrice(context: context, subject: .username(mainUsername), presentationData: presentationData) {
                    patchgramLinkPrices.append(patchgramAppendCollectiblePrice(&patchgramLinkText, price: price))
                }
                
                items[currentPeerInfoSection]!.append(
                    PeerInfoScreenLabeledValueItem(
                        id: ItemUsername,
                        label: presentationData.strings.Channel_LinkItem,
                        text: patchgramLinkText,
                        additionalText: additionalUsernames,
                        prices: patchgramLinkPrices,
                        additionalPrices: patchgramAdditional?.1 ?? [],
                        textColor: .accent,
                        icon: .qrCode,
                        action: { _, progress in
                            interaction.openUsername(mainUsername, true, progress)
                        }, longTapAction: { sourceNode in
                            interaction.openPeerInfoContextMenu(.link(customLink: nil), sourceNode, nil)
                        }, linkItemAction: { type, item, sourceNode, sourceRect, progress in
                            if case .tap = type {
                                if case let .mention(username) = item {
                                    interaction.openUsername(String(username.suffix(from: username.index(username.startIndex, offsetBy: 1))), false, progress)
                                }
                            } else if case .longTap = type {
                                if case let .mention(username) = item {
                                    interaction.openPeerInfoContextMenu(.link(customLink: username), sourceNode, sourceRect)
                                }
                            }
                        }, iconAction: {
                            interaction.openQrCode()
                        }, requestLayout: { animated in
                            interaction.requestLayout(animated)
                        }
                    )
                )
            }
            if let cachedData = data.cachedData as? CachedChannelData {
                let aboutText: String?
                if channel.isFake {
                    if case .broadcast = channel.info {
                        aboutText = presentationData.strings.ChannelInfo_FakeChannelWarning
                    } else {
                        aboutText = presentationData.strings.GroupInfo_FakeGroupWarning
                    }
                } else if channel.isScam {
                    if case .broadcast = channel.info {
                        aboutText = presentationData.strings.ChannelInfo_ScamChannelWarning
                    } else {
                        aboutText = presentationData.strings.GroupInfo_ScamGroupWarning
                    }
                } else if let about = cachedData.about, !about.isEmpty {
                    aboutText = about
                } else {
                    aboutText = nil
                }
                
                if let aboutText = aboutText {
                    var enabledEntities = enabledPublicBioEntities
                    if case .group = channel.info {
                        enabledEntities = enabledPrivateBioEntities
                    }
                    items[currentPeerInfoSection]!.append(PeerInfoScreenLabeledValueItem(id: ItemAbout, label: presentationData.strings.Channel_Info_Description, text: aboutText, textColor: .primary, textBehavior: .multiLine(maxLines: 100, enabledEntities: enabledEntities), action: isMyProfile ? { node, _ in
                        bioContextAction(node, nil, nil)
                    } : nil, linkItemAction: bioLinkAction, contextAction: bioContextAction, requestLayout: { animated in
                        interaction.requestLayout(animated)
                    }))
                }
                
                if let verification = (data.cachedData as? CachedChannelData)?.verification, !PatchgramRuntime.shouldHideCustomVerification(verification) {
                    let attributedPrefix = NSMutableAttributedString(string: "  ")
                    attributedPrefix.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: verification.iconFileId, file: nil), range: NSMakeRange(0, 1))
                    
                    items[currentPeerInfoSection]!.append(PeerInfoScreenCommentItem(id: 800, text: verification.description, entities: peerVerificationDescriptionEntities(verification), attributedPrefix: attributedPrefix, useAccentLinkColor: false, linkAction: { action in
                        if case let .tap(url) = action, let navigationController = interaction.getController()?.navigationController as? NavigationController {
                            context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: url, forceExternal: false, presentationData: presentationData, navigationController: navigationController, dismissInput: {})
                        }
                    }))
                }
                
                if let linkedCommunityData = data.linkedCommunityData, case .member = linkedCommunityData.peer.participationStatus {
                    items[.community]!.append(PeerInfoScreenCommunityItem(
                        id: ItemCommunity,
                        context: context,
                        community: linkedCommunityData.peer,
                        chatCount: linkedCommunityData.cachedData?.linkedPeers.count,
                        action: {
                            guard let controller = interaction.getController() else {
                                return
                            }
                            let communityController = context.sharedContext.makeCommunityViewScreen(context: context, communityId: linkedCommunityData.peer.id, mode: .sheet)
                            controller.push(communityController)
                        }
                    ))
                }

                if case .broadcast = channel.info {
                    var canEditMembers = false
                    if channel.adminRights != nil || channel.flags.contains(.isCreator) {
                        canEditMembers = true
                    }
                    if canEditMembers {
                        if channel.adminRights != nil || channel.flags.contains(.isCreator) {
                            let adminCount = cachedData.participantsSummary.adminCount ?? 0
                            let memberCount = cachedData.participantsSummary.memberCount ?? 0
                            
                            items[.peerMembers]!.append(PeerInfoScreenDisclosureItem(id: ItemAdmins, label: .text("\(adminCount == 0 ? "" : "\(presentationStringsFormattedNumber(adminCount, presentationData.dateTimeFormat.groupingSeparator))")"), text: presentationData.strings.GroupInfo_Administrators, icon: PresentationResourcesSettings.admins, action: {
                                interaction.openParticipantsSection(.admins)
                            }))
                            items[.peerMembers]!.append(PeerInfoScreenDisclosureItem(id: ItemMembers, label: .text("\(memberCount == 0 ? "" : "\(presentationStringsFormattedNumber(memberCount, presentationData.dateTimeFormat.groupingSeparator))")"), text: presentationData.strings.Channel_Info_Subscribers, icon: PresentationResourcesSettings.subscribers, action: {
                                interaction.openParticipantsSection(.members)
                            }))
                            
                            if let count = data.requests?.count, count > 0 {
                                items[.peerMembers]!.append(PeerInfoScreenDisclosureItem(id: ItemMemberRequests, label: .badge(presentationStringsFormattedNumber(count, presentationData.dateTimeFormat.groupingSeparator), presentationData.theme.list.itemAccentColor), text: presentationData.strings.GroupInfo_MemberRequests, icon: PresentationResourcesSettings.groupRequests, action: {
                                    interaction.openParticipantsSection(.memberRequests)
                                }))
                            }
                        }
                    }
                }

                if channel.adminRights != nil || channel.flags.contains(.isCreator) {
                    let section: InfoSection
                    if case .group = channel.info {
                        section = .peerSettings
                    } else {
                        section = .peerMembers
                    }
                    if cachedData.flags.contains(.canViewRevenue) || cachedData.flags.contains(.canViewStarsRevenue) {
                        let revenueBalance = data.revenueStatsState?.balances.currentBalance.amount.value ?? 0
                        let starsBalance = data.starsRevenueStatsState?.balances.currentBalance.amount ?? StarsAmount.zero
                        
                        let overallRevenueBalance = data.revenueStatsState?.balances.overallRevenue.amount.value ?? 0
                        let overallStarsBalance = data.starsRevenueStatsState?.balances.overallRevenue.amount ?? StarsAmount.zero
                        
                        if overallRevenueBalance > 0 || overallStarsBalance > StarsAmount.zero {
                            let smallLabelFont = Font.regular(floor(presentationData.listsFontSize.itemListBaseFontSize / 17.0 * 13.0))
                            let labelFont = Font.regular(presentationData.listsFontSize.itemListBaseFontSize)
                            let labelColor = presentationData.theme.list.itemSecondaryTextColor
                            
                            let attributedString = NSMutableAttributedString()
                            if overallRevenueBalance > 0 {
                                attributedString.append(NSAttributedString(string: "#\(formatTonAmountText(revenueBalance, dateTimeFormat: presentationData.dateTimeFormat))", font: labelFont, textColor: labelColor))
                            }
                            if overallStarsBalance > StarsAmount.zero {
                                if !attributedString.string.isEmpty {
                                    attributedString.append(NSAttributedString(string: " ", font: labelFont, textColor: labelColor))
                                }
                                attributedString.append(NSAttributedString(string: "*", font: labelFont, textColor: labelColor))
                                
                                let formattedLabel = formatStarsAmountText(starsBalance, dateTimeFormat: presentationData.dateTimeFormat)
                                let starsAttributedString = tonAmountAttributedString(formattedLabel, integralFont: labelFont, fractionalFont: smallLabelFont, color: labelColor, decimalSeparator: presentationData.dateTimeFormat.decimalSeparator).mutableCopy() as! NSMutableAttributedString
                                attributedString.append(starsAttributedString)
                            }
                            if let range = attributedString.string.range(of: "#") {
                                attributedString.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .ton(tinted: false)), range: NSRange(range, in: attributedString.string))
                                attributedString.addAttribute(.baselineOffset, value: 1.5, range: NSRange(range, in: attributedString.string))
                            }
                            if let range = attributedString.string.range(of: "*") {
                                attributedString.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 1, file: nil, custom: .stars(tinted: false)), range: NSRange(range, in: attributedString.string))
                                attributedString.addAttribute(.baselineOffset, value: 1.5, range: NSRange(range, in: attributedString.string))
                            }
                            
                            items[section]!.append(PeerInfoScreenDisclosureItem(id: ItemBalance, label: .attributedText(attributedString), text: presentationData.strings.PeerInfo_Bot_Balance, icon: PresentationResourcesSettings.balance, action: {
                                interaction.openStats(.monetization)
                            }))
                        }
                    }
                    
                    let settingsTitle: String
                    switch channel.info {
                    case .broadcast:
                        settingsTitle = presentationData.strings.Channel_Info_Settings
                    case .group:
                        settingsTitle = presentationData.strings.Group_Info_Settings
                    }
                    items[section]!.append(PeerInfoScreenDisclosureItem(id: ItemEdit, label: .none, text: settingsTitle, icon: PresentationResourcesSettings.settings, action: {
                        interaction.openEditing()
                    }))
                }
                
                if channel.hasPermission(.manageDirect), let personalChannel = data.personalChannel {
                    let peerId = personalChannel.peer.peerId
                    items[.channelMonoforum]?.append(PeerInfoScreenPersonalChannelItem(id: ItemPeerPersonalChannel, context: context, data: personalChannel, controller: { [weak interaction] in
                        guard let interaction else {
                            return nil
                        }
                        return interaction.getController()
                    }, action: { [weak interaction] in
                        guard let interaction else {
                            return
                        }
                        interaction.openChat(peerId)
                    }))
                }
            }

            if let patchgramVerification = channel.patchgramVerification, let text = patchgramVerificationFooterText(patchgramVerification, peer: data.peer, presentationData: presentationData) {
                let (badgeIcon, badgePrefix) = patchgramVerificationFooterIcon(patchgramVerification)
                items[currentPeerInfoSection]!.append(PeerInfoScreenCommentItem(id: ItemPatchgramVerification, icon: badgeIcon, text: text, attributedPrefix: badgePrefix, useAccentLinkColor: true, linkAction: { action in
                    if case .tap = action, let controller = interaction.getController() {
                        controller.push(PatchgramVerificationInfoScreen(context: context))
                    }
                }))
            }
        }
    } else if case let .legacyGroup(group) = data.peer {
        if let cachedData = data.cachedData as? CachedGroupData {
            let aboutText: String?
            if group.isFake {
                aboutText = presentationData.strings.GroupInfo_FakeGroupWarning
            } else if group.isScam {
                aboutText = presentationData.strings.GroupInfo_ScamGroupWarning
            } else if let about = cachedData.about, !about.isEmpty {
                aboutText = about
            } else {
                aboutText = nil
            }
            
            if let aboutText = aboutText {
                items[currentPeerInfoSection]!.append(PeerInfoScreenLabeledValueItem(id: 0, label: presentationData.strings.Channel_Info_Description, text: aboutText, textColor: .primary, textBehavior: .multiLine(maxLines: 100, enabledEntities: enabledPrivateBioEntities), action: isMyProfile ? { node, _ in
                    bioContextAction(node, nil, nil)
                } : nil, linkItemAction: bioLinkAction, contextAction: bioContextAction, requestLayout: { animated in
                    interaction.requestLayout(animated)
                }))
            }
        }

        if let patchgramVerification = group.patchgramVerification, let text = patchgramVerificationFooterText(patchgramVerification, peer: data.peer, presentationData: presentationData) {
            let ItemPatchgramVerification = 9005
            let (badgeIcon, badgePrefix) = patchgramVerificationFooterIcon(patchgramVerification)
            items[currentPeerInfoSection]!.append(PeerInfoScreenCommentItem(id: ItemPatchgramVerification, icon: badgeIcon, text: text, attributedPrefix: badgePrefix, useAccentLinkColor: true, linkAction: { action in
                if case .tap = action, let controller = interaction.getController() {
                    controller.push(PatchgramVerificationInfoScreen(context: context))
                }
            }))
        }
    }
    
    if let peer = data.peer, let members = data.members, case let .shortList(_, memberList) = members {
        var canAddMembers = false
        if case let .legacyGroup(group) = data.peer {
            switch group.role {
                case .admin, .creator:
                    canAddMembers = true
                case .member:
                    break
            }
            if !group.hasBannedPermission(.banAddMembers) {
                canAddMembers = true
            }
        } else if case let .channel(channel) = data.peer {
            switch channel.info {
            case .broadcast:
                break
            case .group:
                if channel.flags.contains(.isCreator) || channel.hasPermission(.inviteMembers) {
                    canAddMembers = true
                }
            }
        }
        
        if canAddMembers {
            items[.peerMembers]!.append(PeerInfoScreenActionItem(id: 0, text: presentationData.strings.GroupInfo_AddParticipant, color: .accent, icon: UIImage(bundleImageName: "Contact List/AddMemberIcon"), alignment: .peerList, action: {
                interaction.openAddMember()
            }))
        }
        
        for member in memberList {
            let isAccountPeer = member.id == context.account.peerId
            items[.peerMembers]!.append(PeerInfoScreenMemberItem(id: member.id, context: .account(context), enclosingPeer: peer, member: member, isAccount: false, action: isAccountPeer ? { _ in
                let actions = availableActionsForMemberOfPeer(accountPeerId: context.account.peerId, peer: peer, member: member)
                if actions.contains(.editRank) {
                    interaction.performMemberAction(member, .editRank)
                }
            } : { action in
                switch action {
                case .open:
                    interaction.openPeerInfo(member.peer, true)
                case .promote:
                    interaction.performMemberAction(member, .promote)
                case .restrict:
                    interaction.performMemberAction(member, .restrict)
                case .remove:
                    interaction.performMemberAction(member, .remove)
                }
            }, contextAction: { node, gesture in
                interaction.openMemberContextMenu(member, node, gesture)
            }, openStories: { sourceView in
                interaction.performMemberAction(member, .openStories(sourceView: sourceView))
            }))
        }
    }
    
    // Patchgram (ported from Swiftgram): show the peer's numeric id and, when a profile
    // photo is present, its data-center id + city. Both rows copy on tap or long-press.
    // Gated by the "Show Profile ID" / "Show Data Center" toggles in Patchgram → Accounts.
    if PatchgramRuntime.showProfileId, let peer = data.peer {
        let rawId = peer.id.id._internalGetInt64Value()
        let idText: String
        switch peer {
        case .channel:
            idText = "-100\(rawId)"
        default:
            idText = "\(rawId)"
        }
        let patchgramIsOtherPeer = peer.id != context.account.peerId
        var patchgramDataCenterId: Int?
        if PatchgramRuntime.showDataCenter, let smallProfileImage = peer.smallProfileImage, let resource = smallProfileImage.resource as? CloudPeerPhotoSizeMediaResource {
            patchgramDataCenterId = resource.datacenterId
        }
        // "Full" on another peer's id leaves the row out entirely, the way "Show Profile ID" does
        // globally. The data-center row below is a different value, so it is not affected.
        let patchgramShowsIdRow = !(patchgramIsOtherPeer && PatchgramRuntime.otherProfileHideIdFull)
        // "Data Center next to ID" folds the data center into the id row as "123456789 (DC 2, Amsterdam)". Only
        // the id is hidden behind the spoiler and only the id is copied; with no id row to join,
        // the data center keeps its own row.
        let patchgramDataCenterInIdRow = patchgramShowsIdRow && PatchgramRuntime.showDataCenterWithId && patchgramDataCenterId != nil
        if patchgramShowsIdRow {
            let patchgramIdHidden = patchgramIsOtherPeer ? PatchgramRuntime.otherProfileHideId : PatchgramRuntime.myProfileHideId
            let patchgramIdEntities: [MessageTextEntity] = patchgramIdHidden ? [MessageTextEntity(range: 0 ..< (idText as NSString).length, type: .Spoiler)] : []
            var patchgramIdDisplayText = idText
            if patchgramDataCenterInIdRow, let dcId = patchgramDataCenterId {
                // "(DC 4, Amsterdam)": the city without its region, which the dc row spells out.
                if let city = patchgramDataCenterCity(dcId)?.components(separatedBy: ",").first {
                    patchgramIdDisplayText += " (DC \(dcId), \(city))"
                } else {
                    patchgramIdDisplayText += " (DC \(dcId))"
                }
            }
            items[.idInfo]!.append(PeerInfoScreenLabeledValueItem(id: "patchgram_id" as AnyHashable, label: patchgramLocalized("Peer ID"), text: patchgramIdDisplayText, entities: patchgramIdEntities, handleSpoilers: patchgramIdHidden, isCaptureProtected: patchgramIsOtherPeer ? PatchgramRuntime.otherProfileHideIdOnCapture : PatchgramRuntime.myProfileHideIdOnCapture, textColor: .primary, action: { node, _ in
                interaction.patchgramOpenCopyValueContextMenu(idText, node, nil)
            }, contextAction: { node, gesture, _ in
                interaction.patchgramOpenCopyValueContextMenu(idText, node, gesture)
            }, requestLayout: { animated in
                interaction.requestLayout(animated)
            }))
        }

        if !patchgramDataCenterInIdRow, let dcId = patchgramDataCenterId {
            let dcText = "\(dcId)"
            // Only the raw dc id is copied; the city is shown for context.
            let dcDisplayText: String
            if let city = patchgramDataCenterCity(dcId) {
                dcDisplayText = "\(dcId) \(city)"
            } else {
                dcDisplayText = "\(dcId)"
            }
            items[.idInfo]!.append(PeerInfoScreenLabeledValueItem(id: "patchgram_dc" as AnyHashable, label: patchgramLocalized("Datacenter"), text: dcDisplayText, textColor: .primary, action: { node, _ in
                interaction.patchgramOpenCopyValueContextMenu(dcText, node, nil)
            }, contextAction: { node, gesture, _ in
                interaction.patchgramOpenCopyValueContextMenu(dcText, node, gesture)
            }, requestLayout: { animated in
                interaction.requestLayout(animated)
            }))
        }
    }

    // Patchgram: the estimated month the account was registered, resolved through the
    // backend's DateReg proxy (see PeerInfoScreenNode.updateData, which starts the
    // lookup). Independent of "Show Profile ID": the row simply stays absent until a
    // date is cached, so an unresolvable peer shows nothing rather than a placeholder.
    if PatchgramRuntime.showRegistrationDate, !context.account.testingEnvironment, case let .user(user) = data.peer, !user.isDeleted, user.botInfo == nil {
        let userId = user.id.id._internalGetInt64Value()
        if let registration = PatchgramRegistrationDateStore.shared.cachedDate(userId: userId) {
            // stringForMonth takes a tm-style month (0-based) and year offset from 1900.
            let dateText = stringForMonth(strings: presentationData.strings, month: registration.month - 1, ofYear: registration.year - 1900)
            items[.idInfo]!.append(PeerInfoScreenLabeledValueItem(id: "patchgram_registration" as AnyHashable, label: patchgramLocalized("Registered"), text: dateText, textColor: .primary, action: { node, _ in
                interaction.patchgramOpenCopyValueContextMenu(dateText, node, nil)
            }, contextAction: { node, gesture, _ in
                interaction.patchgramOpenCopyValueContextMenu(dateText, node, gesture)
            }, requestLayout: { animated in
                interaction.requestLayout(animated)
            }))
        }
    }

    // Patchgram: a single "Mutual contact" line, present only when the peer really is one —
    // the server sets `mutualContact` for contacts only, so absence is the answer for everybody
    // else rather than a "No" row. Gated by the "Show Mutual Contact" toggle in Patchgram →
    // Accounts. The label is left empty so the item draws as one plain line; no tap action,
    // since unlike the id / dc / registration rows there is nothing worth copying.
    if PatchgramRuntime.showMutualContact, case let .user(user) = data.peer, user.flags.contains(.mutualContact), !user.isDeleted, user.botInfo == nil, user.id != context.account.peerId {
        items[.idInfo]!.append(PeerInfoScreenLabeledValueItem(id: "patchgram_mutual_contact" as AnyHashable, label: "", text: patchgramLocalized("Mutual contact"), textColor: .primary, action: nil, requestLayout: { animated in
            interaction.requestLayout(animated)
        }))
    }

    // Patchgram: the date this account joined the channel or group, in a block of its own. Gated by
    // the "Show Joined Date" toggle in Patchgram → Accounts. It is about the membership, not the
    // peer, so a user's profile never carries it and neither does a channel that has not been
    // joined — the block is simply absent rather than showing an empty value.
    //
    // A topic is not a membership of its own: every topic of a forum would repeat the one date the
    // group info already shows, so the row stays on the group and off the topics.
    if PatchgramRuntime.showChannelJoinedDate, data.threadData == nil, let joinedTimestamp = patchgramJoinedTimestamp(data: data, accountPeerId: context.account.peerId) {
        let dateText = patchgramJoinedDateString(timestamp: joinedTimestamp, strings: presentationData.strings)
        items[.patchgramJoined]!.append(PeerInfoScreenLabeledValueItem(id: "patchgram_joined" as AnyHashable, label: patchgramLocalized("Joined date"), text: dateText, textColor: .primary, action: { node, _ in
            interaction.patchgramOpenCopyValueContextMenu(dateText, node, nil)
        }, contextAction: { node, gesture, _ in
            interaction.patchgramOpenCopyValueContextMenu(dateText, node, gesture)
        }, requestLayout: { animated in
            interaction.requestLayout(animated)
        }))
    }

    // Patchgram: the date *this* peer joined the group or channel the profile was opened from —
    // the member-list counterpart of the row above. Which chat that is comes from the navigation
    // stack rather than from the screen data, so PeerInfoScreenNode resolves it and passes it in.
    // The chat is named in the label because a member's profile is reachable from several of them
    // and "Joined date" alone would not say which one.
    if let patchgramMemberJoined {
        let dateText = patchgramJoinedDateString(timestamp: patchgramMemberJoined.timestamp, strings: presentationData.strings)
        items[.patchgramJoined]!.append(PeerInfoScreenLabeledValueItem(id: "patchgram_member_joined" as AnyHashable, label: patchgramLocalizedFormat("Joined %@", patchgramMemberJoined.title), text: dateText, textColor: .primary, action: { node, _ in
            interaction.patchgramOpenCopyValueContextMenu(dateText, node, nil)
        }, contextAction: { node, gesture, _ in
            interaction.patchgramOpenCopyValueContextMenu(dateText, node, gesture)
        }, requestLayout: { animated in
            interaction.requestLayout(animated)
        }))
    }

    var result: [(AnyHashable, [PeerInfoScreenItem])] = []
    for section in InfoSection.allCases {
        if let sectionItems = items[section], !sectionItems.isEmpty {
            result.append((section, sectionItems))
        }
    }
    return result
}

/// Where the two kinds of peer keep the date this account joined them.
///
/// A channel or supergroup has it on the server-side membership only, so it is whatever the join-date
/// store has managed to fetch. A legacy group carries its whole participant list in the cached data,
/// join dates included, so it needs nothing fetched. A creator predates their own membership record
/// in both cases and the server sends no date for them, so the peer's creation date stands in.
private func patchgramJoinedTimestamp(data: PeerInfoScreenData, accountPeerId: EnginePeer.Id) -> Int32? {
    switch data.peer {
    case let .channel(channel):
        guard channel.participationStatus == .member else {
            return nil
        }
        return PatchgramChannelJoinDateStore.shared.cachedDate(accountPeerId: accountPeerId, peerId: channel.id, participantId: accountPeerId)
    case let .legacyGroup(group):
        guard case .Member = group.membership, let cachedData = data.cachedData as? CachedGroupData, let participants = cachedData.participants else {
            return nil
        }
        for participant in participants.participants where participant.peerId == accountPeerId {
            switch participant {
            case let .member(_, _, invitedAt, _):
                return invitedAt
            case let .admin(_, _, invitedAt, _):
                return invitedAt
            case .creator:
                return group.creationDate
            }
        }
        return nil
    default:
        return nil
    }
}

private func patchgramJoinedDateString(timestamp: Int32, strings: PresentationStrings) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: strings.baseLanguageCode)
    formatter.dateFormat = "dd MMMM yyyy HH:mm:ss"
    return formatter.string(from: Date(timeIntervalSince1970: Double(timestamp)))
}

func editingItems(data: PeerInfoScreenData?, boostStatus: ChannelBoostStatus?, state: PeerInfoState, chatLocation: ChatLocation, context: AccountContext, presentationData: PresentationData, interaction: PeerInfoInteraction) -> [(AnyHashable, [PeerInfoScreenItem])] {
    enum Section: Int, CaseIterable {
        case notifications
        case peerPublicSettings
        case peerNote
        case peerDataSettings
        case peerVerifySettings
        case peerPrivacySettings
        case peerSettings
        case linkedMonoforum
        case peerAdditionalSettings
        case community
        case peerActions
    }
    
    var items: [Section: [PeerInfoScreenItem]] = [:]
    for section in Section.allCases {
        items[section] = []
    }

    let welcomeMessagesLabel: PeerInfoScreenDisclosureItem.Label = .text(data?.firstWelcomeMessageText ?? presentationData.strings.WelcomeMessages_Off)
    
    if let data = data {
        if case let .user(user) = data.peer {
            let ItemNote: AnyHashable = AnyHashable("note_edit")
            let ItemNoteInfo = 1
            
            let ItemSuggestBirthdate = 2
            let ItemSuggestPhoto = 3
            let ItemCustomPhoto = 4
            let ItemReset = 5
            let ItemInfo = 6
            let ItemDelete = 7
            let ItemUsername = 8
            let ItemAffiliateProgram = 9
            
            let ItemVerify = 10
            
            let ItemIntro = 11
            let ItemCommands = 12
            let ItemBotSettings = 13
            let ItemBotInfo = 14
            
            let ItemCommunity = 15
            let ItemAddToCommunity = 16
            let ItemAddToCommunityInfo = 17
            let ItemRemoveFromCommunity = 18
            
            if let botInfo = user.botInfo, botInfo.flags.contains(.canEdit) {
                items[.peerDataSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemUsername, label: .text("@\(user.addressName ?? "")"), text: presentationData.strings.PeerInfo_Bot_Username, icon: PresentationResourcesSettings.bot, action: {
                    interaction.editingOpenPublicLinkSetup()
                }))
                
                var canSetupRefProgram = false
                if let data = context.currentAppConfiguration.with({ $0 }).data, let value = data["starref_program_allowed"] {
                    if let value = value as? Double {
                        canSetupRefProgram = value != 0.0
                    } else if let value = value as? Bool {
                        canSetupRefProgram = value
                    }
                }
                
                if canSetupRefProgram {
                    let programTitleValue: PeerInfoScreenDisclosureItem.Label
                    if let cachedData = data.cachedData as? CachedUserData, let starRefProgram = cachedData.starRefProgram, starRefProgram.endDate == nil {
                        programTitleValue = .labelBadge("\(formatPermille(starRefProgram.commissionPermille))%")
                    } else {
                        programTitleValue = .text(presentationData.strings.PeerInfo_ItemAffiliateProgram_ValueOff)
                    }
                    items[.peerDataSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemAffiliateProgram, label: programTitleValue, text: presentationData.strings.PeerInfo_ItemAffiliateProgram_Title, icon: PresentationResourcesSettings.affiliateProgram, action: {
                        interaction.editingOpenAffiliateProgram()
                    }))
                }
                
                if let cachedUserData = data.cachedData as? CachedUserData, let _ = cachedUserData.botInfo?.verifierSettings {
                    items[.peerVerifySettings]!.append(PeerInfoScreenActionItem(id: ItemVerify, text: presentationData.strings.PeerInfo_VerifyAccounts, icon: UIImage(bundleImageName: "Peer Info/BotVerify"), action: {
                        interaction.editingOpenVerifyAccounts()
                    }))
                }
                                
                items[.peerSettings]!.append(PeerInfoScreenActionItem(id: ItemIntro, text: presentationData.strings.PeerInfo_Bot_EditIntro, icon: UIImage(bundleImageName: "Peer Info/BotIntro"), action: {
                    interaction.openPeerMention("botfather", .withBotStartPayload(ChatControllerInitialBotStart(payload: "\(user.addressName ?? "")-intro", behavior: .interactive)))
                }))
                items[.peerSettings]!.append(PeerInfoScreenActionItem(id: ItemCommands, text: presentationData.strings.PeerInfo_Bot_EditCommands, icon: UIImage(bundleImageName: "Peer Info/BotCommands"), action: {
                    interaction.openPeerMention("botfather", .withBotStartPayload(ChatControllerInitialBotStart(payload: "\(user.addressName ?? "")-commands", behavior: .interactive)))
                }))
                items[.peerSettings]!.append(PeerInfoScreenActionItem(id: ItemBotSettings, text: presentationData.strings.PeerInfo_Bot_ChangeSettings, icon: UIImage(bundleImageName: "Peer Info/BotSettings"), action: {
                    interaction.openPeerMention("botfather", .withBotStartPayload(ChatControllerInitialBotStart(payload: user.addressName ?? "", behavior: .interactive)))
                }))
                items[.peerSettings]!.append(PeerInfoScreenCommentItem(id: ItemBotInfo, text: presentationData.strings.PeerInfo_Bot_BotFatherInfo, linkAction: { _ in
                    interaction.openPeerMention("botfather", .default)
                }))
                
                if let linkedCommunityId = user.linkedCommunityId {
                    if let linkedCommunityData = data.linkedCommunityData, case .member = linkedCommunityData.peer.participationStatus {
                        items[.community]!.append(PeerInfoScreenCommunityItem(
                            id: ItemCommunity,
                            context: context,
                            community: linkedCommunityData.peer,
                            chatCount: linkedCommunityData.cachedData?.linkedPeers.count,
                            action: {
                                guard let controller = interaction.getController() else {
                                    return
                                }
                                let communityController = context.sharedContext.makeCommunityViewScreen(context: context, communityId: linkedCommunityData.peer.id, mode: .sheet)
                                controller.push(communityController)
                            }
                        ))
                        items[.community]!.append(PeerInfoScreenActionItem(id: ItemRemoveFromCommunity, text: presentationData.strings.PeerInfo_Community_RemoveBot, color: .destructive, icon: generateTintedImage(image: UIImage(bundleImageName: "Peer Info/RemoveIcon"), color: presentationData.theme.list.itemDestructiveColor), alignment: .natural, action: {
                            interaction.editingRemoveFromCommunity(linkedCommunityId)
                        }))
                    }
                } else {
                    items[.community]!.append(PeerInfoScreenActionItem(id: ItemAddToCommunity, text: presentationData.strings.PeerInfo_Community_AddBot, color: .accent, icon: generateTintedImage(image: UIImage(bundleImageName: "Item List/CommunitiesIcon"), color: presentationData.theme.list.itemAccentColor), alignment: .natural, action: {
                        interaction.editingOpenAddToCommunity()
                    }))
                    items[.community]!.append(PeerInfoScreenCommentItem(id: ItemAddToCommunityInfo, text: presentationData.strings.PeerInfo_Community_BotInfo))
                }
            } else if !user.flags.contains(.isSupport) {
                let compactName = EnginePeer(user).compactDisplayTitle
                
                if let cachedData = data.cachedData as? CachedUserData {
                    items[.peerNote]!.append(PeerInfoScreenNoteListItem(
                        id: ItemNote,
                        initialValue: chatInputStateStringWithAppliedEntities(cachedData.note?.text ?? "", entities: cachedData.note?.entities ?? []),
                        valueUpdated: { value in
                            interaction.updateNote(value)
                        },
                        requestLayout: { animated in
                            interaction.requestLayout(animated)
                        }
                    ))
                    
                    items[.peerNote]!.append(PeerInfoScreenCommentItem(id: ItemNoteInfo, text: presentationData.strings.PeerInfo_AddNotesInfo))
                    
                    if let _ = cachedData.sendPaidMessageStars {
                        
                    } else {
                        if cachedData.birthday == nil {
                            items[.peerDataSettings]!.append(PeerInfoScreenActionItem(id: ItemSuggestBirthdate, text: presentationData.strings.UserInfo_SuggestBirthdate, color: .accent, icon: UIImage(bundleImageName: "Contact List/AddBirthdayIcon"), action: {
                                interaction.suggestBirthdate()
                            }))
                        }
   
                        items[.peerDataSettings]!.append(PeerInfoScreenActionItem(id: ItemSuggestPhoto, text: presentationData.strings.UserInfo_SuggestPhoto(compactName).string, color: .accent, icon: UIImage(bundleImageName: "Peer Info/SuggestAvatar"), action: {
                            interaction.suggestPhoto()
                        }))
                    }
                }
                
                let setText: String
                if user.photo.first?.isPersonal == true || state.updatingAvatar != nil {
                    setText = presentationData.strings.UserInfo_ChangeCustomPhoto(compactName).string
                } else {
                    setText = presentationData.strings.UserInfo_SetCustomPhoto(compactName).string
                }
                
                items[.peerDataSettings]!.append(PeerInfoScreenActionItem(id: ItemCustomPhoto, text: setText, color: .accent, icon: UIImage(bundleImageName: "Settings/SetAvatar"), action: {
                    interaction.setCustomPhoto()
                }))
                
                if user.photo.first?.isPersonal == true || state.updatingAvatar != nil {
                    var representation: TelegramMediaImageRepresentation?
                    var originalIsVideo: Bool?
                    if let cachedData = data.cachedData as? CachedUserData, case let .known(photo) = cachedData.photo {
                        representation = photo?.representationForDisplayAtSize(PixelDimensions(width: 28, height: 28))
                        originalIsVideo = !(photo?.videoRepresentations.isEmpty ?? true)
                    }
                    
                    let removeText: String
                    if let originalIsVideo {
                        removeText = originalIsVideo ? presentationData.strings.UserInfo_ResetCustomVideo : presentationData.strings.UserInfo_ResetCustomPhoto
                    } else {
                        removeText = user.photo.first?.hasVideo == true ? presentationData.strings.UserInfo_RemoveCustomVideo : presentationData.strings.UserInfo_RemoveCustomPhoto
                    }
                    
                    let imageSignal: Signal<UIImage?, NoError>
                    if let representation, let signal = peerAvatarImage(account: context.account, peerReference: PeerReference(user), authorOfMessage: nil, representation: representation, displayDimensions: CGSize(width: 28.0, height: 28.0)) {
                        imageSignal = signal
                        |> map { data -> UIImage? in
                            return data?.0
                        }
                    } else {
                        imageSignal = peerAvatarCompleteImage(account: context.account, peer: EnginePeer(user), forceProvidedRepresentation: true, representation: representation, size: CGSize(width: 28.0, height: 28.0))
                    }
                    
                    items[.peerDataSettings]!.append(PeerInfoScreenActionItem(id: ItemReset, text: removeText, color: .accent, icon: nil, iconSignal: imageSignal, action: {
                        interaction.resetCustomPhoto()
                    }))
                }
                items[.peerDataSettings]!.append(PeerInfoScreenCommentItem(id: ItemInfo, text: presentationData.strings.UserInfo_CustomPhotoInfo(compactName).string))
            }
            
            if data.isContact {
                items[.peerSettings]!.append(PeerInfoScreenActionItem(id: ItemDelete, text: presentationData.strings.UserInfo_DeleteContact, color: .destructive, action: {
                    interaction.requestDeleteContact()
                }))
            }
        } else if case let .channel(channel) = data.peer {
            switch channel.info {
            case .broadcast:
                let ItemUsername = 1
                let ItemPeerColor = 2
                let ItemInviteLinks = 3
                let ItemDiscussionGroup = 4
                let ItemDeleteChannel = 5
                let ItemReactions = 6
                let ItemAdmins = 7
                let ItemMembers = 8
                let ItemMemberRequests = 9
                let ItemStats = 10
                let ItemBanned = 11
                let ItemRecentActions = 12
                let ItemAffiliatePrograms = 13
                let ItemPostSuggestionsSettings = 14
                let ItemPeerAutoTranslate = 15
                let ItemAddToCommunity = 16
                let ItemAddToCommunityInfo = 17
                let ItemCommunity = 18
                let ItemRemoveFromCommunity = 19
                let ItemWelcomeMessages = 20
                
                let isCreator = channel.flags.contains(.isCreator)

                if channel.hasPermission(.changeInfo) {
                    let linkText: String
                    if let _ = channel.addressName {
                        linkText = presentationData.strings.Channel_Setup_TypePublic
                    } else {
                        linkText = presentationData.strings.Channel_Setup_TypePrivate
                    }
                    items[.peerSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemUsername, label: .text(linkText), text: presentationData.strings.Channel_TypeSetup_Title, icon: PresentationResourcesSettings.channelType, action: {
                        interaction.editingOpenPublicLinkSetup()
                    }))
                }

                if (isCreator && (channel.addressName?.isEmpty ?? true)) || (!channel.flags.contains(.isCreator) && channel.adminRights?.rights.contains(.canInviteUsers) == true) {
                    let invitesText: String
                    if let count = data.invitations?.count, count > 0 {
                        invitesText = "\(count)"
                    } else {
                        invitesText = ""
                    }
                    items[.peerSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemInviteLinks, label: .text(invitesText), text: presentationData.strings.GroupInfo_InviteLinks, icon: PresentationResourcesSettings.links, action: {
                        interaction.editingOpenInviteLinksSetup()
                    }))
                }
                
                if channel.hasPermission(.changeInfo) {
                    let discussionGroupTitle: String
                    if let _ = data.cachedData as? CachedChannelData {
                        if let peer = data.linkedDiscussionPeer {
                            if let addressName = peer.addressName, !addressName.isEmpty {
                                discussionGroupTitle = "@\(addressName)"
                            } else {
                                discussionGroupTitle = peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                            }
                        } else {
                            discussionGroupTitle = presentationData.strings.Channel_DiscussionGroupAdd
                        }
                    } else {
                        discussionGroupTitle = "..."
                    }
                    
                    items[.peerSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemDiscussionGroup, label: .text(discussionGroupTitle), text: presentationData.strings.Channel_DiscussionGroup, icon: PresentationResourcesSettings.chatHistory, action: {
                        interaction.editingOpenDiscussionGroupSetup()
                    }))
                }
                
                if channel.hasPermission(.changeInfo) {
                    let label: String
                    if let cachedData = data.cachedData as? CachedChannelData, case let .known(reactionSettings) = cachedData.reactionSettings {
                        switch reactionSettings.allowedReactions {
                        case .all:
                            label = presentationData.strings.PeerInfo_LabelAllReactions
                        case .empty:
                            if let starsAllowed = reactionSettings.starsAllowed, starsAllowed {
                                label = "1"
                            } else {
                                label = presentationData.strings.PeerInfo_ReactionsDisabled
                            }
                        case let .limited(reactions):
                            var countValue = reactions.count
                            if let starsAllowed = reactionSettings.starsAllowed, starsAllowed {
                                countValue += 1
                            }
                            label = "\(countValue)"
                        }
                    } else {
                        label = ""
                    }
                    let additionalBadgeLabel: String? = nil
                    items[.peerSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemReactions, label: .text(label), additionalBadgeLabel: additionalBadgeLabel, text: presentationData.strings.PeerInfo_Reactions, icon: PresentationResourcesSettings.reactions, action: {
                        interaction.editingOpenReactionsSetup()
                    }))
                }
                
                if channel.hasPermission(.manageWelcomeMessages) {
                    items[.peerSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemWelcomeMessages, label: welcomeMessagesLabel, text: presentationData.strings.GroupInfo_WelcomeMessages, icon: PresentationResourcesSettings.welcome, action: {
                        interaction.editingOpenWelcomeMessages()
                    }))
                }

                if channel.hasPermission(.changeInfo) {
                    var colors: [PeerNameColors.Colors] = []
                    if let nameColor = channel.nameColor.flatMap({ context.peerNameColors.get($0, dark: presentationData.theme.overallDarkAppearance) }) {
                        colors.append(nameColor)
                    }
                    if let profileColor = channel.profileColor.flatMap({ context.peerNameColors.getProfile($0, dark: presentationData.theme.overallDarkAppearance, subject: .palette) }) {
                        colors.append(profileColor)
                    }
                    let colorImage = generateSettingsMenuPeerColorsLabelIcon(colors: colors)
                    
                    var boostIcon: UIImage?
                    if let approximateBoostLevel = channel.approximateBoostLevel, approximateBoostLevel < 1 {
                        boostIcon = generateDisclosureActionBoostLevelBadgeImage(text: presentationData.strings.Channel_Info_BoostLevelPlusBadge("1").string)
                    }
                    items[.peerSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemPeerColor, label: .image(colorImage, colorImage.size), additionalBadgeIcon: boostIcon, text: presentationData.strings.Channel_Info_AppearanceItem, icon: PresentationResourcesSettings.chatAppearance, action: {
                        interaction.editingOpenNameColorSetup()
                    }))
                    
                    let premiumConfiguration = PremiumConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
                    var isLocked = true
                    if let boostLevel = boostStatus?.level, boostLevel >= BoostSubject.autoTranslate.requiredLevel(group: false, context: context, configuration: premiumConfiguration) {
                        isLocked = false
                    }
                    items[.peerSettings]!.append(PeerInfoScreenSwitchItem(id: ItemPeerAutoTranslate, text: presentationData.strings.Channel_Info_AutoTranslate, value: channel.flags.contains(.autoTranslateEnabled), icon: PresentationResourcesSettings.autoTranslate, isLocked: isLocked, toggled: { value in
                        if isLocked {
                            interaction.displayAutoTranslateLocked()
                        } else {
                            interaction.editingToggleAutoTranslate(value)
                        }
                    }))
                }
                
                if channel.hasPermission(.changeInfo) {
                    let labelString: NSAttributedString
                    if channel.linkedMonoforumId != nil {
                        if case let .channel(monoforumPeer) = data.linkedMonoforumPeer {
                            if let sendPaidMessageStars = monoforumPeer.sendPaidMessageStars {
                                let formattedLabel = formatStarsAmountText(sendPaidMessageStars, dateTimeFormat: presentationData.dateTimeFormat)
                                let smallLabelFont = Font.regular(floor(presentationData.listsFontSize.itemListBaseFontSize / 17.0 * 13.0))
                                let labelFont = Font.regular(presentationData.listsFontSize.itemListBaseFontSize)
                                let labelColor = presentationData.theme.list.itemSecondaryTextColor
                                let attributedString = tonAmountAttributedString(formattedLabel, integralFont: labelFont, fractionalFont: smallLabelFont, color: labelColor, decimalSeparator: presentationData.dateTimeFormat.decimalSeparator).mutableCopy() as! NSMutableAttributedString
                                attributedString.insert(NSAttributedString(string: "*", font: labelFont, textColor: labelColor), at: 0)
                                
                                if let range = attributedString.string.range(of: "*") {
                                    attributedString.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .stars(tinted: false)), range: NSRange(range, in: attributedString.string))
                                    attributedString.addAttribute(.baselineOffset, value: 1.5, range: NSRange(range, in: attributedString.string))
                                }
                                labelString = attributedString
                            } else {
                                let labelFont = Font.regular(presentationData.listsFontSize.itemListBaseFontSize)
                                let labelColor = presentationData.theme.list.itemSecondaryTextColor
                                
                                labelString = NSAttributedString(string: presentationData.strings.PeerInfo_AllowChannelMessages_Free, font: labelFont, textColor: labelColor)
                            }
                        } else {
                            let labelFont = Font.regular(presentationData.listsFontSize.itemListBaseFontSize)
                            let labelColor = presentationData.theme.list.itemSecondaryTextColor
                            
                            labelString = NSAttributedString(string: " ", font: labelFont, textColor: labelColor)
                        }
                    } else {
                        let labelFont = Font.regular(presentationData.listsFontSize.itemListBaseFontSize)
                        let labelColor = presentationData.theme.list.itemSecondaryTextColor
                        
                        labelString = NSAttributedString(string: presentationData.strings.PeerInfo_AllowChannelMessages_Off, font: labelFont, textColor: labelColor)
                    }
                    
                    items[.peerSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemPostSuggestionsSettings, label: .attributedText(labelString), text: presentationData.strings.PeerInfo_AllowChannelMessages, icon: PresentationResourcesSettings.channelMessages, action: {
                        interaction.editingOpenPostSuggestionsSetup()
                    }))
                    
                    if let personalChannel = data.personalChannel {
                        let peerId = personalChannel.peer.peerId
                        items[.linkedMonoforum]?.append(PeerInfoScreenPersonalChannelItem(id: 1, context: context, data: personalChannel, controller: { [weak interaction] in
                            guard let interaction else {
                                return nil
                            }
                            return interaction.getController()
                        }, action: { [weak interaction] in
                            guard let interaction else {
                                return
                            }
                            interaction.openChat(peerId)
                        }))
                    }
                }
                
                var canEditMembers = false
                if channel.adminRights != nil || channel.flags.contains(.isCreator) {
                    canEditMembers = true
                }
                if canEditMembers {
                    let adminCount: Int32
                    let memberCount: Int32
                    if let cachedData = data.cachedData as? CachedChannelData {
                        adminCount = cachedData.participantsSummary.adminCount ?? 0
                        memberCount = cachedData.participantsSummary.memberCount ?? 0
                    } else {
                        adminCount = 0
                        memberCount = 0
                    }
                    
                    items[.peerAdditionalSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemAdmins, label: .text("\(adminCount == 0 ? "" : "\(presentationStringsFormattedNumber(adminCount, presentationData.dateTimeFormat.groupingSeparator))")"), text: presentationData.strings.GroupInfo_Administrators, icon: PresentationResourcesSettings.admins, action: {
                        interaction.openParticipantsSection(.admins)
                    }))
                    items[.peerAdditionalSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemMembers, label: .text("\(memberCount == 0 ? "" : "\(presentationStringsFormattedNumber(memberCount, presentationData.dateTimeFormat.groupingSeparator))")"), text: presentationData.strings.Channel_Info_Subscribers, icon: PresentationResourcesSettings.subscribers, action: {
                        interaction.openParticipantsSection(.members)
                    }))
                    
                    if let count = data.requests?.count, count > 0 {
                        items[.peerAdditionalSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemMemberRequests, label: .badge(presentationStringsFormattedNumber(count, presentationData.dateTimeFormat.groupingSeparator), presentationData.theme.list.itemAccentColor), text: presentationData.strings.GroupInfo_MemberRequests, icon: PresentationResourcesSettings.groupRequests, action: {
                            interaction.openParticipantsSection(.memberRequests)
                        }))
                    }
                }
                
                if let cachedData = data.cachedData as? CachedChannelData, cachedData.flags.contains(.canViewStats) {
                    items[.peerAdditionalSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemStats, label: .none, text: presentationData.strings.Channel_Info_Stats, icon: PresentationResourcesSettings.stats, action: {
                        interaction.openStats(.stats)
                    }))
                }
                
                if canEditMembers {
                    let bannedCount: Int32
                    if let cachedData = data.cachedData as? CachedChannelData {
                        bannedCount = cachedData.participantsSummary.kickedCount ?? 0
                    } else {
                        bannedCount = 0
                    }
                    items[.peerAdditionalSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemBanned, label: .text("\(bannedCount == 0 ? "" : "\(presentationStringsFormattedNumber(bannedCount, presentationData.dateTimeFormat.groupingSeparator))")"), text: presentationData.strings.GroupInfo_Permissions_Removed, icon: PresentationResourcesSettings.block, action: {
                        interaction.openParticipantsSection(.banned)
                    }))
                    
                    items[.peerAdditionalSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemRecentActions, label: .none, text: presentationData.strings.Group_Info_AdminLog, icon: PresentationResourcesSettings.recentActions, action: {
                        interaction.openRecentActions()
                    }))
                }
                
                if channel.hasPermission(.changeInfo) {
                    var canJoinRefProgram = false
                    if let data = context.currentAppConfiguration.with({ $0 }).data, let value = data["starref_connect_allowed"] {
                        if let value = value as? Double {
                            canJoinRefProgram = value != 0.0
                        } else if let value = value as? Bool {
                            canJoinRefProgram = value
                        }
                    }
                    
                    if canJoinRefProgram {
                        items[.peerAdditionalSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemAffiliatePrograms, label: .text(""), additionalBadgeLabel: nil, text: presentationData.strings.PeerInfo_ItemAffiliatePrograms_Title, icon: PresentationResourcesSettings.affiliateProgram, action: {
                            interaction.editingOpenAffiliateProgram()
                        }))
                    }
                }
                
                if isCreator {
                    if let linkedCommunityId = channel.linkedCommunityId {
                        if let linkedCommunityData = data.linkedCommunityData {
                            items[.community]!.append(PeerInfoScreenCommunityItem(
                                id: ItemCommunity,
                                context: context,
                                community: linkedCommunityData.peer,
                                chatCount: linkedCommunityData.cachedData?.linkedPeers.count,
                                action: {
                                    guard let controller = interaction.getController() else {
                                        return
                                    }
                                    let communityController = context.sharedContext.makeCommunityViewScreen(context: context, communityId: linkedCommunityData.peer.id, mode: .sheet)
                                    controller.push(communityController)
                                }
                            ))
                            items[.community]!.append(PeerInfoScreenActionItem(id: ItemRemoveFromCommunity, text: presentationData.strings.PeerInfo_Community_RemoveChannel, color: .destructive, icon: generateTintedImage(image: UIImage(bundleImageName: "Peer Info/RemoveIcon"), color: presentationData.theme.list.itemDestructiveColor), alignment: .natural, action: {
                                interaction.editingRemoveFromCommunity(linkedCommunityId)
                            }))
                        }
                    } else {
                        items[.community]!.append(PeerInfoScreenActionItem(id: ItemAddToCommunity, text: presentationData.strings.PeerInfo_Community_AddChannel, color: .accent, icon: generateTintedImage(image: UIImage(bundleImageName: "Item List/CommunitiesIcon"), color: presentationData.theme.list.itemAccentColor), alignment: .natural, action: {
                            interaction.editingOpenAddToCommunity()
                        }))
                        items[.community]!.append(PeerInfoScreenCommentItem(id: ItemAddToCommunityInfo, text: presentationData.strings.PeerInfo_Community_ChannelInfo))
                    }

                    items[.peerActions]!.append(PeerInfoScreenActionItem(id: ItemDeleteChannel, text: presentationData.strings.ChannelInfo_DeleteChannel, color: .destructive, icon: nil, alignment: .natural, action: {
                        interaction.openDeletePeer()
                    }))
                }
            case .group:
                let ItemUsername = 101
                let ItemInviteLinks = 102
                let ItemLinkedChannel = 103
                let ItemPreHistory = 104
                let ItemMembers = 106
                let ItemPermissions = 107
                let ItemAdmins = 108
                let ItemMemberRequests = 109
                let ItemRemovedUsers = 110
                let ItemRecentActions = 111
                let ItemDeleteGroup = 115
                let ItemReactions = 116
                let ItemTopics = 117
                let ItemTopicsText = 118
                let ItemAppearance = 119
                let ItemAddToCommunity = 120
                let ItemAddToCommunityInfo = 121
                let ItemCommunity = 122
                let ItemRemoveFromCommunity = 123
                let ItemWelcomeMessages = 124
                
                let isCreator = channel.flags.contains(.isCreator)
                let isPublic = channel.addressName != nil
                
                if let cachedData = data.cachedData as? CachedChannelData {
                    if isCreator || (channel.adminRights != nil && channel.hasPermission(.pinMessages)) {
                        if cachedData.flags.contains(.canChangeUsername) {
                            items[.peerPublicSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemUsername, label: .text(isPublic ? presentationData.strings.Group_Setup_TypePublic : presentationData.strings.Group_Setup_TypePrivate), text: presentationData.strings.GroupInfo_GroupType, icon: PresentationResourcesSettings.groupType, action: {
                                interaction.editingOpenPublicLinkSetup()
                            }))
                        }
                    }
                    
                    if (isCreator && (channel.addressName?.isEmpty ?? true)) || (!isCreator && channel.adminRights?.rights.contains(.canInviteUsers) == true) {
                        let invitesText: String
                        if let count = data.invitations?.count, count > 0 {
                            invitesText = "\(count)"
                        } else {
                            invitesText = ""
                        }
                        
                        items[.peerDataSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemInviteLinks, label: .text(invitesText), text: presentationData.strings.GroupInfo_InviteLinks, icon: PresentationResourcesSettings.links, action: {
                            interaction.editingOpenInviteLinksSetup()
                        }))
                    }
                            
                    if isCreator || (channel.adminRights != nil && channel.hasPermission(.pinMessages)) {
                        if let linkedDiscussionPeer = data.linkedDiscussionPeer {
                            let peerTitle: String
                            if let addressName = linkedDiscussionPeer.addressName, !addressName.isEmpty {
                                peerTitle = "@\(addressName)"
                            } else {
                                peerTitle = linkedDiscussionPeer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                            }
                                                        
                            items[.peerDataSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemLinkedChannel, label: .text(peerTitle), text: presentationData.strings.Group_LinkedChannel, icon: PresentationResourcesSettings.channels, action: {
                                interaction.editingOpenDiscussionGroupSetup()
                            }))
                        }
                        
                        if isCreator || (channel.adminRights?.rights.contains(.canChangeInfo) == true) {
                            let label: String
                            if let cachedData = data.cachedData as? CachedChannelData, case let .known(reactionSettings) = cachedData.reactionSettings {
                                switch reactionSettings.allowedReactions {
                                case .all:
                                    label = presentationData.strings.PeerInfo_LabelAllReactions
                                case .empty:
                                    label = presentationData.strings.PeerInfo_ReactionsDisabled
                                case let .limited(reactions):
                                    label = "\(reactions.count)"
                                }
                            } else {
                                label = ""
                            }
                            items[.peerDataSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemReactions, label: .text(label), text: presentationData.strings.PeerInfo_Reactions, icon: PresentationResourcesSettings.reactions, action: {
                                interaction.editingOpenReactionsSetup()
                            }))
                        }
                    } else {
                        if isCreator || (channel.adminRights?.rights.contains(.canChangeInfo) == true) {
                            let label: String
                            if let cachedData = data.cachedData as? CachedChannelData, case let .known(reactionSettings) = cachedData.reactionSettings {
                                switch reactionSettings.allowedReactions {
                                case .all:
                                    label = presentationData.strings.PeerInfo_LabelAllReactions
                                case .empty:
                                    label = presentationData.strings.PeerInfo_ReactionsDisabled
                                case let .limited(reactions):
                                    label = "\(reactions.count)"
                                }
                            } else {
                                label = ""
                            }
                            items[.peerDataSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemReactions, label: .text(label), text: presentationData.strings.PeerInfo_Reactions, icon: PresentationResourcesSettings.reactions, action: {
                                interaction.editingOpenReactionsSetup()
                            }))
                        }
                    }
                    
                    if channel.hasPermission(.manageWelcomeMessages) {
                        items[.peerDataSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemWelcomeMessages, label: welcomeMessagesLabel, text: presentationData.strings.GroupInfo_WelcomeMessages, icon: PresentationResourcesSettings.welcome, action: {
                            interaction.editingOpenWelcomeMessages()
                        }))
                    }

                    if channel.hasPermission(.changeInfo) {
                        var colors: [PeerNameColors.Colors] = []
                        if let nameColor = channel.nameColor.flatMap({ context.peerNameColors.get($0, dark: presentationData.theme.overallDarkAppearance) }) {
                            colors.append(nameColor)
                        }
                        if let profileColor = channel.profileColor.flatMap({ context.peerNameColors.getProfile($0, dark: presentationData.theme.overallDarkAppearance, subject: .palette) }) {
                            colors.append(profileColor)
                        }
                        let colorImage = generateSettingsMenuPeerColorsLabelIcon(colors: colors)
                        
                        var boostIcon: UIImage?
                        if let approximateBoostLevel = channel.approximateBoostLevel, approximateBoostLevel < 1 {
                            boostIcon = generateDisclosureActionBoostLevelBadgeImage(text: presentationData.strings.Channel_Info_BoostLevelPlusBadge("1").string)
                        } else {
                            boostIcon = nil
                        }
                        items[.peerDataSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemAppearance, label: .image(colorImage, colorImage.size), additionalBadgeIcon: boostIcon, text: presentationData.strings.Channel_Info_AppearanceItem, icon: PresentationResourcesSettings.chatAppearance, action: {
                            interaction.editingOpenNameColorSetup()
                        }))
                    }

                    if isCreator || (channel.adminRights != nil && channel.hasPermission(.banMembers)), !isPublic, case .known(nil) = cachedData.linkedDiscussionPeerId, !channel.isForumOrMonoForum {
                        items[.peerPublicSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemPreHistory, label: .text(cachedData.flags.contains(.preHistoryEnabled) ? presentationData.strings.GroupInfo_GroupHistoryVisible : presentationData.strings.GroupInfo_GroupHistoryHidden), text: presentationData.strings.GroupInfo_GroupHistoryShort, icon: PresentationResourcesSettings.chatHistory, action: {
                            interaction.editingOpenPreHistorySetup()
                        }))
                    }
                                        
                    if isCreator, let appConfiguration = data.appConfiguration {
                        var minParticipants = 200
                        if let data = appConfiguration.data, let value = data["forum_upgrade_participants_min"] as? Double {
                            minParticipants = Int(value)
                        }
                        
                        var canSetupTopics = false
                        var topicsLimitedReason: TopicsLimitedReason?
                        if channel.flags.contains(.isForum) {
                            canSetupTopics = true
                        } else if case let .known(value) = cachedData.linkedDiscussionPeerId, value != nil {
                            canSetupTopics = true
                            topicsLimitedReason = .discussion
                        } else if let memberCount = cachedData.participantsSummary.memberCount {
                            canSetupTopics = true
                            if Int(memberCount) < minParticipants {
                                topicsLimitedReason = .participants(minParticipants)
                            }
                        }
                        
                        if canSetupTopics {
                            let label = channel.flags.contains(.isForum) ? presentationData.strings.PeerInfo_OptionTopics_Enabled : presentationData.strings.PeerInfo_OptionTopics_Disabled
                            items[.peerDataSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemTopics, label: .text(label), text: presentationData.strings.PeerInfo_OptionTopics, icon: PresentationResourcesSettings.topics, action: {
                                if let topicsLimitedReason = topicsLimitedReason {
                                    interaction.displayTopicsLimited(topicsLimitedReason)
                                } else {
                                    interaction.openForumSettings()
                                }
                            }))
                            
                            items[.peerDataSettings]!.append(PeerInfoScreenCommentItem(id: ItemTopicsText, text: presentationData.strings.PeerInfo_OptionTopicsText))
                        }
                    }
                    
                    var canViewAdminsAndBanned = false
                    if let _ = channel.adminRights {
                        canViewAdminsAndBanned = true
                    } else if channel.flags.contains(.isCreator) {
                        canViewAdminsAndBanned = true
                    }
                    
                    if canViewAdminsAndBanned {
                        var activePermissionCount: Int?
                        if let defaultBannedRights = channel.defaultBannedRights {
                            var count = 0
                            for (right, _) in allGroupPermissionList(peer: .channel(channel), expandMedia: true) {
                                if right == .banSendMedia {
                                    if banSendMediaSubList().allSatisfy({ !defaultBannedRights.flags.contains($0.0) }) {
                                        count += 1
                                    }
                                } else {
                                    if !defaultBannedRights.flags.contains(right) {
                                        count += 1
                                    }
                                }
                            }
                            activePermissionCount = count
                        }
                        
                        items[.peerSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemMembers, label: .text(cachedData.participantsSummary.memberCount.flatMap { "\(presentationStringsFormattedNumber($0, presentationData.dateTimeFormat.groupingSeparator))" } ?? ""), text: presentationData.strings.Group_Info_Members, icon: PresentationResourcesSettings.subscribers, action: {
                            interaction.openParticipantsSection(.members)
                        }))
                        if !channel.flags.contains(.isGigagroup) {
                            items[.peerSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemPermissions, label: .text(activePermissionCount.flatMap({ "\($0)/\(allGroupPermissionList(peer: .channel(channel), expandMedia: true).count)" }) ?? ""), text: presentationData.strings.GroupInfo_Permissions, icon: PresentationResourcesSettings.permissions, action: {
                                interaction.openPermissions()
                            }))
                        }
                        
                        items[.peerSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemAdmins, label: .text(cachedData.participantsSummary.adminCount.flatMap { "\(presentationStringsFormattedNumber($0, presentationData.dateTimeFormat.groupingSeparator))" } ?? ""), text: presentationData.strings.GroupInfo_Administrators, icon: PresentationResourcesSettings.admins, action: {
                            interaction.openParticipantsSection(.admins)
                        }))
                        
                        if let count = data.requests?.count, count > 0 {
                            items[.peerSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemMemberRequests, label: .badge(presentationStringsFormattedNumber(count, presentationData.dateTimeFormat.groupingSeparator), presentationData.theme.list.itemAccentColor), text: presentationData.strings.GroupInfo_MemberRequests, icon: PresentationResourcesSettings.groupRequests, action: {
                                interaction.openParticipantsSection(.memberRequests)
                            }))
                        }
                        
                        items[.peerSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemRemovedUsers, label: .text(cachedData.participantsSummary.kickedCount.flatMap { $0 > 0 ? "\(presentationStringsFormattedNumber($0, presentationData.dateTimeFormat.groupingSeparator))" : "" } ?? ""), text: presentationData.strings.GroupInfo_Permissions_Removed, icon: PresentationResourcesSettings.block, action: {
                            interaction.openParticipantsSection(.banned)
                        }))
                        
                        items[.peerSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemRecentActions, label: .none, text: presentationData.strings.Group_Info_AdminLog, icon: PresentationResourcesSettings.recentActions, action: {
                            interaction.openRecentActions()
                        }))
                    }
                    
                    if isCreator {
                        if let linkedCommunityId = channel.linkedCommunityId {
                            if let linkedCommunityData = data.linkedCommunityData {
                                items[.community]!.append(PeerInfoScreenCommunityItem(
                                    id: ItemCommunity,
                                    context: context,
                                    community: linkedCommunityData.peer,
                                    chatCount: linkedCommunityData.cachedData?.linkedPeers.count,
                                    action: {
                                        guard let controller = interaction.getController() else {
                                            return
                                        }
                                        let communityController = context.sharedContext.makeCommunityViewScreen(context: context, communityId: linkedCommunityData.peer.id, mode: .sheet)
                                        controller.push(communityController)
                                    }
                                ))
                                items[.community]!.append(PeerInfoScreenActionItem(id: ItemRemoveFromCommunity, text: presentationData.strings.PeerInfo_Community_RemoveGroup, color: .destructive, icon: generateTintedImage(image: UIImage(bundleImageName: "Peer Info/RemoveIcon"), color: presentationData.theme.list.itemDestructiveColor), alignment: .natural, action: {
                                    interaction.editingRemoveFromCommunity(linkedCommunityId)
                                }))
                            }
                        } else {
                            items[.community]!.append(PeerInfoScreenActionItem(id: ItemAddToCommunity, text: presentationData.strings.PeerInfo_Community_AddGroup, color: .accent, icon: generateTintedImage(image: UIImage(bundleImageName: "Item List/CommunitiesIcon"), color: presentationData.theme.list.itemAccentColor), alignment: .natural, action: {
                                interaction.editingOpenAddToCommunity()
                            }))
                            items[.community]!.append(PeerInfoScreenCommentItem(id: ItemAddToCommunityInfo, text: presentationData.strings.PeerInfo_Community_GroupInfo))
                        }
                        
                        items[.peerActions]!.append(PeerInfoScreenActionItem(id: ItemDeleteGroup, text: presentationData.strings.Group_DeleteGroup, color: .destructive, icon: nil, alignment: .natural, action: {
                            interaction.openDeletePeer()
                        }))
                    }
                }
            }
        } else if case let .legacyGroup(group) = data.peer {
            let ItemUsername = 101
            let ItemInviteLinks = 102
            let ItemPreHistory = 103
            let ItemPermissions = 104
            let ItemAdmins = 105
            let ItemMemberRequests = 106
            let ItemReactions = 107
            let ItemTopics = 108
            let ItemTopicsText = 109
            let ItemAddToCommunity = 110
            let ItemAddToCommunityInfo = 111
            let ItemWelcomeMessages = 112
            
            var canViewAdminsAndBanned = false
            let canManageWelcomeMessages = group.hasPermission(.manageWelcomeMessages)
            
            if case .creator = group.role {
                if let cachedData = data.cachedData as? CachedGroupData {
                    if cachedData.flags.contains(.canChangeUsername) {
                        items[.peerPublicSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemUsername, label: .text(presentationData.strings.Group_Setup_TypePrivate), text: presentationData.strings.GroupInfo_GroupType, icon: PresentationResourcesSettings.groupType, action: {
                            interaction.editingOpenPublicLinkSetup()
                        }))
                    }
                }
                
                if (group.addressName?.isEmpty ?? true) {
                    let invitesText: String
                    if let count = data.invitations?.count, count > 0 {
                        invitesText = "\(count)"
                    } else {
                        invitesText = ""
                    }
                    
                    items[.peerPublicSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemInviteLinks, label: .text(invitesText), text: presentationData.strings.GroupInfo_InviteLinks, icon: PresentationResourcesSettings.links, action: {
                        interaction.editingOpenInviteLinksSetup()
                    }))
                }
                                
                items[.peerPublicSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemPreHistory, label: .text(presentationData.strings.GroupInfo_GroupHistoryHidden), text: presentationData.strings.GroupInfo_GroupHistoryShort, icon: PresentationResourcesSettings.chatHistory, action: {
                    interaction.editingOpenPreHistorySetup()
                }))
                
                var canSetupTopics = false
                if case .creator = group.role {
                    canSetupTopics = true
                }
                var topicsLimitedReason: TopicsLimitedReason?
                if let appConfiguration = data.appConfiguration {
                    var minParticipants = 200
                    if let data = appConfiguration.data, let value = data["forum_upgrade_participants_min"] as? Double {
                        minParticipants = Int(value)
                    }
                    if Int(group.participantCount) < minParticipants {
                        topicsLimitedReason = .participants(minParticipants)
                    }
                }
                
                if canSetupTopics {
                    items[.peerPublicSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemTopics, label: .text(presentationData.strings.PeerInfo_OptionTopics_Disabled), text: presentationData.strings.PeerInfo_OptionTopics, icon: PresentationResourcesSettings.topics, action: {
                        if let topicsLimitedReason = topicsLimitedReason {
                            interaction.displayTopicsLimited(topicsLimitedReason)
                        } else {
                            interaction.openForumSettings()
                        }
                    }))
                    
                    items[.peerPublicSettings]!.append(PeerInfoScreenCommentItem(id: ItemTopicsText, text: presentationData.strings.PeerInfo_OptionTopicsText))
                }
                
                let label: String
                if let cachedData = data.cachedData as? CachedGroupData, case let .known(reactionSettings) = cachedData.reactionSettings {
                    switch reactionSettings.allowedReactions {
                    case .all:
                        label = presentationData.strings.PeerInfo_LabelAllReactions
                    case .empty:
                        label = presentationData.strings.PeerInfo_ReactionsDisabled
                    case let .limited(reactions):
                        label = "\(reactions.count)"
                    }
                } else {
                    label = ""
                }
                items[.peerSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemReactions, label: .text(label), text: presentationData.strings.PeerInfo_Reactions, icon: PresentationResourcesSettings.reactions, action: {
                    interaction.editingOpenReactionsSetup()
                }))
                
                canViewAdminsAndBanned = true
            } else if case let .admin(rights, _) = group.role {
                if rights.rights.contains(.canChangeInfo) {
                    let label: String
                    if let cachedData = data.cachedData as? CachedGroupData, case let .known(reactionSettings) = cachedData.reactionSettings {
                        switch reactionSettings.allowedReactions {
                        case .all:
                            label = presentationData.strings.PeerInfo_LabelAllReactions
                        case .empty:
                            label = presentationData.strings.PeerInfo_ReactionsDisabled
                        case let .limited(reactions):
                            label = "\(reactions.count)"
                        }
                    } else {
                        label = ""
                    }
                    items[.peerSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemReactions, label: .text(label), text: presentationData.strings.PeerInfo_Reactions, icon: PresentationResourcesSettings.reactions, action: {
                        interaction.editingOpenReactionsSetup()
                    }))
                }
                
                if rights.rights.contains(.canInviteUsers) {
                    let invitesText: String
                    if let count = data.invitations?.count, count > 0 {
                        invitesText = "\(count)"
                    } else {
                        invitesText = ""
                    }
                    
                    items[.peerSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemInviteLinks, label: .text(invitesText), text: presentationData.strings.GroupInfo_InviteLinks, icon: PresentationResourcesSettings.links, action: {
                        interaction.editingOpenInviteLinksSetup()
                    }))
                }
                
                canViewAdminsAndBanned = true
            }

            if canManageWelcomeMessages {
                items[.peerSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemWelcomeMessages, label: welcomeMessagesLabel, text: presentationData.strings.GroupInfo_WelcomeMessages, icon: PresentationResourcesSettings.welcome, action: {
                    interaction.editingOpenWelcomeMessages()
                }))
            }
            
            if canViewAdminsAndBanned {
                var activePermissionCount: Int?
                if let defaultBannedRights = group.defaultBannedRights {
                    var count = 0
                    for (right, _) in allGroupPermissionList(peer: .legacyGroup(group), expandMedia: true) {
                        if right == .banSendMedia {
                            if banSendMediaSubList().allSatisfy({ !defaultBannedRights.flags.contains($0.0) }) {
                                count += 1
                            }
                        } else {
                            if !defaultBannedRights.flags.contains(right) {
                                count += 1
                            }
                        }
                    }
                    activePermissionCount = count
                }
                
                items[.peerSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemPermissions, label: .text(activePermissionCount.flatMap({ "\($0)/\(allGroupPermissionList(peer: .legacyGroup(group), expandMedia: true).count)" }) ?? ""), text: presentationData.strings.GroupInfo_Permissions, icon: PresentationResourcesSettings.permissions, action: {
                    interaction.openPermissions()
                }))
                
                items[.peerSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemAdmins, text: presentationData.strings.GroupInfo_Administrators, icon: PresentationResourcesSettings.admins, action: {
                    interaction.openParticipantsSection(.admins)
                }))
                
                if let count = data.requests?.count, count > 0 {
                    items[.peerSettings]!.append(PeerInfoScreenDisclosureItem(id: ItemMemberRequests, label: .badge(presentationStringsFormattedNumber(count, presentationData.dateTimeFormat.groupingSeparator), presentationData.theme.list.itemAccentColor), text: presentationData.strings.GroupInfo_MemberRequests, icon: PresentationResourcesSettings.groupRequests, action: {
                        interaction.openParticipantsSection(.memberRequests)
                    }))
                }
            }
            
            if case .creator = group.role {
                items[.community]!.append(PeerInfoScreenActionItem(id: ItemAddToCommunity, text: presentationData.strings.PeerInfo_Community_AddGroup, color: .accent, icon: generateTintedImage(image: UIImage(bundleImageName: "Item List/CommunitiesIcon"), color: presentationData.theme.list.itemAccentColor), alignment: .natural, action: {
                    interaction.editingOpenAddToCommunity()
                }))
                items[.community]!.append(PeerInfoScreenCommentItem(id: ItemAddToCommunityInfo, text: presentationData.strings.PeerInfo_Community_GroupInfo))
            }
        }
    }
    
    var result: [(AnyHashable, [PeerInfoScreenItem])] = []
    for section in Section.allCases {
        if let sectionItems = items[section], !sectionItems.isEmpty {
            result.append((section, sectionItems))
        }
    }
    return result
}
