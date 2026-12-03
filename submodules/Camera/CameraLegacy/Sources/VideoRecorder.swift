import Foundation
import AVFoundation
import UIKit
import Camera
import CoreImage
import SwiftSignalKit
import TelegramCore
import PatchgramAudioPitch

private extension CMSampleBuffer {
    var endTime: CMTime {
        let presentationTime = CMSampleBufferGetPresentationTimeStamp(self)
        let duration = CMSampleBufferGetDuration(self)
        return presentationTime + duration
    }
}

private final class VideoRecorderImpl {
    enum RecorderError: LocalizedError {
        case generic
        case avError(Error)
       
        var errorDescription: String? {
            switch self {
            case .generic:
                return "Error"
            case let .avError(error):
                return error.localizedDescription
            }
        }
    }
    
    private let queue = DispatchQueue(label: "VideoRecorder")
    
    private var assetWriter: AVAssetWriter
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    
    private let ciContext: CIContext
    fileprivate var transitionImage: UIImage?
    private var savedTransitionImage = false
    
    private var pendingAudioSampleBuffers: [CMSampleBuffer] = []
    // Patchgram "Custom pitch": one processor per recording, so the shift is continuous across
    // sample buffers rather than restarting on each one.
    private let patchgramPitchProcessor = PatchgramPitchProcessor()
    
    private var _duration = Atomic<CMTime>(value: .zero)
    var duration: CMTime {
        return self._duration.with { $0 }
    }
        
    private var startedSession = false
    private var lastVideoSampleTime: CMTime = .invalid
    private var recordingStartSampleTime: CMTime = .invalid
    private var recordingStopSampleTime: CMTime = .invalid
    
    private var positionChangeTimestamps: [(Camera.Position, CMTime)] = []
    
    private let configuration: VideoRecorder.Configuration
    private let orientation: AVCaptureVideoOrientation
    private let videoTransform: CGAffineTransform
    private let url: URL
    fileprivate var completion: (Bool, UIImage?, [(Camera.Position, CMTime)]?) -> Void = { _, _, _ in }
    
    private let error = Atomic<Error?>(value: nil)
    
    private var _stopped = Atomic<Bool>(value: false)
    private var stopped: Bool {
        return self._stopped.with { $0 }
    }
    
    private var hasAllVideoBuffers = false
    private var hasAllAudioBuffers = false
    /// The microphone format no settings were accepted for, last time. Every sample still tries again, as it always
    /// has (a reacquired audio session can bring another microphone format, or a usable one), but the format and
    /// each rejected attempt are logged only for a format not just rejected, not for every sample (#288).
    private var lastRejectedAudioFormat: CMFormatDescription?
    
    init?(configuration: VideoRecorder.Configuration, ciContext: CIContext, orientation: AVCaptureVideoOrientation, fileUrl: URL) {
        self.configuration = configuration
        self.ciContext = ciContext
        
        var transform: CGAffineTransform = CGAffineTransform(rotationAngle: .pi / 2.0)
        if orientation == .landscapeLeft {
            transform = CGAffineTransform(rotationAngle: .pi)
        } else if orientation == .landscapeRight {
            transform = CGAffineTransform(rotationAngle: 0.0)
        } else if orientation == .portraitUpsideDown {
            transform = CGAffineTransform(rotationAngle: -.pi / 2.0)
        }
        
        self.orientation = orientation
        self.videoTransform = transform
        self.url = fileUrl
        
        try? FileManager.default.removeItem(at: url)
        guard let assetWriter = try? AVAssetWriter(url: url, fileType: .mp4) else {
            return nil
        }
        self.assetWriter = assetWriter
        self.assetWriter.shouldOptimizeForNetworkUse = false
    }
    
    fileprivate func hasError() -> Error? {
        return self.error.with { $0 }
    }
    
    func start() {
        self.queue.async {
            self.recordingStartSampleTime = CMTime(seconds: CACurrentMediaTime(), preferredTimescale: CMTimeScale(NSEC_PER_SEC))
        }
    }

    func markPositionChange(position: Camera.Position, time: CMTime? = nil) {
        self.queue.async {
            guard self.recordingStartSampleTime.isValid || time != nil else {
                return
            }
            if let time {
                self.positionChangeTimestamps.append((position, time))
            } else {
                let currentTime = CMTime(seconds: CACurrentMediaTime(), preferredTimescale: CMTimeScale(NSEC_PER_SEC))
                let delta = currentTime - self.recordingStartSampleTime
                self.positionChangeTimestamps.append((position, delta))
            }
        }
    }
    
    
    private var previousPresentationTime: Double?
    private var previousAppendTime: Double?
    
    func appendVideoSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        #if compiler(>=6.0) // Xcode 16
        nonisolated(unsafe) let sampleBuffer = sampleBuffer
        #endif
        
        self.queue.async {
            guard self.hasError() == nil else {
                return
            }
            guard !self.stopped else {
                return
            }
            
            guard let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer), CMFormatDescriptionGetMediaType(formatDescription) == kCMMediaType_Video else {
                return
            }
            let presentationTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            
            var failed = false
            if self.videoInput == nil {
                Logger.shared.log("VideoRecorder", "Try adding video input")
                
                let videoSettings = self.configuration.videoSettings
                if self.assetWriter.canApply(outputSettings: videoSettings, forMediaType: .video) {
                    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings, sourceFormatHint: formatDescription)
                    videoInput.expectsMediaDataInRealTime = true
                    videoInput.transform = self.videoTransform
                    if self.assetWriter.canAdd(videoInput) {
                        self.assetWriter.add(videoInput)
                        self.videoInput = videoInput
                        
                        Logger.shared.log("VideoRecorder", "Successfully added video input")
                    } else {
                        failed = true
                    }
                } else {
                    failed = true
                }
            }
            
            if failed {
                Logger.shared.log("VideoRecorder", "Failed to append video buffer")
                self.transitionToFailedStatus(error: .generic)
                return
            }
            
            if self.assetWriter.status == .unknown {
                if sampleBuffer.presentationTimestamp < self.recordingStartSampleTime {
                    return
                }
                if self.videoInput != nil && (self.audioInput != nil || !self.configuration.hasAudio) {
                    if !self.assetWriter.startWriting() {
                        self.transitionToFailedStatus(error: self.assetWriter.error.map(RecorderError.avError) ?? .generic)
                    }
                    return
                }
                return
            } else if self.assetWriter.status == .writing && !self.startedSession {
                self.assetWriter.startSession(atSourceTime: presentationTime)
                self.recordingStartSampleTime = presentationTime
                self.lastVideoSampleTime = presentationTime
                self.startedSession = true
            }
            
            if self.recordingStartSampleTime == .invalid || sampleBuffer.presentationTimestamp < self.recordingStartSampleTime {
                return
            }
           
            if self.assetWriter.status == .writing && self.startedSession {
                if self.recordingStopSampleTime != .invalid && sampleBuffer.presentationTimestamp > self.recordingStopSampleTime {
                    self.hasAllVideoBuffers = true
                    self.maybeFinish()
                    return
                }

                if let videoInput = self.videoInput {
                    // Real-time round capture cannot wait for the encoder: waiting builds a
                    // frame backlog and makes the recording clock lag behind the stop gesture.
                    // Dropped frames keep their original timeline; audio is never retimed.
                    if self.configuration.dropLateVideoFrames {
                        guard self.assetWriter.status == .writing else {
                            self.transitionToFailedStatus(error: self.assetWriter.error.map(RecorderError.avError) ?? .generic)
                            return
                        }
                        guard videoInput.isReadyForMoreMediaData else {
                            return
                        }
                    } else {
                        guard self.waitUntilReady(videoInput) else {
                            self.transitionToFailedStatus(error: self.assetWriter.error.map(RecorderError.avError) ?? .generic)
                            return
                        }
                    }

                    let time = CACurrentMediaTime()
//                    if let previousPresentationTime = self.previousPresentationTime, let previousAppendTime = self.previousAppendTime {
//                        print("appending \(presentationTime.seconds) (\(presentationTime.seconds - previousPresentationTime) ) on \(time) (\(time - previousAppendTime)")
//                    }
                    self.previousPresentationTime = presentationTime.seconds
                    self.previousAppendTime = time
                    
                    if videoInput.append(sampleBuffer) {
                        self.lastVideoSampleTime = presentationTime
                        let startTime = self.recordingStartSampleTime
                        let duration = presentationTime - startTime
                        let _ = self._duration.modify { _ in return duration }
                    } else {
                        self.transitionToFailedStatus(error: self.assetWriter.error.map(RecorderError.avError) ?? .generic)
                        return
                    }
                    
                    if !self.savedTransitionImage, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
                        self.savedTransitionImage = true
                        Queue.concurrentBackgroundQueue().async {
                            let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
                            if let cgImage = self.ciContext.createCGImage(ciImage, from: ciImage.extent) {
                                var orientation: UIImage.Orientation = .right
                                if self.orientation == .landscapeLeft {
                                    orientation = .down
                                } else if self.orientation == .landscapeRight {
                                    orientation = .up
                                } else if self.orientation == .portraitUpsideDown {
                                    orientation = .left
                                }
                                Queue.mainQueue().async {
                                    self.transitionImage = UIImage(cgImage: cgImage, scale: 1.0, orientation: orientation)
                                }
                            } else {
                                self.savedTransitionImage = false
                            }
                        }
                    }
                    
                    if !self.tryAppendingPendingAudioBuffers() {
                        self.transitionToFailedStatus(error: .generic)
                    }
                }
            }
        }
    }
    
    func appendAudioSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        #if compiler(>=6.0) // Xcode 16
        nonisolated(unsafe) let sampleBuffer = sampleBuffer
        #endif
        
        self.queue.async {
            guard self.hasError() == nil && !self.stopped else {
                return
            }
            
            guard let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer), CMFormatDescriptionGetMediaType(formatDescription) == kCMMediaType_Audio else {
                return
            }

            // Patchgram "Custom pitch": shift the captured PCM in place on the way to the writer.
            // Done before the buffer is queued, so a pending buffer is never shifted twice.
            self.patchgramPitchProcessor.process(
                sampleBuffer: sampleBuffer, pitch: PatchgramRuntime.effectiveVoicePitch,
                autoTuneKey: PatchgramRuntime.voiceAutoTuneKey,
                autoTuneScale: PatchgramRuntime.voiceAutoTuneScale,
                autoTuneStrength: PatchgramRuntime.effectiveVoiceAutoTuneStrength
            )
            
            var failed = false
            if self.audioInput == nil {
                Logger.shared.log("VideoRecorder", "Try adding audio input")
                let logsAttempts = self.lastRejectedAudioFormat.map { !CMFormatDescriptionEqual($0, otherFormatDescription: formatDescription) } ?? true

                var audioChannelLayoutSize: Int = 0
                let currentChannelLayout = CMAudioFormatDescriptionGetChannelLayout(formatDescription, sizeOut: &audioChannelLayoutSize)
                let currentChannelLayoutData: Data
                if let currentChannelLayout = currentChannelLayout, audioChannelLayoutSize > 0 {
                    currentChannelLayoutData = Data(bytes: currentChannelLayout, count: audioChannelLayoutSize)
                } else {
                    currentChannelLayoutData = Data()
                }
                
                // A USB microphone's format or channel layout may be one the AAC encoder does not take (#288): see
                // `CameraAudioWriterFormat`.
                let candidates: [CameraAudioWriterFormat?]
                if let currentAudioStreamBasicDescription = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription) {
                    if logsAttempts {
                        Logger.shared.log("VideoRecorder", "Microphone format: \(Int(currentAudioStreamBasicDescription.pointee.mSampleRate)) Hz, \(currentAudioStreamBasicDescription.pointee.mChannelsPerFrame) ch, \(currentAudioStreamBasicDescription.pointee.mBitsPerChannel) bit, layout tag \(currentChannelLayout.map { String($0.pointee.mChannelLayoutTag) } ?? "none")")
                    }
                    candidates = CameraAudioWriterFormat(inputSampleRate: currentAudioStreamBasicDescription.pointee.mSampleRate, inputChannelCount: Int(currentAudioStreamBasicDescription.pointee.mChannelsPerFrame)).candidates
                } else {
                    candidates = [nil, CameraAudioWriterFormat.fallback]
                }
                
                for format in candidates {
                    var audioSettings = self.configuration.audioSettings
                    if let format {
                        audioSettings[AVSampleRateKey] = format.sampleRate
                        audioSettings[AVNumberOfChannelsKey] = format.channelCount
                    }
                    if let format, !format.isInputFormat {
                        // The recommended bitrate was sized for the microphone's format: CameraNeo's for a converted one.
                        audioSettings[AVEncoderBitRatePerChannelKey] = nil
                        audioSettings[AVEncoderBitRateKey] = 64_000
                        var layout = AudioChannelLayout()
                        layout.mChannelLayoutTag = format.channelCount == 1 ? kAudioChannelLayoutTag_Mono : kAudioChannelLayoutTag_Stereo
                        audioSettings[AVChannelLayoutKey] = Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)
                    } else {
                        audioSettings[AVChannelLayoutKey] = currentChannelLayoutData
                    }
                    let formatName = format?.logDescription ?? "the encoder's choice"
                    
                    if self.assetWriter.canApply(outputSettings: audioSettings, forMediaType: .audio) {
                        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings, sourceFormatHint: formatDescription)
                        audioInput.expectsMediaDataInRealTime = true
                        if self.assetWriter.canAdd(audioInput) {
                            self.assetWriter.add(audioInput)
                            self.audioInput = audioInput
                            
                            Logger.shared.log("VideoRecorder", "Successfully added audio input: \(formatName)")
                            break
                        } else if logsAttempts {
                            Logger.shared.log("VideoRecorder", "Audio input not addable: \(formatName)")
                        }
                    } else if logsAttempts {
                        Logger.shared.log("VideoRecorder", "Audio settings not applicable: \(formatName)")
                    }
                }
                if self.audioInput == nil {
                    self.lastRejectedAudioFormat = formatDescription
                    failed = true
                }
            }

            if failed {
                Logger.shared.log("VideoRecorder", "Failed to append audio buffer")
                self.transitionToFailedStatus(error: .generic)
                return
            }
                                    
            if self.recordingStartSampleTime != .invalid {
                if sampleBuffer.presentationTimestamp < self.recordingStartSampleTime {
                    return
                }
                if self.recordingStopSampleTime != .invalid && sampleBuffer.presentationTimestamp > self.recordingStopSampleTime {
                    self.hasAllAudioBuffers = true
                    self.maybeFinish()
                    return
                }
                var result = false
                if self.tryAppendingPendingAudioBuffers() {
                    if self.tryAppendingAudioSampleBuffer(sampleBuffer) {
                        result = true
                    }
                }
                if !result {
                    self.transitionToFailedStatus(error: .generic)
                }
            }
        }
    }
    
    func cancelRecording(completion: @escaping () -> Void) {
        self.queue.async {
            // A finished file may already be used by the preview/send flow. A writer that is
            // merely stopping can still be waiting for buffers or finishWriting to return.
            if self.assetWriter.status == .completed {
                DispatchQueue.main.async {
                    completion()
                }
                return
            }
            let _ = self._stopped.modify { _ in return true }
            self.pendingAudioSampleBuffers = []
            if self.assetWriter.status == .writing {
                self.assetWriter.cancelWriting()
            }
            let fileManager = FileManager()
            try? fileManager.removeItem(at: self.url)
            DispatchQueue.main.async {
                completion()
            }
        }
    }
    
    var isRecording: Bool {
        return !self.stopped
    }
    
    public func stopRecording(at stopTime: CMTime? = nil) {
        self.queue.async {
            var stopTime = stopTime ?? CMTime(seconds: CACurrentMediaTime(), preferredTimescale: CMTimeScale(NSEC_PER_SEC))
            if self.recordingStartSampleTime.isValid {
                if (stopTime - self.recordingStartSampleTime).seconds < 1.5 {
                    stopTime = self.recordingStartSampleTime + CMTime(seconds: 1.5, preferredTimescale: self.recordingStartSampleTime.timescale)
                }
            }
            
            self.recordingStopSampleTime = stopTime
        }
    }
    
    private func maybeFinish() {
        dispatchPrecondition(condition: .onQueue(self.queue))
        guard self.hasAllVideoBuffers && (!self.configuration.hasAudio || self.hasAllAudioBuffers) && !self.stopped else {
            return
        }
        let _ = self._stopped.modify { _ in return true }
        self.finish()
    }
    
    private func finish() {
        dispatchPrecondition(condition: .onQueue(self.queue))
        let completion = self.completion
        if self.recordingStopSampleTime == .invalid {
            Queue.mainQueue().async {
                completion(false, nil, nil)
            }
            return
        }
        
        if let _ = self.error.with({ $0 }) {
            Queue.mainQueue().async {
                completion(false, nil, nil)
            }
            return
        }
        
        if !self.tryAppendingPendingAudioBuffers() {
            Queue.mainQueue().async {
                completion(false, nil, nil)
            }
            return
        }
        
        if self.assetWriter.status == .writing {
            if self.configuration.dropLateVideoFrames {
                // The camera queue can deliver the stop request after newer samples have
                // already reached the writer. End both tracks at the requested capture time.
                self.assetWriter.endSession(atSourceTime: self.recordingStopSampleTime)
                let duration = CMTimeMinimum(self.lastVideoSampleTime, self.recordingStopSampleTime) - self.recordingStartSampleTime
                let _ = self._duration.swap(duration)
            }
            self.assetWriter.finishWriting {
                if self.assetWriter.status != .completed {
                    Queue.mainQueue().async {
                        completion(false, nil, nil)
                    }
                } else {
                    Queue.mainQueue().async {
                        completion(true, self.transitionImage, self.positionChangeTimestamps)
                    }
                }
            }
        } else if let _ = self.assetWriter.error {
            Queue.mainQueue().async {
                completion(false, nil, nil)
            }
        } else {
            Queue.mainQueue().async {
                completion(false, nil, nil)
            }
        }
    }
    
    private func tryAppendingPendingAudioBuffers() -> Bool {
        dispatchPrecondition(condition: .onQueue(self.queue))
        guard self.pendingAudioSampleBuffers.count > 0 else {
            return true
        }
        
        var result = true
        let (sampleBuffersToAppend, pendingSampleBuffers) = self.pendingAudioSampleBuffers.stableGroup(using: { $0.endTime <= self.lastVideoSampleTime })
        for sampleBuffer in sampleBuffersToAppend {
            if !self.internalAppendAudioSampleBuffer(sampleBuffer) {
                result = false
                break
            }
        }
        self.pendingAudioSampleBuffers = pendingSampleBuffers
        return result
    }
    
    private func tryAppendingAudioSampleBuffer(_ sampleBuffer: CMSampleBuffer) -> Bool {
        dispatchPrecondition(condition: .onQueue(self.queue))
        
        var result = true
        if sampleBuffer.endTime > self.lastVideoSampleTime {
            self.pendingAudioSampleBuffers.append(sampleBuffer)
        } else {
            result = self.internalAppendAudioSampleBuffer(sampleBuffer)
        }
        return result
    }
    
    private func internalAppendAudioSampleBuffer(_ sampleBuffer: CMSampleBuffer) -> Bool {
        if self.startedSession, let audioInput = self.audioInput {
            guard self.waitUntilReady(audioInput) else {
                return false
            }
            
            if !audioInput.append(sampleBuffer) {
                return false
            }
        } else {
            
        }
        return true
    }

    private func waitUntilReady(_ input: AVAssetWriterInput) -> Bool {
        dispatchPrecondition(condition: .onQueue(self.queue))
        let deadline = CACurrentMediaTime() + 2.0
        while !input.isReadyForMoreMediaData {
            guard self.assetWriter.status == .writing else {
                return false
            }
            guard CACurrentMediaTime() < deadline else {
                Logger.shared.log("VideoRecorder", "Timed out waiting for writer input")
                return false
            }
            // Keep the wait bounded so a failed encoder cannot retain the writer queue forever.
            Thread.sleep(forTimeInterval: 0.005)
        }
        return self.assetWriter.status == .writing
    }
    
    private func transitionToFailedStatus(error: RecorderError) {
        if self.error.swap(error) == nil {
            Logger.shared.log("VideoRecorder", "Recording failed: \(error)")
        }
    }
}

private extension Sequence {
    func stableGroup(using predicate: (Element) throws -> Bool) rethrows -> ([Element], [Element]) {
        var trueGroup: [Element] = []
        var falseGroup: [Element] = []
        for element in self {
            if try predicate(element) {
                trueGroup.append(element)
            } else {
                falseGroup.append(element)
            }
        }
        return (trueGroup, falseGroup)
    }
}

public final class VideoRecorder {
    var hasFailed: Bool {
        return self.impl.hasError() != nil
    }

    var duration: Double? {
        return self.impl.duration.seconds
    }
    
    enum Result {
        enum Error {
            case generic
        }
        
        case success(UIImage?, Double, [(Camera.Position, Double)])
        case initError(Error)
        case writeError(Error)
        case finishError(Error)
    }
    
    struct Configuration {
        var videoSettings: [String: Any]
        var audioSettings: [String: Any]
        var dropLateVideoFrames: Bool

        init(videoSettings: [String: Any], audioSettings: [String: Any], dropLateVideoFrames: Bool = false) {
            self.videoSettings = videoSettings
            self.audioSettings = audioSettings
            self.dropLateVideoFrames = dropLateVideoFrames
        }

        var hasAudio: Bool {
            return !self.audioSettings.isEmpty
        }
    }
    
    private let impl: VideoRecorderImpl
    fileprivate let configuration: Configuration
    fileprivate let fileUrl: URL
    private let completion: (Result) -> Void
    
    var isRecording: Bool {
        return self.impl.isRecording
    }
    
    init?(configuration: Configuration, ciContext: CIContext, orientation: AVCaptureVideoOrientation, fileUrl: URL, completion: @escaping (Result) -> Void) {
        self.configuration = configuration
        self.fileUrl = fileUrl
        self.completion = completion
        
        guard let impl = VideoRecorderImpl(configuration: configuration, ciContext: ciContext, orientation: orientation, fileUrl: fileUrl) else {
            completion(.initError(.generic))
            return nil
        }
        self.impl = impl
        impl.completion = { [weak self] result, transitionImage, positionChangeTimestamps in
            if let self {
                let duration = self.duration ?? 0.0
                if result {
                    var timestamps: [(Camera.Position, Double)] = []
                    if let positionChangeTimestamps {
                        for (position, time) in positionChangeTimestamps {
                            timestamps.append((position, time.seconds))
                        }
                    }
                    self.completion(.success(transitionImage, duration, timestamps))
                } else {
                    self.completion(.finishError(.generic))
                }
            }
        }
    }
    
    func start() {
        self.impl.start()
    }
    
    func stop(at stopTime: CMTime? = nil) {
        self.impl.stopRecording(at: stopTime)
    }

    func cancel() {
        self.impl.cancelRecording(completion: {})
    }
        
    func markPositionChange(position: Camera.Position, time: CMTime? = nil) {
        self.impl.markPositionChange(position: position, time: time)
    }
        
    func appendSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        guard let formatDescriptor = CMSampleBufferGetFormatDescription(sampleBuffer) else {
            return
        }
        let type = CMFormatDescriptionGetMediaType(formatDescriptor)
        if type == kCMMediaType_Video {
            self.impl.appendVideoSampleBuffer(sampleBuffer)
        } else if type == kCMMediaType_Audio {
            if self.configuration.hasAudio {
                self.impl.appendAudioSampleBuffer(sampleBuffer)
            }
        }
    }
    
    var transitionImage: UIImage? {
        return self.impl.transitionImage
    }
}
