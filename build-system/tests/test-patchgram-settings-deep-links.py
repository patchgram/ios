#!/usr/bin/env python3
"""Exercise the production route parser and entitlement gate without an app session."""
from pathlib import Path
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = root / 'submodules/TelegramCore/Sources/PatchgramSettingsDeepLink.swift'
text = source.read_text()
paths = re.findall(r'^        "([^"]+)":', text, re.M)
assert len(paths) == len(set(paths)), 'duplicate routes crash dictionary initialization'
assert 'messages/shot' in paths
# The Settings search lists every function from the published catalog; regenerate it with the catalog.
subprocess.run(['python3', str(root / 'tools/patchgram/generate-settings-search-catalog.py'), '--check'], check=True)
# Old links and aliases: the app may still open them, but the published lists and the search name only current links.
UNLISTED = {
    'accounts/manage-list-accounts/hide-accounts',
    'appearance/chat-list-beside-chats',
    'appearance/new-design/profile-design',
    'appearance/show-feed-tab',
    'appearance/snowfall',
    'messages/send-photos-in-hd',
    'misc/download-tik-tok-from-link',
    'misc/download-type',
    'misc/exported-chats',
    'misc/instant-view-for-x-post',
    'misc/rich-message-with-buttons',
    'misc/source-link',
    'misc/telegram-codes-money',
    'misc/telegram-codes-money/protect-from-screenshots',
    'misc/telegram-codes-money/spoiler-for-codes',
    'misc/telegram-codes-money/wallet-secret-capture-protection',
    'misc/video-author',
    'misc/video-description',
}
for name in ('PATCHGRAM-DEEP-LINKS.md', 'PATCHGRAM-DEEP-LINKS.ru.md'):
    listed = re.findall(r'`pg://([^`]+)`', (root / name).read_text())
    assert len(listed) == len(set(listed)), 'link listed twice in ' + name
    assert set(listed) == set(paths) - UNLISTED, name + ' differs from the current production routes'
factory = (root / 'submodules/PatchgramSettingsUI/Sources/PatchgramSettingsController.swift').read_text()
for page in set(re.findall(r'page: "([^"]+)"', text)):
    assert 'case "' + page + '":' in factory, 'missing screen factory: ' + page
for entry in ['manageList', 'sessionBackup', 'otherProfileHideBlockedMessages', 'disableAds', 'disableProxySponsor', 'disableAllPaidVisuals', 'exportedChats', 'hideMyStoryView', 'enableProtectedStories', 'recordCalls', 'soundpad']:
    assert re.search(r'entry: "' + entry + r'", requiresPremium: true', text), 'missing Premium gate: ' + entry
assert not any(path.startswith('messages/shot/') for path in paths)
# A row is found by its entry's own name. Release builds strip reflection names, so every entry enum a
# focus is applied to must spell its case names itself, each switch arm must return its own case's name,
# and every catalog entry must be one of those names (or an `id:` stable id).
settings_sources = sorted((root / 'submodules/PatchgramSettingsUI/Sources').glob('*.swift'))
named_entries = set()
for swift in settings_sources:
    swift_text = swift.read_text()
    if 'PatchgramSettingsFocus(' not in swift_text:
        continue
    for enum_name in re.findall(r'^private enum (\w+): ItemListNodeEntry', swift_text, re.M):
        assert 'extension ' + enum_name + ': PatchgramDeepLinkEntry' in swift_text, 'entry enum without deep-link names: ' + enum_name
    for body in re.findall(r'^extension \w+: PatchgramDeepLinkEntry \{\n(.*?)^\}$', swift_text, re.M | re.S):
        for case_name, returned in re.findall(r'^        case \.`?(\w+)`?: return "([^"]+)"$', body, re.M):
            assert case_name == returned, 'deep-link name differs from its case: ' + case_name
            named_entries.add(returned)
for entry in set(re.findall(r'entry: "([^"]+)"', text)):
    assert entry.startswith('id:') or entry in named_entries, 'catalog entry names no row: ' + entry
with tempfile.TemporaryDirectory(prefix='bg-settings-links-') as temp:
    temp = Path(temp)
    (temp / 'Runtime.swift').write_text('enum PatchgramRuntime { static var premiumActive = false }\n')
    focus = (root / 'submodules/PatchgramSettingsUI/Sources/PatchgramSettingsFocus.swift').read_text()
    identity = focus[focus.index('protocol PatchgramDeepLinkEntry {'):focus.index('func patchgramPrepareDeepLinkEntries')]
    (temp / 'Identity.swift').write_text(identity)
    checks = '''import Foundation
func require(_ value: Bool) { precondition(value) }
struct HeavyPayload: CustomStringConvertible { var description: String { fatalError("must not format payload") } }
enum TestEntry: PatchgramDeepLinkEntry {
    case plain; case preview(HeavyPayload)
    var deepLinkEntryId: String {
        switch self {
        case .plain: return "plain"
        case .preview: return "preview"
        }
    }
}
require(patchgramDeepLinkEntryId(TestEntry.plain) == "plain")
require(patchgramDeepLinkEntryId(TestEntry.preview(HeavyPayload())) == "preview")
let paths = PATHS
for path in paths {
    let link = PatchgramSettingsDeepLink.parse("pg://" + path)!
    require(link.isAvailable == !link.requiresPremium)
    require(PatchgramSettingsDeepLink.parse("PATCHGRAM://" + path) == link)
    PatchgramRuntime.premiumActive = true
    require(link.isAvailable)
    PatchgramRuntime.premiumActive = false
}
require(PatchgramSettingsDeepLink.parse("pg://appearance/show-contacts-tab")!.entry == "showContactsTab")
require(PatchgramSettingsDeepLink.parse("pg://appearance/chats-channels/disable-custom-background")!.page == "appearance/chats-channels")
let besideChats = PatchgramSettingsDeepLink.parse("pg://appearance/chats-channels/chat-list-beside-chats")!
require(besideChats.page == "appearance/chats-channels")
require(besideChats.entry == "duoChatListBesideChats")
let giftTwoStepEntries = [
    "2fa": "confirmGiftActionsWithTwoStep",
    "2fa/sending-a-grid": "confirmGiftGridSending",
    "2fa/purchases": "confirmGiftPurchases",
    "2fa/sending-gifts": "confirmGiftSending",
    "2fa/transfers": "confirmGiftTransfers",
    "2fa/sales-and-offers": "confirmGiftSalesAndOffers",
    "2fa/upgrades-and-conversions": "confirmGiftUpgradesAndConversions",
    "2fa/auctions-and-crafting": "confirmGiftAuctionsAndCrafting",
    "2fa/profile-changes": "confirmGiftProfileChanges",
    "2fa/confirm-with": "confirmGiftMethod",
    "2fa/confirm-gift-passcode": "confirmGiftPasscode",
    "2fa/reset-local-password": "confirmGiftPasscodeReset"
]
for (path, entry) in giftTwoStepEntries {
    let link = PatchgramSettingsDeepLink.parse("pg://gifts/" + path)!
    require(link.page == "gifts" && link.entry == entry && !link.requiresPremium)
}
require(PatchgramSettingsDeepLink.parse("pg://messages/shot")!.entry == "shot")
require(!PatchgramSettingsDeepLink.parse("pg://appearance/disable-ads")!.isAvailable)
for bad in ["pg://unknown/setting", "https://appearance/show-contacts-tab", "pg://user@appearance/show-contacts-tab", "pg://appearance:80/show-contacts-tab", "pg://appearance/show-contacts-tab?value=1", "pg://appearance/show-contacts-tab#x", "pg://messages/shot/theme", "pg://appearance/chats-channels/../disable-ads"] {
    require(PatchgramSettingsDeepLink.parse(bad) == nil)
}
print("PASS: \\(paths.count) routes, aliases, premium gate and invalid input")
'''
    import json
    (temp / 'main.swift').write_text(checks.replace('PATHS', json.dumps(paths)))
    # Compiled like a release build, where reflection names are stripped.
    subprocess.run(['xcrun', 'swiftc', '-Xfrontend', '-disable-reflection-names', str(source), str(temp / 'Runtime.swift'), str(temp / 'Identity.swift'), str(temp / 'main.swift'), '-o', str(temp / 'check')], check=True)
    subprocess.run([str(temp / 'check')], check=True)
