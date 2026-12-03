#!/usr/bin/env python3
"""Compile real DTO/mapping against Foundation-only native boundary types."""
from pathlib import Path
import subprocess
import tempfile

here = Path(__file__).resolve().parent
root = here.parents[1]
sources = root / 'submodules/PatchgramPreferences/Sources'
with tempfile.TemporaryDirectory(prefix='patchgram-appearance-') as directory:
    temporary = Path(directory)
    mapping = temporary / 'Mapping.swift'
    # TelegramCore is the only unavailable import. No production implementation is rewritten.
    mapping.write_text((sources / 'PatchgramProfileAppearanceMapping.swift').read_text().replace('import TelegramCore\n', '').replace('import TelegramUIPreferences\n', ''))
    dto = temporary / 'Appearance.swift'
    dto.write_text((sources / 'PatchgramProfileAppearance.swift').read_text())
    binary = temporary / 'appearance-tests'
    # Compile real Postbox codecs, including the RawObjectData special cases.
    hash_directory = temporary / 'MurMurHash32'
    hash_directory.mkdir()
    header = root / 'submodules/MurMurHash32/PublicHeaders/MurMurHash32/MurMurHash32.h'
    (hash_directory / 'module.modulemap').write_text('module MurMurHash32 { header "' + str(header) + '" export * }\n')
    hash_object = temporary / 'hash.o'
    subprocess.run(['xcrun', 'clang', '-mmacosx-version-min=14.0', '-c', '-I', str(root / 'submodules/MurMurHash32/PublicHeaders'), str(root / 'submodules/MurMurHash32/Sources/MurMurHash32.m'), '-o', str(hash_object)], check=True)
    native_sources = [root / 'submodules/Postbox/Sources/Coding.swift']
    native_sources += sorted((root / 'submodules/Postbox/Sources/Utils/Encoder').glob('*.swift'))
    native_sources += sorted((root / 'submodules/Postbox/Sources/Utils/Decoder').glob('*.swift'))
    subprocess.run(['swiftc', '-I', str(temporary), '-o', str(binary), str(here / 'NativeTypes.swift'),
                    str(dto), str(mapping), *map(str, native_sources), str(hash_object), str(here / 'main.swift')], check=True)
    subprocess.run([str(binary)], check=True)
