#!/usr/bin/env python3
"""Exercise production wallet action geometry and Add Funds control absence."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
geometry = root / "submodules/TelegramUI/Components/Wallet/PeerWalletScreen/Sources/PeerWalletActionButtonGeometry.swift"
source = geometry.read_text().replace("import UIKit", "import Foundation\nimport CoreGraphics\nstruct UIEdgeInsets { let top, left, bottom, right: CGFloat }")
checks = r"""
var checks = 0
func check(_ value: Bool, _ message: String) {
    precondition(value, message)
    checks += 1
}
for size in [CGSize(width: 320, height: 568), CGSize(width: 393, height: 852), CGSize(width: 430, height: 932), CGSize(width: 768, height: 1024)] {
    for bottom: CGFloat in [0, 21, 34] {
        let insets = UIEdgeInsets(top: 0, left: 0, bottom: bottom, right: 0)
        let legacy = peerWalletActionButtonGeometry(size: size, safeInsets: insets, isLegacy: true)
        check(legacy.frame.height == 50 && legacy.cornerRadius == 10, "12.0 button dimensions")
        check(legacy.frame.midX == floor(size.width / 2) || abs(legacy.frame.midX - size.width / 2) <= 0.5, "centered legacy button")
        check(size.height - legacy.frame.maxY >= bottom + 8, "home indicator clearance")
        check(legacy.frame.minX >= 16 && legacy.frame.maxX <= size.width - 16, "legacy side margins")
        let modern = peerWalletActionButtonGeometry(size: size, safeInsets: insets, isLegacy: false)
        check(modern.frame.height == 52 && modern.cornerRadius == 26, "modern pill retained")
        check(modern.frame.width == min(430, size.width - 60), "modern width unchanged")
        check(modern.frame.maxY == size.height - 30, "modern position unchanged")
    }
}
let asymmetric = peerWalletActionButtonGeometry(size: CGSize(width: 600, height: 900), safeInsets: UIEdgeInsets(top: 0, left: 90, bottom: 34, right: 0), isLegacy: true)
check(asymmetric.frame.minX >= 106 && asymmetric.frame.maxX <= 584, "legacy button clears side strip")
print("PASS: \(checks) wallet action geometry checks")
"""
with tempfile.TemporaryDirectory(prefix="wallet-visual-geometry-") as temporary:
    path = Path(temporary) / "main.swift"
    path.write_text(source + checks)
    subprocess.run(["xcrun", "swift", str(path)], check=True)
receive = (root / "submodules/TelegramUI/Components/Wallet/WalletReceiveScreen/Sources/WalletReceiveScreen.swift").read_text()
assert "buyButton" not in receive and "Wallet_Receive_Buy" not in receive, "Add Funds must not build or reserve space for Buy in any design"
assert "let contentHeight = explanationTop + explanationSize.height + max(22.0, environment.safeInsets.bottom + 12.0)" in receive
peer = (root / "submodules/TelegramUI/Components/Wallet/PeerWalletScreen/Sources/PeerWalletScreen.swift").read_text()
assert "containerSize: buttonGeometry.frame.size" in peer and "cornerRadius: buttonGeometry.cornerRadius" in peer
print("PASS: Add Funds Buy absent in all designs and user-wallet button consumes production geometry")
