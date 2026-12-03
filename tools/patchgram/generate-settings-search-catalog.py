#!/usr/bin/env python3
"""Generate the Settings search entries for Patchgram functions from PATCHGRAM-DEEP-LINKS.md.

Every published pg:// link is a function the settings search should find: the link already
navigates to its row and highlights it. Titles and breadcrumbs are the English localization keys;
the app localizes them at runtime.

Each entry also carries the icon its row is drawn with, read off the settings screens themselves
(the link's `entry` names the row; the row's `item()` case names its icon), so the Patchgram menu
search shows a function the way its page does. A row drawn without an icon (a sub-option, a slider)
takes its nearest parent link's icon, and failing that its section's. The value is an asset name, or
`system:<SF Symbol>`; `PatchgramMenu*` assets are the menu's own, drawn at full size.

    tools/patchgram/generate-settings-search-catalog.py          # rewrite the Swift file
    tools/patchgram/generate-settings-search-catalog.py --check  # fail if it is out of date
"""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[2]
REPORT = ROOT / 'PATCHGRAM-DEEP-LINKS.md'
OUTPUT = ROOT / 'submodules/SettingsUI/Sources/Search/PatchgramSettingsSearchCatalog.swift'
DEEP_LINKS = ROOT / 'submodules/TelegramCore/Sources/PatchgramSettingsDeepLink.swift'
SCREENS = ROOT / 'submodules/PatchgramSettingsUI/Sources'

# The icons the main menu draws its sections with.
SECTION_ICONS = {
    'accounts': 'PatchgramMenuAccounts',
    'messages': 'PatchgramMenuMessages',
    'gifts': 'PatchgramGifts',
    'appearance': 'PatchgramMenuAppearance',
    'misc': 'PatchgramMenuMisc',
    'settings': 'PatchgramMenuSettings',
}

# Links kept only so old messages keep working; the search lists the current one.
SKIPPED_NAME_MARKERS = ('(old link)', '(compatibility alias)')

# Rows whose title alone repeats another row's on the same page: the section they sit under.
EXTRA_PARENTS = {
    'accounts/my-profile-hide-phone': ['MY PROFILE'],
    'accounts/hide-profile-id': ['MY PROFILE'],
    'accounts/hide-usernames': ['MY PROFILE'],
    'accounts/hide-visual-balance': ['MY PROFILE'],
    'accounts/other-profile-hide-phone': ['OTHER PROFILES'],
    'accounts/other-profile-hide-id': ['OTHER PROFILES'],
    'accounts/other-profile-hide-usernames': ['OTHER PROFILES'],
    'accounts/other-profile-hide-visual-balance': ['OTHER PROFILES'],
    'accounts/hide-message-blocked-users': ['OTHER PROFILES'],
    'messages/extended-essentials/exceptions': ['Disable read messages'],
    'messages/extended-essentials/disable-writing-status-exceptions': ['Disable writing status'],
    'misc/translators/service': ['TRANSLATE MESSAGES'],
    'misc/telegram-codes-money/protect-from-screenshots': ['TELEGRAM CODES'],
}


def parse_report():
    section = None
    sections = {}
    rows = []
    for line in REPORT.read_text().splitlines():
        heading = re.match(r'^## (.+)$', line)
        if heading:
            section = heading.group(1).strip()
            continue
        row = re.match(r'^\| `pg://([^`]+)` \| (.+?) \| (.+?) \|$', line)
        if not row or section is None:
            continue
        path, name = row.group(1), row.group(2).strip()
        if '/' not in path:
            sections[path] = section
            continue
        if any(marker in name for marker in SKIPPED_NAME_MARKERS):
            continue
        rows.append((path, name))
    return sections, rows


def clean_title(name):
    name = name.split('→')[-1].strip()
    return re.sub(r'\s*\([^)]*\)$', '', name).strip()


def entries():
    sections, rows = parse_report()
    titles = {path: clean_title(name) for path, name in rows}
    result = [(path, title, []) for path, title in sections.items()]
    for path, name in rows:
        components = path.split('/')
        parents = [sections[components[0]]]
        for depth in range(2, len(components)):
            ancestor = '/'.join(components[:depth])
            if ancestor in titles:
                parents.append(titles[ancestor])
        parents += EXTRA_PARENTS.get(path, [])
        result.append((path, titles[path], parents))
    return result


ICON_PATTERNS = [
    re.compile(r'icon: patchgram(?:Settings|Menu)Icon\("([^"]+)"'),
    re.compile(r'icon: patchgramSettingsIcon\(systemName: "([^"]+)"'),
    re.compile(r'UIImage\(systemName: "([^"]+)"\)'),
    # PatchgramNewDesignController's rows: partItem(.part, "Icon", "Title", ...).
    re.compile(r'partItem\(\.\w+, "([^"]+)"'),
]


def row_icons():
    """(entry enum, case) -> icon, from every screen's `item()` and its deep-link entry ids."""
    case_icons = {}
    key_cases = {}
    for path in sorted(SCREENS.glob('*.swift')):
        source = path.read_text()
        for extension in re.finditer(r'extension (\w+): PatchgramDeepLinkEntry \{(.*?)\n\}', source, re.S):
            for case in re.finditer(r'case (?:let )?([^:\n]+):\s*return "(\w+)"', extension.group(2)):
                for name in re.findall(r'\.(\w+)', case.group(1)):
                    key_cases.setdefault(case.group(2), []).append((extension.group(1), name))
        for function in re.finditer(r'\n    func item\(presentationData: ItemListPresentationData, arguments: Any\) -> ListViewItem \{\n(.*?)\n    \}\n', source, re.S):
            owner = re.findall(r'(?:enum|struct|class|extension) (\w+)[^\n]*\{', source[:function.start() + 1])[-1]
            # Only the switch's own cases (8 spaces); nested switches inside a case stay in its body.
            for body in re.split(r'\n        case (?:let )?', function.group(1))[1:]:
                names = re.findall(r'\.(\w+)', body.split(':', 1)[0])
                icon = None
                for index, pattern in enumerate(ICON_PATTERNS):
                    match = pattern.search(body)
                    if match:
                        icon = ('system:' if index in (1, 2) else '') + match.group(1)
                        break
                if icon:
                    for name in names:
                        case_icons[(owner, name)] = icon
    result = {}
    for key, cases in key_cases.items():
        icons = {case_icons[case] for case in cases if case in case_icons}
        if len(icons) == 1:
            result[key] = icons.pop()
    return result


def link_icons(paths):
    links = dict(re.findall(r'"([a-z0-9/-]+)": \.init\(page: "[\w/-]+", entry: "(\w+)"', DEEP_LINKS.read_text()))
    rows = row_icons()
    own = {path: rows.get(links.get(path)) for path in paths}
    result = {}
    for path in paths:
        components = path.split('/')
        icon = None
        for depth in range(len(components), 1, -1):
            icon = own.get('/'.join(components[:depth]))
            if icon:
                break
        result[path] = icon or SECTION_ICONS.get(components[0], 'PatchgramLogo')
    return result


def swift_string(value):
    return '"' + value.replace('\\', '\\\\').replace('"', '\\"') + '"'


def render():
    lines = [
        '// Generated by tools/patchgram/generate-settings-search-catalog.py from PATCHGRAM-DEEP-LINKS.md',
        '// and the settings screens (row icons).',
        '// Do not edit by hand: change the catalog, then run the script.',
        '',
        'struct PatchgramSettingsSearchEntry {',
        '    let path: String',
        '    let title: String',
        '    let parents: [String]',
        '    /// Its row\'s icon: an asset name, or `system:<SF Symbol>`.',
        '    let icon: String',
        '}',
        '',
        'let patchgramSettingsSearchEntries: [PatchgramSettingsSearchEntry] = [',
    ]
    all_entries = entries()
    icons = link_icons([path for path, _, _ in all_entries])
    for path, title, parents in all_entries:
        lines.append('    PatchgramSettingsSearchEntry(path: %s, title: %s, parents: [%s], icon: %s),' % (
            swift_string(path), swift_string(title), ', '.join(swift_string(p) for p in parents), swift_string(icons[path])))
    lines.append(']')
    return '\n'.join(lines) + '\n'


if __name__ == '__main__':
    text = render()
    if '--check' in sys.argv:
        if not OUTPUT.exists() or OUTPUT.read_text() != text:
            sys.exit('%s is out of date: run %s' % (OUTPUT.relative_to(ROOT), Path(__file__).relative_to(ROOT)))
    else:
        OUTPUT.write_text(text)
