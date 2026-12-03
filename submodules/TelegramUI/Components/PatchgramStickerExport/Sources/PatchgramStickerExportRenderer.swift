import Foundation
import UIKit
import CoreMedia
import ImageIO
import UniformTypeIdentifiers
import Display
import GZip
import LottieBinding
import WebPBinding
import UniversalMediaPlayer

// Turns one downloaded sticker file into the requested export format. Everything here is
// synchronous and runs on the export manager's conversion queue, never on the main thread.

enum PatchgramStickerExportRenderError: Error {
    case unreadable
    case unsupported
    case encodingFailed
    case cancelled
}

enum PatchgramStickerExportRenderer {
    /// Lottie is vector, so its frames are rendered at the size Telegram itself uses for a sticker
    /// on a large screen rather than at the composition's nominal size (custom emoji declare 100px).
    static let lottieRenderSide: CGFloat = 512.0
    /// GIF stores delays in hundredths of a second and most viewers clamp anything under 0.02s, so a
    /// 60 fps sticker is exported at 30 fps — every other frame — which keeps the timing exact.
    private static let maximumGIFFrameRate: Double = 30.0
    /// A sticker longer than this is not a sticker; it keeps a pathological file from producing a
    /// GIF of unbounded size. Telegram limits stickers to three seconds.
    private static let maximumGIFFrameCount = 300

    static func export(
        sourcePath: String,
        kind: PatchgramStickerSourceKind,
        format: PatchgramStickerExportFormat,
        to outputURL: URL,
        isCancelled: () -> Bool
    ) throws {
        try? FileManager.default.removeItem(at: outputURL)
        switch format {
        case .original:
            do {
                try FileManager.default.copyItem(at: URL(fileURLWithPath: sourcePath), to: outputURL)
            } catch {
                throw PatchgramStickerExportRenderError.unreadable
            }
        case .png:
            let image = try self.firstFrame(sourcePath: sourcePath, kind: kind)
            try self.writeImages([(image, 0.0)], type: UTType.png, loop: false, to: outputURL)
        case .gif:
            let frames = try self.allFrames(sourcePath: sourcePath, kind: kind, isCancelled: isCancelled)
            try self.writeImages(frames, type: UTType.gif, loop: true, to: outputURL)
        }
    }

    /// A small first-frame PNG of a sticker, whatever format is being exported: the thumbnail in the
    /// downloads list and a cell of an export's preview grid.
    @discardableResult
    static func writePreview(sourcePath: String, kind: PatchgramStickerSourceKind, side: CGFloat, to url: URL) -> Bool {
        guard let image = try? self.firstFrame(sourcePath: sourcePath, kind: kind, lottieSide: side) else {
            return false
        }
        let scaled = self.scaled(image, maxSide: side) ?? image
        return (try? self.writeImages([(scaled, 0.0)], type: UTType.png, loop: false, to: url)) != nil
    }

    private static func scaled(_ image: CGImage, maxSide: CGFloat) -> CGImage? {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        guard width > maxSide || height > maxSide, width > 0.0, height > 0.0 else {
            return image
        }
        let scale = maxSide / max(width, height)
        let size = CGSize(width: max(1.0, floor(width * scale)), height: max(1.0, floor(height * scale)))
        guard let context = DrawingContext(size: size, scale: 1.0, clear: true) else {
            return nil
        }
        context.withFlippedContext { c in
            c.interpolationQuality = .high
            c.draw(image, in: CGRect(origin: CGPoint(), size: size))
        }
        return context.generateImage()?.cgImage
    }

    // MARK: - Frames

    private static func firstFrame(sourcePath: String, kind: PatchgramStickerSourceKind, lottieSide: CGFloat = PatchgramStickerExportRenderer.lottieRenderSide) throws -> CGImage {
        switch kind {
        case .tgs:
            let instance = try self.lottieInstance(sourcePath: sourcePath)
            let size = self.lottieRenderSize(instance, side: lottieSide)
            guard let image = self.renderLottieFrame(instance, index: 0, size: size) else {
                throw PatchgramStickerExportRenderError.encodingFailed
            }
            return image
        case .webm:
            let source = SoftwareVideoSource(path: sourcePath, hintVP9: true, unpremultiplyAlpha: false)
            guard source.hasStream else {
                throw PatchgramStickerExportRenderError.unreadable
            }
            // The first packets of a stream can decode to nothing while the decoder primes itself.
            for _ in 0 ..< 16 {
                let (frame, _, _, loop) = source.readFrame(maxPts: nil)
                if let frame, let image = self.image(from: frame) {
                    return image
                }
                if loop {
                    break
                }
            }
            throw PatchgramStickerExportRenderError.unreadable
        case .webp:
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: sourcePath)), let image = WebP.convert(fromWebP: data)?.cgImage else {
                throw PatchgramStickerExportRenderError.unreadable
            }
            return image
        }
    }

    private static func allFrames(sourcePath: String, kind: PatchgramStickerSourceKind, isCancelled: () -> Bool) throws -> [(CGImage, Double)] {
        switch kind {
        case .tgs:
            let instance = try self.lottieInstance(sourcePath: sourcePath)
            let size = self.lottieRenderSize(instance, side: self.lottieRenderSide)
            let frameRate = Double(max(1, instance.frameRate))
            let step = max(1, Int((frameRate / self.maximumGIFFrameRate).rounded(.up)))
            let delay = Double(step) / frameRate
            var frames: [(CGImage, Double)] = []
            var index: Int32 = 0
            while index < instance.frameCount && frames.count < self.maximumGIFFrameCount {
                if isCancelled() {
                    throw PatchgramStickerExportRenderError.cancelled
                }
                if let image = self.renderLottieFrame(instance, index: index, size: size) {
                    frames.append((image, delay))
                }
                index += Int32(step)
            }
            if frames.isEmpty {
                throw PatchgramStickerExportRenderError.encodingFailed
            }
            return frames
        case .webm:
            let source = SoftwareVideoSource(path: sourcePath, hintVP9: true, unpremultiplyAlpha: false)
            guard source.hasStream else {
                throw PatchgramStickerExportRenderError.unreadable
            }
            let frameRate = Double(max(1, min(60, source.getFramerate())))
            let step = max(1, Int((frameRate / self.maximumGIFFrameRate).rounded(.up)))
            let delay = Double(step) / frameRate
            var frames: [(CGImage, Double)] = []
            var decodedIndex = 0
            var emptyReads = 0
            while frames.count < self.maximumGIFFrameCount {
                if isCancelled() {
                    throw PatchgramStickerExportRenderError.cancelled
                }
                let (frame, _, _, loop) = source.readFrame(maxPts: nil)
                if let frame {
                    emptyReads = 0
                    if decodedIndex % step == 0, let image = self.image(from: frame) {
                        frames.append((image, delay))
                    }
                    decodedIndex += 1
                } else {
                    emptyReads += 1
                }
                // `loop` marks the end of the stream: the source rewinds after it and would replay
                // the sticker forever.
                if loop || emptyReads > 16 {
                    break
                }
            }
            if frames.isEmpty {
                throw PatchgramStickerExportRenderError.unreadable
            }
            return frames
        case .webp:
            return [(try self.firstFrame(sourcePath: sourcePath, kind: kind), 0.0)]
        }
    }

    private static func lottieInstance(sourcePath: String) throws -> LottieInstance {
        guard let compressed = try? Data(contentsOf: URL(fileURLWithPath: sourcePath)) else {
            throw PatchgramStickerExportRenderError.unreadable
        }
        guard let json = TGGUnzipData(compressed, 8 * 1024 * 1024), let instance = makeLottieInstance(data: json, fitzModifier: .none, colorReplacements: nil) else {
            throw PatchgramStickerExportRenderError.unsupported
        }
        return instance
    }

    private static func lottieRenderSize(_ instance: LottieInstance, side: CGFloat) -> CGSize {
        let dimensions = instance.dimensions
        guard dimensions.width > 0.0, dimensions.height > 0.0 else {
            return CGSize(width: side, height: side)
        }
        let scale = side / max(dimensions.width, dimensions.height)
        return CGSize(width: floor(dimensions.width * scale), height: floor(dimensions.height * scale))
    }

    private static func renderLottieFrame(_ instance: LottieInstance, index: Int32, size: CGSize) -> CGImage? {
        // A context per frame: `generateImage` hands the buffer to the image it creates, and a GIF
        // keeps every frame alive until it is finalized.
        guard let context = DrawingContext(size: size, scale: 1.0, clear: true) else {
            return nil
        }
        instance.renderFrame(with: index, into: context.bytes.assumingMemoryBound(to: UInt8.self), width: Int32(size.width), height: Int32(size.height), bytesPerRow: Int32(context.bytesPerRow))
        return context.generateImage()?.cgImage
    }

    /// A decoded VP9 frame. Asked for with `unpremultiplyAlpha: false`, `decodeYUVAPlanesToRGBA`
    /// leaves premultiplied BGRA bytes in the buffer — the device's own transparent bitmap layout —
    /// whatever the buffer's nominal `32ARGB` format says.
    private static func image(from frame: MediaTrackFrame) -> CGImage? {
        guard let imageBuffer = CMSampleBufferGetImageBuffer(frame.sampleBuffer) else {
            return nil
        }
        CVPixelBufferLockBaseAddress(imageBuffer, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(imageBuffer, .readOnly)
        }
        guard let baseAddress = CVPixelBufferGetBaseAddress(imageBuffer) else {
            return nil
        }
        let width = CVPixelBufferGetWidth(imageBuffer)
        let height = CVPixelBufferGetHeight(imageBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(imageBuffer)
        guard width > 0, height > 0, let context = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: DeviceGraphicsContextSettings.shared.colorSpace,
            bitmapInfo: DeviceGraphicsContextSettings.shared.transparentBitmapInfo.rawValue
        ) else {
            return nil
        }
        // `makeImage` copies, so the image outlives the pixel buffer the decoder may reuse.
        return context.makeImage()
    }

    // MARK: - Encoding

    private static func writeImages(_ frames: [(CGImage, Double)], type: UTType, loop: Bool, to url: URL) throws {
        guard !frames.isEmpty, let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, frames.count, nil) else {
            throw PatchgramStickerExportRenderError.encodingFailed
        }
        if type == UTType.gif {
            let fileProperties: [CFString: Any] = [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFLoopCount: loop ? 0 : 1
                ]
            ]
            CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)
        }
        for (image, delay) in frames {
            if type == UTType.gif {
                let frameProperties: [CFString: Any] = [
                    kCGImagePropertyGIFDictionary: [
                        kCGImagePropertyGIFDelayTime: delay,
                        kCGImagePropertyGIFUnclampedDelayTime: delay
                    ]
                ]
                CGImageDestinationAddImage(destination, image, frameProperties as CFDictionary)
            } else {
                CGImageDestinationAddImage(destination, image, nil)
            }
        }
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: url)
            throw PatchgramStickerExportRenderError.encodingFailed
        }
    }
}
