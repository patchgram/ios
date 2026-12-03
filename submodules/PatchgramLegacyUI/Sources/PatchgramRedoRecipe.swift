import Foundation

/// A granted Redo model, described as a recipe over the built-in Redo mesh.
///
/// The recipe recolours the base parts with stylised vinyl materials (optionally with an animated
/// surface effect) and adds accessories built from parametric shapes: primitives, swept tubes,
/// extruded outlines and extruded text. Every closed shape gets the same ink outline as the base.
/// Coordinates are in the source OBJ's space, before the model is centred. A recipe is a few
/// kilobytes and holds no executable content: shapes and effects come from fixed sets here.
struct PatchgramRedoRecipe: Codable {
    struct Material: Codable {
        var color: [Double]
        var roughness: Double?
        var metalness: Double?
        var clearcoat: Double?
        var rim: [Double]?
        var rimStrength: Double?
        var emission: [Double]?
        var effect: String?
        var effectColor: [Double]?
        var effectScale: Double?
        var opacity: Double?
    }

    struct Accessory: Codable {
        var id: String?
        var shape: String
        var material: String
        var attach: String?
        var position: [Float]?
        var rotation: [Float]?
        var scale: [Float]?
        var outline: Bool?
        var radius: Float?
        var height: Float?
        var size: [Float]?
        var chamfer: Float?
        var ringRadius: Float?
        var pipeRadius: Float?
        var topRadius: Float?
        var bottomRadius: Float?
        var points: [[Float]]?
        var radii: [Float]?
        var depth: Float?
        var text: String?
        var fontSize: Float?
        var segments: Int?
    }

    var version: Int
    var base: String
    var title: String?
    var title_ru: String?
    var materials: [String: Material]
    var parts: [String: String]
    var accessories: [Accessory]?
    var outlineColor: [Double]?
    var animations: PatchgramRedoAnimation?

    var isValid: Bool {
        guard version == 1, base == "redo" else { return false }
        var ids = Set<String>()
        for accessory in accessories ?? [] {
            if let id = accessory.id {
                guard PatchgramRedoAnimation.isIdentifier(id), ids.insert(id).inserted else { return false }
            }
        }
        // Accessory parents use local transforms and may appear after their children.
        var parents: [String: String] = [:]
        for accessory in accessories ?? [] {
            if let attach = accessory.attach, attach.hasPrefix("accessory:") {
                let parentId = String(attach.dropFirst("accessory:".count))
                guard PatchgramRedoAnimation.isIdentifier(parentId), ids.contains(parentId) else { return false }
                if let id = accessory.id {
                    parents[id] = parentId
                }
            }
        }
        for id in ids {
            var visited = Set<String>()
            var current: String? = id
            while let node = current {
                guard visited.insert(node).inserted else { return false }
                current = parents[node]
            }
        }
        return animations?.isValid(accessoryIds: ids) ?? true
    }
}

/// Declarative, bounded transform tracks. No recipe value becomes an executable key path.
struct PatchgramRedoAnimation: Codable {
    struct Keyframe: Codable {
        var time: Double
        var value: [Double]
        /// Cubic Bezier easing from this key to the next key; absent means linear.
        var curve: [Double]?
    }

    struct Track: Codable {
        enum Property: String, Codable {
            case position
            case rotation
            case scale
        }
        var target: String
        var property: Property
        var keyframes: [Keyframe]

        /// Evaluate the same piecewise linear/cubic timing used by the native keyframe track.
        /// This is used only for bounded camera-envelope sampling on the preparation queue.
        func value(at time: Double) -> [Double] {
            guard let first = keyframes.first, let last = keyframes.last else { return [0, 0, 0] }
            if time <= first.time { return first.value }
            if time >= last.time { return last.value }
            let endIndex = keyframes.firstIndex(where: { $0.time > time }) ?? keyframes.count - 1
            let start = keyframes[endIndex - 1]
            let end = keyframes[endIndex]
            var fraction = (time - start.time) / (end.time - start.time)
            if let curve = start.curve {
                func cubic(_ t: Double, _ a: Double, _ b: Double) -> Double {
                    let inverse = 1 - t
                    return 3 * inverse * inverse * t * a + 3 * inverse * t * t * b + t * t * t
                }
                // x controls are monotonic; bisection also handles horizontal endpoint tangents.
                var low = 0.0
                var high = 1.0
                for _ in 0 ..< 32 {
                    let midpoint = (low + high) * 0.5
                    if cubic(midpoint, curve[0], curve[2]) < fraction { low = midpoint } else { high = midpoint }
                }
                fraction = cubic((low + high) * 0.5, curve[1], curve[3])
            }
            return zip(start.value, end.value).map { start, end in start + (end - start) * fraction }
        }

        /// Absolute SceneKit values derived from a target's unanimated local transform.
        func transformedValue(_ value: [Double], rest: [Double]) -> [Double] {
            return zip(value, rest).map { value, rest in
                switch property {
                case .position: return rest + value
                case .rotation: return rest + value * .pi / 180.0
                case .scale: return rest * value
                }
            }
        }
    }

    var version: Int
    var duration: Double
    var loop: Bool?
    var tracks: [Track]
    var loops: Bool { return loop ?? true }

    static func isIdentifier(_ value: String) -> Bool {
        return value.range(of: "^[A-Za-z0-9_.-]{1,64}$", options: .regularExpression) != nil
    }

    func isValid(accessoryIds: Set<String>) -> Bool {
        guard version == 1, duration.isFinite, (0.05 ... 30.0).contains(duration), tracks.count <= 48 else { return false }
        var used = Set<String>()
        var totalKeys = 0
        for track in tracks {
            let target = track.target
            if target != "model" && target != "head" {
                let components = target.split(separator: ":", omittingEmptySubsequences: false)
                guard components.count == 2, Self.isIdentifier(String(components[1])) else { return false }
                switch components[0] {
                case "part": break // Actual mesh membership is checked when building the scene.
                case "accessory":
                    guard accessoryIds.contains(String(components[1])) else { return false }
                default: return false
                }
            }
            guard used.insert(target + ":" + track.property.rawValue).inserted,
                  (2 ... 240).contains(track.keyframes.count),
                  let first = track.keyframes.first, let last = track.keyframes.last,
                  abs(first.time) <= 0.000001, abs(last.time - duration) <= 0.000001 else { return false }
            totalKeys += track.keyframes.count
            guard totalKeys <= 4096 else { return false }
            var previous = -Double.infinity
            for (index, key) in track.keyframes.enumerated() {
                guard key.time.isFinite, key.time >= -0.000001, key.time <= duration + 0.000001,
                      key.time > previous, key.value.count == 3 else { return false }
                if index > 0 && index < track.keyframes.count - 1 {
                    guard key.time > 0, key.time < duration else { return false }
                }
                previous = key.time
                for value in key.value {
                    guard value.isFinite else { return false }
                    switch track.property {
                    case .position: guard abs(value) <= 1000 else { return false }
                    case .rotation: guard abs(value) <= 36000 else { return false }
                    case .scale: guard (0.001 ... 100).contains(value) else { return false }
                    }
                }
                if let curve = key.curve {
                    guard curve.count == 4, curve.allSatisfy({ $0.isFinite }),
                          (0 ... 1.0).contains(curve[0]), (0 ... 1.0).contains(curve[2]),
                          (-4 ... 4.0).contains(curve[1]), (-4 ... 4.0).contains(curve[3]) else { return false }
                }
            }
        }
        return true
    }
}
