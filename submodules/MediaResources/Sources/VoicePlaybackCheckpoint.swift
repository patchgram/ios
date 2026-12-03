import Foundation

public enum VoicePlaybackCheckpointUpdate: Equatable {
    case none
    case store(Double)
    case clear
}

/// Reduces player events to bounded-rate cache writes, with immediate pause/seek saves.
/// All times use the player's monotonic clock; callers supply `now` for deterministic tests.
public final class VoicePlaybackCheckpoint {
    /// How far before its target a restored seek may land and still count as applied.
    static let seekLandingTolerance: Double = 2.0

    private struct Sample {
        var timestamp: Double
        var generationTimestamp: Double
        var baseRate: Double
        var playing: Bool
        var seekId: Int?
    }
    public private(set) var duration: Double
    private var sample: Sample?
    private var lastWriteTime: Double?
    private var pendingSeek: (timestamp: Double, previousId: Int?)?
    private var started = false
    private var finished = false

    public init(duration: Double) {
        self.duration = duration.isFinite && duration > 0 ? duration : 0
    }

    public func update(timestamp: Double, duration: Double, generationTimestamp: Double, baseRate: Double, playing: Bool, seekId: Int, now: Double) -> VoicePlaybackCheckpointUpdate {
        guard !self.finished, timestamp.isFinite, timestamp >= 0, duration.isFinite, duration > 0,
              generationTimestamp.isFinite, baseRate.isFinite, baseRate > 0, now.isFinite else {
            return .none
        }
        var acknowledgedSeek = false
        if let pendingSeek = self.pendingSeek {
            // A second seek while buffering can reuse the same seek ID. Accept its
            // target, while rejecting old statuses queued before the requested seek.
            let target = min(pendingSeek.timestamp, duration)
            let reachedTarget = abs(timestamp - target) <= 0.25
            if let previousId = pendingSeek.previousId {
                guard previousId != seekId || reachedTarget else { return .none }
            } else {
                // A newly created player emits a zero status before applying its initial seek. A seek can also land a
                // little before its target (on a keyframe): that is where playback really is, and leaving the seek
                // unacknowledged would drop every status after it, so a pause or close saved the stale target again.
                let landedBeforeTarget = timestamp > 0 && timestamp < target && target - timestamp <= VoicePlaybackCheckpoint.seekLandingTolerance
                guard reachedTarget || landedBeforeTarget else { return .none }
            }
            self.pendingSeek = nil
            acknowledgedSeek = true
        }
        let previous = self.sample
        self.duration = duration
        self.sample = Sample(timestamp: min(timestamp, duration), generationTimestamp: generationTimestamp, baseRate: baseRate, playing: playing, seekId: seekId)
        if playing { self.started = true }
        guard self.started else { return .none }
        if acknowledgedSeek || self.lastWriteTime == nil || previous?.playing != playing || previous?.seekId != seekId || now - (self.lastWriteTime ?? now) >= 1.0 {
            return self.flush(now: now)
        }
        return .none
    }

    public func seek(to timestamp: Double, now: Double) -> VoicePlaybackCheckpointUpdate {
        guard timestamp.isFinite, timestamp >= 0, now.isFinite else { return .none }
        let position = self.duration > 0 ? min(timestamp, self.duration) : timestamp
        let previousId = self.sample?.seekId
        self.pendingSeek = (position, previousId)
        self.sample = Sample(timestamp: position, generationTimestamp: 0, baseRate: self.sample?.baseRate ?? 1.0, playing: false, seekId: previousId)
        self.started = true
        self.finished = false
        return self.flush(now: now)
    }

    public func flush(now: Double) -> VoicePlaybackCheckpointUpdate {
        guard self.started, !self.finished, let sample = self.sample, self.duration > 0, now.isFinite else { return .none }
        var position = sample.timestamp
        if sample.playing && sample.generationTimestamp > 0 {
            position += max(0, now - sample.generationTimestamp) * sample.baseRate
        }
        self.lastWriteTime = now
        if position <= 0 || position >= self.duration { return .clear }
        return .store(position)
    }

    public func pause(now: Double) -> VoicePlaybackCheckpointUpdate {
        let update = self.flush(now: now)
        if var sample = self.sample {
            switch update {
            case let .store(position): sample.timestamp = position
            case .clear: sample.timestamp = 0
            case .none: return update
            }
            sample.playing = false
            sample.generationTimestamp = 0
            self.sample = sample
        }
        return update
    }

    /// Stops tracking before the video player returns to its silent preview loop.
    public func stop(now: Double) -> VoicePlaybackCheckpointUpdate {
        let update = self.flush(now: now)
        self.finished = true
        self.sample = nil
        self.pendingSeek = nil
        return update
    }

    public func finish() -> VoicePlaybackCheckpointUpdate {
        guard !self.finished else { return .none }
        self.finished = true
        self.started = false
        self.pendingSeek = nil
        self.sample = nil
        return .clear
    }
}
