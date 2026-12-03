#!/usr/bin/env python3
"""Host regression checks; UIKit scheduling itself requires a physical ProMotion device."""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[2]
list_source = (root / 'submodules/Display/Source/ListView.swift').read_text()
assert 'requiresMaximumFrameRate: true' in list_source, 'Scrolling must request the maximum-rate hint'
for method, next_method in [('scrollViewDidEndDragging', 'scrollViewDidEndDecelerating'), ('scrollViewDidEndDecelerating', 'transferVelocity')]:
    body = list_source.split('public func ' + method + '(', 1)[1].split('public func ' + next_method + '(', 1)[0]
    assert 'self.isAuxiliaryDisplayLinkEnabled = false' in body, method + ' must release the hint'
exit_body = list_source.split('func didExitHierarchy()', 1)[1].split('deinit', 1)[0]
assert 'self.isAuxiliaryDisplayLinkEnabled = false' in exit_body, 'Leaving the screen must release the hint'
begin = list_source.split('public func scrollViewWillBeginDragging(', 1)[1].split('public func resetScrolledToItem', 1)[0]
assert 'self.isAuxiliaryDisplayLinkEnabled = true' in begin, 'Dragging must request high refresh before finger release'
source = (root / 'submodules/Display/Source/DisplayLinkAnimator.swift').read_text().split('public final class DisplayLinkTarget:', 1)[0].replace('import UIKit', '')
backend = (root / 'submodules/TelegramUI/Sources/CoreListChatHistoryBackend.swift').read_text()
tracking = backend.split('    private var isTracking = false', 1)[1].split('    // Backing state for the header flashing driver', 1)[0]
leave = backend.split('    override func didExitHierarchy() {', 1)[1].split('    deinit {', 1)[0].replace('        super.didExitHierarchy()\n', '')
source += '\nfinal class CoreListTrackingFixture {\n    private var isTracking = false' + tracking + '''
    func beginDragging() { self.isTracking = true }
    func endDragging() { self.isTracking = false }
    func leaveHierarchy() {
''' + leave + '\n}\n'
with tempfile.TemporaryDirectory(prefix='scroll-refresh-') as directory:
    p = Path(directory)
    (p / 'Driver.swift').write_text(source)
    subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', str(Path(__file__).parent / 'UIKitStubs.swift'), str(p / 'Driver.swift'), str(Path(__file__).parent / 'main.swift'), '-o', str(p / 'test')], check=True)
    subprocess.run([str(p / 'test')], check=True)
