import Foundation
import CoreFoundation
import SwiftSignalKit

typealias UIBackgroundTaskIdentifier = Int
extension Int { static var invalid: Int { -1 } }
typealias AccountRecordId = Int
enum TelegramAccountManagerTypes {}
struct EmptyTasks { var pendingMessageCount = 0; var pendingStoryCount = 0 }
struct AccountTasks {
    var isEmpty = true
    var activeCalls = false
    var importantTasks = EmptyTasks()
    var backgroundLocation = false
    var backgroundAudio = false
    var backgroundDownloads = false
    var patchgramAwaitingInitialPeer = false
}
enum ServiceMode { case always, never }
final class ValueSink<T> { func set(_ value: Signal<T, NoError>) {} }
final class StorageGate {
    var enabled = true
    var completions: [() -> Void] = []
    var onDisable: ((StorageGate) -> Void)?
    func setCanBeginTransactions(_ value: Bool, afterTransactionIfRunning: @escaping () -> Void = {}) {
        enabled = value
        completions.append(afterTransactionIfRunning)
        if !value { onDisable?(self) }
    }
    func drain() { let callbacks = completions; completions.removeAll(); callbacks.forEach { $0() } }
}
final class AccountManager<T> {
    let storage = StorageGate()
    func setCanBeginTransactions(_ value: Bool, afterTransactionIfRunning: @escaping () -> Void = {}) {
        storage.setCanBeginTransactions(value, afterTransactionIfRunning: afterTransactionIfRunning)
    }
}
final class Account {
    let id: AccountRecordId
    let postbox = StorageGate()
    let shouldBeServiceTaskMaster = ValueSink<ServiceMode>()
    let shouldExplicitelyKeepWorkerConnections = ValueSink<Bool>()
    let shouldKeepOnlinePresence = ValueSink<Bool>()
    let shouldKeepBackgroundDownloadConnections = ValueSink<Bool>()
    init(id: Int) { self.id = id }
}
enum PatchgramRuntime { static let saveDeletedMessages = false }
final class Logger { static let shared = Logger(); func log(_ category: String, _ text: String) {} }

// PRODUCTION_COMPLETION

final class WakeupFixture {
    let accountManager = AccountManager<TelegramAccountManagerTypes>()
    var ended: [Int] = []
    var nextId = 100
    var grantsTime = true
    var timeAfterGrant: Double?
    var grantNames: [String] = []
    var expirations: [Int: () -> Void] = [:]
    lazy var beginBackgroundTask: (String, @escaping () -> Void) -> Int? = { [unowned self] name, expiration in
        guard self.grantsTime else { return nil }
        self.grantNames.append(name)
        if let time = self.timeAfterGrant { self.remainingTime = time }
        self.nextId += 1
        self.expirations[self.nextId] = expiration
        return self.nextId
    }
    lazy var endBackgroundTask: (Int) -> Void = { [unowned self] id in self.ended.append(id) }
    var remainingTime = 30.0
    lazy var backgroundTimeRemaining: () -> Double = { [unowned self] in self.remainingTime }
    let acquireIdleExtension: () -> Disposable? = { nil }
    var inForeground = false
    var hasActiveAudioSession = false
    var activeExplicitExtensionTimer: SwiftSignalKit.Timer?
    var activeExplicitExtensionTask: Int?
    var allowBackgroundTimeExtensionDeadline: Double?
    var allowBackgroundTimeExtensionDeadlineTimer: SwiftSignalKit.Timer?
    var isInBackgroundExtension = false
    var currentTask: (Int, Double, SwiftSignalKit.Timer)?
    var currentExternalCompletion: (() -> Void, SwiftSignalKit.Timer)?
    var currentExternalCompletionValidationTimer: SwiftSignalKit.Timer?
    var keepIdleDisposable: Disposable?
    var silenceAudioRenderer: Int?
    var accountsAndTasks: [(Account, Bool, AccountTasks)] = []
    var backgroundProcessingTaskId: String?
    var backgroundProcessingTaskLaunched = false
    var backgroundStoryProcessingTaskId: String?
    var backgroundStoryProcessingTaskLaunched = false
    // PRODUCTION_EXTRA_PROPERTIES
    // PRODUCTION_LIFECYCLE
}

var wakeupFailures: [String] = []
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { wakeupFailures.append(message); print("FAIL: \(message)") }
}
func flushMain() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
func currentTask(_ fixture: WakeupFixture, id: Int) {
    fixture.currentTask = (id, CFAbsoluteTimeGetCurrent(), SwiftSignalKit.Timer(timeout: 30.0, repeat: false, completion: {}, queue: .mainQueue()))
    fixture.isInBackgroundExtension = true
}
