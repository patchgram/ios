/// Patchgram: the fork's own actions on Profile v2, kept out of upstream's cases so a merge of
/// `ProfileAction` touches one line. The screen's `ProfilePatchgramHandler` owns every one of them.
public enum ProfilePatchgramAction: Equatable {
    /// A fork row's value (profile ID, data center, registration date, joined date) copied.
    case copyValue(String)
    /// "To Beginning": back to the chat under the profile, scrolled to its first message.
    case toBeginning
    /// A group's administrators list.
    case openAdministrators
    /// "Clear Self Messages": delete what the account sent in the group (a supergroup can also be posted to
    /// anonymously, which the search then covers).
    case clearSelfMessages(canPostAnonymously: Bool)
    /// "Deleted Messages": the chat's messages kept by "Save deleted messages".
    case deletedMessages
    /// "Export chat / group / channel history".
    case exportHistory
    /// The Patchgram badge footer's "Learn More" (and a badge's tap): the verification sheet.
    case openVerificationInfo
    /// The Gifts tab's bulk gift manager (the account's own profile only).
    case openGiftManager
}

/// Patchgram: a fork item's title and icon (`ProfileMenuAppearance` maps them).
public enum ProfilePatchgramMenuKind: Equatable {
    case copyValue
    case toBeginning
    case administrators
    case clearSelfMessages
    case deletedMessages
    case exportHistory(ProfilePatchgramExportKind)
}

/// Which history "Export … history" offers.
public enum ProfilePatchgramExportKind: Equatable {
    case chat
    case group
    case channel
}
