#!/usr/bin/env python3
"""Run production account-startup and passcode migration logic against synthetic storage."""
from pathlib import Path
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
ACCOUNT = ROOT / "submodules/TelegramCore/Sources/AccountManager"
PASSCODE = ROOT / "submodules/PasscodeCore/Sources"


def run(*args, **kwargs):
    subprocess.run(list(map(str, args)), check=True, **kwargs)


with tempfile.TemporaryDirectory(prefix="patchgram-migration-safety-") as temporary:
    work = Path(temporary)

    # Compile the actual initializer's storage classification and prepare call. Fixture tables
    # supply synthetic legacy metadata; file reads, encryption and persistence are production code.
    source = (ACCOUNT / "AccountManagerImpl.swift").read_text()
    begin = source.index("        // Only a verified missing index")
    end = source.index("        let tableAccessChallengeData =", begin)
    fixture = (HERE / "AccountManagerFixture.swift").read_text()
    assert fixture.count("        // BODY") == 1
    fixture = fixture.replace("        // BODY", source[begin:end])
    atomic_main = work / "atomic-main.swift"
    atomic_main.write_text(
        (ACCOUNT / "AccountManagerAtomicStateProtection.swift").read_text()
        + "\n" + (ACCOUNT / "AccountManagerAtomicStateStorage.swift").read_text()
        + "\n" + fixture
    )
    run("xcrun", "swiftc", atomic_main, "-o", work / "atomic-tests")
    run(work / "atomic-tests", timeout=30)

    # Use the complete production credential implementation and cryptography. Only Keychain I/O
    # is replaced with MemoryStore in the fixture; the real flock runs in a temporary directory.
    signal_sources = sorted((ROOT / "submodules/SSignalKit/SwiftSignalKit/Source").glob("*.swift"))
    run("xcrun", "swiftc", "-emit-library", "-emit-module", "-module-name", "SwiftSignalKit",
        *signal_sources, "-o", work / "libSwiftSignalKit.dylib",
        "-emit-module-path", work / "SwiftSignalKit.swiftmodule")
    passcode_main = work / "main.swift"
    passcode_main.write_text((HERE / "PasscodeTests.swift").read_text())
    run("xcrun", "swiftc", "-I", work, "-L", work, "-lSwiftSignalKit",
        PASSCODE / "Passcode.swift", PASSCODE / "PasscodeCrypto.swift",
        PASSCODE / "PasscodeKeychainScope.swift", passcode_main,
        "-o", work / "passcode-tests")
    run(work / "passcode-tests", timeout=30)
