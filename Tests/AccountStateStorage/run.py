#!/usr/bin/env python3
"""Run the real Foundation/CryptoKit storage code on temporary, synthetic account data."""
import pathlib
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]
sources = root / 'submodules/TelegramCore/Sources/AccountManager'
protection = (sources / 'AccountManagerAtomicStateProtection.swift').read_text()
storage = (sources / 'AccountManagerAtomicStateStorage.swift').read_text()
with tempfile.TemporaryDirectory(prefix='patchgram-storage-tests-') as work:
    main = pathlib.Path(work) / 'main.swift'
    main.write_text(protection + '\n' + storage + '\n' + (pathlib.Path(__file__).parent / 'main.swift').read_text())
    executable = pathlib.Path(work) / 'tests'
    subprocess.run(['xcrun', 'swiftc', str(main), '-o', str(executable)], check=True)
    subprocess.run([str(executable)], check=True)
