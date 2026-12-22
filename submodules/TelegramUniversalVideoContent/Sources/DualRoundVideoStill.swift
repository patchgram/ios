import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore

/// The still picture of a two-camera round video. Its thumbnail and first frame are the whole atlas, both cameras side
/// by side (see `DualRoundVideoDisplayState`); a still shows the large camera alone, clipped to the video's first shape.
public struct DualRoundVideoStill {
    public let metadata: TelegramMediaVideoDisplayMetadata
    /// The whole frame, in pixels.
    public let frameSize: CGSize
    public let duration: Double
    /// The side of the large camera's square, in the frame's pixels.
    public let side: CGFloat
    
    private let mainRect: CGRect
    private let shape: TelegramMediaVideoDisplayMetadata.Shape
    
    /// Nil for a plain round video, whose frame is its picture.
    public init?(file: TelegramMediaFile) {
        guard file.isInstantVideo, let metadata = file.videoDisplayMetadata, let dimensions = file.dimensions else {
            return nil
        }
        let duration = file.duration ?? 0.0
        let timeline = DualRoundVideoTimeline(metadata: metadata, duration: duration)
        guard timeline.isDual else {
            return nil
        }
        // The rectangles may arrive with an event just after the start.
        let state = ([timeline.initialState] + timeline.steps.map(\.state)).first(where: { $0.mainRect != nil }) ?? timeline.initialState
        
        self.metadata = metadata
        self.frameSize = dimensions.cgSize
        self.duration = duration
        self.mainRect = state.mainRect ?? CGRect(origin: CGPoint(), size: dimensions.cgSize)
        self.shape = state.shape
        self.side = min(self.mainRect.width, self.mainRect.height)
    }
    
    /// Turns a signal drawing the whole frame into one drawing the still at the size it is asked for.
    public func image(from signal: Signal<(TransformImageArguments) -> DrawingContext?, NoError>) -> Signal<(TransformImageArguments) -> DrawingContext?, NoError> {
        let frameSize = self.frameSize
        let mainRect = self.mainRect
        let shape = self.shape
        return signal
        |> map { generator -> (TransformImageArguments) -> DrawingContext? in
            return { arguments in
                let bounds = CGRect(origin: CGPoint(), size: arguments.drawingSize)
                let frame = ChatBubbleDualRoundVideoDecoration.frame(showing: mainRect, of: frameSize, in: bounds)
                let frameArguments = TransformImageArguments(corners: ImageCorners(), imageSize: frame.size, boundingSize: frame.size, intrinsicInsets: UIEdgeInsets(), resizeMode: .fill(.black), emptyColor: arguments.emptyColor, custom: arguments.custom, scale: arguments.scale)
                guard let image = generator(frameArguments)?.generateImage()?.cgImage, let context = DrawingContext(size: bounds.size, scale: arguments.scale ?? 0.0, clear: true) else {
                    return nil
                }
                context.withFlippedContext { c in
                    // Everything above is measured from the top; this context's origin is at the bottom.
                    var flip = CGAffineTransform(translationX: 0.0, y: bounds.height).scaledBy(x: 1.0, y: -1.0)
                    if let path = DualRoundVideoShapePath.path(shape: shape, in: bounds).copy(using: &flip) {
                        c.addPath(path)
                        c.clip()
                    }
                    c.interpolationQuality = .medium
                    c.draw(image, in: frame.applying(flip))
                }
                return context
            }
        }
    }
}
