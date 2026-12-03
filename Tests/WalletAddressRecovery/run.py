#!/usr/bin/env python3
"""Exercise production import/export gates with a controlled engine/network boundary.

Rust tests cover real BIP-39 derivation, TON addresses and encrypted history.
This harness covers Swift routing, canonicalization and pre/post-recovery checks.
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]

def declaration(text, name):
    start = text.index(name)
    opening = text.index('{', start)
    depth, end = 1, opening + 1
    while depth:
        depth += (text[end] == '{') - (text[end] == '}')
        end += 1
    return text[start:end]

runtime = (root / 'submodules/WalletContext/Sources/WalletEngineRuntime.swift').read_text()
utils = (root / 'submodules/WalletContext/Sources/WalletUtils.swift').read_text()
source = (root / 'submodules/WalletContext/Sources/WalletAddressRecovery.swift').read_text().replace('import WalletEngineFFI\n', '')
source += '\n' + declaration(runtime, 'func normalizedEngineMnemonic(')
source += '\n' + declaration(runtime, 'func walletEngineAddressesEqual(')
for name in ('walletSecretIsValid', 'walletSecretsMatch', 'walletSecretAnchorPublicKey', 'walletMnemonicSigningPublicKey'):
    source += '\n' + declaration(utils, 'func ' + name + '(')
with tempfile.TemporaryDirectory(prefix='wallet-address-recovery-') as directory:
    folder = Path(directory)
    production = folder / 'Production.swift'
    production.write_text(source)
    executable = folder / 'tests'
    subprocess.run(['xcrun', 'swiftc', '-parse-as-library', str(production), str(Path(__file__).parent / 'main.swift'), '-o', str(executable)], check=True)
    raise SystemExit(subprocess.run([str(executable)]).returncode)
