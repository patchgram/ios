import Foundation
import AppKit
import SceneKit
import Metal

// Renders the built-in Redo from four angles to <out>/builtin_N.png and the poster the view shows
// until its first frame to <out>/RedoPreview.png (copy it into Resources/Redo3D).
// Usage: render.sh preview <out>

func render(_ scene: SCNScene, camera: SCNNode, size: Int, time: Double, to path: String) {
    let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
    renderer.scene = scene
    renderer.pointOfView = camera
    let image = renderer.snapshot(atTime: time, with: CGSize(width: size, height: size), antialiasingMode: .multisampling4X)
    let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
    try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

let args = CommandLine.arguments
let out = args[1]
guard let model = PatchgramRedoBuiltinModel.node?.clone() else { fatalError("no model") }
let scene = SCNScene()
scene.background.contents = NSColor(calibratedRed: 0.17, green: 0.175, blue: 0.18, alpha: 1)
let rig = SCNNode()
let bounds = model.boundingBox
model.position = SCNVector3(-(bounds.min.x + bounds.max.x) * 0.5, -(bounds.min.y + bounds.max.y) * 0.5, -(bounds.min.z + bounds.max.z) * 0.5)
rig.addChildNode(model)
scene.rootNode.addChildNode(rig)
PatchgramRedoBuiltinModel.configureLighting(scene)
let camera = SCNNode()
camera.camera = SCNCamera()
camera.camera!.usesOrthographicProjection = true
camera.camera!.wantsHDR = true
camera.camera!.wantsExposureAdaptation = false
camera.camera!.exposureOffset = PatchgramRedoBuiltinModel.info!.lighting.exposure
camera.camera!.orthographicScale = Double(PatchgramRedoBuiltinModel.info!.radius) / 0.9
camera.camera!.zNear = 0.01
camera.camera!.zFar = 100
camera.position = SCNVector3(0, 0, 15)
scene.rootNode.addChildNode(camera)
let base = PatchgramRedoBuiltinModel.motion!.yawRadians[0] + PatchgramRedoBuiltinModel.motion!.presentationYawOffsetRadians
for (i, yaw) in [0.0, -0.35, -0.7, 0.6].enumerated() {
    SCNTransaction.begin(); SCNTransaction.disableActions = true
    rig.eulerAngles = SCNVector3(0, CGFloat(base + yaw), 0)
    SCNTransaction.commit(); SCNTransaction.flush()
    render(scene, camera: camera, size: 512, time: 0.5, to: "\(out)/builtin_\(i).png")
}
print("ok")

// Poster: the production framing (radius / 0.9) at the loop's first pose, transparent.
scene.background.contents = NSColor.clear
SCNTransaction.begin(); SCNTransaction.disableActions = true
rig.eulerAngles = SCNVector3(0, CGFloat(base), 0)
SCNTransaction.commit(); SCNTransaction.flush()
camera.camera!.orthographicScale = Double(PatchgramRedoBuiltinModel.info!.radius) / 0.9
render(scene, camera: camera, size: 256, time: 0.0, to: "\(out)/RedoPreview.png")
