import Foundation
import AppKit
import SceneKit
import Metal

// Renders each model's idle loop (the production turn curve, bob, breathing and head motion)
// plus one slow full turn, as a PNG sequence per model under <out>/<name>/.
// Usage: render.sh video <out> <recipes dir> [size] [seconds]
let out = CommandLine.arguments[1]
let recipesDir = CommandLine.arguments[2]
let size = Int(CommandLine.arguments[3]) ?? 360
let seconds = Double(CommandLine.arguments[4]) ?? 8.0
// "card": one seamless idle loop over the gift backdrop (the admin panel's preview), no extra turn.
let card = CommandLine.arguments.count > 5 && CommandLine.arguments[5] == "card"
let fps = card ? 25.0 : 30.0

/// The "Black" backdrop as the app draws it behind a gift: a radial gradient from the inner to the
/// outer colour and rings of the pattern symbol fading outwards (PeerInfoCoverComponent's layout:
/// five rows of six, alternate rows rotated half a step, scale 0.7–1.0).
func backdropImage(size: Int) -> CGImage {
    let s = CGFloat(size)
    let space = CGColorSpaceCreateDeviceRGB()
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let center = CGPoint(x: s * 0.5, y: s * 0.52)
    let gradient = CGGradient(colorsSpace: space, colors: [CGColor(red: 0x36 / 255.0, green: 0x37 / 255.0, blue: 0x38 / 255.0, alpha: 1), CGColor(red: 0x0e / 255.0, green: 0x0f / 255.0, blue: 0x0f / 255.0, alpha: 1)] as CFArray, locations: [0, 1])!
    context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: s * 0.62, options: [.drawsAfterEndLocation])
    let unit = s / 300.0
    let baseDistance = s * 0.21 + 22.0 * unit
    let symbol = NSImage(systemSymbolName: "gamecontroller.fill", accessibilityDescription: nil)!
    var seed: UInt64 = 123
    for row in 0 ..< 5 {
        for i in 0 ..< 6 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let scale = 0.7 + 0.3 * CGFloat(seed >> 40) / CGFloat(1 << 24)
            var angle = -CGFloat.pi * 0.5 + CGFloat(i) * CGFloat.pi * 2.0 / 6.0
            if row % 2 != 0 {
                angle += CGFloat.pi / 6.0
            }
            let distance = baseDistance + CGFloat(row) * 28.0 * unit
            let item = floor(26.0 * unit * scale)
            let position = CGPoint(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance)
            let alpha = 0.5 * max(0.0, 1.0 - distance / (s * 0.75))
            let configured = symbol.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: item, weight: .regular))!
            var rect = NSRect(x: 0, y: 0, width: item, height: item)
            guard let cg = configured.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { continue }
            let frame = CGRect(x: position.x - item / 2, y: position.y - item / 2, width: item, height: item * CGFloat(cg.height) / CGFloat(max(1, cg.width)))
            context.saveGState()
            context.clip(to: frame, mask: cg)
            context.setFillColor(CGColor(red: 0x6c / 255.0, green: 0x68 / 255.0, blue: 0x68 / 255.0, alpha: alpha))
            context.fill(frame)
            context.restoreGState()
        }
    }
    return context.makeImage()!
}
let device = MTLCreateSystemDefaultDevice()!
let motion = PatchgramRedoBuiltinModel.motion!
let base = PatchgramRedoBuiltinModel.node!.boundingBox

func yawAt(_ t: Double) -> Double {
    let local = t.truncatingRemainder(dividingBy: motion.duration) / motion.duration
    let keys = motion.keyTimes
    var i = 0
    while i < keys.count - 2 && keys[i + 1] < local { i += 1 }
    let f = (local - keys[i]) / max(1e-9, keys[i + 1] - keys[i])
    return motion.yawRadians[i] + (motion.yawRadians[i + 1] - motion.yawRadians[i]) * min(1, max(0, f)) + motion.presentationYawOffsetRadians
}

var jobs: [(String, SCNNode, Bool)] = [("builtin", PatchgramRedoBuiltinModel.node!.clone(), false)]
// The model is rendered over a clear background and composited onto the backdrop afterwards, so
// the camera's colour grading does not shift the backdrop's exact colours.
if card {
    let bitmap = NSBitmapImageRep(cgImage: backdropImage(size: size))
    try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/backdrop.png"))
}
let recipeNumbers = (1 ... 999).filter { FileManager.default.fileExists(atPath: "\(recipesDir)/redo-\($0).json") }
for n in recipeNumbers {
    let data = try! Data(contentsOf: URL(fileURLWithPath: "\(recipesDir)/redo-\(n).json"))
    jobs.append(("redo-\(n)", PatchgramRedoScene.makeNode(recipe: PatchgramRedoScene.decode(data)!)!, true))
}
for (name, model, isRecipe) in jobs {
    let scene = SCNScene()
    scene.background.contents = card ? NSColor.clear : NSColor(calibratedRed: 0.13, green: 0.135, blue: 0.14, alpha: 1)
    if isRecipe { PatchgramRedoScene.configureLighting(scene) } else { PatchgramRedoBuiltinModel.configureLighting(scene) }
    let rig = SCNNode(); let body = SCNNode(); rig.addChildNode(body); scene.rootNode.addChildNode(rig)
    model.position = SCNVector3(-(base.min.x + base.max.x) * 0.5, -(base.min.y + base.max.y) * 0.5, -(base.min.z + base.max.z) * 0.5)
    body.addChildNode(model)
    let head = model.childNode(withName: "head", recursively: false)
    let camera = SCNNode(); camera.camera = SCNCamera(); camera.camera!.usesOrthographicProjection = true
    if isRecipe { PatchgramRedoScene.configureCamera(camera.camera!) } else { camera.camera!.wantsHDR = true; camera.camera!.wantsExposureAdaptation = false }
    camera.camera!.orthographicScale = card ? 6.7 : 5.6; camera.camera!.zNear = 0.01; camera.camera!.zFar = 100
    camera.position = SCNVector3(0, 0, 15); scene.rootNode.addChildNode(camera)
    let renderer = SCNRenderer(device: device, options: nil); renderer.scene = scene; renderer.pointOfView = camera
    let dir = "\(out)/\(name)"; try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let frames = card ? Int((motion.duration * fps).rounded()) : Int(seconds * fps)
    let height = Double(base.max.y - base.min.y)
    for f in 0..<frames {
        let t = Double(f) / fps
        let spinPhase = t / seconds
        let spin = !card && spinPhase > 0.45 && spinPhase < 0.95 ? (1 - cos((spinPhase - 0.45) / 0.5 * .pi)) * .pi : 0
        let breath = sin(2 * .pi * t / (motion.duration / 2))
        SCNTransaction.begin(); SCNTransaction.disableActions = true
        rig.eulerAngles = SCNVector3(0, CGFloat(yawAt(t) + spin), 0)
        body.position = SCNVector3(0, CGFloat(height * 0.01 * breath), 0)
        body.scale = SCNVector3(1 - 0.006 * breath, 1 + 0.012 * breath, 1)
        // A card is one loop of the turn, so its head tilt repeats with the turn to stay seamless.
        let tiltPeriod = card ? motion.duration : motion.duration * 1.5
        head?.eulerAngles = SCNVector3(CGFloat(0.035 * sin(2 * .pi * t / motion.duration + 1.3)), 0, CGFloat(0.045 * sin(2 * .pi * t / tiltPeriod)))
        SCNTransaction.commit(); SCNTransaction.flush()
        let image = renderer.snapshot(atTime: t, with: CGSize(width: size, height: size), antialiasingMode: .multisampling4X)
        let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: String(format: "%@/%04d.png", dir, f)))
    }
    print(name, "done")
}
