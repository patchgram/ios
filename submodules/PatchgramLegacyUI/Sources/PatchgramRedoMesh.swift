import Foundation
import SceneKit
import simd

/// One object of the built-in Redo OBJ, smoothed and ready for SceneKit.
struct PatchgramRedoMeshPart {
    let name: String
    let material: String
    let positions: [SIMD3<Float>]
    let normals: [SIMD3<Float>]
    let indices: [UInt32]
    /// False for an open shell. An inverted hull around an open shell draws a broken ring at
    /// its rim, so such parts get no outline.
    let isClosed: Bool

    func makeGeometry() -> SCNGeometry {
        let positionSource = SCNGeometrySource(vertices: self.positions.map { SCNVector3($0.x, $0.y, $0.z) })
        let normalSource = SCNGeometrySource(normals: self.normals.map { SCNVector3($0.x, $0.y, $0.z) })
        let element = SCNGeometryElement(indices: self.indices, primitiveType: .triangles)
        return SCNGeometry(sources: [positionSource, normalSource], elements: [element])
    }
}

/// Turns the faceted source mesh into a smooth one.
///
/// The source objects are low-poly (40–70 vertices each) with one normal per face, which is what
/// made the model read as cut glass. Each object is welded by its OBJ position indices, given
/// area-weighted vertex normals, and refined with Phong tessellation: every triangle is split
/// `levels` times and each new point is pulled towards the tangent planes of the triangle's
/// corners. The original vertices stay where they are, so the silhouette does not shrink the way
/// Loop or Catmull-Clark subdivision would, and a point on a shared edge depends only on that
/// edge's two corners, so neighbouring triangles agree on it and no cracks open.
enum PatchgramRedoMesh {
    private struct RawObject {
        var name: String
        var material: String = ""
        var faces: [(Int, Int, Int)] = []
    }

    static func parseOBJ(_ text: String) -> (positions: [SIMD3<Float>], objects: [(name: String, material: String, faces: [(Int, Int, Int)])]) {
        var positions: [SIMD3<Float>] = []
        var objects: [RawObject] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard let head = parts.first else {
                continue
            }
            switch head {
            case "v" where parts.count >= 4:
                if let x = Float(parts[1]), let y = Float(parts[2]), let z = Float(parts[3]) {
                    positions.append(SIMD3(x, y, z))
                }
            case "o" where parts.count >= 2:
                objects.append(RawObject(name: String(parts[1])))
            case "usemtl" where parts.count >= 2:
                if objects.isEmpty {
                    objects.append(RawObject(name: "object"))
                }
                objects[objects.count - 1].material = String(parts[1])
            case "f" where parts.count >= 4:
                if objects.isEmpty {
                    objects.append(RawObject(name: "object"))
                }
                // OBJ indices are 1-based; negative ones count back from the end of the list.
                let corners: [Int] = parts.dropFirst().compactMap { token in
                    guard let value = Int(token.split(separator: "/", omittingEmptySubsequences: false).first ?? "") else {
                        return nil
                    }
                    return value > 0 ? value - 1 : positions.count + value
                }
                guard corners.count >= 3, corners.allSatisfy({ $0 >= 0 && $0 < positions.count }) else {
                    continue
                }
                for i in 1 ..< corners.count - 1 {
                    objects[objects.count - 1].faces.append((corners[0], corners[i], corners[i + 1]))
                }
            default:
                break
            }
        }
        return (positions, objects.map { ($0.name, $0.material, $0.faces) })
    }

    static func smoothPart(name: String, material: String, positions: [SIMD3<Float>], faces: [(Int, Int, Int)], levels: Int, tension: Float = 0.75) -> PatchgramRedoMeshPart {
        // Weld: the object's own vertices, renumbered densely.
        var remap: [Int: UInt32] = [:]
        var localPositions: [SIMD3<Float>] = []
        var triangles: [(UInt32, UInt32, UInt32)] = []
        func local(_ index: Int) -> UInt32 {
            if let value = remap[index] {
                return value
            }
            let value = UInt32(localPositions.count)
            remap[index] = value
            localPositions.append(positions[index])
            return value
        }
        for face in faces {
            let a = local(face.0), b = local(face.1), c = local(face.2)
            if a != b && b != c && a != c {
                triangles.append((a, b, c))
            }
        }
        // A few source objects (the feet, the nose shell) are wound inside out. Their normals
        // would point inwards and push the outline hull into the visible surface, so orient every
        // object by the sign of its enclosed volume.
        var volume: Float = 0.0
        for (a, b, c) in triangles {
            volume += dot(localPositions[Int(a)], cross(localPositions[Int(b)], localPositions[Int(c)]))
        }
        if volume < 0.0 {
            triangles = triangles.map { ($0.0, $0.2, $0.1) }
        }
        var edgeUse: [SIMD2<UInt32>: Int] = [:]
        for (a, b, c) in triangles {
            for (u, v) in [(a, b), (b, c), (c, a)] {
                edgeUse[SIMD2(min(u, v), max(u, v)), default: 0] += 1
            }
        }
        let isClosed = edgeUse.values.allSatisfy { $0 >= 2 }

        var normals = [SIMD3<Float>](repeating: .zero, count: localPositions.count)
        for (a, b, c) in triangles {
            // The cross product's length is twice the area, which weights large faces more.
            let n = cross(localPositions[Int(b)] - localPositions[Int(a)], localPositions[Int(c)] - localPositions[Int(a)])
            normals[Int(a)] += n
            normals[Int(b)] += n
            normals[Int(c)] += n
        }
        normals = normals.map { length($0) > 1e-8 ? normalize($0) : SIMD3(0.0, 1.0, 0.0) }

        let segments = 1 << max(0, levels)
        var outPositions: [SIMD3<Float>] = []
        var outNormals: [SIMD3<Float>] = []
        var outIndices: [UInt32] = []
        // Points on an edge or corner are generated once and shared by every triangle that uses
        // them, keyed by the edge's corner pair and the step along it.
        var shared: [SIMD4<Int32>: UInt32] = [:]
        outPositions.reserveCapacity(triangles.count * (segments + 1) * (segments + 2) / 2)

        func project(_ point: SIMD3<Float>, onto corner: Int) -> SIMD3<Float> {
            let p = localPositions[corner]
            let n = normals[corner]
            return point - dot(point - p, n) * n
        }

        for (a, b, c) in triangles {
            let corners = [Int(a), Int(b), Int(c)]
            var rowStart: [Int] = []
            var local: [UInt32] = []
            for i in 0 ... segments {
                rowStart.append(local.count)
                for j in 0 ... (segments - i) {
                    let k = segments - i - j
                    let w = SIMD3<Float>(Float(k), Float(j), Float(i)) / Float(segments)
                    // Identify points on edges/corners so they are shared between triangles.
                    var key: SIMD4<Int32>?
                    let weights = [k, j, i]
                    let nonZero = (0 ..< 3).filter { weights[$0] != 0 }
                    if nonZero.count == 1 {
                        key = SIMD4(Int32(corners[nonZero[0]]), -1, 0, 0)
                    } else if nonZero.count == 2 {
                        var u = corners[nonZero[0]], v = corners[nonZero[1]]
                        var t = weights[nonZero[1]]
                        if u > v {
                            swap(&u, &v)
                            t = segments - t
                        }
                        key = SIMD4(Int32(u), Int32(v), Int32(t), 1)
                    }
                    if let key, let existing = shared[key] {
                        local.append(existing)
                        continue
                    }
                    let linear = w.x * localPositions[corners[0]] + w.y * localPositions[corners[1]] + w.z * localPositions[corners[2]]
                    let phong = w.x * project(linear, onto: corners[0]) + w.y * project(linear, onto: corners[1]) + w.z * project(linear, onto: corners[2])
                    let position = (1.0 - tension) * linear + tension * phong
                    let normalSum = w.x * normals[corners[0]] + w.y * normals[corners[1]] + w.z * normals[corners[2]]
                    let index = UInt32(outPositions.count)
                    outPositions.append(position)
                    outNormals.append(length(normalSum) > 1e-8 ? normalize(normalSum) : normals[corners[0]])
                    if let key {
                        shared[key] = index
                    }
                    local.append(index)
                }
            }
            for i in 0 ..< segments {
                for j in 0 ..< (segments - i) {
                    let p0 = local[rowStart[i] + j]
                    let p1 = local[rowStart[i] + j + 1]
                    let p2 = local[rowStart[i + 1] + j]
                    outIndices.append(contentsOf: [p0, p1, p2])
                    if j < segments - i - 1 {
                        let p3 = local[rowStart[i + 1] + j + 1]
                        outIndices.append(contentsOf: [p1, p3, p2])
                    }
                }
            }
        }
        return PatchgramRedoMeshPart(name: name, material: material, positions: outPositions, normals: outNormals, indices: outIndices, isClosed: isClosed)
    }
}
