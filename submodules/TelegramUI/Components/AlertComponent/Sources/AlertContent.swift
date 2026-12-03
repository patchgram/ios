import Foundation
import UIKit
import AsyncDisplayKit
import Display
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import MultilineTextComponent
import MultilineTextWithEntitiesComponent
import Markdown
import TextFormat
import AccountContext
import PatchgramDesignCore

// 12.0's alert content (`Display/TextAlertController.swift`, `standardTextAlertController`): the title
// is semibold at the base size and the body is regular at 13/17 of it, both centred. A body with no
// title above it is set in the title's own semibold instead. The glass alert is left-aligned and a
// couple of points larger everywhere.
private let legacyTitleFont = Font.semibold(17.0)
private let legacyTextFont = Font.regular(13.0)
private let legacyBoldTextFont = Font.semibold(13.0)
private let legacyItalicTextFont = Font.italic(13.0)
private let legacyBoldItalicTextFont = Font.with(size: 13.0, weight: .semibold, traits: [.italic])
private let legacyFixedTextFont = Font.monospace(13.0)

private let titleFont = Font.bold(17.0)
private let defaultTextFont = Font.regular(15.0)
private let defaultBoldTextFont = Font.semibold(15.0)
private let defaultItalicTextFont = Font.italic(15.0)
private let defaultBoldItalicTextFont = Font.with(size: 15.0, weight: .semibold, traits: [.italic])
private let defaultFixedTextFont = Font.monospace(15.0)
private let smallTextFont = Font.regular(14.0)
private let smallBoldTextFont = Font.semibold(14.0)
private let smallItalicTextFont = Font.italic(14.0)
private let smallBoldItalicTextFont = Font.with(size: 14.0, weight: .semibold, traits: [.italic])
private let smallFixedTextFont = Font.monospace(14.0)
private let backgroundInset: CGFloat = 8.0

public final class AlertTitleComponent: Component {
    public typealias EnvironmentType = AlertComponentEnvironment
    
    public enum Alignment {
        case `default`
        case center
    }
    
    let title: String
    let alignment: Alignment
    
    public init(
        title: String,
        alignment: Alignment = .default
    ) {
        self.title = title
        self.alignment = alignment
    }
    
    public static func ==(lhs: AlertTitleComponent, rhs: AlertTitleComponent) -> Bool {
        if lhs.title != rhs.title {
            return false
        }
        if lhs.alignment != rhs.alignment {
            return false
        }
        return true
    }
    
    public final class View: UIView {
        private let title = ComponentView<Empty>()
        
        private var component: AlertTitleComponent?
        private weak var state: EmptyComponentState?
        
        func update(component: AlertTitleComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<AlertComponentEnvironment>, transition: ComponentTransition) -> CGSize {
            self.component = component
            self.state = state
            
            let environment = environment[AlertComponentEnvironment.self]
            
            // Old Design keeps the title inside the 18pt inset and centres it, the way 12.0 does; the
            // glass title hangs 6pt past it on both sides and reads from the leading edge.
            let isLegacy = PatchgramDesign.isLegacyDesignEnabled
            let inset: CGFloat = isLegacy ? 0.0 : -6.0
            let titleConstrainedSize = CGSize(width: availableSize.width - inset * 2.0, height: availableSize.height)
            let titleSize = self.title.update(
                transition: transition,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(
                        string: component.title,
                        font: isLegacy ? legacyTitleFont : titleFont,
                        textColor: environment.theme.actionSheet.primaryTextColor
                    )),
                    horizontalAlignment: (isLegacy || component.alignment == .center) ? .center : .natural,
                    maximumNumberOfLines: 0
                )),
                environment: {},
                containerSize: titleConstrainedSize
            )
            
            let titleOriginX: CGFloat
            switch component.alignment {
            case .default:
                titleOriginX = isLegacy ? floorToScreenPixels((availableSize.width - titleSize.width) / 2.0) : inset
            case .center:
                titleOriginX = floorToScreenPixels((availableSize.width - titleSize.width) / 2.0)
            }
            // VoiceOver: the alert's title is its heading.
            self.isAccessibilityElement = true
            self.accessibilityLabel = component.title
            self.accessibilityTraits = .header
            
            let titleFrame = CGRect(origin: CGPoint(x: titleOriginX, y: 0.0), size: titleSize)
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    self.addSubview(titleView)
                }
                transition.setFrame(view: titleView, frame: titleFrame)
            }
            return CGSize(width: availableSize.width, height: titleSize.height)
        }
    }
    
    public func makeView() -> View {
        return View(frame: CGRect())
    }
    
    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<AlertComponentEnvironment>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

public final class AlertTextComponent: Component {
    public typealias EnvironmentType = AlertComponentEnvironment
    
    public enum Content: Equatable {
        case plain(String)
        case attributed(NSAttributedString)
        case textWithEntities(AccountContext, String, [MessageTextEntity])
        
        public static func ==(lhs: Content, rhs: Content) -> Bool {
            switch lhs {
            case let .plain(text):
                if case .plain(text) = rhs {
                    return true
                } else {
                    return false
                }
            case let .attributed(text):
                if case .attributed(text) = rhs {
                    return true
                } else {
                    return false
                }
            case let .textWithEntities(_, lhsText, lhsEntities):
                if case let .textWithEntities(_, rhsText, rhsEntities) = rhs {
                    return lhsText == rhsText && lhsEntities == rhsEntities
                } else {
                    return false
                }
            }
        }
    }
    
    public enum Alignment: Equatable {
        case `default`
        case center
    }
    
    public enum Color: Equatable {
        case primary
        case secondary
        case destructive
    }
    
    public enum TextStyle: Equatable {
        case `default`
        case small
        case bold
    }
    
    public enum Style: Equatable {
        case plain(TextStyle)
        case background(TextStyle)
    }
    
    let content: Content
    let alignment: Alignment
    let color: Color
    let style: Style
    let insets: UIEdgeInsets
    let action: ([NSAttributedString.Key: Any]) -> Void
    
    public init(
        content: Content,
        alignment: Alignment = .default,
        color: Color = .primary,
        style: Style = .plain(.default),
        insets: UIEdgeInsets = .zero,
        action: @escaping ([NSAttributedString.Key: Any]) -> Void = { _ in }
    ) {
        self.content = content
        self.alignment = alignment
        self.color = color
        self.style = style
        self.insets = insets
        self.action = action
    }
    
    public static func ==(lhs: AlertTextComponent, rhs: AlertTextComponent) -> Bool {
        if lhs.content != rhs.content {
            return false
        }
        if lhs.alignment != rhs.alignment {
            return false
        }
        if lhs.color != rhs.color {
            return false
        }
        if lhs.style != rhs.style {
            return false
        }
        if lhs.insets != rhs.insets {
            return false
        }
        return true
    }
    
    public final class View: UIView {
        private let background = ComponentView<Empty>()
        private let text = ComponentView<Empty>()
        
        private var component: AlertTextComponent?
        private weak var state: EmptyComponentState?
        private var accessibilityLinkAttributes: [[NSAttributedString.Key: Any]] = []
        
        /// Activating the text follows its first link, as a tap on it does.
        override public func accessibilityActivate() -> Bool {
            guard let component = self.component, let attributes = self.accessibilityLinkAttributes.first else {
                return false
            }
            component.action(attributes)
            return true
        }
        
        func update(component: AlertTextComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<AlertComponentEnvironment>, transition: ComponentTransition) -> CGSize {
            self.component = component
            self.state = state
            
            let environment = environment[AlertComponentEnvironment.self]
            
            let textColor: UIColor
            switch component.color {
            case .primary:
                textColor = environment.theme.actionSheet.primaryTextColor
            case .secondary:
                textColor = environment.theme.actionSheet.primaryTextColor.withMultipliedAlpha(0.35)
            case .destructive:
                textColor = environment.theme.actionSheet.destructiveActionTextColor
            }
            let linkColor = environment.theme.actionSheet.controlAccentColor
            
            let isLegacy = PatchgramDesign.isLegacyDesignEnabled
            let textFont: UIFont
            let boldTextFont: UIFont
            let italicTextFont: UIFont
            let fixedTextFont: UIFont
            switch component.style {
            case let .plain(textStyle), let .background(textStyle):
                switch textStyle {
                case .default, .small:
                    textFont = isLegacy ? legacyTextFont : (textStyle == .small ? smallTextFont : defaultTextFont)
                    boldTextFont = isLegacy ? legacyBoldTextFont : (textStyle == .small ? smallBoldTextFont : defaultBoldTextFont)
                    italicTextFont = isLegacy ? legacyItalicTextFont : (textStyle == .small ? smallItalicTextFont : defaultItalicTextFont)
                    fixedTextFont = isLegacy ? legacyFixedTextFont : (textStyle == .small ? smallFixedTextFont : defaultFixedTextFont)
                case .bold:
                    // 12.0's title-less alert: the body takes the title's own semibold at the base size.
                    textFont = isLegacy ? legacyTitleFont : defaultBoldTextFont
                    boldTextFont = isLegacy ? legacyTitleFont : defaultBoldTextFont
                    italicTextFont = isLegacy ? legacyBoldItalicTextFont : defaultBoldItalicTextFont
                    fixedTextFont = isLegacy ? legacyFixedTextFont : defaultFixedTextFont
                }
            }
            
            var finalText: NSAttributedString
            var context: AccountContext?
            switch component.content {
            case let .plain(text):
                let markdownAttributes = MarkdownAttributes(
                    body: MarkdownAttributeSet(font: textFont, textColor: textColor),
                    bold: MarkdownAttributeSet(font: boldTextFont, textColor: textColor),
                    link: MarkdownAttributeSet(font: textFont, textColor: linkColor),
                    linkAttribute: { contents in
                        return (TelegramTextAttributes.URL, contents)
                    }
                )
                finalText = parseMarkdownIntoAttributedString(text, attributes: markdownAttributes)
            case let .attributed(attributedText):
                finalText = attributedText
            case let .textWithEntities(accountContext, text, entities):
                context = accountContext
                finalText = stringWithAppliedEntities(text, entities: entities, baseColor: textColor, linkColor: linkColor, baseFont: textFont, linkFont: textFont, boldFont: boldTextFont, italicFont: italicTextFont, boldItalicFont: italicTextFont, fixedFont: fixedTextFont, blockQuoteFont: textFont, message: nil)
            }
            
            // VoiceOver: the text is one element (its words without image attachments); links make it a link, the first
            // followed on activation and each one a custom action when there are several.
            let urlKey = NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)
            let links = accessibilityTextLinks(in: finalText, attribute: urlKey)
            self.isAccessibilityElement = true
            self.accessibilityLabel = accessibilityDisplayedText(finalText)
            self.accessibilityLinkAttributes = links.map { [urlKey: $0.value] }
            if links.isEmpty {
                self.accessibilityTraits = .staticText
                self.accessibilityCustomActions = nil
            } else {
                self.accessibilityTraits = [.staticText, .link]
                if links.count > 1 {
                    self.accessibilityCustomActions = links.map { link in
                        return UIAccessibilityCustomAction(name: link.text, actionHandler: { [weak self] _ in
                            guard let component = self?.component else {
                                return false
                            }
                            component.action([urlKey: link.value])
                            return true
                        })
                    }
                } else {
                    self.accessibilityCustomActions = nil
                }
            }
            
            var hasCenterAlignment = component.alignment == .center || isLegacy
            switch component.style {
            case .background:
                hasCenterAlignment = true
            default:
                break
            }
            
            let inset: CGFloat = isLegacy ? 0.0 : -6.0
            let textConstrainedSize = CGSize(width: availableSize.width - inset * 2.0, height: availableSize.height)
                        
            let textSize = self.text.update(
                transition: transition,
                component: AnyComponent(
                    MultilineTextWithEntitiesComponent(
                        context: context,
                        animationCache: context?.animationCache,
                        animationRenderer: context?.animationRenderer,
                        placeholderColor: textColor.withMultipliedAlpha(0.1),
                        text: .plain(finalText),
                        horizontalAlignment: hasCenterAlignment ? .center : .natural,
                        maximumNumberOfLines: 0,
                        lineSpacing: 0.2,
                        spoilerColor: textColor,
                        highlightColor: linkColor.withAlphaComponent(0.2),
                        manualVisibilityControl: true,
                        resetAnimationsOnVisibilityChange: true,
                        highlightAction: { attributes in
                            if let _ = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] {
                                return NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)
                            } else {
                                return nil
                            }
                        },
                        tapAction: { attributes, _ in
                            component.action(attributes)
                        }
                    )
                ),
                environment: {},
                containerSize: textConstrainedSize
            )
            
            var textOffset = CGPoint(x: inset, y: 0.0)
            if hasCenterAlignment {
                textOffset.x = floorToScreenPixels((availableSize.width - textSize.width) / 2.0)
            }
            var size = CGSize(width: availableSize.width, height: textSize.height)
            if case .background = component.style {
                let backgroundSize = CGSize(width: availableSize.width + 20.0 + component.insets.left + component.insets.right, height: textSize.height + backgroundInset * 2.0)
                size = backgroundSize
                textOffset = CGPoint(x: textOffset.x, y: backgroundInset + 1.0)
                
                let _ = self.background.update(
                    transition: transition,
                    component: AnyComponent(
                        FilledRoundedRectangleComponent(
                            color: textColor.withMultipliedAlpha(0.1),
                            cornerRadius: .value(12.0),
                            smoothCorners: true
                        )
                    ),
                    environment: {},
                    containerSize: backgroundSize
                )
                let backgroundFrame = CGRect(origin: CGPoint(x: -10.0 - component.insets.left, y: component.insets.top), size: backgroundSize)
                if let backgroundView = self.background.view {
                    if backgroundView.superview == nil {
                        self.addSubview(backgroundView)
                    }
                    transition.setFrame(view: backgroundView, frame: backgroundFrame)
                }
            }
            
            let textFrame = CGRect(origin: textOffset.offsetBy(dx: 0.0, dy: component.insets.top), size: textSize)
            if let textView = self.text.view {
                if textView.superview == nil {
                    self.addSubview(textView)
                }
                transition.setFrame(view: textView, frame: textFrame)
            }
            return CGSize(width: size.width, height: size.height + component.insets.top + component.insets.bottom)
        }
    }
    
    public func makeView() -> View {
        return View(frame: CGRect())
    }
    
    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<AlertComponentEnvironment>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}
