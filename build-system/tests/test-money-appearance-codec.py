#!/usr/bin/env python3
"""Check wallet appearance defaults and persistence using the real Postbox codec.

Only StarGift.UniqueGift is a small stand-in; roundtrip checks do not encode a
selected gift. The production appearance model and all codec sources are used.
Run: python3 build-system/tests/test-money-appearance-codec.py
"""
from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]
POSTBOX = ROOT / "submodules/Postbox/Sources"
MURMUR = ROOT / "submodules/MurMurHash32"


def run(*args):
    subprocess.run(args, check=True, cwd=ROOT)


with tempfile.TemporaryDirectory(prefix="patchgram-postbox-codec-") as directory:
    temporary = Path(directory)
    (temporary / "module.modulemap").write_text(
        'module MurMurHash32 { header "'
        + str(MURMUR / "PublicHeaders/MurMurHash32/MurMurHash32.h")
        + '" export * }\n'
    )
    run("xcrun", "clang", "-fobjc-arc", "-c", "-I", str(MURMUR / "PublicHeaders"),
        str(MURMUR / "Sources/MurMurHash32.m"), "-o", str(temporary / "MurMurHash32.o"))

    models = (ROOT / "submodules/PatchgramPreferences/Sources/PatchgramMoneyAppearance.swift").read_text().replace("import TelegramCore\n", "")
    stub = "public enum StarGift { public struct UniqueGift: Codable, Equatable { let id: Int64 } }\n"
    fixture = """
struct AppearanceEnvelope: Codable { var moneyAppearanceByAccountJson: String }
struct Legacy: Codable { var enabled = false }
let old = CodableEntry(Legacy())!.get(PatchgramMoneyAppearance.self)!
precondition(!old.showAllBalanceButton)
precondition(old.balancePrecision == .hundredths)
precondition(!PatchgramMoneyAppearance().showAllBalanceButton)
for enabled in [false, true] {
    for precision in PatchgramMoneyBalancePrecision.allCases {
        let value = PatchgramMoneyAppearance(balancePrecision: precision, showAllBalanceButton: enabled)
        let decoded = CodableEntry(value)!.get(PatchgramMoneyAppearance.self)!
        precondition(decoded == value)
        // Settings stores each account's appearance in a JSON string inside Postbox.
        let accountValues = ["123": value]
        let json = String(decoding: try JSONEncoder().encode(accountValues), as: UTF8.self)
        let stored = CodableEntry(AppearanceEnvelope(moneyAppearanceByAccountJson: json))!
        let restored = stored.get(AppearanceEnvelope.self)!
        let restoredValues = try JSONDecoder().decode([String: PatchgramMoneyAppearance].self, from: Data(restored.moneyAppearanceByAccountJson.utf8))
        precondition(restoredValues == accountValues)
        precondition(decoded.selecting(StarGift.UniqueGift(id: 1)).showAllBalanceButton == enabled)
        precondition(decoded.clearingGift().showAllBalanceButton == enabled)
    }
}
let legacyJSON = Data(#"{"123":{"enabled":false,"balancePrecision":1}}"#.utf8)
let legacyValues = try JSONDecoder().decode([String: PatchgramMoneyAppearance].self, from: legacyJSON)
precondition(legacyValues["123"]?.showAllBalanceButton == false)
precondition(legacyValues["123"]?.balancePrecision == .tenths)
print("Real Postbox and JSON settings: missing-key default, all precision/on-off roundtrips and independent gift changes passed")
"""
    (temporary / "main.swift").write_text(models + "\n" + stub + "\n" + fixture)

    preferences = (POSTBOX / "PreferencesEntry.swift").read_text()
    preferences = preferences.split("public extension PreferencesEntry", 1)[0]
    (temporary / "PreferencesEntry.swift").write_text(preferences)
    sources = [POSTBOX / "Coding.swift", POSTBOX / "PostboxLogging.swift", POSTBOX / "ValueBoxKey.swift"]
    sources += sorted((POSTBOX / "Utils/Encoder").glob("*.swift"))
    sources += sorted((POSTBOX / "Utils/Decoder").glob("*.swift"))
    run("xcrun", "swiftc", "-swift-version", "5", "-I", str(temporary),
        *map(str, sources), str(temporary / "PreferencesEntry.swift"),
        str(temporary / "main.swift"), str(temporary / "MurMurHash32.o"),
        "-framework", "Foundation", "-o", str(temporary / "codec-check"))
    run(str(temporary / "codec-check"))
