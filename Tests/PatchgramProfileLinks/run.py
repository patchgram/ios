#!/usr/bin/env python3
"""Run the production Foundation-only link parsing and entity matching on macOS."""
from pathlib import Path
import json
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[2]
service = (root / "submodules/PatchgramSettingsUI/Sources/PatchgramSettingsProfileService.swift").read_text()
url_handling = (root / "submodules/UrlHandling/Sources/UrlHandling.swift").read_text()
entities = (root / "submodules/TextFormat/Sources/GenerateTextEntities.swift").read_text()
links = service.split("    // MARK: Links\n", 1)[1].split("    // MARK: Requests", 1)[0]
schemes = url_handling.split("public func isPatchgramUrlScheme", 1)[1].split("public func isTelegramWebShortLink", 1)[0]
regex = next(line for line in entities.splitlines() if line.startswith("private let appSchemeRegex"))
scan = entities.split("    if enabledTypes.contains(.appScheme), let appSchemeRegex", 1)[1].split("    if enabledTypes.contains(.ipAddress)", 1)[0]
configuration = (root / "submodules/PatchgramLegacyUI/Sources/PatchgramVerificationConfiguration.swift").read_text().replace("import TelegramCore\n", "")
constants = (root / "submodules/TelegramCore/Sources/PatchgramConst.swift").read_text().replace("import Foundation\n", "")
# The backend's endpoints come from the build configuration; this test uses the template's placeholders.
sys.path.insert(0, str(root / "build-system/Make"))
from PatchgramConfiguration import patchgram_configuration_from_dict, render_swift
template = root / "build-system/template_minimal_development_configuration.json"
build_configuration = render_swift(patchgram_configuration_from_dict(json.loads(template.read_text()), str(template)))
# Only the unrelated manifest key getter is stubbed; URLs and cached-link migration are production code.
source = '''import Foundation
enum PatchgramPremiumTrust { static let rootPublicKey = Data() }
func patchgramLocalized(_ value: String) -> String { value }
''' + build_configuration + constants + configuration + '''
enum PatchgramSettingsProfileService {
''' + links + "}\npublic func isPatchgramUrlScheme" + schemes + "\n" + regex + '''
struct EnabledEntityTypes: OptionSet {
    let rawValue: Int
    static let appScheme = Self(rawValue: 1)
}
struct MessageTextEntity {
    enum Kind { case Url }
    let range: Range<Int>
    let type: Kind
}
func detect(_ text: String, entities: [MessageTextEntity] = []) -> [MessageTextEntity] {
    let enabledTypes: EnabledEntityTypes = .appScheme
    var resultEntities = entities
    if enabledTypes.contains(.appScheme), let appSchemeRegex''' + scan + '''
    return resultEntities
}
var failures = 0
func check(_ passed: Bool, _ description: String) {
    if !passed { print("FAIL: " + description); failures += 1 }
}
check(PatchgramVerificationConfiguration.snapshotURLString == "https://api.example.com/v1/catalog/snapshot", "v1 services use the configured API origin")
check(PatchgramVerificationConfiguration.publicFeedURLString == "https://api.example.com/v2/catalog/snapshot", "public badges use the configured API origin")
check(PatchgramVerificationConfiguration.premiumAppStoreClaimURLString("claim") == "https://api.example.com/v1/plus/store/claims/claim", "purchase claim paths follow the configured routes")
check(PatchgramVerificationConfiguration.premiumSessionRefreshURLString("s") == "https://api.example.com/v1/plus/device/sessions/s/refresh", "session paths follow the configured routes")
for (old, current) in [
    ("https://t.me/PatchgramBot?start=activate_ABC%2B123", "https://t.me/patchgrambot?start=activate_ABC%2B123"),
    ("https://telegram.me/patchgrambot?start=pgprofile_ABC", "https://telegram.me/patchgrambot?start=pgprofile_ABC"),
    ("tg://resolve?domain=PatchgramBot&start=connect_ABC", "tg://resolve?domain=patchgrambot&start=connect_ABC")
] {
    check(PatchgramVerificationConfiguration.currentBotURL(old) == current, "legacy bot links preserve their payload")
}
for value in ["https://t.me/patchgrambot?start=ABC", "https://t.me/anotherbot?start=ABC", "https://t.me/patchgrambot/123", "https://t.me.evil.invalid/patchgrambot", "https://t.me/patchgrambot_evil"] {
    check(PatchgramVerificationConfiguration.currentBotURL(value) == value, "other links must not be rewritten")
}
let cachedKey = "patchgram.learnMoreURL"
let cachedURL = UserDefaults.standard.object(forKey: cachedKey)
defer {
    if let cachedURL { UserDefaults.standard.set(cachedURL, forKey: cachedKey) }
    else { UserDefaults.standard.removeObject(forKey: cachedKey) }
}
PatchgramVerificationConfiguration.updateLearnMoreURL("https://t.me/PatchgramBot?start=verification")
check(PatchgramVerificationConfiguration.learnMoreURL == "https://t.me/patchgrambot?start=verification", "old cached Learn More targets the new bot")
let code = "NSJR2DMGEESX"
let web = "https://t.me/patchgrambot?start=pgprofile_NSJR2DMGEESX"
check(PatchgramSettingsProfileService.shareLink(code: code) == "pg://pgprofile?code=NSJR2DMGEESX", "share the current app link")
check(PatchgramSettingsProfileService.webShareLink(code: code) == web, "share through the current bot")
for value in [code, "pg://pgprofile?code=" + code, "patchgram://pgprofile?code=" + code,
              "pg://pgprofile?code=" + code, "patchgram://pgprofile?code=" + code,
              web, "https://t.me/PatchgramBot?start=pgprofile_" + code,
              "Import this: pg://pgprofile?code=" + code] {
    check(PatchgramSettingsProfileService.parseCode(from: value) == code, "paste compatibility: " + value)
}
for value in ["pg://pgprofile?code=" + code, "patchgram://pgprofile?code=" + code,
              "PG://PGPROFILE?code=" + code, "pg://menu", "patchgram://menu"] {
    let text = "Open " + value + "."
    let found = detect(text)
    check(found.count == 1 && (text as NSString).substring(with: NSRange(found[0].range)) == value,
          "clickable profile link without trailing punctuation: " + value)
    check(detect(text, entities: [MessageTextEntity(range: 0..<text.utf16.count, type: .Url)]).count == 1,
          "existing entity not duplicated")
}
for value in ["xpg://pgprofile?code=" + code, "apatchgram://menu"] {
    check(detect(value).isEmpty, "a scheme glued to other letters is not a link: " + value)
}
'''
source += 'if failures > 0 { exit(1) }; print("Profile link regressions passed")\n'
with tempfile.TemporaryDirectory(prefix="patchgram-profile-links-") as directory:
    path = Path(directory) / "main.swift"
    path.write_text(source)
    subprocess.run(["swift", str(path)], check=True)
