import SceneKit

let nativeRecipe = decode(valid)!
check(PatchgramRedoScene.decode(Data(valid.utf8)) != nil, "scene decode accepts animation")
let model = PatchgramRedoScene.makeNode(recipe: nativeRecipe)!
let accessory = model.childNode(withName: "accessory:saw", recursively: true)!
check(accessory.childNodes.count == 1, "accessory outline descends from animated node")
let part = model.childNode(withName: "part:Head", recursively: true)!
check(part.childNodes.count == 2, "part groups mesh and outline")
check(PatchgramRedoScene.makeNode(recipe: decode(valid.replacingOccurrences(of: "accessory:saw", with: "part:absent"))!) == nil, "reject nonexistent part")
PatchgramRedoScene.installAnimation(nativeRecipe.animations!, on: model)
let motion = CAAnimation(scnAnimation: accessory.animationPlayer(forKey: "recipe.0.y")!.animation) as! CAKeyframeAnimation
check(motion.keyPath == "eulerAngles.y", "fixed transform path")
check((motion.values!.last as! NSNumber).doubleValue == 2 * Double.pi, "full rotation preserves turn")
check(motion.repeatCount == .infinity, "default looping")
check(motion.keyTimes == [0, 1], "normalized key times")
check(motion.timingFunctions!.count == 1, "per-segment easing")
var once = nativeRecipe.animations!
once.loop = false
let single = model.clone()
PatchgramRedoScene.installAnimation(once, on: single)
let oneShot = CAAnimation(scnAnimation: single.childNode(withName: "accessory:saw", recursively: true)!.animationPlayer(forKey: "recipe.0.y")!.animation)
check(oneShot.repeatCount == 0 && !oneShot.isRemovedOnCompletion && oneShot.fillMode == .forwards, "one-shot retains last pose")
check(model.clone().childNode(withName: "accessory:saw", recursively: true) != nil, "prepared clone retains target names")
print("PASS: native SceneKit motion, easing, target resolution, outlines and one-shot retention")
let hierarchyRecipe = decode(hierarchy)!
let hierarchyModel = PatchgramRedoScene.makeNode(recipe: hierarchyRecipe)!
let pivot = hierarchyModel.childNode(withName: "accessory:pivot", recursively: true)!
let child = hierarchyModel.childNode(withName: "accessory:child", recursively: true)!
check(child.parent === pivot, "forward parent links to group")
let world = child.convertPosition(SCNVector3Zero, to: hierarchyModel)
check(abs(world.x - 2) < 0.00001 && abs(world.y - 1) < 0.00001, "child local transform composes with parent rotation and translation")
check(pivot.geometry!.sources.isEmpty && pivot.geometry!.elements.isEmpty, "group has no renderable geometry")
PatchgramRedoScene.installAnimation(hierarchyRecipe.animations!, on: hierarchyModel)
check(pivot.animationPlayer(forKey: "recipe.0.z") != nil, "transform-only group accepts authored track")
check(child.childNodes.count == 1, "nested child retains its outline")
print("PASS: accessory hierarchy, group tracks and composed transforms")
let envelopeRecipe = decode(hierarchy)!
let envelopeRoot = PatchgramRedoScene.makeNode(recipe: envelopeRecipe)!
let oldPivot = envelopeRoot.childNode(withName: "accessory:pivot", recursively: true)!.eulerAngles
let envelope = PatchgramRedoScene.animationBounds(envelopeRecipe.animations!, on: envelopeRoot)
check(envelope.max.x >= 3 && envelope.min.x <= 1 && envelope.max.y >= 1 && envelope.min.y <= -1, "hierarchy envelope includes rotating child around group pivot")
check(envelopeRoot.position.x == 0 && envelopeRoot.animationKeys.isEmpty, "bounds do not mutate root transform or animation")
let unchangedPivot = envelopeRoot.childNode(withName: "accessory:pivot", recursively: true)!
check(unchangedPivot.eulerAngles.z == oldPivot.z && unchangedPivot.animationKeys.isEmpty, "bounds preserve descendant rest transforms")
var rootMotion = envelopeRecipe.animations!
rootMotion.tracks = [.init(target: "model", property: .position, keyframes: [.init(time: 0, value: [100, 0, 0]), .init(time: 2, value: [-100, 0, 0])])]
let staticBounds = envelopeRoot.boundingBox
let rootBounds = PatchgramRedoScene.animationBounds(rootMotion, on: envelopeRoot)
check(rootBounds.max.x >= staticBounds.max.x + 100 && rootBounds.min.x <= staticBounds.min.x - 100, "root translations contribute to envelope")
print("PASS: sampled hierarchy envelope, initial pose and root motion")
let poseBox = SCNNode(geometry: SCNBox(width: 1, height: 1, length: 1, chamferRadius: 0))
var initialPose = rootMotion
initialPose.tracks[0].keyframes = [.init(time: 0, value: [100, 0, 0]), .init(time: 2, value: [100, 0, 0])]
let poseBounds = PatchgramRedoScene.animationBounds(initialPose, on: poseBox)
check(poseBounds.min.x >= 99.5 && poseBounds.max.x >= 100.5, "envelope frames authored first pose rather than unused rest pose")
initialPose.tracks[0].keyframes = [.init(time: 0, value: [0, 0, 0]), .init(time: 0.019, value: [100, 0, 0]), .init(time: 2, value: [0, 0, 0])]
let spikeBounds = PatchgramRedoScene.animationBounds(initialPose, on: poseBox)
check(spikeBounds.max.x >= 100.5, "envelope includes authored keys between uniform samples")

var posterMotion = nativeRecipe.animations!
posterMotion.tracks[0].keyframes[0].value = [0, 45, 0]
let posterSource = PatchgramRedoScene.makeNode(recipe: nativeRecipe)!
posterSource.position = SCNVector3(-1, -2, -3)
let poster = PatchgramRedoScene.initialPose(posterMotion, of: posterSource)
let posterAccessory = poster.childNode(withName: "accessory:saw", recursively: true)!
check(abs(Double(posterAccessory.eulerAngles.y) - .pi / 4) < 0.000001, "poster applies authored first rotation")
check(posterSource.childNode(withName: "accessory:saw", recursively: true)!.eulerAngles.y == 0, "poster leaves cached rest pose unchanged")
check(poster.position.x == -1 && poster.animationKeys.isEmpty, "poster preserves centering and adds no running animations")
print("PASS: deferred poster matches first animation pose without mutating cache")
