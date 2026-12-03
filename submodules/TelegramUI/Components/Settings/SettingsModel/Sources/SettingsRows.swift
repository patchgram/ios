import Foundation

/// The Settings list's sections, in today's order (`PeerInfoSettingsItems.swift`'s `SettingsSection`); a section without
/// rows is left out.
public enum SettingsSection: Int, CaseIterable {
    case edit
    case phone
    case accounts
    case myProfile
    case wallet
    case proxy
    /// Patchgram: the row that opens the Patchgram menu.
    case patchgram
    case apps
    case shortcuts
    case advanced
    case payment
    case extra
    case support
}

/// The one server suggestion the list shows above the accounts (Q §4.2), by priority.
public enum SettingsSuggestion: Equatable {
    case gracePremium
    case validatePhone
    case validatePassword
    case setupPassword
}

/// Today's priority: the Premium grace period, then checking the phone number (for a user), then the password, then
/// setting one up (only without a password).
public func settingsSuggestion(gracePremium: Bool, validatePhone: Bool, validatePassword: Bool, setupPassword: Bool) -> SettingsSuggestion? {
    if gracePremium {
        return .gracePremium
    }
    if validatePhone {
        return .validatePhone
    }
    if validatePassword {
        return .validatePassword
    }
    if setupPassword {
        return .setupPassword
    }
    return nil
}

/// Another logged-in account's row: the account record's id and that account's unread total (a badge when above 0).
public struct SettingsAccount: Equatable {
    public var id: Int64
    public var unread: Int32

    public init(id: Int64, unread: Int32) {
        self.id = id
        self.unread = unread
    }
}

/// A mini app shown in Settings: the bot's id and whether its title carries the NEW badge (not activated yet, or its
/// disclaimer not accepted).
public struct SettingsBot: Equatable {
    public var id: Int64
    public var isNew: Bool

    public init(id: Int64, isNew: Bool) {
        self.id = id
        self.isNew = isNew
    }
}

/// The proxy row's label: the active server's kind while enabled, else Disabled.
public enum SettingsProxyState: Equatable {
    case disabled
    case telegram
    case web
    case socks5
}

/// The Devices row's label.
public enum SettingsDevicesLabel: Equatable {
    case empty
    /// "Scan QR" (`Settings_AddDevice`): QR login on and no other session.
    case addDevice
    /// The sessions with this one.
    case count(Int)
}

/// Today's Devices label: nothing until the sessions are known; with QR login on and no other session the QR entry,
/// else the count with this session.
public func settingsDevicesLabel(otherSessions: Int?, qrLoginEnabled: Bool) -> SettingsDevicesLabel {
    guard let otherSessions else {
        return .empty
    }
    if otherSessions == 0 {
        return qrLoginEnabled ? .addDevice : .empty
    }
    return .count(otherSessions + 1)
}

/// A row of the Settings list (Q §4.1-§4.9). The view draws each with today's icon and title; a case carries what its
/// label or badge depends on.
public enum SettingsRow: Equatable {
    case setEmojiStatus(hasStatus: Bool)
    case profileColor
    case photo(hasPhoto: Bool)
    case setUsername
    /// The suggestion's card: its text and its actions.
    case suggestion(SettingsSuggestion)
    case account(SettingsAccount)
    case addAccount
    case myProfile
    /// Money: the balance as its label above 0.01 TON; the NEW pill after its title always.
    case wallet(showsBalance: Bool)
    case proxy(SettingsProxyState)
    case bot(SettingsBot)
    case savedMessages
    case recentCalls
    case contacts(warning: Bool)
    case devices(SettingsDevicesLabel)
    case chatFolders
    case notifications(warning: Bool)
    case privacy
    case dataAndStorage
    case appearance
    case powerSaving(isOn: Bool)
    case language
    case premium
    case stars(showsBalance: Bool)
    case ton
    case business
    case sendGift
    case passport
    case watch
    case askQuestion
    case faq
    case features
    /// Patchgram: the menu's entry, drawn with the app icon in use; never hidden.
    case patchgram
    /// Patchgram: the fork's features channel, after Telegram Features.
    case patchgramFeatures
}

extension SettingsRow {
    /// Patchgram "Settings menu" (Patchgram ▸ Appearance): the id under which the row can be switched off, the same
    /// ids the classic tab's `patchgramAppend` names (`PeerInfoSettingsItems.swift`). nil: the row always shows (the
    /// suggestion, the accounts, the mini apps, the Patchgram row).
    public var settingsMenuId: String? {
        switch self {
        case .setEmojiStatus:
            return "emojiStatus"
        case .profileColor:
            return "profileColor"
        case .photo:
            return "avatar"
        case .setUsername:
            return "username"
        case .suggestion, .account, .addAccount, .bot, .patchgram:
            return nil
        case .myProfile:
            return "myProfile"
        case .wallet:
            return "money"
        case .proxy:
            return "proxy"
        case .savedMessages:
            return "savedMessages"
        case .recentCalls:
            return "recentCalls"
        case .contacts:
            return "contacts"
        case .devices:
            return "devices"
        case .chatFolders:
            return "chatFolders"
        case .notifications:
            return "notifications"
        case .privacy:
            return "privacy"
        case .dataAndStorage:
            return "dataAndStorage"
        case .appearance:
            return "appearance"
        case .powerSaving:
            return "powerSaving"
        case .language:
            return "language"
        case .premium:
            return "premium"
        case .stars:
            return "stars"
        case .ton:
            return "ton"
        case .business:
            return "business"
        case .sendGift:
            return "sendGift"
        case .passport:
            return "passport"
        case .watch:
            return "watch"
        case .askQuestion:
            return "support"
        case .faq:
            return "faq"
        case .features:
            return "tips"
        case .patchgramFeatures:
            return "patchgramFeatures"
        }
    }
}

/// Patchgram "Paid Visuals" switches that take rows off the list (the classic tab's `PatchgramRuntime` reads).
public struct SettingsPaidVisualsHidden: Equatable {
    /// "Money": the wallet row.
    public var money: Bool = false
    /// "Telegram Premium": the Premium row.
    public var premium: Bool = false
    /// "Stars": the Stars and TON rows.
    public var stars: Bool = false
    /// "Business": the Business row.
    public var business: Bool = false
    /// "Gifts": Send a Gift.
    public var gifts: Bool = false

    public init() {
    }
}

/// What the Settings list's rows depend on, as plain values (from `PeerInfoScreenData` and its `globalSettings`, the
/// app configuration and the account).
public struct SettingsFacts: Equatable {
    /// The account's peer is Premium: the emoji status and colour rows.
    public var isPremium: Bool = false
    public var hasEmojiStatus: Bool = false
    public var hasPhoto: Bool = false
    public var hasUsername: Bool = true
    public var suggestion: SettingsSuggestion?
    public var otherAccounts: [SettingsAccount] = []
    public var walletAvailable: Bool = false
    public var walletBalanceNano: Int64?
    /// nil without proxy servers.
    public var proxy: SettingsProxyState?
    public var bots: [SettingsBot] = []
    public var newsFeedEnabled: Bool = false
    public var contactsWarning: Bool = false
    public var otherSessionsCount: Int?
    public var qrLoginEnabled: Bool = false
    public var notificationsWarning: Bool = false
    public var powerSavingOn: Bool = false
    public var premiumDisabled: Bool = false
    /// `context.isPremium`: the payment rows' Premium test.
    public var contextIsPremium: Bool = false
    /// The stars balance's whole stars (nil without a stars state) and whether the balance is above zero.
    public var starsValue: Int64?
    public var starsIsPositive: Bool = false
    /// The TON balance's value (nil without a TON state).
    public var tonValue: Int64?
    public var hasPassport: Bool = false
    public var hasWatchApp: Bool = false
    /// Patchgram "Settings menu": the rows switched off (`SettingsRow.settingsMenuId`).
    public var hiddenRows: Set<String> = []
    /// Patchgram "Paid Visuals": the payment rows they take away.
    public var paidVisualsHidden = SettingsPaidVisualsHidden()

    public init() {
    }
}

/// The wallet's balance shows above 10 000 000 nano (0.01 TON), as today.
public let settingsWalletBalanceThreshold: Int64 = 10_000_000

/// The Settings list, today's `settingsItems` as rows: each section in order, empty ones left out.
public func settingsSections(_ f: SettingsFacts) -> [(section: SettingsSection, rows: [SettingsRow])] {
    var rows: [SettingsSection: [SettingsRow]] = [:]

    var edit: [SettingsRow] = []
    if f.isPremium {
        edit.append(.setEmojiStatus(hasStatus: f.hasEmojiStatus))
        edit.append(.profileColor)
    }
    edit.append(.photo(hasPhoto: f.hasPhoto))
    if !f.hasUsername {
        edit.append(.setUsername)
    }
    rows[.edit] = edit

    if let suggestion = f.suggestion {
        rows[.phone] = [.suggestion(suggestion)]
    }
    if !f.otherAccounts.isEmpty {
        rows[.accounts] = f.otherAccounts.map(SettingsRow.account) + [.addAccount]
    }
    rows[.myProfile] = [.myProfile]
    if f.walletAvailable && !f.paidVisualsHidden.money {
        rows[.wallet] = [.wallet(showsBalance: (f.walletBalanceNano ?? 0) > settingsWalletBalanceThreshold)]
    }
    if let proxy = f.proxy {
        rows[.proxy] = [.proxy(proxy)]
    }
    // Patchgram: the menu's entry, below the proxy (the classic tab's `.patchgram` section).
    rows[.patchgram] = [.patchgram]
    rows[.apps] = f.bots.map(SettingsRow.bot)

    // Patchgram: Contacts stay reachable here whether or not the optional Contacts tab shows (the row can be switched
    // off in the Settings menu instead); `newsFeedEnabled` no longer gates it.
    var shortcuts: [SettingsRow] = [.savedMessages, .recentCalls]
    shortcuts.append(.contacts(warning: f.contactsWarning))
    shortcuts.append(.devices(settingsDevicesLabel(otherSessions: f.otherSessionsCount, qrLoginEnabled: f.qrLoginEnabled)))
    shortcuts.append(.chatFolders)
    rows[.shortcuts] = shortcuts

    rows[.advanced] = [.notifications(warning: f.notificationsWarning), .privacy, .dataAndStorage, .appearance, .powerSaving(isOn: f.powerSavingOn), .language]

    var payment: [SettingsRow] = []
    let showsPremium = !f.premiumDisabled || f.contextIsPremium
    if showsPremium && !f.paidVisualsHidden.premium {
        payment.append(.premium)
    }
    if let starsValue = f.starsValue, !f.paidVisualsHidden.stars, !f.premiumDisabled || starsValue != 0 {
        payment.append(.stars(showsBalance: starsValue != 0))
    }
    if let tonValue = f.tonValue, !f.paidVisualsHidden.stars, tonValue != 0 {
        payment.append(.ton)
    }
    if showsPremium && !f.paidVisualsHidden.business {
        payment.append(.business)
    }
    if f.starsValue != nil, !f.paidVisualsHidden.gifts, !f.premiumDisabled || f.starsIsPositive {
        payment.append(.sendGift)
    }
    rows[.payment] = payment

    var extra: [SettingsRow] = []
    if f.hasPassport {
        extra.append(.passport)
    }
    if f.hasWatchApp {
        extra.append(.watch)
    }
    rows[.extra] = extra
    rows[.support] = [.askQuestion, .faq, .features, .patchgramFeatures]

    return SettingsSection.allCases.compactMap { section in
        // Patchgram "Settings menu": a switched-off row goes, and a section left without rows with it.
        let sectionRows = rows[section]?.filter { row in
            guard let id = row.settingsMenuId else {
                return true
            }
            return !f.hiddenRows.contains(id)
        }
        guard let sectionRows, !sectionRows.isEmpty else {
            return nil
        }
        return (section, sectionRows)
    }
}

/// An account as the Add Account limit counts it.
public struct SettingsAccountKind: Equatable {
    public var isPremium: Bool
    public var isTest: Bool

    public init(isPremium: Bool, isTest: Bool) {
        self.isPremium = isPremium
        self.isTest = isTest
    }
}

/// Today's Add Account limit (`PeerInfoScreenSettingsActions.swift`, `.addAccount`): 3 accounts, or 4 when this account
/// (outside the test environment) or any other non-test account is Premium; test accounts are not counted. `count` is
/// what the limit screen shows.
public func settingsAddAccountLimit(current: SettingsAccountKind, others: [SettingsAccountKind]) -> (count: Int, limit: Int, reached: Bool) {
    var limit = 3
    if current.isPremium && !current.isTest {
        limit = 4
    }
    var count = 1
    for other in others where !other.isTest {
        if other.isPremium {
            limit = 4
        }
        count += 1
    }
    return (count, limit, count >= limit)
}

/// The Settings tab's badge (today's tab item).
public enum SettingsTabBadge: Equatable {
    case none
    /// "!", read as "attention required".
    case attention
    /// The other accounts' unread total (when the app shows notifications from all accounts).
    case count(Int32)
}

/// "!" for a notifications permission warning or a phone number or password check (not the other suggestions, as
/// today); else the other accounts' unread total.
public func settingsTabBadge(notificationsWarning: Bool, validatePhone: Bool, validatePassword: Bool, otherAccountsUnread: Int32) -> SettingsTabBadge {
    if notificationsWarning || validatePhone || validatePassword {
        return .attention
    }
    if otherAccountsUnread > 0 {
        return .count(otherAccountsUnread)
    }
    return .none
}
