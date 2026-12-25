import Foundation
import UIKit
import UIKit.UIGestureRecognizerSubclass
import Display
import AsyncDisplayKit
import ComponentFlow
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import PatchgramPreferences
import PatchgramDesignCore
import AccountContext
import ContextUI
import AppBundle
import GlassBackgroundComponent
import HorizontalTabsComponent

/// New Design ▸ Profile ▸ the gear: your own profile as the client really draws it, with a glass button over it that
/// switches the profile's design.
///
/// The page is not a mock-up. It is the screen the factory builds for My Profile, so the hidden phone number, the badges,
/// the name fixes and everything else a profile reads from the settings are the real ones. Picking a design stores it and
/// builds the page anew, through the same route every profile opens by.
///
/// What makes it a preview is where it sits: the page scrolls and its tabs switch, but a tap opens nothing
/// (`PatchgramProfilePreviewContentView`), and it has no navigation controller to push on. It is hosted without a UIKit
/// parent for that reason: with one, its `navigationController` would be the app's.
final class PatchgramProfilePreviewScreen: ViewController {
    private enum Appearance {
        case hidden
        case appearing
        case visible
    }

    private let context: AccountContext
    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?
    private var styleDisposable: Disposable?

    /// The design in use, nil while the Profile switch is off.
    private var style: PatchgramProfileStyle?

    private var profileController: ViewController?
    private var loadGeneration = 0
    private let profileReadyDisposable = MetaDisposable()
    private var currentAppearance: Appearance = .hidden
    private var validLayout: ContainerViewLayout?

    private let _ready = Promise<Bool>()
    override var ready: Promise<Bool> {
        return self._ready
    }

    private var previewNode: PatchgramProfilePreviewNode {
        return self.displayNode as! PatchgramProfilePreviewNode
    }

    // The profile's own bar is this screen's: the container gives it its back button and animates it on push and pop.
    override var transitionNavigationBar: NavigationBar? {
        return self.profileController?.navigationBar
    }

    override var previousItem: NavigationPreviousAction? {
        didSet {
            self.profileController?.previousItem = self.previousItem
        }
    }

    init(context: AccountContext) {
        self.context = context
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }

        super.init(navigationBarPresentationData: nil)

        // As every profile opens.
        self.navigationPresentation = .modalInLargeLayout
        self.scrollToTop = { [weak self] in
            self?.profileController?.scrollToTop?()
        }

        self.presentationDataDisposable = (context.sharedContext.presentationData
        |> deliverOnMainQueue).start(next: { [weak self] presentationData in
            guard let self else {
                return
            }
            self.presentationData = presentationData
            self.updateButton()
        })
        self.styleDisposable = (patchgramSettingsSignal(accountManager: context.sharedContext.accountManager)
        |> map { settings -> PatchgramProfileStyle? in
            return settings.newDesignProfile ? settings.newDesignProfileStyle : nil
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] style in
            guard let self else {
                return
            }
            self.style = style
            self.updateButton()
        })

        self.loadProfile()
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.presentationDataDisposable?.dispose()
        self.styleDisposable?.dispose()
        self.profileReadyDisposable.dispose()
    }

    override func loadDisplayNode() {
        self.displayNode = PatchgramProfilePreviewNode(openMenu: { [weak self] sourceView in
            self?.openMenu(sourceView: sourceView)
        })
        self.displayNodeDidLoad()
        self.updateButton()
        self.attachProfile(replacing: nil)
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)

        self.validLayout = layout
        self.previewNode.updateLayout(layout: layout, transition: transition)
        self.profileController?.containerLayoutUpdated(PatchgramProfilePreviewNode.profileLayout(layout), transition: transition)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        self.currentAppearance = .appearing
        self.profileController?.viewWillAppear(animated)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        self.currentAppearance = .visible
        self.profileController?.viewDidAppear(animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        self.profileController?.viewWillDisappear(animated)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        self.currentAppearance = .hidden
        self.profileController?.viewDidDisappear(animated)
    }

    private func updateButton() {
        guard self.isNodeLoaded else {
            return
        }
        self.previewNode.updateButton(style: self.style, theme: self.presentationData.theme)
    }

    // MARK: The page

    /// Builds the page in the design the settings name now. Only the latest load is shown.
    private func loadProfile() {
        self.loadGeneration += 1
        let generation = self.loadGeneration
        let context = self.context
        self.profileReadyDisposable.set(nil)

        Task { @MainActor [weak self] in
            var controller: ViewController?
            if let peer = await context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId)).get() {
                controller = await context.sharedContext.makePeerInfoController(context: context, updatedPresentationData: nil, peer: peer, mode: .myProfile, avatarInitiallyExpanded: false, fromChat: false, requestsContext: nil)
            }
            guard let self, self.loadGeneration == generation else {
                return
            }
            if let controller {
                self.setProfile(controller)
            } else {
                self.profileIsReady()
            }
        }
    }

    private func setProfile(_ controller: ViewController) {
        let previous = self.profileController
        self.profileController = controller

        controller.navigationBar?.backPressed = { [weak self] in
            self?.dismiss()
        }
        controller.navigationBar?.previousItem = self.previousItem
        controller.previousItem = self.previousItem
        controller.statusBar.alphaUpdated = { [weak self, weak controller] transition in
            guard let self, let controller, self.profileController === controller else {
                return
            }
            self.statusBar.updateStatusBarStyle(controller.statusBar.statusBarStyle, animated: transition.isAnimated)
        }
        self.statusBar.updateStatusBarStyle(controller.statusBar.statusBarStyle, animated: previous != nil)

        if self.isNodeLoaded {
            self.attachProfile(replacing: previous)
        }

        // A page that never reports ready still shows: the picture held over the switch must not stay.
        self.profileReadyDisposable.set((controller.ready.get()
        |> filter { $0 }
        |> take(1)
        |> timeout(2.0, queue: .mainQueue(), alternate: .single(true))
        |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.profileIsReady()
        }))
    }

    private func attachProfile(replacing previous: ViewController?) {
        if let previous {
            if self.currentAppearance != .hidden {
                previous.viewWillDisappear(false)
            }
            previous.displayNode.view.removeFromSuperview()
            if self.currentAppearance != .hidden {
                previous.viewDidDisappear(false)
            }
        }
        guard let controller = self.profileController else {
            return
        }
        if let validLayout = self.validLayout {
            controller.containerLayoutUpdated(PatchgramProfilePreviewNode.profileLayout(validLayout), transition: .immediate)
        }
        if self.currentAppearance != .hidden {
            controller.viewWillAppear(false)
        }
        self.previewNode.setProfile(controller)
        if self.currentAppearance == .visible {
            controller.viewDidAppear(false)
        }
    }

    private func profileIsReady() {
        self._ready.set(.single(true))
        if self.isNodeLoaded {
            self.previewNode.releasePicture()
        }
    }

    // MARK: The menu

    private func openMenu(sourceView: UIView) {
        let current = self.style
        let items: [ContextMenuItem] = PatchgramProfileStyle.allCases.map { style in
            return .action(ContextMenuActionItem(text: patchgramProfileStyleTitle(style), icon: { theme in
                guard style == current else {
                    return UIImage()
                }
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.default)
                self?.selectStyle(style)
            }))
        }
        let contextController = makeContextController(
            presentationData: self.presentationData,
            source: .reference(PatchgramProfilePreviewMenuSource(sourceView: sourceView)),
            items: .single(ContextController.Items(content: .list(items))),
            gesture: nil
        )
        self.presentInGlobalOverlay(contextController)
    }

    private func selectStyle(_ style: PatchgramProfileStyle) {
        guard self.style != style else {
            return
        }
        self.style = style
        self.updateButton()
        // Held before the design changes: the old page reads it on its next layout and would show a mix of the two.
        self.previewNode.holdPicture()
        patchgramSetProfileStyle(style, context: self.context)
        self.loadProfile()
    }
}

private final class PatchgramProfilePreviewMenuSource: ContextReferenceContentSource {
    private let sourceView: UIView

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds, actionsPosition: .top, centersMorphedActions: true)
    }
}

private final class PatchgramProfilePreviewNode: ASDisplayNode {
    private static let buttonSpacing: CGFloat = 8.0
    private static let minimumBottomInset: CGFloat = 12.0

    private let contentView = PatchgramProfilePreviewContentView()
    private let button = PatchgramProfilePreviewButtonView()
    /// The old page's picture over the new one until that is ready.
    private var pictureView: UIView?
    private var validLayout: ContainerViewLayout?

    init(openMenu: @escaping (UIView) -> Void) {
        super.init()

        self.button.pressed = openMenu
        self.view.addSubview(self.contentView)
        self.view.addSubview(self.button)
    }

    /// The page's layout: its content and its own bottom buttons stay clear of the design button.
    static func profileLayout(_ layout: ContainerViewLayout) -> ContainerViewLayout {
        var insets = layout.intrinsicInsets
        insets.bottom = max(insets.bottom, self.minimumBottomInset) + PatchgramProfilePreviewButtonView.height + self.buttonSpacing
        return layout.withUpdatedIntrinsicInsets(insets)
    }

    func updateButton(style: PatchgramProfileStyle?, theme: PresentationTheme) {
        self.backgroundColor = theme.list.blocksBackgroundColor
        self.button.update(style: style, theme: theme)
        if let validLayout = self.validLayout {
            self.updateLayout(layout: validLayout, transition: .immediate)
        }
    }

    func setProfile(_ controller: ViewController) {
        self.contentView.setProfile(controller)
    }

    func holdPicture() {
        guard self.pictureView == nil, let pictureView = self.contentView.snapshotView(afterScreenUpdates: false) else {
            return
        }
        pictureView.isUserInteractionEnabled = false
        pictureView.frame = self.contentView.frame
        self.view.insertSubview(pictureView, aboveSubview: self.contentView)
        self.pictureView = pictureView
    }

    func releasePicture() {
        guard let pictureView = self.pictureView else {
            return
        }
        self.pictureView = nil
        UIView.animate(withDuration: 0.25, delay: 0.0, options: [.curveEaseInOut], animations: {
            pictureView.alpha = 0.0
        }, completion: { _ in
            pictureView.removeFromSuperview()
        })
    }

    func updateLayout(layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        self.validLayout = layout

        transition.updateFrame(view: self.contentView, frame: CGRect(origin: CGPoint(), size: layout.size))
        self.contentView.updateLayout(size: layout.size, transition: transition)

        // Centered in the band the side insets leave (iPhone Duo's strip is on one side only).
        let buttonSize = self.button.preferredSize
        let bandWidth = layout.size.width - layout.safeInsets.left - layout.safeInsets.right
        let bottomInset = max(layout.intrinsicInsets.bottom, PatchgramProfilePreviewNode.minimumBottomInset)
        transition.updateFrame(view: self.button, frame: CGRect(origin: CGPoint(x: layout.safeInsets.left + floor((bandWidth - buttonSize.width) / 2.0), y: layout.size.height - bottomInset - buttonSize.height), size: buttonSize))
    }
}

/// The glass button that names the design in use. The menu grows out of its glass, which follows the Liquid Glass
/// settings by itself (`GlassBackgroundView`).
private final class PatchgramProfilePreviewButtonView: UIView {
    static let height: CGFloat = 48.0
    private static let sideInset: CGFloat = 18.0
    private static let iconSize: CGFloat = 24.0
    private static let iconSpacing: CGFloat = 8.0

    private let glass = GlassContextExtractableContainer()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let touchView = UIView()

    var pressed: ((UIView) -> Void)?
    private(set) var preferredSize = CGSize(width: PatchgramProfilePreviewButtonView.height, height: PatchgramProfilePreviewButtonView.height)

    override init(frame: CGRect) {
        super.init(frame: frame)

        self.glass.morphsIntoContextMenu = true
        self.addSubview(self.glass)
        self.iconView.contentMode = .scaleAspectFit
        self.glass.contentView.addSubview(self.iconView)
        self.titleLabel.textAlignment = .center
        self.glass.contentView.addSubview(self.titleLabel)
        self.glass.contentView.addSubview(self.touchView)
        self.touchView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapped)))

        self.isAccessibilityElement = true
        self.accessibilityTraits = .button
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func tapped() {
        self.pressed?(self.glass)
    }

    override func accessibilityActivate() -> Bool {
        self.pressed?(self.glass)
        return true
    }

    private static func title(_ style: PatchgramProfileStyle?) -> String {
        return style.map(patchgramProfileStyleTitle) ?? patchgramLocalized("Off")
    }

    func update(style: PatchgramProfileStyle?, theme: PresentationTheme) {
        let font = Font.medium(17.0)
        let color = theme.chat.inputPanel.panelControlColor
        let title = PatchgramProfilePreviewButtonView.title(style)
        self.accessibilityLabel = patchgramLocalized("Profile design")
        self.accessibilityValue = title
        self.iconView.image = UIImage(bundleImageName: "PatchgramProfileDesign")?.withRenderingMode(.alwaysTemplate)
        self.iconView.tintColor = color
        self.titleLabel.attributedText = NSAttributedString(string: title, font: font, textColor: color)

        // As wide as the longest title, so that the glass a closing menu morphs back into keeps its size.
        let titles = [title] + PatchgramProfileStyle.allCases.map(patchgramProfileStyleTitle)
        let titleWidth = titles.map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) }.max() ?? 0.0
        let height = PatchgramProfilePreviewButtonView.height
        let sideInset = PatchgramProfilePreviewButtonView.sideInset
        let iconSize = PatchgramProfilePreviewButtonView.iconSize
        let titleX = sideInset + iconSize + PatchgramProfilePreviewButtonView.iconSpacing
        let size = CGSize(width: titleX + titleWidth + sideInset, height: height)
        self.preferredSize = size

        self.glass.frame = CGRect(origin: CGPoint(), size: size)
        self.glass.update(size: size, cornerRadius: height * 0.5, isDark: theme.overallDarkAppearance, tintColor: GlassBackgroundView.TintColor(kind: .panel), isInteractive: true, transition: .immediate)
        self.iconView.frame = CGRect(x: sideInset, y: floor((height - iconSize) / 2.0), width: iconSize, height: iconSize)
        self.titleLabel.frame = CGRect(x: titleX, y: 0.0, width: titleWidth, height: height)
        self.touchView.frame = CGRect(origin: CGPoint(), size: size)
    }
}

/// Hosts the real profile page and leaves it only its scrolling, its tabs and its back button.
///
/// A touch goes to the nearest view that pans, never to the row, button or photo under the finger, so nothing below that
/// view hears of it. What sits on the panning views themselves (a grid's tap, a photo's) waits for `tapBlocker` to fail,
/// which it never does.
private final class PatchgramProfilePreviewContentView: UIView {
    private weak var controller: ViewController?
    private let tapBlocker = PatchgramProfilePreviewTapBlocker()

    override init(frame: CGRect) {
        super.init(frame: frame)

        self.clipsToBounds = true
        self.tapBlocker.allowsTap = { [weak self] view in
            return self?.isTappable(view) ?? false
        }
        self.addGestureRecognizer(self.tapBlocker)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setProfile(_ controller: ViewController) {
        self.controller = controller
        controller.displayNode.frame = self.bounds
        self.addSubview(controller.displayNode.view)
    }

    func updateLayout(size: CGSize, transition: ContainedViewLayoutTransition) {
        if let controller = self.controller {
            transition.updateFrame(node: controller.displayNode, frame: CGRect(origin: CGPoint(), size: size))
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let result = super.hitTest(point, with: event)
        guard let result, result !== self else {
            return result
        }
        if let navigationBar = self.controller?.navigationBar, result.isDescendant(of: navigationBar.view), let backButtonFrame = navigationBar.backButtonFrame(in: self), backButtonFrame.insetBy(dx: -8.0, dy: -8.0).contains(point) {
            return result
        }
        let target = self.panningAncestor(of: result) ?? self.panningView(in: self, at: point) ?? self
        self.disableContextGestures(from: target)
        return target
    }

    private func panningAncestor(of view: UIView) -> UIView? {
        var current: UIView? = view
        while let view = current, view !== self {
            // The tab strip keeps its touches even when its tabs fit and it does not scroll: its tap is on it.
            if view.patchgramPans || view is HorizontalTabsComponent.View {
                return view
            }
            current = view.superview
        }
        return nil
    }

    /// A long press menu opens from its gesture's own timer, not from the recognizer's state, so `tapBlocker` cannot hold
    /// it back: the ones around the panning view (the media and story grids') are switched off before the touch.
    private func disableContextGestures(from view: UIView) {
        var current: UIView? = view
        while let view = current, view !== self {
            for case let gesture as ContextGesture in view.gestureRecognizers ?? [] {
                gesture.isEnabled = false
            }
            current = view.superview
        }
    }

    /// The bottommost panning view under the point, the page's own scroll: a header button is over the page, not in it,
    /// and a drag from there still scrolls.
    private func panningView(in view: UIView, at point: CGPoint) -> UIView? {
        for subview in view.subviews {
            let subviewPoint = view.convert(point, to: subview)
            guard !subview.isHidden, subview.alpha > 0.01, subview.isUserInteractionEnabled, subview.bounds.contains(subviewPoint) else {
                continue
            }
            if subview.patchgramPans {
                return subview
            }
            if let result = self.panningView(in: subview, at: subviewPoint) {
                return result
            }
        }
        return nil
    }

    /// The back button and the page's tab strip. The strip's tap is on the strip itself; what its tabs add (a long
    /// press menu) is below the scroll view that takes the touch.
    private func isTappable(_ view: UIView) -> Bool {
        if let navigationBar = self.controller?.navigationBar, view.isDescendant(of: navigationBar.view) {
            return true
        }
        var current: UIView? = view
        while let view = current, view !== self {
            if view is HorizontalTabsComponent.View {
                return true
            }
            current = view.superview
        }
        return false
    }
}

private extension UIView {
    var patchgramPans: Bool {
        return self.gestureRecognizers?.contains(where: { $0 is UIPanGestureRecognizer && $0.isEnabled }) ?? false
    }
}

/// Recognizes every touch when it ends, and has every recognizer of the page but the pans wait for it to fail. The page's
/// views never get the touches either: they are held until then, and dropped.
private final class PatchgramProfilePreviewTapBlocker: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var allowsTap: ((UIView) -> Bool)?

    init() {
        super.init(target: nil, action: nil)

        self.delegate = self
        self.cancelsTouchesInView = true
        self.delaysTouchesBegan = true
        self.delaysTouchesEnded = true
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        self.finishIfLifted(event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        self.finishIfLifted(event)
    }

    private func finishIfLifted(_ event: UIEvent) {
        let isTouching = event.touches(for: self)?.contains(where: { $0.phase != .ended && $0.phase != .cancelled }) ?? false
        if !isTouching {
            self.state = .ended
        }
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool {
        return false
    }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        return false
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let view = touch.view else {
            return true
        }
        return !(self.allowsTap?(view) ?? false)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let view = self.view, let otherView = otherGestureRecognizer.view, otherView !== view, otherView.isDescendant(of: view) else {
            return false
        }
        return !(otherGestureRecognizer is UIPanGestureRecognizer)
    }
}
