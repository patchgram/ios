import Foundation
import UIKit
import TelegramCore
import SwiftSignalKit
import UniversalMediaPlayer
import AccountContext
import MediaResources
import TelegramUIPreferences
import PatchgramPreferences

private func rememberedVoicePlaybackTimestamp(context: AccountContext, file: TelegramMediaFile, message: EngineMessage) -> Signal<Double?, NoError> {
    guard isVoiceMessagePlaybackResumable(message: message, file: file) else { return .single(nil) }
    return patchgramSettingsSignal(accountManager: context.sharedContext.accountManager)
    |> map { data -> Bool in
        return data.rememberVoicePlayback
    }
    |> distinctUntilChanged
    |> mapToSignal { enabled -> Signal<Double?, NoError> in
        if !enabled { return .single(nil) }
        return voiceMessagePlaybackResumePosition(engine: context.engine, accountId: context.account.id.int64, message: message, file: file)
    }
}

private func internalMessageFileMediaPlaybackStatus(context: AccountContext, file: TelegramMediaFile, message: EngineMessage, isRecentActions: Bool, isGlobalSearch: Bool, isDownloadList: Bool, isSavedMusic: Bool, isAttachMusic: Bool, richMessageQueueId: EngineMessage.Id? = nil) -> Signal<MediaPlayerStatus?, NoError> {
    guard let playerType = peerMessageMediaPlayerType(message) else {
        return .single(nil)
    }
    
    if let (playlistId, itemId) = peerMessagesMediaPlaylistAndItemId(message, isRecentActions: isRecentActions, isGlobalSearch: isGlobalSearch, isDownloadList: isDownloadList, isSavedMusic: isSavedMusic, isAttachMusic: isAttachMusic, richMessageQueueId: richMessageQueueId) {
        return context.sharedContext.mediaManager.filteredPlaylistState(accountId: context.account.id, playlistId: playlistId, itemId: itemId, type: playerType)
        |> mapToSignal { state -> Signal<MediaPlayerStatus?, NoError> in
            return .single(state?.status)
        }
    } else {
        return .single(nil)
    }
}

public func messageFileMediaPlaybackStatus(context: AccountContext, file: TelegramMediaFile, message: EngineMessage, isRecentActions: Bool, isGlobalSearch: Bool, isDownloadList: Bool, isSavedMusic: Bool, richMessageQueueId: EngineMessage.Id? = nil) -> Signal<MediaPlayerStatus, NoError> {
    var duration = 0.0
    if let value = file.duration {
        duration = Double(value)
    }
    let defaultStatus = MediaPlayerStatus(generationTimestamp: 0.0, duration: duration, dimensions: CGSize(), timestamp: 0.0, baseRate: 1.0, seekId: 0, status: .paused, soundEnabled: true)
    return combineLatest(queue: Queue.mainQueue(), internalMessageFileMediaPlaybackStatus(context: context, file: file, message: message, isRecentActions: isRecentActions, isGlobalSearch: isGlobalSearch, isDownloadList: isDownloadList, isSavedMusic: isSavedMusic, isAttachMusic: false, richMessageQueueId: richMessageQueueId), rememberedVoicePlaybackTimestamp(context: context, file: file, message: message))
    |> map { status, timestamp in
        if let status { return status }
        if let timestamp {
            return MediaPlayerStatus(generationTimestamp: 0.0, duration: duration, dimensions: CGSize(), timestamp: timestamp, baseRate: 1.0, seekId: 0, status: .paused, soundEnabled: true)
        }
        return defaultStatus
    }
}

public func messageFileMediaPlaybackAudioLevelEvents(context: AccountContext, file: TelegramMediaFile, message: EngineMessage, isRecentActions: Bool, isGlobalSearch: Bool, isDownloadList: Bool, isSavedMusic: Bool) -> Signal<Float, NoError> {
    guard let playerType = peerMessageMediaPlayerType(message) else {
        return .never()
    }
    
    if let (playlistId, itemId) = peerMessagesMediaPlaylistAndItemId(message, isRecentActions: isRecentActions, isGlobalSearch: isGlobalSearch, isDownloadList: isDownloadList, isSavedMusic: isSavedMusic, isAttachMusic: false) {
        return context.sharedContext.mediaManager.filteredPlayerAudioLevelEvents(accountId: context.account.id, playlistId: playlistId, itemId: itemId, type: playerType)
    } else {
        return .never()
    }
}

public func messageFileMediaResourceStatus(
    context: AccountContext,
    file: TelegramMediaFile,
    message: EngineMessage,
    isRecentActions: Bool,
    isSharedMedia: Bool = false,
    isGlobalSearch: Bool = false,
    isDownloadList: Bool = false,
    isSavedMusic: Bool = false,
    isAttachMusic: Bool = false,
    richMessageQueueId: EngineMessage.Id? = nil
) -> Signal<FileMediaResourceStatus, NoError> {
    let playbackStatus = internalMessageFileMediaPlaybackStatus(context: context, file: file, message: message, isRecentActions: isRecentActions, isGlobalSearch: isGlobalSearch, isDownloadList: isDownloadList, isSavedMusic: isSavedMusic, isAttachMusic: isAttachMusic, richMessageQueueId: richMessageQueueId) |> map { status -> MediaPlayerPlaybackStatus? in
        return status?.status
    }
    let rememberedTimestamp = rememberedVoicePlaybackTimestamp(context: context, file: file, message: message)
    // One queue for every input (here and in messageFileMediaPlaybackStatus): closing the player clears the
    // playback state on the main queue while the position it saves on the way out arrives from the resume
    // store's queue. Combined on their own threads, the store's update was paired with the playback state
    // from before the close and delivered after it, so the message stayed "playing" with no player behind it
    // and a tap on it went to that missing player.

    if message.flags.isSending {
        return combineLatest(queue: Queue.mainQueue(), messageMediaFileStatus(context: context, messageId: message.id, file: file), context.account.pendingMessageManager.pendingMessageStatus(message.id) |> map { $0.0 }, playbackStatus, rememberedTimestamp)
        |> map { resourceStatus, pendingStatus, playbackStatus, rememberedTimestamp -> FileMediaResourceStatus in
            let mediaStatus: FileMediaResourceMediaStatus
            if let playbackStatus = playbackStatus {
                switch playbackStatus {
                    case .playing:
                        mediaStatus = .playbackStatus(.playing)
                    case .paused:
                        mediaStatus = .playbackStatus(.paused)
                    case let .buffering(_, whilePlaying, _, _):
                        if whilePlaying {
                            mediaStatus = .playbackStatus(.playing)
                        } else {
                            mediaStatus = .playbackStatus(.paused)
                        }
                }
            } else if let pendingStatus = pendingStatus {
                mediaStatus = .fetchStatus(.Fetching(isActive: pendingStatus.isRunning, progress: pendingStatus.progress.progress))
            } else {
                mediaStatus = .fetchStatus(EngineMediaResource.FetchStatus(resourceStatus))
            }
            return FileMediaResourceStatus(mediaStatus: mediaStatus, fetchStatus: EngineMediaResource.FetchStatus(resourceStatus), storedPlaybackTimestamp: rememberedTimestamp)
        }
    } else {
        return combineLatest(queue: Queue.mainQueue(), messageMediaFileStatus(context: context, messageId: message.id, file: file), playbackStatus, rememberedTimestamp)
        |> map { resourceStatus, playbackStatus, rememberedTimestamp -> FileMediaResourceStatus in
            let mediaStatus: FileMediaResourceMediaStatus
            if let playbackStatus = playbackStatus {
                switch playbackStatus {
                    case .playing:
                        mediaStatus = .playbackStatus(.playing)
                    case .paused:
                        mediaStatus = .playbackStatus(.paused)
                    case let .buffering(_, whilePlaying, _, _):
                        if whilePlaying {
                            mediaStatus = .playbackStatus(.playing)
                        } else {
                            mediaStatus = .playbackStatus(.paused)
                        }
                }
            } else {
                mediaStatus = .fetchStatus(EngineMediaResource.FetchStatus(resourceStatus))
            }
            return FileMediaResourceStatus(mediaStatus: mediaStatus, fetchStatus: EngineMediaResource.FetchStatus(resourceStatus), storedPlaybackTimestamp: rememberedTimestamp)
        }
    }
}

public func messageImageMediaResourceStatus(context: AccountContext, image: TelegramMediaImage, message: EngineMessage, isRecentActions: Bool, isSharedMedia: Bool = false, isGlobalSearch: Bool = false) -> Signal<FileMediaResourceStatus, NoError> {
    if message.flags.isSending {
        return combineLatest(messageMediaImageStatus(context: context, messageId: message.id, image: image), context.account.pendingMessageManager.pendingMessageStatus(message.id) |> map { $0.0 })
        |> map { resourceStatus, pendingStatus -> FileMediaResourceStatus in
            let mediaStatus: FileMediaResourceMediaStatus
            if let pendingStatus = pendingStatus {
                mediaStatus = .fetchStatus(.Fetching(isActive: pendingStatus.isRunning, progress: pendingStatus.progress.progress))
            } else {
                mediaStatus = .fetchStatus(EngineMediaResource.FetchStatus(resourceStatus))
            }
            return FileMediaResourceStatus(mediaStatus: mediaStatus, fetchStatus: EngineMediaResource.FetchStatus(resourceStatus))
        }
    } else {
        return messageMediaImageStatus(context: context, messageId: message.id, image: image)
        |> map { resourceStatus -> FileMediaResourceStatus in
            let mediaStatus: FileMediaResourceMediaStatus
            mediaStatus = .fetchStatus(EngineMediaResource.FetchStatus(resourceStatus))
            return FileMediaResourceStatus(mediaStatus: mediaStatus, fetchStatus: EngineMediaResource.FetchStatus(resourceStatus))
        }
    }
}

