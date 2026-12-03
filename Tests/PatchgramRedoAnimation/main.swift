import Foundation

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}
let valid = """
{"version":1,"base":"redo","materials":{},"parts":{},"accessories":[{"id":"saw","shape":"box","material":"body"}],"animations":{"version":1,"duration":2,"tracks":[{"target":"accessory:saw","property":"rotation","keyframes":[{"time":0,"value":[0,0,0],"curve":[0.42,0,0.58,1]},{"time":2,"value":[0,360,0]}]}]}}
"""
func decode(_ json: String) -> PatchgramRedoRecipe? {
    guard let recipe = try? JSONDecoder().decode(PatchgramRedoRecipe.self, from: Data(json.utf8)), recipe.isValid else { return nil }
    return recipe
}
check(decode(valid) != nil, "valid animation")
check(decode(valid)?.animations?.loops == true, "loop defaults true")
check(decode(valid.replacingOccurrences(of: "\"duration\":2", with: "\"duration\":0")) == nil, "reject duration")
check(decode(valid.replacingOccurrences(of: "accessory:saw", with: "accessory:absent")) == nil, "reject dangling accessory")
check(decode(valid.replacingOccurrences(of: "\"rotation\"", with: "\"opacity\"")) == nil, "reject arbitrary property")
check(decode(valid.replacingOccurrences(of: "\"time\":2", with: "\"time\":1")) == nil, "require full duration")
check(decode(valid.replacingOccurrences(of: "[0,360,0]", with: "[0,36001,0]")) == nil, "rotation bound")
check(decode(valid.replacingOccurrences(of: "[0.42,0,0.58,1]", with: "[1.42,0,0.58,1]")) == nil, "curve bound")
check(decode(valid.replacingOccurrences(of: "\"id\":\"saw\"", with: "\"id\":\"bad/id\"")) == nil, "identifier bound")
check(decode("{\"version\":1,\"base\":\"redo\",\"materials\":{},\"parts\":{}}")?.animations == nil, "legacy recipe")
let track = decode(valid)!.animations!.tracks[0]
check(track.transformedValue([0, 360, 0], rest: [0.1, 0.2, 0.3])[1] == 0.2 + 2 * Double.pi, "rotation degrees relative to rest")
print("PASS: Redo animation schema and transform semantics")
var recipe = decode(valid)!
recipe.animations!.tracks.append(recipe.animations!.tracks[0])
check(!recipe.isValid, "duplicate target/property")
recipe = decode(valid)!
recipe.accessories!.append(recipe.accessories![0])
check(!recipe.isValid, "duplicate accessory id")
recipe = decode(valid)!
recipe.animations!.tracks[0].keyframes[0].time = 0.5
check(!recipe.isValid, "first key must start at zero")
recipe = decode(valid)!
recipe.animations!.tracks[0].keyframes[1].time = 0
check(!recipe.isValid, "strictly ordered keys")
recipe = decode(valid)!
recipe.animations!.tracks[0].keyframes[1].value = [Double.infinity, 0, 0]
check(!recipe.isValid, "finite values")
recipe = decode(valid)!
recipe.animations!.tracks[0].property = .scale
recipe.animations!.tracks[0].keyframes[0].value = [0, 1, 1]
check(!recipe.isValid, "positive nonzero scale")
recipe = decode(valid)!
recipe.animations!.tracks[0].keyframes = (0 ... 240).map { .init(time: Double($0) / 120, value: [0, 0, 0]) }
check(!recipe.isValid, "keyframe cap")
recipe = decode(valid)!
let twoKeys = recipe.animations!.tracks[0].keyframes
recipe.animations!.tracks = (0 ..< 49).map { .init(target: "part:p\($0)", property: .rotation, keyframes: twoKeys) }
check(!recipe.isValid, "track cap")
recipe.animations!.tracks = (0 ..< 18).map { .init(target: "part:p\($0)", property: .rotation, keyframes: (0 ..< 240).map { .init(time: Double($0) * 2 / 239, value: [0, 0, 0]) }) }
check(!recipe.isValid, "aggregate key cap")

recipe = decode(valid)!
recipe.animations!.tracks[0].keyframes = [.init(time: -0.0000009, value: [0, 0, 0]), .init(time: -0.0000005, value: [0, 0, 0]), .init(time: 2, value: [0, 0, 0])]
check(!recipe.isValid, "endpoint tolerance cannot admit negative intermediate key times")
let hierarchy = """
{"version":1,"base":"redo","materials":{},"parts":{},"accessories":[{"id":"child","shape":"box","material":"body","attach":"accessory:pivot","position":[1,0,0]},{"id":"pivot","shape":"group","material":"body","position":[2,0,0],"rotation":[0,0,90]}],"animations":{"version":1,"duration":2,"tracks":[{"target":"accessory:pivot","property":"rotation","keyframes":[{"time":0,"value":[0,0,0]},{"time":2,"value":[0,0,360]}]}]}}
"""
check(decode(hierarchy) != nil, "group forward parent reference")
check(decode(hierarchy.replacingOccurrences(of: "\"attach\":\"accessory:pivot\"", with: "\"attach\":\"accessory:absent\"")) == nil, "missing hierarchy parent")
check(decode(hierarchy.replacingOccurrences(of: "\"shape\":\"group\"", with: "\"shape\":\"group\",\"attach\":\"accessory:child\"")) == nil, "reject hierarchy cycle")
check(decode(hierarchy.replacingOccurrences(of: "\"shape\":\"group\"", with: "\"shape\":\"group\",\"attach\":\"accessory:pivot\"")) == nil, "reject self parent")
let interpolated = track.value(at: 1)
check(abs(interpolated[1] - 180) < 0.00001, "cubic midpoint interpolation")
check(track.value(at: 0) == [0, 0, 0] && track.value(at: 2) == [0, 360, 0], "interpolation keeps endpoints")
var eased = track
eased.keyframes[0].curve = [0, 0, 1, 0]
check(abs(eased.value(at: 1)[1] - 45) < 0.00001, "envelope interpolation applies cubic easing rather than raw time")
