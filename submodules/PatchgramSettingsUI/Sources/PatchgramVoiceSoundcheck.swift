import Foundation
import AVFoundation
import SwiftSignalKit
import TelegramCore
import TelegramAudio
import PatchgramAudioPitch

/// Patchgram "Hear yourself" (Round Videos & Voice Messages ▸ Voice effects): plays the
/// microphone straight back through the same pitch / autotune processing a recording applies, so
/// Custom pitch and Autotune can be tuned by ear.
///
/// Three things make it match a real recording rather than merely resemble one:
/// - it takes the audio session as a `.record` holder, which is what makes `ManagedAudioSession`
///   apply the "Recording microphone" choice (`applyRecordingInputMode`) — so the chosen mic is
///   the one heard, and a change of choice is picked up by restarting (`restart()`);
/// - it reads the effect parameters on every buffer from the same `PatchgramRuntime` values the
///   real path reads (`Effects.voiceMessages` for recordings, `Effects.calls` for calls), so moving a
///   slider is heard immediately;
/// - the samples go through the shared `PatchgramPitchProcessor` as 16-bit PCM, the recorder's
///   own format, rather than a float re-implementation.
///
/// Playback goes to the receiver, or to headphones when they are connected: the loudspeaker would
/// feed straight back into the microphone.
final class PatchgramVoiceSoundcheck {
    struct Effects {
        var pitch: Int32
        var autoTuneKey: Int32
        var autoTuneScale: Int32
        var autoTuneStrength: Int32

        /// What `ManagedAudioRecorder` and the round-video recorder apply.
        static func voiceMessages() -> Effects {
            return Effects(pitch: PatchgramRuntime.effectiveVoicePitch, autoTuneKey: PatchgramRuntime.voiceAutoTuneKey, autoTuneScale: PatchgramRuntime.voiceAutoTuneScale, autoTuneStrength: PatchgramRuntime.effectiveVoiceAutoTuneStrength)
        }

        /// What a call hands its audio device (`OngoingCallContext`).
        static func calls() -> Effects {
            return Effects(pitch: PatchgramRuntime.effectiveCallPitch, autoTuneKey: PatchgramRuntime.callAutoTuneKey, autoTuneScale: PatchgramRuntime.callAutoTuneScale, autoTuneStrength: PatchgramRuntime.effectiveCallAutoTuneStrength)
        }
    }

    private let audioSession: ManagedAudioSession
    private let effects: () -> Effects
    private let queue = Queue(name: "org.patchgram.voice-soundcheck")

    private var sessionDisposable: Disposable?
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var generation: Int = 0

    private(set) var isActive = false

    init(audioSession: ManagedAudioSession, effects: @escaping () -> Effects) {
        self.audioSession = audioSession
        self.effects = effects
    }

    deinit {
        self.sessionDisposable?.dispose()
        let engine = self.engine
        let player = self.player
        self.queue.async {
            PatchgramVoiceSoundcheck.teardown(engine: engine, player: player)
        }
    }

    func start() {
        if self.isActive {
            return
        }
        self.isActive = true
        self.generation += 1
        let generation = self.generation
        let queue = self.queue
        // Not `.record(speaker: false, …)` and not `withOthers: true`, though both read like "no
        // loudspeaker": `speaker: false` makes the session override output to the loudspeaker, and a
        // mixing record session sets `.defaultToSpeaker`. Either way the monitor howled through the
        // loudspeaker. `speaker: true` without mixing resets the override, leaving playAndRecord's
        // own route: the receiver, or headphones when connected.
        self.sessionDisposable = self.audioSession.push(audioSessionType: .record(speaker: true, video: false, withOthers: false), activate: { [weak self] _ in
            queue.async {
                guard let self, self.isActive, self.generation == generation else {
                    return
                }
                self.startEngine()
            }
        }, deactivate: { [weak self] _ in
            return Signal { subscriber in
                queue.async {
                    self?.stopEngine()
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
        })
    }

    func stop() {
        if !self.isActive {
            return
        }
        self.isActive = false
        self.generation += 1
        self.queue.async { [weak self] in
            self?.stopEngine()
        }
        let disposable = self.sessionDisposable
        self.sessionDisposable = nil
        disposable?.dispose()
    }

    /// Takes the session again, so a newly chosen microphone is applied: the session applies the
    /// input choice when a recording holder activates, not while one is already running.
    func restart() {
        guard self.isActive else {
            return
        }
        self.stop()
        self.start()
    }

    private func startEngine() {
        self.stopEngine()

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
              let monoFormat = AVAudioFormat(standardFormatWithSampleRate: inputFormat.sampleRate, channels: 1) else {
            return
        }
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: monoFormat)

        let processor = PatchgramPitchProcessor()
        let effects = self.effects
        let sampleRate = Int(inputFormat.sampleRate)
        var scratch: [Int16] = []
        // Buffers waiting to be played. A playback clock that runs slightly slower than the input
        // would otherwise let the delay grow without bound; past a few buffers one is dropped.
        let pending = Atomic<Int>(value: 0)

        input.installTap(onBus: 0, bufferSize: 512, format: inputFormat) { [weak player] buffer, _ in
            guard let player, let source = buffer.floatChannelData?[0] else {
                return
            }
            let frameCount = Int(buffer.frameLength)
            if frameCount == 0 {
                return
            }
            if pending.with({ $0 }) > 4 {
                return
            }
            if scratch.count < frameCount {
                scratch = [Int16](repeating: 0, count: frameCount)
            }
            scratch.withUnsafeMutableBufferPointer { samples in
                guard let base = samples.baseAddress else {
                    return
                }
                for i in 0 ..< frameCount {
                    base[i] = Int16(max(-1.0, min(1.0, source[i])) * 32767.0)
                }
                let current = effects()
                processor.process(
                    samples: base,
                    frameCount: frameCount,
                    channels: 1,
                    sampleRate: sampleRate,
                    pitch: current.pitch,
                    autoTuneKey: current.autoTuneKey,
                    autoTuneScale: current.autoTuneScale,
                    autoTuneStrength: current.autoTuneStrength
                )
            }
            guard let output = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: AVAudioFrameCount(frameCount)), let destination = output.floatChannelData?[0] else {
                return
            }
            output.frameLength = AVAudioFrameCount(frameCount)
            for i in 0 ..< frameCount {
                destination[i] = Float(scratch[i]) / 32768.0
            }
            let _ = pending.modify { $0 + 1 }
            player.scheduleBuffer(output, completionHandler: {
                let _ = pending.modify { max(0, $0 - 1) }
            })
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            return
        }
        player.play()
        self.engine = engine
        self.player = player
    }

    private func stopEngine() {
        let engine = self.engine
        let player = self.player
        self.engine = nil
        self.player = nil
        PatchgramVoiceSoundcheck.teardown(engine: engine, player: player)
    }

    private static func teardown(engine: AVAudioEngine?, player: AVAudioPlayerNode?) {
        guard let engine else {
            return
        }
        engine.inputNode.removeTap(onBus: 0)
        player?.stop()
        engine.stop()
    }
}
