#!/usr/bin/env python3
"""Execute the notification's real redaction and GRAM styling with Foundation."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/TelegramUI/Components/Chat/ChatMessageNotificationItem/Sources/ChatMessageNotificationItem.swift').read_text()
start = source.index('        if PatchgramRuntime.loginCodeCaptureProtection,')
redaction = source[start:source.index('\n        if isReminder {', start)]
start = source.index('            for range in amountRanges {')
styling = source[start:source.index('            attributedMessageText = text', start)]
fixture = (Path(__file__).parent / 'main.swift').read_text()
with tempfile.TemporaryDirectory(prefix='patchgram-notification-preview-') as directory:
    folder = Path(directory)
    main = folder / 'main.swift'
    main.write_text(fixture.replace('// PRODUCTION_REDACTION', redaction).replace('// PRODUCTION_STYLING', styling))
    executable = folder / 'test'
    subprocess.run(['xcrun', 'swiftc', str(main), '-o', str(executable)], check=True)
    subprocess.run([str(executable)], check=True)
