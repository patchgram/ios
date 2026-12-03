#!/usr/bin/env python3
"""Execute production common merge/history functions with narrow message-model stand-ins."""
from pathlib import Path
import subprocess, tempfile, sys
root = Path(__file__).resolve().parents[2]
def read(path):
    return subprocess.check_output(['git', 'show', 'ca1ff13ab4:' + path], cwd=root, text=True) if '--baseline' in sys.argv else (root / path).read_text()
merge = read('submodules/TelegramCore/Sources/State/ServerMessageMerge.swift').replace('import Postbox', '')
helper = read('submodules/TelegramCore/Sources/State/PatchgramExtendedState.swift')
helper = helper[helper.index('func patchgramEditHistoryAttributes('):]
helper = helper[:helper.index('\n}') + 2]
fixture = (Path(__file__).parent / 'main.swift').read_text()
with tempfile.TemporaryDirectory(prefix='server-message-history-') as directory:
    path = Path(directory) / 'main.swift'
    path.write_text(fixture.replace('// PRODUCTION', merge + '\n' + helper))
    subprocess.run(['xcrun', 'swift', str(path)], check=True)
# Both entry points must use the common merge; replay must not append history a second time.
replay = (root / 'submodules/TelegramCore/Sources/State/AccountStateManagementUtils.swift').read_text()
feed = (root / 'submodules/TelegramCore/Sources/TelegramEngine/Feed/FeedPageStorage.swift').read_text()
assert 'patchgramEditHistoryAttributes(' not in replay
assert 'mergedServerMessageUpdate(previous:' in replay and 'mergedServerMessageUpdate(previous:' in feed
