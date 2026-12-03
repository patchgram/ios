import Foundation
import AppKit
import SceneKit
import Metal

// Exports every recipe in Recipes.swift to <out>/recipes/redo-<N>.json (what the backend serves)
// and renders it from four angles to <out>/models with the client's own scene code.
// Usage: render.sh recipes <out> [comma-separated model numbers]
let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: "\(out)/recipes", withIntermediateDirectories: true)
try? FileManager.default.createDirectory(atPath: "\(out)/models", withIntermediateDirectories: true)
let only = CommandLine.arguments.count > 2 ? Set(CommandLine.arguments[2].split(separator: ",").compactMap { Int($0) }) : nil
let device = MTLCreateSystemDefaultDevice()!
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys]

func save(_ image: NSImage, _ path: String) {
    let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
    try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

for (number, make) in allRecipes where only == nil || only!.contains(number) {
    let recipe = make()
    let data = try! encoder.encode(recipe)
    try! data.write(to: URL(fileURLWithPath: "\(out)/recipes/redo-\(number).json"))
    guard let decoded = PatchgramRedoScene.decode(data), let model = PatchgramRedoScene.makeNode(recipe: decoded) else { print("decode failed", number); continue }
    let scene = SCNScene()
    scene.background.contents = NSColor(calibratedRed: 0.14, green: 0.145, blue: 0.15, alpha: 1)
    PatchgramRedoScene.configureLighting(scene)
    let rig = SCNNode(); scene.rootNode.addChildNode(rig)
    let base = PatchgramRedoBuiltinModel.node!.boundingBox
    model.position = SCNVector3(-(base.min.x + base.max.x) * 0.5, -(base.min.y + base.max.y) * 0.5, -(base.min.z + base.max.z) * 0.5)
    rig.addChildNode(model)
    let camera = SCNNode(); camera.camera = SCNCamera(); camera.camera!.usesOrthographicProjection = true
    PatchgramRedoScene.configureCamera(camera.camera!)
    camera.camera!.orthographicScale = 5.0; camera.camera!.zNear = 0.01; camera.camera!.zFar = 100
    camera.position = SCNVector3(0, 0, 15); scene.rootNode.addChildNode(camera)
    let renderer = SCNRenderer(device: device, options: nil); renderer.scene = scene; renderer.pointOfView = camera
    for (i, yaw) in [0.35, -0.25, 0.95, -1.1].enumerated() {
        SCNTransaction.begin(); SCNTransaction.disableActions = true
        rig.eulerAngles = SCNVector3(0, CGFloat(yaw), 0)
        SCNTransaction.commit(); SCNTransaction.flush()
        let image = renderer.snapshot(atTime: 1.3 + Double(i) * 0.4, with: CGSize(width: 512, height: 512), antialiasingMode: .multisampling4X)
        save(image, "\(out)/models/redo-\(number)_\(i).png")
    }
    print(number, decoded.title ?? "", "json bytes", data.count)
}
