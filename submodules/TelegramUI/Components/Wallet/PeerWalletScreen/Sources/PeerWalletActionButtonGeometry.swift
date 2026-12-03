import UIKit

/// Keep the 12.0 action-button shape in Old Design, including its home-indicator clearance.
func peerWalletActionButtonGeometry(size: CGSize, safeInsets: UIEdgeInsets, isLegacy: Bool) -> (frame: CGRect, cornerRadius: CGFloat) {
    guard isLegacy else {
        let width = max(1.0, min(430.0, size.width - 60.0))
        return (CGRect(x: floor((size.width - width) * 0.5), y: size.height - 30.0 - 52.0, width: width, height: 52.0), 26.0)
    }
    let height: CGFloat = 50.0
    let sideInset: CGFloat = 16.0
    let width = max(1.0, min(430.0, size.width - safeInsets.left - safeInsets.right - sideInset * 2.0))
    let bottomInset: CGFloat = max(16.0, safeInsets.bottom + 8.0)
    let frame = CGRect(x: safeInsets.left + floor((size.width - safeInsets.left - safeInsets.right - width) * 0.5), y: size.height - bottomInset - height, width: width, height: height)
    return (frame, 10.0)
}
