import Foundation
import UIKit
import SwiftSignalKit

private let orientationChangeDuration: Double = UIDevice.current.userInterfaceIdiom == .pad ? 0.4 : 0.3

private let defaultOrientations: UIInterfaceOrientationMask = {
    if UIDevice.current.userInterfaceIdiom == .pad {
        return .all
    } else {
        return .allButUpsideDown
    }
}()

func getCurrentViewInterfaceOrientation(view: UIView) -> UIInterfaceOrientation {
    var orientation: UIInterfaceOrientation = .portrait
    if #available(iOS 13.0, *) {
        if let window = view as? UIWindow {
            if let windowScene = window.windowScene {
                orientation = windowScene.interfaceOrientation
            }
        } else {
            if let windowScene = view.window?.windowScene {
                orientation = windowScene.interfaceOrientation
            }
        }
    } else {
        orientation = UIApplication.shared.statusBarOrientation
    }
    return orientation
}

public enum WindowUserInterfaceStyle {
    case light
    case dark
    
    @available(iOS 12.0, *)
    public init(style: UIUserInterfaceStyle) {
        switch style {
        case .light, .unspecified:
            self = .light
        case .dark:
            self = .dark
        @unknown default:
            self = .dark
        }
    }
}

public final class PreviewingHostViewDelegate {
    public let controllerForLocation: (UIView, CGPoint) -> (UIViewController, CGRect)?
    public let commitController: (UIViewController) -> Void
    
    public init(controllerForLocation: @escaping (UIView, CGPoint) -> (UIViewController, CGRect)?, commitController: @escaping (UIViewController) -> Void) {
        self.controllerForLocation = controllerForLocation
        self.commitController = commitController
    }
}

public protocol PreviewingHostView {
    @available(iOSApplicationExtension 9.0, iOS 9.0, *)
    var previewingDelegate: PreviewingHostViewDelegate? { get }
}

private func tracePreviewingHostView(view: UIView, point: CGPoint) -> (UIView & PreviewingHostView, CGPoint)? {
    if let view = view as? UIView & PreviewingHostView {
        return (view, point)
    }
    if let superview = view.superview {
        if let result = tracePreviewingHostView(view: superview, point: superview.convert(point, from: view)) {
            return result
        }
    }
    return nil
}

/// iPhone Duo: whether `window` fills the unfolded inner screen (either orientation).
private func isIPhoneDuoInnerScreenWindow(_ window: UIWindow?) -> Bool {
    guard let window else {
        return false
    }
    let size = window.bounds.size
    let portrait = CGSize(width: min(size.width, size.height), height: max(size.width, size.height))
    return abs(portrait.width - 669.0) <= 1.0 && abs(portrait.height - 951.0) <= 1.0
}

private final class WindowRootViewControllerView: UIView {
    override var frame: CGRect {
        get {
            return super.frame
        } set(value) {
            var value = value
            value.size.height += value.minY
            value.origin.y = 0.0
            super.frame = value
        }
    }
}

extension Notification.Name {
    /// Posted by the main window's root view controller (the notification's object) whenever an answer it gives UIKit
    /// changes: supported orientations, status bar, home indicator, deferred screen edges. Another window of the scene
    /// that defers to it (the keyboard cover window) asks UIKit to read it again.
    static let windowRootViewControllerAppearanceDidChange = Notification.Name("Display.WindowRootViewControllerAppearanceDidChange")
}

private final class WindowRootViewController: UIViewController {
    private var voiceOverStatusObserver: AnyObject?
    private var registeredForPreviewing = false
    private var keyboardStatusBarObserver: NSObjectProtocol?
    
    var presentController: ((UIViewController, PresentationSurfaceLevel, Bool, (() -> Void)?) -> Void)?
    var transitionToSize: ((CGSize, Double, UIInterfaceOrientation) -> Void)?
    var safeAreaInsetsChanged: (() -> Void)?
    var sizeTransitionStateChanged: ((Bool) -> Void)?

    /// iPhone Duo: size transitions in flight. An unfold and a rotation can overlap, and their
    /// completions need not arrive in order, so this counts rather than flags.
    private var activeSizeTransitions = 0
    
    private var _systemUserInterfaceStyle = ValuePromise<WindowUserInterfaceStyle>(ignoreRepeated: true)
    var systemUserInterfaceStyle: Signal<WindowUserInterfaceStyle, NoError> {
        return self._systemUserInterfaceStyle.get()
    }
    
    /// iPhone Duo: UIKit re-reads the supported orientations after a move between the displays, whose orientation
    /// sets differ, even when the mask itself did not change.
    func invalidateSupportedOrientationsAfterDisplayChange() {
        if #available(iOSApplicationExtension 16.0, iOS 16.0, *) {
            self.setNeedsUpdateOfSupportedInterfaceOrientations()
        } else {
            UIViewController.attemptRotationToDeviceOrientation()
        }
    }
    
    var orientations: UIInterfaceOrientationMask = defaultOrientations {
        didSet {
            if oldValue != self.orientations {
                defer {
                    self.notifyAppearanceChanged()
                }
                if self.orientations == .portrait && DeviceMetrics.hasMultipleDisplays && isIPhoneDuoInnerScreenWindow(self.view.window) {
                    // The unfolded screen refuses programmatic rotation; the mask alone is what counts there.
                    if #available(iOSApplicationExtension 16.0, iOS 16.0, *) {
                        self.setNeedsUpdateOfSupportedInterfaceOrientations()
                    }
                } else if self.orientations == .portrait {
                    if #available(iOSApplicationExtension 16.0, iOS 16.0, *) {
                        let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene
                        windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
                        self.setNeedsUpdateOfSupportedInterfaceOrientations()
                    } else if UIDevice.current.orientation != .portrait {
                        let value = UIInterfaceOrientation.portrait.rawValue
                        UIDevice.current.setValue(value, forKey: "orientation")
                    }
                } else {
                    if #available(iOSApplicationExtension 16.0, iOS 16.0, *) {
                        self.setNeedsUpdateOfSupportedInterfaceOrientations()
                    } else {
                        UIViewController.attemptRotationToDeviceOrientation()
                    }
                }
            }
        }
    }
    
    var gestureEdges: UIRectEdge = [] {
        didSet {
            if oldValue != self.gestureEdges {
                if #available(iOSApplicationExtension 11.0, iOS 11.0, *) {
                    self.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
                }
                self.notifyAppearanceChanged()
            }
        }
    }
    
    var prefersOnScreenNavigationHidden: Bool = false {
        didSet {
            if oldValue != self.prefersOnScreenNavigationHidden {
                self.setNeedsUpdateOfHomeIndicatorAutoHidden()
                self.notifyAppearanceChanged()
            }
        }
    }
    
    private var statusBarStyle: UIStatusBarStyle = .default
    private var isStatusBarHidden: Bool = false
    
    func updateStatusBar(style: UIStatusBarStyle, isHidden: Bool, transition: ContainedViewLayoutTransition) {
        if self.statusBarStyle != style || self.isStatusBarHidden != isHidden {
            self.statusBarStyle = style
            self.isStatusBarHidden = isHidden
            
            switch transition {
            case .immediate:
                self.setNeedsStatusBarAppearanceUpdate()
            case .animated:
                transition.animateView {
                    self.setNeedsStatusBarAppearanceUpdate()
                }
            }
            self.notifyAppearanceChanged()
        }
    }
    
    private func notifyAppearanceChanged() {
        NotificationCenter.default.post(name: .windowRootViewControllerAppearanceDidChange, object: self)
    }
    
    override var preferredStatusBarStyle: UIStatusBarStyle {
        return self.statusBarStyle
    }
    
    override var prefersStatusBarHidden: Bool {
        return self.isStatusBarHidden
    }
    
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation {
        return .fade
    }
    
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        return self.orientations
    }
    
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        if #available(iOS 12.0, *) {
            self._systemUserInterfaceStyle.set(WindowUserInterfaceStyle(style: self.traitCollection.userInterfaceStyle))
        }
    }
    
    init() {
        super.init(nibName: nil, bundle: nil)
                
        self.extendedLayoutIncludesOpaqueBars = true
        
        self.voiceOverStatusObserver = NotificationCenter.default.addObserver(forName: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil, queue: OperationQueue.main, using: { _ in
        })
        
        if #available(iOS 13.0, *) {
            self._systemUserInterfaceStyle.set(WindowUserInterfaceStyle(style: self.traitCollection.userInterfaceStyle))
        } else {
            self._systemUserInterfaceStyle.set(.light)
        }
    }
    
    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        if let keyboardStatusBarObserver = self.keyboardStatusBarObserver {
            NotificationCenter.default.removeObserver(keyboardStatusBarObserver)
        }
        if let voiceOverStatusObserver = self.voiceOverStatusObserver {
            NotificationCenter.default.removeObserver(voiceOverStatusObserver)
        }
    }
    
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge {
        return self.gestureEdges
    }
    
    override var prefersHomeIndicatorAutoHidden: Bool {
        return self.prefersOnScreenNavigationHidden
    }
    
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        
        self.safeAreaInsetsChanged?()
    }
    
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)

        if DeviceMetrics.isIPhoneDuo {
            self.activeSizeTransitions += 1
            self.sizeTransitionStateChanged?(true)
            let coordinated = coordinator.animate(alongsideTransition: { [weak self] _ in
                guard let self else { return }
                let orientation = getCurrentViewInterfaceOrientation(view: self.view)
                self.transitionToSize?(size, coordinator.transitionDuration, orientation)
            }, completion: { [weak self] _ in
                guard let self else { return }
                self.endSizeTransition()
                // The outer and inner displays can have different safe areas and orientations. The
                // window's bounds, not this view's: `WindowRootViewControllerView` folds a negative
                // frame origin into its height, and mid-unfold UIKit sets one (y -203 on the 669pt
                // screen left the layout at 951x466).
                let size = self.view.window?.bounds.size ?? self.view.bounds.size
                self.transitionToSize?(size, 0.0, getCurrentViewInterfaceOrientation(view: self.view))
            })
            if !coordinated {
                self.endSizeTransition()
                self.transitionToSize?(size, 0.0, getCurrentViewInterfaceOrientation(view: self.view))
            }
            return
        }
        
        let orientation = getCurrentViewInterfaceOrientation(view: self.view)
        UIView.performWithoutAnimation {
            self.transitionToSize?(size, coordinator.transitionDuration, orientation)
        }
    }

    private func endSizeTransition() {
        self.activeSizeTransitions = max(0, self.activeSizeTransitions - 1)
        if self.activeSizeTransitions == 0 {
            self.sizeTransitionStateChanged?(false)
        }
    }
    
    override func loadView() {
        self.view = WindowRootViewControllerView()
        self.view.isOpaque = false
        self.view.backgroundColor = nil
        self.keyboardStatusBarObserver = NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main) { [weak self] _ in
            // UIKit can refresh the status bar while activating a text field, even when
            // our requested style did not change. Reapply the window's visibility policy.
            self?.setNeedsStatusBarAppearanceUpdate()
        }
    }
    
    override public func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        super.present(viewControllerToPresent, animated: flag, completion: completion)
    }
}

private final class NativeWindow: UIWindow, WindowHost {
    var updateSize: ((CGSize) -> Void)?
    var layoutSubviewsEvent: (() -> Void)?
    var updateIsUpdatingOrientationLayout: ((Bool) -> Void)?
    var updateToInterfaceOrientation: ((UIInterfaceOrientation) -> Void)?
    var presentController: ((ContainableController, PresentationSurfaceLevel, Bool, @escaping () -> Void) -> Void)?
    var presentControllerInGlobalOverlay: ((_ controller: ContainableController) -> Void)?
    var addGlobalPortalHostViewImpl: ((PortalSourceView) -> Void)?
    var hitTestImpl: ((CGPoint, UIEvent?) -> UIView?)?
    var presentNativeImpl: ((UIViewController) -> Void)?
    var motionShakeImpl: (() -> Void)?
    var invalidateDeferScreenEdgeGestureImpl: (() -> Void)?
    var invalidatePrefersOnScreenNavigationHiddenImpl: (() -> Void)?
    var invalidateSupportedOrientationsImpl: (() -> Void)?
    var cancelInteractiveKeyboardGesturesImpl: (() -> Void)?
    var dismissedKeyboardByCurrentGestureImpl: (() -> Bool)?
    var forEachControllerImpl: (((ContainableController) -> Void) -> Void)?
    var getAccessibilityElementsImpl: (() -> [Any]?)?
    
    override var frame: CGRect {
        get {
            return super.frame
        } set(value) {
            let sizeUpdated = super.frame.size != value.size
            
            var frameTransition: ContainedViewLayoutTransition = .immediate
            if #available(iOSApplicationExtension 9.0, iOS 9.0, *) {
                let duration = UIView.inheritedAnimationDuration
                if !duration.isZero {
                    frameTransition = .animated(duration: duration, curve: .easeInOut)
                }
            }
            if sizeUpdated, case let .animated(duration, curve) = frameTransition {
                let previousFrame = super.frame
                super.frame = value
                self.layer.animateFrame(from: previousFrame, to: value, duration: duration, timingFunction: curve.timingFunction)
            } else {
                super.frame = value
            }
            
            if sizeUpdated {
                self.updateSize?(value.size)
            }
        }
    }
    
    override var bounds: CGRect {
        get {
            return super.bounds
        }
        set(value) {
            let sizeUpdated = super.bounds.size != value.size
            super.bounds = value
            
            if sizeUpdated {
                self.updateSize?(value.size)
            }
        }
    }
    
    /// The touches this window's recognizers hold, let go of as its scene deactivates (#127).
    private lazy var touchRelease = WindowTouchRelease(holders: { [weak self] in
        guard let self else {
            return []
        }
        return WindowTouchRelease.holders(in: self)
    })

    override init(frame: CGRect) {
        super.init(frame: frame)
        
        if let gestureRecognizers = self.gestureRecognizers {
            for recognizer in gestureRecognizers {
                recognizer.delaysTouchesBegan = false
            }
        }

        NotificationCenter.default.addObserver(self, selector: #selector(self.sceneActivationChanged(_:)), name: UIScene.willDeactivateNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(self.sceneActivationChanged(_:)), name: UIScene.didActivateNotification, object: nil)
    }

    @objc private func sceneActivationChanged(_ notification: Notification) {
        guard let scene = notification.object as? UIScene, scene === self.windowScene else {
            return
        }
        let deactivates = notification.name == UIScene.willDeactivateNotification
        // After every other observer of this change, whatever their order: an owner that lets go of its own
        // recognizer's touch then (the chat list's pan, released at rest so that it does not fling as the app leaves)
        // does so first, and the window lets go of what is still held.
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            if deactivates {
                self.touchRelease.sceneWillDeactivate()
            } else {
                self.touchRelease.sceneDidActivate()
            }
        }
    }

    override func sendEvent(_ event: UIEvent) {
        self.touchRelease.update(with: event)
        super.sendEvent(event)
    }
    
    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        self.setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        self.layoutSubviewsEvent?()
    }

    override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        super.motionEnded(motion, with: event)

        if motion == .motionShake {
            self.motionShakeImpl?()
        }
    }

    override func _update(toInterfaceOrientation arg1: Int32, duration arg2: Double, force arg3: Bool) {
        self.updateIsUpdatingOrientationLayout?(true)
        super._update(toInterfaceOrientation: arg1, duration: arg2, force: arg3)
        self.updateIsUpdatingOrientationLayout?(false)
        
        let orientation = UIInterfaceOrientation(rawValue: Int(arg1)) ?? .unknown
        self.updateToInterfaceOrientation?(orientation)
    }
    
    func present(_ controller: ContainableController, on level: PresentationSurfaceLevel, blockInteraction: Bool, completion: @escaping () -> Void) {
        self.presentController?(controller, level, blockInteraction, completion)
    }
    
    func presentInGlobalOverlay(_ controller: ContainableController) {
        self.presentControllerInGlobalOverlay?(controller)
    }
    
    func addGlobalPortalHostView(sourceView: PortalSourceView) {
        self.addGlobalPortalHostViewImpl?(sourceView)
    }
    
    func presentNative(_ controller: UIViewController) {
        self.presentNativeImpl?(controller)
    }
    
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        return self.hitTestImpl?(point, event)
    }
    
    func invalidateDeferScreenEdgeGestures() {
        self.invalidateDeferScreenEdgeGestureImpl?()
    }
    
    func invalidatePrefersOnScreenNavigationHidden() {
        self.invalidatePrefersOnScreenNavigationHiddenImpl?()
    }
    
    func invalidateSupportedOrientations() {
        self.invalidateSupportedOrientationsImpl?()
    }
    
    func cancelInteractiveKeyboardGestures() {
        self.cancelInteractiveKeyboardGesturesImpl?()
    }

    var dismissedKeyboardByCurrentGesture: Bool {
        return self.dismissedKeyboardByCurrentGestureImpl?() ?? false
    }
    
    func forEachController(_ f: (ContainableController) -> Void) {
        self.forEachControllerImpl?(f)
    }
}

public func nativeWindowHostView() -> (UIWindow & WindowHost, WindowHostView) {
    let window = NativeWindow(frame: UIScreen.main.bounds)
    registerMainWindowForScreenBounds(window)
    
    let rootViewController = WindowRootViewController()
    window.rootViewController = rootViewController
    rootViewController.viewWillAppear(false)
    rootViewController.view.frame = CGRect(origin: CGPoint(), size: window.bounds.size)
    rootViewController.viewDidAppear(false)
    
    let hostView = WindowHostView(
        containerView: rootViewController.view,
        eventView: window,
        isRotating: {
            return window.isRotating()
        },
        systemUserInterfaceStyle: rootViewController.systemUserInterfaceStyle,
        currentInterfaceOrientation: {
            return getCurrentViewInterfaceOrientation(view: window)
        },
        updateSupportedInterfaceOrientations: { orientations in
            rootViewController.orientations = orientations
        },
        updateDeferScreenEdgeGestures: { edges in
            rootViewController.gestureEdges = edges
        },
        updatePrefersOnScreenNavigationHidden: { value in
            rootViewController.prefersOnScreenNavigationHidden = value
        },
        updateStatusBar: { statusBarStyle, isStatusBarHidden, transition in
            rootViewController.updateStatusBar(style: statusBarStyle, isHidden: isStatusBarHidden, transition: transition)
        }
    )
    
    rootViewController.transitionToSize = { [weak hostView] size, duration, orientation in
        hostView?.updateSize?(size, duration, orientation)
    }
    
    rootViewController.safeAreaInsetsChanged = { [weak hostView] in
        hostView?.updateSystemInsets?()
    }

    rootViewController.sizeTransitionStateChanged = { [weak hostView] value in
        hostView?.isInSizeTransition = value
    }
    
    hostView.invalidateSystemSupportedOrientations = { [weak rootViewController] in
        rootViewController?.invalidateSupportedOrientationsAfterDisplayChange()
    }

    window.updateSize = { [weak window] _ in
        // Multi-display devices: moving between displays can resize the window without a size
        // transition (the scene attaching on the inner screen at launch). The next layout pass
        // re-reads the bounds; see `Window1.updateSizeFromWindowIfNeeded`.
        if DeviceMetrics.hasMultipleDisplays {
            window?.setNeedsLayout()
        }
    }
    
    window.layoutSubviewsEvent = { [weak hostView] in
        hostView?.layoutSubviews?()
    }
    
    window.updateIsUpdatingOrientationLayout = { [weak hostView] value in
        hostView?.isUpdatingOrientationLayout = value
    }
    
    window.updateToInterfaceOrientation = { [weak hostView] orientation in
        hostView?.updateToInterfaceOrientation?(orientation)
    }
    
    window.presentController = { [weak hostView] controller, level, blockInteraction, completion in
        hostView?.present?(controller, level, blockInteraction, completion)
    }
    
    window.presentControllerInGlobalOverlay = { [weak hostView] controller in
        hostView?.presentInGlobalOverlay?(controller)
    }
    
    window.addGlobalPortalHostViewImpl = { [weak hostView] sourceView in
        hostView?.addGlobalPortalHostViewImpl?(sourceView)
    }
    
    window.presentNativeImpl = { [weak hostView] controller in
        hostView?.presentNative?(controller)
    }

    window.motionShakeImpl = { [weak hostView] in
        hostView?.motionShake?()
    }

    hostView.nativeController = { [weak rootViewController] in
        return rootViewController
    }
    
    window.hitTestImpl = { [weak hostView] point, event in
        return hostView?.hitTest?(point, event)
    }
    
    window.invalidateDeferScreenEdgeGestureImpl = { [weak hostView] in
        hostView?.invalidateDeferScreenEdgeGesture?()
    }
    
    window.invalidatePrefersOnScreenNavigationHiddenImpl = { [weak hostView] in
        hostView?.invalidatePrefersOnScreenNavigationHidden?()
    }
    
    window.invalidateSupportedOrientationsImpl = { [weak hostView] in
        hostView?.invalidateSupportedOrientations?()
    }
    
    window.cancelInteractiveKeyboardGesturesImpl = { [weak hostView] in
        hostView?.cancelInteractiveKeyboardGestures?()
    }

    window.dismissedKeyboardByCurrentGestureImpl = { [weak hostView] in
        return hostView?.dismissedKeyboardByCurrentGesture?() ?? false
    }
    
    window.forEachControllerImpl = { [weak hostView] f in
        hostView?.forEachController?(f)
    }
    
    window.getAccessibilityElementsImpl = { [weak hostView] in
        return hostView?.getAccessibilityElements?()
    }
    
    rootViewController.presentController = { [weak hostView] controller, level, animated, completion in
        if let hostView = hostView {
            hostView.present?(LegacyPresentedController(legacyController: controller, presentation: .custom), level, false, completion ?? {})
            completion?()
        }
    }
    
    return (window, hostView)
}
