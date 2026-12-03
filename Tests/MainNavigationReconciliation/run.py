from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[2]
header = (root/'submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoHeaderNode.swift').read_text()
a = header.index('        let avatarCenter')
# Stop after the avatar interpolation; title layout now has its own geometry pass.
b = header.index('        let measuredTitleHeight =', a)
production = header[a:b]
harness = '''import Foundation
import CoreGraphics
extension CGRect { var center: CGPoint { CGPoint(x: midX, y: midY) } }
func center(avatarFrame: CGRect, transitionSourceAvatarFrame: CGRect?, transitionFraction: CGFloat) -> CGPoint {
''' + production + '''
return avatarCenter
}
let destination = CGRect(x: 100, y: 90, width: 100, height: 100)
let source = CGRect(x: 380, y: 62, width: 37, height: 37)
for fraction: CGFloat in [0, 0.25, 0.5, 0.75, 1] {
    let actual = center(avatarFrame: destination, transitionSourceAvatarFrame: source, transitionFraction: fraction)
    let expected = CGPoint(x: destination.midX * (1 - fraction) + source.midX * fraction, y: destination.midY * (1 - fraction) + source.midY * fraction)
    precondition(actual == expected, "legacy morph must follow source and destination")
}
precondition(center(avatarFrame: destination, transitionSourceAvatarFrame: nil, transitionFraction: 0.6) == CGPoint(x: destination.midX, y: destination.midY))
print("PASS: 6 production legacy avatar morph positions")
'''
with tempfile.TemporaryDirectory(prefix='main-navigation-reconciliation-') as directory:
    source = Path(directory)/'main.swift'; source.write_text(harness)
    subprocess.run(['xcrun','swift',str(source)],check=True)
assert header.count('updateTransitionFraction(transitionFraction, transition: transition)') >= 3
assert 'minSize: CGSize(width: usesConceptMusicBubble ? 0.0 : musicBandWidth' in header
for name in ['submodules/TelegramUI/Sources/AppDelegate.swift','submodules/TelegramUI/Components/ShareExtensionContext/Sources/ShareExtensionContext.swift']:
    assert 'PatchgramDesign.isLegacyDesignEnabled || presentationData.theme.style == .legacy' in (root/name).read_text()
print('PASS: avatar transition fraction, strip-safe music, application and extension renderer selection')
