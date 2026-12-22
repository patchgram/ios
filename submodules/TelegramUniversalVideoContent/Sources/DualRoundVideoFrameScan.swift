import Foundation
import AVFoundation
import CoreVideo
import SwiftSignalKit
import PhotoResources

/// When each camera's square of a two-camera round video actually holds a picture.
///
/// The sender's atlas leaves a camera's square blank (white) while that camera warms up or after it stops, and the
/// display events switch the picture-in-picture on before its camera has frames (about a second, measured on a
/// 13.5.2 video). The official client waits for a picture; this reads the downloaded file once and records, per
/// decoded frame, whether the primary and the secondary squares are blank.
public final class DualRoundVideoFrameScan {
    public struct Sample {
        public let time: Double
        public let primaryBlank: Bool
        public let secondaryBlank: Bool
    }

    public let samples: [Sample]

    init(samples: [Sample]) {
        self.samples = samples
    }

    /// Whether the square the state shows as the picture-in-picture is blank at `time`.
    public func isPipBlank(state: DualRoundVideoDisplayState, at time: Double) -> Bool {
        guard let sample = self.sample(at: time) else {
            return false
        }
        return state.swapped ? sample.primaryBlank : sample.secondaryBlank
    }

    private func sample(at time: Double) -> Sample? {
        guard !self.samples.isEmpty else {
            return nil
        }
        var low = 0
        var high = self.samples.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if self.samples[mid].time <= time {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return self.samples[low]
    }

    private static let queue = Queue(name: "DualRoundVideoFrameScan", qos: .utility)
    private static var cache: [String: DualRoundVideoFrameScan] = [:]
    private static let cacheLock = NSLock()

    public static func scan(path: String, timeline: DualRoundVideoTimeline) -> Signal<DualRoundVideoFrameScan?, NoError> {
        return Signal { subscriber in
            cacheLock.lock()
            let cached = cache[path]
            cacheLock.unlock()
            if let cached {
                subscriber.putNext(cached)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let cancelled = Atomic<Bool>(value: false)
            queue.async {
                let result = performScan(path: path, timeline: timeline, isCancelled: { cancelled.with { $0 } })
                if let result {
                    cacheLock.lock()
                    if cache.count > 32 {
                        cache.removeAll()
                    }
                    cache[path] = result
                    cacheLock.unlock()
                }
                subscriber.putNext(result)
                subscriber.putCompletion()
            }
            return ActionDisposable {
                let _ = cancelled.swap(true)
            }
        }
    }

    private static func performScan(path: String, timeline: DualRoundVideoTimeline, isCancelled: () -> Bool) -> DualRoundVideoFrameScan? {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        guard let track = asset.tracks(withMediaType: .video).first, let reader = try? AVAssetReader(asset: asset) else {
            return nil
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            return nil
        }
        reader.add(output)
        guard reader.startReading() else {
            return nil
        }
        var samples: [Sample] = []
        while let sampleBuffer = output.copyNextSampleBuffer() {
            if isCancelled() {
                reader.cancelReading()
                return nil
            }
            guard let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                continue
            }
            let time = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
            let state = timeline.state(at: time).state
            CVPixelBufferLockBaseAddress(imageBuffer, .readOnly)
            let primaryBlank = state.primary.flatMap { isBlank(buffer: imageBuffer, rect: $0) } ?? false
            let secondaryBlank = state.secondary.flatMap { isBlank(buffer: imageBuffer, rect: $0) } ?? true
            CVPixelBufferUnlockBaseAddress(imageBuffer, .readOnly)
            samples.append(Sample(time: time, primaryBlank: primaryBlank, secondaryBlank: secondaryBlank))
        }
        samples.sort(by: { $0.time < $1.time })
        return DualRoundVideoFrameScan(samples: samples)
    }

    /// A square is blank when a grid of points across its middle is all but pure white.
    private static func isBlank(buffer: CVPixelBuffer, rect: CGRect) -> Bool {
        guard let base = CVPixelBufferGetBaseAddress(buffer) else {
            return false
        }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        var total = 0
        var white = 0
        for iy in 0 ..< 5 {
            for ix in 0 ..< 5 {
                let x = Int(rect.minX + rect.width * (0.2 + 0.15 * CGFloat(ix)))
                let y = Int(rect.minY + rect.height * (0.2 + 0.15 * CGFloat(iy)))
                guard x >= 0, y >= 0, x < width, y < height else {
                    continue
                }
                let offset = y * bytesPerRow + x * 4
                let b = pixels[offset]
                let g = pixels[offset + 1]
                let r = pixels[offset + 2]
                total += 1
                if r > 240 && g > 240 && b > 240 {
                    white += 1
                }
            }
        }
        return total > 0 && white == total
    }
}
