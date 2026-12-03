#!/usr/bin/env python3
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory(prefix='voice-playback-checkpoint-') as folder:
    executable = Path(folder) / 'tests'
    subprocess.run(['xcrun', 'swiftc', str(root / 'submodules/MediaResources/Sources/VoicePlaybackCheckpoint.swift'), str(Path(__file__).parent / 'main.swift'), '-o', str(executable)], check=True)
    subprocess.run([str(executable)], check=True)
