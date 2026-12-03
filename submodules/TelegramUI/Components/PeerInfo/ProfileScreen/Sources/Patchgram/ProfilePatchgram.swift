import Foundation
import UIKit
import Display
import SwiftSignalKit
import AppBundle
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import AccountContext
import TextFormat
import Markdown
import PeerInfoData
import ProfileModel
import PatchgramLegacyUI
import PatchgramPeerInfoUI
import LocalizedPeerData
import TooltipUI

// Patchgram: the fork's profile features on Profile v2 (Appearance ▸ New Design ▸ Profile ▸ Design = "Telegram").
// Each one mirrors what the classic screen does (`PeerInfoProfileItems`, `PeerInfoHeaderNode`,
// `PeerInfoScreenPerformButtonAction`) and reads the same `PatchgramRuntime` mirrors and stores, so both designs
// behave alike. With every fork setting at its default nothing here changes upstream's page.

// MARK: - Menu items

private func patchgramContextIcon(_ name: String, destructive: Bool = false) -> (PresentationTheme) -> UIImage? {
    return { theme in
        return generateTintedImage(image: UIImage(bundleImageName: name), color: destructive ? theme.contextMenu.destructiveColor : theme.contextMenu.primaryColor)
    }
}

/// The trash glyph a saved deleted message carries beside its time, fitted to a context menu icon (the classic screen's
/// `patchgramDeletedMessagesMenuIcon`).
private func patchgramDeletedMessagesMenuIcon(color: UIColor) -> UIImage? {
    guard let glyph = UIImage(bundleImageName: "PatchgramExtendedTrash") else {
        return nil
    }
    let canvasSize = CGSize(width: 24.0, height: 24.0)
    let glyphHeight: CGFloat = 20.0
    let glyphSize = CGSize(width: floor(glyph.size.width * glyphHeight / max(1.0, glyph.size.height)), height: glyphHeight)
    let fitted = generateImage(canvasSize, contextGenerator: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        if let cgImage = glyph.cgImage {
            context.draw(cgImage, in: CGRect(origin: CGPoint(x: floor((size.width - glyphSize.width) / 2.0), y: floor((size.height - glyphSize.height) / 2.0)), size: glyphSize))
        }
    })
    return generateTintedImage(image: fitted, color: color)
}

func profilePatchgramMenuItemAppearance(_ kind: ProfilePatchgramMenuKind, isDestructive: Bool, strings: PresentationStrings) -> ProfileMenuItemAppearance {
    switch kind {
    case .copyValue:
        return ProfileMenuItemAppearance(text: strings.Conversation_ContextMenuCopy, icon: patchgramContextIcon("Chat/Context Menu/Copy"), actsAfterDismissal: true)
    case .toBeginning:
        return ProfileMenuItemAppearance(text: patchgramLocalized("To Beginning"), icon: patchgramContextIcon("PatchgramUp"))
    case .administrators:
        return ProfileMenuItemAppearance(text: strings.GroupInfo_Administrators, icon: patchgramContextIcon("PatchgramAdmins"))
    case .clearSelfMessages:
        // The alert waits for the menu to finish closing, as the classic screen's (`c?.dismiss(completion:)`).
        return ProfileMenuItemAppearance(text: patchgramLocalized("Clear Self Messages"), icon: patchgramContextIcon("PatchgramClearSelf", destructive: true), actsAfterDismissal: true)
    case .deletedMessages:
        return ProfileMenuItemAppearance(text: patchgramLocalized("Deleted Messages"), icon: { theme in
            return patchgramDeletedMessagesMenuIcon(color: theme.contextMenu.primaryColor)
        })
    case let .exportHistory(exportKind):
        let title: String
        switch exportKind {
        case .chat:
            title = "Export chat history"
        case .group:
            title = "Export group history"
        case .channel:
            title = "Export channel history"
        }
        return ProfileMenuItemAppearance(text: patchgramLocalized(title), icon: patchgramContextIcon("PatchgramChatExport"))
    }
}

private func patchgramEntry(_ kind: ProfilePatchgramMenuKind, _ action: ProfilePatchgramAction, destructive: Bool = false) -> ProfileMenuEntry {
    return .item(ProfileMenuItem(kind: .patchgram(kind), isDestructive: destructive, action: .patchgram(action)))
}

/// The header's More menu as the classic screen shows it: the paid-visuals switches take out Send a Gift and Boost, and
/// the fork's own items open the menu as a group of their own, before upstream's (`PeerInfoScreenPerformButtonAction`).
func profilePatchgramMoreMenu(_ entries: [ProfileMenuEntry], data: PeerInfoScreenData?, chatLocation: ChatLocation) -> [ProfileMenuEntry] {
    var items = entries.filter { entry in
        guard case let .item(item) = entry else {
            return true
        }
        if PatchgramRuntime.disablePaidVisualsGifts, item.action == .sendGift {
            return false
        }
        if PatchgramRuntime.disablePaidVisualsPremium, item.action == .openBoost {
            return false
        }
        return true
    }
    // A separator the filter left first, last or doubled.
    var cleaned: [ProfileMenuEntry] = []
    for entry in items {
        if case .separator = entry {
            if cleaned.isEmpty {
                continue
            }
            if case .separator? = cleaned.last {
                continue
            }
        }
        cleaned.append(entry)
    }
    while case .separator? = cleaned.last {
        cleaned.removeLast()
    }
    items = cleaned

    guard let peer = data?.peer else {
        return items
    }
    var forkItems: [ProfileMenuEntry] = []
    var isGroupPeer = false
    switch peer {
    case .user, .legacyGroup:
        forkItems.append(patchgramEntry(.toBeginning, .toBeginning))
        if case .legacyGroup = peer {
            isGroupPeer = true
        }
    case let .channel(channel):
        forkItems.append(patchgramEntry(.toBeginning, .toBeginning))
        if case .group = channel.info {
            isGroupPeer = true
        }
    default:
        break
    }
    if isGroupPeer {
        forkItems.append(patchgramEntry(.administrators, .openAdministrators))
        // Only a supergroup can be posted to anonymously, so only there is it worth searching for messages sent as the
        // group itself.
        var canPostAnonymously = false
        if case .channel = peer {
            canPostAnonymously = true
        }
        forkItems.append(patchgramEntry(.clearSelfMessages, .clearSelfMessages(canPostAnonymously: canPostAnonymously), destructive: true))
    }
    // "Save deleted messages": only while saving is on, since with it off the list could only shrink.
    if PatchgramRuntime.saveDeletedMessages {
        forkItems.append(patchgramEntry(.deletedMessages, .deletedMessages))
    }
    if PatchgramRuntime.chatExport, chatLocation.peerId != nil || data?.peer != nil {
        let exportKind: ProfilePatchgramExportKind
        if isGroupPeer {
            exportKind = .group
        } else if case .channel = peer {
            exportKind = .channel
        } else {
            exportKind = .chat
        }
        forkItems.append(patchgramEntry(.exportHistory(exportKind), .exportHistory))
    }
    if forkItems.isEmpty {
        return items
    }
    if !items.isEmpty {
        forkItems.append(.separator)
    }
    return forkItems + items
}

// MARK: - The snapshot

extension ProfileSnapshot {
    /// The classic screen's fork rules for the values the page draws from the snapshot: the "Full" hiding of the phone and
    /// the usernames, the paid-visuals switches (Premium's emoji status and colours, a collectible's look, the rating,
    /// business hours and location, the wallet balance), Telegram's custom verification, and My Profile's real presence.
    mutating func applyPatchgram(data: PeerInfoScreenData, context: AccountContext, presentationData: PresentationData) {
        guard let peer = data.peer else {
            return
        }
        let isOwnPeer = peer.id == context.account.peerId
        self.applyPatchgramBadges(peer: peer, accountPeerId: context.account.peerId)

        if case let .user(user) = peer {
            let isOtherProfile = user.id != context.account.peerId
            // "Full" leaves the row out altogether: "Hide Phone" for the account's own profile, the Other Profiles switch
            // for everybody else (`infoItems`).
            let hidesPhoneFull = isOtherProfile ? PatchgramRuntime.otherProfileHidePhoneFull : PatchgramRuntime.hidePhone
            if hidesPhoneFull {
                self.phone = nil
            }
            if isOtherProfile && PatchgramRuntime.otherProfileHideUsernamesFull {
                self.usernames = nil
            }
            if self.isMyProfile {
                // The account's own status as the server reports it ("online", "last seen at 13:20", which "Always
                // Offline" makes the usual answer), as the classic header shows it; "online" until the first answer.
                if let text = data.status?.text, !text.isEmpty {
                    self.statusText = text
                }
            }
        }

        // "Paid Visuals — Business": the opening hours and the address.
        if PatchgramRuntime.disablePaidVisualsBusiness {
            self.hasBusinessHours = false
            self.location = nil
        }
        // "Paid Visuals — Custom Verification": Telegram's verifier icon before the name, and its footer.
        if PatchgramRuntime.hideCustomVerification {
            self.verificationIconFileId = nil
        }
        if let verification = ProfileScreenComponent.peerVerification(data.cachedData), PatchgramRuntime.shouldHideCustomVerification(verification) {
            self.hasVerification = false
        }
        // "Paid Visuals — Rating": the level beside the status.
        if PatchgramRuntime.disablePaidVisualsRating {
            self.level = nil
        }
        // The wallet balance pill: "Hide Visual Balance" for the account's own profile or for everybody else, and
        // "Paid Visuals — Money".
        let hidesVisualBalance = isOwnPeer ? PatchgramRuntime.hideMyProfileVisualBalance : PatchgramRuntime.hideOtherProfilesVisualBalance
        if hidesVisualBalance || PatchgramRuntime.disablePaidVisualsMoney {
            self.walletBalanceNano = nil
        }

        var isStarGiftStatus = false
        if let status = peer.emojiStatus, case .starGift = status.content {
            isStarGiftStatus = true
        }
        if PatchgramRuntime.disablePaidVisualsPremium {
            // "Paid Visuals — Telegram Premium": no emoji status and no paid cover (a profile colour or a collectible);
            // Premium's own star takes the status's place, as in the classic header.
            let hadEmojiStatus = self.emojiStatusFileId != nil
            self.emojiStatusFileId = nil
            if hadEmojiStatus && self.badge == nil && peer.isPremium && !peer.isFake && !peer.isScam {
                let premiumConfiguration = PremiumConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
                if !premiumConfiguration.isPremiumDisabled && (!isOwnPeer || self.isMyProfile) {
                    self.badge = .premium
                }
            }
            self.look = .standard
        } else if PatchgramRuntime.disablePaidVisualsGifts && isStarGiftStatus {
            // "Paid Visuals — Gifts": a collectible's cover gives way to the profile colour, if any.
            if let profileColor = peer.profileColor {
                let colors = context.peerNameColors.getProfile(profileColor, dark: presentationData.theme.overallDarkAppearance)
                self.look = profileColorLook(main: ProfileRGB(colors.main), secondary: colors.secondary.flatMap { ProfileRGB($0) })
            } else {
                self.look = .standard
            }
        }
        if PatchgramRuntime.disablePaidVisualsGifts {
            // Every "Send a Gift" entry point: the More menu's item and a birthday's gift.
            self.moreMenu.giftsDisallowed = true
            self.rowContext.birthdayGiftAllowed = false
        }
    }
}

// MARK: - Hiding and prices in the info card

/// A collectible's purchase price ("Collectible Prices"), in the currency the settings ask for: a GRAM amount is drawn
/// after the GRAM icon, a USD one carries its own "$".
struct ProfilePatchgramPrice: Equatable {
    var text: String
    var hasGramIcon: Bool
}

func profilePatchgramCollectiblePrice(context: AccountContext, subject: PatchgramCollectiblePriceStore.Subject, presentationData: PresentationData) -> ProfilePatchgramPrice? {
    guard PatchgramRuntime.nftCollectiblePrices, let amount = PatchgramCollectiblePriceStore.shared.cachedAmount(accountPeerId: context.account.peerId, subject: subject) else {
        return nil
    }
    switch amount {
    case let .gram(nano):
        return ProfilePatchgramPrice(text: formatTonAmountText(nano, dateTimeFormat: presentationData.dateTimeFormat), hasGramIcon: true)
    case let .usd(cents):
        return ProfilePatchgramPrice(text: formatTonUsdValue(cents, divide: false, rate: 0.01, dateTimeFormat: presentationData.dateTimeFormat), hasGramIcon: false)
    }
}

/// What the info card's phone, username and link rows need beyond the model's rows: the Other Profiles / My Profile
/// spoilers and capture protection, and the collectibles' prices.
struct ProfilePatchgramRowOptions: Equatable {
    var hidesPhone = false
    var phoneIsCaptureProtected = false
    var hidesUsernames = false
    var usernamesAreCaptureProtected = false
    var phonePrice: ProfilePatchgramPrice?
    /// By username, without its "@".
    var usernamePrices: [String: ProfilePatchgramPrice] = [:]

    init() {
    }

    init(data: PeerInfoScreenData?, context: AccountContext, presentationData: PresentationData) {
        guard let peer = data?.peer else {
            return
        }
        switch peer {
        case let .user(user):
            // The same coverings exist twice, for other people's profiles and for the account's own.
            let isOtherProfile = user.id != context.account.peerId
            self.hidesPhone = isOtherProfile ? PatchgramRuntime.otherProfileHidePhone : PatchgramRuntime.myProfileHidePhone
            self.phoneIsCaptureProtected = isOtherProfile ? PatchgramRuntime.otherProfileHidePhoneOnCapture : PatchgramRuntime.myProfileHidePhoneOnCapture
            self.hidesUsernames = isOtherProfile ? PatchgramRuntime.otherProfileHideUsernames : PatchgramRuntime.myProfileHideUsernames
            self.usernamesAreCaptureProtected = isOtherProfile ? PatchgramRuntime.otherProfileHideUsernamesOnCapture : PatchgramRuntime.myProfileHideUsernamesOnCapture
            if let phone = user.phone, PatchgramCollectiblePriceStore.Subject.isCollectiblePhoneNumber(phone) {
                self.phonePrice = profilePatchgramCollectiblePrice(context: context, subject: .phoneNumber(phone), presentationData: presentationData)
            }
            self.collectPrices(usernames: user.usernames.filter { $0.isActive }.map(\.username) + (user.addressName.map { [$0] } ?? []), context: context, presentationData: presentationData)
        case let .channel(channel):
            self.collectPrices(usernames: channel.usernames.filter { $0.isActive }.map(\.username) + (channel.addressName.map { [$0] } ?? []), context: context, presentationData: presentationData)
        default:
            break
        }
    }

    private mutating func collectPrices(usernames: [String], context: AccountContext, presentationData: PresentationData) {
        for username in usernames where self.usernamePrices[username] == nil {
            if let price = profilePatchgramCollectiblePrice(context: context, subject: .username(username), presentationData: presentationData) {
                self.usernamePrices[username] = price
            }
        }
    }
}

/// The subjects whose purchase price the store is asked for (the classic screen's `patchgramRequestCollectiblePrices`).
func profilePatchgramCollectibleSubjects(data: PeerInfoScreenData) -> [PatchgramCollectiblePriceStore.Subject] {
    guard let peer = data.peer else {
        return []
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
    return subjects
}

/// A value in the card's value font with a spoiler over all of it when `hidden`. The spoiler survives "Disable
/// spoilers" (`patchgramKeepSpoilers`): it is the app's own covering, not the sender's.
func profilePatchgramValueText(_ text: String, hidden: Bool, color: UIColor, linkColor: UIColor, fontSize: CGFloat = 17.0) -> NSAttributedString {
    guard hidden, !text.isEmpty else {
        return NSAttributedString(string: text, attributes: [.font: Font.regular(fontSize), .foregroundColor: color])
    }
    let font = Font.regular(fontSize)
    let entities = [MessageTextEntity(range: 0 ..< (text as NSString).length, type: .Spoiler)]
    return stringWithAppliedEntities(text, entities: entities, baseColor: color, linkColor: linkColor, baseFont: font, linkFont: font, boldFont: Font.medium(fontSize), italicFont: Font.italic(fontSize), boldItalicFont: Font.semiboldItalic(fontSize), fixedFont: Font.monospace(fontSize), blockQuoteFont: font, message: nil, patchgramKeepSpoilers: true)
}

/// Appends " (<GRAM icon><amount>)" or " ($<amount>)" after `text`, in `color`. The GRAM icon is a tinted inline TON
/// glyph in `iconColor`. `linkMention`: the username the price belongs to, so the name and its price open as one link.
func profilePatchgramAppendingPrice(_ text: NSAttributedString, price: ProfilePatchgramPrice, color: UIColor, iconColor: UIColor, fontSize: CGFloat, linkMention: (mention: String, start: Int)? = nil) -> NSAttributedString {
    let result = NSMutableAttributedString(attributedString: text)
    let start = result.length
    let tag = price.hasGramIcon ? "(#\(price.text))" : "(\(price.text))"
    result.append(NSAttributedString(string: " " + tag, attributes: [.font: Font.regular(fontSize), .foregroundColor: color]))
    if price.hasGramIcon {
        let iconRange = NSRange(location: start + 2, length: 1)
        result.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .ton(tinted: true)), range: iconRange)
        result.addAttribute(.foregroundColor, value: iconColor, range: iconRange)
        result.addAttribute(.baselineOffset, value: 1.5, range: iconRange)
    }
    if let linkMention {
        let linkRange = NSRange(location: linkMention.start, length: result.length - linkMention.start)
        result.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.PeerTextMention), value: linkMention.mention, range: linkRange)
    }
    return result
}

/// The "also @a, @b" line under a username or a link, each collectible username followed by its price, the whole line
/// under a spoiler when the usernames are hidden (covering only the first line left the others in plain sight).
func profilePatchgramAdditionalUsernamesText(_ usernames: [String], options: ProfilePatchgramRowOptions, hidden: Bool, strings: PresentationStrings, color: UIColor, linkColor: UIColor) -> NSAttributedString? {
    guard !usernames.isEmpty else {
        return nil
    }
    let fontSize: CGFloat = 15.0
    let font = Font.regular(fontSize)
    let full = strings.Profile_AdditionalUsernames(usernames.map { "@\($0)" }.joined(separator: ", "))
    let fullText = full.string
    var entities = generateTextEntities(fullText, enabledTypes: [.mention])
    if hidden {
        entities.append(MessageTextEntity(range: 0 ..< (fullText as NSString).length, type: .Spoiler))
    }
    let base = stringWithAppliedEntities(fullText, entities: entities, baseColor: color, linkColor: linkColor, baseFont: font, linkFont: font, boldFont: Font.medium(fontSize), italicFont: Font.italic(fontSize), boldItalicFont: Font.semiboldItalic(fontSize), fixedFont: Font.monospace(fontSize), blockQuoteFont: font, underlineLinks: false, message: nil, patchgramKeepSpoilers: hidden)
    let prices = usernames.compactMap { options.usernamePrices[$0] }
    guard !prices.isEmpty, let listRange = full.ranges.first?.range else {
        return base
    }
    // Rebuilt with each price inserted after its username, the mentions and the spoiler carried over.
    let result = NSMutableAttributedString(attributedString: base.attributedSubstring(from: NSRange(location: 0, length: listRange.location)))
    for (index, username) in usernames.enumerated() {
        if index != 0 {
            result.append(NSAttributedString(string: ", ", attributes: [.font: font, .foregroundColor: color]))
        }
        let mention = "@\(username)"
        let start = result.length
        result.append(NSAttributedString(string: mention, attributes: [.font: font, .foregroundColor: linkColor, NSAttributedString.Key(rawValue: TelegramTextAttributes.PeerTextMention): mention]))
        if let price = options.usernamePrices[username] {
            let appended = profilePatchgramAppendingPrice(result, price: price, color: linkColor, iconColor: linkColor, fontSize: fontSize, linkMention: (mention, start))
            result.setAttributedString(appended)
        }
    }
    let tailStart = listRange.location + listRange.length
    if tailStart < base.length {
        result.append(base.attributedSubstring(from: NSRange(location: tailStart, length: base.length - tailStart)))
    }
    if hidden, result.length > 0 {
        result.addAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.Spoiler), value: true, range: NSRange(location: 0, length: result.length))
    }
    return result
}

// MARK: - The fork's own rows

/// The city each Telegram data centre lives in (from the public DC list), for the data center row.
private func profilePatchgramDataCenterCity(_ dcId: Int) -> String? {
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

private func profilePatchgramJoinedDateString(timestamp: Int32, strings: PresentationStrings) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: strings.baseLanguageCode)
    formatter.dateFormat = "dd MMMM yyyy HH:mm:ss"
    return formatter.string(from: Date(timeIntervalSince1970: Double(timestamp)))
}

/// Where the two kinds of chat keep the date this account joined them (the classic screen's `patchgramJoinedTimestamp`):
/// a channel's or supergroup's from the join-date store, a legacy group's from its participant list, a creator's the
/// chat's creation date.
func profilePatchgramJoinedTimestamp(data: PeerInfoScreenData, accountPeerId: EnginePeer.Id) -> Int32? {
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

/// The fork's rows in cards of their own (the classic screen's `.idInfo` and `.patchgramJoined` sections), with what
/// each does: the profile ID (its data center folded in when asked), the data center, the registration month, the
/// mutual contact mark, and the two joined dates. Every value copies from its menu, which a tap opens too.
func profilePatchgramSections(data: PeerInfoScreenData?, context: AccountContext, strings: PresentationStrings, colors: ProfileInfoCardView.Colors, memberJoined: (title: String, timestamp: Int32)?) -> (sections: [ProfileSectionStackView.Section], interactions: [String: ProfileRowInteraction]) {
    guard let data, let peer = data.peer else {
        return ([], [:])
    }
    var interactions: [String: ProfileRowInteraction] = [:]

    func row(id: String, label: String, text: String, copyValue: String?, hidden: Bool = false, isCaptureProtected: Bool = false) -> ProfileInfoCardView.Row {
        var item = ProfileInfoCardView.Row(
            id: id,
            label: label,
            value: profilePatchgramValueText(text, hidden: hidden, color: colors.value, linkColor: colors.accentAction),
            handleSpoilers: hidden,
            hasTap: copyValue != nil,
            hasMenu: copyValue != nil,
            accessibilityLabel: label.isEmpty ? text : "\(label), \(text)",
            accessibilityMoreLabel: strings.Common_More
        )
        item.isCaptureProtected = isCaptureProtected
        if let copyValue {
            interactions[id] = ProfileRowInteraction(tap: .menu, menu: [.item(ProfileMenuItem(kind: .patchgram(.copyValue), action: .patchgram(.copyValue(copyValue))))])
        } else {
            interactions[id] = ProfileRowInteraction(tap: .none, menu: [])
        }
        return item
    }

    var infoRows: [ProfileInfoCardView.Row] = []
    // Show Profile ID / Show Data Center (Patchgram ▸ Accounts).
    if PatchgramRuntime.showProfileId {
        let rawId = peer.id.id._internalGetInt64Value()
        let idText: String
        if case .channel = peer {
            idText = "-100\(rawId)"
        } else {
            idText = "\(rawId)"
        }
        let isOtherPeer = peer.id != context.account.peerId
        var dataCenterId: Int?
        if PatchgramRuntime.showDataCenter, let smallProfileImage = peer.smallProfileImage, let resource = smallProfileImage.resource as? CloudPeerPhotoSizeMediaResource {
            dataCenterId = resource.datacenterId
        }
        // "Full" on another peer's id leaves the row out; the data center is another value and keeps its own row.
        let showsIdRow = !(isOtherPeer && PatchgramRuntime.otherProfileHideIdFull)
        // "Data Center next to ID": "123456789 (DC 2, Amsterdam)"; only the id is covered and copied.
        let dataCenterInIdRow = showsIdRow && PatchgramRuntime.showDataCenterWithId && dataCenterId != nil
        if showsIdRow {
            let hidden = isOtherPeer ? PatchgramRuntime.otherProfileHideId : PatchgramRuntime.myProfileHideId
            let isCaptureProtected = isOtherPeer ? PatchgramRuntime.otherProfileHideIdOnCapture : PatchgramRuntime.myProfileHideIdOnCapture
            var idRow = row(id: "patchgram.id", label: patchgramLocalized("Peer ID"), text: idText, copyValue: idText, hidden: hidden, isCaptureProtected: isCaptureProtected)
            if dataCenterInIdRow, let dcId = dataCenterId {
                let suffix: String
                if let city = profilePatchgramDataCenterCity(dcId)?.components(separatedBy: ",").first {
                    suffix = " (DC \(dcId), \(city))"
                } else {
                    suffix = " (DC \(dcId))"
                }
                let value = NSMutableAttributedString(attributedString: idRow.value)
                value.append(NSAttributedString(string: suffix, attributes: ProfileInfoCardView.valueAttributes(color: colors.value)))
                idRow.value = value
                idRow.accessibilityLabel = "\(patchgramLocalized("Peer ID")), \(idText)\(suffix)"
            }
            infoRows.append(idRow)
        }
        if !dataCenterInIdRow, let dcId = dataCenterId {
            // Only the raw id is copied; the city is shown for context.
            let text = profilePatchgramDataCenterCity(dcId).map { "\(dcId) \($0)" } ?? "\(dcId)"
            infoRows.append(row(id: "patchgram.dc", label: patchgramLocalized("Datacenter"), text: text, copyValue: "\(dcId)"))
        }
    }
    // Show Registration Date: the estimated month, once the DateReg lookup has answered (no placeholder before).
    if PatchgramRuntime.showRegistrationDate, !context.account.testingEnvironment, case let .user(user) = peer, !user.isDeleted, user.botInfo == nil {
        if let registration = PatchgramRegistrationDateStore.shared.cachedDate(userId: user.id.id._internalGetInt64Value()) {
            // stringForMonth takes a tm-style month (0-based) and the year offset from 1900.
            let dateText = stringForMonth(strings: strings, month: registration.month - 1, ofYear: registration.year - 1900)
            infoRows.append(row(id: "patchgram.registration", label: patchgramLocalized("Registered"), text: dateText, copyValue: dateText))
        }
    }
    // Show Mutual Contact: one plain line, present only for a mutual contact; nothing to copy.
    if PatchgramRuntime.showMutualContact, case let .user(user) = peer, user.flags.contains(.mutualContact), !user.isDeleted, user.botInfo == nil, user.id != context.account.peerId {
        infoRows.append(row(id: "patchgram.mutualContact", label: "", text: patchgramLocalized("Mutual contact"), copyValue: nil))
    }

    var joinedRows: [ProfileInfoCardView.Row] = []
    // Show Joined Date: this account's membership of the chat shown (never on a topic, which would repeat the group's).
    if PatchgramRuntime.showChannelJoinedDate, data.threadData == nil, let timestamp = profilePatchgramJoinedTimestamp(data: data, accountPeerId: context.account.peerId) {
        let dateText = profilePatchgramJoinedDateString(timestamp: timestamp, strings: strings)
        joinedRows.append(row(id: "patchgram.joined", label: patchgramLocalized("Joined date"), text: dateText, copyValue: dateText))
    }
    // The member's membership of the chat their profile was opened from, named in the label.
    if let memberJoined {
        let dateText = profilePatchgramJoinedDateString(timestamp: memberJoined.timestamp, strings: strings)
        joinedRows.append(row(id: "patchgram.memberJoined", label: patchgramLocalizedFormat("Joined %@", memberJoined.title), text: dateText, copyValue: dateText))
    }

    var sections: [ProfileSectionStackView.Section] = []
    if !infoRows.isEmpty {
        sections.append(ProfileSectionStackView.Section(id: "patchgram.idInfo", header: nil, rows: infoRows, footer: nil))
    }
    if !joinedRows.isEmpty {
        sections.append(ProfileSectionStackView.Section(id: "patchgram.joined", header: nil, rows: joinedRows, footer: nil))
    }
    return (sections, interactions)
}

// MARK: - The Patchgram badge footer

/// The footer under the last card for a Patchgram-verified peer (the classic screen's comment item 9005): the badge's
/// description, with Learn More for the purchasable tiers. On a user's profile only for others, or for the account itself
/// while its badge is shown ("Hide my badge" off).
func profilePatchgramVerificationFooter(data: PeerInfoScreenData?, context: AccountContext, presentationData: PresentationData, color: UIColor, linkColor: UIColor, fontSize: CGFloat) -> ProfileSectionStackView.Footer? {
    guard let peer = data?.peer else {
        return nil
    }
    let verification: PatchgramVerification?
    switch peer {
    case let .user(user):
        if user.id == context.account.peerId && PatchgramRuntime.disableVisualBadge {
            return nil
        }
        verification = user.isPatchgramVerified ? user.patchgramVerification : nil
    case let .channel(channel):
        verification = channel.patchgramVerification
    case let .legacyGroup(group):
        verification = group.patchgramVerification
    default:
        verification = nil
    }
    guard let verification else {
        return nil
    }
    let defaultDescription = verification.kind == .developer ? PatchgramVerificationConfiguration.developerDescriptionSuffix : PatchgramVerificationConfiguration.supporterDescription
    guard let template = verification.descriptionTemplate(defaultEntitlementDescription: defaultDescription) else {
        return nil
    }
    let description = patchgramBadgeDescription(template, peer: peer, strings: presentationData.strings, nameDisplayOrder: presentationData.nameDisplayOrder)
    var text = description
    // Learn More offers the reader a badge to buy, so it follows the purchasable tiers only.
    if verification.tier.isPurchasable {
        text = "\(description) [\(PatchgramVerificationConfiguration.learnMoreTitle)](\(PatchgramVerificationConfiguration.learnMoreURL))"
    }
    let font = Font.regular(fontSize)
    let body = parseMarkdownIntoAttributedString(text, attributes: MarkdownAttributes(
        body: MarkdownAttributeSet(font: font, textColor: color),
        bold: MarkdownAttributeSet(font: font, textColor: color),
        link: MarkdownAttributeSet(font: font, textColor: linkColor),
        linkAttribute: { contents in
            return (TelegramTextAttributes.URL, contents)
        }
    ))
    // The badge's own custom emoji before the text; an older granted item without one keeps the legacy image.
    if let fileId = verification.descriptionItem?.customEmojiFileId {
        let result = NSMutableAttributedString(string: "  ", attributes: [.font: font, .foregroundColor: color])
        result.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: fileId, file: nil), range: NSMakeRange(0, 1))
        result.append(body)
        return .comment(result, icon: nil)
    }
    let icon = UIImage(bundleImageName: "PatchgramVerificationBadge").flatMap { image -> UIImage? in
        let side: CGFloat = 14.0
        let scaled = generateImage(CGSize(width: side, height: side), contextGenerator: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            if let cgImage = image.cgImage {
                context.draw(cgImage, in: CGRect(origin: CGPoint(), size: size))
            }
        })
        return generateTintedImage(image: scaled, color: .white)
    }
    return .comment(body, icon: icon)
}

// MARK: - The member's joined date

/// The group or channel this profile was opened from, for the "Joined <chat>" row: the nearest group-like chat or
/// profile under it in the navigation stack (the classic screen's `patchgramMemberJoinSourcePeerId`).
func profilePatchgramMemberJoinSourcePeerId(controller: ViewController) -> EnginePeer.Id? {
    guard let navigationController = controller.navigationController as? NavigationController else {
        return nil
    }
    let groupNamespaces = [Namespaces.Peer.CloudGroup, Namespaces.Peer.CloudChannel]
    for viewController in navigationController.viewControllers.reversed() {
        if viewController === controller {
            continue
        }
        if let infoController = viewController as? PeerInfoScreen {
            if groupNamespaces.contains(infoController.peerId.namespace) {
                return infoController.peerId
            }
        } else if let chatController = viewController as? ChatController, let chatPeerId = chatController.chatLocation.peerId, groupNamespaces.contains(chatPeerId.namespace) {
            return chatPeerId
        }
    }
    return nil
}

// MARK: - The screen's inputs

/// What the fork's rows read beyond the screen data, kept on the component so a store's answer lays the page out again:
/// a revision bumped when the registration-date, join-date or collectible-price store answers, and the member's joined
/// date in the chat the profile was opened from.
struct ProfilePatchgramExtras: Equatable {
    var revision: Int = 0
    var memberJoinedTitle: String?
    var memberJoinedTimestamp: Int32?

    var memberJoined: (title: String, timestamp: Int32)? {
        guard PatchgramRuntime.showChannelJoinedDate, let title = self.memberJoinedTitle, let timestamp = self.memberJoinedTimestamp else {
            return nil
        }
        return (title, timestamp)
    }
}

/// The lookups the fork's rows wait for (the classic screen's `updatePatchgramRegistrationDate`,
/// `updatePatchgramChannelJoinDate`, `updatePatchgramMemberJoinDate`, `patchgramRequestCollectiblePrices`): it asks
/// the stores for this profile's values, and reports a change (`onChange`, with the new extras) whenever one of them
/// answers for it, since the rows are built from the stores' caches during layout.
final class ProfilePatchgramStoreObserver {
    private let context: AccountContext
    private let peerId: EnginePeer.Id
    private(set) var extras = ProfilePatchgramExtras()
    var onChange: ((ProfilePatchgramExtras) -> Void)?

    private var data: PeerInfoScreenData?
    private var registrationDisposable: Disposable?
    private var joinDateDisposable: Disposable?
    private var priceDisposable: Disposable?
    private var memberJoinTitleDisposable: Disposable?
    private var memberJoinPeerId: EnginePeer.Id?
    private var memberJoinRequested = false
    private var requestedPrices = Set<PatchgramCollectiblePriceStore.Subject>()

    init(context: AccountContext, peerId: EnginePeer.Id) {
        self.context = context
        self.peerId = peerId
    }

    deinit {
        self.registrationDisposable?.dispose()
        self.joinDateDisposable?.dispose()
        self.priceDisposable?.dispose()
        self.memberJoinTitleDisposable?.dispose()
    }

    private func changed() {
        self.extras.revision += 1
        self.onChange?(self.extras)
    }

    /// Asks for what the data's peer shows. Called with every data update; each store dedupes its own requests.
    func update(data: PeerInfoScreenData) {
        self.data = data
        let context = self.context
        let peer = data.peer

        // Show Registration Date. Bots are excluded: the lookup is billed per id and a bot has no date worth showing.
        if PatchgramRuntime.showRegistrationDate, case let .user(user) = peer, !user.isDeleted, user.botInfo == nil {
            let userId = user.id.id._internalGetInt64Value()
            if self.registrationDisposable == nil {
                self.registrationDisposable = (PatchgramRegistrationDateStore.shared.updated
                |> deliverOnMainQueue).startStrict(next: { [weak self] updatedUserId in
                    guard let self, case let .user(user) = self.data?.peer, user.id.id._internalGetInt64Value() == updatedUserId else {
                        return
                    }
                    self.changed()
                })
            }
            PatchgramRegistrationDateStore.shared.request(userId: userId)
        }

        // Show Joined Date: this account's membership of the channel or supergroup shown.
        if PatchgramRuntime.showChannelJoinedDate, case let .channel(channel) = peer, channel.participationStatus == .member {
            self.observeJoinDates()
            PatchgramChannelJoinDateStore.shared.request(context: context, peerId: channel.id, participantId: context.account.peerId)
        }

        // Collectible Prices: every username and +888 number the profile shows.
        if PatchgramRuntime.nftCollectiblePrices {
            let subjects = profilePatchgramCollectibleSubjects(data: data).filter { !self.requestedPrices.contains($0) }
            if !subjects.isEmpty {
                if self.priceDisposable == nil {
                    self.priceDisposable = (PatchgramCollectiblePriceStore.shared.updated
                    |> deliverOnMainQueue).startStrict(next: { [weak self] _ in
                        self?.changed()
                    })
                }
                for subject in subjects {
                    self.requestedPrices.insert(subject)
                    PatchgramCollectiblePriceStore.shared.request(context: context, subject: subject)
                }
            }
        }
    }

    /// The member's joined date in the group or channel the profile was opened from, found in the navigation stack once
    /// the screen is in it (not for the account's own profiles).
    func updateMemberJoin(controller: ViewController, isOwnProfile: Bool) {
        guard PatchgramRuntime.showChannelJoinedDate, !isOwnProfile, case let .user(user) = self.data?.peer else {
            return
        }
        if self.memberJoinPeerId == nil {
            guard let sourcePeerId = profilePatchgramMemberJoinSourcePeerId(controller: controller) else {
                return
            }
            self.memberJoinPeerId = sourcePeerId
            self.memberJoinTitleDisposable = (self.context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: sourcePeerId))
            |> deliverOnMainQueue).startStrict(next: { [weak self] peer in
                guard let self else {
                    return
                }
                let title = peer?.compactDisplayTitle
                if self.extras.memberJoinedTitle != title {
                    self.extras.memberJoinedTitle = title
                    self.changed()
                }
            })
        }
        guard let sourcePeerId = self.memberJoinPeerId else {
            return
        }
        self.refreshMemberJoinTimestamp()
        if !self.memberJoinRequested {
            self.memberJoinRequested = true
            self.observeJoinDates()
            PatchgramChannelJoinDateStore.shared.request(context: self.context, peerId: sourcePeerId, participantId: user.id)
        }
    }

    private func refreshMemberJoinTimestamp() {
        guard let sourcePeerId = self.memberJoinPeerId else {
            return
        }
        self.extras.memberJoinedTimestamp = PatchgramChannelJoinDateStore.shared.cachedDate(accountPeerId: self.context.account.peerId, peerId: sourcePeerId, participantId: self.peerId)
    }

    private func observeJoinDates() {
        guard self.joinDateDisposable == nil else {
            return
        }
        let accountPeerId = self.context.account.peerId
        self.joinDateDisposable = (PatchgramChannelJoinDateStore.shared.updated
        |> deliverOnMainQueue).startStrict(next: { [weak self] key in
            guard let self, key.accountPeerId == accountPeerId else {
                return
            }
            let isOwnMembershipRow = key.participantId == accountPeerId && self.data?.peer?.id == key.peerId
            let isMemberRow = key.participantId == self.peerId && key.peerId == self.memberJoinPeerId
            if isMemberRow {
                self.refreshMemberJoinTimestamp()
            }
            if isOwnMembershipRow || isMemberRow {
                self.changed()
            }
        })
    }
}

/// Patchgram "Copy/Save protected content" (Premium): a copy-protected chat's profile stays capturable, as the classic
/// screen's `updatePatchgramCaptureProtection`.
func profilePatchgramIsCopyProtected(_ isCopyProtected: Bool) -> Bool {
    return isCopyProtected && !PatchgramRuntime.enableCopyProtectedContent
}

// MARK: - The badges beside the name

/// The Patchgram badges each side of the name (`docs/patchgram-badges.md`): none on a media-only page (Saved
/// Messages), none on the account's own profile while "Hide my badge" is on.
func profilePatchgramBadgeItems(peer: EnginePeer?, accountPeerId: EnginePeer.Id, isMediaOnly: Bool) -> (left: [PatchgramBadgeItem], right: [PatchgramBadgeItem]) {
    guard let peer, !isMediaOnly, let verification = peer.patchgramVerification else {
        return ([], [])
    }
    if peer.id == accountPeerId && PatchgramRuntime.disableVisualBadge {
        return ([], [])
    }
    return (verification.items.filter { $0.placement == .left }, verification.items.filter { $0.placement == .right })
}

extension ProfileSnapshot {
    /// The badge counts the header's name layout reserves room for (`ProfileHeaderView.markRooms`).
    mutating func applyPatchgramBadges(peer: EnginePeer?, accountPeerId: EnginePeer.Id) {
        let items = profilePatchgramBadgeItems(peer: peer, accountPeerId: accountPeerId, isMediaOnly: self.isMediaOnly)
        self.patchgramLeftBadgeCount = items.left.count
        self.patchgramRightBadgeCount = items.right.count
    }
}

/// A badge's tooltip text: its name, else its description (the classic screen's `patchgramBadgeTooltipText` and the
/// header's badge action). nil when the badge says nothing.
func profilePatchgramBadgeTooltipText(item: PatchgramBadgeItem, peer: EnginePeer?, presentationData: PresentationData) -> NSAttributedString? {
    var title: String?
    var body = ""
    if let itemTitle = item.title?.trimmingCharacters(in: .whitespacesAndNewlines), !itemTitle.isEmpty {
        title = itemTitle
    } else {
        var description = item.description
        if description == nil, let verification = peer?.patchgramVerification, verification.tier != .none {
            description = verification.description ?? (verification.kind == .developer ? PatchgramVerificationConfiguration.developerDescriptionSuffix : PatchgramVerificationConfiguration.supporterDescription)
        }
        guard let description else {
            return nil
        }
        body = patchgramBadgeDescription(description, peer: peer, strings: presentationData.strings, nameDisplayOrder: presentationData.nameDisplayOrder)
    }
    let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
    let result = NSMutableAttributedString()
    if let title {
        result.append(NSAttributedString(string: title, font: Font.semibold(15.0), textColor: .white))
        if !trimmedBody.isEmpty {
            result.append(NSAttributedString(string: "\n", font: Font.regular(4.0), textColor: .white))
        }
    }
    if !trimmedBody.isEmpty {
        result.append(NSAttributedString(string: trimmedBody, font: Font.regular(14.0), textColor: UIColor(white: 1.0, alpha: 0.85)))
    }
    return result.length == 0 ? nil : result
}

/// A badge's tooltip under it (the classic header's `displayPatchgramVerification`).
func profilePatchgramPresentBadgeTooltip(item: PatchgramBadgeItem, sourceView: UIView, controller: ViewController, context: AccountContext, peer: EnginePeer?, presentationData: PresentationData) {
    guard let text = profilePatchgramBadgeTooltipText(item: item, peer: peer, presentationData: presentationData) else {
        return
    }
    let sourceRect = sourceView.convert(sourceView.bounds, to: controller.view)
    guard sourceRect.minY > 44.0 else {
        return
    }
    let tooltipController = TooltipScreen(
        context: context,
        account: context.account,
        sharedContext: context.sharedContext,
        text: .attributedString(text: text),
        style: .customBlur(UIColor(rgb: 0x000000, alpha: 0.72), -4.0),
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
