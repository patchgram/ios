#!/usr/bin/env python3
"""Run the real business-intro history gate with a stalled full-user response.

The iOS history-view types are replaced with small values; the production gate
is compiled verbatim. No app build, network request, or device is required.
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / "submodules/TelegramUI/Sources/ChatHistoryViewForLocation.swift").read_text()
start = source.index("                    if !isPossibleIntroLoaded")
end = source.index("\n                    if preloaded {", start)
gate = source[start:end]
fixture = (Path(__file__).parent / "main.swift").read_text()

with tempfile.TemporaryDirectory(prefix="patchgram-offline-history-") as directory:
    directory = Path(directory)
    main = directory / "main.swift"
    main.write_text(fixture.replace("// PRODUCTION_BUSINESS_INTRO_GATE", gate))
    binary = directory / "tests"
    subprocess.run(["xcrun", "swiftc", str(main), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True, timeout=5)
