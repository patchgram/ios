import Foundation
import Postbox
import SwiftSignalKit

func _internal_effectiveCacheStorageSettings(accountManager: AccountManager<TelegramAccountManagerTypes>, postbox: Postbox) -> Signal<CacheStorageSettings, NoError> {
    let globalSettings = accountManager.sharedData(keys: [SharedDataKeys.cacheStorageSettings])
    |> map { sharedData -> CacheStorageSettings in
        return sharedData.entries[SharedDataKeys.cacheStorageSettings]?.get(CacheStorageSettings.self) ?? .defaultSettings
    }
    let accountSettings = postbox.preferencesView(keys: [PreferencesKeys.accountSpecificCacheStorageSettings])
    |> map { view -> AccountSpecificCacheStorageSettings in
        return view.values[PreferencesKeys.accountSpecificCacheStorageSettings]?.get(AccountSpecificCacheStorageSettings.self) ?? .defaultSettings
    }
    return combineLatest(globalSettings, accountSettings)
    |> map { globalSettings, accountSettings -> CacheStorageSettings in
        return accountSettings.effectiveSettings(global: globalSettings)
    }
    |> distinctUntilChanged
}

public func updateCacheStorageSettingsInteractively(accountManager: AccountManager<TelegramAccountManagerTypes>, _ f: @escaping (CacheStorageSettings) -> CacheStorageSettings) -> Signal<Void, NoError> {
    return accountManager.transaction { transaction -> Void in
        transaction.updateSharedData(SharedDataKeys.cacheStorageSettings, { entry in
            let currentSettings: CacheStorageSettings
            if let entry = entry?.get(CacheStorageSettings.self) {
                currentSettings = entry
            } else {
                currentSettings = CacheStorageSettings.defaultSettings
            }
            return PreferencesEntry(f(currentSettings))
        })
    }
}

public func updateAccountSpecificCacheStorageSettingsInteractively(postbox: Postbox, _ f: @escaping (AccountSpecificCacheStorageSettings) -> AccountSpecificCacheStorageSettings) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Void in
        transaction.updatePreferencesEntry(key: PreferencesKeys.accountSpecificCacheStorageSettings, { entry in
            let currentSettings: AccountSpecificCacheStorageSettings
            if let entry = entry?.get(AccountSpecificCacheStorageSettings.self) {
                currentSettings = entry
            } else {
                currentSettings = AccountSpecificCacheStorageSettings.defaultSettings
            }
            return PreferencesEntry(f(currentSettings))
        })
    }
}
