import UIKit
import AsyncDisplayKit
import SwiftSignalKit
import PatchgramDesignCore

private var backArrowImageCache: [Int32: UIImage] = [:]

public final class NavigationBarTheme {
    public static func generateBackArrowImage(color: UIColor) -> UIImage? {
        return generateImage(CGSize(width: 13.0, height: 22.0), rotatedContext: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            context.setFillColor(color.cgColor)

            context.translateBy(x: 0.0, y: -UIScreenPixel)

            let _ = try? drawSvgPath(context, path: "M3.60751322,11.5 L11.5468531,3.56066017 C12.1326395,2.97487373 12.1326395,2.02512627 11.5468531,1.43933983 C10.9610666,0.853553391 10.0113191,0.853553391 9.42553271,1.43933983 L0.449102936,10.4157696 C-0.149700979,11.0145735 -0.149700979,11.9854265 0.449102936,12.5842304 L9.42553271,21.5606602 C10.0113191,22.1464466 10.9610666,22.1464466 11.5468531,21.5606602 C12.1326395,20.9748737 12.1326395,20.0251263 11.5468531,19.4393398 L3.60751322,11.5 Z ")
        })
    }

    public let overallDarkAppearance: Bool
    public let buttonColor: UIColor
    public let disabledButtonColor: UIColor
    public let primaryTextColor: UIColor
    public let backgroundColor: UIColor
    public let opaqueBackgroundColor: UIColor
    public let enableBackgroundBlur: Bool
    public let separatorColor: UIColor
    public let badgeBackgroundColor: UIColor
    public let badgeStrokeColor: UIColor
    public let badgeTextColor: UIColor
    public let edgeEffectColor: UIColor?
    public let accentButtonColor: UIColor
    public let accentDisabledButtonColor: UIColor
    public let accentForegroundColor: UIColor
    public let legacyAccentTextColor: UIColor
    public let style: NavigationBar.Style
    public let glassTintColor: UIColor?
    public let glassStyle: NavigationBar.GlassStyle

    public init(overallDarkAppearance: Bool, buttonColor: UIColor, disabledButtonColor: UIColor, primaryTextColor: UIColor, backgroundColor: UIColor = .clear, opaqueBackgroundColor: UIColor? = nil, enableBackgroundBlur: Bool = true, separatorColor: UIColor = .clear, badgeBackgroundColor: UIColor, badgeStrokeColor: UIColor = .clear, badgeTextColor: UIColor, edgeEffectColor: UIColor? = nil, accentButtonColor: UIColor, accentDisabledButtonColor: UIColor, accentForegroundColor: UIColor, style: NavigationBar.Style = .glass, glassStyle: NavigationBar.GlassStyle = .default, glassTintColor: UIColor? = nil, legacyAccentTextColor: UIColor? = nil) {
        self.overallDarkAppearance = overallDarkAppearance
        self.buttonColor = buttonColor
        self.disabledButtonColor = disabledButtonColor
        self.primaryTextColor = primaryTextColor
        // Patchgram: this used to hand Old Design the opaque colour, on the reasoning that 12.0
        // blurred the chat's title bar while the accessory bars beneath it are painted with
        // `opaqueBackgroundColor`, so a translucent bar over an opaque one would read as a rendering
        // fault. The bar in question, `MediaNavigationAccessoryContainerNode`, paints itself that way
        // in 12.0 too — identically, at its `:32` and `:45` — and 12.0's navigation bar blurred all
        // the same. The seam that substitution avoided is one 12.0 itself has, so avoiding it was a
        // departure from 12.0 rather than a repair of it.
        self.backgroundColor = backgroundColor
        self.enableBackgroundBlur = enableBackgroundBlur
        self.opaqueBackgroundColor = opaqueBackgroundColor ?? backgroundColor
        self.separatorColor = separatorColor
        self.badgeBackgroundColor = badgeBackgroundColor
        self.badgeStrokeColor = badgeStrokeColor
        self.badgeTextColor = badgeTextColor
        self.edgeEffectColor = edgeEffectColor
        self.accentButtonColor = accentButtonColor
        self.accentDisabledButtonColor = accentDisabledButtonColor
        self.accentForegroundColor = accentForegroundColor
        // Patchgram: when the "Old Design" SDK is active, force every navigation
        // bar back to the pre-Liquid-Glass `.legacy` style at this single choke
        // point (the designated init covers all NavigationBarTheme call sites).
        self.style = PatchgramDesign.isLegacyDesignEnabled ? .legacy : style
        self.glassStyle = glassStyle
        self.glassTintColor = glassTintColor
        self.legacyAccentTextColor = legacyAccentTextColor ?? buttonColor
    }

    public func withUpdatedBackgroundColor(_ color: UIColor) -> NavigationBarTheme {
        return NavigationBarTheme(overallDarkAppearance: self.overallDarkAppearance, buttonColor: self.buttonColor, disabledButtonColor: self.disabledButtonColor, primaryTextColor: self.primaryTextColor, backgroundColor: color, opaqueBackgroundColor: self.opaqueBackgroundColor, enableBackgroundBlur: false, separatorColor: self.separatorColor, badgeBackgroundColor: self.badgeBackgroundColor, badgeStrokeColor: self.badgeStrokeColor, badgeTextColor: self.badgeTextColor, edgeEffectColor: self.edgeEffectColor, accentButtonColor: self.accentButtonColor, accentDisabledButtonColor: self.accentDisabledButtonColor, accentForegroundColor: self.accentForegroundColor, style: self.style, glassStyle: self.glassStyle, glassTintColor: self.glassTintColor, legacyAccentTextColor: self.legacyAccentTextColor)
    }

    public func withUpdatedSeparatorColor(_ color: UIColor) -> NavigationBarTheme {
        return NavigationBarTheme(overallDarkAppearance: self.overallDarkAppearance, buttonColor: self.buttonColor, disabledButtonColor: self.disabledButtonColor, primaryTextColor: self.primaryTextColor, backgroundColor: self.backgroundColor, opaqueBackgroundColor: self.opaqueBackgroundColor, enableBackgroundBlur: self.enableBackgroundBlur, separatorColor: color, badgeBackgroundColor: self.badgeBackgroundColor, badgeStrokeColor: self.badgeStrokeColor, badgeTextColor: self.badgeTextColor, edgeEffectColor: self.edgeEffectColor, accentButtonColor: self.accentButtonColor, accentDisabledButtonColor: self.accentDisabledButtonColor, accentForegroundColor: self.accentForegroundColor, style: self.style, glassStyle: self.glassStyle, glassTintColor: self.glassTintColor, legacyAccentTextColor: self.legacyAccentTextColor)
    }
}

public final class NavigationBarStrings {
    public let back: String
    public let close: String
    /// The iPhone Duo side column's "…" overflow button.
    public let more: String
    /// VoiceOver label of the Done checkmark (`___done`), which shows no text.
    public let done: String

    public init(back: String, close: String, more: String = "More", done: String = "") {
        self.back = back
        self.close = close
        self.more = more
        self.done = done
    }
}

public final class NavigationBarPresentationData {
    public let theme: NavigationBarTheme
    public let strings: NavigationBarStrings

    public init(theme: NavigationBarTheme, strings: NavigationBarStrings) {
        self.theme = theme
        self.strings = strings
    }
}

public enum NavigationPreviousAction: Equatable {
    case item(UINavigationItem)
    case close

    public static func ==(lhs: NavigationPreviousAction, rhs: NavigationPreviousAction) -> Bool {
        switch lhs {
        case let .item(lhsItem):
            if case let .item(rhsItem) = rhs, lhsItem === rhsItem {
                return true
            } else {
                return false
            }
        case .close:
            if case .close = rhs {
                return true
            } else {
                return false
            }
        }
    }
}

public func navigationBarBackArrowImage(color: UIColor) -> UIImage? {
    var red: CGFloat = 0.0
    var green: CGFloat = 0.0
    var blue: CGFloat = 0.0
    var alpha: CGFloat = 0.0
    color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)

    let key = (Int32(alpha * 255.0) << 24) | (Int32(red * 255.0) << 16) | (Int32(green * 255.0) << 8) | Int32(blue * 255.0)
    if let image = backArrowImageCache[key] {
        return image
    } else {
        if let image = NavigationBarTheme.generateBackArrowImage(color: color) {
            backArrowImageCache[key] = image
            return image
        } else {
            return nil
        }
    }
}

public protocol NavigationButtonCustomDisplayNode {
    var isHighlightable: Bool { get }
    var displaysGlassBackground: Bool { get }
}

/// VoiceOver: a node hosted in a bar button whose label changes while it stays hosted (an icon that morphs between
/// "More" and "Search"). The bar's button reads the node's current label instead of the one it was built with.
public protocol NavigationButtonLiveAccessibilityLabel: AnyObject {
}

public extension NavigationButtonCustomDisplayNode {
    var displaysGlassBackground: Bool {
        return true
    }
}

public protocol NavigationButtonNode: ASDisplayNode {
    func updateManualAlpha(alpha: CGFloat, transition: ContainedViewLayoutTransition)
    var mainContentNode: ASDisplayNode? { get }
    /// The custom node a button slot was given, unwrapped from the container `mainContentNode`
    /// returns. The profile's Old Design entry animation needs it to find the chat's avatar.
    var singleCustomNode: ASDisplayNode? { get }
    var contentsColor: UIColor? { get set }
}

public enum NavigationBarStyle {
    case legacy
    case glass
}

public enum NavigationBarGlassStyle {
    case `default`
    case clear
}

/// iPhone Duo: where the bar may lay out its side column. `ViewController` sets it before `updateLayout` while the
/// screen places its navigation in the side strip (`placesNavigationButtonInSideColumn`) and shows its bar; nil
/// keeps every button in the bar's row.
public struct NavigationBarSideColumnPlacement {
    /// The controller's layout; the bar sits at its origin.
    public var layout: ContainerViewLayout
    /// The vertical tab bar's frame (a tab's root screen), which the column stays clear of.
    public var reservedBelow: CGRect?

    public init(layout: ContainerViewLayout, reservedBelow: CGRect?) {
        self.layout = layout
        self.reservedBelow = reservedBelow
    }
}

/// iPhone Duo: where a bar's side column is, for the screen's own layout: the strip it is in, and the frame its shapes
/// span (back circle to the last shape) in the bar's coordinates, which are the screen's (the bar sits at its origin).
public struct NavigationBarSideColumnExtent: Equatable {
    public var edge: ContainerViewLayoutSideEdge
    public var frame: CGRect

    public init(edge: ContainerViewLayoutSideEdge, frame: CGRect) {
        self.edge = edge
        self.frame = frame
    }
}

public protocol NavigationBar: ASDisplayNode, NavigationBarTransitionSource {
    var makeCustomTransitionNode: ((NavigationBar, Bool) -> CustomNavigationTransitionNode?)? { get set }
    var allowsCustomTransition: (() -> Bool)? { get set }
    var stripeNode: ASDisplayNode { get }
    var clippingNode: SparseNode { get }
    var backgroundView: UIView { get }
    var secondaryContentNodeDisplayFraction: CGFloat { get set }
    var customBackButtonText: String? { get }
    var titleView: UIView? { get }
    var layoutSuspended: Bool { get set }
    var backgroundNode: NavigationBackgroundNode { get }
    var backButtonNode: NavigationButtonNode { get }
    var badgeNode: NavigationBarBadgeNode { get }
    var backButtonArrow: ASImageNode { get }
    var leftButtonNode: NavigationButtonNode { get }
    var rightButtonNode: NavigationButtonNode { get }
    var edgeEffectView: UIView? { get }
    func reattachAdditionalContentNode()
    var isBackgroundVisible: Bool { get }
    func updateBackgroundAlpha(_ alpha: CGFloat, transition: ContainedViewLayoutTransition)
    typealias Style = NavigationBarStyle
    typealias GlassStyle = NavigationBarGlassStyle

    var backPressed: () -> Void { get set }

    var userInfo: Any? { get set }

    var customOverBackgroundContentView: UIView { get }
    var contentNode: NavigationBarContentNode? { get }
    var secondaryContentNode: ASDisplayNode? { get }

    var item: UINavigationItem? { get set }

    var enableAutomaticBackButton: Bool { get set }
    /// Hides the back or close button without forgetting the previous item (unlike `enableAutomaticBackButton`).
    var hidesBackButton: Bool { get set }
    var previousItem: NavigationPreviousAction? { get set }

    /// iPhone Duo: where the bar may lay out its side column; see `NavigationBarSideColumnPlacement`.
    var sideColumnPlacement: NavigationBarSideColumnPlacement? { get set }
    /// iPhone Duo: whether the bar shows its back or close button in its side column.
    var isBackInSideColumn: Bool { get }
    /// iPhone Duo: the side column the bar lays out for `placement` with its current items, computed without laying it
    /// out (a screen that keeps its content clear of the column asks before its own layout); nil without a column.
    func sideColumnExtent(placement: NavigationBarSideColumnPlacement) -> NavigationBarSideColumnExtent?
    /// Called when a change of the bar's items moved its side column outside a layout pass: the screen lays out again.
    var sideColumnExtentUpdated: ((ContainedViewLayoutTransition) -> Void)? { get set }
    /// A long press on the back button (the chat's navigation stack); nil leaves it a plain button.
    var backButtonContextAction: ((UIView, ContextGesture) -> Void)? { get set }
    /// Fades the back button and the right buttons in (a chat appearing from a preview).
    func animateButtonsIn(duration: Double)
    /// iPhone Duo: how much further than the right inset the bar's trailing buttons stay from the right edge, to
    /// clear the status island beside the bar (`ContainerViewLayout.navigationBarTrailingButtonsInset`). Set before
    /// `updateLayout`; the title keeps its band.
    var trailingButtonsInset: CGFloat { get set }

    var additionalContentNode: SparseNode { get }

    var secondaryContentHeight: CGFloat { get set }

    /// Whether the bar's backdrop (its edge effect) is fully shown.
    var isBackdropVisible: Bool { get }
    /// Fades the bar's backdrop, for a screen whose content shows through the bar until it scrolls under it.
    func setBackdropAlpha(_ alpha: CGFloat, transition: ContainedViewLayoutTransition)
    func updatePresentationData(_ presentationData: NavigationBarPresentationData, transition: ContainedViewLayoutTransition)

    // Old Design only: the push/pop cross-fade of title, back button, arrow and badge between the two
    // bars. The glass design has no inline bar transition, so this stays nil there.
    var transitionState: NavigationBarTransitionState? { get set }
    func makeTransitionTitleNode(foregroundColor: UIColor) -> ASDisplayNode?
    func makeTransitionBackButtonNode(accentColor: UIColor) -> NavigationButtonNode?
    func makeTransitionBackArrowNode(accentColor: UIColor) -> ASDisplayNode?
    func makeTransitionBadgeNode() -> ASDisplayNode?

    /// Makes the bar's glass adapt again, at once, to the backdrop behind it now, even while a capsule animates in place
    /// (the bar's own re-adaptation after a change of its glass waits for those to settle). For a screen that changes the
    /// backdrop under the bar step by step: UIKit's glass keeps the backdrop a capsule appeared over.
    func readaptGlassToBackdrop()

    var intrinsicCanTransitionInline: Bool { get set }

    var passthroughTouches: Bool { get set }

    var canTransitionInline: Bool { get }

    func contentHeight(defaultHeight: CGFloat) -> CGFloat
    func setContentNode(_ contentNode: NavigationBarContentNode?, animated: Bool)
    func setSecondaryContentNode(_ secondaryContentNode: ASDisplayNode?, animated: Bool)
    func executeBack() -> Bool
    func setHidden(_ hidden: Bool, animated: Bool)
    /// The screen puts something of its own in the row's place (the profile's search, a pane's own navigation
    /// content): the row and the iPhone Duo column hide, apart from `setHidden`, which the controller re-applies on
    /// every layout. A hidden row hands a navigation transition no capsules.
    func setRowHiddenByScreen(_ hidden: Bool, transition: ContainedViewLayoutTransition)
    /// The view of a right bar button item the screen set, nil if the bar shows none for it.
    func rightButtonView(for item: UIBarButtonItem) -> UIView?

    var requestContainerLayout: ((ContainedViewLayoutTransition) -> Void)? { get set }

    /// Legacy implementation receives the screen orientation explicitly for classic item spacing.
    func updateLayout(size: CGSize, defaultHeight: CGFloat, additionalTopHeight: CGFloat, additionalContentHeight: CGFloat, additionalBackgroundHeight: CGFloat, additionalCutout: CGSize?, leftInset: CGFloat, rightInset: CGFloat, appearsHidden: Bool, isLandscape: Bool, transition: ContainedViewLayoutTransition)
    func updateLayout(size: CGSize, defaultHeight: CGFloat, additionalTopHeight: CGFloat, additionalContentHeight: CGFloat, additionalBackgroundHeight: CGFloat, leftInset: CGFloat, rightInset: CGFloat, appearsHidden: Bool, transition: ContainedViewLayoutTransition)

    func updateEdgeEffectExtension(value: CGFloat, transition: ContainedViewLayoutTransition)

    func navigationButtonContextContainer(sourceView: UIView) -> ContextExtractableContainer?
}

public var defaultNavigationBarImpl: ((NavigationBarPresentationData) -> NavigationBar)?

public extension NavigationBar {
    var makeCustomTransitionNode: ((NavigationBar, Bool) -> CustomNavigationTransitionNode?)? { get { nil } set {} }
    var allowsCustomTransition: (() -> Bool)? { get { nil } set {} }
    var transitionState: NavigationBarTransitionState? { get { nil } set {} }
    func makeTransitionTitleNode(foregroundColor: UIColor) -> ASDisplayNode? { nil }
    func makeTransitionBackButtonNode(accentColor: UIColor) -> NavigationButtonNode? { nil }
    func makeTransitionBackArrowNode(accentColor: UIColor) -> ASDisplayNode? { nil }
    func makeTransitionBadgeNode() -> ASDisplayNode? { nil }
    func readaptGlassToBackdrop() {}
    var secondaryContentNodeDisplayFraction: CGFloat { get { 1.0 } set {} }
    var customBackButtonText: String? { nil }
    var titleView: UIView? { self.item?.titleView }
    var layoutSuspended: Bool { get { false } set {} }
    var edgeEffectView: UIView? { nil }
    func reattachAdditionalContentNode() {}
    var isBackgroundVisible: Bool { self.isBackdropVisible }
    func updateBackgroundAlpha(_ alpha: CGFloat, transition: ContainedViewLayoutTransition) { self.setBackdropAlpha(alpha, transition: transition) }
}

private final class NavigationBarCompatibilityButtonNode: ASDisplayNode, NavigationButtonNode {
    var mainContentNode: ASDisplayNode? { nil }
    var singleCustomNode: ASDisplayNode? { nil }
    var contentsColor: UIColor?
    func updateManualAlpha(alpha: CGFloat, transition: ContainedViewLayoutTransition) { transition.updateAlpha(node: self, alpha: alpha) }
}

private final class NavigationBarCompatibilityNodes {
    let stripe = ASDisplayNode()
    let clipping = SparseNode()
    let background = NavigationBackgroundNode(color: .clear, enableBlur: false)
    let button = NavigationBarCompatibilityButtonNode()
    let arrow = ASImageNode()
    let badge = NavigationBarBadgeNode(fillColor: .clear, strokeColor: .clear, textColor: .clear)
}

private var navigationBarCompatibilityNodesKey: UInt8 = 0

public extension NavigationBar {
    private var compatibilityNodes: NavigationBarCompatibilityNodes {
        if let value = objc_getAssociatedObject(self, &navigationBarCompatibilityNodesKey) as? NavigationBarCompatibilityNodes { return value }
        let value = NavigationBarCompatibilityNodes()
        objc_setAssociatedObject(self, &navigationBarCompatibilityNodesKey, value, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return value
    }
    var stripeNode: ASDisplayNode { self.compatibilityNodes.stripe }
    var clippingNode: SparseNode { self.compatibilityNodes.clipping }
    var backgroundNode: NavigationBackgroundNode { self.compatibilityNodes.background }
    var backgroundView: UIView { self.view }
    var backButtonNode: NavigationButtonNode { self.compatibilityNodes.button }
    var leftButtonNode: NavigationButtonNode { self.compatibilityNodes.button }
    var rightButtonNode: NavigationButtonNode { self.compatibilityNodes.button }
    var badgeNode: NavigationBarBadgeNode { self.compatibilityNodes.badge }
    var backButtonArrow: ASImageNode { self.compatibilityNodes.arrow }
}

public extension NavigationBar {
    func updateLayout(size: CGSize, defaultHeight: CGFloat, additionalTopHeight: CGFloat, additionalContentHeight: CGFloat, additionalBackgroundHeight: CGFloat, additionalCutout: CGSize?, leftInset: CGFloat, rightInset: CGFloat, appearsHidden: Bool, isLandscape: Bool, transition: ContainedViewLayoutTransition) {
        self.updateLayout(size: size, defaultHeight: defaultHeight, additionalTopHeight: additionalTopHeight, additionalContentHeight: additionalContentHeight, additionalBackgroundHeight: additionalBackgroundHeight, leftInset: leftInset, rightInset: rightInset, appearsHidden: appearsHidden, transition: transition)
    }
}
