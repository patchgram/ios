#!/usr/bin/env python3
"""Compile the production round-video origin reader and spoofer with their fixtures and run them on the Mac."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = root / "submodules/TelegramCore/Sources/PatchgramRoundVideoOrigin.swift"
spoof = root / "submodules/TelegramCore/Sources/PatchgramRoundVideoSpoof.swift"
fixture = Path(__file__).parent / "main.swift"
with tempfile.TemporaryDirectory(prefix="round-video-origin-") as temporary:
    binary = Path(temporary) / "round-video-origin"
    subprocess.run(["xcrun", "swiftc", "-O", str(source), str(spoof), str(fixture), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
