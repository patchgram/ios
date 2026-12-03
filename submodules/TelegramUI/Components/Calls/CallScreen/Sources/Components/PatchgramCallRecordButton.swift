import Foundation
import UIKit
import Display

// Patchgram in-call "Record" pill. Shows "Record" (translucent dark, white text) when idle and
// "Recording" (solid white, dark text) while a recording is in progress.
final class PatchgramCallRecordButton: UIView {
    private let backgroundView: UIView
    private let dotView: UIView
    private let titleLabel: UILabel

    var pressAction: (() -> Void)?
    // Patchgram "Custom pitch": long-press opens the pitch context menu (source view = self).
    var longPressAction: ((UIView) -> Void)?

    override init(frame: CGRect) {
        self.backgroundView = UIView()
        self.dotView = UIView()
        self.titleLabel = UILabel()

        super.init(frame: frame)

        self.backgroundView.clipsToBounds = true
        self.addSubview(self.backgroundView)

        self.dotView.layer.cornerRadius = 4.0
        self.dotView.backgroundColor = UIColor(rgb: 0xFF3B30)
        self.addSubview(self.dotView)

        self.titleLabel.font = Font.semibold(15.0)
        self.titleLabel.textAlignment = .left
        self.addSubview(self.titleLabel)

        self.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapped)))
        self.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(self.longPressed(_:))))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func tapped() {
        self.pressAction?()
    }

    @objc private func longPressed(_ gestureRecognizer: UILongPressGestureRecognizer) {
        if gestureRecognizer.state == .began {
            self.longPressAction?(self)
        }
    }

    // Returns the intrinsic size for the given state.
    func size(title: String) -> CGSize {
        let width = (title as NSString).size(withAttributes: [.font: Font.semibold(15.0)]).width
        return CGSize(width: ceil(width) + 20.0 + 14.0, height: 34.0)
    }

    func update(isActive: Bool, title: String, size: CGSize) {
        if isActive {
            self.backgroundView.backgroundColor = .white
            self.titleLabel.textColor = .black
        } else {
            self.backgroundView.backgroundColor = UIColor(white: 0.0, alpha: 0.45)
            self.titleLabel.textColor = .white
        }
        self.titleLabel.text = title
        self.backgroundView.layer.cornerRadius = min(size.width, size.height) * 0.5
        self.backgroundView.frame = CGRect(origin: CGPoint(), size: size)
        let dotSize: CGFloat = 8.0
        self.dotView.frame = CGRect(origin: CGPoint(x: 10.0, y: (size.height - dotSize) * 0.5), size: CGSize(width: dotSize, height: dotSize))
        let titleX = self.dotView.frame.maxX + 6.0
        self.titleLabel.frame = CGRect(origin: CGPoint(x: titleX, y: 0.0), size: CGSize(width: size.width - titleX - 4.0, height: size.height))
    }
}
