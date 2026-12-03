import Foundation

public enum StarGift {
    public struct UniqueGift: Codable, Equatable { let id: Int64 }
}
final class Disposable { func dispose() {} }
final class DisposableSet {
    func add(_ value: Disposable) {}
    func dispose() {}
}
final class Signal<Value> {
    var listeners: [(Value) -> Void] = []
    func start(next: @escaping (Value) -> Void) -> Disposable { listeners.append(next); return Disposable() }
    func emit(_ value: Value) { listeners.forEach { $0(value) } }
}
infix operator |> : AdditionPrecedence
func |> <Value>(lhs: Signal<Value>, rhs: (Signal<Value>) -> Signal<Value>) -> Signal<Value> { rhs(lhs) }
func deliverOnMainQueue<Value>(_ signal: Signal<Value>) -> Signal<Value> { signal }
struct StubQueue { static func mainQueue() -> StubQueue { StubQueue() } }
enum SwiftSignalKit {
    final class Timer {
        static weak var last: Timer?
        let completion: () -> Void
        init(timeout: Double, repeat: Bool, completion: @escaping () -> Void, queue: StubQueue) { self.completion = completion; Self.last = self }
        func start() {}
        func invalidate() {}
    }
}
struct PeerEmojiStatus { let id: Int64; let expirationDate: Int32? }
struct EnginePeer { let emojiStatus: PeerEmojiStatus? }
enum WalletGiftStatus {
    static func giftId(status: PeerEmojiStatus?) -> Int64? { status?.id }
}
enum TelegramEngine { enum EngineData { enum Item { enum Peer { struct Peer { init(id: Int64) {} } } } } }
struct AccountId { let int64: Int64 }
struct Account { let id: AccountId; let peerId: Int64 }
final class Engine {
    final class DataSource {
        let peer = Signal<EnginePeer?>()
        func subscribe(_ item: TelegramEngine.EngineData.Item.Peer.Peer) -> Signal<EnginePeer?> { peer }
    }
    let data = DataSource()
}
struct Entry {
    let settings: PatchgramSettings
    func get<T>(_ type: T.Type) -> T? { settings as? T }
}
struct SharedData { let entries: [Int: Entry] }
enum ApplicationSpecificSharedDataKeys { static let patchgramSettings = 1 }
struct PatchgramSettings {
    var moneyAppearanceByAccount: [String: PatchgramMoneyAppearance] = [:]
    static let defaultSettings = PatchgramSettings()
}
final class AccountManager {
    let changes = Signal<SharedData>()
    let settingsChanges = Signal<PatchgramSettings>()
    func sharedData(keys: [Int]) -> Signal<SharedData> { changes }
}
func patchgramSettingsSignal(accountManager: AccountManager) -> Signal<PatchgramSettings> { accountManager.settingsChanges }
final class SharedContext { let accountManager = AccountManager() }
public final class AccountContext {
    let account: Account
    let sharedContext = SharedContext()
    let engine = Engine()
    init(id: Int64) { account = Account(id: AccountId(int64: id), peerId: id + 100) }
    func settings(_ values: [String: PatchgramMoneyAppearance]) {
        let settings = PatchgramSettings(moneyAppearanceByAccount: values)
        sharedContext.accountManager.changes.emit(SharedData(entries: [1: Entry(settings: settings)]))
        sharedContext.accountManager.settingsChanges.emit(settings)
    }
}
final class ProfileGiftsContext {
    enum Filter { case All }
    enum DataState { case loading; case ready(canLoadMore: Bool, nextOffset: String?) }
    enum Gift { case unique(StarGift.UniqueGift); case other }
    struct Item { let gift: Gift }
    struct State { let gifts: [Item]; let dataState: DataState; let inventoryLoadSucceeded: Bool }
    static var instances: [ProfileGiftsContext] = []
    let state = Signal<State>()
    var loads = 0
    var reloads = 0
    init(account: Account, peerId: Int64, collectionId: Int64?, filter: Filter, limit: Int) { Self.instances.append(self) }
    func loadAll() { loads += 1 }
    func reload() { reloads += 1 }
    func emit(_ ids: [Int64], succeeded: Bool) {
        state.emit(State(gifts: ids.map { Item(gift: .unique(StarGift.UniqueGift(id: $0))) }, dataState: succeeded ? .ready(canLoadMore: false, nextOffset: nil) : .loading, inventoryLoadSucceeded: succeeded))
    }
}
