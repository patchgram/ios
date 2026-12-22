import Foundation
import AVFoundation
import CoreMedia
import CoreVideo

/// Reads a clip with VideoToolbox, decoded straight to the size it is shown at.
///
/// FFmpeg decodes in this process at the file's size, and an H.264 decoder keeps up to 16 of those frames for reference:
/// a profile's GIF tab, with 18 clips of up to 1440p playing in ~130 pt tiles, took the app from 380 MB to 1 GB (iPhone
/// 13 Pro Max, 2026-12-22). Here the reference frames stay in the system's decoder and only small frames reach the app.
///
/// Used on one queue at a time.
final class BatchVideoScaledReader {
    enum Result {
        case frame(CMSampleBuffer, duration: CMTime)
        case endOfStream
        case error
    }
    
    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    private let frameDuration: CMTime
    
    /// Nil when the system cannot read the file: the caller falls back to FFmpeg.
    init?(path: String, displayPixelSize: CGSize) {
        guard #available(iOS 17.0, *) else {
            return nil
        }
        // The media cache's files have no extension to tell their type by.
        let asset = AVURLAsset(url: URL(fileURLWithPath: path), options: [AVURLAssetOverrideMIMETypeKey: "video/mp4"])
        guard let track = asset.tracks(withMediaType: .video).first, let reader = try? AVAssetReader(asset: asset) else {
            return nil
        }
        let naturalSize = track.naturalSize
        guard naturalSize.width > 0.0, naturalSize.height > 0.0 else {
            return nil
        }
        // Fills the tile, never larger than the file, rounded to even sizes for 4:2:0.
        let scale = min(1.0, max(displayPixelSize.width / naturalSize.width, displayPixelSize.height / naturalSize.height))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: max(2, Int(ceil(naturalSize.width * scale / 2.0)) * 2),
            kCVPixelBufferHeightKey as String: max(2, Int(ceil(naturalSize.height * scale / 2.0)) * 2),
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            return nil
        }
        reader.add(output)
        guard reader.startReading() else {
            return nil
        }
        self.reader = reader
        self.output = output
        
        let minFrameDuration = track.minFrameDuration
        self.frameDuration = minFrameDuration.isNumeric && minFrameDuration.seconds > 0.0 ? minFrameDuration : CMTime(value: 1, timescale: 30)
    }
    
    deinit {
        self.reader.cancelReading()
    }
    
    func readFrame() -> Result {
        while let sampleBuffer = self.output.copyNextSampleBuffer() {
            // A marker buffer carries no picture.
            guard CMSampleBufferGetImageBuffer(sampleBuffer) != nil else {
                continue
            }
            let duration = CMSampleBufferGetDuration(sampleBuffer)
            return .frame(sampleBuffer, duration: duration.isNumeric && duration.seconds > 0.0 ? duration : self.frameDuration)
        }
        return self.reader.status == .completed ? .endOfStream : .error
    }
}
