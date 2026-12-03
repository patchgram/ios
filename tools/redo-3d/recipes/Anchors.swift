import Foundation
import SceneKit

let faceCenter = SIMD3<Float>(-0.17, 3.85, 0.0)

/// The opening of the hood around the face: for each angle, the first point outward from the
/// face centre where the front surface stops being face.
func faceRim(count: Int = 40, lift: Float = 0.06, inset: Float = 0.0) -> [[Float]] {
    var points: [[Float]] = []
    for i in 0...count {
        let a = Float(i % count) / Float(count) * 2 * .pi
        let dir = SIMD2<Float>(cos(a), sin(a))
        var r: Float = 0.3
        var last: (SIMD3<Float>, SIMD3<Float>)?
        while r < 3.5 {
            let x = faceCenter.x + dir.x * r, y = faceCenter.y + dir.y * r
            guard let (name, p, n) = ray(SIMD3(x, y, 40), SIMD3(0, 0, -1)) else { break }
            if name != "Head" && name != "Nose.001" {
                let q = last ?? (p, n)
                let point = q.0 + q.1 * lift - SIMD3(dir.x, dir.y, 0) * inset
                points.append([point.x, point.y, point.z])
                break
            }
            last = (p, n)
            r += 0.03
        }
    }
    return points
}

/// A ring around a part at a tilted plane through `center`.
func ring(_ part: String, center: SIMD3<Float>, tilt: Float, count: Int = 48, lift: Float = 0.08, squash: Float = 1.0) -> [[Float]] {
    var points: [[Float]] = []
    for i in 0...count {
        let a = Float(i % count) / Float(count) * 2 * .pi
        let d = SIMD3<Float>(cos(a), -sin(a) * tan(tilt * .pi / 180) * squash, sin(a))
        let (p, _) = radial(part, center: center, direction: d, lift: lift)
        points.append(v(p))
    }
    return points
}

/// World transform of a child placed in a group, flattened for the recipe.
func place(_ group: SCNNode, _ position: SIMD3<Float>, _ eulerDegrees: [Float] = [0, 0, 0]) -> (SIMD3<Float>, [Float]) {
    let child = SCNNode()
    child.simdPosition = position
    child.simdEulerAngles = SIMD3(eulerDegrees[0], eulerDegrees[1], eulerDegrees[2]) * (.pi / 180)
    group.addChildNode(child)
    let wp = child.simdWorldPosition
    let probe = SCNNode()
    probe.simdOrientation = child.simdWorldOrientation
    let e = probe.simdEulerAngles * (180 / .pi)
    child.removeFromParentNode()
    return (wp, [e.x, e.y, e.z])
}

func group(at center: SIMD3<Float>, euler: [Float]) -> SCNNode {
    let g = SCNNode()
    g.simdPosition = center
    g.simdEulerAngles = SIMD3(euler[0], euler[1], euler[2]) * (.pi / 180)
    return g
}

/// A flat spiral on a surface point, as tube points.
func spiral(at p: SIMD3<Float>, normal n: SIMD3<Float>, radius: Float, turns: Float, steps: Int = 40) -> [[Float]] {
    let t1 = normalize(cross(SIMD3(0, 1, 0), n)), t2 = normalize(cross(n, t1))
    return (0...steps).map { i in
        let t = Float(i) / Float(steps)
        let a = t * turns * 2 * .pi
        let r = 0.04 + radius * t
        let q = p + (t1 * cos(a) + t2 * sin(a)) * r
        return [q.x, q.y, q.z]
    }
}

/// Points along the front of a part through 2D (x, y) samples, lifted off the surface.
func frontPath(_ part: String, _ xy: [(Float, Float)], lift: Float) -> [[Float]] {
    xy.map { let (p, _) = front(part, $0.0, $0.1, lift: lift); return v(p) }
}
