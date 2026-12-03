import Foundation
import Postbox

// The "Fix Invisible Name" sanitizer. It lives in TelegramCore so every way of naming a peer
// (`EnginePeer.displayTitle` / `compactDisplayTitle` in LocalizedPeerData, `Peer.debugDisplayTitle`
// here, and plain-text signatures) applies one rule. Gated on `PatchgramRuntime.fixInvisibleName`.

// Characters that draw nothing but are not spaces, and so have no legitimate role in a display name
// while corrupting CoreText layout when a name is built from them (a name of SOFT HYPHENs made the
// name jump to the top-left corner).
//
// These are the ones no category covers: fillers and blanks that Unicode classes as letters or
// symbols because of where they came from, not because of what they draw. The format and control
// characters — bidi overrides, joiners, the invisible math operators, tag characters, and whatever
// a future Unicode adds to that class — are answered by `CharacterSet.controlCharacters` below,
// which is the whole of categories Cc and Cf and therefore does not need enumerating.
//
// ZWNJ/ZWJ (0x200C/0x200D) are format characters and are deliberately put back: they are meaningful
// in emoji sequences and in several scripts. VARIATION SELECTOR-16 (0xFE0F) is not a format
// character at all and is likewise left alone — it is what makes an emoji an emoji.
private let patchgramStrippedNameScalars: Set<UInt32> = [
    0x034F,                                     // COMBINING GRAPHEME JOINER
    0x115F, 0x1160,                             // HANGUL CHOSEONG / JUNGSEONG FILLER
    0x17B4, 0x17B5,                             // KHMER INHERENT VOWELS (invisible)
    0x180E,                                     // MONGOLIAN VOWEL SEPARATOR
    0x2028, 0x2029,                             // line / paragraph separators
    0x2800,                                     // BRAILLE PATTERN BLANK
    0x3164,                                     // HANGUL FILLER
    0xFFA0,                                     // HALFWIDTH HANGUL FILLER
    0xFE00, 0xFE01, 0xFE02, 0xFE03,             // variation selectors 1-14; 0xFE0F is kept, it
    0xFE04, 0xFE05, 0xFE06, 0xFE07,             // carries emoji presentation
    0xFE08, 0xFE09, 0xFE0A, 0xFE0B,
    0xFE0C, 0xFE0D, 0xFE0E
]

/// Scalars kept even though the rule below would drop them.
private let patchgramPreservedNameScalars: Set<UInt32> = [
    0x200C,                                     // ZERO WIDTH NON-JOINER
    0x200D                                      // ZERO WIDTH JOINER
]

private func patchgramIsStrippedNameScalar(_ scalar: Unicode.Scalar) -> Bool {
    if patchgramPreservedNameScalars.contains(scalar.value) {
        return false
    }
    if patchgramStrippedNameScalars.contains(scalar.value) {
        return true
    }
    // Reserved default-ignorable scalars (such as U+FFF4) have category Cn, not Cc/Cf,
    // but still render invisibly. Keep assigned selectors and joiners unchanged.
    if scalar.properties.generalCategory == .unassigned && scalar.properties.isDefaultIgnorableCodePoint {
        return true
    }
    // Categories Cc and Cf in one membership test. Enumerating them by hand is what let a name
    // through whenever it used an invisible character nobody had thought to list yet.
    return CharacterSet.controlCharacters.contains(scalar)
}

public func patchgramSanitizedDisplayName(_ string: String) -> String {
    // Gated behind the "Fix Invisible Name" toggle (Appearance). When off, names render raw.
    if !PatchgramRuntime.fixInvisibleName {
        return string
    }
    var needsSanitizing = false
    for scalar in string.unicodeScalars {
        if patchgramIsStrippedNameScalar(scalar) {
            needsSanitizing = true
            break
        }
    }
    if !needsSanitizing {
        return string
    }
    var scalars = String.UnicodeScalarView()
    for scalar in string.unicodeScalars {
        if !patchgramIsStrippedNameScalar(scalar) {
            scalars.append(scalar)
        }
    }
    return String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
}

// Fallback for a peer whose name was made entirely of invisible characters (so it sanitizes to
// empty). Shows the phone number, then the @username, then a literal "invisible name" — so such a
// peer is never rendered blank or as "Deleted Account". Only reached when "Fix Invisible Name" is on
// (otherwise the raw name is non-empty and this is never invoked). The number is shown as raw
// "+digits": this module cannot depend on PhoneNumberFormat (it would create a dependency cycle
// through AccountContext), and a plain number is fine for a fallback label.
//
// Every hiding switch applies here, and has to. A name is the one place a value cannot be covered
// by a spoiler — it is read out of the chat list, out of the title bar, out of everywhere at a
// glance — so a hidden phone or username must not become the name instead. Which switches apply
// depends on whose peer it is: this account answers to My Profile, everybody else to Other Profiles.
public func patchgramInvisibleNameFallback(peerId: Int64, username: String?, phone: String?) -> String {
    let isOwnAccount = PatchgramRuntime.isOwnAccount(peerId)
    let hidePhone: Bool
    let hideUsername: Bool
    if isOwnAccount {
        hidePhone = PatchgramRuntime.hidePhone || PatchgramRuntime.myProfileHidePhone
        hideUsername = PatchgramRuntime.myProfileHideUsernames
    } else {
        hidePhone = PatchgramRuntime.otherProfileHidePhone || PatchgramRuntime.otherProfileHidePhoneFull
        hideUsername = PatchgramRuntime.otherProfileHideUsernames || PatchgramRuntime.otherProfileHideUsernamesFull
    }

    if !hidePhone, let phone = phone, !phone.isEmpty {
        return phone.hasPrefix("+") ? phone : "+\(phone)"
    }
    if !hideUsername, let username = username, !username.isEmpty {
        return "@\(username)"
    }
    return "invisible name"
}

// Sanitizes a group/channel title; if it was entirely invisible characters, falls back to the
// @username (channels) or the literal "invisible name". Genuinely empty titles stay empty.
public func patchgramSanitizedTitleOrFallback(_ title: String, username: String?) -> String {
    let sanitized = patchgramSanitizedDisplayName(title)
    if !sanitized.isEmpty {
        return sanitized
    }
    if !title.isEmpty {
        if let username = username, !username.isEmpty {
            return "@\(username)"
        }
        return "invisible name"
    }
    return sanitized
}

// A name the server hands over as plain text rather than as a peer: the hidden sender of a
// forward, a post's author signature, an imported message's author. Same rule as a title: if it
// was nothing but invisible characters it reads "invisible name" rather than drawing blank.
public func patchgramSanitizedSignature(_ signature: String) -> String {
    return patchgramSanitizedTitleOrFallback(signature, username: nil)
}

// The display name of a raw Postbox peer, sanitized the same way `EnginePeer.displayTitle` is.
// `Peer.debugDisplayTitle` answers with this, so the many surfaces that draw it (reply panels,
// reply quotes, notifications) follow "Fix Invisible Name" too.
func patchgramSanitizedPeerTitle(_ peer: Peer) -> String {
    switch peer {
    case let user as TelegramUser:
        let rawFirstName = user.firstName ?? ""
        let rawLastName = user.lastName ?? ""
        let firstName = patchgramSanitizedDisplayName(rawFirstName)
        let lastName = patchgramSanitizedDisplayName(rawLastName)
        if !firstName.isEmpty {
            if !lastName.isEmpty {
                return "\(firstName) \(lastName)"
            }
            return firstName
        } else if !lastName.isEmpty {
            return lastName
        } else if !rawFirstName.isEmpty || !rawLastName.isEmpty {
            return patchgramInvisibleNameFallback(peerId: user.id.id._internalGetInt64Value(), username: user.addressName, phone: user.phone)
        } else if let phone = user.phone, !phone.isEmpty {
            return phone
        } else {
            return ""
        }
    case let group as TelegramGroup:
        return patchgramSanitizedTitleOrFallback(group.title, username: nil)
    case let channel as TelegramChannel:
        return patchgramSanitizedTitleOrFallback(channel.title, username: channel.addressName)
    case let community as TelegramCommunity:
        return community.title
    default:
        return ""
    }
}
