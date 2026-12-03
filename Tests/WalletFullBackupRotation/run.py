#!/usr/bin/env python3
"""Run production Swift rotation routing/material validation with inert FFI boundaries."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
def declaration(text, marker):
    start = text.index(marker)
    opening = text.index('{', start)
    depth, end = 1, opening + 1
    while depth:
        depth += (text[end] == '{') - (text[end] == '}')
        end += 1
    return text[start:end]
models = (root / 'submodules/WalletContext/Sources/WalletModels.swift').read_text()
runtime = (root / 'submodules/WalletContext/Sources/WalletEngineRuntime.swift').read_text()
operations = (root / 'submodules/WalletContext/Sources/WalletOperations.swift').read_text()
fixture = (Path(__file__).parent / 'main.swift').read_text()
for marker, source, name in [
    ('// MODEL', models, 'struct PreparedBackupDisable:'),
    ('// RUNTIME', runtime, 'func prepareKeyRotation('),
    ('// MATERIAL', operations, 'private func prepareBackupDisableMaterial('),
]:
    fixture = fixture.replace(marker, declaration(source, name).replace('private func', 'func', 1))
# A fee-only refresh must preserve the representation selected during preparation;
# resuming a journal must never assume its historical chain is recoverable.
refresh = declaration(operations, 'private func refreshBackupDisableMaterial(')
assert 'requiresFullBackup: prepared.requiresFullBackup' in refresh
prepare = declaration(operations, 'func prepareDisableBackup(updateSecretPhrase: Bool,')
assert 'requiresFullBackup: detectPrivateKey(words: words)' in prepare
assert 'guard !fullBackup || (updateSecretPhrase && info.isPrivateKey)' in prepare
with tempfile.TemporaryDirectory(prefix='wallet-full-backup-') as directory:
    folder = Path(directory)
    source = folder / 'main.swift'
    source.write_text(fixture)
    subprocess.run(['xcrun', 'swiftc', '-parse-as-library', str(source), '-o', str(folder / 'tests')], check=True)
    raise SystemExit(subprocess.run([str(folder / 'tests')]).returncode)
