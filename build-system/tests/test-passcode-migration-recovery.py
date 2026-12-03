#!/usr/bin/env python3
"""Compile the actual recovery decision and passcode type against real Postbox."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
POSTBOX = ROOT / "submodules/Postbox/Sources"
ACCOUNT = ROOT / "submodules/TelegramCore/Sources/AccountManager"
MURMUR = ROOT / "submodules/MurMurHash32"

with tempfile.TemporaryDirectory(prefix="patchgram-passcode-recovery-") as directory:
    temporary = Path(directory)
    (temporary / "module.modulemap").write_text('module MurMurHash32 { header "' + str(MURMUR / "PublicHeaders/MurMurHash32/MurMurHash32.h") + '" export * }\n')
    subprocess.run(["xcrun", "clang", "-fobjc-arc", "-c", "-I", str(MURMUR / "PublicHeaders"), str(MURMUR / "Sources/MurMurHash32.m"), "-o", str(temporary / "hash.o")], check=True)
    model = (ACCOUNT / "AccountManagerMetadataTable.swift").read_text().split("public struct AuthAccountRecord", 1)[0].replace("import Postbox\n", "")
    (temporary / "Challenge.swift").write_text(model)
    # The challenge's UI kind uses these pure production digest helpers. No
    # hashing is performed by this recovery predicate, so omit its MtProtoKit API.
    digest_source = (ACCOUNT.parent / "PatchgramPasscodeDigest.swift").read_text()
    def digest_method(name):
        start = digest_source.index("    public static func " + name + "(")
        opening = digest_source.index("{", start)
        depth = 1
        end = opening + 1
        while depth:
            depth += (digest_source[end] == "{") - (digest_source[end] == "}")
            end += 1
        return digest_source[start:end]
    prefix = next(line for line in digest_source.splitlines() if 'private static let prefix =' in line)
    digest = "import Foundation\npublic enum PatchgramPasscodeDigest {\n" + prefix + "\n" + digest_method("isRecord") + "\n" + digest_method("passcodeLength") + "\n}\n"
    (temporary / "Digest.swift").write_text(digest)

    (temporary / "main.swift").write_text(Path(__file__).with_name("passcode-migration-recovery.swift").read_text())
    sources = [POSTBOX / "Coding.swift", POSTBOX / "PostboxLogging.swift", POSTBOX / "ValueBoxKey.swift"]
    sources += sorted((POSTBOX / "Utils/Encoder").glob("*.swift"))
    sources += sorted((POSTBOX / "Utils/Decoder").glob("*.swift"))
    sources += [temporary / "Digest.swift", temporary / "Challenge.swift", ACCOUNT / "AccountManagerPasscodeMigrationTestRecovery.swift", temporary / "main.swift"]
    for mode in ["debug", "release"]:
        executable = temporary / mode
        command = ["xcrun", "swiftc", "-swift-version", "5", "-I", str(temporary)]
        if mode == "debug":
            command += ["-DDEBUG"]
        subprocess.run(command + list(map(str, sources)) + [str(temporary / "hash.o"), "-framework", "Foundation", "-o", str(executable)], check=True)
        subprocess.run([str(executable)], check=True)
        if mode == "release":
            symbols = subprocess.check_output(["nm", str(executable)], text=True)
            assert "passcodeMigrationTestRecoveryChallenge" not in symbols
