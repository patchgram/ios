import Foundation
import TelegramCore
import TelegramUIPreferences

// Patchgram settings profiles.
//
// A profile is a snapshot of the Patchgram switches, stored under a name so the whole set can be
// swapped in one tap, and optionally published to the Patchgram backend so somebody else can import
// it from a link.
//
// The snapshot is *not* an encoded `PatchgramSettings`. Settings carry per-device and per-account
// state (which accounts are hidden, how gift confirmation is set up, the debug menu) that must never
// travel between installs, and a straight re-encode would carry all of it. Instead every shareable
// switch is registered below with an explicit key, a reader, a writer and a validator, and only
// registered keys are ever read out of or written into settings. A payload key that is not in the
// registry is dropped on import — by construction, not by a check somebody has to remember.
//
// Two separate ideas live in `isShareable`:
//   * A field in the registry is captured into a local profile, so your own saved configurations
//     restore everything you actually toggled.
//   * A field with `isShareable == false` is stripped when the profile is published, and ignored
//     when a published profile is imported. These are the switches where silently accepting a
//     stranger's value is a security or legal problem rather than a taste problem: call recording
//     is the one such group here. The gift-action guard, login-code protection and the network
//     transport go further and are not in the registry at all — see the note beside the field list
//     for why capturing them even locally is a step too far.
//
// The Patchgram backend mirrors this allowlist in `src/profiles.ts` and validates a published
// payload against it independently. Neither side trusts the other: the server refuses unknown or
// out-of-range keys so a poisoned payload never reaches storage, and the client re-validates on
// import so a compromised server still cannot write a value the app would not accept from its own
// UI. **Adding a field here means adding it there too.**

public enum PatchgramProfileValue: Equatable {
    case bool(Bool)
    case int(Int32)
    case optionalInt(Int32?)
    case string(String)
    case stringArray([String])
    case intArray([Int32])
}

/// An `Int32?` that survives a JSON round trip with `null` intact. `[String: Int32?]` relies on
/// Optional's own Codable conformance, which is easy to get subtly wrong across encoder versions;
/// this spells the null out.
public struct PatchgramProfileNullableInt: Codable, Equatable {
    public var value: Int32?

    public init(_ value: Int32?) {
        self.value = value
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self.value = nil
        } else {
            self.value = try container.decode(Int32.self)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let value = self.value {
            try container.encode(value)
        } else {
            try container.encodeNil()
        }
    }
}

public enum PatchgramProfileCategory: String, Codable, CaseIterable {
    case accounts
    case messages
    case extended
    case contextMenu
    case gifts
    case appearance
    case tabs
    case folders
    case stories
    case downloads
    case calls
    case misc

    /// English section title. Every string here already exists in `PatchgramLocalizable.xcstrings`,
    /// so the UI runs it through `patchgramLocalized` for the Russian menu.
    public var title: String {
        switch self {
        case .accounts:
            return "Accounts"
        case .messages:
            return "Messages"
        case .extended:
            return "Extended Essentials"
        case .contextMenu:
            return "Context menu"
        case .gifts:
            return "Gifts"
        case .appearance:
            return "Appearance"
        case .tabs:
            return "Tabs"
        case .folders:
            return "Chat folders"
        case .stories:
            return "Stories"
        case .downloads:
            return "Downloads"
        case .calls:
            return "Calls"
        case .misc:
            return "Misc"
        }
    }
}

public struct PatchgramProfileField {
    public let key: String
    public let category: PatchgramProfileCategory
    /// English label, matching the switch's own title in the Patchgram menu.
    public let title: String
    /// Whether the field may leave this device. See the note at the top of the file.
    public let isShareable: Bool
    /// The Premium feature this switch belongs to, when it belongs to one. A profile is a way to
    /// write settings without going through the screens that hide those switches, so without this
    /// the paywall would only be as strong as the UI in front of it.
    public let requiredPremiumFeature: PatchgramRuntime.PremiumFeature?
    public let requiresAccountContext: Bool
    private let accountReader: ((PatchgramSettings, Int64) -> PatchgramProfileValue)?
    private let accountWriter: ((inout PatchgramSettings, Int64, PatchgramProfileValue) -> Void)?
    private let reader: (PatchgramSettings) -> PatchgramProfileValue
    private let writer: (inout PatchgramSettings, PatchgramProfileValue) -> Void
    private let validator: (PatchgramProfileValue) -> PatchgramProfileValue?

    init(
        key: String,
        category: PatchgramProfileCategory,
        title: String,
        isShareable: Bool = true,
        requiredPremiumFeature: PatchgramRuntime.PremiumFeature? = nil,
        accountReader: ((PatchgramSettings, Int64) -> PatchgramProfileValue)? = nil,
        accountWriter: ((inout PatchgramSettings, Int64, PatchgramProfileValue) -> Void)? = nil,
        reader: @escaping (PatchgramSettings) -> PatchgramProfileValue,
        writer: @escaping (inout PatchgramSettings, PatchgramProfileValue) -> Void,
        validator: @escaping (PatchgramProfileValue) -> PatchgramProfileValue? = { $0 }
    ) {
        self.key = key
        self.category = category
        self.title = title
        self.isShareable = isShareable
        self.requiredPremiumFeature = requiredPremiumFeature
        self.requiresAccountContext = accountReader != nil
        self.accountReader = accountReader
        self.accountWriter = accountWriter
        self.reader = reader
        self.writer = writer
        self.validator = validator
    }

    public func read(_ settings: PatchgramSettings, accountId: Int64? = nil) -> PatchgramProfileValue {
        if let accountId, let accountReader { return accountReader(settings, accountId) }
        return self.reader(settings)
    }

    /// Whether this device may have the field written at all. Applies to a profile of one's own just
    /// as much as to an imported one: premium that has lapsed does not leave its switches behind.
    public var isAvailable: Bool {
        if self.key == "newDesignTelegramGlass" || self.key == "newDesignGlassSyncSystem" || self.key == "newDesignGlassLevel" {
            guard #available(iOS 26.0, *) else { return false }
        }
        guard let requiredPremiumFeature = self.requiredPremiumFeature else {
            return true
        }
        return PatchgramRuntime.hasPremiumFeature(requiredPremiumFeature)
    }

    /// Applies a value, first passing it through the field's own validator. An out-of-range or
    /// wrongly typed value is dropped rather than clamped into something the user did not ask for.
    public func apply(_ value: PatchgramProfileValue, to settings: inout PatchgramSettings, accountId: Int64? = nil) {
        guard let validated = self.validator(value) else {
            return
        }
        if let accountId, let accountWriter { accountWriter(&settings, accountId, validated) }
        else if !self.requiresAccountContext { self.writer(&settings, validated) }
    }

    public func validated(_ value: PatchgramProfileValue) -> PatchgramProfileValue? {
        return self.validator(value)
    }
}

private func patchgramProfileBoolField(
    _ key: String,
    _ category: PatchgramProfileCategory,
    _ title: String,
    isShareable: Bool = true,
    requiredPremiumFeature: PatchgramRuntime.PremiumFeature? = nil,
    reader: @escaping (PatchgramSettings) -> Bool,
    writer: @escaping (inout PatchgramSettings, Bool) -> Void
) -> PatchgramProfileField {
    return PatchgramProfileField(
        key: key,
        category: category,
        title: title,
        isShareable: isShareable,
        requiredPremiumFeature: requiredPremiumFeature,
        reader: { .bool(reader($0)) },
        writer: { settings, value in
            if case let .bool(value) = value {
                writer(&settings, value)
            }
        },
        validator: { value in
            if case .bool = value {
                return value
            }
            return nil
        }
    )
}

private func patchgramProfileIntField(
    _ key: String,
    _ category: PatchgramProfileCategory,
    _ title: String,
    range: ClosedRange<Int32>,
    isShareable: Bool = true,
    requiredPremiumFeature: PatchgramRuntime.PremiumFeature? = nil,
    reader: @escaping (PatchgramSettings) -> Int32,
    writer: @escaping (inout PatchgramSettings, Int32) -> Void
) -> PatchgramProfileField {
    return PatchgramProfileField(
        key: key,
        category: category,
        title: title,
        isShareable: isShareable,
        requiredPremiumFeature: requiredPremiumFeature,
        reader: { .int(reader($0)) },
        writer: { settings, value in
            if case let .int(value) = value {
                writer(&settings, value)
            }
        },
        validator: { value in
            guard case let .int(value) = value, range.contains(value) else {
                return nil
            }
            return .int(value)
        }
    )
}

private func patchgramProfileOptionalIntField(
    _ key: String,
    _ category: PatchgramProfileCategory,
    _ title: String,
    range: ClosedRange<Int32>,
    isShareable: Bool = true,
    requiredPremiumFeature: PatchgramRuntime.PremiumFeature? = nil,
    reader: @escaping (PatchgramSettings) -> Int32?,
    writer: @escaping (inout PatchgramSettings, Int32?) -> Void
) -> PatchgramProfileField {
    return PatchgramProfileField(
        key: key,
        category: category,
        title: title,
        isShareable: isShareable,
        requiredPremiumFeature: requiredPremiumFeature,
        reader: { .optionalInt(reader($0)) },
        writer: { settings, value in
            if case let .optionalInt(value) = value {
                writer(&settings, value)
            }
        },
        validator: { value in
            guard case let .optionalInt(value) = value else {
                return nil
            }
            if let value, !range.contains(value) {
                return nil
            }
            return .optionalInt(value)
        }
    )
}

private func patchgramProfileStringField(
    _ key: String,
    _ category: PatchgramProfileCategory,
    _ title: String,
    maxLength: Int,
    isShareable: Bool = true,
    requiredPremiumFeature: PatchgramRuntime.PremiumFeature? = nil,
    reader: @escaping (PatchgramSettings) -> String,
    writer: @escaping (inout PatchgramSettings, String) -> Void,
    accepts: @escaping (String) -> Bool = { _ in true }
) -> PatchgramProfileField {
    return PatchgramProfileField(
        key: key,
        category: category,
        title: title,
        isShareable: isShareable,
        requiredPremiumFeature: requiredPremiumFeature,
        reader: { .string(reader($0)) },
        writer: { settings, value in
            if case let .string(value) = value {
                writer(&settings, value)
            }
        },
        validator: { value in
            guard case let .string(value) = value, value.count <= maxLength, accepts(value) else {
                return nil
            }
            return .string(value)
        }
    )
}

private func patchgramProfileStringArrayField(
    _ key: String,
    _ category: PatchgramProfileCategory,
    _ title: String,
    maxCount: Int,
    maxLength: Int,
    isShareable: Bool = true,
    requiredPremiumFeature: PatchgramRuntime.PremiumFeature? = nil,
    reader: @escaping (PatchgramSettings) -> [String],
    writer: @escaping (inout PatchgramSettings, [String]) -> Void
) -> PatchgramProfileField {
    return PatchgramProfileField(
        key: key,
        category: category,
        title: title,
        isShareable: isShareable,
        requiredPremiumFeature: requiredPremiumFeature,
        reader: { .stringArray(reader($0)) },
        writer: { settings, value in
            if case let .stringArray(value) = value {
                writer(&settings, value)
            }
        },
        validator: { value in
            guard case let .stringArray(value) = value, value.count <= maxCount,
                  value.allSatisfy({ !$0.isEmpty && $0.count <= maxLength }) else {
                return nil
            }
            return .stringArray(value)
        }
    )
}

private func patchgramProfileIntArrayField(
    _ key: String,
    _ category: PatchgramProfileCategory,
    _ title: String,
    range: ClosedRange<Int32>,
    maxCount: Int,
    isShareable: Bool = true,
    requiredPremiumFeature: PatchgramRuntime.PremiumFeature? = nil,
    reader: @escaping (PatchgramSettings) -> [Int32],
    writer: @escaping (inout PatchgramSettings, [Int32]) -> Void
) -> PatchgramProfileField {
    return PatchgramProfileField(
        key: key,
        category: category,
        title: title,
        isShareable: isShareable,
        requiredPremiumFeature: requiredPremiumFeature,
        reader: { .intArray(reader($0)) },
        writer: { settings, value in
            if case let .intArray(value) = value {
                writer(&settings, value)
            }
        },
        validator: { value in
            guard case let .intArray(value) = value, value.count <= maxCount,
                  value.allSatisfy({ range.contains($0) }) else {
                return nil
            }
            return .intArray(value)
        }
    )
}

public enum PatchgramSettingsProfile {
    /// Current payload format. Bumped only when the shape changes, never when a field is added:
    /// unknown keys are already ignored in both directions, which is what makes an old client
    /// importing a new profile safe.
    public static let payloadVersion: Int32 = 1

    public static let maximumNameLength = 40
    public static let maximumProfileCount = 20

    public static let fields: [PatchgramProfileField] = {
        var fields: [PatchgramProfileField] = []

        // MARK: Accounts
        fields.append(patchgramProfileBoolField("unlimitedAccounts", .accounts, "Unlimited accounts", reader: { $0.unlimitedAccounts }, writer: { $0.unlimitedAccounts = $1 }))
        fields.append(patchgramProfileBoolField("hidePhone", .accounts, "Hide Phone", reader: { $0.hidePhone }, writer: { $0.hidePhone = $1 }))
        fields.append(patchgramProfileBoolField("showProfileId", .accounts, "Show Profile ID", reader: { $0.showProfileId }, writer: { $0.showProfileId = $1 }))
        fields.append(patchgramProfileBoolField("showDataCenter", .accounts, "Show Data Center", reader: { $0.showDataCenter }, writer: { $0.showDataCenter = $1 }))
        fields.append(patchgramProfileBoolField("showDataCenterWithId", .accounts, "Data Center next to ID", reader: { $0.showDataCenterWithId }, writer: { $0.showDataCenterWithId = $1 }))
        fields.append(patchgramProfileBoolField("showMutualContact", .accounts, "Show Mutual Contact", reader: { $0.showMutualContact }, writer: { $0.showMutualContact = $1 }))
        fields.append(patchgramProfileBoolField("showRegistrationDate", .accounts, "Show Registration Date", requiredPremiumFeature: .accounts, reader: { $0.showRegistrationDate }, writer: { $0.showRegistrationDate = $1 }))

        // MARK: Messages — extended essentials
        fields.append(patchgramProfileBoolField("alwaysOffline", .extended, "Always offline", requiredPremiumFeature: .extended, reader: { $0.alwaysOffline }, writer: { $0.alwaysOffline = $1 }))
        fields.append(patchgramProfileBoolField("alwaysOfflineSendWarning", .extended, "Warn before sending", requiredPremiumFeature: .extended, reader: { $0.alwaysOfflineSendWarning }, writer: { $0.alwaysOfflineSendWarning = $1 }))
        fields.append(patchgramProfileBoolField("disableReadMessages", .extended, "Disable read messages", requiredPremiumFeature: .extended, reader: { $0.disableReadMessages }, writer: { $0.disableReadMessages = $1 }))
        fields.append(patchgramProfileBoolField("readMessagesOnAction", .extended, "Read on action", requiredPremiumFeature: .extended, reader: { $0.readMessagesOnAction }, writer: { $0.readMessagesOnAction = $1 }))
        fields.append(patchgramProfileBoolField("disableWritingStatus", .extended, "Disable writing status", requiredPremiumFeature: .extended, reader: { $0.disableWritingStatus }, writer: { $0.disableWritingStatus = $1 }))
        fields.append(patchgramProfileBoolField("localDrafts", .extended, "Local drafts", requiredPremiumFeature: .extended, reader: { $0.localDrafts }, writer: { $0.localDrafts = $1 }))
        fields.append(patchgramProfileBoolField("sendMessagesWithDelay", .extended, "Send messages with delay", requiredPremiumFeature: .extended, reader: { $0.sendMessagesWithDelay }, writer: { $0.sendMessagesWithDelay = $1 }))
        fields.append(patchgramProfileBoolField("saveDeletedMessages", .extended, "Save deleted messages", requiredPremiumFeature: .extended, reader: { $0.saveDeletedMessages }, writer: { $0.saveDeletedMessages = $1 }))
        fields.append(patchgramProfileBoolField("saveDeletedFromBots", .extended, "Save deleted from bots", requiredPremiumFeature: .extended, reader: { $0.saveDeletedFromBots }, writer: { $0.saveDeletedFromBots = $1 }))
        fields.append(patchgramProfileBoolField("saveEditHistory", .extended, "Save edit history", requiredPremiumFeature: .extended, reader: { $0.saveEditHistory }, writer: { $0.saveEditHistory = $1 }))
        fields.append(patchgramProfileIntField("deletedMessageOpacity", .extended, "Opacity", range: 1 ... 100, requiredPremiumFeature: .extended, reader: { $0.deletedMessageOpacity }, writer: { $0.deletedMessageOpacity = $1 }))
        fields.append(patchgramProfileOptionalIntField("deletedMessageIconColor", .extended, "Icon color", range: 0 ... 0xFFFFFF, requiredPremiumFeature: .extended, reader: { $0.deletedMessageIconColor }, writer: { $0.deletedMessageIconColor = $1 }))
        fields.append(patchgramProfileIntField("editedMessageOpacity", .extended, "Opacity", range: 1 ... 100, requiredPremiumFeature: .extended, reader: { $0.editedMessageOpacity }, writer: { $0.editedMessageOpacity = $1 }))
        fields.append(patchgramProfileOptionalIntField("editedMessageIconColor", .extended, "Icon color", range: 0 ... 0xFFFFFF, requiredPremiumFeature: .extended, reader: { $0.editedMessageIconColor }, writer: { $0.editedMessageIconColor = $1 }))

        // MARK: Messages — context menu
        fields.append(patchgramProfileStringArrayField("contextMenuOrder", .contextMenu, "Action order", maxCount: 64, maxLength: 64, reader: { $0.contextMenuOrder }, writer: { settings, value in
            settings.contextMenuOrder = PatchgramContextMenuAction.storedOrder(value)
        }))
        fields.append(patchgramProfileStringArrayField("contextMenuHiddenActions", .contextMenu, "Hidden actions", maxCount: 64, maxLength: 64, reader: { $0.contextMenuHiddenActions }, writer: { settings, value in
            settings.contextMenuHiddenActions = PatchgramContextMenuAction.hidden(value)
        }))
        fields.append(patchgramProfileBoolField("contextShowSelectFromUser", .contextMenu, "Select all from user", reader: { $0.contextShowSelectFromUser }, writer: { $0.contextShowSelectFromUser = $1 }))
        fields.append(patchgramProfileBoolField("contextShowSaveToCloud", .contextMenu, "Save to Cloud", reader: { $0.contextShowSaveToCloud }, writer: { $0.contextShowSaveToCloud = $1 }))
        fields.append(patchgramProfileBoolField("contextShowHideForwardName", .contextMenu, "Hide sender name", reader: { $0.contextShowHideForwardName }, writer: { $0.contextShowHideForwardName = $1 }))
        fields.append(patchgramProfileBoolField("contextShowRestrict", .contextMenu, "Restrict", reader: { $0.contextShowRestrict }, writer: { $0.contextShowRestrict = $1 }))
        fields.append(patchgramProfileBoolField("contextShowReport", .contextMenu, "Report", reader: { $0.contextShowReport }, writer: { $0.contextShowReport = $1 }))
        fields.append(patchgramProfileBoolField("contextShowReply", .contextMenu, "Reply", reader: { $0.contextShowReply }, writer: { $0.contextShowReply = $1 }))
        fields.append(patchgramProfileBoolField("contextShowPin", .contextMenu, "Pin", reader: { $0.contextShowPin }, writer: { $0.contextShowPin = $1 }))
        fields.append(patchgramProfileBoolField("contextShowSaveMedia", .contextMenu, "Save media", reader: { $0.contextShowSaveMedia }, writer: { $0.contextShowSaveMedia = $1 }))
        fields.append(patchgramProfileBoolField("contextShowMessageReplies", .contextMenu, "Message replies", reader: { $0.contextShowMessageReplies }, writer: { $0.contextShowMessageReplies = $1 }))
        fields.append(patchgramProfileBoolField("contextShowEmbed", .contextMenu, "Embed", reader: { $0.contextShowEmbed }, writer: { $0.contextShowEmbed = $1 }))
        fields.append(patchgramProfileBoolField("contextShowBurn", .contextMenu, "Burn", reader: { $0.contextShowBurn }, writer: { $0.contextShowBurn = $1 }))

        // MARK: Messages — other
        fields.append(patchgramProfileBoolField("hidePreviewLinks", .messages, "Hide Preview Links", reader: { $0.hidePreviewLinks }, writer: { $0.hidePreviewLinks = $1 }))
        fields.append(patchgramProfileBoolField("disableWidgets", .messages, "Disable Widgets", reader: { $0.disableWidgets }, writer: { $0.disableWidgets = $1 }))
        fields.append(patchgramProfileBoolField("doubleTapToEditMessages", .messages, "Double-tap to edit messages", reader: { $0.doubleTapToEditMessages }, writer: { $0.doubleTapToEditMessages = $1 }))
        fields.append(patchgramProfileBoolField("sendInlineResultsWithoutVia", .messages, "Send Without via @bot", reader: { $0.sendInlineResultsWithoutVia }, writer: { $0.sendInlineResultsWithoutVia = $1 }))
        fields.append(patchgramProfileBoolField("openMessageMenuOnTap", .messages, "Open menu on tap", reader: { $0.openMessageMenuOnTap }, writer: { $0.openMessageMenuOnTap = $1 }))
        fields.append(patchgramProfileBoolField("openVideoFilesInGallery", .messages, "Video files in gallery", reader: { $0.openVideoFilesInGallery }, writer: { $0.openVideoFilesInGallery = $1 }))
        fields.append(patchgramProfileBoolField("voiceRecordingButton", .appearance, "Recording Button", reader: { $0.voiceRecordingButton }, writer: { $0.voiceRecordingButton = $1 }))
        fields.append(patchgramProfileBoolField("messageDeletionEffects", .messages, "Message Deletion Effects", reader: { $0.messageDeletionEffects }, writer: { $0.messageDeletionEffects = $1 }))
        fields.append(patchgramProfileBoolField("disableChannelJoinedMessage", .appearance, "Disable Join Message", reader: { $0.disableChannelJoinedMessage }, writer: { $0.disableChannelJoinedMessage = $1 }))
        fields.append(patchgramProfileBoolField("disableSimilarChannels", .appearance, "Disable Similar Channels", reader: { $0.disableSimilarChannels }, writer: { $0.disableSimilarChannels = $1 }))
        fields.append(patchgramProfileBoolField("disableWelcomeMessage", .appearance, "Disable Welcome Message", reader: { $0.disableWelcomeMessage }, writer: { $0.disableWelcomeMessage = $1 }))
        fields.append(patchgramProfileBoolField("hideReactions", .appearance, "Hide Reactions", reader: { $0.hideReactions }, writer: { $0.hideReactions = $1 }))
        fields.append(patchgramProfileBoolField("sendMediaInHighQuality", .messages, "Send media in HD", reader: { $0.sendMediaInHighQuality }, writer: { $0.sendMediaInHighQuality = $1 }))
        fields.append(patchgramProfileBoolField("shot", .messages, "Shot", reader: { $0.shot }, writer: { $0.shot = $1 }))
        // Shot options (`PatchgramShotSettings`), one key each so the server can validate every one.
        fields.append(patchgramProfileStringField("shotTheme", .messages, "Shot theme", maxLength: 16, reader: { $0.shotSettings.theme.rawValue }, writer: { settings, value in
            if let theme = PatchgramShotSettings.Theme(rawValue: value) {
                settings.shotSettings.theme = theme
            }
        }, accepts: { PatchgramShotSettings.Theme(rawValue: $0) != nil }))
        // The key predates the message size, which replaced the export density it used to carry.
        fields.append(patchgramProfileIntField("shotScale", .messages, "Shot message size", range: PatchgramShotSettings.messageSizeRange, reader: { $0.shotSettings.messageSize }, writer: { $0.shotSettings.messageSize = PatchgramShotSettings.clampedMessageSize($1) }))
        let shotSwitches: [(key: String, title: String, option: PatchgramShotSettings.Option)] = [
            ("shotShowBackground", "Shot background", .background),
            ("shotGoldenFrame", "Shot golden frame", .frame),
            ("shotOwnMessagesAsIncoming", "Shot own messages as incoming", .incoming),
            ("shotShowNames", "Shot names", .names),
            ("shotShowUserpics", "Shot userpics", .userpics),
            ("shotShowReplies", "Shot replies", .replies),
            ("shotShowForwards", "Shot forwarded from", .forwards),
            ("shotShowVia", "Shot via bot", .via),
            ("shotShowLinkPreviews", "Shot link previews", .linkPreviews),
            ("shotShowSpoilers", "Shot spoilers", .spoilers),
            ("shotShowButtons", "Shot inline buttons", .buttons),
            ("shotShowReactions", "Shot reactions", .reactions),
            ("shotShowComments", "Shot comments", .comments),
            ("shotShowViews", "Shot views", .views),
            ("shotShowTime", "Shot time and read marks", .time)
        ]
        for item in shotSwitches {
            let option = item.option
            fields.append(patchgramProfileBoolField(item.key, .messages, item.title, reader: { $0.shotSettings.isOn(option) ?? false }, writer: { settings, value in
                settings.shotSettings = settings.shotSettings.withOption(option, on: value)
            }))
        }
        fields.append(patchgramProfileStringArrayField("shotQuickAccess", .messages, "Shot quick access", maxCount: PatchgramShotSettings.Option.allCases.count, maxLength: 16, reader: { $0.shotSettings.quickAccess.map(\.rawValue) }, writer: { settings, value in
            settings.shotSettings.quickAccess = PatchgramShotSettings.normalizedQuickAccess(value.compactMap(PatchgramShotSettings.Option.init(rawValue:)))
        }))
        // Read Actions (`PatchgramReadActionsSettings`), one key each so the server can validate every one.
        fields.append(patchgramProfileBoolField("readActionsMessageMenu", .messages, "Mark as Read up to Here", reader: { $0.readActions.messageMenu }, writer: { $0.readActions.messageMenu = $1 }))
        fields.append(patchgramProfileBoolField("readActionsMessageMenuAlways", .messages, "Mark as Read in every chat", reader: { $0.readActions.messageMenuAlways }, writer: { $0.readActions.messageMenuAlways = $1 }))
        fields.append(patchgramProfileBoolField("readActionsChatListReceipt", .messages, "Read and Send Receipt", reader: { $0.readActions.chatListReceipt }, writer: { $0.readActions.chatListReceipt = $1 }))
        fields.append(patchgramProfileBoolField("readActionsChatListMentions", .messages, "Read Mentions", reader: { $0.readActions.chatListMentions }, writer: { $0.readActions.chatListMentions = $1 }))
        fields.append(patchgramProfileBoolField("readActionsChatListReactions", .messages, "Read Reactions", reader: { $0.readActions.chatListReactions }, writer: { $0.readActions.chatListReactions = $1 }))
        fields.append(patchgramProfileBoolField("readActionsReadAllChats", .messages, "Read All Chats", reader: { $0.readActions.readAllChats }, writer: { $0.readActions.readAllChats = $1 }))
        fields.append(patchgramProfileBoolField("readActionsConfirmReceipt", .messages, "Ask before sending a receipt", reader: { $0.readActions.confirmReceipt }, writer: { $0.readActions.confirmReceipt = $1 }))
        fields.append(patchgramProfileBoolField("disableTextSpoilers", .messages, "Disable spoilers for text", reader: { $0.disableTextSpoilers }, writer: { $0.disableTextSpoilers = $1 }))
        fields.append(patchgramProfileBoolField("disableMediaSpoilers", .messages, "Disable spoilers for media", reader: { $0.disableMediaSpoilers }, writer: { $0.disableMediaSpoilers = $1 }))
        fields.append(patchgramProfileBoolField("secondsInMessages", .messages, "Seconds in messages", reader: { $0.secondsInMessages }, writer: { $0.secondsInMessages = $1 }))
        fields.append(patchgramProfileBoolField("secondsInBubbles", .messages, "In message bubbles", reader: { $0.secondsInBubbles }, writer: { $0.secondsInBubbles = $1 }))
        fields.append(patchgramProfileBoolField("secondsInChatList", .messages, "In the chat list", reader: { $0.secondsInChatList }, writer: { $0.secondsInChatList = $1 }))
        fields.append(patchgramProfileBoolField("secondsInLastSeen", .messages, "In last seen", reader: { $0.secondsInLastSeen }, writer: { $0.secondsInLastSeen = $1 }))
        fields.append(patchgramProfileBoolField("secondsInOtherPlaces", .messages, "In other places", reader: { $0.secondsInOtherPlaces }, writer: { $0.secondsInOtherPlaces = $1 }))
        // Only the switch travels. `defaultSendAsPeerId` is deliberately absent: this registry is an
        // allowlist, and a peer id is meaningful only against the account that stored it.
        fields.append(patchgramProfileBoolField("rememberSendAsPeer", .messages, "Post as channel by default", reader: { $0.rememberSendAsPeer }, writer: { $0.rememberSendAsPeer = $1 }))
        fields.append(patchgramProfileBoolField("showVoiceOrigin", .messages, "Show voice origin", reader: { $0.showVoiceOrigin }, writer: { $0.showVoiceOrigin = $1 }))
        fields.append(patchgramProfileStringField("voiceOriginTargetId", .messages, "Spoof voice origin", maxLength: 32, reader: { $0.voiceOriginTargetId }, writer: { $0.voiceOriginTargetId = $1 }, accepts: { PatchgramVoiceOrigin(rawValue: $0) != nil }))
        fields.append(patchgramProfileStringField("roundVideoOriginTargetId", .messages, "Spoof round video origin", maxLength: 16, reader: { $0.roundVideoOriginTargetId }, writer: { $0.roundVideoOriginTargetId = $1 }, accepts: { PatchgramRoundVideoSpoof(rawValue: $0) != nil }))
        fields.append(patchgramProfileBoolField("showMediaOrigin", .messages, "Show media origin", reader: { $0.showMediaOrigin }, writer: { $0.showMediaOrigin = $1 }))
        fields.append(patchgramProfileBoolField("disableTTL", .messages, "Disable TTL", requiredPremiumFeature: .protectedContent, reader: { $0.disableTTL }, writer: { $0.disableTTL = $1 }))
        fields.append(patchgramProfileBoolField("enableCopyProtectedContent", .messages, "Copy/Save protected content", requiredPremiumFeature: .protectedContent, reader: { $0.enableCopyProtectedContent }, writer: { $0.enableCopyProtectedContent = $1 }))
        fields.append(patchgramProfileBoolField("chatExport", .messages, "Chat Export", requiredPremiumFeature: .export, reader: { $0.chatExport }, writer: { $0.chatExport = $1 }))
        fields.append(patchgramProfileBoolField("customVoicePitchEnabled", .messages, "Custom pitch", reader: { $0.customVoicePitchEnabled }, writer: { $0.customVoicePitchEnabled = $1 }))
        fields.append(patchgramProfileIntField("voicePitch", .messages, "Pitch", range: -10 ... 10, reader: { $0.voicePitch }, writer: { $0.voicePitch = $1 }))

        // MARK: Gifts
        fields.append(patchgramProfileBoolField("multiGiftSending", .gifts, "Multiple gift sending", reader: { $0.multiGiftSending }, writer: { $0.multiGiftSending = $1 }))
        fields.append(patchgramProfileBoolField("chooseGiftRecipients", .gifts, "Choose users", reader: { $0.chooseGiftRecipients }, writer: { $0.chooseGiftRecipients = $1 }))
        fields.append(patchgramProfileBoolField("disableCustomGifts", .gifts, "Disable Custom Gifts", reader: { $0.disableCustomGifts }, writer: { $0.disableCustomGifts = $1 }))
        fields.append(patchgramProfileBoolField("showGiftIds", .gifts, "Show ID Gifts", reader: { $0.showGiftIds }, writer: { $0.showGiftIds = $1 }))
        fields.append(patchgramProfileBoolField("searchInGifts", .gifts, "Search gifts in send/profile", reader: { $0.searchInGifts }, writer: { $0.searchInGifts = $1 }))
        fields.append(patchgramProfileBoolField("giftCart", .gifts, "Gift cart", reader: { $0.giftCart }, writer: { $0.giftCart = $1 }))

        // MARK: Appearance
        fields.append(patchgramProfileBoolField("useOldDesign", .appearance, "Old Design", reader: { $0.useOldDesign }, writer: { $0.useOldDesign = $1 }))
        fields.append(patchgramProfileBoolField("newProfileDesign", .appearance, "New Design", reader: { $0.newProfileDesign }, writer: { $0.newProfileDesign = $1 }))
        fields.append(patchgramProfileBoolField("newDesignProfile", .appearance, "Profile", reader: { $0.newDesignProfile }, writer: { $0.newDesignProfile = $1 }))
        fields.append(patchgramProfileBoolField("newDesignProfilePosts", .appearance, "Posts panel", reader: { $0.newDesignProfilePosts }, writer: { $0.newDesignProfilePosts = $1 }))
        fields.append(patchgramProfileStringField("newDesignProfileStyle", .appearance, "Profile design", maxLength: 16, reader: { $0.newDesignProfileStyle.rawValue }, writer: { settings, value in
            if let style = PatchgramProfileStyle(rawValue: value) {
                settings.newDesignProfileStyle = style
            }
        }, accepts: { PatchgramProfileStyle(rawValue: $0) != nil }))
        fields.append(patchgramProfileBoolField("newDesignSettings", .appearance, "Telegram Settings screen", reader: { $0.newDesignSettings }, writer: { $0.newDesignSettings = $1 }))
        fields.append(patchgramProfileBoolField("newDesignChatNavigation", .appearance, "Floating navigation", reader: { $0.newDesignChatNavigation }, writer: { $0.newDesignChatNavigation = $1 }))
        fields.append(patchgramProfileBoolField("newDesignChatAvatar", .appearance, "Header avatar", reader: { $0.newDesignChatAvatar }, writer: { $0.newDesignChatAvatar = $1 }))
        fields.append(patchgramProfileBoolField("newDesignChatTitle", .appearance, "Chat title", reader: { $0.newDesignChatTitle }, writer: { $0.newDesignChatTitle = $1 }))
        fields.append(patchgramProfileBoolField("newDesignChatAttachButton", .appearance, "Attach button", reader: { $0.newDesignChatAttachButton }, writer: { $0.newDesignChatAttachButton = $1 }))
        fields.append(patchgramProfileBoolField("newDesignChatContextMenu", .appearance, "Message menu", reader: { $0.newDesignChatContextMenu }, writer: { $0.newDesignChatContextMenu = $1 }))
        fields.append(patchgramProfileBoolField("newDesignMessage", .appearance, "Message", reader: { $0.newDesignMessage }, writer: { $0.newDesignMessage = $1 }))
        fields.append(patchgramProfileBoolField("newDesignChatList", .appearance, "Flat chat list", reader: { $0.newDesignChatList }, writer: { $0.newDesignChatList = $1 }))
        fields.append(patchgramProfileBoolField("newDesignShareSheet", .appearance, "Share sheet", reader: { $0.newDesignShareSheet }, writer: { $0.newDesignShareSheet = $1 }))
        fields.append(patchgramProfileBoolField("newDesignShareStories", .appearance, "Share stories", reader: { $0.newDesignShareStories }, writer: { $0.newDesignShareStories = $1 }))
        fields.append(patchgramProfileBoolField("newDesignAlerts", .appearance, "Alerts", reader: { $0.newDesignAlerts }, writer: { $0.newDesignAlerts = $1 }))
        fields.append(patchgramProfileBoolField("newDesignTelegramGlass", .appearance, "Telegram glass", reader: { $0.newDesignTelegramGlass ?? false }, writer: { $0.newDesignTelegramGlass = $1 }))
        fields.append(patchgramProfileBoolField("newDesignGlassSyncSystem", .appearance, "Sync with system", reader: { $0.newDesignGlassSyncSystem }, writer: { $0.newDesignGlassSyncSystem = $1 }))
        // Profiles use whole percentages to keep the existing integer wire format.
        fields.append(patchgramProfileIntField("newDesignGlassLevel", .appearance, "Liquid Glass level", range: 0 ... 100, reader: {
            let level = $0.newDesignGlassLevel
            return Int32(((level.isFinite ? min(1.0, max(0.0, level)) : 0.5) * 100.0).rounded())
        }, writer: { $0 = $0.withUpdatedNewDesignGlassLevel(Double($1) / 100.0) }))
        // Matches the clamp in `withUpdatedStickerSize`, so a profile can never carry a size the
        // slider itself could not produce.
        fields.append(patchgramProfileIntField("stickerSize", .appearance, "Size", range: 0 ... 100, reader: { $0.stickerSize }, writer: { $0.stickerSize = $1 }))
        fields.append(patchgramProfileBoolField("addCaptionForSticker", .appearance, "Add Caption for Sticker", reader: { $0.addCaptionForSticker }, writer: { $0.addCaptionForSticker = $1 }))
        fields.append(patchgramProfileBoolField("stickerTimestamp", .appearance, "Show timestamp", reader: { $0.stickerTimestamp }, writer: { $0.stickerTimestamp = $1 }))
        fields.append(patchgramProfileBoolField("roundVideoSelectCamera", .messages, "Select Camera", reader: { $0.roundVideoSelectCamera }, writer: { $0.roundVideoSelectCamera = $1 }))
        fields.append(patchgramProfileBoolField("roundVideoRearCamera", .messages, "Start with Rear Camera", reader: { $0.roundVideoRearCamera }, writer: { $0.roundVideoRearCamera = $1 }))
        fields.append(patchgramProfileBoolField("galleryCamera", .appearance, "Camera in Gallery", reader: { $0.galleryCamera }, writer: { $0.galleryCamera = $1 }))
        fields.append(patchgramProfileBoolField("galleryCameraPreview", .appearance, "Camera Preview in Gallery", reader: { $0.galleryCameraPreview }, writer: { $0.galleryCameraPreview = $1 }))
        fields.append(patchgramProfileBoolField("chatLinksEnabled", .appearance, "Chat Links", reader: { $0.chatLinksEnabled }, writer: { $0.chatLinksEnabled = $1 }))
        fields.append(patchgramProfileBoolField("compactChatList", .appearance, "Compact Chat List", reader: { $0.compactChatList }, writer: { $0.compactChatList = $1 }))
        fields.append(patchgramProfileBoolField("unlimitedPinnedChats", .appearance, "Unlimited Pinned Chats", reader: { $0.unlimitedPinnedChats }, writer: { $0.unlimitedPinnedChats = $1 }))
        fields.append(patchgramProfileBoolField("chatListSwipeOptions", .appearance, "Chat List Swipe Options", reader: { $0.chatListSwipeOptions }, writer: { $0.chatListSwipeOptions = $1 }))
        fields.append(patchgramProfileBoolField("swipeToDeleteChat", .appearance, "Swipe to Delete Chat", reader: { $0.swipeToDeleteChat }, writer: { $0.swipeToDeleteChat = $1 }))
        fields.append(patchgramProfileBoolField("doubleTapReactions", .appearance, "Double-Tap Reactions", reader: { $0.doubleTapReactions }, writer: { $0.doubleTapReactions = $1 }))
        fields.append(patchgramProfileBoolField("disableCustomBackground", .appearance, "Disable Custom Background", reader: { $0.disableCustomBackground }, writer: { $0.disableCustomBackground = $1 }))
        fields.append(patchgramProfileBoolField("chatAvatarOnlineIndicator", .appearance, "Online Indicator on Avatars", reader: { $0.chatAvatarOnlineIndicator }, writer: { $0.chatAvatarOnlineIndicator = $1 }))
        fields.append(patchgramProfileBoolField("redo3DEnabled", .appearance, "3D Redo", reader: { $0.redo3DEnabled }, writer: { $0.redo3DEnabled = $1 }))
        fields.append(patchgramProfileBoolField("blackHoleDeletion", .appearance, "Black Hole", reader: { $0.blackHoleDeletion }, writer: { $0.blackHoleDeletion = $1 }))
        fields.append(patchgramProfileBoolField("duoChatListBesideChats", .appearance, "Chat List Beside Chats", reader: { $0.duoChatListBesideChats }, writer: { $0.duoChatListBesideChats = $1 }))
        fields.append(patchgramProfileBoolField("chatSnowfall", .appearance, "Background Effects", reader: { $0.chatSnowfall }, writer: { $0.chatSnowfall = $1 }))
        // Mirror the range of the "chatBackgroundEffect" key in the backend's profiles.ts registry.
        fields.append(patchgramProfileIntField("chatBackgroundEffect", .appearance, "Effect Type", range: 0 ... 3, reader: { $0.chatBackgroundEffect.rawValue }, writer: { settings, value in
            if let effect = PatchgramChatBackgroundEffect(rawValue: value) {
                settings.chatBackgroundEffect = effect
            }
        }))
        fields.append(patchgramProfileBoolField("pullToNextChannel", .appearance, "Pull to Next Unread Channel", reader: { $0.pullToNextChannel }, writer: { $0.pullToNextChannel = $1 }))
        fields.append(patchgramProfileBoolField("pullToNextTopic", .appearance, "Pull to Next Topic", reader: { $0.pullToNextTopic }, writer: { $0.pullToNextTopic = $1 }))
        fields.append(patchgramProfileBoolField("disableAds", .appearance, "Disable ads", requiredPremiumFeature: .ads, reader: { $0.disableAds }, writer: { $0.disableAds = $1 }))
        fields.append(patchgramProfileBoolField("disableProxySponsor", .appearance, "Disable proxy sponsor", requiredPremiumFeature: .ads, reader: { $0.disableProxySponsor }, writer: { $0.disableProxySponsor = $1 }))
        fields.append(patchgramProfileBoolField("fixInvisibleName", .appearance, "Fix Invisible Name", reader: { $0.fixInvisibleName }, writer: { $0.fixInvisibleName = $1 }))
        fields.append(patchgramProfileBoolField("disableAllPaidVisuals", .appearance, "Disable Paid Visuals", reader: { $0.disableAllPaidVisuals }, writer: { $0.disableAllPaidVisuals = $1 }))
        fields.append(patchgramProfileBoolField("disablePaidVisualsPremium", .appearance, "Telegram Premium", reader: { $0.disablePaidVisualsPremium }, writer: { $0.disablePaidVisualsPremium = $1 }))
        fields.append(patchgramProfileBoolField("disablePaidVisualsBusiness", .appearance, "Telegram Business", reader: { $0.disablePaidVisualsBusiness }, writer: { $0.disablePaidVisualsBusiness = $1 }))
        fields.append(patchgramProfileBoolField("disablePaidVisualsStars", .appearance, "Stars and GRAM", reader: { $0.disablePaidVisualsStars }, writer: { $0.disablePaidVisualsStars = $1 }))
        fields.append(patchgramProfileBoolField("disablePaidVisualsGifts", .appearance, "Gifts", reader: { $0.disablePaidVisualsGifts }, writer: { $0.disablePaidVisualsGifts = $1 }))
        fields.append(patchgramProfileBoolField("disablePaidVisualsRating", .appearance, "Rating", reader: { $0.disablePaidVisualsRating }, writer: { $0.disablePaidVisualsRating = $1 }))
        fields.append(patchgramProfileBoolField("disablePaidVisualsMoney", .appearance, "Money", reader: { $0.disablePaidVisualsMoney }, writer: { $0.disablePaidVisualsMoney = $1 }))
        fields.append(patchgramProfileBoolField("keyboardAttachButton", .appearance, "Attach", reader: { $0.keyboardAttachButton }, writer: { $0.keyboardAttachButton = $1 }))
        fields.append(patchgramProfileBoolField("keyboardCommandsButton", .appearance, "Commands", reader: { $0.keyboardCommandsButton }, writer: { $0.keyboardCommandsButton = $1 }))
        fields.append(patchgramProfileBoolField("keyboardTTLButton", .appearance, "TTL", reader: { $0.keyboardTTLButton }, writer: { $0.keyboardTTLButton = $1 }))
        fields.append(patchgramProfileBoolField("keyboardEmojiButton", .appearance, "Emoji", reader: { $0.keyboardEmojiButton }, writer: { $0.keyboardEmojiButton = $1 }))
        fields.append(patchgramProfileBoolField("keyboardGiftButton", .appearance, "Gift", reader: { $0.keyboardGiftButton }, writer: { $0.keyboardGiftButton = $1 }))
        fields.append(patchgramProfileBoolField("keyboardAIEditorButton", .appearance, "AI Editor", reader: { $0.keyboardAIEditorButton }, writer: { $0.keyboardAIEditorButton = $1 }))
        fields.append(patchgramProfileBoolField("formattingToolbar", .appearance, "Formatting Toolbar", reader: { $0.formattingToolbar }, writer: { $0.formattingToolbar = $1 }))
        fields.append(patchgramProfileBoolField("emojiTabFirst", .appearance, "Emoji tab first", reader: { $0.emojiTabFirst }, writer: { $0.emojiTabFirst = $1 }))
        fields.append(patchgramProfileBoolField("standardEmojisFirst", .appearance, "Standard emojis first", reader: { $0.standardEmojisFirst }, writer: { $0.standardEmojisFirst = $1 }))
        fields.append(patchgramProfileBoolField("hideCustomVerification", .appearance, "Custom Verification", reader: { $0.hideCustomVerification }, writer: { $0.hideCustomVerification = $1 }))
        fields.append(patchgramProfileBoolField("hideSessionFileFeatures", .appearance, "Hide Session File Features", requiredPremiumFeature: .accounts, reader: { $0.hideSessionFileFeatures }, writer: { $0.hideSessionFileFeatures = $1 }))

        // MARK: Appearance — tabs
        fields.append(patchgramProfileBoolField("showTabNames", .tabs, "Tab Names", reader: { $0.showTabNames }, writer: { $0.showTabNames = $1 }))
        fields.append(patchgramProfileBoolField("showNewsTab", .tabs, "News Tab", reader: { $0.showNewsTab }, writer: { $0.showNewsTab = $1 }))
        fields.append(patchgramProfileBoolField("wideTabBar", .tabs, "Wide Tab bar", reader: { $0.wideTabBar }, writer: { $0.wideTabBar = $1 }))
        // Mirror the range of the "…TabIcon" keys in the backend's profiles.ts registry.
        fields.append(patchgramProfileIntField("contactsTabIcon", .tabs, "Contacts Tab Icon", range: 0 ... 1, reader: { $0.tabIcons.contacts.rawValue }, writer: { settings, value in
            if let style = PatchgramTabIconStyle(rawValue: value) {
                settings.tabIcons.contacts = style
            }
        }))
        fields.append(patchgramProfileIntField("callsTabIcon", .tabs, "Calls Tab Icon", range: 0 ... 1, reader: { $0.tabIcons.calls.rawValue }, writer: { settings, value in
            if let style = PatchgramTabIconStyle(rawValue: value) {
                settings.tabIcons.calls = style
            }
        }))
        fields.append(patchgramProfileIntField("newsTabIcon", .tabs, "News Tab Icon", range: 0 ... 1, reader: { $0.tabIcons.news.rawValue }, writer: { settings, value in
            if let style = PatchgramTabIconStyle(rawValue: value) {
                settings.tabIcons.news = style
            }
        }))
        fields.append(patchgramProfileIntField("chatsTabIcon", .tabs, "Chats Tab Icon", range: 0 ... 1, reader: { $0.tabIcons.chats.rawValue }, writer: { settings, value in
            if let style = PatchgramTabIconStyle(rawValue: value) {
                settings.tabIcons.chats = style
            }
        }))
        fields.append(patchgramProfileIntField("settingsTabIcon", .tabs, "Settings Tab Icon", range: 0 ... 1, reader: { $0.tabIcons.settings.rawValue }, writer: { settings, value in
            if let style = PatchgramTabIconStyle(rawValue: value) {
                settings.tabIcons.settings = style
            }
        }))
        fields.append(patchgramProfileBoolField("tabBarBadgeChats", .tabs, "Chats Tab Notifications", reader: { $0.tabBarBadgeChats }, writer: { $0.tabBarBadgeChats = $1 }))
        fields.append(patchgramProfileBoolField("tabBarBadgeSettings", .tabs, "Settings Tab Notifications", reader: { $0.tabBarBadgeSettings }, writer: { $0.tabBarBadgeSettings = $1 }))

        // MARK: Appearance — folders
        fields.append(patchgramProfileBoolField("foldersAtBottom", .folders, "Folders at Bottom", reader: { $0.foldersAtBottom }, writer: { $0.foldersAtBottom = $1 }))
        fields.append(patchgramProfileBoolField("hideAllChats", .folders, "Hide \"All Chats\"", reader: { $0.hideAllChats }, writer: { $0.hideAllChats = $1 }))
        fields.append(patchgramProfileBoolField("smallerFolderSpacing", .folders, "Smaller spacing", reader: { $0.smallerFolderSpacing }, writer: { $0.smallerFolderSpacing = $1 }))
        fields.append(patchgramProfileBoolField("openLastFolder", .folders, "Open Last Folder", reader: { $0.openLastFolder }, writer: { $0.openLastFolder = $1 }))
        fields.append(patchgramProfileBoolField("folderBadge", .folders, "Notifications Badge", reader: { $0.folderBadge }, writer: { $0.folderBadge = $1 }))
        fields.append(patchgramProfileIntField("allChatsTitle", .folders, "\"All Chats\" title", range: 0 ... 2, reader: { $0.allChatsTitle.rawValue }, writer: { settings, value in
            if let title = PatchgramAllChatsTitle(rawValue: value) {
                settings.allChatsTitle = title
            }
        }))

        // MARK: Appearance — recent chats
        fields.append(patchgramProfileBoolField("recentChatsEnabled", .appearance, "Recent Chats", reader: { $0.recentChats.enabled }, writer: { $0.recentChats.enabled = $1 }))
        // "visited" or "messages". Mirror the "recentChatsMode" key in the backend's profiles.ts registry.
        fields.append(patchgramProfileStringField("recentChatsMode", .appearance, "Recent Chats mode", maxLength: 16, reader: { $0.recentChats.mode.rawValue }, writer: { settings, value in
            if let mode = PatchgramRecentChatsMode(rawValue: value) {
                settings.recentChats.mode = mode
            }
        }, accepts: { PatchgramRecentChatsMode(rawValue: $0) != nil }))
        fields.append(patchgramProfileBoolField("recentChatsAtBottom", .appearance, "Chats at Bottom", reader: { $0.recentChats.atBottom }, writer: { $0.recentChats.atBottom = $1 }))
        fields.append(patchgramProfileBoolField("recentChatsIncludeArchive", .appearance, "Include Archive", reader: { $0.recentChats.includeArchive }, writer: { $0.recentChats.includeArchive = $1 }))
        fields.append(patchgramProfileIntField("recentChatsTypes", .appearance, "Types Chat", range: 1 ... 31, reader: { $0.recentChats.types }, writer: { $0.recentChats.types = $1 }))
        fields.append(patchgramProfileIntField("recentChatsBadges", .appearance, "Tags and Reactions", range: 0 ... 31, reader: { $0.recentChats.badges }, writer: { $0.recentChats.badges = $1 }))

        // MARK: Stories
        fields.append(patchgramProfileBoolField("hideStories", .stories, "Hide Stories", reader: { $0.hideStories }, writer: { $0.hideStories = $1 }))
        fields.append(patchgramProfileBoolField("disableSwipeToRecordStory", .stories, "Disable Swipe to Record Story", reader: { $0.disableSwipeToRecordStory }, writer: { $0.disableSwipeToRecordStory = $1 }))
        fields.append(patchgramProfileBoolField("warnBeforeViewingStories", .stories, "Warn before View", reader: { $0.warnBeforeViewingStories }, writer: { $0.warnBeforeViewingStories = $1 }))
        fields.append(patchgramProfileBoolField("showRepostToStory", .stories, "Repost to Story", reader: { $0.showRepostToStory }, writer: { $0.showRepostToStory = $1 }))
        fields.append(patchgramProfileBoolField("hideMyStoryView", .stories, "Hide my view", requiredPremiumFeature: .extended, reader: { $0.hideMyStoryView }, writer: { $0.hideMyStoryView = $1 }))
        fields.append(patchgramProfileBoolField("enableProtectedStories", .stories, "Save protected stories", requiredPremiumFeature: .protectedContent, reader: { $0.enableProtectedStories }, writer: { $0.enableProtectedStories = $1 }))
        fields.append(patchgramProfileBoolField("storyPoster", .stories, "Story Poster", reader: { $0.storyPoster }, writer: { $0.storyPoster = $1 }))

        // MARK: Downloads and boosts
        fields.append(patchgramProfileBoolField("downloadTikTokFromLink", .downloads, "Download TikTok from link", reader: { $0.downloadTikTokFromLink }, writer: { $0.downloadTikTokFromLink = $1 }))
        fields.append(patchgramProfileIntField("tikTokDownloadType", .downloads, "Download type", range: 0 ... 1, reader: { $0.tikTokDownloadType }, writer: { $0.tikTokDownloadType = $1 }))
        fields.append(patchgramProfileBoolField("tikTokSourceLink", .downloads, "Source link", reader: { $0.tikTokSourceLink }, writer: { $0.tikTokSourceLink = $1 }))
        fields.append(patchgramProfileBoolField("tikTokDescription", .downloads, "Video description", reader: { $0.tikTokDescription }, writer: { $0.tikTokDescription = $1 }))
        fields.append(patchgramProfileBoolField("tikTokAuthor", .downloads, "Video author", reader: { $0.tikTokAuthor }, writer: { $0.tikTokAuthor = $1 }))
        fields.append(patchgramProfileBoolField("tikTokRichMessage", .downloads, "Rich message with buttons", reader: { $0.tikTokRichMessage }, writer: { $0.tikTokRichMessage = $1 }))
        fields.append(patchgramProfileBoolField("instantViewForXPost", .downloads, "Instant View for X post", reader: { $0.instantViewForXPost }, writer: { $0.instantViewForXPost = $1 }))
        fields.append(patchgramProfileBoolField("uploadBoost", .downloads, "Upload Boost", reader: { $0.uploadBoost }, writer: { $0.uploadBoost = $1 }))
        fields.append(patchgramProfileIntField("downloadBoost", .downloads, "Download Boost", range: 0 ... 2, reader: { $0.downloadBoost }, writer: { $0.downloadBoost = $1 }))

        // MARK: Calls
        //
        // Recording is not shareable. An imported profile that silently turns on call recording (or
        // auto-recording) would start writing the other side of a conversation to disk because
        // somebody tapped a link, which is a legal problem in most of the places Patchgram is used,
        // not a preference. Call pitch travels: it changes nothing that persists.
        fields.append(patchgramProfileBoolField("recordCalls", .calls, "Recording calls", isShareable: false, requiredPremiumFeature: .calls, reader: { $0.recordCalls }, writer: { $0.recordCalls = $1 }))
        fields.append(patchgramProfileBoolField("autoRecordCalls", .calls, "Auto-record", isShareable: false, requiredPremiumFeature: .calls, reader: { $0.autoRecordCalls }, writer: { $0.autoRecordCalls = $1 }))
        fields.append(patchgramProfileIntField("callRecordingFormat", .calls, "Recording type", range: 0 ... 1, isShareable: false, requiredPremiumFeature: .calls, reader: { $0.callRecordingFormat }, writer: { $0.callRecordingFormat = $1 }))
        fields.append(patchgramProfileIntField("callRecordingVoiceCapture", .calls, "Capture voice", range: 0 ... 2, isShareable: false, requiredPremiumFeature: .calls, reader: { $0.callRecordingVoiceCapture }, writer: { $0.callRecordingVoiceCapture = $1 }))
        fields.append(patchgramProfileBoolField("customCallPitchEnabled", .calls, "Custom pitch", requiredPremiumFeature: .calls, reader: { $0.customCallPitchEnabled }, writer: { $0.customCallPitchEnabled = $1 }))
        fields.append(patchgramProfileIntField("callPitch", .calls, "Pitch", range: -10 ... 10, requiredPremiumFeature: .calls, reader: { $0.callPitch }, writer: { $0.callPitch = $1 }))
        fields.append(patchgramProfileBoolField("callConfirmation", .calls, "Call Confirmation", reader: { $0.callConfirmation }, writer: { $0.callConfirmation = $1 }))
        // The soundpad switch travels; its routing/volume and the sound library stay device-local —
        // the sounds are files staged on this install, so a profile naming them means nothing
        // elsewhere. Mirror the "soundpad" key in the backend's profiles.ts registry.
        fields.append(patchgramProfileBoolField("soundpad", .calls, "Soundpad", requiredPremiumFeature: .calls, reader: { $0.soundpad }, writer: { $0.soundpad = $1 }))

        // MARK: Misc
        fields.append(patchgramProfileIntField("ratingDefaultView", .misc, "Default rating view", range: 0 ... 1, reader: { $0.ratingDefaultView }, writer: { $0.ratingDefaultView = $1 }))
        fields.append(patchgramProfileBoolField("ratingShowRemaining", .misc, "Show remaining to next level", reader: { $0.ratingShowRemaining }, writer: { $0.ratingShowRemaining = $1 }))
        fields.append(patchgramProfileIntField("menuLanguage", .misc, "Language", range: 0 ... 1, reader: { $0.menuLanguage.rawValue }, writer: { settings, value in
            if let language = PatchgramMenuLanguage(rawValue: value) {
                settings.menuLanguage = language
            }
        }))
        fields.append(patchgramProfileBoolField("whois", .misc, "Look up IP and domains", reader: { $0.whois }, writer: { $0.whois = $1 }))
        fields.append(patchgramProfileBoolField("calcmulaSuggestions", .misc, "Calculation suggestions", reader: { $0.calcmulaSuggestions }, writer: { $0.calcmulaSuggestions = $1 }))
        fields.append(patchgramProfileIntField("translationService", .misc, "Translate messages", range: 0 ... 2, reader: { $0.translationService }, writer: { $0.translationService = $1 }))
        fields.append(patchgramProfileBoolField("quickTranslateButton", .misc, "Quick Translate button", reader: { $0.quickTranslateButton }, writer: { $0.quickTranslateButton = $1 }))
        fields.append(patchgramProfileBoolField("hideTranscriptionButton", .misc, "Hide transcription button", reader: { $0.hideTranscriptionButton }, writer: { $0.hideTranscriptionButton = $1 }))
        fields.append(patchgramProfileIntField("transcriptionService", .misc, "Voice-to-text", range: 0 ... 1, reader: { $0.transcriptionService }, writer: { $0.transcriptionService = $1 }))

        // MARK: Coverage completed 2026-08-25 — fields that predate the registry and were never
        // registered. Grouped by category rather than merged into the blocks above, so the audit
        // that added them stays legible.

        // Accounts — profile privacy
        fields.append(patchgramProfileBoolField("myProfileHidePhone", .accounts, "Hide Phone", reader: { $0.myProfileHidePhone }, writer: { $0.myProfileHidePhone = $1 }))
        fields.append(patchgramProfileBoolField("myProfileHidePhoneOnCapture", .accounts, "Hide Phone", reader: { $0.myProfileHidePhoneOnCapture }, writer: { $0.myProfileHidePhoneOnCapture = $1 }))
        fields.append(patchgramProfileBoolField("myProfileHideId", .accounts, "Hide Profile ID", reader: { $0.myProfileHideId }, writer: { $0.myProfileHideId = $1 }))
        fields.append(patchgramProfileBoolField("myProfileHideIdOnCapture", .accounts, "Hide Profile ID", reader: { $0.myProfileHideIdOnCapture }, writer: { $0.myProfileHideIdOnCapture = $1 }))
        fields.append(patchgramProfileBoolField("myProfileHideUsernames", .accounts, "Hide Usernames", reader: { $0.myProfileHideUsernames }, writer: { $0.myProfileHideUsernames = $1 }))
        fields.append(patchgramProfileBoolField("myProfileHideUsernamesOnCapture", .accounts, "Hide Usernames", reader: { $0.myProfileHideUsernamesOnCapture }, writer: { $0.myProfileHideUsernamesOnCapture = $1 }))
        fields.append(patchgramProfileBoolField("hideMyProfileVisualBalance", .accounts, "Hide Visual Balance", reader: { $0.hideMyProfileVisualBalance }, writer: { $0.hideMyProfileVisualBalance = $1 }))
        fields.append(patchgramProfileBoolField("hideOtherProfilesVisualBalance", .accounts, "Hide Visual Balance", reader: { $0.hideOtherProfilesVisualBalance }, writer: { $0.hideOtherProfilesVisualBalance = $1 }))
        fields.append(patchgramProfileBoolField("otherProfileHidePhone", .accounts, "Hide Phone", reader: { $0.otherProfileHidePhone }, writer: { $0.otherProfileHidePhone = $1 }))
        fields.append(patchgramProfileBoolField("otherProfileHidePhoneOnCapture", .accounts, "Hide Phone", reader: { $0.otherProfileHidePhoneOnCapture }, writer: { $0.otherProfileHidePhoneOnCapture = $1 }))
        fields.append(patchgramProfileBoolField("otherProfileHidePhoneFull", .accounts, "Hide Phone", reader: { $0.otherProfileHidePhoneFull }, writer: { $0.otherProfileHidePhoneFull = $1 }))
        fields.append(patchgramProfileBoolField("otherProfileHideId", .accounts, "Hide Profile ID", reader: { $0.otherProfileHideId }, writer: { $0.otherProfileHideId = $1 }))
        fields.append(patchgramProfileBoolField("otherProfileHideIdOnCapture", .accounts, "Hide Profile ID", reader: { $0.otherProfileHideIdOnCapture }, writer: { $0.otherProfileHideIdOnCapture = $1 }))
        fields.append(patchgramProfileBoolField("otherProfileHideIdFull", .accounts, "Hide Profile ID", reader: { $0.otherProfileHideIdFull }, writer: { $0.otherProfileHideIdFull = $1 }))
        fields.append(patchgramProfileBoolField("otherProfileHideUsernames", .accounts, "Hide Usernames", reader: { $0.otherProfileHideUsernames }, writer: { $0.otherProfileHideUsernames = $1 }))
        fields.append(patchgramProfileBoolField("otherProfileHideUsernamesOnCapture", .accounts, "Hide Usernames", reader: { $0.otherProfileHideUsernamesOnCapture }, writer: { $0.otherProfileHideUsernamesOnCapture = $1 }))
        fields.append(patchgramProfileBoolField("otherProfileHideUsernamesFull", .accounts, "Hide Usernames", reader: { $0.otherProfileHideUsernamesFull }, writer: { $0.otherProfileHideUsernamesFull = $1 }))

        // Messages
        fields.append(patchgramProfileBoolField("hideBlockedMessages", .messages, "Hide Message Blocked Users", reader: { $0.hideBlockedMessages }, writer: { $0.hideBlockedMessages = $1 }))
        fields.append(patchgramProfileBoolField("forwardedOriginalDate", .messages, "Original date of forwards", reader: { $0.forwardedOriginalDate }, writer: { $0.forwardedOriginalDate = $1 }))
        fields.append(patchgramProfileBoolField("showForwardCounts", .messages, "Forward counts", reader: { $0.showForwardCounts }, writer: { $0.showForwardCounts = $1 }))
        fields.append(patchgramProfileBoolField("exactViewCounts", .messages, "Exact view counts", reader: { $0.exactViewCounts }, writer: { $0.exactViewCounts = $1 }))
        fields.append(patchgramProfileBoolField("hideExpandInputButton", .appearance, "Article", reader: { $0.hideExpandInputButton }, writer: { $0.hideExpandInputButton = $1 }))
        fields.append(patchgramProfileBoolField("hideSendAsButton", .appearance, "Send As", reader: { $0.hideSendAsButton }, writer: { $0.hideSendAsButton = $1 }))
        fields.append(patchgramProfileBoolField("hideReactionNotifications", .messages, "Hide Reaction Notifications", reader: { $0.hideReactionNotifications }, writer: { $0.hideReactionNotifications = $1 }))
        fields.append(patchgramProfileBoolField("hideMentionNotifications", .messages, "Hide Mention Notifications", reader: { $0.hideMentionNotifications }, writer: { $0.hideMentionNotifications = $1 }))
        fields.append(patchgramProfileBoolField("hideMoneyNotifications", .messages, "Hide Money Notifications", reader: { $0.hideMoneyNotifications }, writer: { $0.hideMoneyNotifications = $1 }))
        fields.append(patchgramProfileBoolField("roundVideoRecordingButton", .appearance, "Recording Button", reader: { $0.roundVideoRecordingButton }, writer: { $0.roundVideoRecordingButton = $1 }))
        fields.append(patchgramProfileBoolField("confirmBeforeSendingStickers", .appearance, "Confirm Before Sending", reader: { $0.confirmBeforeSendingStickers }, writer: { $0.confirmBeforeSendingStickers = $1 }))
        fields.append(patchgramProfileBoolField("confirmBeforeSendingGIFs", .appearance, "Confirm Before Sending", reader: { $0.confirmBeforeSendingGIFs }, writer: { $0.confirmBeforeSendingGIFs = $1 }))
        fields.append(patchgramProfileBoolField("confirmBeforeSendingVoiceAndRoundMessages", .appearance, "Confirm Before Sending", reader: { $0.confirmBeforeSendingVoiceAndRoundMessages }, writer: { $0.confirmBeforeSendingVoiceAndRoundMessages = $1 }))
        fields.append(patchgramProfileBoolField("showChannelJoinedDate", .messages, "Show Joined Date", reader: { $0.showChannelJoinedDate }, writer: { $0.showChannelJoinedDate = $1 }))
        // The id is checked for shape, not against the target list: `PatchgramMediaOrigin.target(id:)`
        // is internal to its own module, and an id this build does not know already reads as "off"
        // wherever the setting is used.
        fields.append(patchgramProfileStringField("mediaOriginTargetId", .messages, "Spoof media origin", maxLength: 64, reader: { $0.mediaOriginTargetId }, writer: { $0.mediaOriginTargetId = $1 == "custom" ? "unknown" : $1 }, accepts: { value in
            return value.isEmpty || value.allSatisfy({ ($0.isLetter && $0.isLowercase && $0.isASCII) || $0.isNumber })
        }))

        // Context menu
        fields.append(patchgramProfileBoolField("contextShowPatchgram", .contextMenu, "Patchgram", reader: { $0.contextShowPatchgram }, writer: { $0.contextShowPatchgram = $1 }))
        fields.append(patchgramProfileBoolField("contextShowSendLogs", .contextMenu, "Send Logs", reader: { $0.contextShowSendLogs }, writer: { $0.contextShowSendLogs = $1 }))
        fields.append(patchgramProfileBoolField("contextShowCopyStickerId", .contextMenu, "Copy sticker id", reader: { $0.contextShowCopyStickerId }, writer: { $0.contextShowCopyStickerId = $1 }))
        fields.append(patchgramProfileBoolField("contextShowEditSticker", .contextMenu, "Edit Sticker", reader: { $0.contextShowEditSticker }, writer: { $0.contextShowEditSticker = $1 }))
        fields.append(patchgramProfileBoolField("contextShowViewStickerSet", .contextMenu, "View Sticker Set", reader: { $0.contextShowViewStickerSet }, writer: { $0.contextShowViewStickerSet = $1 }))
        fields.append(patchgramProfileBoolField("contextShowAddToFavorites", .contextMenu, "Add to Favorites", reader: { $0.contextShowAddToFavorites }, writer: { $0.contextShowAddToFavorites = $1 }))
        fields.append(patchgramProfileBoolField("contextShowSaveForSoundpad", .contextMenu, "Save for Soundpad", requiredPremiumFeature: .calls, reader: { $0.contextShowSaveForSoundpad }, writer: { $0.contextShowSaveForSoundpad = $1 }))

        // Extended Essentials — cache
        fields.append(patchgramProfileIntField("extendedCacheLimitMegabytes", .extended, "Maximum size", range: 0 ... 5120, requiredPremiumFeature: .extended, reader: { $0.extendedCacheLimitMegabytes }, writer: { $0.extendedCacheLimitMegabytes = $1 }))
        fields.append(patchgramProfileIntField("extendedCacheAutoRemovePrivateHours", .extended, "Auto-remove in private chats", range: 0 ... 720, requiredPremiumFeature: .extended, reader: { $0.extendedCacheAutoRemovePrivateHours }, writer: { $0.extendedCacheAutoRemovePrivateHours = $1 }))
        fields.append(patchgramProfileIntField("extendedCacheAutoRemoveGroupHours", .extended, "Auto-remove in groups", range: 0 ... 720, requiredPremiumFeature: .extended, reader: { $0.extendedCacheAutoRemoveGroupHours }, writer: { $0.extendedCacheAutoRemoveGroupHours = $1 }))
        fields.append(patchgramProfileIntField("extendedCacheAutoRemoveChannelHours", .extended, "Auto-remove in channels", range: 0 ... 720, requiredPremiumFeature: .extended, reader: { $0.extendedCacheAutoRemoveChannelHours }, writer: { $0.extendedCacheAutoRemoveChannelHours = $1 }))
        fields.append(patchgramProfileIntArrayField("extendedCacheAutoRemoveExcludedKinds", .extended, "Auto-remove exclusions", range: 0 ... 32, maxCount: 32, requiredPremiumFeature: .extended, reader: { $0.extendedCacheAutoRemoveExcludedKinds.sorted() }, writer: { $0.extendedCacheAutoRemoveExcludedKinds = Set($1) }))

        fields.append(patchgramProfileBoolField("nftPurchaseDatePrices", .accounts, "NFT purchase-date prices", reader: { $0.nftPurchaseDatePrices }, writer: { $0.nftPurchaseDatePrices = $1 }))
        fields.append(patchgramProfileBoolField("nftCollectiblePrices", .accounts, "Collectible prices", reader: { $0.nftCollectiblePrices }, writer: { $0.nftCollectiblePrices = $1 }))
        // "gram" or "usd". Mirror the "nftCollectiblePricesCurrency" key in the backend's profiles.ts registry.
        fields.append(patchgramProfileStringField("nftCollectiblePricesCurrency", .accounts, "Collectible prices currency", maxLength: 8, reader: { $0.nftCollectiblePricesCurrency.rawValue }, writer: { settings, value in
            if let currency = PatchgramCollectiblePriceCurrency(rawValue: value) {
                settings.nftCollectiblePricesCurrency = currency
            }
        }, accepts: { PatchgramCollectiblePriceCurrency(rawValue: $0) != nil }))

        // Gifts
        fields.append(patchgramProfileBoolField("giftEmbed", .gifts, "Embed", reader: { $0.giftEmbed }, writer: { $0.giftEmbed = $1 }))
        fields.append(patchgramProfileBoolField("giftManager", .gifts, "Gift Manager", reader: { $0.giftManager }, writer: { $0.giftManager = $1 }))
        fields.append(patchgramProfileBoolField("giftGridMode", .gifts, "Grid sending", reader: { $0.giftGridMode }, writer: { $0.giftGridMode = $1 }))
        fields.append(patchgramProfileBoolField("skipGiftUpgradeRolling", .gifts, "Skip upgrade rolling", reader: { $0.skipGiftUpgradeRolling }, writer: { $0.skipGiftUpgradeRolling = $1 }))

        // Appearance
        fields.append(patchgramProfileBoolField("lowercaseInterface", .appearance, "Lowercase mode", reader: { $0.lowercaseInterface }, writer: { $0.lowercaseInterface = $1 }))
        fields.append(patchgramProfileBoolField("menuLanguageAutomatic", .appearance, "Match app language", reader: { $0.menuLanguageAutomatic }, writer: { $0.menuLanguageAutomatic = $1 }))
        fields.append(patchgramProfileBoolField("roundVideoForce60FPS", .messages, "Force 60 FPS", reader: { $0.roundVideoForce60FPS }, writer: { $0.roundVideoForce60FPS = $1 }))
        fields.append(patchgramProfileBoolField("roundVideoHD", .messages, "Round Video in HD", reader: { $0.roundVideoHD }, writer: { $0.roundVideoHD = $1 }))
        fields.append(patchgramProfileBoolField("roundVideoForce05Zoom", .messages, "Force x0.5", reader: { $0.roundVideoForce05Zoom }, writer: { $0.roundVideoForce05Zoom = $1 }))
        fields.append(patchgramProfileBoolField("hideSuggestedReactions", .appearance, "Hide Suggested", reader: { $0.hideSuggestedReactions }, writer: { $0.hideSuggestedReactions = $1 }))
        fields.append(patchgramProfileBoolField("serverSuggestedReactions", .appearance, "Telegram's suggestions", reader: { $0.serverSuggestedReactions }, writer: { $0.serverSuggestedReactions = $1 }))
        // A colour, not a palette index: nil means "the default hue", and any 24-bit RGB value is one
        // the custom picker can produce.
        fields.append(patchgramProfileOptionalIntField("ownerRankColor", .appearance, "Owner tag color", range: 0 ... 0xFFFFFF, reader: { $0.ownerRankColor }, writer: { $0.ownerRankColor = $1 }))
        fields.append(patchgramProfileOptionalIntField("adminRankColor", .appearance, "Admin tag color", range: 0 ... 0xFFFFFF, reader: { $0.adminRankColor }, writer: { $0.adminRankColor = $1 }))
        fields.append(patchgramProfileStringArrayField("suggestReactions", .appearance, "Suggested reactions", maxCount: 16, maxLength: 64, reader: { $0.suggestReactions }, writer: { $0.suggestReactions = $1 }))
        // Row ids a future build may not have are kept rather than refused: the set names rows, and a
        // name this build does not know simply has no row to hide.
        fields.append(patchgramProfileStringArrayField("hiddenSettingsRows", .appearance, "Hidden settings rows", maxCount: 64, maxLength: 64, reader: { $0.hiddenSettingsRows.sorted() }, writer: { $0.hiddenSettingsRows = Set($1) }))

        // Calls — soundpad
        fields.append(patchgramProfileIntField("soundpadRouting", .calls, "Who hears the sound", range: 0 ... 1, requiredPremiumFeature: .calls, reader: { $0.soundpadRouting }, writer: { $0.soundpadRouting = $1 }))
        fields.append(patchgramProfileIntField("soundpadMonitorVolume", .calls, "My volume", range: 0 ... 100, requiredPremiumFeature: .calls, reader: { $0.soundpadMonitorVolume }, writer: { $0.soundpadMonitorVolume = $1 }))

        // Misc
        fields.append(patchgramProfileBoolField("whisperMessages", .misc, "Whisper messages", reader: { $0.whisperMessages }, writer: { $0.whisperMessages = $1 }))

        // Portable metadata keeps selected categories separate from legacy effective flags.
        fields.append(patchgramProfileIntField("hiddenNotificationSelection", .messages, "Hide Notifications", range: 0 ... 7, reader: { $0.hiddenNotificationSelection }, writer: { _, _ in }))
        fields.append(patchgramProfileBoolField("hideNotificationsEnabled", .messages, "Hide Notifications", reader: { $0.hideNotificationsEnabled }, writer: { $0.hideNotificationsEnabled = $1 }))
        fields.append(patchgramProfileBoolField("hideNotificationAccountName", .accounts, "Hide account name", reader: { $0.hideNotificationAccountName }, writer: { $0.hideNotificationAccountName = $1 }))
        fields.append(patchgramProfileBoolField("walletSecretCaptureProtection", .misc, "Protect wallet secrets", reader: { $0.walletSecretCaptureProtection }, writer: { $0.walletSecretCaptureProtection = $1 }))
        // Only independent display preferences travel. Account IDs, gift identity, enabled and
        // gift-status synchronization are never exported or changed by a profile.
        fields.append(PatchgramProfileField(key: "moneyBalancePrecision", category: .appearance, title: "Balance Precision", accountReader: { settings, accountId in
            return .int(Int32((settings.moneyAppearanceByAccount[String(accountId)] ?? PatchgramMoneyAppearance()).balancePrecision.rawValue))
        }, accountWriter: { settings, accountId, value in
            guard case let .int(raw) = value, let precision = PatchgramMoneyBalancePrecision(rawValue: Int(raw)) else { return }
            var appearance = settings.moneyAppearanceByAccount[String(accountId)] ?? PatchgramMoneyAppearance()
            appearance.balancePrecision = precision
            settings.moneyAppearanceByAccount[String(accountId)] = appearance
        }, reader: { _ in .int(2) }, writer: { _, _ in }, validator: { value in
            guard case let .int(raw) = value, (0 ... 2).contains(raw) else { return nil }; return value
        }))
        fields.append(PatchgramProfileField(key: "moneyShowAllBalanceButton", category: .appearance, title: "All beside Balance", accountReader: { settings, accountId in
            return .bool((settings.moneyAppearanceByAccount[String(accountId)] ?? PatchgramMoneyAppearance()).showAllBalanceButton)
        }, accountWriter: { settings, accountId, value in
            guard case let .bool(enabled) = value else { return }
            var appearance = settings.moneyAppearanceByAccount[String(accountId)] ?? PatchgramMoneyAppearance()
            appearance.showAllBalanceButton = enabled
            settings.moneyAppearanceByAccount[String(accountId)] = appearance
        }, reader: { _ in .bool(false) }, writer: { _, _ in }, validator: { value in
            guard case .bool = value else { return nil }; return value
        }))
        fields.append(patchgramProfileBoolField("voiceAutoTuneEnabled", .messages, "Autotune", reader: { $0.voiceAutoTuneEnabled }, writer: { $0.voiceAutoTuneEnabled = $1 }))
        fields.append(patchgramProfileIntField("voiceAutoTuneKey", .messages, "Autotune key", range: 0 ... 11, reader: { $0.voiceAutoTuneKey }, writer: { $0.voiceAutoTuneKey = $1 }))
        fields.append(patchgramProfileIntField("voiceAutoTuneScale", .messages, "Autotune scale", range: 0 ... 2, reader: { $0.voiceAutoTuneScale }, writer: { $0.voiceAutoTuneScale = $1 }))
        fields.append(patchgramProfileIntField("voiceAutoTuneStrength", .messages, "Autotune strength", range: 0 ... 100, reader: { $0.voiceAutoTuneStrength }, writer: { $0.voiceAutoTuneStrength = $1 }))
        fields.append(patchgramProfileBoolField("callAutoTuneEnabled", .calls, "Autotune", requiredPremiumFeature: .calls, reader: { $0.callAutoTuneEnabled }, writer: { $0.callAutoTuneEnabled = $1 }))
        fields.append(patchgramProfileIntField("callAutoTuneKey", .calls, "Autotune key", range: 0 ... 11, requiredPremiumFeature: .calls, reader: { $0.callAutoTuneKey }, writer: { $0.callAutoTuneKey = $1 }))
        fields.append(patchgramProfileIntField("callAutoTuneScale", .calls, "Autotune scale", range: 0 ... 2, requiredPremiumFeature: .calls, reader: { $0.callAutoTuneScale }, writer: { $0.callAutoTuneScale = $1 }))
        fields.append(patchgramProfileIntField("callAutoTuneStrength", .calls, "Autotune strength", range: 0 ... 100, requiredPremiumFeature: .calls, reader: { $0.callAutoTuneStrength }, writer: { $0.callAutoTuneStrength = $1 }))

        // Deliberately unregistered, so a future audit finds the reason rather than a gap.
        //
        // Login-code protection and the gift-action guard are absent in both directions. They are the
        // switches whose "off" state hands somebody else the account or the balance, so they are
        // never captured, never published, and never written by an import — not even from your own
        // profile, where a stale snapshot could quietly undo protection you turned on later.
        // `proxyMode` and `wsProxyPreferCloudflare` are absent for the same reason at the transport
        // level. Registering them with `isShareable: false` was tried on 2026-08-25 and reverted the
        // same day: capturing them locally is enough to bring that stale-snapshot risk back, and
        // completeness of a profile is not worth it here.
        //
        //   proxyMode, wsProxyPreferCloudflare — the transport.
        //   loginCodeSpoiler, loginCodeCaptureProtection — login-code protection.
        //   warnMisleadingLinks — the disguised-link warning, a protection switch of the same kind.
        //   confirmGiftActionsWithTwoStep, giftTwoStepScopes, giftTwoStepMethod — the gift guard.
        //   hiddenAccountIds, menuHiddenAccountIds, notificationsDisabledAccounts, defaultSendAsPeerId — account and peer
        //     identifiers, which name something else on another device or nothing at all.
        //   extendedCachePeerExceptions, disableReadMessagesExceptions,
        //     disableWritingStatusExceptions — per-chat lists, same reason.
        //   usePatchgramDebugMenu, debugActivationClicks — how the debug menu is reached. A profile
        //     swap that silently opens or closes it is confusing rather than useful.

        return fields
    }()

    public static let fieldsByKey: [String: PatchgramProfileField] = {
        var result: [String: PatchgramProfileField] = [:]
        for field in PatchgramSettingsProfile.fields {
            result[field.key] = field
        }
        return result
    }()
}

/// The serialized body of a profile. Split by value kind so the JSON stays trivially typed on the
/// backend as well: a key in `bools` that is not a boolean is a rejection, not a coercion.
public struct PatchgramProfilePayload: Codable, Equatable {
    public var version: Int32
    public var appearance: PatchgramProfileAppearance?
    // Device-local resources and solar schedule never travel in a shared profile.
    public var localAppearance: Data?
    public var bools: [String: Bool]
    public var ints: [String: Int32]
    public var nullableInts: [String: PatchgramProfileNullableInt]
    public var strings: [String: String]
    public var stringArrays: [String: [String]]
    public var intArrays: [String: [Int32]]

    public init(
        version: Int32 = PatchgramSettingsProfile.payloadVersion,
        appearance: PatchgramProfileAppearance? = nil,
        localAppearance: Data? = nil,
        bools: [String: Bool] = [:],
        ints: [String: Int32] = [:],
        nullableInts: [String: PatchgramProfileNullableInt] = [:],
        strings: [String: String] = [:],
        stringArrays: [String: [String]] = [:],
        intArrays: [String: [Int32]] = [:]
    ) {
        self.version = version
        self.appearance = appearance
        self.localAppearance = localAppearance
        self.bools = bools
        self.ints = ints
        self.nullableInts = nullableInts
        self.strings = strings
        self.stringArrays = stringArrays
        self.intArrays = intArrays
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try container.decodeIfPresent(Int32.self, forKey: .version) ?? PatchgramSettingsProfile.payloadVersion
        self.appearance = (try? container.decodeIfPresent(PatchgramProfileAppearance.self, forKey: .appearance)).flatMap { $0.isValid ? $0 : nil }
        self.localAppearance = try? container.decodeIfPresent(Data.self, forKey: .localAppearance)
        self.bools = try container.decodeIfPresent([String: Bool].self, forKey: .bools) ?? [:]
        self.ints = try container.decodeIfPresent([String: Int32].self, forKey: .ints) ?? [:]
        self.nullableInts = try container.decodeIfPresent([String: PatchgramProfileNullableInt].self, forKey: .nullableInts) ?? [:]
        self.strings = try container.decodeIfPresent([String: String].self, forKey: .strings) ?? [:]
        self.stringArrays = try container.decodeIfPresent([String: [String]].self, forKey: .stringArrays) ?? [:]
        self.intArrays = try container.decodeIfPresent([String: [Int32]].self, forKey: .intArrays) ?? [:]
    }

    public var isEmpty: Bool {
        return self.appearance == nil && self.localAppearance == nil && self.bools.isEmpty && self.ints.isEmpty && self.nullableInts.isEmpty && self.strings.isEmpty && self.stringArrays.isEmpty && self.intArrays.isEmpty
    }

    public var count: Int {
        return (self.appearance == nil && self.localAppearance == nil ? 0 : 1) + self.bools.count + self.ints.count + self.nullableInts.count + self.strings.count + self.stringArrays.count + self.intArrays.count
    }

    public func value(forKey key: String) -> PatchgramProfileValue? {
        if let value = self.bools[key] {
            return .bool(value)
        }
        if let value = self.ints[key] {
            return .int(value)
        }
        if let value = self.nullableInts[key] {
            return .optionalInt(value.value)
        }
        if let value = self.strings[key] {
            return .string(value)
        }
        if let value = self.stringArrays[key] {
            return .stringArray(value)
        }
        if let value = self.intArrays[key] {
            return .intArray(value)
        }
        return nil
    }

    public mutating func setValue(_ value: PatchgramProfileValue, forKey key: String) {
        switch value {
        case let .bool(value):
            self.bools[key] = value
        case let .int(value):
            self.ints[key] = value
        case let .optionalInt(value):
            self.nullableInts[key] = PatchgramProfileNullableInt(value)
        case let .string(value):
            self.strings[key] = value
        case let .stringArray(value):
            self.stringArrays[key] = value
        case let .intArray(value):
            self.intArrays[key] = value
        }
    }

    /// Captures the registered fields out of the given settings.
    public static func capture(from settings: PatchgramSettings, accountId: Int64? = nil) -> PatchgramProfilePayload {
        var payload = PatchgramProfilePayload()
        for field in PatchgramSettingsProfile.fields {
            guard !field.requiresAccountContext || accountId != nil else { continue }
            payload.setValue(field.read(settings, accountId: accountId), forKey: field.key)
        }
        return payload
    }

    /// Drops everything that must not leave the device, for publishing.
    public func shareable() -> PatchgramProfilePayload {
        var result = self.filtered(where: { $0.isShareable })
        let keys = ["hideReactionNotifications", "hideMentionNotifications", "hideMoneyNotifications"]
        let presentKeys = keys.filter { result.bools[$0] != nil }
        var selection = result.ints["hiddenNotificationSelection"]
        let canInferSelection = (result.bools["hideNotificationsEnabled"] == false && !presentKeys.isEmpty)
            || (presentKeys.count == keys.count && result.bools["hideNotificationsEnabled"] != nil)
        if selection == nil, canInferSelection {
            selection = keys.enumerated().reduce(Int32(0)) { $0 | (result.bools[$1.element] == true ? Int32(1 << $1.offset) : 0) }
        }
        if let selection = selection, (0 ... 7).contains(selection) {
            result.ints["hiddenNotificationSelection"] = selection
            let enabled = (result.bools["hideNotificationsEnabled"] ?? (selection != 0)) && selection != 0
            result.bools["hideNotificationsEnabled"] = enabled
            for (index, key) in keys.enumerated() where presentKeys.isEmpty || presentKeys.contains(key) {
                result.bools[key] = enabled && selection & (1 << index) != 0
            }
        }
        return result
    }

    /// Drops unknown keys, type mismatches and out-of-range values. Applied to anything that came
    /// from outside this install before it is stored or shown.
    public func sanitizedForImport() -> PatchgramProfilePayload {
        var result = PatchgramProfilePayload(version: PatchgramSettingsProfile.payloadVersion)
        result.appearance = self.appearance.flatMap { $0.isValid ? $0 : nil }
        for (key, value) in self.allValues() {
            // Older profiles allowed an empty type mask. Keep them importable with all types selected.
            let value = key == "recentChatsTypes" && value == .int(0) ? PatchgramProfileValue.int(31) : value
            guard let field = PatchgramSettingsProfile.fieldsByKey[key], field.isShareable,
                  let validated = field.validated(value) else {
                continue
            }
            result.setValue(validated, forKey: key)
        }
        return result
    }

    public func applied(to settings: PatchgramSettings, accountId: Int64? = nil, allowDisablingWalletSecretProtection: Bool = false) -> PatchgramSettings {
        var result = settings
        let selectedPayload = self.withSelectedNotificationFlags()
        for (key, value) in selectedPayload.allValues() {
            guard let field = PatchgramSettingsProfile.fieldsByKey[key] else {
                continue
            }
            // A profile writes settings without passing the screens that hide the paid switches, so
            // the check has to happen here as well: without it, importing somebody's profile — or
            // reapplying one's own after premium lapsed — would be a way around the paywall.
            guard field.isAvailable else {
                continue
            }
            if key == "walletSecretCaptureProtection", settings.walletSecretCaptureProtection, value == .bool(false), !allowDisablingWalletSecretProtection { continue }
            field.apply(value, to: &result, accountId: accountId)
        }
        // Older profiles encoded effective category flags without a master switch.
        let categoryKeys = ["disablePaidVisualsPremium", "disablePaidVisualsBusiness", "disablePaidVisualsStars", "disablePaidVisualsGifts", "disablePaidVisualsRating", "hideCustomVerification", "disablePaidVisualsMoney"]
        if self.value(forKey: "disableAllPaidVisuals") == nil && categoryKeys.contains(where: { self.value(forKey: $0) != nil }) {
            result.disableAllPaidVisuals = result.paidVisualsSelection != 0
        }
        result.normalizePaidVisuals()
        let notificationKeys = ["hideReactionNotifications", "hideMentionNotifications", "hideMoneyNotifications"]
        if self.value(forKey: "hideNotificationsEnabled") == nil && notificationKeys.contains(where: { selectedPayload.value(forKey: $0) != nil }) {
            result.hideNotificationsEnabled = result.hiddenNotificationSelection != 0
        }
        result.normalizeHiddenNotifications()
        return result
    }

    /// The fields whose value differs from the given settings, in registry order — what the confirm
    /// step shows before anything is written.
    public func changes(against settings: PatchgramSettings, accountId: Int64? = nil) -> [PatchgramProfileChange] {
        var result: [PatchgramProfileChange] = []
        var selectedPayload = self.withSelectedNotificationFlags()
        let notificationKeys = ["hideNotificationsEnabled", "hideReactionNotifications", "hideMentionNotifications", "hideMoneyNotifications"]
        if notificationKeys.contains(where: { selectedPayload.value(forKey: $0) != nil }) {
            // Legacy imports derive the master; empty selections can also turn it off implicitly.
            selectedPayload.bools["hideNotificationsEnabled"] = self.applied(to: settings, accountId: accountId).hideNotificationsEnabled
        }
        for field in PatchgramSettingsProfile.fields {
            // Same rule as `applied(to:)`: a change that will not be written is not shown as one.
            guard field.isAvailable, field.key != "hiddenNotificationSelection" else {
                continue
            }
            guard let value = selectedPayload.value(forKey: field.key), let validated = field.validated(value) else {
                continue
            }
            guard !field.requiresAccountContext || accountId != nil else { continue }
            let current = field.read(settings, accountId: accountId)
            if current != validated {
                result.append(PatchgramProfileChange(field: field, currentValue: current, newValue: validated))
            }
        }
        return result
    }

    /// Decode retained selections before applying or comparing effective legacy flags.
    private func withSelectedNotificationFlags() -> PatchgramProfilePayload {
        guard let selection = self.ints["hiddenNotificationSelection"], (0 ... 7).contains(selection) else { return self }
        var result = self
        let keys = ["hideReactionNotifications", "hideMentionNotifications", "hideMoneyNotifications"]
        let presentKeys = keys.filter { self.bools[$0] != nil }
        for (index, key) in keys.enumerated() where presentKeys.isEmpty || presentKeys.contains(key) {
            result.bools[key] = selection & (1 << index) != 0
        }
        return result
    }

    private func filtered(where predicate: (PatchgramProfileField) -> Bool) -> PatchgramProfilePayload {
        var result = PatchgramProfilePayload(version: self.version)
        result.appearance = self.appearance.flatMap { $0.isValid ? $0 : nil }
        for (key, value) in self.allValues() {
            guard let field = PatchgramSettingsProfile.fieldsByKey[key], predicate(field) else {
                continue
            }
            result.setValue(value, forKey: key)
        }
        return result
    }

    private func allValues() -> [(String, PatchgramProfileValue)] {
        var result: [(String, PatchgramProfileValue)] = []
        for (key, value) in self.bools {
            result.append((key, .bool(value)))
        }
        for (key, value) in self.ints {
            result.append((key, .int(value)))
        }
        for (key, value) in self.nullableInts {
            result.append((key, .optionalInt(value.value)))
        }
        for (key, value) in self.strings {
            result.append((key, .string(value)))
        }
        for (key, value) in self.stringArrays {
            result.append((key, .stringArray(value)))
        }
        for (key, value) in self.intArrays {
            result.append((key, .intArray(value)))
        }
        return result
    }

    private enum CodingKeys: String, CodingKey {
        case appearance
        case localAppearance
        case version
        case bools
        case ints
        case nullableInts
        case strings
        case stringArrays
        case intArrays
    }
}

public struct PatchgramProfileChange {
    public let field: PatchgramProfileField
    public let currentValue: PatchgramProfileValue
    public let newValue: PatchgramProfileValue

    public init(field: PatchgramProfileField, currentValue: PatchgramProfileValue, newValue: PatchgramProfileValue) {
        self.field = field
        self.currentValue = currentValue
        self.newValue = newValue
    }
}
