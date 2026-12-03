#!/usr/bin/env python3
"""Host-only moving-voice regressions measured from actual PCM output."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory(prefix='patchgram-autotune-dynamics-') as directory:
    binary = Path(directory) / 'test'
    subprocess.run([
        'xcrun', 'clang++', '-std=c++17', '-O2', '-Wall', '-Wextra', '-Werror',
        '-fsanitize=address,undefined', '-fno-omit-frame-pointer',
        '-I' + str(root / 'submodules/PatchgramAudioPitch/PublicHeaders'),
        str(root / 'submodules/PatchgramAudioPitch/Native/PatchgramAudioDSP.cpp'),
        str(Path(__file__).parent / 'main.cpp'), '-o', str(binary)
    ], check=True)
    raise SystemExit(subprocess.run([str(binary)]).returncode)
