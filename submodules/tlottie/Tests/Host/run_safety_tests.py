#!/usr/bin/env python3
"""Host regression for the real TLottie wrapper, with a controlled C backend."""
import pathlib
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]
cases = sys.argv[1:] or [
    "metadata", "invalid-buffers", "valid-buffers", "negative-frame", "scratch-budget",
    "status-packed", "status-strided", "exception-packed", "exception-strided", "exception-create",
]
with tempfile.TemporaryDirectory(prefix="tlottie-safety-") as directory:
    binary = str(pathlib.Path(directory) / "tests")
    subprocess.run([
        "xcrun", "clang++", "-std=c++17", "-fobjc-arc", "-fexceptions",
        "-fsanitize=undefined,float-cast-overflow", "-fno-sanitize-recover=all",
        "-Wno-nonnull", "-framework", "Foundation", "-framework", "CoreGraphics",
        "-I" + str(root / "PublicHeaders"), "-I" + str(root / "tlottie/include"),
        str(root / "TLottieAnimation.mm"), str(root / "Tests/Host/TLottieSafetyTests.mm"),
        "-o", binary,
    ], check=True)
    for case in cases:
        subprocess.run([binary, case], check=True, timeout=30)
