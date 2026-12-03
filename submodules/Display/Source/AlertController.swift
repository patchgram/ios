import Foundation
import UIKit
import AsyncDisplayKit
import PatchgramDesignCore

public enum AlertControllerThemeBackgroundType {
    case light
    case dark
}

public final class AlertControllerTheme: Equatable {
    public let backgroundType: ActionSheetControllerThemeBackgroundType
    public let backgroundColor: UIColor
    public let separatorColor: UIColor
    public let highlightedItemColor: UIColor
    public let primaryColor: UIColor
    public let secondaryColor: UIColor
    public let accentColor: UIColor
    public let contrastColor: UIColor
    public let destructiveColor: UIColor
    public let disabledColor: UIColor
    public let controlBorderColor: UIColor
    public let baseFontSize: CGFloat
    
    public init(backgroundType: ActionSheetControllerThemeBackgroundType, backgroundColor: UIColor, separatorColor: UIColor, highlightedItemColor: UIColor, primaryColor: UIColor, secondaryColor: UIColor, accentColor: UIColor, contrastColor: UIColor, destructiveColor: UIColor, disabledColor: UIColor, controlBorderColor: UIColor, baseFontSize: CGFloat) {
        self.backgroundType = backgroundType
        self.backgroundColor = backgroundColor
        self.separatorColor = separatorColor
        self.highlightedItemColor = highlightedItemColor
        self.primaryColor = primaryColor
        self.secondaryColor = secondaryColor
        self.accentColor = accentColor
        self.contrastColor = contrastColor
        self.destructiveColor = destructiveColor
        self.disabledColor = disabledColor
        self.controlBorderColor = controlBorderColor
        self.baseFontSize = baseFontSize
    }
    
    public static func ==(lhs: AlertControllerTheme, rhs: AlertControllerTheme) -> Bool {
        if lhs.backgroundType != rhs.backgroundType {
            return false
        }
        if lhs.backgroundColor != rhs.backgroundColor {
            return false
        }
        if lhs.separatorColor != rhs.separatorColor {
            return false
        }
        if lhs.highlightedItemColor != rhs.highlightedItemColor {
            return false
        }
        if lhs.primaryColor != rhs.primaryColor {
            return false
        }
        if lhs.secondaryColor != rhs.secondaryColor {
            return false
        }
        if lhs.accentColor != rhs.accentColor {
            return false
        }
        if lhs.destructiveColor != rhs.destructiveColor {
            return false
        }
        if lhs.disabledColor != rhs.disabledColor {
            return false
        }
        if lhs.baseFontSize != rhs.baseFontSize {
            return false
        }
        return true
    }
}

// Patchgram: the app's own glass, supplied from above.
//
// Below iOS 26 the system has no glass to ask for, and the app draws its own (GlassBackgroundView in
// GlassBackgroundComponent). That module is built on top of Display and cannot be imported from
// here, so the app hands its implementation down at startup instead and every alert asking for glass
// gets the same surface as the rest of the interface. Without it an alert falls back to a blur.
public protocol AlertGlassBackgroundView: UIView {
    func updateAlertGlassBackground(size: CGSize, cornerRadius: CGFloat, isDark: Bool, transition: ContainedViewLayoutTransition)
}

public var alertGlassBackgroundProvider: (() -> AlertGlassBackgroundView)?

// Patchgram: which design an alert is drawn in. The default is what every alert in the app has always
// looked like, so adding this changes nothing until a call site asks for something else.
public enum AlertControllerStyle {
    case legacy
    /// Glass whatever the settings say — for showing the two side by side.
    case glass
    case automatic

    /// Whether this alert draws itself in glass right now. `.automatic` follows "New Design [WIP]"
    /// in Appearance, which is what turns the restyle on for everything else it covers; that flag is
    /// already inert while the legacy design is on, so nothing else has to be checked here.
    ///
    /// The material is the system's from iOS 26 and the app's own below it, both reached through
    /// `alertGlassBackgroundProvider`; only a build with no provider registered at all falls back to
    /// a blur, and then the metrics still change, as they do everywhere else in the new design.
    public var usesGlass: Bool {
        switch self {
        case .legacy:
            return false
        case .glass:
            return true
        case .automatic:
            return PatchgramProfileDesign.isEnabled(.alerts)
        }
    }
}

open class AlertController: ViewController, StandalonePresentableController, KeyShortcutResponder {
    private var controllerNode: AlertControllerNode {
        return self.displayNode as! AlertControllerNode
    }
    
    public var theme: AlertControllerTheme {
        didSet {
            if oldValue != self.theme {
                self.controllerNode.updateTheme(self.theme)
            }
        }
    }
    public let contentNode: AlertContentNode
    private let allowInputInset: Bool
    private let style: AlertControllerStyle
    
    private weak var existingAlertController: AlertController?
    
    public var willDismiss: (() -> Void)?
    public var dismissed: ((Bool) -> Void)?
    
    public init(theme: AlertControllerTheme, contentNode: AlertContentNode, existingAlertController: AlertController? = nil, allowInputInset: Bool = true, style: AlertControllerStyle = .legacy) {
        self.theme = theme
        self.contentNode = contentNode
        self.existingAlertController = existingAlertController
        self.allowInputInset = allowInputInset
        self.style = style
        
        super.init(navigationBarPresentationData: nil)
        
        self.blocksBackgroundWhenInOverlay = true
        
        self.statusBar.statusBarStyle = .Ignore
    }
    
    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private var isDismissed = false
    override open func loadDisplayNode() {
        self.displayNode = AlertControllerNode(contentNode: self.contentNode, theme: self.theme, allowInputInset: self.allowInputInset, style: self.style)
        self.displayNodeDidLoad()
        
        self.controllerNode.existingAlertControllerNode = self.existingAlertController?.controllerNode
        
        self.controllerNode.dismissesOnEscape = { [weak self] in
            return self?.contentNode.dismissOnOutsideTap ?? false
        }
        self.controllerNode.dismiss = { [weak self] in
            if let strongSelf = self, strongSelf.contentNode.dismissOnOutsideTap {
                strongSelf.willDismiss?()
                strongSelf.controllerNode.animateOut {
                    self?.dismissed?(true)
                    self?.isDismissed = true
                    self?.dismiss()
                }
            }
        }
    }
    
    override open func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        
        self.existingAlertController?.dismiss(completion: nil)
        self.existingAlertController = nil
        
        self.controllerNode.animateIn()
    }
    
    override open func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        
        self.controllerNode.containerLayoutUpdated(layout, transition: transition)
    }
    
    override open func dismiss(completion: (() -> Void)? = nil) {
        if !self.isDismissed {
            self.isDismissed = true
            self.dismissed?(false)
        }
        self.presentingViewController?.dismiss(animated: false, completion: completion)
    }
    
    open func dismissAnimated() {
        self.controllerNode.animateOut { [weak self] in
            self?.dismiss()
        }
    }
    
    public var keyShortcuts: [KeyShortcut] {
        return [
            KeyShortcut(
                input: UIKeyCommand.inputEscape,
                modifiers: [],
                action: { [weak self] in
                    self?.dismissAnimated()
                }
            ),
            KeyShortcut(
                input: "W",
                modifiers: [.command],
                action: { [weak self] in
                    self?.dismissAnimated()
                }
            ),
            KeyShortcut(
                input: "\r",
                modifiers: [],
                action: { [weak self] in
                    self?.controllerNode.performHighlightedAction()
                }
            ),
            KeyShortcut(
                input: UIKeyCommand.inputUpArrow,
                modifiers: [],
                action: { [weak self] in
                    self?.controllerNode.decreaseHighlightedIndex()
                }
            ),
            KeyShortcut(
                input: UIKeyCommand.inputDownArrow,
                modifiers: [],
                action: { [weak self] in
                    self?.controllerNode.increaseHighlightedIndex()
                }
            )
        ]
    }
}
