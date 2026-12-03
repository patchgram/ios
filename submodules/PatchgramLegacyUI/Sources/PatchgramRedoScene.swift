import Foundation
import CoreGraphics
import CoreText
import SceneKit
import simd
#if os(iOS)
import UIKit
#else
import AppKit
#endif

#if os(iOS)
typealias PatchgramRedoPath = UIBezierPath
#else
typealias PatchgramRedoPath = NSBezierPath
#endif

enum PatchgramRedoScene {
    static let maximumAccessories = 160
    static let maximumPathPoints = 400

    /// A soft studio: a dark floor-to-sky gradient with two large softboxes and a rim strip, so
    /// gloss and metal have something to reflect. Generated, not bundled.
    static let environment: CGImage? = {
        let width = 256, height = 128
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else {
            return nil
        }
        func box(_ u: Double, _ v: Double, _ cu: Double, _ cv: Double, _ w: Double, _ h: Double) -> Double {
            let du = min(abs(u - cu), 1.0 - abs(u - cu)) / w
            let dv = abs(v - cv) / h
            return exp(-pow(du, 6.0) - pow(dv, 6.0))
        }
        for y in 0 ..< height {
            for x in 0 ..< width {
                let u = Double(x) / Double(width), v = Double(y) / Double(height)
                // CGContext rows run bottom-up; v = 0 is the bottom of the sphere here.
                // Mostly dark, so gloss reads as crisp highlights over deep colour.
                let sky = 0.015 + 0.1 * pow(v, 2.0)
                let key = 1.0 * box(u, v, 0.62, 0.68, 0.09, 0.15)
                let fill = 0.3 * box(u, v, 0.3, 0.62, 0.1, 0.18)
                let rim = 0.85 * box(u, v, 0.05, 0.55, 0.03, 0.3)
                let value = min(1.0, sky + key + fill + rim)
                let offset = (y * width + x) * 4
                data[offset] = UInt8(value * 255.0)
                data[offset + 1] = UInt8(min(1.0, value * 1.02) * 255.0)
                data[offset + 2] = UInt8(min(1.0, value * 1.06) * 255.0)
                data[offset + 3] = 255
            }
        }
        return context.makeImage()
    }()

    /// Grading for recipe models: deeper shadows and richer colour than SceneKit's neutral
    /// tone mapping, matching the punch of the drawn stickers.
    static func configureCamera(_ camera: SCNCamera) {
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.exposureOffset = 0.15
        camera.contrast = 0.35
        camera.saturation = 1.25
    }

    /// Lights for recipe models: the studio environment, a warm key from the upper left and a
    /// cool fill from the right, fixed in world space as the model turns.
    static func configureLighting(_ scene: SCNScene) {
        scene.lightingEnvironment.contents = self.environment
        scene.lightingEnvironment.intensity = 1.25
        for (direction, intensity, color) in [
            (SIMD3<Float>(-0.55, 0.7, 0.45), 3000.0, [1.0, 0.97, 0.92]),
            (SIMD3<Float>(0.7, 0.25, 0.35), 450.0, [0.8, 0.88, 1.0]),
            (SIMD3<Float>(0.1, 0.4, -0.9), 2200.0, [0.9, 0.95, 1.0])
        ] as [(SIMD3<Float>, Double, [Double])] {
            let node = SCNNode()
            let light = SCNLight()
            light.type = .directional
            light.intensity = CGFloat(intensity)
            light.color = patchgramRedoColor(color)
            light.castsShadow = false
            node.light = light
            node.simdOrientation = simd_quatf(from: SIMD3<Float>(0.0, 0.0, 1.0), to: simd_normalize(direction))
            scene.rootNode.addChildNode(node)
        }
    }

    static func decode(_ data: Data) -> PatchgramRedoRecipe? {
        guard data.count <= 256 * 1024, let recipe = try? JSONDecoder().decode(PatchgramRedoRecipe.self, from: data),
              recipe.isValid else {
            return nil
        }
        return recipe
    }

    /// The recipe's model: base parts in place, with a "head" group, like the built-in node.
    static func makeNode(recipe: PatchgramRedoRecipe) -> SCNNode? {
        guard recipe.isValid, let base = PatchgramRedoBuiltinModel.parts else {
            return nil
        }
        let outlineColor = patchgramRedoColor(srgbToLinear(recipe.outlineColor ?? [0.02, 0.02, 0.03]))
        let outline = PatchgramRedoOutline.material(color: outlineColor)
        // Accessories are often thinner than the base hull's lift towards the camera; lifted, their
        // own hull would cover them. They get a thinner line drawn only around their silhouette.
        let accessoryOutline = PatchgramRedoOutline.material(color: outlineColor, width: 0.035, minimumPixels: 1.0, lift: 0.0)
        var materials: [String: SCNMaterial] = [:]
        for (name, settings) in recipe.materials {
            materials[name] = self.material(settings)
        }
        let fallback = self.material(PatchgramRedoRecipe.Material(color: [0.08, 0.08, 0.09]))

        let root = SCNNode()
        root.name = "model"
        let head = SCNNode()
        head.name = "head"
        head.simdPivot = simd_float4x4(translationVector: base.headPivot)
        head.simdPosition = base.headPivot
        root.addChildNode(head)

        for part in base.parts {
            // Unmapped parts fall back by role: face, hood, nose, arms, feet, then body.
            let role: String
            switch part.name {
            case "Head":
                role = "face"
            case "Hood":
                role = "hood"
            case "Nose.001":
                role = "nose"
            case "Arms.002", "Arms.003":
                role = "arms"
            case "Cube", "Cube.002":
                role = "feet"
            default:
                role = "body"
            }
            let materialName = recipe.parts[part.name] ?? role
            if materialName == "hidden" {
                continue
            }
            let geometry = part.makeGeometry()
            geometry.materials = [materials[materialName] ?? materials["body"] ?? fallback]
            let node = SCNNode(geometry: geometry)
            let group = SCNNode()
            group.name = "part:" + part.name
            group.addChildNode(node)
            let parent = PatchgramRedoBuiltinModel.headParts.contains(part.name) ? head : root
            parent.addChildNode(group)
            if part.isClosed {
                let hullGeometry = part.makeGeometry()
                hullGeometry.materials = [outline]
                group.addChildNode(SCNNode(geometry: hullGeometry))
            }
        }

        var accessoryNodes: [String: SCNNode] = [:]
        var pendingAccessories: [(PatchgramRedoRecipe.Accessory, SCNNode)] = []
        for accessory in (recipe.accessories ?? []).prefix(self.maximumAccessories) {
            guard let (geometry, closed) = self.geometry(accessory) else {
                continue
            }
            geometry.materials = [materials[accessory.material] ?? fallback]
            let node = SCNNode(geometry: geometry)
            node.name = accessory.id.map { "accessory:" + $0 } ?? "accessory"
            if let position = accessory.position, position.count == 3 {
                node.simdPosition = SIMD3(position[0], position[1], position[2])
            }
            if let rotation = accessory.rotation, rotation.count == 3 {
                node.simdEulerAngles = SIMD3(rotation[0], rotation[1], rotation[2]) * (.pi / 180.0)
            }
            if let scale = accessory.scale, scale.count == 3 {
                node.simdScale = SIMD3(scale[0], scale[1], scale[2])
            }
            if closed && accessory.outline != false, let hullGeometry = geometry.copy() as? SCNGeometry {
                hullGeometry.materials = [accessoryOutline]
                node.addChildNode(SCNNode(geometry: hullGeometry))
            }
            if let id = accessory.id {
                accessoryNodes[id] = node
            }
            pendingAccessories.append((accessory, node))
        }
        for (accessory, node) in pendingAccessories {
            if let attach = accessory.attach, attach.hasPrefix("accessory:") {
                guard let parent = accessoryNodes[String(attach.dropFirst("accessory:".count))] else {
                    return nil
                }
                parent.addChildNode(node)
                continue
            }
            // The head group's pivot and position cancel at rest, so head accessories are placed
            // in model space like the rest and follow the head when it moves.
            (accessory.attach == "head" ? head : root).addChildNode(node)
        }
        // Reject unknown/hidden mesh parts and accessories whose geometry could not be built.
        // Every accepted track must resolve to a real node, rather than silently disappearing.
        if let animation = recipe.animations {
            for track in animation.tracks {
                guard track.target == "model" || root.childNode(withName: track.target, recursively: true) != nil else {
                    return nil
                }
            }
        }
        return root
    }

    /// Sample the authored pose envelope without mutating the cached rest model. This bounded
    /// estimate includes all authored keys plus 33 uniform times; it is not a swept-volume proof.
    /// The wrapper makes transforms on the model root contribute to the returned model-space box.
    static func animationBounds(_ animation: PatchgramRedoAnimation, on root: SCNNode) -> (min: SCNVector3, max: SCNVector3) {
        let model = root.clone()
        let container = SCNNode()
        container.addChildNode(model)
        let tracks: [(PatchgramRedoAnimation.Track, SCNNode, [Double])] = animation.tracks.compactMap { track in
            guard let node = track.target == "model" ? model : model.childNode(withName: track.target, recursively: true) else { return nil }
            let rest: SCNVector3
            switch track.property {
            case .position: rest = node.position
            case .rotation: rest = node.eulerAngles
            case .scale: rest = node.scale
            }
            return (track, node, [Double(rest.x), Double(rest.y), Double(rest.z)])
        }
        var times = Set((0 ... 32).map { animation.duration * Double($0) / 32 })
        for track in animation.tracks {
            for key in track.keyframes { times.insert(max(0, min(animation.duration, key.time))) }
        }
        var minimum = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var maximum = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        for time in times.sorted() {
            for (track, node, rest) in tracks {
                let value = track.transformedValue(track.value(at: time), rest: rest)
                let vector = SCNVector3(Float(value[0]), Float(value[1]), Float(value[2]))
                switch track.property {
                case .position: node.position = vector
                case .rotation: node.eulerAngles = vector
                case .scale: node.scale = vector
                }
            }
            let bounds = container.boundingBox
            minimum = simd_min(minimum, SIMD3(Float(bounds.min.x), Float(bounds.min.y), Float(bounds.min.z)))
            maximum = simd_max(maximum, SIMD3(Float(bounds.max.x), Float(bounds.max.y), Float(bounds.max.z)))
        }
        SCNTransaction.commit()
        return (SCNVector3(minimum.x, minimum.y, minimum.z), SCNVector3(maximum.x, maximum.y, maximum.z))
    }

    /// A poster clone in the same first pose that playback presents. Preserve the cached rest node.
    static func initialPose(_ animation: PatchgramRedoAnimation, of root: SCNNode) -> SCNNode {
        let model = root.clone()
        for track in animation.tracks {
            guard let node = track.target == "model" ? model : model.childNode(withName: track.target, recursively: true),
                  let key = track.keyframes.first else { continue }
            let rest: SCNVector3
            switch track.property {
            case .position: rest = node.position
            case .rotation: rest = node.eulerAngles
            case .scale: rest = node.scale
            }
            let value = track.transformedValue(key.value, rest: [Double(rest.x), Double(rest.y), Double(rest.z)])
            let vector = SCNVector3(Float(value[0]), Float(value[1]), Float(value[2]))
            switch track.property {
            case .position: node.position = vector
            case .rotation: node.eulerAngles = vector
            case .scale: node.scale = vector
            }
        }
        return model
    }

    /// Install once on a fresh clone. Keeping these below the interaction rig lets a drag change
    /// the viewing angle without interrupting (or restarting) an authored performance.
    static func installAnimation(_ animation: PatchgramRedoAnimation, on root: SCNNode) {
        for (index, track) in animation.tracks.enumerated() {
            guard let node = track.target == "model" ? root : root.childNode(withName: track.target, recursively: true) else {
                continue
            }
            let rest: SCNVector3
            let keyPath: String
            switch track.property {
            case .position: rest = node.position; keyPath = "position"
            case .rotation: rest = node.eulerAngles; keyPath = "eulerAngles"
            case .scale: rest = node.scale; keyPath = "scale"
            }
            let restValues = [Double(rest.x), Double(rest.y), Double(rest.z)]
            let values = track.keyframes.map { track.transformedValue($0.value, rest: restValues) }
            for (axis, component) in ["x", "y", "z"].enumerated() {
                let motion = CAKeyframeAnimation(keyPath: keyPath + "." + component)
                motion.values = values.map { NSNumber(value: $0[axis]) }
                motion.keyTimes = track.keyframes.enumerated().map { offset, key in
                    // Normalize tolerated endpoint rounding to exact Core Animation endpoints.
                    NSNumber(value: offset == 0 ? 0 : (offset == track.keyframes.count - 1 ? 1 : key.time / animation.duration))
                }
                motion.timingFunctions = track.keyframes.dropLast().map { key in
                    if let curve = key.curve {
                        return CAMediaTimingFunction(controlPoints: Float(curve[0]), Float(curve[1]), Float(curve[2]), Float(curve[3]))
                    }
                    return CAMediaTimingFunction(name: .linear)
                }
                motion.duration = animation.duration
                motion.calculationMode = .linear
                motion.repeatCount = animation.loops ? .infinity : 0
                motion.fillMode = .forwards
                motion.isRemovedOnCompletion = false
                node.addAnimation(motion, forKey: "recipe.\(index).\(component)")
            }
        }
    }

    // MARK: Materials

    static func srgbToLinear(_ components: [Double]) -> [Double] {
        return components.prefix(3).map { value in
            let c = max(0.0, min(1.0, value))
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
    }

    private static func vector(_ components: [Double]?, _ fallback: [Double]) -> String {
        let values = srgbToLinear(components ?? fallback)
        return "float3(\(Float(values[0])), \(Float(values[1])), \(Float(values[2])))"
    }

    /// Stylised vinyl: physically based diffuse and specular from the scene's lights and
    /// environment, a coloured rim on the silhouette, and an optional animated effect evaluated in
    /// the part's own coordinates (so it sticks to the surface as the model turns).
    static func material(_ settings: PatchgramRedoRecipe.Material) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = patchgramRedoColor(srgbToLinear(settings.color))
        material.roughness.contents = NSNumber(value: settings.roughness ?? 0.3)
        material.metalness.contents = NSNumber(value: settings.metalness ?? 0.0)
        material.clearCoat.contents = NSNumber(value: settings.clearcoat ?? 0.35)
        material.clearCoatRoughness.contents = NSNumber(value: 0.12)
        material.emission.contents = patchgramRedoColor(srgbToLinear(settings.emission ?? [0.0, 0.0, 0.0]))
        material.isDoubleSided = false
        material.cullMode = .back
        if let opacity = settings.opacity, opacity < 1.0 {
            material.transparency = CGFloat(max(0.05, opacity))
            material.transparencyMode = .singleLayer
            material.writesToDepthBuffer = false
        }

        let rim = vector(settings.rim, [0.55, 0.6, 0.7])
        let rimStrength = Float(settings.rimStrength ?? 0.35)
        let effectColor = vector(settings.effectColor, [0.2, 1.0, 0.45])
        let scale = Float(settings.effectScale ?? 1.0)
        var effect = ""
        switch settings.effect {
        case "codeRain":
            // Columns of glyphs falling around the model's vertical axis, each column with its own
            // speed; a glyph is a random 3x5 bit pattern that changes now and then.
            effect = """
            {
            float redoAngle = atan2(redoP.x + 0.2, redoP.z + 0.3);
            float redoCols = 22.0 * \(scale);
            float redoColumn = floor(redoAngle / 6.2831853 * redoCols * 3.0);
            float redoRows = 5.5 * \(scale);
            float redoRow = floor(redoP.y * redoRows);
            float2 redoCell = float2(fract(redoAngle / 6.2831853 * redoCols * 3.0), fract(redoP.y * redoRows));
            float redoSpeed = 0.45 + fract(sin(redoColumn * 12.9898) * 43758.5453) * 0.9;
            float redoHead = fract(scn_frame.time * redoSpeed * 0.25 + fract(sin(redoColumn * 78.233) * 9631.17)) * 1.4;
            float redoPos = 1.0 - (redoP.y + 0.5) / 8.0;
            float redoTrail = redoHead - redoPos;
            float redoBright = (redoTrail > 0.0 && redoTrail < 0.55) ? (1.0 - redoTrail / 0.55) : 0.0;
            float redoGlyphSeed = redoColumn * 31.7 + redoRow * 7.3 + floor(scn_frame.time * (1.5 + fract(redoColumn * 0.37) * 3.0));
            int2 redoBit = int2(clamp(redoCell * float2(3.0, 5.0), float2(0.0), float2(2.0, 4.0)));
            float redoBits = fract(sin(redoGlyphSeed) * 43758.5453) * 32768.0;
            float redoOn = fmod(floor(redoBits / exp2(float(redoBit.y * 3 + redoBit.x))), 2.0);
            float redoGap = step(0.12, redoCell.x) * step(redoCell.x, 0.88) * step(0.08, redoCell.y) * step(redoCell.y, 0.92);
            float redoGlyph = redoOn * redoGap;
            float3 redoGreen = \(effectColor);
            float redoLead = (redoTrail > 0.0 && redoTrail < 0.06) ? 1.0 : 0.0;
            _surface.emission.rgb += redoGreen * redoGlyph * (0.12 + 1.6 * redoBright) + float3(0.6, 1.0, 0.7) * redoGlyph * redoLead * 1.4;
            }
            """
        case "stripes":
            // Horizontal bands: the effect colour alternates with the base colour.
            effect = """
            {
            float redoBand = fract(redoP.y * 2.2 * \(scale));
            if (redoBand < 0.5) { _surface.diffuse.rgb = \(effectColor); }
            }
            """
        case "pinstripe":
            effect = """
            {
            float redoLine = abs(fract((redoP.x + redoP.z * 0.35) * 3.4 * \(scale)) - 0.5);
            _surface.diffuse.rgb = mix(\(effectColor), _surface.diffuse.rgb, smoothstep(0.035, 0.07, redoLine));
            }
            """
        case "scales":
            // Overlapping scallops with a lighter edge, like a lion-dance costume.
            effect = """
            {
            float2 redoUV = float2(atan2(redoP.x + 0.2, redoP.z + 0.3) * 2.6, redoP.y * 2.4) * \(scale);
            float redoRowIndex = floor(redoUV.y);
            redoUV.x += fmod(redoRowIndex, 2.0) * 0.5;
            float2 redoLocal = fract(redoUV) - float2(0.5, 0.0);
            float redoArc = length(redoLocal * float2(1.0, 1.4));
            float redoEdge = smoothstep(0.42, 0.47, redoArc) * (1.0 - smoothstep(0.5, 0.56, redoArc));
            _surface.diffuse.rgb = mix(_surface.diffuse.rgb, \(effectColor), redoEdge);
            _surface.metalness = max(_surface.metalness, redoEdge * 0.8);
            }
            """
        case "police":
            // Red and blue lights sweeping the silhouette from either side.
            effect = """
            {
            float3 redoNV = normalize(_surface.normal);
            float redoFlash = step(0.5, fract(scn_frame.time * 1.6));
            float redoSide = smoothstep(-0.2, 0.6, -redoNV.x) * (0.55 + 0.45 * redoFlash);
            float redoOther = smoothstep(-0.2, 0.6, redoNV.x) * (0.55 + 0.45 * (1.0 - redoFlash));
            float redoGraze = pow(1.0 - max(dot(redoNV, normalize(_surface.view)), 0.0), 1.6);
            _surface.emission.rgb += (float3(1.0, 0.05, 0.08) * redoSide + float3(0.05, 0.25, 1.0) * redoOther) * redoGraze * 1.3;
            }
            """
        case "glow":
            effect = """
            {
            float redoPulse = 0.75 + 0.25 * sin(scn_frame.time * 2.4);
            _surface.emission.rgb += \(effectColor) * redoPulse;
            }
            """
        default:
            break
        }

        material.shaderModifiers = [.surface: """
        #pragma body
        float3 redoP = (scn_node.inverseModelViewTransform * float4(_surface.position, 1.0)).xyz;
        float redoFacing = 1.0 - max(dot(normalize(_surface.normal), normalize(_surface.view)), 0.0);
        _surface.emission.rgb += \(rim) * pow(redoFacing, 2.6) * \(rimStrength);
        \(effect)
        """]
        return material
    }

    // MARK: Shapes

    private static func floats(_ values: [Float]?, count: Int) -> [Float]? {
        guard let values, values.count == count, values.allSatisfy({ $0.isFinite && abs($0) < 1000.0 }) else {
            return nil
        }
        return values
    }

    /// The accessory's geometry and whether it is closed (so it can carry an outline hull).
    static func geometry(_ accessory: PatchgramRedoRecipe.Accessory) -> (SCNGeometry, Bool)? {
        func positive(_ value: Float?, _ fallback: Float) -> CGFloat {
            guard let value, value.isFinite, value > 0.0, value < 100.0 else {
                return CGFloat(fallback)
            }
            return CGFloat(value)
        }
        switch accessory.shape {
        case "group":
            return (SCNGeometry(), false)
        case "sphere":
            let sphere = SCNSphere(radius: positive(accessory.radius, 0.3))
            sphere.segmentCount = 36
            return (sphere, true)
        case "box":
            let size = floats(accessory.size, count: 3) ?? [0.5, 0.5, 0.5]
            let box = SCNBox(width: positive(size[0], 0.5), height: positive(size[1], 0.5), length: positive(size[2], 0.5), chamferRadius: CGFloat(max(0.0, min(accessory.chamfer ?? 0.0, min(size[0], size[1], size[2]) * 0.5))))
            box.chamferSegmentCount = 6
            return (box, true)
        case "cylinder":
            let cylinder = SCNCylinder(radius: positive(accessory.radius, 0.3), height: positive(accessory.height, 0.5))
            cylinder.radialSegmentCount = 40
            return (cylinder, true)
        case "cone":
            let cone = SCNCone(topRadius: CGFloat(max(0.0, accessory.topRadius ?? 0.0)), bottomRadius: positive(accessory.bottomRadius, 0.3), height: positive(accessory.height, 0.5))
            cone.radialSegmentCount = 40
            return (cone, true)
        case "capsule":
            let capsule = SCNCapsule(capRadius: positive(accessory.radius, 0.2), height: positive(accessory.height, 0.8))
            capsule.radialSegmentCount = 32
            return (capsule, true)
        case "torus":
            let torus = SCNTorus(ringRadius: positive(accessory.ringRadius, 1.0), pipeRadius: positive(accessory.pipeRadius, 0.1))
            torus.ringSegmentCount = 64
            torus.pipeSegmentCount = 20
            return (torus, true)
        case "tube":
            guard let points = accessory.points, points.count >= 2, points.count <= maximumPathPoints else {
                return nil
            }
            let path = points.compactMap { floats($0, count: 3) }.map { SIMD3<Float>($0[0], $0[1], $0[2]) }
            guard path.count == points.count else {
                return nil
            }
            let radii = accessory.radii ?? []
            return (self.tube(path: path, radii: path.indices.map { index -> Float in
                if radii.isEmpty {
                    return accessory.radius ?? 0.08
                }
                // Radii are spread evenly along the path and interpolated between.
                let t = Float(index) / Float(max(1, path.count - 1)) * Float(radii.count - 1)
                let lower = Int(floor(t)), upper = min(radii.count - 1, lower + 1)
                return max(0.002, radii[lower] + (radii[upper] - radii[lower]) * (t - Float(lower)))
            }, segments: max(6, min(32, accessory.segments ?? 14))), true)
        case "extrude":
            guard let points = accessory.points, points.count >= 3, points.count <= maximumPathPoints else {
                return nil
            }
            let outline = points.compactMap { floats($0, count: 2) }
            guard outline.count == points.count else {
                return nil
            }
            let path = CGMutablePath()
            path.move(to: CGPoint(x: CGFloat(outline[0][0]), y: CGFloat(outline[0][1])))
            for point in outline.dropFirst() {
                path.addLine(to: CGPoint(x: CGFloat(point[0]), y: CGFloat(point[1])))
            }
            path.closeSubpath()
            let bezier = PatchgramRedoPath(cgPath: path)
            bezier.flatness = 0.01
            let shape = SCNShape(path: bezier, extrusionDepth: positive(accessory.depth, 0.1))
            shape.chamferRadius = CGFloat(max(0.0, min(accessory.chamfer ?? 0.0, (accessory.depth ?? 0.1) * 0.45)))
            shape.chamferMode = .both
            return (shape, true)
        case "text":
            guard let string = accessory.text, !string.isEmpty, string.count <= 24 else {
                return nil
            }
            let size = positive(accessory.fontSize, 1.0)
            let font = CTFontCreateWithName("HelveticaNeue-CondensedBlack" as CFString, size, nil)
            let attributed = NSAttributedString(string: string, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            let line = CTLineCreateWithAttributedString(attributed)
            let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
            let path = CGMutablePath()
            for run in runs {
                let count = CTRunGetGlyphCount(run)
                var glyphs = [CGGlyph](repeating: 0, count: count)
                var positions = [CGPoint](repeating: .zero, count: count)
                CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
                CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
                for index in 0 ..< count {
                    if let glyphPath = CTFontCreatePathForGlyph(font, glyphs[index], nil) {
                        path.addPath(glyphPath, transform: CGAffineTransform(translationX: positions[index].x, y: positions[index].y))
                    }
                }
            }
            let bounds = path.boundingBoxOfPath
            let centered = CGMutablePath()
            centered.addPath(path, transform: CGAffineTransform(translationX: -bounds.midX, y: -bounds.midY))
            let bezier = PatchgramRedoPath(cgPath: centered)
            bezier.flatness = 0.01
            let shape = SCNShape(path: bezier, extrusionDepth: positive(accessory.depth, 0.15))
            shape.chamferRadius = CGFloat(max(0.0, min(accessory.chamfer ?? 0.0, (accessory.depth ?? 0.15) * 0.45)))
            shape.chamferMode = .both
            return (shape, true)
        default:
            return nil
        }
    }

    /// A closed swept tube with per-point radii and rounded end caps.
    static func tube(path: [SIMD3<Float>], radii: [Float], segments: Int) -> SCNGeometry {
        var positions: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var indices: [UInt32] = []
        // Parallel-transport frames avoid the twisting a fixed up vector causes.
        var tangents: [SIMD3<Float>] = []
        for index in path.indices {
            let previous = path[max(0, index - 1)], next = path[min(path.count - 1, index + 1)]
            let t = next - previous
            tangents.append(length(t) > 1e-6 ? normalize(t) : SIMD3(0.0, 1.0, 0.0))
        }
        var normal = abs(tangents[0].y) < 0.9 ? normalize(cross(tangents[0], SIMD3(0.0, 1.0, 0.0))) : normalize(cross(tangents[0], SIMD3(1.0, 0.0, 0.0)))
        var frames: [(SIMD3<Float>, SIMD3<Float>)] = []
        for index in path.indices {
            if index > 0 {
                let axis = cross(tangents[index - 1], tangents[index])
                if length(axis) > 1e-6 {
                    let angle = acos(max(-1.0, min(1.0, dot(tangents[index - 1], tangents[index]))))
                    normal = simd_quatf(angle: angle, axis: normalize(axis)).act(normal)
                }
            }
            let binormal = normalize(cross(tangents[index], normal))
            frames.append((normal, binormal))
        }
        for (index, point) in path.enumerated() {
            let (n, b) = frames[index]
            for segment in 0 ..< segments {
                let angle = Float(segment) / Float(segments) * 2.0 * .pi
                let direction = cos(angle) * n + sin(angle) * b
                let position = point + direction * radii[index]
                positions.append(SCNVector3(position.x, position.y, position.z))
                normals.append(SCNVector3(direction.x, direction.y, direction.z))
            }
        }
        for index in 0 ..< path.count - 1 {
            for segment in 0 ..< segments {
                let a = UInt32(index * segments + segment)
                let b = UInt32(index * segments + (segment + 1) % segments)
                let c = a + UInt32(segments)
                let d = b + UInt32(segments)
                indices.append(contentsOf: [a, b, c, b, d, c])
            }
        }
        // Rounded caps: a fan to a point pushed out along the tangent.
        for (end, ring, sign) in [(0, 0, Float(-1.0)), (path.count - 1, (path.count - 1) * segments, Float(1.0))] {
            let tip = path[end] + tangents[end] * radii[end] * 0.6 * sign
            let tipIndex = UInt32(positions.count)
            positions.append(SCNVector3(tip.x, tip.y, tip.z))
            let tipNormal = tangents[end] * sign
            normals.append(SCNVector3(tipNormal.x, tipNormal.y, tipNormal.z))
            for segment in 0 ..< segments {
                let a = UInt32(ring + segment)
                let b = UInt32(ring + (segment + 1) % segments)
                if sign < 0.0 {
                    indices.append(contentsOf: [tipIndex, b, a])
                } else {
                    indices.append(contentsOf: [tipIndex, a, b])
                }
            }
        }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: positions), SCNGeometrySource(normals: normals)], elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
    }
}

private extension simd_float4x4 {
    init(translationVector: SIMD3<Float>) {
        self = matrix_identity_float4x4
        self.columns.3 = SIMD4(translationVector.x, translationVector.y, translationVector.z, 1.0)
    }
}
