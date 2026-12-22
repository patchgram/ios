import AccountContext
import AsyncDisplayKit
import Display
import Foundation
import PhotoResources
import SwiftSignalKit
import TelegramCore
import UIKit
import UniversalMediaPlayer

/// The round video bubble for a video recorded with both cameras (layer 240 display metadata).
///
/// A decoded frame is an atlas holding both cameras. The large picture is the content node itself, moved and scaled
/// so the large camera's square fills the bubble and clipped to the current shape; the picture-in-picture mirrors the
/// same content node through a portal, moved so the other square fills it. Both follow the playback position through
/// the video's display events. The picture-in-picture lives in `overlayNode`, which the bubble keeps above its other
/// nodes with the video node's geometry. The bubble's own playback ring follows `shape` (`shapeUpdated`).
public final class ChatBubbleDualRoundVideoDecoration: UniversalVideoDecoration {
    public let backgroundNode: ASDisplayNode? = nil
    public let contentContainerNode: ASDisplayNode
    public let foregroundNode: ASDisplayNode?
    public let overlayNode: ASDisplayNode

    private let tapped: () -> Void
    private let timeline: DualRoundVideoTimeline
    private let motion: DualRoundVideoMotion
    private let frameSize: CGSize

    private let mainClipView: UIView
    private let mainMaskLayer: CAShapeLayer
    private let sourceView: PortalSourceView
    private let rimLayer: CAShapeLayer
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
    private var appliedMotion: DualRoundVideoMotion.Layout?
    private var appliedSize: CGSize?

    /// The shape on screen.
    public var shape: TelegramMediaVideoDisplayMetadata.Shape {
        return self.appliedState?.shape ?? self.timeline.state(at: 0.0).0.shape
    }

    /// Called when `shape` changes, with whether the change morphs or jumps.
    public var shapeUpdated: ((Bool) -> Void)?

    private var scanDisposable: Disposable?
    private var scan: DualRoundVideoFrameScan?
    private var isScanPending = false

    public init(inset: CGFloat, backgroundImage: UIImage?, metadata: TelegramMediaVideoDisplayMetadata, dimensions: CGSize, duration: Double, fitsShape: Bool = false, tapped: @escaping () -> Void) {
        self.tapped = tapped
        self.timeline = DualRoundVideoTimeline(metadata: metadata, duration: duration)
        self.motion = DualRoundVideoMotion(timeline: self.timeline)
        self.frameSize = dimensions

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
        self.mainClipView.layer.addSublayer(self.rimLayer)
        self.overlayNode.view.addSubview(self.pipShadowView)

        if fitsShape {
            // As its still picture is drawn (`DualRoundVideoStill`).
            let scale = DualRoundVideoShapePath.fittingScale(shape: self.timeline.initialState.shape)
            let transform = CATransform3DMakeScale(scale, scale, 1.0)
            self.contentContainerNode.layer.sublayerTransform = transform
            self.overlayNode.layer.sublayerTransform = transform
        }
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

        self.tick(forceLayout: true)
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
                self.displayLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] _ in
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

    private func tick(forceLayout: Bool = false) {
        guard let size = self.validLayout?.size, size.width > 0, size.height > 0 else {
            return
        }
        let time = self.currentTime()
        let (state, index, layout) = self.motion.sample(at: time) { state in
            return self.portalView != nil && !(self.scan?.isPipBlank(state: state, at: time) ?? self.isScanPending)
        }
        guard forceLayout || index != self.appliedStepIndex || self.appliedState != state || self.appliedMotion != layout else {
            return
        }

        let previous = self.appliedState
        let sizeChanged = self.appliedSize != size
        let shapeChanged = previous?.shape != state.shape
        let maskChanged = layout.shapeFraction != self.appliedMotion?.shapeFraction && state.shape != .circle
        let movingForward = self.appliedStepIndex.map { index >= $0 } ?? false
        self.appliedStepIndex = index
        self.appliedState = state
        self.appliedMotion = layout
        self.appliedSize = size

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let bounds = CGRect(origin: .zero, size: size)
        if shapeChanged || sizeChanged || maskChanged {
            let animateShape = movingForward && shapeChanged && !sizeChanged && layout.shapeFraction == 1
                && index >= 0 && !self.timeline.steps[index].isInstant
            let profile = DualRoundVideoShapePath.radii(shape: state.shape)
            let radii = layout.shapeFraction == 1 ? profile : profile.map { 1 + ($0 - 1) * layout.shapeFraction }
            for (layer, inset) in [(self.mainMaskLayer, CGFloat(0)), (self.rimLayer, CGFloat(0.75))] {
                let path = DualRoundVideoShapePath.path(radii: radii, in: bounds, inset: inset)
                let fromPath = layer.presentation()?.path ?? layer.path
                layer.removeAnimation(forKey: "path")
                layer.frame = bounds
                layer.path = path
                if animateShape, let fromPath {
                    layer.animateSpring(from: fromPath, to: path, keyPath: "path", duration: 0.55, damping: 100.0)
                }
            }
            if shapeChanged {
                self.shapeUpdated?(animateShape)
            }
        }

        // Move the clipped pictures, including their rims. Do not resize the decoder or rebuild
        // the portal on every drag sample. Both crops change atomically on a trackMap event.
        if forceLayout || sizeChanged || previous?.mainRect != state.mainRect || previous?.pipRect != state.pipRect {
            self.updateCrops(state: state, bounds: bounds)
        }
        self.mainClipView.center = CGPoint(x: layout.mainCenter.x * size.width, y: layout.mainCenter.y * size.height)
        self.mainClipView.transform = CGAffineTransform(scaleX: layout.mainScale, y: layout.mainScale)

        let pipShown = state.pipRect != nil
        self.pipShadowView.alpha = pipShown ? 1 : 0
        if pipShown {
            self.pipShadowView.center = CGPoint(x: layout.pipCenter.x * size.width, y: layout.pipCenter.y * size.height)
            self.pipShadowView.transform = CGAffineTransform(scaleX: layout.pipScale, y: layout.pipScale)
        }
    }

    private func updateCrops(state: DualRoundVideoDisplayState, bounds: CGRect) {
        self.mainClipView.bounds = bounds
        let frameSize = self.frameSize.width > 0 && self.frameSize.height > 0 ? self.frameSize : bounds.size
        let mainRect = state.mainRect ?? CGRect(origin: .zero, size: frameSize)
        let sourceFrame = DualRoundVideoStill.frame(showing: mainRect, of: frameSize, in: bounds)
        self.sourceView.frame = sourceFrame
        let contentFrame = CGRect(origin: .zero, size: sourceFrame.size)
        if let contentNode = self.contentNode, contentNode.frame != contentFrame {
            contentNode.frame = contentFrame
            contentNode.updateLayout(size: sourceFrame.size, actualSize: sourceFrame.size, transition: .immediate)
        }

        guard let pipRect = state.pipRect, let portalView = self.portalView else {
            return
        }
        let diameter = bounds.width * DualRoundVideoMotion.diameter
        let pipBounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        self.pipShadowView.bounds = pipBounds
        self.pipClipView.frame = pipBounds
        self.pipClipView.layer.cornerRadius = diameter * 0.5
        self.pipBorderLayer.frame = pipBounds
        self.pipBorderLayer.path = CGPath(ellipseIn: pipBounds.insetBy(dx: 0.5, dy: 0.5), transform: nil)
        self.pipShadowView.layer.shadowPath = CGPath(ellipseIn: pipBounds, transform: nil)

        let showing = DualRoundVideoStill.frame(showing: pipRect, of: frameSize, in: pipBounds)
        portalView.view.bounds = CGRect(origin: .zero, size: sourceFrame.size)
        portalView.view.center = CGPoint(x: showing.midX, y: showing.midY)
        portalView.view.transform = CGAffineTransform(scaleX: showing.width / max(1, sourceFrame.width), y: showing.height / max(1, sourceFrame.height))
    }
}
