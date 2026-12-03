import Foundation
import BackgroundTasks
import AVFAudio
import UIKit
import SwiftSignalKit
import TelegramCore
import TelegramCallsUI
import AccountContext
import UniversalMediaPlayer
import TelegramAudio
import TelegramPresentationData
import TelegramUIPreferences
import PatchgramPreferences

private struct AccountTasks {
    let stateSynchronization: Bool
    let importantTasks: AccountRunningImportantTasks
    let backgroundLocation: Bool
    let backgroundDownloads: Bool
    let backgroundAudio: Bool
    let activeCalls: Bool
    let watchTasks: Bool
    let userInterfaceInUse: Bool
    // Patchgram: the account's postbox does not hold the account's own user yet — a freshly
    // restored keychain-backup account, whose postbox starts empty. Deliberately not part of
    // `isEmpty`: it grants a foreground connection (see `updateAccounts`), never background time.
    let patchgramAwaitingInitialPeer: Bool

    var isEmpty: Bool {
        if self.stateSynchronization {
            return false
        }
        if !self.importantTasks.isEmpty {
            return false
        }
        if self.backgroundLocation {
            return false
        }
        if self.backgroundDownloads {
            return false
        }
        if self.backgroundAudio {
            return false
        }
        if self.activeCalls {
            return false
        }
        if self.watchTasks {
            return false
        }
        if self.userInterfaceInUse {
            return false
        }
        return true
    }
}

private let backgroundTaskSubmissionDelay: Double = 10.0

private struct PendingMediaUploadKey: Hashable {
    let accountId: AccountRecordId
    let messageId: EngineMessage.Id
}

private struct PendingStoryUploadKey: Hashable {
    let accountId: AccountRecordId
    let stableId: Int32
}

private final class WakeupCompletion {
    private var action: (() -> Void)?

    init(_ action: @escaping () -> Void) {
        self.action = action
    }

    var isCompleted: Bool {
        return self.action == nil
    }

    func complete() {
        assert(Queue.mainQueue().isCurrent())
        let action = self.action
        self.action = nil
        action?()
    }
}

public final class SharedWakeupManager {
    private let accountManager: AccountManager<TelegramAccountManagerTypes>
    private let beginBackgroundTask: (String, @escaping () -> Void) -> UIBackgroundTaskIdentifier?
    private let endBackgroundTask: (UIBackgroundTaskIdentifier) -> Void
    private let backgroundTimeRemaining: () -> Double
    private let acquireIdleExtension: () -> Disposable?
    
    private var enableBackgroundTasks: Bool = false
    private let presentationData: () -> PresentationData?
    
    private var inForeground: Bool = false
    private var hasActiveAudioSession: Bool = false
    private var activeExplicitExtensionTimer: SwiftSignalKit.Timer?
    private var activeExplicitExtensionTask: UIBackgroundTaskIdentifier?
    private var allowBackgroundTimeExtensionDeadline: Double?
    private var allowBackgroundTimeExtensionDeadlineTimer: SwiftSignalKit.Timer?
    private var isInBackgroundExtension: Bool = false
    private var backgroundTaskCompletions: [UIBackgroundTaskIdentifier: WakeupCompletion] = [:]
    private var backgroundTimeExpired = false
    
    private var accountSettingsDisposable: Disposable?
    private var inForegroundDisposable: Disposable?
    private var hasActiveAudioSessionDisposable: Disposable?
    private var tasksDisposable: Disposable?
    private var pendingMediaUploadsDisposable: Disposable?
    private var pendingStoryUploadsDisposable: Disposable?
    private var patchgramChatLinksDisposable: Disposable?
    private var patchgramChatLinksCleanupDisposable: Disposable?
    private var patchgramChatLinks: [PatchgramChatLink] = []
    private var patchgramSaveDeletedMessagesDisposable: Disposable?
    private var currentTask: (UIBackgroundTaskIdentifier, Double, SwiftSignalKit.Timer)?
    private var currentExternalCompletion: (() -> Void, SwiftSignalKit.Timer)?
    private var currentExternalCompletionValidationTimer: SwiftSignalKit.Timer?
    
    private var managedPausedInBackgroundPlayer: Disposable?
    private var keepIdleDisposable: Disposable?
    private var silenceAudioRenderer: MediaPlayerAudioRenderer?
    
    private var accountsAndTasks: [(Account, Bool, AccountTasks)] = []
    
    private var pendingMediaUploadsByKey: [PendingMediaUploadKey: Float] = [:]
    private var backgroundProcessingTaskProgressByKey: [PendingMediaUploadKey: Float] = [:]
    private var nextBackgroundProcessingTaskId: Int = 0
    private var backgroundProcessingTaskId: String?
    private var backgroundProcessingTaskLaunched: Bool = false
    private var backgroundProcessingTaskCancellationRequestedByApp: Bool = false
    private var pendingBackgroundProcessingTaskTimer: SwiftSignalKit.Timer?

    private var pendingStoryUploadsByKey: [PendingStoryUploadKey: Float] = [:]
    private var pendingStoryUploadStatusesByKey: [PendingStoryUploadKey: PendingStoryUploadStatus] = [:]
    private var backgroundStoryProcessingTaskProgressByKey: [PendingStoryUploadKey: Float] = [:]
    private var nextBackgroundStoryProcessingTaskId: Int = 0
    private var backgroundStoryProcessingTaskId: String?
    private var backgroundStoryProcessingTaskLaunched: Bool = false
    private var backgroundStoryProcessingTaskCancellationRequestedByApp: Bool = false
    private var pendingBackgroundStoryProcessingTaskTimer: SwiftSignalKit.Timer?

    public init(accountManager: AccountManager<TelegramAccountManagerTypes>, beginBackgroundTask: @escaping (String, @escaping () -> Void) -> UIBackgroundTaskIdentifier?, endBackgroundTask: @escaping (UIBackgroundTaskIdentifier) -> Void, backgroundTimeRemaining: @escaping () -> Double, acquireIdleExtension: @escaping () -> Disposable?, activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account)]), NoError>, liveLocationPolling: Signal<AccountRecordId?, NoError>, watchTasks: Signal<AccountRecordId?, NoError>, inForeground: Signal<Bool, NoError>, hasActiveAudioSession: Signal<Bool, NoError>, notificationManager: SharedNotificationManager?, mediaManager: MediaManager, callManager: PresentationCallManager?, accountUserInterfaceInUse: @escaping (AccountRecordId) -> Signal<Bool, NoError>, presentationData: @escaping () -> PresentationData?) {
        assert(Queue.mainQueue().isCurrent())
        
        self.accountManager = accountManager
        self.beginBackgroundTask = beginBackgroundTask
        self.endBackgroundTask = endBackgroundTask
        self.backgroundTimeRemaining = backgroundTimeRemaining
        self.acquireIdleExtension = acquireIdleExtension
        self.presentationData = presentationData
        
        #if !targetEnvironment(macCatalyst)
        self.accountSettingsDisposable = (activeAccounts
        |> mapToSignal { activeAccounts -> Signal<Bool, NoError> in
            guard let account = activeAccounts.primary else {
                return .single(false)
            }
            return account.postbox.transaction { transaction -> Bool in
                guard let data = currentAppConfiguration(transaction: transaction).data else {
                    return false
                }
                if data["ios_killswitch_disable_bgtasks"] != nil {
                    return false
                }
                return true
            }
        }
        |> deliverOnMainQueue
        |> distinctUntilChanged).startStrict(next: { [weak self] isEnabled in
            guard let self else {
                return
            }
            self.enableBackgroundTasks = isEnabled
        })
        #endif
        
        self.inForegroundDisposable = (inForeground
        |> deliverOnMainQueue).startStrict(next: { [weak self] value in
            guard let strongSelf = self else {
                return
            }
            strongSelf.inForeground = value
            if value {
                strongSelf.backgroundTimeExpired = false
                strongSelf.activeExplicitExtensionTimer?.invalidate()
                strongSelf.activeExplicitExtensionTimer = nil
                if let activeExplicitExtensionTask = strongSelf.activeExplicitExtensionTask {
                    strongSelf.activeExplicitExtensionTask = nil
                    strongSelf.completionForBackgroundTask(activeExplicitExtensionTask).complete()
                }
                strongSelf.allowBackgroundTimeExtensionDeadlineTimer?.invalidate()
                strongSelf.allowBackgroundTimeExtensionDeadlineTimer = nil
                strongSelf.pendingBackgroundProcessingTaskTimer?.invalidate()
                strongSelf.pendingBackgroundProcessingTaskTimer = nil
                strongSelf.pendingBackgroundStoryProcessingTaskTimer?.invalidate()
                strongSelf.pendingBackgroundStoryProcessingTaskTimer = nil
            }
            #if !targetEnvironment(macCatalyst)
            strongSelf.updateBackgroundProcessingTaskStateFromPendingMediaUploads()
            strongSelf.updateBackgroundProcessingTaskStateFromPendingStoryUploads()
            #endif
            strongSelf.checkTasks()
        })
        
        self.hasActiveAudioSessionDisposable = (hasActiveAudioSession
        |> deliverOnMainQueue).startStrict(next: { [weak self] value in
            guard let strongSelf = self else {
                return
            }
            strongSelf.hasActiveAudioSession = value
            strongSelf.checkTasks()
        })
        
        // Wait a moment before dropping: when a playlist moves on to its next item, the finished item
        // reports paused until the next one starts, and dropping right away closed the audio output
        // between two items (on CarPlay with the device locked, the next item then stayed silent).
        self.managedPausedInBackgroundPlayer = (combineLatest(queue: .mainQueue(), mediaManager.activeGlobalMediaPlayerAccountId, inForeground)
        |> mapToSignal { accountAndActive, inForeground -> Signal<Void, NoError> in
            if !inForeground, let accountAndActive = accountAndActive, !accountAndActive.1 {
                return .single(Void()) |> delay(0.5, queue: .mainQueue())
            } else {
                return .complete()
            }
        }).startStrict(next: { [weak mediaManager] _ in
            guard let mediaManager = mediaManager else {
                return
            }
            mediaManager.audioSession.dropAll()
        })
        
        self.tasksDisposable = (activeAccounts
        |> deliverOnMainQueue
        |> mapToSignal { primary, accounts -> Signal<[(Account, Bool, AccountTasks)], NoError> in
            let signals: [Signal<(Account, Bool, AccountTasks), NoError>] = accounts.map { _, account in
                let hasActiveMedia = mediaManager.activeGlobalMediaPlayerAccountId
                |> map { idAndStatus -> Bool in
                    if let (id, isPlaying) = idAndStatus {
                        return id == account.id && isPlaying
                    } else {
                        return false
                    }
                }
                |> distinctUntilChanged
                let isPlayingBackgroundAudio = combineLatest(queue: .mainQueue(), hasActiveMedia, hasActiveAudioSession)
                |> map { hasActiveMedia, hasActiveAudioSession -> Bool in
                    return hasActiveMedia && hasActiveAudioSession
                }
                |> distinctUntilChanged
                
                let hasActiveCalls = (callManager?.currentCallSignal ?? .single(nil))
                |> map { call in
                    return call?.context.account.id == account.id
                }
                |> distinctUntilChanged
                
                let hasActiveGroupCalls = (callManager?.currentGroupCallSignal ?? .single(nil))
                |> map { call -> Bool in
                    guard let call else {
                        return false
                    }
                    switch call {
                    case let .conferenceSource(conferenceSource):
                        return conferenceSource.context.account.id == account.id
                    case let .group(groupCall):
                        return groupCall.accountContext.account.id == account.id
                    }
                }
                |> distinctUntilChanged
                
                let keepUpdatesForCalls = combineLatest(queue: .mainQueue(), hasActiveCalls, hasActiveGroupCalls)
                |> map { hasActiveCalls, hasActiveGroupCalls -> Bool in
                    return hasActiveCalls || hasActiveGroupCalls
                }
                |> distinctUntilChanged
                
                let isPlayingBackgroundActiveCall = combineLatest(queue: .mainQueue(), hasActiveCalls, hasActiveGroupCalls, hasActiveAudioSession)
                |> map { hasActiveCalls, hasActiveGroupCalls, hasActiveAudioSession -> Bool in
                    return (hasActiveCalls || hasActiveGroupCalls) && hasActiveAudioSession
                }
                |> distinctUntilChanged
                
                let hasActiveAudio = combineLatest(queue: .mainQueue(), isPlayingBackgroundAudio, isPlayingBackgroundActiveCall)
                |> map { isPlayingBackgroundAudio, isPlayingBackgroundActiveCall in
                    return isPlayingBackgroundAudio || isPlayingBackgroundActiveCall
                }
                |> distinctUntilChanged
                
                let hasActiveLiveLocationPolling = liveLocationPolling
                |> map { id in
                    return id == account.id
                }
                |> distinctUntilChanged
                
                let hasWatchTasks = watchTasks
                |> map { id in
                    return id == account.id
                }
                |> distinctUntilChanged
                
                let userInterfaceInUse = accountUserInterfaceInUse(account.id)

                // Patchgram: an account restored from a keychain backup starts with an empty
                // postbox — it does not even hold its own user. Only the primary account is granted
                // a connection in the foreground, so a non-primary restored account would never
                // sync, and `activeAccountsWithInfo` filters accounts without a self peer, leaving
                // it invisible in every account list. Flag it until the first sync delivers the
                // peer, so `updateAccounts` keeps its connection alive while the app is open.
                let awaitingInitialPeer = TelegramEngine(account: account).data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId))
                |> map { peer -> Bool in
                    return peer == nil
                }
                |> distinctUntilChanged

                return combineLatest(queue: .mainQueue(), account.importantTasksRunning, notificationManager?.isPollingState(accountId: account.id) ?? .single(false), hasActiveAudio, keepUpdatesForCalls, hasActiveLiveLocationPolling, hasWatchTasks, userInterfaceInUse, awaitingInitialPeer)
                |> map { importantTasksRunning, isPollingState, hasActiveAudio, keepUpdatesForCalls, hasActiveLiveLocationPolling, hasWatchTasks, userInterfaceInUse, awaitingInitialPeer -> (Account, Bool, AccountTasks) in
                    return (account, primary?.id == account.id, AccountTasks(stateSynchronization: isPollingState, importantTasks: importantTasksRunning, backgroundLocation: hasActiveLiveLocationPolling, backgroundDownloads: false, backgroundAudio: hasActiveAudio, activeCalls: keepUpdatesForCalls, watchTasks: hasWatchTasks, userInterfaceInUse: userInterfaceInUse, patchgramAwaitingInitialPeer: awaitingInitialPeer))
                }
            }
            return combineLatest(signals)
        }
        |> deliverOnMainQueue).startStrict(next: { [weak self] accountsAndTasks in
            guard let strongSelf = self else {
                return
            }
            strongSelf.accountsAndTasks = accountsAndTasks
            strongSelf.checkTasks()
        })
        
        #if !targetEnvironment(macCatalyst)
        self.pendingMediaUploadsDisposable = (activeAccounts
        |> deliverOnMainQueue
        |> mapToSignal { _, accounts -> Signal<[PendingMediaUploadKey: Float], NoError> in
            if accounts.isEmpty {
                return .single([:])
            }
            let signals: [Signal<[PendingMediaUploadKey: Float], NoError>] = accounts.map { accountId, account in
                return account.pendingMessageManager.pendingMediaUploads
                |> map { pendingMediaUploads in
                    var result: [PendingMediaUploadKey: Float] = [:]
                    result.reserveCapacity(pendingMediaUploads.count)
                    for (messageId, progress) in pendingMediaUploads {
                        result[PendingMediaUploadKey(accountId: accountId, messageId: messageId)] = progress
                    }
                    return result
                }
            }
            return combineLatest(signals)
            |> map { values in
                var result: [PendingMediaUploadKey: Float] = [:]
                for value in values {
                    for (key, progress) in value {
                        result[key] = progress
                    }
                }
                return result
            }
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).startStrict(next: { [weak self] pendingMediaUploadsByKey in
            guard let strongSelf = self else {
                return
            }
            strongSelf.pendingMediaUploadsByKey = pendingMediaUploadsByKey
            strongSelf.updateBackgroundProcessingTaskStateFromPendingMediaUploads()
        })
        
        self.pendingStoryUploadsDisposable = (activeAccounts
        |> deliverOnMainQueue
        |> mapToSignal { _, accounts -> Signal<[PendingStoryUploadKey: PendingStoryUploadStatus], NoError> in
            if accounts.isEmpty {
                return .single([:])
            }
            let signals: [Signal<[PendingStoryUploadKey: PendingStoryUploadStatus], NoError>] = accounts.map { accountId, account in
                return TelegramEngine(account: account).messages.pendingStoryUploadStatuses()
                |> map { pendingStoryUploadStatuses in
                    var result: [PendingStoryUploadKey: PendingStoryUploadStatus] = [:]
                    result.reserveCapacity(pendingStoryUploadStatuses.count)
                    for (stableId, status) in pendingStoryUploadStatuses {
                        result[PendingStoryUploadKey(accountId: accountId, stableId: stableId)] = status
                    }
                    return result
                }
            }
            return combineLatest(signals)
            |> map { values in
                var result: [PendingStoryUploadKey: PendingStoryUploadStatus] = [:]
                for value in values {
                    for (key, status) in value {
                        result[key] = status
                    }
                }
                return result
            }
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).startStrict(next: { [weak self] pendingStoryUploadStatusesByKey in
            guard let strongSelf = self else {
                return
            }
            strongSelf.pendingStoryUploadStatusesByKey = pendingStoryUploadStatusesByKey
            
            var pendingStoryUploadsByKey: [PendingStoryUploadKey: Float] = [:]
            pendingStoryUploadsByKey.reserveCapacity(pendingStoryUploadStatusesByKey.count)
            for (key, status) in pendingStoryUploadStatusesByKey {
                pendingStoryUploadsByKey[key] = status.progress
            }
            strongSelf.pendingStoryUploadsByKey = pendingStoryUploadsByKey
            strongSelf.updateBackgroundProcessingTaskStateFromPendingStoryUploads()
        })
        #endif

        self.patchgramChatLinksDisposable = (PatchgramChatLinksState.observe(accountManager: accountManager)
        |> deliverOnMainQueue).startStrict(next: { [weak self] enabled, links in
            self?.patchgramChatLinks = enabled ? links : []
            self?.checkTasks()
        })

        // Patchgram Chat Links: a logged-out account takes its links, and the pins and folder
        // entries they hold on the other accounts, with it.
        self.patchgramChatLinksCleanupDisposable = (accountManager.accountRecords()
        |> map { view -> Set<AccountRecordId> in
            return Set(view.records.filter { record in
                return !record.attributes.contains(where: { attribute in
                    if case .loggedOut = attribute {
                        return true
                    }
                    return false
                })
            }.map(\.id))
        }
        |> distinctUntilChanged
        |> mapToSignal { _ -> Signal<Void, NoError> in
            return PatchgramChatLinksState.removeLoggedOutAccounts(accountManager: accountManager)
        }).startStrict()

        // Patchgram: turning "Save deleted messages" on changes which accounts have to stay
        // connected (see updateAccounts), and nothing else re-evaluates that until the next
        // foreground transition or task change — which would leave the setting looking broken
        // right after it is switched on.
        self.patchgramSaveDeletedMessagesDisposable = (PatchgramRuntime.saveDeletedMessagesSignal
        |> deliverOnMainQueue).startStrict(next: { [weak self] _ in
            self?.checkTasks()
        })
    }

    deinit {
        self.accountSettingsDisposable?.dispose()
        self.inForegroundDisposable?.dispose()
        self.patchgramChatLinksDisposable?.dispose()
        self.patchgramChatLinksCleanupDisposable?.dispose()
        self.patchgramSaveDeletedMessagesDisposable?.dispose()
        self.hasActiveAudioSessionDisposable?.dispose()
        self.tasksDisposable?.dispose()
        self.pendingMediaUploadsDisposable?.dispose()
        self.pendingStoryUploadsDisposable?.dispose()
        self.managedPausedInBackgroundPlayer?.dispose()
        self.keepIdleDisposable?.dispose()
        self.pendingBackgroundProcessingTaskTimer?.invalidate()
        self.pendingBackgroundStoryProcessingTaskTimer?.invalidate()
        if let (_, _, timer) = self.currentTask {
            timer.invalidate()
        }
        self.activeExplicitExtensionTimer?.invalidate()
        self.allowBackgroundTimeExtensionDeadlineTimer?.invalidate()
        self.currentExternalCompletionValidationTimer?.invalidate()
        self.currentExternalCompletion?.1.invalidate()
        let completions = Array(self.backgroundTaskCompletions.values)
        let externalCompletion = self.currentExternalCompletion?.0
        self.currentTask = nil
        self.activeExplicitExtensionTask = nil
        self.activeExplicitExtensionTimer = nil
        self.currentExternalCompletion = nil
        self.isInBackgroundExtension = false
        self.updateAccounts(completion: {
            completions.forEach { $0.complete() }
            externalCompletion?()
        })
    }
    
    // Continued-processing tasks for media and story uploads are available only on iOS.
    #if !targetEnvironment(macCatalyst)
    private func updateBackgroundProcessingTaskStateFromPendingMediaUploads() {
        if !self.enableBackgroundTasks {
            return
        }
        
        let shouldHaveTask = !self.pendingMediaUploadsByKey.isEmpty && !self.inForeground
        let hadTask = self.backgroundProcessingTaskId != nil

        if shouldHaveTask {
            if !hadTask && self.pendingBackgroundProcessingTaskTimer == nil {
                let timer = SwiftSignalKit.Timer(timeout: backgroundTaskSubmissionDelay, repeat: false, completion: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.pendingBackgroundProcessingTaskTimer = nil
                    self.startBackgroundProcessingTaskIfNeeded()
                }, queue: .mainQueue())
                self.pendingBackgroundProcessingTaskTimer = timer
                timer.start()
            }
        } else {
            self.pendingBackgroundProcessingTaskTimer?.invalidate()
            self.pendingBackgroundProcessingTaskTimer = nil

            if let backgroundProcessingTaskId = self.backgroundProcessingTaskId {
                if !self.backgroundProcessingTaskCancellationRequestedByApp {
                    self.backgroundProcessingTaskCancellationRequestedByApp = true
                    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: backgroundProcessingTaskId)
                    Logger.shared.log("Wakeup", "Requested BG task cancellation by app: \(backgroundProcessingTaskId)")
                }

                if !self.backgroundProcessingTaskLaunched {
                    self.backgroundProcessingTaskId = nil
                    self.backgroundProcessingTaskProgressByKey = [:]
                    self.backgroundProcessingTaskCancellationRequestedByApp = false
                    self.checkTasks()
                }
            }
        }
    }
    
    private func updateBackgroundProcessingTaskStateFromPendingStoryUploads() {
        if !self.enableBackgroundTasks {
            return
        }
        
        let shouldHaveTask = !self.pendingStoryUploadStatusesByKey.isEmpty && !self.inForeground
        let hadTask = self.backgroundStoryProcessingTaskId != nil

        if shouldHaveTask {
            if !hadTask && self.pendingBackgroundStoryProcessingTaskTimer == nil {
                let timer = SwiftSignalKit.Timer(timeout: backgroundTaskSubmissionDelay, repeat: false, completion: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.pendingBackgroundStoryProcessingTaskTimer = nil
                    self.startBackgroundStoryProcessingTaskIfNeeded()
                }, queue: .mainQueue())
                self.pendingBackgroundStoryProcessingTaskTimer = timer
                timer.start()
            }
        } else {
            self.pendingBackgroundStoryProcessingTaskTimer?.invalidate()
            self.pendingBackgroundStoryProcessingTaskTimer = nil

            if let backgroundStoryProcessingTaskId = self.backgroundStoryProcessingTaskId {
                if !self.backgroundStoryProcessingTaskCancellationRequestedByApp {
                    self.backgroundStoryProcessingTaskCancellationRequestedByApp = true
                    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: backgroundStoryProcessingTaskId)
                    Logger.shared.log("Wakeup", "Requested story BG task cancellation by app: \(backgroundStoryProcessingTaskId)")
                }

                if !self.backgroundStoryProcessingTaskLaunched {
                    self.backgroundStoryProcessingTaskId = nil
                    self.backgroundStoryProcessingTaskProgressByKey = [:]
                    self.backgroundStoryProcessingTaskCancellationRequestedByApp = false
                    self.checkTasks()
                }
            }
        }
    }
    
    private func cancelUploadingMessagesForCurrentTask() {
        let keys = Array(self.pendingMediaUploadsByKey.keys)
        if keys.isEmpty {
            Logger.shared.log("Wakeup", "BG task external cancel: no pending uploads to delete")
            return
        }
        
        var messageIdsByAccount: [AccountRecordId: [EngineMessage.Id]] = [:]
        for key in keys {
            if messageIdsByAccount[key.accountId] == nil {
                messageIdsByAccount[key.accountId] = []
            }
            messageIdsByAccount[key.accountId]?.append(key.messageId)
        }
        
        for key in keys {
            self.pendingMediaUploadsByKey.removeValue(forKey: key)
        }
        
        Logger.shared.log("Wakeup", "BG task external cancel: deleting \(keys.count) uploading messages across \(messageIdsByAccount.count) accounts")
        
        for (accountId, messageIds) in messageIdsByAccount {
            guard let account = self.accountsAndTasks.first(where: { $0.0.id == accountId })?.0 else {
                Logger.shared.log("Wakeup", "BG task external cancel: missing account \(accountId.int64), skip \(messageIds.count) messages")
                continue
            }
            Logger.shared.log("Wakeup", "BG task external cancel: deleting \(messageIds.count) messages in account \(accountId.int64)")
            let _ = TelegramEngine(account: account).messages.deleteMessagesInteractively(messageIds: messageIds, type: .forLocalPeer).startStandalone()
        }
    }
    
    private func cancelUploadingStoriesForCurrentTask() {
        let keys = Array(self.pendingStoryUploadsByKey.keys)
        if keys.isEmpty {
            Logger.shared.log("Wakeup", "Story BG task external cancel: no pending uploads to cancel")
            return
        }
        
        var stableIdsByAccount: [AccountRecordId: [Int32]] = [:]
        for key in keys {
            if stableIdsByAccount[key.accountId] == nil {
                stableIdsByAccount[key.accountId] = []
            }
            stableIdsByAccount[key.accountId]?.append(key.stableId)
        }
        
        for key in keys {
            self.pendingStoryUploadsByKey.removeValue(forKey: key)
            self.pendingStoryUploadStatusesByKey.removeValue(forKey: key)
        }
        
        Logger.shared.log("Wakeup", "Story BG task external cancel: cancelling \(keys.count) uploading stories across \(stableIdsByAccount.count) accounts")
        
        for (accountId, stableIds) in stableIdsByAccount {
            guard let account = self.accountsAndTasks.first(where: { $0.0.id == accountId })?.0 else {
                Logger.shared.log("Wakeup", "Story BG task external cancel: missing account \(accountId.int64), skip \(stableIds.count) stories")
                continue
            }
            Logger.shared.log("Wakeup", "Story BG task external cancel: cancelling \(stableIds.count) stories in account \(accountId.int64)")
            let engineMessages = TelegramEngine(account: account).messages
            for stableId in stableIds {
                engineMessages.cancelStoryUpload(stableId: stableId)
            }
        }
    }
    
    private func startBackgroundProcessingTaskIfNeeded() {
        guard #available(iOS 26.0, *) else {
            return
        }
        guard !self.inForeground else {
            return
        }
        guard self.backgroundProcessingTaskId == nil else {
            return
        }
        guard let presentationData = self.presentationData() else {
            return
        }
        
        let baseAppBundleId = Bundle.main.bundleIdentifier!
        let uploadTaskId = "\(baseAppBundleId).upload.message\(self.nextBackgroundProcessingTaskId)"
        self.nextBackgroundProcessingTaskId += 1
        self.backgroundProcessingTaskProgressByKey = [:]
        self.backgroundProcessingTaskLaunched = false
        self.backgroundProcessingTaskCancellationRequestedByApp = false
        
        BGTaskScheduler.shared.register(forTaskWithIdentifier: uploadTaskId, using: nil, launchHandler: { [weak self] task in
            guard let task = task as? BGContinuedProcessingTask else {
                return
            }
            guard let self else {
                task.updateTitle(task.title, subtitle: presentationData.strings.BackgroundTasks_MediaFinished)
                task.setTaskCompleted(success: true)
                return
            }
            
            Task { @MainActor [weak self] in
                guard let self else {
                    return
                }
                if self.backgroundProcessingTaskId == task.identifier {
                    self.backgroundProcessingTaskLaunched = true
                    self.checkTasks()
                }
            }
            
            var wasExpired = false
            let taskCompletion = WakeupCompletion { task.setTaskCompleted(success: !wasExpired) }
            
            task.expirationHandler = { [weak self] in
                Queue.mainQueue().async {
                    guard !taskCompletion.isCompleted else { return }
                    wasExpired = true
                    guard let self else {
                        taskCompletion.complete()
                        return
                    }
                    if self.backgroundProcessingTaskId == task.identifier {
                        let cancelledByApp = self.backgroundProcessingTaskCancellationRequestedByApp
                        self.backgroundProcessingTaskCancellationRequestedByApp = false
                        if cancelledByApp {
                            Logger.shared.log("Wakeup", "BG task expired after app cancellation: \(task.identifier)")
                        } else {
                            Logger.shared.log("Wakeup", "BG task expired externally, will delete uploading messages: \(task.identifier)")
                            self.cancelUploadingMessagesForCurrentTask()
                        }
                        self.backgroundProcessingTaskId = nil
                        self.backgroundProcessingTaskProgressByKey = [:]
                        self.backgroundProcessingTaskLaunched = false
                        self.checkTasks()
                        self.updateBackgroundProcessingTaskStateFromPendingMediaUploads()
                    } else if !self.backgroundProcessingTaskCancellationRequestedByApp {
                        Logger.shared.log("Wakeup", "Non-current BG task expired externally, will delete uploading messages: \(task.identifier)")
                        self.cancelUploadingMessagesForCurrentTask()
                        self.checkTasks()
                        self.updateBackgroundProcessingTaskStateFromPendingMediaUploads()
                    }
                    self.finishBackgroundWork(taskCompletion, expired: true, expireBackgroundTime: false)
                }
            }
            
            let _ = Task { @MainActor [weak self] in
                guard let self else {
                    task.updateTitle(task.title, subtitle: presentationData.strings.BackgroundTasks_MediaFinished)
                    taskCompletion.complete()
                    return
                }
                
                var foregroundCancellationRequested = false
                
                while true {
                    if wasExpired {
                        break
                    }
                    
                    if self.backgroundProcessingTaskId != task.identifier || self.pendingMediaUploadsByKey.isEmpty {
                        self.backgroundProcessingTaskProgressByKey = [:]
                        task.updateTitle(task.title, subtitle: presentationData.strings.BackgroundTasks_MediaFinished)
                        if self.backgroundProcessingTaskId == task.identifier {
                            self.backgroundProcessingTaskId = nil
                            self.backgroundProcessingTaskLaunched = false
                            self.backgroundProcessingTaskCancellationRequestedByApp = false
                            self.updateBackgroundProcessingTaskStateFromPendingMediaUploads()
                        }
                        self.checkTasks(completing: [{ taskCompletion.complete() }])
                        return
                    }
                    
                    if self.inForeground {
                        if !foregroundCancellationRequested {
                            foregroundCancellationRequested = true
                            if !self.backgroundProcessingTaskCancellationRequestedByApp {
                                self.backgroundProcessingTaskCancellationRequestedByApp = true
                                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: task.identifier)
                                Logger.shared.log("Wakeup", "Requested BG task cancellation due to foreground: \(task.identifier)")
                            }
                            self.backgroundProcessingTaskProgressByKey = [:]
                        }
                        try await Task.sleep(for: .seconds(1.0))
                        continue
                    } else {
                        foregroundCancellationRequested = false
                    }
                    
                    if self.backgroundProcessingTaskId != task.identifier {
                        return
                    }
                    
                    var currentKeys = Set<PendingMediaUploadKey>()
                    for (key, progress) in self.pendingMediaUploadsByKey {
                        currentKeys.insert(key)
                        let clampedProgress = min(1.0, max(0.0, progress))
                        if let currentProgress = self.backgroundProcessingTaskProgressByKey[key] {
                            self.backgroundProcessingTaskProgressByKey[key] = max(currentProgress, clampedProgress)
                        } else {
                            self.backgroundProcessingTaskProgressByKey[key] = clampedProgress
                        }
                    }
                    for key in self.backgroundProcessingTaskProgressByKey.keys where !currentKeys.contains(key) {
                        self.backgroundProcessingTaskProgressByKey[key] = 1.0
                    }
                    
                    let progressPrecision: Int64 = 1000
                    let totalItemCount = max(1, self.backgroundProcessingTaskProgressByKey.count)
                    let totalUnitCount = Int64(totalItemCount) * progressPrecision
                    
                    var completedUnitCount: Int64 = 0
                    for progress in self.backgroundProcessingTaskProgressByKey.values {
                        completedUnitCount += Int64((progress * Float(progressPrecision)).rounded(.down))
                    }
                    completedUnitCount = min(totalUnitCount, max(0, completedUnitCount))
                    
                    task.progress.totalUnitCount = totalUnitCount
                    task.progress.completedUnitCount = completedUnitCount
                    
                    let title: String = presentationData.strings.BackgroundTasks_UploadingMedia(Int32(self.pendingMediaUploadsByKey.count))
                    if task.title != title {
                        task.updateTitle(title, subtitle: presentationData.strings.BackgroundTasks_MediaSubtitle)
                    }
                    
                    try await Task.sleep(for: .seconds(1.0))
                }
            }
        })
        
        let title: String = presentationData.strings.BackgroundTasks_UploadingMedia(Int32(self.pendingMediaUploadsByKey.count))
        
        let request = BGContinuedProcessingTaskRequest(
            identifier: uploadTaskId,
            title: title,
            subtitle: presentationData.strings.BackgroundTasks_MediaSubtitle
        )
        request.strategy = .fail
        
        do {
            try BGTaskScheduler.shared.submit(request)
            self.backgroundProcessingTaskId = uploadTaskId
            self.backgroundProcessingTaskLaunched = false
            self.checkTasks()
        } catch let e {
            Logger.shared.log("Wakeup", "BGTaskScheduler submit error: \(e)")
        }
    }
    
    private func startBackgroundStoryProcessingTaskIfNeeded() {
        guard #available(iOS 26.0, *) else {
            return
        }
        guard !self.inForeground else {
            return
        }
        guard self.backgroundStoryProcessingTaskId == nil else {
            return
        }
        guard let presentationData = self.presentationData() else {
            return
        }
        
        let baseAppBundleId = Bundle.main.bundleIdentifier!
        let uploadTaskId = "\(baseAppBundleId).upload.story\(self.nextBackgroundStoryProcessingTaskId)"
        self.nextBackgroundStoryProcessingTaskId += 1
        self.backgroundStoryProcessingTaskProgressByKey = [:]
        self.backgroundStoryProcessingTaskLaunched = false
        self.backgroundStoryProcessingTaskCancellationRequestedByApp = false
        
        BGTaskScheduler.shared.register(forTaskWithIdentifier: uploadTaskId, using: nil, launchHandler: { [weak self] task in
            guard let task = task as? BGContinuedProcessingTask else {
                return
            }
            guard let self else {
                task.updateTitle(task.title, subtitle: presentationData.strings.BackgroundTasks_StoryFinished)
                task.setTaskCompleted(success: true)
                return
            }
            
            Task { @MainActor [weak self] in
                guard let self else {
                    return
                }
                if self.backgroundStoryProcessingTaskId == task.identifier {
                    self.backgroundStoryProcessingTaskLaunched = true
                    self.checkTasks()
                }
            }
            
            var wasExpired = false
            let taskCompletion = WakeupCompletion { task.setTaskCompleted(success: !wasExpired) }
            
            task.expirationHandler = { [weak self] in
                Queue.mainQueue().async {
                    guard !taskCompletion.isCompleted else { return }
                    wasExpired = true
                    guard let self else {
                        taskCompletion.complete()
                        return
                    }
                    if self.backgroundStoryProcessingTaskId == task.identifier {
                        let cancelledByApp = self.backgroundStoryProcessingTaskCancellationRequestedByApp
                        self.backgroundStoryProcessingTaskCancellationRequestedByApp = false
                        if cancelledByApp {
                            Logger.shared.log("Wakeup", "Story BG task expired after app cancellation: \(task.identifier)")
                        } else {
                            Logger.shared.log("Wakeup", "Story BG task expired externally, will cancel uploading stories: \(task.identifier)")
                            self.cancelUploadingStoriesForCurrentTask()
                        }
                        self.backgroundStoryProcessingTaskId = nil
                        self.backgroundStoryProcessingTaskProgressByKey = [:]
                        self.backgroundStoryProcessingTaskLaunched = false
                        self.checkTasks()
                        self.updateBackgroundProcessingTaskStateFromPendingStoryUploads()
                    } else if !self.backgroundStoryProcessingTaskCancellationRequestedByApp {
                        Logger.shared.log("Wakeup", "Non-current story BG task expired externally, will cancel uploading stories: \(task.identifier)")
                        self.cancelUploadingStoriesForCurrentTask()
                        self.checkTasks()
                        self.updateBackgroundProcessingTaskStateFromPendingStoryUploads()
                    }
                    self.finishBackgroundWork(taskCompletion, expired: true, expireBackgroundTime: false)
                }
            }
            
            let _ = Task { @MainActor [weak self] in
                guard let self else {
                    task.updateTitle(task.title, subtitle: presentationData.strings.BackgroundTasks_StoryFinished)
                    taskCompletion.complete()
                    return
                }
                
                var foregroundCancellationRequested = false
                var currentDisplayedTitle: String?
                var currentDisplayedSubtitle: String?
                
                while true {
                    if wasExpired {
                        break
                    }
                    
                    if self.backgroundStoryProcessingTaskId != task.identifier || self.pendingStoryUploadStatusesByKey.isEmpty {
                        self.backgroundStoryProcessingTaskProgressByKey = [:]
                        task.updateTitle(task.title, subtitle: presentationData.strings.BackgroundTasks_StoryFinished)
                        if self.backgroundStoryProcessingTaskId == task.identifier {
                            self.backgroundStoryProcessingTaskId = nil
                            self.backgroundStoryProcessingTaskLaunched = false
                            self.backgroundStoryProcessingTaskCancellationRequestedByApp = false
                            self.updateBackgroundProcessingTaskStateFromPendingStoryUploads()
                        }
                        self.checkTasks(completing: [{ taskCompletion.complete() }])
                        return
                    }
                    
                    if self.inForeground {
                        if !foregroundCancellationRequested {
                            foregroundCancellationRequested = true
                            if !self.backgroundStoryProcessingTaskCancellationRequestedByApp {
                                self.backgroundStoryProcessingTaskCancellationRequestedByApp = true
                                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: task.identifier)
                                Logger.shared.log("Wakeup", "Requested story BG task cancellation due to foreground: \(task.identifier)")
                            }
                            self.backgroundStoryProcessingTaskProgressByKey = [:]
                        }
                        try await Task.sleep(for: .seconds(1.0))
                        continue
                    } else {
                        foregroundCancellationRequested = false
                    }
                    
                    if self.backgroundStoryProcessingTaskId != task.identifier {
                        return
                    }
                    
                    var currentKeys = Set<PendingStoryUploadKey>()
                    for (key, status) in self.pendingStoryUploadStatusesByKey {
                        currentKeys.insert(key)
                        let clampedProgress = min(1.0, max(0.0, status.progress))
                        if let currentProgress = self.backgroundStoryProcessingTaskProgressByKey[key] {
                            self.backgroundStoryProcessingTaskProgressByKey[key] = max(currentProgress, clampedProgress)
                        } else {
                            self.backgroundStoryProcessingTaskProgressByKey[key] = clampedProgress
                        }
                    }
                    for key in self.backgroundStoryProcessingTaskProgressByKey.keys where !currentKeys.contains(key) {
                        self.backgroundStoryProcessingTaskProgressByKey[key] = 1.0
                    }
                    
                    let progressPrecision: Int64 = 1000
                    let totalItemCount = max(1, self.backgroundStoryProcessingTaskProgressByKey.count)
                    let totalUnitCount = Int64(totalItemCount) * progressPrecision
                    
                    var completedUnitCount: Int64 = 0
                    for progress in self.backgroundStoryProcessingTaskProgressByKey.values {
                        completedUnitCount += Int64((progress * Float(progressPrecision)).rounded(.down))
                    }
                    completedUnitCount = min(totalUnitCount, max(0, completedUnitCount))
                    
                    task.progress.totalUnitCount = totalUnitCount
                    task.progress.completedUnitCount = completedUnitCount
                    
                    let title: String = presentationData.strings.BackgroundTasks_UploadingStories(Int32(self.pendingStoryUploadsByKey.count))
                    let subtitle: String
                    if self.pendingStoryUploadStatusesByKey.values.contains(where: { $0.phase == .processing }) {
                        subtitle = presentationData.strings.BackgroundTasks_StoryOpenAppToContinue
                    } else {
                        subtitle = presentationData.strings.BackgroundTasks_StorySubtitle
                    }
                    if currentDisplayedTitle != title || currentDisplayedSubtitle != subtitle {
                        task.updateTitle(title, subtitle: subtitle)
                        currentDisplayedTitle = title
                        currentDisplayedSubtitle = subtitle
                    }
                    
                    try await Task.sleep(for: .seconds(1.0))
                }
            }
        })
        
        let title: String = presentationData.strings.BackgroundTasks_UploadingStories(Int32(self.pendingStoryUploadsByKey.count))
        let subtitle: String
        if self.pendingStoryUploadStatusesByKey.values.contains(where: { $0.phase == .processing }) {
            subtitle = presentationData.strings.BackgroundTasks_StoryOpenAppToContinue
        } else {
            subtitle = presentationData.strings.BackgroundTasks_StorySubtitle
        }
        
        let request = BGContinuedProcessingTaskRequest(
            identifier: uploadTaskId,
            title: title,
            subtitle: subtitle
        )
        request.strategy = .fail
        /*if BGTaskScheduler.supportedResources.contains(.gpu) {
            request.requiredResources = .gpu
        }*/
        
        do {
            try BGTaskScheduler.shared.submit(request)
            self.backgroundStoryProcessingTaskId = uploadTaskId
            self.backgroundStoryProcessingTaskLaunched = false
            self.checkTasks()
        } catch let e {
            Logger.shared.log("Wakeup", "Story BGTaskScheduler submit error: \(e)")
        }
    }
    #endif
    
    func allowBackgroundTimeExtension(timeout: Double, extendNow: Bool = false) {
        // Every caller represents a new app/OS/user event. Internal deadline and task-change
        // callbacks use checkTasks(), so they cannot reopen an exhausted execution window.
        let previousCompletions = self.beginBackgroundEvent()
        self.allowBackgroundTimeExtensionDeadline = CFAbsoluteTimeGetCurrent() + timeout
        self.allowBackgroundTimeExtensionDeadlineTimer?.invalidate()
        self.allowBackgroundTimeExtensionDeadlineTimer = SwiftSignalKit.Timer(timeout: timeout, repeat: false, completion: { [weak self] in
            guard let self else { return }
            self.allowBackgroundTimeExtensionDeadlineTimer = nil
            self.checkTasks()
        }, queue: .mainQueue())
        self.allowBackgroundTimeExtensionDeadlineTimer?.start()

        if extendNow, self.activeExplicitExtensionTimer == nil {
            var taskCompletion: WakeupCompletion?
            var taskIdForExpiration: UIBackgroundTaskIdentifier?
            if let taskId = self.beginBackgroundTask("explicit-extension", { [weak self] in
                guard let self, let taskCompletion, !taskCompletion.isCompleted else { return }
                let ownsWindow = self.activeExplicitExtensionTask == taskIdForExpiration
                if ownsWindow {
                    self.activeExplicitExtensionTimer?.invalidate()
                    self.activeExplicitExtensionTimer = nil
                    self.activeExplicitExtensionTask = nil
                }
                self.finishBackgroundWork(taskCompletion, expired: true, expireBackgroundTime: ownsWindow)
            }), taskId != .invalid {
                taskIdForExpiration = taskId
                taskCompletion = self.completionForBackgroundTask(taskId)
                // A fresh grant may replace a zero estimate from the previous suspended
                // window. Read the estimate only after beginBackgroundTask has succeeded.
                let timer = SwiftSignalKit.Timer(timeout: min(20.0, max(0.0, self.backgroundTimeRemaining() - 5.0)), repeat: false, completion: { [weak self] in
                    guard let self else { return }
                    if self.activeExplicitExtensionTask == taskId {
                        self.activeExplicitExtensionTimer = nil
                        self.activeExplicitExtensionTask = nil
                    }
                    if let taskCompletion {
                        self.finishBackgroundWork(taskCompletion)
                    }
                }, queue: .mainQueue())
                self.activeExplicitExtensionTask = taskId
                self.activeExplicitExtensionTimer = timer
                timer.start()
            }
        }
        self.checkTasks(completing: previousCompletions.map { completion in
            return { completion.complete() }
        })
    }

    private func beginBackgroundEvent() -> [WakeupCompletion] {
        var previousCompletions: [WakeupCompletion] = []
        if self.backgroundTimeExpired {
            // UIKit assertions share one execution budget. Retired siblings retain their
            // once-only cleanup, but lose admission and ownership of the next window.
            previousCompletions = Array(self.backgroundTaskCompletions.values)
            self.currentTask?.2.invalidate()
            self.currentTask = nil
            self.isInBackgroundExtension = false
            self.activeExplicitExtensionTimer?.invalidate()
            self.activeExplicitExtensionTimer = nil
            self.activeExplicitExtensionTask = nil
        }
        self.backgroundTimeExpired = false
        return previousCompletions
    }

    func replaceCurrentExtensionWithExternalTime(completion: @escaping () -> Void, timeout: Double) {
        let previousTaskCompletions = self.beginBackgroundEvent()
        let previous = self.currentExternalCompletion
        previous?.1.invalidate()
        let completion = WakeupCompletion(completion)
        let timer = SwiftSignalKit.Timer(timeout: max(0.0, timeout - 5.0), repeat: false, completion: { [weak self] in
            guard let self else { return }
            self.currentExternalCompletionValidationTimer?.invalidate()
            self.currentExternalCompletionValidationTimer = nil
            if let (currentCompletion, _) = self.currentExternalCompletion {
                self.currentExternalCompletion = nil
                self.checkTasks(completing: [currentCompletion])
            }
        }, queue: .mainQueue())
        self.currentExternalCompletion = ({ completion.complete() }, timer)
        timer.start()

        self.currentExternalCompletionValidationTimer?.invalidate()
        let validationTimer = SwiftSignalKit.Timer(timeout: min(1.0, max(0.0, timeout - 5.0)), repeat: false, completion: { [weak self] in
            guard let self else { return }
            self.currentExternalCompletionValidationTimer = nil
            self.checkTasks()
        }, queue: .mainQueue())
        self.currentExternalCompletionValidationTimer = validationTimer
        validationTimer.start()
        // The replacement completion is already installed, so the old execution grant can end.
        self.checkTasks(completing: (previous.map { [$0.0] } ?? []) + previousTaskCompletions.map { completion in
            return { completion.complete() }
        })
    }

    private func completionForBackgroundTask(_ id: UIBackgroundTaskIdentifier) -> WakeupCompletion {
        if let completion = self.backgroundTaskCompletions[id] {
            return completion
        }
        let endBackgroundTask = self.endBackgroundTask
        let completion = WakeupCompletion { [weak self] in
            self?.backgroundTaskCompletions.removeValue(forKey: id)
            endBackgroundTask(id)
        }
        self.backgroundTaskCompletions[id] = completion
        return completion
    }

    private func finishBackgroundWork(_ completion: WakeupCompletion, expired: Bool = false, expireBackgroundTime: Bool = true) {
        guard !completion.isCompleted else { return }
        if expired && expireBackgroundTime {
            self.backgroundTimeExpired = true
        }
        if expired {
            // UIKit expiry handlers must finish cleanup before returning, in under a second.
            // The raw barrier callback never depends on main, so a short transaction can
            // release its lock during this bounded wait. No queue.sync or new assertion.
            let drained = DispatchSemaphore(value: 0)
            self.checkTasks(completing: [{ completion.complete() }], storageDrained: { drained.signal() })
            // backgroundTimeRemaining is only an estimate and can already report zero here.
            // UIKit momentarily defers suspension while this synchronous handler cleans up.
            _ = drained.wait(timeout: .now() + 0.5)
            // A transaction stuck on another process or waiting for main may outlive this
            // bound; it is unsafe to extend the deadline or keep the expiry handler blocked.
            completion.complete()
        } else {
            self.checkTasks(completing: [{ completion.complete() }])
        }
    }

    func checkTasks(completing initialCompletions: [() -> Void] = [], storageDrained: @escaping () -> Void = {}) {
        var completions = initialCompletions
        var hasTasksForBackgroundExtension = false
        
        var hasActiveCalls = false
        var pendingMessageCount = 0
        for (_, _, tasks) in self.accountsAndTasks {
            if tasks.activeCalls {
                hasActiveCalls = true
            }
            pendingMessageCount += tasks.importantTasks.pendingMessageCount
        }
        
        if self.inForeground || self.hasActiveAudioSession || hasActiveCalls {
            if let (completion, timer) = self.currentExternalCompletion {
                self.currentExternalCompletion = nil
                completions.append(completion)
                timer.invalidate()
            }
            
            if let (taskId, _, timer) = self.currentTask {
                self.currentTask = nil
                timer.invalidate()
                let completion = self.completionForBackgroundTask(taskId)
                completions.append { completion.complete() }
                self.isInBackgroundExtension = false
            }
        } else {
            for (_, _, tasks) in self.accountsAndTasks {
                if !tasks.isEmpty {
                    hasTasksForBackgroundExtension = true
                    break
                }
            }
            
            if !hasTasksForBackgroundExtension && self.currentExternalCompletionValidationTimer == nil {
                if let (completion, timer) = self.currentExternalCompletion {
                    self.currentExternalCompletion = nil
                    completions.append(completion)
                    timer.invalidate()
                }
            }
            
            if self.activeExplicitExtensionTimer != nil {
                hasTasksForBackgroundExtension = true
            }
            
            let canBeginBackgroundExtensionTasks = !self.backgroundTimeExpired && (self.allowBackgroundTimeExtensionDeadline.flatMap({ CFAbsoluteTimeGetCurrent() < $0 }) ?? false)
            if hasTasksForBackgroundExtension {
                if canBeginBackgroundExtensionTasks {
                    var endTaskId: UIBackgroundTaskIdentifier?
                    
                    let currentTime = CFAbsoluteTimeGetCurrent()
                    if let (taskId, startTime, timer) = self.currentTask {
                        if startTime + 1.0 < currentTime {
                            self.currentTask = nil
                            timer.invalidate()
                            endTaskId = taskId
                        }
                    }
                    
                    if self.currentTask == nil {
                        var actualTaskId: UIBackgroundTaskIdentifier?
                        var taskCompletion: WakeupCompletion?
                        let handleExpiration: (Bool) -> Void = { [weak self] expired in
                            guard let self, let actualTaskId, let taskCompletion, !taskCompletion.isCompleted else { return }
                            let ownsWindow = self.currentTask?.0 == actualTaskId
                            if let (taskId, _, timer) = self.currentTask, taskId == actualTaskId {
                                timer.invalidate()
                                self.currentTask = nil
                                self.isInBackgroundExtension = false
                            }
                            // The proactive timer closes this execution window too. Pending
                            // work must not immediately renew it (or loop on a zero-time timer).
                            if ownsWindow {
                                self.backgroundTimeExpired = true
                            }
                            self.finishBackgroundWork(taskCompletion, expired: expired, expireBackgroundTime: ownsWindow)
                        }
                        if let taskId = self.beginBackgroundTask("background-wakeup", {
                            handleExpiration(true)
                        }), taskId != .invalid {
                            actualTaskId = taskId
                            taskCompletion = self.completionForBackgroundTask(taskId)
                            let timer = SwiftSignalKit.Timer(timeout: min(30.0, max(0.0, self.backgroundTimeRemaining() - 5.0)), repeat: false, completion: {
                                handleExpiration(false)
                            }, queue: Queue.mainQueue())
                            self.currentTask = (taskId, currentTime, timer)
                            timer.start()
                            self.isInBackgroundExtension = true
                        } else {
                            self.isInBackgroundExtension = false
                        }
                        if let endTaskId {
                            let completion = self.completionForBackgroundTask(endTaskId)
                            completions.append { completion.complete() }
                        }
                    }
                }
            } else if let (taskId, _, timer) = self.currentTask {
                self.currentTask = nil
                
                timer.invalidate()
                
                let completion = self.completionForBackgroundTask(taskId)
                completions.append { completion.complete() }
                
                self.isInBackgroundExtension = false
            }
        }
        
        if pendingMessageCount != 0 && !self.inForeground {
            if self.keepIdleDisposable == nil {
                self.keepIdleDisposable = self.acquireIdleExtension()
            }
        } else {
            if let keepIdleDisposable = self.keepIdleDisposable {
                self.keepIdleDisposable = nil
                keepIdleDisposable.dispose()
            }
        }
        
        self.updateAccounts(completion: {
            completions.forEach { $0() }
        }, storageDrained: storageDrained)
        
        /*if !self.inForeground && pendingMessageCount != 0 && !self.hasActiveAudioSession {
            if self.silenceAudioRenderer == nil {
                let audioSession = AVAudioSession()
                let _ = try? audioSession.setCategory(.ambient)
                let _ = try? audioSession.setMode(.default)
                let silenceAudioRenderer = MediaPlayerAudioRenderer(
                    audioSession: .custom({ control in
                        let _ = try? audioSession.setActive(true)
                        control.activate()
                        
                        return EmptyDisposable
                    }),
                    forAudioVideoMessage: false,
                    playAndRecord: false,
                    useVoiceProcessingMode: false,
                    soundMuted: false,
                    ambient: true,
                    mixWithOthers: true,
                    forceAudioToSpeaker: false,
                    baseRate: 1.0,
                    audioLevelPipe: ValuePipe(),
                    updatedRate: {},
                    audioPaused: {}
                )
                self.silenceAudioRenderer = silenceAudioRenderer
                silenceAudioRenderer.start()
            }
        } else if let silenceAudioRenderer = self.silenceAudioRenderer {
            self.silenceAudioRenderer = nil
            silenceAudioRenderer.stop()
        }*/
    }
    
    private func updateAccounts(completion: @escaping () -> Void, storageDrained: @escaping () -> Void = {}) {
        let hasBackgroundLocationTask = self.accountsAndTasks.contains(where: { $0.2.backgroundLocation })
        let hasActiveCalls = self.accountsAndTasks.contains(where: { $0.2.activeCalls })
        let hasBackgroundAssertion = !self.backgroundTimeExpired && (self.isInBackgroundExtension || self.activeExplicitExtensionTask != nil)
        let hasLaunchedProcessingTask = (self.backgroundProcessingTaskId != nil && self.backgroundProcessingTaskLaunched) || (self.backgroundStoryProcessingTaskId != nil && self.backgroundStoryProcessingTaskLaunched)
        // A submitted request or the allowance window does not grant execution. An external
        // completion does, including its existing validation window before account tasks arrive.
        if self.inForeground || self.hasActiveAudioSession || hasActiveCalls || hasBackgroundAssertion || hasLaunchedProcessingTask || hasBackgroundLocationTask || self.currentExternalCompletion != nil || self.silenceAudioRenderer != nil {
            Logger.shared.log("Wakeup", "enableBeginTransactions: true (active)")
            self.accountManager.setCanBeginTransactions(true)
            let activeIds = Set(self.accountsAndTasks.map { $0.0.id })
            let activePeerIds = Set(self.accountsAndTasks.map { $0.0.peerId })
            let primaryId = self.accountsAndTasks.first(where: { $0.1 })?.0.id
            let linkedSources = Set(self.patchgramChatLinks.filter {
                $0.destination == primaryId && $0.isAvailable(accountIds: activeIds, accountPeerIds: activePeerIds)
            }.map { $0.source })
            for (account, primary, tasks) in self.accountsAndTasks {
                account.postbox.setCanBeginTransactions(true)
                
                // Patchgram "Save deleted messages": the non-primary accounts normally drop their
                // connection, so a deletion there is only learned about on the next switch — by
                // which time the message's media can no longer be fetched, and a difference that
                // grew too long is resolved by resetting the history rather than by reporting
                // what was removed. Keeping their update loop alive while the app is open is what
                // makes the feature work on the accounts the user is not looking at. Foreground
                // only: in the background they fall back to the stock rule, so this never costs
                // idle battery — an account with retention fetches still in flight reports them
                // as tasks and is covered by the clause above.
                let patchgramKeepUpdatesForDeletedMessages = self.inForeground && PatchgramRuntime.saveDeletedMessages
                // Patchgram: an account still waiting for its own user after a keychain-backup
                // restore gets a connection while the app is open — that first sync is what makes
                // it appear in the account lists at all. Foreground only: this must never keep the
                // app alive in the background for a session that may turn out to be dead.
                let patchgramKeepConnectionForInitialSync = self.inForeground && tasks.patchgramAwaitingInitialPeer
                if (self.inForeground && primary) || !tasks.isEmpty || (self.activeExplicitExtensionTimer != nil && primary) || patchgramKeepUpdatesForDeletedMessages || patchgramKeepConnectionForInitialSync || (self.inForeground && linkedSources.contains(account.id)) {
                    account.shouldBeServiceTaskMaster.set(.single(.always))
                } else {
                    account.shouldBeServiceTaskMaster.set(.single(.never))
                }
                account.shouldExplicitelyKeepWorkerConnections.set(.single(tasks.backgroundAudio || tasks.backgroundLocation || tasks.importantTasks.pendingStoryCount != 0 || tasks.importantTasks.pendingMessageCount != 0))
                account.shouldKeepOnlinePresence.set(.single(primary && self.inForeground))
                account.applicationInForeground.set(.single(self.inForeground))
                account.shouldKeepBackgroundDownloadConnections.set(.single(tasks.backgroundDownloads))
            }
            
            storageDrained()
            completion()
        } else {
            Logger.shared.log("Wakeup", "enableBeginTransactions: false")
            // Account metadata is shared even when there are no authorized account postboxes.
            // Register every barrier before dispatching any callback, and release on main only
            // after both the account-index lock and all account storage transactions have drained.
            let pending = Atomic<Int>(value: self.accountsAndTasks.count + 1)
            let didDrain: () -> Void = {
                let remaining = pending.modify { $0 - 1 }
                if remaining == 0 {
                    storageDrained()
                    Queue.mainQueue().async(completion)
                }
            }
            self.accountManager.setCanBeginTransactions(false, afterTransactionIfRunning: didDrain)
            for (account, _, _) in self.accountsAndTasks {
                account.postbox.setCanBeginTransactions(false, afterTransactionIfRunning: didDrain)
                account.shouldBeServiceTaskMaster.set(.single(.never))
                account.shouldKeepOnlinePresence.set(.single(false))
                account.applicationInForeground.set(.single(false))
                account.shouldKeepBackgroundDownloadConnections.set(.single(false))
            }
        }
    }
}
