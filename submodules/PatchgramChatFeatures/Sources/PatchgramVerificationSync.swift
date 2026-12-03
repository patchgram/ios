import Foundation
import PatchgramLegacyUI
import SwiftSignalKit
import TelegramCore

/// Downloads the same opaque snapshot for every account. Peer observation is local only.
public final class PatchgramVerificationSync {
    private let session: PatchgramBadgeFeedSession
    private let poll = MetaDisposable()
    private let fetch = MetaDisposable()
    private let lock = NSLock()
    private var fetching = false
    private var pendingForce = false
    private var lastCacheReset: TimeInterval = -Double.greatestFiniteMagnitude
    private var lastFetch: Double = -Double.greatestFiniteMagnitude
    private let isTest: Bool

    public init(engine: TelegramEngine) {
        self.isTest = engine.account.testingEnvironment
        self.session = PatchgramBadgeFeedSession(engine: engine)
        guard !self.isTest else { return }
        let cycle = deferred { [weak self] () -> Signal<Never, NoError> in
            self?.refreshFeed(force: false)
            return .complete()
        } |> then(Signal<Never, NoError>.complete() |> suspendAwareDelay(60.0 * 60.0, queue: Queue.concurrentDefaultQueue()))
        self.poll.set((engine.peers.loadCachedPatchgramVerifications() |> then(cycle |> restart)).start())
    }

    public func refreshBadge(telegramId: Int64, force: Bool = false) {
        self.session.refresh(telegramId: telegramId)
        // An explicit owner edit/purchase refresh fetches the shared feed, never /badge/:id.
        self.refreshFeed(force: force)
    }

    public func resetCache() {
        let now = ProcessInfo.processInfo.systemUptime
        self.lock.lock()
        guard now - self.lastCacheReset >= 60.0 else {
            self.lock.unlock()
            return
        }
        self.lastCacheReset = now
        self.lock.unlock()
        self.session.resetCacheOnNextUpdate()
        self.refreshFeed(force: true)
    }

    private func refreshFeed(force: Bool) {
        guard !self.isTest,
              let url = URL(string: PatchgramVerificationConfiguration.publicFeedURLString),
              url.scheme == "https", url.host?.isEmpty == false else { return }
        let now = CFAbsoluteTimeGetCurrent()
        self.lock.lock()
        if self.fetching {
            self.pendingForce = self.pendingForce || force
            self.lock.unlock()
            return
        }
        guard force || now - self.lastFetch >= 60.0 else { self.lock.unlock(); return }
        self.fetching = true
        self.lastFetch = now
        self.lock.unlock()
        var headers = PatchgramVerificationConfiguration.apiRequestHeaders ?? [:]
        if force { headers["Cache-Control"] = "no-cache" }
        self.fetch.set((patchgramAPIData(url: url.absoluteString, headers: headers)
        |> `catch` { _ -> Signal<Data, NoError> in .complete() }).start(next: { [weak self] data in
            self?.session.update(data: data, accepted: { learnMoreUrl, supporterDescription in
                if let learnMoreUrl { PatchgramVerificationConfiguration.updateLearnMoreURL(learnMoreUrl) }
                if let supporterDescription { PatchgramVerificationConfiguration.updateSupporterDescription(supporterDescription) }
            })
        }, completed: { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.fetching = false
            let refreshAgain = self.pendingForce
            self.pendingForce = false
            self.lock.unlock()
            if refreshAgain { self.refreshFeed(force: true) }
        }))
    }

    deinit {
        self.poll.dispose()
        self.fetch.dispose()
    }
}
