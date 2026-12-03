import Foundation
import SceneKit

typealias Material = PatchgramRedoRecipe.Material
typealias Accessory = PatchgramRedoRecipe.Accessory

let baseParts = PatchgramRedoBuiltinModel.parts!.parts

func ray(_ o: SIMD3<Float>, _ d: SIMD3<Float>, only: Set<String>? = nil) -> (String, SIMD3<Float>, SIMD3<Float>)? {
    var best: (Float, String, SIMD3<Float>, SIMD3<Float>)?
    for part in baseParts where only == nil || only!.contains(part.name) {
        let p = part.positions; let idx = part.indices
        var i = 0
        while i < idx.count {
            let a = p[Int(idx[i])], b = p[Int(idx[i+1])], c = p[Int(idx[i+2])]
            let e1 = b - a, e2 = c - a, h = cross(d, e2), det = dot(e1, h)
            if abs(det) > 1e-7 {
                let f = 1 / det, s = o - a, u = f * dot(s, h)
                if u >= 0 && u <= 1 {
                    let q = cross(s, e1), v = f * dot(d, q)
                    if v >= 0 && u + v <= 1 {
                        let t = f * dot(e2, q)
                        if t > 0 && (best == nil || t < best!.0) {
                            let n = normalize(part.normals[Int(idx[i])] * (1-u-v) + part.normals[Int(idx[i+1])] * u + part.normals[Int(idx[i+2])] * v)
                            best = (t, part.name, o + d * t, n)
                        }
                    }
                }
            }
            i += 3
        }
    }
    return best.map { ($0.1, $0.2, $0.3) }
}

/// Point on the front of a part at (x, y), pushed out along the normal by `lift`.
func front(_ part: String, _ x: Float, _ y: Float, lift: Float = 0.0) -> (SIMD3<Float>, SIMD3<Float>) {
    guard let (_, p, n) = ray(SIMD3(x, y, 40), SIMD3(0, 0, -1), only: [part]) else { fatalError("miss \(part) \(x) \(y)") }
    return (p + n * lift, n)
}

/// Point on top of a part at (x, z), seen from above.
func top(_ part: String, _ x: Float, _ z: Float, lift: Float = 0.0) -> (SIMD3<Float>, SIMD3<Float>) {
    guard let (_, p, n) = ray(SIMD3(x, 40, z), SIMD3(0, -1, 0), only: [part]) else { fatalError("miss top \(part) \(x) \(z)") }
    return (p + n * lift, n)
}

/// Point on a part along a direction from a centre inside it.
func radial(_ part: String, center: SIMD3<Float>, direction: SIMD3<Float>, lift: Float = 0.0) -> (SIMD3<Float>, SIMD3<Float>) {
    let d = normalize(direction)
    guard let (_, p, n) = ray(center + d * 30, -d, only: [part]) else { fatalError("miss radial \(part)") }
    return (p + n * lift, n)
}

/// Euler angles (degrees) that turn local +Z onto `normal`, with an optional spin about it.
func orient(_ normal: SIMD3<Float>, spin: Float = 0.0, from axis: SIMD3<Float> = SIMD3(0, 0, 1)) -> [Float] {
    let node = SCNNode()
    var q = simd_quatf(from: axis, to: normalize(normal))
    if spin != 0 { q = q * simd_quatf(angle: spin * .pi / 180, axis: axis) }
    node.simdOrientation = q
    let e = node.simdEulerAngles
    return [e.x, e.y, e.z].map { $0 * 180 / .pi }
}

func v(_ p: SIMD3<Float>) -> [Float] { [p.x, p.y, p.z] }

func mat(_ color: [Double], roughness: Double? = nil, metalness: Double? = nil, clearcoat: Double? = nil, rim: [Double]? = nil, rimStrength: Double? = nil, emission: [Double]? = nil, effect: String? = nil, effectColor: [Double]? = nil, effectScale: Double? = nil, opacity: Double? = nil) -> Material {
    Material(color: color, roughness: roughness, metalness: metalness, clearcoat: clearcoat, rim: rim, rimStrength: rimStrength, emission: emission, effect: effect, effectColor: effectColor, effectScale: effectScale, opacity: opacity)
}

func acc(_ shape: String, _ material: String, attach: String? = nil, at position: SIMD3<Float>? = nil, rotation: [Float]? = nil, scale: [Float]? = nil, outline: Bool? = nil, points: [[Float]]? = nil, radii: [Float]? = nil, size: [Float]? = nil, ringRadius: Float? = nil, pipeRadius: Float? = nil, bottomRadius: Float? = nil, topRadius: Float? = nil, radius: Float? = nil, height: Float? = nil, depth: Float? = nil, chamfer: Float? = nil, text: String? = nil, fontSize: Float? = nil, segments: Int? = nil) -> Accessory {
    Accessory(shape: shape, material: material, attach: attach, position: position.map(v), rotation: rotation, scale: scale, outline: outline, radius: radius, height: height, size: size, chamfer: chamfer, ringRadius: ringRadius, pipeRadius: pipeRadius, topRadius: topRadius, bottomRadius: bottomRadius, points: points, radii: radii, depth: depth, text: text, fontSize: fontSize, segments: segments)
}

func ellipse(_ w: Float, _ h: Float, _ n: Int = 28) -> [[Float]] {
    (0..<n).map { i in let a = Float(i) / Float(n) * 2 * .pi; return [cos(a) * w * 0.5, sin(a) * h * 0.5] }
}

func mirrorX(_ p: SIMD3<Float>, about c: Float = -0.18) -> SIMD3<Float> { SIMD3(2 * c - p.x, p.y, p.z) }

// Shared materials
let face = mat([0.97, 0.97, 0.98], roughness: 0.45, clearcoat: 0.3, rim: [0.75, 0.82, 1.0], rimStrength: 0.25)
let nose = mat([0.05, 0.045, 0.07], roughness: 0.18, clearcoat: 1.0, rim: [0.5, 0.5, 0.7], rimStrength: 0.2)
func blackVinyl(rim: [Double] = [0.5, 0.55, 0.68], strength: Double = 0.55) -> Material {
    mat([0.035, 0.035, 0.042], roughness: 0.16, clearcoat: 1.0, rim: rim, rimStrength: strength)
}
let gold = mat([1.0, 0.78, 0.33], roughness: 0.22, metalness: 1.0, clearcoat: 0.4, rim: [1.0, 0.9, 0.6], rimStrength: 0.3)
let silver = mat([0.86, 0.87, 0.9], roughness: 0.2, metalness: 1.0, clearcoat: 0.3, rim: [0.9, 0.95, 1.0], rimStrength: 0.2)
