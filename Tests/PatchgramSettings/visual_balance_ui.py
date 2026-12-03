#!/usr/bin/env python3
"""Exercise actual Accounts row/transaction gates for all master/Money choices."""
from pathlib import Path
import json
import re
from types import SimpleNamespace

root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/PatchgramSettingsUI/Sources/PatchgramSettingsController.swift').read_text()
for row, name, action in [
    ('myProfileHideVisualBalance', 'hideMyProfileVisualBalance', 'updateHideMyProfileVisualBalance'),
    ('otherProfileHideVisualBalance', 'hideOtherProfilesVisualBalance', 'updateHideOtherProfilesVisualBalance'),
]:
    match = re.search(r'entries.append\(\.' + row + r'\(settings\.' + name + r', (.*)\)\)', source)
    assert match, row
    gate = match.group(1)
    action_start = source.index('        ' + action + ': { value in')
    action_block = source[action_start:source.index('            }).start()', action_start)]
    storage_gate = re.search(r'guard (.*) else \{ return settings \}', action_block).group(1)
    assert 'guard !PatchgramRuntime.disablePaidVisualsMoney else { return }' in action_block
    item_start = source.index('        case let .' + row + '(value, enabled):')
    item = source[item_start:source.index('\n        case ', item_start + 1)]
    assert 'PatchgramMoneyNotifications' in item and 'value: value, enabled: enabled' in item
    assert 'title: patchgramLocalized("Hide Visual Balance")' in item
    for master in [False, True]:
        for money in [False, True]:
            settings = SimpleNamespace(disableAllPaidVisuals=master, disablePaidVisualsMoney=money)
            for expression in [gate, storage_gate]:
                enabled = eval(expression.replace('!(', 'not (').replace('&&', 'and'), {}, {'settings': settings})
                assert enabled == (not (master and money)), (row, master, money, expression)
    # Both rows must exist unconditionally, outside the nearby premium-only block.
    assert source.index(match.group(0)) < source.index('        // Premium. Hidden rather than shown disabled', source.index('        entries.append(.otherProfilesHeader)'))
catalog = json.loads((root / 'submodules/PatchgramDesignCore/Resources/PatchgramLocalizable.xcstrings').read_text())
assert catalog['strings']['Hide Visual Balance']['localizations']['ru']['stringUnit']['value'] == 'Скрыть визуальный баланс'
print('PASS: both Accounts visual balance switches, shared money icon, retained value, EN/RU and four effective master/Money gate combinations')
