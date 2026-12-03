import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import PagerComponent
import ComponentDisplayAdapters
import BundleIconComponent
import GlassBackgroundComponent
import AppBundle
import PatchgramDesignCore

final class EntityKeyboardBottomPanelButton: Component {
    let icon: String
    let theme: PresentationTheme
    let action: () -> Void
    let holdAction: (() -> Void)?
    
    init(
        icon: String,
        theme: PresentationTheme,
        action: @escaping () -> Void,
        holdAction: (() -> Void)? = nil
    ) {
        self.icon = icon
        self.theme = theme
        self.action = action
        self.holdAction = holdAction
    }
    
    static func ==(lhs: EntityKeyboardBottomPanelButton, rhs: EntityKeyboardBottomPanelButton) -> Bool {
        if lhs.icon != rhs.icon {
            return false
        }
        if lhs.theme !== rhs.theme {
            return false
        }
        if (lhs.holdAction == nil) != (rhs.holdAction == nil) {
            return false
        }
        return true
    }
    
    /// The glass bar's icons are 30pt and sit on a circular plate that absorbs the size difference.
    /// 12.0 draws them bare at 24pt, so Old Design takes that repo's own artwork rather than scaling
    /// the newer one down.
    private static func legacyIconName(_ icon: String) -> String {
        switch icon {
        case "Chat/Input/Media/EntityInputSettingsIcon", "Chat/Input/Media/EntityInputGlobeIcon", "Chat/Input/Media/EntityInputClearIcon":
            return icon + "Legacy"
        default:
            return icon
        }
    }

    final class View: UIView {
        private let backgroundView: GlassBackgroundView
        let buttonView: HighlightTrackingButton
        let iconView: GlassBackgroundView.ContentImageView
        let tintMaskContainer: UIView

        private var holdActionTriggerred: Bool = false
        private var holdActionTimer: Timer?
        private var resolvedIconName: String?

        var component: EntityKeyboardBottomPanelButton?

//        private var currentIsHighlighted: Bool = false {
//            didSet {
//                if self.currentIsHighlighted != oldValue {
//                    self.updateAlpha(transition: .immediate)
//                }
//            }
//        }
        
        override init(frame: CGRect) {
            self.backgroundView = GlassBackgroundView()
            
            self.buttonView = HighlightTrackingButton()
            
            self.iconView = GlassBackgroundView.ContentImageView()
            self.iconView.isUserInteractionEnabled = false
            
            self.tintMaskContainer = UIView()
            self.tintMaskContainer.addSubview(self.iconView.tintMask)
            
            super.init(frame: frame)

            self.addSubview(self.backgroundView)
            self.backgroundView.contentView.addSubview(self.iconView)
            self.backgroundView.contentView.addSubview(self.buttonView)
            
            self.buttonView.addTarget(self, action: #selector(self.pressed), for: .touchUpInside)

            // 12.0's `Button` dims what it is drawing while it is held, and repeats the backspace for as
            // long as it is held down. Neither survived the glass rewrite: the plate took over the press
            // feedback, and there is no plate here.
            self.buttonView.highligthedChanged = { [weak self] highlighted in
                guard let self else {
                    return
                }
                if highlighted {
                    self.iconView.layer.removeAnimation(forKey: "opacity")
                    self.iconView.alpha = 0.6
                    self.beginHoldActionIfNeeded()
                } else {
                    self.iconView.alpha = 1.0
                    self.iconView.layer.animateAlpha(from: 0.6, to: 1.0, duration: 0.2)
                    self.endHoldAction()
                }
            }
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            self.holdActionTimer?.invalidate()
        }
        
        @objc private func pressed() {
            if self.holdActionTriggerred {
                self.holdActionTriggerred = false
            } else {
                self.component?.action()
            }
        }

        /// A button with a hold action fires once on touch-down and then repeats while held, so the tap
        /// on release must not fire a second time — `holdActionTriggerred` is what swallows it.
        private func beginHoldActionIfNeeded() {
            guard let component = self.component, component.holdAction != nil else {
                return
            }
            self.holdActionTriggerred = true
            component.action()

            self.holdActionTimer?.invalidate()
            let holdActionTimer = Timer(timeInterval: 0.5, repeats: false, block: { [weak self] _ in
                guard let self else {
                    return
                }
                self.holdActionTimer?.invalidate()
                self.component?.holdAction?()
                self.beginRepeatingHoldAction()
            })
            self.holdActionTimer = holdActionTimer
            RunLoop.main.add(holdActionTimer, forMode: .common)
        }

        private func beginRepeatingHoldAction() {
            self.holdActionTimer?.invalidate()
            let holdActionTimer = Timer(timeInterval: 0.1, repeats: true, block: { [weak self] _ in
                self?.component?.holdAction?()
            })
            self.holdActionTimer = holdActionTimer
            RunLoop.main.add(holdActionTimer, forMode: .common)
        }

        private func endHoldAction() {
            self.holdActionTimer?.invalidate()
            self.holdActionTimer = nil
        }

//        override public func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
//            self.currentIsHighlighted = true
//            
//            self.holdActionTriggerred = false
//            
//            if self.component?.holdAction != nil {
//                self.holdActionTriggerred = true
//                self.component?.action()
//                
//                self.holdActionTimer?.invalidate()
//                let holdActionTimer = Timer(timeInterval: 0.5, repeats: false, block: { [weak self] _ in
//                    guard let strongSelf = self else {
//                        return
//                    }
//                    strongSelf.holdActionTimer?.invalidate()
//                    strongSelf.component?.holdAction?()
//                    strongSelf.beginExecuteHoldActionTimer()
//                })
//                self.holdActionTimer = holdActionTimer
//                RunLoop.main.add(holdActionTimer, forMode: .common)
//            }
//            
//            return super.beginTracking(touch, with: event)
//        }
        
//        private func beginExecuteHoldActionTimer() {
//            self.holdActionTimer?.invalidate()
//            let holdActionTimer = Timer(timeInterval: 0.1, repeats: true, block: { [weak self] _ in
//                guard let strongSelf = self else {
//                    return
//                }
//                strongSelf.component?.holdAction?()
//            })
//            self.holdActionTimer = holdActionTimer
//            RunLoop.main.add(holdActionTimer, forMode: .common)
//        }
        
//        override public func endTracking(_ touch: UITouch?, with event: UIEvent?) {
//            self.currentIsHighlighted = false
//            
//            self.holdActionTimer?.invalidate()
//            self.holdActionTimer = nil
//            
//            super.endTracking(touch, with: event)
//        }
//        
//        override public func cancelTracking(with event: UIEvent?) {
//            self.currentIsHighlighted = false
//            
//            self.holdActionTimer?.invalidate()
//            self.holdActionTimer = nil
//            
//            super.cancelTracking(with: event)
//        }

//        private func updateAlpha(transition: ComponentTransition) {
//            let alpha: CGFloat = self.currentIsHighlighted ? 0.6 : 1.0
//            transition.setAlpha(view: self.iconView, alpha: alpha)
//        }
        
        func update(component: EntityKeyboardBottomPanelButton, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            let isLegacy = PatchgramDesign.isLegacyDesignEnabled
            let iconName = isLegacy ? EntityKeyboardBottomPanelButton.legacyIconName(component.icon) : component.icon
            if self.resolvedIconName != iconName {
                self.resolvedIconName = iconName
                self.iconView.image = UIImage(bundleImageName: iconName)?.withRenderingMode(.alwaysTemplate)
            }

            self.component = component

            // 12.0's gear/globe are bare 38pt icons in the media panel's own grey, with no chip
            // behind them; the glass design draws them on a 40pt circular plate.
            self.iconView.tintColor = isLegacy ? component.theme.chat.inputMediaPanel.panelIconColor : component.theme.chat.inputPanel.panelControlColor

            let size = isLegacy ? CGSize(width: 38.0, height: 38.0) : CGSize(width: 40.0, height: 40.0)

            if let image = self.iconView.image {
                let iconFrame = CGRect(origin: CGPoint(x: floor((size.width - image.size.width) * 0.5), y: floor((size.height - image.size.height) * 0.5)), size: image.size)
                self.iconView.frame = iconFrame
            }

            let tintColor: GlassBackgroundView.TintColor = .init(kind: isLegacy ? .clear : .panel)
            transition.setFrame(view: self.backgroundView, frame: CGRect(origin: CGPoint(), size: size))
            self.backgroundView.update(size: size, cornerRadius: size.height * 0.5, isDark: component.theme.overallDarkAppearance, tintColor: tintColor, isInteractive: !isLegacy, transition: transition)

            self.buttonView.frame = CGRect(origin: .zero, size: size)

            return size
        }
    }
    
    func makeView() -> View {
        return View(frame: CGRect())
    }
    
    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}
