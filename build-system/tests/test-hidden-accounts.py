#!/usr/bin/env python3
"""Hidden accounts: the per-account place, and the migration from the one mode that applied to all of them."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = root / 'submodules/PatchgramPreferences/Sources/PatchgramAccountHiding.swift'
checks = '''
func require(_ value: Bool, _ line: Int = #line) { precondition(value, "line \\(line)") }

// Nothing stored under the new key: the old mode decides, and its default was "full".
let full = PatchgramHiddenAccounts(storedIds: [1, 2], storedMenuIds: nil, legacyMode: "full")
require(full.hiding(of: 1) == .everywhere && full.hiding(of: 2) == .everywhere && full.hiding(of: 3) == nil)
require(PatchgramHiddenAccounts(storedIds: [1, 2], storedMenuIds: nil, legacyMode: nil) == full)
require(PatchgramHiddenAccounts(storedIds: [1, 2], storedMenuIds: nil, legacyMode: "unknown") == full)
let inSettings = PatchgramHiddenAccounts(storedIds: [1, 2], storedMenuIds: nil, legacyMode: "inSettings")
require(inSettings.hiding(of: 1) == .inSettings && inSettings.hiding(of: 2) == .inSettings)

// Once stored, the new key wins, an empty one too.
require(PatchgramHiddenAccounts(storedIds: [1, 2], storedMenuIds: [], legacyMode: nil) == inSettings)
let mixed = PatchgramHiddenAccounts(storedIds: [1, 2], storedMenuIds: [2], legacyMode: "full")
require(mixed.hiding(of: 1) == .inSettings && mixed.hiding(of: 2) == .everywhere)
// An account that is not hidden is never missing from the menu.
require(PatchgramHiddenAccounts(storedIds: [1], storedMenuIds: [1, 9], legacyMode: nil).menuIds == [1])

var accounts = PatchgramHiddenAccounts(ids: [], menuIds: [])
accounts.set(.everywhere, for: [1, 2])
accounts.set(.inSettings, for: [2, 3])
require(accounts.hiding(of: 1) == .everywhere && accounts.hiding(of: 2) == .inSettings && accounts.hiding(of: 3) == .inSettings)
accounts.set(nil, for: [1, 2])
require(accounts == PatchgramHiddenAccounts(ids: [3], menuIds: []))
print("PASS: hidden accounts")
'''
with tempfile.TemporaryDirectory(prefix='pg-hidden-accounts-') as temp:
    temp = Path(temp)
    (temp / 'main.swift').write_text(checks)
    subprocess.run(['xcrun', 'swiftc', str(source), str(temp / 'main.swift'), '-o', str(temp / 'check')], check=True)
    subprocess.run([str(temp / 'check')], check=True)
