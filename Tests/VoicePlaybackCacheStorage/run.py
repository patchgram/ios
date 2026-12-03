#!/usr/bin/env python3
"""Compile the production storage and exercise real macOS files and xattrs."""
import pathlib
import subprocess
import tempfile

directory = pathlib.Path(__file__).resolve().parent
root = directory.parents[1]
with tempfile.TemporaryDirectory(prefix='voice-playback-tests-') as work:
    executable = pathlib.Path(work) / 'tests'
    subprocess.run([
        'xcrun', 'swiftc',
        str(root / 'submodules/MediaResources/Sources/VoicePlaybackCacheStorage.swift'),
        str(directory / 'main.swift'), '-o', str(executable)
    ], check=True)
    subprocess.run([str(executable)], check=True)
