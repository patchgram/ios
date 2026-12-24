import Foundation
import UIKit
import Display
import ComponentFlow
import GlassBackgroundComponent
import PatchgramDesignCore

/// A view whose subviews can cover a menu that closes into one of them. UIKit draws a morph through portals in the glass
/// containers at both ends and fades out the one at its source's end, so a close is drawn in its destination's (the
/// menu's source's) glass container, at that view's place among its parent's subviews, and a later sibling covers the
/// collapsing menu. (An opening is drawn in the menu's, above everything.) A close finds the nearest such ancestor of
/// its destination and has it lift the destination's branch until the morph completes.
public protocol LensTransitionMorphLifting: AnyObject {
    /// Draws the subview holding `destination` above its siblings; the returned closure, called once, puts it back.
    func liftForClosingMorph(destination: UIView) -> (() -> Void)?
}

/// Hosts custom menu content and morphs it using UIKit's lower-level liquid renderer.
/// The parent owns this view's frame; previews handle conversion between source windows.
public final class LensTransitionContainer: UIView {
    public var fallbackTintColor: GlassBackgroundView.TintColor = .init(kind: .panel)

    private let backgroundView = GlassBackgroundView()
    private var morph: AnyObject?
    private var sourcePreview: UITargetedPreview?
    private var sourceSizeAtOpen: CGSize?
    private var sourceVisibilityAssertion: AnyObject?
    private var menuVisibilityAssertion: AnyObject?
    private weak var originalSourceView: UIView?
    private var isPresenting = false
    private var pendingLayout: (CGSize, CGFloat, Bool, GlassBackgroundView.TintColor)?

    public var nativeBlurRadius: CGFloat? {
        get {
            return self.backgroundView.nativeBlurRadius
        }
        set {
            self.backgroundView.nativeBlurRadius = newValue
        }
    }
    private var cornerRadius: CGFloat = 30.0
    private var sourceLease: ContextMenuSourceLease?
    private var sourceHold: MorphSourceHold?
    private var sourceTake: CrossWindowSourceTake.Claim?
    private var replacementVisibilityAssertion: AnyObject?
    private var closingLift: (() -> Void)?

    /// Whether a menu's morph holds `view` (a menu's source): from the menu's opening until its close completes, which
    /// UIKit reports only once every spring has settled, about a second after the close looks done. Until then UIKit draws
    /// the source's native view at the geometry it landed on, whatever the app lays out: a source animating a change of
    /// its own in that time (a bar pill's in-place change, tapped as soon as the menu is gone) is drawn wrong and jumps
    /// into place at the end. Such a source takes a new native view first (`GlassContextExtractableContainer.renewGlass`),
    /// which the morph does not hold.
    public static func morphHolds(_ view: UIView) -> Bool {
        return MorphSourceHold.holds(view)
    }

    public static var isMorphSupported: Bool {
        if #available(iOS 26.0, *) {
            // Glass drawn beside the native view (Telegram glass, a manual glass level) cannot take part in the morph.
            return LiquidMorphTransition.isSupported && GlassBackgroundView.drawsGlassInTransitionView
        }
        return false
    }

    public var contentsView: UIView {
        return self.backgroundView.contentView
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        self.addSubview(self.backgroundView)
        self.backgroundView.contentView.clipsToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.restoreSourceViews()
    }

    private func restoreSourceViews() {
        self.sourceHold = nil
        self.sourceLease = nil
        self.sourceTake = nil
        self.endClosingLift()
    }

    private func endClosingLift() {
        let lift = self.closingLift
        self.closingLift = nil
        lift?()
    }

    private static func liftForClosingMorph(destination: UIView) -> (() -> Void)? {
        var ancestor = destination.superview
        while let view = ancestor {
            if let lifting = view as? LensTransitionMorphLifting {
                return lifting.liftForClosingMorph(destination: destination)
            }
            ancestor = view.superview
        }
        return nil
    }

    public func update(size: CGSize, cornerRadius: CGFloat, isDark: Bool, tintColor: GlassBackgroundView.TintColor? = nil, transition: ComponentTransition) {
        let tintColor = tintColor ?? self.fallbackTintColor
        self.cornerRadius = cornerRadius
        // UIKit temporarily owns the presentation geometry during a morph. Keep the
        // destination model geometry stable until it has returned the view to us.
        if #available(iOS 26.0, *), let morph = self.morph as? LiquidMorphTransition, morph.isAnimating {
            self.pendingLayout = (size, cornerRadius, isDark, tintColor)
            return
        }
        transition.setBounds(view: self.backgroundView, bounds: CGRect(origin: .zero, size: size))
        transition.setPosition(view: self.backgroundView, position: CGPoint(x: size.width * 0.5, y: size.height * 0.5))
        self.backgroundView.update(size: size, cornerRadius: cornerRadius, isDark: isDark, tintColor: tintColor, transition: transition)
        transition.setCornerRadius(layer: self.contentsView.layer, cornerRadius: cornerRadius)
    }

    public func animateIn(from sourceView: UIView, sourceRect: CGRect, sourcePath: UIBezierPath?, alongsideAnimations: @escaping () -> Void = {}) {
        self.alpha = 1.0
        self.backgroundView.alpha = 1.0
        guard #available(iOS 26.0, *), Self.isMorphSupported, !PatchgramDesign.isLegacyDesignEnabled, sourceView.superview != nil,
              sourceView.window != nil, self.window != nil, !sourceRect.isEmpty else {
            self.fadeIn(alongsideAnimations: alongsideAnimations)
            return
        }
        self.sourceTake = CrossWindowSourceTake.claim(source: sourceView, into: self)
        let parameters = Self.previewParameters(sourceView: sourceView, sourceRect: sourceRect, sourcePath: sourcePath)
        self.originalSourceView = sourceView
        self.sourceHold = MorphSourceHold(source: sourceView)
        self.sourceSizeAtOpen = (sourceView as? ContextExtractableContainer)?.normalState.size
        self.sourceLease = ContextMenuSourceLease(source: sourceView, decorations: ContextReferenceContentNode.additionalSourceViews(for: sourceView), makeContent: ContextReferenceContentNode.makeSourceContent(for: sourceView))
        // A glass source morphs through its native effect view, so its backdrop goes with its content; the glass itself
        // stays the source's identity, which outlives a native view `renewNativeView` replaces.
        let previewView = self.sourceLease?.content?.view ?? (sourceView as? GlassContextExtractableContainer)?.transitionView ?? (sourceView as? GlassBackgroundView)?.transitionView ?? sourceView
        guard let source = LiquidMorphTransition.sourcePreview(for: previewView, parameters: parameters) else {
            self.restoreSourceViews()
            self.fadeIn(alongsideAnimations: alongsideAnimations)
            return
        }
        let menu = self.makeMenuPreview()
        self.sourcePreview = source
        let sourceAttachment = source.target.container.convertAcrossWindows(CGRect(origin: source.target.center, size: CGSize()), to: self).origin
        let morph = LiquidMorphTransition()
        self.morph = morph
        self.isPresenting = true
        GlassBackgroundView.morphBlurRadius = self.nativeBlurRadius
        // The source collapses into the pivot under the menu, where UIKit keeps it until the opening completes, showing
        // through the menu's glass as a faint lighter spot. It is left there: hidden, a close that took the opening over
        // snapped the menu white when it showed it again (the user's call, 2026-11-19; docs/context-menu-liquid-morph.md).
        if !morph.animate(from: source, to: menu, attachment: sourceAttachment, in: self, sourceIdentity: sourceView, alongsideAnimations: { [weak self] in
            if let self {
                self.sourceVisibilityAssertion = LiquidMorphTransition.sourceVisibilityAssertion(for: source.view)
            }
            alongsideAnimations()
        }, completion: { [weak self] in
            if self?.nativeBlurRadius != nil {
                GlassBackgroundView.morphBlurRadius = nil
            }
            // A close that took over this opening owns the menu from then on.
            guard let self, self.isPresenting else { return }
            self.isPresenting = false
            if let (size, radius, dark, tint) = self.pendingLayout {
                self.pendingLayout = nil
                self.update(size: size, cornerRadius: radius, isDark: dark, tintColor: tint, transition: .immediate)
            }
        }) {
            GlassBackgroundView.morphBlurRadius = nil
            self.isPresenting = false
            self.morph = nil
            self.sourceVisibilityAssertion = nil
            self.restoreSourceViews()
            self.fadeIn(alongsideAnimations: alongsideAnimations)
            return
        }
    }

    /// `currentSource` is the source resolved now, as `animateIn` was given it at opening. The menu closes into it, so a
    /// source whose size changed while the menu was open (an action applied before its menu closes) takes the menu back
    /// at its new size, not the one it opened from. It can also be a different view: a source may hand its contents to
    /// a new view while the menu is open, and the menu then closes into that view.
    /// With `morphs` false the menu fades out where it is, and the source is handed back as soon as it is gone.
    public func animateOut(currentSource: (view: UIView, sourceRect: CGRect, sourcePath: UIBezierPath?)? = nil, morphs: Bool = true, alongsideAnimations: @escaping () -> Void = {}, completion: @escaping () -> Void) {
        // A close requested while the menu is still opening starts now and takes over the
        // running morph. UIKit reports an opening complete about a second after the menu
        // looks open, so waiting for it left an open menu that ignored taps until then.
        let interruptsPresentation = self.isPresenting
        self.isPresenting = false
        if !morphs {
            // The whole container fades: UIKit still draws an opening that has not settled in it.
            UIView.animate(withDuration: 0.15, animations: {
                self.alpha = 0.0
                alongsideAnimations()
            }, completion: { [weak self] _ in
                self?.finishDismissal()
                completion()
            })
            return
        }
        self.sourceLease?.content?.updateGeometry()
        // A close that takes over a running opening keeps the morph item UIKit holds for the
        // opening's source: keyed by that view's identity, it lands where the opening recorded
        // the view, and UIKit keeps the view hidden until the morph ends. A replacement view is a
        // destination the morph has not seen, so the close lands on it as it is now.
        let replacement = currentSource.flatMap { $0.view !== self.originalSourceView && $0.view.window != nil ? $0.view : nil } ?? self.renewedResizedGlassSource(currentSource: currentSource)
        if #available(iOS 26.0, *), let morph = self.morph as? LiquidMorphTransition,
           let originalSourceView = self.originalSourceView, (replacement ?? originalSourceView).window != nil,
           let source = self.sourcePreview, self.backgroundView.window != nil,
           let destination = LiquidMorphTransition.sourcePreview(for: replacement ?? source.view, parameters: self.closingParameters(source.parameters, sourceView: replacement ?? originalSourceView, currentSource: currentSource), usePresentationTransform: true) {
            // Resolve the visible shape in its current parent, including any live
            // source transform, as UIKit does for its dismissal preview.
            let attachment = destination.target.container.convertAcrossWindows(CGRect(origin: destination.target.center, size: CGSize()), to: self).origin
            let menu = self.makeMenuPreview()
            let blurRadius = self.nativeBlurRadius
            GlassBackgroundView.morphBlurRadius = blurRadius
            // UIKit draws the close in the destination's glass container: above whatever follows it in
            // its parent only if that parent lifts it (`LensTransitionMorphLifting`).
            self.endClosingLift()
            self.closingLift = Self.liftForClosingMorph(destination: replacement ?? originalSourceView)
            // The menu collapses into the pivot at the source's centre; UIKit would leave it there, a
            // glass droplet on the button, until the morph completes.
            if morph.animate(from: menu, to: destination, attachment: attachment, in: self, sourceIdentity: originalSourceView, interruptingCurrent: interruptsPresentation, hidesCollapsedSource: true, alongsideAnimations: { [weak self] in
                // The button is now the destination. Let UIKit reveal its live return
                // during the morph instead of keeping it hidden until every spring settles.
                // Keep the lease until cleanup so its foreground stays in the preview.
                self?.sourceVisibilityAssertion = nil
                // The menu is this morph's source. UIKit puts it back on screen, fully open,
                // when it tears the morph down, and our completion (which hides it) only runs
                // a main-queue turn later; a frame in between showed the open menu once. Hold
                // it hidden until then, as opening holds the button for the menu's lifetime.
                self?.menuVisibilityAssertion = LiquidMorphTransition.sourceVisibilityAssertion(for: menu.view)
                if let replacement {
                    // As the opening holds its source hidden, until the menu has closed into it.
                    self?.replacementVisibilityAssertion = LiquidMorphTransition.sourceVisibilityAssertion(for: replacement)
                }
                alongsideAnimations()
            }, completion: { [weak self] in
                if blurRadius != nil {
                    GlassBackgroundView.morphBlurRadius = nil
                }
                self?.finishDismissal()
                completion()
            }) {
                return
            }
            GlassBackgroundView.morphBlurRadius = nil
            self.endClosingLift()
        }
        // A source can disappear because the action removed it or navigation
        // changed. In that case finish normally without constructing an invalid preview.
        UIView.animate(withDuration: 0.15, animations: {
            self.backgroundView.alpha = 0.0
            alongsideAnimations()
        }, completion: { [weak self] _ in
            self?.finishDismissal()
            completion()
        })
    }

    /// A glass container that changed size while its menu was open (an action applied before the menu closes, such as the
    /// archive's "…" > Select Chats turning the pill into Done) gets a new native view to close into, returned as the
    /// close's destination. A close that takes over a running opening, as nearly every close does since UIKit reports an
    /// opening complete only once every spring has settled, lands its morph on the geometry UIKit recorded for the opening's
    /// native view, and holds that view there until the morph completes: the menu closed into the old pill's shape and
    /// drew the new pill cut off inside it for about a second, then the pill jumped to its size. A view the morph has not
    /// seen is landed on as it is now (as a replacement is).
    private func renewedResizedGlassSource(currentSource: (view: UIView, sourceRect: CGRect, sourcePath: UIBezierPath?)?) -> UIView? {
        guard let glass = self.originalSourceView as? GlassContextExtractableContainer, glass.window != nil, currentSource == nil || currentSource?.view === glass, let sizeAtOpen = self.sourceSizeAtOpen, let openedView = self.sourcePreview?.view else {
            return nil
        }
        if glass.transitionView === openedView {
            let size = glass.normalState.size
            // A press scales the glass a little while the menu opens (`sizeAtOpen` can read 44.02 for a 44 pt circle).
            guard size.width > 0.0, size.height > 0.0, abs(size.width - sizeAtOpen.width) > 1.0 || abs(size.height - sizeAtOpen.height) > 1.0 else {
                return nil
            }
            glass.renewGlass()
        }
        // Renewed here, or already while the menu was open (`morphHolds`).
        let renewed = glass.transitionView
        return renewed !== openedView && renewed.window != nil ? renewed : nil
    }

    /// Explicit source paths are in source-view bounds coordinates. Otherwise UIKit infers UIButton/glass geometry;
    /// insets describe a cropped source.
    private static func previewParameters(sourceView: UIView, sourceRect: CGRect, sourcePath: UIBezierPath?) -> UIPreviewParameters {
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        if let sourcePath {
            parameters.visiblePath = sourcePath
            parameters.shadowPath = sourcePath
        } else if sourceRect != sourceView.bounds {
            parameters.visiblePath = UIBezierPath(rect: sourceRect)
        }
        return parameters
    }

    /// The opening's parameters hold the source's outline at opening, so they are re-resolved from the source as it is
    /// now. An extractable container keeps its own rule: its bounds while the menu is open are not its normal state.
    private func closingParameters(_ parameters: UIPreviewParameters, sourceView: UIView, currentSource: (view: UIView, sourceRect: CGRect, sourcePath: UIBezierPath?)?) -> UIPreviewParameters {
        if let currentSource, currentSource.view === sourceView, !(sourceView is ContextExtractableContainer), !currentSource.sourceRect.isEmpty {
            return Self.previewParameters(sourceView: sourceView, sourceRect: currentSource.sourceRect, sourcePath: currentSource.sourcePath)
        }
        return self.dismissalParameters(parameters)
    }

    private func dismissalParameters(_ parameters: UIPreviewParameters) -> UIPreviewParameters {
        guard let extractable = self.originalSourceView as? ContextExtractableContainer, let sizeAtOpen = self.sourceSizeAtOpen else {
            return parameters
        }
        let normalState = extractable.normalState
        guard normalState.size != sizeAtOpen, normalState.size.width > 0.0, normalState.size.height > 0.0 else {
            return parameters
        }
        let updated = UIPreviewParameters()
        updated.backgroundColor = parameters.backgroundColor
        let path = UIBezierPath(roundedRect: CGRect(origin: CGPoint(), size: normalState.size), cornerRadius: normalState.cornerRadius)
        updated.visiblePath = path
        updated.shadowPath = path
        return updated
    }

    private func makeMenuPreview() -> UITargetedPreview {
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        parameters.visiblePath = UIBezierPath(roundedRect: self.backgroundView.bounds, cornerRadius: self.cornerRadius)
        return UITargetedPreview(view: self.backgroundView.transitionView, parameters: parameters)
    }

    private func finishDismissal() {
        self.sourceVisibilityAssertion = nil
        self.replacementVisibilityAssertion = nil
        self.restoreSourceViews()
        self.backgroundView.alpha = 0.0
        self.menuVisibilityAssertion = nil
        self.morph = nil
        self.sourcePreview = nil
        self.sourceSizeAtOpen = nil
        self.originalSourceView = nil
    }

    private func fadeIn(alongsideAnimations: @escaping () -> Void) {
        self.backgroundView.alpha = 0.0
        UIView.animate(withDuration: 0.2) {
            self.backgroundView.alpha = 1.0
            alongsideAnimations()
        }
    }
}

/// A menu over the keyboard is in another window than its source: the keyboard's window (a scene of its own on a
/// `UIScreen` object of its own) or, on iOS 27, the keyboard cover window of the app's scene. UIKit's morph cannot use a
/// source in the app's window from either: the source is missing from the morph at both ends,
/// and it stays hidden after the close until UIKit completes the morph, about a second later. So, as the context
/// controller takes an extracted source into its own hierarchy, the source moves into the menu's window for the menu's
/// lifetime, just below the menu and at the same place on screen, and goes back to its parent when the menu is gone.
///
/// A menu that opens from the source while another one from it is still closing finds the source already in its window,
/// and shares the take: the source goes back only when the last of the menus is gone, not from under the newer one.
private final class CrossWindowSourceTake {
    /// One menu's hold on a source's take.
    final class Claim {
        private let take: CrossWindowSourceTake

        fileprivate init(take: CrossWindowSourceTake) {
            self.take = take
            take.claims += 1
        }

        deinit {
            self.take.claims -= 1
            if self.take.claims == 0 {
                self.take.restore()
            }
        }
    }

    static func claim(source: UIView, into menuView: UIView) -> Claim? {
        if let take = objc_getAssociatedObject(source, &crossWindowSourceTakeKey) as? CrossWindowSourceTake {
            // A menu in another window leaves the source where it is: taking it again would hand the source to a host
            // that the first take then removes.
            return take.host.window === menuView.window ? Claim(take: take) : nil
        }
        guard let take = CrossWindowSourceTake(source: source, into: menuView) else {
            return nil
        }
        objc_setAssociatedObject(source, &crossWindowSourceTakeKey, take, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return Claim(take: take)
    }

    private weak var source: UIView?
    private weak var originalParent: UIView?
    private let originalIndex: Int
    private let host = UIView()
    private var claims = 0

    private init?(source: UIView, into menuView: UIView) {
        // Any other window, the app's own scene included: on iOS 27 a global overlay is hosted in the keyboard cover
        // window, a window of the app's scene, and a menu there morphed without its bar button just the same (measured on
        // device: the button stayed hidden ~1.2 s after the menu closed, until UIKit completed the morph).
        guard let parent = source.superview, let sourceWindow = source.window, let menuWindow = menuView.window, sourceWindow !== menuWindow else {
            return nil
        }
        // The menu's ancestor at the top of its window, so that the source stays below the menu.
        var menuRoot: UIView = menuView
        while let superview = menuRoot.superview, superview !== menuWindow {
            menuRoot = superview
        }
        guard menuRoot.superview === menuWindow else {
            return nil
        }
        self.source = source
        self.originalParent = parent
        self.originalIndex = parent.subviews.firstIndex(of: source) ?? parent.subviews.count

        // The host stands in for the parent, so the frames its owner keeps setting on the source stay right.
        self.host.isUserInteractionEnabled = false
        self.host.frame = parent.convertAcrossWindows(parent.bounds, to: menuWindow)
        self.host.bounds = parent.bounds
        menuWindow.insertSubview(self.host, belowSubview: menuRoot)
        source.removeFromSuperview()
        self.host.addSubview(source)
    }

    private func restore() {
        if let source = self.source {
            objc_setAssociatedObject(source, &crossWindowSourceTakeKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            if source.superview === self.host {
                source.removeFromSuperview()
                if let parent = self.originalParent {
                    parent.insertSubview(source, at: min(self.originalIndex, parent.subviews.count))
                }
            }
        }
        self.host.removeFromSuperview()
    }
}

private var crossWindowSourceTakeKey: UInt8 = 0

/// Registers a menu's source for `LensTransitionContainer.morphHolds` while it lives; overlapping menus from one source
/// each hold it.
private final class MorphSourceHold {
    private static var counts: [ObjectIdentifier: Int] = [:]

    static func holds(_ view: UIView) -> Bool {
        return (self.counts[ObjectIdentifier(view)] ?? 0) > 0
    }

    // Keyed by identity: should the source be freed while held, a view that reused its address would at worst renew its
    // glass once.
    private let id: ObjectIdentifier

    init(source: UIView) {
        assert(Thread.isMainThread)
        self.id = ObjectIdentifier(source)
        MorphSourceHold.counts[self.id, default: 0] += 1
    }

    deinit {
        assert(Thread.isMainThread)
        let count = (MorphSourceHold.counts[self.id] ?? 1) - 1
        MorphSourceHold.counts[self.id] = count > 0 ? count : nil
    }
}
