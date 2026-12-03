import Foundation
import SwiftSignalKit
import TelegramCore

private let voicePlaybackResumeQueue = Queue(name: "PatchgramVoicePlaybackResume")
private let voicePlaybackResumeChanges = ValuePipe<String>()

public func isVoiceMessagePlaybackResumable(message: EngineMessage, file: TelegramMediaFile) -> Bool {
    return (file.isVoice || file.isInstantVideo) && !message.containsSecretMedia && !message.flags.isSending
}

private struct VoicePlaybackResumeResource {
    let paths: [String]
    let key: String
    let eventKey: String

    init(engine: TelegramEngine, accountId: Int64, messageId: EngineMessage.Id, file: TelegramMediaFile) {
        let paths = engine.resources.resourceDataPaths(id: EngineMediaResource.Id(file.resource.id))
        self.paths = [paths.complete, paths.partial]
        self.key = "\(accountId).\(messageId.peerId.toInt64()).\(messageId.namespace).\(messageId.id)"
        self.eventKey = paths.complete + ":" + self.key
    }
}

public func voiceMessagePlaybackResumeSnapshot(engine: TelegramEngine, accountId: Int64, message: EngineMessage, file: TelegramMediaFile) -> Signal<VoicePlaybackCacheSnapshot, NoError> {
    guard isVoiceMessagePlaybackResumable(message: message, file: file) else {
        return .single(VoicePlaybackCacheSnapshot(timestamp: nil, identity: nil))
    }
    let resource = VoicePlaybackResumeResource(engine: engine, accountId: accountId, messageId: message.id, file: file)
    return Signal { subscriber in
        let cancelled = Atomic<Bool>(value: false)
        voicePlaybackResumeQueue.async {
            guard !cancelled.with({ $0 }) else { return }
            let value = VoicePlaybackCacheStorage.read(paths: resource.paths, key: resource.key, duration: file.duration ?? 0)
            subscriber.putNext(value)
            subscriber.putCompletion()
        }
        return ActionDisposable { _ = cancelled.swap(true) }
    }
}

/// Observes marks without keeping media alive in MediaBox or initiating a download.
public func voiceMessagePlaybackResumePosition(engine: TelegramEngine, accountId: Int64, message: EngineMessage, file: TelegramMediaFile) -> Signal<Double?, NoError> {
    guard isVoiceMessagePlaybackResumable(message: message, file: file) else { return .single(nil) }
    let resource = VoicePlaybackResumeResource(engine: engine, accountId: accountId, messageId: message.id, file: file)
    return Signal { subscriber in
        let cancelled = Atomic<Bool>(value: false)
        let disposables = DisposableSet()
        let read: () -> Void = {
            voicePlaybackResumeQueue.async {
                guard !cancelled.with({ $0 }) else { return }
                subscriber.putNext(VoicePlaybackCacheStorage.read(paths: resource.paths, key: resource.key, duration: file.duration ?? 0).timestamp)
            }
        }
        disposables.add(voicePlaybackResumeChanges.signal().start(next: { key in
            if key == resource.eventKey { read() }
        }))
        disposables.add(engine.resources.didRemoveCachedResources.start(next: { read() }))
        disposables.add((engine.resources.status(resource: EngineMediaResource(file.resource))
        |> map { status -> Bool in
            if case .Local = status { return true }
            return false
        }
        |> distinctUntilChanged).start(next: { _ in read() }))
        return ActionDisposable {
            _ = cancelled.swap(true)
            disposables.dispose()
        }
    }
    |> distinctUntilChanged
}

/// Identity is owned by the I/O queue. A deleted/replaced file invalidates this session.
public final class VoiceMessagePlaybackResumeSession {
    private let resource: VoicePlaybackResumeResource
    private var identity: VoicePlaybackCacheIdentity?

    public init?(engine: TelegramEngine, accountId: Int64, message: EngineMessage, file: TelegramMediaFile, snapshot: VoicePlaybackCacheSnapshot?) {
        guard isVoiceMessagePlaybackResumable(message: message, file: file) else { return nil }
        self.resource = VoicePlaybackResumeResource(engine: engine, accountId: accountId, messageId: message.id, file: file)
        self.identity = snapshot?.identity
    }

    public func write(_ update: VoicePlaybackCheckpointUpdate, duration: Double) {
        let timestamp: Double?
        switch update {
        case .none: return
        case let .store(value): timestamp = value
        case .clear: timestamp = nil
        }
        voicePlaybackResumeQueue.async {
            let result = VoicePlaybackCacheStorage.write(paths: self.resource.paths, key: self.resource.key, timestamp: timestamp, duration: timestamp == nil ? 1.0 : duration, expectedIdentity: self.identity)
            guard let result else { return }
            // Never adopt a replacement file after an identity mismatch.
            if self.identity == nil { self.identity = result }
            voicePlaybackResumeChanges.putNext(self.resource.eventKey)
        }
    }
}
