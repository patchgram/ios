import Foundation
import UIKit
import Display
import AppBundle

// Patchgram in-call "Soundpad" button: the four-rounded-tiles-in-a-circle glyph in a round
// translucent pill, next to the record button. Turns solid white while a sound is playing, the
// way the record button does while recording.
final class PatchgramCallSoundpadButton: UIView {
    private let backgroundView: UIView
    private let iconView: UIImageView

    var pressAction: (() -> Void)?

    override init(frame: CGRect) {
        self.backgroundView = UIView()
        self.iconView = UIImageView()

        super.init(frame: frame)

        self.backgroundView.clipsToBounds = true
        self.addSubview(self.backgroundView)

        self.iconView.image = UIImage(bundleImageName: "PatchgramSoundpad")?.withRenderingMode(.alwaysTemplate)
        self.iconView.contentMode = .scaleAspectFit
        self.addSubview(self.iconView)

        self.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapped)))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func tapped() {
        self.pressAction?()
    }

    func size() -> CGSize {
        return CGSize(width: 34.0, height: 34.0)
    }

    func update(isActive: Bool, size: CGSize) {
        if isActive {
            self.backgroundView.backgroundColor = .white
            self.iconView.tintColor = .black
        } else {
            self.backgroundView.backgroundColor = UIColor(white: 0.0, alpha: 0.45)
            self.iconView.tintColor = .white
        }
        self.backgroundView.layer.cornerRadius = min(size.width, size.height) * 0.5
        self.backgroundView.frame = CGRect(origin: CGPoint(), size: size)
        let iconInset: CGFloat = 6.0
        self.iconView.frame = CGRect(origin: CGPoint(), size: size).insetBy(dx: iconInset, dy: iconInset)
    }
}
