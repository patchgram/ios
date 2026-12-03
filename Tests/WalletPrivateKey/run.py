#!/usr/bin/env python3
"""Compile production Swift helpers with explicit engine FFI fixture stubs.

Rust engine tests cover key parsing/derivation. This harness exercises Swift
normalization, routing, secret comparison, and backup exclusion. --baseline
uses HEAD sources and must fail the regression fixtures before the change.
"""
from pathlib import Path
import argparse
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
parser = argparse.ArgumentParser()
parser.add_argument('--baseline', action='store_true')
args = parser.parse_args()

def source(path):
    if args.baseline:
        return subprocess.check_output(['git', 'show', 'HEAD:' + path], cwd=root, text=True)
    return (root / path).read_text()

def declaration(text, name):
    start = text.index(name)
    opening = text.index('{', start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (text[end] == '{') - (text[end] == '}')
        end += 1
    return text[start:end]

runtime = source('submodules/WalletContext/Sources/WalletEngineRuntime.swift')
backup = source('submodules/WalletContext/Sources/WalletBackup.swift')
utils = source('submodules/WalletContext/Sources/WalletUtils.swift')
production = [declaration(runtime, 'func normalizedEngineMnemonic('), declaration(backup, 'enum WalletPhraseCodec')]
for name in ['walletSecretIsValid', 'walletSecretsMatch', 'walletSecretIsRotated', 'walletSecretAnchorPublicKey', 'walletMnemonicSigningPublicKey']:
    if 'func ' + name + '(' in utils:
        production.append(declaration(utils, 'func ' + name + '('))
fixture = (Path(__file__).parent / 'main.swift').read_text()
if args.baseline:
    start = fixture.index('// NEW_HELPER_FIXTURES_BEGIN')
    end = fixture.index('// NEW_HELPER_FIXTURES_END', start)
    fixture = fixture[:start] + fixture[end:]
with tempfile.TemporaryDirectory(prefix='patchgram-private-key-') as directory:
    folder = Path(directory)
    main = folder / 'main.swift'
    main.write_text(fixture.replace('// PRODUCTION_HELPERS', '\n\n'.join(production)))
    executable = folder / 'test'
    subprocess.run(['xcrun', 'swiftc', str(main), '-o', str(executable)], check=True)
    raise SystemExit(subprocess.run([str(executable)]).returncode)
