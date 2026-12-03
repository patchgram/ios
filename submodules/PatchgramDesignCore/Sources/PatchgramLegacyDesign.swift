import Foundation
import TelegramCore
import TelegramUIPreferences

// Patchgram legacy design SDK.
//
// The stock app renders its chrome with the iOS 26 "Liquid Glass" design that
// ships in the upstream Telegram SDK. Patchgram bundles a second, opt-in design
// path here — the pre-Liquid-Glass look of Telegram 12.0. The "Old Design"
// toggle in Patchgram settings flips `PatchgramDesign.mode`; the presentation
// layer then routes the app's chrome through this legacy code path instead of
// the glass one, letting both designs live side by side.
//
// This module intentionally depends on Foundation only, so that low-level UI
// modules (Display, SearchBarNode, ItemListUI, ...) can consult the flag at
// their own glass-vs-legacy decision points without a dependency cycle.

public enum PatchgramDesignMode {
    case liquidGlass
    case legacy
}

public final class PatchgramDesign {
    private static let useOldDesignDefaultsKey = "patchgram.useOldDesign"

    /// Old Design is not offered on iPhone Duo (iPhone19,4, on the simulator too): the Telegram 12.0 chrome predates the
    /// Duo's screens and reserved corners and was never laid out for them. Read once; the model does not change.
    public static let isOldDesignAvailable: Bool = {
#if targetEnvironment(simulator)
        let modelIdentifier = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? ""
#else
        var size: size_t = 0
        var modelIdentifier = ""
        if sysctlbyname("hw.machine", nil, &size, nil, 0) == 0, size > 0 {
            var machine = [CChar](repeating: 0, count: size)
            if sysctlbyname("hw.machine", &machine, &size, nil, 0) == 0 {
                modelIdentifier = String(cString: machine)
            }
        }
#endif
        return modelIdentifier != "iPhone19,4"
    }()

    /// The stored "Old Design" switch as it applies on this device: always off where Old Design is not available, so a
    /// value that came with a settings profile or an earlier install cannot turn it on there.
    public static func effectiveUseOldDesign(_ stored: Bool) -> Bool {
        return stored && isOldDesignAvailable
    }

    public static var mode: PatchgramDesignMode = {
        if !isOldDesignAvailable {
            // Objective-C code (the legacy photo editor) and `PatchgramRuntime` read the defaults key directly.
            UserDefaults.standard.set(false, forKey: useOldDesignDefaultsKey)
            return .liquidGlass
        }
        return UserDefaults.standard.bool(forKey: useOldDesignDefaultsKey) ? .legacy : .liquidGlass
    }()

    public static var isLegacyDesignEnabled: Bool {
        return mode == .legacy
    }

    /// Posted on the main queue when the design changes. The app rebuilds its root interface for it
    /// (chrome picks its renderer when it is made), then opens `reopenUrlUserInfoKey`, a `pg://`
    /// link, when there is one.
    public static let interfaceReloadNotification = Notification.Name("patchgram.design.reloadInterface")
    public static let reopenUrlUserInfoKey = "reopenUrl"
    /// Posted synchronously on the main queue right before the design changes, while the screen
    /// still shows the old design throughout. The app freezes the screen on it, so the restyle of
    /// the live interface and its rebuild are never seen, only one crossfade to the result.
    public static let interfaceWillReloadNotification = Notification.Name("patchgram.design.willReloadInterface")
    private static var lastModeChangeTime: CFAbsoluteTime = 0.0

    /// `reopenUrl`: where to return after the interface is rebuilt, if this call changes the design.
    public static func setUseOldDesign(_ useOldDesign: Bool, reopenUrl: String? = nil) {
        let useOldDesign = effectiveUseOldDesign(useOldDesign)
        let wasEnabled = PatchgramProfileDesign.isEnabled
        let previousMode = mode
        if (useOldDesign ? PatchgramDesignMode.legacy : .liquidGlass) != previousMode && Thread.isMainThread {
            NotificationCenter.default.post(name: interfaceWillReloadNotification, object: nil)
        }
        UserDefaults.standard.set(useOldDesign, forKey: useOldDesignDefaultsKey)
        mode = useOldDesign ? .legacy : .liquidGlass
        let now = CFAbsoluteTimeGetCurrent()
        let changed = mode != previousMode
        if changed {
            lastModeChangeTime = now
            PatchgramRuntime.bumpDesignVersion()
        }
        // The settings mirror may apply a stored change before the caller that made it gets here;
        // that caller's link still belongs to the rebuild the mirror started.
        if changed || (reopenUrl != nil && now - lastModeChangeTime < 1.0) {
            var userInfo: [AnyHashable: Any] = [:]
            if let reopenUrl {
                userInfo[reopenUrlUserInfoKey] = reopenUrl
            }
            let post = {
                NotificationCenter.default.post(name: interfaceReloadNotification, object: nil, userInfo: userInfo)
            }
            if Thread.isMainThread {
                post()
            } else {
                DispatchQueue.main.async(execute: post)
            }
        }
        // The new design is inert while the legacy one is on, so anything mirroring it has to be
        // told when this moves.
        PatchgramRuntime.newProfileDesign = PatchgramProfileDesign.isEnabled(.chatList)
        if wasEnabled != PatchgramProfileDesign.isEnabled {
            PatchgramLiquidGlass.refreshAppearance()
        }
    }
}

// Tab bar appearance flags are kept in this Foundation-only module so the low-level tab bar UI can
// react without depending on TelegramUIPreferences. SharedAccountContext mirrors the persisted
// PatchgramSettings values here whenever they change.
public final class PatchgramTabBar {
    public static var showTabNames: Bool = {
        if UserDefaults.standard.object(forKey: "patchgram.appearance.showTabNames") == nil {
            return patchgramDefaultShowTabNames
        }
        return UserDefaults.standard.bool(forKey: "patchgram.appearance.showTabNames")
    }() {
        didSet {
            UserDefaults.standard.set(showTabNames, forKey: "patchgram.appearance.showTabNames")
        }
    }

    // Search uses the standard tab-bar behavior. Retired local/profile preferences are ignored.
    public static let tabBarSearchEnabled: Bool = true

    public static var wideTabBar: Bool = {
        if UserDefaults.standard.object(forKey: "patchgram.appearance.wideTabBar") == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: "patchgram.appearance.wideTabBar")
    }() {
        didSet {
            UserDefaults.standard.set(wideTabBar, forKey: "patchgram.appearance.wideTabBar")
        }
    }

    /// "Show News Tab", read synchronously when the root tabs are first built. The tab is shown whether or not the
    /// server offers the feed to the account (the user's call): without it the feed shows its error row.
    public static var showNewsTab: Bool = {
        if let value = UserDefaults.standard.object(forKey: "patchgram.appearance.showNewsTab") as? NSNumber {
            return value.boolValue
        }
        if let value = UserDefaults.standard.object(forKey: "patchgram.appearance.showFeedTab") as? NSNumber {
            return value.boolValue
        }
        return true
    }() {
        didSet {
            UserDefaults.standard.set(showNewsTab, forKey: "patchgram.appearance.showNewsTab")
        }
    }
}

// Patchgram "New Profile Design" (the Liquid Glass concept restyle): avatar-derived full-bleed
// profile backgrounds, real-glass cards/buttons and the floating chat navigation. Kept in the
// Foundation-only module so the profile/chat UI and Appearance settings can share the flag without
// introducing a UI dependency cycle. `PatchgramSettings.newProfileDesign` is the source of truth;
// the SharedAccountContext observer mirrors it here.
public final class PatchgramProfileDesign {
    /// The pieces the restyle is made of. Each surface asks for the one it draws, so a person can
    /// keep the parts they like. The peer-info core is deliberately one part: `usesProfileDesign`
    /// drives two dozen coupled decisions in the header and screen, and a half-applied restyle is
    /// not a smaller restyle, it is a broken hybrid.
    public enum Part: String, CaseIterable {
        case profile
        case profilePosts
        case chatNavigation
        case chatAvatar
        case chatTitle
        case chatAttachButton
        case chatContextMenu
        case message
        case chatList
        case shareSheet
        case shareStories
        case alerts
    }

    private static let newProfileDesignKey = "patchgram.appearance.newProfileDesign"

    private static func partKey(_ part: Part) -> String {
        return "patchgram.appearance.newDesign." + part.rawValue
    }

    // Stored preference only; the effective flag is `isEnabled` below. The restyle builds ON TOP of
    // the Liquid Glass chrome, so it must stay inert while the legacy (pre-glass) design is active —
    // otherwise the two paths mix into a broken hybrid.
    private static var storedEnabled: Bool = UserDefaults.standard.bool(forKey: newProfileDesignKey)

    /// Existing unwritten parts read as on to preserve the restyle for installs predating the
    /// split. Message glass is new and explicitly opt-in. `object(forKey:)` distinguishes an
    /// absent preference from a part that the user switched off.
    private static var storedParts: [Part: Bool] = {
        var result: [Part: Bool] = [:]
        for part in Part.allCases {
            if let value = UserDefaults.standard.object(forKey: partKey(part)) as? NSNumber {
                result[part] = value.boolValue
            } else {
                result[part] = part != .message
            }
        }
        return result
    }()

    private static let profileStyleTelegramKey = "patchgram.appearance.newDesign.profileStyleTelegram"

    /// New Design ▸ Profile ▸ Design is Telegram: the Profile part opens Telegram's own new profile screen
    /// (`ProfileScreen`) instead of drawing the custom restyle on today's screen.
    private static var storedProfileStyleTelegram: Bool = UserDefaults.standard.bool(forKey: profileStyleTelegramKey)

    public static var isEnabled: Bool {
        return storedEnabled && !PatchgramDesign.isLegacyDesignEnabled
    }

    /// Whether one part of the restyle should be drawn. The master and the Old Design override are
    /// folded in, so a call site never has to ask twice. With the Telegram profile chosen, the profile
    /// part is that screen's, so today's screen draws no custom restyle.
    public static func isEnabled(_ part: Part) -> Bool {
        if part == .profile && storedProfileStyleTelegram {
            return false
        }
        return self.isEnabled && (storedParts[part] ?? (part != .message))
    }

    /// Whether profiles open on Telegram's new profile screen: New Design and its Profile part on, with Telegram chosen.
    public static var usesTelegramProfile: Bool {
        return self.isEnabled && storedProfileStyleTelegram && (storedParts[.profile] ?? true)
    }

    public static func setProfileStyleTelegram(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: profileStyleTelegramKey)
        storedProfileStyleTelegram = value
    }

    private static let telegramSettingsKey = "patchgram.appearance.newDesign.telegramSettings"

    /// New Design ▸ Profile ▸ Settings: the Settings tab on Telegram's new Settings screen (`SettingsScreen`).
    private static var storedTelegramSettings: Bool = UserDefaults.standard.bool(forKey: telegramSettingsKey)

    /// Whether the Settings tab is Telegram's new Settings screen: New Design on with its Settings switch. The root
    /// controller swaps the tab in place when it changes (`TelegramRootController.updateAccountSettingsController`).
    public static var usesTelegramSettings: Bool {
        return self.isEnabled && storedTelegramSettings
    }

    public static func setTelegramSettings(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: telegramSettingsKey)
        storedTelegramSettings = value
    }

    /// Eager push for a settings screen, which flips one switch and wants it felt on the next
    /// layout rather than when the settings observer catches up. The observer pushes the whole set
    /// again a moment later with the same values.
    public static func setEnabled(_ value: Bool) {
        self.setEnabled(value, parts: storedParts)
    }

    public static func setPart(_ part: Part, _ value: Bool) {
        var parts = storedParts
        parts[part] = value
        self.setEnabled(storedEnabled, parts: parts)
    }

    public static func setEnabled(_ value: Bool, parts: [Part: Bool]) {
        let wasEnabled = self.isEnabled
        UserDefaults.standard.set(value, forKey: newProfileDesignKey)
        storedEnabled = value
        for part in Part.allCases {
            let partValue = parts[part] ?? (part != .message)
            UserDefaults.standard.set(partValue, forKey: partKey(part))
            storedParts[part] = partValue
        }
        // Pushed down to the runtime store, which the chat list reads while laying itself out and
        // which cannot see this module. Its one consumer is `flatChatListBackground`, so what it
        // mirrors is the chat-list part specifically.
        PatchgramRuntime.newProfileDesign = self.isEnabled(.chatList)
        if wasEnabled != self.isEnabled {
            PatchgramLiquidGlass.refreshAppearance()
        }
    }
}

public final class PatchgramFolderTabs {
    private static let lastFolderPrefix = "patchgram.appearance.lastFolder."

    public static func lastFolderId(accountId: String) -> Int32? {
        return (UserDefaults.standard.object(forKey: lastFolderPrefix + accountId) as? NSNumber)?.int32Value
    }

    public static func setLastFolderId(_ id: Int32, accountId: String) {
        let key = lastFolderPrefix + accountId
        if lastFolderId(accountId: accountId) != id {
            UserDefaults.standard.set(id, forKey: key)
        }
    }
}

// Patchgram debug-menu configuration. Kept here (Foundation-only, UserDefaults-backed) so the
// low-level tab-bar reveal gesture (TabBarUI) and the root controller can read it without a
// dependency on TelegramUIPreferences. The source of truth is `PatchgramSettings`; the
// SharedAccountContext observer mirrors it into these globals.
public final class PatchgramDebug {
    private static let activationClicksKey = "patchgram.debugActivationClicks"
    private static let usePatchgramMenuKey = "patchgram.usePatchgramDebugMenu"

    // Number of consecutive Settings-tab taps that reveal the debug menu (2...10, default 10).
    public static var activationClicks: Int = {
        let stored = UserDefaults.standard.object(forKey: activationClicksKey) as? Int
        return min(10, max(2, stored ?? 10))
    }()

    // When true, the reveal gesture opens the Patchgram menu instead of the original debug menu.
    public static var usePatchgramMenu: Bool = UserDefaults.standard.bool(forKey: usePatchgramMenuKey)

    public static func setActivationClicks(_ value: Int) {
        let clamped = min(10, max(2, value))
        UserDefaults.standard.set(clamped, forKey: activationClicksKey)
        activationClicks = clamped
    }

    public static func setUsePatchgramMenu(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: usePatchgramMenuKey)
        usePatchgramMenu = value
    }
}
