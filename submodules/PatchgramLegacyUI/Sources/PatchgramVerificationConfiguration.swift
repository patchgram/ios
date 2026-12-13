import Foundation
import TelegramCore

public enum PatchgramVerificationConfiguration {
    private static let learnMoreURLDefaultsKey = "patchgram.learnMoreURL"
    private static let supporterDescriptionDefaultsKey = "patchgram.supporterDescription"
    private static let maxSupporterDescriptionLength = 512

    /// Opaque public badges use v2. Purchases, signed owner editing and device
    /// registration retain their v1 paths on the same API origin.
    /// Every path below is derived from the API origin, which comes from the build configuration's
    /// "patchgram" object (`PatchgramBuildConfiguration`).
    public static let apiBaseURLString = PatchgramBuildConfiguration.apiOrigin
    public static let publicFeedURLString = apiBaseURLString + PatchgramConst.API.feedSnapshotSuffix

    public static let snapshotURLString: String = apiBaseURLString + PatchgramConst.API.snapshotSuffix

    public static var changesURLString: String {
        let snapshotSuffix = "/snapshot"
        guard self.snapshotURLString.hasSuffix(snapshotSuffix) else {
            return ""
        }
        return String(self.snapshotURLString.dropLast(snapshotSuffix.count)) + "/changes"
    }

    public static var badgeURLString: String {
        let snapshotSuffix = "/snapshot"
        guard self.snapshotURLString.hasSuffix(snapshotSuffix) else {
            return ""
        }
        return String(self.snapshotURLString.dropLast(snapshotSuffix.count)) + "/badge"
    }

    // Device registration is shared with settings profiles. Keep the legacy endpoint for compatibility.
    public static var crashDevicesURLString: String {
        let suffix = PatchgramConst.API.verificationSuffix
        guard self.snapshotURLString.hasSuffix(suffix) else {
            return ""
        }
        return String(self.snapshotURLString.dropLast(suffix.count)) + PatchgramConst.API.crashDevicesSuffix
    }

    // Shared settings profiles (POST and GET <code> under the profiles route). Same /v1 base as the
    // rest, so one host change moves every endpoint at once.
    public static var profilesURLString: String {
        let suffix = PatchgramConst.API.verificationSuffix
        guard self.snapshotURLString.hasSuffix(suffix) else {
            return ""
        }
        return String(self.snapshotURLString.dropLast(suffix.count)) + PatchgramConst.API.settingsProfilesSuffix
    }

    // WS-proxy Cloudflare domains served by the backend. Derived from the same /v1 API base as the
    // verification endpoints so a single host change updates both.
    public static var proxyDomainsURLString: String {
        let verificationsSuffix = PatchgramConst.API.verificationSuffix
        guard self.snapshotURLString.hasSuffix(verificationsSuffix) else {
            return ""
        }
        return String(self.snapshotURLString.dropLast(verificationsSuffix.count)) + PatchgramConst.API.proxyDomainsSuffix
    }

    // The "Show example usage" links, edited on the admin panel.
    public static var usageExamplesURLString: String {
        let suffix = PatchgramConst.API.verificationSuffix
        guard self.snapshotURLString.hasSuffix(suffix) else { return "" }
        return String(self.snapshotURLString.dropLast(suffix.count)) + PatchgramConst.API.usageExamplesSuffix
    }

    public static var premiumPlansURLString: String {
        let suffix = PatchgramConst.API.verificationSuffix
        guard self.snapshotURLString.hasSuffix(suffix) else { return "" }
        return String(self.snapshotURLString.dropLast(suffix.count)) + PatchgramConst.API.premiumPlansSuffix
    }

    public static var premiumChallengesURLString: String {
        let suffix = PatchgramConst.API.verificationSuffix
        guard self.snapshotURLString.hasSuffix(suffix) else { return "" }
        return String(self.snapshotURLString.dropLast(suffix.count)) + PatchgramConst.API.challengesSuffix
    }

    public static var premiumManifestURLString: String {
        let suffix = PatchgramConst.API.verificationSuffix
        guard self.snapshotURLString.hasSuffix(suffix) else { return "" }
        return String(self.snapshotURLString.dropLast(suffix.count)) + PatchgramConst.API.manifestSuffix
    }

    // Bare "does this account have Premium" check, used only to decide whether the
    // Patchgram settings screen shows its Premium row. Unsigned on purpose: it grants
    // nothing, and the device has no session yet at the point it needs the answer.
    public static func premiumEntitlementURLString(telegramId: Int64) -> String {
        let suffix = PatchgramConst.API.verificationSuffix
        guard self.snapshotURLString.hasSuffix(suffix) else { return "" }
        return String(self.snapshotURLString.dropLast(suffix.count)) + PatchgramConst.API.entitlementPrefix + String(telegramId)
    }

    // Registration-date lookups are billed per request upstream, so they travel over
    // the same encrypted, device-signed Premium envelope as the device endpoints
    // rather than as a plain GET behind the (client-side, extractable) API key.
    // The badge owner's own editor. Behind the same device-signed envelope as the endpoints
    // above, but not behind a subscription: arranging your own badges is not a paid feature.
    public static var premiumBadgesURLString: String {
        let suffix = PatchgramConst.API.verificationSuffix
        guard self.snapshotURLString.hasSuffix(suffix) else { return "" }
        return String(self.snapshotURLString.dropLast(suffix.count)) + PatchgramConst.API.premiumBadgesSuffix
    }

    // Where the owner keeps their Redo gifts on their profile. Device-signed like the badge editor,
    // and like it not behind a subscription.
    public static var premiumRedoLayoutURLString: String {
        let suffix = PatchgramConst.API.verificationSuffix
        guard self.snapshotURLString.hasSuffix(suffix) else { return "" }
        return String(self.snapshotURLString.dropLast(suffix.count)) + PatchgramConst.API.redoLayoutSuffix
    }

    public static var premiumRegistrationURLString: String {
        let suffix = PatchgramConst.API.verificationSuffix
        guard self.snapshotURLString.hasSuffix(suffix) else { return "" }
        return String(self.snapshotURLString.dropLast(suffix.count)) + PatchgramConst.API.registrationSuffix
    }

    public static func premiumChallengeURLString(_ challengeId: String) -> String {
        return self.premiumChallengesURLString + "/" + challengeId
    }

    public static func premiumChallengePollURLString(_ challengeId: String) -> String {
        return self.premiumChallengesURLString + "/" + challengeId + "/poll"
    }

    public static var premiumSessionsURLString: String {
        let suffix = PatchgramConst.API.verificationSuffix
        guard self.snapshotURLString.hasSuffix(suffix) else { return "" }
        return String(self.snapshotURLString.dropLast(suffix.count)) + PatchgramConst.API.sessionsSuffix
    }

    public static func premiumSessionRefreshURLString(_ sessionId: String) -> String {
        return self.premiumSessionsURLString + "/" + sessionId + "/refresh"
    }

    public static func premiumSessionRevokeURLString(_ sessionId: String) -> String {
        return self.premiumSessionsURLString + "/" + sessionId + "/revoke"
    }

    // Redeeming an App Store purchase. Unsigned, unlike the endpoints above: a first-time buyer has
    // no device session yet — one cannot exist before the subscription does — so there is no key to
    // sign with. Apple's signature over the transaction is what authenticates the call, and the
    // server binds it to an account only after its owner confirms in the bot.
    public static var premiumAppStoreRedeemURLString: String {
        let suffix = PatchgramConst.API.verificationSuffix
        guard self.snapshotURLString.hasSuffix(suffix) else { return "" }
        return String(self.snapshotURLString.dropLast(suffix.count)) + PatchgramConst.API.appStoreRedeemSuffix
    }

    public static func premiumAppStoreClaimURLString(_ claimId: String) -> String {
        let suffix = PatchgramConst.API.verificationSuffix
        guard self.snapshotURLString.hasSuffix(suffix) else { return "" }
        return String(self.snapshotURLString.dropLast(suffix.count)) + PatchgramConst.API.appStoreClaimsPrefix + claimId
    }

    // Keep this in sync with the API client key configured in the backend.
    // This is a public anti-scraping marker, not a secret or an auth token.
    public static let apiClientKey: String = PatchgramConst.API.clientKey
    public static let apiClientKeyHeaderName: String = "X-Patchgram-Key"

    // The app and extensions must use the identical pinned trust anchor.
    public static var premiumManifestRootPublicKey: String {
        return PatchgramPremiumTrust.rootPublicKey.base64EncodedString()
    }

    public static var apiRequestHeaders: [String: String]? {
        let key = self.apiClientKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return nil
        }
        return [self.apiClientKeyHeaderName: key]
    }

    // Keep this in sync with the bot username your backend runs.
    public static let botUsername: String = "patchgrambot"

    // Where "Contact support" leads. A chat with people, never the bot: the bot also sells, and a
    // support link must not double as a way to buy outside the App Store.
    public static let supportURL: String = "https://t.me/patchgramsupport"


    // IDs listed here are merged with the backend snapshot. This is useful for
    // development and for badges that should remain controlled by the source.
    public static let sourceVerifiedUserIds: Set<Int64> = []

    public static var validSourceVerifiedUserIds: Set<Int64> {
        return self.sourceVerifiedUserIds.filter { $0 > 0 && $0 <= 9_007_199_254_740_991 }
    }

    public static var profileDescription: String {
        return patchgramLocalized("supported the development of Patchgram and received a unique badge.")
    }
    public static var developerDescriptionSuffix: String {
        return patchgramLocalized("is a member of the Patchgram development team.")
    }
    public static var learnMoreTitle: String {
        return patchgramLocalized("Learn More")
    }

    public static var supporterDescription: String {
        if let value = UserDefaults.standard.string(forKey: self.supporterDescriptionDefaultsKey), self.isValidSupporterDescription(value) {
            return value
        }
        return self.profileDescription
    }

    public static func updateSupporterDescription(_ value: String) {
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard self.isValidSupporterDescription(trimmedValue) else {
            return
        }
        UserDefaults.standard.set(trimmedValue, forKey: self.supporterDescriptionDefaultsKey)
    }

    private static func isValidSupporterDescription(_ value: String) -> Bool {
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmedValue.isEmpty && trimmedValue.count <= self.maxSupporterDescriptionLength && trimmedValue == value
    }

    public static var learnMoreURL: String {
        if let value = UserDefaults.standard.string(forKey: self.learnMoreURLDefaultsKey), self.isValidLearnMoreURL(value) {
            return self.currentBotURL(value)
        }
        return self.defaultLearnMoreURL
    }

    public static func updateLearnMoreURL(_ value: String) {
        guard self.isValidLearnMoreURL(value) else {
            return
        }
        UserDefaults.standard.set(value, forKey: self.learnMoreURLDefaultsKey)
    }

    private static func isValidLearnMoreURL(_ value: String) -> Bool {
        guard let url = URL(string: value), url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else {
            return false
        }
        return (host == "t.me" || host == "telegram.me") && url.path.split(separator: "/").isEmpty == false
    }

    /// Preserve activation/profile payloads when opening links cached before the bot rename.
    public static func currentBotURL(_ value: String) -> String {
        guard var url = URLComponents(string: value) else { return value }
        let scheme = url.scheme?.lowercased()
        let host = url.host?.lowercased()
        if scheme == "https", host == "t.me" || host == "telegram.me",
           url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased() == "patchgrambot" {
            url.path = "/" + self.botUsername
        } else if scheme == "tg", host == "resolve", var items = url.queryItems,
                  let index = items.firstIndex(where: { $0.name == "domain" && $0.value?.lowercased() == "patchgrambot" }) {
            items[index].value = self.botUsername
            url.queryItems = items
        } else {
            return value
        }
        return url.string ?? value
    }

    private static var defaultLearnMoreURL: String {
        return "https://t.me/\(self.botUsername)?start=verification"
    }
}
