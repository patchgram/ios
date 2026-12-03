#!/usr/bin/env python3
"""Exercise the production gesture gate and camera predicate with input DTOs."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/ChatListUI/Sources/ChatListControllerNode.swift').read_text()
start = source.index('        let canOpenStoryCamera =')
end = source.index('        let hasLiveStream =', start)
predicate = source[start:end]
gate = source.split('guard let self, self.availableFilters.count > 1 || (', 1)[1].split(') else {', 1)[0]
gate = 'self.availableFilters.count > 1 || (' + gate + ')'
fixture = (Path(__file__).parent / 'main.swift').read_text()
with tempfile.TemporaryDirectory(prefix='patchgram-story-swipe-') as temporary:
    main = Path(temporary) / 'main.swift'
    main.write_text(fixture.replace('/* GESTURE_AVAILABILITY */', gate).replace('// CAMERA_PREDICATE', predicate))
    binary = Path(temporary) / 'test'
    subprocess.run(['xcrun', 'swiftc', str(main), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
