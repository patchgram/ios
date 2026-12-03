#!/usr/bin/env python3
from pathlib import Path
import subprocess, tempfile, shutil, plistlib
root = Path(__file__).resolve().parents[2]
source = root / 'submodules/PatchgramLegacyUI/Sources/PatchgramRedoRecipe.swift'
assert source.exists(), 'Missing validated animation schema'
with tempfile.TemporaryDirectory(prefix='redo-animation-') as temporary:
    binary = Path(temporary) / 'tests'
    subprocess.run(['xcrun', 'swiftc', str(source), str(Path(__file__).with_name('main.swift')), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
    sources = root / 'submodules/PatchgramLegacyUI/Sources'
    bundle = Path(temporary) / 'PatchgramRedo3D.bundle'
    shutil.copytree(root / 'submodules/PatchgramLegacyUI/Resources/Redo3D', bundle)
    (bundle / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': 'tests.Redo3D', 'CFBundleName': 'PatchgramRedo3D'}))
    main = Path(temporary) / 'main.swift'
    view = (sources / 'PatchgramRedo3DView.swift').read_text()
    def member(signature):
        start = view.index(signature)
        end = view.index('{', start) + 1
        depth = 1
        while depth:
            depth += (view[end] == '{') - (view[end] == '}')
            end += 1
        return view[start:end]
    methods = '\n'.join(member(signature) for signature in [
        'private var initialAngles:', 'private static var startAngles:', 'private static func sine(', 'private static func turnAnimation(',
        'private func startLoop()', 'private func stopRigLoop()', 'private func resetInteraction()', 'private func updatePlayback()', 'private func removeContent()'
    ]).replace('private ', '')
    lifecycle = Path(__file__).with_name('lifecycle.swift').read_text().replace('// METHODS', methods)
    main.write_text(Path(__file__).with_name('main.swift').read_text() + '\n' + Path(__file__).with_name('native.swift').read_text() + '\n' + lifecycle)
    subprocess.run(['xcrun', 'swiftc', '-warnings-as-errors', str(source), str(sources / 'PatchgramRedoScene.swift'), str(sources / 'PatchgramRedoBuiltinModel.swift'), str(sources / 'PatchgramRedoMesh.swift'), str(main), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
