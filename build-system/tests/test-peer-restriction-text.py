#!/usr/bin/env python3
"""Execute restriction-text processing and the real bubble's body/code split."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
source = (ROOT / 'submodules/TelegramUI/Sources/ProcessedPeerRestrictionText.swift').read_text()
# Preserve the old implementation's body for the red regression, adapting only its signature.
if 'fallback: String' not in source:
    source = source.replace('_ text: String)', '_ text: String, fallback: String = "")')
node = (ROOT / 'submodules/TelegramUI/Components/Chat/ChatRecentActionsController/Sources/ChatRecentActionsEmptyNode.swift').read_text()
split = node.split('public func setup(title: String, text: String, separateRestrictionCode: Bool = false) {', 1)[1].split('        if self.title != title', 1)[0]
fixture = r'''
SOURCE
func bodyAndCode(_ text: String) -> (String, String) {
    let separateRestrictionCode = true
SPLIT
    return (text, restrictionCode)
}
var checks = 0
func check(_ value: Bool, _ name: String) {
    guard value else { fputs("FAIL: \(name)\n", stderr); exit(1) }
    checks += 1
}
let explanation = "This channel can't be displayed: prohibited content."
let full = explanation + "\n(sensitive-all)"
check(processedPeerRestrictionText(full) == full, "human explanation before a colon must not be discarded")
let shown = bodyAndCode(processedPeerRestrictionText(full))
check(shown.0 == explanation && shown.1 == "(sensitive-all)", "bubble shows explanation above its separate code")
let address = "More information: https://example.com/help\n(copyright-all)"
check(processedPeerRestrictionText(address) == address, "explanation URLs and punctuation are preserved")
let multiline = "First line\nSecond line: explanation\n(terms-ios)"
check(bodyAndCode(processedPeerRestrictionText(multiline)).0 == "First line\nSecond line: explanation", "multiline reason is retained")
let fallback = "Sorry, this channel is inaccessible."
let missing = processedPeerRestrictionText("\n(sensitive-all)", fallback: fallback)
check(bodyAndCode(missing).0 == fallback, "code-only server response receives a localized explanation")
check(bodyAndCode(missing).1 == "(sensitive-all)", "fallback retains the original reason/platform code")
check(processedPeerRestrictionText("  \n(copyright-all)", fallback: fallback) == fallback + "\n(copyright-all)", "whitespace-only explanation uses fallback")
check(processedPeerRestrictionText("Existing explanation\n(sensitive-all)", fallback: fallback) == "Existing explanation\n(sensitive-all)", "server explanation wins over fallback")
check(processedPeerRestrictionText("\n ", fallback: fallback) == fallback, "missing server text has a readable fallback")
check(processedPeerRestrictionText("Plain access denied") == "Plain access denied", "ordinary access-denied message is unchanged")
check(bodyAndCode(processedPeerRestrictionText("Plain access denied")).1.isEmpty, "ordinary message has no invented code")
print("\(checks) peer-restriction text checks passed")
'''.replace('SOURCE', source).replace('SPLIT', split)
with tempfile.TemporaryDirectory(prefix='patchgram-restriction-text-') as directory:
    swift = Path(directory) / 'main.swift'
    binary = Path(directory) / 'checks'
    swift.write_text(fixture)
    subprocess.run(['xcrun', 'swiftc', str(swift), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
