#!/usr/bin/env python3
"""Run the renderer's actual app-link postprocessor with Foundation attributed strings."""
from pathlib import Path
import argparse
import json
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
source = ROOT / 'submodules/InstantPageUI/Sources/InstantPageAppSchemeLinks.swift'
helper = source.read_text() if source.exists() else '''
func instantPageTextWithAppSchemeLinks(_ text: NSAttributedString, styleStack: InstantPageTextStyleStack) -> NSAttributedString { text }
'''
helper = re.sub(r'^import .*\n', '', helper, flags=re.M)
scanner = (ROOT / 'submodules/TextFormat/Sources/GenerateTextEntities.swift').read_text()
regex = next(line for line in scanner.splitlines() if line.startswith('private let appSchemeRegex ='))
scan = scanner.split('    if enabledTypes.contains(.appScheme), let appSchemeRegex = appSchemeRegex {', 1)[1].split('\n    if enabledTypes.contains(.ipAddress)', 1)[0]
parser = (ROOT / 'submodules/TelegramCore/Sources/PatchgramSettingsDeepLink.swift').read_text()
fixture = r'''
import Foundation
extension NSAttributedString.Key {
    static let foregroundColor = Self("foregroundColor")
    static let underlineStyle = Self("underlineStyle")
    static let link = Self("link")
}
enum TelegramTextAttributes { static let URL = "URL" }
let InstantPageButtonActionAttribute = "ButtonAction"
let InstantPageInlineButtonAttribute = "InlineButton"
let InstantPageFormulaAttribute = "Formula"
let InstantPageMediaIdAttribute = "MediaId"
enum PatchgramRuntime { static var premiumActive = false }
final class InstantPageUrlItem: NSObject {
    let url: String
    init(url: String, webpageId: Int?) { self.url = url }
}
final class InstantPageTextStyleStack {
    enum Style { case link(Bool) }
    func push(_ value: Style) {}
    func pop() {}
    func textAttributes() -> [NSAttributedString.Key: Any] {
        [.foregroundColor: "blue", .underlineStyle: 1]
    }
}
struct MessageTextEntity {
    enum Kind { case Url }
    let range: Range<Int>
    let type: Kind
}
struct EnabledEntityTypes: OptionSet {
    let rawValue: Int
    static let appScheme = Self(rawValue: 1)
}
REGEX
func addLocallyGeneratedEntities(_ text: String, enabledTypes: EnabledEntityTypes, entities: [MessageTextEntity]) -> [MessageTextEntity]? {
    var resultEntities = entities
    if enabledTypes.contains(.appScheme), let appSchemeRegex = appSchemeRegex {
SCAN
    return resultEntities.isEmpty ? nil : resultEntities
}
PARSER
HELPER
let stack = InstantPageTextStyleStack()
let key = NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)
var checks = 0
func check(_ condition: Bool, _ name: String) {
    guard condition else { fputs("FAIL: \(name)\n", stderr); exit(1) }
    checks += 1
}
func render(_ text: NSAttributedString) -> NSAttributedString {
    instantPageTextWithAppSchemeLinks(text, styleStack: stack)
}
func linked(_ text: NSAttributedString, at index: Int = 0) -> String? {
    (text.attribute(key, at: index, effectiveRange: nil) as? InstantPageUrlItem)?.url
}
let first = render(NSAttributedString(string: "pg://accounts"))
check(linked(first) == "pg://accounts", "server-stripped pg URL is tappable")
check(first.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? String == "blue", "local links use theme link color")
check(first.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int == 1, "theme link underline is retained")
for target in ["patchgram://messages/context-menu", "PG://accounts", "pg://shareStory?session=42"] {
    check(linked(render(NSAttributedString(string: target))) == target, "app scheme \(target)")
}
let text = NSMutableAttributedString(string: "😀 before pg://accounts. after patchgram://settings!")
let ns = text.string as NSString
let r = ns.range(of: "pg://accounts")
text.addAttribute(NSAttributedString.Key("font"), value: "bold", range: r)
text.addAttribute(NSAttributedString.Key("quoteLeaf"), value: 42, range: r)
let rich = render(text)
check(linked(rich, at: r.location) == "pg://accounts", "UTF-16 emoji offset and trailing punctuation")
check(linked(rich, at: NSMaxRange(r)) == nil, "period excluded")
check(linked(rich, at: ns.range(of: "patchgram://settings").location) == "patchgram://settings", "multiple links")
check(rich.attribute(NSAttributedString.Key("font"), at: r.location, effectiveRange: nil) as? String == "bold", "inline formatting preserved")
check(rich.attribute(NSAttributedString.Key("quoteLeaf"), at: r.location, effectiveRange: nil) as? Int == 42, "quote provenance preserved")
check(rich.string == text.string, "visible text and offsets unchanged")
check(linked(rich, at: 0) == nil, "surrounding text stays plain")
let split = NSMutableAttributedString(string: "pg://")
split.append(NSAttributedString(string: "accounts", attributes: [NSAttributedString.Key("font"): "italic"]))
check(linked(render(split)) == "pg://accounts", "URL crossing concat and style boundaries")
for (attribute, value) in [(key, InstantPageUrlItem(url: "https://example.com", webpageId: nil) as Any), (.link, "https://example.com" as Any), (NSAttributedString.Key(InstantPageButtonActionAttribute), "action" as Any), (NSAttributedString.Key(InstantPageInlineButtonAttribute), "pill" as Any), (NSAttributedString.Key(InstantPageFormulaAttribute), "math" as Any), (NSAttributedString.Key(InstantPageMediaIdAttribute), "media" as Any)] {
    let existing = NSAttributedString(string: "pg://accounts", attributes: [attribute: value])
    let result = render(existing)
    check(result.isEqual(to: existing), "existing action or attachment \(attribute.rawValue) preserved")
}
let overlap = NSMutableAttributedString(string: "pg://accounts")
overlap.addAttribute(key, value: InstantPageUrlItem(url: "https://example.com", webpageId: nil), range: NSRange(location: 5, length: 3))
check(render(overlap).isEqual(to: overlap), "partial overlap with explicit link does not override its destination")
for raw in ["https://example.com/pg://accounts", "user@pg://accounts", "prefixpg://accounts", "https://example.com", "plain text"] {
    let plain = NSAttributedString(string: raw)
    check(render(plain).isEqual(to: plain), "non-app text remains unchanged: \(raw)")
}
check(linked(render(NSAttributedString(string: "pg://accounts/accounts-backup"))) == nil, "unavailable premium links remain plain")
PatchgramRuntime.premiumActive = true
check(linked(render(NSAttributedString(string: "pg://accounts/accounts-backup"))) != nil, "premium links work for subscribers")
check(render(NSAttributedString(string: "")).length == 0, "empty text")
print("\(checks) rich-message app-link checks passed")
'''
arguments = argparse.ArgumentParser(description=__doc__)
arguments.add_argument('--message-json', type=Path, action='append', default=[])
args = arguments.parse_args()
for path in args.message_json:
    data = json.loads(path.read_text())
    def strings(value):
        if isinstance(value, str):
            yield value
        elif isinstance(value, dict):
            for item in value.values():
                yield from strings(item)
        elif isinstance(value, list):
            for item in value:
                yield from strings(item)
    urls = sorted({value for value in strings(data) if re.fullmatch(r'(?:pg|patchgram)://[^\s]+', value, re.I)})
    assert urls, 'message fixture must contain app URLs'
    fixture += '\nPatchgramRuntime.premiumActive = true\n'
    for url in urls:
        literal = json.dumps(url, ensure_ascii=False)
        fixture += f'check(linked(render(NSAttributedString(string: {literal}))) == {literal}, "URL from actual message")\n'
    fixture += f'print("{len(urls)} actual-message URL checks passed")\n'
fixture = fixture.replace('REGEX', regex).replace('SCAN', scan).replace('PARSER', parser).replace('HELPER', helper)
with tempfile.TemporaryDirectory(prefix='patchgram-rich-app-links-') as directory:
    swift = Path(directory) / 'main.swift'
    binary = Path(directory) / 'checks'
    swift.write_text(fixture)
    subprocess.run(['xcrun', 'swiftc', str(swift), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
renderer = (ROOT / 'submodules/InstantPageUI/Sources/InstantPageTextItem.swift').read_text()
assert 'styleStack.richTextDepth == 1' in renderer
assert 'instantPageTextWithAppSchemeLinks(result, styleStack: styleStack)' in renderer
print('Renderer integration checked: postprocess once after rich-text concatenation')
