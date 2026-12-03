import Foundation
struct NoError: Error {}
struct Signal<Value, Failure: Error> {
    let value: Value
    static func single(_ value: Value) -> Self { Self(value: value) }
    func get() -> Self { self }
    func start(next: (Value) -> Void) { next(value) }
}
infix operator |> : AdditionPrecedence
func |> <A, B>(value: A, transform: (A) -> B) -> B { transform(value) }
func take<V>(_ count: Int) -> (Signal<V, NoError>) -> Signal<V, NoError> { { $0 } }
func map<A, B>(_ transform: @escaping (A) -> B) -> (Signal<A, NoError>) -> Signal<B, NoError> { { .single(transform($0.value)) } }
func mapToSignal<A, B>(_ transform: @escaping (A) -> Signal<B, NoError>) -> (Signal<A, NoError>) -> Signal<B, NoError> { { transform($0.value) } }
func deliverOnMainQueue<V>(_ signal: Signal<V, NoError>) -> Signal<V, NoError> { signal }
func combineLatest<A, B, C>(_ a: Signal<A, NoError>, _ b: Signal<B, NoError>, _ c: Signal<C, NoError>) -> Signal<(A, B, C), NoError> { .single((a.value, b.value, c.value)) }
struct UNNotificationPresentationOptions: OptionSet {
    let rawValue: Int
    static let banner = Self(rawValue: 1)
    static let list = Self(rawValue: 2)
}
class UNUserNotificationCenter {}
struct UNNotification { let request: Request }
struct Request { let content: Content }
struct Content { let userInfo: [String: String] }
typealias AccountRecordId = Int64
struct PeerId {
    let id: SelfId
    struct SelfId { let value: Int64; func _internalGetInt64Value() -> Int64 { value } }
}
struct Account { let id: Int64; let peerId: PeerId }
struct AccountContext { let account: Account }
struct ApplicationContext { let context: AccountContext }
struct PatchgramSettings {
    var notificationsDisabledAccounts: Set<Int64> = []
    static let defaultSettings = Self()
}
struct Entry {
    let settings: PatchgramSettings
    func get(_ type: PatchgramSettings.Type) -> PatchgramSettings { settings }
}
struct SharedData { let entries: [Int: Entry] }
enum ApplicationSpecificSharedDataKeys { static let patchgramSettings = 1 }
struct AccountManager {
    let data: SharedData
    func sharedData(keys: [Int]) -> Signal<SharedData, NoError> { .single(data) }
}
struct SharedContext {
    let accountManager: AccountManager
    let activeAccountContexts: Signal<(AccountContext?, [(Int64, AccountContext, Bool)], Bool), NoError>
}
struct SharedApplicationContext { let sharedContext: SharedContext }
var destination: Int64? = 202
func accountIdFromNotification(_ notification: UNNotification, sharedContext: Signal<SharedApplicationContext, NoError>) -> Signal<Int64?, NoError> { .single(destination) }
class Delegate {
    var contextValue: ApplicationContext?
    let sharedContextPromise: Signal<SharedApplicationContext, NoError>
    init(disabled: Set<Int64>, active: Int64? = 101) {
        let accounts = [(Int64(101), AccountContext(account: Account(id: 101, peerId: PeerId(id: .init(value: 11)))), false), (Int64(202), AccountContext(account: Account(id: 202, peerId: PeerId(id: .init(value: 22)))), false)]
        self.contextValue = active.flatMap { id in accounts.first(where: { $0.0 == id }).map { ApplicationContext(context: $0.1) } }
        self.sharedContextPromise = .single(SharedApplicationContext(sharedContext: SharedContext(accountManager: AccountManager(data: SharedData(entries: [1: Entry(settings: PatchgramSettings(notificationsDisabledAccounts: disabled))])), activeAccountContexts: .single((accounts[0].1, accounts, false)))))
    }
    // PRODUCTION_CALLBACK
}
func check(_ name: String, disabled: Set<Int64>, active: Int64? = 101, target: Int64? = 202, url: Bool = false, expected: UNNotificationPresentationOptions) {
    destination = target
    var outputs: [UNNotificationPresentationOptions] = []
    Delegate(disabled: disabled, active: active).userNotificationCenter(UNUserNotificationCenter(), willPresent: UNNotification(request: Request(content: Content(userInfo: url ? ["url": "test"] : [:]))), withCompletionHandler: { outputs.append($0) })
    guard outputs == [expected] else { fatalError("FAIL: \(name): expected one completion with \(expected), got \(outputs)") }
}
check("disabled secondary account is silent", disabled: [22], expected: [])
check("enabled secondary account presents", disabled: [11], expected: [.banner, .list])
check("current account uses in-app presentation", disabled: [], target: 101, expected: [])
check("disabled current account URL is silent", disabled: [11], target: 101, url: true, expected: [])
check("enabled current account URL presents", disabled: [], target: 101, url: true, expected: [.banner, .list])
check("unknown account completes silently", disabled: [], target: nil, expected: [])
check("missing application context completes silently", disabled: [], active: nil, expected: [])
check("record id must not be compared to peer id", disabled: [202], expected: [.banner, .list])
print("PASS: 8 foreground notification delivery cases")
