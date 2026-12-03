#!/usr/bin/env python3
"""Pin persisted fork cache identities while adding upstream caches (host Swift)."""
from pathlib import Path
import re
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[2]
path = "submodules/TelegramCore/Sources/SyncCore/SyncCore_Namespaces.swift"
source = (subprocess.check_output(["git", "show", "1dd3e7f4:" + path], cwd=root, text=True)
          if "--upstream" in sys.argv else (root / path).read_text())
start = source.index("    public struct CachedItemCollection {")
end = source.index("\n    public struct UnorderedItemList", start)
declaration = source[start:end]
names = re.findall(r"public static let (\w+): Int8", declaration)
checks = "\n".join(f'    ("{name}", Namespaces.CachedItemCollection.{name}),' for name in names)
swift = '''import Foundation
struct Namespaces {
DECLARATION
}
let ids: [(String, Int8)] = [
CHECKS
]
func check(_ condition: Bool, _ message: String) {
    if !condition { print("FAIL: " + message); exit(1) }
}
check(Set(ids.map { $0.1 }).count == ids.count, "cache collections must have distinct identities")
check(ids.allSatisfy { $0.1 >= 0 && $0.1 < 64 }, "core collections must not overlap application collections")
let persisted: [(String, Int8)] = [
    ("patchgramVerification", 56), ("cachedCurrencyRates", 60),
    ("cachedExistingWaltBalance", 61), ("notificationRequestMessageIds", 62),
    ("cachedWalletUserAddresses", 63)
]
var cache: [Int8: String] = [:]
for (name, id) in persisted { cache[id] = name }
let byName = Dictionary(uniqueKeysWithValues: ids)
for (name, id) in persisted {
    check(byName[name] == id, "persisted collection identity changed: " + name)
}
for name in ["feed", "shareThemeBackdrops", "cachedUniqueStarGifts"] {
    guard let id = byName[name] else { print("FAIL: missing new collection " + name); exit(1) }
    cache[id] = name
}
for (name, _) in persisted {
    check(cache[byName[name]!] == name, "new upstream cache overwrote existing fork data: " + name)
}
print("PASS: existing cache identities and data survive writes to all three new upstream collections")
'''.replace("DECLARATION", declaration).replace("CHECKS", checks)
with tempfile.TemporaryDirectory(prefix="patchgram-cache-identities-") as temporary:
    main = Path(temporary) / "main.swift"
    main.write_text(swift)
    subprocess.run(["xcrun", "swift", str(main)], check=True)
