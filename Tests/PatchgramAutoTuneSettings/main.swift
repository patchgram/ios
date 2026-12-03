import Foundation

let legacy = try JSONDecoder().decode(PatchgramSettings.self, from: Data("{}".utf8))
precondition(legacy == PatchgramSettings())
precondition(!legacy.voiceAutoTuneEnabled && !legacy.callAutoTuneEnabled)
precondition(legacy.voiceAutoTuneStrength == 100 && legacy.callAutoTuneStrength == 100)
let invalid = try JSONDecoder().decode(PatchgramSettings.self, from: Data("""
{"voiceAutoTuneKey":-1,"voiceAutoTuneScale":99,"voiceAutoTuneStrength":-50,"callAutoTuneKey":99,"callAutoTuneScale":-1,"callAutoTuneStrength":150}
""".utf8))
precondition(invalid.voiceAutoTuneKey == 0 && invalid.callAutoTuneKey == 11)
precondition(invalid.voiceAutoTuneScale == 2 && invalid.callAutoTuneScale == 0)
precondition(invalid.voiceAutoTuneStrength == 0 && invalid.callAutoTuneStrength == 100)
let configured = legacy.withUpdatedVoiceAutoTuneEnabled(true).withUpdatedVoiceAutoTuneKey(9).withUpdatedVoiceAutoTuneScale(1).withUpdatedVoiceAutoTuneStrength(75).withUpdatedCallAutoTuneEnabled(true).withUpdatedCallAutoTuneKey(3).withUpdatedCallAutoTuneScale(2).withUpdatedCallAutoTuneStrength(50)
let roundTrip = try JSONDecoder().decode(PatchgramSettings.self, from: JSONEncoder().encode(configured))
precondition(roundTrip == configured)
precondition(configured != legacy)
precondition(configured.withUpdatedVoiceAutoTuneEnabled(false) != configured)
precondition(configured.withUpdatedVoiceAutoTuneKey(2) != configured)
precondition(configured.withUpdatedVoiceAutoTuneScale(0) != configured)
precondition(configured.withUpdatedVoiceAutoTuneStrength(0) != configured)
precondition(configured.withUpdatedCallAutoTuneEnabled(false) != configured)
precondition(configured.withUpdatedCallAutoTuneKey(2) != configured)
precondition(configured.withUpdatedCallAutoTuneScale(0) != configured)
precondition(configured.withUpdatedCallAutoTuneStrength(0) != configured)
precondition(configured.withUpdatedVoiceAutoTuneKey(12).voiceAutoTuneKey == 11)
precondition(configured.withUpdatedVoiceAutoTuneScale(-1).voiceAutoTuneScale == 0)
precondition(configured.withUpdatedVoiceAutoTuneStrength(101).voiceAutoTuneStrength == 100)
precondition(configured.withUpdatedCallAutoTuneKey(-1).callAutoTuneKey == 0)
precondition(configured.withUpdatedCallAutoTuneScale(3).callAutoTuneScale == 2)
precondition(configured.withUpdatedCallAutoTuneStrength(-1).callAutoTuneStrength == 0)
precondition(PatchgramRuntime.effectiveVoiceAutoTuneStrength == 0)
precondition(PatchgramRuntime.effectiveCallAutoTuneStrength == 0)
PatchgramRuntime.voiceAutoTuneEnabled = true
PatchgramRuntime.callAutoTuneEnabled = true
precondition(PatchgramRuntime.effectiveVoiceAutoTuneStrength == 100)
precondition(PatchgramRuntime.effectiveCallAutoTuneStrength == 0)
PatchgramRuntime.premium = true
precondition(PatchgramRuntime.effectiveCallAutoTuneStrength == 100)
PatchgramRuntime.callAutoTuneStrength = -1
PatchgramRuntime.voiceAutoTuneStrength = 101
precondition(PatchgramRuntime.effectiveCallAutoTuneStrength == 0)
precondition(PatchgramRuntime.effectiveVoiceAutoTuneStrength == 100)
PatchgramRuntime.callAutoTuneKey = 99
PatchgramRuntime.voiceAutoTuneKey = -1
PatchgramRuntime.callAutoTuneScale = -1
PatchgramRuntime.voiceAutoTuneScale = 99
precondition(PatchgramRuntime.callAutoTuneKey == 11 && PatchgramRuntime.voiceAutoTuneKey == 0)
precondition(PatchgramRuntime.callAutoTuneScale == 0 && PatchgramRuntime.voiceAutoTuneScale == 2)
PatchgramRuntime.premium = false
precondition(!PatchgramRuntime.callAutoTuneEnabled)
PatchgramRuntime.premium = true
precondition(PatchgramRuntime.callAutoTuneEnabled)
print("PASS: legacy defaults, persistence, equality, bounds, independent scopes and call entitlement")

let revision = PatchgramRuntime.callVoiceEffectsUpdatedSignal.value
PatchgramRuntime.callAutoTuneKey = 11
PatchgramRuntime.callAutoTuneScale = 0
PatchgramRuntime.callAutoTuneStrength = -2
PatchgramRuntime.callAutoTuneEnabled = true
precondition(PatchgramRuntime.callVoiceEffectsUpdatedSignal.value == revision)
PatchgramRuntime.callAutoTuneKey = 5
PatchgramRuntime.callAutoTuneScale = 1
PatchgramRuntime.callAutoTuneStrength = 25
PatchgramRuntime.callAutoTuneEnabled = false
PatchgramRuntime.callPitch = 5
PatchgramRuntime.customCallPitchEnabled = true
precondition(PatchgramRuntime.callVoiceEffectsUpdatedSignal.value == revision + 6)
PatchgramRuntime.callPitch = 5
PatchgramRuntime.customCallPitchEnabled = true
precondition(PatchgramRuntime.callVoiceEffectsUpdatedSignal.value == revision + 6)
print("PASS: active call revisions fire only for actual effect changes")
