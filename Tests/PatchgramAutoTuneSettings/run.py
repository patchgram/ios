#!/usr/bin/env python3
"""Compile production autotune settings/runtime fragments without app dependencies."""
from pathlib import Path
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
settings = (root / 'submodules/PatchgramPreferences/Sources/PatchgramSettings.swift').read_text()
runtime = (root / 'submodules/TelegramCore/Sources/PatchgramRuntime.swift').read_text()
fields = [scope + 'AutoTune' + field for scope in ('voice', 'call') for field in ('Enabled', 'Key', 'Scale', 'Strength')]
for field in fields:
    assert f'public var {field}:' in settings, f'Missing persisted field: {field}'

def lines_with(prefix):
    return '\n'.join(line for line in settings.splitlines() if any(prefix(field) in line for field in fields))

properties = lines_with(lambda f: f'public var {f}:')
decodes = '\n'.join(line for line in settings.splitlines() if 'decodeIfPresent' in line and any(f'self.{field} =' in line for field in fields))
encodes = lines_with(lambda f: f'try container.encode(self.{f},')
equalities = lines_with(lambda f: f'&& lhs.{f} == rhs.{f}')
updates = '\n'.join(re.search(r'    public func withUpdated' + field[0].upper() + field[1:] + r'\([^}]+\n    }', settings).group() for field in fields)
assert len(decodes.splitlines()) == len(fields)
assert len(encodes.splitlines()) == len(fields)
assert len(equalities.splitlines()) == len(fields)
runtime_parts = runtime[runtime.index('    public static var voiceAutoTuneEnabled:'):runtime.index('    // "Messages > Other > Original date of forwards"')]
runtime_parts += runtime[runtime.index('    private static var callAutoTuneEnabledValue'):runtime.index('    // "Calls — Soundpad"')]
runtime_parts += runtime[runtime.index('    private static var callVoiceEffectsRevision:'):runtime.index('    // The pitch value actually applied to a call')]
source = '''import Foundation
struct NoError: Error {}
struct Signal<Value, Failure: Error> { let value: Value }
final class ValuePromise<Value> {
    var value: Value
    init(_ value: Value, ignoreRepeated: Bool) { self.value = value }
    func get() -> Signal<Value, NoError> { Signal(value: value) }
    func set(_ value: Value) { self.value = value }
}
struct StringCodingKey: CodingKey, ExpressibleByStringLiteral {
    var stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
    init(stringLiteral value: String) { self.stringValue = value }
}
struct PatchgramSettings: Codable, Equatable {
''' + properties + '''
    init() {}
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
''' + decodes + '''
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
''' + encodes + '''
    }
    static func ==(lhs: Self, rhs: Self) -> Bool { return true
''' + equalities + '\n    }\n' + updates + '''
}
enum PatchgramRuntime {
    enum Feature { case calls }
    static var premium = false
    static func hasPremiumFeature(_ feature: Feature) -> Bool { premium }
''' + runtime_parts + '\n}\n'
with tempfile.TemporaryDirectory(prefix='autotune-settings-') as directory:
    path = Path(directory)
    (path / 'Production.swift').write_text(source)
    executable = path / 'tests'
    subprocess.run(['xcrun', 'swiftc', str(path / 'Production.swift'), str(Path(__file__).parent / 'main.swift'), '-o', str(executable)], check=True)
    subprocess.run([str(executable)], check=True)

# The list diff uses stableId and section ordering; new rows must retain their UI order.
ui = (root / 'submodules/PatchgramSettingsUI/Sources/PatchgramSettingsController.swift').read_text()
for name, preceding in [('PatchgramAppearanceEntry', 'roundVideoPitchInfo'), ('PatchgramRecordSettingsEntry', 'customPitchFooter')]:
    entry = ui.split(f'private enum {name}:', 1)[1].split('    static func <', 1)[0]
    stable = entry.split('    var stableId:', 1)[1]
    ids = {case: int(value) for case, value in re.findall(r'case \.(\w+):\s*return (-?\d+)', stable)}
    new_cases = ['autoTune', 'autoTuneKey', 'autoTuneScale', 'autoTuneStrength', 'autoTuneInfo']
    new_ids = [ids[case] for case in new_cases]
    assert ids[preceding] < new_ids[0]
    assert new_ids == sorted(set(new_ids))
    assert not set(new_ids).intersection(value for case, value in ids.items() if case not in new_cases)
print('PASS: autotune row identities and ordering')
