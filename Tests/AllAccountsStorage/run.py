#!/usr/bin/env python3
"""Test production storage aggregation using account/peer/message identity stand-ins."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/TelegramUI/Components/StorageUsageScreen/Sources/PatchgramAllAccountsStorage.swift').read_text()
models = (root / 'submodules/TelegramCore/Sources/TelegramEngine/Resources/CollectCacheUsageStats.swift').read_text()
models = models[models.index('public final class StorageUsageStats {'):models.index('private extension StorageUsageStats {')]
item = source[source.index('struct PatchgramAccountStorageStats {'):source.index('func patchgramVisibleStorageAccounts(')]
functions = source[source.index('private func patchgramMerge('):source.index('private func patchgramCombinedProgress(')]
visibility = source[source.index('    |> map { active, data in') + len('    |> map { active, data in'):source.index('\n    }\n    |> distinctUntilChanged')]
collector = source[source.index('func patchgramCollectStorageUsageStatsAcrossAccounts('):source.index('private func patchgramMerge(')]
harness = '''
import Foundation
public enum EngineMessage { public typealias Id = Int64 }
public struct EnginePeer { public typealias Id = Int64; let id: Id; let label: String }
struct AccountId: Equatable { let int64: Int64 }
struct Account { let id: AccountId }
struct PatchgramSettings { var hiddenAccountIds: [Int64]; static var defaultSettings: Self { .init(hiddenAccountIds: []) } }
enum ApplicationSpecificSharedDataKeys { static let patchgramSettings = "settings" }
struct SettingsEntry { let settings: PatchgramSettings; func get<T>(_ type: T.Type) -> T? { settings as? T } }
struct SharedData { let entries: [String: SettingsEntry] }
var collectedAccountIds: [Int64] = []
enum NoError: Error {}
struct Signal<Value, Failure: Error> {
    let value: Value
    static func single(_ value: Value) -> Self { Self(value: value) }
}
infix operator |> : AdditionPrecedence
func |> <A, B>(lhs: A, rhs: (A) -> B) -> B { rhs(lhs) }
func map<A, B, E>(_ transform: @escaping (A) -> B) -> (Signal<A, E>) -> Signal<B, E> {
    return { .single(transform($0.value)) }
}
func take<T, E>(_ count: Int) -> (Signal<T, E>) -> Signal<T, E> { return { $0 } }
func combineLatest<T, E>(_ signals: [Signal<T, E>]) -> Signal<[T], E> { .single(signals.map { $0.value }) }
struct Resources {
    let id: Int64
    func collectStorageUsageStats() -> Signal<AllStorageUsageStats, NoError> {
        collectedAccountIds.append(id)
        return .single(AllStorageUsageStats(deviceAvailableSpace: 0, deviceFreeSpace: 0, totalStats: StorageUsageStats(categories: [:]), peers: [:]))
    }
}
struct Engine { let resources: Resources }
final class AccountContext {
    let id: Int64
    var account: Account { Account(id: AccountId(int64: id)) }
    var engine: Engine { Engine(resources: Resources(id: id)) }
    init(_ id: Int64) { self.id = id }
}
''' + models + item + functions + collector + '''
func visible(context: AccountContext, active: (primary: AccountContext?, [(Int64, AccountContext)]), data: SharedData) -> [AccountContext] {
''' + visibility + '''
}

func category(_ size: Int64, _ messages: [Int64: Int64] = [:]) -> StorageUsageStats.CategoryData {
    return .init(size: size, messages: messages)
}
func peer(_ id: Int64, _ label: String, _ categories: [StorageUsageStats.CategoryKey: StorageUsageStats.CategoryData]) -> AllStorageUsageStats.PeerStats {
    return .init(peer: EnginePeer(id: id, label: label), stats: StorageUsageStats(categories: categories))
}
func item(_ account: AccountContext, _ categories: [StorageUsageStats.CategoryKey: StorageUsageStats.CategoryData], _ peers: [Int64: AllStorageUsageStats.PeerStats], free: Int64 = 1000) -> PatchgramAccountStorageStats {
    return .init(context: account, stats: .init(deviceAvailableSpace: 2000, deviceFreeSpace: free, totalStats: StorageUsageStats(categories: categories), peers: peers))
}
let accountA = AccountContext(1)
let accountB = AccountContext(2)
let hiddenAccount = AccountContext(3)
// Execute the production visibility map body against successive live-primary snapshots.
let accountC = AccountContext(4)
let activeAccounts = [(accountA.id, accountA), (accountB.id, accountB), (accountC.id, accountC)]
func settings(_ ids: [Int64]) -> SharedData { SharedData(entries: ["settings": SettingsEntry(settings: PatchgramSettings(hiddenAccountIds: ids))]) }
let visibleA = visible(context: accountA, active: (accountA, activeAccounts), data: settings([2]))
precondition(visibleA.map { $0.id } == [1, 4])
let hiddenA = visible(context: accountA, active: (accountA, activeAccounts), data: settings([1, 2]))
precondition(hiddenA.map { $0.id } == [1, 4])
let switchedToC = visible(context: accountA, active: (accountC, activeAccounts), data: settings([1, 2]))
precondition(switchedToC.map { $0.id } == [4])
let missingPrimary = visible(context: accountA, active: (accountC, [(1, accountA), (2, accountB)]), data: settings([1, 2, 4]))
precondition(missingPrimary.map { $0.id } == [4])
let fallback = visible(context: accountA, active: (nil, activeAccounts), data: settings([1, 2]))
precondition(fallback.map { $0.id } == [1, 4])
let defaults = visible(context: accountA, active: (accountA, activeAccounts), data: SharedData(entries: [:]))
precondition(defaults.map { $0.id } == [1, 2, 4])
// Run the actual collector with synchronous Signal stand-ins and record resource reads.
for accounts in [visibleA, hiddenA, switchedToC, missingPrimary] {
    collectedAccountIds = []
    let collected = patchgramCollectStorageUsageStatsAcrossAccounts(accounts: accounts).value
    precondition(collectedAccountIds == accounts.map { $0.id })
    precondition(collected.map { $0.context.id } == accounts.map { $0.id })
    precondition(!collectedAccountIds.contains(2))
}
collectedAccountIds = []
precondition(patchgramCollectStorageUsageStatsAcrossAccounts(accounts: []).value.isEmpty)
precondition(collectedAccountIds.isEmpty)
print("PASS: hidden-account visibility, current hidden account, live primary changes, missing primary, fallback/default settings and no hidden-account stats reads")
let first = item(accountA, [.photos: category(100, [11: 100]), .files: category(40, [12: 40])], [
    7: peer(7, "first account", [.photos: category(100, [11: 100])]),
    8: peer(8, "only first", [.files: category(40, [12: 40])])
])
let second = item(accountB, [.photos: category(60, [11: 60]), .videos: category(80, [13: 80])], [
    7: peer(7, "second account", [.photos: category(60, [11: 60]), .videos: category(30, [13: 30])]),
    9: peer(9, "only second", [.videos: category(50, [14: 50])])
], free: 900)
let excluded = item(hiddenAccount, [.music: category(999, [15: 999])], [10: peer(10, "hidden", [.music: category(999, [15: 999])])])
let allItems = [first, second, excluded]
let supplied = allItems.filter { $0.context.id != hiddenAccount.id }
let result = patchgramMergedStorageUsageStats(supplied)
// A duplicate peer and message represent separate physical caches: sizes must sum.
precondition(result.totalStats.categories[.photos]?.size == 160)
precondition(result.totalStats.categories[.photos]?.messages[11] == 160)
precondition(result.peers[7]?.stats.categories[.photos]?.size == 160)
precondition(result.peers[7]?.stats.categories[.photos]?.messages[11] == 160)
precondition(result.peers[7]?.stats.categories[.videos]?.size == 30)
// Disjoint categories and peers survive aggregation.
precondition(result.totalStats.categories[.files]?.size == 40)
precondition(result.totalStats.categories[.videos]?.size == 80)
precondition(result.peers[8]?.stats.categories[.files]?.size == 40)
precondition(result.peers[9]?.stats.categories[.videos]?.size == 50)
precondition(result.peers.count == 3)
// No unsupplied account's data or ownership enters the result.
precondition(result.peers[10] == nil)
precondition(result.totalStats.categories[.music] == nil)
let owners = patchgramStorageAccountsByPeer(supplied)
precondition(owners[7] === accountA)
precondition(owners[8] === accountA)
precondition(owners[9] === accountB)
precondition(owners[10] == nil)
precondition(patchgramStorageAccountsByPeer([second, first])[7] === accountB)
precondition(result.peers[7]?.peer.label == "first account")
// Device space is one reading, never a sum across accounts.
precondition(result.deviceAvailableSpace == 2000)
precondition(result.deviceFreeSpace == 1000)
// Aggregation must not mutate either input's reference-backed stats.
precondition(first.stats.totalStats.categories[.photos]?.size == 100)
precondition(first.stats.peers[7]?.stats.categories[.photos]?.messages[11] == 100)
precondition(second.stats.totalStats.categories[.photos]?.size == 60)
let single = patchgramMergedStorageUsageStats([second])
precondition(single.totalStats.categories[.photos]?.size == 60)
precondition(single.peers[8] == nil)
let empty = patchgramMergedStorageUsageStats([])
precondition(empty.totalStats.categories.isEmpty && empty.peers.isEmpty)
precondition(empty.deviceAvailableSpace == 0 && empty.deviceFreeSpace == 0)
precondition(patchgramStorageAccountsByPeer([]).isEmpty)
print("PASS: duplicate caches sum, disjoint peers/categories, supplied accounts only, account routing, device space, immutable inputs and empty/single inputs")
'''
with tempfile.TemporaryDirectory(prefix='pg-all-storage-') as directory:
    path = Path(directory)
    (path / 'main.swift').write_text(harness)
    subprocess.run(['xcrun', 'swiftc', str(path / 'main.swift'), '-o', str(path / 'test')], check=True)
    subprocess.run([str(path / 'test')], check=True)
