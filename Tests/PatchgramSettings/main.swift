import Foundation
let decoder = JSONDecoder()
let encoder = JSONEncoder()
let keys = ["disablePaidVisualsPremium", "disablePaidVisualsBusiness", "disablePaidVisualsStars", "disablePaidVisualsGifts", "disablePaidVisualsRating", "hideCustomVerification"]
for mask in Int32(0)..<64 {
    for enabled in [false, true] {
        var settings = PatchgramSettings.defaultSettings.withUpdatedPaidVisualsSelection(mask)
        settings.disableAllPaidVisuals = enabled
        settings.normalizePaidVisuals()
        let restored = try decoder.decode(PatchgramSettings.self, from: encoder.encode(settings))
        precondition(restored.paidVisualsSelection == mask)
        precondition(restored.disableAllPaidVisuals == (enabled && mask != 0))
        var off = restored
        off.disableAllPaidVisuals = false
        precondition(off.paidVisualsSelection == mask)
        let cleared = restored.withUpdatedPaidVisualsSelection(0)
        precondition(!cleared.disableAllPaidVisuals && cleared.paidVisualsSelection == 0)
        let reselected = cleared.withUpdatedPaidVisualsSelection(1)
        precondition(!reselected.disableAllPaidVisuals && reselected.paidVisualsSelection == 1)
    }
    var legacy = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($0.element, mask & (1 << $0.offset) != 0) })
    legacy["hideAIButtons"] = true
    let restored = try decoder.decode(PatchgramSettings.self, from: JSONSerialization.data(withJSONObject: legacy))
    precondition(restored.paidVisualsSelection == mask)
    precondition(restored.disableAllPaidVisuals == (mask != 0))
    precondition(!restored.hideAIButtons)
}
print("PASS: all 64 selections, both master states, Codable round trips, last deselection, reselection while off, legacy migration, retired AI")

for mask in Int32(0)..<64 {
    var settings = PatchgramSettings.defaultSettings.withUpdatedPaidVisualsSelection(mask)
    for enabled in [false, true] {
        settings.disableAllPaidVisuals = enabled
        settings.normalizePaidVisuals()
        let payload = PatchgramProfilePayload.capture(from: settings).shareable()
        precondition(payload.value(forKey: "hideAIButtons") == nil)
        let restored = payload.sanitizedForImport().applied(to: .defaultSettings)
        precondition(restored.paidVisualsSelection == mask)
        precondition(restored.disableAllPaidVisuals == settings.disableAllPaidVisuals)
    }
    let legacy = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($0.element, mask & (1 << $0.offset) != 0) })
    let payload = try decoder.decode(PatchgramProfilePayload.self, from: JSONSerialization.data(withJSONObject: ["bools": legacy]))
    let restored = payload.sanitizedForImport().applied(to: .defaultSettings)
    precondition(restored.paidVisualsSelection == mask)
    precondition(restored.disableAllPaidVisuals == (mask != 0))
}
print("PASS: profile capture/import round trips and legacy profile migration for all selections")

precondition(!PatchgramSettings.defaultSettings.addCaptionForSticker)
let emptySettings = try decoder.decode(PatchgramSettings.self, from: Data("{}".utf8))
precondition(!emptySettings.addCaptionForSticker)
for enabled in [false, true] {
    var settings = PatchgramSettings.defaultSettings
    settings.addCaptionForSticker = enabled
    let restored = try decoder.decode(PatchgramSettings.self, from: encoder.encode(settings))
    precondition(restored.addCaptionForSticker == enabled)
    let payload = PatchgramProfilePayload.capture(from: settings).shareable()
    precondition(payload.sanitizedForImport().applied(to: .defaultSettings).addCaptionForSticker == enabled)
    let oldProfile = try decoder.decode(PatchgramProfilePayload.self, from: Data("{\"bools\":{\"stickerTimestamp\":true}}".utf8))
    precondition(oldProfile.applied(to: settings).addCaptionForSticker == enabled)
}
print("PASS: sticker captions default off, persistence, profile round trips, old profiles preserve the current choice")

// Appearance is additive to v1: both old decoders and old saved profiles keep working.
var appearance = PatchgramProfileAppearance(
    theme: .init(builtin: 2), nightTheme: .init(builtin: 1), preferredBaseThemes: ["123": 0],
    accents: [.init(themeIndex: "123", index: 10, baseColor: 0, color: 0x112233, bubbleColors: [0x445566])],
    wallpapers: [.init(themeIndex: "123", wallpaper: .init(kind: "gradient", colors: [0xabcdef, 0x123456], blur: false, motion: true))],
    useSystemFont: false, fontSize: 4, listsFontSize: 2, bubbleRadius: 16, auxiliaryBubbleRadius: 8,
    mergeBubbleCorners: false, largeEmoji: true, reduceMotion: true,
    nightMode: .init(mode: "time", force: false, fromSeconds: 72000, toSeconds: 28800)
)
precondition(appearance.isValid)
var preferences = PatchgramSettings.defaultSettings
preferences.lowercaseInterface = true
preferences.menuLanguageAutomatic = false
preferences.nftPurchaseDatePrices = true
var appearancePayload = PatchgramProfilePayload.capture(from: preferences)
appearancePayload.appearance = appearance
appearancePayload.localAppearance = Data("device-only photo reference".utf8)
let sharedAppearance = appearancePayload.shareable()
precondition(sharedAppearance.localAppearance == nil)
precondition(sharedAppearance.appearance == appearance)
let appearanceJSON = try JSONEncoder().encode(sharedAppearance)
let reimported = try JSONDecoder().decode(PatchgramProfilePayload.self, from: appearanceJSON).sanitizedForImport()
precondition(reimported.appearance == appearance)
let restoredSettings = reimported.applied(to: .defaultSettings)
precondition(restoredSettings.lowercaseInterface && restoredSettings.nftPurchaseDatePrices && !restoredSettings.menuLanguageAutomatic)
let legacyDecoded = try JSONDecoder().decode(LegacyProfilePayload.self, from: appearanceJSON)
precondition(legacyDecoded.bools == sharedAppearance.bools)
precondition(legacyDecoded.applied(to: .defaultSettings).lowercaseInterface)
let oldPayload = try JSONDecoder().decode(PatchgramProfilePayload.self, from: JSONEncoder().encode(legacyDecoded))
precondition(oldPayload.appearance == nil && oldPayload.localAppearance == nil)
precondition(appearancePayload.sanitizedForImport().localAppearance == nil)
var invalid = sharedAppearance
invalid.appearance?.fontSize = 999
precondition(invalid.sanitizedForImport().appearance == nil)
let malformed = try JSONDecoder().decode(PatchgramProfilePayload.self, from: Data(#"{"version":1,"bools":{"lowercaseInterface":true},"appearance":{"version":900}}"#.utf8))
precondition(malformed.appearance == nil && malformed.bools["lowercaseInterface"] == true)
var unsupported = sharedAppearance
unsupported.appearance?.version = 2
precondition(unsupported.sanitizedForImport().appearance == nil)
precondition(PatchgramProfilePayload(appearance: appearance).isEmpty == false)
precondition(PatchgramProfilePayload(appearance: appearance).count == 1)
print("PASS: Appearance and lowercase round trips, actual pre-fix v1 decoder, missing/newer/malformed Appearance, local data never shared")

// Postbox cannot enumerate dictionary keys. Persist the local account map as one JSON string.
var moneySettings = PatchgramSettings.defaultSettings
moneySettings.moneyAppearanceByAccount = [
    "101": PatchgramMoneyAppearance(enabled: true, gift: StarGift.UniqueGift(id: 12, title: "Gift")),
    "102": PatchgramMoneyAppearance(enabled: false)
]
let moneyEncoded = try encoder.encode(moneySettings)
let moneyObject = try JSONSerialization.jsonObject(with: moneyEncoded) as! [String: Any]
precondition(moneyObject["moneyAppearanceByAccount"] == nil)
precondition(moneyObject["moneyAppearanceByAccountJson"] is String)
let moneyRestored = try decoder.decode(PatchgramSettings.self, from: moneyEncoded)
precondition(moneyRestored.moneyAppearanceByAccount == moneySettings.moneyAppearanceByAccount)
var languageChanged = moneyRestored
languageChanged.menuLanguageAutomatic = false
let languageRestored = try decoder.decode(PatchgramSettings.self, from: encoder.encode(languageChanged))
precondition(languageRestored.moneyAppearanceByAccount == moneySettings.moneyAppearanceByAccount)
let unsafeOldMoney = try decoder.decode(PatchgramSettings.self, from: Data(#"{"moneyAppearanceByAccount":{"101":{"enabled":true}},"hideMoneyNotifications":true}"#.utf8))
precondition(unsafeOldMoney.moneyAppearanceByAccount.isEmpty && unsafeOldMoney.hideMoneyNotifications)
let damagedMoney = try decoder.decode(PatchgramSettings.self, from: Data(#"{"moneyAppearanceByAccountJson":"broken","hideMoneyNotifications":true}"#.utf8))
precondition(damagedMoney.moneyAppearanceByAccount.isEmpty && damagedMoney.hideMoneyNotifications)
let moneyProfileObject = try JSONSerialization.jsonObject(with: encoder.encode(PatchgramProfilePayload.capture(from: moneySettings).shareable())) as! [String: Any]
precondition(!String(describing: moneyProfileObject).contains("moneyAppearanceByAccount"))
print("PASS: local Money scalar persistence, independent accounts, language writes, unsafe build 43 recovery, malformed data recovery, profile exclusion")

let postboxEncodedMoney = try AdaptedPostboxEncoder().encode(languageChanged)
let postboxRestoredMoney = try AdaptedPostboxDecoder().decode(PatchgramSettings.self, from: postboxEncodedMoney)
precondition(postboxRestoredMoney.moneyAppearanceByAccount == moneySettings.moneyAppearanceByAccount)
precondition(!postboxRestoredMoney.menuLanguageAutomatic)
let unsafePostboxEncoder = PostboxEncoder()
unsafePostboxEncoder.encode(["101": PatchgramMoneyAppearance(enabled: true)], forKey: "moneyAppearanceByAccount")
unsafePostboxEncoder.encodeBool(true, forKey: "hideMoneyNotifications")
let recoveredPostbox = try AdaptedPostboxDecoder().decode(PatchgramSettings.self, from: unsafePostboxEncoder.makeData())
precondition(recoveredPostbox.moneyAppearanceByAccount.isEmpty && recoveredPostbox.hideMoneyNotifications)
print("PASS: actual Postbox settings round trip and unsafe persisted build 43 dictionary recovery")

let firstMoneyGift = StarGift.UniqueGift(id: 12, title: "First")
let secondMoneyGift = StarGift.UniqueGift(id: 13, title: "Second")
let manualMoney = PatchgramMoneyAppearance(enabled: true, gift: firstMoneyGift)
precondition(manualMoney.selecting(firstMoneyGift).enabled && manualMoney.selecting(firstMoneyGift).gift == nil)
precondition(manualMoney.selecting(secondMoneyGift).gift == secondMoneyGift)
var syncedMoney = manualMoney
syncedMoney.syncWithGiftStatus = true
precondition(syncedMoney.resolvedGift(statusGiftId: 13, ownedGifts: [firstMoneyGift, secondMoneyGift]) == secondMoneyGift)
precondition(syncedMoney.resolvedGift(statusGiftId: 12, ownedGifts: [firstMoneyGift, secondMoneyGift]) == firstMoneyGift)
precondition(syncedMoney.resolvedGift(statusGiftId: nil, ownedGifts: [firstMoneyGift, secondMoneyGift]) == nil)
precondition(syncedMoney.resolvedGift(statusGiftId: 13, ownedGifts: [firstMoneyGift]) == nil)
syncedMoney.enabled = false
precondition(syncedMoney.resolvedGift(statusGiftId: 13, ownedGifts: [secondMoneyGift]) == nil)
syncedMoney.enabled = true
syncedMoney.syncWithGiftStatus = false
precondition(syncedMoney.resolvedGift(statusGiftId: 13, ownedGifts: [secondMoneyGift]) == firstMoneyGift)
let oldMoneyAppearance = try decoder.decode(PatchgramMoneyAppearance.self, from: Data(#"{"enabled":true,"gift":{"id":12,"title":"First"}}"#.utf8))
precondition(oldMoneyAppearance.gift == firstMoneyGift && !oldMoneyAppearance.syncWithGiftStatus)
var syncSettings = PatchgramSettings.defaultSettings
syncedMoney.syncWithGiftStatus = true
syncSettings.moneyAppearanceByAccount["101"] = syncedMoney
let syncRoundTrip = try AdaptedPostboxDecoder().decode(PatchgramSettings.self, from: AdaptedPostboxEncoder().encode(syncSettings))
precondition(syncRoundTrip.moneyAppearanceByAccount["101"] == syncedMoney)
print("PASS: repeat selection resets, status following, missing/unowned status fallback, manual restoration, old appearance migration, Postbox sync persistence")

let permanentGiftStatus = PeerEmojiStatus(content: .starGift(13, 0, "Second", "Second-1", 0, 0, 0, 0, 0), expirationDate: nil)
precondition(WalletGiftStatus.giftId(status: permanentGiftStatus, timestamp: 100) == 13)
var temporaryGiftStatus = permanentGiftStatus
temporaryGiftStatus.expirationDate = 101
precondition(WalletGiftStatus.giftId(status: temporaryGiftStatus, timestamp: 100) == 13)
precondition(WalletGiftStatus.giftId(status: temporaryGiftStatus, timestamp: 101) == nil)
precondition(WalletGiftStatus.giftId(status: temporaryGiftStatus, timestamp: 102) == nil)
precondition(WalletGiftStatus.giftId(status: PeerEmojiStatus(content: .emoji(13), expirationDate: nil), timestamp: 100) == nil)
precondition(WalletGiftStatus.giftId(status: nil, timestamp: 100) == nil)
print("PASS: production status resolver, permanent/temporary gifts, exact expiration boundary, ordinary emoji and empty status")

precondition(oldMoneyAppearance.balancePrecision == .hundredths)
for precision in PatchgramMoneyBalancePrecision.allCases {
    var appearance = manualMoney
    appearance.balancePrecision = precision
    precondition(appearance.selecting(firstMoneyGift).balancePrecision == precision)
    precondition(appearance.selecting(secondMoneyGift).balancePrecision == precision)
    precondition(appearance.clearingGift().balancePrecision == precision)
    precondition(!appearance.clearingGift().enabled)
    appearance.syncWithGiftStatus = true
    precondition(appearance.clearingGift().enabled && appearance.clearingGift().syncWithGiftStatus)
    var settings = PatchgramSettings.defaultSettings
    settings.moneyAppearanceByAccount["101"] = appearance
    let restored = try AdaptedPostboxDecoder().decode(PatchgramSettings.self, from: AdaptedPostboxEncoder().encode(settings))
    precondition(restored.moneyAppearanceByAccount["101"]?.balancePrecision == precision)
}
precondition(PatchgramMoneyBalancePrecision.disabled.decimalPlaces == nil)
precondition(PatchgramMoneyBalancePrecision.tenths.decimalPlaces == 1)
precondition(PatchgramMoneyBalancePrecision.hundredths.decimalPlaces == 2)
let futurePrecision = try decoder.decode(PatchgramMoneyAppearance.self, from: Data(#"{"enabled":false,"balancePrecision":99}"#.utf8))
precondition(futurePrecision.balancePrecision == .hundredths)
print("PASS: local balance precision, all modes, selection/removal preservation, legacy/future defaults, actual Postbox persistence")

// Remembered playback is a local opt-in; older settings must not enable it.
let legacyPlaybackSettings = try decoder.decode(PatchgramSettings.self, from: Data("{}".utf8))
for settings in [PatchgramSettings.defaultSettings, legacyPlaybackSettings] {
    let json = try JSONSerialization.jsonObject(with: encoder.encode(settings)) as! [String: Any]
    precondition(json["rememberVoicePlayback"] as? Bool == false)
}
for enabled in [false, true] {
    let settings = try decoder.decode(PatchgramSettings.self, from: JSONSerialization.data(withJSONObject: ["rememberVoicePlayback": enabled]))
    precondition(settings.rememberVoicePlayback == enabled)
    precondition(PatchgramSettings.defaultSettings.withUpdatedRememberVoicePlayback(enabled) == settings)
    precondition(settings.withUpdatedRoundVideoHD(true).rememberVoicePlayback == enabled)
    let jsonRestored = try decoder.decode(PatchgramSettings.self, from: encoder.encode(settings))
    let postboxRestored = try AdaptedPostboxDecoder().decode(PatchgramSettings.self, from: AdaptedPostboxEncoder().encode(settings))
    for restored in [jsonRestored, postboxRestored] {
        let json = try JSONSerialization.jsonObject(with: encoder.encode(restored)) as! [String: Any]
        precondition(json["rememberVoicePlayback"] as? Bool == enabled)
        precondition((restored == PatchgramSettings.defaultSettings) == !enabled)
    }
    let profile = PatchgramProfilePayload.capture(from: settings).shareable()
    precondition(profile.value(forKey: "rememberVoicePlayback") == nil)
    let imported = profile.sanitizedForImport().applied(to: settings)
    let importedJSON = try JSONSerialization.jsonObject(with: encoder.encode(imported)) as! [String: Any]
    precondition(importedJSON["rememberVoicePlayback"] as? Bool == enabled)
}
print("PASS: remembered playback defaults off, JSON/Postbox persistence, equality, and device-only profile isolation")

// Portable profile settings: account-local independent Money values only, with safe protection.
var profileSource = PatchgramSettings.defaultSettings
profileSource.hideNotificationAccountName = true
profileSource.voiceAutoTuneEnabled = true
profileSource.voiceAutoTuneKey = 11
profileSource.callAutoTuneStrength = 45
profileSource.moneyAppearanceByAccount["101"] = PatchgramMoneyAppearance(enabled: true, gift: firstMoneyGift, syncWithGiftStatus: true, balancePrecision: .tenths, showAllBalanceButton: true)
profileSource.moneyAppearanceByAccount["102"] = PatchgramMoneyAppearance(balancePrecision: .disabled)
let portableProfile = PatchgramProfilePayload.capture(from: profileSource, accountId: 101).shareable()
precondition(portableProfile.ints["moneyBalancePrecision"] == 1 && portableProfile.bools["moneyShowAllBalanceButton"] == true)
precondition(portableProfile.bools["hideNotificationAccountName"] == true)
precondition(portableProfile.ints["voiceAutoTuneKey"] == 11 && portableProfile.ints["callAutoTuneStrength"] == 45)
let portableJSON = String(data: try encoder.encode(portableProfile), encoding: .utf8)!
precondition(!portableJSON.contains("moneyAppearanceByAccount") && !portableJSON.contains("syncWithGiftStatus") && !portableJSON.contains("101") && !portableJSON.contains("102"))
var profileDestination = PatchgramSettings.defaultSettings
profileDestination.moneyAppearanceByAccount["201"] = PatchgramMoneyAppearance(enabled: true, gift: secondMoneyGift, syncWithGiftStatus: true, balancePrecision: .disabled)
profileDestination.moneyAppearanceByAccount["202"] = PatchgramMoneyAppearance(balancePrecision: .hundredths)
let originalOtherAccount = profileDestination.moneyAppearanceByAccount["202"]
let profileApplied = portableProfile.applied(to: profileDestination, accountId: 201)
precondition(profileApplied.moneyAppearanceByAccount["201"]?.balancePrecision == .tenths && profileApplied.moneyAppearanceByAccount["201"]?.showAllBalanceButton == true)
precondition(profileApplied.moneyAppearanceByAccount["201"]?.gift == secondMoneyGift && profileApplied.moneyAppearanceByAccount["201"]?.syncWithGiftStatus == true && profileApplied.moneyAppearanceByAccount["201"]?.enabled == true)
precondition(profileApplied.moneyAppearanceByAccount["202"] == originalOtherAccount)
precondition(portableProfile.changes(against: profileApplied, accountId: 201).isEmpty)
precondition(portableProfile.applied(to: profileDestination).moneyAppearanceByAccount == profileDestination.moneyAppearanceByAccount)
precondition(PatchgramProfilePayload.capture(from: profileSource).ints["moneyBalancePrecision"] == nil)
let protectionOffProfile = PatchgramProfilePayload(bools: ["walletSecretCaptureProtection": false])
precondition(protectionOffProfile.applied(to: .defaultSettings).walletSecretCaptureProtection)
precondition(!protectionOffProfile.applied(to: .defaultSettings, allowDisablingWalletSecretProtection: true).walletSecretCaptureProtection)
let oldNotificationProfile = PatchgramProfilePayload(bools: ["hideMentionNotifications": true])
precondition(oldNotificationProfile.applied(to: .defaultSettings).hideNotificationsEnabled)
let retainedNotificationProfile = PatchgramProfilePayload(bools: ["hideNotificationsEnabled": false, "hideMentionNotifications": true])
let retainedNotifications = retainedNotificationProfile.applied(to: .defaultSettings)
precondition(!retainedNotifications.hideNotificationsEnabled && retainedNotifications.hideMentionNotifications)
let emptyNotificationProfile = PatchgramProfilePayload(bools: ["hideNotificationsEnabled": true, "hideReactionNotifications": false, "hideMentionNotifications": false, "hideMoneyNotifications": false])
precondition(!emptyNotificationProfile.applied(to: .defaultSettings).hideNotificationsEnabled)
let sanitizedNewProfile = portableProfile.sanitizedForImport()
precondition(sanitizedNewProfile.ints["moneyBalancePrecision"] == 1 && sanitizedNewProfile.bools["walletSecretCaptureProtection"] == true)
print("PASS: portable profile Money account isolation, excluded gift identity/sync, account-label and Autotune persistence, wallet protection consent, hidden-notification legacy/retained/empty semantics")

// Legacy clients read only the three effective flags; new clients retain selections separately.
for mask: Int32 in 0 ... 7 {
    for enabled in [false, true] {
        var source = PatchgramSettings.defaultSettings.withUpdatedHiddenNotificationSelection(mask)
        source.hideNotificationsEnabled = enabled && mask != 0
        let shared = PatchgramProfilePayload.capture(from: source).shareable()
        precondition(shared.ints["hiddenNotificationSelection"] == mask)
        let keys = ["hideReactionNotifications", "hideMentionNotifications", "hideMoneyNotifications"]
        for (index, key) in keys.enumerated() {
            precondition(shared.bools[key] == (source.hideNotificationsEnabled && mask & (1 << index) != 0))
        }
        let restored = shared.sanitizedForImport().applied(to: .defaultSettings)
        precondition(restored.hiddenNotificationSelection == mask)
        precondition(restored.hideNotificationsEnabled == source.hideNotificationsEnabled)
        precondition(shared.changes(against: restored).isEmpty)
        let exportedAgain = try encoder.encode(shared.shareable())
        let exported = try encoder.encode(shared)
        let repeated = try decoder.decode(PatchgramProfilePayload.self, from: exportedAgain)
        precondition(repeated == shared)
        let legacy = try decoder.decode(LegacyProfilePayload.self, from: exported)
        for key in keys { precondition(legacy.bools[key] == shared.bools[key]) }
    }
}
let migratedRetainedProfile = retainedNotificationProfile.shareable()
precondition(migratedRetainedProfile.bools["hideMentionNotifications"] == false)
precondition(migratedRetainedProfile.ints["hiddenNotificationSelection"] == 2)
precondition(migratedRetainedProfile.applied(to: .defaultSettings).hideMentionNotifications)
print("PASS: all notification masks and master states, legacy effective flags, retained selection round trips, repeated export and migration")
var partialDestination = PatchgramSettings.defaultSettings.withUpdatedHiddenNotificationSelection(7)
partialDestination.hideNotificationsEnabled = true
let partialOff = retainedNotificationProfile.shareable()
precondition(partialOff.bools["hideReactionNotifications"] == nil && partialOff.bools["hideMoneyNotifications"] == nil)
let partialApplied = partialOff.applied(to: partialDestination)
precondition(!partialApplied.hideNotificationsEnabled && partialApplied.hiddenNotificationSelection == 7)
precondition(partialOff.changes(against: partialApplied).isEmpty)
let masterOnly = PatchgramProfilePayload(bools: ["hideNotificationsEnabled": false]).shareable()
precondition(masterOnly.ints["hiddenNotificationSelection"] == nil)
precondition(masterOnly.applied(to: partialDestination).hiddenNotificationSelection == 7)
let maskOnly = PatchgramProfilePayload(ints: ["hiddenNotificationSelection": 2]).shareable()
precondition(maskOnly.applied(to: .defaultSettings).hideNotificationsEnabled)
precondition(maskOnly.applied(to: .defaultSettings).hiddenNotificationSelection == 2)
print("PASS: partial profiles retain omitted category choices, master-only and mask-only payloads")
let oldEnabled = PatchgramProfilePayload(bools: ["hideReactionNotifications": true])
var oldDestination = PatchgramSettings.defaultSettings.withUpdatedHiddenNotificationSelection(1)
precondition(oldEnabled.changes(against: oldDestination).contains(where: { $0.field.key == "hideNotificationsEnabled" && $0.newValue == .bool(true) }))
oldDestination.hideNotificationsEnabled = true
let oldDisabled = PatchgramProfilePayload(bools: ["hideReactionNotifications": false])
precondition(oldDisabled.changes(against: oldDestination).contains(where: { $0.field.key == "hideNotificationsEnabled" && $0.newValue == .bool(false) }))
print("PASS: legacy notification imports preview implicit master changes")

// New send confirmations default off and survive both local and shared configs.
for mask in 0..<8 {
    let names = ["confirmBeforeSendingStickers", "confirmBeforeSendingGIFs", "confirmBeforeSendingVoiceAndRoundMessages"]
    let bools = Dictionary(uniqueKeysWithValues: names.enumerated().map { ($0.element, mask & (1 << $0.offset) != 0) })
    let settings = try decoder.decode(PatchgramSettings.self, from: JSONSerialization.data(withJSONObject: bools))
    let encoded = try JSONSerialization.jsonObject(with: encoder.encode(settings)) as! [String: Any]
    let payload = PatchgramProfilePayload.capture(from: settings).shareable()
    let imported = payload.sanitizedForImport().applied(to: .defaultSettings)
    let importedJSON = try JSONSerialization.jsonObject(with: encoder.encode(imported)) as! [String: Any]
    let defaults = try JSONSerialization.jsonObject(with: encoder.encode(emptySettings)) as! [String: Any]
    for name in names {
        precondition(encoded[name] as? Bool == bools[name], "local send confirmation lost: \(name)")
        precondition(importedJSON[name] as? Bool == bools[name], "shared send confirmation lost: \(name)")
        precondition(defaults[name] as? Bool == false, "legacy settings must default off")
    }
}
print("PASS: send confirmation defaults and all eight local/profile combinations")

for mask in 0..<8 {
    let names = ["confirmBeforeSendingStickers", "confirmBeforeSendingGIFs", "confirmBeforeSendingVoiceAndRoundMessages"]
    let values = Dictionary(uniqueKeysWithValues: names.enumerated().map { ($0.element, mask & (1 << $0.offset) != 0) })
    let destination = try decoder.decode(PatchgramSettings.self, from: JSONSerialization.data(withJSONObject: values))
    let olderProfile = try decoder.decode(PatchgramProfilePayload.self, from: Data("{\"version\":1,\"bools\":{\"voiceRecordingButton\":false}}".utf8))
    let imported = olderProfile.sanitizedForImport().applied(to: destination)
    let encoded = try JSONSerialization.jsonObject(with: encoder.encode(imported)) as! [String: Any]
    precondition(!imported.voiceRecordingButton)
    for name in names { precondition(encoded[name] as? Bool == values[name], "old profiles must preserve omitted confirmation choices") }
    let reset = try decoder.decode(PatchgramProfilePayload.self, from: JSONSerialization.data(withJSONObject: ["version": 1, "bools": Dictionary(uniqueKeysWithValues: names.map { ($0, false) })]))
    let resetJSON = try JSONSerialization.jsonObject(with: encoder.encode(reset.applied(to: destination))) as! [String: Any]
    for name in names { precondition(resetJSON[name] as? Bool == false, "an explicit false must reset the choice") }
    let shared = try encoder.encode(PatchgramProfilePayload.capture(from: destination).shareable())
    let oldDecoded = try decoder.decode(LegacyProfilePayload.self, from: shared)
    precondition(oldDecoded.version == 1)
    for name in names { precondition(oldDecoded.bools[name] == values[name]) }
}
print("PASS: old profile imports retain missing confirmation settings, explicit false resets, frozen v1 decoder accepts new bool fields")


// Opt-in deletion animation must survive real account storage and portable profiles.
let blackHoleDefaults = try JSONSerialization.jsonObject(with: encoder.encode(PatchgramSettings.defaultSettings)) as! [String: Any]
let blackHoleLegacy = try JSONSerialization.jsonObject(with: encoder.encode(emptySettings)) as! [String: Any]
precondition(blackHoleDefaults["blackHoleDeletion"] as? Bool == false, "Black Hole must be off for new installations")
precondition(blackHoleLegacy["blackHoleDeletion"] as? Bool == false, "Missing Black Hole settings must decode as off")
let oldBlackHoleProfile = try decoder.decode(PatchgramProfilePayload.self, from: Data(#"{"version":1,"bools":{"voiceRecordingButton":false}}"#.utf8))
for enabled in [false, true] {
    let settings = try decoder.decode(PatchgramSettings.self, from: JSONSerialization.data(withJSONObject: ["blackHoleDeletion": enabled]))
    precondition((settings != emptySettings) == enabled, "Setting changes must participate in equality")
    let stored = try AdaptedPostboxEncoder().encode(settings)
    let restored = try AdaptedPostboxDecoder().decode(PatchgramSettings.self, from: stored)
    let restoredJSON = try JSONSerialization.jsonObject(with: encoder.encode(restored)) as! [String: Any]
    precondition(restoredJSON["blackHoleDeletion"] as? Bool == enabled, "Black Hole choice must survive account storage")
    let payload = PatchgramProfilePayload.capture(from: settings).shareable()
    precondition(payload.bools["blackHoleDeletion"] == enabled, "Black Hole must be included in shared profiles")
    let imported = try decoder.decode(PatchgramProfilePayload.self, from: encoder.encode(payload)).sanitizedForImport().applied(to: .defaultSettings)
    let importedJSON = try JSONSerialization.jsonObject(with: encoder.encode(imported)) as! [String: Any]
    precondition(importedJSON["blackHoleDeletion"] as? Bool == enabled, "Shared Black Hole choice must round trip")
    let legacyApplied = oldBlackHoleProfile.sanitizedForImport().applied(to: settings)
    let legacyJSON = try JSONSerialization.jsonObject(with: encoder.encode(legacyApplied)) as! [String: Any]
    precondition(legacyJSON["blackHoleDeletion"] as? Bool == enabled, "Older profiles must preserve omitted Black Hole choices")
    let explicitOff = PatchgramProfilePayload(bools: ["blackHoleDeletion": false]).applied(to: settings)
    let explicitOffJSON = try JSONSerialization.jsonObject(with: encoder.encode(explicitOff)) as! [String: Any]
    precondition(explicitOffJSON["blackHoleDeletion"] as? Bool == false, "Explicit false must disable Black Hole")
    let legacyDecoder = try decoder.decode(LegacyProfilePayload.self, from: encoder.encode(payload))
    precondition(legacyDecoder.version == 1 && legacyDecoder.bools["blackHoleDeletion"] == enabled)
}
print("PASS: Black Hole defaults, equality, actual Postbox persistence, shared profiles, older profile preservation and explicit disable")

// TikTok source label defaults on for existing installs and persists independently.
precondition(PatchgramSettings.defaultSettings.tikTokSourceLink)
let legacyTikTokSettings = try decoder.decode(PatchgramSettings.self, from: Data("{}".utf8))
precondition(legacyTikTokSettings.tikTokSourceLink)
for enabled in [false, true] {
    let settings = PatchgramSettings.defaultSettings.withUpdatedTikTokSourceLink(enabled)
    precondition((settings == PatchgramSettings.defaultSettings) == enabled)
    precondition(settings.withUpdatedDownloadTikTokFromLink(false).tikTokSourceLink == enabled)
    let jsonRestored = try decoder.decode(PatchgramSettings.self, from: encoder.encode(settings))
    let postboxRestored = try AdaptedPostboxDecoder().decode(PatchgramSettings.self, from: AdaptedPostboxEncoder().encode(settings))
    precondition(jsonRestored.tikTokSourceLink == enabled && postboxRestored.tikTokSourceLink == enabled)
    let profile = PatchgramProfilePayload.capture(from: settings).shareable()
    precondition(profile.sanitizedForImport().applied(to: .defaultSettings).tikTokSourceLink == enabled)
    let oldProfile = try decoder.decode(PatchgramProfilePayload.self, from: Data("{\"bools\":{}}".utf8))
    precondition(oldProfile.applied(to: settings).tikTokSourceLink == enabled)
}
print("PASS: TikTok source default, persistence, equality and profile round trips")

// Visual balance hiding is independent per profile and must survive old configs.
let visualBalanceNames = ["hideMyProfileVisualBalance", "hideOtherProfilesVisualBalance"]
let visualBalanceDefaults = try JSONSerialization.jsonObject(with: encoder.encode(emptySettings)) as! [String: Any]
for name in visualBalanceNames { precondition(visualBalanceDefaults[name] as? Bool == false, "missing visual balance choices must default off") }
for mask in 0..<4 {
    let choices = Dictionary(uniqueKeysWithValues: visualBalanceNames.enumerated().map { ($0.element, mask & (1 << $0.offset) != 0) })
    let settings = try decoder.decode(PatchgramSettings.self, from: JSONSerialization.data(withJSONObject: choices))
    precondition((settings == emptySettings) == (mask == 0), "visual balance choices must participate in equality")
    let local = try AdaptedPostboxDecoder().decode(PatchgramSettings.self, from: AdaptedPostboxEncoder().encode(settings))
    let exported = PatchgramProfilePayload.capture(from: settings).shareable()
    let restored = try decoder.decode(PatchgramProfilePayload.self, from: encoder.encode(exported)).sanitizedForImport().applied(to: .defaultSettings)
    let legacy = try decoder.decode(LegacyProfilePayload.self, from: encoder.encode(exported))
    let older = PatchgramProfilePayload(bools: ["voiceRecordingButton": false]).sanitizedForImport().applied(to: settings)
    let reset = PatchgramProfilePayload(bools: Dictionary(uniqueKeysWithValues: visualBalanceNames.map { ($0, false) })).sanitizedForImport().applied(to: settings)
    var moneyDisabled = settings
    moneyDisabled.disablePaidVisualsMoney = true
    for value in [local, restored, older, moneyDisabled] {
        let json = try JSONSerialization.jsonObject(with: encoder.encode(value)) as! [String: Any]
        for name in visualBalanceNames { precondition(json[name] as? Bool == choices[name], "visual balance choices lost during persistence/import/global disable") }
    }
    let resetJSON = try JSONSerialization.jsonObject(with: encoder.encode(reset)) as! [String: Any]
    for name in visualBalanceNames {
        precondition(exported.bools[name] == choices[name] && legacy.bools[name] == choices[name], "portable bool missing")
        precondition(resetJSON[name] as? Bool == false, "explicit false must reset hiding")
    }
}
print("PASS: visual balance defaults, independent combinations, equality, Postbox, profile round trips, missing old fields, explicit reset and money-disable retention")

for field in PatchgramSettingsProfile.fields where field.isShareable {
    precondition(PatchgramProfileFieldIcons.names[field.key] != nil, "Missing import-preview icon for \(field.key)")
}
precondition(PatchgramProfileFieldIcons.name(for: "useOldDesign") == "PatchgramOldDesign")
precondition(PatchgramProfileFieldIcons.name(for: "newProfileDesign") == "PatchgramProfileDesign")
precondition(PatchgramProfileFieldIcons.name(for: "blackHoleDeletion") == "system:circle.circle.fill")
print("PASS: every shareable profile field has an import-preview feature icon")

// iPhone Duo chat list column: on by default (the split view stays as it was), and a portable choice.
let duoColumnDefaults = try JSONSerialization.jsonObject(with: encoder.encode(PatchgramSettings.defaultSettings)) as! [String: Any]
let duoColumnLegacy = try JSONSerialization.jsonObject(with: encoder.encode(emptySettings)) as! [String: Any]
precondition(duoColumnDefaults["duoChatListBesideChats"] as? Bool == true, "The chat list column must stay beside chats by default")
precondition(duoColumnLegacy["duoChatListBesideChats"] as? Bool == true, "Missing column settings must decode as beside chats")
for beside in [false, true] {
    let settings = try decoder.decode(PatchgramSettings.self, from: JSONSerialization.data(withJSONObject: ["duoChatListBesideChats": beside]))
    precondition((settings != emptySettings) == !beside, "The column setting must participate in equality")
    let stored = try AdaptedPostboxEncoder().encode(settings)
    let restored = try AdaptedPostboxDecoder().decode(PatchgramSettings.self, from: stored)
    let restoredJSON = try JSONSerialization.jsonObject(with: encoder.encode(restored)) as! [String: Any]
    precondition(restoredJSON["duoChatListBesideChats"] as? Bool == beside, "The column choice must survive account storage")
    let payload = PatchgramProfilePayload.capture(from: settings).shareable()
    precondition(payload.bools["duoChatListBesideChats"] == beside, "The column choice must be included in shared profiles")
    let imported = try decoder.decode(PatchgramProfilePayload.self, from: encoder.encode(payload)).sanitizedForImport().applied(to: .defaultSettings)
    let importedJSON = try JSONSerialization.jsonObject(with: encoder.encode(imported)) as! [String: Any]
    precondition(importedJSON["duoChatListBesideChats"] as? Bool == beside, "A shared column choice must round trip")
}
precondition(PatchgramProfileFieldIcons.name(for: "duoChatListBesideChats") == "system:sidebar.left")
// Recent Chats mode: "Recently Opened" by default, persisted, carried by profiles, junk rejected.
do {
    precondition(PatchgramSettings.defaultSettings.recentChats.mode == .visited, "Recent Chats defaults to recently opened chats")
    let old = try decoder.decode(PatchgramSettings.self, from: Data(#"{"recentChats":{"enabled":true,"types":7}}"#.utf8))
    precondition(old.recentChats.mode == .visited && old.recentChats.enabled && old.recentChats.types == 7, "settings saved before the mode existed open in the default mode")
    let unknown = try decoder.decode(PatchgramRecentChatsSettings.self, from: Data(#"{"enabled":true,"mode":"future"}"#.utf8))
    precondition(unknown.mode == .visited && unknown.enabled, "an unknown stored mode falls back without losing the other options")
    var settings = PatchgramSettings.defaultSettings
    settings.recentChats.mode = .messages
    let jsonRestored = try decoder.decode(PatchgramSettings.self, from: encoder.encode(settings))
    precondition(jsonRestored.recentChats.mode == .messages, "the mode survives a JSON round trip")
    let postboxRestored = try AdaptedPostboxDecoder().decode(PatchgramSettings.self, from: AdaptedPostboxEncoder().encode(settings))
    precondition(postboxRestored.recentChats.mode == .messages, "the mode survives Postbox persistence")
    let shared = PatchgramProfilePayload.capture(from: settings).shareable()
    precondition(shared.strings["recentChatsMode"] == "messages", "a published profile carries the mode")
    let imported = try decoder.decode(PatchgramProfilePayload.self, from: encoder.encode(shared)).sanitizedForImport().applied(to: .defaultSettings)
    precondition(imported.recentChats.mode == .messages, "an imported profile restores the mode")
    var poisoned = shared
    poisoned.strings["recentChatsMode"] = "everything"
    precondition(poisoned.sanitizedForImport().strings["recentChatsMode"] == nil, "an unknown mode is dropped on import")
    precondition(PatchgramProfileFieldIcons.name(for: "recentChatsMode") == "PatchgramRecentChatsMode", "the Mode row has its own icon")
    print("PASS: Recent Chats mode defaults, Postbox persistence, unknown values and shared profiles")
}
print("PASS: iPhone Duo chat list column defaults, equality, Postbox persistence and shared profiles")

// Online dot on message-author avatars: off by default, and a portable choice.
let onlineIndicatorDefaults = try JSONSerialization.jsonObject(with: encoder.encode(PatchgramSettings.defaultSettings)) as! [String: Any]
let onlineIndicatorLegacy = try JSONSerialization.jsonObject(with: encoder.encode(emptySettings)) as! [String: Any]
precondition(onlineIndicatorDefaults["chatAvatarOnlineIndicator"] as? Bool == false, "The avatar online dot must be off for new installations")
precondition(onlineIndicatorLegacy["chatAvatarOnlineIndicator"] as? Bool == false, "Missing avatar online dot settings must decode as off")
for enabled in [false, true] {
    let settings = PatchgramSettings.defaultSettings.withUpdatedChatAvatarOnlineIndicator(enabled)
    precondition((settings != PatchgramSettings.defaultSettings) == enabled, "The avatar online dot must participate in equality")
    let restored = try AdaptedPostboxDecoder().decode(PatchgramSettings.self, from: AdaptedPostboxEncoder().encode(settings))
    precondition(restored.chatAvatarOnlineIndicator == enabled, "The avatar online dot choice must survive account storage")
    let payload = PatchgramProfilePayload.capture(from: settings).shareable()
    precondition(payload.bools["chatAvatarOnlineIndicator"] == enabled, "The avatar online dot must be included in shared profiles")
    let imported = try decoder.decode(PatchgramProfilePayload.self, from: encoder.encode(payload)).sanitizedForImport().applied(to: .defaultSettings)
    precondition(imported.chatAvatarOnlineIndicator == enabled, "A shared avatar online dot choice must round trip")
    let older = PatchgramProfilePayload(bools: ["voiceRecordingButton": false]).sanitizedForImport().applied(to: settings)
    precondition(older.chatAvatarOnlineIndicator == enabled, "Older profiles must preserve an omitted avatar online dot choice")
}
precondition(PatchgramProfileFieldIcons.name(for: "chatAvatarOnlineIndicator") == "system:person.crop.circle.badge")
print("PASS: avatar online dot defaults, equality, Postbox persistence and shared profiles")

// Background effects (snow in chats at first): off by default, a portable choice.
let snowfallDefaults = try JSONSerialization.jsonObject(with: encoder.encode(PatchgramSettings.defaultSettings)) as! [String: Any]
precondition(snowfallDefaults["chatSnowfall"] as? Bool == false, "Snow must be off by default")
for enabled in [false, true] {
    let settings = try decoder.decode(PatchgramSettings.self, from: JSONSerialization.data(withJSONObject: ["chatSnowfall": enabled]))
    precondition((settings != emptySettings) == enabled, "The snow setting must participate in equality")
    precondition(PatchgramSettings.defaultSettings.withUpdatedChatSnowfall(enabled).chatSnowfall == enabled)
    let stored = try AdaptedPostboxEncoder().encode(settings)
    let restored = try AdaptedPostboxDecoder().decode(PatchgramSettings.self, from: stored)
    let restoredJSON = try JSONSerialization.jsonObject(with: encoder.encode(restored)) as! [String: Any]
    precondition(restoredJSON["chatSnowfall"] as? Bool == enabled, "The snow choice must survive account storage")
    let payload = PatchgramProfilePayload.capture(from: settings).shareable()
    precondition(payload.bools["chatSnowfall"] == enabled, "The snow choice must be included in shared profiles")
    let imported = try decoder.decode(PatchgramProfilePayload.self, from: encoder.encode(payload)).sanitizedForImport().applied(to: .defaultSettings)
    let importedJSON = try JSONSerialization.jsonObject(with: encoder.encode(imported)) as! [String: Any]
    precondition(importedJSON["chatSnowfall"] as? Bool == enabled, "A shared snow choice must round trip")
}
precondition(PatchgramProfileFieldIcons.name(for: "chatSnowfall") == "system:snowflake")

// Which background effect falls: snow by default (settings saved when snow was the only one name none), portable.
precondition((snowfallDefaults["chatBackgroundEffect"] as? NSNumber)?.int32Value == PatchgramChatBackgroundEffect.snow.rawValue)
let snowOnlySettings = try decoder.decode(PatchgramSettings.self, from: JSONSerialization.data(withJSONObject: ["chatSnowfall": true]))
precondition(snowOnlySettings.chatSnowfall && snowOnlySettings.chatBackgroundEffect == .snow, "Snow that was on must stay on")
let unknownEffect = try decoder.decode(PatchgramSettings.self, from: JSONSerialization.data(withJSONObject: ["chatBackgroundEffect": 99]))
precondition(unknownEffect.chatBackgroundEffect == .snow, "An effect this build does not know falls back to snow")
for effect in PatchgramChatBackgroundEffect.allCases {
    let settings = PatchgramSettings.defaultSettings.withUpdatedChatBackgroundEffect(effect)
    precondition((settings != PatchgramSettings.defaultSettings) == (effect != .snow), "The effect must participate in equality")
    let restored = try AdaptedPostboxDecoder().decode(PatchgramSettings.self, from: AdaptedPostboxEncoder().encode(settings))
    precondition(restored.chatBackgroundEffect == effect, "The effect must survive account storage")
    let payload = PatchgramProfilePayload.capture(from: settings).shareable()
    let imported = try decoder.decode(PatchgramProfilePayload.self, from: encoder.encode(payload)).sanitizedForImport().applied(to: .defaultSettings)
    precondition(imported.chatBackgroundEffect == effect, "A shared effect must round trip")
}
precondition(PatchgramProfileFieldIcons.name(for: "chatBackgroundEffect") == "system:snowflake")

// Tab icons: every tab keeps its own pick, in storage and in a shared profile.
for tab in PatchgramTab.allCases {
    for style in PatchgramTabIconStyle.allCases {
        let settings = PatchgramSettings.defaultSettings.withUpdatedTabIcon(tab, style)
        let restored = try AdaptedPostboxDecoder().decode(PatchgramSettings.self, from: AdaptedPostboxEncoder().encode(settings))
        precondition(restored.tabIcons == settings.tabIcons && restored.tabIcons[tab] == style, "A tab's icon must survive account storage")
        precondition(PatchgramTab.allCases.allSatisfy { $0 == tab || restored.tabIcons[$0] == .standard }, "A tab's icon must not touch the other tabs")
        let payload = PatchgramProfilePayload.capture(from: settings).shareable()
        let imported = try decoder.decode(PatchgramProfilePayload.self, from: encoder.encode(payload)).sanitizedForImport().applied(to: .defaultSettings)
        precondition(imported.tabIcons == settings.tabIcons, "A shared tab icon must round trip")
    }
}
let unknownTabIcon = try decoder.decode(PatchgramSettings.self, from: JSONSerialization.data(withJSONObject: ["chatsTabIcon": 99]))
precondition(unknownTabIcon.tabIcons.chats == .standard, "An icon this build does not know falls back to the default")
for (key, icon) in ["contactsTabIcon": "PatchgramAccounts", "callsTabIcon": "PatchgramPhone", "newsTabIcon": "PatchgramNewsOutline", "chatsTabIcon": "PatchgramMessage", "settingsTabIcon": "PatchgramMenuSettings"] {
    precondition(PatchgramProfileFieldIcons.name(for: key) == icon)
}
print("PASS: background effects defaults, equality, Postbox persistence and shared profiles")

// Open menu on tap: off by default, a portable choice.
let menuOnTapDefaults = try JSONSerialization.jsonObject(with: encoder.encode(PatchgramSettings.defaultSettings)) as! [String: Any]
precondition(menuOnTapDefaults["openMessageMenuOnTap"] as? Bool == false, "Open menu on tap must be off by default")
for enabled in [false, true] {
    let settings = try decoder.decode(PatchgramSettings.self, from: JSONSerialization.data(withJSONObject: ["openMessageMenuOnTap": enabled]))
    precondition((settings != emptySettings) == enabled, "The menu-on-tap setting must participate in equality")
    precondition(PatchgramSettings.defaultSettings.withUpdatedOpenMessageMenuOnTap(enabled).openMessageMenuOnTap == enabled)
    let stored = try AdaptedPostboxEncoder().encode(settings)
    let restored = try AdaptedPostboxDecoder().decode(PatchgramSettings.self, from: stored)
    let restoredJSON = try JSONSerialization.jsonObject(with: encoder.encode(restored)) as! [String: Any]
    precondition(restoredJSON["openMessageMenuOnTap"] as? Bool == enabled, "The menu-on-tap choice must survive account storage")
    let payload = PatchgramProfilePayload.capture(from: settings).shareable()
    precondition(payload.bools["openMessageMenuOnTap"] == enabled, "The menu-on-tap choice must be included in shared profiles")
    let imported = try decoder.decode(PatchgramProfilePayload.self, from: encoder.encode(payload)).sanitizedForImport().applied(to: .defaultSettings)
    let importedJSON = try JSONSerialization.jsonObject(with: encoder.encode(imported)) as! [String: Any]
    precondition(importedJSON["openMessageMenuOnTap"] as? Bool == enabled, "A shared menu-on-tap choice must round trip")
}
precondition(PatchgramProfileFieldIcons.name(for: "openMessageMenuOnTap") == "system:hand.tap")
print("PASS: open menu on tap defaults, equality, Postbox persistence and shared profiles")

// Video files in gallery: on by default, a portable choice.
let videoFilesDefaults = try JSONSerialization.jsonObject(with: encoder.encode(PatchgramSettings.defaultSettings)) as! [String: Any]
precondition(videoFilesDefaults["openVideoFilesInGallery"] as? Bool == true, "Video files must open in the gallery by default")
precondition(emptySettings.openVideoFilesInGallery == true, "Settings stored before the switch existed must keep the gallery")
for enabled in [false, true] {
    let settings = try decoder.decode(PatchgramSettings.self, from: JSONSerialization.data(withJSONObject: ["openVideoFilesInGallery": enabled]))
    precondition((settings != emptySettings) == !enabled, "The video-files setting must participate in equality")
    precondition(PatchgramSettings.defaultSettings.withUpdatedOpenVideoFilesInGallery(enabled).openVideoFilesInGallery == enabled)
    let stored = try AdaptedPostboxEncoder().encode(settings)
    let restored = try AdaptedPostboxDecoder().decode(PatchgramSettings.self, from: stored)
    let restoredJSON = try JSONSerialization.jsonObject(with: encoder.encode(restored)) as! [String: Any]
    precondition(restoredJSON["openVideoFilesInGallery"] as? Bool == enabled, "The video-files choice must survive account storage")
    let payload = PatchgramProfilePayload.capture(from: settings).shareable()
    precondition(payload.bools["openVideoFilesInGallery"] == enabled, "The video-files choice must be included in shared profiles")
    let imported = try decoder.decode(PatchgramProfilePayload.self, from: encoder.encode(payload)).sanitizedForImport().applied(to: .defaultSettings)
    let importedJSON = try JSONSerialization.jsonObject(with: encoder.encode(imported)) as! [String: Any]
    precondition(importedJSON["openVideoFilesInGallery"] as? Bool == enabled, "A shared video-files choice must round trip")
}
precondition(PatchgramProfileFieldIcons.name(for: "openVideoFilesInGallery") == "system:play.rectangle")
print("PASS: video files in gallery defaults, equality, Postbox persistence and shared profiles")

// "Show hidden gifts" was removed. Settings stored, and profiles saved or shared, by a build that still had it must
// load with the key ignored and every other value kept.
for hiddenGifts in [false, true] {
    // Stored settings: a current record with the retired key put back, as JSON and as a Postbox record.
    var changed = PatchgramSettings.defaultSettings
    changed.giftGridMode = true
    changed.multiGiftSending = true
    var stored = try JSONSerialization.jsonObject(with: encoder.encode(changed)) as! [String: Any]
    precondition(stored["showHiddenGifts"] == nil, "The retired key must not be written")
    stored["showHiddenGifts"] = hiddenGifts
    let fromJSON = try decoder.decode(PatchgramSettings.self, from: JSONSerialization.data(withJSONObject: stored))
    precondition(fromJSON == changed, "Stored settings with the retired key must decode to the same settings")

    let older = PostboxEncoder()
    older.encodeBool(true, forKey: "giftGridMode")
    older.encodeBool(hiddenGifts, forKey: "showHiddenGifts")
    older.encodeBool(true, forKey: "multiGiftSending")
    let fromPostbox = try AdaptedPostboxDecoder().decode(PatchgramSettings.self, from: older.makeData())
    precondition(fromPostbox.giftGridMode && fromPostbox.multiGiftSending, "The keys around the retired one must survive")

    // Profiles: what an older build exports carries the key among its switches.
    let profile = try decoder.decode(PatchgramProfilePayload.self, from: JSONSerialization.data(withJSONObject: [
        "version": 1, "bools": ["giftGridMode": true, "showHiddenGifts": hiddenGifts, "multiGiftSending": true]
    ]))
    let imported = profile.sanitizedForImport()
    precondition(imported.bools["showHiddenGifts"] == nil && imported.bools["giftGridMode"] == true)
    precondition(imported.applied(to: .defaultSettings) == changed, "The rest of an older profile must apply")
    precondition(profile.applied(to: .defaultSettings) == changed, "A saved older profile must apply too")
}
precondition(PatchgramProfilePayload.capture(from: .defaultSettings).value(forKey: "showHiddenGifts") == nil)
precondition(PatchgramProfileFieldIcons.name(for: "giftGridMode") == "PatchgramHiddenGift", "Grid sending keeps its icon")
print("PASS: stored settings and profiles that still carry the retired hidden-gifts key")
