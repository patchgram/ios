import Foundation
import AVFoundation

// Decodes a soundpad file to the exact layout the call mixer consumes: 48 kHz mono int16 LE
// interleaved PCM. The mixer resamples on the audio thread when the device runs at another rate
// (16 kHz on low-complexity devices), so decoding is always done at one fixed rate here.
public enum PatchgramSoundpadDecoder {
    public static let sampleRate: Double = 48000.0

    // 30 s at 48 kHz mono int16 — anything past this is a decoder bug or a tampered file, and the
    // whole buffer sits in memory for the duration of the call playback.
    private static let maximumBytes = Int(sampleRate) * 2 * 31

    public static func decodePCM(url: URL) -> (data: Data, duration: Double)? {
        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM as NSNumber,
            AVSampleRateKey: self.sampleRate as NSNumber,
            AVLinearPCMBitDepthKey: 16 as NSNumber,
            AVLinearPCMIsNonInterleaved: false as NSNumber,
            AVLinearPCMIsFloatKey: false as NSNumber,
            AVLinearPCMIsBigEndianKey: false as NSNumber,
            AVNumberOfChannelsKey: 1 as NSNumber
        ]

        let asset = AVURLAsset(url: url)
        guard let assetReader = try? AVAssetReader(asset: asset) else {
            return nil
        }
        let readerOutput = AVAssetReaderAudioMixOutput(audioTracks: asset.tracks, audioSettings: outputSettings)
        guard assetReader.canAdd(readerOutput) else {
            return nil
        }
        assetReader.add(readerOutput)
        guard assetReader.startReading() else {
            return nil
        }

        var data = Data()
        while assetReader.status == .reading {
            guard let nextBuffer = readerOutput.copyNextSampleBuffer() else {
                break
            }
            var abl = AudioBufferList()
            var blockBuffer: CMBlockBuffer? = nil
            CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(nextBuffer, bufferListSizeNeededOut: nil, bufferListOut: &abl, bufferListSize: MemoryLayout<AudioBufferList>.size, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, blockBufferOut: &blockBuffer)
            let size = Int(CMSampleBufferGetTotalSampleSize(nextBuffer))
            if size != 0, let mData = abl.mBuffers.mData {
                data.append(Data(bytes: mData, count: size))
            }
            if data.count > self.maximumBytes {
                return nil
            }
        }
        guard !data.isEmpty else {
            return nil
        }
        let duration = Double(data.count / 2) / self.sampleRate
        return (data, duration)
    }
}
