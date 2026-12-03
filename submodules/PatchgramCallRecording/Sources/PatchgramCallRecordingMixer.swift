import Foundation
import AVFoundation

public enum PatchgramCallRecordingFormat: Int32 {
    case m4a = 0
    case wav = 1

    public var fileExtension: String {
        switch self {
        case .m4a:
            return "m4a"
        case .wav:
            return "wav"
        }
    }

    public var displayName: String {
        switch self {
        case .m4a:
            return "M4A (AAC)"
        case .wav:
            return "WAV"
        }
    }
}

// Which side(s) of the call to include in the saved recording.
public enum PatchgramCallRecordingVoiceCapture: Int32 {
    case onlyMe = 0
    case onlyInterlocutor = 1
    case everyone = 2

    public var displayName: String {
        switch self {
        case .onlyMe:
            return "Only me"
        case .onlyInterlocutor:
            return "Only interlocutor"
        case .everyone:
            return "Everyone"
        }
    }
}

// Mixes the two per-direction WAV tracks (microphone + remote playout) that the call engine captured
// into a single mono track and transcodes it to the requested output format. Runs synchronously — the
// caller dispatches it off the main thread.
//
// Streams in chunks: both tracks are read, mixed and written a block at a time, so memory stays at a
// few blocks whatever the call length. Reading each track whole (float buffer, Int16 copy, mixed copy)
// peaked above 1.5 GB for an hour-long call, which the system kills the app for — and the salvage of
// an interrupted recording runs this same mix on launch.
public enum PatchgramCallRecordingMixer {
    private static let chunkFrames: AVAudioFrameCount = 8192

    // Returns the duration in seconds on success, nil on failure.
    @discardableResult
    public static func mix(micURL: URL, playoutURL: URL, outputURL: URL, format: PatchgramCallRecordingFormat, capture: PatchgramCallRecordingVoiceCapture = .everyone) -> Double? {
        let mic = capture == .onlyInterlocutor ? nil : MonoTrackReader(url: micURL, chunkFrames: self.chunkFrames)
        let playout = capture == .onlyMe ? nil : MonoTrackReader(url: playoutURL, chunkFrames: self.chunkFrames)
        let sampleRate = playout?.sampleRate ?? mic?.sampleRate ?? 48000.0
        let totalFrames = max(mic?.length ?? 0, playout?.length ?? 0)
        if totalFrames <= 0 {
            return nil
        }

        try? FileManager.default.removeItem(at: outputURL)
        let settings: [String: Any]
        switch format {
        case .wav:
            settings = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
        case .m4a:
            settings = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 64000
            ]
        }
        guard let outFile = try? AVAudioFile(forWriting: outputURL, settings: settings),
              let outBuffer = AVAudioPCMBuffer(pcmFormat: outFile.processingFormat, frameCapacity: self.chunkFrames),
              let dst = outBuffer.floatChannelData else {
            return nil
        }

        var micChunk = [Int16](repeating: 0, count: Int(self.chunkFrames))
        var playoutChunk = [Int16](repeating: 0, count: Int(self.chunkFrames))
        var written = 0
        while true {
            let micCount = mic?.read(into: &micChunk) ?? 0
            let playoutCount = playout?.read(into: &playoutChunk) ?? 0
            let n = max(micCount, playoutCount)
            if n == 0 {
                break
            }
            for i in 0 ..< n {
                let a = i < micCount ? Int32(micChunk[i]) : 0
                let b = i < playoutCount ? Int32(playoutChunk[i]) : 0
                dst[0][i] = Float(Int16(clamping: a + b)) / 32768.0
            }
            outBuffer.frameLength = AVAudioFrameCount(n)
            do {
                try outFile.write(from: outBuffer)
            } catch {
                return nil
            }
            written += n
        }
        if written == 0 {
            return nil
        }
        return Double(written) / sampleRate
    }
}

// Reads one captured track a block at a time, downmixed to mono Int16 the way the whole-file reader
// did it: the channel average, clamped to [-1, 1], scaled by 32767 and truncated.
private final class MonoTrackReader {
    private let file: AVAudioFile
    private let buffer: AVAudioPCMBuffer
    private var isFinished = false
    let sampleRate: Double
    let length: Int64

    init?(url: URL, chunkFrames: AVAudioFrameCount) {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunkFrames) else {
            return nil
        }
        self.file = file
        self.buffer = buffer
        self.sampleRate = file.processingFormat.sampleRate
        self.length = file.length
    }

    // Fills `samples` from its start and returns how many frames it read; 0 at the end or on error.
    func read(into samples: inout [Int16]) -> Int {
        if self.isFinished {
            return 0
        }
        do {
            try self.file.read(into: self.buffer, frameCount: min(self.buffer.frameCapacity, AVAudioFrameCount(samples.count)))
        } catch {
            self.isFinished = true
            return 0
        }
        let frames = Int(self.buffer.frameLength)
        guard frames > 0, let floatData = self.buffer.floatChannelData else {
            self.isFinished = true
            return 0
        }
        let channels = Int(self.buffer.format.channelCount)
        let divisor = Float(max(1, channels))
        for f in 0 ..< frames {
            var sum: Float = 0.0
            for c in 0 ..< channels {
                sum += floatData[c][f]
            }
            let value = max(-1.0, min(1.0, sum / divisor))
            samples[f] = Int16(value * 32767.0)
        }
        return frames
    }
}
