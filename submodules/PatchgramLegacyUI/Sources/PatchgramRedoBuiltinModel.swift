import Foundation
import CoreGraphics
import Metal
import SceneKit
import simd

private final class PatchgramRedoBundleMarker {
}

struct PatchgramRedoMotion: Decodable {
    let duration: Double
    let keyTimes: [Double]
    let yawRadians: [Double]
    let presentationYawOffsetRadians: Double
}

struct PatchgramRedoModelInfo: Decodable {
    struct Lighting: Decodable {
        struct Sun: Decodable {
            let name: String
            let direction: [Float]
            let color: [Double]
            let energy: Double
            let angularDiameter: Double
            let castsShadow: Bool
        }
        let worldColor: [Double]
        let worldStrength: Double
        let exposure: Double
        let suns: [Sun]
    }
    struct Material: Decodable {
        let diffuse: [Double]
        let ambient: [Double]
        let emissive: [Double]
        let specular: [Double]
        let shininess: Double
        let roughness: Double
        let metallic: Double
        let clearcoat: Double
        let clearcoatRoughness: Double
        let indexOfRefraction: Double
        let opacity: Double
        let doubleSided: Bool
        let lightingModel: String
        let surfaceShader: String?
        let objectTransform: [Float]
    }

    let radius: Float
    let extent: [Float]
    let materials: [String: Material]
    let lighting: Lighting
}

func patchgramRedoColor(_ components: [Double], alpha: Double = 1.0) -> CGColor {
    let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    var values = components.map { CGFloat($0) }
    while values.count < 3 {
        values.append(0.0)
    }
    values.append(CGFloat(alpha))
    return CGColor(colorSpace: space, components: values)!
}

/// The built-in Redo: the authored mesh, smoothed, with its crystal materials and an ink outline.
final class PatchgramRedoBuiltinModel {
    static let resources: Bundle? = {
        let owningBundle = Bundle(for: PatchgramRedoBundleMarker.self)
        guard let url = owningBundle.url(forResource: "PatchgramRedo3D", withExtension: "bundle") else {
            return nil
        }
        return Bundle(url: url)
    }()

    static let info: PatchgramRedoModelInfo? = {
        guard let url = resources?.url(forResource: "RedoModel", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? JSONDecoder().decode(PatchgramRedoModelInfo.self, from: data)
    }()

    static let motion: PatchgramRedoMotion? = {
        guard let url = resources?.url(forResource: "RedoMotion", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let motion = try? JSONDecoder().decode(PatchgramRedoMotion.self, from: data),
              motion.duration > 0.0,
              motion.keyTimes.count >= 2,
              motion.keyTimes.count == motion.yawRadians.count else {
            return nil
        }
        return motion
    }()

    /// Parts that make up the head move together in the idle animation.
    static let headParts: Set<String> = ["Head", "Hood", "Nose.001"]
    private static let noseName = "Nose.001"

    /// The authored colour ramps switch colour at hard thresholds. On the faceted mesh that
    /// produced the mosaic look; on the smooth one it leaves aliased contour lines, so each step
    /// is blended over a narrow band instead.
    static func softenedRamps(_ shader: String) -> String {
        guard let expression = try? NSRegularExpression(pattern: #"if \(redoFacing >= ([0-9.]+)f\) redoCrystal = (float3\([^;]*\));"#) else {
            return shader
        }
        let range = NSRange(shader.startIndex..., in: shader)
        return expression.stringByReplacingMatches(in: shader, range: range, withTemplate: "redoCrystal = mix(redoCrystal, $2, smoothstep($1f - 0.04f, $1f + 0.04f, redoFacing));")
    }

    /// The smoothed source parts, shared by the built-in model and every recipe model, and the
    /// point the head turns around.
    static let parts: (parts: [PatchgramRedoMeshPart], headPivot: SIMD3<Float>)? = {
        guard let url = resources?.url(forResource: "Redo", withExtension: "obj"),
              let text = try? String(contentsOf: url, encoding: .utf8),
              let info = info else {
            return nil
        }
        let parsed = PatchgramRedoMesh.parseOBJ(text)
        var parts: [PatchgramRedoMeshPart] = []
        var headBounds: (min: SIMD3<Float>, max: SIMD3<Float>)?
        for object in parsed.objects {
            // The source drew its outline with inverted solidify shells (Material.003) whose
            // thickness varied with the geometry and whose inner layers z-fought the surface.
            // They are replaced by one hull per part with a constant on-screen width.
            guard let settings = info.materials[object.material], settings.lightingModel != "diffuse" else {
                continue
            }
            let part = PatchgramRedoMesh.smoothPart(name: object.name, material: object.material, positions: parsed.positions, faces: object.faces, levels: 2)
            parts.append(part)
            if headParts.contains(object.name) {
                let minimum = part.positions.reduce(SIMD3<Float>(repeating: .greatestFiniteMagnitude)) { simd_min($0, $1) }
                let maximum = part.positions.reduce(SIMD3<Float>(repeating: -.greatestFiniteMagnitude)) { simd_max($0, $1) }
                if let current = headBounds {
                    headBounds = (simd_min(current.min, minimum), simd_max(current.max, maximum))
                } else {
                    headBounds = (minimum, maximum)
                }
            }
        }
        guard let headBounds else {
            return nil
        }
        // Pivot just above the bottom of the head so it nods and tilts on the neck.
        let pivot = SIMD3<Float>((headBounds.min.x + headBounds.max.x) * 0.5, headBounds.min.y + 0.4, (headBounds.min.z + headBounds.max.z) * 0.5)
        return (parts, pivot)
    }()

    /// The smoothed model, built once. Nodes named after the source objects sit under the
    /// returned root; a node named "head" groups the head parts around the neck.
    static let node: SCNNode? = {
        guard let (parts, headPivot) = parts, let info = info else {
            return nil
        }
        let root = SCNNode()
        let head = SCNNode()
        head.name = "head"
        head.simdPivot = simd_float4x4(translation: headPivot)
        head.simdPosition = headPivot
        let outline = PatchgramRedoOutline.material()
        for part in parts {
            guard let settings = info.materials[part.material] else {
                continue
            }
            let object = (name: part.name, material: part.material)
            let geometry = part.makeGeometry()
            let material = SCNMaterial()
            material.name = object.material
            applyMaterial(material, settings: settings)
            if object.name == noseName {
                // The drawn Redo has an ink-black nose with a highlight. The source's crystal
                // shell over a dark core rendered as murky blue once smoothed.
                material.shaderModifiers?[.surface] = nil
                material.diffuse.contents = patchgramRedoColor([0.006, 0.008, 0.02])
                material.emission.contents = patchgramRedoColor([0.0, 0.0, 0.0])
                material.roughness.contents = 0.22
                material.clearCoat.contents = 1.0
                material.clearCoatRoughness.contents = 0.08
            }
            geometry.materials = [material]
            let node = SCNNode(geometry: geometry)
            node.name = object.name

            var hull: SCNNode?
            if part.isClosed {
                let hullGeometry = part.makeGeometry()
                hullGeometry.materials = [outline]
                let hullNode = SCNNode(geometry: hullGeometry)
                hullNode.name = object.name + ".outline"
                hull = hullNode
            }

            if headParts.contains(object.name) {
                head.addChildNode(node)
                hull.flatMap { head.addChildNode($0) }
            } else {
                root.addChildNode(node)
                hull.flatMap { root.addChildNode($0) }
            }
        }
        root.addChildNode(head)
        return root
    }()

    static func applyMaterial(_ material: SCNMaterial, settings: PatchgramRedoModelInfo.Material) {
        guard settings.diffuse.count == 3, settings.ambient.count == 3,
              settings.emissive.count == 3, settings.specular.count == 3 else {
            return
        }
        material.lightingModel = .physicallyBased
        material.diffuse.contents = patchgramRedoColor(settings.diffuse)
        material.emission.contents = patchgramRedoColor(settings.emissive)
        material.roughness.contents = settings.roughness
        material.metalness.contents = settings.metallic
        material.clearCoat.contents = settings.clearcoat
        material.clearCoatRoughness.contents = settings.clearcoatRoughness
        // Blender's Ks is the Principled specular IOR level. Its default 0.5
        // corresponds to the Fresnel reflectance derived from Ni.
        let ior = max(1.0, settings.indexOfRefraction)
        let fresnel = pow((ior - 1.0) / (ior + 1.0), 2.0)
        let f0 = settings.specular.map { min(1.0, max(0.0, fresnel * 2.0 * $0)) }
        // Approximate the source sun disk by broadening the GGX lobe. Blender's
        // angular diameter affects reflections; SceneKit directional lights do not.
        let sunRadius = (info?.lighting.suns.first?.angularDiameter ?? 0.0) / 2.0
        let sunSpread = pow(tan(sunRadius / 2.0), 2.0)
        material.shaderModifiers = [.lightingModel: """
        #pragma body
        {
        float3 N = normalize(_surface.normal);
        float3 V = normalize(_surface.view);
        float3 L = _light.direction / max(length(_light.direction), 0.0001);
        float3 H = (V + L) / max(length(V + L), 0.0001);
        float NoV = max(dot(N, V), 0.0001);
        float NoL = max(dot(N, L), 0.0);
        float NoH = max(dot(N, H), 0.0);
        float VoH = max(dot(V, H), 0.0);
        float roughness = pow(pow(max(_surface.roughness, 0.04), 4.0) + \(sunSpread), 0.25);
        float alpha = roughness * roughness;
        float alpha2 = alpha * alpha;
        float denom = NoH * NoH * (alpha2 - 1.0) + 1.0;
        float D = alpha2 / max(3.14159265 * denom * denom, 0.000001);
        float k = (roughness + 1.0) * (roughness + 1.0) / 8.0;
        float Gv = NoV / (NoV * (1.0 - k) + k);
        float Gl = NoL / max(NoL * (1.0 - k) + k, 0.0001);
        float3 F0 = float3(\(f0[0]), \(f0[1]), \(f0[2]));
        F0 = mix(F0, _surface.diffuse.rgb, _surface.metalness);
        float3 F = F0 + (1.0 - F0) * pow(1.0 - VoH, 5.0);
        float3 specular = D * Gv * Gl * F / max(4.0 * NoV * NoL, 0.0001);
        float3 diffuse = (1.0 - F) * (1.0 - _surface.metalness) * _surface.diffuse.rgb / 3.14159265;
        if (_surface.clearCoat > 0.0) {
            float3 coatN = length(_surface.clearCoatNormal) > 0.0001 ? normalize(_surface.clearCoatNormal) : N;
            float coatNoV = max(dot(coatN, V), 0.0001);
            float coatNoL = max(dot(coatN, L), 0.0);
            float coatNoH = max(dot(coatN, H), 0.0);
            float coatRoughness = pow(pow(max(_surface.clearCoatRoughness, 0.04), 4.0) + \(sunSpread), 0.25);
            float coatAlpha = coatRoughness * coatRoughness;
            float coatAlpha2 = coatAlpha * coatAlpha;
            float coatDenom = coatNoH * coatNoH * (coatAlpha2 - 1.0) + 1.0;
            float coatD = coatAlpha2 / max(3.14159265 * coatDenom * coatDenom, 0.000000000001);
            float coatK = (coatRoughness + 1.0) * (coatRoughness + 1.0) / 8.0;
            float coatG = coatNoV / (coatNoV * (1.0 - coatK) + coatK) * coatNoL / max(coatNoL * (1.0 - coatK) + coatK, 0.0001);
            // The source coat uses IOR1.5, giving Fresnel F0=0.04.
            float coatF = 0.04 + 0.96 * pow(1.0 - VoH, 5.0);
            float attenuation = 1.0 - _surface.clearCoat * coatF;
            diffuse *= attenuation;
            specular *= attenuation;
            _lightingContribution.specular += _surface.clearCoat * coatD * coatG * coatF / max(4.0 * coatNoV * coatNoL, 0.0001) * _light.intensity.rgb * coatNoL;
        }
        _lightingContribution.diffuse += diffuse * _light.intensity.rgb * NoL;
        _lightingContribution.specular += specular * _light.intensity.rgb * NoL;
        }
        """]
        if let surfaceShader = settings.surfaceShader, settings.objectTransform.count == 16 {
            material.shaderModifiers?[.surface] = softenedRamps(surfaceShader)
            let values = settings.objectTransform
            let transform = simd_float4x4(columns: (
                SIMD4(values[0], values[4], values[8], values[12]),
                SIMD4(values[1], values[5], values[9], values[13]),
                SIMD4(values[2], values[6], values[10], values[14]),
                SIMD4(values[3], values[7], values[11], values[15])
            ))
            material.setValue(NSValue(scnMatrix4: SCNMatrix4(transform)), forKey: "redoObjectTransform")
        }
        material.isDoubleSided = settings.doubleSided
        material.transparency = 1.0
        material.blendMode = .replace
        material.readsFromDepthBuffer = true
        material.writesToDepthBuffer = true
        material.cullMode = .back
    }

    static func configureLighting(_ scene: SCNScene) {
        guard let lighting = info?.lighting else {
            return
        }
        if let url = resources?.url(forResource: "RedoStudio", withExtension: "png") {
            scene.lightingEnvironment.contents = url.path
            scene.lightingEnvironment.intensity = CGFloat(lighting.worldStrength)
        }
        for sun in lighting.suns where sun.direction.count == 3 && sun.color.count == 3 {
            let node = SCNNode()
            node.name = sun.name
            let light = SCNLight()
            light.type = .directional
            light.intensity = CGFloat(sun.energy * 1000.0)
            light.color = patchgramRedoColor(sun.color)
            // Self-shadowing a smooth surface from a 512px map striped the model (shadow acne)
            // on some GPUs; the soft source suns read the same without it.
            light.castsShadow = false
            node.light = light
            // Both engines emit along local -Z. Keep the lights fixed in world space as the
            // model turns, using the exported OBJ basis.
            node.simdOrientation = simd_quatf(from: SIMD3<Float>(0.0, 0.0, 1.0), to: simd_normalize(SIMD3<Float>(sun.direction)))
            node.simdPosition = simd_normalize(SIMD3<Float>(sun.direction)) * 15.0
            scene.rootNode.addChildNode(node)
        }
    }
}

/// An inverted-hull ink outline.
///
/// The hull is the part's own smoothed mesh drawn back faces only, pushed out along its normals
/// and nudged towards the camera so that where one part rests on another (an arm on the body, the
/// hood on the head) its outline still shows in front of the part behind it. The width is in model
/// units, so the line scales with the model the way a drawn sticker's stroke does, with a floor in
/// pixels so a small grid cell still gets a visible line.
enum PatchgramRedoOutline {
    static func material(color: CGColor = patchgramRedoColor([0.006, 0.012, 0.05]), width: Float = 0.06, minimumPixels: Float = 1.5, lift: Float = 0.35) -> SCNMaterial {
        let material = SCNMaterial()
        material.name = "outline"
        material.lightingModel = .constant
        material.diffuse.contents = color
        material.cullMode = .front
        material.isDoubleSided = false
        material.writesToDepthBuffer = true
        material.readsFromDepthBuffer = true
        material.shaderModifiers = [.geometry: """
        #pragma body
        float redoUnitsPerPixel = 2.0 * scn_frame.inverseResolution.y / max(abs(scn_frame.projectionTransform[1][1]), 0.000001);
        float redoWidth = max(\(width), \(minimumPixels) * redoUnitsPerPixel);
        float3 redoToCamera = normalize((scn_node.inverseModelViewTransform * float4(0.0, 0.0, 1.0, 0.0)).xyz);
        _geometry.position.xyz += normalize(_geometry.normal) * redoWidth + redoToCamera * \(lift);
        """]
        return material
    }
}

private extension simd_float4x4 {
    init(translation: SIMD3<Float>) {
        self = matrix_identity_float4x4
        self.columns.3 = SIMD4(translation.x, translation.y, translation.z, 1.0)
    }
}
