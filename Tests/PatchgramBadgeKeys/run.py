#!/usr/bin/env python3
"""The badge feed's keys: the production hash, key store and feed session against a file-backed Postbox stub.

Every scenario step is its own process, as a launch is: the in-memory memo is process-wide, so only what reached the
stub's file survives. The production C implementation runs behind a counter, once optimized and once not.
"""
from pathlib import Path
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
tests = Path(__file__).resolve().parent
peers = root / "submodules/TelegramCore/Sources/TelegramEngine/Peers"
hash_module = root / "submodules/PatchgramBadgeHash"


def run(*arguments):
    subprocess.run([str(argument) for argument in arguments], check=True)


with tempfile.TemporaryDirectory(prefix="patchgram-badge-keys-") as directory:
    build = Path(directory)
    signal_kit = sorted((root / "submodules/SSignalKit/SwiftSignalKit/Source").glob("*.swift"))
    run("swiftc", "-emit-library", "-static", "-emit-module", "-module-name", "SwiftSignalKit", *signal_kit, "-o", build / "libSwiftSignalKit.a", "-emit-module-path", build / "SwiftSignalKit.swiftmodule")

    (build / "module").mkdir()
    (build / "module/module.modulemap").write_text(f'module PatchgramBadgeHash {{ header "{tests / "CountingHash.h"}" export * }}\n')
    includes = ["-I", hash_module / "PublicHeaders", "-I", hash_module / "Vendor/argon2/include", "-I", hash_module / "Vendor/argon2/src"]
    argon2 = hash_module / "Vendor/argon2/src"
    c_sources = [hash_module / "Sources/PatchgramBadgeHash.c", argon2 / "argon2.c", argon2 / "core.c", argon2 / "encoding.c", argon2 / "ref.c", argon2 / "blake2/blake2b.c"]

    verification = (peers / "PatchgramVerification.swift").read_text()
    verification = verification[:verification.index("struct PatchgramVerificationSnapshot:")].replace("import Postbox\n", "")
    (build / "Verification.swift").write_text(verification)
    feed = Path(os.environ.get("PATCHGRAM_BADGE_FEED_SOURCE", peers / "PatchgramPublicBadgeFeed.swift")).read_text()
    (build / "Feed.swift").write_text(feed.replace("import Postbox\n", ""))
    swift_sources = [build / "Verification.swift", build / "Feed.swift", peers / "PatchgramBadgeKeyStore.swift", tests / "Stubs.swift", tests / "main.swift"]

    for optimization in ["-O0", "-O2"]:
        objects = []
        for source in c_sources:
            objects.append(build / f"{source.stem}{optimization}.o")
            run("xcrun", "clang", "-c", optimization, "-DARGON2_NO_THREADS", "-Dpatchgram_badge_hash=patchgram_badge_hash_production", *includes, source, "-o", objects[-1])
        objects.append(build / f"counting{optimization}.o")
        run("xcrun", "clang", "-c", "-O2", tests / "CountingHash.c", "-o", objects[-1])
        executable = build / f"tests{optimization}"
        run("swiftc", "-swift-version", "5", "-I", build, "-I", build / "module", "-L", build, "-lSwiftSignalKit", *swift_sources, *objects, "-o", executable)
        # Some macOS builds kill a freshly linked binary whose ad hoc signature is stale.
        subprocess.run(["codesign", "-f", "-s", "-", str(executable)], check=False, stderr=subprocess.DEVNULL)
        print(f"== hash built with {optimization}", flush=True)
        state = build / f"state{optimization}"
        state.mkdir()
        for step in ["pure", "first", "relaunch", "revoke", "rotate", "after-rotation", "damaged", "oversized", "wrong-key", "reset", "after-reset", "supersede", "strangers", "test-account"]:
            run(executable, step, state)
