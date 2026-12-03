#!/usr/bin/env python3
"""Run the header's actual row-allocation expressions without UIKit.

Extract production statements rather than duplicating corrected constants in the test.
The screenshot regression is an expanded other-peer profile with normal buttons.
Action buttons are currently disabled by peerInfoHeaderActionButtons; their existing
layout is checked for the new status anchor, not asserted to be overlap-free.
"""
from pathlib import Path
import subprocess
import tempfile

module = Path(__file__).resolve().parents[1]
source = (module / 'Sources/PeerInfoHeaderNode.swift').read_text()
def between(start, end):
    return source[source.index(start):source.index(end, source.index(start))]
flags = between('        let usesConceptMusicBubble =', '        let isLandscape =')
title = between('            var minTitleFrame =', '            titleFrame = CGRect(origin: CGPoint(x: minTitleFrame.midX')
button = between('        var buttonRightOrigin =', '        var effectiveButtonsBackgroundColor =')
music = between('            var musicFrame =', '            if let sharedBalanceSize, let balanceView')
collapsed = between('        if (currentWalletBalance != nil || hasConceptMediaRow)', '        let rawHeight: CGFloat')
balance_line = next(line.strip() for line in source.splitlines() if 'balanceFrame = PeerInfoHeaderLayout.balanceFrame(' in line)
# Ensure status really follows the lifted title; a standalone helper test missed this pipeline.
assert 'y: minTitleFrame.maxY + 2.0' in source
assert 'y: minTitleFrame.midY - usernameSize.height / 2.0' in source
assert 'let conceptDiameter: CGFloat = 64.0' in (module / 'Sources/PeerInfoHeaderButtonNode.swift').read_text()
# Both pills must use the same surface and fade; the concept music must bypass
# the external mask/glass that previously survived after the balance faded.
assert 'if displaysMusicOverlay && !usesConceptMusicBubble {' in source
assert 'let buttonsBackgroundIsUsed = !self.usesProfileDesign' in source
assert 'background: usesConceptMusicBubble ? AnyComponent(RoundedRectangle(color: contentButtonBackgroundColor' in source
for view in ['musicView', 'balanceView']:
    assert f'updateAlpha(layer: {view}.layer, alpha: backgroundBannerAlpha * (1.0 - titleCollapseFraction))' in source
assert 'fullMusicBandWidth - (sharedBalanceSize.map { $0.width + PeerInfoHeaderLayout.rowSpacing } ?? 0.0)' in source
harness = '''import Foundation
import CoreGraphics
let UIScreenPixel: CGFloat = 1.0 / 3.0
struct Rows { let balance: CGRect?; let buttons: CGRect?; let music: CGRect?; let shared: Bool; let bottom: CGFloat; let statusBottom: CGFloat }
enum PeerInfoHeaderButtonNode { static let conceptDiameter: CGFloat = 64 }
final class Header {
 let usesProfileDesign: Bool; let isSettings = false; let isMyProfile: Bool; let isAvatarExpanded: Bool
 init(new: Bool, own: Bool, expanded: Bool) { usesProfileDesign = new; isMyProfile = own; isAvatarExpanded = expanded }
 func layout(music hasMusic: Bool, balance hasBalance: Bool, buttons: Bool, actions: Bool, offset: CGFloat) -> Rows {
 let currentSavedMusic: Int? = hasMusic ? 1 : nil
 let currentWalletBalance: Int? = hasBalance ? 1 : nil
 let buttonKeys = buttons ? [1] : []
 let actionButtonKeys = actions ? [1] : []
 let hasBackground = true
''' + flags + '''
 let expandedAvatarHeight: CGFloat = 640
 let minTitleX: CGFloat = 16
 let minTitleSize = CGSize(width: 180, height: 34)
 let subtitleSize = CGSize(width: 100, height: 21)
 let usernameSize = CGSize(width: 80, height: 20)
 let subtitleRowIsEmpty = false
''' + title + '''
 let titleBottom: CGFloat = self.isAvatarExpanded ? minTitleFrame.maxY : 243
 let subtitleFrame = CGRect(x: 16, y: titleBottom + (self.isAvatarExpanded ? 2 : 1), width: 100, height: 21)
 let usernameFrame = CGRect(x: 250, y: self.isAvatarExpanded ? minTitleFrame.midY - 10 : titleBottom + 1, width: 80, height: 20)
 let titleOffset = -offset
 let width: CGFloat = 390; let stripLeft: CGFloat = 16; let stripRight: CGFloat = 16
 let balanceSize = CGSize(width: 120, height: 20)
 var balanceFrame = CGRect.zero
 var expandedBalanceFrame: CGRect?
 if hasConceptMediaRow && hasBalance {
''' + balance_line + '''
 expandedBalanceFrame = balanceFrame
 }
 var panelWithAvatarHeight: CGFloat = 290
 let navigationHeight: CGFloat = 100
''' + collapsed + '''
 let baseBackgroundHeight: CGFloat = self.isAvatarExpanded ? expandedAvatarHeight : navigationHeight + panelWithAvatarHeight + (self.isMyProfile ? 20 : 99) + bottomInset
 let backgroundHeight = baseBackgroundHeight - offset
 let apparentBackgroundHeight = backgroundHeight
 let buttonSideInset: CGFloat = 16
 let buttonSize = CGSize(width: 64, height: self.usesProfileDesign ? 64 : 58)
 let actionButtonSize = CGSize(width: 100, height: 40)
''' + button + '''
 let displaysMusicOverlay = true
 let musicSize = CGSize(width: 180, height: musicHeight)
 let musicX: CGFloat = 0
''' + music + '''
 if sharesMusicBalanceRow, hasMusic {
  expandedBalanceFrame = PeerInfoHeaderLayout.sharedMusicBalanceFrames(musicSize: musicSize, balanceSize: CGSize(width: 120, height: 28), band: CGRect(x: 16, y: 0, width: 358, height: 0), originY: musicFrame.minY).balance
 }
 return Rows(balance: expandedBalanceFrame, buttons: buttons ? CGRect(origin: buttonRightOrigin, size: buttonSize) : nil, music: hasMusic ? musicFrame : nil, shared: sharesMusicBalanceRow, bottom: bottomInset, statusBottom: max(subtitleFrame.maxY, usernameFrame.maxY) + titleOffset)
 }
}
for offset: CGFloat in [0, 20, 60, 120] {
 for own in [false, true] {
  for expanded in [false, true] {
   for hasMusic in [false, true] {
    for hasBalance in [false, true] {
     let rows = Header(new: true, own: own, expanded: expanded).layout(music: hasMusic, balance: hasBalance, buttons: !own, actions: false, offset: offset)
     assert(rows.shared == (hasMusic && hasBalance))
     if let music = rows.music { assert(abs(music.minY - rows.statusBottom - 8) < 0.001) }
     if let balance = rows.balance { assert(abs(balance.minY - rows.statusBottom - 8) < 0.001) }
     if let buttons = rows.buttons {
      if let music = rows.music { assert(music.maxY + 16 <= buttons.minY + 0.001, "music overlaps button row") }
      if let balance = rows.balance { assert(balance.maxY + 16 <= buttons.minY + 0.001, "balance overlaps button row") }
     }
     if !hasMusic && !hasBalance { assert(rows.music == nil && rows.balance == nil && !rows.shared) }
     if !expanded { assert(rows.bottom == 0) }
     let stock = Header(new: false, own: own, expanded: expanded).layout(music: hasMusic, balance: hasBalance, buttons: !own, actions: false, offset: offset)
     assert(!stock.shared)
     // The currently unreachable action buttons do not alter the new media-row status anchor.
     let actions = Header(new: true, own: own, expanded: expanded).layout(music: hasMusic, balance: hasBalance, buttons: !own, actions: true, offset: offset)
     if let music = actions.music { assert(abs(music.minY - actions.statusBottom - 8) < 0.001) }
    }
   }
  }
 }
}
// Long track titles are capped before the shared-frame helper; exercise narrow
// and tablet bands with a music label filling its complete allocated budget.
for width: CGFloat in [248, 288, 358, 600] {
 for balanceWidth: CGFloat in [80, width * 0.4] {
  let musicWidth = width - balanceWidth - PeerInfoHeaderLayout.rowSpacing
  let frames = PeerInfoHeaderLayout.sharedMusicBalanceFrames(musicSize: CGSize(width: musicWidth, height: 28), balanceSize: CGSize(width: balanceWidth, height: 28), band: CGRect(x: 16, y: 0, width: width, height: 0), originY: 250)
  assert(frames.music.minX >= 16 && frames.balance.maxX <= 16 + width)
  assert(frames.balance.minX - frames.music.maxX == 8)
 }
}
print("actual header vertical pipeline: shared status/media/buttons, own/other, all media combinations, old/new, expanded/collapsed and offsets passed")
'''
with tempfile.TemporaryDirectory(prefix='profile-vertical-') as directory:
    path = Path(directory) / 'main.swift'
    path.write_text(harness)
    binary = str(Path(directory) / 'vertical')
    subprocess.run(['swiftc', '-suppress-warnings', str(module / 'Sources/PeerInfoHeaderLayout.swift'), str(path), '-o', binary], check=True)
    subprocess.run([binary], check=True)
