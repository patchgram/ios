import Foundation
import UIKit
import Display
import TelegramCore
import SwiftSignalKit
import AccountContext
import TelegramPresentationData
import TelegramUIPreferences
import PresentationDataUtils
import ComponentFlow
import ViewControllerComponent
import MultilineTextComponent
import BundleIconComponent
import ButtonComponent
import GlassBarButtonComponent
import ListSectionComponent
import ContextUI
import UndoUI
import ShareWithPeersScreen
import MediaEditor
import PatchgramDesignCore

// Patchgram "Story Poster": the full-screen dark surface that previews how one photo will look
// sliced into a 3xN grid of stories on the profile Posts grid, and posts the tiles. The preview
// is the cropped photo with hairlines at the cell boundaries; the photo is framed by dragging
// and pinching inside the fixed crop frame. Slicing and the grid geometry live in
// `StoryPosterTileRenderer`.

/// The pan/zoom position lives outside the component state on purpose: the gestures are handled
/// entirely inside the preview view (it just moves and scales the image view), so the screen does
/// not re-lay itself out sixty times a second. The component state only reads the box when
/// posting or when a rows change forces a re-layout.
private final class StoryPosterOffsetState {
    var value = CGPoint(x: 0.5, y: 0.5)
    var zoom: CGFloat = 1.0
}

private final class StoryPosterPreviewComponent: Component {
    typealias EnvironmentType = Empty

    let image: UIImage
    let rows: Int
    let offsetState: StoryPosterOffsetState
    let lineColor: UIColor

    init(image: UIImage, rows: Int, offsetState: StoryPosterOffsetState, lineColor: UIColor) {
        self.image = image
        self.rows = rows
        self.offsetState = offsetState
        self.lineColor = lineColor
    }

    static func ==(lhs: StoryPosterPreviewComponent, rhs: StoryPosterPreviewComponent) -> Bool {
        if lhs.image !== rhs.image {
            return false
        }
        if lhs.rows != rhs.rows {
            return false
        }
        if lhs.offsetState !== rhs.offsetState {
            return false
        }
        if lhs.lineColor != rhs.lineColor {
            return false
        }
        return true
    }

    final class View: UIView, UIGestureRecognizerDelegate {
        private var component: StoryPosterPreviewComponent?
        private let imageView = UIImageView()
        private var lineViews: [UIView] = []

        override init(frame: CGRect) {
            super.init(frame: frame)

            self.clipsToBounds = true
            self.imageView.isUserInteractionEnabled = false
            self.addSubview(self.imageView)

            let panRecognizer = UIPanGestureRecognizer(target: self, action: #selector(self.panned(_:)))
            panRecognizer.delegate = self
            self.addGestureRecognizer(panRecognizer)
            let pinchRecognizer = UIPinchGestureRecognizer(target: self, action: #selector(self.pinched(_:)))
            pinchRecognizer.delegate = self
            self.addGestureRecognizer(pinchRecognizer)
        }

        required init?(coder: NSCoder) {
            preconditionFailure()
        }

        // Only the preview's own pan and pinch run together. Without these two answers an
        // enclosing pan (interactive dismiss, scroll) recognized alongside ours and dragged the
        // whole screen while the photo was being framed.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            return otherGestureRecognizer.view === self
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            return otherGestureRecognizer.view !== self
        }

        /// Clamps the image frame to keep the crop frame covered, then stores the position
        /// normalized so it survives a rows switch (which changes the crop aspect and therefore
        /// every absolute coordinate).
        private func applyImageFrame(_ frame: CGRect) {
            guard let component = self.component else {
                return
            }
            var frame = frame
            frame.origin.x = max(self.bounds.width - frame.width, min(0.0, frame.origin.x))
            frame.origin.y = max(self.bounds.height - frame.height, min(0.0, frame.origin.y))
            self.imageView.frame = frame

            var offset = component.offsetState.value
            if frame.width - self.bounds.width > 0.5 {
                offset.x = -frame.origin.x / (frame.width - self.bounds.width)
            }
            if frame.height - self.bounds.height > 0.5 {
                offset.y = -frame.origin.y / (frame.height - self.bounds.height)
            }
            component.offsetState.value = offset
        }

        @objc private func panned(_ recognizer: UIPanGestureRecognizer) {
            switch recognizer.state {
            case .changed, .ended:
                let translation = recognizer.translation(in: self)
                recognizer.setTranslation(CGPoint(), in: self)

                var frame = self.imageView.frame
                frame.origin.x += translation.x
                frame.origin.y += translation.y
                self.applyImageFrame(frame)
            default:
                break
            }
        }

        @objc private func pinched(_ recognizer: UIPinchGestureRecognizer) {
            guard let component = self.component else {
                return
            }
            switch recognizer.state {
            case .changed, .ended:
                let oldZoom = component.offsetState.zoom
                let newZoom = max(StoryPosterLayout.minimumZoom, min(StoryPosterLayout.maximumZoom, oldZoom * recognizer.scale))
                recognizer.scale = 1.0
                if abs(newZoom - oldZoom) < 0.0001 {
                    return
                }
                component.offsetState.zoom = newZoom

                // Scale the image around the pinch centroid so the spot under the fingers stays
                // put, then let the shared clamp re-normalize the stored offset.
                let factor = newZoom / oldZoom
                let centroid = recognizer.location(in: self)
                let frame = self.imageView.frame
                self.applyImageFrame(CGRect(
                    x: centroid.x - (centroid.x - frame.origin.x) * factor,
                    y: centroid.y - (centroid.y - frame.origin.y) * factor,
                    width: frame.width * factor,
                    height: frame.height * factor
                ))
            default:
                break
            }
        }

        func update(component: StoryPosterPreviewComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            self.component = component

            let aspect = StoryPosterLayout.mosaicAspect(rows: component.rows)
            var size = CGSize(width: availableSize.width, height: availableSize.width / aspect)
            if size.height > availableSize.height {
                size = CGSize(width: availableSize.height * aspect, height: availableSize.height)
            }

            let sourceSize = component.image.size
            let cropRect = StoryPosterLayout.cropRect(sourceSize: sourceSize, rows: component.rows, offset: component.offsetState.value, zoom: component.offsetState.zoom)
            let scale = cropRect.width > 0.0 ? size.width / cropRect.width : 1.0

            if self.imageView.image !== component.image {
                self.imageView.image = component.image
            }
            self.imageView.frame = CGRect(
                x: -cropRect.minX * scale,
                y: -cropRect.minY * scale,
                width: sourceSize.width * scale,
                height: sourceSize.height * scale
            )

            // The hairlines stand in for the 1pt gaps of the real grid.
            let lineCount = (StoryPosterLayout.columns - 1) + (component.rows - 1)
            while self.lineViews.count < lineCount {
                let lineView = UIView()
                lineView.isUserInteractionEnabled = false
                self.addSubview(lineView)
                self.lineViews.append(lineView)
            }
            while self.lineViews.count > lineCount {
                self.lineViews.removeLast().removeFromSuperview()
            }
            var lineIndex = 0
            for column in 1 ..< StoryPosterLayout.columns {
                let lineView = self.lineViews[lineIndex]
                lineView.backgroundColor = component.lineColor
                lineView.frame = CGRect(x: floor(size.width * CGFloat(column) / CGFloat(StoryPosterLayout.columns)), y: 0.0, width: 1.0, height: size.height)
                lineIndex += 1
            }
            for row in 1 ..< component.rows {
                let lineView = self.lineViews[lineIndex]
                lineView.backgroundColor = component.lineColor
                lineView.frame = CGRect(x: 0.0, y: floor(size.height * CGFloat(row) / CGFloat(component.rows)), width: size.width, height: 1.0)
                lineIndex += 1
            }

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

/// Centers the preview inside the section item's full width.
private final class StoryPosterPreviewItemComponent: Component {
    typealias EnvironmentType = Empty

    let image: UIImage
    let rows: Int
    let offsetState: StoryPosterOffsetState
    let lineColor: UIColor
    let maximumHeight: CGFloat

    init(image: UIImage, rows: Int, offsetState: StoryPosterOffsetState, lineColor: UIColor, maximumHeight: CGFloat) {
        self.image = image
        self.rows = rows
        self.offsetState = offsetState
        self.lineColor = lineColor
        self.maximumHeight = maximumHeight
    }

    static func ==(lhs: StoryPosterPreviewItemComponent, rhs: StoryPosterPreviewItemComponent) -> Bool {
        if lhs.image !== rhs.image {
            return false
        }
        if lhs.rows != rhs.rows {
            return false
        }
        if lhs.offsetState !== rhs.offsetState {
            return false
        }
        if lhs.lineColor != rhs.lineColor {
            return false
        }
        if lhs.maximumHeight != rhs.maximumHeight {
            return false
        }
        return true
    }

    final class View: UIView {
        private let preview = ComponentView<Empty>()

        func update(component: StoryPosterPreviewItemComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            let verticalInset: CGFloat = 12.0
            let previewSize = self.preview.update(
                transition: transition,
                component: AnyComponent(StoryPosterPreviewComponent(
                    image: component.image,
                    rows: component.rows,
                    offsetState: component.offsetState,
                    lineColor: component.lineColor
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width - verticalInset * 2.0, height: component.maximumHeight)
            )
            if let previewView = self.preview.view {
                if previewView.superview !== self {
                    self.addSubview(previewView)
                }
                previewView.frame = CGRect(
                    origin: CGPoint(x: floor((availableSize.width - previewSize.width) / 2.0), y: verticalInset),
                    size: previewSize
                )
            }
            return CGSize(width: availableSize.width, height: previewSize.height + verticalInset * 2.0)
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

/// The full-screen dark layout: split and close buttons under the status bar, the preview card in
/// the middle, "Continue" pinned to the bottom — a story-flow surface, not a settings sheet.
private final class StoryPosterScreenComponent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let image: UIImage

    init(context: AccountContext, image: UIImage) {
        self.context = context
        self.image = image
    }

    static func ==(lhs: StoryPosterScreenComponent, rhs: StoryPosterScreenComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.image !== rhs.image {
            return false
        }
        return true
    }

    final class State: ComponentState {
        var rows: Int = 3 {
            didSet {
                self.updated(transition: .immediate)
            }
        }
        var isPosting = false {
            didSet {
                self.updated(transition: .immediate)
            }
        }
        let offsetState = StoryPosterOffsetState()
    }

    func makeState() -> State {
        return State()
    }

    static var body: Body {
        let background = Child(Rectangle.self)
        let closeButton = Child(GlassBarButtonComponent.self)
        let splitButton = Child(GlassBarButtonComponent.self)
        let title = Child(MultilineTextComponent.self)
        let previewSection = Child(ListSectionComponent.self)
        let postButton = Child(ButtonComponent.self)

        return { context in
            let environment = context.environment[ViewControllerComponentContainer.Environment.self].value
            let state = context.state
            let component = context.component
            let controller = environment.controller

            let theme = environment.theme

            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            let sideInset: CGFloat = 16.0 + environment.safeInsets.left
            let contentWidth = context.availableSize.width - sideInset * 2.0

            let background = background.update(
                component: Rectangle(color: theme.list.plainBackgroundColor),
                availableSize: context.availableSize,
                transition: context.transition
            )
            context.add(background
                .position(CGPoint(x: context.availableSize.width / 2.0, y: context.availableSize.height / 2.0))
            )

            let topInset = max(environment.statusBarHeight, environment.safeInsets.top) + 10.0

            let title = title.update(
                component: MultilineTextComponent(
                    text: .plain(NSAttributedString(string: patchgramLocalized("Story Poster"), font: Font.semibold(17.0), textColor: theme.list.itemPrimaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 1
                ),
                availableSize: CGSize(width: contentWidth - 88.0, height: 44.0),
                transition: .immediate
            )
            context.add(title
                .position(CGPoint(x: context.availableSize.width / 2.0, y: topInset + 22.0))
            )

            let closeButton = closeButton.update(
                component: GlassBarButtonComponent(
                    size: CGSize(width: 44.0, height: 44.0),
                    backgroundColor: nil,
                    isDark: theme.overallDarkAppearance,
                    state: .glass,
                    component: AnyComponentWithIdentity(id: "close", component: AnyComponent(
                        BundleIconComponent(
                            name: "Navigation/Close",
                            tintColor: theme.chat.inputPanel.panelControlColor
                        )
                    )),
                    action: { _ in
                        (controller() as? StoryPosterScreen)?.dismissAnimated()
                    }
                ),
                availableSize: CGSize(width: 44.0, height: 44.0),
                transition: .immediate
            )
            context.add(closeButton
                .position(CGPoint(x: context.availableSize.width - 16.0 - closeButton.size.width / 2.0, y: topInset + closeButton.size.height / 2.0))
            )

            let tileCount = state.rows * StoryPosterLayout.columns

            // The split selector: a glass button opposite the close one, showing the current
            // tile count; tapping drops down the 3/6/9/12 menu.
            let splitButton = splitButton.update(
                component: GlassBarButtonComponent(
                    size: CGSize(width: 44.0, height: 44.0),
                    backgroundColor: nil,
                    isDark: theme.overallDarkAppearance,
                    state: .glass,
                    component: AnyComponentWithIdentity(id: "count-\(tileCount)", component: AnyComponent(
                        MultilineTextComponent(
                            text: .plain(NSAttributedString(string: "\(tileCount)", font: Font.semibold(17.0), textColor: theme.chat.inputPanel.panelControlColor)),
                            horizontalAlignment: .center,
                            maximumNumberOfLines: 1
                        )
                    )),
                    action: { [weak state] sourceView in
                        guard let state, !state.isPosting, let controller = controller() as? StoryPosterScreen else {
                            return
                        }
                        controller.presentSplitSelection(sourceView: sourceView, selected: state.rows, select: { [weak state] value in
                            state?.rows = value
                        })
                    }
                ),
                availableSize: CGSize(width: 44.0, height: 44.0),
                transition: .immediate
            )
            context.add(splitButton
                .position(CGPoint(x: 16.0 + splitButton.size.width / 2.0, y: topInset + splitButton.size.height / 2.0))
            )

            let contentTop = topInset + 44.0 + 16.0

            let primaryButtonHeight: CGFloat = 52.0
            let buttonInsets = ContainerViewLayout.concentricInsets(bottomInset: environment.safeInsets.bottom, innerDiameter: primaryButtonHeight, sideInset: sideInset)
            let buttonTop = context.availableSize.height - buttonInsets.bottom - primaryButtonHeight

            // The preview gets everything between the top bar and the button, minus the section's
            // own chrome (header, footer text, inner insets).
            let sectionChromeEstimate: CGFloat = 90.0
            let previewMaximumHeight = max(180.0, buttonTop - 24.0 - contentTop - sectionChromeEstimate)

            let previewSection = previewSection.update(
                component: ListSectionComponent(
                    theme: theme,
                    style: .glass,
                    header: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(
                            string: patchgramLocalized("Preview"),
                            font: Font.regular(presentationData.listsFontSize.itemListBaseHeaderFontSize),
                            textColor: theme.list.freeTextColor
                        )),
                        maximumNumberOfLines: 0
                    )),
                    footer: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(
                            string: patchgramLocalized("Move and pinch the photo to frame the poster. Stories posted later will shift it in the grid."),
                            font: Font.regular(presentationData.listsFontSize.itemListBaseHeaderFontSize),
                            textColor: theme.list.freeTextColor
                        )),
                        maximumNumberOfLines: 0
                    )),
                    items: [
                        AnyComponentWithIdentity(id: 0, component: AnyComponent(StoryPosterPreviewItemComponent(
                            image: component.image,
                            rows: state.rows,
                            offsetState: state.offsetState,
                            lineColor: theme.list.itemBlocksBackgroundColor,
                            maximumHeight: previewMaximumHeight
                        )))
                    ],
                    displaySeparators: false
                ),
                availableSize: CGSize(width: contentWidth, height: context.availableSize.height),
                transition: context.transition
            )
            // Centered in the space between the top bar and the button, so a short preview does
            // not hug the title.
            let previewAreaHeight = buttonTop - 24.0 - contentTop
            let previewY = contentTop + max(0.0, floor((previewAreaHeight - previewSection.size.height) / 2.0))
            context.add(previewSection
                .position(CGPoint(x: context.availableSize.width / 2.0, y: previewY + previewSection.size.height / 2.0))
            )

            let postButton = postButton.update(
                component: ButtonComponent(
                    background: ButtonComponent.Background(
                        style: .glass,
                        color: theme.list.itemCheckColors.fillColor,
                        foreground: theme.list.itemCheckColors.foregroundColor,
                        pressedColor: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.9),
                        cornerRadius: primaryButtonHeight / 2.0
                    ),
                    content: AnyComponentWithIdentity(id: "continue", component: AnyComponent(ButtonTextContentComponent(
                        text: patchgramLocalized("Continue"),
                        badge: 0,
                        textColor: theme.list.itemCheckColors.foregroundColor,
                        badgeBackground: theme.list.itemCheckColors.foregroundColor,
                        badgeForeground: theme.list.itemCheckColors.fillColor
                    ))),
                    isEnabled: !state.isPosting,
                    displaysProgress: state.isPosting,
                    action: { [weak state] in
                        guard let state, !state.isPosting, let controller = controller() as? StoryPosterScreen else {
                            return
                        }
                        controller.proceed(rows: state.rows, offset: state.offsetState.value, zoom: state.offsetState.zoom, beginPosting: { [weak state] in
                            state?.isPosting = true
                        }, completion: { [weak state] _ in
                            state?.isPosting = false
                        })
                    }
                ),
                availableSize: CGSize(width: context.availableSize.width - buttonInsets.left - buttonInsets.right, height: primaryButtonHeight),
                transition: .immediate
            )
            context.add(postButton
                .position(CGPoint(x: context.availableSize.width / 2.0, y: buttonTop + postButton.size.height / 2.0))
            )

            return context.availableSize
        }
    }
}

public final class StoryPosterScreen: ViewControllerComponentContainer {
    private let context: AccountContext
    private let sourceImage: UIImage
    /// The three contexts the story privacy sheet needs to be more than a list of radio buttons:
    /// without them "close friends" has no list to edit, "selected users" has nobody to choose
    /// from, and the "except..." rows have no blocked-peer list behind them.
    private let storiesBlockedPeers: BlockedPeersContext
    private let closeFriends = Promise<[EnginePeer]>()
    private let adminedChannels = Promise<[EnginePeer]>()
    private var isDismissingAnimated = false

    public init(context: AccountContext, image: UIImage) {
        self.context = context
        self.sourceImage = StoryPosterTileRenderer.prepareSource(image)
        self.storiesBlockedPeers = BlockedPeersContext(account: context.account, subject: .stories)

        // Stories are a dark-only surface in Telegram; the poster screen follows suit so it reads
        // as part of the story flow rather than the settings UI.
        super.init(
            context: context,
            component: StoryPosterScreenComponent(context: context, image: self.sourceImage),
            navigationBarAppearance: .none,
            statusBarStyle: .ignore,
            theme: .dark
        )

        self.navigationPresentation = .flatModal

        self.adminedChannels.set(.single([]) |> then(context.engine.peers.channelsForStories()))
        self.closeFriends.set(context.engine.data.get(TelegramEngine.EngineData.Item.Contacts.CloseFriends()))
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func dismissAnimated() {
        // Patchgram: the poster is a full-screen flat modal, so nothing animates it away on its own
        // and it used to vanish between frames. It slides down instead, the way the Shot sheet
        // leaves — additive, so a dismissal that arrives mid-transition composes rather than fights.
        guard !self.isDismissingAnimated else {
            return
        }
        self.isDismissingAnimated = true
        self.view.layer.animatePosition(
            from: CGPoint(),
            to: CGPoint(x: 0.0, y: self.view.bounds.height),
            duration: 0.3,
            timingFunction: kCAMediaTimingFunctionSpring,
            removeOnCompletion: false,
            additive: true,
            completion: { [weak self] _ in
                self?.dismiss()
            }
        )
    }

    fileprivate func presentSplitSelection(sourceView: UIView, selected: Int, select: @escaping (Int) -> Void) {
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }

        var items: [ContextMenuItem] = []
        for rows in StoryPosterLayout.allowedRows {
            let isSelected = rows == selected
            items.append(.action(ContextMenuActionItem(
                text: "\(rows * StoryPosterLayout.columns)",
                icon: { theme in
                    guard isSelected else {
                        return nil
                    }
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor)
                },
                action: { c, _ in
                    c?.dismiss(completion: {
                        select(rows)
                    })
                }
            )))
        }

        let contextController = makeContextController(
            presentationData: presentationData,
            source: .reference(StoryPosterContextReferenceContentSource(controller: self, sourceView: sourceView)),
            items: .single(ContextController.Items(content: .list(items))),
            gesture: nil
        )
        self.presentInGlobalOverlay(contextController)
    }

    /// Step one of posting: checks the account's story allowance, then hands the batch to the
    /// standard story privacy sheet (`ShareWithPeersScreen`, "Post N Stories"), seeded with the
    /// same stored privacy the story composer uses — one choice applies to every tile.
    fileprivate func proceed(rows: Int, offset: CGPoint, zoom: CGFloat, beginPosting: @escaping () -> Void, completion: @escaping (Bool) -> Void) {
        let context = self.context
        let tileCount = rows * StoryPosterLayout.columns

        let _ = (combineLatest(
            context.engine.messages.checkStoriesUploadAvailability(target: .myStories),
            mediaEditorStoredState(engine: context.engine) |> take(1)
        )
        |> deliverOnMainQueue).startStandalone(next: { [weak self] availability, storedState in
            guard let self else {
                return
            }
            switch availability {
            case let .available(remainingCount):
                if remainingCount < Int32(tileCount) {
                    self.presentErrorToast(patchgramLocalizedFormat("The poster needs %d story slots, but only %d are left today.", tileCount, Int(remainingCount)))
                    return
                }
            case .premiumRequired:
                self.presentErrorToast(patchgramLocalized("Posting stories is not available on this account."))
                return
            default:
                self.presentErrorToast(patchgramLocalized("Story limit reached. Try again later."))
                return
            }

            let initialPrivacy = storedState?.privacy ?? MediaEditorResultPrivacy(
                sendAsPeerId: nil,
                privacy: EngineStoryPrivacy(base: .everyone, additionallyIncludePeers: []),
                timeout: 86400,
                isForwardingDisabled: false,
                pin: true,
                folderIds: []
            )
            self.openPrivacySettings(privacy: initialPrivacy, rows: rows, offset: offset, zoom: zoom, beginPosting: beginPosting, completion: completion)
        })
    }

    /// The story privacy sheet, opened with everything it needs to be interactive: the close-friends
    /// list, the channels this account may post as, and the blocked-peer context behind the
    /// "except..." rows. Re-entrant — editing a category pushes its own picker and then re-opens
    /// this sheet with the amended privacy, which is how the composer does it and why the category
    /// rows used to do nothing here: without `editCategory` the sheet dismissed and nothing replaced it.
    private func openPrivacySettings(privacy: MediaEditorResultPrivacy, rows: Int, offset: CGPoint, zoom: CGFloat, beginPosting: @escaping () -> Void, completion: @escaping (Bool) -> Void) {
        let context = self.context
        let tileCount = rows * StoryPosterLayout.columns
        // Patchgram: the poster has no editor step where a lifetime is picked, so the sheet offers
        // one — starting at a day every time rather than inheriting whatever the ordinary composer
        // was last set to, and not writing back to it either.
        var timeout = 86400

        let stateContext = ShareWithPeersScreen.StateContext(
            context: context,
            subject: .stories(editing: false, count: Int32(tileCount)),
            editing: false,
            initialPeerIds: Set(privacy.privacy.additionallyIncludePeers),
            closeFriends: self.closeFriends.get(),
            adminedChannels: self.adminedChannels.get(),
            blockedPeersContext: self.storiesBlockedPeers
        )
        let _ = (stateContext.ready
        |> filter { $0 }
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] _ in
            guard let self else {
                return
            }
            let shareController = ShareWithPeersScreen(
                context: context,
                initialPrivacy: privacy.privacy,
                initialSendAsPeerId: privacy.sendAsPeerId,
                allowScreenshots: !privacy.isForwardingDisabled,
                pin: privacy.pin,
                timeout: timeout,
                allowsTimeoutSelection: true,
                timeoutUpdated: { value in
                    timeout = value
                },
                stateContext: stateContext,
                completion: { [weak self] sendAsPeerId, updatedPrivacy, allowScreenshots, pin, _, folders, completed in
                    // The sheet also fires with `completed == false` when it is dismissed, just to
                    // persist state — only the "Post N Stories" button posts.
                    guard completed, let self else {
                        return
                    }
                    let resolved = MediaEditorResultPrivacy(
                        sendAsPeerId: sendAsPeerId,
                        privacy: updatedPrivacy,
                        timeout: timeout,
                        isForwardingDisabled: !allowScreenshots,
                        pin: pin,
                        folderIds: folders
                    )
                    // Remember the choice the same way the story composer does, so the two flows
                    // share one sticky privacy.
                    let _ = updateMediaEditorStoredStateInteractively(engine: context.engine, { current in
                        if let current {
                            return current.withUpdatedPrivacy(resolved)
                        }
                        return MediaEditorStoredState(privacy: resolved, textSettings: nil)
                    }).startStandalone()

                    beginPosting()
                    self.post(rows: rows, offset: offset, zoom: zoom, options: resolved, completion: completion)
                },
                editCategory: { [weak self] updatedPrivacy, allowScreenshots, pin, folders in
                    guard let self else {
                        return
                    }
                    self.openEditCategory(privacy: updatedPrivacy, isForwardingDisabled: !allowScreenshots, pin: pin, blockedPeers: false, completion: { [weak self] amended in
                        guard let self else {
                            return
                        }
                        self.openPrivacySettings(
                            privacy: MediaEditorResultPrivacy(sendAsPeerId: privacy.sendAsPeerId, privacy: amended, timeout: timeout, isForwardingDisabled: !allowScreenshots, pin: pin, folderIds: folders),
                            rows: rows, offset: offset, zoom: zoom, beginPosting: beginPosting, completion: completion
                        )
                    })
                },
                editBlockedPeers: { [weak self] updatedPrivacy, allowScreenshots, pin, folders in
                    guard let self else {
                        return
                    }
                    self.openEditCategory(privacy: updatedPrivacy, isForwardingDisabled: !allowScreenshots, pin: pin, blockedPeers: true, completion: { [weak self] amended in
                        guard let self else {
                            return
                        }
                        self.openPrivacySettings(
                            privacy: MediaEditorResultPrivacy(sendAsPeerId: privacy.sendAsPeerId, privacy: amended, timeout: timeout, isForwardingDisabled: !allowScreenshots, pin: pin, folderIds: folders),
                            rows: rows, offset: offset, zoom: zoom, beginPosting: beginPosting, completion: completion
                        )
                    })
                }
            )
            self.push(shareController)
        })
    }

    /// The picker behind "close friends", "selected users" and the "except..." rows.
    private func openEditCategory(privacy: EngineStoryPrivacy, isForwardingDisabled: Bool, pin: Bool, blockedPeers: Bool, completion: @escaping (EngineStoryPrivacy) -> Void) {
        let subject: ShareWithPeersScreen.StateContext.Subject
        if blockedPeers {
            subject = .chats(blocked: true)
        } else if privacy.base == .nobody {
            subject = .chats(blocked: false)
        } else {
            subject = .contacts(base: privacy.base)
        }
        let stateContext = ShareWithPeersScreen.StateContext(
            context: self.context,
            subject: subject,
            editing: false,
            initialPeerIds: Set(privacy.additionallyIncludePeers),
            blockedPeersContext: self.storiesBlockedPeers
        )
        let _ = (stateContext.ready
        |> filter { $0 }
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] _ in
            guard let self else {
                return
            }
            let controller = ShareWithPeersScreen(
                context: self.context,
                initialPrivacy: privacy,
                allowScreenshots: !isForwardingDisabled,
                pin: pin,
                stateContext: stateContext,
                completion: { [weak self] _, result, _, _, peers, _, completed in
                    guard let self, completed else {
                        return
                    }
                    if blockedPeers {
                        let _ = self.storiesBlockedPeers.updatePeerIds(result.additionallyIncludePeers).startStandalone()
                        completion(privacy)
                    } else if case .closeFriends = privacy.base {
                        let _ = self.context.engine.privacy.updateCloseFriends(peerIds: result.additionallyIncludePeers).startStandalone()
                        self.closeFriends.set(.single(peers))
                        completion(EngineStoryPrivacy(base: .closeFriends, additionallyIncludePeers: []))
                    } else {
                        completion(result)
                    }
                },
                editCategory: { _, _, _, _ in },
                editBlockedPeers: { _, _, _, _ in }
            )
            self.push(controller)
        })
    }

    /// Slices the photo and enqueues every tile with the chosen options. The tiles are enqueued
    /// in reverse reading order — the Posts grid sorts newest first with the newest story top
    /// left, and the pending story queue uploads strictly one at a time in enqueue order, so the
    /// top-left tile has to be the last one in.
    private func post(rows: Int, offset: CGPoint, zoom: CGFloat, options: MediaEditorResultPrivacy, completion: @escaping (Bool) -> Void) {
        let context = self.context
        let source = self.sourceImage
        let tileCount = rows * StoryPosterLayout.columns

        let cropRect = StoryPosterLayout.cropRect(sourceSize: source.size, rows: rows, offset: offset, zoom: zoom)
        Queue.concurrentDefaultQueue().async { [weak self] in
            let renderer = StoryPosterTileRenderer(source: source, cropRect: cropRect, rows: rows)
            var tiles: [Data] = []
            outer: for row in (0 ..< rows).reversed() {
                for column in (0 ..< StoryPosterLayout.columns).reversed() {
                    guard let data = renderer.tileJPEGData(row: row, column: column) else {
                        tiles.removeAll()
                        break outer
                    }
                    tiles.append(data)
                }
            }

            Queue.mainQueue().async { [weak self] in
                guard let self else {
                    return
                }
                guard tiles.count == tileCount else {
                    self.presentErrorToast(patchgramLocalized("Could not prepare the poster. Try another photo."))
                    completion(false)
                    return
                }

                let groupingId = Int32.random(in: 2000000 ..< Int32.max)
                for (index, data) in tiles.enumerated() {
                    let _ = context.engine.messages.uploadStory(
                        target: .myStories,
                        media: .image(dimensions: PixelDimensions(width: Int32(StoryPosterLayout.tileSize.width), height: Int32(StoryPosterLayout.tileSize.height)), data: data, stickers: []),
                        mediaAreas: [],
                        text: "",
                        entities: [],
                        pin: options.pin,
                        privacy: options.privacy,
                        isForwardingDisabled: options.isForwardingDisabled,
                        period: options.timeout,
                        randomId: Int64.random(in: .min ... .max),
                        forwardInfo: nil,
                        folders: options.folderIds,
                        music: nil,
                        uploadInfo: StoryUploadInfo(groupingId: groupingId, index: Int32(index), total: Int32(tileCount))
                    ).startStandalone()
                }
                completion(true)
                self.dismissAnimated()
            }
        }
    }

    private func presentErrorToast(_ text: String) {
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        self.present(UndoOverlayController(
            presentationData: presentationData,
            content: .info(title: nil, text: text, timeout: nil, customUndoText: nil),
            elevatedLayout: false,
            action: { _ in return false }
        ), in: .window(.root))
    }
}

private final class StoryPosterContextReferenceContentSource: ContextReferenceContentSource {
    let controller: ViewController
    let sourceView: UIView

    init(controller: ViewController, sourceView: UIView) {
        self.controller = controller
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: UIScreen.main.bounds)
    }
}
