import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import TelegramUIPreferences
import PatchgramPreferences
import PatchgramDemoVideoCache

// Each account has its own cache. Aggregate only the selected, visible scope and use the same
// scope for clearing. Retain ownership for peer navigation; shared peer/message IDs merge sizes.

struct PatchgramAccountStorageStats {
    let context: AccountContext
    let stats: AllStorageUsageStats
}

func patchgramVisibleStorageAccounts(context: AccountContext) -> Signal<[AccountContext], NoError> {
    return combineLatest(context.sharedContext.activeAccountContexts, patchgramSettingsSignal(accountManager: context.sharedContext.accountManager))
    |> map { active, data in
        let settings = data
        let hidden = Set(settings.hiddenAccountIds)
        let current = active.primary ?? context
        var accounts = active.1.map { $0.1 }.filter { !hidden.contains($0.account.id.int64) || $0.account.id == current.account.id }
        if !accounts.contains(where: { $0.account.id == current.account.id }) { accounts.insert(current, at: 0) }
        return accounts
    }
    |> distinctUntilChanged(isEqual: { $0.map { $0.account.id } == $1.map { $0.account.id } })
}

func patchgramCollectStorageUsageStatsAcrossAccounts(accounts: [AccountContext]) -> Signal<[PatchgramAccountStorageStats], NoError> {
    guard !accounts.isEmpty else { return .single([]) }
    return combineLatest(accounts.map { context in
        return context.engine.resources.collectStorageUsageStats()
        |> take(1)
        |> map { PatchgramAccountStorageStats(context: context, stats: $0) }
    })
}

private func patchgramMerge(_ into: inout [StorageUsageStats.CategoryKey: StorageUsageStats.CategoryData], _ other: StorageUsageStats) {
    for (key, value) in other.categories {
        if var existing = into[key] {
            existing.size += value.size
            for (messageId, size) in value.messages {
                existing.messages[messageId, default: 0] += size
            }
            into[key] = existing
        } else {
            into[key] = value
        }
    }
}

/// The sum of every account's usage, as one set of stats the screen can draw unchanged.
func patchgramMergedStorageUsageStats(_ items: [PatchgramAccountStorageStats]) -> AllStorageUsageStats {
    var totalCategories: [StorageUsageStats.CategoryKey: StorageUsageStats.CategoryData] = [:]
    var peers: [EnginePeer.Id: AllStorageUsageStats.PeerStats] = [:]

    for item in items {
        patchgramMerge(&totalCategories, item.stats.totalStats)
        for (peerId, peerStats) in item.stats.peers {
            if let existing = peers[peerId] {
                var mergedCategories = existing.stats.categories
                patchgramMerge(&mergedCategories, peerStats.stats)
                peers[peerId] = AllStorageUsageStats.PeerStats(peer: existing.peer, stats: StorageUsageStats(categories: mergedCategories))
            } else {
                peers[peerId] = peerStats
            }
        }
    }

    // Free and available space describe the device, so any account's reading is the same reading.
    return AllStorageUsageStats(
        deviceAvailableSpace: items.first?.stats.deviceAvailableSpace ?? 0,
        deviceFreeSpace: items.first?.stats.deviceFreeSpace ?? 0,
        totalStats: StorageUsageStats(categories: totalCategories),
        peers: peers
    )
}

/// Where each chat's cached data lives, so tapping it continues in the account that has it.
func patchgramStorageAccountsByPeer(_ items: [PatchgramAccountStorageStats]) -> [EnginePeer.Id: AccountContext] {
    var result: [EnginePeer.Id: AccountContext] = [:]
    for item in items {
        for peerId in item.stats.peers.keys where result[peerId] == nil {
            result[peerId] = item.context
        }
    }
    return result
}

private func patchgramCombinedProgress(_ signals: [Signal<Float, NoError>]) -> Signal<Float, NoError> {
    guard !signals.isEmpty else {
        return .single(1.0)
    }
    return combineLatest(signals)
    |> map { values -> Float in
        return values.reduce(0.0, +) / Float(values.count)
    }
}

/// Completes without a value once the account's demo videos are deleted.
private func patchgramClearDemoVideos(accountBasePath: String) -> Signal<Float, NoError> {
    return Signal { subscriber in
        DispatchQueue.global(qos: .userInitiated).async {
            PatchgramDemoVideoCache.removeAll(accountBasePath: accountBasePath)
            subscriber.putCompletion()
        }
        return EmptyDisposable
    }
}

func patchgramClearStorageAcrossAccounts(context: AccountContext, accounts: [AccountContext], peerId: EnginePeer.Id?, categories: [StorageUsageStats.CategoryKey], includeMessages: [EngineMessage], excludeMessages: [EngineMessage]) -> Signal<Float, NoError> {
    let targets = accounts.isEmpty ? [context] : accounts
    return patchgramCombinedProgress(targets.map { accountContext in
        let clearStorage = accountContext.engine.resources.clearStorage(peerId: peerId, categories: categories, includeMessages: includeMessages, excludeMessages: excludeMessages)
        guard peerId == nil, categories.contains(.misc) else {
            return clearStorage
        }
        // Before the rest, so that they are gone when the signal completes and the screen measures again.
        return patchgramClearDemoVideos(accountBasePath: accountContext.account.basePath)
        |> then(clearStorage)
    })
}

func patchgramClearStorageAcrossAccounts(context: AccountContext, accounts: [AccountContext], peerIds: Set<EnginePeer.Id>, includeMessages: [EngineMessage], excludeMessages: [EngineMessage]) -> Signal<Float, NoError> {
    let targets = accounts.isEmpty ? [context] : accounts
    return patchgramCombinedProgress(targets.map { accountContext in
        return accountContext.engine.resources.clearStorage(peerIds: peerIds, includeMessages: includeMessages, excludeMessages: excludeMessages)
    })
}
