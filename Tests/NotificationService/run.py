#!/usr/bin/env python3
"""Execute production ownership and generate control flow with UIKit/Intents boundaries replaced.

The content state, complete generate() prefix/metadata/privacy/suppression/return paths are real.
Only platform enrichment is substituted; the substitute sets an actual attributedBody on real
UNMutableNotificationContent. Thus early suppression must prevent that observable side effect.
No assertion inspects source text.
"""
import pathlib, subprocess, tempfile
root = pathlib.Path(__file__).resolve().parents[2]
here = pathlib.Path(__file__).resolve().parent
source = (root / 'Telegram/NotificationService/Sources/NotificationService.swift').read_text()
struct = source[source.index('private struct NotificationContent:'):source.index('    var description: String {', source.index('private struct NotificationContent:'))].replace(': CustomStringConvertible', '')
generate_start = source.index('    func generate() -> UNNotificationContent {')
generate = source[generate_start:source.index('\n}\n', generate_start)]
render_start = generate.index('        let names = NotificationNames(')
render_end = generate.index('        if let isLockedMessage = self.isLockedMessage', render_start)
generate = generate[:render_start] + '''        content.title = self.title ?? ""
        content.subtitle = self.subtitle ?? ""
        content.body = self.body ?? ""
        if self.isLockedMessage == nil, !self.resolvedEmojiFiles.isEmpty {
            testEnrichmentCalls += 1
            content.setValue(NSAttributedString(string: self.body ?? ""), forKey: "attributedBody")
        }
''' + generate[render_end:]
# Replace only the Intents boundary; real metadata and final suppression remain executable.
intent_start = generate.index('        if #available(iOS 15.0, *) {\n            if self.isLockedMessage')
brace = generate.index('{', intent_start)
depth = 1
end = brace + 1
while depth:
    if generate[end] == '{': depth += 1
    elif generate[end] == '}': depth -= 1
    end += 1
generate = generate[:intent_start] + generate[end:]
# Intents is the sole reason production needs a reassignable content reference.
generate = generate.replace('var content = UNMutableNotificationContent()', 'let content = UNMutableNotificationContent()')
struct += generate + '\n}\n'
owner_start = source.index('final class NotificationService:')
owner = source[owner_start:source.index('\ntypealias CMJImage', owner_start)]
with tempfile.TemporaryDirectory(prefix='patchgram-notifications-') as tmp:
    path = pathlib.Path(tmp)
    test = path / 'main.swift'
    test.write_text((here / 'Boundaries.swift').read_text() + '\n' + struct + '\n' + owner + '\n' + (here / 'main.swift').read_text())
    helpers = list((root / 'Telegram/NotificationService/Sources').glob('PatchgramNotification*.swift'))
    cleanup = root / 'submodules/TelegramCore/Sources/PatchgramNotificationCleanup.swift'
    if cleanup.exists(): helpers.append(cleanup)
    subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-warnings-as-errors', *map(str, helpers), str(test), '-o', str(path / 'tests')], check=True)
    subprocess.run([str(path / 'tests')], check=True)
