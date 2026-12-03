import Foundation
import Metal
import SceneKit
import simd
import UIKit

/// Which model a Redo view shows: the built-in crystal Redo, or a granted model described by a
/// recipe over the same mesh.
public enum PatchgramRedoModelSource: Equatable {
    case builtin
    case recipe(id: String, path: String)
}

private final class PatchgramRedoAnimationCompletion: NSObject, CAAnimationDelegate {
    let completed: () -> Void

    init(completed: @escaping () -> Void) {
        self.completed = completed
    }

    func animationDidStop(_ animation: CAAnimation, finished: Bool) {
        if finished {
            DispatchQueue.main.async(execute: self.completed)
        }
    }
}

/// Reports the first rendered frame.
/// Tells when the installed model is on screen, so the poster above it can go. It is armed only
/// once the model is in the scene: armed earlier, the first frame of the still-empty scene
/// reported "ready", the poster was hidden before the model existed, and a poster shown again
/// afterwards (a recipe model prepared for the first time) then stayed frozen over the 3D model.
/// The first frame after arming can still predate the main thread's scene commit, so it waits for
/// the second.
private final class PatchgramRedoRenderObserver: NSObject, SCNSceneRendererDelegate {
    private var renderedFrames = 0
    private let ready: () -> Void

    init(ready: @escaping () -> Void) {
        self.ready = ready
    }

    func renderer(_ renderer: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        guard self.renderedFrames < 2 else {
            return
        }
        self.renderedFrames += 1
        if self.renderedFrames == 2 {
            DispatchQueue.main.async(execute: self.ready)
        }
    }
}

/// Renders a Redo model: the local concept mesh, or a granted recipe model.
public final class PatchgramRedo3DView: UIView, UIGestureRecognizerDelegate {
    private static let previewImage: UIImage? = {
        guard let url = PatchgramRedoBuiltinModel.resources?.url(forResource: "RedoPreview", withExtension: "png") else {
            return nil
        }
        return UIImage(contentsOfFile: url.path)
    }()

    private static let preparationQueue = DispatchQueue(label: "Patchgram.RedoPreparation", qos: .userInitiated)
    // Access these preparation states only on the main queue. The immutable static model is
    // constructed on preparationQueue before any view reads it.
    private static var preparationStarted = false
    private static var preparationFinished = false
    private static var preparationCallbacks: [() -> Void] = []
    private static var preparedRenderer: SCNRenderer?
    private static var recipeModels: [String: PatchgramRedoPreparedRecipe] = [:]
    private static var recipeCallbacks: [String: [(PatchgramRedoPreparedRecipe?) -> Void]] = [:]

    /// Starts mesh and reflection preparation without blocking profile creation.
    public static func preload() {
        if Thread.isMainThread {
            Self.prepareBuiltin(completion: nil)
        } else {
            DispatchQueue.main.async {
                Self.prepareBuiltin(completion: nil)
            }
        }
    }

    private static func prepareBuiltin(completion: (() -> Void)?) {
        if Self.preparationFinished {
            completion?()
            return
        }
        if let completion {
            Self.preparationCallbacks.append(completion)
        }
        guard !Self.preparationStarted else {
            return
        }
        Self.preparationStarted = true
        Self.preparationQueue.async {
            let renderer: SCNRenderer? = autoreleasepool {
                guard let model = PatchgramRedoBuiltinModel.node?.clone() else {
                    return nil
                }
                let scene = SCNScene()
                let bounds = model.boundingBox
                model.position = SCNVector3(
                    -(bounds.min.x + bounds.max.x) * 0.5,
                    -(bounds.min.y + bounds.max.y) * 0.5,
                    -(bounds.min.z + bounds.max.z) * 0.5
                )
                scene.rootNode.addChildNode(model)
                PatchgramRedoBuiltinModel.configureLighting(scene)
                let camera = SCNNode()
                camera.camera = SCNCamera()
                camera.camera?.usesOrthographicProjection = true
                camera.camera?.wantsHDR = true
                camera.camera?.wantsExposureAdaptation = false
                camera.camera?.exposureOffset = PatchgramRedoBuiltinModel.info?.lighting.exposure ?? 0.0
                camera.camera?.orthographicScale = Double(PatchgramRedoBuiltinModel.info?.radius ?? 1.0) / 0.9
                camera.position = SCNVector3(0.0, 0.0, 15.0)
                scene.rootNode.addChildNode(camera)
                let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
                renderer.scene = scene
                renderer.pointOfView = camera
                // prepare(scene) alone does not perform reflection filtering or compile the
                // outline and ramp shader modifiers. Complete a real first render here, outside
                // the UI transition.
                _ = renderer.snapshot(atTime: 0.0, with: CGSize(width: 256.0, height: 256.0), antialiasingMode: .multisampling4X)
                return renderer
            }
            DispatchQueue.main.async {
                Self.preparedRenderer = renderer
                Self.preparationFinished = true
                let callbacks = Self.preparationCallbacks
                Self.preparationCallbacks.removeAll()
                for callback in callbacks {
                    callback()
                }
            }
        }
    }

    /// Builds (once per model file) a recipe model and compiles its shaders with a real first
    /// render off the main thread, like the built-in model. Main queue only.
    private static func prepareRecipe(id: String, path: String, completion: @escaping (PatchgramRedoPreparedRecipe?) -> Void) {
        let key = id + "|" + path
        if let prepared = Self.recipeModels[key] {
            completion(prepared)
            return
        }
        if Self.recipeCallbacks[key] != nil {
            Self.recipeCallbacks[key]?.append(completion)
            return
        }
        Self.recipeCallbacks[key] = [completion]
        Self.preparationQueue.async {
            let prepared: PatchgramRedoPreparedRecipe? = autoreleasepool {
                guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                      let recipe = PatchgramRedoScene.decode(data),
                      let node = PatchgramRedoScene.makeNode(recipe: recipe),
                      let base = PatchgramRedoBuiltinModel.node?.boundingBox else {
                    return nil
                }
                let center = SCNVector3(
                    (base.min.x + base.max.x) * 0.5,
                    (base.min.y + base.max.y) * 0.5,
                    (base.min.z + base.max.z) * 0.5
                )
                // Accessories can reach past the base mesh (horns, letters, a button); frame
                // the whole model around the base's centre so it turns in place.
                let bounds = recipe.animations.map { PatchgramRedoScene.animationBounds($0, on: node) } ?? node.boundingBox
                node.position = SCNVector3(-center.x, -center.y, -center.z)
                let halfWidth = max(abs(bounds.min.x - center.x), abs(bounds.max.x - center.x))
                let halfHeight = max(abs(bounds.min.y - center.y), abs(bounds.max.y - center.y))
                let halfDepth = max(abs(bounds.min.z - center.z), abs(bounds.max.z - center.z))
                let extent = SCNVector3(halfWidth * 2.0, halfHeight * 2.0, halfDepth * 2.0)
                let radius = max(PatchgramRedoBuiltinModel.info?.radius ?? 1.0, Float(sqrt(halfWidth * halfWidth + halfDepth * halfDepth)), Float(halfHeight))

                let scene = SCNScene()
                scene.background.contents = UIColor.clear
                // The warm render doubles as the poster a view shows until its own scene draws, so
                // it is taken in the pose the idle loop starts from.
                let pose = SCNNode()
                pose.eulerAngles = recipe.animations == nil ? Self.startAngles : SCNVector3Zero
                let posterModel = recipe.animations.map { PatchgramRedoScene.initialPose($0, of: node) } ?? node.clone()
                pose.addChildNode(posterModel)
                scene.rootNode.addChildNode(pose)
                PatchgramRedoScene.configureLighting(scene)
                let camera = SCNNode()
                camera.camera = SCNCamera()
                camera.camera?.usesOrthographicProjection = true
                camera.camera.flatMap { PatchgramRedoScene.configureCamera($0) }
                camera.camera?.orthographicScale = Double(radius) / 0.9
                camera.position = SCNVector3(0.0, 0.0, 15.0)
                scene.rootNode.addChildNode(camera)
                let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
                renderer.scene = scene
                renderer.pointOfView = camera
                let poster = renderer.snapshot(atTime: 0.0, with: CGSize(width: 384.0, height: 384.0), antialiasingMode: .multisampling4X)
                return PatchgramRedoPreparedRecipe(node: node, extent: extent, radius: radius, poster: poster, animation: recipe.animations)
            }
            DispatchQueue.main.async {
                if let prepared {
                    Self.recipeModels[key] = prepared
                }
                let callbacks = Self.recipeCallbacks.removeValue(forKey: key) ?? []
                for callback in callbacks {
                    callback(prepared)
                }
            }
        }
    }

    private enum Content {
        case builtin
        case recipe
    }

    /// Created only once the view has settled on screen; see `scheduleActivation`.
    private var sceneView: SCNView?
    private var isActivated = false
    private var activationScheduled = false
    private let scene: SCNScene
    private let cameraNode: SCNNode
    /// Turned by the idle loop and by the user.
    private let rig = SCNNode()
    /// Bobs and breathes under the rig, so the idle motion survives a drag.
    private let body = SCNNode()
    private let previewView = UIImageView()
    private var renderObserver: PatchgramRedoRenderObserver?
    private var lights: [SCNNode] = []
    private var content: Content?
    private var modelNode: SCNNode?
    private var hasCustomAnimation = false
    private var modelExtent = SCNVector3(1.0, 1.0, 1.0)
    private var modelRadius: Float = 1.0
    private var dragOrigin = SCNVector3Zero
    private var interactionActive = false
    private var returnGeneration: UInt64 = 0
    private var installGeneration: UInt64 = 0
    private var returnCompletion: PatchgramRedoAnimationCompletion?
    private lazy var panGesture: UIPanGestureRecognizer = {
        let gesture = UIPanGestureRecognizer(target: self, action: #selector(self.handlePan(_:)))
        gesture.delegate = self
        gesture.maximumNumberOfTouches = 1
        gesture.isEnabled = false
        return gesture
    }()
    private var requestedVisible = true
    private var applicationInForeground = true
    private var playbackActive: Bool?
    private var notificationObservers: [NSObjectProtocol] = []

    public private(set) var source: PatchgramRedoModelSource

    /// Enables rotation in the gift detail. Leave disabled for tappable profile-grid cells.
    public var allowsInteraction = false {
        didSet {
            guard self.allowsInteraction != oldValue else {
                return
            }
            self.isUserInteractionEnabled = self.allowsInteraction
            self.panGesture.isEnabled = self.allowsInteraction
            self.sceneView?.preferredFramesPerSecond = self.allowsInteraction ? 60 : 30
            self.updateCamera()
            self.updatePreviewFrame()
            if !self.allowsInteraction && self.interactionActive {
                self.resetInteraction()
            }
        }
    }

    public init(frame: CGRect, source: PatchgramRedoModelSource = .builtin) {
        self.scene = SCNScene()
        self.cameraNode = SCNNode()
        self.source = source
        super.init(frame: frame)

        self.isUserInteractionEnabled = false
        self.isOpaque = false
        self.previewView.contentMode = .scaleAspectFit
        self.previewView.isUserInteractionEnabled = false
        self.addSubview(self.previewView)
        self.addGestureRecognizer(self.panGesture)

        let camera = SCNCamera()
        camera.usesOrthographicProjection = true
        camera.wantsExposureAdaptation = false
        camera.zNear = 0.01
        camera.zFar = 100.0
        self.cameraNode.camera = camera
        self.cameraNode.position = SCNVector3(0.0, 0.0, 15.0)
        self.scene.rootNode.addChildNode(self.cameraNode)
        self.rig.addChildNode(self.body)
        self.scene.rootNode.addChildNode(self.rig)

        for name in [UIApplication.didEnterBackgroundNotification, UIApplication.didBecomeActiveNotification] {
            self.notificationObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main, using: { [weak self] _ in
                self?.applicationInForeground = name == UIApplication.didBecomeActiveNotification
                self?.updatePlayback()
            }))
        }
        self.loadSource()
    }

    public override convenience init(frame: CGRect) {
        self.init(frame: frame, source: .builtin)
    }

    public required init?(coder: NSCoder) {
        preconditionFailure("init(coder:) has not been implemented")
    }

    deinit {
        for observer in self.notificationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// Switches the model in place, keeping the view (a recycled grid cell, for instance).
    public func update(source: PatchgramRedoModelSource) {
        guard source != self.source else {
            return
        }
        self.source = source
        self.loadSource()
    }

    private func loadSource() {
        self.installGeneration &+= 1
        let generation = self.installGeneration
        if self.interactionActive {
            self.resetInteraction()
        }
        self.removeContent()
        self.previewView.layer.removeAllAnimations()
        self.previewView.alpha = 1.0
        // Armed again by the install of the new model (`armRenderObserver`).
        self.renderObserver = nil
        self.sceneView?.delegate = nil

        switch self.source {
        case .builtin:
            self.previewView.image = Self.previewImage
            self.previewView.isHidden = false
            if let extent = PatchgramRedoBuiltinModel.info?.extent, extent.count == 3 {
                self.modelExtent = SCNVector3(extent[0], extent[1], extent[2])
            }
            self.modelRadius = PatchgramRedoBuiltinModel.info?.radius ?? 1.0
            self.cameraNode.camera?.wantsHDR = true
            self.cameraNode.camera?.exposureOffset = PatchgramRedoBuiltinModel.info?.lighting.exposure ?? 0.0
            self.cameraNode.camera?.contrast = 0.0
            self.cameraNode.camera?.saturation = 1.0
            PatchgramRedoBuiltinModel.configureLighting(self.scene)
            self.lights = self.scene.rootNode.childNodes.filter { $0.light != nil }
        case let .recipe(id, path):
            let prepared = Self.recipeModels[id + "|" + path]
            self.previewView.image = prepared?.poster
            self.previewView.isHidden = prepared == nil
            if let prepared {
                self.modelExtent = prepared.extent
                self.modelRadius = prepared.radius
            }
            if let camera = self.cameraNode.camera {
                PatchgramRedoScene.configureCamera(camera)
            }
            PatchgramRedoScene.configureLighting(self.scene)
            self.lights = self.scene.rootNode.childNodes.filter { $0.light != nil }
        }
        if self.isActivated {
            self.prepareContent(generation: generation)
        }
        self.updateCamera()
        self.updatePreviewFrame()
        self.updatePlayback()
    }

    private func prepareContent(generation: UInt64) {
        switch self.source {
        case .builtin:
            Self.prepareBuiltin(completion: { [weak self] in
                guard let self, self.installGeneration == generation else {
                    return
                }
                self.installBuiltin()
            })
        case let .recipe(id, path):
            Self.prepareRecipe(id: id, path: path, completion: { [weak self] prepared in
                guard let self, self.installGeneration == generation else {
                    return
                }
                if let prepared {
                    if self.previewView.image == nil {
                        self.previewView.image = prepared.poster
                        self.previewView.isHidden = false
                        self.previewView.alpha = 0.0
                        UIView.animate(withDuration: 0.2, animations: {
                            self.previewView.alpha = 1.0
                        })
                    }
                    self.installRecipe(prepared)
                } else {
                    // A missing or unreadable model shows the built-in one rather than nothing.
                    self.source = .builtin
                    self.loadSource()
                }
            })
        }
    }

    /// A profile or a gift sheet is still sliding in when its gift views reach the window. Building
    /// a model and SceneKit's first frame (Metal setup, shader compilation, reflection filtering)
    /// then compete with that animation for the CPU and the GPU, which is the stall on opening a
    /// profile with a 3D Redo. The poster stands in until the view has been on screen for a moment.
    private func scheduleActivation() {
        guard !self.isActivated, !self.activationScheduled, self.window != nil else {
            return
        }
        self.activationScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: { [weak self] in
            guard let self else {
                return
            }
            self.activationScheduled = false
            guard self.window != nil, !self.isActivated else {
                return
            }
            self.isActivated = true
            self.makeSceneView()
            self.prepareContent(generation: self.installGeneration)
            self.updatePlayback()
        })
    }

    private func makeSceneView() {
        guard self.sceneView == nil else {
            return
        }
        let sceneView = SCNView(frame: self.bounds)
        sceneView.isOpaque = false
        sceneView.backgroundColor = .clear
        sceneView.preferredFramesPerSecond = self.allowsInteraction ? 60 : 30
        sceneView.antialiasingMode = .multisampling4X
        sceneView.autoenablesDefaultLighting = false
        sceneView.isUserInteractionEnabled = false
        sceneView.scene = self.scene
        sceneView.pointOfView = self.cameraNode
        sceneView.delegate = self.renderObserver
        self.insertSubview(sceneView, belowSubview: self.previewView)
        self.sceneView = sceneView
    }

    private func removeContent() {
        self.body.removeAllAnimations()
        self.rig.removeAllAnimations()
        self.modelNode?.removeAllAnimations()
        self.modelNode?.enumerateChildNodes { node, _ in
            node.removeAllAnimations()
        }
        self.modelNode?.removeFromParentNode()
        self.modelNode = nil
        self.hasCustomAnimation = false
        self.content = nil
        for light in self.lights {
            light.removeFromParentNode()
        }
        self.lights = []
        self.scene.lightingEnvironment.contents = nil
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        self.rig.eulerAngles = SCNVector3Zero
        self.body.position = SCNVector3Zero
        self.body.scale = SCNVector3(1.0, 1.0, 1.0)
        SCNTransaction.commit()
    }

    private func installBuiltin() {
        guard let model = PatchgramRedoBuiltinModel.node?.clone() else {
            return
        }
        let bounds = model.boundingBox
        model.position = SCNVector3(
            -(bounds.min.x + bounds.max.x) * 0.5,
            -(bounds.min.y + bounds.max.y) * 0.5,
            -(bounds.min.z + bounds.max.z) * 0.5
        )
        self.modelExtent = SCNVector3(
            bounds.max.x - bounds.min.x,
            bounds.max.y - bounds.min.y,
            bounds.max.z - bounds.min.z
        )
        self.body.addChildNode(model)
        self.modelNode = model
        self.content = .builtin
        self.armRenderObserver()
        self.startLoop()
        self.updateCamera()
        self.updatePlayback()
    }

    private func installRecipe(_ prepared: PatchgramRedoPreparedRecipe) {
        let model = prepared.node.clone()
        self.body.addChildNode(model)
        self.modelNode = model
        self.modelExtent = prepared.extent
        self.modelRadius = prepared.radius
        self.content = .recipe
        self.armRenderObserver()
        self.hasCustomAnimation = prepared.animation != nil
        if let animation = prepared.animation {
            PatchgramRedoScene.installAnimation(animation, on: model)
            self.rig.eulerAngles = self.initialAngles
        } else {
            self.startLoop()
        }
        self.updateCamera()
        self.updatePreviewFrame()
        self.updatePlayback()
    }

    /// Hides the poster once the model just installed has been drawn.
    private func armRenderObserver() {
        let generation = self.installGeneration
        let observer = PatchgramRedoRenderObserver(ready: { [weak self] in
            guard let self, self.installGeneration == generation else {
                return
            }
            self.previewView.layer.removeAllAnimations()
            self.previewView.isHidden = true
        })
        self.renderObserver = observer
        self.sceneView?.delegate = observer
    }

    public override var isHidden: Bool {
        didSet {
            self.updatePlayback()
        }
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        self.scheduleActivation()
        self.updatePlayback()
    }

    /// Stops rendering when the corresponding gift item is outside the visible viewport.
    public func updateIsVisible(_ visible: Bool) {
        self.requestedVisible = visible
        self.updatePlayback()
    }

    private func updatePlayback() {
        let playing = self.content != nil && self.requestedVisible && self.window != nil && !self.isHidden && self.applicationInForeground
        guard self.playbackActive != playing else {
            return
        }
        self.playbackActive = playing
        if !playing && self.interactionActive {
            self.resetInteraction()
        }
        self.scene.isPaused = !playing
        self.sceneView?.isPlaying = playing
    }

    private var initialAngles: SCNVector3 {
        return self.hasCustomAnimation ? SCNVector3Zero : Self.startAngles
    }

    /// The pose the legacy idle loop starts from.
    private static var startAngles: SCNVector3 {
        guard let motion = PatchgramRedoBuiltinModel.motion else {
            return SCNVector3Zero
        }
        return SCNVector3(0.0, Float(motion.yawRadians[0] + motion.presentationYawOffsetRadians), 0.0)
    }

    private static func sine(keyPath: String, amplitude: Double, offset: Double = 0.0, period: Double, phase: Double = 0.0) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        let steps = 48
        animation.values = (0 ... steps).map { NSNumber(value: offset + amplitude * sin(2.0 * Double.pi * (Double($0) / Double(steps)) + phase)) }
        animation.keyTimes = (0 ... steps).map { NSNumber(value: Double($0) / Double(steps)) }
        animation.duration = period
        animation.calculationMode = .linear
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        return animation
    }

    /// The source's turn, from the original FBX curve.
    private static func turnAnimation(_ motion: PatchgramRedoMotion) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "eulerAngles.y")
        animation.values = motion.yawRadians.map { NSNumber(value: $0 + motion.presentationYawOffsetRadians) }
        animation.keyTimes = motion.keyTimes.map { NSNumber(value: $0) }
        animation.duration = motion.duration
        animation.calculationMode = .linear
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        return animation
    }

    /// The idle loop: the turn on the rig, a bob with a little squash on the body, and a head
    /// that tilts and nods out of step with the turn, so the loop never repeats in lockstep.
    private func startLoop() {
        self.rig.eulerAngles = self.initialAngles
        let height = Double(self.modelExtent.y)
        if let motion = PatchgramRedoBuiltinModel.motion {
            self.rig.addAnimation(Self.turnAnimation(motion), forKey: "redoLoop")
            // Bob twice per turn, stretching slightly on the way up.
            self.body.addAnimation(Self.sine(keyPath: "position.y", amplitude: height * 0.01, period: motion.duration / 2.0), forKey: "redoBob")
            self.body.addAnimation(Self.sine(keyPath: "scale.y", amplitude: 0.012, offset: 1.0, period: motion.duration / 2.0), forKey: "redoBreathY")
            self.body.addAnimation(Self.sine(keyPath: "scale.x", amplitude: -0.006, offset: 1.0, period: motion.duration / 2.0), forKey: "redoBreathX")
            if let head = self.modelNode?.childNode(withName: "head", recursively: false) {
                head.addAnimation(Self.sine(keyPath: "eulerAngles.z", amplitude: 0.045, period: motion.duration * 1.5), forKey: "redoHeadTilt")
                head.addAnimation(Self.sine(keyPath: "eulerAngles.x", amplitude: 0.035, period: motion.duration, phase: 1.3), forKey: "redoHeadNod")
            }
        }
    }

    private func stopRigLoop() {
        self.rig.removeAnimation(forKey: "redoLoop")
        self.rig.removeAnimation(forKey: "redoReturn")
    }

    private func resetInteraction() {
        self.returnGeneration &+= 1
        self.returnCompletion = nil
        self.interactionActive = false
        self.stopRigLoop()
        if !self.hasCustomAnimation {
            self.body.removeAllAnimations()
            self.modelNode?.childNode(withName: "head", recursively: false)?.removeAllAnimations()
        }
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        if self.hasCustomAnimation {
            self.rig.eulerAngles = self.initialAngles
        } else {
            self.startLoop()
        }
        SCNTransaction.commit()
    }

    private func rubberBand(_ value: Float, limit: Float) -> Float {
        guard abs(value) > limit else {
            return value
        }
        let excess = abs(value) - limit
        return (limit + excess / (1.0 + excess * 2.5)) * (value < 0.0 ? -1.0 : 1.0)
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            let current = self.rig.presentation.eulerAngles
            self.returnGeneration &+= 1
            self.returnCompletion = nil
            self.interactionActive = true
            self.stopRigLoop()
            self.dragOrigin = current
            SCNTransaction.begin()
            SCNTransaction.disableActions = true
            self.rig.eulerAngles = current
            SCNTransaction.commit()
        case .changed:
            let translation = gesture.translation(in: self)
            let width = max(100.0, self.bounds.width)
            let yaw = self.dragOrigin.y + Float(translation.x / width) * 2.0 * .pi
            let pitch = self.rubberBand(self.dragOrigin.x + Float(translation.y / max(100.0, self.bounds.height)) * 0.8, limit: 0.22)
            SCNTransaction.begin()
            SCNTransaction.disableActions = true
            self.rig.eulerAngles = SCNVector3(pitch, yaw, 0.0)
            SCNTransaction.commit()
        case .ended, .cancelled, .failed:
            if self.interactionActive {
                let velocity = gesture.velocity(in: self)
                self.returnToLoop(velocity: Float(velocity.x / max(100.0, self.bounds.width)) * 2.0 * .pi)
            }
        default:
            break
        }
    }

    /// Returns to the loop's starting pose along a critically damped spring that starts with
    /// the finger's velocity, so a flick carries on a little before settling.
    private func returnToLoop(velocity: Float) {
        var current = self.rig.presentation.eulerAngles
        let target = self.initialAngles
        // Use the equivalent nearest angle so a long drag does not spin through full turns.
        current.y = target.y + atan2(sin(current.y - target.y), cos(current.y - target.y))
        self.returnGeneration &+= 1
        let generation = self.returnGeneration
        let duration = 0.9
        self.stopRigLoop()

        let omega = 9.0
        let steps = 54
        func spring(from start: Double, to end: Double, velocity: Double) -> [NSNumber] {
            let delta = start - end
            return (0 ... steps).map { step in
                let t = duration * Double(step) / Double(steps)
                return NSNumber(value: end + (delta + (velocity + omega * delta) * t) * exp(-omega * t))
            }
        }
        let times = (0 ... steps).map { NSNumber(value: Double($0) / Double(steps)) }
        let clampedVelocity = Double(max(-12.0, min(12.0, velocity)))
        let yaw = CAKeyframeAnimation(keyPath: "eulerAngles.y")
        yaw.values = spring(from: Double(current.y), to: Double(target.y), velocity: clampedVelocity)
        yaw.keyTimes = times
        yaw.duration = duration
        let pitch = CAKeyframeAnimation(keyPath: "eulerAngles.x")
        pitch.values = spring(from: Double(current.x), to: Double(target.x), velocity: 0.0)
        pitch.keyTimes = times
        pitch.duration = duration
        let group = CAAnimationGroup()
        group.animations = [yaw, pitch]
        group.duration = duration
        group.fillMode = .backwards

        let completion = PatchgramRedoAnimationCompletion(completed: { [weak self] in
            guard let self, self.returnGeneration == generation, self.interactionActive else {
                return
            }
            self.returnCompletion = nil
            self.interactionActive = false
            self.rig.removeAnimation(forKey: "redoReturn")
            self.rig.eulerAngles = self.initialAngles
            if !self.hasCustomAnimation, let motion = PatchgramRedoBuiltinModel.motion {
                self.rig.addAnimation(Self.turnAnimation(motion), forKey: "redoLoop")
            }
        })
        self.returnCompletion = completion
        group.delegate = completion

        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        self.rig.eulerAngles = target
        self.rig.addAnimation(group, forKey: "redoReturn")
        SCNTransaction.commit()
    }

    public override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        return self.content != nil && self.allowsInteraction && self.requestedVisible && self.applicationInForeground && self.window != nil
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return false
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        // Pans originating on the model rotate it before the enclosing sheet, pager or
        // scroll view can recognize. Outside the model this recognizer receives no touch.
        guard self.allowsInteraction, gestureRecognizer === self.panGesture,
              otherGestureRecognizer is UIPanGestureRecognizer,
              let ancestor = otherGestureRecognizer.view else {
            return false
        }
        return ancestor !== self && self.isDescendant(of: ancestor)
    }

    private func cameraScale() -> CGFloat? {
        guard self.bounds.width > 0.0, self.bounds.height > 0.0 else {
            return nil
        }
        let aspect = self.bounds.width / self.bounds.height
        let baseline = max(CGFloat(self.modelExtent.y), CGFloat(self.modelExtent.x) / aspect) / 1.8
        // The modal must fit every pose without zooming. Grid cells keep their existing size.
        let rotationFrame = CGFloat(self.modelRadius) / (0.9 * min(1.0, aspect))
        return self.allowsInteraction ? max(baseline, rotationFrame) : baseline
    }

    private func updateCamera() {
        guard let scale = self.cameraScale() else {
            return
        }
        self.cameraNode.camera?.orthographicScale = Double(scale)
    }

    private func updatePreviewFrame() {
        guard let cameraScale = self.cameraScale() else {
            return
        }
        // Both posters are drawn at an orthographic scale of radius / 0.9.
        let posterRadius: Float
        if case .builtin = self.source {
            posterRadius = PatchgramRedoBuiltinModel.info?.radius ?? 1.0
        } else {
            posterRadius = self.modelRadius
        }
        let posterScale = CGFloat(posterRadius) / 0.9
        let scale = self.bounds.height / min(self.bounds.width, self.bounds.height) * posterScale / max(0.001, cameraScale)
        self.previewView.bounds = self.bounds
        self.previewView.center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
        self.previewView.transform = CGAffineTransform(scaleX: scale, y: scale)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        self.sceneView?.frame = self.bounds
        guard self.bounds.width > 0.0, self.bounds.height > 0.0 else {
            return
        }
        self.updateCamera()
        self.updatePreviewFrame()
    }
}

/// A recipe model ready to clone into views, with its framing.
private final class PatchgramRedoPreparedRecipe {
    let node: SCNNode
    let extent: SCNVector3
    let radius: Float
    /// The model drawn in its starting pose, at an orthographic scale of radius / 0.9.
    let poster: UIImage
    let animation: PatchgramRedoAnimation?

    init(node: SCNNode, extent: SCNVector3, radius: Float, poster: UIImage, animation: PatchgramRedoAnimation?) {
        self.node = node
        self.extent = extent
        self.radius = radius
        self.poster = poster
        self.animation = animation
    }
}
