import Foundation
import UIKit
import Display
import TelegramPresentationData

// Patchgram: what the camera tile shows while "Camera Preview in Gallery" is off — a flat neutral
// plate with the crossed-out eye on it, rather than the bare tile the legacy path used to leave or
// the stock placeholder the modern one drew. Tapping it reveals the preview for this picker only;
// the plate owns the gesture because it sits above the tile and takes the touch first.
final class PatchgramCameraPreviewPlateView: UIView {
    private let iconView: UIImageView

    var pressed: (() -> Void)?

    init(theme: PresentationTheme) {
        self.iconView = UIImageView()

        super.init(frame: CGRect())

        self.backgroundColor = theme.list.mediaPlaceholderColor
        self.clipsToBounds = true

        self.iconView.image = generateTintedImage(image: UIImage(bundleImageName: "PatchgramStoryHide"), color: theme.list.itemSecondaryTextColor)
        self.iconView.contentMode = .scaleAspectFit
        self.addSubview(self.iconView)

        self.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapped)))
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    @objc private func tapped() {
        self.pressed?()
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        let side = floor(min(self.bounds.width, self.bounds.height) * 0.4)
        self.iconView.frame = CGRect(
            x: floor((self.bounds.width - side) * 0.5),
            y: floor((self.bounds.height - side) * 0.5),
            width: side,
            height: side
        )
    }
}
