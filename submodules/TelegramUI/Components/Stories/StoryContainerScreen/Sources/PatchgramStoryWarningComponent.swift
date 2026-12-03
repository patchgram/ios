import Foundation
import UIKit
import Display
import ComponentFlow
import SwiftSignalKit
import AccountContext
import TelegramCore
import TelegramPresentationData
import MultilineTextComponent
import BalancedTextComponent
import ButtonComponent
import PatchgramDesignCore

// Patchgram "Warn before View": the confirmation shown over a story before it is allowed to play.
//
// It is an in-screen overlay rather than a system alert on top of a black cover. That is not only
// cosmetic: the story underneath stays paused while this is up, and a paused story never runs its
// progress timer, which is what triggers the read receipt. The previous implementation let the story
// play behind an opaque cover and relied on a global flag to swallow the receipt after the fact.
final class PatchgramStoryWarningComponent: Component {
    let context: AccountContext
    let theme: PresentationTheme
    let strings: PresentationStrings
    let peer: EnginePeer?
    let isInStealthMode: Bool
    let action: () -> Void
    let close: () -> Void

    init(
        context: AccountContext,
        theme: PresentationTheme,
        strings: PresentationStrings,
        peer: EnginePeer?,
        isInStealthMode: Bool,
        action: @escaping () -> Void,
        close: @escaping () -> Void
    ) {
        self.context = context
        self.theme = theme
        self.strings = strings
        self.peer = peer
        self.isInStealthMode = isInStealthMode
        self.action = action
        self.close = close
    }

    static func ==(lhs: PatchgramStoryWarningComponent, rhs: PatchgramStoryWarningComponent) -> Bool {
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.peer != rhs.peer {
            return false
        }
        if lhs.isInStealthMode != rhs.isInStealthMode {
            return false
        }
        return true
    }

    final class View: UIView {
        private var component: PatchgramStoryWarningComponent?

        private let effectView: UIVisualEffectView
        private let containerView: UIView
        private let closeButton: HighlightableButton
        private let titleLabel = ComponentView<Empty>()
        private let descriptionLabel = ComponentView<Empty>()
        private let actionButton = ComponentView<Empty>()

        private var didAnimateOut = false

        override init(frame: CGRect) {
            self.effectView = UIVisualEffectView(effect: nil)
            self.containerView = UIView()
            self.closeButton = HighlightableButton()

            super.init(frame: frame)

            self.addSubview(self.effectView)
            self.addSubview(self.containerView)

            self.closeButton.setImage(UIImage(bundleImageName: "Stories/Close"), for: .normal)
            self.closeButton.addTarget(self, action: #selector(self.closePressed), for: .touchUpInside)
            self.addSubview(self.closeButton)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        @objc private func closePressed() {
            self.component?.close()
        }

        func animateIn() {
            self.didAnimateOut = false
            UIView.animate(withDuration: 0.2) {
                self.effectView.effect = UIBlurEffect(style: .dark)
            }
            self.containerView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
            self.containerView.layer.animateScale(from: 0.85, to: 1.0, duration: 0.4, timingFunction: kCAMediaTimingFunctionSpring)
        }

        func animateOut(completion: @escaping () -> Void) {
            guard !self.didAnimateOut else {
                return
            }
            self.didAnimateOut = true
            self.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { _ in
                completion()
            })
            self.containerView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
            self.containerView.layer.animateScale(from: 1.0, to: 1.1, duration: 0.4, timingFunction: kCAMediaTimingFunctionSpring, removeOnCompletion: false)
        }

        func update(component: PatchgramStoryWarningComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            self.component = component

            let sideInset: CGFloat = 48.0
            let topInset: CGFloat = min(48.0, floor(availableSize.width * 0.1))
            // Aligns with the story's own close button, which sits below the navigation strip.
            let navigationStripTopInset: CGFloat = 15.0

            let closeButtonSize = CGSize(width: 50.0, height: 64.0)
            self.closeButton.frame = CGRect(origin: CGPoint(x: availableSize.width - closeButtonSize.width, y: navigationStripTopInset + topInset), size: closeButtonSize)

            let authorName: String
            if let peer = component.peer {
                authorName = peer.displayTitle(strings: component.strings, displayOrder: .firstLast)
            } else {
                authorName = patchgramLocalized("the author")
            }

            let titleSize = self.titleLabel.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(
                        string: patchgramLocalized("View Story?"),
                        font: Font.semibold(20.0),
                        textColor: .white,
                        paragraphAlignment: .center
                    ))
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width - sideInset * 2.0, height: availableSize.height)
            )

            let noticeKey = component.isInStealthMode
                ? "Stealth mode is on, so %@ will not see that you viewed this story."
                : "%@ will see that you viewed this story."
            let textSize = self.descriptionLabel.update(
                transition: .immediate,
                component: AnyComponent(BalancedTextComponent(
                    text: .plain(NSAttributedString(
                        string: patchgramLocalizedFormat(noticeKey, authorName),
                        font: Font.regular(15.0),
                        textColor: UIColor(rgb: 0xffffff, alpha: 0.6),
                        paragraphAlignment: .center
                    )),
                    maximumNumberOfLines: 0,
                    lineSpacing: 0.2
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width - sideInset * 2.0, height: availableSize.height)
            )

            let buttonTitle = patchgramLocalized("View")
            let buttonSize = self.actionButton.update(
                transition: .immediate,
                component: AnyComponent(ButtonComponent(
                    background: ButtonComponent.Background(
                        color: component.theme.list.itemCheckColors.fillColor,
                        foreground: component.theme.list.itemCheckColors.foregroundColor,
                        pressedColor: component.theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.9)
                    ),
                    content: AnyComponentWithIdentity(
                        id: buttonTitle,
                        component: AnyComponent(ButtonTextContentComponent(
                            text: buttonTitle,
                            badge: 0,
                            textColor: component.theme.list.itemCheckColors.foregroundColor,
                            badgeBackground: component.theme.list.itemCheckColors.foregroundColor,
                            badgeForeground: component.theme.list.itemCheckColors.fillColor
                        ))
                    ),
                    isEnabled: true,
                    displaysProgress: false,
                    action: { [weak self] in
                        self?.component?.action()
                    }
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width - sideInset * 2.0, height: 50.0)
            )

            let titleSpacing: CGFloat = 7.0
            let buttonSpacing: CGFloat = 50.0
            let totalHeight = titleSize.height + titleSpacing + textSize.height + buttonSpacing + buttonSize.height
            let originY = (availableSize.height - totalHeight) / 2.0

            let titleFrame = CGRect(origin: CGPoint(x: (availableSize.width - titleSize.width) / 2.0, y: originY), size: titleSize)
            if let view = self.titleLabel.view {
                if view.superview == nil {
                    self.containerView.addSubview(view)
                }
                view.frame = titleFrame
            }

            let textFrame = CGRect(origin: CGPoint(x: (availableSize.width - textSize.width) / 2.0, y: titleFrame.maxY + titleSpacing), size: textSize)
            if let view = self.descriptionLabel.view {
                if view.superview == nil {
                    self.containerView.addSubview(view)
                }
                view.frame = textFrame
            }

            let buttonFrame = CGRect(origin: CGPoint(x: (availableSize.width - buttonSize.width) / 2.0, y: textFrame.maxY + buttonSpacing), size: buttonSize)
            if let view = self.actionButton.view {
                if view.superview == nil {
                    self.containerView.addSubview(view)
                }
                view.frame = buttonFrame
            }

            let bounds = CGRect(origin: CGPoint(), size: availableSize)
            self.effectView.frame = bounds
            self.containerView.frame = bounds

            return availableSize
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}
