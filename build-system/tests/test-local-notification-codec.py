#!/usr/bin/env python3
"""Exercise production notification models with the real Postbox codec on macOS.

No codec mocks or JSON stand-ins are used. Only the unrelated relatedResources
extension of PreferencesEntry is omitted, avoiding a dependency on media storage.
Run: python3 build-system/tests/test-local-notification-codec.py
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

    models = (ROOT / "submodules/TelegramCore/Sources/PatchgramLocalNotifications.swift").read_text()
    models = models.split("private final class PatchgramLocalNotificationCache", 1)[0]
    models = models.replace("import Postbox\n", "")
    fixture = Path(__file__).with_name("local-notification-codec.swift").read_text()
    (temporary / "main.swift").write_text(models + "\n" + fixture)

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
