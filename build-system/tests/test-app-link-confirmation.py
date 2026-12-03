#!/usr/bin/env python3
"""Run the actual availability and confirmation-exemption branches without UIKit."""
from pathlib import Path
import json
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
source = (ROOT / 'submodules/TelegramUI/Components/OpenUserGeneratedUrl/Sources/OpenUserGeneratedUrl.swift').read_text()
guard = source.split(') -> Disposable {', 1)[1].split('    var concealed = concealed', 1)[0].replace('return EmptyDisposable', 'return "blocked"')
# The production resolver closure ends here; test the actual branches before parseUrl.
exemption = source.split('        return ActionDisposable {\n            cancelImpl?()\n        }\n    }', 1)[1].split('    let (parsedString, parsedConcealed)', 1)[0]
parser = (ROOT / 'submodules/TelegramCore/Sources/PatchgramSettingsDeepLink.swift').read_text()
routes = re.findall(r'^\s*"([^"]+)": \.init', parser, re.M)
fixture = '''import Foundation
public enum PatchgramRuntime { public static var premiumActive = false }
PARSER
func disposition(_ url: String) -> String {
GUARD
    let openImpl = { "open" }
EXEMPTION
    return "prompt"
}
var checks = 0
func check(_ value: Bool, _ name: String) {
    guard value else { fputs("FAIL: \\(name)\\n", stderr); exit(1) }
    checks += 1
}
check(disposition("pg://accounts") == "open", "internal settings bypass concealed-link confirmation")
for premium in [false, true] {
    PatchgramRuntime.premiumActive = premium
    for route in ROUTES {
        for scheme in ["pg", "patchgram", "PG"] {
            let url = scheme + "://" + route
            let link = PatchgramSettingsDeepLink.parse(url)!
            check(disposition(url) == (link.isAvailable ? "open" : "blocked"), "catalog link confirmation and Premium gating")
        }
    }
}
for external in ["https://example.com", "https://example.com/pg://accounts", "tg://resolve?domain=telegram", "pg://unknown", "pg://accounts?redirect=https://example.com", "pg://user:password@accounts", "pg://accounts:443", "patchgram://accounts#fragment"] {
    check(disposition(external) == "prompt", "external and invalid URLs retain confirmation")
}
print("\\(checks) app-link confirmation checks passed")
'''
fixture = fixture.replace('PARSER', parser).replace('GUARD', guard).replace('EXEMPTION', exemption).replace('ROUTES', json.dumps(routes))
with tempfile.TemporaryDirectory(prefix='patchgram-app-link-confirmation-') as directory:
    swift = Path(directory) / 'main.swift'
    binary = Path(directory) / 'checks'
    swift.write_text(fixture)
    subprocess.run(['xcrun', 'swiftc', str(swift), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
