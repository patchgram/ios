#!/usr/bin/env python3
"""Exercise production cache settings Codable and inheritance, with a PeerId stand-in."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/TelegramCore/Sources/SyncCore/SyncCore_CacheStorageSettings.swift').read_text().replace('import Postbox\n', '')
keys = (root / 'submodules/TelegramCore/Sources/TelegramEngine/Utils/StringCodingKey.swift').read_text()
harness = source + keys + '''
public struct PeerId: Codable, Equatable { let iv: Int64 }
let decoder = JSONDecoder()
let encoder = JSONEncoder()
let legacy = try decoder.decode(AccountSpecificCacheStorageSettings.self, from: Data("{}".utf8))
precondition(!legacy.hasOverrides)
var global = CacheStorageSettings.defaultSettings
precondition(legacy.effectiveSettings(global: global) == global)
var account = legacy
account.peerStorageTimeoutExceptions = [.init(key: PeerId(iv: 42), value: 123)]
account.categoryStorageTimeoutOverrides[.groups] = 456
account.defaultCacheStorageLimitGigabytesOverride = 10
account.defaultCacheStorageTimeoutOverride = 789
precondition(account.hasOverrides)
let roundtrip = try decoder.decode(AccountSpecificCacheStorageSettings.self, from: encoder.encode(account))
precondition(roundtrip == account)
var effective = account.effectiveSettings(global: global)
precondition(effective.categoryStorageTimeout[.groups] == 456)
precondition(effective.categoryStorageTimeout[.channels] == global.categoryStorageTimeout[.channels])
precondition(effective.defaultCacheStorageLimitGigabytes == 10)
precondition(effective.defaultCacheStorageTimeout == 789)
global.categoryStorageTimeout[.groups] = 999
global.categoryStorageTimeout[.channels] = 888
global.defaultCacheStorageLimitGigabytes = 20
effective = account.effectiveSettings(global: global)
precondition(effective.categoryStorageTimeout[.groups] == 456)
precondition(effective.categoryStorageTimeout[.channels] == 888)
precondition(effective.defaultCacheStorageLimitGigabytes == 10)
let otherAccount = AccountSpecificCacheStorageSettings.defaultSettings
precondition(otherAccount.effectiveSettings(global: global) == global)
let reset = account.withClearedOverrides()
precondition(!reset.hasOverrides)
precondition(reset.peerStorageTimeoutExceptions == account.peerStorageTimeoutExceptions)
precondition(reset.effectiveSettings(global: global) == global)
let resetRoundtrip = try decoder.decode(AccountSpecificCacheStorageSettings.self, from: encoder.encode(reset))
precondition(resetRoundtrip == reset)
// Old account data containing exceptions must still inherit all global settings.
let legacyExceptions = try encoder.encode(["peerStorageTimeoutExceptionsJson": Data("[{\\"key\\":{\\"iv\\":42},\\"value\\":123}]".utf8)])
let restored = try decoder.decode(AccountSpecificCacheStorageSettings.self, from: legacyExceptions)
precondition(restored.peerStorageTimeoutExceptions == account.peerStorageTimeoutExceptions)
precondition(!restored.hasOverrides)
account.categoryStorageTimeoutOverrides[.groups] = nil
precondition(account.effectiveSettings(global: global).categoryStorageTimeout[.groups] == 999)
print("PASS: cache settings legacy decoding, round trip, per-field inheritance, account isolation and reset")
'''
with tempfile.TemporaryDirectory(prefix='pg-cache-settings-') as directory:
    path = Path(directory)
    (path / 'main.swift').write_text(harness)
    subprocess.run(['xcrun', 'swiftc', str(path / 'main.swift'), '-o', str(path / 'test')], check=True)
    subprocess.run([str(path / 'test')], check=True)
