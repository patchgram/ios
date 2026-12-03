#!/usr/bin/env python3
"""Exercise the real engine-error mapping and rotation-screen presentation.

Framework boundaries are inert fixtures. No requests, keys, or transactions.
"""
from pathlib import Path
import argparse
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--engine-source', type=Path,
                    default=root / 'third-party/wallet-engine/wallet-engine',
                    help='wallet-engine source directory used by the build')
args = parser.parse_args()

def declaration(text, marker):
    start = text.index(marker)
    opening = text.index('{', start)
    depth, end = 1, opening + 1
    while depth:
        depth += (text[end] == '{') - (text[end] == '}')
        end += 1
    return text[start:end]

models = (root / 'submodules/WalletContext/Sources/WalletModels.swift').read_text()
logger = (root / 'submodules/WalletContext/Sources/WalletLogger.swift').read_text()
screen = (root / 'submodules/TelegramUI/Components/Wallet/WalletSettingsScreen/Sources/WalletSettingsScreen.swift').read_text()
error_type = declaration(models, 'enum WalletError:')
mapper = declaration(logger, 'func walletError(')
helper = ''
if 'func walletKeyRotationPreparationError(' in logger:
    helper = declaration(logger, 'func walletKeyRotationPreparationError(')
helper += '\n' + declaration(logger, 'func walletKeyRotationPreviewError(')
presentation = declaration(screen, 'private func disableBackupErrorMessage(').replace('private func', 'func', 1)
properties = sorted(set(re.findall(r'strings\.(\w+)', presentation)) - {'Wallet_Backup_RequiredBalanceText'})
strings = '\n'.join(f'let {name} = "{name}"' for name in properties)
# These diagnostics are a compatibility boundary with the pinned engine. An
# engine update changing them must update the mapper instead of silently hiding
# the reason behind a generic preparation error.
engine = (args.engine_source / 'src/engine/key_rotation.rs').read_text()
for diagnostic in re.findall(r'case "([^"]+)"|         "([^"]+)":', helper):
    value = next(part for part in diagnostic if part)
    assert value in engine, 'Engine preparation diagnostic changed: ' + value
fixture = (Path(__file__).parent / 'main.swift').read_text()
fixture = fixture.replace('// WALLET_ERROR', error_type).replace('// ERROR_MAPPING', helper + '\n' + mapper)
fixture = fixture.replace('// PRESENTATION_STRINGS', strings).replace('// ERROR_PRESENTATION', presentation)
with tempfile.TemporaryDirectory(prefix='wallet-rotation-errors-') as directory:
    folder = Path(directory)
    (folder / 'main.swift').write_text(fixture)
    subprocess.run(['xcrun', 'swiftc', str(folder / 'main.swift'), '-o', str(folder / 'tests')], check=True)
    raise SystemExit(subprocess.run([str(folder / 'tests')]).returncode)
