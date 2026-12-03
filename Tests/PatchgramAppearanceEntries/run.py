"""Validate every Appearance case's production stable ID, including hidden/optional rows."""
from pathlib import Path
import re
from collections import defaultdict
root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/PatchgramSettingsUI/Sources/PatchgramSettingsController.swift').read_text()
start = source.index('private enum PatchgramAppearanceEntry:')
end = source.index('    static func <', start)
entry = source[start:end]
cases = re.findall(r'^    case (\w+)', entry[:entry.index('    var section:')], re.M)
body = entry[entry.index('    var stableId:'):entry.index('    private var sortIndex:')]
ids = re.findall(r'case \.(\w+):\s*return (-?\d+)', body)
assert set(cases) == {name for name, _ in ids}, 'Test must cover all Appearance entry cases'
by_id = defaultdict(list)
for name, value in ids:
    by_id[int(value)].append(name)
collisions = {value: names for value, names in by_id.items() if len(names) > 1}
assert not collisions, f'Duplicate Appearance stable IDs: {collisions}'
print(f'PASS: all {len(cases)} Appearance cases have unique stable IDs')
