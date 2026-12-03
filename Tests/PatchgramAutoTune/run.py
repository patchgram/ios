#!/usr/bin/env python3
"""Offline DSP tests against actual PCM output; no full application build."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
import re
recorder = (root / 'submodules/TelegramUI/Sources/ManagedAudioRecorder.swift').read_text()
# Resolve only the scalar capture/DSP rate expressions, retaining production values.
def rate(expression):
    expression = expression.strip()
    if expression.isdigit(): return int(expression)
    name = expression.removeprefix('Double(').removesuffix(')')
    value = re.search(r'private let ' + re.escape(name) + r'(?:\s*:\s*Int)?\s*=\s*(\d+)', recorder)
    assert value, 'Unknown recorder rate expression: ' + expression
    return int(value.group(1))
# Capture configuration and the actual argument into the audio-effect processor.
capture_expr = re.search(r'audioRecorderNativeStreamDescription\(sampleRate: (.+)\)', recorder[recorder.index('func setupAudioUnit'):]).group(1)
dsp_expr = re.search(r'sampleRate: ([^,]+),', recorder[recorder.index('func processAndDisposeAudioBuffer'):]).group(1)
capture_rate, effect_rate = rate(capture_expr), rate(dsp_expr)
with tempfile.TemporaryDirectory(prefix='patchgram-autotune-') as directory:
    binary = Path(directory) / 'test'
    subprocess.run([
        'xcrun', 'clang++', '-std=c++17', '-O2', '-Wall', '-Wextra', '-Werror',
        '-fsanitize=address,undefined', '-fno-omit-frame-pointer',
        '-DBG_RECORDER_CAPTURE_RATE=' + str(capture_rate), '-DBG_RECORDER_EFFECT_RATE=' + str(effect_rate),
        '-I' + str(root / 'submodules/PatchgramAudioPitch/PublicHeaders'),
        str(root / 'submodules/PatchgramAudioPitch/Native/PatchgramAudioDSP.cpp'),
        str(Path(__file__).parent / 'main.cpp'), '-o', str(binary)
    ], check=True)
    raise SystemExit(subprocess.run([str(binary)]).returncode)
