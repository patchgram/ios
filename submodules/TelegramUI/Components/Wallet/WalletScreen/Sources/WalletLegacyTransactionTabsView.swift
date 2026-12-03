import UIKit
import ComponentFlow
import Display
import TelegramPresentationData

/// The flat transaction header used by Old Design, matching the Stars panel chrome.
final class WalletLegacyTransactionTabsView: UIView {
    private let backgroundView = UIView()
    private let mergedBackgroundView = UIView()
    private let separatorView = UIView()
    private let underlineView = UIView()
    private let buttons = [UIButton(type: .custom), UIButton(type: .custom)]
    var selected: ((Int) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.clipsToBounds = true
        self.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        self.addSubview(self.backgroundView)
        self.addSubview(self.mergedBackgroundView)
        self.addSubview(self.separatorView)
        self.underlineView.layer.cornerRadius = 2.0
        self.underlineView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        self.addSubview(self.underlineView)
        for (index, button) in self.buttons.enumerated() {
            button.tag = index
            button.titleLabel?.font = Font.medium(14.0)
            button.addTarget(self, action: #selector(self.pressed(_:)), for: .touchUpInside)
            self.addSubview(button)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func pressed(_ sender: UIButton) {
        self.selected?(sender.tag)
    }

    func update(theme: PresentationTheme, titles: [String], selectedIndex: Int, size: CGSize, transition: ComponentTransition) {
        self.backgroundView.backgroundColor = theme.list.itemBlocksBackgroundColor
        self.mergedBackgroundView.backgroundColor = theme.rootController.navigationBar.blurredBackgroundColor
        self.separatorView.backgroundColor = theme.list.itemBlocksSeparatorColor
        self.underlineView.backgroundColor = theme.list.itemAccentColor
        transition.setFrame(view: self.backgroundView, frame: CGRect(origin: .zero, size: size))
        transition.setFrame(view: self.mergedBackgroundView, frame: CGRect(origin: .zero, size: size))
        transition.setFrame(view: self.separatorView, frame: CGRect(x: 0.0, y: size.height - UIScreenPixel, width: size.width, height: UIScreenPixel))
        let itemWidth = max(0.0, size.width - 32.0) / CGFloat(self.buttons.count)
        for (index, button) in self.buttons.enumerated() {
            button.setTitle(titles[index], for: .normal)
            button.setTitleColor(index == selectedIndex ? theme.list.itemAccentColor : theme.list.itemSecondaryTextColor, for: .normal)
            button.accessibilityTraits = index == selectedIndex ? [.button, .selected] : [.button]
            let frame = CGRect(x: 16.0 + CGFloat(index) * itemWidth, y: 0.0, width: itemWidth, height: size.height)
            transition.setFrame(view: button, frame: frame)
            if index == selectedIndex {
                let titleWidth = min(itemWidth, button.titleLabel?.sizeThatFits(CGSize(width: itemWidth, height: size.height)).width ?? 0.0)
                transition.setFrame(view: self.underlineView, frame: CGRect(x: frame.minX + floor((itemWidth - titleWidth) / 2.0), y: size.height - 3.0, width: titleWidth, height: 3.0))
            }
        }
    }

    func updateHasContent(_ hasContent: Bool) {
        self.layer.maskedCorners = hasContent
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        self.separatorView.isHidden = !hasContent
    }

    func updateNavigationMergeFactor(_ fraction: CGFloat, transition: ComponentTransition) {
        transition.setAlpha(view: self.backgroundView, alpha: 1.0 - fraction)
        transition.setAlpha(view: self.mergedBackgroundView, alpha: fraction)
        transition.setCornerRadius(layer: self.layer, cornerRadius: 11.0 * (1.0 - fraction))
    }
}
