#!/usr/bin/env python3
"""Exercise the service's actual JSON publisher with portable Appearance and v1 fields."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
service = (root / "submodules/PatchgramSettingsUI/Sources/PatchgramSettingsProfileService.swift").read_text()
appearance = (root / "submodules/PatchgramPreferences/Sources/PatchgramProfileAppearance.swift").read_text()
method = service.split("    private static func jsonObject(", 1)[1].split("    private static func applyCommonHeaders", 1)[0]
source = appearance + '''
struct NullableInt { let value: Int32? }
struct PatchgramProfilePayload {
    let version: Int32 = 1
    var appearance: PatchgramProfileAppearance?
    let localAppearance = Data("private device resources".utf8)
    let bools = ["alwaysOffline": true]
    let ints: [String: Int32] = ["soundpadMonitorVolume": 42]
    let nullableInts = ["adminRankColor": NullableInt(value: nil), "ownerRankColor": NullableInt(value: 0x123456)]
    let strings = ["mediaOriginTargetId": "ios"]
    let stringArrays = ["suggestReactions": ["❤️"]]
    let intArrays: [String: [Int32]] = ["extendedCacheAutoRemoveExcludedKinds": [1, 2]]
}
enum Service {
    static func jsonObject(''' + method + '''
}
let json = """
{"version":1,"theme":{"builtin":1},"preferredBaseThemes":{},"accents":[],"wallpapers":[],
 "useSystemFont":true,"fontSize":2,"listsFontSize":3,"bubbleRadius":12,"auxiliaryBubbleRadius":6,
 "mergeBubbleCorners":true,"largeEmoji":true,"reduceMotion":false,"nightMode":{"mode":"system","force":false}}
"""
var appearance = try JSONDecoder().decode(PatchgramProfileAppearance.self, from: Data(json.utf8))
let object = Service.jsonObject(from: PatchgramProfilePayload(appearance: appearance))
var failures = 0
func check(_ condition: Bool, _ message: String) { if !condition { print("FAIL: " + message); failures += 1 } }
check(object["appearance"] as? [String: Any] != nil, "portable Appearance must reach publish body")
check(object["version"] as? Int == 1, "keep v1 compatibility")
check(object["localAppearance"] == nil, "never publish local resource bytes")
check((object["nullableInts"] as? [String: Any])?["adminRankColor"] is NSNull, "preserve explicit null")
check((object["nullableInts"] as? [String: Any])?["ownerRankColor"] as? Int == 0x123456, "preserve nullable color")
check((object["intArrays"] as? [String: [Int]])?["extendedCacheAutoRemoveExcludedKinds"] == [1, 2], "preserve v1 arrays")
if let sent = object["appearance"], JSONSerialization.isValidJSONObject(sent) {
    let roundTrip = try JSONDecoder().decode(PatchgramProfileAppearance.self, from: JSONSerialization.data(withJSONObject: sent))
    check(roundTrip == appearance, "Appearance survives wire encoding")
}
appearance.fontSize = 999
check(Service.jsonObject(from: PatchgramProfilePayload(appearance: appearance))["appearance"] == nil, "invalid Appearance is excluded")
check(Service.jsonObject(from: PatchgramProfilePayload(appearance: nil))["appearance"] == nil, "legacy payload has no added section")
if failures > 0 { exit(1) }; print("Profile publish JSON regressions passed")
'''
with tempfile.TemporaryDirectory(prefix="patchgram-profile-json-") as directory:
    path = Path(directory) / "main.swift"
    path.write_text(source)
    subprocess.run(["swift", str(path)], check=True)
