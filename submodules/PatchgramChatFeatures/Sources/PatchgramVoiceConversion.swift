import Foundation
import AVFoundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import LegacyComponents
import OpusBinding
import AudioWaveform

// Patchgram: turn an ordinary audio file into a voice message.
//
// A voice message is not a file with a flag on it — it is Opus in an Ogg container at 48 kHz mono,
// which is what every client knows how to play as a waveform and what the "hold to listen" surfaces
// expect. So the picked file is decoded to plain samples and encoded again through the same writer
// the recorder uses, rather than being relabelled.
//
// Anything AVFoundation can open is accepted: mp3, m4a, wav, another ogg. What comes out is always
// the one format, whatever went in.

public enum PatchgramVoiceConversionError {
    case unreadable
    case encodingFailed
}

public struct PatchgramConvertedVoice {
    public let path: String
    public let duration: Double
    public let waveform: Data
}

// The rate the Opus writer is built around: `opusenc.m` fixes both its input rate and its coding
// rate at 48 kHz and does no resampling of its own, and it divides the samples it was given by that
// number to report a duration. Feeding it 16 kHz therefore produced a track a third as long — the
// log said it plainly: 2,729,448 samples in at 16 kHz, 170.6 seconds of audio, 56.9 reported.
//
// What went wrong the first time round, at this same rate, was the channel count: without the layout
// asked for below the reader was free to hand back stereo, and interleaved pairs fed to a mono
// encoder are what made it play fast.
private let patchgramVoiceSampleRate: Double = 48000.0

/// Reduces the samples to the 5-bit, 100-column shape the waveform attribute carries.
private func patchgramWaveform(from peaks: [Int16]) -> Data {
    let barCount = 100
    var scaled = [Int16](repeating: 0, count: barCount)
    if !peaks.isEmpty {
        let perBar = max(1, peaks.count / barCount)
        var maxPeak: Int16 = 1
        for index in 0 ..< barCount {
            let start = index * perBar
            if start >= peaks.count {
                break
            }
            let end = min(peaks.count, start + perBar)
            // The loudness of the stretch, not its single loudest instant. A peak is reached by any
            // one sample, and in music nearly every stretch contains one, so peaks put almost every
            // bar at the top; the average energy is what makes the shape of the sound visible.
            var sumOfSquares: Double = 0.0
            for sampleIndex in start ..< end {
                let value = Double(peaks[sampleIndex])
                sumOfSquares += value * value
            }
            let rootMeanSquare = Int16(clamping: Int(sqrt(sumOfSquares / Double(max(1, end - start)))))
            scaled[index] = rootMeanSquare
            maxPeak = max(maxPeak, rootMeanSquare)
        }
        // Measured against the average bar rather than the loudest, the way the recorder does it.
        // Against the loudest, music — which is near full scale almost everywhere — flattens into a
        // solid block, which is what a converted track came out looking like.
        var sum: Int64 = 0
        for index in 0 ..< barCount {
            sum += Int64(scaled[index])
        }
        var reference = Int64(Double(sum) * 1.8 / Double(barCount))
        reference = max(reference, 2500)
        reference = min(reference, Int64(maxPeak))
        reference = max(reference, 1)
        for index in 0 ..< barCount {
            let value = min(Int64(scaled[index]), reference)
            scaled[index] = Int16(clamping: min(31, value * 31 / reference))
        }
    }
    // The attribute carries a packed bitstream of five bits per bar, not an array of numbers.
    // Handing it the numbers themselves is why a converted voice message arrived with a flat
    // waveform: every other byte was a zero, and the reader read those zeros as bars.
    let samples = scaled.withUnsafeBufferPointer { buffer in
        return Data(buffer: buffer)
    }
    return AudioWaveform(samples: samples, peak: 31).makeBitstream()
}

public func patchgramConvertAudioToVoice(path: String) -> Signal<PatchgramConvertedVoice, PatchgramVoiceConversionError> {
    return Signal { subscriber in
        let queue = Queue()
        queue.async {
            let asset = AVURLAsset(url: URL(fileURLWithPath: path))
            print("PGVOICE source=\(path) exists=\(FileManager.default.fileExists(atPath: path))")
            guard let track = asset.tracks(withMediaType: .audio).first, let reader = try? AVAssetReader(asset: asset) else {
                print("PGVOICE no audio track or reader")
                subscriber.putError(.unreadable)
                return
            }
            print("PGVOICE assetDuration=\(CMTimeGetSeconds(asset.duration)) trackDuration=\(CMTimeGetSeconds(track.timeRange.duration))")
            for description in track.formatDescriptions {
                let formatDescription = description as! CMAudioFormatDescription
                if let basic = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription) {
                    print("PGVOICE sourceFormat rate=\(basic.pointee.mSampleRate) channels=\(basic.pointee.mChannelsPerFrame)")
                }
            }

            // The reader does the resampling and the downmix, so what reaches the encoder is already
            // the one shape it accepts.
            let outputSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: patchgramVoiceSampleRate,
                AVNumberOfChannelsKey: 1,
                AVChannelLayoutKey: {
                    var layout = AudioChannelLayout()
                    layout.mChannelLayoutTag = kAudioChannelLayoutTag_Mono
                    return Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)
                }(),
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
            guard reader.canAdd(output) else {
                subscriber.putError(.unreadable)
                return
            }
            reader.add(output)

            let dataItem = TGDataItem()
            let writer = TGOggOpusWriter()
            writer.vendorString = PatchgramVoiceOrigin(rawValue: PatchgramRuntime.voiceOriginTargetId)?.vendor
            guard writer.begin(with: dataItem) else {
                subscriber.putError(.encodingFailed)
                return
            }

            guard reader.startReading() else {
                subscriber.putError(.unreadable)
                return
            }

            // One call to the writer encodes exactly one frame — 960 samples — and quietly ignores
            // whatever else is in the buffer, while still counting all of it towards the duration.
            // That is why a track came out claiming its full length but holding a fraction of the
            // audio: the reader hands over large buffers, and all but the first frame of each was
            // dropped. So the samples are queued and handed over one frame at a time.
            let frameSampleCount = 960
            var pendingSamples: [Int16] = []
            var peaks: [Int16] = []
            var totalSampleCount = 0

            let writeFrames: (Bool) -> Void = { flush in
                while pendingSamples.count >= frameSampleCount || (flush && !pendingSamples.isEmpty) {
                    let count = min(frameSampleCount, pendingSamples.count)
                    var frame = Array(pendingSamples[0 ..< count])
                    pendingSamples.removeFirst(count)
                    frame.withUnsafeMutableBufferPointer { buffer in
                        buffer.baseAddress?.withMemoryRebound(to: UInt8.self, capacity: count * 2) { bytes in
                            let _ = writer.writeFrame(bytes, frameByteCount: UInt(count * 2))
                        }
                    }
                }
            }
            var loggedOutputFormat = false
            while let sampleBuffer = output.copyNextSampleBuffer() {
                if !loggedOutputFormat, let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer), let basic = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription) {
                    loggedOutputFormat = true
                    print("PGVOICE readerOutput rate=\(basic.pointee.mSampleRate) channels=\(basic.pointee.mChannelsPerFrame) bits=\(basic.pointee.mBitsPerChannel)")
                }
                guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else {
                    continue
                }
                var length = 0
                var dataPointer: UnsafeMutablePointer<Int8>?
                guard CMBlockBufferGetDataPointer(blockBuffer, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &dataPointer) == noErr, let dataPointer, length > 0 else {
                    continue
                }
                // Copied out rather than read in place: the buffer is not promised to be aligned for
                // 16-bit reads, and its length is not promised to be an even number of them.
                var samples = [Int16](repeating: 0, count: length / 2)
                samples.withUnsafeMutableBytes { destination in
                    destination.copyMemory(from: UnsafeRawBufferPointer(start: dataPointer, count: (length / 2) * 2))
                }
                totalSampleCount += samples.count
                pendingSamples.append(contentsOf: samples)
                writeFrames(false)
                for index in stride(from: 0, to: samples.count, by: 16) {
                    let value = samples[index]
                    // Negating the smallest value overflows, and overflow is a trap, not a wrong
                    // number — one sample at the very bottom of the range was enough to end this.
                    peaks.append(value == Int16.min ? Int16.max : (value < 0 ? -value : value))
                }
            }
            writeFrames(true)

            if reader.status != .completed {
                subscriber.putError(.unreadable)
                return
            }

            let duration = writer.encodedDuration()
            print("PGVOICE fed samples=\(totalSampleCount) seconds=\(Double(totalSampleCount) / patchgramVoiceSampleRate) encodedDuration=\(duration) encodedBytes=\(writer.encodedBytes())")
            let _ = writer.pause()
            guard writer.encodedBytes() > 0 else {
                subscriber.putError(.encodingFailed)
                return
            }

            let outputPath = NSTemporaryDirectory() + "/patchgram-voice-\(Int64.random(in: 0 ..< Int64.max)).ogg"
            guard let data = dataItem.data(), (try? data.write(to: URL(fileURLWithPath: outputPath))) != nil else {
                subscriber.putError(.encodingFailed)
                return
            }

            subscriber.putNext(PatchgramConvertedVoice(path: outputPath, duration: duration, waveform: patchgramWaveform(from: peaks)))
            subscriber.putCompletion()
        }
        return EmptyDisposable
    }
}

/// Gets the picked audio onto disk under a name AVFoundation can make sense of.
///
/// A picked file is not necessarily a file yet: from Files or from the music list it is a resource
/// the media box has to fetch first. And even once fetched it is stored under a name with no
/// extension, which is enough on its own to make the decoder refuse a perfectly good mp3 — hence the
/// copy with the original suffix put back.
public func patchgramFetchAudioForConversion(context: AccountContext, file: TelegramMediaFile) -> Signal<String, PatchgramVoiceConversionError> {
    var fileName = "audio"
    for attribute in file.attributes {
        if case let .FileName(value) = attribute {
            fileName = value
        }
    }
    var pathExtension = (fileName as NSString).pathExtension
    if pathExtension.isEmpty {
        switch file.mimeType {
        case "audio/mpeg", "audio/mp3":
            pathExtension = "mp3"
        case "audio/mp4", "audio/m4a", "audio/x-m4a":
            pathExtension = "m4a"
        case "audio/wav", "audio/x-wav":
            pathExtension = "wav"
        case "audio/flac", "audio/x-flac":
            pathExtension = "flac"
        default:
            pathExtension = "m4a"
        }
    }

    if let resource = file.resource as? LocalFileReferenceMediaResource, FileManager.default.fileExists(atPath: resource.localFilePath) {
        if (resource.localFilePath as NSString).pathExtension.lowercased() == pathExtension.lowercased() {
            return .single(resource.localFilePath)
        }
    }

    let fetched = context.engine.resources.fetch(reference: .standalone(resource: file.resource), userLocation: .other, userContentType: .audio)
    return Signal { subscriber in
        let fetchDisposable = fetched.start()
        let dataDisposable = (context.engine.resources.data(resource: EngineMediaResource(file.resource))
        |> filter { $0.isComplete }
        |> take(1)).start(next: { data in
            let destination = NSTemporaryDirectory() + "/patchgram-source-\(Int64.random(in: 0 ..< Int64.max)).\(pathExtension)"
            do {
                try FileManager.default.copyItem(atPath: data.path, toPath: destination)
                subscriber.putNext(destination)
                subscriber.putCompletion()
            } catch {
                subscriber.putError(.unreadable)
            }
        })
        return ActionDisposable {
            fetchDisposable.dispose()
            dataDisposable.dispose()
        }
    }
}

/// Whether this is something the voice route can be offered for.
public func patchgramIsConvertibleAudio(_ file: TelegramMediaFile) -> Bool {
    if file.isVoice {
        return false
    }
    if file.isMusic || file.mimeType.hasPrefix("audio/") {
        return true
    }
    return false
}
