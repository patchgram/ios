#!/usr/bin/env python3
"""Run production geometry on macOS without the full application build."""
from pathlib import Path
import subprocess
import sys
import tempfile

module = Path(__file__).resolve().parents[1]
source = module / 'Sources'
with tempfile.TemporaryDirectory(prefix='peer-info-header-') as directory:
    binary = str(Path(directory) / 'geometry')
    subprocess.run(['swiftc', str(source / 'PeerInfoHeaderLayout.swift'), str(module / 'Tests/PeerInfoHeaderLayoutTests.swift'), '-o', binary], check=True)
    subprocess.run([binary], check=True)

header = (source / 'PeerInfoHeaderNode.swift').read_text()
screen = (source / 'PeerInfoScreen.swift').read_text()
# Check integration as well as the isolated geometry: both row placement and reserved space
# must use the tested geometry, and the chip/music changes must remain design-gated.
assert 'let expandedBalanceRow = !sharesMusicBalanceRow && self.usesProfileDesign && !self.isSettings && self.isAvatarExpanded && currentWalletBalance != nil' in header
assert 'PeerInfoHeaderLayout.balanceReservation(hasMusic: currentSavedMusic != nil)' in header
assert 'balanceFrame = PeerInfoHeaderLayout.balanceFrame(size: balanceSize, statusBottom: max(subtitleFrame.maxY, usernameFrame.maxY) + titleOffset' in header
assert 'musicFrame.origin.y = PeerInfoHeaderLayout.musicOrigin(balanceFrame: expandedBalanceFrame)' in header
assert header.index('let conceptTrailingIconX = nextIconX') > header.index('nextIconX += 4.0 + patchgramIconSize.width')
assert 'titleLeadingExtension = -nextLeadingIconX + patchgramLeadingOverhang' in header
assert 'if !conceptCenteredExpandedTitle && !self.isSettings && self.subtitleRating != nil' in header
# Native custom-node hosting must see fully rendered content, with initial tint applied
# immediately to both glass and glyph; subsequent color changes retain their transition.
apply = screen.split('private func applyNavigationButtons(', 1)[1].split('private func applyNavigationGlass(', 1)[0]
assert apply.index('updateContentsColor(') < apply.index('recursivelyEnsureDisplaySynchronously(true)') < apply.index('self.navigationItems.apply(')
glass = screen.split('private func applyNavigationGlass(', 1)[1].split('func navigationButtonView(', 1)[0]
assert 'self.didApplyNavigationButtons ? transition : .immediate' in glass
assert glass.count('transition: colorTransition') == 2
subprocess.run(['swiftc', '-frontend', '-parse', str(source / 'PeerInfoHeaderLayout.swift'), str(source / 'PeerInfoHeaderNode.swift'), str(source / 'PeerInfoScreen.swift')], check=True)
print('profile header integration and Swift parse: passed')

subprocess.run([sys.executable, str(module / 'Tests/run_vertical_pipeline.py')], check=True)
