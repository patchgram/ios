#!/usr/bin/env python3
"""Exercise production frame delivery and text-layer reconciliation on host Swift."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
UI = ROOT / 'submodules/TelegramUI/Components'

def block(source, marker):
    start = source.index(marker)
    end = source.index('{', start) + 1
    depth = 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]

renderer = (UI / 'DCTMultiAnimationRendererImpl/Sources/DCTMultiAnimationRendererImpl.swift').read_text()
text = (UI / 'InteractiveTextComponent/Sources/InteractiveTextNodeWithEntities.swift').read_text()
fixture = (Path(__file__).parent / 'main.swift').read_text()
for placeholder, body in {
    '// FRAME_DELIVERY': block(renderer, 'for target in strongSelf.targets.copyItems()'),
    '// ADDED_TARGET': block(renderer, 'func updateAddedTarget(target:'),
    '// STATE_CALLBACK': block(renderer, 'let updateStateIndex = target.updateStateCallbacks.add'),
    '// VISIBILITY': block(text, 'public var visibilityRect:'),
    '// ITEM_VISIBLE': block(text, 'private func isItemVisible('),
    '// RECONCILE': block(text, 'private func updateInteractiveContents('),
}.items():
    fixture = fixture.replace(placeholder, body)
with tempfile.TemporaryDirectory(prefix='emoji-animation-visibility-') as temporary:
    main = Path(temporary) / 'main.swift'
    main.write_text(fixture)
    binary = Path(temporary) / 'test'
    subprocess.run(['xcrun', 'swiftc', '-O', str(main), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
