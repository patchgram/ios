import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import UniversalMediaPlayer
import AccountContext
import TelegramCore

/// The round video bubble for a video recorded with both cameras (layer 240 display metadata).
///
/// A decoded frame is an atlas holding both cameras. The large picture is the content node itself, moved and scaled
/// so the large camera's square fills the bubble and clipped to the current shape; the picture-in-picture mirrors the
/// same content node through a portal, moved so the other square fills it. Both follow the playback position through
/// the video's display events. The bubble draws its own playback progress along the shape's outline (the round ring
/// of a plain round video would cut across any other shape), in `overlayNode`, which the bubble keeps above its other
/// nodes with the video node's geometry.
public final class ChatBubbleDualRoundVideoDecoration: UniversalVideoDecoration {
    public let backgroundNode: ASDisplayNode? = nil
    public let contentContainerNode: ASDisplayNode
    public let foregroundNode: ASDisplayNode?
    public let overlayNode: ASDisplayNode

    private let tapped: () -> Void
    private let timeline: DualRoundVideoTimeline
    private let frameSize: CGSize
    private let fileDuration: Double

    private let mainClipView: UIView
    private let mainMaskLayer: CAShapeLayer
    private let sourceView: PortalSourceView
    private let rimLayer: CAShapeLayer
    private let progressLayer: CAShapeLayer
    private let pipShadowView: UIView
    private let pipClipView: UIView
    private let pipBorderLayer: CAShapeLayer
    private let portalView: PortalView?

    private var contentNode: (ASDisplayNode & UniversalVideoContentNode)?
    private var validLayout: (size: CGSize, actualSize: CGSize)?

    private var statusDisposable: Disposable?
    private var status: MediaPlayerStatus?
    private var displayLink: SharedDisplayLinkDriver.Link?
    private var appliedStepIndex: Int?
    private var appliedState: DualRoundVideoDisplayState?
    private var appliedSize: CGSize?

    private var scanDisposable: Disposable?
    private var scan: DualRoundVideoFrameScan?
    private var isScanPending = false

    public init(inset: CGFloat, backgroundImage: UIImage?, metadata: TelegramMediaVideoDisplayMetadata, dimensions: CGSize, duration: Double, displaysProgress: Bool = true, tapped: @escaping () -> Void) {
        self.tapped = tapped
        self.timeline = DualRoundVideoTimeline(metadata: metadata, duration: duration)
        self.frameSize = dimensions
        self.fileDuration = duration

        self.contentContainerNode = ASDisplayNode()

        self.mainClipView = UIView()
        self.mainClipView.backgroundColor = UIColor(white: 0.12, alpha: 1.0)
        self.mainMaskLayer = CAShapeLayer()
        self.mainClipView.layer.mask = self.mainMaskLayer

        self.sourceView = PortalSourceView()
        self.mainClipView.addSubview(self.sourceView)

        self.rimLayer = CAShapeLayer()
        self.rimLayer.fillColor = nil
        self.rimLayer.strokeColor = UIColor(white: 1.0, alpha: 0.28).cgColor
        self.rimLayer.lineWidth = 1.5

        self.progressLayer = CAShapeLayer()
        self.progressLayer.fillColor = nil
        self.progressLayer.strokeColor = UIColor(white: 1.0, alpha: 0.9).cgColor
        self.progressLayer.lineWidth = 2.0
        self.progressLayer.lineCap = .round
        self.progressLayer.strokeEnd = 0.0

        self.pipShadowView = UIView()
        self.pipShadowView.layer.shadowColor = UIColor.black.cgColor
        self.pipShadowView.layer.shadowOpacity = 0.3
        self.pipShadowView.layer.shadowRadius = 5.0
        self.pipShadowView.layer.shadowOffset = CGSize()
        self.pipShadowView.isUserInteractionEnabled = false
        self.pipShadowView.alpha = 0.0

        self.pipClipView = UIView()
        self.pipClipView.clipsToBounds = true
        self.pipClipView.backgroundColor = UIColor(white: 0.12, alpha: 1.0)
        self.pipShadowView.addSubview(self.pipClipView)

        self.pipBorderLayer = CAShapeLayer()
        self.pipBorderLayer.fillColor = nil
        self.pipBorderLayer.strokeColor = UIColor(white: 1.0, alpha: 0.35).cgColor
        self.pipBorderLayer.lineWidth = 1.0
        self.pipShadowView.layer.addSublayer(self.pipBorderLayer)

        self.portalView = PortalView(matchPosition: false)
        if let portalView = self.portalView {
            portalView.view.isUserInteractionEnabled = false
            self.pipClipView.addSubview(portalView.view)
            self.sourceView.addPortal(view: portalView)
        }

        self.foregroundNode = ASDisplayNode()

        self.overlayNode = ASDisplayNode()
        self.overlayNode.isUserInteractionEnabled = false

        self.contentContainerNode.view.addSubview(self.mainClipView)
        self.contentContainerNode.layer.addSublayer(self.rimLayer)
        if displaysProgress {
            self.overlayNode.layer.addSublayer(self.progressLayer)
        }
        self.overlayNode.view.addSubview(self.pipShadowView)
    }

    deinit {
        self.statusDisposable?.dispose()
        self.scanDisposable?.dispose()
        self.displayLink?.invalidate()
    }

    /// Reads the downloaded file once it is complete, to learn when each camera's square holds a picture. Until the
    /// reading is done the picture-in-picture stays hidden rather than flash a blank square.
    public func attachFile(engine: TelegramEngine, file: TelegramMediaFile) {
        self.scanDisposable?.dispose()
        let resourceId = EngineMediaResource.Id(file.resource.id)
        // A file already on the device is read within moments; one still downloading plays from the network,
        // where the square is left as the events say.
        self.isScanPending = engine.resources.completedResourcePath(id: resourceId) != nil
        let timeline = self.timeline
        self.scanDisposable = (engine.resources.data(id: resourceId)
        |> filter { $0.isComplete }
        |> take(1)
        |> mapToSignal { data -> Signal<DualRoundVideoFrameScan?, NoError> in
            return DualRoundVideoFrameScan.scan(path: data.storagePath, timeline: timeline)
        }
        |> deliverOnMainQueue).startStrict(next: { [weak self] scan in
            guard let self else {
                return
            }
            self.isScanPending = false
            self.scan = scan
            self.tick()
        })
    }

    public func updateContentNode(_ contentNode: (UniversalVideoContentNode & ASDisplayNode)?) {
        if self.contentNode !== contentNode {
            let previous = self.contentNode
            self.contentNode = contentNode

            if let previous, previous.view.superview === self.sourceView {
                previous.view.removeFromSuperview()
            }
            if let contentNode {
                if contentNode.view.superview !== self.sourceView {
                    self.sourceView.addSubview(contentNode.view)
                }
                if let validLayout = self.validLayout {
                    self.updateLayout(size: validLayout.size, actualSize: validLayout.actualSize, transition: .immediate)
                }
            }
        }
    }

    public func updateContentNodeSnapshot(_ snapshot: UIView?) {
    }

    public func updateLayout(size: CGSize, actualSize: CGSize, transition: ContainedViewLayoutTransition) {
        self.validLayout = (size, actualSize)

        if let foregroundNode = self.foregroundNode {
            transition.updateFrame(node: foregroundNode, frame: CGRect(origin: CGPoint(), size: size))
        }
        transition.updateFrame(node: self.contentContainerNode, frame: CGRect(origin: CGPoint(), size: size))
        self.overlayNode.bounds = CGRect(origin: CGPoint(), size: size)

        let state = self.appliedState ?? self.timeline.state(at: self.currentTime()).state
        self.apply(state: state, previous: self.appliedState, size: size, animated: false)
        self.updateProgress()
    }

    public func setStatus(_ status: Signal<MediaPlayerStatus?, NoError>) {
        self.statusDisposable?.dispose()
        self.statusDisposable = (status |> deliverOnMainQueue).startStrict(next: { [weak self] status in
            guard let self else {
                return
            }
            let previousSeekId = self.status?.seekId
            self.status = status
            if let status, previousSeekId != nil, previousSeekId != status.seekId {
                // A seek jumps straight to the state at the new position.
                self.appliedStepIndex = nil
            }
            self.updateDisplayLink()
            self.tick()
        })
    }

    public func tap() {
        self.tapped()
    }

    private func updateDisplayLink() {
        let isPlaying = self.status?.status == .playing
        if isPlaying {
            if self.displayLink == nil {
                self.displayLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .fps(30), { [weak self] _ in
                    self?.tick()
                })
            }
        } else if let displayLink = self.displayLink {
            self.displayLink = nil
            displayLink.invalidate()
        }
    }

    private func currentTime() -> Double {
        guard let status = self.status else {
            return 0.0
        }
        var timestamp = status.timestamp
        if status.generationTimestamp > 0.0, status.status == .playing {
            timestamp += (CACurrentMediaTime() - status.generationTimestamp) * status.baseRate
        }
        return max(0.0, timestamp)
    }

    private func updateProgress() {
        let duration = (self.status?.duration).flatMap { $0 > 0.0 ? $0 : nil } ?? self.fileDuration
        let progress: CGFloat
        if self.status != nil, duration > 0.0 {
            progress = CGFloat(min(1.0, max(0.0, self.currentTime() / duration)))
        } else {
            progress = 0.0
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.progressLayer.strokeEnd = progress
        self.progressLayer.opacity = progress > 0.0 ? 1.0 : 0.0
        CATransaction.commit()
    }

    private func tick() {
        self.updateProgress()

        let time = self.currentTime()
        var (state, index) = self.timeline.state(at: time)
        if state.pip {
            let isBlank: Bool
            if let scan = self.scan {
                isBlank = scan.isPipBlank(state: state, at: time)
            } else {
                isBlank = self.isScanPending
            }
            if isBlank {
                state.pip = false
            }
        }
        guard index != self.appliedStepIndex || self.appliedState != state else {
            return
        }
        // Moving forward through playback animates; a seek (which clears the applied step) jumps.
        let animated: Bool
        if let appliedStepIndex = self.appliedStepIndex, index >= appliedStepIndex {
            animated = true
        } else {
            animated = false
        }
        self.appliedStepIndex = index
        guard let validLayout = self.validLayout else {
            self.appliedState = state
            return
        }
        self.apply(state: state, previous: self.appliedState, size: validLayout.size, animated: animated)
    }

    private func apply(state: DualRoundVideoDisplayState, previous previousState: DualRoundVideoDisplayState?, size: CGSize, animated: Bool) {
        let sizeChanged = self.appliedSize != size
        self.appliedState = state
        self.appliedSize = size

        let bounds = CGRect(origin: CGPoint(), size: size)
        let frameSize = self.frameSize.width > 0.0 && self.frameSize.height > 0.0 ? self.frameSize : size

        // The outline: the mask, the rim and the progress all morph point by point.
        let shapeChanged = previousState?.shape != state.shape
        if shapeChanged || sizeChanged {
            let mainPath = DualRoundVideoShapePath.path(shape: state.shape, in: bounds)
            let rimPath = DualRoundVideoShapePath.path(shape: state.shape, in: bounds, inset: 0.75)
            let progressPath = DualRoundVideoShapePath.path(shape: state.shape, in: bounds, inset: 4.0)
            let animateShape = animated && shapeChanged && !sizeChanged
            for (layer, path) in [(self.mainMaskLayer, mainPath), (self.rimLayer, rimPath), (self.progressLayer, progressPath)] {
                let fromPath = layer.presentation()?.path ?? layer.path
                layer.frame = bounds
                layer.path = path
                if animateShape, let fromPath {
                    layer.animateSpring(from: fromPath, to: path, keyPath: "path", duration: 0.55, damping: 100.0)
                }
            }
        }

        // The large picture.
        self.mainClipView.frame = bounds
        let mainRect = state.mainRect ?? CGRect(origin: CGPoint(), size: frameSize)
        let sourceFrame = ChatBubbleDualRoundVideoDecoration.frame(showing: mainRect, of: frameSize, in: bounds)
        self.sourceView.frame = sourceFrame
        if let contentNode = self.contentNode {
            let contentFrame = CGRect(origin: CGPoint(), size: sourceFrame.size)
            contentNode.frame = contentFrame
            contentNode.updateLayout(size: contentFrame.size, actualSize: contentFrame.size, transition: .immediate)
        }

        // The picture-in-picture: 0.362 of the bubble, its center 0.319 of the bubble off the center along both axes
        // (the official 13.5.2 client's DualRoundVideoModel).
        let pipDiameter = floor(size.width * 0.362162162)
        let pipShown = state.pipRect != nil && self.portalView != nil
        if let pipRect = state.pipRect, let portalView = self.portalView {
            let pipFrame = self.pipFrame(state: state, diameter: pipDiameter, size: size)
            let pipBounds = CGRect(origin: CGPoint(), size: pipFrame.size)
            let previousPipFrame = self.pipShadowView.frame
            self.pipShadowView.bounds = pipBounds
            self.pipShadowView.center = CGPoint(x: pipFrame.midX, y: pipFrame.midY)
            self.pipClipView.frame = pipBounds
            self.pipClipView.layer.cornerRadius = pipDiameter / 2.0
            self.pipBorderLayer.frame = pipBounds
            self.pipBorderLayer.path = CGPath(ellipseIn: pipBounds.insetBy(dx: 0.5, dy: 0.5), transform: nil)
            self.pipShadowView.layer.shadowPath = CGPath(ellipseIn: pipBounds, transform: nil)

            // The portal draws the source view at its own origin and size: scale it so the picture-in-picture's
            // square fills the circle.
            let showing = ChatBubbleDualRoundVideoDecoration.frame(showing: pipRect, of: frameSize, in: pipBounds)
            portalView.view.bounds = CGRect(origin: CGPoint(), size: sourceFrame.size)
            portalView.view.center = CGPoint(x: showing.midX, y: showing.midY)
            portalView.view.transform = CGAffineTransform(scaleX: showing.width / max(1.0, sourceFrame.width), y: showing.height / max(1.0, sourceFrame.height))

            if animated, previousState?.pip == true, previousPipFrame.width > 0.0, previousPipFrame.midX != pipFrame.midX || previousPipFrame.midY != pipFrame.midY {
                self.pipShadowView.layer.animateSpring(from: NSValue(cgPoint: CGPoint(x: previousPipFrame.midX, y: previousPipFrame.midY)), to: NSValue(cgPoint: self.pipShadowView.center), keyPath: "position", duration: 0.5, damping: 100.0)
            }
        }
        let pipWasShown = self.pipShadowView.alpha > 0.0
        self.pipShadowView.alpha = pipShown ? 1.0 : 0.0
        if animated, let previousState {
            let pipFrame = self.pipShadowView.frame
            let isSwap = previousState.swapped != state.swapped && pipShown && pipWasShown
            if isSwap {
                // The cameras change places, as in the official client: the camera that was small grows out of its
                // corner into the large picture, while the one that was large shrinks into the corner above it.
                let scale = pipFrame.width / max(1.0, size.width)
                let offset = CGPoint(x: pipFrame.midX - bounds.midX, y: pipFrame.midY - bounds.midY)
                var fromTransform = CATransform3DMakeTranslation(offset.x, offset.y, 0.0)
                fromTransform = CATransform3DScale(fromTransform, scale, scale, 1.0)
                self.mainClipView.layer.animateSpring(from: NSValue(caTransform3D: fromTransform), to: NSValue(caTransform3D: CATransform3DIdentity), keyPath: "transform", duration: 0.6, damping: 110.0)

                let pipScale = size.width / max(1.0, pipFrame.width)
                self.pipShadowView.layer.animateSpring(from: pipScale as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.6, damping: 110.0)
                self.pipShadowView.layer.animateSpring(from: NSValue(cgPoint: CGPoint(x: bounds.midX, y: bounds.midY)), to: NSValue(cgPoint: self.pipShadowView.center), keyPath: "position", duration: 0.6, damping: 110.0)
            } else if pipShown && !pipWasShown {
                // The picture-in-picture grows out of a dot at its place.
                self.pipShadowView.layer.animateSpring(from: 0.02 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.55, damping: 95.0)
                self.pipShadowView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.1)
            } else if !pipShown && pipWasShown {
                self.pipShadowView.layer.animateScale(from: 1.0, to: 0.02, duration: 0.3, removeOnCompletion: true)
                self.pipShadowView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3)
            }
        }
    }

    private func pipFrame(state: DualRoundVideoDisplayState, diameter: CGFloat, size: CGSize) -> CGRect {
        let center = CGPoint(x: size.width / 2.0, y: size.height / 2.0)
        switch state.pipPosition {
        case let .corner(left, bottom):
            let offset = size.width * 0.318918919
            let pipCenter = CGPoint(x: center.x + (left ? -offset : offset), y: center.y + (bottom ? offset : -offset))
            return CGRect(x: pipCenter.x - diameter / 2.0, y: pipCenter.y - diameter / 2.0, width: diameter, height: diameter)
        case let .point(x, y):
            // A dragged position: its center, in ten-thousandths of the bubble (not yet seen in a real video).
            let pipCenter = CGPoint(x: CGFloat(x) / 10000.0 * size.width, y: CGFloat(y) / 10000.0 * size.height)
            let clamped = CGPoint(x: min(max(pipCenter.x, diameter / 2.0), size.width - diameter / 2.0), y: min(max(pipCenter.y, diameter / 2.0), size.height - diameter / 2.0))
            return CGRect(x: clamped.x - diameter / 2.0, y: clamped.y - diameter / 2.0, width: diameter, height: diameter)
        }
    }

    /// The frame for the whole video frame so that `rect` of it covers `bounds` (aspect fill).
    static func frame(showing rect: CGRect, of frameSize: CGSize, in bounds: CGRect) -> CGRect {
        guard rect.width > 0.0, rect.height > 0.0 else {
            return bounds
        }
        let scale = max(bounds.width / rect.width, bounds.height / rect.height)
        let width = frameSize.width * scale
        let height = frameSize.height * scale
        let originX = bounds.midX - (rect.midX * scale)
        let originY = bounds.midY - (rect.midY * scale)
        return CGRect(x: originX, y: originY, width: width, height: height)
    }
}
