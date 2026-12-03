import Foundation
import Display
import PromptUI
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences
import PatchgramPreferences
import TelegramPresentationData
import PresentationDataUtils
import AccountContext
import WallpaperResources
import PatchgramDesignCore

private func patchgramProfileCloudTheme(context: AccountContext, slug: String) -> Signal<PresentationCloudTheme?, NoError> {
    return getTheme(account: context.account, slug: slug)
    |> map(Optional.init)
    |> `catch` { _ -> Signal<TelegramTheme?, NoError> in .single(nil) }
    |> mapToSignal { theme -> Signal<PresentationCloudTheme?, NoError> in
        guard let theme else { return .single(nil) }
        guard let file = theme.file else {
            return .single(PresentationCloudTheme(theme: theme, resolvedWallpaper: nil, creatorAccountId: nil))
        }
        return telegramThemeData(account: context.account, accountManager: context.sharedContext.accountManager, reference: .standalone(resource: file.resource))
        |> filter { $0 != nil }
        |> take(1)
        |> mapToSignal { data -> Signal<PresentationCloudTheme?, NoError> in
            guard let data, let parsed = makePresentationTheme(data: data) else { return .single(nil) }
            let wallpaper = parsed.chat.defaultWallpaper
            if case let .file(value) = wallpaper, !value.slug.isEmpty {
                return getWallpaper(network: context.account.network, slug: value.slug)
                |> map { Optional(PresentationCloudTheme(theme: theme, resolvedWallpaper: $0.withUpdatedSettings(value.settings), creatorAccountId: nil)) }
                |> `catch` { _ -> Signal<PresentationCloudTheme?, NoError> in .single(nil) }
            }
            return .single(PresentationCloudTheme(theme: theme, resolvedWallpaper: wallpaper, creatorAccountId: nil))
        }
        // A completed cache entry may no longer be readable. Completion without a value must
        // still stop the progress overlay and leave the settings transaction untouched.
        |> then(.single(nil))
        |> take(1)
    }
}

func patchgramApplyProfile(context: AccountContext, payload: PatchgramProfilePayload) -> Signal<(success: Bool, designChanged: Bool, cancelled: Bool), NoError> {
    return patchgramSettingsSignal(accountManager: context.sharedContext.accountManager)
    |> take(1)
    |> deliverOnMainQueue
    |> mapToSignal { sharedData -> Signal<(success: Bool, designChanged: Bool, cancelled: Bool), NoError> in
        let settings = sharedData
        guard settings.walletSecretCaptureProtection, payload.bools["walletSecretCaptureProtection"] == false else {
            return patchgramApplyConfirmedProfile(context: context, payload: payload)
        }
        let confirmation = Signal<Bool, NoError> { subscriber in
            let alert = textAlertController(context: context, title: patchgramLocalized("Disable protection?"), text: patchgramLocalized("Your seed phrase and private key will be visible in screenshots and screen recordings. Anyone with them can access your funds."), actions: [
                TextAlertAction(type: .genericAction, title: patchgramLocalized("Cancel"), action: { subscriber.putNext(false); subscriber.putCompletion() }),
                TextAlertAction(type: .destructiveAction, title: patchgramLocalized("Disable"), action: { subscriber.putNext(true); subscriber.putCompletion() })
            ], dismissOnOutsideTap: false)
            context.sharedContext.presentGlobalController(alert, nil)
            return ActionDisposable { DispatchQueue.main.async { alert.dismiss() } }
        }
        return confirmation |> mapToSignal { confirmed in
            return confirmed ? patchgramApplyConfirmedProfile(context: context, payload: payload, allowDisablingWalletSecretProtection: true) : .single((false, false, true))
        }
    }
}

/// Resolve shared Telegram resources before committing either settings record. A failed fetch
/// leaves the current configuration intact, rather than applying half of a shared profile.
private func patchgramApplyConfirmedProfile(context: AccountContext, payload: PatchgramProfilePayload, allowDisablingWalletSecretProtection: Bool = false) -> Signal<(success: Bool, designChanged: Bool, cancelled: Bool), NoError> {
    let localAppearance = payload.localAppearanceSettings
    let appearance = payload.appearance
    var themeSignals: [Signal<(String, PresentationCloudTheme?), NoError>] = []
    var wallpaperSignals: [Signal<(String, TelegramWallpaper?), NoError>] = []
    if localAppearance == nil, let appearance {
        for slug in appearance.themeSlugs.sorted() {
            let signal = patchgramProfileCloudTheme(context: context, slug: slug)
            |> timeout(20.0, queue: .mainQueue(), alternate: .single(nil))
            |> map { (slug, $0) }
            themeSignals.append(signal)
        }
        for slug in appearance.wallpaperSlugs.sorted() {
            wallpaperSignals.append(getWallpaper(network: context.account.network, slug: slug)
            |> map(Optional.init)
            |> `catch` { _ -> Signal<TelegramWallpaper?, NoError> in .single(nil) }
            |> timeout(20.0, queue: .mainQueue(), alternate: .single(nil))
            |> map { (slug, $0) })
        }
    }
    let themes: Signal<[(String, PresentationCloudTheme?)], NoError> = themeSignals.isEmpty ? .single([]) : combineLatest(themeSignals)
    let wallpapers: Signal<[(String, TelegramWallpaper?)], NoError> = wallpaperSignals.isEmpty ? .single([]) : combineLatest(wallpaperSignals)
    return combineLatest(themes, wallpapers)
    |> take(1)
    |> mapToSignal { themes, wallpapers -> Signal<(success: Bool, designChanged: Bool, cancelled: Bool), NoError> in
        guard themes.allSatisfy({ $0.1 != nil }), wallpapers.allSatisfy({ $0.1 != nil }) else {
            return .single((false, false, false))
        }
        let resolvedThemes = Dictionary(uniqueKeysWithValues: themes.compactMap { key, value in value.map { (key, $0) } })
        let resolvedWallpapers = Dictionary(uniqueKeysWithValues: wallpapers.compactMap { key, value in value.map { (key, $0) } })
        return context.sharedContext.accountManager.transaction { transaction -> (PatchgramSettings, Bool) in
            let current = transaction.getSharedData(ApplicationSpecificSharedDataKeys.patchgramSettings)?.get(PatchgramSettings.self) ?? .defaultSettings
            let updated = payload.applied(to: current, accountId: context.account.id.int64, allowDisablingWalletSecretProtection: allowDisablingWalletSecretProtection)
            transaction.updateSharedData(ApplicationSpecificSharedDataKeys.patchgramSettings, { _ in EnginePreferencesEntry(updated) })
            if localAppearance != nil || appearance != nil {
                transaction.updateSharedData(ApplicationSpecificSharedDataKeys.presentationThemeSettings, { entry in
                    let current = entry?.get(PresentationThemeSettings.self) ?? .defaultSettings
                    let updated = localAppearance ?? appearance?.applied(to: current, themes: resolvedThemes, wallpapers: resolvedWallpapers) ?? current
                    return EnginePreferencesEntry(updated)
                })
            }
            return (updated, current.useOldDesign != updated.useOldDesign)
        }
        |> deliverOnMainQueue
        |> map { settings, designChanged in
            // The importer can close immediately. Keep process-wide rendering preferences in
            // step with the transaction instead of waiting for an unrelated screen to reload.
            PatchgramRuntime.walletSecretCaptureProtection = settings.walletSecretCaptureProtection
            PatchgramRuntime.lowercaseInterface = settings.lowercaseInterface
            patchgramSetLowercaseInterface(settings.lowercaseInterface)
            patchgramSetMenuLanguage(settings.effectiveMenuLanguage(baseLanguageCode: context.sharedContext.currentPresentationData.with { $0.strings.baseLanguageCode }))
            PatchgramDesign.setUseOldDesign(settings.useOldDesign, reopenUrl: "pg://settings/profiles")
            return (true, designChanged, false)
        }
    }
}

/// A profile that switches Old Design needs nothing more: `PatchgramDesign.setUseOldDesign`
/// rebuilds the interface in place.
func patchgramPresentProfileRelaunch(context: AccountContext) {
}
