#!/usr/bin/env python3
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[2]
path = root / 'submodules/TelegramUI/Components/Wallet/WalletCardComponent/Sources/WalletGiftChipGlassView.swift'
assert path.exists(), 'gift backdrop must have a projection-safe 2D host'
source = path.read_text()
geometry = source[source.index('struct WalletGiftGlassGeometry'):source.index('/// Keeps UIKit')]
checks = r'''
var checks = 0
for tilt: CGFloat in [0, 0.2, 0.5, 0.85] {
    let geometry = walletGiftGlassGeometry(frame: CGRect(x: 270, y: 30, width: 64, height: 64), cornerRadius: 14, project: { point in
        let w = 1 + (point.y - 120) * tilt / 650
        return CGPoint(x: 185 + (point.x - 185) / w, y: 120 + (point.y - 120) * (1 - tilt * 0.3) / w)
    })
    precondition(!geometry.frame.isEmpty && geometry.frame.width.isFinite)
    precondition(geometry.cornerRadius > 0 && geometry.cornerRadius < geometry.frame.height * 0.5)
    precondition(geometry.path.boundingBoxOfPath.minX >= -0.001)
    precondition(geometry.path.boundingBoxOfPath.maxX <= geometry.frame.width + 0.001)
    precondition(!geometry.path.contains(CGPoint(x: 0.01, y: 0.01)))
    precondition(geometry.path.contains(CGPoint(x: geometry.frame.width * 0.5, y: geometry.frame.height * 0.5)))
    checks += 6
}

for pitch: CGFloat in [-0.4, -0.01, 0, 0.01, 0.4] {
    for yaw: CGFloat in [-0.22, 0, 0.22] {
        var original = CATransform3DIdentity
        original.m34 = -1 / 650.0
        original = CATransform3DRotate(original, pitch, 1, 0, 0)
        original = CATransform3DRotate(original, yaw, 0, 1, 0)
        original = CATransform3DScale(original, 0.7, 0.7, 1)
        let flattened = walletGiftGlassOrderedProjection(original)
        for x: CGFloat in [-175, 0, 175] {
            for y: CGFloat in [-110, 0, 110] {
                func projected(_ t: CATransform3D) -> (CGFloat, CGFloat, CGFloat) {
                    let w = x * t.m14 + y * t.m24 + t.m44
                    return ((x * t.m11 + y * t.m21 + t.m41) / w,
                            (x * t.m12 + y * t.m22 + t.m42) / w,
                            (x * t.m13 + y * t.m23 + t.m43) / w)
                }
                let before = projected(original), after = projected(flattened)
                precondition(abs(before.0 - after.0) < 0.00001 && abs(before.1 - after.1) < 0.00001, "x/y perspective must be preserved")
                precondition(abs(after.2) < 0.00001, "tilt depth must not cross the upright glass plane")
                precondition(127.98 + after.2 < 127.99 && 128.0 + after.2 > 127.99)
                checks += 3
            }
        }
    }
}
print("PASS: \(checks) rounded projection, unchanged x/y and actual z-plane ordering checks")
'''
with tempfile.TemporaryDirectory(prefix='wallet-gift-glass-') as directory:
    probe = Path(directory) / 'main.swift'
    probe.write_text('import Foundation\nimport CoreGraphics\nimport QuartzCore\n' + geometry + checks)
    subprocess.run(['xcrun', 'swift', str(probe)], check=True)
card = (path.parent / 'WalletCardComponent.swift').read_text()
assert 'self.insertSubview(glass, belowSubview: self.foregroundView)' in card
assert 'self.giftChipGlass != nil ? walletGiftGlassOrderedProjection(perspectiveTransform) : perspectiveTransform' in card
assert 'self.foregroundView.layer.transform = giftSurfaceTransform' in card
assert 'self.giftBackgroundView.layer.transform = giftSurfaceTransform' in card
assert 'let projectedQuad = self.projectedQuad(for: perspectiveTransform)' in card
assert 'self.giftChip.insertSubview(glass' not in card
assert 'self.giftChip.backgroundColor = UIColor.white.withAlphaComponent(0.25)' in card
assert 'self.giftChipGlass?.update(frame: self.giftChip.frame' in card
assert 'self.qrButton.view, self.giftChip, self.giftChipGlass, self.address.view' in card
assert 'UIVisualEffectView' not in card, 'native effects must be isolated from card 3D subtree'
assert 'appearanceSnapshot = self.snapshotView(afterScreenUpdates: false)' in card
assert 'snapshot.frame = self.bounds' in card and 'snapshot.layer.zPosition = Self.foregroundZPosition + 1.0' in card
assert 'appearanceSnapshot = self.foregroundView.snapshotView(afterScreenUpdates: false)' in card
assert 'self.giftChipGlass?.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)' in card
print('PASS: projection-safe hierarchy, entry fade, upright appearance snapshots and legacy flat style')
