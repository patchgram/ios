#!/usr/bin/env python3
"""Compile the unmodified production parser sources and run local safety tests.

This is a standalone parser regression harness, not a selective app/module build.
No UIKit, fonts, generated stubs, package downloads, or test-only parser are used.
"""
import pathlib
import subprocess
import sys
import tempfile

repo = pathlib.Path(__file__).resolve().parents[2]
source = repo / "third-party/SwiftMath/Sources/MathRender"
files = ["MTMathList.swift", "MTMathListBuilder.swift", "MTMathAtomFactory.swift", "MTMathListIndex.swift", "MTUnicode.swift"]
arguments = sys.argv[1:]
optimization = "-Onone"
if "--optimized" in arguments:
    arguments.remove("--optimized")
    optimization = "-O"
with tempfile.TemporaryDirectory(prefix="math-formula-safety-") as temp:
    executable = pathlib.Path(temp) / "MathFormulaSafety"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", optimization, *[str(source / name) for name in files], str(pathlib.Path(__file__).with_name("main.swift")), "-o", str(executable)], check=True)
    result = subprocess.run([str(executable), *arguments], capture_output=True, text=True, timeout=30)
    print(result.stdout, end="")
    # Keep crash reproduction diagnostics bounded; a recursion backtrace is enormous.
    print(result.stderr[:3000], end="", file=sys.stderr)
    if result.returncode:
        print(f"Parser process exited with code {result.returncode}", file=sys.stderr)
    sys.exit(0 if result.returncode == 0 else 1)
