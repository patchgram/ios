#!/usr/bin/env python3
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = root / 'submodules/WebUI/Sources/WebAppPeerRequest.swift'
if not source.exists():
    raise SystemExit('FAIL: mini-app peer-request lifecycle is not implemented')
with tempfile.TemporaryDirectory(prefix='patchgram-peer-request-') as temporary:
    binary = Path(temporary) / 'test'
    subprocess.run(['xcrun', 'swiftc', str(source), str(Path(__file__).parent / 'main.swift'), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
