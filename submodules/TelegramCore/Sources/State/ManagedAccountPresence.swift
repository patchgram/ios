import Foundation
internal import TelegramApi
import Postbox
import SwiftSignalKit
import MtProtoKit

private typealias SignalKitTimer = SwiftSignalKit.Timer


private final class AccountPresenceManagerImpl {
    private let queue: Queue
    private let network: Network
    let isPerformingUpdate = ValuePromise<Bool>(false, ignoreRepeated: true)
    
    private var shouldKeepOnlinePresenceDisposable: Disposable?
    private let currentRequestDisposable = MetaDisposable()
    private var onlineTimer: SignalKitTimer?
    
    private var wasOnline: Bool = false
    private var wasKeepingOnlinePresence: Bool = false
    private var didUpdatePresence: Bool = false
    private var wasReassertingOffline: Bool = false

    init(queue: Queue, shouldKeepOnlinePresence: Signal<Bool, NoError>, network: Network) {
        self.queue = queue
        self.network = network
        
        self.shouldKeepOnlinePresenceDisposable = (combineLatest(
            queue: self.queue,
            shouldKeepOnlinePresence |> distinctUntilChanged,
            PatchgramRuntime.presenceGateSignal
        )).start(next: { [weak self] shouldKeepOnlinePresence, gate in
            guard let `self` = self else {
                return
            }
            // The gate holds the presence offline not only while "Always offline" is in effect but
            // also while the app has not yet read the setting, or while this device's Premium lease
            // is waiting to be renewed (every cold launch). Deciding on the effective setting alone
            // announced the account online for the length of that renewal on every launch.
            let isOnline = shouldKeepOnlinePresence && !gate.holdsOffline
            // With "Always offline" the announced state is offline in every combination,
            // so `wasOnline` never changes again and a single request at startup would
            // have to stand for the whole session. That is not enough: the server can
            // still hold this account online on its own — a status from a previous
            // session that has not expired yet, or an action taken from this one — and
            // nothing would ever correct it. So re-assert the offline state on every
            // change of the presence intent as well. Above all that covers the account
            // ceasing to be the foreground one (a switch to another account, or the app
            // going to the background), which is exactly where the stock client pushes
            // the account to "last seen just now" and where an account otherwise stays
            // stuck showing as online.
            let presenceIntentChanged = self.wasKeepingOnlinePresence != shouldKeepOnlinePresence
            self.wasKeepingOnlinePresence = shouldKeepOnlinePresence
            let reassertBegan = gate.reassertsOffline && !self.wasReassertingOffline
            self.wasReassertingOffline = gate.reassertsOffline
            if self.wasOnline != isOnline || (gate.reassertsOffline && (!self.didUpdatePresence || presenceIntentChanged || reassertBegan)) {
                self.wasOnline = isOnline
                self.didUpdatePresence = true
                self.updatePresence(isOnline)
            }
        })
    }
    
    deinit {
        assert(self.queue.isCurrent())
        self.shouldKeepOnlinePresenceDisposable?.dispose()
        self.currentRequestDisposable.dispose()
        self.onlineTimer?.invalidate()
    }
    
    private func updatePresence(_ isOnline: Bool) {
        var isOnline = isOnline
        // Patchgram "Always offline": never announce an online presence. Checked again
        // here because the 30 s online timer re-enters without going through the gate's
        // signal; the request path in Network holds the same line for any other caller.
        if isOnline && PatchgramRuntime.holdsOfflinePresence {
            isOnline = false
        }
        let request: Signal<Api.Bool, MTRpcError>
        if isOnline {
            let timer = SignalKitTimer(timeout: 30.0, repeat: false, completion: { [weak self] in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.updatePresence(true)
            }, queue: self.queue)
            self.onlineTimer = timer
            timer.start()
            request = self.network.request(Api.functions.account.updateStatus(offline: .boolFalse))
        } else {
            self.onlineTimer?.invalidate()
            self.onlineTimer = nil
            request = self.network.request(Api.functions.account.updateStatus(offline: .boolTrue))
        }
        self.isPerformingUpdate.set(true)
        self.currentRequestDisposable.set((request
        |> `catch` { _ -> Signal<Api.Bool, NoError> in
            return .single(.boolFalse)
        }
        |> deliverOn(self.queue)).start(completed: { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.isPerformingUpdate.set(false)
        }))
    }
}

final class AccountPresenceManager {
    private let queue = Queue()
    private let impl: QueueLocalObject<AccountPresenceManagerImpl>
    
    init(shouldKeepOnlinePresence: Signal<Bool, NoError>, network: Network) {
        let queue = self.queue
        self.impl = QueueLocalObject(queue: self.queue, generate: {
            return AccountPresenceManagerImpl(queue: queue, shouldKeepOnlinePresence: shouldKeepOnlinePresence, network: network)
        })
    }
    
    func isPerformingUpdate() -> Signal<Bool, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.isPerformingUpdate.get().start(next: { value in
                    subscriber.putNext(value)
                }))
            }
            return disposable
        }
    }
}
