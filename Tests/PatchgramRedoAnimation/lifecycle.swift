// UIKit state is represented by plain fields; motion/reset/playback methods below are production.
final class AnimationLifecycle {
    var content: Bool? = true
    var hasCustomAnimation = true
    var rig = SCNNode()
    var body = SCNNode()
    var modelNode: SCNNode?
    var modelExtent = SCNVector3(1, 2, 1)
    var returnGeneration: UInt64 = 0
    var returnCompletion: Bool?
    var interactionActive = true
    var requestedVisible = true
    var window: Bool? = true
    var isHidden = false
    var applicationInForeground = true
    var playbackActive: Bool?
    var lights: [SCNNode] = []
    let scene = SCNScene()
    final class Renderer { var isPlaying = false }
    let sceneView: Renderer? = Renderer()
    // METHODS
}
let lifecycle = AnimationLifecycle()
lifecycle.modelNode = model
let player = accessory.animationPlayer(forKey: "recipe.0.y")!
lifecycle.resetInteraction()
check(accessory.animationPlayer(forKey: "recipe.0.y") === player, "interaction reset preserves authored track and progress")
check(lifecycle.rig.animationKeys.isEmpty && lifecycle.body.animationKeys.isEmpty, "reset must not inject generic motion")
lifecycle.updatePlayback()
check(lifecycle.sceneView!.isPlaying && !lifecycle.scene.isPaused, "visible custom model plays")
lifecycle.requestedVisible = false
lifecycle.interactionActive = true
lifecycle.updatePlayback()
check(!lifecycle.sceneView!.isPlaying && lifecycle.scene.isPaused, "offscreen pauses custom model")
check(accessory.animationPlayer(forKey: "recipe.0.y") === player, "hide while dragging preserves authored track")
lifecycle.requestedVisible = true
lifecycle.updatePlayback()
lifecycle.updatePlayback()
check(accessory.animationPlayer(forKey: "recipe.0.y") === player, "repeated visibility updates do not restart animation")
lifecycle.applicationInForeground = false
lifecycle.updatePlayback()
check(lifecycle.scene.isPaused, "background pauses scene")
lifecycle.hasCustomAnimation = false
lifecycle.resetInteraction()
check(lifecycle.rig.animationKeys.contains("redoLoop") && lifecycle.body.animationKeys.contains("redoBob"), "legacy models retain generic loop")
print("PASS: production interaction reset, pause/resume and legacy fallback")

lifecycle.hasCustomAnimation = true
lifecycle.removeContent()
check(lifecycle.modelNode == nil && !lifecycle.hasCustomAnimation && lifecycle.content == nil, "reload resets model and custom playback state")
check(accessory.animationKeys.isEmpty, "reload clears old descendant tracks")
