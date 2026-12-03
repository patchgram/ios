import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import GlassBackgroundComponent
import PatchgramDesignCore

public protocol HeaderPanelContainerChildView: UIView {
    func setOverlayContainerView(overlayContainerView: UIView)
}

public final class HeaderPanelContainerComponent: Component {
    public final class Panel: Equatable {
        public let key: AnyHashable
        public let orderIndex: Int
        public let component: AnyComponent<Empty>
        
        public init(key: AnyHashable, orderIndex: Int, component: AnyComponent<Empty>) {
            self.key = key
            self.orderIndex = orderIndex
            self.component = component
        }
        
        public static func ==(lhs: Panel, rhs: Panel) -> Bool {
            if lhs.key != rhs.key {
                return false
            }
            if lhs.orderIndex != rhs.orderIndex {
                return false
            }
            if lhs.component != rhs.component {
                return false
            }
            return true
        }
    }
    
    public let theme: PresentationTheme
    public let preferClearGlass: Bool
    /// Old Design only: whether this container has to paint its own blurred backdrop. False where
    /// something behind it already does — the chat's navigation bar stretches its background down
    /// over these bars the way 12.0 did, and a second blur butted against the first never lines up.
    public let providesLegacyBackground: Bool
    public let tabs: AnyComponent<Empty>?
    public let tabsAtBottom: Bool
    public let panels: [Panel]
    
    public init(
        theme: PresentationTheme,
        preferClearGlass: Bool = false,
        providesLegacyBackground: Bool = true,
        tabs: AnyComponent<Empty>?,
        tabsAtBottom: Bool = false,
        panels: [Panel]
    ) {
        self.theme = theme
        self.preferClearGlass = preferClearGlass
        self.providesLegacyBackground = providesLegacyBackground
        self.tabs = tabs
        self.tabsAtBottom = tabsAtBottom
        self.panels = panels
    }
    
    public static func ==(lhs: HeaderPanelContainerComponent, rhs: HeaderPanelContainerComponent) -> Bool {
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.preferClearGlass != rhs.preferClearGlass {
            return false
        }
        if lhs.providesLegacyBackground != rhs.providesLegacyBackground {
            return false
        }
        if lhs.tabsAtBottom != rhs.tabsAtBottom { return false }
        if lhs.tabs != rhs.tabs {
            return false
        }
        if lhs.panels != rhs.panels {
            return false
        }
        return true
    }
    
    private final class PanelItemView: UIView {
        let view = ComponentView<Empty>()
        let separator = SimpleLayer()
        
        override init(frame: CGRect) {
            super.init(frame: frame)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }
    
    public final class View: UIView {
        private let backgroundContainer: GlassBackgroundContainerView
        private let backgroundView: GlassBackgroundView
        private let contentContainer: UIView
        // Old Design: 12.0 hung these bars inside the navigation bar, so their backdrop was the
        // navigation bar's own translucent blur. The flat glass path can only paint a solid fill,
        // hence a real blurred view of the same colour underneath it.
        private var legacyBackgroundView: BlurredBackgroundView?
        
        private var tabsView: ComponentView<Empty>?
        private var panelViews: [AnyHashable: PanelItemView] = [:]
        
        private var component: HeaderPanelContainerComponent?
        private weak var state: EmptyComponentState?
        
        public var tabs: UIView? {
            return self.tabsView?.view
        }
        
        public func panel(forKey key: AnyHashable) -> UIView? {
            return self.panelViews[key]?.view.view
        }
        
        override init(frame: CGRect) {
            self.backgroundContainer = GlassBackgroundContainerView()
            self.backgroundView = GlassBackgroundView()
            self.contentContainer = UIView()
            self.contentContainer.clipsToBounds = true
            
            super.init(frame: frame)
            
            self.backgroundContainer.contentView.addSubview(self.backgroundView)
            self.addSubview(self.backgroundContainer)
            
            self.backgroundView.contentView.addSubview(self.contentContainer)
        }
        
        required public init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        func update(component: HeaderPanelContainerComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            var isAnimatingReplacement = false
            if let previousComponent = self.component {
                isAnimatingReplacement = !component.panels.contains(where: { panel in previousComponent.panels.contains(where: { $0.key == panel.key }) })
            }
            
            self.component = component
            self.state = state
            
            // Old Design: the 12.0 accessory panels (pinned message, etc.) are full-width bars.
            let sideInset: CGFloat = PatchgramDesign.isLegacyDesignEnabled ? 0.0 : 16.0
            
            var size = CGSize(width: availableSize.width, height: 0.0)
            
            var isFirstPanel = true
            var bottomTabsSize: CGSize?
            
            if let tabs = component.tabs {
                let tabsView: ComponentView<Empty>
                var tabsTransition = transition
                if let current = self.tabsView {
                    tabsView = current
                } else {
                    tabsTransition = tabsTransition.withAnimation(.none)
                    tabsView = ComponentView()
                    self.tabsView = tabsView
                }
                let tabsSize = tabsView.update(
                    transition: tabsTransition,
                    component: tabs,
                    environment: {},
                    containerSize: CGSize(width: availableSize.width - sideInset * 2.0, height: 40.0)
                )
                let tabsFrame = CGRect(origin: CGPoint(x: 0.0, y: size.height), size: tabsSize)
                if let tabsComponentView = tabsView.view {
                    if tabsComponentView.superview == nil {
                        self.contentContainer.addSubview(tabsComponentView)
                        if let tabsComponentView = tabsComponentView as? HeaderPanelContainerChildView {
                            tabsComponentView.setOverlayContainerView(overlayContainerView: self.backgroundContainer.contentView)
                        }
                        transition.animateAlpha(view: tabsComponentView, from: 0.0, to: 1.0)
                    }
                    if !component.tabsAtBottom {
                        tabsTransition.setFrame(view: tabsComponentView, frame: tabsFrame)
                    }
                }
                if component.tabsAtBottom {
                    bottomTabsSize = tabsSize
                } else {
                    size.height += tabsSize.height
                    isFirstPanel = false
                }
            } else if let tabsView = self.tabsView {
                self.tabsView = nil
                if let tabsComponentView = tabsView.view {
                    transition.setAlpha(view: tabsComponentView, alpha: 0.0, completion: { [weak tabsComponentView] _ in
                        tabsComponentView?.removeFromSuperview()
                    })
                }
            }
            
            var validPanelKeys: [AnyHashable] = []
            for panel in component.panels {
                validPanelKeys.append(panel.key)
                
                var panelTransition = transition
                let panelView: PanelItemView
                if let current = self.panelViews[panel.key] {
                    panelView = current
                } else {
                    panelTransition = panelTransition.withAnimation(.none)
                    panelView = PanelItemView()
                    self.panelViews[panel.key] = panelView
                    self.contentContainer.layer.insertSublayer(panelView.separator, at: 0)
                    self.contentContainer.addSubview(panelView)
                }
                
                let panelSize = panelView.view.update(
                    transition: panelTransition,
                    component: panel.component,
                    environment: {},
                    containerSize: CGSize(width: availableSize.width - sideInset * 2.0, height: 10000.0)
                )
                let panelFrame = CGRect(origin: CGPoint(x: 0.0, y: size.height), size: panelSize)
                if let panelComponentView = panelView.view.view {
                    if panelComponentView.superview == nil {
                        panelView.addSubview(panelComponentView)
                        transition.animateAlpha(view: panelView, from: 0.0, to: 1.0)
                        panelView.separator.opacity = 0.0
                        panelView.clipsToBounds = true
                        if isAnimatingReplacement {
                            panelView.frame = panelFrame
                        } else {
                            panelView.frame = CGRect(origin: panelFrame.origin, size: CGSize(width: panelFrame.width, height: 0.0))
                        }
                    }
                    
                    panelView.separator.backgroundColor = component.theme.list.itemPlainSeparatorColor.cgColor
                    
                    let isFrameUpdated = panelComponentView.frame != panelFrame
                    transition.setFrame(view: panelView, frame: panelFrame, completion: { [weak panelView] completed in
                        if let panelView, completed, isFrameUpdated {
                            panelView.clipsToBounds = false
                        }
                    })
                    panelTransition.setFrame(view: panelComponentView, frame: CGRect(origin: CGPoint(), size: panelFrame.size))
                    panelTransition.setFrame(layer: panelView.separator, frame: CGRect(origin: panelFrame.origin, size: CGSize(width: panelFrame.width, height: UIScreenPixel)))
                    
                    // 12.0 separated every accessory bar with a hairline, the first one included.
                    transition.setAlpha(layer: panelView.separator, alpha: (isFirstPanel && !PatchgramDesign.isLegacyDesignEnabled) ? 0.0 : 1.0)
                }
                size.height += panelSize.height
                isFirstPanel = false
            }
            
            if let bottomTabsSize, let tabsView = self.tabsView?.view {
                transition.setFrame(view: tabsView, frame: CGRect(origin: CGPoint(x: 0.0, y: size.height), size: bottomTabsSize))
                size.height += bottomTabsSize.height
            }

            var removedPanelKeys: [AnyHashable] = []
            for (key, panelView) in self.panelViews {
                if !validPanelKeys.contains(key) {
                    removedPanelKeys.append(key)
                    transition.setAlpha(view: panelView, alpha: 0.0, completion: { [weak panelView] _ in
                        panelView?.removeFromSuperview()
                    })
                    let separator = panelView.separator
                    transition.setAlpha(layer: separator, alpha: 0.0, completion: { [weak separator] _ in
                        separator?.removeFromSuperlayer()
                    })
                    if !isAnimatingReplacement {
                        panelView.clipsToBounds = true
                        transition.setFrame(view: panelView, frame: CGRect(origin: panelView.frame.origin, size: CGSize(width: panelView.bounds.width, height: 0.0)))
                    }
                }
            }
            for key in removedPanelKeys {
                self.panelViews.removeValue(forKey: key)
            }
            
            let backgroundSize = CGSize(width: size.width, height: max(40.0, size.height))
            
            transition.setFrame(view: self.backgroundContainer, frame: CGRect(origin: CGPoint(), size: backgroundSize).insetBy(dx: -32.0, dy: -32.0))
            self.backgroundContainer.update(size: CGSize(width: backgroundSize.width + 32.0 * 2.0, height: backgroundSize.height + 32.0 * 2.0), isDark: component.theme.overallDarkAppearance, transition: transition)
            
            // Old Design: butting the bar against the navigation bar's own background leaves a
            // hairline of chat between them, so it starts one pixel higher and overlaps instead.
            // Extending upward rather than moving keeps every content frame below untouched.
            let backgroundTopOverlap: CGFloat = PatchgramDesign.isLegacyDesignEnabled ? UIScreenPixel : 0.0
            let backgroundFrame = CGRect(origin: CGPoint(x: 32.0 + sideInset, y: 32.0 - backgroundTopOverlap), size: CGSize(width: size.width - sideInset * 2.0, height: backgroundSize.height + backgroundTopOverlap))
            
            var panelCount = 0
            if component.tabs != nil {
                panelCount += 1
            }
            panelCount += component.panels.count
            var cornerRadius: CGFloat = 0.0
            if PatchgramDesign.isLegacyDesignEnabled {
                cornerRadius = 0.0
            } else if panelCount == 1 && backgroundFrame.height <= 50.0 {
                cornerRadius = backgroundFrame.height * 0.5
            } else {
                cornerRadius = 20.0
            }

            transition.setFrame(view: self.backgroundView, frame: backgroundFrame)
            // Old Design defers the fill to the blurred view below, so the glass paints nothing.
            let backgroundTintColor: GlassBackgroundView.TintColor
            if PatchgramDesign.isLegacyDesignEnabled {
                backgroundTintColor = .init(kind: .clear)

                if !component.providesLegacyBackground {
                    if let legacyBackgroundView = self.legacyBackgroundView {
                        self.legacyBackgroundView = nil
                        legacyBackgroundView.removeFromSuperview()
                    }
                    self.backgroundView.update(size: backgroundFrame.size, cornerRadius: cornerRadius, isDark: component.theme.overallDarkAppearance, tintColor: backgroundTintColor, isInteractive: true, transition: transition)
                    transition.setAlpha(view: self.backgroundContainer, alpha: (component.tabs != nil || !component.panels.isEmpty) ? 1.0 : 0.0)
                    transition.setFrame(view: self.contentContainer, frame: CGRect(origin: CGPoint(), size: backgroundFrame.size))
                    transition.setCornerRadius(layer: self.contentContainer.layer, cornerRadius: min(cornerRadius, backgroundFrame.height * 0.5))
                    return size
                }

                let legacyBackgroundView: BlurredBackgroundView
                // A view that has just been created has a zero frame, and animating it into place
                // drags a grey rectangle across the screen. Its first layout is always immediate;
                // the caller's transition only applies once it is already where it belongs.
                var legacyBackgroundTransition = transition
                if let current = self.legacyBackgroundView {
                    legacyBackgroundView = current
                } else {
                    legacyBackgroundTransition = .immediate
                    legacyBackgroundView = BlurredBackgroundView(color: nil, enableBlur: true)
                    legacyBackgroundView.isUserInteractionEnabled = false
                    self.legacyBackgroundView = legacyBackgroundView
                    self.backgroundContainer.contentView.insertSubview(legacyBackgroundView, belowSubview: self.backgroundView)
                }
                legacyBackgroundView.updateColor(color: component.theme.rootController.navigationBar.blurredBackgroundColor, transition: .immediate)
                legacyBackgroundTransition.setFrame(view: legacyBackgroundView, frame: backgroundFrame)
                legacyBackgroundView.update(size: backgroundFrame.size, cornerRadius: cornerRadius, transition: legacyBackgroundTransition.containedViewLayoutTransition)
            } else {
                backgroundTintColor = .init(kind: component.preferClearGlass ? .clear : .panel)

                if let legacyBackgroundView = self.legacyBackgroundView {
                    self.legacyBackgroundView = nil
                    legacyBackgroundView.removeFromSuperview()
                }
            }
            self.backgroundView.update(size: backgroundFrame.size, cornerRadius: cornerRadius, isDark: component.theme.overallDarkAppearance, tintColor: backgroundTintColor, isInteractive: true, transition: transition)
            
            transition.setAlpha(view: self.backgroundContainer, alpha: (component.tabs != nil || !component.panels.isEmpty) ? 1.0 : 0.0)
            
            transition.setFrame(view: self.contentContainer, frame: CGRect(origin: CGPoint(), size: backgroundFrame.size))
            
            transition.setCornerRadius(layer: self.contentContainer.layer, cornerRadius: min(cornerRadius, backgroundFrame.height * 0.5))
            
            return size
        }
    }
    
    public func makeView() -> View {
        return View(frame: CGRect())
    }
    
    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}
