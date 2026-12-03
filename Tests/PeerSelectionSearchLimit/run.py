#!/usr/bin/env python3
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/TelegramUI/Components/PeerSelectionController/Sources/PeerSelectionControllerNode.swift').read_text()
start = source.index('chatListNode?.updateState { state in', source.index('var ignoredSelectionContainer = false'))
end = source.index('{', start) + 1
depth = 1
while depth:
    depth += (source[end] == '{') - (source[end] == '}')
    end += 1
body = source[start:end]
fixture = (Path(__file__).parent / 'main.swift').read_text()
with tempfile.TemporaryDirectory(prefix='patchgram-selection-limit-') as temporary:
    main = Path(temporary) / 'main.swift'
    main.write_text(fixture.replace('// PRODUCTION_UPDATE', body))
    binary = Path(temporary) / 'test'
    subprocess.run(['xcrun', 'swiftc', str(main), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
