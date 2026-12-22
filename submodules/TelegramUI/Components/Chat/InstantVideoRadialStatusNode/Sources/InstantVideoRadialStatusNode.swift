import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import UniversalMediaPlayer
import LegacyComponents
import UIKitRuntimeUtils

private struct ContentParticle {
    var position: CGPoint
    var direction: CGPoint
    var velocity: CGFloat
    var alpha: CGFloat
    var lifetime: Double
    var beginTime: Double
    
    init(position: CGPoint, direction: CGPoint, velocity: CGFloat, alpha: CGFloat, lifetime: Double, beginTime: Double) {
        self.position = position
        self.direction = direction
        self.velocity = velocity
        self.alpha = alpha
        self.lifetime = lifetime
        self.beginTime = beginTime
    }
}

private final class InstantVideoRadialStatusNodeParameters: NSObject {
    let color: UIColor
    let progress: CGFloat
    let dimProgress: CGFloat
    let playProgress: CGFloat
    let blinkProgress: CGFloat
    let hasSeek: Bool
    let sparks: Bool
    let particles: [ContentParticle]
    let outline: InstantVideoRadialStatusOutline?
    
    init(color: UIColor, progress: CGFloat, dimProgress: CGFloat, playProgress: CGFloat, blinkProgress: CGFloat, hasSeek: Bool, sparks: Bool, particles: [ContentParticle], outline: InstantVideoRadialStatusOutline?) {
        self.color = color
        self.progress = progress
        self.dimProgress = dimProgress
        self.playProgress = playProgress
        self.blinkProgress = blinkProgress
        self.hasSeek = hasSeek
        self.sparks = sparks
        self.particles = particles
        self.outline = outline
    }
}

private extension CGFloat {
    var degrees: CGFloat {
        return self * CGFloat(180) / .pi
    }
}

private extension CGPoint {
    func angle(to otherPoint: CGPoint) -> CGFloat {
        let originX = otherPoint.x - x
        let originY = otherPoint.y - y
        let bearingRadians = atan2f(Float(originY), Float(originX))
        return CGFloat(bearingRadians)
    }
}

/// The playback ring of a round video: its progress line, and while the video is paused the dimming, the play icon and
/// the seek handle.
///
/// The line and the handle are layers and the line follows the playback position at the display's full rate; the rest
/// is drawn into the node's contents. A bitmap redrawn per frame cannot keep 120 Hz: `setNeedsDisplay` cancels a
/// drawing still in progress. The sparks variant (a view-once message) redraws every frame anyway, so its line stays
/// in the drawing.
public final class InstantVideoRadialStatusNode: ASDisplayNode, ASGestureRecognizerDelegate {
    private let color: UIColor
    private let hasSeek: Bool
    private let sparks: Bool
    
    private let hapticFeedback = HapticFeedback()

    private var particles: [ContentParticle] = []

    private var effectiveProgress: CGFloat = 0.0 {
        didSet {
            if self.sparks {
                self.setNeedsDisplay()
            } else {
                self.updateLinePosition()
            }
        }
    }
    
    private struct LineLayout: Equatable {
        var size: CGSize
        var dimProgress: CGFloat
        var outline: InstantVideoRadialStatusOutline?
    }
    
    private let lineLayer = CAShapeLayer()
    private let handleLayer = CALayer()
    private var lineLayout: LineLayout?
    private var line: InstantVideoRadialStatusLine?
    // The line of the shape being morphed from: progress goes by angle and the stroke by length, so the same progress
    // is another stroke end on another shape.
    private var morph: (line: InstantVideoRadialStatusLine, startTime: Double)?
    private static let morphDuration: Double = 0.55
    
    private var outline: InstantVideoRadialStatusOutline?
    
    private var progressLink: SharedDisplayLinkDriver.Link?
    private var isDisplayed = false
    
    private var seeking = false
    private var seekingProgress: CGFloat?
    
    private var dimmed = false
    private var effectiveDimProgress: CGFloat = 0.0 {
        didSet {
            self.setNeedsDisplay()
            self.updateLine(morph: false)
        }
    }
    
    private var effectivePlayProgress: CGFloat = 0.0 {
        didSet {
            self.setNeedsDisplay()
        }
    }
    
    private var effectiveBlinkProgress: CGFloat = 0.0 {
        didSet {
            self.setNeedsDisplay()
        }
    }
    
    private var _statusValue: MediaPlayerStatus?
    private var statusValue: MediaPlayerStatus? {
        get {
            return self._statusValue
        } set(value) {
            if value != self._statusValue {
                self._statusValue = value
                self.updateProgress()
            }
        }
    }
    
    private var animator: ConstantDisplayLinkAnimator?
    
    private var statusDisposable: Disposable?
    private var statusValuePromise = Promise<MediaPlayerStatus?>()
    
    public var duration: Double? {
        if let statusValue = self.statusValue {
            return statusValue.duration
        } else {
            return nil
        }
    }
    
    public var status: Signal<MediaPlayerStatus, NoError>? {
        didSet {
            if let status = self.status {
                self.statusValuePromise.set(status |> map { $0 })
            } else {
                self.statusValuePromise.set(.single(nil))
            }
        }
    }
    
    public var tapGestureRecognizer: UITapGestureRecognizer?
    public var panGestureRecognizer: UIPanGestureRecognizer?
    
    public var seekTo: ((Double, Bool) -> Void)?
    
    public init(color: UIColor, hasSeek: Bool, sparks: Bool = false) {
        self.color = color
        self.hasSeek = hasSeek
        self.sparks = sparks
        
        super.init()
        
        self.isOpaque = false
        
        self.statusDisposable = (self.statusValuePromise.get()
        |> deliverOnMainQueue).startStrict(next: { [weak self] status in
            if let strongSelf = self {
                strongSelf.statusValue = status
            }
        })
        
        self.view.disablesInteractiveTransitionGestureRecognizer = true
        
        if sparks {
            self.animator = ConstantDisplayLinkAnimator(update: { [weak self] in
                self?.updateSparks()
            })
            self.animator?.isPaused = false
        }
    }
    
    deinit {
        self.statusDisposable?.dispose()
        self.progressLink?.invalidate()
    }
    
    override public func didLoad() {
        super.didLoad()
        
        if !self.sparks {
            self.lineLayer.fillColor = nil
            // The opacity is the layer's: a long line is stroked in pieces, whose joints would show through a
            // translucent color as brighter dots.
            self.lineLayer.strokeColor = self.color.withAlphaComponent(1.0).cgColor
            self.lineLayer.opacity = Float(self.color.cgColor.alpha)
            self.lineLayer.lineCap = .round
            self.lineLayer.lineJoin = .round
            self.layer.addSublayer(self.lineLayer)
            
            self.handleLayer.backgroundColor = UIColor.white.cgColor
            self.handleLayer.isHidden = true
            self.layer.addSublayer(self.handleLayer)
        }
        
        guard self.hasSeek else {
            return
        }
        
        let tapGestureRecognizer = UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:)))
        tapGestureRecognizer.delegate = self.wrappedGestureRecognizerDelegate
        self.view.addGestureRecognizer(tapGestureRecognizer)
        
        let panGestureRecognizer = UIPanGestureRecognizer(target: self, action: #selector(self.panGesture(_:)))
        panGestureRecognizer.delegate = self.wrappedGestureRecognizerDelegate
        self.view.addGestureRecognizer(panGestureRecognizer)
    }
    
    override public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === self.tapGestureRecognizer || gestureRecognizer === self.panGestureRecognizer {
            let center = CGPoint(x: self.bounds.width / 2.0, y: self.bounds.height / 2.0)
            let location = gestureRecognizer.location(in: self.view)
            
            let distanceFromCenter = sqrt(pow(location.x - center.x, 2.0) + pow(location.y - center.y, 2.0))
            
            if distanceFromCenter < self.bounds.width * 0.2 {
                return false
            }
            return true
        } else {
            return true
        }
    }
    
    override public func layout() {
        super.layout()
        
        self.updateLine(morph: false)
    }
    
    override public func didEnterHierarchy() {
        super.didEnterHierarchy()
        
        self.isDisplayed = true
        self.updateProgressLink()
    }
    
    override public func didExitHierarchy() {
        super.didExitHierarchy()
        
        self.isDisplayed = false
        self.updateProgressLink()
    }
    
    /// Makes the ring follow `outline`, or a circle when nil. An animated change morphs in step with the video's own
    /// shape, which must animate with the same spring.
    public func setOutline(_ outline: InstantVideoRadialStatusOutline?, animated: Bool) {
        guard self.outline != outline else {
            return
        }
        self.outline = outline
        self.setNeedsDisplay()
        self.updateLine(morph: animated)
    }
    
    /// The square the ring is laid out in.
    private var ringBounds: CGRect {
        let outset = self.outline?.drawingOutset ?? 0.0
        return self.bounds.insetBy(dx: outset, dy: outset)
    }
    
    private func updateLine(morph: Bool) {
        guard !self.sparks, self.isNodeLoaded else {
            return
        }
        let bounds = self.ringBounds
        guard bounds.width > 0.0, bounds.height > 0.0 else {
            return
        }
        let layout = LineLayout(size: bounds.size, dimProgress: self.effectiveDimProgress, outline: self.outline)
        if self.lineLayout == layout, self.lineLayer.frame == bounds {
            return
        }
        self.lineLayout = layout
        
        let (lineWidth, inset) = InstantVideoRadialStatusNode.lineMetrics(hasSeek: self.hasSeek, dimProgress: self.effectiveDimProgress)
        let line = InstantVideoRadialStatusLine(radii: self.outline?.radii ?? [], bounds: CGRect(origin: CGPoint(), size: bounds.size), inset: inset)
        let path = line.path
        let previousPath = self.lineLayer.presentation()?.path ?? self.lineLayer.path
        
        if morph, let previousLine = self.line {
            self.morph = (previousLine, CACurrentMediaTime())
        } else {
            self.morph = nil
        }
        self.line = line
        
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.lineLayer.frame = bounds
        self.lineLayer.lineWidth = lineWidth
        self.lineLayer.path = path
        if morph, let previousPath {
            self.lineLayer.animateSpring(from: previousPath, to: path, keyPath: "path", duration: InstantVideoRadialStatusNode.morphDuration, damping: 100.0)
        } else {
            self.lineLayer.removeAnimation(forKey: "path")
        }
        CATransaction.commit()
        
        self.updateLinePosition()
    }
    
    private func updateLinePosition() {
        guard !self.sparks, self.isNodeLoaded, let line = self.line else {
            return
        }
        let progress = max(0.0, min(1.0, self.effectiveProgress))
        var strokeEnd = line.lengthFraction(progress: progress)
        if let morph = self.morph {
            let elapsed = (CACurrentMediaTime() - morph.startTime) / (InstantVideoRadialStatusNode.morphDuration * UIView.animationDurationFactor())
            // Without the link nothing would move the line's end through the morph.
            if elapsed < 1.0 && self.progressLink != nil {
                let remaining = pow(1.0 - CGFloat(max(0.0, elapsed)), 3.0)
                strokeEnd += (morph.line.lengthFraction(progress: progress) - strokeEnd) * remaining
            } else {
                self.morph = nil
            }
        }
        
        let handleSide = 16.0 * max(0.0, min(1.0, self.effectiveDimProgress * 2.0))
        let displaysHandle = self.hasSeek && handleSide > 0.0
        
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.lineLayer.isHidden = progress <= 0.0
        self.lineLayer.strokeEnd = strokeEnd
        self.handleLayer.isHidden = !displaysHandle
        if displaysHandle {
            let position = line.point(progress: progress)
            let origin = self.lineLayer.frame.origin
            self.handleLayer.frame = CGRect(origin: CGPoint(x: origin.x + floorToScreenPixels(position.x - handleSide / 2.0), y: origin.y + floorToScreenPixels(position.y - handleSide / 2.0)), size: CGSize(width: handleSide, height: handleSide))
            self.handleLayer.cornerRadius = handleSide / 2.0
        }
        CATransaction.commit()
    }
    
    /// The line's width and how far its middle lies inside the node's edge.
    private static func lineMetrics(hasSeek: Bool, dimProgress: CGFloat) -> (lineWidth: CGFloat, inset: CGFloat) {
        guard hasSeek else {
            return (4.0, 6.0)
        }
        let lineWidth = 4.0 + dimProgress
        return (lineWidth, lineWidth * 0.5 + 4.0 + 18.0 * dimProgress)
    }
    
    /// The playback position now, while it advances by itself.
    private func advancingProgress() -> CGFloat? {
        guard !self.seeking, let statusValue = self.statusValue, statusValue.status == .playing, !statusValue.generationTimestamp.isZero, statusValue.duration > 0.0 else {
            return nil
        }
        let timestamp = statusValue.timestamp + (CACurrentMediaTime() - statusValue.generationTimestamp) * statusValue.baseRate
        let progress = CGFloat(timestamp / statusValue.duration)
        guard progress.isFinite else {
            return nil
        }
        return max(0.0, min(1.0, progress))
    }
    
    private func updateProgressLink() {
        guard !self.sparks else {
            return
        }
        if self.isDisplayed, let progress = self.advancingProgress() {
            self.effectiveProgress = progress
            if self.progressLink == nil {
                self.progressLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, requiresMaximumFrameRate: true, { [weak self] _ in
                    guard let self, let progress = self.advancingProgress() else {
                        return
                    }
                    self.effectiveProgress = progress
                })
            }
        } else if let progressLink = self.progressLink {
            self.progressLink = nil
            progressLink.invalidate()
        }
    }
    
    /// The playback position in the direction of `location`, 0 to 1.
    private func seekFraction(at location: CGPoint) -> Double {
        if self.outline != nil, let line = self.line {
            let bounds = self.ringBounds
            return Double(line.progress(at: CGPoint(x: location.x - bounds.minX, y: location.y - bounds.minY), in: CGRect(origin: CGPoint(), size: bounds.size)))
        }
        let center = CGPoint(x: self.bounds.width / 2.0, y: self.bounds.height / 2.0)
        var angle = center.angle(to: location) + CGFloat.pi / 2.0
        if angle < 0.0 {
            angle = CGFloat.pi * 2.0 + angle
        }
        return max(0.0, min(1.0, Double(angle / (2.0 * CGFloat.pi))))
    }
    
    private func updateSparks() {
//        let bounds = self.bounds
        
//        let lineWidth: CGFloat = 4.0
//        let center = CGPoint(x: bounds.midX, y: bounds.midY)
//        let radius: CGFloat = (bounds.size.width - lineWidth - 4.0 * 2.0) * 0.5
        
        let endAngle: CGFloat = -CGFloat.pi / 2.0 + 2.0 * CGFloat.pi * self.effectiveProgress
        
        let v = CGPoint(x: sin(endAngle), y: -cos(endAngle))
//        let c = CGPoint(x: -v.y * radius + center.x, y: v.x * radius + center.y)
        
        let timestamp = CACurrentMediaTime()
        
        let dt: CGFloat = 1.0 / 60.0
        var removeIndices: [Int] = []
        for i in 0 ..< self.particles.count {
            let currentTime = timestamp - self.particles[i].beginTime
            if currentTime > self.particles[i].lifetime {
                removeIndices.append(i)
            } else {
                let input: CGFloat = CGFloat(currentTime / self.particles[i].lifetime)
                let decelerated: CGFloat = (1.0 - (1.0 - input) * (1.0 - input))
                self.particles[i].alpha = 1.0 - decelerated
                
                var p = self.particles[i].position
                let d = self.particles[i].direction
                let v = self.particles[i].velocity
                p = CGPoint(x: p.x + d.x * v * dt, y: p.y + d.y * v * dt)
                self.particles[i].position = p
            }
        }
        
        for i in removeIndices.reversed() {
            self.particles.remove(at: i)
        }
        
        let newParticleCount = 1
        for _ in 0 ..< newParticleCount {
            let degrees: CGFloat = CGFloat(arc4random_uniform(140)) - 70.0
            let angle: CGFloat = degrees * CGFloat.pi / 180.0
            
            let direction = CGPoint(x: v.x * cos(angle) - v.y * sin(angle), y: v.x * sin(angle) + v.y * cos(angle))
            let velocity = (25.0 + (CGFloat(arc4random()) / CGFloat(UINT32_MAX)) * 4.0) * 0.5
            
            let lifetime = Double(0.25 + CGFloat(arc4random_uniform(100)) * 0.01)
            
            let particle = ContentParticle(position: .zero, direction: direction, velocity: velocity, alpha: 0.8, lifetime: lifetime, beginTime: timestamp)
            self.particles.append(particle)
        }
        
        self.setNeedsDisplay()
    }
    
    @objc private func tapGesture(_ gestureRecognizer: UITapGestureRecognizer) {
        let fraction = self.seekFraction(at: gestureRecognizer.location(in: self.view))
        self.seekTo?(min(0.99, fraction), true)
    }
    
    @objc private func panGesture(_ gestureRecognizer: UIPanGestureRecognizer) {
        let fraction = self.seekFraction(at: gestureRecognizer.location(in: self.view))
        
        switch gestureRecognizer.state {
            case .began:
                self.seeking = true
                
                let playAnimation = POPSpringAnimation()
                playAnimation.property = POPAnimatableProperty.property(withName: "playProgress", initializer: { property in
                    property?.readBlock = { node, values in
                        values?.pointee = (node as! InstantVideoRadialStatusNode).effectivePlayProgress
                    }
                    property?.writeBlock = { node, values in
                        (node as! InstantVideoRadialStatusNode).effectivePlayProgress = values!.pointee
                    }
                    property?.threshold = 0.01
                }) as? POPAnimatableProperty
                playAnimation.fromValue = self.effectivePlayProgress as NSNumber
                playAnimation.toValue = 0.0 as NSNumber
                playAnimation.springSpeed = 20
                playAnimation.springBounciness = 8
                self.pop_add(playAnimation, forKey: "playProgress")
            case .changed:
                if let seekingProgress = self.seekingProgress {
                    if seekingProgress > 0.98 && fraction > 0.0 && fraction < 0.05 {
                        self.hapticFeedback.impact(.light)
                        
                        let blinkAnimation = POPBasicAnimation()
                        blinkAnimation.property = POPAnimatableProperty.property(withName: "blinkProgress", initializer: { property in
                            property?.readBlock = { node, values in
                                values?.pointee = (node as! InstantVideoRadialStatusNode).effectiveBlinkProgress
                            }
                            property?.writeBlock = { node, values in
                                (node as! InstantVideoRadialStatusNode).effectiveBlinkProgress = values!.pointee
                            }
                            property?.threshold = 0.01
                        }) as? POPAnimatableProperty
                        blinkAnimation.fromValue = 1.0 as NSNumber
                        blinkAnimation.toValue = 0.0 as NSNumber
                        blinkAnimation.duration = 0.5
                        self.pop_add(blinkAnimation, forKey: "blinkProgress")
                    } else if seekingProgress > 0.0 && seekingProgress < 0.05 && fraction > 0.98 {
                        self.hapticFeedback.impact(.light)
                        
                        let blinkAnimation = POPBasicAnimation()
                        blinkAnimation.property = POPAnimatableProperty.property(withName: "blinkProgress", initializer: { property in
                            property?.readBlock = { node, values in
                                values?.pointee = (node as! InstantVideoRadialStatusNode).effectiveBlinkProgress
                            }
                            property?.writeBlock = { node, values in
                                (node as! InstantVideoRadialStatusNode).effectiveBlinkProgress = values!.pointee
                            }
                            property?.threshold = 0.01
                        }) as? POPAnimatableProperty
                        blinkAnimation.fromValue = -1.0 as NSNumber
                        blinkAnimation.toValue = 0.0 as NSNumber
                        blinkAnimation.duration = 0.5
                        self.pop_add(blinkAnimation, forKey: "blinkProgress")
                    }
                }
                let newProgress = min(0.99, fraction)
                if let seekingProgress = self.seekingProgress, abs(seekingProgress - CGFloat(newProgress)) < 0.005 {
                } else {
                    self.seekTo?(newProgress, false)
                    self.seekingProgress = CGFloat(fraction)
                }
            case .ended, .cancelled:
                self.seeking = false
                self.seekTo?(min(0.99, fraction), true)
                self.seekingProgress = nil
            default:
                break
        }
    }
    
    override public func drawParameters(forAsyncLayer layer: _ASDisplayLayer) -> NSObjectProtocol? {
        return InstantVideoRadialStatusNodeParameters(color: self.color, progress: self.effectiveProgress, dimProgress: self.effectiveDimProgress, playProgress: self.effectivePlayProgress, blinkProgress: self.effectiveBlinkProgress, hasSeek: self.hasSeek, sparks: self.sparks, particles: self.particles, outline: self.outline)
    }
    
    @objc public override class func draw(_ bounds: CGRect, withParameters parameters: Any?, isCancelled: () -> Bool, isRasterizing: Bool) {
        let context = UIGraphicsGetCurrentContext()!
        
        if !isRasterizing {
            context.setBlendMode(.copy)
            context.setFillColor(UIColor.clear.cgColor)
            context.fill(bounds)
        }
        
        if let parameters = parameters as? InstantVideoRadialStatusNodeParameters {
            context.setStrokeColor(parameters.color.cgColor)
            
            let drawingOutset = parameters.outline?.drawingOutset ?? 0.0
            context.translateBy(x: drawingOutset, y: drawingOutset)
            let bounds = CGRect(origin: CGPoint(), size: CGSize(width: bounds.width - drawingOutset * 2.0, height: bounds.height - drawingOutset * 2.0))
            
            if let outline = parameters.outline {
                context.addPath(outline.path(in: bounds))
            } else {
                context.addEllipse(in: bounds)
            }
            context.clip()
            
            if !parameters.dimProgress.isZero {
                if parameters.playProgress == 1.0 {
                    context.setFillColor(UIColor(rgb: 0x000000, alpha: 0.35 * min(1.0, parameters.dimProgress)).cgColor)
                    if parameters.outline != nil {
                        context.fill(context.boundingBoxOfClipPath)
                    } else {
                        context.fillEllipse(in: bounds)
                    }
                } else {
                    var locations: [CGFloat] = [0.0, 0.8, 1.0]
                    let alpha: CGFloat = 0.2 + 0.15 * parameters.playProgress
                    let colors: [CGColor] = [UIColor(rgb: 0x000000, alpha: alpha * min(1.0, parameters.dimProgress * parameters.playProgress)).cgColor, UIColor(rgb: 0x000000, alpha: alpha * min(1.0, parameters.dimProgress * parameters.playProgress)).cgColor, UIColor(rgb: 0x000000, alpha: alpha * min(1.0, parameters.dimProgress)).cgColor]
                    let colorSpace = CGColorSpaceCreateDeviceRGB()
                    let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: &locations)!
                    
                    let center = CGPoint(x: bounds.midX, y: bounds.midY)
                    context.drawRadialGradient(gradient, startCenter: center, startRadius: 0.0, endCenter: center, endRadius: bounds.width / 2.0, options: .drawsAfterEndLocation)
                }
            }
            
            context.setBlendMode(.normal)
            
            let (lineWidth, inset) = InstantVideoRadialStatusNode.lineMetrics(hasSeek: parameters.hasSeek, dimProgress: parameters.dimProgress)
            let pathDiameter = bounds.size.width - inset * 2.0
            
            if !parameters.dimProgress.isZero {
                // Filled as one outline, not stroked, for the same reason as the line layer's opacity.
                let trackPath: CGPath
                if let outline = parameters.outline {
                    trackPath = InstantVideoRadialStatusLine(radii: outline.radii, bounds: bounds, inset: inset).path.copy(strokingWithWidth: lineWidth, lineCap: .round, lineJoin: .round, miterLimit: 10.0)
                } else {
                    trackPath = CGPath(ellipseIn: CGRect(x: (bounds.size.width - pathDiameter) / 2.0, y: (bounds.size.height - pathDiameter) / 2.0, width: pathDiameter, height: pathDiameter), transform: nil).copy(strokingWithWidth: lineWidth, lineCap: .butt, lineJoin: .round, miterLimit: 10.0)
                }
                
                if parameters.blinkProgress > 0.0 {
                    context.setFillColor(parameters.color.withAlphaComponent(0.2 * parameters.blinkProgress).cgColor)
                    context.addPath(trackPath)
                    context.fillPath()
                }
                
                if parameters.hasSeek {
                    var progress = parameters.dimProgress
                    if parameters.blinkProgress < 0.0 {
                        progress = parameters.dimProgress + parameters.blinkProgress
                    }
                    context.setFillColor(parameters.color.withAlphaComponent(0.2 * progress).cgColor)
                    context.addPath(trackPath)
                    context.fillPath()
                }
                    
                if !parameters.playProgress.isZero {
                    context.saveGState()
                    context.translateBy(x: bounds.width / 2.0, y: bounds.height / 2.0)
                    if parameters.hasSeek {
                        context.scaleBy(x: 1.0 + 1.4 * parameters.playProgress, y: 1.0 + 1.4 * parameters.playProgress)
                    } else {
                        context.scaleBy(x: 1.0 + 0.7 * parameters.playProgress, y: 1.0 + 0.7 * parameters.playProgress)
                    }
                    context.translateBy(x: -bounds.width / 2.0, y: -bounds.height / 2.0)
                    
                    let iconSize = CGSize(width: 15.0, height: 18.0)
                    context.translateBy(x: (bounds.width - iconSize.width) / 2.0 + 2.0, y: (bounds.height - iconSize.height) / 2.0)
                
                    context.setFillColor(UIColor(rgb: 0xffffff).withAlphaComponent(min(1.0, parameters.playProgress)).cgColor)
                    let _ = try? drawSvgPath(context, path: "M1.71891969,0.209353049 C0.769586558,-0.350676705 0,0.0908839327 0,1.18800046 L0,16.8564753 C0,17.9569971 0.750549162,18.357187 1.67393713,17.7519379 L14.1073836,9.60224049 C15.0318735,8.99626906 15.0094718,8.04970371 14.062401,7.49100858 L1.71891969,0.209353049 ")
                    context.fillPath()
                    
                    context.restoreGState()
                }
            }
                
            // Otherwise the line and the seek handle are layers.
            guard parameters.sparks else {
                return
            }
            
            let endAngle = -CGFloat.pi / 2.0
            let startAngle = CGFloat(parameters.progress) * 2.0 * CGFloat.pi + endAngle
            
            context.setStrokeColor(parameters.color.cgColor)
            let path = UIBezierPath(arcCenter: CGPoint(x: bounds.size.width / 2.0, y: bounds.size.height / 2.0), radius: pathDiameter / 2.0, startAngle: startAngle, endAngle: endAngle, clockwise: true)
            path.lineWidth = lineWidth
            path.lineCapStyle = .round
            path.stroke()
            
            let v = CGPoint(x: sin(startAngle), y: -cos(startAngle))
            let c = CGPoint(x: -v.y * pathDiameter * 0.5 + bounds.midX, y: v.x * pathDiameter * 0.5 + bounds.midY)
            
            context.setFillColor(parameters.color.cgColor)
            for particle in parameters.particles {
                let size: CGFloat = 1.3
                context.setAlpha(particle.alpha)
                context.fillEllipse(in: CGRect(origin: CGPoint(x: c.x + particle.position.x - size / 2.0, y: c.y + particle.position.y - size / 2.0), size: CGSize(width: size, height: size)))
            }
        }
    }
    
    private func updateProgress() {
        defer {
            self.updateProgressLink()
        }
        
        let timestampAndDuration: (timestamp: Double, duration: Double, baseRate: Double)?
        if let statusValue = self.statusValue, Double(0.0).isLess(than: statusValue.duration) {
            timestampAndDuration = (statusValue.timestamp, statusValue.duration, statusValue.baseRate)
        } else {
            timestampAndDuration = nil
        }
        
        var dimmed = false
        if let statusValue = self.statusValue {
            dimmed = statusValue.status == .paused
        }
        if self.seeking {
            dimmed = true
        }
                
        if dimmed != self.dimmed {
            self.dimmed = dimmed
            
            let animation = POPSpringAnimation()
            animation.property = POPAnimatableProperty.property(withName: "dimProgress", initializer: { property in
                property?.readBlock = { node, values in
                    values?.pointee = (node as! InstantVideoRadialStatusNode).effectiveDimProgress
                }
                property?.writeBlock = { node, values in
                    (node as! InstantVideoRadialStatusNode).effectiveDimProgress = values!.pointee
                }
                property?.threshold = 0.01
            }) as? POPAnimatableProperty
            animation.fromValue = self.effectiveDimProgress as NSNumber
            animation.toValue = (dimmed ? 1.0 : 0.0) as NSNumber
            animation.springSpeed = 20
            animation.springBounciness = 8
            self.pop_add(animation, forKey: "dimProgress")
            
            let playAnimation = POPSpringAnimation()
            playAnimation.property = POPAnimatableProperty.property(withName: "playProgress", initializer: { property in
                property?.readBlock = { node, values in
                    values?.pointee = (node as! InstantVideoRadialStatusNode).effectivePlayProgress
                }
                property?.writeBlock = { node, values in
                    (node as! InstantVideoRadialStatusNode).effectivePlayProgress = values!.pointee
                }
                property?.threshold = 0.01
            }) as? POPAnimatableProperty
            playAnimation.fromValue = self.effectivePlayProgress as NSNumber
            playAnimation.toValue = (dimmed ? 1.0 : 0.0) as NSNumber
            playAnimation.springSpeed = 20
            playAnimation.springBounciness = 8
            self.pop_add(playAnimation, forKey: "playProgress")
        }
        
        if self.seeking, let progress = self.seekingProgress {
            self.pop_removeAnimation(forKey: "progress")
            self.effectiveProgress = progress
        } else if let (timestamp, duration, baseRate) = timestampAndDuration, let statusValue = self.statusValue {
            let progress = CGFloat(timestamp / duration)
            
            if progress.isNaN || !progress.isFinite {
                self.pop_removeAnimation(forKey: "progress")
                self.effectiveProgress = 0.0
            } else if statusValue.status != .playing || statusValue.generationTimestamp.isZero {
                self.pop_removeAnimation(forKey: "progress")
                self.effectiveProgress = progress
            } else if self.sparks {
                self.pop_removeAnimation(forKey: "progress")
                
                let animation = POPBasicAnimation()
                animation.property = POPAnimatableProperty.property(withName: "progress", initializer: { property in
                    property?.readBlock = { node, values in
                        values?.pointee = (node as! InstantVideoRadialStatusNode).effectiveProgress
                    }
                    property?.writeBlock = { node, values in
                        (node as! InstantVideoRadialStatusNode).effectiveProgress = values!.pointee
                    }
                    property?.threshold = 0.01
                }) as? POPAnimatableProperty
                animation.fromValue = progress as NSNumber
                animation.toValue = 1.0 as NSNumber
                animation.timingFunction = CAMediaTimingFunction(name: CAMediaTimingFunctionName.linear)
                animation.duration = max(0.0, duration - timestamp) / baseRate
                animation.beginTime = statusValue.generationTimestamp
                self.pop_add(animation, forKey: "progress")
            }
        } else {
            self.pop_removeAnimation(forKey: "dimProgress")
            self.effectiveDimProgress = 0.0
            
            self.pop_removeAnimation(forKey: "progress")
            self.effectiveProgress = 0.0
        }
    }
}
