#!/usr/bin/env python3
"""Exercise the production activation selector with inert persisted-record fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/WalletContext/Sources/WalletEngineRuntime.swift').read_text()
start = source.index('func walletActivationSigningKeys(')
end = source.index('\n}\n', start) + 2
fixture = (Path(__file__).parent / 'main.swift').read_text()
with tempfile.TemporaryDirectory(prefix='wallet-rotation-recovery-') as directory:
    path = Path(directory)
    (path / 'main.swift').write_text(fixture.replace('// PRODUCTION_SELECTOR', source[start:end]))
    subprocess.run(['xcrun', 'swiftc', str(path / 'main.swift'), '-o', str(path / 'test')], check=True)
    raise SystemExit(subprocess.run([str(path / 'test')]).returncode)
