import Foundation
import UIKit
import Display
import AsyncDisplayKit
import ComponentFlow
import SwiftSignalKit
import ViewControllerComponent
import ComponentDisplayAdapters
import TelegramPresentationData
import AccountContext
import TelegramCore
import MultilineTextComponent
import EmojiStatusComponent
import TelegramStringFormatting
import CheckNode
import PatchgramDesignCore

final class StoragePeerTypeItemComponent: Component {
    enum ActionType {
        case toggle
        case generic
    }

    /// What the row's trailing edge shows. `nil` keeps the stock choice: up/down arrows for a row that
    /// opens a menu of values, a disclosure arrow for one without a value.
    enum Accessory: Equatable {
        case disclosure
        case none
    }
    
    /// In a `multiline` row a title or subtitle that does not fit wraps to the next line and makes the row taller.
    /// `regular` is the stock row: one line each, at a fixed height.
    enum Style {
        case regular
        case multiline
    }
    
    let theme: PresentationTheme
    let icon: UIImage
    let title: String
    let subtitle: String?
    let value: String
    let hasNext: Bool
    let accessory: Accessory?
    let style: Style
    let action: ((View) -> Void)?
    
    init(
        theme: PresentationTheme,
        icon: UIImage,
        title: String,
        subtitle: String?,
        value: String,
        hasNext: Bool,
        accessory: Accessory? = nil,
        style: Style = .regular,
        action: ((View) -> Void)?
    ) {
        self.theme = theme
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.value = value
        self.hasNext = hasNext
        self.accessory = accessory
        self.style = style
        self.action = action
    }
    
    static func ==(lhs: StoragePeerTypeItemComponent, rhs: StoragePeerTypeItemComponent) -> Bool {
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.icon !== rhs.icon {
            return false
        }
        if lhs.title != rhs.title {
            return false
        }
        if lhs.subtitle != rhs.subtitle {
            return false
        }
        if lhs.value != rhs.value {
            return false
        }
        if lhs.hasNext != rhs.hasNext {
            return false
        }
        if lhs.accessory != rhs.accessory {
            return false
        }
        if lhs.style != rhs.style {
            return false
        }
        if (lhs.action == nil) != (rhs.action == nil) {
            return false
        }
        return true
    }
    
    class View: HighlightTrackingButton {
        private let iconView: UIImageView
        private let title = ComponentView<Empty>()
        private var subtitle: ComponentView<Empty>?
        private let label = ComponentView<Empty>()
        private let separatorLayer: SimpleLayer
        private let arrowIconView: UIImageView
        
        private var component: StoragePeerTypeItemComponent?
        
        private var highlightBackgroundFrame: CGRect?
        private var highlightBackgroundLayer: SimpleLayer?
        
        var labelView: UIView? {
            return self.label.view
        }
        
        override init(frame: CGRect) {
            self.separatorLayer = SimpleLayer()
            self.iconView = UIImageView()
            self.arrowIconView = UIImageView()
            
            super.init(frame: frame)
            
            self.layer.addSublayer(self.separatorLayer)
            
            self.addSubview(self.iconView)
            self.addSubview(self.arrowIconView)
            
            self.highligthedChanged = { [weak self] isHighlighted in
                guard let self, let component = self.component, component.action != nil, let highlightBackgroundFrame = self.highlightBackgroundFrame else {
                    return
                }
                
                if isHighlighted {
                    self.superview?.bringSubviewToFront(self)
                    
                    let highlightBackgroundLayer: SimpleLayer
                    if let current = self.highlightBackgroundLayer {
                        highlightBackgroundLayer = current
                    } else {
                        highlightBackgroundLayer = SimpleLayer()
                        self.highlightBackgroundLayer = highlightBackgroundLayer
                        self.layer.insertSublayer(highlightBackgroundLayer, above: self.separatorLayer)
                        highlightBackgroundLayer.backgroundColor = component.theme.list.itemHighlightedBackgroundColor.cgColor
                    }
                    highlightBackgroundLayer.frame = highlightBackgroundFrame
                    highlightBackgroundLayer.opacity = 1.0
                } else {
                    if let highlightBackgroundLayer = self.highlightBackgroundLayer {
                        self.highlightBackgroundLayer = nil
                        highlightBackgroundLayer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, removeOnCompletion: false, completion: { [weak highlightBackgroundLayer] _ in
                            highlightBackgroundLayer?.removeFromSuperlayer()
                        })
                    }
                }
            }
            self.addTarget(self, action: #selector(self.pressed), for: .touchUpInside)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        @objc private func pressed() {
            guard let component = self.component else {
                return
            }
            component.action?(self)
        }
        
        func setHasAssociatedMenu(_ hasAssociatedMenu: Bool) {
            let transition: ComponentTransition
            if hasAssociatedMenu {
                transition = .immediate
            } else {
                transition = .easeInOut(duration: 0.25)
            }
            if let view = self.label.view {
                transition.setAlpha(view: view, alpha: hasAssociatedMenu ? 0.5 : 1.0)
            }
            transition.setAlpha(view: self.arrowIconView, alpha: hasAssociatedMenu ? 0.5 : 1.0)
        }
        
        func update(component: StoragePeerTypeItemComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            let themeUpdated = self.component?.theme !== component.theme
            
            let previousComponent = self.component
            self.component = component
            
            // VoiceOver: one button, "Private Chats" = "Never" (the subtitle, when shown, follows the value).
            self.accessibilityLabel = component.title
            if let subtitle = component.subtitle, !subtitle.isEmpty {
                self.accessibilityValue = "\(component.value), \(subtitle)"
            } else {
                self.accessibilityValue = component.value
            }
            self.accessibilityTraits = component.action != nil ? .button : .staticText
            self.isUserInteractionEnabled = component.action != nil
            
            let leftInset: CGFloat = 62.0
            let rightInset: CGFloat = component.accessory == Accessory.none ? 16.0 : 32.0
            
            var availableWidth: CGFloat = availableSize.width - leftInset - rightInset
            
            // `Text` measures the lines a long string wraps to, but draws only one.
            let isMultiline = component.style == .multiline
            func textComponent(_ text: String, size: CGFloat, color: UIColor, maximumNumberOfLines: Int) -> AnyComponent<Empty> {
                if isMultiline {
                    return AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(string: text, font: Font.regular(size), textColor: color)),
                        maximumNumberOfLines: maximumNumberOfLines
                    ))
                } else {
                    return AnyComponent(Text(text: text, font: Font.regular(size), color: color))
                }
            }
            
            let labelSize = self.label.update(
                transition: transition,
                component: textComponent(component.value, size: 17.0, color: component.theme.list.itemSecondaryTextColor, maximumNumberOfLines: 1),
                environment: {},
                containerSize: CGSize(width: availableWidth, height: 100.0)
            )
            availableWidth = max(1.0, availableWidth - labelSize.width - 4.0)
            
            let titleSize = self.title.update(
                transition: transition,
                component: textComponent(component.title, size: 17.0, color: component.theme.list.itemPrimaryTextColor, maximumNumberOfLines: 0),
                environment: {},
                containerSize: CGSize(width: availableWidth, height: isMultiline ? 1000.0 : 100.0)
            )
            
            var subtitleSize: CGSize?
            if let subtitleValue = component.subtitle {
                let subtitle: ComponentView<Empty>
                if let current = self.subtitle {
                    subtitle = current
                } else {
                    subtitle = ComponentView()
                    self.subtitle = subtitle
                }
                
                let subtitleSizeValue = subtitle.update(
                    transition: transition,
                    component: textComponent(subtitleValue, size: 15.0, color: component.theme.list.itemSecondaryTextColor, maximumNumberOfLines: 0),
                    environment: {},
                    containerSize: CGSize(width: availableWidth, height: isMultiline ? 1000.0 : 100.0)
                )
                subtitleSize = subtitleSizeValue
            } else {
                if let subtitle = self.subtitle {
                    self.subtitle = nil
                    subtitle.view?.removeFromSuperview()
                }
            }
            
            var height: CGFloat = PatchgramDesign.isLegacyDesignEnabled ? 44.0 : 52.0
            if subtitleSize != nil {
                height = PatchgramDesign.isLegacyDesignEnabled ? 60.0 : 64.0
            }
            
            if isMultiline {
                let textHeight = titleSize.height + (subtitleSize.flatMap { $0.height + 1.0 } ?? 0.0)
                height = max(height, ceil(textHeight) + 20.0)
            }
            
            let titleFrame: CGRect
            var subtitleFrame: CGRect?
            
            if let subtitleSize = subtitleSize {
                let spacing: CGFloat = 1.0
                let verticalSize: CGFloat = titleSize.height + subtitleSize.height + spacing
                
                titleFrame = CGRect(origin: CGPoint(x: leftInset, y: floor((height - verticalSize) / 2.0)), size: titleSize)
                subtitleFrame = CGRect(origin: CGPoint(x: leftInset, y: titleFrame.maxY + spacing), size: subtitleSize)
            } else {
                titleFrame = CGRect(origin: CGPoint(x: leftInset, y: floor((height - titleSize.height) / 2.0)), size: titleSize)
            }
            
            let labelFrame = CGRect(origin: CGPoint(x: availableSize.width - rightInset - labelSize.width, y: floor((height - labelSize.height) / 2.0)), size: labelSize)
            
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    titleView.isUserInteractionEnabled = false
                    titleView.layer.anchorPoint = CGPoint()
                    self.addSubview(titleView)
                }
                
                transition.setPosition(view: titleView, position: titleFrame.topLeft)
                titleView.bounds = CGRect(origin: CGPoint(), size: titleFrame.size)
            }
            if let subtitleView = self.subtitle?.view, let subtitleFrame {
                if subtitleView.superview == nil {
                    subtitleView.isUserInteractionEnabled = false
                    subtitleView.layer.anchorPoint = CGPoint()
                    self.addSubview(subtitleView)
                }
                transition.setPosition(view: subtitleView, position: subtitleFrame.topLeft)
                subtitleView.bounds = CGRect(origin: CGPoint(), size: subtitleFrame.size)
            }
            if let labelView = self.label.view {
                if labelView.superview == nil {
                    labelView.isUserInteractionEnabled = false
                    labelView.layer.anchorPoint = CGPoint(x: 1.0, y: 0.0)
                    self.addSubview(labelView)
                }
                
                transition.setPosition(view: labelView, position: labelFrame.topRight)
                labelView.bounds = CGRect(origin: CGPoint(), size: labelFrame.size)
            }
            
            if themeUpdated || previousComponent?.icon !== component.icon || previousComponent?.accessory != component.accessory {
                self.separatorLayer.backgroundColor = component.theme.list.itemBlocksSeparatorColor.cgColor
                self.iconView.image = component.icon
             
                if component.accessory == Accessory.none {
                    self.arrowIconView.image = nil
                } else if component.accessory == .disclosure || component.value.isEmpty {
                    self.arrowIconView.image = PresentationResourcesItemList.disclosureArrowImage(component.theme)
                } else {
                    self.arrowIconView.image = PresentationResourcesItemList.disclosureOptionArrowsImage(component.theme)
                }
            }
            
            if let image = self.iconView.image {
                transition.setFrame(view: self.iconView, frame: CGRect(origin: CGPoint(x: floor((leftInset - image.size.width) / 2.0), y: floor((height - image.size.height) / 2.0)), size: image.size))
            }
            self.arrowIconView.isHidden = self.arrowIconView.image == nil
            if let image = self.arrowIconView.image {
                transition.setFrame(view: self.arrowIconView, frame: CGRect(origin: CGPoint(x: availableSize.width - rightInset + 5.0, y: floor((height - image.size.height) / 2.0)), size: image.size))
            }
            
            transition.setFrame(layer: self.separatorLayer, frame: CGRect(origin: CGPoint(x: leftInset, y: height), size: CGSize(width: availableSize.width - leftInset, height: UIScreenPixel)))
            transition.setAlpha(layer: self.separatorLayer, alpha: component.hasNext ? 1.0 : 0.0)
            
            self.highlightBackgroundFrame = CGRect(origin: CGPoint(), size: CGSize(width: availableSize.width, height: height + (component.hasNext ? UIScreenPixel : 0.0)))
            
            return CGSize(width: availableSize.width, height: height)
        }
    }
    
    func makeView() -> View {
        return View(frame: CGRect())
    }
    
    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}
