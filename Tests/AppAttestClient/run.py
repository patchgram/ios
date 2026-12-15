#!/usr/bin/env python3
"""Compile actual production code; replace only unavailable DeviceCheck boundary."""
import pathlib, subprocess, tempfile, sys
root = pathlib.Path(__file__).resolve().parents[2]
tests = pathlib.Path(__file__).resolve().parent
with tempfile.TemporaryDirectory(prefix='patchgram-app-attest-') as directory:
    build = pathlib.Path(directory)
    subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-emit-module', '-emit-library', '-module-name', 'DeviceCheck', str(tests / 'DeviceCheck.swift'), '-o', str(build / 'libDeviceCheck.dylib'), '-emit-module-path', str(build / 'DeviceCheck.swiftmodule')], check=True)
    sources = [str(root / 'submodules/PatchgramLegacyUI/Sources/PatchgramAppAttest.swift')]
    helper = root / 'submodules/PatchgramLegacyUI/Sources/PatchgramPremiumRequestQueue.swift'
    if helper.exists(): sources.append(str(helper))
    sources.append(str(root / 'submodules/PatchgramLegacyUI/Sources/PatchgramPremiumIdleCheck.swift'))
    configuration = build / 'PatchgramBuildConfiguration.swift'
    subprocess.run(['python3', str(root / 'build-system/Make/PatchgramConfiguration.py'), str(root / 'build-system/template_minimal_development_configuration.json'), str(configuration)], check=True)
    for module in ['SwiftSignalKit', 'TelegramCore']:
        subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-emit-module', '-emit-library', '-module-name', module, str(tests / (module + '.swift')), *([str(root / 'submodules/TelegramCore/Sources/PatchgramPremiumLease.swift'), str(root / 'submodules/TelegramCore/Sources/PatchgramConst.swift'), str(configuration)] if module == 'TelegramCore' else []), '-o', str(build / ('lib' + module + '.dylib')), '-emit-module-path', str(build / (module + '.swiftmodule'))], check=True)
    sources.extend([str(root / 'submodules/PatchgramLegacyUI/Sources/PatchgramPremiumManager.swift'), str(tests / 'ManagerBoundaries.swift')])
    subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-warnings-as-errors', '-lSwiftSignalKit', '-lTelegramCore', '-I', directory, '-L', directory, '-lDeviceCheck', '-Xlinker', '-rpath', '-Xlinker', directory, *sources, str(tests / 'main.swift'), '-o', str(build / 'tests')], check=True)
    subprocess.run([str(build / 'tests'), *sys.argv[1:]], check=True)
