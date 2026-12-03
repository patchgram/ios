import Foundation
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences

public extension EnginePeer {
    var compactDisplayTitle: String {
        switch self {
        case let .user(user):
            let rawFirstName = user.firstName ?? ""
            let rawLastName = user.lastName ?? ""
            let firstName = patchgramSanitizedDisplayName(rawFirstName)
            let lastName = patchgramSanitizedDisplayName(rawLastName)
            if !firstName.isEmpty {
                return firstName
            } else if !lastName.isEmpty {
                return lastName
            } else if !rawFirstName.isEmpty || !rawLastName.isEmpty {
                return patchgramInvisibleNameFallback(peerId: user.id.id._internalGetInt64Value(), username: user.addressName, phone: user.phone)
            } else if let _ = user.phone {
                return "" //formatPhoneNumber("+\(phone)")
            } else {
                return "Deleted Account"
            }
        case let .legacyGroup(group):
            return patchgramSanitizedTitleOrFallback(group.title, username: nil)
        case let .channel(channel):
            return patchgramSanitizedTitleOrFallback(channel.title, username: channel.addressName)
        case let .community(community):
            return community.title
        case .secretChat:
            return ""
        }
    }

    func displayTitle(strings: PresentationStrings, displayOrder: PresentationPersonNameOrder) -> String {
        switch self {
        case let .user(user):
            if user.id.isReplies {
                return strings.DialogList_Replies
            }
            let rawFirstName = user.firstName ?? ""
            let rawLastName = user.lastName ?? ""
            let firstName = patchgramSanitizedDisplayName(rawFirstName)
            let lastName = patchgramSanitizedDisplayName(rawLastName)
            if !firstName.isEmpty {
                if !lastName.isEmpty {
                    switch displayOrder {
                    case .firstLast:
                        return "\(firstName) \(lastName)"
                    case .lastFirst:
                        return "\(lastName) \(firstName)"
                    }
                } else {
                    return firstName
                }
            } else if !lastName.isEmpty {
                return lastName
            } else if !rawFirstName.isEmpty || !rawLastName.isEmpty {
                // Name was entirely invisible characters: show phone / @username / "invisible name"
                // instead of "Deleted Account".
                return patchgramInvisibleNameFallback(peerId: user.id.id._internalGetInt64Value(), username: user.addressName, phone: user.phone)
            } else {
                // No name at all, with or without a phone. Telegram clears both names when an
                // account is deleted, so this is a deleted account in practice — and it is what the
                // no-phone branch already answered. Returning an empty string here left such a peer
                // blank in the title bar and in the chat list.
                return strings.User_DeletedAccount
            }
        case let .legacyGroup(group):
            return patchgramSanitizedTitleOrFallback(group.title, username: nil)
        case let .channel(channel):
            return patchgramSanitizedTitleOrFallback(channel.title, username: channel.addressName)
        case let .community(community):
            return community.title
        case .secretChat:
            return ""
        }
    }
}

public extension EnginePeer.IndexName {
    func isLessThan(other: EnginePeer.IndexName, ordering: PresentationPersonNameOrder) -> ComparisonResult {
        switch self {
        case let .title(lhsTitle, _):
            let rhsString: String
            switch other {
            case let .title(title, _):
                rhsString = title
            case let .personName(first, last, _, _):
                switch ordering {
                case .firstLast:
                    if first.isEmpty {
                        rhsString = last
                    } else {
                        rhsString = first + last
                    }
                case .lastFirst:
                    if last.isEmpty {
                        rhsString = first
                    } else {
                        rhsString = last + first
                    }
                }
            }
            return lhsTitle.caseInsensitiveCompare(rhsString)
        case let .personName(lhsFirst, lhsLast, _, _):
            let lhsString: String
            switch ordering {
            case .firstLast:
                if lhsFirst.isEmpty {
                    lhsString = lhsLast
                } else {
                    lhsString = lhsFirst + lhsLast
                }
            case .lastFirst:
                if lhsLast.isEmpty {
                    lhsString = lhsFirst
                } else {
                    lhsString = lhsLast + lhsFirst
                }
            }
            let rhsString: String
            switch other {
            case let .title(title, _):
                rhsString = title
            case let .personName(first, last, _, _):
                switch ordering {
                case .firstLast:
                    if first.isEmpty {
                        rhsString = last
                    } else {
                        rhsString = first + last
                    }
                case .lastFirst:
                    if last.isEmpty {
                        rhsString = first
                    } else {
                        rhsString = last + first
                    }
                }
            }
            return lhsString.caseInsensitiveCompare(rhsString)
        }
    }
}
